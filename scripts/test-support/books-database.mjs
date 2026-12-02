import fs from 'node:fs';
import { PGlite } from '@electric-sql/pglite';
export const id = (n) => `00000000-0000-0000-0000-${String(n).padStart(12,'0')}`;
const part1 = fs.readFileSync(new URL('../../supabase/RUN_THIS_IN_SUPABASE_PART_1.sql',import.meta.url),'utf8').replace(/\r\n/g,'\n');
const part2 = fs.readFileSync(new URL('../../supabase/RUN_THIS_IN_SUPABASE_PART_2.sql',import.meta.url),'utf8').replace(/\r\n/g,'\n');
export function sqlFunction(source,name) {
  const start = source.search(new RegExp(`create (?:or replace )?function public\\.${name}\\(`));
  if (start<0) throw new Error(`Function missing: ${name}`);
  const open = source.indexOf('as $$',start); const end = source.indexOf('$$;',open+5);
  return source.slice(start,end+3);
}
function ddl(name) { const start=part1.indexOf(`create table if not exists public.${name} (`);return part1.slice(start,part1.indexOf('\n);',start)+4); }
export const bookSql = part1.split('-- BOOK_FORMATTING_BEGIN')[1].split('-- BOOK_FORMATTING_END')[0];
export const legacyBooks = [
  { name: 'A Brief Account',pages: ['A small book.'] },
  { name: 'Chronicle of Velmora',pages: ['  Chapter One\n\nAn old promise.  ', '', 'Blank page.', '\n\n', 'The final sentence.\n'] },
  { name: 'Special Characters',pages: ['“Dawn” — café, naïve, 雪, 🐉, á.\r\n\r\n  Second paragraph.\r\n','<script>window.hacked=true</script> & <img src=x onerror=alert(1)>'] },
  { name: 'The Long Road',pages: [Array.from({ length: 90 },(_,i) => `Paragraph ${i+1}. The party followed the old road beyond the ruined city.\n\n`).join('')] },
  { name: 'Many Leaves',pages: Array.from({ length: 24 },(_,i) => i%6===0 ? '' : `Original leaf ${i+1}. Its words must stay in this position.`) },
  { name: 'An Unbroken Word',pages: ['antidisestablishmentarianism'.repeat(80)+' 🐉 The end.'] },
];
export async function booksDatabase() {
  const db=new PGlite();
  await db.exec(`create role anon;create role authenticated;create schema extensions;
    create type public.user_role as enum('dm','player');create type public.item_rarity as enum('Common','Uncommon','Rare','Epic','Legendary','Mythical');
    create table public.profiles(id uuid primary key,display_name text,role public.user_role);
    create table public.characters(id uuid primary key,owner_user_id uuid,inventory_slots integer default 30,location_city_key text default 'velmora',location_name text default 'Velmora',name text default 'Test Character');
    create table public.cities(id uuid default gen_random_uuid(),city_key text primary key,is_locked boolean default false,name text default 'Velmora');
    create function public.profile_from_campaign_session(token text) returns public.profiles language sql security definer as $$ select * from public.profiles where id=case token when 'dm' then '${id(1)}'::uuid when 'editor' then '${id(2)}'::uuid when 'outsider' then '${id(3)}'::uuid else null end $$;
    insert into public.profiles values('${id(1)}','Test DM','dm'),('${id(2)}','Author','player'),('${id(3)}','Unrelated Player','player');
    insert into public.characters(id,owner_user_id) values('${id(11)}','${id(2)}');
    insert into public.cities(city_key) values('velmora');
  `);
  await db.exec(ddl('shop_vendors'));
  await db.exec(`alter table public.shop_vendors add blueprint_type text default 'library',add payout_character_id uuid,add npc_name text default '',add is_custom boolean default true;`);
  await db.exec(ddl('item_catalog'));
  await db.exec(ddl('market_products'));
  const alterStart=part1.indexOf('alter table public.market_products\n  add column if not exists catalog_item_key');
  await db.exec(part1.slice(alterStart,part1.indexOf(';',alterStart)+1));
  await db.exec(ddl('shop_sections'));
  await db.exec(ddl('inventory_items'));
  await db.exec(`alter table public.inventory_items alter character_id drop not null,add property_id uuid,add book_data jsonb,add book_revision integer default 0,
    add item_catalog_id uuid,add is_independent_item boolean not null default false;
    create table public.spell_catalog(id uuid,name text);
    create table public.storage_properties(id uuid primary key,owner_user_id uuid,property_kind text);
    create table public.test_wallet(character_id uuid primary key,total integer);
    insert into public.test_wallet values('${id(11)}',100000);
    create function public.normalize_item_name(t text) returns text language sql immutable as $$ select t $$;
    create function public.assert_valid_item_quantity(n text,t text,q numeric) returns numeric language sql as $$ select q $$;
    create function public.assert_inventory_item_quantity(i public.inventory_items,q numeric) returns numeric language sql as $$ select q $$;
    create function public.item_catalog_stackable(n text,t text) returns boolean language sql as $$ select t not in ('pet','storage','book','spell book') $$;
    create function public.assert_inventory_access(p public.profiles,c uuid,dm_only boolean) returns public.characters language sql as $$ select * from public.characters where id=c and (p.role='dm' or (not dm_only and owner_user_id=p.id)) $$;
    create function public.profile_runs_shop_vendor(p public.profiles,v public.shop_vendors) returns boolean language sql as $$ select false $$;
    create function public.character_is_in_city(c public.characters,k text) returns boolean language sql as $$ select c.location_city_key=k $$;
    create function public.wallet_total_currency(c uuid,k text) returns integer language sql as $$ select total from public.test_wallet where character_id=c $$;
    create function public.set_wallet_from_currency_value(c uuid,k text,v integer) returns void language sql as $$ update public.test_wallet set total=v where character_id=c $$;
    create function public.credit_character_wallet_value(c uuid,k text,v integer) returns void language sql as $$ select $$;
    create function public.ensure_dm_testing_wallet(c uuid) returns void language sql as $$ select $$;
    create function public.find_first_free_inventory_slot(c uuid,p uuid,capacity integer) returns integer language sql as $$ select n from generate_series(0,capacity-1) n where not exists(select 1 from public.inventory_items i where i.character_id=c and i.parent_item_id is not distinct from p and i.slot_index=n) order by n limit 1 $$;
    create function public.inventory_item_record_to_json(i public.inventory_items) returns jsonb language sql as $$ select to_jsonb(i) $$;
    create function public.first_free_character_slot(c uuid) returns integer language sql as $$ select public.find_first_free_inventory_slot(c,null,(select inventory_slots from public.characters where id=c)) $$;
    create function public.inventory_items_stackable(a public.inventory_items,b public.inventory_items) returns boolean language sql as $$ select false $$;
    create function public.format_item_quantity(q numeric) returns text language sql as $$ select q::text $$;
    create function public.inventory_item_is_mythril(n text,m text) returns boolean language sql as $$ select false $$;
    create function public.potion_strength_from_name(n text) returns text language sql as $$ select null::text $$;
    create function public.potion_property_from_name(n text) returns text language sql as $$ select null::text $$;
    create function public.potion_quality_from_name(n text) returns text language sql as $$ select null::text $$;
    create function public.assert_inventory_item_control(p public.profiles,i public.inventory_items,c uuid) returns void language plpgsql as $$ begin if p.id is null then raise exception 'Invalid session.';end if; end $$;
    create function public.assert_storage_property_access(p public.profiles,h uuid,c uuid) returns public.storage_properties language sql as $$ select * from public.storage_properties where id=h $$;
    create function public.portable_property_kind(n text,t text) returns text language sql as $$ select case when n='Wagon Home' then 'house' when n='Caged Wagon' then 'stable' else null end $$;
    create function public.mobile_property_accessible(p public.profiles,i public.inventory_items,c uuid) returns boolean language sql as $$ select p.role='dm' $$;
  `);
  await db.exec(`create function public.profile_can_manage_shop_vendor(p public.profiles,v public.shop_vendors) returns boolean language sql as $$ select p.role='dm' $$;
    create function public.profile_can_price_stable_vendor(p public.profiles,v public.shop_vendors) returns boolean language sql as $$ select false $$;
    create function public.normalize_item_type(t text) returns text language sql immutable as $$ select t $$;
    create function public.safe_slug(t text) returns text language sql immutable as $$ select replace(lower(t),' ','-') $$;
    create function public.catalog_key_for_name(t text) returns text language sql immutable as $$ select public.safe_slug(t) $$;
  `);
  await db.exec(bookSql);
  await db.exec(sqlFunction(part1,'inventory_item_stack_policy'));
  await db.exec(sqlFunction(part1,'item_starting_enhancement_modifiers'));
  await db.exec(sqlFunction(part1,'equipment_flat_totals'));
  await db.exec(sqlFunction(part1,'market_product_record_to_json'));
  await db.exec(`create function public.get_discovered_cities(token text) returns jsonb language sql security definer as $$
    select jsonb_build_object('vendors',jsonb_build_array(jsonb_build_object('id','${id(20)}','name','Library','blueprintType','library','products',(
      select coalesce(jsonb_agg(public.market_product_record_to_json(p,token='dm') order by display_order),'[]'::jsonb) from public.market_products p)))) $$;
    insert into public.shop_vendors(id,city_key,vendor_key,name) values('${id(20)}','velmora','test-library','Library');
    insert into public.shop_sections(vendor_id,section_key,section_name) values('${id(20)}','shelf','Shelf');
  `);
  await db.exec(sqlFunction(part1,'update_market_product'));
  await db.exec(sqlFunction(part2,'create_market_product'));
  await db.exec(sqlFunction(part1,'purchase_market_product'));
  await db.exec(sqlFunction(part2,'create_inventory_book'));
  await db.exec(sqlFunction(part2,'update_inventory_item_state_impl'));
  await db.exec(sqlFunction(part2,'update_inventory_item_state'));
  await db.exec(sqlFunction(part2,'update_house_inventory_item_state'));
  await db.exec(sqlFunction(part2,'inventory_portable_property_root'));
  await db.exec(sqlFunction(part2,'inventory_recovery_root'));
  await db.exec(sqlFunction(part2,'save_library_book'));
  await db.exec(sqlFunction(part2,'save_inventory_book'));
  await db.exec(sqlFunction(part2.slice(part2.lastIndexOf('create or replace function public.transfer_trade_inventory_item(')),'transfer_trade_inventory_item'));
  for (const [index,book] of legacyBooks.entries()) await db.query(`insert into public.market_products(id,vendor_id,product_key,item_name,item_type,product_kind,document_author,document_content,document_pages,document_visibility,document_editor_user_id,display_order)
    values($1,$2,$3,$4,'book','document','Original Author',$5,$6::jsonb,'government',$7,$8)`,[id(100+index),id(20),`legacy-${index}`,book.name,book.pages.join('\n\n--- page ---\n\n'),JSON.stringify(book.pages),id(2),index]);
  return db;
}
