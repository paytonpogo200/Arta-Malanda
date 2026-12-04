import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { citext } from '@electric-sql/pglite/contrib/citext';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import sharp from 'sharp';

test('real SQL preserves portrait ownership, party travel atomicity, and initiative across refreshes', async t => {
  const db = new PGlite({ extensions: { citext, pgcrypto } });
  t.after(() => db.close());
  await db.exec('create role anon; create role authenticated; create schema extensions; create extension pgcrypto with schema extensions; set check_function_bodies=off');
  for (const part of [1,2]) {
    await db.exec(readFileSync(new URL(`../supabase/RUN_THIS_IN_SUPABASE_PART_${part}.sql`, import.meta.url), 'utf8'));
  }
  await db.exec('set check_function_bodies=on');
  const query = async (sql, values = []) => (await db.query(sql, values)).rows;
  const scalar = async (sql, values) => (await query(sql, values))[0]?.value;
  const rpc = async (sql, values) => {
    await db.exec('set role anon');
    try { return await scalar(sql, values); } finally { await db.exec('reset role'); }
  };
  const [dm, player, outsider] = ['qoldm','qolowner','qoloutsider'];
  const fixtures = await query(`with profiles as (
    insert into public.profiles(username,display_name,password_hash,role)
    values($1,'DM',repeat('a',30),'dm'),($2,'Owner',repeat('a',30),'player'),($3,'Other',repeat('a',30),'player')
    returning id,username
  ), sessions as (
    insert into public.app_sessions(profile_id,token_hash)
    select id,encode(extensions.digest(username::text,'sha256'),'hex') from profiles
  )
  insert into public.characters(name,owner_user_id,inventory_slots,location_name,location_city_key,max_hp,current_hp)
  select fixture.name,profiles.id,12,'Calostrynn','calostrynn',100,100
  from profiles join (values ($1,'DM Tester'),($2,'Rylas'),($2,'Mage'),($3,'Ranger'),($3,'Goblin')) fixture(username,name)
    on fixture.username = profiles.username
  returning id,name`, [dm,player,outsider]);
  const id = name => fixtures.find(character => character.name === name).id;
  const rylas = id('Rylas'), mage = id('Mage'), ranger = id('Ranger'), goblin = id('Goblin');

  await t.test('portraits are validated, replaceable, removable and use the same saved avatar', async () => {
    const make = async background => (await sharp({ create: { width:384,height:384,channels:3,background } }).webp({ quality:85 }).toBuffer()).toString('base64');
    const save = (token, character, image) => rpc('select public.save_character_portrait($1,$2,$3) value',[token,character,image]);
    const view = (token, character, revision) => rpc('select public.get_character_portrait($1,$2,$3) value',[token,character,revision]);
    const red = await make('#771122'), green = await make('#225544');
    await assert.rejects(save(outsider,rylas,red),/character you manage/);
    const first = await save(player,rylas,red);
    assert.equal(await view(outsider,rylas,first.portraitRevision),red);
    assert.equal(await view('invalid',rylas,first.portraitRevision),null);
    await assert.rejects(save(player,rylas,'not an image'),/base64|optimized portrait/);
    assert.equal(await view(player,rylas,first.portraitRevision),red);
    const second = await save(dm,rylas,green);
    assert.notEqual(second.portraitRevision,first.portraitRevision);
    assert.equal(await view(player,rylas,first.portraitRevision),null);
    assert.equal(await view(player,rylas,second.portraitRevision),green);
    assert.equal((await save(player,rylas,null)).portraitRevision,null);
    assert.equal(await view(player,rylas,second.portraitRevision),null);
    assert.equal(await scalar("select has_table_privilege('anon','public.character_portraits','SELECT') value"),false);
  });

  await t.test('party travel updates selected eligible characters only', async () => {
    const travel = (token, ids, destination) => rpc('select public.travel_campaign_party($1,$2,$3) value',[token,ids,destination]);
    await assert.rejects(travel(player,[rylas],'wild'),/Dungeon Master/);
    await assert.rejects(travel(dm,[rylas,id('DM Tester')],'wild'),/DM Tester/);
    await assert.rejects(travel(dm,[rylas],'no-such-city'),/discovered city/);
    assert.equal(await scalar('select location_city_key value from public.characters where id=$1',[rylas]),'calostrynn');
    assert.equal(await travel(dm,[rylas,mage],'wild'),2);
    assert.equal(await scalar('select location_name value from public.characters where id=$1',[rylas]),'Wild');
    assert.equal(await scalar('select location_city_key value from public.characters where id=$1',[mage]),null);
    assert.equal(await scalar('select location_city_key value from public.characters where id=$1',[ranger]),'calostrynn');
    assert.equal(await travel(dm,[rylas,mage],'calostrynn'),2);
  });

  await t.test('turns rotate, split tokens act once, and stale advances cannot take a second turn', async () => {
    const battle = await scalar("insert into public.battles(created_by) select id from public.profiles where username = $1 returning id value",[dm]);
    await query(`insert into public.combatants(battle_id,character_id,initiative,current_hp)
      select $1, fixture.id, fixture.initiative, 100
      from (values($2::uuid,20),($3::uuid,18),($4::uuid,14),($5::uuid,9),($2::uuid,20)) fixture(id,initiative)`,
    [battle,rylas,mage,ranger,goblin]);
    const room = async token => (await rpc('select public.get_battle_room($1) value',[token])).battle;
    const advance = (token, revision, active) => rpc('select public.advance_battle_turn($1,$2,$3,$4) value',[token,battle,revision,active]);
    assert.deepEqual((await room(player)).rosterOrder,[rylas,mage,ranger,goblin]);
    await assert.rejects(advance(player,0,rylas),/Dungeon Master/);
    const first = (await advance(dm,0,rylas)).battle;
    assert.deepEqual(first.rosterOrder,[mage,ranger,goblin,rylas]);
    assert.equal(first.roundNumber,1);
    await assert.rejects(advance(dm,0,rylas),/active turn changed/);
    assert.deepEqual(await room(outsider),first);
    assert.deepEqual((await advance(dm,1,mage)).battle.rosterOrder,[ranger,goblin,rylas,mage]);
    await advance(dm,2,ranger);
    const wrapped = (await advance(dm,3,goblin)).battle;
    assert.equal(wrapped.roundNumber,2);
    assert.deepEqual(wrapped.rosterOrder,[rylas,mage,ranger,goblin]);
    assert.deepEqual((await query('select initiative from public.combatants where battle_id=$1 order by initiative desc',[battle])).map(row=>row.initiative),[20,20,18,14,9]);
    await query('update public.combatants set initiative=19 where battle_id=$1 and character_id=$2',[battle,goblin]);
    assert.deepEqual((await room(dm)).rosterOrder,[rylas,goblin,mage,ranger]);
    await query('update public.combatants set current_hp=0 where battle_id=$1 and character_id=$2',[battle,rylas]);
    assert.equal((await room(dm)).activeCharacterId,goblin);
    await query('delete from public.combatants where battle_id=$1 and character_id=$2',[battle,goblin]);
    assert.equal((await room(dm)).activeCharacterId,mage);
  });

  await t.test('resource adjustments, full reset and battle undo are atomic and DM-only', async () => {
    const room = async () => rpc('select public.get_battle_room($1) value',[dm]);
    const battle = (await room()).battle.id;
    const adjust = (token,mode,ids,health,mana) => rpc('select public.adjust_battle_resources($1,$2,$3,$4,$5,$6) value',[token,battle,ids,mode,health,mana]);
    const undo = (token,action) => rpc('select public.undo_battle_action($1,$2,$3) value',[token,battle,action]);
    const statuses = JSON.stringify([{id:'burn',key:'burning',name:'Burning',kind:'debuff',duration:2}]);
    await query('update public.characters set max_mana = 40 where id=any($1)',[[rylas,mage,goblin]]);
    await query("update public.characters set kind='enemy' where id=$1",[goblin]);
    await query("insert into public.combatants(battle_id,character_id,x,y,current_hp,current_mana) values($1,$2,9,9,3,0)",[battle,goblin]);
    await query('update public.combatants set current_hp=10,statuses=$3::jsonb where battle_id=$1 and character_id=$2',[battle,mage,statuses]);
    const ids = (state, character) => state.combatants.filter(entry => entry.characterId===character);
    const before = await room();
    await assert.rejects(adjust(player,'reset',null,null,null),/Dungeon Master/);
    await assert.rejects(adjust(dm,'adjust',[rylas,id('DM Tester')],5,3),/no longer in this encounter/);
    const enemyOnly = await adjust(dm,'set',[goblin],2,100);
    assert.equal(ids(enemyOnly,goblin)[0].currentHp,2);
    assert.equal(ids(enemyOnly,goblin)[0].currentMana,40);
    assert.deepEqual(ids(enemyOnly,rylas),ids(before,rylas));
    assert.deepEqual((await undo(dm,enemyOnly.battle.undoId)).combatants,before.combatants);
    const edit = await adjust(dm,'adjust',[rylas,mage],8,5);
    assert.deepEqual(ids(edit,rylas).map(entry=>entry.currentHp),[8,8]);
    assert.equal(ids(edit,mage)[0].currentHp,10);
    assert.equal(ids(edit,goblin)[0].currentHp,3);
    assert.equal(ids(edit,goblin)[0].currentMana,0);
    assert(ids(edit,rylas).every(entry=>entry.currentMana===5));
    assert.equal(edit.battle.undoLabel,'Mass Adjustments');
    await assert.rejects(undo(player,edit.battle.undoId),/Dungeon Master/);
    assert.deepEqual((await undo(dm,edit.battle.undoId)).combatants,before.combatants);
    await assert.rejects(undo(dm,edit.battle.undoId),/no longer the latest/);
    const reset = await adjust(dm,'reset',null,null,null);
    assert.deepEqual(ids(reset,rylas).map(entry=>entry.currentHp),[100,100]);
    assert.equal(ids(reset,mage)[0].currentHp,100);
    assert.equal(ids(reset,goblin)[0].currentHp,100);
    assert.equal(ids(reset,goblin)[0].currentMana,40);
    assert.deepEqual(ids(reset,mage)[0].statuses,ids(before,mage)[0].statuses);
    assert.deepEqual((await undo(dm,reset.battle.undoId)).combatants,before.combatants);
    const mageToken = ids(before,mage)[0].id;
    await rpc("select public.update_combatant_statuses($1,$2,'start-turn',null,null,null) value",[dm,mageToken]);
    const started = await room();
    assert.equal(started.battle.undoLabel,'Start Turn');
    assert.equal(ids(started,mage)[0].currentHp,0);
    assert.deepEqual((await undo(dm,started.battle.undoId)).combatants,before.combatants);
    await rpc("select public.update_combatant_state($1,$2,'{\"x\":6,\"y\":6}'::jsonb) value",[dm,mageToken]);
    const moved = await room();
    assert.equal(moved.battle.undoLabel,'Token move');
    // The old fixture intentionally shares (0,0) with other tokens; a collision must not be restored.
    await assert.rejects(undo(dm,moved.battle.undoId),/original square is no longer open/);
    await rpc("select public.update_combatant_state($1,$2,'{\"x\":7,\"y\":7}'::jsonb) value",[dm,mageToken]);
    const later = await room();
    assert.deepEqual((await undo(dm,later.battle.undoId)).combatants,moved.combatants);
  });

  await t.test('gift notices go only to recipients, and the one-time purge does not touch gifts or inventories', async () => {
    const runner = readFileSync(new URL('../supabase/RUN_THIS_IN_SUPABASE_PART_2.sql', import.meta.url), 'utf8').replaceAll('\r\n', '\n');
    const hotfix = readFileSync(new URL('../supabase/FIX_ITEM_GIFTS_AND_CLEAR_NOTIFICATIONS_ONCE.sql', import.meta.url), 'utf8').replaceAll('\r\n', '\n');
    for (const name of ['notify_item_gift_recipient', 'gift_inventory_item']) {
      const definition = [...runner.matchAll(new RegExp(`create or replace function public\\.${name}\\([\\s\\S]*?\\$\\$;`, 'g'))].at(-1)[0];
      assert(hotfix.includes(definition), `The standalone SQL must match ${name} in Part 2`);
    }
    const grant = (name, slot) => scalar(`insert into public.inventory_items(character_id,item_name,item_type,rarity,slot_index,quantity)
      values($1,$2,'misc','Common',$3,1) returning id value`, [rylas,name,slot]);
    const gift = (actor, item, recipient) => rpc('select public.gift_inventory_item($1,$2,$3,1) value', [actor,item,recipient]);
    const notices = () => query(`select p.username::text as owner,n.title,n.body
      from public.campaign_notifications n left join public.profiles p on p.id=n.recipient_user_id
      where n.source_type='gift' order by n.created_at,n.id`);
    await gift(player, await grant('Travel Journal',0), ranger);
    await gift(dm, await grant('Copper Keepsake',0), ranger);
    await gift(dm, await grant('House Key',0), mage);
    const sent = await notices();
    assert.equal(sent.length,2);
    assert(sent.every(notice=>notice.owner===outsider && notice.title==='Gift received'));
    assert.match(sent.find(notice=>notice.body.includes('Travel Journal')).body,/Rylas sent/);
    const quiet = sent.find(notice=>notice.body.includes('Copper Keepsake')).body;
    assert.match(quiet,/Ranger received/);
    assert.doesNotMatch(quiet,/Rylas|Dungeon Master|\bDM\b/);
    await db.exec(`insert into public.campaign_notifications(title,read_at) values('Read notice',now()),('Unread notice',null)`);
    const inventory = () => scalar('select jsonb_agg(to_jsonb(item) order by id) value from public.inventory_items item');
    const before = await inventory();
    await db.exec(hotfix);
    assert.equal(await scalar('select count(*)::int value from public.campaign_notifications'),0);
    assert.deepEqual(await inventory(),before);
    await gift(dm, await grant('New Keepsake',0), ranger);
    assert.equal((await notices()).length,1);
  });
});
