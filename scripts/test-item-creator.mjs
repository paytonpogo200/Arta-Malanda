import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import {PGlite} from '@electric-sql/pglite';
import {citext} from '@electric-sql/pglite/contrib/citext';
import {pgcrypto} from '@electric-sql/pglite/contrib/pgcrypto';

const dm='wizard-test-dm-token';
const player='wizard-test-player-token';
const recipient='wizard-test-recipient-token';
const design = (name,type,extra={}) => ({
  name,type,rarity:'Common',persistence:'one-off',stackable:false,quantityStep:1,notes:'',defaultModifiers:{},...extra
});

test('Creator and read-only preview share the real catalog, grants and equipment engine', async t => {
  const db=new PGlite({extensions:{citext,pgcrypto}});
  t.after(() => db.close());
  const query=async(sql,args=[]) => (await db.query(sql,args)).rows;
  const scalar=async(sql,args) => (await query(sql,args))[0]?.result;
  const rpc=async(sql,args=[],role='anon') => {
    await db.exec(`set role ${role}`);
    try {return await scalar(sql,args);} finally {await db.exec('reset role');}
  };
  const apply=async (first=false) => {
    await db.exec(`set check_function_bodies=${first ? 'off' : 'on'}`);
    for (const part of [1,2]) {
      try { await db.exec(readFileSync(new URL(`../supabase/RUN_THIS_IN_SUPABASE_PART_${part}.sql`,import.meta.url),'utf8')); }
      catch (error) { throw new Error(`Part ${part}: ${error.code} ${error.message} ${error.where ?? ''}`); }
    }
    await db.exec('set check_function_bodies=on');
  };
  const save=(draft,destination=null,{catalog=null,source=null,instance=null,token=dm}={}) =>
    rpc('select public.save_guided_item($1,$2::jsonb,$3::jsonb,$4,$5,$6) result',
      [token,JSON.stringify(draft),destination && JSON.stringify(destination),catalog,source,instance]);
  const preview=(draft,character,slot='weapon',token=dm,instance=null) =>
    rpc('select public.preview_item_equipment($1,$2,$3,$4::jsonb,$5) result',[token,character,slot,JSON.stringify(draft),instance]);
  const equip=(id,slot) => rpc('select public.update_inventory_item_state($1,$2,$3::jsonb) result',[player,id,JSON.stringify({loadoutSlot:slot})]);
  const get=(id) => scalar('select public.inventory_item_record_to_json(i) result from public.inventory_items i where id=$1',[id]);
  const snapshot=(table) => scalar(`select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)::text),'[]') result from public.${table} t`);

  await db.exec('create role anon;create role authenticated;create schema extensions;create extension pgcrypto with schema extensions');
  await apply(true);
  const fixtures=await query(`with actors as (
    insert into public.profiles(username,display_name,password_hash,role) values
      ('wizarddm','Workshop DM',repeat('d',30),'dm'),('wizardplayer','Workshop Player',repeat('p',30),'player')
    returning id,role
  ), sessions as (
    insert into public.app_sessions(profile_id,token_hash) select id,encode(extensions.digest(
      case when role='dm' then $1::text else $2::text end,'sha256'),'hex') from actors
  ) insert into public.characters(name,owner_user_id,class_key,class_name,inventory_slots,max_hp,current_hp,max_mana,current_mana,attributes,location_name,location_city_key)
    select name,actors.id,class_key,name,capacity,100,85,50,25,'{"strength":10,"accuracy":5,"intelligence":20}', 'Calostrynn','calostrynn'
    from actors cross join (values ('Mage','mage',12),('Ranger','ranger',12),('No Room','ranger',0)) characters(name,class_key,capacity)
    where role='player' returning id,name,owner_user_id`,[dm,player]);
  const mage=fixtures.find(entry=>entry.name==='Mage');
  const ranger=fixtures.find(entry=>entry.name==='Ranger');
  const full=fixtures.find(entry=>entry.name==='No Room');
  await query(`with player as (
    insert into public.profiles(username,display_name,password_hash,role)
      values ('wizardrecipient','Trade Recipient',repeat('r',30),'player') returning id
  ), session as (insert into public.app_sessions(profile_id,token_hash)
    select id,encode(extensions.digest($1::text,'sha256'),'hex') from player)
  update public.characters set owner_user_id=player.id from player where characters.id=$2`,[recipient,ranger.id]);
  const startingLoot=await snapshot('loot_items');
  await assert.rejects(save(design('Not owned','ore')), /destination|character/i);
  await assert.rejects(save(design('Forbidden','ore'),{characterId:mage.id},{token:player}),/Dungeon Master/i);
  await assert.rejects(preview(design('Forbidden','weapon'),mage.id,'weapon',player),/Dungeon Master/i);
  for (const role of ['anon','authenticated']) {
    assert.equal(await scalar("select has_function_privilege($1,'public.compute_equipment_stats(public.characters,public.inventory_items[])','EXECUTE') result",[role]),false);
    assert.equal(await scalar("select has_function_privilege($1,'public.item_design_candidate(jsonb,boolean)','EXECUTE') result",[role]),false);
  }
  const definitionsBeforeFailedGrant=await snapshot('item_catalog');
  await assert.rejects(save(design('No partial save','weapon',{persistence:'permanent'}),{characterId:full.id}),/inventory full/i);
  assert.deepEqual(await snapshot('item_catalog'),definitionsBeforeFailedGrant);

  const ore=design('Chipped Test Ore','ore',{stackable:true,quantityStep:0.5,visualIcon:'material',properties:['Forged locally']});
  const loose=await save(ore,{characterId:mage.id,quantity:1.5});
  assert.equal(loose.item.quantity,1.5);
  assert.equal(loose.item.quantityStep,0.5);
  assert.equal(loose.item.visualIcon,'material');
  assert.deepEqual(loose.item.properties,['Forged locally']);
  assert.equal(loose.item.independent,true);
  assert.equal(loose.item.catalogItemId,null);
  await assert.rejects(save(ore,{characterId:mage.id,quantity:0.25}),/increments/i);
  const home=await scalar("insert into public.storage_properties(owner_user_id,property_kind,property_name,city_key,capacity) values($1,'house','Test house','calostrynn',4) returning id result",[mage.owner_user_id]);
  const stored=await save(ore,{homeId:home,homeSource:'static',ownerUserId:mage.owner_user_id,actorCharacterId:mage.id,slotIndex:0,quantity:0.5});
  assert.equal(stored.item.propertyId,home);
  assert.equal(stored.item.quantity,0.5);
  const storedEdited=await save({...ore,notes:'Stored copy only'}, {actorCharacterId:mage.id},{instance:stored.item.id});
  assert.equal(storedEdited.item.itemDescription,'Stored copy only');
  assert.equal(storedEdited.item.quantity,0.5);
  assert.equal(storedEdited.item.propertyId,home);

  const previous=await save(design('Original equipped weapon','weapon',{
    defaultModifiers:{accuracy:2,effects:[{stat:'health',mode:'flat',value:15},{stat:'mana',mode:'flat',value:20}]}
  }),{characterId:mage.id});
  await equip(previous.item.id,'weapon');
  await query('update public.characters set current_hp=108,current_mana=63 where id=$1',[mage.id]);
  const abilities=[
    {kind:'passive',name:'Stillness',description:'The blade remembers its keeper.'},
    {kind:'active',name:'Ruby Oath',description:'Name an ally under the oath.',cost:'5 mana',charges:2,cooldown:'Once per scene',conditions:'While held'}
  ];
  const blueprint=design('Crimson Test Blade','weapon',{
    persistence:'permanent',rarity:'Ascendant',visualIcon:'tool',material:'Mythril',canBeEnhanced:true,canBeEnchanted:true,
    notes:'Kept in the red vault.',properties:['Damage: 2d6'],category:'Sword',
    defaultModifiers:{
      accuracy:4,legendaryWeapon:true,abilities,
      effects:[{stat:'intelligence',mode:'percent',value:10,classKey:'mage'},{stat:'accuracy',mode:'flat',value:3,classKey:'ranger'}],
      grantDefaults:{enhancements:['strength','strength']}
    }
  });
  await assert.rejects(save({...blueprint,defaultModifiers:{...blueprint.defaultModifiers,abilities:[{kind:'active',name:'',description:''}]}}),/ability/i);
  await assert.rejects(save({...blueprint,rarity:'Common'}),/Legendary Weapon/i);
  const beforePreview = await Promise.all([snapshot('characters'),snapshot('inventory_items'),snapshot('item_catalog'),snapshot('market_products'),snapshot('character_wallet_balances')]);
  const mageResult=await preview(blueprint,mage.id);
  assert.equal(mageResult.replaced,'Original equipped weapon');
  assert.equal(mageResult.current.accuracy,7);
  assert.equal(mageResult.projected.accuracy,9);
  assert.equal(mageResult.projected.intelligence,22);
  assert.equal(mageResult.projected.strength,12);
  assert.equal(mageResult.hp,108);
  assert.equal(mageResult.projectedHp,100);
  assert.equal(mageResult.mana,63);
  assert.equal(mageResult.projectedMana,50);
  const rangerResult=await preview(blueprint,ranger.id);
  assert.equal(rangerResult.projected.accuracy,12);
  assert.equal(rangerResult.projected.intelligence,20);
  await assert.rejects(preview(blueprint,mage.id,'armor'),/equipment slot/i);
  assert.deepEqual(await Promise.all([snapshot('characters'),snapshot('inventory_items'),snapshot('item_catalog'),snapshot('market_products'),snapshot('character_wallet_balances')]),beforePreview);
  const shield=await save(design('Test shield','shield'),{characterId:mage.id});
  await equip(shield.item.id,'shield');
  assert.match((await preview({...blueprint,isTwoHanded:true},mage.id)).conflict,/shield/i);

  const saved=await save(blueprint,{characterId:mage.id});
  assert.equal(saved.item.catalogItemId,saved.definition.id);
  assert.equal(saved.item.legendaryWeapon,true);
  assert.equal(saved.item.rarity,'Ascendant');
  assert.equal(saved.item.visualIcon,'tool');
  assert.deepEqual(saved.item.abilities,abilities);
  assert.equal(saved.item.enhancementCount,2);
  assert.equal(saved.item.modifiers.strength,2);
  await equip(saved.item.id,'weapon');
  const real=await scalar('select public.character_effective_stats(c) result from public.characters c where id=$1',[mage.id]);
  assert.deepEqual(real,mageResult.projected);
  assert.equal(await scalar('select current_hp result from public.characters where id=$1',[mage.id]),100);

  const spell=await scalar('select jsonb_build_object(\'id\',id,\'name\',name) result from public.spell_catalog where is_available order by id limit 1');
  assert.ok(spell);
  const modified={...blueprint,name:'Crimson Test Blade Revised',expectedRevision:saved.definition.revision,
    defaultModifiers:{...blueprint.defaultModifiers,grantDefaults:{spellId:spell.id}}};
  const edited=await save(modified,null,{catalog:saved.definition.id});
  assert.equal(edited.definition.id,saved.definition.id);
  assert.equal((await get(saved.item.id)).name,modified.name);
  assert.equal((await get(saved.item.id)).enhancementCount,2);
  assert.equal((await get(saved.item.id)).enchantment,null);
  const newGrant=await rpc(`select public.add_character_inventory_item($1,$2,null,null,'','','',1,p_catalog_item_id=>$3) result`,[dm,ranger.id,saved.definition.id]);
  assert.equal(newGrant.enchantment,spell.name);
  assert.equal(newGrant.enhancementCount,0);
  const shopProduct=await scalar(`insert into public.market_products
    (vendor_id,product_key,item_name,item_type,catalog_item_key,price_coin,stock_quantity,shop_section)
    select id,'wizard-test-blade','Listed test blade','weapon',$1,1,2,'Wares' from public.shop_vendors
    where vendor_key='calostrynn-city-market' returning id result`,[edited.definition.key]);
  await assert.rejects(rpc('select public.purchase_market_product($1,$2,$3,2) result',[dm,mage.id,shopProduct]),/one at a time/i);
  const prePurchaseStock=await scalar('select stock_quantity::int result from public.market_products where id=$1',[shopProduct]);
  assert.equal(prePurchaseStock,2);
  await rpc('select public.purchase_market_product($1,$2,$3,1) result',[dm,mage.id,shopProduct]);
  const bought=await scalar(`select public.inventory_item_record_to_json(i) result from public.inventory_items i
    where i.character_id=$1 and i.item_catalog_id=$2 and i.id<>$3`,[mage.id,edited.definition.id,saved.item.id]);
  assert.equal(bought.enchantment,spell.name);
  assert.deepEqual(bought.abilities,abilities);
  assert.equal(bought.catalogItemId,edited.definition.id);
  const duplicate=await save({...modified,name:'Different definition',expectedRevision:edited.definition.revision},null,{source:edited.definition.id});
  assert.notEqual(duplicate.definition.id,edited.definition.id);
  assert.equal(duplicate.item,null);
  assert.equal((await get(saved.item.id)).catalogItemId,edited.definition.id);
  await equip(saved.item.id,null);
  await rpc('select public.gift_inventory_item($1,$2,$3,1) result',[player,saved.item.id,ranger.id]);
  assert.deepEqual((await get(saved.item.id)).abilities,abilities);
  const trade=await rpc(`select public.create_trade_offer($1,$2,$3,p_offered_item_id=>$4,p_offered_quantity=>0.5,
    p_requested_item_id=>$5,p_requested_quantity=>1) result`,[player,mage.id,ranger.id,loose.item.id,saved.item.id]);
  await assert.rejects(rpc("select public.update_trade_offer_status($1,$2,'accepted') result",[player,trade.id]),/receiving player/i);
  await rpc("select public.update_trade_offer_status($1,$2,'accepted') result",[recipient,trade.id]);
  assert.deepEqual((await get(saved.item.id)).abilities,abilities);
  assert.equal(await scalar('select character_id result from public.inventory_items where id=$1',[saved.item.id]),mage.id);
  const exchangedOre=await scalar(`select public.inventory_item_record_to_json(i) result from public.inventory_items i
    where i.character_id=$1 and i.item_name=$2`, [ranger.id,ore.name]);
  assert.equal(exchangedOre.quantity,0.5);
  assert.equal(exchangedOre.quantityStep,0.5);
  assert.equal(exchangedOre.independent,true);
  assert.equal((await get(loose.item.id)).quantity,1);

  const potion=await save(design('Quartermaster Emergency Draught','potion',{defaultModifiers:{
    grantDefaults:{potionStrength:'Lesser',potionProperty:'Healing'}
  }}),{characterId:mage.id});
  assert.equal(potion.item.name,'Quartermaster Emergency Draught');
  assert.equal(potion.item.potionProperty,'Healing');
  const revisedPotion=await save(design('Emergency Draught II','potion',{defaultModifiers:{
    grantDefaults:{potionStrength:'Lesser',potionProperty:'Healing'}
  }}),null,{instance:potion.item.id});
  assert.equal(revisedPotion.item.name,'Emergency Draught II');
  const book=await save(design('Field Notes','book',{bookData:{version:1,coverColor:'#5b3118',pages:[{kind:'plain',text:'First page.'}]}}),
    {characterId:mage.id});
  assert.equal(book.item.bookData.pages[0].text,'First page.');

  const finalInventory=await snapshot('inventory_items');
  const finalCatalog=await snapshot('item_catalog');
  await apply();
  assert.deepEqual(await snapshot('inventory_items'),finalInventory);
  assert.deepEqual(await snapshot('item_catalog'),finalCatalog);
  assert.deepEqual(await snapshot('loot_items'),startingLoot);
});
