import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { citext } from '@electric-sql/pglite/contrib/citext';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';

const runner = (part) => readFileSync(new URL(`../supabase/RUN_THIS_IN_SUPABASE_PART_${part}.sql`, import.meta.url), 'utf8');
const parts = [runner(1), runner(2)];
const dm = 'catalog-test-dm-token';
const player = 'catalog-test-player-token';

test('Phase 2 through the deployed SQL entry points', async (t) => {
  const db = new PGlite({ extensions: { citext, pgcrypto } });
  t.after(() => db.close());
  const query = async (sql, params = []) => (await db.query(sql, params)).rows;
  const result = async (sql, params) => (await query(sql, params))[0]?.result;
  const install = async () => {
    // Part 1 declares legacy shop functions whose dependent spell tables are in Part 2.
    await db.exec('set check_function_bodies=off');
    for (const source of parts) await db.exec(source);
    await db.exec('set check_function_bodies=on');
  };
  const asAnon = async (action) => {
    await db.exec('set role anon');
    try { return await action(); } finally { await db.exec('reset role'); }
  };
  const save = (token, item, source, fields) =>
    asAnon(() => result('select public.save_item_catalog_definition($1,$2,$3,$4::jsonb) result',
      [token, item, source, JSON.stringify(fields)]));
  const grant = (token, character, slot, item, name, quantity, independent = false) =>
    asAnon(() => result(`select public.add_character_inventory_item($1,$2,null,$3,$4,'material','Common',$5,
      p_catalog_item_id=>$6,p_independent=>$7) result`, [token, character, slot, name, quantity, item, independent]));
  const readItem = (id) => result('select public.inventory_item_record_to_json(i) result from public.inventory_items i where i.id=$1', [id]);
  const snapshot = (table, key = 'id', ignored = '') => result(`select coalesce(jsonb_agg(to_jsonb(t)-$1::text order by t.${key}),'[]') result from public.${table} t`, [ignored]);

  await db.exec('create role anon; create role authenticated; create schema extensions; create extension pgcrypto with schema extensions');
  await install();
  const fixtures = await query(`with identities as (
    insert into public.profiles(username,display_name,password_hash,role) values
      ('catalogdm','Catalog DM',repeat('d',30),'dm'),('catalogplayer','Catalog Player',repeat('p',30),'player')
    returning id, role
  ), sessions as (
    insert into public.app_sessions(profile_id,token_hash)
      select id,encode(extensions.digest(case when role='dm' then $1::text else $2::text end,'sha256'),'hex') from identities
  )
  insert into public.characters(name,owner_user_id,inventory_slots,location_name,location_city_key)
    select names.name,i.id,24,'Calostrynn','calostrynn' from identities i cross join (values ('Catalog Test Owner'),('Catalog Test Ally')) names(name)
    where role='player' returning id,name`, [dm, player]);
  const first = fixtures.find((row) => row.name.endsWith('Owner')).id;
  const second = fixtures.find((row) => row.name.endsWith('Ally')).id;
  const initialLoot = await snapshot('loot_items');
  const settings = () => result('select jsonb_agg(to_jsonb(s)) result from public.loot_workbook_settings s');
  const initialSettings = await settings();
  const bowCost = () => result("select scale_quantity::text result from public.material_conversion_recipes where recipe_key = 'dragonscale-bow'");
  assert.equal(await bowCost(), '1.0');

  const permissions = await query(`select role,
    has_table_privilege(role,'public.item_catalog','INSERT') as catalog_insert,
    has_table_privilege(role,'public.item_catalog','UPDATE') as catalog_update,
    has_table_privilege(role,'public.item_catalog','DELETE') as catalog_delete,
    has_function_privilege(role,'public.profile_from_campaign_session(text)','EXECUTE') as session_profile,
    has_function_privilege(role,'public.require_dm_profile(text)','EXECUTE') as dm_profile,
    has_function_privilege(role,'public.assert_inventory_access(public.profiles,uuid,boolean)','EXECUTE') as inventory_access_helper,
    has_function_privilege(role,'public.transfer_trade_inventory_item(uuid,uuid,uuid,numeric)','EXECUTE') as item_transfer,
    has_function_privilege(role,'public.credit_character_wallet_value(uuid,text,integer)','EXECUTE') as wallet_credit,
    has_function_privilege(role,'public.grant_material_conversion_item(uuid,text,text,public.item_rarity,numeric,text,jsonb,boolean)','EXECUTE') as forging_grant
    from unnest(array['anon','authenticated']) as role`);
  for (const { role, ...grants } of permissions) assert.ok(Object.values(grants).every((value) => !value), role);
  assert.equal(await result("select relrowsecurity result from pg_class where oid='public.item_catalog'::regclass"), true);
  await assert.rejects(asAnon(() => result('select public.get_update_assets($1) result', [player])), /Dungeon Master/i);
  await assert.rejects(save(player, null, null, { name: 'Forbidden' }), /Dungeon Master/i);
  await assert.rejects(save('unknown', null, null, { name: 'Forbidden' }), /session|Dungeon Master/i);

  const fields = {
    name: 'Ruby Ledger Seal', type: 'weapon', rarity: 'Ascendant', notes: 'Original lore.',
    material: 'Mythril', stackable: false, properties: ['Hallmark'], visualIcon: 'weapon',
    defaultModifiers: { strength: 2 }, canBeEnhanced: true, canBeEnchanted: true
  };
  const definition = await save(dm, null, null, fields);
  assert.equal(definition.rarity, 'Ascendant');
  assert.deepEqual(await result("select to_jsonb(enum_range(null::public.item_rarity)) result"),
    ['Common', 'Uncommon', 'Rare', 'Epic', 'Legendary', 'Ascendant', 'Mythical']);
  await assert.rejects(grant(player, first, 4, definition.id, 'Ignored', 1), /Dungeon Master/i);
  await assert.rejects(save(player, definition.id, null, { active: false, expectedRevision: definition.revision }), /Dungeon Master/i);
  await assert.rejects(save(dm, null, null, { name: 'Invalid', defaultModifiers: { strength: 0.5 } }), /whole-number/i);

  const linked = await grant(dm, first, 4, definition.id, 'Ignored', 1);
  const oneOff = await grant(dm, first, 5, null, fields.name, 1, true);
  assert.equal(linked.catalogItemId, definition.id);
  assert.equal(linked.name, fields.name);
  assert.equal(oneOff.independent, true);
  assert.equal(oneOff.rarity, 'Common');
  await query("update public.inventory_items set modifiers='{\"strength\":1}', enhancement_count=1, enchantment='Existing enchantment', loadout_slot='weapon' where id=$1", [linked.id]);

  const changed = await save(dm, definition.id, null, {
    name: 'Ruby Oath Seal', notes: 'Revised lore.', defaultModifiers: { strength: 4 }, expectedRevision: definition.revision
  });
  await assert.rejects(save(dm, definition.id, null, { name: 'Stale', expectedRevision: definition.revision }), /changed/i);
  await assert.rejects(save(dm, definition.id, null, { type: 'pet', canBeEnhanced: false, canBeEnchanted: false, expectedRevision: changed.revision }), /owned copies/i);
  const rendered = await readItem(linked.id);
  assert.equal(rendered.name, changed.name);
  assert.equal(rendered.itemDescription, 'Revised lore.');
  assert.equal(rendered.modifiers.strength, 5);
  assert.equal(rendered.enhancementCount, 1);
  assert.equal(rendered.enchantment, 'Existing enchantment');
  assert.equal(rendered.loadoutSlot, 'weapon');
  assert.equal(rendered.characterId, first);
  assert.equal(rendered.quantity, 1);
  assert.equal(rendered.visualIcon, 'weapon');
  assert.equal((await readItem(oneOff.id)).name, fields.name);

  const copy = await save(dm, null, definition.id, { name: 'Duplicate Seal', expectedRevision: changed.revision });
  assert.notEqual(copy.id, definition.id);
  assert.notEqual(copy.key, definition.key);
  assert.deepEqual(copy.defaultModifiers, changed.defaultModifiers);
  assert.equal((await readItem(linked.id)).catalogItemId, definition.id);
  const archived = await save(dm, definition.id, null, { active: false, expectedRevision: changed.revision });
  assert.equal(archived.active, false);
  await assert.rejects(grant(dm, first, 7, definition.id, 'Ignored', 1), /active inventory item from the catalog/i);
  assert.deepEqual(await readItem(linked.id), rendered);

  const material = await save(dm, null, null, { name: 'Test Split Ore', type: 'ore', quantityStep: 0.5 });
  const stack = await grant(dm, first, 6, material.id, 'Ignored', 2);
  await asAnon(() => result('select public.split_inventory_item_stack($1,$2,0.5,false) result', [player, stack.id]));
  assert.deepEqual((await query("select quantity::text from public.inventory_items where item_catalog_id=$1 order by quantity", [material.id])).map((row) => Number(row.quantity)), [0.5, 1.5]);
  await asAnon(() => result('select public.gift_inventory_item($1,$2,$3,0.5) result', [player, stack.id, second]));
  const gifted = await query('select item_catalog_id,quantity::text from public.inventory_items where character_id=$1', [second]);
  assert.deepEqual(gifted.map((row) => [row.item_catalog_id, Number(row.quantity)]), [[material.id, 0.5]]);
  await asAnon(() => result('select public.gift_inventory_item($1,$2,$3,1) result', [player, oneOff.id, second]));
  assert.equal((await readItem(oneOff.id)).independent, true);
  assert.equal((await readItem(oneOff.id)).characterId, second);

  const vendor = await result(`insert into public.shop_vendors(city_key,vendor_key,name,payout_character_id,blueprint_type,is_custom)
    values ('calostrynn','catalog-stock-test','Catalog Test Shop',$1,'market',true) returning id result`, [first]);
  await query("insert into public.shop_sections(vendor_id,section_key,section_name) values ($1,'wares','Wares')", [vendor]);
  await query(`insert into public.market_products(vendor_id,product_key,item_name,item_type,stock_quantity,shop_section,catalog_item_key)
    values ($1,'catalog-model','Test Split Ore','ore',0,'Wares',$2)`, [vendor, material.key]);
  await asAnon(() => result("select public.stock_shop_from_inventory($1,$2,$3,0.5,10,'Wares') result", [player, vendor, stack.id]));
  const stocked = await query("select id,stocked_catalog_item_id,quantity_step::text from public.market_products where vendor_id=$1 and product_key<>'catalog-model'", [vendor]);
  assert.deepEqual(stocked.map((r) => [r.stocked_catalog_item_id, Number(r.quantity_step)]), [[material.id, 0.5]]);
  await asAnon(() => result('select public.purchase_market_product($1,$2,$3,0.5) result', [player, second, stocked[0].id]));
  assert.equal(Number(await result('select sum(quantity)::text result from public.inventory_items where character_id=$1 and item_catalog_id=$2', [second, material.id])), 1);
  const trade = await asAnon(() => result(`select public.create_trade_offer(
    $1,$2,$3,p_offered_items=>$4::jsonb,p_requested_items=>$5::jsonb) result`,
    [player, first, second, JSON.stringify([{ itemId: stack.id, quantity: 0.5 }]), JSON.stringify([{ itemId: oneOff.id, quantity: 1 }])]));
  await asAnon(() => result("select public.update_trade_offer_status($1,$2,'accepted') result", [player, trade.id]));
  assert.equal(Number(await result('select sum(quantity)::text result from public.inventory_items where character_id=$1 and item_catalog_id=$2', [second, material.id])), 1.5);
  assert.equal((await readItem(oneOff.id)).characterId, first);
  assert.equal(await result("select to_regprocedure('public.update_loot_item_asset(text,uuid,jsonb)') result"), null);
  assert.equal(await result("select to_regprocedure('public.import_loot_items(text,jsonb)') result"), null);

  const petDefinition = await save(dm, null, null, { name: 'Catalog Trail Horse', type: 'pet', stackable: false });
  const stable = await result(`insert into public.storage_properties (owner_user_id,property_kind,city_key,property_name,capacity)
    select owner_user_id,'stable','calostrynn','Private Test Stable',3 from public.characters where id=$1 returning id result`, [first]);
  const animal = await grant(dm, first, 9, petDefinition.id, 'Ignored', 1);
  assert.equal(animal.propertyId, stable);
  assert.equal(animal.catalogItemId, petDefinition.id);
  await query("update public.inventory_items set display_name='Saffron' where id=$1", [animal.id]);
  const commercialStable = await result(`insert into public.shop_vendors(city_key,vendor_key,name,blueprint_type,is_custom)
    values ('calostrynn','catalog-board-test','Catalog Boarding','stable',true) returning id result`);
  await query("insert into public.shop_sections(vendor_id,section_key,section_name,section_type,slot_count) values ($1,'pens','Pens','holding',3)", [commercialStable]);
  await asAnon(() => result('select public.board_pet_at_stable($1,$2,$3,$4) result', [player, commercialStable, animal.id, first]));
  const held = await result('select id result from public.market_products where boarded_item_id=$1', [animal.id]);
  assert.ok(held);
  await asAnon(() => result('select public.retrieve_boarded_stable_pet($1,$2,$3) result', [player, held, second]));
  assert.equal((await readItem(animal.id)).displayName, 'Saffron');
  assert.equal((await readItem(animal.id)).catalogItemId, petDefinition.id);
  assert.equal((await readItem(animal.id)).propertyId, stable);

  const definitions = await snapshot('item_catalog');
  const inventory = await snapshot('inventory_items');
  const recipes = await snapshot('material_conversion_recipes', 'recipe_key', 'updated_at');
  await db.exec(`update public.material_conversion_recipes set scale_quantity=2 where recipe_key='dragonscale-bow';
    delete from public.app_data_repairs where repair_key='dragonscale-bow-one-scale-v1'`);
  await install();
  await install();
  assert.equal(await bowCost(), '1.0');
  assert.deepEqual(await snapshot('material_conversion_recipes', 'recipe_key', 'updated_at'), recipes);
  assert.deepEqual(await snapshot('item_catalog'), definitions);
  assert.deepEqual(await snapshot('inventory_items'), inventory);
  assert.deepEqual(await snapshot('loot_items'), initialLoot);
  assert.deepEqual(await settings(), initialSettings);
  assert.equal(+(await result("select count(*) result from public.loot_items where rarity::text='Ascendant' or item_name in ('Ruby Oath Seal','Duplicate Seal')")), 0);
});
