import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { citext } from '@electric-sql/pglite/contrib/citext';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';

const script = (part) => readFileSync(new URL(`../supabase/RUN_THIS_IN_SUPABASE_PART_${part}.sql`, import.meta.url), 'utf8');
const effect = (stat, mode, value, classKey) => ({ stat, mode, value, ...(classKey ? { classKey } : {}) });
const flat = (stat, value, classKey) => effect(stat, 'flat', value, classKey);
const pct = (stat, value, classKey) => effect(stat, 'percent', value, classKey);
const dm = 'equipment-test-dm-token';
const player = 'equipment-test-player-token';

test('Equipment through the real catalog, inventory, character and battle RPCs', async (t) => {
  const db = new PGlite({ extensions: { citext, pgcrypto } });
  t.after(() => db.close());
  const query = async (sql, args = []) => (await db.query(sql, args)).rows;
  const result = async (sql, args) => (await query(sql, args))[0]?.result;
  const rpc = async (sql, args = [], role = 'anon') => {
    await db.exec(`set role ${role}`);
    try { return await result(sql, args); } finally { await db.exec('reset role'); }
  };
  const install = async (fresh = false) => {
    // Part 1's legacy declarations on fresh databases can reference objects installed by Part 2.
    await db.exec(fresh ? 'set check_function_bodies=off' : 'set check_function_bodies=on');
    for (const part of [1, 2]) {
      try { await db.exec(script(part)); } catch (error) {
        throw new Error(`SQL part ${part}: ${error.code} ${error.message} ${error.where ?? ''}`);
      }
    }
    await db.exec('set check_function_bodies=on');
  };
  const save = (fields, id = null, token = dm) => rpc(
    'select public.save_item_catalog_definition($1,$2,null,$3::jsonb) result', [token, id, JSON.stringify(fields)]);
  const add = (character, slot, { id = null, name = 'Test clone', type = 'weapon', mods = {} } = {}) =>
    rpc(`select public.add_character_inventory_item($1,$2,null,$3,$4,$5,'Common',1,
      p_modifiers=>$6::jsonb,p_catalog_item_id=>$7::uuid,p_independent=>($7::uuid is null)) result`,
    [dm, character, slot, name, type, JSON.stringify(mods), id]);
  const equip = (item, slot, token = player) => rpc('select public.update_inventory_item_state($1,$2,$3::jsonb) result',
    [token, item, JSON.stringify({ loadoutSlot: slot })]);
  const stats = (id) => result('select public.character_effective_stats(c) result from public.characters c where c.id=$1', [id]);
  const persisted = async (id) => (await query('select attributes, max_hp, current_hp, max_mana, current_mana, class_key from public.characters where id=$1', [id]))[0];
  const instance = (id) => result('select public.inventory_item_record_to_json(i) result from public.inventory_items i where i.id=$1', [id]);
  const ledger = async (id) => (await rpc('select public.get_character_ledger($1) result', [player])).characters.find((entry) => entry.id === id);

  await db.exec('create role anon; create role authenticated; create schema extensions; create extension pgcrypto with schema extensions');
  await install(true);
  const fixtures = await query(`with identities as (
    insert into public.profiles(username,display_name,password_hash,role) values
      ('equipmentdm','Equipment DM',repeat('d',30),'dm'),('equipmentplayer','Equipment Player',repeat('p',30),'player')
    returning id, role
  ), sessions as (
    insert into public.app_sessions(profile_id,token_hash)
      select id,encode(extensions.digest(case when role='dm' then $1::text else $2::text end,'sha256'),'hex') from identities
  )
  insert into public.characters(name,owner_user_id,class_key,class_name,inventory_slots
    ,max_hp,current_hp,max_mana,current_mana,magic_resist,attributes,location_city_key,location_name)
    select class_name,i.id,class_key,class_name,24,100,60,50,20,7,
      '{"intelligence":23,"strength":-3,"accuracy":4,"vitality":2,"recovery":1,"mana_regen":-1,"alchemy":3,"perception":9,"stealth":-3}'::jsonb,
      'calostrynn','Calostrynn'
    from identities i cross join (values ('mage','Mage'),('ranger','Ranger'),('adventurer','Adventurer')) classes(class_key,class_name)
    where role='player' returning id,name`, [dm, player]);
  const mage = fixtures.find((c) => c.name === 'Mage').id;
  const ranger = fixtures.find((c) => c.name === 'Ranger').id;
  const other = fixtures.find((c) => c.name === 'Adventurer').id;
  const baseline = await persisted(mage);
  const loot = await result("select jsonb_agg(to_jsonb(i) order by id) result from public.loot_items i");
  assert.equal((await stats(mage)).intelligence, 23);
  assert.equal((await stats(mage)).strength, -3);

  const effects = [
    pct('intelligence', 10), pct('intelligence', 15, 'mage'), pct('intelligence', -5),
    flat('vitality', -5, 'mage'), flat('accuracy', 3, 'ranger'), pct('strength', 50),
    pct('perception', -10), pct('stealth', -50), flat('alchemy', -2), pct('recovery', 100),
    flat('health', 25), pct('mana', 20), flat('mana_regen', 3)
  ];
  const definition = await save({ name: 'Crimson Oath Test', type: 'weapon', rarity: 'Ascendant', stackable: false,
    canBeEnhanced: true, canBeEnchanted: true, defaultModifiers: { intelligence: 2, accuracy: 2, effects } });
  assert.equal(definition.rarity, 'Ascendant');
  await assert.rejects(save({ name: 'No Player Effects', type: 'weapon', defaultModifiers: { effects } }, null, player), /Dungeon Master/i);
  await assert.rejects(save({ name: 'Invalid Class', type: 'weapon', defaultModifiers: { effects: [flat('accuracy',1,'unlisted')] } }), /valid statistic/i);
  await assert.rejects(save({ name: 'Invalid Item', type: 'potion', defaultModifiers: { effects } }), /Only weapons/i);
  await assert.rejects(save({ name: 'Invalid Number', type: 'weapon', defaultModifiers: { effects: [pct('mana', 1.999)] } }), /decimal places/i);
  for (const role of ['anon', 'authenticated']) {
    assert.equal(await result(`select has_function_privilege($1,'public.character_effective_stats(public.characters)','execute') result`, [role]), false);
    assert.equal(await result(`select has_function_privilege($1,'public.reconcile_equipment_resources(uuid)','execute') result`, [role]), false);
  }

  const blade = await add(mage, 3, { id: definition.id });
  const backup = await add(ranger, 3, { id: definition.id });
  const separate = await add(other, 3, { name: definition.name, mods: { accuracy: 1 } });
  assert.equal(separate.independent, true);
  assert.deepEqual((await instance(blade.id)).effects, effects);
  await assert.rejects(rpc("select public.update_inventory_item_state($1,$2,'{\"modifiers\":{\"effects\":[]}}') result", [player, blade.id]), /Dungeon Master/i);
  assert.equal((await stats(mage)).intelligence, 23);
  await equip(blade.id, 'weapon');
  const mageStats = await stats(mage);
  assert.deepEqual(mageStats, (await ledger(mage)).effectiveStats);
  assert.equal(mageStats.intelligence, 30);  // 23 + 2 + 23 * 0.20, rounded once.
  assert.equal(mageStats.accuracy, 6);
  assert.equal(mageStats.vitality, -3);
  assert.equal(mageStats.strength, -5);      // -4.5 rounds away from zero.
  assert.equal(mageStats.stealth, -2);       // -1.5 also rounds away from zero.
  assert.equal(mageStats.perception, 8);
  assert.equal(mageStats.alchemy, 1);
  assert.equal(mageStats.health, 125);
  assert.equal(mageStats.mana, 60);
  assert.equal((await persisted(mage)).current_hp, 60);
  assert.equal((await persisted(mage)).current_mana, 20);
  assert.equal((await ledger(mage)).maxHp, baseline.max_hp);

  await equip(backup.id, 'weapon');
  await equip(separate.id, 'weapon');
  assert.equal((await stats(ranger)).intelligence, 26); // universal +5% only
  assert.equal((await stats(ranger)).accuracy, 9);
  assert.equal((await stats(ranger)).vitality, 2);
  assert.equal((await stats(other)).accuracy, 5);      // same name, independent stats
  assert.equal(await result("select public.character_battle_attribute($1,'alchemy') result", [mage]), 1);

  await query(`update public.inventory_items set modifiers='{"accuracy":1}', enhancement_count=1,
    material='Mythril' where id=$1`, [blade.id]);
  await query("update public.inventory_items set enchantment='Legacy Spell' where id=$1", [backup.id]);
  assert.equal((await stats(mage)).accuracy, 7);
  const changedEffects = effects.map(entry => entry.stat === 'perception' ? { ...entry, value: -20 } : entry);
  const updated = await save({ expectedRevision: definition.revision, defaultModifiers: { intelligence: 2, accuracy: 3, effects: changedEffects } }, definition.id);
  assert.equal((await stats(mage)).accuracy, 8);
  assert.equal((await stats(mage)).perception, 7);
  assert.equal((await stats(ranger)).accuracy, 10);
  assert.equal((await stats(ranger)).perception, 7);
  assert.equal((await stats(other)).accuracy, 5);
  assert.equal((await stats(other)).perception, 9);
  assert.equal((await instance(blade.id)).enhancementCount, 1);
  assert.equal((await instance(backup.id)).enchantment, 'Legacy Spell');
  assert.equal(updated.id, definition.id);

  const ring = await add(mage, 4, { name: 'Banded Ring', type: 'accessory', mods: { effects: [flat('accuracy', 2), pct('health', -10), pct('intelligence', 5)] } });
  const belt = await add(mage, 5, { name: 'Steel Belt', type: 'accessory', mods: { effects: [flat('accuracy', -1), flat('vitality', 2)] } });
  const armor = await add(mage, 6, { name: 'Leather Testing Coat', type: 'armor', mods: { armor: 2, effects: [pct('defense', 50)] } });
  await equip(ring.id, 'accessory-1');
  await equip(belt.id, 'accessory-2');
  await equip(armor.id, 'armor');
  assert.equal((await stats(mage)).accuracy, 9);
  assert.equal((await stats(mage)).intelligence, 31);
  assert.equal((await stats(mage)).health, 115);
  assert.equal((await stats(mage)).vitality, -1);
  const armorLabel = await result("select armor result from public.class_templates where class_key='mage'");
  const armorBase = armorLabel.toLowerCase().includes('heavy') ? 13 : armorLabel.toLowerCase().includes('medium') ? 10 : armorLabel.toLowerCase().includes('light') ? 7 : 0;
  assert.equal((await stats(mage)).defense, Math.round((armorBase + 2) * 1.5 - 3 + 2));
  const inventoryView = await rpc('select public.get_character_inventory($1,$2) result', [player, mage]);
  assert.deepEqual(inventoryView.equipmentState.effectiveStats, await stats(mage));

  const spellBook = await add(ranger, 11, { name: 'Peaceful Restoration Spell Book', type: 'spell book' });
  await query('update public.characters set current_mana=50 where id=$1', [ranger]);
  const spell = await rpc('select public.use_spell_book_item($1,$2,$3,$4,1,false) result', [player, ranger, spellBook.id, mage]);
  assert.equal(spell.targetCurrentHp, 115);
  assert.equal(spell.targetCurrentMana, 45);
  assert.equal(spell.currentMana, 10);  // existing 40-mana cost

  const battle = await result("insert into public.battles(created_by) select id from public.profiles where role='dm' returning id result");
  const combatant = await result('insert into public.combatants(battle_id,character_id,current_hp,current_mana) values($1,$2,110,50) returning id result', [battle, mage]);
  const warmed = await rpc("select public.update_combatant_statuses($1,$2,'start-turn') result", [dm, combatant]);
  assert.equal(warmed.combatant.currentHp, 115);       // +10 recovery, capped at 115
  assert.equal(warmed.combatant.currentMana, 60);     // +10 mana, capped at 60
  await query('update public.combatants set current_hp=120 where id=$1', [combatant]);
  await rpc("select public.update_combatant_statuses($1,$2,'add','burning') result", [dm, combatant]);
  const burned = await rpc("select public.update_combatant_statuses($1,$2,'start-turn') result", [dm, combatant]);
  assert.equal(burned.combatant.currentHp, 105);      // no regeneration while burning
  const potion = await add(mage, 12, { name: 'Lesser Healing Potion', type: 'potion' });
  await rpc('select public.consume_inventory_potion($1,$2,false) result', [player, potion.id]);
  assert.equal((await persisted(mage)).current_hp, 115); // heals beyond the raw base cap

  const replacement = await add(mage, 7, { name: 'Heating Blade', mods: { effects: [flat('health', 40), flat('mana', 25)] } });
  await equip(replacement.id, 'weapon');
  assert.equal((await stats(mage)).health, 130);
  assert.equal((await persisted(mage)).current_hp, 115); // neither heals nor clips during swap
  assert.equal((await instance(blade.id)).loadoutSlot, null);
  await equip(replacement.id, null);
  assert.equal((await stats(mage)).health, 90);
  assert.equal((await persisted(mage)).current_hp, 90);
  assert.equal((await persisted(mage)).current_mana, 50);
  assert.equal(await result('select current_hp result from public.combatants where id=$1', [combatant]), 90);
  for (let cycle = 0; cycle < 3; cycle += 1) {
    await equip(replacement.id, 'weapon');
    assert.equal((await stats(mage)).health, 130);
    assert.equal((await persisted(mage)).current_hp, 90);
    await equip(replacement.id, null);
  }
  assert.equal((await persisted(mage)).max_hp, baseline.max_hp);
  assert.equal((await persisted(mage)).max_mana, baseline.max_mana);
  assert.deepEqual((await persisted(mage)).attributes, baseline.attributes);

  await equip(blade.id, 'weapon');
  await rpc(`select public.update_campaign_character($1,$2,'{"classKey":"ranger"}') result`, [dm, mage]);
  assert.equal((await stats(mage)).intelligence, 27);
  assert.equal((await stats(mage)).accuracy, 12);
  await equip(blade.id, null);
  await rpc('select public.gift_inventory_item($1,$2,$3,1) result', [player, blade.id, other]);
  assert.equal((await instance(blade.id)).characterId, other);
  assert.equal((await stats(mage)).accuracy, 5);
  await equip(blade.id, 'weapon');
  assert.equal((await stats(other)).accuracy, 8);
  assert.equal((await instance(blade.id)).enhancementCount, 1);

  const inventory = await result('select jsonb_agg(to_jsonb(i) order by id) result from public.inventory_items i');
  await install();
  assert.deepEqual(await result('select jsonb_agg(to_jsonb(i) order by id) result from public.inventory_items i'), inventory);
  assert.deepEqual(await result("select jsonb_agg(to_jsonb(i) order by id) result from public.loot_items i"), loot);
});

test('Hearthstone grants once to a real home, and flat household stats follow ownership', async t => {
  const db = new PGlite({ extensions: { citext, pgcrypto } });
  t.after(() => db.close());
  const rows = async (sql, args) => (await db.query(sql, args)).rows;
  const result = async (sql, args) => (await rows(sql, args))[0]?.result;
  const section = (part, name) => script(part).split(`-- ${name}_BEGIN`)[1].split(`-- ${name}_END`)[0];
  const grant = section(2, 'HEARTHSTONE_INSTALL');
  const rpc = async (sql, args) => {
    await db.exec('set role anon');
    try { return await result(sql, args); } finally { await db.exec('reset role'); }
  };
  await db.exec('create role anon; create role authenticated; create schema extensions; create extension pgcrypto with schema extensions; set check_function_bodies=off');
  await db.exec(script(1));
  await db.exec(script(2));
  await db.exec('set check_function_bodies=on');
  const owner = 'household-owner', outsider = 'household-other';
  const characterRows = await rows(`
    with accounts as (
      insert into public.profiles(username,display_name,password_hash,role) values
        ($1,'Owner',repeat('p',30),'player'), ($2,'Outsider',repeat('o',30),'player')
      returning id,username
    ), sessions as (
      insert into public.app_sessions(profile_id,token_hash)
      select id,encode(extensions.digest(username::text,'sha256'),'hex') from accounts
    )
    insert into public.characters(name,owner_user_id,inventory_slots,attributes,location_city_key,location_name)
    select fixture.name, accounts.id,8,'{"strength":1,"intelligence":4}',nullif(fixture.city,'wild'),fixture.city
    from accounts join (values ($1,'Rylas the Luminarch','calostrynn'), ($1,'Remote ally','wild'), ($2,'Other player','calostrynn'))
      fixture(username,name,city) on fixture.username=accounts.username
    order by fixture.name desc returning id,name,owner_user_id`, [owner, outsider]);
  const find = name => characterRows.find(c => c.name === name);
  const rylas = find('Rylas the Luminarch'), ally = find('Remote ally'), other = find('Other player');
  const makeHome = (owner, name, capacity, main = false) => result(`
    insert into public.storage_properties(owner_user_id,property_kind,city_key,property_name,capacity,is_main)
    values($1,'house','calostrynn',$2,$3,$4) returning id result`, [owner, name, capacity, main]);
  const home = await makeHome(rylas.owner_user_id, 'Rylas house', 1, true);
  const otherHome = await makeHome(other.owner_user_id, 'Other house', 3);
  const filler = await result(`insert into public.inventory_items(property_id,item_name,item_type,quantity,slot_index)
    values($1,'Rope','tool',1,0) returning id result`, [home]);
  const snapshot = () => result('select jsonb_agg(to_jsonb(i) order by id) result from public.inventory_items i');
  const beforeFailure = await snapshot();
  await assert.rejects(db.exec(grant), /no existing house or active Wagon Home with an open slot/);
  assert.deepEqual(await snapshot(), beforeFailure);
  assert.equal(await result(`select count(*)::int result from public.app_data_repairs where repair_key like 'hearthstone%rylas-grant%'`), 0);
  const makeWagon = () => result(`insert into public.inventory_items(character_id,item_name,item_type,quantity,slot_index,is_storage,storage_active,storage_capacity)
    values($1,'Wagon Home','storage',1,0,true,true,8) returning id result`, [rylas.id]);
  await db.exec('begin');
  try {
    const wagon = await makeWagon();
    await db.exec(grant);
    const mobile = await rpc("select public.get_player_homes($1,$2,$3,'mobile',$4) result", [owner,rylas.owner_user_id,wagon,rylas.id]);
    assert.equal(mobile.items.filter(entry => entry.name === 'Hearthstone of Might and Wisdom').length, 1);
    assert.equal(mobile.items[0].parentItemId, wagon);
  } finally {
    await db.exec('rollback');
  }
  await db.query('update public.storage_properties set capacity=3 where id=$1', [home]);

  await db.query(`insert into public.inventory_items(character_id,item_name,item_type,quantity,loadout_slot,slot_index,modifiers)
    values($1,'Practice blade','weapon',1,'weapon',0,'{"strength":2,"effects":[{"stat":"intelligence","mode":"percent","value":50}]}')`, [rylas.id]);
  const stats = id => result('select public.character_effective_stats(c) result from public.characters c where c.id=$1', [id]);
  const pair = s => [s.strength, s.intelligence];
  const expectStats = async expected => {
    assert.deepEqual(await Promise.all([rylas, ally, other].map(async c => pair(await stats(c.id)))), expected);
  };
  await expectStats([[3, 6], [1, 4], [1, 4]]);
  const before = await snapshot();
  const beforeHomes = await rows('select * from public.storage_properties order by id');
  const beforeBase = await rows('select id,attributes from public.characters order by id');
  await db.exec(`begin; ${section(1, 'HOUSEHOLD_STATS')} ${grant} commit;`);
  const stone = await result(`select public.catalog_record_to_json(c) result from public.item_catalog c
    where c.item_key='hearthstone-of-might-and-wisdom'`);
  assert.deepEqual([stone.name, stone.type, stone.rarity, stone.stackable], ['Hearthstone of Might and Wisdom','misc','Legendary',false]);
  assert.match(stone.notes, /An ancient hearthstone/);
  assert.match(stone.properties[0], /\+3 Strength and \+3 Intelligence/);
  const items = await snapshot();
  const placed = items.filter(i => i.item_catalog_id === stone.id);
  assert.equal(placed.length, 1);
  const [item] = placed;
  assert.deepEqual([item.property_id, item.character_id, item.parent_item_id, item.quantity, item.slot_index], [home,null,null,1,1]);
  assert.deepEqual(items.filter(i => i.id !== item.id), before);
  assert.deepEqual(await rows('select * from public.storage_properties order by id'), beforeHomes);
  assert.deepEqual(await rows('select id,attributes from public.characters order by id'), beforeBase);
  assert.equal(await result('select count(*)::int result from public.loot_items where item_name=$1', [stone.name]), 0);
  await expectStats([[6, 9], [4, 7], [1, 4]]);
  assert.equal(await result("select public.character_battle_attribute($1,'intelligence') result", [ally.id]), 7);
  const receiptSql = readFileSync(new URL('../docs/hearthstone-release.md', import.meta.url), 'utf8')
    .split(/```sql\r?\n/)[1].split('```')[0];
  const receipt = await rows(receiptSql);
  assert.equal(receipt.length, 2);
  assert(receipt.every(entry => Number(entry.copies) === 1 && entry.house === 'Rylas house'
    && entry.household_strength === 3 && entry.household_intelligence === 3));
  const ledger = await rpc('select public.get_character_ledger($1) result', [owner]);
  assert.deepEqual(pair(ledger.characters.find(entry => entry.id === ally.id).effectiveStats), [4,7]);
  const house = await rpc("select public.get_player_homes($1,$2,$3,'static',$4) result", [owner, rylas.owner_user_id, home, rylas.id]);
  assert(house.items.some(entry => entry.id === item.id && entry.catalogItemId === stone.id));
  assert(house.items.some(entry => entry.id === filler));
  const inventory = await rpc('select public.get_character_inventory($1,$2) result', [owner, rylas.id]);
  assert(!inventory.items.some(entry => entry.id === item.id));

  await db.exec(grant);
  assert.deepEqual(await snapshot(), items);
  const duplicate = await result(`insert into public.inventory_items(property_id,item_catalog_id,item_name,item_type,rarity,quantity,slot_index)
    values($1,$2,$3,'misc','Legendary',1,2) returning id result`, [home,stone.id,stone.name]);
  await expectStats([[6, 9], [4, 7], [1, 4]]);
  await db.query('delete from public.inventory_items where id=$1', [duplicate]);
  await rpc('select public.move_home_item_to_inventory($1,$2,$3,$3) result', [owner,item.id,rylas.id]);
  await expectStats([[3, 6], [1, 4], [1, 4]]);
  await db.exec(grant);
  await expectStats([[3, 6], [1, 4], [1, 4]]);

  const wagon = await makeWagon();
  await rpc("select public.move_inventory_item_to_home($1,$2,$3,$4,'mobile',null,null) result", [owner,item.id,rylas.id,wagon]);
  await expectStats([[6, 9], [4, 7], [1, 4]]);
  const mobile = await rpc("select public.get_player_homes($1,$2,$3,'mobile',$4) result", [owner,rylas.owner_user_id,wagon,rylas.id]);
  assert(mobile.items.some(entry => entry.id === item.id));
  await rpc('select public.move_home_item_to_inventory($1,$2,$3,$3) result', [owner,item.id,rylas.id]);
  await rpc('select public.gift_inventory_item($1,$2,$3,1) result', [owner,item.id,other.id]);
  await expectStats([[3, 6], [1, 4], [1, 4]]);
  await rpc("select public.move_inventory_item_to_home($1,$2,$3,$4,'static',null,null) result", [outsider,item.id,other.id,otherHome]);
  await expectStats([[3, 6], [1, 4], [4, 7]]);
  assert.deepEqual(await rows('select id,attributes from public.characters order by id'), beforeBase);
  assert.equal(await result("select has_function_privilege('anon','public.household_stat_bonuses(uuid)','execute') result"), false);
  assert.equal(await result("select has_table_privilege('anon','public.household_item_effects','select') result"), false);
});
