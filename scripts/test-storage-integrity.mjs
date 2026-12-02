import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { PGlite } from '@electric-sql/pglite';
import { citext } from '@electric-sql/pglite/contrib/citext';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';

const readSql = name => readFileSync(new URL(`../supabase/${name}.sql`, import.meta.url), 'utf8');
const parts = [1, 2].map(part => readSql(`RUN_THIS_IN_SUPABASE_PART_${part}`));
const auditSql = readSql('AUDIT_ADDITIONAL_STORAGE_READ_ONLY');
const member = 'storage-test-owner';
const outsider = 'storage-test-other';
const dm = 'storage-test-dm';

test('storage repair preserves trees, enforces one active kind, and makes recovery withdrawal only', async t => {
  const db = new PGlite({ extensions: { citext, pgcrypto } });
  t.after(() => db.close());
  const query = async (sql, values = []) => (await db.query(sql, values)).rows;
  const scalar = async (sql, values) => (await query(sql, values))[0]?.value;
  const install = async () => {
    for (const part of parts) await db.exec(part);
  };
  const rpc = async (sql, values) => {
    await db.exec('set role anon');
    try { return await scalar(sql, values); }
    finally { await db.exec('reset role'); }
  };
  const inventory = async (token, character) =>
    (await rpc('select public.get_character_inventory($1,$2) value', [token, character])).items;
  const move = (token, item, patch) => rpc('select public.update_inventory_item_state($1,$2,$3::jsonb) value',
    [token, item, JSON.stringify(patch)]);
  const grantStorage = (character, name) => rpc(`select public.add_character_inventory_item(
    $1,$2,null,null,$3,'storage','Common',1,p_is_storage=>true,p_storage_capacity=>10) value`,
  [dm, character, name]);
  const find = id => scalar('select to_jsonb(item) value from public.inventory_items item where id=$1', [id]);
  const audit = async () => (await db.exec(auditSql)).find(result => result.rows.length).rows;

  await db.exec('create role anon; create role authenticated; create schema extensions; create extension pgcrypto with schema extensions; set check_function_bodies=off');
  await install();
  await db.exec('set check_function_bodies=on');
  const characters = await query(`with actors as (
      insert into public.profiles(username,display_name,password_hash,role) values
        ($1,'Storage Owner',repeat('a',30),'player'),($2,'Other Player',repeat('a',30),'player'),($3,'Dungeon Master',repeat('a',30),'dm')
      returning id,username
    ), sessions as (
      insert into public.app_sessions(profile_id,token_hash)
      select id,encode(extensions.digest(username::text,'sha256'),'hex') from actors
    )
    insert into public.characters(name,owner_user_id,inventory_slots,location_name,location_city_key)
    select fixtures.name,actors.id,fixtures.capacity,'Calostrynn','calostrynn' from actors
    join (values ($1,'Rylas test fixture',16),($1,'Full inventory',1),($2,'Other owner',4),($2,'No base slots',0))
      fixtures(username,name,capacity) on fixtures.username=actors.username
    returning id,name,owner_user_id`, [member, outsider, dm]);
  const [rylas, full, other, noBaseSlots] = ['Rylas test fixture', 'Full inventory', 'Other owner', 'No base slots']
    .map(name => characters.find(character => character.name === name));

  // Recreate the inconsistent assignments that an older installation permitted.
  await db.exec(`drop index public.inventory_character_active_storage_kind_unique;
    alter table public.inventory_items disable trigger protect_recovery_storage_trigger;
    alter table public.inventory_items disable trigger reconcile_additional_storage_trigger`);
  const container = (character, name, slot, active, time, capacity = 6) => scalar(`
    insert into public.inventory_items(character_id,item_name,display_name,item_type,rarity,quantity,
      slot_index,is_storage,storage_active,storage_capacity,created_at,storage_display_order)
    values($1,$2,$2 || ' named copy','storage','Common',1,$3,true,$4,$6,$5::timestamptz,17)
    returning id value`, [character, name, slot, active, time, capacity]);
  const child = (character, root, name, slot, type = 'material') => scalar(`
    insert into public.inventory_items(character_id,parent_item_id,item_name,display_name,item_type,
      rarity,quantity,slot_index,item_description)
    values($1,$2,$3,$3 || ' named copy',$5,'Rare',1,$4,'Keep original description')
    returning id value`, [character, root, name, slot, type]);
  const older = '2025-02-05T00:00Z', newer = '2025-02-06T00:00Z';
  const wagon = await container(rylas.id, 'Wagon Home', 1, false, older);
  const wagonContents = await child(rylas.id, wagon, 'Silk', 2);
  const wagonEmpty = await container(rylas.id, 'Wagon Home', 2, false, newer);
  const oldBag = await container(rylas.id, 'Back Bag', 0, true, older);
  const filledBag = await container(rylas.id, 'Back Bag', 0, true, newer);
  const bagContents = await child(rylas.id, filledBag, 'Rope', 0);
  const firstDuffle = await container(rylas.id, 'Heavy Duffle', 0, true, older);
  await child(rylas.id, firstDuffle, 'Torch', 0);
  const otherDuffle = await container(rylas.id, 'Heavy Duffle', 0, true, newer);
  const recoverContents = await child(rylas.id, otherDuffle, 'Wood Logs', 3);
  const recoverStack = await child(rylas.id, otherDuffle, 'Wood Logs', 4);
  const cage = await container(rylas.id, 'Caged Wagon', 0, true, older);
  const duplicateCage = await container(rylas.id, 'Caged Wagon', 5, false, newer);
  const recoverAnimal = await child(rylas.id, duplicateCage, 'Dog', 1, 'pet');
  const pending = await container(full.id, 'Waist Pouch', 0, true, newer);
  const retained = await container(full.id, 'Waist Pouch', 0, true, older);
  const filler = await child(full.id, null, 'Stone Scale', 0);
  const snapshot = () => scalar(`select jsonb_agg(
    case when is_storage and parent_item_id is null then to_jsonb(item)-array['storage_active','storage_recovery','slot_index','updated_at']
      else to_jsonb(item) end order by id
  ) value from public.inventory_items item`);
  const before = await snapshot();
  const reportBefore = await audit();
  assert.equal(reportBefore[0].character_name, rylas.name);
  assert.equal(reportBefore.find(row => row.container_id === wagon).proposed_action, 'Activate this exact container');
  assert.equal(reportBefore.find(row => row.container_id === filledBag).duplicate_active, true);
  assert.equal(reportBefore.find(row => row.container_id === duplicateCage).proposed_action, 'Place in Temporary Storage with contents intact');

  await install();
  assert.deepEqual(await snapshot(), before);
  assert.equal((await find(wagon)).storage_active, true);
  assert.equal((await find(wagonContents)).parent_item_id, wagon);
  assert.equal((await find(wagonEmpty)).storage_active, false);
  assert.equal((await find(oldBag)).storage_active, false);
  assert.equal((await find(filledBag)).storage_active, true);
  assert.equal((await find(bagContents)).parent_item_id, filledBag);
  assert.equal((await find(firstDuffle)).storage_recovery, false);
  assert.equal((await find(otherDuffle)).storage_recovery, true);
  assert.equal((await find(cage)).storage_active, true);
  assert.equal((await find(duplicateCage)).storage_recovery, true);
  assert.equal((await find(retained)).storage_recovery, false);
  assert.equal((await find(pending)).storage_recovery, true);
  await install();
  assert.deepEqual(await snapshot(), before);

  const seen = await inventory(member, rylas.id);
  assert.equal(seen.find(item => item.id === otherDuffle).storageRecovery, true);
  assert(seen.some(item => item.id === recoverAnimal));
  const publicView = await inventory(outsider, rylas.id);
  assert(!publicView.some(item => [otherDuffle, recoverContents, duplicateCage, recoverAnimal].includes(item.id)));
  const homes = await rpc('select public.get_player_homes($1,$2,null,null,$3) value', [member, rylas.owner_user_id, rylas.id]);
  assert(homes.homes.some(home => home.id === wagon));
  assert(!homes.homes.some(home => [wagonEmpty, duplicateCage].includes(home.id)));
  await assert.rejects(move(outsider, recoverContents, { parentItemId: null, slotIndex: 8 }), /own character inventory/i);
  await assert.rejects(move(member, bagContents, { parentItemId: otherDuffle, slotIndex: 4 }), /withdrawal only/i);
  await assert.rejects(move(member, bagContents, { parentItemId: otherDuffle, slotIndex: 3 }), /withdrawal only|Temporary Storage/i);
  await assert.rejects(db.query('update public.inventory_items set quantity=2 where id=$1', [recoverContents]), /withdraw/i);
  await assert.rejects(db.query('delete from public.inventory_items where id=$1', [otherDuffle]), /Temporary Storage/i);
  await assert.rejects(db.query('select public.move_inventory_storage_tree_to_character($1,$2)', [otherDuffle, other.id]), /Temporary Storage/i);
  await assert.rejects(rpc('select public.gift_inventory_item($1,$2,$3,1) value', [member, recoverContents, other.id]), /withdraw|gifts/i);
  assert.equal(await scalar('select has_table_privilege(\'anon\',\'public.inventory_items\',\'UPDATE\') value'), false);
  assert.equal(await scalar('select has_function_privilege(\'anon\',\'public.inventory_recovery_root(uuid)\',\'EXECUTE\') value'), false);
  assert.equal(await scalar(`select count(*)::int value from public.accessible_crafting_items($1,'Calostrynn') where id=$2`, [rylas.id, recoverContents]), 0);

  await move(member, recoverContents, { parentItemId: null, slotIndex: 8 });
  await move(member, recoverContents, { parentItemId: null, slotIndex: 8 });
  assert.equal((await find(recoverContents)).parent_item_id, null);
  assert.equal((await find(otherDuffle)).storage_recovery, true);
  await move(member, recoverStack, { parentItemId: null, slotIndex: 8 });
  await assert.rejects(move(member, recoverStack, { parentItemId: null, slotIndex: 8 }), /not found/i);
  assert.equal((await find(recoverContents)).quantity, 2);
  assert.equal((await find(otherDuffle)).storage_active, false);
  assert.equal((await find(otherDuffle)).display_name, 'Heavy Duffle named copy');
  await move(member, recoverAnimal, { loadoutSlot: 'active-pet' });
  assert.equal((await find(recoverAnimal)).display_name, 'Dog named copy');
  assert.equal((await find(recoverAnimal)).loadout_slot, 'active-pet');
  assert.equal((await find(duplicateCage)).storage_recovery, false);
  await db.query('delete from public.inventory_items where id=$1', [filler]);
  assert.equal((await find(pending)).storage_recovery, false);
  assert.equal((await find(pending)).slot_index, 0);

  const granted = await grantStorage(other.id, 'Wagon Home');
  assert.equal(granted.storageActive, true);
  const grantedWithoutBaseSlot = await grantStorage(noBaseSlots.id, 'Caged Wagon');
  assert.equal(grantedWithoutBaseSlot.storageActive, true);
  await assert.rejects(grantStorage(noBaseSlots.id, 'Caged Wagon'), /inventory full/i);
  const duplicate = await grantStorage(other.id, 'Wagon Home');
  assert.equal(duplicate.storageActive, false);
  await assert.rejects(move(outsider, duplicate.id, { storageActive: true }), /only one/i);
  await db.query('select public.move_inventory_storage_tree_to_character($1,$2)', [wagonEmpty, other.id]);
  assert.equal((await find(wagonEmpty)).character_id, other.id);
  assert.equal((await find(wagonEmpty)).storage_active, false);
  await assert.rejects(db.query('select public.move_inventory_storage_tree_to_character($1,$2)', [wagon, other.id]), /already has active/i);
  assert.equal((await find(wagonContents)).parent_item_id, wagon);
  assert(!(await audit()).some(row => row.duplicate_active));
});
