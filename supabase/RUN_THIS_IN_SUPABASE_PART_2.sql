-- Arta Malanda Supabase runner - PART 2 OF 2
-- Run only after PART 1 succeeds. This applies shops and later game systems.

-- ============================================================
-- ============================================================

-- Shop vendor controls for Discovered Cities.



create or replace function public.update_shop_vendor(
  p_session_token text,
  p_vendor_id uuid,
  p_patch jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_vendor public.shop_vendors%rowtype;
  v_patch jsonb := coalesce(p_patch, '{}'::jsonb);
  v_can_manage boolean := false;
  v_can_rename_stable boolean := false;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then
    raise exception 'Invalid or expired session.';
  end if;

  select * into v_vendor
  from public.shop_vendors
  where id = p_vendor_id;

  if v_vendor.id is null then
    raise exception 'Shop not found.';
  end if;

  v_can_manage := public.profile_can_manage_shop_vendor(v_profile, v_vendor);
  v_can_rename_stable := public.profile_runs_shop_vendor(v_profile, v_vendor) and v_vendor.blueprint_type = 'stable';

  if not v_can_manage and not v_can_rename_stable then
    raise exception 'You do not have permission to change this shop.';
  end if;

  if v_can_rename_stable and not v_can_manage then
    v_patch := jsonb_strip_nulls(jsonb_build_object(
      'name', v_patch->'name',
      'boardingFeeCoin', v_patch->'boardingFeeCoin'
    ));
  end if;

  update public.shop_vendors
  set
    name = case when v_patch ? 'name' then coalesce(nullif(trim(v_patch->>'name'), ''), name) else name end,
    npc_name = case when v_patch ? 'npcName' then coalesce(nullif(trim(v_patch->>'npcName'), ''), npc_name) else npc_name end,
    facility = case when v_patch ? 'facility' then coalesce(nullif(trim(v_patch->>'facility'), ''), facility) else facility end,
    category = case when v_patch ? 'category' then coalesce(nullif(trim(v_patch->>'category'), ''), category) else category end,
    blueprint_type = case
      when v_patch ? 'blueprintType' and v_patch->>'blueprintType' in ('market', 'blacksmith', 'armory', 'brewery', 'spell_registrar', 'library', 'stable', 'trading_post') then v_patch->>'blueprintType'
      else blueprint_type
    end,
    payout_character_id = case
      when v_patch ? 'payoutCharacterId' then nullif(v_patch->>'payoutCharacterId', '')::uuid
      else payout_character_id
    end,
    boarding_fee_coin = case
      when v_patch ? 'boardingFeeCoin' then greatest(0, (v_patch->>'boardingFeeCoin')::int)
      else boarding_fee_coin
    end,
    display_order = case when v_patch ? 'order' then greatest(0, (v_patch->>'order')::int) else display_order end,
    is_hidden = case when v_patch ? 'hidden' then (v_patch->>'hidden')::boolean else is_hidden end
  where id = p_vendor_id;

  return public.get_discovered_cities(p_session_token);
end;
$$;



-- ============================================================
-- ============================================================

-- Spell catalog, character spell slots, and mana use foundation.

create table if not exists public.spell_catalog (
  id uuid primary key default gen_random_uuid(),
  spell_key text not null unique,
  name text not null,
  school text not null default 'arcane' check (school in ('arcane', 'restoration', 'nature', 'alchemy', 'rune', 'shadow', 'martial')),
  mana_cost int not null default 0 check (mana_cost >= 0),
  summary text not null default '',
  details text not null default '',
  rarity public.item_rarity not null default 'Common',
  is_available boolean not null default true,
  display_order int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.character_spells (
  id uuid primary key default gen_random_uuid(),
  character_id uuid not null references public.characters(id) on delete cascade,
  spell_id uuid not null references public.spell_catalog(id) on delete cascade,
  is_active boolean not null default false,
  slot_index int check (slot_index is null or slot_index >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists character_spells_active_slot_unique
  on public.character_spells (character_id, slot_index)
  where is_active and slot_index is not null;

create index if not exists character_spells_character_idx on public.character_spells(character_id);
create index if not exists character_spells_spell_idx on public.character_spells(spell_id);

alter table public.spell_catalog enable row level security;
alter table public.character_spells enable row level security;

revoke all on public.spell_catalog from anon, authenticated;
revoke all on public.character_spells from anon, authenticated;

drop trigger if exists spell_catalog_touch_updated_at on public.spell_catalog;
create trigger spell_catalog_touch_updated_at
before update on public.spell_catalog
for each row execute function public.touch_updated_at();

drop trigger if exists character_spells_touch_updated_at on public.character_spells;
create trigger character_spells_touch_updated_at
before update on public.character_spells
for each row execute function public.touch_updated_at();

alter table public.spell_catalog
  add column if not exists spell_type text not null default 'Utility',
  add column if not exists mana_label text not null default '',
  add column if not exists price_coin int not null default 0 check (price_coin >= 0);

alter table public.spell_catalog
  drop constraint if exists spell_catalog_spell_type_valid,
  add constraint spell_catalog_spell_type_valid check (spell_type in ('Ember', 'Frost', 'Water', 'Poison', 'Lightning', 'Earth', 'Wind', 'Energy', 'Defensive Support', 'Offensive Support', 'Enhancement', 'Utility'));

alter table public.character_spells
  drop constraint if exists character_spells_character_id_spell_id_key,
  add column if not exists custom_name text,
  add column if not exists custom_summary text,
  add column if not exists custom_details text,
  add column if not exists custom_mana_cost int check (custom_mana_cost is null or custom_mana_cost >= 0);

drop table if exists public.app_checkpoints;

do $$
begin
  if exists (select 1 from public.spell_catalog where spell_key = 'defibulate')
    and not exists (select 1 from public.spell_catalog where spell_key = 'defibrillate')
  then
    update public.spell_catalog
    set spell_key = 'defibrillate',
        name = 'Defibrillate'
    where spell_key = 'defibulate';
  elsif exists (select 1 from public.spell_catalog where spell_key = 'defibulate') then
    delete from public.spell_catalog where spell_key = 'defibulate';
  end if;

end;
$$;

insert into public.spell_catalog (spell_key, name, school, spell_type, mana_cost, mana_label, summary, details, rarity, is_available, display_order, price_coin)
values
  ('emberbolt', 'Emberbolt', 'arcane', 'Ember', 8, '8 mana', '', '', 'Common', true, 1000, 600),
  ('scorch', 'Scorch', 'arcane', 'Ember', 12, '12 mana', '', '', 'Common', true, 1001, 800),
  ('flame-ring', 'Flame Ring', 'arcane', 'Ember', 18, '18 mana', '', '', 'Common', true, 1002, 2500),
  ('solar-flare', 'Solar Flare', 'arcane', 'Ember', 18, '18 mana', '', '', 'Common', true, 1003, 3000),
  ('radiance', 'Radiance', 'arcane', 'Ember', 45, '45 mana', '', '', 'Common', true, 1004, 10000),
  ('fireball', 'Fireball', 'arcane', 'Ember', 30, '30 mana', '', '', 'Common', true, 1005, 6500),
  ('sear', 'Sear', 'arcane', 'Ember', 35, '35 mana', '', '', 'Common', true, 1006, 9000),
  ('frostbite', 'Frostbite', 'arcane', 'Frost', 10, '10 mana', '', '', 'Common', true, 2007, 1000),
  ('ice-shard', 'Ice Shard', 'arcane', 'Frost', 11, '11 mana', '', '', 'Common', true, 2008, 1100),
  ('hypothermia', 'Hypothermia', 'arcane', 'Frost', 18, '18 mana', '', '', 'Common', true, 2009, 2400),
  ('ice-wall', 'Ice Wall', 'arcane', 'Frost', 25, '25 mana', '', '', 'Common', true, 2010, 4500),
  ('ice-cube', 'Ice Cube', 'arcane', 'Frost', 22, '22 mana', '', '', 'Common', true, 2011, 4800),
  ('christmas-tree', 'Christmas Tree', 'arcane', 'Frost', 25, '25 mana', '', '', 'Common', true, 2012, 7500),
  ('absolute-zero', 'Absolute Zero', 'arcane', 'Frost', 45, '45 mana', '', '', 'Common', true, 2013, 10000),
  ('sparkshot', 'Sparkshot', 'arcane', 'Lightning', 9, '9 mana', '', '', 'Common', true, 3014, 600),
  ('static-charge', 'Static Charge', 'arcane', 'Lightning', 20, '20 mana', '', '', 'Common', true, 3015, 2800),
  ('arc-shot', 'Arc Shot', 'arcane', 'Lightning', 32, '32 mana', '', '', 'Common', true, 3016, 6000),
  ('defibrillate', 'Defibrillate', 'arcane', 'Lightning', 10, '10 mana', '', '', 'Common', true, 3017, 5000),
  ('electric-explosion', 'Electric Explosion', 'arcane', 'Lightning', 20, '20 mana', '', '', 'Common', true, 3018, 1800),
  ('thunder-crash', 'Thunder Crash', 'arcane', 'Lightning', 38, '38 mana', '', '', 'Common', true, 3019, 8500),
  ('lightning-chain', 'Lightning Chain', 'arcane', 'Lightning', 38, '38 mana', '', '', 'Common', true, 3020, 10000),
  ('stone-fist', 'Stone Fist', 'nature', 'Earth', 12, '12 mana', '', '', 'Common', true, 4021, 900),
  ('quicksand', 'Quicksand', 'nature', 'Earth', 15, '15 mana', '', '', 'Common', true, 4022, 3000),
  ('earthen-spikes', 'Earthen Spikes', 'nature', 'Earth', 26, '26 mana', '', '', 'Common', true, 4023, 4000),
  ('earthquake', 'Earthquake', 'nature', 'Earth', 30, '30 mana', '', '', 'Common', true, 4024, 5000),
  ('wind-cutter', 'Wind Cutter', 'nature', 'Wind', 10, '10 mana', '', '', 'Common', true, 5025, 800),
  ('mighty-gust', 'Mighty Gust', 'nature', 'Wind', 15, '15 mana', '', '', 'Common', true, 5026, 2000),
  ('wind-be-with-me', 'Wind Be With Me', 'nature', 'Wind', 25, '25 mana', '', '', 'Common', true, 5027, 2500),
  ('gale-burst', 'Gale Burst', 'nature', 'Wind', 24, '24 mana', '', '', 'Common', true, 5028, 3500),
  ('pulse', 'Pulse', 'arcane', 'Energy', 15, '15 mana', '', '', 'Common', true, 6029, 1600),
  ('energy-shield', 'Energy Shield', 'arcane', 'Energy', 15, '15 mana', '', '', 'Common', true, 6030, 2400),
  ('mend-wounds', 'Mend Wounds', 'restoration', 'Defensive Support', 12, '12 mana', '', '', 'Common', true, 7031, 2000),
  ('greater-mend', 'Greater Mend', 'restoration', 'Defensive Support', 28, '28 mana', '', '', 'Common', true, 7032, 5500),
  ('antivenom', 'Antivenom', 'restoration', 'Defensive Support', 10, '10 mana', '', '', 'Common', true, 7033, 1200),
  ('fortify', 'Fortify', 'restoration', 'Defensive Support', 16, '16 mana', '', '', 'Common', true, 7034, 3000),
  ('iron-skin', 'Iron Skin', 'restoration', 'Defensive Support', 25, '25 mana', '', '', 'Common', true, 7035, 6000),
  ('shield', 'Shield', 'restoration', 'Defensive Support', 10, '10 mana', '', '', 'Common', true, 7036, 8000),
  ('cleanse', 'Cleanse', 'restoration', 'Defensive Support', 50, '50 mana', '', '', 'Common', true, 7037, 12000),
  ('revitalize', 'Revitalize', 'restoration', 'Defensive Support', 10, '10 mana', '', '', 'Common', true, 7038, 2500),
  ('golden-boy', 'Golden Boy', 'restoration', 'Defensive Support', 40, '40 mana', '', '', 'Common', true, 7039, 7500),
  ('insurance', 'Insurance', 'restoration', 'Defensive Support', 45, '45 mana', '', '', 'Common', true, 7040, 10000),
  ('counter-attack', 'Counter Attack', 'restoration', 'Defensive Support', 30, '30 mana', '', '', 'Common', true, 7041, 5000),
  ('retaliation', 'Retaliation', 'restoration', 'Defensive Support', 45, '45 mana', '', '', 'Common', true, 7042, 7500),
  ('internal-bleeding', 'Internal Bleeding', 'shadow', 'Offensive Support', 25, '25 mana', '', '', 'Common', true, 8043, 4500),
  ('strip', 'Strip', 'shadow', 'Offensive Support', 30, '30 mana', '', '', 'Common', true, 8044, 5500),
  ('demoralize', 'Demoralize', 'shadow', 'Offensive Support', 55, '55 mana', '', '', 'Common', true, 8045, 10000),
  ('weaken', 'Weaken', 'shadow', 'Offensive Support', 28, '28 mana', '', '', 'Common', true, 8046, 5000),
  ('cripple', 'Cripple', 'shadow', 'Offensive Support', 50, '50 mana', '', '', 'Common', true, 8047, 9000),
  ('enfeeblement', 'Enfeeblement', 'shadow', 'Offensive Support', 60, '60 mana', '', '', 'Common', true, 8048, 11000),
  ('dreadfall', 'Dreadfall', 'shadow', 'Offensive Support', 90, '90 mana', '', '', 'Common', true, 8049, 15000),
  ('whats-mine-is-yours', 'What''s Mine Is Yours', 'shadow', 'Offensive Support', 30, '30 mana', '', '', 'Common', true, 8050, 10000),
  ('judas', 'Judas', 'shadow', 'Offensive Support', 65, '65 mana', '', '', 'Common', true, 8051, 11000),
  ('jump-him', 'Jump Him', 'shadow', 'Offensive Support', 70, '70 mana', '', '', 'Common', true, 8052, 12500),
  ('follow-the-leader', 'Follow the Leader', 'shadow', 'Offensive Support', 45, '45 mana', '', '', 'Common', true, 8053, 8000),
  ('bloodthirsty', 'Bloodthirsty', 'shadow', 'Offensive Support', 30, '30 mana', '', '', 'Common', true, 8054, 6000),
  ('swiftness', 'Swiftness', 'rune', 'Enhancement', 14, '14 mana', '', '', 'Common', true, 9055, 2200),
  ('clarity', 'Clarity', 'rune', 'Enhancement', 10, '10 mana', '', '', 'Common', true, 9056, 1400),
  ('mana-surge', 'Mana Surge', 'rune', 'Enhancement', 18, '18 mana', '', '', 'Common', true, 9057, 4500),
  ('guided-strike', 'Guided Strike', 'rune', 'Enhancement', 10, '10 mana', '', '', 'Common', true, 9058, 1200),
  ('stabilize', 'Stabilize', 'rune', 'Enhancement', 10, '10 mana', '', '', 'Common', true, 9059, 9000),
  ('light-orb', 'Light Orb', 'arcane', 'Utility', 3, '3 mana', '', '', 'Common', true, 10060, 200),
  ('warmth', 'Warmth', 'arcane', 'Utility', 5, '5 mana', '', '', 'Common', true, 10061, 500),
  ('cooling', 'Cooling', 'arcane', 'Utility', 5, '5 mana', '', '', 'Common', true, 10062, 500),
  ('levitation', 'Levitation', 'arcane', 'Utility', 15, '15 mana', '', '', 'Common', true, 10063, 3500),
  ('seal', 'Seal', 'arcane', 'Utility', 12, '12 mana', '', '', 'Common', true, 10064, 1800),
  ('magecraft-detection', 'Magecraft Detection', 'arcane', 'Utility', 6, '6 mana', '', '', 'Common', true, 10065, 2500),
  ('purify-water', 'Purify Water', 'arcane', 'Utility', 5, '5 mana', '', '', 'Common', true, 10066, 400),
  ('silent-step', 'Silent Step', 'arcane', 'Utility', 14, '14 mana', '', '', 'Common', true, 10067, 3500),
  ('taunt', 'Taunt', 'arcane', 'Utility', 20, '20 mana', '', '', 'Common', true, 10068, 4500),
  ('entangle', 'Entangle', 'arcane', 'Utility', 35, '35 mana', '', '', 'Common', true, 10069, 10000),
  ('pure-chaos', 'Pure Chaos', 'arcane', 'Utility', 0, 'Mana decided by 3d20', 'Mana decided by 3d20. The next attack will be a random spell.', 'Mana decided by 3d20. The next attack will be a random spell.', 'Common', true, 10070, 10000),
  ('equilibrium', 'Equilibrium', 'arcane', 'Utility', 0, 'Free', 'Freely trade health and mana one-for-one, within table limits.', 'Freely trade health and mana one-for-one, within table limits.', 'Common', true, 10071, 10000),
  ('preparation', 'Preparation', 'arcane', 'Utility', 0, 'Free', '', '', 'Common', true, 10072, 10000)
on conflict (spell_key) do update
set name = excluded.name,
    school = excluded.school,
    spell_type = excluded.spell_type,
    mana_cost = excluded.mana_cost,
    mana_label = excluded.mana_label,
    summary = case when excluded.summary <> '' then excluded.summary else public.spell_catalog.summary end,
    details = case when excluded.details <> '' then excluded.details else public.spell_catalog.details end,
    rarity = public.spell_catalog.rarity,
    is_available = excluded.is_available,
    display_order = excluded.display_order,
    price_coin = excluded.price_coin;

update public.spell_catalog
set summary = replace(replace(replace(replace(replace(replace(summary, 'Sheild', 'Shield'), 'Intellegence', 'Intelligence'), 'recieve', 'receive'), 'begining', 'beginning'), 'resuraction', 'resurrection'), 'Chose', 'Choose'),
    details = replace(replace(replace(replace(replace(replace(details, 'Sheild', 'Shield'), 'Intellegence', 'Intelligence'), 'recieve', 'receive'), 'begining', 'beginning'), 'resuraction', 'resurrection'), 'Chose', 'Choose')
where spell_key in ('emberbolt', 'scorch', 'flame-ring', 'solar-flare', 'radiance', 'fireball', 'sear', 'frostbite', 'ice-shard', 'hypothermia', 'ice-wall', 'ice-cube', 'christmas-tree', 'absolute-zero', 'sparkshot', 'static-charge', 'arc-shot', 'defibrillate', 'electric-explosion', 'thunder-crash', 'lightning-chain', 'stone-fist', 'quicksand', 'earthen-spikes', 'earthquake', 'wind-cutter', 'mighty-gust', 'wind-be-with-me', 'gale-burst', 'pulse', 'energy-shield', 'mend-wounds', 'greater-mend', 'antivenom', 'fortify', 'iron-skin', 'shield', 'cleanse', 'revitalize', 'golden-boy', 'insurance', 'counter-attack', 'retaliation', 'internal-bleeding', 'strip', 'demoralize', 'weaken', 'cripple', 'enfeeblement', 'dreadfall', 'whats-mine-is-yours', 'judas', 'jump-him', 'follow-the-leader', 'bloodthirsty', 'swiftness', 'clarity', 'mana-surge', 'guided-strike', 'stabilize', 'light-orb', 'warmth', 'cooling', 'levitation', 'seal', 'magecraft-detection', 'purify-water', 'silent-step', 'taunt', 'entangle', 'pure-chaos', 'equilibrium', 'preparation');

insert into public.market_products (vendor_id, product_key, item_name, description, item_type, rarity, price_coin, stock_quantity, shop_section, quantity_step, catalog_item_key, product_kind, mana_cost, mana_label, is_available, display_order)
select
  v.id,
  'spell-' || s.spell_key,
  s.name,
  trim(concat_ws(' - ', nullif(s.mana_label, ''), nullif(coalesce(nullif(s.details, ''), nullif(s.summary, '')), ''))),
  'quest',
  s.rarity,
  s.price_coin,
  null,
  s.spell_type || ' Spells',
  1,
  s.spell_key,
  'spell',
  s.mana_cost,
  s.mana_label,
  s.is_available,
  s.display_order
from public.shop_vendors v
join public.spell_catalog s on s.spell_key in ('emberbolt', 'scorch', 'flame-ring', 'solar-flare', 'radiance', 'fireball', 'sear', 'frostbite', 'ice-shard', 'hypothermia', 'ice-wall', 'ice-cube', 'christmas-tree', 'absolute-zero', 'sparkshot', 'static-charge', 'arc-shot', 'defibrillate', 'electric-explosion', 'thunder-crash', 'lightning-chain', 'stone-fist', 'quicksand', 'earthen-spikes', 'earthquake', 'wind-cutter', 'mighty-gust', 'wind-be-with-me', 'gale-burst', 'pulse', 'energy-shield', 'mend-wounds', 'greater-mend', 'antivenom', 'fortify', 'iron-skin', 'shield', 'cleanse', 'revitalize', 'golden-boy', 'insurance', 'counter-attack', 'retaliation', 'internal-bleeding', 'strip', 'demoralize', 'weaken', 'cripple', 'enfeeblement', 'dreadfall', 'whats-mine-is-yours', 'judas', 'jump-him', 'follow-the-leader', 'bloodthirsty', 'swiftness', 'clarity', 'mana-surge', 'guided-strike', 'stabilize', 'light-orb', 'warmth', 'cooling', 'levitation', 'seal', 'magecraft-detection', 'purify-water', 'silent-step', 'taunt', 'entangle', 'pure-chaos', 'equilibrium', 'preparation')
where v.vendor_key = 'calostrynn-spells'
  and not exists (
    select 1 from public.market_products existing
    where existing.vendor_id = v.id
  )
  and not exists (select 1 from public.app_data_repairs where repair_key = 'calostrynn-shop-defaults-preexisting-2026-08-24')
on conflict (product_key) do nothing;

create or replace function public.spell_record_to_json(p_spell public.spell_catalog)
returns jsonb
language sql
stable
as $$
  select jsonb_build_object(
    'id', p_spell.id,
    'key', p_spell.spell_key,
    'name', p_spell.name,
    'school', p_spell.school,
    'type', p_spell.spell_type,
    'manaCost', p_spell.mana_cost,
    'manaLabel', p_spell.mana_label,
    'summary', p_spell.summary,
    'details', p_spell.details,
    'rarity', p_spell.rarity
  )
$$;

create or replace function public.safe_slug(p_value text)
returns text
language sql
immutable
as $$
  select coalesce(nullif(regexp_replace(lower(trim(coalesce(p_value, ''))), '[^a-z0-9]+', '-', 'g'), ''), 'entry')
$$;

create or replace function public.create_shop_vendor(
  p_session_token text,
  p_city_key text,
  p_patch jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_city public.cities%rowtype;
  v_patch jsonb := coalesce(p_patch, '{}'::jsonb);
  v_blueprint text := coalesce(nullif(v_patch->>'blueprintType', ''), 'market');
  v_name text := coalesce(nullif(trim(v_patch->>'name'), ''), 'New Shop');
  v_vendor public.shop_vendors%rowtype;
  v_source public.shop_vendors%rowtype;
  v_currency text;
begin
  v_profile := public.require_dm_profile(p_session_token);

  if v_blueprint not in ('market', 'blacksmith', 'armory', 'brewery', 'spell_registrar', 'library', 'stable', 'trading_post') then
    raise exception 'Unsupported shop blueprint.';
  end if;

  select * into v_city from public.cities where city_key = p_city_key;
  if v_city.id is null then raise exception 'City not found.'; end if;
  v_currency := case when p_city_key = 'calostrynn' then 'calostrynn' else 'common' end;

  insert into public.shop_vendors (
    city_key,
    vendor_key,
    name,
    npc_name,
    facility,
    category,
    blueprint_type,
    payout_character_id,
    is_custom,
    is_hidden,
    display_order
  )
  values (
    p_city_key,
    public.safe_slug(p_city_key || '-' || v_name || '-' || substring(gen_random_uuid()::text from 1 for 8)),
    v_name,
    coalesce(nullif(trim(v_patch->>'npcName'), ''), 'Shopkeeper'),
    coalesce(nullif(trim(v_patch->>'facility'), ''), initcap(replace(v_blueprint, '_', ' '))),
    coalesce(nullif(trim(v_patch->>'category'), ''), initcap(replace(v_blueprint, '_', ' '))),
    v_blueprint,
    nullif(v_patch->>'payoutCharacterId', '')::uuid,
    true,
    coalesce((v_patch->>'hidden')::boolean, false),
    coalesce((select max(display_order) + 10 from public.shop_vendors where city_key = p_city_key), 10)
  )
  returning * into v_vendor;

  if v_blueprint in ('blacksmith', 'armory', 'brewery') then
    select * into v_source
    from public.shop_vendors
    where vendor_key = case
      when v_blueprint = 'blacksmith' then 'calostrynn-blacksmith'
      when v_blueprint = 'armory' then 'calostrynn-armory'
      else 'calostrynn-brewery'
    end;

    insert into public.market_products (
      vendor_id,
      product_key,
      item_name,
      description,
      item_type,
      rarity,
      price_coin,
      currency_system_key,
      stock_quantity,
      catalog_item_key,
      shop_section,
      quantity_step,
      product_kind,
      document_author,
      document_content,
      document_pages,
      book_data,
      document_visibility,
      document_editor_user_id,
      is_available,
      display_order
    )
    select
      v_vendor.id,
      public.safe_slug(v_vendor.vendor_key || '-' || p.product_key),
      p.item_name,
      p.description,
      p.item_type,
      p.rarity,
      case when p_city_key = 'calostrynn' then p.price_coin else 0 end,
      v_currency,
      p.stock_quantity,
      p.catalog_item_key,
      p.shop_section,
      p.quantity_step,
      p.product_kind,
      p.document_author,
      p.document_content,
      p.document_pages,
      p.book_data,
      p.document_visibility,
      p.document_editor_user_id,
      p.is_available,
      p.display_order
    from public.market_products p
    where p.vendor_id = v_source.id;
  end if;

  update public.market_products
  set currency_system_key = 'common',
      price_coin = 0
  where vendor_id = v_vendor.id
    and v_vendor.city_key <> 'calostrynn';

  insert into public.shop_sections (vendor_id, section_key, section_name, display_order)
  select v_vendor.id, public.safe_slug(coalesce(nullif(trim(p.shop_section), ''), 'Wares')), coalesce(nullif(trim(p.shop_section), ''), 'Wares'), coalesce(min(p.display_order), 0)
  from public.market_products p
  where p.vendor_id = v_vendor.id
  group by coalesce(nullif(trim(p.shop_section), ''), 'Wares')
  on conflict (vendor_id, section_key) do update
  set section_name = excluded.section_name,
      display_order = least(public.shop_sections.display_order, excluded.display_order);

  insert into public.shop_sections (vendor_id, section_key, section_name, section_type, display_order, slot_count)
  select v_vendor.id, public.safe_slug(seed.section_name), seed.section_name, seed.section_type, seed.display_order, seed.slot_count
  from (values
    ('market', 'Wares', 'standard', 10, 0),
    ('blacksmith', 'Material Scales', 'standard', 10, 0),
    ('blacksmith', 'Runes', 'standard', 20, 0),
    ('blacksmith', 'Light Weapons', 'standard', 100, 0),
    ('blacksmith', 'Medium Weapons', 'standard', 110, 0),
    ('blacksmith', 'Heavy Weapons', 'standard', 120, 0),
    ('blacksmith', 'Magecraft Commissions', 'standard', 130, 0),
    ('blacksmith', 'Shield Creation', 'standard', 140, 0),
    ('blacksmith', 'Mythril Services', 'standard', 200, 0),
    ('blacksmith', 'Dragon Scale Refining', 'standard', 210, 0),
    ('armory', 'Material Scales', 'standard', 10, 0),
    ('armory', 'Armor Creation', 'standard', 100, 0),
    ('armory', 'Mythril Services', 'standard', 200, 0),
    ('armory', 'Dragon Scale Refining', 'standard', 210, 0),
    ('brewery', 'Brewing Supplies', 'standard', 10, 0),
    ('brewery', 'Finished Potions', 'standard', 20, 0),
    ('brewery', 'Brew Potion', 'standard', 100, 0),
    ('spell_registrar', 'Ember Spells', 'standard', 10, 0),
    ('spell_registrar', 'Frost Spells', 'standard', 20, 0),
    ('spell_registrar', 'Water Spells', 'standard', 21, 0),
    ('spell_registrar', 'Poison Spells', 'standard', 22, 0),
    ('spell_registrar', 'Lightning Spells', 'standard', 30, 0),
    ('spell_registrar', 'Earth Spells', 'standard', 40, 0),
    ('spell_registrar', 'Wind Spells', 'standard', 50, 0),
    ('spell_registrar', 'Energy Spells', 'standard', 60, 0),
    ('spell_registrar', 'Defensive Support Spells', 'standard', 70, 0),
    ('spell_registrar', 'Offensive Support Spells', 'standard', 80, 0),
    ('spell_registrar', 'Enhancement Spells', 'standard', 90, 0),
    ('spell_registrar', 'Utility Spells', 'standard', 100, 0),
    ('stable', 'Sale Stalls', 'sale', 10, 6),
    ('stable', 'Rental Stalls', 'rent', 20, 6),
    ('stable', 'Holding Pens', 'holding', 30, 6)
  ) as seed(blueprint_type, section_name, section_type, display_order, slot_count)
  where seed.blueprint_type = v_blueprint
  on conflict (vendor_id, section_key) do nothing;

  return public.get_discovered_cities(p_session_token);
end;
$$;

create or replace function public.create_market_product(
  p_session_token text,
  p_vendor_id uuid,
  p_patch jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_vendor public.shop_vendors%rowtype;
  v_patch jsonb := coalesce(p_patch, '{}'::jsonb);
  v_name text := coalesce(nullif(trim(v_patch->>'name'), ''), 'New Item');
  v_section text := coalesce(nullif(trim(v_patch->>'section'), ''), 'Wares');
  v_kind text;
  v_currency text;
  v_spell_type text;
  v_spell_key text;
  v_section_record public.shop_sections%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then
    raise exception 'Invalid or expired session.';
  end if;

  select * into v_vendor from public.shop_vendors where id = p_vendor_id;
  if v_vendor.id is null then raise exception 'Shop not found.'; end if;
  if not public.profile_can_manage_shop_vendor(v_profile, v_vendor) then
    raise exception 'You do not have permission to add products to this shop.';
  end if;

  if v_profile.role <> 'dm'::public.user_role
    and (not (v_patch ? 'stockQuantity') or jsonb_typeof(v_patch->'stockQuantity') = 'null')
  then
    raise exception 'Only the Dungeon Master can create infinite stock.';
  end if;

  v_kind := case
    when v_patch ? 'kind' and v_patch->>'kind' in ('item', 'spell', 'document', 'service') then v_patch->>'kind'
    when v_vendor.blueprint_type = 'spell_registrar' then 'spell'
    when v_vendor.blueprint_type = 'library' then 'document'
    else 'item'
  end;
  v_currency := case when v_vendor.city_key = 'calostrynn' then 'calostrynn' else 'common' end;

  if v_vendor.blueprint_type = 'stable' then
    v_kind := 'item';
    v_section := coalesce(nullif(trim(v_patch->>'section'), ''), 'Sale Stalls');

    if public.normalize_item_type(coalesce(v_patch->>'type', 'pet')) <> 'pet' then
      raise exception 'Stable listings can only sell or rent pets.';
    end if;

    select * into v_section_record
    from public.shop_sections
    where vendor_id = p_vendor_id
      and section_name = v_section;

    if v_section_record.id is null then
      raise exception 'Create that stable section before listing animals in it.';
    end if;

    if v_section_record.id is not null
      and v_section_record.slot_count > 0
      and (
        select count(*)::int
        from public.market_products p
        where p.vendor_id = p_vendor_id
          and coalesce(nullif(trim(p.shop_section), ''), 'Wares') = v_section
      ) >= v_section_record.slot_count
    then
      raise exception 'That stable section has no open listing slots.';
    end if;
  end if;

  if v_kind = 'spell' then
    v_spell_type := case
      when v_section in ('Ember', 'Frost', 'Water', 'Poison', 'Lightning', 'Earth', 'Wind', 'Energy', 'Defensive Support', 'Offensive Support', 'Enhancement', 'Utility') then v_section
      when regexp_replace(v_section, '\s+Spells$', '', 'i') in ('Ember', 'Frost', 'Water', 'Poison', 'Lightning', 'Earth', 'Wind', 'Energy', 'Defensive Support', 'Offensive Support', 'Enhancement', 'Utility') then regexp_replace(v_section, '\s+Spells$', '', 'i')
      else 'Utility'
    end;
    v_section := v_spell_type || ' Spells';
    v_spell_key := coalesce(nullif(v_patch->>'catalogItemKey', ''), public.catalog_key_for_name(v_name));
    if nullif(v_patch->>'catalogItemKey', '') is not null then
      select spell_type into strict v_spell_type from public.spell_catalog where spell_key = v_spell_key;
      v_section := v_spell_type || ' Spells';
    end if;

    insert into public.spell_catalog (spell_key, name, school, spell_type, mana_cost, mana_label, summary, details, rarity, is_available, display_order, price_coin)
    values (
      v_spell_key,
      v_name,
      'arcane',
      v_spell_type,
      greatest(0, coalesce(nullif(v_patch->>'manaCost', '')::int, 0)),
      greatest(0, coalesce(nullif(v_patch->>'manaCost', '')::int, 0))::text || ' mana',
      coalesce(v_patch->>'description', ''),
      coalesce(v_patch->>'description', ''),
      coalesce(nullif(v_patch->>'rarity', ''), 'Common')::public.item_rarity,
      true,
      coalesce((select max(display_order) + 10 from public.spell_catalog), 10),
      greatest(0, coalesce(nullif(v_patch->>'priceCoin', '')::int, 0))
    )
    on conflict (spell_key) do nothing;
  end if;

  insert into public.market_products (
    vendor_id,
    product_key,
    item_name,
    description,
    item_type,
    rarity,
    price_coin,
    currency_system_key,
    stock_quantity,
    catalog_item_key,
    shop_section,
    quantity_step,
    product_kind,
    mana_cost,
    mana_label,
    document_author,
    document_content,
    document_pages,
    book_data,
    document_visibility,
    document_editor_user_id,
    is_available,
    display_order
  )
  values (
    p_vendor_id,
    public.safe_slug(v_vendor.vendor_key || '-' || v_name || '-' || substring(gen_random_uuid()::text from 1 for 8)),
    v_name,
    coalesce(v_patch->>'description', ''),
    case
      when v_kind = 'spell' then 'misc'
      when v_kind = 'document' then 'book'
      when v_vendor.blueprint_type = 'stable' then 'pet'
      else public.normalize_item_type(coalesce(v_patch->>'type', 'misc'))
    end,
    coalesce(nullif(v_patch->>'rarity', ''), 'Common')::public.item_rarity,
    greatest(0, coalesce(nullif(v_patch->>'priceCoin', '')::int, 0)),
    case when v_currency = 'calostrynn' and v_patch ? 'currencySystemKey' and v_patch->>'currencySystemKey' = 'calostrynn' then 'calostrynn' else v_currency end,
    case
      when v_patch ? 'stockQuantity' and jsonb_typeof(v_patch->'stockQuantity') = 'null' then null
      when v_vendor.blueprint_type = 'stable' then greatest(0, coalesce(nullif(v_patch->>'stockQuantity', '')::numeric, 1))
      when v_patch ? 'stockQuantity' then greatest(0, (v_patch->>'stockQuantity')::numeric)
      else null
    end,
    coalesce(nullif(v_patch->>'catalogItemKey', ''), case when v_kind = 'spell' then v_spell_key else public.catalog_key_for_name(v_name) end),
    v_section,
    case when v_vendor.blueprint_type = 'stable' then 1 when v_patch ? 'quantityStep' and (v_patch->>'quantityStep')::numeric = 0.5 then 0.5 else 1 end,
    v_kind,
    case when v_kind = 'spell' then greatest(0, coalesce(nullif(v_patch->>'manaCost', '')::int, 0)) else 0 end,
    case when v_kind = 'spell' then greatest(0, coalesce(nullif(v_patch->>'manaCost', '')::int, 0))::text || ' mana' else '' end,
    left(trim(coalesce(v_patch->>'documentAuthor', '')), 160),
    coalesce(v_patch->>'documentContent', ''),
    case
      when v_patch ? 'documentPages' and jsonb_typeof(v_patch->'documentPages') = 'array'
        then (
          select coalesce(jsonb_agg(page.value #>> '{}' order by page.ordinality), '[]'::jsonb)
          from jsonb_array_elements(v_patch->'documentPages') with ordinality page(value,ordinality)
        )
      when length(coalesce(v_patch->>'documentContent', '')) > 0 then to_jsonb(array[coalesce(v_patch->>'documentContent', '')])
      else '[]'::jsonb
    end,
    case when v_patch ? 'bookData' then public.assert_book_data(v_patch->'bookData') else null end,
    case when v_patch ? 'documentVisibility' and v_patch->>'documentVisibility' = 'government' then 'government' else 'for_sale' end,
    nullif(v_patch->>'documentEditorUserId', '')::uuid,
    coalesce((v_patch->>'available')::boolean, true),
    coalesce((select max(display_order) + 10 from public.market_products where vendor_id = p_vendor_id), 10)
  );

  insert into public.shop_sections (vendor_id, section_key, section_name, section_type, display_order)
  values (
    p_vendor_id,
    public.safe_slug(v_section),
    v_section,
    case when v_vendor.blueprint_type = 'stable' then v_section_record.section_type else 'standard' end,
    coalesce((select max(display_order) + 10 from public.shop_sections where vendor_id = p_vendor_id), 10)
  )
  on conflict (vendor_id, section_key) do update
  set section_name = excluded.section_name,
      section_type = excluded.section_type;

  return public.get_discovered_cities(p_session_token);
end;
$$;

create or replace function public.delete_market_product(
  p_session_token text,
  p_product_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_product public.market_products%rowtype;
  v_vendor public.shop_vendors%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then
    raise exception 'Invalid or expired session.';
  end if;

  select * into v_product
  from public.market_products
  where id = p_product_id;

  if v_product.id is null then
    raise exception 'Shop product not found.';
  end if;

  select * into v_vendor from public.shop_vendors where id = v_product.vendor_id;
  if not public.profile_can_manage_shop_vendor(v_profile, v_vendor) then
    raise exception 'You do not have permission to delete products from this shop.';
  end if;

  delete from public.market_products
  where id = p_product_id;

  return public.get_discovered_cities(p_session_token);
end;
$$;

create or replace function public.create_shop_section(
  p_session_token text,
  p_vendor_id uuid,
  p_patch jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_vendor public.shop_vendors%rowtype;
  v_patch jsonb := coalesce(p_patch, '{}'::jsonb);
  v_name text := coalesce(nullif(trim(v_patch->>'name'), ''), 'Wares');
  v_section_type text := case when v_patch->>'sectionType' in ('sale', 'rent', 'holding') then v_patch->>'sectionType' else 'standard' end;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then
    raise exception 'Invalid or expired session.';
  end if;

  select * into v_vendor from public.shop_vendors where id = p_vendor_id;
  if v_vendor.id is null then raise exception 'Shop not found.'; end if;
  if not public.profile_can_manage_shop_vendor(v_profile, v_vendor) then
    raise exception 'You do not have permission to create sections in this shop.';
  end if;
  if v_vendor.blueprint_type <> 'stable' then
    v_section_type := 'standard';
  end if;

  insert into public.shop_sections (
    vendor_id,
    section_key,
    section_name,
    npc_name,
    role_label,
    section_type,
    slot_count,
    is_hidden,
    display_order
  )
  values (
    p_vendor_id,
    public.safe_slug(v_name),
    v_name,
    left(trim(coalesce(v_patch->>'npcName', '')), 120),
    left(trim(coalesce(v_patch->>'roleLabel', '')), 120),
    v_section_type,
    greatest(0, least(200, coalesce(nullif(v_patch->>'slotCount', '')::int, 0))),
    coalesce((v_patch->>'hidden')::boolean, false),
    coalesce(nullif(v_patch->>'order', '')::int, coalesce((select max(display_order) + 10 from public.shop_sections where vendor_id = p_vendor_id), 10))
  )
  on conflict (vendor_id, section_key) do update
  set section_name = excluded.section_name,
      npc_name = excluded.npc_name,
      role_label = excluded.role_label,
      section_type = excluded.section_type,
      slot_count = excluded.slot_count,
      is_hidden = excluded.is_hidden,
      display_order = excluded.display_order;

  return public.get_discovered_cities(p_session_token);
end;
$$;

create or replace function public.update_shop_section(
  p_session_token text,
  p_vendor_id uuid,
  p_section_id uuid,
  p_patch jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_vendor public.shop_vendors%rowtype;
  v_section public.shop_sections%rowtype;
  v_patch jsonb := coalesce(p_patch, '{}'::jsonb);
  v_name text;
  v_section_type text;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then
    raise exception 'Invalid or expired session.';
  end if;

  select * into v_vendor from public.shop_vendors where id = p_vendor_id;
  if v_vendor.id is null then raise exception 'Shop not found.'; end if;
  if not public.profile_can_manage_shop_vendor(v_profile, v_vendor) then
    raise exception 'You do not have permission to update sections in this shop.';
  end if;

  select * into v_section
  from public.shop_sections
  where id = p_section_id
    and vendor_id = p_vendor_id;

  if v_section.id is null then raise exception 'Shop section not found.'; end if;

  v_name := case when v_patch ? 'name' then coalesce(nullif(trim(v_patch->>'name'), ''), v_section.section_name) else v_section.section_name end;
  v_section_type := case
    when v_vendor.blueprint_type <> 'stable' then 'standard'
    when v_patch->>'sectionType' in ('sale', 'rent', 'holding') then v_patch->>'sectionType'
    else v_section.section_type
  end;

  update public.shop_sections
  set section_key = public.safe_slug(v_name),
      section_name = v_name,
      npc_name = case when v_patch ? 'npcName' then left(trim(coalesce(v_patch->>'npcName', '')), 120) else npc_name end,
      role_label = case when v_patch ? 'roleLabel' then left(trim(coalesce(v_patch->>'roleLabel', '')), 120) else role_label end,
      section_type = v_section_type,
      slot_count = case when v_patch ? 'slotCount' then greatest(0, least(200, (v_patch->>'slotCount')::int)) else slot_count end,
      is_hidden = case when v_patch ? 'hidden' then coalesce((v_patch->>'hidden')::boolean, false) else is_hidden end,
      display_order = case when v_patch ? 'order' then greatest(0, (v_patch->>'order')::int) else display_order end
  where id = v_section.id;

  if v_name <> v_section.section_name then
    update public.market_products
    set shop_section = v_name
    where vendor_id = p_vendor_id
      and coalesce(nullif(trim(shop_section), ''), 'Wares') = v_section.section_name;
  end if;

  return public.get_discovered_cities(p_session_token);
end;
$$;

create or replace function public.delete_market_section(
  p_session_token text,
  p_vendor_id uuid,
  p_section text
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_vendor public.shop_vendors%rowtype;
  v_section text := coalesce(nullif(trim(p_section), ''), 'Wares');
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then
    raise exception 'Invalid or expired session.';
  end if;

  select * into v_vendor
  from public.shop_vendors
  where id = p_vendor_id;

  if v_vendor.id is null then
    raise exception 'Shop not found.';
  end if;
  if not public.profile_can_manage_shop_vendor(v_profile, v_vendor) then
    raise exception 'You do not have permission to delete sections from this shop.';
  end if;

  delete from public.market_products
  where vendor_id = p_vendor_id
    and coalesce(nullif(trim(shop_section), ''), 'Wares') = v_section;

  delete from public.shop_sections
  where vendor_id = p_vendor_id
    and section_name = v_section;

  return public.get_discovered_cities(p_session_token);
end;
$$;

create or replace function public.delete_shop_vendor(
  p_session_token text,
  p_vendor_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_vendor public.shop_vendors%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then
    raise exception 'Invalid or expired session.';
  end if;

  select * into v_vendor
  from public.shop_vendors
  where id = p_vendor_id;

  if v_vendor.id is null then
    raise exception 'Shop not found.';
  end if;
  if not public.profile_can_manage_shop_vendor(v_profile, v_vendor) then
    raise exception 'You do not have permission to delete this shop.';
  end if;

  delete from public.shop_vendors
  where id = p_vendor_id;

  return public.get_discovered_cities(p_session_token);
end;
$$;

create or replace function public.stock_shop_from_inventory(
  p_session_token text,
  p_vendor_id uuid,
  p_item_id uuid,
  p_quantity numeric,
  p_price_coin int,
  p_section text
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_vendor public.shop_vendors%rowtype;
  v_item public.inventory_items%rowtype;
  v_catalog public.item_catalog%rowtype;
  v_section public.shop_sections%rowtype;
  v_quantity numeric := coalesce(p_quantity, 0);
  v_section_name text := coalesce(nullif(trim(p_section), ''), 'Wares');
  v_section_type text := 'standard';
  v_product_kind text := 'item';
  v_can_manage boolean := false;
  v_can_price_stable boolean := false;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then
    raise exception 'Invalid or expired session.';
  end if;

  select * into v_vendor from public.shop_vendors where id = p_vendor_id;
  if v_vendor.id is null then
    raise exception 'Shop not found.';
  end if;
  v_can_manage := public.profile_can_manage_shop_vendor(v_profile, v_vendor);
  v_can_price_stable := public.profile_can_price_stable_vendor(v_profile, v_vendor);
  if not v_can_manage and not v_can_price_stable then
    raise exception 'You do not have permission to stock this shop.';
  end if;
  if v_vendor.payout_character_id is null then
    raise exception 'Choose a payout character before stocking inventory.';
  end if;

  select * into v_item
  from public.inventory_items
  where id = p_item_id
    and character_id = v_vendor.payout_character_id
  for update;

  if v_item.id is null then
    raise exception 'Inventory item not found for this shopkeeper.';
  end if;
  if v_item.loadout_slot is not null then
    raise exception 'Equipped items cannot be stocked.';
  end if;
  if public.normalize_item_type(v_item.item_type) = 'currency' then
    raise exception 'Currency cannot be stocked as a shop product.';
  end if;
  select * into v_catalog from public.item_catalog
  where id = v_item.item_catalog_id
    or (v_item.item_catalog_id is null and not v_item.is_independent_item
      and item_key = public.catalog_key_for_name(v_item.item_name));
  if exists (select 1 from public.inventory_items child where child.parent_item_id = v_item.id) then
    raise exception 'Empty that storage item before listing it in a shop.';
  end if;
  if v_vendor.blueprint_type = 'stable' and public.normalize_item_type(v_item.item_type) <> 'pet' then
    raise exception 'Stable inventory can only stock pets.';
  end if;
  if v_vendor.blueprint_type <> 'stable' and public.normalize_item_type(v_item.item_type) = 'pet' then
    raise exception 'Pets belong in stable shops.';
  end if;

  select * into v_section
  from public.shop_sections
  where vendor_id = p_vendor_id
    and section_name = v_section_name;

  if v_section.id is null then
    raise exception 'Create that shop section before adding inventory to it.';
  end if;
  v_section_type := v_section.section_type;

  if v_vendor.blueprint_type = 'stable' then
    if v_section_type <> 'holding' then
      raise exception 'Animals must be added to Holding Pens first. Move them to sale or rent after pricing.';
    end if;
    if v_section.slot_count > 0
      and (
        select count(*)::int
        from public.market_products p
        where p.vendor_id = p_vendor_id
          and coalesce(nullif(trim(p.shop_section), ''), 'Wares') = v_section_name
      ) >= v_section.slot_count
    then
      raise exception 'That stable section has no open listing slots.';
    end if;
  else
    if not exists (
      select 1
      from public.market_products p
      where p.vendor_id = p_vendor_id
        and p.is_available
        and public.normalize_item_type(p.item_type) = public.normalize_item_type(v_item.item_type)
        and (
          coalesce(nullif(p.catalog_item_key, ''), public.catalog_key_for_name(p.item_name))
            = coalesce(v_catalog.item_key, public.catalog_key_for_name(v_item.item_name))
        )
    ) then
      raise exception 'That item is not actively listed by this shop.';
    end if;
  end if;

  v_quantity := public.assert_inventory_item_quantity(v_item, greatest(0.5, v_quantity));
  if v_item.is_storage or public.normalize_item_type(v_item.item_type) in ('pet', 'weapon', 'armor', 'shield', 'accessory', 'tool', 'book', 'spell book') then
    v_quantity := 1;
  end if;
  if v_quantity > v_item.quantity then
    raise exception 'Not enough quantity to stock.';
  end if;

  insert into public.market_products (
    vendor_id,
    product_key,
    item_name,
    item_display_name,
    description,
    item_type,
    rarity,
    price_coin,
    currency_system_key,
    stock_quantity,
    catalog_item_key,
    stocked_catalog_item_id,
    stocked_independent,
    shop_section,
    quantity_step,
    product_kind,
    item_is_accessory,
    item_is_storage,
    item_storage_capacity,
    item_modifiers,
    item_enchantment,
    item_rune_name,
    item_material,
    item_enhancement_count,
    item_is_two_handed,
    item_potion_strength,
    item_potion_property,
    item_potion_quality,
    item_spell_book_form,
    book_data, document_content, document_pages, document_author, document_visibility,
    is_available,
    display_order
  )
  values (
    p_vendor_id,
    public.safe_slug(v_vendor.vendor_key || '-' || v_item.item_name || '-' || substring(gen_random_uuid()::text from 1 for 8)),
    v_item.item_name,
    v_item.display_name,
    left(trim(coalesce(v_item.item_description, '')), 1500),
    public.normalize_item_type(v_item.item_type),
    v_item.rarity,
    case when v_section_type = 'holding' then 0 else greatest(0, coalesce(p_price_coin, 0)) end,
    'common',
    v_quantity,
    coalesce(v_catalog.item_key, public.catalog_key_for_name(v_item.item_name)),
    v_item.item_catalog_id,
    v_item.is_independent_item,
    v_section_name,
    public.inventory_item_quantity_step(v_item),
    case when v_item.item_type='book' then 'document' else v_product_kind end,
    v_item.is_accessory,
    v_item.is_storage,
    v_item.storage_capacity,
    coalesce(v_item.modifiers, '{}'::jsonb),
    v_item.enchantment,
    v_item.rune_name,
    v_item.material,
    v_item.enhancement_count,
    v_item.is_two_handed,
    v_item.potion_strength,
    v_item.potion_property,
    v_item.potion_quality,
    v_item.spell_book_form,
    v_item.book_data, v_item.item_description,
    case when v_item.book_data is not null then public.book_plain_pages(v_item.book_data) else to_jsonb(array[v_item.item_description]) end,
    coalesce(v_item.book_data->>'author',''), 'for_sale',
    true,
    coalesce((select max(display_order) + 10 from public.market_products where vendor_id = p_vendor_id), 10)
  );

  if v_quantity >= v_item.quantity then
    delete from public.inventory_items where id = v_item.id;
  else
    update public.inventory_items
    set quantity = quantity - v_quantity
    where id = v_item.id;
  end if;

  return public.get_discovered_cities(p_session_token);
end;
$$;









grant execute on function public.safe_slug(text) to anon, authenticated;
grant execute on function public.shop_section_record_to_json(public.shop_sections) to anon, authenticated;
grant execute on function public.market_product_record_to_json(public.market_products, boolean) to anon, authenticated;
grant execute on function public.profile_runs_shop_vendor(public.profiles, public.shop_vendors) to anon, authenticated;
grant execute on function public.profile_can_manage_shop_vendor(public.profiles, public.shop_vendors) to anon, authenticated;
grant execute on function public.profile_can_price_stable_vendor(public.profiles, public.shop_vendors) to anon, authenticated;
grant execute on function public.stable_section_type_for_product(public.market_products) to anon, authenticated;
grant execute on function public.create_shop_vendor(text, text, jsonb) to anon, authenticated;
grant execute on function public.create_shop_section(text, uuid, jsonb) to anon, authenticated;
grant execute on function public.update_shop_section(text, uuid, uuid, jsonb) to anon, authenticated;
grant execute on function public.create_market_product(text, uuid, jsonb) to anon, authenticated;
grant execute on function public.delete_market_product(text, uuid) to anon, authenticated;
grant execute on function public.delete_market_section(text, uuid, text) to anon, authenticated;
grant execute on function public.delete_shop_vendor(text, uuid) to anon, authenticated;
grant execute on function public.stock_shop_from_inventory(text, uuid, uuid, numeric, int, text) to anon, authenticated;

create or replace function public.character_spell_record_to_json(p_entry public.character_spells)
returns jsonb
language sql
stable
as $$
  select jsonb_build_object(
    'id', p_entry.id,
    'characterId', p_entry.character_id,
    'spellId', p_entry.spell_id,
    'active', p_entry.is_active,
    'slotIndex', p_entry.slot_index,
    'spell', jsonb_build_object(
      'id', s.id,
      'key', s.spell_key,
      'name', coalesce(nullif(p_entry.custom_name, ''), s.name),
      'school', s.school,
      'type', s.spell_type,
      'manaCost', coalesce(p_entry.custom_mana_cost, s.mana_cost),
      'manaLabel', case
        when p_entry.custom_mana_cost is not null then p_entry.custom_mana_cost::text || ' mana'
        else s.mana_label
      end,
      'summary', coalesce(nullif(p_entry.custom_summary, ''), s.summary),
      'details', coalesce(nullif(p_entry.custom_details, ''), s.details),
      'rarity', s.rarity
    )
  )
  from public.spell_catalog s
  where s.id = p_entry.spell_id
$$;

create or replace function public.character_has_active_battle(p_character_id uuid)
returns boolean
language sql
stable
set search_path = public
as $$
  select exists (
    select 1
    from public.combatants cb
    join public.battles b on b.id = cb.battle_id
    where cb.character_id = p_character_id
      and b.status = 'active'::public.battle_status
  )
$$;

create or replace function public.find_first_free_spell_slot(p_character_id uuid, p_spell_slots int)
returns int
language plpgsql
security definer
set search_path = public
as $$
declare
  v_slot int;
begin
  if p_spell_slots <= 0 then
    return null;
  end if;

  for v_slot in 0..greatest(p_spell_slots - 1, 0) loop
    if not exists (
      select 1
      from public.character_spells s
      where s.character_id = p_character_id
        and s.is_active
        and s.slot_index = v_slot
    ) then
      return v_slot;
    end if;
  end loop;

  return null;
end;
$$;

create or replace function public.get_character_spells(
  p_session_token text,
  p_character_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_character public.characters%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;

  select * into v_character
  from public.characters
  where id = p_character_id;

  if v_character.id is null then
    raise exception 'Character not found.';
  end if;

  if v_profile.role <> 'dm'::public.user_role
     and v_character.kind <> 'player'::public.character_kind then
    raise exception 'You do not have access to this character''s spells.';
  end if;

  return jsonb_build_object(
    'catalog', (
      select coalesce(jsonb_agg(public.spell_record_to_json(s) order by s.display_order, s.name), '[]'::jsonb)
      from public.spell_catalog s
      where s.is_available or v_profile.role = 'dm'::public.user_role
    ),
    'spells', (
      select coalesce(jsonb_agg(public.character_spell_record_to_json(cs) order by cs.is_active desc, cs.slot_index, (public.character_spell_record_to_json(cs)->'spell'->>'name')), '[]'::jsonb)
      from public.character_spells cs
      where cs.character_id = p_character_id
    ),
    'activeBattle', public.character_has_active_battle(p_character_id)
  );
end;
$$;

create or replace function public.grant_character_spell(
  p_session_token text,
  p_character_id uuid,
  p_spell_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_character public.characters%rowtype;
  v_slot int;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;

  v_character := public.assert_inventory_access(v_profile, p_character_id, true);

  if not exists (select 1 from public.spell_catalog where id = p_spell_id) then
    raise exception 'Spell not found.';
  end if;

  v_slot := public.find_first_free_spell_slot(p_character_id, v_character.spell_slots);

  insert into public.character_spells (character_id, spell_id, is_active, slot_index)
  values (p_character_id, p_spell_id, v_slot is not null, v_slot);

  return public.get_character_spells(p_session_token, p_character_id);
end;
$$;

create or replace function public.update_character_spell_details(
  p_session_token text,
  p_character_spell_id uuid,
  p_patch jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_entry public.character_spells%rowtype;
  v_patch jsonb := coalesce(p_patch, '{}'::jsonb);
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;

  select * into v_entry from public.character_spells where id = p_character_spell_id;
  if v_entry.id is null then raise exception 'Character spell not found.'; end if;

  perform public.assert_inventory_access(v_profile, v_entry.character_id, false);

  update public.character_spells
  set custom_name = case
        when v_patch ? 'name' then nullif(left(trim(coalesce(v_patch->>'name', '')), 120), '')
        else custom_name
      end,
      custom_summary = case
        when v_patch ? 'summary' then nullif(left(trim(coalesce(v_patch->>'summary', '')), 500), '')
        when v_patch ? 'details' then nullif(left(trim(coalesce(v_patch->>'details', '')), 500), '')
        else custom_summary
      end,
      custom_details = case
        when v_patch ? 'details' then nullif(left(trim(coalesce(v_patch->>'details', '')), 4000), '')
        else custom_details
      end,
      custom_mana_cost = case
        when v_patch ? 'manaCost' and nullif(trim(coalesce(v_patch->>'manaCost', '')), '') is not null then greatest(0, (v_patch->>'manaCost')::int)
        else custom_mana_cost
      end
  where id = p_character_spell_id
  returning * into v_entry;

  return public.get_character_spells(p_session_token, v_entry.character_id);
end;
$$;

create or replace function public.update_character_spell_state(
  p_session_token text,
  p_character_spell_id uuid,
  p_patch jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_entry public.character_spells%rowtype;
  v_character public.characters%rowtype;
  v_patch jsonb := coalesce(p_patch, '{}'::jsonb);
  v_active boolean;
  v_slot int;
  v_conflict public.character_spells%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;

  select * into v_entry from public.character_spells where id = p_character_spell_id;
  if v_entry.id is null then raise exception 'Character spell not found.'; end if;

  v_character := public.assert_inventory_access(v_profile, v_entry.character_id, false);

  if public.character_has_active_battle(v_entry.character_id) then
    raise exception 'Spell swapping is locked during combat.';
  end if;

  v_active := case when v_patch ? 'active' then (v_patch->>'active')::boolean else v_entry.is_active end;

  if not v_active then
    update public.character_spells
    set is_active = false,
        slot_index = null
    where id = p_character_spell_id;
    return public.get_character_spells(p_session_token, v_entry.character_id);
  end if;

  v_slot := case when v_patch ? 'slotIndex' and nullif(v_patch->>'slotIndex', '') is not null then (v_patch->>'slotIndex')::int else public.find_first_free_spell_slot(v_entry.character_id, v_character.spell_slots) end;

  if v_slot is null or v_slot < 0 or v_slot >= v_character.spell_slots then
    raise exception 'No active spell slot is available.';
  end if;

  select * into v_conflict
  from public.character_spells cs
  where cs.character_id = v_entry.character_id
    and cs.is_active
    and cs.slot_index = v_slot
    and cs.id <> v_entry.id
  limit 1;

  if v_conflict.id is not null then
    if v_entry.is_active and v_entry.slot_index is not null then
      update public.character_spells
      set slot_index = null
      where id = v_entry.id;

      update public.character_spells
      set slot_index = v_entry.slot_index
      where id = v_conflict.id;
    else
      update public.character_spells
      set is_active = false,
          slot_index = null
      where id = v_conflict.id;
    end if;
  end if;

  update public.character_spells
  set is_active = true,
      slot_index = v_slot
  where id = p_character_spell_id;

  return public.get_character_spells(p_session_token, v_entry.character_id);
end;
$$;

create or replace function public.delete_character_spell(
  p_session_token text,
  p_character_spell_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_entry public.character_spells%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;

  select * into v_entry from public.character_spells where id = p_character_spell_id;
  if v_entry.id is null then raise exception 'Character spell not found.'; end if;

  perform public.assert_inventory_access(v_profile, v_entry.character_id, false);

  delete from public.character_spells
  where id = p_character_spell_id;

  return public.get_character_spells(p_session_token, v_entry.character_id);
end;
$$;

create or replace function public.use_character_spell(
  p_session_token text,
  p_character_spell_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_entry public.character_spells%rowtype;
  v_spell public.spell_catalog%rowtype;
  v_character public.characters%rowtype;
  v_combatant public.combatants%rowtype;
  v_current_mana int;
  v_mana_cost int;
  v_remaining_mana int;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;

  select * into v_entry from public.character_spells where id = p_character_spell_id;
  if v_entry.id is null then raise exception 'Character spell not found.'; end if;

  if not v_entry.is_active then
    raise exception 'Only active spells can be used.';
  end if;

  v_character := public.assert_inventory_access(v_profile, v_entry.character_id, false);
  select * into v_spell from public.spell_catalog where id = v_entry.spell_id;
  v_mana_cost := coalesce(v_entry.custom_mana_cost, v_spell.mana_cost);

  select cb.* into v_combatant
  from public.combatants cb
  join public.battles b on b.id = cb.battle_id
  where cb.character_id = v_entry.character_id
    and b.status = 'active'::public.battle_status
  order by cb.created_at desc
  limit 1;

  v_current_mana := least(coalesce(v_combatant.current_mana, v_character.current_mana),
    public.character_battle_resource_max(v_character.id,'mana'));

  if v_current_mana < v_mana_cost then
    raise exception 'Not enough mana.';
  end if;

  v_remaining_mana := v_current_mana - v_mana_cost;

  if v_combatant.id is not null then
    update public.combatants
    set current_mana = v_remaining_mana
    where id = v_combatant.id;
  end if;

  update public.characters
  set current_mana = v_remaining_mana
  where id = v_character.id;

  return jsonb_build_object(
    'characterId', v_character.id,
    'currentMana', v_remaining_mana,
    'manaSpent', v_mana_cost,
    'spellName', coalesce(nullif(v_entry.custom_name, ''), v_spell.name)
  );
end;
$$;

create or replace function public.use_inventory_enchantment_spell(
  p_session_token text,
  p_character_id uuid,
  p_item_id uuid,
  p_spell_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_character public.characters%rowtype;
  v_item public.inventory_items%rowtype;
  v_spell public.spell_catalog%rowtype;
  v_combatant public.combatants%rowtype;
  v_current_mana int;
  v_remaining_mana int;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;

  v_character := public.assert_inventory_access(v_profile, p_character_id, false);

  select * into v_item
  from public.inventory_items
  where id = p_item_id
    and character_id = v_character.id;

  if v_item.id is null then raise exception 'Enchanted item not found.'; end if;
  if nullif(trim(coalesce(v_item.enchantment, '')), '') is null then raise exception 'That item has no spell enchantment.'; end if;

  select * into v_spell from public.spell_catalog where id = p_spell_id;
  if v_spell.id is null then raise exception 'Spell not found.'; end if;

  if lower(regexp_replace(v_item.enchantment, '[^a-z0-9]+', ' ', 'g')) <> lower(regexp_replace(v_spell.name, '[^a-z0-9]+', ' ', 'g'))
     and lower(regexp_replace(v_item.enchantment, '[^a-z0-9]+', ' ', 'g')) <> lower(regexp_replace(v_spell.spell_key, '[^a-z0-9]+', ' ', 'g')) then
    raise exception 'That spell does not match this item enchantment.';
  end if;

  select cb.* into v_combatant
  from public.combatants cb
  join public.battles b on b.id = cb.battle_id
  where cb.character_id = v_character.id
    and b.status = 'active'::public.battle_status
  order by cb.created_at desc
  limit 1;

  v_current_mana := least(coalesce(v_combatant.current_mana, v_character.current_mana),
    public.character_battle_resource_max(v_character.id,'mana'));
  if v_current_mana < v_spell.mana_cost then raise exception 'Not enough mana.'; end if;

  v_remaining_mana := v_current_mana - v_spell.mana_cost;

  if v_combatant.id is not null then
    update public.combatants set current_mana = v_remaining_mana where id = v_combatant.id;
  end if;

  update public.characters set current_mana = v_remaining_mana where id = v_character.id;

  return jsonb_build_object(
    'characterId', v_character.id,
    'currentMana', v_remaining_mana,
    'manaSpent', v_spell.mana_cost,
    'spellName', v_spell.name,
    'itemName', coalesce(v_item.display_name, v_item.item_name)
  );
end;
$$;

create or replace function public.use_spell_book_item(
  p_session_token text,
  p_character_id uuid,
  p_item_id uuid,
  p_target_character_id uuid,
  p_form int,
  p_caster_on_fire boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_battle_id uuid;
  v_statuses jsonb;
  v_count int;
  v_profile public.profiles%rowtype;
  v_character public.characters%rowtype;
  v_target public.characters%rowtype;
  v_item public.inventory_items%rowtype;
  v_caster_combatant public.combatants%rowtype;
  v_target_combatant public.combatants%rowtype;
  v_mana_cost int := 40;
  v_current_mana int;
  v_remaining_mana int;
  v_heal_amount int;
  v_restore_mana int;
  v_target_hp int;
  v_target_mana int;
  v_form int;
  v_caster_is_burning boolean := false;
  v_target_is_burning boolean := false;
  v_target_healing_blocked boolean := false;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;

  v_character := public.assert_inventory_access(v_profile, p_character_id, false);
  perform public.ensure_dm_testing_wallet(v_character.id);

  select * into v_item
  from public.inventory_items
  where id = p_item_id
    and character_id = v_character.id
    and public.normalize_item_type(item_type) = 'spell book'
    and lower(public.normalize_item_name(item_name)) in ('peaceful restoration spell book', 'intoxicate and prolong spell book') for update;

  if v_item.id is null then raise exception 'Spell book not found.'; end if;
  v_form := coalesce(v_item.spell_book_form, 1);

  if lower(public.normalize_item_name(v_item.item_name)) = 'intoxicate and prolong spell book' then
    select b.id into v_battle_id from public.battles b
    join public.combatants caster on caster.battle_id = b.id
    where b.status = 'active' and caster.character_id = v_character.id
    order by b.created_at desc limit 1 for update of b;
    if not found then raise exception 'The caster must be in an active battle.'; end if;

    select * into strict v_caster_combatant from public.combatants
      where battle_id = v_battle_id and character_id = v_character.id for update;
    select * into v_target_combatant from public.combatants
      where battle_id = v_battle_id and id = p_target_character_id for update;
    if not found then raise exception 'Choose a target in the same active battle.'; end if;
    if v_target_combatant.id = v_caster_combatant.id then raise exception 'Choose another combatant.'; end if;

    v_current_mana := least(v_caster_combatant.current_mana,
      public.character_battle_resource_max(v_character.id,'mana'));
    if v_current_mana < v_mana_cost then raise exception 'Not enough mana.'; end if;
    v_remaining_mana := v_current_mana - v_mana_cost;
    v_statuses := coalesce(v_target_combatant.statuses, '[]'::jsonb);
    if v_form = 1 then
      for v_stack in 1..8 loop
        v_statuses := public.add_battle_effect(v_statuses, 'poison');
      end loop;
      v_count := 8;
    elsif v_form = 2 then
      select count(*) filter (where active_poison),
        jsonb_agg(case when active_poison then
          jsonb_set(effect, '{duration}', to_jsonb(least(99, (effect->>'duration')::int + 3)))
          else effect end order by pos)
      into v_count, v_statuses
      from (
        select effect, pos, effect->>'key' = 'poison' and (effect->>'duration')::int > 0 as active_poison
        from jsonb_array_elements(v_target_combatant.statuses) with ordinality as entries(effect, pos)
      ) stacks;
      if v_count = 0 then raise exception 'That target has no active Poison stacks.'; end if;
      if v_statuses = v_target_combatant.statuses then raise exception 'All Poison stacks are already at 99 turns.'; end if;
    else
      raise exception 'Choose form 1 or 2.';
    end if;

    perform public.begin_battle_undo(v_battle_id, 'Intoxicate and Prolong');
    update public.combatants set statuses = v_statuses where id = v_target_combatant.id;
    update public.combatants set current_mana = v_remaining_mana where id = v_caster_combatant.id;
    update public.characters set current_mana = v_remaining_mana where id = v_character.id;
    perform set_config('app.battle_undo_id','',true);
    return jsonb_build_object(
      'spellName','Intoxicate and Prolong','form',v_form,'characterId',v_character.id,
      'targetCharacterId',v_target_combatant.character_id,'targetCombatantId',v_target_combatant.id,
      'currentMana',v_remaining_mana,'manaSpent',v_mana_cost,'stackCount',v_count,
      'targetCurrentHp',v_target_combatant.current_hp,'targetCurrentMana',v_target_combatant.current_mana
    );
  end if;

  select * into v_target
  from public.characters
  where id = p_target_character_id
    and kind = 'player'::public.character_kind;

  if v_target.id is null then raise exception 'Target ally not found.'; end if;
  if v_target.id = v_character.id then raise exception 'Peaceful Restoration must target an ally, not the caster.'; end if;
  if v_form not in (1, 2) then raise exception 'Choose Peaceful Restoration form 1 or form 2.'; end if;

  select cb.* into v_caster_combatant
  from public.combatants cb
  join public.battles b on b.id = cb.battle_id
  where cb.character_id = v_character.id
    and b.status = 'active'::public.battle_status
  order by cb.created_at desc
  limit 1;

  if v_caster_combatant.id is not null then
    v_caster_is_burning := exists (
      select 1 from jsonb_array_elements(v_caster_combatant.statuses) effect
      where effect->>'key' = 'burning' and coalesce((effect->>'duration')::int, 0) > 0
    );
    select cb.* into v_target_combatant
    from public.combatants cb
    where cb.battle_id = v_caster_combatant.battle_id
      and cb.character_id = v_target.id
    limit 1;

    if v_target_combatant.id is null then
      raise exception 'Peaceful Restoration can only target an ally in the same active battle.';
    end if;
    v_target_is_burning := exists (
      select 1 from jsonb_array_elements(v_target_combatant.statuses) effect
      where effect->>'key' = 'burning' and coalesce((effect->>'duration')::int, 0) > 0
    );
    v_target_healing_blocked := exists (
      select 1 from jsonb_array_elements(v_target_combatant.statuses) effect
      where effect->>'key' in ('burning', 'bleeding') and coalesce((effect->>'duration')::int, 0) > 0
    );
  end if;

  if v_form = 2 and v_caster_is_burning then raise exception 'Form 2 cannot be used while the caster is burning.'; end if;

  v_current_mana := least(coalesce(v_caster_combatant.current_mana, v_character.current_mana),
    public.character_battle_resource_max(v_character.id,'mana'));
  if v_current_mana < v_mana_cost then raise exception 'Not enough mana.'; end if;

  if v_form = 1 then
    if v_caster_is_burning then
      v_heal_amount := 20;
      v_restore_mana := 10;
    else
      v_heal_amount := 75;
      v_restore_mana := 25;
    end if;
  else
    v_heal_amount := 25;
    v_restore_mana := 75;
  end if;

  if v_target_healing_blocked then v_heal_amount := 0; end if;

  v_remaining_mana := v_current_mana - v_mana_cost;
  v_target_hp := least(public.character_battle_resource_max(v_target.id,'health'),
    coalesce(v_target_combatant.current_hp, v_target.current_hp) + v_heal_amount);
  v_target_mana := least(public.character_battle_resource_max(v_target.id,'mana'),
    coalesce(v_target_combatant.current_mana, v_target.current_mana) + v_restore_mana);

  if v_caster_combatant.id is not null then
    update public.combatants
    set current_mana = v_remaining_mana
    where id = v_caster_combatant.id;

    update public.combatants
    set current_hp = v_target_hp,
        current_mana = v_target_mana
    where id = v_target_combatant.id;
  end if;

  update public.characters
  set current_mana = v_remaining_mana
  where id = v_character.id;

  update public.characters
  set current_hp = v_target_hp,
      current_mana = v_target_mana
  where id = v_target.id;

  return jsonb_build_object(
    'characterId', v_character.id,
    'targetCharacterId', v_target.id,
    'currentMana', v_remaining_mana,
    'targetCurrentHp', v_target_hp,
    'targetCurrentMana', v_target_mana,
    'manaSpent', v_mana_cost,
    'spellName', 'Peaceful Restoration',
    'form', v_form,
    'healedHp', v_heal_amount,
    'restoredMana', v_restore_mana,
    'casterOnFire', v_caster_is_burning,
    'targetWasBurning', v_target_is_burning,
    'targetHealingBlocked', v_target_healing_blocked
  );
end;
$$;

grant execute on function public.spell_record_to_json(public.spell_catalog) to anon, authenticated;
grant execute on function public.character_spell_record_to_json(public.character_spells) to anon, authenticated;
grant execute on function public.character_has_active_battle(uuid) to anon, authenticated;
grant execute on function public.find_first_free_spell_slot(uuid, int) to anon, authenticated;
grant execute on function public.get_character_spells(text, uuid) to anon, authenticated;
grant execute on function public.grant_character_spell(text, uuid, uuid) to anon, authenticated;
grant execute on function public.update_character_spell_details(text, uuid, jsonb) to anon, authenticated;
grant execute on function public.update_character_spell_state(text, uuid, jsonb) to anon, authenticated;
grant execute on function public.delete_character_spell(text, uuid) to anon, authenticated;
grant execute on function public.use_character_spell(text, uuid) to anon, authenticated;
grant execute on function public.use_inventory_enchantment_spell(text, uuid, uuid, uuid) to anon, authenticated;
grant execute on function public.use_spell_book_item(text, uuid, uuid, uuid, int, boolean) to anon, authenticated;


-- ============================================================
-- ============================================================

-- Item catalog foundation.

create table if not exists public.loot_pools (
  id uuid primary key default gen_random_uuid(),
  pool_key text not null unique,
  name text not null,
  description text not null default '',
  display_order int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.loot_items (
  id uuid primary key default gen_random_uuid(),
  pool_id uuid not null references public.loot_pools(id) on delete cascade,
  item_name text not null,
  item_type text not null default 'misc',
  rarity public.item_rarity not null default 'Common',
  generator_biomes text[] not null default array['Any']::text[],
  difficulty_min int not null default 1 check (difficulty_min >= 1),
  difficulty_max int not null default 5 check (difficulty_max >= difficulty_min),
  loot_weight numeric not null default 1 check (loot_weight >= 0),
  tower_base_only boolean not null default false,
  is_stackable boolean not null default true,
  min_quantity numeric(12,1) not null default 1 check (min_quantity > 0),
  max_quantity numeric(12,1) not null default 1 check (max_quantity >= min_quantity),
  notes text not null default '',
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists loot_items_pool_idx on public.loot_items(pool_id);

create table if not exists public.loot_workbook_settings (
  id text primary key default 'default',
  settings jsonb not null default '{}'::jsonb,
  source jsonb not null default '{}'::jsonb,
  imported_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.loot_pools enable row level security;
alter table public.loot_items enable row level security;
alter table public.loot_workbook_settings enable row level security;

revoke all on public.loot_pools from anon, authenticated;
revoke all on public.loot_items from anon, authenticated;
revoke all on public.loot_workbook_settings from anon, authenticated;

drop trigger if exists loot_pools_touch_updated_at on public.loot_pools;
create trigger loot_pools_touch_updated_at
before update on public.loot_pools
for each row execute function public.touch_updated_at();

drop trigger if exists loot_items_touch_updated_at on public.loot_items;
create trigger loot_items_touch_updated_at
before update on public.loot_items
for each row execute function public.touch_updated_at();

drop trigger if exists loot_workbook_settings_touch_updated_at on public.loot_workbook_settings;
create trigger loot_workbook_settings_touch_updated_at
before update on public.loot_workbook_settings
for each row execute function public.touch_updated_at();

drop function if exists public.roll_loot_pool(text, uuid, int);
drop function if exists public.award_loot_item(text, uuid, uuid, int);
drop function if exists public.roll_loot_generator(text, text, int, text, text);
drop table if exists public.loot_generator_configs;
drop index if exists public.loot_items_generator_filter_idx;

alter table public.loot_items add column if not exists generator_biomes text[] not null default array['Any']::text[];
alter table public.loot_items add column if not exists difficulty_min int not null default 1 check (difficulty_min >= 1);
alter table public.loot_items add column if not exists difficulty_max int not null default 5 check (difficulty_max >= difficulty_min);
alter table public.loot_items add column if not exists loot_weight numeric not null default 1 check (loot_weight >= 0);
alter table public.loot_items add column if not exists tower_base_only boolean not null default false;
alter table public.loot_items add column if not exists is_stackable boolean not null default true;

alter table public.loot_items drop constraint if exists loot_item_type_valid;
alter table public.loot_items drop constraint if exists loot_items_item_type_valid;

do $$
begin
  if exists (
    select 1
    from pg_attribute
    where attrelid = 'public.loot_items'::regclass
      and attname = 'item_type'
      and not attisdropped
      and format_type(atttypid, atttypmod) <> 'text'
  ) then
    alter table public.loot_items
      alter column item_type type text using item_type::text;
  end if;

  if exists (
    select 1
    from pg_attribute
    where attrelid = 'public.loot_items'::regclass
      and attname = 'min_quantity'
      and not attisdropped
      and format_type(atttypid, atttypmod) <> 'numeric(12,1)'
  ) then
    alter table public.loot_items
      alter column min_quantity type numeric(12,1) using min_quantity::numeric;
  end if;

  if exists (
    select 1
    from pg_attribute
    where attrelid = 'public.loot_items'::regclass
      and attname = 'max_quantity'
      and not attisdropped
      and format_type(atttypid, atttypmod) <> 'numeric(12,1)'
  ) then
    alter table public.loot_items
      alter column max_quantity type numeric(12,1) using max_quantity::numeric;
  end if;
end;
$$;

alter table public.loot_items drop constraint if exists loot_items_min_quantity_check;
alter table public.loot_items drop constraint if exists loot_items_max_quantity_check;
alter table public.loot_items add constraint loot_items_min_quantity_check check (min_quantity > 0);
alter table public.loot_items add constraint loot_items_max_quantity_check check (max_quantity >= min_quantity);
alter table public.loot_items drop constraint if exists loot_items_no_ascendant;
alter table public.loot_items add column if not exists catalog_item_id uuid references public.item_catalog(id) on delete restrict;
alter table public.loot_items add column if not exists ascendant_approved boolean not null default false;
alter table public.loot_items drop constraint if exists loot_items_ascendant_requires_approval;
alter table public.loot_items add constraint loot_items_ascendant_requires_approval
  check (rarity::text <> 'Ascendant' or not is_active or (ascendant_approved and loot_weight > 0));
create unique index if not exists loot_items_catalog_item_id_unique on public.loot_items(catalog_item_id) where catalog_item_id is not null;

create index if not exists loot_items_workbook_filter_idx on public.loot_items(is_active, difficulty_min, difficulty_max, rarity);

alter table public.loot_items drop column if exists category;
alter table public.loot_items drop column if exists biomes;
alter table public.loot_items drop column if exists min_difficulty;
alter table public.loot_items drop column if exists max_difficulty;
alter table public.loot_items drop column if exists base_weight;
alter table public.loot_items drop column if exists weight;

create or replace function public.loot_pool_record_to_json(p_pool public.loot_pools)
returns jsonb
language sql
stable
as $$
  select jsonb_build_object(
    'id', p_pool.id,
    'key', p_pool.pool_key,
    'name', p_pool.name,
    'description', p_pool.description,
    'order', p_pool.display_order
  )
$$;


create or replace function public.is_currency_loot_item(p_item public.loot_items)
returns boolean
language sql
stable
as $$
  select exists (
    select 1
    from public.loot_pools p
    where p.id = p_item.pool_id
      and p.pool_key = 'catalog-currency'
  )
  or lower(p_item.item_name) in ('coin', 'callis', 'callor', 'cal')
$$;


create or replace function public.loot_item_record_to_json(p_item public.loot_items)
returns jsonb
language sql
stable
as $$
  select jsonb_build_object(
    'id', p_item.id,
    'poolId', p_item.pool_id,
    'name', p_item.item_name,
    'category', case when public.is_currency_loot_item(p_item) then 'currency' else p_item.item_type::text end,
    'biomes', to_jsonb(p_item.generator_biomes),
    'minDifficulty', p_item.difficulty_min,
    'maxDifficulty', p_item.difficulty_max,
    'type', case when public.is_currency_loot_item(p_item) then 'currency' else p_item.item_type::text end,
    'rarity', p_item.rarity,
    'minQuantity', p_item.min_quantity,
    'maxQuantity', p_item.max_quantity,
    'weight', p_item.loot_weight,
    'towerBaseOnly', p_item.tower_base_only,
    'stackable', p_item.is_stackable,
    'notes', p_item.notes,
    'active', p_item.is_active,
    'catalogId', p_item.catalog_item_id,
    'ascendantApproved', p_item.ascendant_approved,
    'rollQuantityStep',coalesce((select quantity_step from public.item_catalog where id=p_item.catalog_item_id),1)
  )
$$;


grant execute on function public.loot_pool_record_to_json(public.loot_pools) to anon, authenticated;
grant execute on function public.is_currency_loot_item(public.loot_items) to anon, authenticated;
grant execute on function public.loot_item_record_to_json(public.loot_items) to anon, authenticated;

-- Bootstrap only. An existing generator is authoritative until a DM imports a workbook.
-- CATALOG_LOOT_BOOTSTRAP_BEGIN
do $$
declare
  v_row jsonb;
  v_pool_id uuid;
  v_name text;
  v_type text;
  v_rarity text;
  v_biomes text[];
  v_min_difficulty int;
  v_max_difficulty int;
  v_min_quantity numeric;
  v_max_quantity numeric;
  v_stackable boolean;
  v_convertible boolean;
  v_scale_item text;
  v_scale_quantity numeric;
  v_material text;
  v_dragon_fragment boolean;
  v_can_be_enhanced boolean;
  v_can_be_enchanted boolean;
  v_notes text;
begin
  if exists (select 1 from public.app_data_repairs where repair_key = 'loot-workbook-seed-v1') then return; end if;
  insert into public.app_data_repairs (repair_key) values ('loot-workbook-seed-v1') on conflict do nothing;
  if not found or exists (select 1 from public.loot_items)
     or exists (select 1 from public.loot_workbook_settings) then return; end if;

  insert into public.loot_workbook_settings (id, settings, source, imported_at)
  values ('default', $settings${"biomes":["Any","Caves","Goblins","Elven","Volcano","Mountains","Snow","Voidlands"],"difficulties":[1,2,3,4,5],"poolSizes":["Night Encounter","Small Cave","Medium Cave","Large Cave","Dragon Lair","Tower Floor","Base"],"roomTypes":["Normal","Secret Room","Tower Boss Room"],"luckPotionOptions":["None","Lesser","Greater","Greatest"],"baseRollsByPoolSize":{"Night Encounter":5,"Small Cave":10,"Medium Cave":15,"Large Cave":20,"Dragon Lair":50,"Tower Floor":25,"Base":50},"poolMultipliers":{"Large Cave":1.33,"Dragon Lair":5,"Tower Floor":2,"Base":2},"roomMultipliers":{"Secret Room":2,"Tower Boss Room":2},"luckPotionMultipliers":{"None":{"legendary":1,"mythical":1},"Lesser":{"legendary":2,"mythical":2},"Greater":{"legendary":3,"mythical":3},"Greatest":{"legendary":3,"mythical":5}},"rareBoostRarities":["Rare","Epic","Legendary","Mythical"],"sourceFormulas":{}}$settings$::jsonb, jsonb_build_object('sheets', jsonb_build_array('Loot Table', 'Generator', 'Roll Helper', 'Settings'), 'importedRows', 165, 'source', 'RUN_THIS_IN_SUPABASE.sql workbook seed'), now())
  on conflict (id) do update
  set settings = excluded.settings,
      source = excluded.source,
      imported_at = excluded.imported_at;

  for v_row in select * from jsonb_array_elements($loot$[{"name":"Torch","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Common","weight":100.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Rope","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Common","weight":90.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Waist Pouch","type":"storage","pool":"Storage Catalog","poolKey":"catalog-storage","biomes":["Any"],"minDifficulty":1,"maxDifficulty":2,"rarity":"Common","weight":70.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Back Bag","type":"storage","pool":"Storage Catalog","poolKey":"catalog-storage","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Common","weight":60.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Leather","type":"fabric","pool":"Fabric Catalog","poolKey":"catalog-fabric","biomes":["Any","Goblins"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Common","weight":100.0,"minQuantity":1.0,"maxQuantity":10.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Jewlery","type":"accessory","pool":"Accessory Catalog","poolKey":"catalog-accessory","biomes":["Any","Goblins"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Common","weight":80.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Loose Arrows","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Common","weight":80.0,"minQuantity":3.0,"maxQuantity":25.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Cloth","type":"fabric","pool":"Fabric Catalog","poolKey":"catalog-fabric","biomes":["Any"],"minDifficulty":1,"maxDifficulty":2,"rarity":"Common","weight":80.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Fine Cloth","type":"fabric","pool":"Fabric Catalog","poolKey":"catalog-fabric","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Common","weight":75.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Coin","type":"currency","pool":"Currency Catalog","poolKey":"catalog-currency","biomes":["Any"],"minDifficulty":1,"maxDifficulty":2,"rarity":"Common","weight":80.0,"minQuantity":1.0,"maxQuantity":50.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Fishing Rod","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Caves"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Common","weight":60.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Hunting Trap","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Caves"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Common","weight":60.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Dried Rations","type":"food","pool":"Food Catalog","poolKey":"catalog-food","biomes":["Caves"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Common","weight":60.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Tattered Cloak","type":"fabric","pool":"Fabric Catalog","poolKey":"catalog-fabric","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Common","weight":60.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Leather Belt","type":"misc","pool":"Misc Catalog","poolKey":"catalog-misc","biomes":["Caves"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Common","weight":60.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Glass Flasks","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Common","weight":60.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Small Net","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Caves"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Common","weight":60.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Looks like a good walking stick","type":"misc","pool":"Misc Catalog","poolKey":"catalog-misc","biomes":["Caves"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Common","weight":60.0,"minQuantity":1.0,"maxQuantity":50.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Iron Scale","type":"ore","pool":"Ore Catalog","poolKey":"catalog-ore","biomes":["Any"],"minDifficulty":1,"maxDifficulty":4,"rarity":"Uncommon","weight":75.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"Iron Scale","convertScaleNumber":1,"material":"Iron","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Iron Sword","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":1,"maxDifficulty":4,"rarity":"Uncommon","weight":0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Iron Scale","convertScaleNumber":1.0,"material":"Iron","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Iron Armor","type":"armor","pool":"Armor Catalog","poolKey":"catalog-armor","biomes":["Any"],"minDifficulty":1,"maxDifficulty":4,"rarity":"Uncommon","weight":0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Iron Scale","convertScaleNumber":3.0,"material":"Iron","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Callis","type":"currency","pool":"Currency Catalog","poolKey":"catalog-currency","biomes":["Any"],"minDifficulty":2,"maxDifficulty":4,"rarity":"Uncommon","weight":60.0,"minQuantity":1.0,"maxQuantity":50.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Longbow","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":50.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":false,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Fur Skin","type":"fabric","pool":"Fabric Catalog","poolKey":"catalog-fabric","biomes":["Any","Goblins"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Uncommon","weight":60.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Light Duffle","type":"storage","pool":"Storage Catalog","poolKey":"catalog-storage","biomes":["Any"],"minDifficulty":2,"maxDifficulty":4,"rarity":"Uncommon","weight":50.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Steel Shovel","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":50.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Steel Scale","convertScaleNumber":1.0,"material":"Steel","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Steel Pickaxe","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":50.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Steel Scale","convertScaleNumber":1.0,"material":"Steel","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Steel Sword","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":50.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Steel Scale","convertScaleNumber":1.0,"material":"Steel","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Steel Axe","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":50.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Steel Scale","convertScaleNumber":1.0,"material":"Steel","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Spyglass","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Caves"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Uncommon","weight":50.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Smoke Bomb","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Caves"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Uncommon","weight":50.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Steel ring","type":"accessory","pool":"Accessory Catalog","poolKey":"catalog-accessory","biomes":["Caves"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Uncommon","weight":50.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"Steel Scale","convertScaleNumber":1,"material":"Steel","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Large Net","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Caves"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Uncommon","weight":50.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"An actual walking stick","type":"misc","pool":"Misc Catalog","poolKey":"catalog-misc","biomes":["Caves"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Uncommon","weight":50.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Steel Battleaxe","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":55.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Steel Scale","convertScaleNumber":2.0,"material":"Steel","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Steel Mace","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":55.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Steel Scale","convertScaleNumber":2.0,"material":"Steel","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Arcane Nector","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Uncommon","weight":50.0,"minQuantity":1.0,"maxQuantity":10.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Lesser Healing Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":45.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Lesser Swiftness Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":36.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Lesser Agility Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":36.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Lesser Strength Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":36.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Lesser Sorcery Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":36.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Lesser Mana Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":36.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Lesser Antidote Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":36.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Lesser Warming Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":36.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Lesser Cooling Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":36.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Lesser Night-Eye Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":36.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Lesser Thickskin Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":36.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Lesser Clear-Mind Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":36.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Lesser Wake-Up Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":30.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Lesser Clotting Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Uncommon","weight":36.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Callor","type":"currency","pool":"Currency Catalog","poolKey":"catalog-currency","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Rare","weight":35.0,"minQuantity":1.0,"maxQuantity":50.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Horse","type":"pet","pool":"Pet Catalog","poolKey":"catalog-pet","biomes":["Any"],"minDifficulty":1,"maxDifficulty":3,"rarity":"Rare","weight":35.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":true,"stackable":false,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"War Horse","type":"pet","pool":"Pet Catalog","poolKey":"catalog-pet","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Rare","weight":35.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":true,"stackable":false,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Quartz","type":"ore","pool":"Ore Catalog","poolKey":"catalog-ore","biomes":["Any","Goblins"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Rare","weight":40.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Heavy Duffle","type":"storage","pool":"Storage Catalog","poolKey":"catalog-storage","biomes":["Any"],"minDifficulty":2,"maxDifficulty":5,"rarity":"Rare","weight":35.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Steel Shield","type":"shield","pool":"Shield Catalog","poolKey":"catalog-shield","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Rare","weight":30.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Steel Scale","convertScaleNumber":1.0,"material":"Steel","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Mythril Pickaxe","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Any"],"minDifficulty":2,"maxDifficulty":4,"rarity":"Rare","weight":35.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Mythril Scale","convertScaleNumber":1.0,"material":"Mythril","canForgeDragonscaleScale":false,"canBeEnhanced":true,"canBeEnchanted":false,"notes":""},{"name":"Mythril Sword","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":2,"maxDifficulty":4,"rarity":"Rare","weight":35.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Mythril Scale","convertScaleNumber":1.0,"material":"Mythril","canForgeDragonscaleScale":false,"canBeEnhanced":true,"canBeEnchanted":true,"notes":""},{"name":"Mythril Dagger","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":2,"maxDifficulty":4,"rarity":"Rare","weight":35.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Mythril Scale","convertScaleNumber":0.5,"material":"Mythril","canForgeDragonscaleScale":false,"canBeEnhanced":true,"canBeEnchanted":true,"notes":""},{"name":"Mythril Axe","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Any"],"minDifficulty":2,"maxDifficulty":4,"rarity":"Rare","weight":35.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Mythril Scale","convertScaleNumber":1.0,"material":"Mythril","canForgeDragonscaleScale":false,"canBeEnhanced":true,"canBeEnchanted":true,"notes":""},{"name":"Mythril Battleaxe","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":2,"maxDifficulty":4,"rarity":"Rare","weight":30.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Mythril Scale","convertScaleNumber":2.0,"material":"Mythril","canForgeDragonscaleScale":false,"canBeEnhanced":true,"canBeEnchanted":true,"notes":""},{"name":"Mythril Mace","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":2,"maxDifficulty":4,"rarity":"Rare","weight":30.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Mythril Scale","convertScaleNumber":2.0,"material":"Mythril","canForgeDragonscaleScale":false,"canBeEnhanced":true,"canBeEnchanted":true,"notes":""},{"name":"Greater Wake-Up Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Rare","weight":18.0,"minQuantity":1.0,"maxQuantity":4.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greater Clotting Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Rare","weight":22.0,"minQuantity":1.0,"maxQuantity":4.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greater Clear-Mind Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Rare","weight":22.0,"minQuantity":1.0,"maxQuantity":4.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greater Thickskin Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Rare","weight":22.0,"minQuantity":1.0,"maxQuantity":4.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greater Night-Eye Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Rare","weight":22.0,"minQuantity":1.0,"maxQuantity":4.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greater Cooling Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Rare","weight":22.0,"minQuantity":1.0,"maxQuantity":4.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greater Warming Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Rare","weight":22.0,"minQuantity":1.0,"maxQuantity":4.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greater Antidote Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Rare","weight":22.0,"minQuantity":1.0,"maxQuantity":4.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greater Mana Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Rare","weight":22.0,"minQuantity":1.0,"maxQuantity":4.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greater Sorcery Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Rare","weight":22.0,"minQuantity":1.0,"maxQuantity":4.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greater Strength Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Rare","weight":22.0,"minQuantity":1.0,"maxQuantity":4.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greater Agility Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Rare","weight":22.0,"minQuantity":1.0,"maxQuantity":4.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greater Swiftness Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Rare","weight":22.0,"minQuantity":1.0,"maxQuantity":4.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greater Healing Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Rare","weight":28.0,"minQuantity":1.0,"maxQuantity":4.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Mythril Shield","type":"shield","pool":"Shield Catalog","poolKey":"catalog-shield","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Rare","weight":40.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Mythril Scale","convertScaleNumber":1.0,"material":"Mythril","canForgeDragonscaleScale":false,"canBeEnhanced":true,"canBeEnchanted":true,"notes":""},{"name":"Mythril Armor","type":"armor","pool":"Armor Catalog","poolKey":"catalog-armor","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Rare","weight":0,"minQuantity":1,"maxQuantity":1,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Mythril Scale","convertScaleNumber":3.0,"material":"Mythril","canForgeDragonscaleScale":false,"canBeEnhanced":true,"canBeEnchanted":false,"notes":""},{"name":"Vaylium Armor","type":"armor","pool":"Armor Catalog","poolKey":"catalog-armor","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Epic","weight":0,"minQuantity":1,"maxQuantity":1,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Vaylium Scale","convertScaleNumber":3.0,"material":"Vaylium","canForgeDragonscaleScale":false,"canBeEnhanced":true,"canBeEnchanted":false,"notes":""},{"name":"Vaylium Shield","type":"shield","pool":"Shield Catalog","poolKey":"catalog-shield","biomes":["Any"],"minDifficulty":4,"maxDifficulty":5,"rarity":"Epic","weight":25.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Vaylium Scale","convertScaleNumber":1.0,"material":"Vaylium","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Vaylium Battleaxe","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Epic","weight":15.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Vaylium Scale","convertScaleNumber":2.0,"material":"Vaylium","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Vaylium Mace","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Epic","weight":15.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Vaylium Scale","convertScaleNumber":2.0,"material":"Vaylium","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Vaylium Pickaxe","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Epic","weight":20.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Vaylium Scale","convertScaleNumber":1.0,"material":"Vaylium","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Vaylium Sword","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Epic","weight":20.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Vaylium Scale","convertScaleNumber":1.0,"material":"Vaylium","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Vaylium Dagger","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Epic","weight":20.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Vaylium Scale","convertScaleNumber":0.5,"material":"Vaylium","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Vaylium Axe","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Epic","weight":20.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Vaylium Scale","convertScaleNumber":1.0,"material":"Vaylium","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Magic Bow","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Epic","weight":25.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Fire Scroll","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Epic","weight":20.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Frost Scroll","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Epic","weight":20.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Lightning Scroll","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Epic","weight":20.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Earth Scroll","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Epic","weight":20.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Wind Scroll","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Epic","weight":20.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Energy Scroll","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Epic","weight":20.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Healing Scroll","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Epic","weight":20.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Enhancment Scroll","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Epic","weight":20.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Utility Scroll","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Epic","weight":25.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Mystery Tome","type":"book","pool":"Book Catalog","poolKey":"catalog-book","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Epic","weight":20.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"World Map Fragment","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Epic","weight":20.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"World History","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Epic","weight":20.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Emerald","type":"ore","pool":"Ore Catalog","poolKey":"catalog-ore","biomes":["Goblins","Caves"],"minDifficulty":2,"maxDifficulty":5,"rarity":"Epic","weight":30.0,"minQuantity":1.0,"maxQuantity":4.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Ruby","type":"ore","pool":"Ore Catalog","poolKey":"catalog-ore","biomes":["Goblins","Caves"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Epic","weight":20.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Ember Rune","type":"rune","pool":"Rune Catalog","poolKey":"catalog-rune","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Epic","weight":15.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Frost Rune","type":"rune","pool":"Rune Catalog","poolKey":"catalog-rune","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Epic","weight":15.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Lightning Rune","type":"rune","pool":"Rune Catalog","poolKey":"catalog-rune","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Epic","weight":15.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Earth Rune","type":"rune","pool":"Rune Catalog","poolKey":"catalog-rune","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Epic","weight":15.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Wind Rune","type":"rune","pool":"Rune Catalog","poolKey":"catalog-rune","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Epic","weight":15.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Mountain Rune","type":"rune","pool":"Rune Catalog","poolKey":"catalog-rune","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Epic","weight":11.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Random Accessory","type":"accessory","pool":"Accessory Catalog","poolKey":"catalog-accessory","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Epic","weight":30.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":false,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Dragonscale Sword","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":4,"maxDifficulty":5,"rarity":"Legendary","weight":5.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Dragonscale Scale","convertScaleNumber":1.0,"material":"Dragonscale","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Dragonscale Dagger","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":4,"maxDifficulty":5,"rarity":"Legendary","weight":5.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Dragonscale Scale","convertScaleNumber":0.5,"material":"Dragonscale","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Dragonscale Pickaxe","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Any"],"minDifficulty":4,"maxDifficulty":5,"rarity":"Legendary","weight":5.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Dragonscale Scale","convertScaleNumber":1.0,"material":"Dragonscale","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Dragonscale Axe","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Any"],"minDifficulty":4,"maxDifficulty":5,"rarity":"Legendary","weight":5.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Dragonscale Scale","convertScaleNumber":1.0,"material":"Dragonscale","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Dragonscale Shield","type":"shield","pool":"Shield Catalog","poolKey":"catalog-shield","biomes":["Any"],"minDifficulty":5,"maxDifficulty":5,"rarity":"Legendary","weight":3.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Dragonscale Scale","convertScaleNumber":1.0,"material":"Dragonscale","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Dragonscale Battleaxe","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":4,"maxDifficulty":5,"rarity":"Legendary","weight":5.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Dragonscale Scale","convertScaleNumber":2.0,"material":"Dragonscale","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Dragonscale Mace","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":4,"maxDifficulty":5,"rarity":"Legendary","weight":5.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Dragonscale Scale","convertScaleNumber":2.0,"material":"Dragonscale","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Mythril Scale","type":"ore","pool":"Ore Catalog","poolKey":"catalog-ore","biomes":["Any"],"minDifficulty":2,"maxDifficulty":4,"rarity":"Legendary","weight":5.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"Mythril Scale","convertScaleNumber":1,"material":"Mythril","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Vaylium Scale","type":"ore","pool":"Ore Catalog","poolKey":"catalog-ore","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":5.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"Vaylium Scale","convertScaleNumber":1,"material":"Vaylium","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Young Dragons Scales","type":"misc","pool":"Misc Catalog","poolKey":"catalog-misc","biomes":["Any"],"minDifficulty":4,"maxDifficulty":5,"rarity":"Legendary","weight":5.0,"minQuantity":19.0,"maxQuantity":80.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":true,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Ember Dragons Scales","type":"misc","pool":"Misc Catalog","poolKey":"catalog-misc","biomes":["Volcano","Caves"],"minDifficulty":4,"maxDifficulty":5,"rarity":"Legendary","weight":5.0,"minQuantity":19.0,"maxQuantity":80.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":true,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Frost Dragons Scales","type":"misc","pool":"Misc Catalog","poolKey":"catalog-misc","biomes":["Mountains","Snow"],"minDifficulty":4,"maxDifficulty":5,"rarity":"Legendary","weight":5.0,"minQuantity":19.0,"maxQuantity":80.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":true,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Storm Dragons Scales","type":"misc","pool":"Misc Catalog","poolKey":"catalog-misc","biomes":["Caves"],"minDifficulty":4,"maxDifficulty":5,"rarity":"Legendary","weight":5.0,"minQuantity":19.0,"maxQuantity":80.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":true,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Mountian Dragons Scales","type":"misc","pool":"Misc Catalog","poolKey":"catalog-misc","biomes":["Mountains","Caves"],"minDifficulty":4,"maxDifficulty":5,"rarity":"Legendary","weight":5.0,"minQuantity":19.0,"maxQuantity":80.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":true,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Cal","type":"currency","pool":"Currency Catalog","poolKey":"catalog-currency","biomes":["Any"],"minDifficulty":5,"maxDifficulty":5,"rarity":"Legendary","weight":5.0,"minQuantity":1.0,"maxQuantity":50.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Dragonscale Bow","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":4,"maxDifficulty":5,"rarity":"Legendary","weight":5.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":true,"convertScaleItem":"Dragonscale Scale","convertScaleNumber":1,"material":"Dragonscale","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Fire Spell Upgrade","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Elven"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":9.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Frost Spell Upgrade","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Elven"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":9.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Lightning Spell Upgrade","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Elven"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":9.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Earth Spell Upgrade","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Elven"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":9.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Wind Spell Upgrade","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Elven"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":9.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Energy Spell Upgrade","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Elven"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":9.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Healing Spell Upgrade","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Elven"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":9.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Enhancement Spell Upgrade","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Elven"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":9.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Utility Spell Upgrade","type":"quest","pool":"Quest Catalog","poolKey":"catalog-quest","biomes":["Elven"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":9.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Sapphire","type":"ore","pool":"Ore Catalog","poolKey":"catalog-ore","biomes":["Goblins","Caves"],"minDifficulty":4,"maxDifficulty":5,"rarity":"Legendary","weight":10.0,"minQuantity":1.0,"maxQuantity":2.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Legendary Weapon","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Legendary","weight":10.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greatest Healing Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":4.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greatest Swiftness Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":3.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greatest Agility Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":3.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greatest Strength Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":3.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greatest Sorcery Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":3.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greatest Mana Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":3.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greatest Antidote Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":3.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greatest Warming Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":3.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greatest Cooling Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":3.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greatest Night-Eye Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":3.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greatest Thinkskin Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":3.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greatest Clear-Mind Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":3.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greatest Wake-Up Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":2.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Greatest Clotting Potion","type":"potion","pool":"Potion Catalog","poolKey":"catalog-potion","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Legendary","weight":3.0,"minQuantity":1.0,"maxQuantity":3.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Bag of Holding","type":"storage","pool":"Storage Catalog","poolKey":"catalog-storage","biomes":["Any"],"minDifficulty":3,"maxDifficulty":5,"rarity":"Mythical","weight":2.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Void Rune","type":"rune","pool":"Rune Catalog","poolKey":"catalog-rune","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Mythical","weight":2.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Elder Dragons Scales","type":"misc","pool":"Misc Catalog","poolKey":"catalog-misc","biomes":["Elven"],"minDifficulty":5,"maxDifficulty":5,"rarity":"Mythical","weight":2.0,"minQuantity":19.0,"maxQuantity":100.0,"towerBaseOnly":true,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":true,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Void Dragon Scales","type":"misc","pool":"Misc Catalog","poolKey":"catalog-misc","biomes":["Voidlands"],"minDifficulty":5,"maxDifficulty":5,"rarity":"Mythical","weight":2.0,"minQuantity":19.0,"maxQuantity":100.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":true,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Father's Belt","type":"weapon","pool":"Weapon Catalog","poolKey":"catalog-weapon","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Mythical","weight":2.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Blanket","type":"fabric","pool":"Fabric Catalog","poolKey":"catalog-fabric","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Common","weight":10.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Cooking Pots","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Common","weight":10.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Ink and Paper","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Common","weight":10.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Lock","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Common","weight":10.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Standard Hammer","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Common","weight":10.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Standard Axe","type":"tool","pool":"Tool Catalog","poolKey":"catalog-tool","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Common","weight":10.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Winter Wear","type":"fabric","pool":"Fabric Catalog","poolKey":"catalog-fabric","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Uncommon","weight":10.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Heat Wear","type":"fabric","pool":"Fabric Catalog","poolKey":"catalog-fabric","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Uncommon","weight":10.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Rainproof Wear","type":"fabric","pool":"Fabric Catalog","poolKey":"catalog-fabric","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Uncommon","weight":5.0,"minQuantity":1.0,"maxQuantity":1.0,"towerBaseOnly":false,"stackable":false,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""},{"name":"Dog","type":"pet","pool":"Pet Catalog","poolKey":"catalog-pet","biomes":["Any"],"minDifficulty":1,"maxDifficulty":5,"rarity":"Epic","weight":5.0,"minQuantity":1.0,"maxQuantity":5.0,"towerBaseOnly":false,"stackable":true,"convertible":false,"convertScaleItem":"","convertScaleNumber":0,"material":"","canForgeDragonscaleScale":false,"canBeEnhanced":false,"canBeEnchanted":false,"notes":""}]$loot$::jsonb) loop
    v_name := public.normalize_item_name(v_row->>'name');
    v_type := public.normalize_item_type(v_row->>'type');
    v_rarity := coalesce(nullif(v_row->>'rarity', ''), 'Common');
    v_min_difficulty := greatest(1, coalesce((v_row->>'minDifficulty')::int, 1));
    v_max_difficulty := greatest(v_min_difficulty, coalesce((v_row->>'maxDifficulty')::int, v_min_difficulty));
    v_stackable := coalesce((v_row->>'stackable')::boolean, true);
    v_convertible := coalesce((v_row->>'convertible')::boolean, false);
    v_scale_item := public.normalize_item_name(coalesce(v_row->>'convertScaleItem', ''));
    v_scale_quantity := coalesce((v_row->>'convertScaleNumber')::numeric, 0);
    v_material := coalesce(nullif(trim(v_row->>'material'), ''), regexp_replace(v_scale_item, '\s+Scale$', '', 'i'));
    v_dragon_fragment := coalesce((v_row->>'canForgeDragonscaleScale')::boolean, false);
    v_can_be_enhanced := coalesce((v_row->>'canBeEnhanced')::boolean, false);
    v_can_be_enchanted := coalesce((v_row->>'canBeEnchanted')::boolean, false);
    v_notes := coalesce(v_row->>'notes', '');
    v_min_quantity := greatest(case when v_type in ('material', 'ore') then 0.5 else 1 end, coalesce((v_row->>'minQuantity')::numeric, 1));
    v_max_quantity := greatest(v_min_quantity, case when v_type in ('material', 'ore') then 0.5 else 1 end, coalesce((v_row->>'maxQuantity')::numeric, v_min_quantity));

    select coalesce(array_agg(value), array['Any']::text[]) into v_biomes
    from jsonb_array_elements_text(coalesce(v_row->'biomes', '["Any"]'::jsonb)) as value;
    if coalesce(array_length(v_biomes, 1), 0) = 0 then
      v_biomes := array['Any']::text[];
    end if;

    insert into public.loot_pools (pool_key, name, description, display_order)
    values (coalesce(nullif(v_row->>'poolKey', ''), 'catalog-' || v_type), coalesce(nullif(v_row->>'pool', ''), initcap(replace(v_type, '-', ' ')) || ' Catalog'), 'Imported item catalog group.', 100)
    on conflict (pool_key) do update
    set name = excluded.name,
        description = excluded.description
    returning id into v_pool_id;

    insert into public.loot_items (pool_id, item_name, item_type, rarity, generator_biomes, difficulty_min, difficulty_max, loot_weight, tower_base_only, is_stackable, min_quantity, max_quantity, notes, is_active)
    values (v_pool_id, v_name, v_type, v_rarity::public.item_rarity, v_biomes, v_min_difficulty, v_max_difficulty, greatest(0, coalesce((v_row->>'weight')::numeric, 0)), coalesce((v_row->>'towerBaseOnly')::boolean, false), v_stackable, v_min_quantity, v_max_quantity, v_notes, true);

    perform public.upsert_item_catalog_entry(v_name, v_type, v_rarity, coalesce(nullif(v_row->>'pool', ''), 'Loot Catalog'), array[]::text[], public.item_quantity_step(v_name, v_type), v_stackable, '{}'::jsonb, v_material, false, case when v_type = 'storage' then public.catalog_storage_capacity(v_name) else 0 end, v_notes, true, 100, v_can_be_enhanced, v_can_be_enchanted);

    update public.item_catalog
    set can_be_enhanced = v_can_be_enhanced,
        can_be_enchanted = v_can_be_enchanted,
        material = case when v_material <> '' then v_material else material end,
        is_stackable = v_stackable,
        quantity_step = public.item_quantity_step(v_name, v_type)
    where item_key = public.catalog_key_for_name(v_name) and revision = 0
      and not exists (select 1 from public.inventory_items i where i.item_catalog_id = item_catalog.id);

    if v_convertible and v_scale_item <> '' and v_scale_quantity > 0 then
      perform public.upsert_material_conversion_recipe(v_name, v_name, v_type, v_rarity, coalesce(nullif(v_material, ''), regexp_replace(v_scale_item, '\s+Scale$', '', 'i')), v_scale_item, v_scale_quantity, 100);
    end if;

    if v_dragon_fragment then
      perform public.upsert_dragon_scale_fragment(v_name, v_type, v_rarity, 100);
    end if;
  end loop;
end $$;
-- CATALOG_LOOT_BOOTSTRAP_END

-- Approved workbook correction: preserve the recipe row and every other field.
-- CATALOG_BOW_REPAIR_BEGIN
with applied as (
  insert into public.app_data_repairs (repair_key)
  values ('dragonscale-bow-one-scale-v1')
  on conflict do nothing returning repair_key
)
update public.material_conversion_recipes
set scale_quantity = 1
where recipe_key = 'dragonscale-bow' and scale_quantity = 2
  and lower(scale_item_name) = 'dragonscale scale' and exists (select 1 from applied);
-- CATALOG_BOW_REPAIR_END

-- ============================================================
-- ============================================================

-- Personal Scroll foundation.

create table if not exists public.personal_scrolls (
  profile_id uuid primary key references public.profiles(id) on delete cascade,
  content_html text not null default '<p><br></p>',
  drawing_data_url text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.personal_scrolls enable row level security;
revoke all on public.personal_scrolls from anon, authenticated;

drop trigger if exists personal_scrolls_touch_updated_at on public.personal_scrolls;
create trigger personal_scrolls_touch_updated_at
before update on public.personal_scrolls
for each row execute function public.touch_updated_at();

create or replace function public.personal_scroll_record_to_json(p_scroll public.personal_scrolls)
returns jsonb
language sql
stable
as $$
  select jsonb_build_object(
    'profileId', p_scroll.profile_id,
    'contentHtml', p_scroll.content_html,
    'drawingDataUrl', p_scroll.drawing_data_url,
    'updatedAt', p_scroll.updated_at
  )
$$;

create or replace function public.get_personal_scroll(p_session_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_scroll public.personal_scrolls%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;

  insert into public.personal_scrolls (profile_id)
  values (v_profile.id)
  on conflict (profile_id) do nothing;

  select * into v_scroll
  from public.personal_scrolls
  where profile_id = v_profile.id;

  return public.personal_scroll_record_to_json(v_scroll);
end;
$$;

create or replace function public.update_personal_scroll(
  p_session_token text,
  p_content_html text,
  p_drawing_data_url text
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_scroll public.personal_scrolls%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;

  insert into public.personal_scrolls (
    profile_id,
    content_html,
    drawing_data_url
  )
  values (
    v_profile.id,
    coalesce(nullif(p_content_html, ''), '<p><br></p>'),
    coalesce(p_drawing_data_url, '')
  )
  on conflict (profile_id) do update
  set content_html = excluded.content_html,
      drawing_data_url = excluded.drawing_data_url;

  select * into v_scroll
  from public.personal_scrolls
  where profile_id = v_profile.id;

  return public.personal_scroll_record_to_json(v_scroll);
end;
$$;

grant execute on function public.personal_scroll_record_to_json(public.personal_scrolls) to anon, authenticated;
grant execute on function public.get_personal_scroll(text) to anon, authenticated;
grant execute on function public.update_personal_scroll(text, text, text) to anon, authenticated;


-- ============================================================
-- ============================================================

-- Trades and notifications foundation.

create table if not exists public.campaign_notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_user_id uuid references public.profiles(id) on delete cascade,
  title text not null,
  body text not null default '',
  notice_kind text not null default 'notice' check (notice_kind in ('notice', 'trade', 'announcement', 'system')),
  source_type text,
  source_id uuid,
  location_name text not null default '',
  read_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists campaign_notifications_recipient_idx on public.campaign_notifications(recipient_user_id, read_at, created_at desc);
create index if not exists campaign_notifications_source_idx on public.campaign_notifications(source_type, source_id);

create table if not exists public.trade_offers (
  id uuid primary key default gen_random_uuid(),
  sender_user_id uuid not null references public.profiles(id) on delete cascade,
  recipient_user_id uuid not null references public.profiles(id) on delete cascade,
  sender_character_id uuid not null references public.characters(id) on delete cascade,
  target_character_id uuid not null references public.characters(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'accepted', 'declined', 'cancelled')),
  offer_note text not null default '',
  request_note text not null default '',
  offered_item_id uuid references public.inventory_items(id) on delete set null,
  offered_item_name text not null default '',
  offered_quantity numeric(12,1) not null default 1 check (offered_quantity > 0),
  requested_item_id uuid references public.inventory_items(id) on delete set null,
  requested_item_name text not null default '',
  requested_quantity numeric(12,1) not null default 1 check (requested_quantity > 0),
  offered_items jsonb not null default '[]'::jsonb check (jsonb_typeof(offered_items) = 'array'),
  requested_items jsonb not null default '[]'::jsonb check (jsonb_typeof(requested_items) = 'array'),
  offered_currency jsonb not null default '[]'::jsonb check (jsonb_typeof(offered_currency) = 'array'),
  requested_currency jsonb not null default '[]'::jsonb check (jsonb_typeof(requested_currency) = 'array'),
  message text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists trade_offers_sender_idx on public.trade_offers(sender_user_id, status, created_at desc);
create index if not exists trade_offers_recipient_idx on public.trade_offers(recipient_user_id, status, created_at desc);

alter table public.trade_offers
  add column if not exists offered_item_id uuid references public.inventory_items(id) on delete set null,
  add column if not exists offered_item_name text not null default '',
  add column if not exists offered_quantity numeric(12,1) not null default 1 check (offered_quantity > 0),
  add column if not exists requested_item_id uuid references public.inventory_items(id) on delete set null,
  add column if not exists requested_item_name text not null default '',
  add column if not exists requested_quantity numeric(12,1) not null default 1 check (requested_quantity > 0),
  add column if not exists offered_items jsonb not null default '[]'::jsonb check (jsonb_typeof(offered_items) = 'array'),
  add column if not exists requested_items jsonb not null default '[]'::jsonb check (jsonb_typeof(requested_items) = 'array'),
  add column if not exists offered_currency jsonb not null default '[]'::jsonb check (jsonb_typeof(offered_currency) = 'array'),
  add column if not exists requested_currency jsonb not null default '[]'::jsonb check (jsonb_typeof(requested_currency) = 'array');

alter table public.campaign_notifications enable row level security;
alter table public.trade_offers enable row level security;
revoke all on public.campaign_notifications from anon, authenticated;
revoke all on public.trade_offers from anon, authenticated;

drop trigger if exists trade_offers_touch_updated_at on public.trade_offers;
create trigger trade_offers_touch_updated_at
before update on public.trade_offers
for each row execute function public.touch_updated_at();

create or replace function public.notification_record_to_json(p_notice public.campaign_notifications)
returns jsonb
language sql
stable
as $$
  select jsonb_build_object(
    'id', p_notice.id,
    'title', p_notice.title,
    'body', p_notice.body,
    'kind', p_notice.notice_kind,
    'sourceType', p_notice.source_type,
    'sourceId', p_notice.source_id,
    'readAt', p_notice.read_at,
    'createdAt', p_notice.created_at
  )
$$;

create or replace function public.trade_offer_record_to_json(p_trade public.trade_offers)
returns jsonb
language sql
stable
as $$
  select jsonb_build_object(
    'id', p_trade.id,
    'senderUserId', p_trade.sender_user_id,
    'recipientUserId', p_trade.recipient_user_id,
    'senderCharacterId', p_trade.sender_character_id,
    'targetCharacterId', p_trade.target_character_id,
    'senderCharacterName', coalesce((select c.name from public.characters c where c.id = p_trade.sender_character_id), 'Unknown'),
    'targetCharacterName', coalesce((select c.name from public.characters c where c.id = p_trade.target_character_id), 'Unknown'),
    'status', p_trade.status,
    'offerNote', p_trade.offer_note,
    'requestNote', p_trade.request_note,
    'offeredItemId', p_trade.offered_item_id,
    'offeredItemName', p_trade.offered_item_name,
    'offeredQuantity', p_trade.offered_quantity,
    'requestedItemId', p_trade.requested_item_id,
    'requestedItemName', p_trade.requested_item_name,
    'requestedQuantity', p_trade.requested_quantity,
    'offeredItems', case
      when jsonb_array_length(coalesce(p_trade.offered_items, '[]'::jsonb)) > 0 then p_trade.offered_items
      when p_trade.offered_item_id is not null then jsonb_build_array(jsonb_build_object(
        'itemId', p_trade.offered_item_id,
        'name', p_trade.offered_item_name,
        'quantity', p_trade.offered_quantity
      ))
      else '[]'::jsonb
    end,
    'requestedItems', case
      when jsonb_array_length(coalesce(p_trade.requested_items, '[]'::jsonb)) > 0 then p_trade.requested_items
      when p_trade.requested_item_id is not null then jsonb_build_array(jsonb_build_object(
        'itemId', p_trade.requested_item_id,
        'name', p_trade.requested_item_name,
        'quantity', p_trade.requested_quantity
      ))
      else '[]'::jsonb
    end,
    'offeredCurrency', p_trade.offered_currency,
    'requestedCurrency', p_trade.requested_currency,
    'message', p_trade.message,
    'createdAt', p_trade.created_at,
    'updatedAt', p_trade.updated_at
  )
$$;

-- Daily Efforts rewards.
create table if not exists public.daily_reward_schedule (
  id uuid primary key default gen_random_uuid(),
  reward_date date not null unique,
  reward_kind text not null default 'none' check (reward_kind in ('none', 'item', 'currency')),
  item_catalog_id uuid references public.item_catalog(id) on delete set null,
  currency_unit_id uuid references public.currency_units(id) on delete set null,
  quantity numeric(12,1) not null default 0 check (quantity >= 0),
  updated_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.daily_reward_claims (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  reward_date date not null,
  schedule_id uuid references public.daily_reward_schedule(id) on delete set null,
  character_id uuid references public.characters(id) on delete set null,
  reward_kind text not null check (reward_kind in ('item', 'currency')),
  item_catalog_id uuid references public.item_catalog(id) on delete set null,
  currency_unit_id uuid references public.currency_units(id) on delete set null,
  quantity numeric(12,1) not null default 1,
  claimed_at timestamptz not null default now(),
  unique (user_id, reward_date)
);

alter table public.daily_reward_schedule enable row level security;
alter table public.daily_reward_claims enable row level security;
revoke all on public.daily_reward_schedule from anon, authenticated;
revoke all on public.daily_reward_claims from anon, authenticated;

drop trigger if exists daily_reward_schedule_touch_updated_at on public.daily_reward_schedule;
create trigger daily_reward_schedule_touch_updated_at
before update on public.daily_reward_schedule
for each row execute function public.touch_updated_at();

create or replace function public.daily_reward_today()
returns date
language sql
stable
as $$
  select (now() at time zone 'America/New_York')::date
$$;

create or replace function public.daily_reward_week_start(p_date date)
returns date
language sql
immutable
as $$
  select p_date - extract(dow from p_date)::int
$$;

create or replace function public.currency_unit_record_to_json(p_unit public.currency_units)
returns jsonb
language sql
stable
as $$
  select jsonb_build_object(
    'id', p_unit.id,
    'systemKey', p_unit.currency_system_key,
    'key', p_unit.unit_key,
    'name', p_unit.name,
    'symbol', p_unit.symbol,
    'order', p_unit.unit_order
  )
$$;

create or replace function public.daily_reward_entry_to_json(
  p_reward_date date,
  p_profile public.profiles
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_today date := public.daily_reward_today();
  v_week_start date := public.daily_reward_week_start(public.daily_reward_today());
  v_schedule public.daily_reward_schedule%rowtype;
  v_claim public.daily_reward_claims%rowtype;
  v_item public.item_catalog%rowtype;
  v_currency public.currency_units%rowtype;
  v_has_reward boolean := false;
  v_status text := 'empty';
begin
  select * into v_schedule
  from public.daily_reward_schedule
  where reward_date = p_reward_date;

  if v_schedule.id is not null and v_schedule.reward_kind in ('item', 'currency') then
    v_has_reward := true;
  end if;

  select * into v_claim
  from public.daily_reward_claims
  where user_id = p_profile.id
    and reward_date = p_reward_date;

  if v_schedule.item_catalog_id is not null then
    select * into v_item from public.item_catalog where id = v_schedule.item_catalog_id;
  end if;

  if v_schedule.currency_unit_id is not null then
    select * into v_currency from public.currency_units where id = v_schedule.currency_unit_id;
  end if;

  v_status := case
    when v_claim.id is not null then 'received'
    when not v_has_reward then 'empty'
    when p_reward_date < v_today then 'missed'
    when p_reward_date = v_today then 'available'
    else 'upcoming'
  end;

  return jsonb_build_object(
    'date', p_reward_date,
    'dayOfWeek', extract(dow from p_reward_date)::int,
    'dayName', trim(to_char(p_reward_date, 'Day')),
    'weekOffset', case when p_reward_date >= v_week_start + 7 then 1 else 0 end,
    'scheduleId', v_schedule.id,
    'rewardKind', coalesce(v_schedule.reward_kind, 'none'),
    'quantity', coalesce(v_schedule.quantity, 0),
    'item', case when v_item.id is not null then public.catalog_record_to_json(v_item) else null end,
    'currency', case when v_currency.id is not null then public.currency_unit_record_to_json(v_currency) else null end,
    'status', v_status,
    'available', v_status = 'available'
  );
end;
$$;

create or replace function public.get_daily_rewards(p_session_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_today date := public.daily_reward_today();
  v_week_start date := public.daily_reward_week_start(public.daily_reward_today());
begin
  select * into v_profile
  from public.profile_from_campaign_session(p_session_token);

  if v_profile.id is null then
    raise exception 'Invalid or expired session.';
  end if;

  return jsonb_build_object(
    'today', v_today,
    'currentWeekStart', v_week_start,
    'nextWeekStart', v_week_start + 7,
    'available', exists (
      select 1
      from public.daily_reward_schedule s
      where s.reward_date = v_today
        and s.reward_kind in ('item', 'currency')
        and not exists (
          select 1 from public.daily_reward_claims c
          where c.user_id = v_profile.id
            and c.reward_date = v_today
        )
    ),
    'rewards', (
      select coalesce(jsonb_agg(public.daily_reward_entry_to_json(day_value::date, v_profile) order by day_value), '[]'::jsonb)
      from generate_series(v_week_start, v_week_start + 13, interval '1 day') as days(day_value)
    ),
    'characters', (
      select coalesce(jsonb_agg(public.character_record_to_json(c) order by c.name), '[]'::jsonb)
      from public.characters c
      where c.kind = 'player'::public.character_kind
        and (v_profile.role = 'dm'::public.user_role or c.owner_user_id = v_profile.id)
    ),
    'catalog', (
      select coalesce(jsonb_agg(public.catalog_record_to_json(i) order by i.category, i.display_order, i.item_name), '[]'::jsonb)
      from public.item_catalog i
      where i.is_active
    ),
    'currencyUnits', (
      select coalesce(jsonb_agg(public.currency_unit_record_to_json(u) order by u.currency_system_key, u.unit_order), '[]'::jsonb)
      from public.currency_units u
    )
  );
end;
$$;

create or replace function public.update_daily_reward_schedule(
  p_session_token text,
  p_rewards jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_today date := public.daily_reward_today();
  v_week_start date := public.daily_reward_week_start(public.daily_reward_today());
  v_rewards jsonb := case when jsonb_typeof(coalesce(p_rewards, '[]'::jsonb)) = 'array' then coalesce(p_rewards, '[]'::jsonb) else '[]'::jsonb end;
  v_entry jsonb;
  v_reward_date date;
  v_kind text;
  v_item_catalog_id uuid;
  v_currency_unit_id uuid;
  v_quantity numeric;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  if v_profile.role <> 'dm'::public.user_role then raise exception 'Only the Dungeon Master can edit daily rewards.'; end if;

  for v_entry in select * from jsonb_array_elements(v_rewards) loop
    v_reward_date := nullif(coalesce(v_entry->>'date', v_entry->>'rewardDate', ''), '')::date;
    if v_reward_date is null then
      continue;
    end if;
    if v_reward_date < v_week_start or v_reward_date > v_week_start + 13 then
      raise exception 'Daily rewards can only be scheduled for this week or next week.';
    end if;

    v_kind := lower(trim(coalesce(v_entry->>'rewardKind', v_entry->>'reward_kind', 'none')));
    if v_kind not in ('none', 'item', 'currency') then
      v_kind := 'none';
    end if;

    v_item_catalog_id := null;
    v_currency_unit_id := null;
    v_quantity := case when v_kind = 'none' then 0 else greatest(1, coalesce(nullif(v_entry->>'quantity', '')::numeric, 1)) end;

    if v_kind = 'item' then
      v_item_catalog_id := nullif(coalesce(v_entry->>'itemCatalogId', v_entry->>'item_catalog_id', ''), '')::uuid;
      if v_item_catalog_id is null or not exists (select 1 from public.item_catalog where id = v_item_catalog_id and is_active) then
        raise exception 'Choose a valid item for each item reward.';
      end if;
      v_quantity := public.assert_valid_item_quantity(
        (select item_name from public.item_catalog where id = v_item_catalog_id),
        (select item_type from public.item_catalog where id = v_item_catalog_id),
        v_quantity
      );
    elsif v_kind = 'currency' then
      v_currency_unit_id := nullif(coalesce(v_entry->>'currencyUnitId', v_entry->>'currency_unit_id', ''), '')::uuid;
      if v_currency_unit_id is null or not exists (select 1 from public.currency_units where id = v_currency_unit_id) then
        raise exception 'Choose a valid currency for each currency reward.';
      end if;
      v_quantity := floor(v_quantity)::int;
    end if;

    insert into public.daily_reward_schedule (
      reward_date,
      reward_kind,
      item_catalog_id,
      currency_unit_id,
      quantity,
      updated_by
    )
    values (
      v_reward_date,
      v_kind,
      v_item_catalog_id,
      v_currency_unit_id,
      v_quantity,
      v_profile.id
    )
    on conflict (reward_date) do update
    set reward_kind = excluded.reward_kind,
        item_catalog_id = excluded.item_catalog_id,
        currency_unit_id = excluded.currency_unit_id,
        quantity = excluded.quantity,
        updated_by = excluded.updated_by,
        updated_at = now();
  end loop;

  perform public.touch_app_live_update('dashboard', null);
  return public.get_daily_rewards(p_session_token);
end;
$$;

create or replace function public.claim_daily_reward(
  p_session_token text,
  p_reward_date date,
  p_character_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_character public.characters%rowtype;
  v_schedule public.daily_reward_schedule%rowtype;
  v_catalog public.item_catalog%rowtype;
  v_currency public.currency_units%rowtype;
  v_slot int;
  v_quantity numeric;
  v_item public.inventory_items%rowtype;
  v_target public.inventory_items%rowtype;
  v_storage_kind text;
  v_storage_active boolean;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;

  if p_reward_date <> public.daily_reward_today() then
    raise exception 'Only today''s daily reward can be claimed.';
  end if;

  select * into v_schedule
  from public.daily_reward_schedule
  where reward_date = p_reward_date
  for update;

  if v_schedule.id is null or v_schedule.reward_kind not in ('item', 'currency') then
    raise exception 'No daily reward is scheduled today.';
  end if;

  if exists (
    select 1 from public.daily_reward_claims
    where user_id = v_profile.id
      and reward_date = p_reward_date
  ) then
    raise exception 'You already claimed today''s daily reward.';
  end if;

  select * into v_character
  from public.characters
  where id = p_character_id
    and kind = 'player'::public.character_kind;

  if v_character.id is null then raise exception 'Choose a valid character for this reward.'; end if;
  if v_profile.role <> 'dm'::public.user_role and v_character.owner_user_id is distinct from v_profile.id then
    raise exception 'Choose one of your assigned characters for this reward.';
  end if;

  v_quantity := greatest(1, coalesce(v_schedule.quantity, 1));

  if v_schedule.reward_kind = 'currency' then
    select * into v_currency
    from public.currency_units
    where id = v_schedule.currency_unit_id;

    if v_currency.id is null then raise exception 'Daily reward currency was not found.'; end if;

    insert into public.character_wallet_balances (character_id, currency_unit_id, amount)
    values (v_character.id, v_currency.id, floor(v_quantity)::int)
    on conflict (character_id, currency_unit_id) do update
    set amount = public.character_wallet_balances.amount + excluded.amount;
  else
    select * into v_catalog
    from public.item_catalog
    where id = v_schedule.item_catalog_id;

    if v_catalog.id is null then raise exception 'Daily reward item was not found.'; end if;

    v_quantity := public.assert_valid_item_quantity(v_catalog.item_name, v_catalog.item_type, v_quantity);

    if public.normalize_item_type(v_catalog.item_type) = 'pet' then
      perform public.place_pet_item_for_character(
        v_character.id,
        v_catalog.item_name,
        null,
        v_catalog.notes,
        v_catalog.rarity,
        v_quantity,
        false,
        v_catalog.default_modifiers,
        null,
        null,
        v_catalog.material,
        0,
        v_catalog.is_two_handed
      );
    elsif public.normalize_item_type(v_catalog.item_type) = 'storage' then
      v_storage_kind := public.additional_storage_kind(v_catalog.item_name, v_catalog.item_type);
      v_storage_active := v_storage_kind is not null
        and not public.character_storage_container_exists(v_character.id, v_catalog.item_name);
      v_slot := case
        when v_storage_active then public.next_storage_container_slot(v_character.id)
        else public.find_first_free_inventory_slot(v_character.id, null, v_character.inventory_slots)
      end;
      if v_slot is null then raise exception 'Inventory full.'; end if;

      insert into public.inventory_items (
        character_id, parent_item_id, slot_index, item_name, item_type, rarity, quantity,
        item_description, is_storage, storage_active, storage_capacity, modifiers, material, is_two_handed
      )
      values (
        v_character.id, null, v_slot, v_catalog.item_name, public.normalize_item_type(v_catalog.item_type), v_catalog.rarity, 1,
        v_catalog.notes, true, v_storage_active, greatest(1, coalesce(nullif(v_catalog.storage_capacity, 0), public.catalog_storage_capacity(v_catalog.item_name))),
        v_catalog.default_modifiers, v_catalog.material, v_catalog.is_two_handed
      );
    else
      select * into v_target
      from public.inventory_items i
      where i.character_id = v_character.id
        and i.parent_item_id is null
        and i.loadout_slot is null
        and i.item_catalog_id is null and not i.is_independent_item
        and lower(public.normalize_item_name(i.item_name)) = lower(public.normalize_item_name(v_catalog.item_name))
        and public.normalize_item_type(i.item_type) = public.normalize_item_type(v_catalog.item_type)
        and i.rarity = v_catalog.rarity
        and i.is_storage = false
        and coalesce(i.enchantment, '') = ''
        and coalesce(i.rune_name, '') = ''
        and coalesce(i.material, '') = coalesce(v_catalog.material, '')
        and i.enhancement_count = 0
        and i.is_two_handed = v_catalog.is_two_handed
        and i.modifiers = v_catalog.default_modifiers
        and public.item_catalog_stackable(v_catalog.item_name, v_catalog.item_type)
      order by i.slot_index
      limit 1;

      if v_target.id is not null then
        update public.inventory_items
        set quantity = quantity + v_quantity
        where id = v_target.id
        returning * into v_item;
      else
        v_slot := public.find_first_free_inventory_slot(v_character.id, null, v_character.inventory_slots);
        if v_slot is null then raise exception 'Inventory full.'; end if;

        insert into public.inventory_items (
          character_id, parent_item_id, slot_index, item_name, item_type, rarity, quantity,
          item_description, is_storage, storage_capacity, modifiers, material, is_two_handed
        )
        values (
          v_character.id, null, v_slot, v_catalog.item_name, public.normalize_item_type(v_catalog.item_type), v_catalog.rarity, v_quantity,
          v_catalog.notes, false, 0, v_catalog.default_modifiers, v_catalog.material, v_catalog.is_two_handed
        )
        returning * into v_item;
      end if;
    end if;
  end if;

  insert into public.daily_reward_claims (
    user_id,
    reward_date,
    schedule_id,
    character_id,
    reward_kind,
    item_catalog_id,
    currency_unit_id,
    quantity
  )
  values (
    v_profile.id,
    p_reward_date,
    v_schedule.id,
    v_character.id,
    v_schedule.reward_kind,
    v_schedule.item_catalog_id,
    v_schedule.currency_unit_id,
    v_quantity
  );

  perform public.touch_app_live_update('dashboard', null);
  perform public.touch_app_live_update('inventory', v_character.id::text);
  return public.get_daily_rewards(p_session_token);
end;
$$;

create or replace function public.get_dashboard_state(p_session_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_active_battle_id uuid;
begin
  select * into v_profile
  from public.profile_from_campaign_session(p_session_token);

  if v_profile.id is null then
    raise exception 'Invalid or expired session.';
  end if;

  select b.id into v_active_battle_id
  from public.battles b
  where b.status = 'active'::public.battle_status
  order by b.created_at desc
  limit 1;

  return jsonb_build_object(
    'activeBattle', v_active_battle_id is not null,
    'activeBattleId', v_active_battle_id,
    'notifications', (
      select coalesce(jsonb_agg(public.notification_record_to_json(n) order by n.created_at desc), '[]'::jsonb)
      from public.campaign_notifications n
      where n.read_at is null
        and (n.recipient_user_id = v_profile.id or n.recipient_user_id is null)
    ),
    'dailyRewards', (
      select jsonb_build_object(
        'today', public.daily_reward_today(),
        'available', exists (
          select 1
          from public.daily_reward_schedule s
          where s.reward_date = public.daily_reward_today()
            and s.reward_kind in ('item', 'currency')
            and not exists (
              select 1
              from public.daily_reward_claims c
              where c.user_id = v_profile.id
                and c.reward_date = public.daily_reward_today()
            )
        )
      )
    )
  );
end;
$$;

create or replace function public.mark_notification_read(
  p_session_token text,
  p_notification_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;

  update public.campaign_notifications
  set read_at = now()
  where id = p_notification_id
    and read_at is null
    and (recipient_user_id = v_profile.id or recipient_user_id is null);

  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.create_campaign_announcement(
  p_session_token text,
  p_title text,
  p_body text,
  p_location_name text default '',
  p_in_world boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_title text := nullif(trim(coalesce(p_title, '')), '');
  v_body text := coalesce(p_body, '');
  v_location text := nullif(trim(coalesce(p_location_name, '')), '');
  v_inserted int := 0;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  if v_profile.role <> 'dm'::public.user_role then raise exception 'Only the Dungeon Master can send announcements.'; end if;
  if v_title is null then raise exception 'Announcement title is required.'; end if;

  insert into public.campaign_notifications (
    recipient_user_id,
    title,
    body,
    notice_kind,
    source_type,
    location_name
  )
  select
    p.id,
    v_title,
    case when p_in_world then '[In-world] ' || v_body else v_body end,
    'announcement',
    'announcement',
    coalesce(v_location, '')
  from public.profiles p
  where v_location is null
     or exists (
       select 1
       from public.characters c
       where c.owner_user_id = p.id
         and c.location_name = v_location
     );

  get diagnostics v_inserted = row_count;

  if v_inserted = 0 then
    insert into public.campaign_notifications (recipient_user_id, title, body, notice_kind, source_type, location_name)
    select p.id, v_title, case when p_in_world then '[In-world] ' || v_body else v_body end, 'announcement', 'announcement', coalesce(v_location, '')
    from public.profiles p;
  end if;

  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.get_trade_offers(p_session_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;

  return jsonb_build_object(
    'trades', (
      select coalesce(jsonb_agg(public.trade_offer_record_to_json(t) order by t.created_at desc), '[]'::jsonb)
      from public.trade_offers t
      where t.sender_user_id = v_profile.id
         or t.recipient_user_id = v_profile.id
         or v_profile.role = 'dm'::public.user_role
    )
  );
end;
$$;

create or replace function public.assert_trade_currency_available(
  p_character_id uuid,
  p_currency jsonb
)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_entry jsonb;
  v_unit_id uuid;
  v_amount int;
  v_available int;
begin
  for v_entry in select * from jsonb_array_elements(case when jsonb_typeof(coalesce(p_currency, '[]'::jsonb)) = 'array' then coalesce(p_currency, '[]'::jsonb) else '[]'::jsonb end) loop
    v_unit_id := nullif(coalesce(v_entry->>'unitId', v_entry->>'unit_id'), '')::uuid;
    v_amount := greatest(0, floor(coalesce(nullif(v_entry->>'amount', '')::numeric, 0))::int);
    if v_unit_id is null or v_amount <= 0 then
      continue;
    end if;

    if not exists (select 1 from public.currency_units where id = v_unit_id) then
      raise exception 'A trade currency unit was not found.';
    end if;

    select coalesce(amount, 0) into v_available
    from public.character_wallet_balances
    where character_id = p_character_id
      and currency_unit_id = v_unit_id;

    if coalesce(v_available, 0) < v_amount then
      raise exception 'A character does not have enough offered money for this trade.';
    end if;
  end loop;
end;
$$;

create or replace function public.transfer_trade_currency(
  p_from_character_id uuid,
  p_to_character_id uuid,
  p_currency jsonb
)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_entry jsonb;
  v_unit_id uuid;
  v_amount int;
  v_available int;
begin
  for v_entry in select * from jsonb_array_elements(case when jsonb_typeof(coalesce(p_currency, '[]'::jsonb)) = 'array' then coalesce(p_currency, '[]'::jsonb) else '[]'::jsonb end) loop
    v_unit_id := nullif(coalesce(v_entry->>'unitId', v_entry->>'unit_id'), '')::uuid;
    v_amount := greatest(0, floor(coalesce(nullif(v_entry->>'amount', '')::numeric, 0))::int);
    if v_unit_id is null or v_amount <= 0 then
      continue;
    end if;

    select coalesce(amount, 0) into v_available
    from public.character_wallet_balances
    where character_id = p_from_character_id
      and currency_unit_id = v_unit_id
    for update;

    if coalesce(v_available, 0) < v_amount then
      raise exception 'A character no longer has enough money for this trade.';
    end if;

    update public.character_wallet_balances
    set amount = amount - v_amount
    where character_id = p_from_character_id
      and currency_unit_id = v_unit_id;

    insert into public.character_wallet_balances (character_id, currency_unit_id, amount)
    values (p_to_character_id, v_unit_id, v_amount)
    on conflict (character_id, currency_unit_id) do update
    set amount = public.character_wallet_balances.amount + excluded.amount;
  end loop;
end;
$$;

create or replace function public.move_inventory_storage_tree_to_character(
  p_storage_item_id uuid,
  p_to_character_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_storage public.inventory_items%rowtype;
  v_target_character public.characters%rowtype;
  v_slot_index int;
  v_storage_kind text;
  v_activate boolean := true;
  v_has_children boolean := false;
begin
  select * into v_storage
  from public.inventory_items
  where id = p_storage_item_id
  for update;

  if v_storage.id is null then raise exception 'Storage container is no longer available.'; end if;
  if not v_storage.is_storage then raise exception 'That item is not a storage container.'; end if;
  if v_storage.loadout_slot is not null then raise exception 'Unequip that storage container before moving it.'; end if;

  select * into v_target_character from public.characters where id = p_to_character_id;
  if v_target_character.id is null then raise exception 'Receiving character was not found.'; end if;

  v_storage_kind := public.additional_storage_kind(v_storage.item_name, v_storage.item_type);
  v_has_children := exists (select 1 from public.inventory_items child where child.parent_item_id = v_storage.id);
  v_activate := v_storage_kind is not null
    and not exists (
      select 1
      from public.inventory_items i
      where i.character_id = p_to_character_id
        and i.id <> v_storage.id
        and i.parent_item_id is null
        and i.loadout_slot is null
        and i.is_storage = true
        and i.storage_active = true
        and public.additional_storage_kind(i.item_name, i.item_type) = v_storage_kind
    );

  if not v_activate and v_has_children then
    raise exception 'That character already has active % storage. Empty this container before gifting or trading it.', v_storage.item_name;
  end if;

  v_slot_index := case
    when v_activate then public.next_storage_container_slot(p_to_character_id)
    else public.find_first_free_inventory_slot(p_to_character_id, null, v_target_character.inventory_slots)
  end;
  if v_slot_index is null then raise exception 'Target inventory is full.'; end if;

  update public.inventory_items
  set character_id = p_to_character_id,
      parent_item_id = null,
      loadout_slot = null,
      slot_index = v_slot_index,
      storage_active = v_activate
  where id = p_storage_item_id;

  with recursive descendants as (
    select child.id
    from public.inventory_items child
    where child.parent_item_id = p_storage_item_id

    union all

    select child.id
    from public.inventory_items child
    join descendants parent on parent.id = child.parent_item_id
  )
  update public.inventory_items moved
  set character_id = p_to_character_id,
      loadout_slot = null
  where moved.id in (select id from descendants);
end;
$$;

create or replace function public.transfer_trade_inventory_item(
  p_item_id uuid,
  p_from_character_id uuid,
  p_to_character_id uuid,
  p_quantity numeric
)
returns text
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_source_item public.inventory_items%rowtype;
  v_target_item public.inventory_items%rowtype;
  v_target_character public.characters%rowtype;
  v_quantity numeric;
  v_slot_index int;
  v_item_label text;
begin
  select * into v_source_item
  from public.inventory_items
  where id = p_item_id
  for update;

  if v_source_item.id is null then raise exception 'A trade item is no longer available.'; end if;
  if v_source_item.character_id <> p_from_character_id then raise exception 'A trade item is no longer held by the expected character.'; end if;
  if v_source_item.loadout_slot is not null and public.normalize_item_type(v_source_item.item_type) <> 'pet' then raise exception 'A trade item is currently equipped.'; end if;

  select * into v_target_character from public.characters where id = p_to_character_id;
  if v_target_character.id is null then raise exception 'Receiving character was not found.'; end if;

  v_quantity := public.assert_valid_item_quantity(v_source_item.item_name, v_source_item.item_type, greatest(0.5, coalesce(p_quantity, 1)));
  if v_source_item.quantity < v_quantity then raise exception 'A trade item quantity is no longer available.'; end if;
  v_item_label := public.format_item_quantity(v_quantity) || ' ' || coalesce(v_source_item.display_name, v_source_item.item_name);

  if v_source_item.is_storage then
    if v_quantity <> 1 then raise exception 'Storage containers must be traded one at a time.'; end if;
    perform public.move_inventory_storage_tree_to_character(v_source_item.id, v_target_character.id);
    return '1 ' || coalesce(v_source_item.display_name, v_source_item.item_name);
  end if;

  if public.normalize_item_type(v_source_item.item_type) = 'pet' then
    perform public.place_pet_item_for_character(
      v_target_character.id,
      v_source_item.item_name,
      v_source_item.display_name,
      v_source_item.item_description,
      v_source_item.rarity,
      v_quantity,
      v_source_item.is_accessory,
      v_source_item.modifiers,
      v_source_item.enchantment,
      v_source_item.rune_name,
      v_source_item.material,
      v_source_item.enhancement_count,
      v_source_item.is_two_handed
    );

    if v_quantity >= v_source_item.quantity then
      delete from public.inventory_items where id = v_source_item.id;
    else
      update public.inventory_items
      set quantity = quantity - v_quantity
      where id = v_source_item.id;
    end if;

    return v_item_label;
  end if;

  select * into v_target_item
  from public.inventory_items i
  where i.character_id = v_target_character.id
    and i.parent_item_id is null
    and i.loadout_slot is null
    and lower(public.normalize_item_name(i.item_name)) = lower(public.normalize_item_name(v_source_item.item_name))
    and public.normalize_item_type(i.item_type) = public.normalize_item_type(v_source_item.item_type)
    and i.rarity = v_source_item.rarity
    and coalesce(i.enchantment, '') = coalesce(v_source_item.enchantment, '')
    and coalesce(i.rune_name, '') = coalesce(v_source_item.rune_name, '')
    and coalesce(i.material, '') = coalesce(v_source_item.material, '')
    and coalesce(i.potion_strength, '') = coalesce(v_source_item.potion_strength, '')
    and coalesce(i.potion_property, '') = coalesce(v_source_item.potion_property, '')
    and coalesce(i.potion_quality, '') = coalesce(v_source_item.potion_quality, '')
    and i.enhancement_count = v_source_item.enhancement_count
    and i.is_two_handed = v_source_item.is_two_handed
    and i.is_accessory = v_source_item.is_accessory
    and i.modifiers = v_source_item.modifiers
    and i.is_storage = false
    and v_source_item.is_storage = false
    and public.item_catalog_stackable(v_source_item.item_name, v_source_item.item_type)
  order by i.slot_index
  limit 1;

  if v_target_item.id is not null then
    update public.inventory_items
    set quantity = quantity + v_quantity
    where id = v_target_item.id;
  else
    v_slot_index := public.find_first_free_inventory_slot(v_target_character.id, null::uuid, v_target_character.inventory_slots);
    if v_slot_index is null then raise exception 'Receiving character inventory is full.'; end if;

    insert into public.inventory_items (
      character_id,
      parent_item_id,
      slot_index,
      item_name,
      display_name,
      item_description,
      item_type,
      rarity,
      quantity,
      is_accessory,
      is_storage,
      storage_capacity,
      modifiers,
      enchantment,
      rune_name,
      material,
      enhancement_count,
      is_two_handed,
      potion_strength,
      potion_property,
      potion_quality
    )
    values (
      v_target_character.id,
      null,
      v_slot_index,
      v_source_item.item_name,
      v_source_item.display_name,
      v_source_item.item_description,
      v_source_item.item_type,
      v_source_item.rarity,
      v_quantity,
      v_source_item.is_accessory,
      false,
      0,
      v_source_item.modifiers,
      v_source_item.enchantment,
      v_source_item.rune_name,
      v_source_item.material,
      v_source_item.enhancement_count,
      v_source_item.is_two_handed,
      v_source_item.potion_strength,
      v_source_item.potion_property,
      v_source_item.potion_quality
    );
  end if;

  if v_quantity >= v_source_item.quantity then
    delete from public.inventory_items where id = v_source_item.id;
  else
    update public.inventory_items
    set quantity = quantity - v_quantity
    where id = v_source_item.id;
  end if;

  return v_item_label;
end;
$$;

drop function if exists public.create_trade_offer(text, uuid, uuid, text, text, text);
drop function if exists public.create_trade_offer(text, uuid, uuid, text, text, text, uuid, numeric);
drop function if exists public.create_trade_offer(text, uuid, uuid, text, text, text, uuid, numeric, uuid, numeric, jsonb, jsonb);
drop function if exists public.create_trade_offer(text, uuid, uuid, text, text, text, uuid, numeric, uuid, numeric, jsonb, jsonb, jsonb, jsonb);

create or replace function public.create_trade_offer(
  p_session_token text,
  p_sender_character_id uuid,
  p_target_character_id uuid,
  p_offer_note text default '',
  p_request_note text default '',
  p_message text default '',
  p_offered_item_id uuid default null,
  p_offered_quantity numeric default 1,
  p_requested_item_id uuid default null,
  p_requested_quantity numeric default 1,
  p_offered_currency jsonb default '[]'::jsonb,
  p_requested_currency jsonb default '[]'::jsonb,
  p_offered_items jsonb default '[]'::jsonb,
  p_requested_items jsonb default '[]'::jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_sender public.characters%rowtype;
  v_target public.characters%rowtype;
  v_offered_item public.inventory_items%rowtype;
  v_requested_item public.inventory_items%rowtype;
  v_trade public.trade_offers%rowtype;
  v_entry jsonb;
  v_item_id uuid;
  v_quantity numeric;
  v_offered_quantity numeric := greatest(0.5, coalesce(p_offered_quantity, 1));
  v_requested_quantity numeric := greatest(0.5, coalesce(p_requested_quantity, 1));
  v_offered_currency jsonb := case when jsonb_typeof(coalesce(p_offered_currency, '[]'::jsonb)) = 'array' then coalesce(p_offered_currency, '[]'::jsonb) else '[]'::jsonb end;
  v_requested_currency jsonb := case when jsonb_typeof(coalesce(p_requested_currency, '[]'::jsonb)) = 'array' then coalesce(p_requested_currency, '[]'::jsonb) else '[]'::jsonb end;
  v_offered_items_source jsonb := case when jsonb_typeof(coalesce(p_offered_items, '[]'::jsonb)) = 'array' then coalesce(p_offered_items, '[]'::jsonb) else '[]'::jsonb end;
  v_requested_items_source jsonb := case when jsonb_typeof(coalesce(p_requested_items, '[]'::jsonb)) = 'array' then coalesce(p_requested_items, '[]'::jsonb) else '[]'::jsonb end;
  v_offered_items jsonb := '[]'::jsonb;
  v_requested_items jsonb := '[]'::jsonb;
  v_offer_labels text[] := array[]::text[];
  v_request_labels text[] := array[]::text[];
  v_first_offered_item_id uuid := null;
  v_first_requested_item_id uuid := null;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;

  select * into v_sender from public.characters where id = p_sender_character_id;
  select * into v_target from public.characters where id = p_target_character_id;

  if v_sender.id is null then raise exception 'Offering character was not found.'; end if;
  if v_target.id is null then raise exception 'Target character was not found.'; end if;
  if v_sender.owner_user_id <> v_profile.id and v_profile.role <> 'dm'::public.user_role then
    raise exception 'You can only offer trades from your own characters.';
  end if;
  if v_target.owner_user_id is null then raise exception 'That character is not assigned to a player.'; end if;

  if jsonb_array_length(v_offered_items_source) = 0 and p_offered_item_id is not null then
    v_offered_items_source := jsonb_build_array(jsonb_build_object('itemId', p_offered_item_id, 'quantity', v_offered_quantity));
  end if;

  if jsonb_array_length(v_requested_items_source) = 0 and p_requested_item_id is not null then
    v_requested_items_source := jsonb_build_array(jsonb_build_object('itemId', p_requested_item_id, 'quantity', v_requested_quantity));
  end if;

  for v_entry in select * from jsonb_array_elements(v_offered_items_source) loop
    v_item_id := nullif(coalesce(v_entry->>'itemId', v_entry->>'item_id', v_entry->>'id'), '')::uuid;
    v_quantity := greatest(0.5, coalesce(nullif(v_entry->>'quantity', '')::numeric, 1));
    if v_item_id is null then continue; end if;

    select * into v_offered_item
    from public.inventory_items
    where id = v_item_id
      and character_id = v_sender.id;

    if v_offered_item.id is null then raise exception 'Offered item was not found in that inventory.'; end if;
    if v_offered_item.loadout_slot is not null and public.normalize_item_type(v_offered_item.item_type) <> 'pet' then raise exception 'Unequip that item before offering it.'; end if;
    v_quantity := public.assert_inventory_item_quantity(v_offered_item, v_quantity);
    if v_offered_item.is_storage then v_quantity := 1; end if;
    if v_offered_item.quantity < v_quantity then raise exception 'Not enough quantity to offer.'; end if;

    if v_offered_items = '[]'::jsonb then
      v_first_offered_item_id := v_offered_item.id;
      v_offered_quantity := v_quantity;
    end if;
    v_offered_items := v_offered_items || jsonb_build_array(jsonb_build_object(
      'itemId', v_offered_item.id,
      'name', coalesce(v_offered_item.display_name, v_offered_item.item_name),
      'quantity', v_quantity,
      'type', v_offered_item.item_type,
      'rarity', v_offered_item.rarity
    ));
    v_offer_labels := array_append(v_offer_labels, public.format_item_quantity(v_quantity) || ' ' || coalesce(v_offered_item.display_name, v_offered_item.item_name));
  end loop;

  for v_entry in select * from jsonb_array_elements(v_requested_items_source) loop
    v_item_id := nullif(coalesce(v_entry->>'itemId', v_entry->>'item_id', v_entry->>'id'), '')::uuid;
    v_quantity := greatest(0.5, coalesce(nullif(v_entry->>'quantity', '')::numeric, 1));
    if v_item_id is null then continue; end if;

    select * into v_requested_item
    from public.inventory_items
    where id = v_item_id
      and character_id = v_target.id;

    if v_requested_item.id is null then raise exception 'Requested item was not found in that inventory.'; end if;
    if v_requested_item.loadout_slot is not null and public.normalize_item_type(v_requested_item.item_type) <> 'pet' then raise exception 'The requested item is currently equipped.'; end if;
    v_quantity := public.assert_inventory_item_quantity(v_requested_item, v_quantity);
    if v_requested_item.is_storage then v_quantity := 1; end if;
    if v_requested_item.quantity < v_quantity then raise exception 'Not enough quantity to request.'; end if;

    if v_requested_items = '[]'::jsonb then
      v_first_requested_item_id := v_requested_item.id;
      v_requested_quantity := v_quantity;
    end if;
    v_requested_items := v_requested_items || jsonb_build_array(jsonb_build_object(
      'itemId', v_requested_item.id,
      'name', coalesce(v_requested_item.display_name, v_requested_item.item_name),
      'quantity', v_quantity,
      'type', v_requested_item.item_type,
      'rarity', v_requested_item.rarity
    ));
    v_request_labels := array_append(v_request_labels, public.format_item_quantity(v_quantity) || ' ' || coalesce(v_requested_item.display_name, v_requested_item.item_name));
  end loop;

  if jsonb_array_length(v_offered_items) = 0 and jsonb_array_length(v_offered_currency) = 0 then
    raise exception 'Offer at least one item or some money.';
  end if;

  if jsonb_array_length(v_requested_items) = 0 and jsonb_array_length(v_requested_currency) = 0 then
    raise exception 'Request at least one item or some money.';
  end if;

  perform public.assert_trade_currency_available(v_sender.id, v_offered_currency);
  perform public.assert_trade_currency_available(v_target.id, v_requested_currency);

  insert into public.trade_offers (
    sender_user_id,
    recipient_user_id,
    sender_character_id,
    target_character_id,
    offer_note,
    request_note,
    offered_item_id,
    offered_item_name,
    offered_quantity,
    offered_items,
    requested_item_id,
    requested_item_name,
    requested_quantity,
    requested_items,
    offered_currency,
    requested_currency,
    message
  )
  values (
    coalesce(v_sender.owner_user_id, v_profile.id),
    v_target.owner_user_id,
    v_sender.id,
    v_target.id,
    coalesce(nullif(p_offer_note, ''), array_to_string(v_offer_labels, ', '), ''),
    coalesce(nullif(p_request_note, ''), array_to_string(v_request_labels, ', '), ''),
    v_first_offered_item_id,
    coalesce(v_offered_items->0->>'name', ''),
    v_offered_quantity,
    v_offered_items,
    v_first_requested_item_id,
    coalesce(v_requested_items->0->>'name', ''),
    v_requested_quantity,
    v_requested_items,
    v_offered_currency,
    v_requested_currency,
    coalesce(p_message, '')
  )
  returning * into v_trade;

  insert into public.campaign_notifications (
    recipient_user_id,
    title,
    body,
    notice_kind,
    source_type,
    source_id,
    location_name
  )
  values (
    v_target.owner_user_id,
    v_sender.name || ' offered a trade to ' || v_target.name,
    trim(both from concat_ws(E'\n\n', nullif(coalesce(p_message, ''), ''), 'Offers: ' || nullif(coalesce(nullif(p_offer_note, ''), array_to_string(v_offer_labels, ', '), 'money'), ''), 'Requests: ' || nullif(coalesce(nullif(p_request_note, ''), array_to_string(v_request_labels, ', '), 'money'), ''))),
    'trade',
    'trade',
    v_trade.id,
    v_target.location_name
  );

  return public.trade_offer_record_to_json(v_trade);
end;
$$;

create or replace function public.notify_item_gift_recipient(
  p_giver public.profiles, p_sender public.characters, p_target public.characters, p_received text
)
returns void
language plpgsql
set search_path = public
as $$
begin
  if p_target.owner_user_id is null or p_target.owner_user_id is not distinct from p_sender.owner_user_id then
    return;
  end if;
  insert into public.campaign_notifications(recipient_user_id, title, body, notice_kind, source_type, location_name)
  values (p_target.owner_user_id, 'Gift received',
    case when p_giver.role = 'dm' then p_target.name || ' received ' || p_received || '.'
      else p_sender.name || ' sent ' || p_received || ' to ' || p_target.name || '.' end,
    'notice', 'gift', p_target.location_name);
end;
$$;
revoke execute on function public.notify_item_gift_recipient(public.profiles,public.characters,public.characters,text)
  from public,anon,authenticated;

drop function if exists public.gift_inventory_item(text, uuid, uuid, numeric);

create or replace function public.gift_inventory_item(
  p_session_token text,
  p_item_id uuid,
  p_target_character_id uuid,
  p_quantity numeric default 1
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_source_item public.inventory_items%rowtype;
  v_sender public.characters%rowtype;
  v_target_character public.characters%rowtype;
  v_target_item public.inventory_items%rowtype;
  v_quantity numeric;
  v_slot_index int;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;

  select * into v_source_item
  from public.inventory_items
  where id = p_item_id
  for update;

  if v_source_item.id is null then raise exception 'Item was not found.'; end if;

  v_sender := public.assert_inventory_access(v_profile, v_source_item.character_id, false);

  select * into v_target_character
  from public.characters
  where id = p_target_character_id;

  if v_target_character.id is null then raise exception 'Target character was not found.'; end if;
  if v_target_character.id = v_sender.id then raise exception 'Choose another character to gift this to.'; end if;
  if v_target_character.owner_user_id is null then raise exception 'That character is not assigned to a player.'; end if;
  if v_source_item.loadout_slot is not null and public.normalize_item_type(v_source_item.item_type) <> 'pet' then raise exception 'Unequip that item before gifting it.'; end if;

  if v_sender.owner_user_id is distinct from v_target_character.owner_user_id
    and v_profile.role <> 'dm'::public.user_role
    and not coalesce(v_target_character.gift_inventory_open, true)
  then
    raise exception 'This persons inventory is closed from gifting efforts and grows tired of your pranks';
  end if;

  v_quantity := public.assert_valid_item_quantity(v_source_item.item_name, v_source_item.item_type, greatest(0.5, coalesce(p_quantity, 1)));
  if v_source_item.is_storage then v_quantity := 1; end if;
  if v_quantity > v_source_item.quantity then raise exception 'Not enough quantity to gift.'; end if;

  if v_source_item.is_storage then
    perform public.move_inventory_storage_tree_to_character(v_source_item.id, v_target_character.id);

    perform public.notify_item_gift_recipient(v_profile, v_sender, v_target_character,
      coalesce(v_source_item.display_name, v_source_item.item_name) || ' and its contents');

    return public.get_character_inventory(p_session_token, v_sender.id);
  end if;

  if public.normalize_item_type(v_source_item.item_type) = 'pet' then
    perform public.place_pet_item_for_character(
      v_target_character.id,
      v_source_item.item_name,
      v_source_item.display_name,
      v_source_item.item_description,
      v_source_item.rarity,
      v_quantity,
      v_source_item.is_accessory,
      v_source_item.modifiers,
      v_source_item.enchantment,
      v_source_item.rune_name,
      v_source_item.material,
      v_source_item.enhancement_count,
      v_source_item.is_two_handed
    );

    if v_quantity >= v_source_item.quantity then
      delete from public.inventory_items where id = v_source_item.id;
    else
      update public.inventory_items
      set quantity = quantity - v_quantity
      where id = v_source_item.id;
    end if;

    perform public.notify_item_gift_recipient(v_profile, v_sender, v_target_character,
      coalesce(v_source_item.display_name, v_source_item.item_name));

    return public.get_character_inventory(p_session_token, v_sender.id);
  end if;

  select * into v_target_item
  from public.inventory_items i
  where i.character_id = v_target_character.id
    and i.parent_item_id is null
    and i.loadout_slot is null
    and lower(public.normalize_item_name(i.item_name)) = lower(public.normalize_item_name(v_source_item.item_name))
    and public.normalize_item_type(i.item_type) = public.normalize_item_type(v_source_item.item_type)
    and i.rarity = v_source_item.rarity
    and coalesce(i.enchantment, '') = coalesce(v_source_item.enchantment, '')
    and coalesce(i.rune_name, '') = coalesce(v_source_item.rune_name, '')
    and coalesce(i.material, '') = coalesce(v_source_item.material, '')
    and coalesce(i.potion_strength, '') = coalesce(v_source_item.potion_strength, '')
    and coalesce(i.potion_property, '') = coalesce(v_source_item.potion_property, '')
    and coalesce(i.potion_quality, '') = coalesce(v_source_item.potion_quality, '')
    and i.enhancement_count = v_source_item.enhancement_count
    and i.is_two_handed = v_source_item.is_two_handed
    and i.is_accessory = v_source_item.is_accessory
    and i.modifiers = v_source_item.modifiers
    and i.item_type <> 'pet'
    and i.is_storage = false
    and v_source_item.is_storage = false
    and public.item_catalog_stackable(v_source_item.item_name, v_source_item.item_type)
  order by i.slot_index
  limit 1;

  if v_target_item.id is not null then
    update public.inventory_items
    set quantity = quantity + v_quantity
    where id = v_target_item.id;
  else
    v_slot_index := public.find_first_free_inventory_slot(v_target_character.id, null::uuid, v_target_character.inventory_slots);
    if v_slot_index is null then raise exception 'Target inventory is full.'; end if;

    insert into public.inventory_items (
      character_id,
      parent_item_id,
      slot_index,
      item_name,
      display_name,
      item_description,
      item_type,
      rarity,
      quantity,
      is_accessory,
      is_storage,
      storage_capacity,
      modifiers,
      enchantment,
      rune_name,
      material,
      enhancement_count,
      is_two_handed,
      potion_strength,
      potion_property,
      potion_quality
    )
    values (
      v_target_character.id,
      null,
      v_slot_index,
      v_source_item.item_name,
      v_source_item.display_name,
      v_source_item.item_description,
      v_source_item.item_type,
      v_source_item.rarity,
      v_quantity,
      v_source_item.is_accessory,
      false,
      0,
      v_source_item.modifiers,
      v_source_item.enchantment,
      v_source_item.rune_name,
      v_source_item.material,
      v_source_item.enhancement_count,
      v_source_item.is_two_handed,
      v_source_item.potion_strength,
      v_source_item.potion_property,
      v_source_item.potion_quality
    );
  end if;

  if v_quantity >= v_source_item.quantity then
    delete from public.inventory_items where id = v_source_item.id;
  else
    update public.inventory_items
    set quantity = quantity - v_quantity
    where id = v_source_item.id;
  end if;

  perform public.notify_item_gift_recipient(v_profile, v_sender, v_target_character,
    public.format_item_quantity(v_quantity) || ' ' || coalesce(v_source_item.display_name, v_source_item.item_name));

  return public.get_character_inventory(p_session_token, v_sender.id);
end;
$$;

create or replace function public.update_trade_offer_status(
  p_session_token text,
  p_trade_id uuid,
  p_status text
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_trade public.trade_offers%rowtype;
  v_target_character public.characters%rowtype;
  v_sender_character public.characters%rowtype;
  v_next_status text := lower(trim(coalesce(p_status, '')));
  v_notify_user uuid;
  v_title text;
  v_entry jsonb;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  if v_next_status not in ('accepted', 'declined', 'cancelled') then raise exception 'Unsupported trade status.'; end if;

  select * into v_trade from public.trade_offers where id = p_trade_id for update;
  if v_trade.id is null then raise exception 'Trade was not found.'; end if;
  if v_trade.status <> 'pending' then raise exception 'That trade has already been resolved.'; end if;

  if v_next_status in ('accepted', 'declined') and v_trade.recipient_user_id <> v_profile.id and v_profile.role <> 'dm'::public.user_role then
    raise exception 'Only the receiving player can accept or decline this trade.';
  end if;
  if v_next_status = 'cancelled' and v_trade.sender_user_id <> v_profile.id and v_profile.role <> 'dm'::public.user_role then
    raise exception 'Only the offering player can cancel this trade.';
  end if;

  if v_next_status = 'accepted' then
    select * into v_sender_character from public.characters where id = v_trade.sender_character_id;
    select * into v_target_character from public.characters where id = v_trade.target_character_id;
    if v_sender_character.id is null then raise exception 'Offering character was not found.'; end if;
    if v_target_character.id is null then raise exception 'Target character was not found.'; end if;
    perform public.assert_trade_currency_available(v_sender_character.id, v_trade.offered_currency);
    perform public.assert_trade_currency_available(v_target_character.id, v_trade.requested_currency);
  end if;

  if v_next_status = 'accepted' then
    for v_entry in select * from jsonb_array_elements(coalesce(v_trade.offered_items, '[]'::jsonb)) loop
      perform public.transfer_trade_inventory_item(
        nullif(coalesce(v_entry->>'itemId', v_entry->>'item_id', v_entry->>'id'), '')::uuid,
        v_trade.sender_character_id,
        v_trade.target_character_id,
        greatest(0.5, coalesce(nullif(v_entry->>'quantity', '')::numeric, 1))
      );
    end loop;

    for v_entry in select * from jsonb_array_elements(coalesce(v_trade.requested_items, '[]'::jsonb)) loop
      perform public.transfer_trade_inventory_item(
        nullif(coalesce(v_entry->>'itemId', v_entry->>'item_id', v_entry->>'id'), '')::uuid,
        v_trade.target_character_id,
        v_trade.sender_character_id,
        greatest(0.5, coalesce(nullif(v_entry->>'quantity', '')::numeric, 1))
      );
    end loop;
  end if;

  -- Older offers store one item in dedicated columns rather than in the arrays.
  if v_next_status = 'accepted' and v_trade.offered_item_id is not null and jsonb_array_length(coalesce(v_trade.offered_items, '[]'::jsonb)) = 0 then
    perform public.transfer_trade_inventory_item(v_trade.offered_item_id, v_trade.sender_character_id, v_trade.target_character_id, v_trade.offered_quantity);
  end if;
  if v_next_status = 'accepted' and v_trade.requested_item_id is not null and jsonb_array_length(coalesce(v_trade.requested_items, '[]'::jsonb)) = 0 then
    perform public.transfer_trade_inventory_item(v_trade.requested_item_id, v_trade.target_character_id, v_trade.sender_character_id, v_trade.requested_quantity);
  end if;

  if v_next_status = 'accepted' then
    perform public.transfer_trade_currency(v_sender_character.id, v_target_character.id, v_trade.offered_currency);
    perform public.transfer_trade_currency(v_target_character.id, v_sender_character.id, v_trade.requested_currency);
  end if;

  update public.trade_offers
  set status = v_next_status
  where id = v_trade.id
  returning * into v_trade;

  update public.campaign_notifications
  set read_at = now()
  where source_type = 'trade'
    and source_id = v_trade.id
    and recipient_user_id = v_profile.id
    and read_at is null;

  v_notify_user := case when v_profile.id = v_trade.sender_user_id then v_trade.recipient_user_id else v_trade.sender_user_id end;
  v_title := case
    when v_next_status = 'accepted' then 'Trade accepted'
    when v_next_status = 'declined' then 'Trade declined'
    else 'Trade cancelled'
  end;

  insert into public.campaign_notifications (
    recipient_user_id,
    title,
    body,
    notice_kind,
    source_type,
    source_id
  )
  values (
    v_notify_user,
    v_title,
    coalesce((select c.name from public.characters c where c.id = v_trade.sender_character_id), 'A character') ||
      ' and ' ||
      coalesce((select c.name from public.characters c where c.id = v_trade.target_character_id), 'another character') ||
      ' now have a trade marked ' || v_next_status || '.',
    'trade',
    'trade',
    v_trade.id
  );

  return public.trade_offer_record_to_json(v_trade);
end;
$$;

grant execute on function public.notification_record_to_json(public.campaign_notifications) to anon, authenticated;
grant execute on function public.trade_offer_record_to_json(public.trade_offers) to anon, authenticated;
grant execute on function public.daily_reward_today() to anon, authenticated;
grant execute on function public.daily_reward_week_start(date) to anon, authenticated;
grant execute on function public.currency_unit_record_to_json(public.currency_units) to anon, authenticated;
grant execute on function public.daily_reward_entry_to_json(date, public.profiles) to anon, authenticated;
grant execute on function public.get_daily_rewards(text) to anon, authenticated;
grant execute on function public.update_daily_reward_schedule(text, jsonb) to anon, authenticated;
grant execute on function public.claim_daily_reward(text, date, uuid) to anon, authenticated;
grant execute on function public.mark_notification_read(text, uuid) to anon, authenticated;
grant execute on function public.create_campaign_announcement(text, text, text, text, boolean) to anon, authenticated;
grant execute on function public.get_trade_offers(text) to anon, authenticated;
grant execute on function public.assert_trade_currency_available(uuid, jsonb) to anon, authenticated;
revoke execute on function public.transfer_trade_currency(uuid, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.move_inventory_storage_tree_to_character(uuid, uuid) to anon, authenticated;
grant execute on function public.transfer_trade_inventory_item(uuid, uuid, uuid, numeric) to anon, authenticated;
grant execute on function public.create_trade_offer(text, uuid, uuid, text, text, text, uuid, numeric, uuid, numeric, jsonb, jsonb, jsonb, jsonb) to anon, authenticated;
grant execute on function public.gift_inventory_item(text, uuid, uuid, numeric) to anon, authenticated;
grant execute on function public.update_trade_offer_status(text, uuid, text) to anon, authenticated;


-- ============================================================
-- ============================================================

-- DM update assets foundation.

create or replace function public.require_dm_profile(p_session_token text)
returns public.profiles
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.' using errcode='28000'; end if;
  if v_profile.role <> 'dm'::public.user_role then raise exception 'Only the Dungeon Master can update campaign assets.' using errcode='42501'; end if;
  return v_profile;
end;
$$;

create or replace function public.get_update_assets(p_session_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
begin
  v_profile := public.require_dm_profile(p_session_token);

  return jsonb_build_object(
    'classes', (
      select coalesce(jsonb_agg(public.class_template_record_to_json(t) order by t.name), '[]'::jsonb)
      from public.class_templates t
    ),
    'cities', (
      select coalesce(jsonb_agg(public.city_record_to_json(c) order by c.display_order, c.name), '[]'::jsonb)
      from public.cities c
    ),
    'vendors', (
      select coalesce(jsonb_agg(public.shop_vendor_record_to_json(v, true) order by v.city_key, v.display_order, v.name), '[]'::jsonb)
      from public.shop_vendors v
    ),
    'itemCatalog', (
      select coalesce(jsonb_agg(public.catalog_record_to_json(i) order by i.category, i.display_order, i.item_name), '[]'::jsonb)
      from public.item_catalog i
    ),
    'spells', (
      select coalesce(jsonb_agg(public.spell_record_to_json(s) order by s.display_order, s.name), '[]'::jsonb)
      from public.spell_catalog s
    ),
    'lootPools', (
      select coalesce(jsonb_agg(public.loot_pool_record_to_json(p) order by p.display_order, p.name), '[]'::jsonb)
      from public.loot_pools p
    ),
    'lootItems', (
      select coalesce(jsonb_agg(public.loot_item_record_to_json(i) order by i.item_name), '[]'::jsonb)
      from public.loot_items i
    ),
    'bestiary', (
      select coalesce(jsonb_agg(public.bestiary_entity_record_to_json(e) order by e.category, e.display_order, e.name), '[]'::jsonb)
      from public.bestiary_entities e
    )
  );
end;
$$;

create or replace function public.update_class_template_asset(
  p_session_token text,
  p_class_id uuid,
  p_patch jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_patch jsonb := coalesce(p_patch, '{}'::jsonb);
  v_template public.class_templates%rowtype;
  v_apply boolean := coalesce((v_patch->>'applyToCharacters')::boolean, false);
begin
  v_profile := public.require_dm_profile(p_session_token);

  update public.class_templates
  set
    name = case when v_patch ? 'name' then coalesce(nullif(trim(v_patch->>'name'), ''), name) else name end,
    role = case when v_patch ? 'role' then coalesce(v_patch->>'role', '') else role end,
    armor = case when v_patch ? 'armor' then coalesce(v_patch->>'armor', '') else armor end,
    identity = case when v_patch ? 'identity' then coalesce(v_patch->>'identity', '') else identity end,
    base_hp = case when v_patch ? 'baseHp' then greatest(0, (v_patch->>'baseHp')::int) else base_hp end,
    base_mana = case when v_patch ? 'baseMana' then greatest(0, (v_patch->>'baseMana')::int) else base_mana end,
    base_magic_resist = case when v_patch ? 'baseMagicResist' then greatest(0, (v_patch->>'baseMagicResist')::int) else base_magic_resist end,
    inventory_slots = case when v_patch ? 'inventorySlots' then least(120, greatest(0, (v_patch->>'inventorySlots')::int)) else inventory_slots end,
    spell_slots = case when v_patch ? 'spellSlots' then greatest(0, (v_patch->>'spellSlots')::int) else spell_slots end,
    attributes = case when v_patch ? 'attributes' and jsonb_typeof(v_patch->'attributes') = 'object' then v_patch->'attributes' else attributes end,
    passives = case when v_patch ? 'passives' and jsonb_typeof(v_patch->'passives') = 'array' then v_patch->'passives' else passives end,
    token_color = case when v_patch ? 'tokenColor' then coalesce(nullif(trim(v_patch->>'tokenColor'), ''), token_color) else token_color end
  where id = p_class_id
  returning * into v_template;

  if v_template.id is null then raise exception 'Class template was not found.'; end if;

  if v_apply then
    update public.characters
    set class_name = v_template.name,
        max_hp = v_template.base_hp,
        current_hp = least(current_hp, v_template.base_hp),
        max_mana = v_template.base_mana,
        current_mana = least(current_mana, v_template.base_mana),
        magic_resist = v_template.base_magic_resist,
        inventory_slots = v_template.inventory_slots,
        spell_slots = v_template.spell_slots,
        attributes = v_template.attributes,
        class_passives = v_template.passives,
        token_color = v_template.token_color
    where class_template_id = v_template.id;
  end if;

  return public.get_update_assets(p_session_token);
end;
$$;

create or replace function public.update_spell_asset(
  p_session_token text,
  p_spell_id uuid,
  p_patch jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_patch jsonb := coalesce(p_patch, '{}'::jsonb);
begin
  v_profile := public.require_dm_profile(p_session_token);

  if p_spell_id is null then
    if nullif(trim(v_patch->>'name'), '') is null then
      raise exception 'Enter a spell name.';
    end if;
    if exists (select 1 from public.spell_catalog where lower(name) = lower(trim(v_patch->>'name'))) then
      raise exception 'A spell with this name already exists.';
    end if;
    insert into public.spell_catalog (spell_key, name, display_order)
    values (public.catalog_key_for_name(trim(v_patch->>'name')), trim(v_patch->>'name'),
      (select coalesce(max(display_order), 0) + 10 from public.spell_catalog))
    on conflict (spell_key) do nothing returning id into p_spell_id;
    if p_spell_id is null then raise exception 'This spell key is already in use. Choose another name.'; end if;
  end if;

  update public.spell_catalog
  set
    name = case when v_patch ? 'name' then coalesce(nullif(trim(v_patch->>'name'), ''), name) else name end,
    school = case when v_patch ? 'school' then coalesce(nullif(v_patch->>'school', ''), school) else school end,
    spell_type = case
      when v_patch ? 'type' and v_patch->>'type' in ('Ember', 'Frost', 'Water', 'Poison', 'Lightning', 'Earth', 'Wind', 'Energy', 'Defensive Support', 'Offensive Support', 'Enhancement', 'Utility') then v_patch->>'type'
      else spell_type
    end,
    mana_cost = case when v_patch ? 'manaCost' then greatest(0, (v_patch->>'manaCost')::int) else mana_cost end,
    mana_label = case
      when v_patch ? 'manaLabel' then coalesce(
        nullif(trim(v_patch->>'manaLabel'), ''),
        (case when v_patch ? 'manaCost' then greatest(0, (v_patch->>'manaCost')::int) else mana_cost end)::text || ' mana'
      )
      else mana_label
    end,
    summary = case when v_patch ? 'summary' then coalesce(v_patch->>'summary', '') else summary end,
    details = case when v_patch ? 'details' then coalesce(v_patch->>'details', '') else details end,
    rarity = case when v_patch ? 'rarity' then (v_patch->>'rarity')::public.item_rarity else rarity end,
    is_available = case when v_patch ? 'available' then (v_patch->>'available')::boolean else is_available end
  where id = p_spell_id;

  if not found then raise exception 'Spell was not found.'; end if;

  return public.get_update_assets(p_session_token);
end;
$$;

-- CATALOG_SAVE_BEGIN
drop function if exists public.update_item_catalog_asset(text,uuid,jsonb);

-- Descriptive authoring data travels in the existing item modifier document so
-- every split, stock listing and transfer keeps it with its original item.
create or replace function public.validate_item_authoring_metadata(
  p_document jsonb, p_type text, p_rarity text, p_enhanceable boolean, p_enchantable boolean
) returns void language plpgsql stable set search_path = public, pg_temp as $$
declare
  v_ability jsonb;
  v_details jsonb := p_document->'itemDetails';
  v_defaults jsonb := p_document->'grantDefaults';
begin
  if p_document ? 'legendaryWeapon' and (
    jsonb_typeof(p_document->'legendaryWeapon') <> 'boolean'
    or ((p_document->>'legendaryWeapon')::boolean and (p_type <> 'weapon' or p_rarity not in ('Legendary','Ascendant')))
  ) then raise exception 'Exalted Weapon controls require a Legendary or Ascendant weapon.'; end if;
  if p_document ? 'abilities' then
    if jsonb_typeof(p_document->'abilities') <> 'array' then raise exception 'Abilities must be a list.'; end if;
    if jsonb_array_length(p_document->'abilities') > 32 then raise exception 'Use up to 32 abilities per item.'; end if;
    for v_ability in select value from jsonb_array_elements(p_document->'abilities') loop
      if jsonb_typeof(v_ability) <> 'object' then raise exception 'Invalid ability.'; end if;
      if exists (select 1 from jsonb_object_keys(v_ability) as key where key not in ('kind','name','description','cost','charges','cooldown','conditions'))
        or coalesce(v_ability->>'kind','') not in ('active','passive')
        or jsonb_typeof(v_ability->'name') is distinct from 'string'
        or length(trim(v_ability->>'name')) not between 1 and 80
        or jsonb_typeof(v_ability->'description') is distinct from 'string'
        or length(trim(v_ability->>'description')) not between 1 and 1500
        or exists(select 1 from jsonb_each(v_ability) field where field.key in ('cost','cooldown','conditions')
          and (jsonb_typeof(field.value)<>'string' or length(field.value #>> '{}') > 160))
        or (v_ability->>'kind'='passive' and v_ability ?| array['cost','charges','cooldown'])
        or (v_ability ? 'charges' and (jsonb_typeof(v_ability->'charges') <> 'number'
          or v_ability->>'charges' !~ '^[0-9]{1,4}$' or (v_ability->>'charges')::int not between 1 and 9999))
      then raise exception 'Give each ability a name and description, and use valid costs, charges and conditions.'; end if;
    end loop;
  end if;
  if v_details is not null then
    if jsonb_typeof(v_details) <> 'object' then raise exception 'Invalid item properties.'; end if;
    if exists (select 1 from jsonb_object_keys(v_details) key where key not in ('category','properties','visualIcon','quantityStep','stackable'))
      or length(v_details->>'category') > 80
      or (v_details ? 'stackable' and jsonb_typeof(v_details->'stackable') <> 'boolean')
      or (v_details ? 'visualIcon' and v_details->>'visualIcon' <> public.normalize_item_type(v_details->>'visualIcon'))
      or (v_details ? 'quantityStep' and (v_details->>'quantityStep' not in ('1','0.5')
         or (v_details->>'quantityStep'='0.5' and p_type not in ('material','ore'))))
    then raise exception 'Invalid item properties or quantity increment.'; end if;
    if v_details ? 'properties' then
      if jsonb_typeof(v_details->'properties') <> 'array' then raise exception 'Properties must be a list.'; end if;
      if jsonb_array_length(v_details->'properties') > 24 or exists (
        select 1 from jsonb_array_elements(v_details->'properties') line
        where jsonb_typeof(line)<>'string' or length(line #>> '{}')>160) then raise exception 'Use up to 24 short item properties.'; end if;
    end if;
  end if;
  if v_defaults is not null then
    if jsonb_typeof(v_defaults)<>'object' then raise exception 'Invalid grant defaults.'; end if;
    if exists (select 1 from jsonb_object_keys(v_defaults) key where key not in ('spellId','enhancements','potionStrength','potionProperty','potionQuality'))
      or (v_defaults ? 'spellId' and (p_enchantable is not true
        or not exists(select 1 from public.spell_catalog s where s.id=(v_defaults->>'spellId')::uuid and s.is_available)))
      or (v_defaults ?| array['potionStrength','potionProperty','potionQuality'] and (p_type <> 'potion'
        or coalesce(v_defaults->>'potionStrength','') not in ('Lesser','Greater','Greatest')
        or not exists(select 1 from public.alchemy_potion_definitions d where d.property_key=v_defaults->>'potionProperty')
        or coalesce(v_defaults->>'potionQuality','') not in ('','Shoddy','Basic','Fine','Strong','Enriched')))
    then raise exception 'Choose a supported potion effect or an available enchantment for this item.'; end if;
    if v_defaults ? 'enhancements' then
      if jsonb_typeof(v_defaults->'enhancements') <> 'array' then raise exception 'Enhancements must be a list.'; end if;
      if jsonb_array_length(v_defaults->'enhancements')>3
        or (jsonb_array_length(v_defaults->'enhancements')>0 and (p_enhanceable is not true or v_defaults ? 'spellId'))
        or exists (select 1 from jsonb_array_elements_text(v_defaults->'enhancements') stat
          where stat is null or stat not in ('strength','accuracy','intelligence','vitality','recovery','mana_regen','charisma',
            'wisdom_cunning','perception','alchemy','stealth','agility'))
      then raise exception 'Choose up to three enhancements, or an enchantment, for compatible equipment.'; end if;
    end if;
  end if;
end
$$;
revoke execute on function public.validate_item_authoring_metadata(jsonb,text,text,boolean,boolean) from public,anon,authenticated;

create or replace function public.save_item_catalog_definition(
  p_session_token text, p_item_id uuid, p_source_id uuid, p_patch jsonb
)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_item public.item_catalog%rowtype;
  v_before public.item_catalog%rowtype;
  v_data jsonb;
begin
  perform public.require_dm_profile(p_session_token);
  if jsonb_typeof(p_patch) is distinct from 'object' or (p_item_id is not null and p_source_id is not null)
    or exists (select 1 from jsonb_object_keys(p_patch) as key where key not in (
      'name','type','rarity','category','properties','quantityStep','stackable','defaultModifiers',
      'material','isTwoHanded','storageCapacity','notes','visualIcon','active','order',
      'canBeEnhanced','canBeEnchanted','expectedRevision')) then
    raise exception 'Invalid catalog fields.';
  end if;

  if p_item_id is not null then
    select * into v_before from public.item_catalog where id=p_item_id for update;
  elsif p_source_id is not null then
    select * into v_before from public.item_catalog where id=p_source_id for share;
  end if;
  if coalesce(p_item_id,p_source_id) is not null then
    if v_before.id is null then raise exception 'Catalog definition was not found.'; end if;
    if (p_patch->>'expectedRevision')::integer is distinct from v_before.revision then
      raise exception 'This definition changed. Reload it before saving.' using errcode='40001';
    end if;
  end if;

  if p_patch ? 'properties' then
    if jsonb_typeof(p_patch->'properties') <> 'array' then raise exception 'Properties must be a list.'; end if;
    if jsonb_array_length(p_patch->'properties') > 24 or exists (
      select 1 from jsonb_array_elements(p_patch->'properties') value
      where jsonb_typeof(value) <> 'string' or length(value #>> '{}') > 160
    ) then raise exception 'Use up to 24 short item properties.'; end if;
  end if;
  if p_patch ? 'defaultModifiers' then
    if jsonb_typeof(p_patch->'defaultModifiers') <> 'object' then raise exception 'Modifiers must be an object.'; end if;
    if exists (
      select 1 from jsonb_each(p_patch->'defaultModifiers') m
      where m.key not in ('effects','abilities','legendaryWeapon','grantDefaults') and (m.key not in ('strength','accuracy','intelligence','vitality','recovery','mana_regen','charisma',
        'wisdom_cunning','perception','alchemy','stealth','agility','defense','defence','armor','shield',
        'magic_resist','magicResist','magicResistance','health','hp','maxHp','max_hp','mana','maxMana','max_mana')
        or case when jsonb_typeof(m.value) = 'number' then
          abs((m.value #>> '{}')::numeric) > 10000 or mod((m.value #>> '{}')::numeric,1) <> 0
        else true end)
    ) then raise exception 'Use supported whole-number stat modifiers.'; end if;
  end if;
  if p_patch ? 'quantityStep' and coalesce(p_patch->>'quantityStep','') not in ('0.5','1') then
    raise exception 'Use whole units or half units.';
  end if;

  v_data := (case when v_before.id is not null then public.catalog_record_to_json(v_before)
    else '{"type":"misc","rarity":"Common","category":"General","properties":[],"quantityStep":1,"stackable":true,"defaultModifiers":{},"material":"","isTwoHanded":false,"storageCapacity":0,"notes":"","visualIcon":"","active":true,"order":0,"canBeEnhanced":false,"canBeEnchanted":false}'::jsonb end)
    || (case when p_source_id is not null then '{"active":true}'::jsonb else '{}'::jsonb end)
    || jsonb_strip_nulls(p_patch);
  v_item.item_name := trim(coalesce(v_data->>'name',''));
  v_item.item_type := v_data->>'type';
  v_item.rarity := (v_data->>'rarity')::public.item_rarity;
  v_item.category := coalesce(nullif(trim(v_data->>'category'),''),'General');
  v_item.properties := array(select value from jsonb_array_elements_text(v_data->'properties') value);
  v_item.quantity_step := (v_data->>'quantityStep')::numeric;
  v_item.is_stackable := (v_data->>'stackable')::boolean;
  v_item.default_modifiers := v_data->'defaultModifiers';
  v_item.material := trim(v_data->>'material');
  v_item.is_two_handed := (v_data->>'isTwoHanded')::boolean;
  v_item.storage_capacity := (v_data->>'storageCapacity')::integer;
  v_item.notes := v_data->>'notes';
  v_item.visual_icon := v_data->>'visualIcon';
  v_item.can_be_enhanced := (v_data->>'canBeEnhanced')::boolean;
  v_item.can_be_enchanted := (v_data->>'canBeEnchanted')::boolean;
  v_item.is_active := (v_data->>'active')::boolean;
  v_item.display_order := (v_data->>'order')::integer;
  if length(v_item.item_name) not between 1 and 120
    or v_item.item_type <> public.normalize_item_type(v_item.item_type)
    or (v_item.item_type='currency' and (p_item_id is null or v_before.item_type <> 'currency'))
    or length(v_item.notes)>1500 or length(v_item.category)>80 or length(v_item.material)>80
    or (v_item.visual_icon<>'' and v_item.visual_icon<>public.normalize_item_type(v_item.visual_icon))
    or (v_item.quantity_step=0.5 and v_item.item_type not in ('material','ore')
        and v_item.quantity_step is distinct from v_before.quantity_step)
    or (v_item.item_type='storage' and v_item.storage_capacity not between 1 and 500
        and (p_item_id is null or v_item.storage_capacity is distinct from v_before.storage_capacity))
    or (v_item.can_be_enhanced and v_item.item_type not in ('weapon','armor','shield','tool'))
    or (v_item.can_be_enchanted and v_item.item_type not in ('weapon','shield','tool')) then
    raise exception 'Review the name, item type, text lengths, capacity, and forge options.';
  end if;
  if p_item_id is not null and row(v_before.item_type,v_before.quantity_step,v_before.is_stackable,
    v_before.is_two_handed,v_before.storage_capacity,v_before.material) is distinct from
    row(v_item.item_type,v_item.quantity_step,v_item.is_stackable,v_item.is_two_handed,v_item.storage_capacity,v_item.material)
    and (
      exists (select 1 from public.inventory_items i where i.item_catalog_id=p_item_id)
      or exists (select 1 from public.market_products p where p.stocked_catalog_item_id=p_item_id)
    ) then
    raise exception 'This definition has owned copies. Duplicate it to change its type, material, stacking, handedness, or capacity.';
  end if;
  if p_item_id is null or (v_item.default_modifiers->'effects',v_item.item_type)
      is distinct from (v_before.default_modifiers->'effects',v_before.item_type) then
    perform public.validate_equipment_effects(v_item.default_modifiers, v_item.item_type in ('weapon','armor','shield','accessory'));
  end if;
  if p_item_id is null or p_patch ?| array['defaultModifiers','type','rarity','canBeEnhanced','canBeEnchanted'] then
    perform public.validate_item_authoring_metadata(v_item.default_modifiers,v_item.item_type,v_item.rarity::text,
      v_item.can_be_enhanced,v_item.can_be_enchanted);
  end if;

  v_item.id := coalesce(p_item_id,gen_random_uuid());
  -- An opaque key cannot collide with a legacy name-derived key.
  v_item.item_key := case when p_item_id is null then 'dm:' || v_item.id::text else v_before.item_key end;
  insert into public.item_catalog as c (id,item_key,item_name,item_type,rarity,category,properties,quantity_step,
    is_stackable,default_modifiers,material,is_two_handed,storage_capacity,notes,can_be_enhanced,can_be_enchanted,
    is_active,display_order,visual_icon,revision)
  values (v_item.id,v_item.item_key,v_item.item_name,v_item.item_type,v_item.rarity,v_item.category,v_item.properties,
    v_item.quantity_step,v_item.is_stackable,v_item.default_modifiers,v_item.material,v_item.is_two_handed,
    v_item.storage_capacity,v_item.notes,v_item.can_be_enhanced,v_item.can_be_enchanted,v_item.is_active,
    v_item.display_order,v_item.visual_icon,1)
  on conflict (id) do update set item_name=excluded.item_name,item_type=excluded.item_type,rarity=excluded.rarity,
    category=excluded.category,properties=excluded.properties,quantity_step=excluded.quantity_step,
    is_stackable=excluded.is_stackable,default_modifiers=excluded.default_modifiers,material=excluded.material,
    is_two_handed=excluded.is_two_handed,storage_capacity=excluded.storage_capacity,notes=excluded.notes,
    can_be_enhanced=excluded.can_be_enhanced,can_be_enchanted=excluded.can_be_enchanted,is_active=excluded.is_active,
    display_order=excluded.display_order,visual_icon=excluded.visual_icon,revision=c.revision+1
  returning * into v_item;
  return public.catalog_record_to_json(v_item);
end $$;
revoke all on function public.save_item_catalog_definition(text,uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.save_item_catalog_definition(text,uuid,uuid,jsonb) to anon,authenticated;
-- CATALOG_SAVE_END

drop function if exists public.update_loot_item_asset(text,uuid,jsonb);

revoke execute on function public.require_dm_profile(text) from public, anon, authenticated;
grant execute on function public.get_update_assets(text) to anon, authenticated;
grant execute on function public.update_class_template_asset(text, uuid, jsonb) to anon, authenticated;
grant execute on function public.update_spell_asset(text, uuid, jsonb) to anon, authenticated;


-- Workbook-backed loot generator.

create table if not exists public.exploration_cave_nicknames (
  cave_number int primary key check (cave_number between 1 and 999),
  nickname text not null default '',
  updated_by uuid references public.profiles(id) on delete set null,
  updated_at timestamptz not null default now()
);

alter table public.exploration_cave_nicknames enable row level security;
revoke all on public.exploration_cave_nicknames from anon, authenticated;

drop trigger if exists exploration_cave_nicknames_touch_updated_at on public.exploration_cave_nicknames;
create trigger exploration_cave_nicknames_touch_updated_at
before update on public.exploration_cave_nicknames
for each row execute function public.touch_updated_at();

create or replace function public.get_exploration_cave_nicknames(p_session_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  if v_profile.role <> 'dm'::public.user_role then raise exception 'Only the Dungeon Master can use cave tools.'; end if;

  return jsonb_build_object(
    'nicknames', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'caveNumber', cave_number,
        'nickname', nickname,
        'updatedAt', updated_at
      ) order by cave_number), '[]'::jsonb)
      from public.exploration_cave_nicknames
      where length(trim(nickname)) > 0
    )
  );
end;
$$;

create or replace function public.set_exploration_cave_nickname(
  p_session_token text,
  p_cave_number int,
  p_nickname text
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_nickname text := left(trim(coalesce(p_nickname, '')), 80);
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  if v_profile.role <> 'dm'::public.user_role then raise exception 'Only the Dungeon Master can rename caves.'; end if;
  if p_cave_number < 1 or p_cave_number > 999 then raise exception 'Cave number is invalid.'; end if;

  if length(v_nickname) = 0 then
    delete from public.exploration_cave_nicknames where cave_number = p_cave_number;
  else
    insert into public.exploration_cave_nicknames (cave_number, nickname, updated_by)
    values (p_cave_number, v_nickname, v_profile.id)
    on conflict (cave_number) do update
      set nickname = excluded.nickname,
          updated_by = excluded.updated_by,
          updated_at = now();
  end if;

  return jsonb_build_object(
    'caveNumber', p_cave_number,
    'nickname', v_nickname
  );
end;
$$;

create or replace function public.get_exploration_state(p_session_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_settings jsonb;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  if v_profile.role <> 'dm'::public.user_role then raise exception 'Only the Dungeon Master can use exploration tools.'; end if;

  select settings into v_settings
  from public.loot_workbook_settings
  where id = 'default';

  return jsonb_build_object(
    'characters', (
      select coalesce(jsonb_agg(
        public.character_record_to_json(c)
        || jsonb_build_object(
          'inventoryOpenSlots',
          greatest(
            c.inventory_slots - (
              select count(*)::int
              from public.inventory_items i
              where i.character_id = c.id
                and i.parent_item_id is null
                and i.loadout_slot is null
                and i.slot_index >= 0
                and i.slot_index < c.inventory_slots
            ),
            0
          )
        )
        order by c.name
      ), '[]'::jsonb)
      from public.characters c
      where c.kind = 'player'
    ),
    'pools', (
      select coalesce(jsonb_agg(public.loot_pool_record_to_json(p) order by p.display_order, p.name), '[]'::jsonb)
      from public.loot_pools p
    ),
    'items', (
      select coalesce(jsonb_agg(public.loot_item_record_to_json(i) order by i.item_name), '[]'::jsonb)
      from public.loot_items i
      where i.is_active
    ),
    'settings', coalesce(v_settings, jsonb_build_object(
      'biomes', jsonb_build_array('Any', 'Caves', 'Goblins', 'Elven', 'Volcano', 'Mountains', 'Snow', 'Voidlands'),
      'difficulties', jsonb_build_array(1, 2, 3, 4, 5),
      'poolSizes', jsonb_build_array('Night Encounter', 'Small Cave', 'Medium Cave', 'Large Cave', 'Dragon Lair', 'Tower Floor', 'Base'),
      'roomTypes', jsonb_build_array('Normal', 'Secret Room', 'Tower Boss Room'),
      'luckPotionOptions', jsonb_build_array('None', 'Lesser', 'Greater', 'Greatest'),
      'baseRollsByPoolSize', jsonb_build_object('Night Encounter', 5, 'Small Cave', 10, 'Medium Cave', 15, 'Large Cave', 20, 'Dragon Lair', 50, 'Tower Floor', 25, 'Base', 50),
      'poolMultipliers', jsonb_build_object('Large Cave', 1.33, 'Dragon Lair', 5, 'Tower Floor', 2, 'Base', 2),
      'roomMultipliers', jsonb_build_object('Secret Room', 2, 'Tower Boss Room', 2),
      'luckPotionMultipliers', jsonb_build_object(
        'None', jsonb_build_object('legendary', 1, 'mythical', 1),
        'Lesser', jsonb_build_object('legendary', 2, 'mythical', 2),
        'Greater', jsonb_build_object('legendary', 3, 'mythical', 3),
        'Greatest', jsonb_build_object('legendary', 3, 'mythical', 5)
      ),
      'rareBoostRarities', jsonb_build_array('Rare', 'Epic', 'Legendary', 'Mythical'),
      'sourceFormulas', '{}'::jsonb
    ))
  );
end;
$$;

drop function if exists public.import_loot_items(text,jsonb);



drop function if exists public.cleanup_existing_unstackable_item_stacks();

drop function if exists public.award_exploration_loot_item(text, uuid, uuid, int);
drop function if exists public.award_exploration_loot_item(text, uuid, uuid, integer);

create or replace function public.award_exploration_loot_item(
  p_session_token text,
  p_character_id uuid,
  p_loot_item_id uuid,
  p_quantity numeric default 1
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_character public.characters%rowtype;
  v_loot public.loot_items%rowtype;
  v_catalog public.item_catalog%rowtype;
  v_currency_unit public.currency_units%rowtype;
  v_currency_key text;
  v_slot int;
  v_inventory_quantity numeric;
  v_modifiers jsonb := '{}'::jsonb;
  v_material text := '';
  v_is_two_handed boolean := false;
  v_storage_capacity int := 0;
  v_storage_item public.inventory_items%rowtype;
  v_target public.inventory_items%rowtype;
  v_item public.inventory_items%rowtype;
  v_quantity numeric := greatest(0.5, coalesce(p_quantity, 1));
  v_item_name text;
  v_item_type text;
  v_rarity public.item_rarity;
  v_potion_strength text;
  v_potion_property text;
  v_potion_quality text;
  v_has_open_inventory_slot boolean := false;
  v_storage_kind text;
  v_storage_active boolean := false;
  v_storage_slot int;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  if v_profile.role <> 'dm'::public.user_role then raise exception 'Only the Dungeon Master can give generated loot.'; end if;

  v_character := public.assert_inventory_access(v_profile, p_character_id, true);

  select * into v_loot from public.loot_items where id = p_loot_item_id and is_active;
  if v_loot.id is null then raise exception 'Loot item not found.'; end if;
  if v_loot.catalog_item_id is not null and not public.is_currency_loot_item(v_loot) then
    return public.add_character_inventory_item(p_session_token,v_character.id,null,null,'','','',v_quantity,
      p_catalog_item_id=>v_loot.catalog_item_id);
  end if;

  v_item_name := public.normalize_item_name(v_loot.item_name);
  v_item_type := public.normalize_item_type(v_loot.item_type);
  v_rarity := v_loot.rarity;

  if v_item_type = 'potion' then
    v_potion_strength := public.potion_strength_from_name(v_item_name);
    v_potion_property := public.potion_property_from_name(v_item_name);
    v_potion_quality := case
      when v_potion_property in ('Healing', 'Mana Regen') then null
      when lower(v_item_name) = 'empty flask' then null
      else public.potion_quality_from_name(v_item_name)
    end;
    if v_potion_strength is not null and v_potion_property is not null then
      v_item_name := public.format_potion_item_name(v_potion_strength, v_potion_property, v_potion_quality);
      v_rarity := public.potion_rarity_for(v_potion_strength, v_potion_property);
    elsif lower(v_item_name) = 'arcane nector' then
      v_rarity := 'Uncommon'::public.item_rarity;
    elsif lower(v_item_name) = 'empty flask' then
      v_rarity := 'Common'::public.item_rarity;
    end if;
  end if;

  select * into v_catalog
  from public.item_catalog
  where item_key = public.catalog_key_for_name(v_item_name)
  limit 1;

  v_quantity := public.assert_valid_item_quantity(v_item_name, v_item_type, v_quantity);
  if v_item_type = 'storage'::text then
    v_quantity := 1;
  end if;
  if v_catalog.id is not null then
    v_modifiers := v_catalog.default_modifiers;
    v_material := v_catalog.material;
    v_is_two_handed := v_catalog.is_two_handed;
    v_storage_capacity := v_catalog.storage_capacity;
  end if;

  if public.is_currency_loot_item(v_loot) then
    v_currency_key := case lower(v_item_name)
      when 'coin' then 'coin'
      when 'callis' then 'callis'
      when 'callor' then 'callor'
      when 'cal' then 'cal'
      else null
    end;

    if v_currency_key is null then
      raise exception 'Currency loot item is missing a matching wallet unit.';
    end if;

    select * into v_currency_unit
    from public.currency_units
    where unit_key = v_currency_key;

    if v_currency_unit.id is null then
      raise exception 'Currency unit % was not found.', v_currency_key;
    end if;

    insert into public.character_wallet_balances (character_id, currency_unit_id, amount)
    values (v_character.id, v_currency_unit.id, v_quantity::int)
    on conflict (character_id, currency_unit_id) do update
    set amount = public.character_wallet_balances.amount + excluded.amount;

    return jsonb_build_object(
      'currency', true,
      'characterId', v_character.id,
      'unitKey', v_currency_unit.unit_key,
      'unitName', v_currency_unit.name,
      'amount', v_quantity
    );
  end if;

  if v_item_type = 'pet' then
    return coalesce(
      public.place_pet_item_for_character(
        v_character.id,
        v_item_name,
        null,
        coalesce(v_loot.notes, ''),
        v_rarity,
        v_quantity,
        false,
        v_modifiers,
        null,
        null,
        v_material,
        0,
        v_is_two_handed
      ),
      jsonb_build_object(
        'petPlaced', 'stable',
        'characterId', v_character.id,
        'name', v_item_name,
        'quantity', 1
      )
    );
  end if;

  v_inventory_quantity := v_quantity;

  if v_item_type = 'storage'::text then
    v_storage_kind := public.additional_storage_kind(v_item_name, v_item_type);
    v_storage_active := v_storage_kind is not null
      and not public.character_storage_container_exists(v_character.id, v_item_name);
    v_storage_slot := case
      when v_storage_active then public.next_storage_container_slot(v_character.id)
      else public.find_first_free_inventory_slot(v_character.id, null, v_character.inventory_slots)
    end;
    if v_storage_slot is null then raise exception 'Inventory full.'; end if;

    insert into public.inventory_items (
      character_id,
      parent_item_id,
      slot_index,
      item_name,
      item_type,
      rarity,
      quantity,
      is_storage,
      storage_active,
      storage_capacity,
      modifiers,
      enchantment,
      material,
      enhancement_count,
      is_two_handed
    )
    values (
      v_character.id,
      null,
      v_storage_slot,
      v_item_name,
      v_item_type,
      v_rarity,
      1,
      true,
      v_storage_active,
      greatest(1, coalesce(nullif(v_storage_capacity, 0), public.catalog_storage_capacity(v_item_name))),
      v_modifiers,
      null,
      v_material,
      0,
      v_is_two_handed
    )
    returning * into v_storage_item;

    v_inventory_quantity := v_inventory_quantity - 1;
  end if;

  if v_inventory_quantity <= 0 then
    return public.inventory_item_record_to_json(v_storage_item);
  end if;

  select * into v_target
  from public.inventory_items i
  where i.character_id = v_character.id
    and i.parent_item_id is null
    and i.loadout_slot is null
    and i.item_catalog_id is null and not i.is_independent_item
    and lower(public.normalize_item_name(i.item_name)) = lower(public.normalize_item_name(v_item_name))
    and public.normalize_item_type(i.item_type) = public.normalize_item_type(v_item_type)
    and i.rarity = v_rarity
    and i.is_storage = false
    and coalesce(i.enchantment, '') = ''
    and coalesce(i.material, '') = coalesce(v_material, '')
    and coalesce(i.potion_strength, '') = coalesce(v_potion_strength, '')
    and coalesce(i.potion_property, '') = coalesce(v_potion_property, '')
    and coalesce(i.potion_quality, '') = coalesce(v_potion_quality, '')
    and i.enhancement_count = 0
    and i.is_two_handed = v_is_two_handed
    and public.item_catalog_stackable(v_item_name, v_item_type)
  order by i.slot_index
  limit 1;

  if v_target.id is not null then
    update public.inventory_items
    set quantity = quantity + v_inventory_quantity
    where id = v_target.id
    returning * into v_item;
  else
    v_has_open_inventory_slot := public.find_first_free_inventory_slot(v_character.id, null, v_character.inventory_slots) is not null;
    if not v_has_open_inventory_slot then
      raise exception 'Inventory full.';
    end if;

    v_slot := public.find_first_free_inventory_slot(v_character.id, null, v_character.inventory_slots);
    if v_slot is null then raise exception 'Inventory full.'; end if;

    insert into public.inventory_items (
      character_id,
      parent_item_id,
      slot_index,
      item_name,
      item_type,
      rarity,
      quantity,
      is_storage,
      storage_capacity,
      modifiers,
      enchantment,
      material,
      enhancement_count,
      is_two_handed,
      potion_strength,
      potion_property,
      potion_quality
    )
    values (
      v_character.id,
      null,
      v_slot,
      v_item_name,
      v_item_type,
      v_rarity,
      v_inventory_quantity,
      false,
      0,
      v_modifiers,
      null,
      v_material,
      0,
      v_is_two_handed,
      v_potion_strength,
      v_potion_property,
      v_potion_quality
    )
    returning * into v_item;
  end if;

  return public.inventory_item_record_to_json(v_item);
end;
$$;

create table if not exists public.world_map_uploads (
  id uuid primary key default gen_random_uuid(),
  uploaded_by uuid references public.profiles(id) on delete set null,
  file_name text not null default 'world-map',
  mime_type text not null default 'image/png',
  image_data_url text not null,
  created_at timestamptz not null default now(),
  constraint world_map_uploads_image_only check (mime_type like 'image/%'),
  constraint world_map_uploads_data_url_image check (image_data_url like 'data:image/%')
);

alter table public.world_map_uploads enable row level security;
revoke all on public.world_map_uploads from anon, authenticated;

create table if not exists public.world_map_pins (
  id uuid primary key default gen_random_uuid(),
  map_upload_id uuid not null references public.world_map_uploads(id) on delete cascade,
  created_by uuid references public.profiles(id) on delete set null,
  pin_type text not null,
  x numeric(8,6) not null,
  y numeric(8,6) not null,
  description text not null,
  created_at timestamptz not null default now(),
  constraint world_map_pins_type_valid check (pin_type in ('sword', 'puzzle', 'skull', 'flag', 'plant', 'chest')),
  constraint world_map_pins_x_unit check (x >= 0 and x <= 1),
  constraint world_map_pins_y_unit check (y >= 0 and y <= 1),
  constraint world_map_pins_description_present check (length(trim(description)) > 0)
);

create index if not exists world_map_pins_map_created_idx on public.world_map_pins(map_upload_id, created_at, id);
create index if not exists world_map_pins_created_by_idx on public.world_map_pins(created_by);

alter table public.world_map_pins enable row level security;
revoke all on public.world_map_pins from anon, authenticated;

create or replace function public.world_map_record_to_json(p_map public.world_map_uploads)
returns jsonb
language sql
stable
as $$
  select jsonb_build_object(
    'id', p_map.id,
    'fileName', p_map.file_name,
    'mimeType', p_map.mime_type,
    'imageDataUrl', p_map.image_data_url,
    'createdAt', p_map.created_at
  )
$$;

create or replace function public.world_map_pin_record_to_json(p_pin public.world_map_pins)
returns jsonb
language sql
stable
set search_path = public, extensions
as $$
  select jsonb_build_object(
    'id', p_pin.id,
    'mapId', p_pin.map_upload_id,
    'type', p_pin.pin_type,
    'x', p_pin.x,
    'y', p_pin.y,
    'description', p_pin.description,
    'createdBy', p_pin.created_by,
    'createdByName', coalesce((select display_name from public.profiles where id = p_pin.created_by), 'Unknown'),
    'createdAt', p_pin.created_at
  )
$$;

create or replace function public.current_world_map_payload()
returns jsonb
language plpgsql
stable
set search_path = public, extensions
as $$
declare
  v_map public.world_map_uploads%rowtype;
  v_pins jsonb := '[]'::jsonb;
begin
  select * into v_map
  from public.world_map_uploads
  order by created_at desc, id desc
  limit 1;

  if v_map.id is null then
    return jsonb_build_object('map', null, 'pins', '[]'::jsonb);
  end if;

  select coalesce(jsonb_agg(public.world_map_pin_record_to_json(p) order by p.created_at, p.id), '[]'::jsonb)
    into v_pins
  from public.world_map_pins p
  where p.map_upload_id = v_map.id;

  return jsonb_build_object(
    'map', public.world_map_record_to_json(v_map),
    'pins', v_pins
  );
end;
$$;

create or replace function public.get_world_map(p_session_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then
    raise exception 'Invalid or expired session.';
  end if;

  return public.current_world_map_payload();
end;
$$;

create or replace function public.upload_world_map(
  p_session_token text,
  p_image_data_url text,
  p_mime_type text,
  p_file_name text default 'world-map'
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_map public.world_map_uploads%rowtype;
  v_mime_type text := lower(trim(coalesce(p_mime_type, '')));
  v_file_name text := left(coalesce(nullif(trim(p_file_name), ''), 'world-map'), 160);
  v_image_data_url text := trim(coalesce(p_image_data_url, ''));
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then
    raise exception 'Invalid or expired session.';
  end if;
  if v_profile.role <> 'dm'::public.user_role then
    raise exception 'Only the Dungeon Master can update the world map.';
  end if;
  if v_mime_type not in ('image/png', 'image/jpeg', 'image/webp', 'image/gif') then
    raise exception 'Upload a PNG, JPEG, WEBP, or GIF image.';
  end if;
  if v_image_data_url not like 'data:image/%;base64,%' then
    raise exception 'World map image data was invalid.';
  end if;
  if length(v_image_data_url) > 12000000 then
    raise exception 'World map image is too large.';
  end if;

  insert into public.world_map_uploads (uploaded_by, file_name, mime_type, image_data_url)
  values (v_profile.id, v_file_name, v_mime_type, v_image_data_url)
  returning * into v_map;

  delete from public.world_map_uploads
  where id <> v_map.id;

  return public.current_world_map_payload();
end;
$$;

create or replace function public.add_world_map_pin(
  p_session_token text,
  p_pin_type text,
  p_x numeric,
  p_y numeric,
  p_description text
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_map public.world_map_uploads%rowtype;
  v_pin_type text := lower(trim(coalesce(p_pin_type, '')));
  v_description text := left(trim(coalesce(p_description, '')), 3000);
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then
    raise exception 'Invalid or expired session.';
  end if;

  select * into v_map
  from public.world_map_uploads
  order by created_at desc, id desc
  limit 1;

  if v_map.id is null then
    raise exception 'Upload a world map before placing pins.';
  end if;
  if v_pin_type not in ('sword', 'puzzle', 'skull', 'flag', 'plant', 'chest') then
    raise exception 'Choose a valid pin type.';
  end if;
  if p_x is null or p_y is null or p_x < 0 or p_x > 1 or p_y < 0 or p_y > 1 then
    raise exception 'Place the pin inside the map.';
  end if;
  if length(v_description) = 0 then
    raise exception 'Describe the map pin before placing it.';
  end if;

  insert into public.world_map_pins (map_upload_id, created_by, pin_type, x, y, description)
  values (v_map.id, v_profile.id, v_pin_type, p_x, p_y, v_description);

  return public.current_world_map_payload();
end;
$$;

create or replace function public.delete_world_map_pin(
  p_session_token text,
  p_pin_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_pin public.world_map_pins%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then
    raise exception 'Invalid or expired session.';
  end if;

  select * into v_pin
  from public.world_map_pins
  where id = p_pin_id;

  if v_pin.id is null then
    raise exception 'Map pin was not found.';
  end if;
  if v_profile.role <> 'dm'::public.user_role and v_pin.created_by is distinct from v_profile.id then
    raise exception 'Only the Dungeon Master or the player who placed this pin can delete it.';
  end if;

  delete from public.world_map_pins where id = v_pin.id;
  return public.current_world_map_payload();
end;
$$;

-- Consolidated final grants
grant execute on function public.get_character_ledger(text) to anon, authenticated;
grant execute on function public.create_campaign_character(text, text, uuid, text, text, text) to anon, authenticated;
revoke execute on function public.ensure_character_starter_armor(uuid) from public, anon, authenticated;
grant execute on function public.update_campaign_character(text, uuid, jsonb) to anon, authenticated;
grant execute on function public.delete_campaign_character(text, uuid) to anon, authenticated;
grant execute on function public.set_character_gift_inventory_open(text, uuid, boolean) to anon, authenticated;
grant execute on function public.get_dashboard_state(text) to anon, authenticated;
grant execute on function public.get_daily_rewards(text) to anon, authenticated;
grant execute on function public.update_daily_reward_schedule(text, jsonb) to anon, authenticated;
grant execute on function public.claim_daily_reward(text, date, uuid) to anon, authenticated;
grant execute on function public.shop_vendor_record_to_json(public.shop_vendors, boolean) to anon, authenticated;
grant execute on function public.shop_section_record_to_json(public.shop_sections) to anon, authenticated;
grant execute on function public.create_shop_section(text, uuid, jsonb) to anon, authenticated;
grant execute on function public.update_shop_section(text, uuid, uuid, jsonb) to anon, authenticated;
grant execute on function public.is_currency_loot_item(public.loot_items) to anon, authenticated;
grant execute on function public.loot_item_record_to_json(public.loot_items) to anon, authenticated;
grant execute on function public.get_exploration_state(text) to anon, authenticated;
grant execute on function public.get_exploration_cave_nicknames(text) to anon, authenticated;
grant execute on function public.set_exploration_cave_nickname(text, int, text) to anon, authenticated;
grant execute on function public.update_shop_vendor(text, uuid, jsonb) to anon, authenticated;
grant execute on function public.item_catalog_stackable(text, text) to anon, authenticated;
grant execute on function public.catalog_storage_capacity(text) to anon, authenticated;
grant execute on function public.additional_storage_kind(text, text) to anon, authenticated;
grant execute on function public.inventory_item_can_hold_children(public.inventory_items) to anon, authenticated;
grant execute on function public.split_inventory_item_stack(text, uuid, numeric, boolean) to anon, authenticated;
grant execute on function public.award_exploration_loot_item(text, uuid, uuid, numeric) to anon, authenticated;
grant execute on function public.world_map_record_to_json(public.world_map_uploads) to anon, authenticated;
grant execute on function public.world_map_pin_record_to_json(public.world_map_pins) to anon, authenticated;
grant execute on function public.get_world_map(text) to anon, authenticated;
grant execute on function public.upload_world_map(text, text, text, text) to anon, authenticated;
grant execute on function public.add_world_map_pin(text, text, numeric, numeric, text) to anon, authenticated;
grant execute on function public.delete_world_map_pin(text, uuid) to anon, authenticated;


-- ============================================================
-- ============================================================

-- Live app refresh signals.
-- Realtime clients listen to this single table and quietly reload the affected panels.

create table if not exists public.app_live_updates (
  scope text primary key,
  version bigint not null default 0,
  entity_id text,
  updated_at timestamptz not null default now(),
  constraint app_live_updates_scope_not_blank check (length(trim(scope)) > 0)
);

alter table public.app_live_updates enable row level security;
revoke all on table public.app_live_updates from anon, authenticated;
grant select on table public.app_live_updates to anon, authenticated;

drop policy if exists app_live_updates_read_all on public.app_live_updates;
create policy app_live_updates_read_all
on public.app_live_updates
for select
to anon, authenticated
using (true);

insert into public.app_live_updates (scope)
values
  ('dashboard'),
  ('notifications'),
  ('battle'),
  ('characters'),
  ('inventory'),
  ('house'),
  ('wagon'),
  ('spells'),
  ('cities'),
  ('bestiary'),
  ('world-map'),
  ('assets'),
  ('exploration'),
  ('caves'),
  ('trades')
on conflict (scope) do nothing;

create or replace function public.touch_app_live_update(
  p_scope text,
  p_entity_id text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_scope is null or length(trim(p_scope)) = 0 then
    return;
  end if;

  insert into public.app_live_updates (scope, version, entity_id, updated_at)
  values (trim(p_scope), 1, p_entity_id, now())
  on conflict (scope) do update
  set version = public.app_live_updates.version + 1,
      entity_id = excluded.entity_id,
      updated_at = excluded.updated_at;
end;
$$;

create or replace function public.touch_app_live_update_trigger()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_scope text;
  v_entity_id text;
begin
  v_entity_id := coalesce(to_jsonb(new)->>'id', to_jsonb(old)->>'id');
  foreach v_scope in array string_to_array(coalesce(tg_argv[0], ''), ',')
  loop
    perform public.touch_app_live_update(trim(v_scope), v_entity_id);
  end loop;
  return coalesce(new, old);
end;
$$;

-- Tile painting writes an entire drag gesture in one statement, so one live signal
-- is enough regardless of how many sparse cells were inserted or repainted.
create or replace function public.touch_battle_tile_paint_live_update_trigger()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  perform public.touch_app_live_update('battle', null);
  return null;
end;
$$;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
    and not exists (
      select 1
      from pg_publication_tables
      where pubname = 'supabase_realtime'
        and schemaname = 'public'
        and tablename = 'app_live_updates'
    )
  then
    alter publication supabase_realtime add table public.app_live_updates;
  end if;
end $$;

drop trigger if exists app_live_profiles on public.profiles;
create trigger app_live_profiles
after insert or update or delete on public.profiles
for each row execute function public.touch_app_live_update_trigger('dashboard,characters,notifications');

drop trigger if exists app_live_class_templates on public.class_templates;
create trigger app_live_class_templates
after insert or update or delete on public.class_templates
for each row execute function public.touch_app_live_update_trigger('battle,characters,assets');

drop trigger if exists app_live_characters on public.characters;
create trigger app_live_characters
after insert or update or delete on public.characters
for each row execute function public.touch_app_live_update_trigger('dashboard,battle,characters,cities,inventory');

drop trigger if exists app_live_currency_units on public.currency_units;
create trigger app_live_currency_units
after insert or update or delete on public.currency_units
for each row execute function public.touch_app_live_update_trigger('assets,cities,inventory');

drop trigger if exists app_live_character_wallet_balances on public.character_wallet_balances;
create trigger app_live_character_wallet_balances
after insert or update or delete on public.character_wallet_balances
for each row execute function public.touch_app_live_update_trigger('battle,characters,cities,inventory');

drop trigger if exists app_live_item_catalog on public.item_catalog;
create trigger app_live_item_catalog
after insert or update or delete on public.item_catalog
for each row execute function public.touch_app_live_update_trigger('assets,cities,inventory,house,wagon,battle,characters,trading-post,exploration');

drop trigger if exists app_live_inventory_items on public.inventory_items;
create trigger app_live_inventory_items
after insert or update or delete on public.inventory_items
for each row execute function public.touch_app_live_update_trigger('battle,characters,inventory,cities,wagon');

drop trigger if exists app_live_battles on public.battles;
create trigger app_live_battles
after insert or update or delete on public.battles
for each row execute function public.touch_app_live_update_trigger('dashboard,battle');

drop trigger if exists app_live_combatants on public.combatants;
create trigger app_live_combatants
after insert or update or delete on public.combatants
for each row execute function public.touch_app_live_update_trigger('dashboard,battle,characters');

drop trigger if exists app_live_battle_terrain on public.battle_terrain;
create trigger app_live_battle_terrain
after insert or update or delete on public.battle_terrain
for each row execute function public.touch_app_live_update_trigger('battle');

drop trigger if exists app_live_battle_tile_paint on public.battle_tile_paint;
create trigger app_live_battle_tile_paint
after insert or update or delete on public.battle_tile_paint
for each statement execute function public.touch_battle_tile_paint_live_update_trigger();

drop trigger if exists app_live_bestiary_entities on public.bestiary_entities;
create trigger app_live_bestiary_entities
after insert or update or delete on public.bestiary_entities
for each row execute function public.touch_app_live_update_trigger('battle,bestiary,assets');

drop trigger if exists app_live_bestiary_categories on public.bestiary_categories;
create trigger app_live_bestiary_categories
after insert or update or delete on public.bestiary_categories
for each row execute function public.touch_app_live_update_trigger('bestiary,assets');

drop trigger if exists app_live_world_map_uploads on public.world_map_uploads;
create trigger app_live_world_map_uploads
after insert or update or delete on public.world_map_uploads
for each row execute function public.touch_app_live_update_trigger('world-map');

drop trigger if exists app_live_world_map_pins on public.world_map_pins;
create trigger app_live_world_map_pins
after insert or update or delete on public.world_map_pins
for each row execute function public.touch_app_live_update_trigger('world-map');

drop trigger if exists app_live_cities on public.cities;
create trigger app_live_cities
after insert or update or delete on public.cities
for each row execute function public.touch_app_live_update_trigger('dashboard,cities,assets');

drop trigger if exists app_live_shop_vendors on public.shop_vendors;
create trigger app_live_shop_vendors
after insert or update or delete on public.shop_vendors
for each row execute function public.touch_app_live_update_trigger('cities,assets');

drop trigger if exists app_live_shop_sections on public.shop_sections;
create trigger app_live_shop_sections
after insert or update or delete on public.shop_sections
for each row execute function public.touch_app_live_update_trigger('cities,assets');

drop trigger if exists app_live_market_products on public.market_products;
create trigger app_live_market_products
after insert or update or delete on public.market_products
for each row execute function public.touch_app_live_update_trigger('cities,assets');

drop trigger if exists app_live_material_conversion_recipes on public.material_conversion_recipes;
create trigger app_live_material_conversion_recipes
after insert or update or delete on public.material_conversion_recipes
for each row execute function public.touch_app_live_update_trigger('cities,inventory,assets');

drop trigger if exists app_live_dragon_scale_fragment_catalog on public.dragon_scale_fragment_catalog;
create trigger app_live_dragon_scale_fragment_catalog
after insert or update or delete on public.dragon_scale_fragment_catalog
for each row execute function public.touch_app_live_update_trigger('cities,inventory,assets');




























drop trigger if exists app_live_wagon_activity_log on public.wagon_activity_log;
create trigger app_live_wagon_activity_log
after insert or update or delete on public.wagon_activity_log
for each row execute function public.touch_app_live_update_trigger('wagon,inventory');

drop trigger if exists app_live_spell_catalog on public.spell_catalog;
create trigger app_live_spell_catalog
after insert or update or delete on public.spell_catalog
for each row execute function public.touch_app_live_update_trigger('spells,cities,assets');

drop trigger if exists app_live_character_spells on public.character_spells;
create trigger app_live_character_spells
after insert or update or delete on public.character_spells
for each row execute function public.touch_app_live_update_trigger('battle,characters,spells');

drop trigger if exists app_live_loot_pools on public.loot_pools;
create trigger app_live_loot_pools
after insert or update or delete on public.loot_pools
for each row execute function public.touch_app_live_update_trigger('exploration,assets');

drop trigger if exists app_live_loot_items on public.loot_items;
create trigger app_live_loot_items
after insert or update or delete on public.loot_items
for each row execute function public.touch_app_live_update_trigger('exploration,assets');

drop trigger if exists app_live_loot_workbook_settings on public.loot_workbook_settings;
create trigger app_live_loot_workbook_settings
after insert or update or delete on public.loot_workbook_settings
for each row execute function public.touch_app_live_update_trigger('exploration,assets');

drop trigger if exists app_live_campaign_notifications on public.campaign_notifications;
create trigger app_live_campaign_notifications
after insert or update or delete on public.campaign_notifications
for each row execute function public.touch_app_live_update_trigger('dashboard,notifications,trades');

drop trigger if exists app_live_daily_reward_schedule on public.daily_reward_schedule;
create trigger app_live_daily_reward_schedule
after insert or update or delete on public.daily_reward_schedule
for each row execute function public.touch_app_live_update_trigger('dashboard');

drop trigger if exists app_live_daily_reward_claims on public.daily_reward_claims;
create trigger app_live_daily_reward_claims
after insert or update or delete on public.daily_reward_claims
for each row execute function public.touch_app_live_update_trigger('dashboard,inventory');

drop trigger if exists app_live_trade_offers on public.trade_offers;
create trigger app_live_trade_offers
after insert or update or delete on public.trade_offers
for each row execute function public.touch_app_live_update_trigger('dashboard,notifications,trades,inventory');

drop trigger if exists app_live_exploration_cave_nicknames on public.exploration_cave_nicknames;
create trigger app_live_exploration_cave_nicknames
after insert or update or delete on public.exploration_cave_nicknames
for each row execute function public.touch_app_live_update_trigger('caves,exploration');

grant execute on function public.touch_app_live_update(text, text) to anon, authenticated;
grant execute on function public.touch_app_live_update_trigger() to anon, authenticated;


-- ============================================================
-- Ruined City hub and construction projects.

alter table public.cities
  add column if not exists description text not null default '',
  add column if not exists primary_color text not null default '#d1a85b',
  add column if not exists secondary_color text not null default '#1f7875',
  add column if not exists accent_color text not null default '#f5b44c',
  add column if not exists is_player_visible boolean not null default true,
  add column if not exists is_current_residence boolean not null default false,
  add column if not exists show_under_construction boolean not null default false;

insert into public.cities (city_key, name, description, is_locked, is_current_residence, show_under_construction, display_order)
values ('the-ruined-city', 'The Ruined City*', '', false, false, false, 5)
on conflict (city_key) do nothing;

update public.cities
set is_current_residence = true,
    updated_at = now()
where city_key = 'the-ruined-city'
  and not exists (
    select 1
    from public.cities existing
    where existing.is_current_residence
  );

update public.characters c
set location_city_key = city.city_key,
    location_name = city.name
from public.cities city
where c.location_city_key is null
  and public.city_names_match(city.name, c.location_name);

update public.characters c
set location_name = city.name
from public.cities city
where c.location_city_key = city.city_key
  and c.location_name is distinct from city.name;

update public.characters c
set location_city_key = null,
    location_name = 'Wild'
where c.location_city_key is not null
  and not exists (
    select 1
    from public.cities city
    where city.city_key = c.location_city_key
  );

update public.characters c
set location_city_key = null,
    location_name = 'Wild'
where not public.city_names_match(c.location_name, 'Wild')
  and c.location_city_key is null
  and not exists (
    select 1
    from public.cities city
    where public.city_names_match(city.name, c.location_name)
  );

alter table public.characters
  drop constraint if exists characters_location_city_key_fkey;

alter table public.characters
  add constraint characters_location_city_key_fkey
  foreign key (location_city_key)
  references public.cities(city_key)
  on update cascade
  on delete set null;

drop index if exists cities_one_current_residence_idx;
create unique index cities_one_current_residence_idx
on public.cities ((is_current_residence))
where is_current_residence;

do $$
begin
  if exists (select 1 from public.app_data_repairs where repair_key = 'construction-catalog-seed-v1') then return; end if;
  perform public.upsert_item_catalog_entry(seed.name, seed.kind, seed.rarity, 'Construction Materials',
    array['Construction material']::text[], 1, true, '{}'::jsonb, seed.material, false, 0, seed.notes, true, seed.rank)
  from (values
    ('Wood Logs','material','Common','Wood','Construction-ready logs for city projects.',4000),
    ('Stone Scale','ore','Common','Stone','Measured stone for city projects.',4010),
    ('Coal','ore','Uncommon','Coal','Usable coal for city projects and crafting.',4020)
  ) seed(name,kind,rarity,material,notes,rank)
  where not exists (select 1 from public.item_catalog c where c.item_key = public.catalog_key_for_name(seed.name));
  insert into public.app_data_repairs (repair_key) values ('construction-catalog-seed-v1') on conflict do nothing;
end $$;

create table if not exists public.city_construction_projects (
  id uuid primary key default gen_random_uuid(),
  city_key text not null references public.cities(city_key) on delete cascade,
  project_name text not null,
  status text not null default 'active' check (status in ('active', 'ended')),
  display_order int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.city_construction_requirements (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.city_construction_projects(id) on delete cascade,
  item_catalog_id uuid not null references public.item_catalog(id),
  required_quantity numeric(12,1) not null check (required_quantity > 0),
  contributed_quantity numeric(12,1) not null default 0 check (contributed_quantity >= 0),
  display_order int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(project_id, item_catalog_id)
);

create table if not exists public.city_construction_contributions (
  id uuid primary key default gen_random_uuid(),
  project_id uuid not null references public.city_construction_projects(id) on delete cascade,
  requirement_id uuid not null references public.city_construction_requirements(id) on delete cascade,
  character_id uuid not null references public.characters(id) on delete cascade,
  source_item_id uuid,
  item_catalog_id uuid not null references public.item_catalog(id),
  quantity numeric(12,1) not null check (quantity > 0),
  created_at timestamptz not null default now()
);

create index if not exists city_construction_projects_city_idx on public.city_construction_projects(city_key, status, display_order);
create index if not exists city_construction_requirements_project_idx on public.city_construction_requirements(project_id, display_order);
create index if not exists city_construction_contributions_project_idx on public.city_construction_contributions(project_id, created_at desc);

alter table public.city_construction_projects enable row level security;
alter table public.city_construction_requirements enable row level security;
alter table public.city_construction_contributions enable row level security;

revoke all on public.city_construction_projects from anon, authenticated;
revoke all on public.city_construction_requirements from anon, authenticated;
revoke all on public.city_construction_contributions from anon, authenticated;

drop trigger if exists city_construction_projects_touch_updated_at on public.city_construction_projects;
create trigger city_construction_projects_touch_updated_at
before update on public.city_construction_projects
for each row execute function public.touch_updated_at();

drop trigger if exists city_construction_requirements_touch_updated_at on public.city_construction_requirements;
create trigger city_construction_requirements_touch_updated_at
before update on public.city_construction_requirements
for each row execute function public.touch_updated_at();

drop trigger if exists app_live_city_construction_projects on public.city_construction_projects;
create trigger app_live_city_construction_projects
after insert or update or delete on public.city_construction_projects
for each row execute function public.touch_app_live_update_trigger('cities,inventory,assets');

drop trigger if exists app_live_city_construction_requirements on public.city_construction_requirements;
create trigger app_live_city_construction_requirements
after insert or update or delete on public.city_construction_requirements
for each row execute function public.touch_app_live_update_trigger('cities,inventory,assets');

drop trigger if exists app_live_city_construction_contributions on public.city_construction_contributions;
create trigger app_live_city_construction_contributions
after insert or update or delete on public.city_construction_contributions
for each row execute function public.touch_app_live_update_trigger('cities,inventory');

create or replace function public.city_record_to_json(p_city public.cities)
returns jsonb
language sql
stable
as $$
  select jsonb_build_object(
    'id', p_city.id,
    'key', p_city.city_key,
    'name', p_city.name,
    'description', p_city.description,
    'primaryColor', p_city.primary_color,
    'secondaryColor', p_city.secondary_color,
    'accentColor', p_city.accent_color,
    'locked', p_city.is_locked,
    'visibleToPlayers', p_city.is_player_visible,
    'currentResidence', p_city.is_current_residence,
    'showUnderConstruction', p_city.show_under_construction,
    'order', p_city.display_order
  )
$$;

create or replace function public.city_construction_requirement_to_json(p_requirement public.city_construction_requirements)
returns jsonb
language sql
stable
set search_path = public
as $$
  select jsonb_build_object(
    'id', p_requirement.id,
    'projectId', p_requirement.project_id,
    'item', public.catalog_record_to_json(c),
    'requiredQuantity', p_requirement.required_quantity,
    'contributedQuantity', p_requirement.contributed_quantity,
    'complete', p_requirement.contributed_quantity >= p_requirement.required_quantity,
    'order', p_requirement.display_order
  )
  from public.item_catalog c
  where c.id = p_requirement.item_catalog_id
$$;

create or replace function public.city_construction_project_to_json(p_project public.city_construction_projects)
returns jsonb
language sql
stable
set search_path = public
as $$
  with requirement_totals as (
    select
      coalesce(sum(r.required_quantity), 0) as required_total,
      coalesce(sum(least(r.contributed_quantity, r.required_quantity)), 0) as contributed_total,
      bool_and(r.contributed_quantity >= r.required_quantity) as all_complete
    from public.city_construction_requirements r
    where r.project_id = p_project.id
  )
  select jsonb_build_object(
    'id', p_project.id,
    'cityKey', p_project.city_key,
    'name', p_project.project_name,
    'status', p_project.status,
    'order', p_project.display_order,
    'complete', coalesce(t.all_complete, false) and t.required_total > 0,
    'progress', case when t.required_total > 0 then least(1, t.contributed_total / t.required_total) else 0 end,
    'requirements', (
      select coalesce(jsonb_agg(public.city_construction_requirement_to_json(r) order by r.display_order, r.created_at), '[]'::jsonb)
      from public.city_construction_requirements r
      where r.project_id = p_project.id
    )
  )
  from requirement_totals t
$$;

create or replace function public.get_discovered_cities(p_session_token text)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then
    raise exception 'Invalid or expired session.';
  end if;

  return jsonb_build_object(
    'profiles', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', p.id,
        'username', p.username::text,
        'displayName', p.display_name,
        'role', p.role
      ) order by p.display_name), '[]'::jsonb)
      from public.profiles p
    ),
    'characters', (
      select coalesce(jsonb_agg(public.character_record_to_json(c) order by c.name), '[]'::jsonb)
      from public.characters c
      where c.kind = 'player'
        and (v_profile.role = 'dm'::public.user_role or c.owner_user_id = v_profile.id)
    ),
    'cities', (
      select coalesce(jsonb_agg(public.city_record_to_json(c) order by c.is_current_residence desc, c.display_order, c.name), '[]'::jsonb)
      from public.cities c
      where v_profile.role = 'dm'::public.user_role or c.is_player_visible
    ),
    'vendors', (
      select coalesce(jsonb_agg(public.shop_vendor_record_to_json(v, v_profile.role = 'dm'::public.user_role) order by v.city_key, v.display_order, v.name), '[]'::jsonb)
      from public.shop_vendors v
      join public.cities c on c.city_key = v.city_key
      where v_profile.role = 'dm'::public.user_role or (c.is_player_visible and not v.is_hidden)
    ),
    'constructionProjects', (
      select coalesce(jsonb_agg(public.city_construction_project_to_json(p) order by p.city_key, p.display_order, p.project_name), '[]'::jsonb)
      from public.city_construction_projects p
      join public.cities c on c.city_key = p.city_key
      where p.status = 'active'
        and (v_profile.role = 'dm'::public.user_role or c.is_player_visible)
    )
  );
end;
$$;

create or replace function public.update_city_access(
  p_session_token text,
  p_city_key text,
  p_patch jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_patch jsonb := coalesce(p_patch, '{}'::jsonb);
  v_city public.cities%rowtype;
  v_new_name text;
begin
  v_profile := public.require_dm_profile(p_session_token);

  select *
  into v_city
  from public.cities
  where city_key = p_city_key;

  if v_city.id is null then
    raise exception 'City not found.';
  end if;

  if coalesce((v_patch->>'currentResidence')::boolean, false) then
    update public.cities set is_current_residence = false where is_current_residence;
  end if;

  update public.cities
  set
    name = case when v_patch ? 'name' then coalesce(nullif(trim(v_patch->>'name'), ''), name) else name end,
    description = case when v_patch ? 'description' then coalesce(v_patch->>'description', '') else description end,
    primary_color = case when v_patch ? 'primaryColor' then coalesce(nullif(trim(v_patch->>'primaryColor'), ''), primary_color) else primary_color end,
    secondary_color = case when v_patch ? 'secondaryColor' then coalesce(nullif(trim(v_patch->>'secondaryColor'), ''), secondary_color) else secondary_color end,
    accent_color = case when v_patch ? 'accentColor' then coalesce(nullif(trim(v_patch->>'accentColor'), ''), accent_color) else accent_color end,
    is_locked = case when v_patch ? 'locked' then coalesce((v_patch->>'locked')::boolean, false) else is_locked end,
    is_player_visible = case when v_patch ? 'visibleToPlayers' then coalesce((v_patch->>'visibleToPlayers')::boolean, false) else is_player_visible end,
    show_under_construction = case when v_patch ? 'showUnderConstruction' then coalesce((v_patch->>'showUnderConstruction')::boolean, false) else show_under_construction end,
    is_current_residence = case when v_patch ? 'currentResidence' then coalesce((v_patch->>'currentResidence')::boolean, false) else is_current_residence end,
    display_order = case when v_patch ? 'order' then greatest(0, (v_patch->>'order')::int) else display_order end
  where city_key = p_city_key
  returning name into v_new_name;

  update public.characters
  set location_city_key = p_city_key,
      location_name = v_new_name
  where location_city_key = p_city_key
     or (
       location_city_key is null
       and public.city_names_match(location_name, v_city.name)
     );

  if not exists (select 1 from public.cities where is_current_residence) then
    update public.cities
    set is_current_residence = true
    where city_key = p_city_key;
  end if;

  return public.get_discovered_cities(p_session_token);
end;
$$;

create or replace function public.create_discovered_city(
  p_session_token text,
  p_patch jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_patch jsonb := coalesce(p_patch, '{}'::jsonb);
  v_name text := coalesce(nullif(trim(v_patch->>'name'), ''), 'New City');
  v_city_key text;
begin
  v_profile := public.require_dm_profile(p_session_token);
  v_city_key := public.safe_slug(v_name);

  if v_city_key = '' then
    v_city_key := 'city';
  end if;

  if exists (select 1 from public.cities where city_key = v_city_key) then
    v_city_key := v_city_key || '-' || substring(gen_random_uuid()::text from 1 for 8);
  end if;

  if coalesce((v_patch->>'currentResidence')::boolean, false) then
    update public.cities set is_current_residence = false where is_current_residence;
  end if;

  insert into public.cities (
    city_key,
    name,
    description,
    primary_color,
    secondary_color,
    accent_color,
    is_locked,
    is_player_visible,
    is_current_residence,
    show_under_construction,
    display_order
  )
  values (
    v_city_key,
    v_name,
    coalesce(v_patch->>'description', ''),
    coalesce(nullif(trim(v_patch->>'primaryColor'), ''), '#8f6a46'),
    coalesce(nullif(trim(v_patch->>'secondaryColor'), ''), '#345c52'),
    coalesce(nullif(trim(v_patch->>'accentColor'), ''), '#c99f65'),
    coalesce((v_patch->>'locked')::boolean, true),
    coalesce((v_patch->>'visibleToPlayers')::boolean, false),
    coalesce((v_patch->>'currentResidence')::boolean, false),
    coalesce((v_patch->>'showUnderConstruction')::boolean, false),
    greatest(0, coalesce((v_patch->>'order')::int, (select coalesce(max(display_order), 0) + 10 from public.cities)))
  );

  return public.get_discovered_cities(p_session_token);
end;
$$;

create or replace function public.construction_source_item_accessible(
  p_profile public.profiles,
  p_actor public.characters,
  p_item public.inventory_items
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_root public.inventory_items%rowtype;
  v_owner public.characters%rowtype;
begin
  if p_item.character_id = p_actor.id then
    return true;
  end if;

  with recursive ancestry as (
    select i.*
    from public.inventory_items i
    where i.id = p_item.id
    union all
    select parent.*
    from public.inventory_items parent
    join ancestry child on child.parent_item_id = parent.id
  )
  select * into v_root
  from ancestry
  where parent_item_id is null
  order by id
  limit 1;

  if v_root.id is null then
    return false;
  end if;

  select * into v_owner
  from public.characters
  where id = v_root.character_id;

  return public.inventory_storage_visible_to_profile(p_profile, v_root, v_owner)
    and public.characters_share_location(v_owner, p_actor);
end;
$$;

create or replace function public.create_city_construction_project(
  p_session_token text,
  p_city_key text,
  p_project_name text,
  p_requirements jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_project public.city_construction_projects%rowtype;
  v_entry jsonb;
  v_catalog public.item_catalog%rowtype;
  v_quantity numeric;
  v_order int := 0;
begin
  v_profile := public.require_dm_profile(p_session_token);

  if not exists (select 1 from public.cities where city_key = p_city_key) then
    raise exception 'City not found.';
  end if;
  if length(trim(coalesce(p_project_name, ''))) = 0 then
    raise exception 'Project name is required.';
  end if;
  if jsonb_typeof(coalesce(p_requirements, '[]'::jsonb)) <> 'array' or jsonb_array_length(coalesce(p_requirements, '[]'::jsonb)) = 0 then
    raise exception 'Add at least one required material.';
  end if;

  insert into public.city_construction_projects (city_key, project_name, display_order)
  values (
    p_city_key,
    trim(p_project_name),
    coalesce((select max(display_order) + 10 from public.city_construction_projects where city_key = p_city_key), 10)
  )
  returning * into v_project;

  for v_entry in select * from jsonb_array_elements(coalesce(p_requirements, '[]'::jsonb))
  loop
    select * into v_catalog from public.item_catalog where id = (v_entry->>'itemCatalogId')::uuid and is_active;
    if v_catalog.id is null then raise exception 'Required item was not found in the item catalog.'; end if;
    v_quantity := public.assert_valid_item_quantity(v_catalog.item_name, v_catalog.item_type, coalesce((v_entry->>'quantity')::numeric, 0));
    v_order := v_order + 10;

    insert into public.city_construction_requirements (project_id, item_catalog_id, required_quantity, display_order)
    values (v_project.id, v_catalog.id, v_quantity, v_order)
    on conflict (project_id, item_catalog_id) do update
    set required_quantity = public.city_construction_requirements.required_quantity + excluded.required_quantity;
  end loop;

  return public.get_discovered_cities(p_session_token);
end;
$$;

create or replace function public.update_city_construction_project(
  p_session_token text,
  p_project_id uuid,
  p_patch jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_patch jsonb := coalesce(p_patch, '{}'::jsonb);
  v_project public.city_construction_projects%rowtype;
  v_entry jsonb;
  v_catalog public.item_catalog%rowtype;
  v_quantity numeric;
  v_seen uuid[] := '{}';
  v_order int := 0;
begin
  v_profile := public.require_dm_profile(p_session_token);

  select * into v_project from public.city_construction_projects where id = p_project_id;
  if v_project.id is null then raise exception 'Project not found.'; end if;

  update public.city_construction_projects
  set project_name = case when v_patch ? 'name' then coalesce(nullif(trim(v_patch->>'name'), ''), project_name) else project_name end,
      status = case when v_patch ? 'status' and v_patch->>'status' = 'ended' then 'ended' else status end,
      display_order = case when v_patch ? 'order' then greatest(0, (v_patch->>'order')::int) else display_order end
  where id = p_project_id;

  if v_patch ? 'requirements' then
    if jsonb_typeof(v_patch->'requirements') <> 'array' or jsonb_array_length(v_patch->'requirements') = 0 then
      raise exception 'A project needs at least one required material.';
    end if;

    for v_entry in select * from jsonb_array_elements(v_patch->'requirements')
    loop
      select * into v_catalog from public.item_catalog where id = (v_entry->>'itemCatalogId')::uuid and is_active;
      if v_catalog.id is null then raise exception 'Required item was not found in the item catalog.'; end if;
      v_quantity := public.assert_valid_item_quantity(v_catalog.item_name, v_catalog.item_type, coalesce((v_entry->>'quantity')::numeric, 0));
      v_order := v_order + 10;
      v_seen := array_append(v_seen, v_catalog.id);

      insert into public.city_construction_requirements (project_id, item_catalog_id, required_quantity, display_order)
      values (p_project_id, v_catalog.id, v_quantity, v_order)
      on conflict (project_id, item_catalog_id) do update
      set required_quantity = greatest(excluded.required_quantity, public.city_construction_requirements.contributed_quantity),
          display_order = excluded.display_order;
    end loop;

    delete from public.city_construction_requirements
    where project_id = p_project_id
      and not (item_catalog_id = any(v_seen))
      and contributed_quantity = 0;
  end if;

  return public.get_discovered_cities(p_session_token);
end;
$$;

create or replace function public.contribute_city_construction_project(
  p_session_token text,
  p_character_id uuid,
  p_project_id uuid,
  p_contributions jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_actor public.characters%rowtype;
  v_project public.city_construction_projects%rowtype;
  v_city public.cities%rowtype;
  v_entry jsonb;
  v_requirement public.city_construction_requirements%rowtype;
  v_catalog public.item_catalog%rowtype;
  v_item public.inventory_items%rowtype;
  v_quantity numeric;
  v_remaining numeric;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;

  v_actor := public.assert_inventory_access(v_profile, p_character_id, false);

  select * into v_project from public.city_construction_projects where id = p_project_id and status = 'active';
  if v_project.id is null then raise exception 'Active project not found.'; end if;

  select * into v_city from public.cities where city_key = v_project.city_key;
  if v_city.id is null then raise exception 'Project city not found.'; end if;
  if v_city.is_locked then raise exception 'This city is locked by the Dungeon Master.'; end if;
  if not v_city.show_under_construction then raise exception 'Construction is not open in this city.'; end if;
  if not public.character_is_in_city(v_actor, v_city.city_key) then
    raise exception '% is in %, not %.', v_actor.name, v_actor.location_name, v_city.name;
  end if;
  if jsonb_typeof(coalesce(p_contributions, '[]'::jsonb)) <> 'array' or jsonb_array_length(coalesce(p_contributions, '[]'::jsonb)) = 0 then
    raise exception 'Choose at least one item to contribute.';
  end if;

  for v_entry in select * from jsonb_array_elements(coalesce(p_contributions, '[]'::jsonb))
  loop
    select * into v_requirement
    from public.city_construction_requirements
    where id = (v_entry->>'requirementId')::uuid
      and project_id = p_project_id
    for update;
    if v_requirement.id is null then raise exception 'Project material requirement not found.'; end if;

    select * into v_catalog from public.item_catalog where id = v_requirement.item_catalog_id;
    if v_catalog.id is null then raise exception 'Catalog item not found.'; end if;

    select * into v_item from public.inventory_items where id = (v_entry->>'itemId')::uuid for update;
    if v_item.id is null then raise exception 'Contribution item not found.'; end if;
    if v_item.is_storage or v_item.item_type = 'pet' then raise exception 'Storage containers and pets cannot be consumed for construction.'; end if;
    if v_item.loadout_slot is not null then raise exception 'Remove % from the active loadout before contributing it.', v_item.item_name; end if;
    if v_item.item_catalog_id is distinct from v_catalog.id and (
      v_item.item_catalog_id is not null or v_item.is_independent_item
      or public.catalog_key_for_name(public.normalize_item_name(v_item.item_name)) <> v_catalog.item_key
    ) then
      raise exception '% does not match the required material %.', v_item.item_name, v_catalog.item_name;
    end if;
    if not public.construction_source_item_accessible(v_profile, v_actor, v_item) then
      raise exception 'That item is not in accessible storage for this city.';
    end if;

    v_remaining := greatest(0, v_requirement.required_quantity - v_requirement.contributed_quantity);
    if v_remaining <= 0 then raise exception '% is already complete.', v_catalog.item_name; end if;
    v_quantity := public.assert_inventory_item_quantity(v_item, coalesce((v_entry->>'quantity')::numeric, 0));
    if v_quantity > v_item.quantity then raise exception 'Not enough % in that stack.', v_item.item_name; end if;
    if v_quantity > v_remaining then raise exception 'That contribution exceeds the remaining % needed.', v_catalog.item_name; end if;

    update public.city_construction_requirements
    set contributed_quantity = contributed_quantity + v_quantity
    where id = v_requirement.id;

    insert into public.city_construction_contributions (project_id, requirement_id, character_id, source_item_id, item_catalog_id, quantity)
    values (p_project_id, v_requirement.id, v_actor.id, v_item.id, v_catalog.id, v_quantity);

    if v_item.quantity = v_quantity then
      delete from public.inventory_items where id = v_item.id;
    else
      update public.inventory_items set quantity = quantity - v_quantity where id = v_item.id;
    end if;
  end loop;

  return public.get_discovered_cities(p_session_token);
end;
$$;

grant execute on function public.city_construction_requirement_to_json(public.city_construction_requirements) to anon, authenticated;
grant execute on function public.city_construction_project_to_json(public.city_construction_projects) to anon, authenticated;
grant execute on function public.update_city_access(text, text, jsonb) to anon, authenticated;
grant execute on function public.create_discovered_city(text, jsonb) to anon, authenticated;
grant execute on function public.construction_source_item_accessible(public.profiles, public.characters, public.inventory_items) to anon, authenticated;
grant execute on function public.create_city_construction_project(text, text, text, jsonb) to anon, authenticated;
grant execute on function public.update_city_construction_project(text, uuid, jsonb) to anon, authenticated;
grant execute on function public.contribute_city_construction_project(text, uuid, uuid, jsonb) to anon, authenticated;

grant execute on function public.city_names_match(text, text) to anon, authenticated;

-- ============================================================

-- Canonical property storage cutover.
-- Existing legacy tables are read only by the preservation transaction below.
begin;

create table if not exists public.storage_properties (
  id uuid primary key default gen_random_uuid(),
  owner_user_id uuid not null references public.profiles(id) on delete cascade,
  property_kind text not null,
  city_key text not null default 'wild',
  property_name text not null,
  capacity integer not null check (capacity between 0 and 500),
  display_order integer not null default 0 check (display_order >= 0),
  is_main boolean not null default false,
  is_locked boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint storage_properties_name_not_blank check (length(trim(property_name)) > 0),
  constraint storage_properties_city_key_not_blank check (length(trim(city_key)) > 0)
);

alter table public.storage_properties drop constraint if exists storage_properties_property_kind_check;
alter table public.storage_properties add constraint storage_properties_property_kind_check
  check (property_kind in ('house', 'stable', 'dm_inventory'));

create unique index if not exists storage_properties_one_main_house
  on public.storage_properties(owner_user_id)
  where property_kind = 'house' and is_main;
create index if not exists storage_properties_owner_order
  on public.storage_properties(owner_user_id, display_order, created_at, id);
create index if not exists storage_properties_city
  on public.storage_properties(city_key);

alter table public.storage_properties enable row level security;
revoke all on public.storage_properties from anon, authenticated;

drop trigger if exists normalize_additional_storage_inventory_item_trigger on public.inventory_items;
drop trigger if exists validate_inventory_item_placement_trigger on public.inventory_items;
drop trigger if exists protect_recovery_storage_trigger on public.inventory_items;
drop trigger if exists reconcile_additional_storage_trigger on public.inventory_items;
drop trigger if exists settle_recovery_after_capacity_change on public.characters;

alter table public.inventory_items
  add column if not exists property_id uuid references public.storage_properties(id) on delete cascade,
  add column if not exists storage_is_main boolean not null default false,
  add column if not exists storage_display_order integer not null default 0;

alter table public.market_products add column if not exists boarded_item_id uuid;
create unique index if not exists market_products_boarded_item_unique
  on public.market_products(boarded_item_id) where boarded_item_id is not null;

alter table public.inventory_items alter column character_id drop not null;

-- Old indexes assume every item belongs to a character. They are replaced after migration.
drop index if exists public.inventory_container_slot_unique;
drop index if exists public.inventory_loadout_slot_unique;
drop index if exists public.inventory_root_slot_unique;
drop index if exists public.inventory_parent_slot_unique;
drop index if exists public.inventory_character_slot_unique;
drop index if exists public.inventory_property_slot_unique;
drop index if exists public.inventory_character_root_slot_unique;
drop index if exists public.inventory_character_active_storage_kind_unique;
drop index if exists public.inventory_property_root_slot_unique;
drop index if exists public.inventory_child_slot_unique;
drop index if exists public.inventory_character_loadout_slot_unique;
drop index if exists public.inventory_items_property_idx;

do $$
declare
  v_legacy_house_items bigint := 0;
  v_legacy_properties bigint := 0;
  v_collision_count bigint := 0;
  v_mismatch_count bigint := 0;
  v_property record;
  v_target_property public.storage_properties%rowtype;
  v_slot integer;
  v_kind text;
  v_city_key text;
begin
  if to_regclass('public.player_houses') is null
    and to_regclass('public.house_inventory_items') is null
    and to_regclass('public.campaign_properties') is null
  then
    if to_regclass('public.storage_properties') is null
      or to_regprocedure('public.get_player_homes(text,uuid,uuid,text,uuid)') is null
      or not exists (
        select 1
        from pg_constraint
        where conrelid = 'public.inventory_items'::regclass
          and conname = 'inventory_items_canonical_location_check'
      )
    then
      raise exception 'Legacy storage sources are absent, but a completed canonical storage installation could not be verified.';
    end if;

    -- A successful earlier run already preserved and migrated the legacy rows.
    -- Skip only the one-time copy; the idempotent runtime installation below
    -- still refreshes functions, triggers, grants, and integrity checks.
    return;
  end if;

  if to_regclass('public.player_houses') is null
    or to_regclass('public.house_inventory_items') is null
    or to_regclass('public.campaign_properties') is null
  then
    raise exception 'Canonical storage migration found an unsafe mixed state: some legacy source tables exist and others are missing.';
  end if;

  if to_regclass('public.player_main_homes') is null
    or to_regclass('public.player_home_display_orders') is null
  then
    raise exception 'Canonical storage migration is missing required legacy home ordering tables.';
  end if;

  select count(*) into v_legacy_house_items from public.house_inventory_items;
  select count(*) into v_legacy_properties from public.campaign_properties;

  select count(*) into v_collision_count
  from public.house_inventory_items legacy
  join public.inventory_items item on item.id = legacy.id;
  if v_collision_count > 0 then
    raise exception 'Storage migration aborted: % legacy house item IDs already exist in inventory_items.', v_collision_count;
  end if;

  select count(*) into v_collision_count
  from public.campaign_properties legacy
  join public.inventory_items item on item.id = legacy.id;
  if v_collision_count > 0 then
    raise exception 'Storage migration aborted: % legacy property IDs already exist in inventory_items.', v_collision_count;
  end if;

  insert into public.storage_properties (
    id, owner_user_id, property_kind, city_key, property_name, capacity,
    display_order, is_main, is_locked, created_at, updated_at
  )
  select
    house.id,
    house.owner_user_id,
    case when house.house_kind = 'stable' then 'stable' else 'house' end,
    coalesce(
      (select city.city_key from public.cities city
        where lower(trim(city.name)) = lower(trim(house.city_name))
          or city.city_key = public.safe_slug(house.city_name)
        order by (lower(trim(city.name)) = lower(trim(house.city_name))) desc
        limit 1),
      nullif(public.safe_slug(house.city_name), ''),
      'wild'
    ),
    case when house.house_kind = 'stable'
      then coalesce(nullif(trim(house.stable_name), ''), 'Stable')
      else coalesce(nullif(trim(house.house_name), ''), 'House')
    end,
    case when house.house_kind = 'stable' then house.stable_slots else house.inventory_slots end,
    coalesce((select ordering.display_order from public.player_home_display_orders ordering
      where ordering.owner_user_id = house.owner_user_id and ordering.home_source = 'static' and ordering.home_id = house.id),
      greatest(0, house.created_order)),
    exists (select 1 from public.player_main_homes main
      where main.owner_user_id = house.owner_user_id and main.home_source = 'static' and main.home_id = house.id)
      and house.house_kind = 'house',
    house.is_locked,
    house.created_at,
    house.updated_at
  from public.player_houses house
  on conflict (id) do nothing;

  select count(*) into v_mismatch_count
  from public.player_houses legacy
  left join public.storage_properties storage on storage.id = legacy.id
  where storage.id is null
    or storage.owner_user_id is distinct from legacy.owner_user_id
    or storage.property_kind is distinct from case when legacy.house_kind = 'stable' then 'stable' else 'house' end
    or storage.property_name is distinct from case when legacy.house_kind = 'stable'
      then coalesce(nullif(trim(legacy.stable_name), ''), 'Stable')
      else coalesce(nullif(trim(legacy.house_name), ''), 'House') end
    or storage.capacity is distinct from case when legacy.house_kind = 'stable' then legacy.stable_slots else legacy.inventory_slots end
    or storage.is_locked is distinct from legacy.is_locked
    or storage.created_at is distinct from legacy.created_at;
  if v_mismatch_count > 0 then
    raise exception 'Storage migration aborted: % house or stable records did not preserve their identity and metadata.', v_mismatch_count;
  end if;

  update public.inventory_items item
  set storage_is_main = true
  from public.player_main_homes main
  where main.home_source = 'mobile' and main.home_id = item.id and not item.storage_is_main
    and item.is_storage and public.inventory_item_is_mobile_home_storage(item.item_name, item.item_type);

  update public.inventory_items item
  set storage_display_order = ordering.display_order
  from public.player_home_display_orders ordering
  where ordering.home_source = 'mobile' and ordering.home_id = item.id
    and item.storage_display_order is distinct from ordering.display_order
    and item.is_storage and (public.inventory_item_is_mobile_home_storage(item.item_name, item.item_type)
      or public.inventory_item_is_caged_wagon_storage(item.item_name, item.item_type));

  insert into public.inventory_items (
    id, character_id, property_id, parent_item_id, item_name, display_name,
    item_description, item_type, rarity, quantity, slot_index, loadout_slot,
    is_accessory, is_storage, storage_active, storage_capacity, modifiers,
    enchantment, rune_name, material, enhancement_count, is_two_handed,
    potion_strength, potion_property, potion_quality, spell_book_form,
    created_at, updated_at
  )
  select
    legacy.id, null, legacy.house_id, legacy.parent_item_id, legacy.item_name, legacy.display_name,
    legacy.item_description, legacy.item_type, legacy.rarity, legacy.quantity,
    case
      when home.house_kind = 'stable' and legacy.parent_item_id is null and legacy.slot_index >= 1000
        then legacy.slot_index - 1000
      else greatest(0, legacy.slot_index)
    end,
    null, legacy.is_accessory, legacy.is_storage, legacy.is_storage,
    legacy.storage_capacity, legacy.modifiers, legacy.enchantment, legacy.rune_name,
    legacy.material, legacy.enhancement_count, legacy.is_two_handed,
    legacy.potion_strength, legacy.potion_property, legacy.potion_quality,
    1, legacy.created_at, legacy.updated_at
  from public.house_inventory_items legacy
  join public.player_houses home on home.id = legacy.house_id;

  select count(*) into v_mismatch_count
  from public.house_inventory_items legacy
  left join public.inventory_items item on item.id = legacy.id
  where item.id is null
    or item.property_id is distinct from legacy.house_id
    or item.parent_item_id is distinct from legacy.parent_item_id
    or item.item_name is distinct from legacy.item_name
    or item.display_name is distinct from legacy.display_name
    or item.item_description is distinct from legacy.item_description
    or item.item_type is distinct from legacy.item_type
    or item.rarity is distinct from legacy.rarity
    or item.quantity is distinct from legacy.quantity
    or item.is_accessory is distinct from legacy.is_accessory
    or item.is_storage is distinct from legacy.is_storage
    or item.storage_capacity is distinct from legacy.storage_capacity
    or item.modifiers is distinct from legacy.modifiers
    or item.enchantment is distinct from legacy.enchantment
    or item.rune_name is distinct from legacy.rune_name
    or item.material is distinct from legacy.material
    or item.enhancement_count is distinct from legacy.enhancement_count
    or item.is_two_handed is distinct from legacy.is_two_handed
    or item.potion_strength is distinct from legacy.potion_strength
    or item.potion_property is distinct from legacy.potion_property
    or item.potion_quality is distinct from legacy.potion_quality;
  if v_mismatch_count > 0 then
    raise exception 'Storage migration aborted: % house item metadata fingerprints did not match.', v_mismatch_count;
  end if;

  -- Legacy Property rows become real item instances in a compatible fixed property.
  for v_property in
    select property.*,
      caretaker.location_city_key,
      caretaker.location_name,
      legacy_house.city_name as house_city_name
    from public.campaign_properties property
    left join public.characters caretaker on caretaker.id = property.caretaker_character_id
    left join public.player_houses legacy_house on legacy_house.id = property.house_id
    order by property.created_at, property.id
  loop
    v_kind := case when v_property.is_pet or v_property.property_type in ('animal', 'pet', 'mount') then 'stable' else 'house' end;
    v_city_key := coalesce(
      case when v_property.property_location = 'at_house' then (
        select city.city_key from public.cities city
        where lower(trim(city.name)) = lower(trim(v_property.house_city_name))
          or city.city_key = public.safe_slug(v_property.house_city_name)
        order by (lower(trim(city.name)) = lower(trim(v_property.house_city_name))) desc
        limit 1
      ) else v_property.location_city_key end,
      (select city.city_key from public.cities city
        where lower(trim(city.name)) = lower(trim(v_property.location_name))
          or city.city_key = public.safe_slug(v_property.location_name)
        order by (lower(trim(city.name)) = lower(trim(v_property.location_name))) desc
        limit 1),
      nullif(public.safe_slug(case when v_property.property_location = 'at_house' then v_property.house_city_name else v_property.location_name end), ''),
      'wild'
    );
    v_target_property.id := null;
    select storage.* into v_target_property
    from public.storage_properties storage
    where storage.owner_user_id = v_property.owner_user_id
      and storage.property_kind = v_kind
      and storage.city_key = v_city_key
    order by storage.is_main desc, storage.display_order, storage.created_at, storage.id
    limit 1;

    if v_target_property.id is null then
      insert into public.storage_properties (
        owner_user_id, property_kind, city_key, property_name, capacity, display_order, is_main
      ) values (
        v_property.owner_user_id,
        v_kind,
        v_city_key,
        case when v_kind = 'stable' then 'Recovered Stable' else 'Recovered House' end,
        1,
        coalesce((select max(storage.display_order) + 10 from public.storage_properties storage where storage.owner_user_id = v_property.owner_user_id), 0),
        v_kind = 'house' and not exists (select 1 from public.storage_properties storage where storage.owner_user_id = v_property.owner_user_id and storage.property_kind = 'house' and storage.is_main)
      ) returning * into v_target_property;
    end if;

    select candidate.slot into v_slot
    from generate_series(0, greatest(0, v_target_property.capacity - 1)) candidate(slot)
    where not exists (
      select 1 from public.inventory_items occupied
      where occupied.property_id = v_target_property.id and occupied.parent_item_id is null
        and occupied.loadout_slot is null and occupied.slot_index = candidate.slot
    )
    order by candidate.slot limit 1;
    if v_slot is null then
      v_slot := v_target_property.capacity;
      update public.storage_properties set capacity = capacity + 1 where id = v_target_property.id returning * into v_target_property;
    end if;

    insert into public.inventory_items (
      id, character_id, property_id, parent_item_id, item_name, display_name,
      item_description, item_type, rarity, quantity, slot_index, loadout_slot,
      is_accessory, is_storage, storage_active, storage_capacity, modifiers,
      created_at, updated_at
    ) values (
      v_property.id, null, v_target_property.id, null, v_property.property_name, null,
      '', case when v_kind = 'stable' then 'pet' else case when v_property.property_type = 'wagon' then 'storage' else 'misc' end end,
      'Common', 1, v_slot, null, false,
      v_property.property_type = 'wagon' and v_property.storage_capacity > 0,
      v_property.property_type = 'wagon' and v_property.storage_capacity > 0,
      greatest(0, v_property.storage_capacity), '{}'::jsonb,
      v_property.created_at, v_property.updated_at
    );
  end loop;

  if (select count(*) from public.inventory_items item join public.house_inventory_items legacy on legacy.id = item.id) <> v_legacy_house_items then
    raise exception 'Storage migration aborted: expected % house items to survive.', v_legacy_house_items;
  end if;
  if (select count(*) from public.inventory_items item join public.campaign_properties legacy on legacy.id = item.id) <> v_legacy_properties then
    raise exception 'Storage migration aborted: expected % legacy properties to survive.', v_legacy_properties;
  end if;
  select count(*) into v_mismatch_count
  from public.campaign_properties legacy
  left join public.inventory_items item on item.id = legacy.id
  where item.id is null
    or item.item_name is distinct from legacy.property_name
    or item.item_type is distinct from case
      when legacy.is_pet or legacy.property_type in ('animal', 'pet', 'mount') then 'pet'
      when legacy.property_type = 'wagon' then 'storage'
      else 'misc' end
    or item.quantity is distinct from 1::numeric
    or item.is_storage is distinct from (legacy.property_type = 'wagon' and legacy.storage_capacity > 0)
    or item.storage_capacity is distinct from greatest(0, legacy.storage_capacity)
    or item.created_at is distinct from legacy.created_at;
  if v_mismatch_count > 0 then
    raise exception 'Storage migration aborted: % legacy property item fingerprints did not match.', v_mismatch_count;
  end if;
end;
$$;

do $$
declare
  v_item public.inventory_items%rowtype;
  v_slot integer;
  v_capacity integer;
begin
  for v_item in
    select * from public.inventory_items item
    where item.slot_index < 0
      and not (
        item.character_id is not null
        and item.parent_item_id is null
        and item.loadout_slot is null
        and item.is_storage
        and item.storage_active
      )
    order by item.created_at, item.id
  loop
    if v_item.loadout_slot is not null then
      update public.inventory_items set slot_index = 0 where id = v_item.id;
    elsif v_item.parent_item_id is not null then
      select parent.storage_capacity into v_capacity from public.inventory_items parent where parent.id = v_item.parent_item_id;
      select candidate.slot into v_slot
      from generate_series(0, greatest(0, v_capacity - 1)) candidate(slot)
      where not exists (
        select 1 from public.inventory_items occupied
        where occupied.parent_item_id = v_item.parent_item_id
          and occupied.loadout_slot is null
          and occupied.slot_index = candidate.slot
          and occupied.id <> v_item.id
      ) order by candidate.slot limit 1;
      if v_slot is null then
        v_slot := v_capacity;
        update public.inventory_items set storage_capacity = storage_capacity + 1 where id = v_item.parent_item_id;
      end if;
      update public.inventory_items set slot_index = v_slot where id = v_item.id;
    elsif v_item.property_id is not null then
      select storage.capacity into v_capacity from public.storage_properties storage where storage.id = v_item.property_id;
      select candidate.slot into v_slot
      from generate_series(0, greatest(0, v_capacity - 1)) candidate(slot)
      where not exists (
        select 1 from public.inventory_items occupied
        where occupied.property_id = v_item.property_id
          and occupied.parent_item_id is null
          and occupied.loadout_slot is null
          and occupied.slot_index = candidate.slot
          and occupied.id <> v_item.id
      ) order by candidate.slot limit 1;
      if v_slot is null then
        v_slot := v_capacity;
        update public.storage_properties set capacity = capacity + 1 where id = v_item.property_id;
      end if;
      update public.inventory_items set slot_index = v_slot where id = v_item.id;
    else
      select character.inventory_slots into v_capacity from public.characters character where character.id = v_item.character_id;
      select candidate.slot into v_slot
      from generate_series(0, greatest(0, v_capacity - 1)) candidate(slot)
      where not exists (
        select 1 from public.inventory_items occupied
        where occupied.character_id = v_item.character_id
          and occupied.parent_item_id is null
          and occupied.loadout_slot is null
          and occupied.slot_index = candidate.slot
          and occupied.id <> v_item.id
          and not (occupied.is_storage and occupied.storage_active)
      ) order by candidate.slot limit 1;
      if v_slot is null then
        v_slot := v_capacity;
        update public.characters set inventory_slots = inventory_slots + 1 where id = v_item.character_id;
      end if;
      update public.inventory_items set slot_index = v_slot where id = v_item.id;
    end if;
  end loop;
end;
$$;

-- ============================================================
-- CANONICAL STORAGE INSTALL START
-- The migration is complete; invariants and the canonical runtime follow.
-- ============================================================

create or replace function public.portable_property_kind(p_item_name text, p_item_type text)
returns text
language sql
immutable
as $$
  select case
    when public.inventory_item_is_caged_wagon_storage(p_item_name, p_item_type) then 'stable'
    when public.inventory_item_is_mobile_home_storage(p_item_name, p_item_type) then 'house'
    else null
  end
$$;

create or replace function public.inventory_container_property_kind(p_parent_item_id uuid)
returns text
language sql
stable
set search_path = public
as $$
  with recursive ancestry as (
    select item.id, item.parent_item_id, item.item_name, item.item_type
    from public.inventory_items item where item.id = p_parent_item_id
    union all
    select parent.id, parent.parent_item_id, parent.item_name, parent.item_type
    from public.inventory_items parent
    join ancestry child on child.parent_item_id = parent.id
  )
  select public.portable_property_kind(item_name, item_type)
  from ancestry
  where public.portable_property_kind(item_name, item_type) is not null
  order by case when parent_item_id is null then 0 else 1 end, id
  limit 1
$$;

-- Repair historical placements before enabling strict invariants.
do $$
declare
  v_item public.inventory_items%rowtype;
  v_source public.storage_properties%rowtype;
  v_destination public.storage_properties%rowtype;
  v_character public.characters%rowtype;
  v_slot integer;
  v_city_key text;
  v_owner_user_id uuid;
  v_needed_kind text;
begin
  -- Fixed properties: move every incompatible item tree to a compatible local property.
  for v_item in
    select item.*
    from public.inventory_items item
    join public.storage_properties storage on storage.id = item.property_id
    where item.parent_item_id is null
      and item.loadout_slot is null
      and (
        (storage.property_kind = 'house' and public.normalize_item_type(item.item_type) = 'pet')
        or (storage.property_kind = 'stable' and public.normalize_item_type(item.item_type) <> 'pet')
      )
    order by item.created_at, item.id
  loop
    select * into v_source from public.storage_properties where id = v_item.property_id;
    v_needed_kind := case when public.normalize_item_type(v_item.item_type) = 'pet' then 'stable' else 'house' end;
    v_destination.id := null;
    select storage.* into v_destination
    from public.storage_properties storage
    where storage.owner_user_id = v_source.owner_user_id
      and storage.city_key = v_source.city_key
      and storage.property_kind = v_needed_kind
    order by storage.is_main desc, storage.display_order, storage.created_at, storage.id
    limit 1;
    if v_destination.id is null then
      insert into public.storage_properties (
        owner_user_id, property_kind, city_key, property_name, capacity, display_order, is_main
      ) values (
        v_source.owner_user_id, v_needed_kind, v_source.city_key,
        case when v_needed_kind = 'stable' then 'Recovered Stable' else 'Recovered House' end,
        1,
        coalesce((select max(storage.display_order) + 10 from public.storage_properties storage where storage.owner_user_id = v_source.owner_user_id), 0),
        v_needed_kind = 'house' and not exists (select 1 from public.storage_properties storage where storage.owner_user_id = v_source.owner_user_id and storage.property_kind = 'house' and storage.is_main)
      ) returning * into v_destination;
    end if;
    select candidate.slot into v_slot
    from generate_series(0, greatest(0, v_destination.capacity - 1)) candidate(slot)
    where not exists (
      select 1 from public.inventory_items occupied
      where occupied.property_id = v_destination.id and occupied.parent_item_id is null
        and occupied.loadout_slot is null and occupied.slot_index = candidate.slot
    ) order by candidate.slot limit 1;
    if v_slot is null then
      v_slot := v_destination.capacity;
      update public.storage_properties set capacity = capacity + 1 where id = v_destination.id returning * into v_destination;
    end if;
    with recursive tree as (
      select item.id from public.inventory_items item where item.id = v_item.id
      union all
      select child.id from public.inventory_items child join tree parent on child.parent_item_id = parent.id
    )
    update public.inventory_items set character_id = null, property_id = v_destination.id
    where id in (select id from tree);
    update public.inventory_items set parent_item_id = null, slot_index = v_slot, loadout_slot = null where id = v_item.id;
  end loop;

  -- Direct inventory animals are recovered into a stable in their character's city.
  for v_item in
    select item.*
    from public.inventory_items item
    where item.character_id is not null
      and item.property_id is null
      and item.parent_item_id is null
      and item.loadout_slot is null
      and public.normalize_item_type(item.item_type) = 'pet'
    order by item.created_at, item.id
  loop
    select * into v_character from public.characters where id = v_item.character_id;
    if v_character.owner_user_id is null then
      raise exception 'Storage migration cannot preserve unowned animal %.', v_item.id;
    end if;
    v_owner_user_id := v_character.owner_user_id;
    v_city_key := coalesce(v_character.location_city_key,
      (select city.city_key from public.cities city where lower(trim(city.name)) = lower(trim(v_character.location_name)) limit 1),
      nullif(public.safe_slug(v_character.location_name), ''), 'wild');
    v_destination.id := null;
    select storage.* into v_destination
    from public.storage_properties storage
    where storage.owner_user_id = v_owner_user_id
      and storage.city_key = v_city_key
      and storage.property_kind = 'stable'
    order by storage.display_order, storage.created_at, storage.id limit 1;
    if v_destination.id is null then
      insert into public.storage_properties (
        owner_user_id, property_kind, city_key, property_name, capacity, display_order
      ) values (
        v_owner_user_id, 'stable', v_city_key, 'Recovered Stable', 1,
        coalesce((select max(storage.display_order) + 10 from public.storage_properties storage where storage.owner_user_id = v_owner_user_id), 0)
      ) returning * into v_destination;
    end if;
    select candidate.slot into v_slot
    from generate_series(0, greatest(0, v_destination.capacity - 1)) candidate(slot)
    where not exists (
      select 1 from public.inventory_items occupied
      where occupied.property_id = v_destination.id and occupied.parent_item_id is null
        and occupied.loadout_slot is null and occupied.slot_index = candidate.slot
    ) order by candidate.slot limit 1;
    if v_slot is null then
      v_slot := v_destination.capacity;
      update public.storage_properties set capacity = capacity + 1 where id = v_destination.id;
    end if;
    with recursive tree as (
      select item.id from public.inventory_items item where item.id = v_item.id
      union all select child.id from public.inventory_items child join tree parent on child.parent_item_id = parent.id
    )
    update public.inventory_items set character_id = null, property_id = v_destination.id
    where id in (select id from tree);
    update public.inventory_items set parent_item_id = null, slot_index = v_slot where id = v_item.id;
  end loop;

  -- Preserve over-capacity historical roots by expanding only as far as needed.
  update public.storage_properties storage
  set capacity = greatest(storage.capacity, occupied.required_capacity)
  from (
    select item.property_id, max(item.slot_index) + 1 as required_capacity
    from public.inventory_items item
    where item.property_id is not null and item.parent_item_id is null and item.loadout_slot is null
    group by item.property_id
  ) occupied
  where storage.id = occupied.property_id and storage.capacity < occupied.required_capacity;
end;
$$;

-- Preserve the existing container and its tree. Recovery changes only its
-- assignment, never its name, capacity, owner, or contents.
create or replace function public.ensure_character_additional_storage_activation(p_character_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_slot integer;
  v_item record;
  v_capacity integer;
  v_activate boolean;
begin
  select inventory_slots into v_capacity from public.characters where id = p_character_id for update;
  if not found then return; end if;

  for v_item in
    select distinct on (public.additional_storage_kind(item.item_name, item.item_type)) item.id, item.storage_active
    from public.inventory_items item
    where item.character_id = p_character_id and item.parent_item_id is null and item.loadout_slot is null
      and item.is_storage and not item.storage_recovery
      and public.additional_storage_kind(item.item_name, item.item_type) is not null
    order by public.additional_storage_kind(item.item_name, item.item_type), item.storage_active desc,
      exists (select 1 from public.inventory_items child where child.parent_item_id = item.id) desc,
      item.created_at, item.id
  loop
    if not v_item.storage_active then
      update public.inventory_items set storage_active = true, slot_index = 0 where id = v_item.id;
    end if;
  end loop;

  for v_item in
    select item.id, public.additional_storage_kind(item.item_name, item.item_type) as kind
    from public.inventory_items item
    where item.character_id = p_character_id and item.storage_recovery
      and not exists (select 1 from public.inventory_items child where child.parent_item_id = item.id)
    order by item.created_at, item.id
  loop
    v_activate := not exists (
      select 1 from public.inventory_items active
      where active.character_id = p_character_id and active.parent_item_id is null
        and active.loadout_slot is null and active.is_storage and active.storage_active and not active.storage_recovery
        and public.additional_storage_kind(active.item_name, active.item_type) = v_item.kind
    );
    v_slot := case when v_activate then 0 else public.find_first_free_inventory_slot(p_character_id, null, v_capacity) end;
    continue when v_slot is null;
    update public.inventory_items
    set storage_recovery = false, storage_active = v_activate, slot_index = v_slot
    where id = v_item.id;
  end loop;
end;
$$;

do $$
declare
  v_character_id uuid;
begin
  create temporary table storage_repair_before on commit drop as
  select item.id, md5((
    case when item.parent_item_id is null and item.loadout_slot is null
        and item.character_id is not null and item.is_storage
        and public.additional_storage_kind(item.item_name, item.item_type) is not null
      then to_jsonb(item) - array['storage_active','storage_recovery','slot_index','updated_at']
      else to_jsonb(item)
    end
  )::text) as fingerprint
  from public.inventory_items item;

  -- A single existing active assignment takes precedence. Otherwise keep
  -- an occupied unit first, then prefer an old assignment and stable ID.
  with candidates as (
    select item.id, item.created_at, item.storage_active,
      count(*) filter (where item.storage_active) over (partition by item.character_id, kind.value) as active_count,
      exists (select 1 from public.inventory_items child where child.parent_item_id = item.id) as occupied,
      item.character_id, kind.value as storage_kind
    from public.inventory_items item
    cross join lateral (select public.additional_storage_kind(item.item_name, item.item_type) as value) kind
    where item.character_id is not null and item.parent_item_id is null and item.loadout_slot is null
      and item.is_storage and not item.storage_recovery and kind.value is not null
  ), ranked as (
    select *, row_number() over (partition by character_id, storage_kind
      order by (active_count = 1 and storage_active) desc, occupied desc, storage_active desc, created_at, id) as rank
    from candidates
  )
  update public.inventory_items item
  set storage_active = true, storage_recovery = ranked.rank > 1, slot_index = 0
  from ranked
  where item.id = ranked.id
    and (ranked.rank = 1 or ranked.occupied or ranked.storage_active)
    and (item.storage_active, item.storage_recovery, item.slot_index) is distinct from (true, ranked.rank > 1, 0);

  for v_character_id in
    select distinct character_id from public.inventory_items where storage_recovery
  loop
    perform public.ensure_character_additional_storage_activation(v_character_id);
  end loop;

  if exists (
    select 1 from storage_repair_before original
    full join public.inventory_items item on item.id = original.id
    where original.fingerprint is distinct from md5((
      case when item.parent_item_id is null and item.loadout_slot is null
          and item.character_id is not null and item.is_storage
          and public.additional_storage_kind(item.item_name, item.item_type) is not null
        then to_jsonb(item) - array['storage_active','storage_recovery','slot_index','updated_at']
        else to_jsonb(item)
      end
    )::text)
  ) then raise exception 'Storage reconciliation changed an item ID, owner, metadata, or contents.'; end if;
end;
$$;

alter table public.inventory_items drop constraint if exists inventory_items_visible_or_storage_slot_check;
alter table public.inventory_items drop constraint if exists inventory_items_canonical_location_check;
alter table public.inventory_items add constraint inventory_items_canonical_location_check check (
  ((character_id is not null)::integer + (property_id is not null)::integer) = 1
  and slot_index >= 0
  and (property_id is null or loadout_slot is null)
  and (not storage_recovery or (
    character_id is not null and parent_item_id is null and loadout_slot is null and is_storage and storage_active
  ))
);

create unique index inventory_character_root_slot_unique
  on public.inventory_items(character_id, slot_index)
  where character_id is not null and parent_item_id is null and loadout_slot is null
    and not (is_storage and storage_active);
create unique index inventory_character_active_storage_kind_unique
  on public.inventory_items(character_id, public.additional_storage_kind(item_name, item_type))
  where character_id is not null and parent_item_id is null and loadout_slot is null
    and is_storage and storage_active and not storage_recovery
    and public.additional_storage_kind(item_name, item_type) is not null;
create unique index inventory_property_root_slot_unique
  on public.inventory_items(property_id, slot_index)
  where property_id is not null and parent_item_id is null and loadout_slot is null;
create unique index inventory_child_slot_unique
  on public.inventory_items(parent_item_id, slot_index)
  where parent_item_id is not null and loadout_slot is null;
create unique index inventory_character_loadout_slot_unique
  on public.inventory_items(character_id, loadout_slot)
  where character_id is not null and loadout_slot is not null;
create index inventory_items_property_idx on public.inventory_items(property_id);

create or replace function public.assert_inventory_item_placement(
  p_item_id uuid,
  p_item_name text,
  p_item_type text,
  p_character_id uuid,
  p_property_id uuid,
  p_parent_item_id uuid,
  p_slot_index integer,
  p_loadout_slot text
)
returns void
language plpgsql
set search_path = public
as $$
declare
  v_property public.storage_properties%rowtype;
  v_character public.characters%rowtype;
  v_parent public.inventory_items%rowtype;
  v_effective_kind text;
  v_is_pet boolean := public.normalize_item_type(p_item_type) = 'pet';
  v_portable_kind text := public.portable_property_kind(p_item_name, p_item_type);
begin
  if ((p_character_id is not null)::integer + (p_property_id is not null)::integer) <> 1 then
    raise exception 'An item must belong to exactly one character or property.';
  end if;
  if p_slot_index < 0 then raise exception 'Storage slots use zero-based non-negative indices.'; end if;
  if p_property_id is not null and p_loadout_slot is not null then raise exception 'Property items cannot occupy loadout slots.'; end if;

  if p_parent_item_id is not null then
    if p_parent_item_id = p_item_id then raise exception 'An item cannot contain itself.'; end if;
    select * into v_parent from public.inventory_items where id = p_parent_item_id;
    if v_parent.id is null or not v_parent.is_storage then raise exception 'Destination container was not found.'; end if;
    if v_parent.character_id is distinct from p_character_id or v_parent.property_id is distinct from p_property_id then
      raise exception 'Container trees must remain in one location.';
    end if;
    if p_slot_index >= v_parent.storage_capacity then raise exception 'That container slot does not exist.'; end if;
    if v_portable_kind is not null then raise exception 'Portable properties cannot be nested inside another container.'; end if;
    if exists (
      with recursive descendants as (
        select item.id from public.inventory_items item where item.parent_item_id = p_item_id
        union all select child.id from public.inventory_items child join descendants parent on child.parent_item_id = parent.id
      ) select 1 from descendants where id = p_parent_item_id
    ) then raise exception 'An item cannot be moved inside its own contents.'; end if;
    v_effective_kind := public.inventory_container_property_kind(p_parent_item_id);
  elsif p_property_id is not null then
    select * into v_property from public.storage_properties where id = p_property_id;
    if v_property.id is null then raise exception 'Storage property not found.'; end if;
    if p_slot_index >= v_property.capacity then raise exception 'That property slot does not exist.'; end if;
    v_effective_kind := v_property.property_kind;
  elsif p_loadout_slot is null then
    select * into v_character from public.characters where id = p_character_id;
    if v_character.id is null then raise exception 'Character not found.'; end if;
    if p_slot_index >= v_character.inventory_slots and not (
      p_slot_index = 0 and exists (
        select 1 from public.inventory_items item where item.id = p_item_id
          and item.character_id = p_character_id and item.is_storage and item.storage_active
      )
    ) then raise exception 'That inventory slot does not exist.'; end if;
  end if;

  if p_loadout_slot = 'active-pet' and not v_is_pet then raise exception 'Only animals can occupy active pet slots.'; end if;
  if p_loadout_slot is not null and p_loadout_slot <> 'active-pet' and v_is_pet then raise exception 'Animals can only occupy active pet slots.'; end if;
  if v_effective_kind = 'stable' and not v_is_pet then raise exception 'Stables and Caged Wagons only accept animals.'; end if;
  if v_effective_kind = 'house' and v_is_pet then raise exception 'Animals require a stable or Caged Wagon.'; end if;
  if v_effective_kind is null and p_loadout_slot is null and v_is_pet then raise exception 'Animals require a stable, Caged Wagon, or active pet slot.'; end if;
end;
$$;

create or replace function public.validate_inventory_item_placement()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if current_setting('app.canonical_storage_move', true) = 'on' then return new; end if;
  if new.storage_active and (
    new.character_id is null
    or new.property_id is not null
    or new.parent_item_id is not null
    or new.loadout_slot is not null
    or not new.is_storage
    or public.additional_storage_kind(new.item_name, new.item_type) is null
  ) then
    raise exception 'Only a carried root additional-storage item can be active.';
  end if;
  if new.storage_active and new.slot_index = 0 then return new; end if;
  perform public.assert_inventory_item_placement(
    new.id, new.item_name, new.item_type, new.character_id, new.property_id,
    new.parent_item_id, new.slot_index, new.loadout_slot
  );
  return new;
end;
$$;

drop trigger if exists validate_inventory_item_placement_trigger on public.inventory_items;
create trigger validate_inventory_item_placement_trigger
before insert or update of character_id, property_id, parent_item_id, slot_index, loadout_slot, item_name, item_type, is_storage, storage_active
on public.inventory_items for each row execute function public.validate_inventory_item_placement();

create or replace function public.inventory_recovery_root(p_item_id uuid)
returns uuid language sql stable set search_path = public as $$
  with recursive ancestry as (
    select id, parent_item_id, storage_recovery from public.inventory_items where id = p_item_id
    union
    select parent.id, parent.parent_item_id, parent.storage_recovery
    from public.inventory_items parent join ancestry child on parent.id = child.parent_item_id
  )
  select id from ancestry where storage_recovery limit 1
$$;

create or replace function public.protect_recovery_storage()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op <> 'INSERT' then
    if old.storage_recovery then
      if tg_op = 'DELETE' then raise exception 'Temporary Storage cannot be removed.'; end if;
      if (to_jsonb(new) - 'updated_at') is not distinct from (to_jsonb(old) - 'updated_at') then return new; end if;
      if new.storage_recovery
        or (to_jsonb(new) - array['storage_active','storage_recovery','slot_index','updated_at'])
          is distinct from (to_jsonb(old) - array['storage_active','storage_recovery','slot_index','updated_at'])
        or exists (select 1 from public.inventory_items where parent_item_id = old.id)
      then raise exception 'Withdraw the items from Temporary Storage first.'; end if;
      return new;
    end if;

    if old.parent_item_id is not null and public.inventory_recovery_root(old.parent_item_id) is not null then
      if tg_op = 'DELETE' then
        if current_setting('app.recovery_withdraw_merge', true) is distinct from old.id::text then
          raise exception 'Withdraw this item from Temporary Storage before using or discarding it.';
        end if;
      elsif (to_jsonb(new) - array['character_id','property_id','parent_item_id','slot_index','loadout_slot','updated_at'])
        is distinct from (to_jsonb(old) - array['character_id','property_id','parent_item_id','slot_index','loadout_slot','updated_at'])
      then raise exception 'Withdraw this item from Temporary Storage before changing or using it.'; end if;
    end if;
    if tg_op = 'DELETE' then return old; end if;
  end if;

  if new.storage_recovery then raise exception 'Temporary Storage can only be assigned during recovery.'; end if;
  if new.parent_item_id is not null
    and (tg_op = 'INSERT' or new.parent_item_id is distinct from old.parent_item_id) then
    if public.inventory_recovery_root(new.parent_item_id) is not null then
      raise exception 'Temporary Storage is withdrawal only.';
    end if;
    if exists (
      select 1 from public.inventory_items parent
      where parent.id = new.parent_item_id and parent.character_id is not null
        and parent.parent_item_id is null and not parent.storage_active
        and public.additional_storage_kind(parent.item_name, parent.item_type) is not null
    ) then raise exception 'Activate this storage before adding items.'; end if;
    if new.is_storage and public.additional_storage_kind(new.item_name, new.item_type) is not null
      and exists (select 1 from public.inventory_items where parent_item_id = new.id)
    then raise exception 'Empty this storage before placing it inside another container.'; end if;
  end if;
  return new;
end;
$$;

create trigger protect_recovery_storage_trigger
before insert or update or delete on public.inventory_items
for each row execute function public.protect_recovery_storage();

create or replace function public.reconcile_additional_storage_after_move()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_table_name = 'characters' then
    if exists (select 1 from public.inventory_items where character_id = new.id and storage_recovery) then
      perform public.ensure_character_additional_storage_activation(new.id);
    end if;
    return null;
  end if;
  if tg_op <> 'INSERT' and old.character_id is not null and (
    (old.parent_item_id is null and old.loadout_slot is null and not old.storage_recovery and (
      old.is_storage or exists (
        select 1 from public.inventory_items pending where pending.character_id = old.character_id and pending.storage_recovery
      )
    ))
    or (old.parent_item_id is not null and exists (
      select 1 from public.inventory_items parent where parent.id = old.parent_item_id and parent.storage_recovery
    ))
  ) then
    if tg_op = 'DELETE' or
      (new.character_id, new.parent_item_id, new.loadout_slot)
      is distinct from (old.character_id, old.parent_item_id, old.loadout_slot)
      or public.additional_storage_kind(new.item_name, new.item_type)
        is distinct from public.additional_storage_kind(old.item_name, old.item_type)
    then perform public.ensure_character_additional_storage_activation(old.character_id); end if;
  end if;
  if tg_op <> 'DELETE' and new.character_id is not null
    and new.parent_item_id is null and new.loadout_slot is null and new.is_storage
    and not new.storage_active
    and public.additional_storage_kind(new.item_name, new.item_type) is not null
    and (tg_op = 'INSERT' or (not old.storage_recovery and not old.storage_active)
      or (new.character_id, new.parent_item_id, new.loadout_slot)
        is distinct from (old.character_id, old.parent_item_id, old.loadout_slot))
  then
    perform public.ensure_character_additional_storage_activation(new.character_id);
    if exists (
      select 1 from public.inventory_items item where item.id = new.id and not item.storage_active
        and item.character_id = new.character_id and item.parent_item_id is null and item.loadout_slot is null
        and exists (select 1 from public.inventory_items child where child.parent_item_id = item.id)
    ) then raise exception 'Empty this storage before moving it to a character with the same storage type.'; end if;
  end if;
  return null;
end;
$$;

revoke execute on function public.inventory_recovery_root(uuid), public.protect_recovery_storage(),
  public.reconcile_additional_storage_after_move() from public, anon, authenticated;

create or replace function public.storage_property_accessible(
  p_profile public.profiles,
  p_property public.storage_properties,
  p_actor_character_id uuid
)
returns boolean
language plpgsql
stable
set search_path = public
as $$
declare
  v_actor public.characters%rowtype;
  v_actor_city_key text;
begin
  if p_property.property_kind = 'dm_inventory' then
    return coalesce(p_profile.role = 'dm' and p_profile.id = p_property.owner_user_id,false);
  end if;
  if p_profile.role = 'dm'::public.user_role then return true; end if;
  if p_profile.id is distinct from p_property.owner_user_id or p_property.is_locked then return false; end if;
  if p_actor_character_id is null then return false; end if;
  select * into v_actor from public.characters where id = p_actor_character_id;
  if v_actor.id is null or v_actor.owner_user_id is distinct from p_property.owner_user_id then return false; end if;
  v_actor_city_key := coalesce(v_actor.location_city_key,
    (select city.city_key from public.cities city where lower(trim(city.name)) = lower(trim(v_actor.location_name)) limit 1),
    nullif(public.safe_slug(v_actor.location_name), ''), 'wild');
  return v_actor_city_key is not distinct from p_property.city_key;
end;
$$;

create or replace function public.assert_storage_property_access(
  p_profile public.profiles,
  p_property_id uuid,
  p_actor_character_id uuid
)
returns public.storage_properties
language plpgsql
stable
set search_path = public
as $$
declare
  v_property public.storage_properties%rowtype;
begin
  select * into v_property from public.storage_properties where id = p_property_id;
  if v_property.id is null then raise exception 'Storage property not found.'; end if;
  if not public.storage_property_accessible(p_profile, v_property, p_actor_character_id) then
    if v_property.is_locked then raise exception 'That property is locked by the Dungeon Master.'; end if;
    raise exception 'A controlled character must be in the property''s city to use it.';
  end if;
  return v_property;
end;
$$;

create or replace function public.inventory_item_owner_user_id(p_item public.inventory_items)
returns uuid
language sql
stable
set search_path = public
as $$
  select case
    when p_item.character_id is not null then (select character.owner_user_id from public.characters character where character.id = p_item.character_id)
    else (select storage.owner_user_id from public.storage_properties storage where storage.id = p_item.property_id)
  end
$$;

create or replace function public.assert_inventory_item_control(
  p_profile public.profiles,
  p_item public.inventory_items,
  p_actor_character_id uuid
)
returns void
language plpgsql
stable
set search_path = public
as $$
declare
  v_owner_user_id uuid;
  v_property public.storage_properties%rowtype;
  v_actor public.characters%rowtype;
  v_carrier public.characters%rowtype;
begin
  v_owner_user_id := public.inventory_item_owner_user_id(p_item);
  if exists (select 1 from public.storage_properties s where s.id=p_item.property_id and s.property_kind='dm_inventory') then
    if p_profile.role = 'dm' and p_profile.id = v_owner_user_id then return; end if;
    raise exception 'Only the owning Dungeon Master can access this inventory.' using errcode='42501';
  end if;
  if p_profile.role = 'dm'::public.user_role then return; end if;
  if v_owner_user_id is null or v_owner_user_id is distinct from p_profile.id then
    raise exception 'You do not control that item.';
  end if;
  if p_item.property_id is not null then
    perform public.assert_storage_property_access(p_profile, p_item.property_id, p_actor_character_id);
    return;
  end if;
  if p_actor_character_id is null then raise exception 'Choose the acting character for this move.'; end if;
  select * into v_actor from public.characters where id = p_actor_character_id;
  select * into v_carrier from public.characters where id = p_item.character_id;
  if v_actor.owner_user_id is distinct from p_profile.id then raise exception 'You do not control the acting character.'; end if;
  if v_carrier.owner_user_id is distinct from p_profile.id then raise exception 'You do not control the item carrier.'; end if;
  if coalesce(v_actor.location_city_key, nullif(public.safe_slug(v_actor.location_name), ''), 'wild')
    is distinct from coalesce(v_carrier.location_city_key, nullif(public.safe_slug(v_carrier.location_name), ''), 'wild')
  then raise exception 'The acting character is not with that mobile property.'; end if;
end;
$$;

create or replace function public.move_inventory_item_instance(
  p_profile public.profiles,
  p_actor_character_id uuid,
  p_item_id uuid,
  p_destination_character_id uuid,
  p_destination_property_id uuid,
  p_destination_parent_item_id uuid,
  p_destination_slot_index integer,
  p_destination_loadout_slot text default null
)
returns uuid
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_item public.inventory_items%rowtype;
  v_target public.inventory_items%rowtype;
  v_destination_parent public.inventory_items%rowtype;
  v_source_character_id uuid;
  v_source_property_id uuid;
  v_source_parent_item_id uuid;
  v_source_slot_index integer;
  v_source_loadout_slot text;
  v_destination_character public.characters%rowtype;
begin
  select * into v_item from public.inventory_items where id = p_item_id for update;
  if v_item.id is null then raise exception 'Item not found.'; end if;
  perform public.assert_inventory_item_control(p_profile, v_item, p_actor_character_id);

  if p_destination_parent_item_id is not null then
    select * into v_destination_parent from public.inventory_items where id = p_destination_parent_item_id for update;
    if v_destination_parent.id is null then raise exception 'Destination container not found.'; end if;
    p_destination_character_id := v_destination_parent.character_id;
    p_destination_property_id := v_destination_parent.property_id;
    p_destination_loadout_slot := null;
  end if;

  if ((p_destination_character_id is not null)::integer + (p_destination_property_id is not null)::integer) <> 1 then
    raise exception 'Choose exactly one destination location.';
  end if;
  if p_destination_property_id is not null then
    perform public.assert_storage_property_access(p_profile, p_destination_property_id, p_actor_character_id);
  else
    select * into v_destination_character from public.characters where id = p_destination_character_id;
    if v_destination_character.id is null then raise exception 'Destination character not found.'; end if;
    perform public.assert_inventory_access(p_profile, p_destination_character_id, false);
  end if;

  perform public.assert_inventory_item_placement(
    v_item.id, v_item.item_name, v_item.item_type,
    p_destination_character_id, p_destination_property_id, p_destination_parent_item_id,
    p_destination_slot_index, p_destination_loadout_slot
  );

  if p_destination_parent_item_id is not null then
    select * into v_target from public.inventory_items target
    where target.parent_item_id = p_destination_parent_item_id
      and target.slot_index = p_destination_slot_index and target.loadout_slot is null
    for update;
  elsif p_destination_property_id is not null then
    select * into v_target from public.inventory_items target
    where target.property_id = p_destination_property_id and target.parent_item_id is null
      and target.slot_index = p_destination_slot_index and target.loadout_slot is null
    for update;
  elsif p_destination_loadout_slot is not null then
    select * into v_target from public.inventory_items target
    where target.character_id = p_destination_character_id and target.loadout_slot = p_destination_loadout_slot
    for update;
  else
    select * into v_target from public.inventory_items target
    where target.character_id = p_destination_character_id and target.parent_item_id is null
      and target.slot_index = p_destination_slot_index and target.loadout_slot is null
      and not (target.is_storage and target.storage_active)
    for update;
  end if;

  if v_target.id = v_item.id then return v_item.id; end if;
  if v_target.id is not null and v_item.loadout_slot is null and p_destination_loadout_slot is null
      and public.inventory_items_stackable(v_target, v_item) then
    update public.inventory_items set quantity = quantity + v_item.quantity, updated_at = now() where id = v_target.id;
    perform set_config('app.recovery_withdraw_merge', v_item.id::text, true);
    delete from public.inventory_items where id = v_item.id;
    perform set_config('app.recovery_withdraw_merge', '', true);
    return v_target.id;
  end if;

  v_source_character_id := v_item.character_id;
  v_source_property_id := v_item.property_id;
  v_source_parent_item_id := v_item.parent_item_id;
  v_source_slot_index := v_item.slot_index;
  v_source_loadout_slot := v_item.loadout_slot;

  if v_target.id is not null and v_item.storage_active then
    raise exception 'Move active additional storage into an empty destination slot.';
  end if;

  if v_target.id is not null then
    perform public.assert_inventory_item_control(p_profile, v_target, p_actor_character_id);
    if v_source_loadout_slot is not null
      and not public.loadout_slot_accepts_item(v_source_loadout_slot,v_target.item_type,v_target.is_accessory) then
      raise exception 'The displaced item cannot occupy that loadout slot.';
    end if;
    perform public.assert_inventory_item_placement(
      v_target.id, v_target.item_name, v_target.item_type,
      v_source_character_id, v_source_property_id, v_source_parent_item_id,
      v_source_slot_index, v_source_loadout_slot
    );
  end if;

  perform set_config('app.canonical_storage_move', 'on', true);
  if v_target.id is not null then
    update public.inventory_items set slot_index = 2147483647, loadout_slot=null where id = v_target.id;
  end if;
  update public.inventory_items set slot_index = 2147483646, loadout_slot=null where id = v_item.id;

  with recursive moving as (
    select item.id from public.inventory_items item where item.id = v_item.id
    union all select child.id from public.inventory_items child join moving parent on child.parent_item_id = parent.id
  )
  update public.inventory_items
  set character_id = p_destination_character_id, property_id = p_destination_property_id
  where id in (select id from moving);
  update public.inventory_items
  set parent_item_id = p_destination_parent_item_id,
      slot_index = p_destination_slot_index,
      loadout_slot = p_destination_loadout_slot,
      storage_active = case
        when public.additional_storage_kind(item_name, item_type) is not null
          and (p_destination_property_id is not null or p_destination_parent_item_id is not null or p_destination_loadout_slot is not null)
        then false
        else storage_active
      end,
      updated_at = now()
  where id = v_item.id;

  if v_target.id is not null then
    with recursive swapping as (
      select item.id from public.inventory_items item where item.id = v_target.id
      union all select child.id from public.inventory_items child join swapping parent on child.parent_item_id = parent.id
    )
    update public.inventory_items
    set character_id = v_source_character_id, property_id = v_source_property_id
    where id in (select id from swapping);
    update public.inventory_items
    set parent_item_id = v_source_parent_item_id,
        slot_index = v_source_slot_index,
        loadout_slot = v_source_loadout_slot,
        storage_active = case
          when public.additional_storage_kind(item_name, item_type) is not null
            and (v_source_property_id is not null or v_source_parent_item_id is not null or v_source_loadout_slot is not null)
          then false
          else storage_active
        end,
        updated_at = now()
    where id = v_target.id;
  end if;
  perform set_config('app.canonical_storage_move', 'off', true);

  perform public.ensure_character_additional_storage_activation(v_source_character_id);
  if p_destination_character_id is distinct from v_source_character_id then
    perform public.ensure_character_additional_storage_activation(p_destination_character_id);
  end if;

  select * into v_item from public.inventory_items where id = v_item.id;
  perform public.assert_inventory_item_placement(v_item.id, v_item.item_name, v_item.item_type, v_item.character_id, v_item.property_id, v_item.parent_item_id, v_item.slot_index, v_item.loadout_slot);
  if v_target.id is not null then
    select * into v_target from public.inventory_items where id = v_target.id;
    perform public.assert_inventory_item_placement(v_target.id, v_target.item_name, v_target.item_type, v_target.character_id, v_target.property_id, v_target.parent_item_id, v_target.slot_index, v_target.loadout_slot);
  end if;
  return v_item.id;
end;
$$;

-- The inventory editor uses the same atomic movement service as houses. This
-- replaces the former negative temporary-slot swap implementation.
create or replace function public.update_inventory_item_state_impl(
  p_session_token text,
  p_item_id uuid,
  p_patch jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_character public.characters%rowtype;
  v_item public.inventory_items%rowtype;
  v_target public.inventory_items%rowtype;
  v_patch jsonb := coalesce(p_patch, '{}'::jsonb);
  v_parent_item_id uuid;
  v_slot_index integer;
  v_loadout_slot text;
  v_storage_kind text;
  v_free_slot integer;
  v_child_max_slot integer;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  select * into v_item from public.inventory_items where id = p_item_id for update;
  if v_item.id is null or v_item.character_id is null then raise exception 'Inventory item not found.'; end if;
  v_character := public.assert_inventory_access(v_profile, v_item.character_id, false);
  if v_item.item_catalog_id is not null and v_patch ?| array[
    'name','type','rarity','isStorage','isAccessory','storageCapacity','material','isTwoHanded'
  ] then raise exception 'Edit shared fields in the Item Catalog.'; end if;


  if (v_patch ? 'name' or v_patch ? 'type' or v_patch ? 'rarity' or v_patch ? 'quantity'
      or v_patch ? 'isStorage' or v_patch ? 'isAccessory' or v_patch ? 'storageCapacity'
      or v_patch ? 'modifiers' or v_patch ? 'enchantment' or v_patch ? 'material'
      or v_patch ? 'enhancementCount' or v_patch ? 'isTwoHanded' or v_patch ? 'potionStrength'
      or v_patch ? 'potionProperty' or v_patch ? 'potionQuality' or v_patch ? 'itemDescription' or v_patch ? 'bookData')
    and v_profile.role <> 'dm'::public.user_role
  then
    raise exception 'Only the Dungeon Master can edit item details.';
  end if;

  if v_patch ? 'bookData' then
    if public.normalize_item_type(v_item.item_type)<>'book' then raise exception 'Only books can contain book pages.'; end if;
    if nullif(v_patch->>'expectedBookRevision','')::integer is distinct from v_item.book_revision then raise exception 'This book changed in another window. Your draft has not been saved over it.' using errcode='40001'; end if;
    perform public.assert_book_data(v_patch->'bookData');
    v_patch := v_patch || jsonb_build_object('itemDescription',(
      select string_agg(page.value #>> '{}',E'\n\n--- page ---\n\n' order by page.ordinality)
      from jsonb_array_elements(public.book_plain_pages(v_patch->'bookData')) with ordinality page(value,ordinality)));
  elsif v_item.book_data is not null and v_patch ? 'itemDescription' then raise exception 'Use the current book editor to preserve formatting.'; end if;

  if v_patch ? 'spellBookForm' and (
    public.normalize_item_type(v_item.item_type) <> 'spell book'
    or lower(public.normalize_item_name(v_item.item_name)) not in ('peaceful restoration spell book', 'intoxicate and prolong spell book')
  ) then
    raise exception 'This item does not support switching forms.';
  end if;
  if v_patch ? 'displayName' and public.normalize_item_type(v_item.item_type) <> 'pet' then
    raise exception 'Only pet items can be named.';
  end if;

  if v_profile.role = 'dm'::public.user_role then
    if v_patch ? 'storageCapacity' then
      select max(child.slot_index) into v_child_max_slot
      from public.inventory_items child where child.parent_item_id = v_item.id and child.loadout_slot is null;
      if greatest(0, (v_patch->>'storageCapacity')::integer) <= coalesce(v_child_max_slot, -1) then
        raise exception 'Empty every slot beyond the new capacity before reducing it.';
      end if;
    end if;
    if v_patch ? 'isStorage' and not (v_patch->>'isStorage')::boolean
      and exists (select 1 from public.inventory_items child where child.parent_item_id = v_item.id)
    then
      raise exception 'Empty this storage item before removing its storage capacity.';
    end if;

    update public.inventory_items
    set item_name = case when v_patch ? 'name' then public.normalize_item_name(coalesce(nullif(trim(v_patch->>'name'), ''), item_name)) else item_name end,
        item_type = case when v_patch ? 'type' then public.normalize_item_type(v_patch->>'type') else item_type end,
        rarity = case when v_patch ? 'rarity' then (v_patch->>'rarity')::public.item_rarity else rarity end,
        quantity = case when v_patch ? 'quantity' then public.assert_valid_item_quantity(
          coalesce(nullif(trim(v_patch->>'name'), ''), item_name),
          case when v_patch ? 'type' then public.normalize_item_type(v_patch->>'type') else item_type end,
          (v_patch->>'quantity')::numeric
        ) else quantity end,
        item_description = case when v_patch ? 'itemDescription' then case when public.normalize_item_type(v_item.item_type)='book' then coalesce(v_patch->>'itemDescription','') else left(trim(coalesce(v_patch->>'itemDescription', '')),1500) end else item_description end,
        book_data = case when v_patch ? 'bookData' then public.assert_book_data(v_patch->'bookData') else book_data end,
        book_revision = book_revision + case when v_patch ? 'bookData' or v_item.item_type='book' and v_patch ? 'itemDescription' then 1 else 0 end,
        is_accessory = case when v_patch ? 'isAccessory' then (v_patch->>'isAccessory')::boolean else is_accessory end,
        is_storage = case when v_patch ? 'isStorage' then (v_patch->>'isStorage')::boolean else is_storage end,
        storage_capacity = case when v_patch ? 'storageCapacity' then greatest(0, least(500, (v_patch->>'storageCapacity')::integer)) else storage_capacity end,
        modifiers = case when v_patch ? 'modifiers' and jsonb_typeof(v_patch->'modifiers') = 'object' then v_patch->'modifiers' else modifiers end,
        enchantment = case
          when v_patch ? 'enhancementCount' and (v_patch->>'enhancementCount')::integer > 0 then null
          when v_patch ? 'enchantment' then nullif(trim(coalesce(v_patch->>'enchantment', '')), '')
          else enchantment end,
        material = case when v_patch ? 'material' then trim(coalesce(v_patch->>'material', '')) else material end,
        enhancement_count = case
          when v_patch ? 'enchantment' and length(trim(coalesce(v_patch->>'enchantment', ''))) > 0 then 0
          when v_patch ? 'enhancementCount' then least(3, greatest(0, (v_patch->>'enhancementCount')::integer))
          else enhancement_count end,
        is_two_handed = case when v_patch ? 'isTwoHanded' then (v_patch->>'isTwoHanded')::boolean else is_two_handed end,
        potion_strength = case
          when case when v_patch ? 'type' then public.normalize_item_type(v_patch->>'type') else item_type end <> 'potion' then null
          when v_patch ? 'potionStrength' then nullif(trim(coalesce(v_patch->>'potionStrength', '')), '')
          when v_patch ? 'name' then public.potion_strength_from_name(v_patch->>'name')
          else potion_strength end,
        potion_property = case
          when case when v_patch ? 'type' then public.normalize_item_type(v_patch->>'type') else item_type end <> 'potion' then null
          when v_patch ? 'potionProperty' then nullif(trim(coalesce(v_patch->>'potionProperty', '')), '')
          when v_patch ? 'name' then public.potion_property_from_name(v_patch->>'name')
          else potion_property end,
        potion_quality = case
          when case when v_patch ? 'type' then public.normalize_item_type(v_patch->>'type') else item_type end <> 'potion' then null
          when coalesce(nullif(trim(coalesce(v_patch->>'potionProperty', '')), ''), potion_property,
            public.potion_property_from_name(coalesce(v_patch->>'name', item_name))) in ('Healing', 'Mana Regen') then null
          when lower(public.normalize_item_name(coalesce(v_patch->>'name', item_name))) = 'empty flask' then null
          when v_patch ? 'potionQuality' then nullif(trim(coalesce(v_patch->>'potionQuality', '')), '')
          when v_patch ? 'name' then public.potion_quality_from_name(v_patch->>'name')
          else potion_quality end,
        updated_at = now()
    where id = v_item.id
    returning * into v_item;

    if public.normalize_item_type(v_item.item_type) = 'potion'
      and v_item.potion_strength is not null and v_item.potion_property is not null
      and not (v_item.modifiers ? 'itemDetails')
    then
      update public.inventory_items
      set item_name = public.format_potion_item_name(v_item.potion_strength, v_item.potion_property, v_item.potion_quality),
          rarity = public.potion_rarity_for(v_item.potion_strength, v_item.potion_property), updated_at = now()
      where id = v_item.id returning * into v_item;
    end if;
    if not public.inventory_item_is_mythril(v_item.item_name, v_item.material) and v_item.rune_name is not null then
      update public.inventory_items set rune_name = null, updated_at = now() where id = v_item.id returning * into v_item;
    end if;
  end if;

  if v_patch ? 'displayName' then
    update public.inventory_items
    set display_name = nullif(left(trim(coalesce(v_patch->>'displayName', '')), 80), ''), updated_at = now()
    where id = v_item.id returning * into v_item;
  end if;

  if v_patch ? 'spellBookForm' then
    update public.inventory_items
    set spell_book_form = least(2, greatest(1, (v_patch->>'spellBookForm')::integer)), updated_at = now()
    where id = v_item.id returning * into v_item;
  end if;

  if v_patch ? 'storageActive' then
    v_storage_kind := public.additional_storage_kind(v_item.item_name, v_item.item_type);
    if not v_item.is_storage or v_storage_kind is null then
      raise exception 'Only carried additional storage can be activated or packed up.';
    end if;
    if coalesce((v_patch->>'storageActive')::boolean, false) then
      if exists (
        select 1 from public.inventory_items active
        where active.character_id = v_item.character_id and active.id <> v_item.id
          and active.parent_item_id is null and active.loadout_slot is null
          and active.is_storage and active.storage_active and not active.storage_recovery
          and public.additional_storage_kind(active.item_name, active.item_type) = v_storage_kind
      ) then raise exception 'Only one % can be active additional storage.', v_item.item_name; end if;
      update public.inventory_items
      set storage_active = true, parent_item_id = null, loadout_slot = null, slot_index = 0, updated_at = now()
      where id = v_item.id returning * into v_item;
    else
      if exists (select 1 from public.inventory_items child where child.parent_item_id = v_item.id) then
        raise exception 'Empty this storage before packing it up.';
      end if;
      v_free_slot := public.first_free_character_slot(v_item.character_id);
      if v_free_slot is null then raise exception 'No open inventory slot.'; end if;
      update public.inventory_items
      set storage_active = false, parent_item_id = null, loadout_slot = null,
          slot_index = v_free_slot, updated_at = now()
      where id = v_item.id returning * into v_item;
    end if;
    return public.inventory_item_record_to_json(v_item);
  end if;

  if v_patch ? 'loadoutSlot' and not (v_patch ? 'slotIndex' or v_patch ? 'parentItemId') then
    v_loadout_slot := nullif(v_patch->>'loadoutSlot', '');
    if v_loadout_slot is null then
      if public.normalize_item_type(v_item.item_type) = 'pet' then
        raise exception 'Use Send to stable to remove an active animal.';
      end if;
      v_slot_index := public.first_free_character_slot(v_item.character_id);
      if v_slot_index is null then raise exception 'No open inventory slot.'; end if;
      perform public.move_inventory_item_instance(v_profile, v_item.character_id, v_item.id,
        v_item.character_id, null, null, v_slot_index, null);
    else
      if not public.loadout_slot_accepts_item(v_loadout_slot, v_item.item_type, v_item.is_accessory) then
        raise exception 'That item cannot go in that loadout slot.';
      end if;
      if v_loadout_slot = 'shield' and exists (
        select 1 from public.inventory_items equipped
        where equipped.character_id = v_item.character_id and equipped.loadout_slot = 'weapon' and equipped.is_two_handed
      ) then raise exception 'A shield cannot be active with a heavy two-handed weapon.'; end if;
      if v_loadout_slot = 'weapon' and v_item.is_two_handed and exists (
        select 1 from public.inventory_items equipped
        where equipped.character_id = v_item.character_id and equipped.loadout_slot = 'shield'
      ) then raise exception 'A heavy two-handed weapon cannot be active with a shield.'; end if;
      if v_loadout_slot='active-pet' and exists (
        select 1 from public.inventory_items equipped
        where equipped.character_id = v_item.character_id and equipped.loadout_slot = v_loadout_slot and equipped.id <> v_item.id
      ) then raise exception 'That loadout slot is already occupied.'; end if;
      perform public.move_inventory_item_instance(v_profile, v_item.character_id, v_item.id,
        v_item.character_id, null, null, 0, v_loadout_slot);
    end if;
    select * into v_item from public.inventory_items where id = v_item.id;
    return public.inventory_item_record_to_json(v_item);
  end if;

  if v_patch ? 'slotIndex' or v_patch ? 'parentItemId' then
    if v_item.is_storage and v_item.storage_active then
      raise exception 'Pack up active additional storage before placing it in an inventory slot.';
    end if;
    v_parent_item_id := case when v_patch ? 'parentItemId' then nullif(v_patch->>'parentItemId', '')::uuid else v_item.parent_item_id end;
    v_slot_index := case when v_patch ? 'slotIndex' then (v_patch->>'slotIndex')::integer else v_item.slot_index end;
    if v_item.loadout_slot is not null then
      select * into v_target from public.inventory_items target
      where target.character_id = v_item.character_id
        and target.parent_item_id is not distinct from v_parent_item_id
        and target.loadout_slot is null and target.slot_index = v_slot_index and target.id <> v_item.id
        and not (v_parent_item_id is null and target.is_storage and target.storage_active)
      for update;
      if v_target.id is not null and not public.inventory_items_stackable(v_target, v_item) then
        v_free_slot := public.find_first_free_inventory_slot(
          v_item.character_id, v_parent_item_id,
          case when v_parent_item_id is null then v_character.inventory_slots
            else (select storage_capacity from public.inventory_items where id = v_parent_item_id) end
        );
        if v_free_slot is null then raise exception 'No open slot for the item already there.'; end if;
        perform public.move_inventory_item_instance(v_profile, v_item.character_id, v_target.id,
          v_target.character_id, null, v_parent_item_id, v_free_slot, null);
      end if;
    end if;
    perform public.move_inventory_item_instance(v_profile, v_item.character_id, v_item.id,
      v_item.character_id, null, v_parent_item_id, v_slot_index, null);
    select * into v_item from public.inventory_items where id = v_item.id;
    if v_item.id is null then
      select * into v_item from public.inventory_items target
      where target.character_id = v_character.id and target.parent_item_id is not distinct from v_parent_item_id
        and target.slot_index = v_slot_index and target.loadout_slot is null;
    end if;
  end if;

  return public.inventory_item_record_to_json(v_item);
end;
$$;

create or replace function public.inventory_item_record_to_json(p_item public.inventory_items)
returns jsonb
language sql
stable
set search_path = public
as $$
  select jsonb_build_object(
    'id', p_item.id,
    'characterId', p_item.character_id,
    'propertyId', p_item.property_id,
    'catalogItemId', p_item.item_catalog_id,
    'independent', p_item.is_independent_item,
    'visualIcon', coalesce(nullif(catalog.visual_icon,''),p_item.modifiers #>> '{itemDetails,visualIcon}'),
    'properties', coalesce(to_jsonb(catalog.properties),p_item.modifiers #> '{itemDetails,properties}','[]'::jsonb),
    'category', coalesce(catalog.category,p_item.modifiers #>> '{itemDetails,category}'),
    'abilities', coalesce(catalog.default_modifiers->'abilities','[]'::jsonb) || coalesce(p_item.modifiers->'abilities','[]'::jsonb),
    'legendaryWeapon', coalesce(catalog.default_modifiers->'legendaryWeapon',p_item.modifiers->'legendaryWeapon'),
    'bookData', p_item.book_data,
    'bookRevision', p_item.book_revision,
    'parentItemId', p_item.parent_item_id,
    'name', coalesce(catalog.item_name, p_item.item_name),
    'displayName', p_item.display_name,
    'itemDescription', coalesce(nullif(p_item.item_description, ''), catalog.notes, ''),
    'type', p_item.item_type,
    'rarity', coalesce(catalog.rarity, p_item.rarity),
    'quantity', p_item.quantity,
    'slotIndex', p_item.slot_index,
    'loadoutSlot', p_item.loadout_slot,
    'stackable', public.inventory_item_stack_policy(p_item),
    'quantityStep', public.inventory_item_quantity_step(p_item),
    'isAccessory', p_item.is_accessory,
    'isStorage', p_item.is_storage,
    'storageActive', p_item.storage_active,
    'storageRecovery', p_item.storage_recovery,
    'storageCapacity', p_item.storage_capacity,
    'modifiers', public.inventory_item_effective_modifiers(p_item),
    'effects', public.inventory_equipment_effects(p_item),
    'enchantment', p_item.enchantment,
    'runeName', p_item.rune_name,
    'material', p_item.material,
    'enhancementCount', p_item.enhancement_count,
    'isTwoHanded', p_item.is_two_handed,
    'potionStrength', p_item.potion_strength,
    'potionProperty', p_item.potion_property,
    'potionQuality', p_item.potion_quality,
    'spellBookForm', p_item.spell_book_form,
    'canBeEnhanced', public.inventory_item_forge_allowed(p_item,false),
    'canBeEnchanted', public.inventory_item_forge_allowed(p_item,true)
  )
  from (select 1) singleton
  left join public.item_catalog catalog on catalog.id = p_item.item_catalog_id
$$;

-- Retire the parallel storage model only after every item has been preserved.
do $$
declare
  v_table text;
begin
  foreach v_table in array array[
    'house_unit_access_permissions',
    'house_access_permissions',
    'mobile_storage_access_permissions',
    'player_main_homes',
    'player_home_display_orders',
    'house_inventory_items',
    'campaign_properties',
    'player_houses'
  ]
  loop
    if to_regclass(format('public.%I', v_table)) is not null then
      execute format('drop table public.%I cascade', v_table);
    end if;
  end loop;
end;
$$;

-- CANONICAL STORAGE RUNTIME START
-- No runtime definition below this boundary may reference a retired storage model.

-- Clamp only excess points, after the transaction's final equipped state is known.
-- A swap can temporarily empty a slot without lowering the final resource cap.
create or replace function public.reconcile_equipment_resources(p_character_id uuid)
returns void language plpgsql set search_path = public, pg_temp as $$
declare
  v_stats jsonb;
  v_hp integer;
  v_mana integer;
begin
  select public.character_effective_stats(c) into v_stats from public.characters c where c.id=p_character_id;
  if v_stats is null then return; end if;
  v_hp := (v_stats->>'health')::int;
  v_mana := (v_stats->>'mana')::int;
  update public.combatants cb set current_hp=least(cb.current_hp,v_hp),current_mana=least(cb.current_mana,v_mana)
  from public.battles b where b.id=cb.battle_id and b.status='active' and cb.character_id=p_character_id
    and (cb.current_hp>v_hp or cb.current_mana>v_mana);
  update public.characters set current_hp=least(current_hp,v_hp),current_mana=least(current_mana,v_mana)
    where id=p_character_id and (current_hp>v_hp or current_mana>v_mana);
end
$$;

create or replace function public.reconcile_equipment_change()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_actor uuid;
begin
  if tg_table_name='item_catalog' then
    for v_actor in select distinct character_id from public.inventory_items
      where item_catalog_id=new.id and loadout_slot is not null order by character_id loop
      perform public.reconcile_equipment_resources(v_actor);
    end loop;
  elsif tg_table_name='characters' then
    perform public.reconcile_equipment_resources(new.id);
  else
    if tg_op <> 'INSERT' and old.loadout_slot is not null then
      v_actor := old.character_id;
      perform public.reconcile_equipment_resources(v_actor);
    end if;
    if tg_op <> 'DELETE' and new.loadout_slot is not null and new.character_id is distinct from v_actor then
      perform public.reconcile_equipment_resources(new.character_id);
    end if;
  end if;
  return null;
end
$$;

drop trigger if exists equipment_resources_equipped on public.inventory_items;
create constraint trigger equipment_resources_equipped after insert on public.inventory_items
deferrable initially deferred for each row when (new.loadout_slot is not null)
execute function public.reconcile_equipment_change();
drop trigger if exists equipment_resources_unequipped on public.inventory_items;
create constraint trigger equipment_resources_unequipped after delete on public.inventory_items
deferrable initially deferred for each row when (old.loadout_slot is not null)
execute function public.reconcile_equipment_change();
drop trigger if exists equipment_resources_item_changed on public.inventory_items;
create constraint trigger equipment_resources_item_changed after update on public.inventory_items
deferrable initially deferred for each row when (
  (old.loadout_slot is not null or new.loadout_slot is not null) and
  (old.loadout_slot,old.character_id,old.modifiers,old.item_catalog_id,old.item_type)
    is distinct from (new.loadout_slot,new.character_id,new.modifiers,new.item_catalog_id,new.item_type)
) execute function public.reconcile_equipment_change();
drop trigger if exists equipment_resources_definition_changed on public.item_catalog;
create constraint trigger equipment_resources_definition_changed after update on public.item_catalog
deferrable initially deferred for each row when (old.default_modifiers is distinct from new.default_modifiers)
execute function public.reconcile_equipment_change();
drop trigger if exists equipment_resources_class_changed on public.characters;
create constraint trigger equipment_resources_class_changed after update on public.characters
deferrable initially deferred for each row when (
  (old.class_key,old.max_hp,old.max_mana) is distinct from (new.class_key,new.max_hp,new.max_mana)
) execute function public.reconcile_equipment_change();

revoke execute on function public.reconcile_equipment_resources(uuid),public.reconcile_equipment_change()
  from public, anon, authenticated;

create or replace function public.update_inventory_item_state(
  p_session_token text,
  p_item_id uuid,
  p_patch jsonb
)
returns jsonb
language sql
security definer
set search_path = public, extensions
as $$
  select public.update_inventory_item_state_impl(p_session_token, p_item_id, p_patch)
$$;

-- Remove every superseded RPC signature before installing the actor-aware API.
drop function if exists public.get_player_homes(text, uuid, uuid, text);
drop function if exists public.reorder_player_homes(text, uuid, jsonb);
drop function if exists public.save_player_home(text, uuid, uuid, text, jsonb);
drop function if exists public.delete_player_home(text, uuid, uuid, text);
drop function if exists public.add_home_inventory_item(text, uuid, uuid, uuid, integer, text, text, text, numeric, boolean, integer, jsonb, text, text, integer, boolean, text, text, text, text, boolean);
drop function if exists public.move_inventory_item_to_home(text, uuid, uuid, text, integer, uuid);
drop function if exists public.move_home_item_to_inventory(text, uuid, uuid);
drop function if exists public.move_item_between_homes(text, uuid, uuid, text, uuid, text, integer, uuid);
drop function if exists public.update_house_inventory_item_state(text, uuid, jsonb);
drop function if exists public.drop_house_inventory_item_quantity(text, uuid, numeric);
drop function if exists public.update_mobile_home_item_state(text, uuid, jsonb);
drop function if exists public.drop_mobile_home_item_quantity(text, uuid, numeric);

create or replace function public.mobile_property_accessible(
  p_profile public.profiles,
  p_storage public.inventory_items,
  p_actor_character_id uuid
)
returns boolean
language plpgsql
stable
set search_path = public
as $$
declare
  v_actor public.characters%rowtype;
  v_carrier public.characters%rowtype;
  v_property public.storage_properties%rowtype;
begin
  if p_storage.storage_recovery or (p_storage.character_id is not null and not p_storage.storage_active) then
    return false;
  end if;
  if p_profile.role = 'dm'::public.user_role then return true; end if;
  if p_storage.property_id is not null then
    select * into v_property from public.storage_properties where id = p_storage.property_id;
    return public.storage_property_accessible(p_profile, v_property, p_actor_character_id);
  end if;
  select * into v_carrier from public.characters where id = p_storage.character_id;
  select * into v_actor from public.characters where id = p_actor_character_id;
  return v_carrier.owner_user_id = p_profile.id
    and v_actor.owner_user_id = p_profile.id
    and coalesce(v_carrier.location_city_key, nullif(public.safe_slug(v_carrier.location_name), ''), 'wild')
      = coalesce(v_actor.location_city_key, nullif(public.safe_slug(v_actor.location_name), ''), 'wild');
end;
$$;

create or replace function public.inventory_portable_property_root(p_item_id uuid)
returns uuid
language sql
stable
set search_path = public
as $$
  with recursive ancestry as (
    select item.id, item.parent_item_id, item.item_name, item.item_type
    from public.inventory_items item where item.id = p_item_id
    union all
    select parent.id, parent.parent_item_id, parent.item_name, parent.item_type
    from public.inventory_items parent
    join ancestry child on child.parent_item_id = parent.id
  )
  select ancestry.id
  from ancestry
  where public.portable_property_kind(ancestry.item_name, ancestry.item_type) is not null
  limit 1
$$;

create or replace function public.get_character_inventory(
  p_session_token text,
  p_character_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_can_view_recovery boolean;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  if not exists (select 1 from public.characters where id = p_character_id) then
    raise exception 'Character not found.';
  end if;
  select v_profile.role = 'dm'::public.user_role or owner_user_id = v_profile.id
    into v_can_view_recovery from public.characters where id = p_character_id;
  perform public.ensure_dm_testing_wallet(p_character_id);

  return jsonb_build_object(
    'equipmentState', (select jsonb_build_object(
      'effectiveStats', stats.value, 'currentHp', least(c.current_hp,(stats.value->>'health')::int),
      'currentMana', least(c.current_mana,(stats.value->>'mana')::int))
      from public.characters c
      cross join lateral (select public.character_effective_stats(c) value) stats where c.id=p_character_id),
    'items', (
      select coalesce(jsonb_agg(public.inventory_item_record_to_json(item)
        order by coalesce(item.loadout_slot, ''), coalesce(item.parent_item_id, '00000000-0000-0000-0000-000000000000'::uuid),
          item.slot_index, item.item_name), '[]'::jsonb)
      from public.inventory_items item
      where item.character_id = p_character_id
        and (not item.storage_recovery or v_can_view_recovery)
        and (item.parent_item_id is null or (
          case when public.inventory_recovery_root(item.parent_item_id) is not null then v_can_view_recovery
            else public.inventory_portable_property_root(item.id) is null end
          )
        )
    ),
    'wallet', public.wallet_balances_for_character(p_character_id)
  );
end;
$$;

create or replace function public.storage_property_record_to_json(
  p_property public.storage_properties,
  p_profile public.profiles,
  p_actor_character_id uuid
)
returns jsonb
language sql
stable
set search_path = public
as $$
  select jsonb_build_object(
    'id', p_property.id,
    'ownerUserId', p_property.owner_user_id,
    'source', 'static',
    'name', p_property.property_name,
    'stableName', p_property.property_name,
    'cityName', coalesce((select city.name from public.cities city where city.city_key = p_property.city_key), case when p_property.city_key = 'wild' then 'Wild' else p_property.city_key end),
    'cityKey', p_property.city_key,
    'inventorySlots', case when p_property.property_kind = 'house' then p_property.capacity else 0 end,
    'stableSlots', case when p_property.property_kind = 'stable' then p_property.capacity else 0 end,
    'locked', p_property.is_locked,
    'isMain', p_property.is_main,
    'displayOrder', p_property.display_order,
    'accessible', public.storage_property_accessible(p_profile, p_property, p_actor_character_id),
    'accessReason', case
      when p_profile.role = 'dm'::public.user_role then ''
      when p_property.is_locked then 'Locked by the Dungeon Master.'
      when public.storage_property_accessible(p_profile, p_property, p_actor_character_id) then ''
      else 'A controlled character must be in ' || coalesce((select city.name from public.cities city where city.city_key = p_property.city_key), 'Wild') || ' to use this property.'
    end,
    'kind', p_property.property_kind,
    'storageItemId', null,
    'storageCharacterId', null,
    'stableStorageItemId', null,
    'stableStorageCharacterId', null
  )
$$;

create or replace function public.mobile_property_record_to_json(
  p_storage public.inventory_items,
  p_owner_user_id uuid,
  p_profile public.profiles,
  p_actor_character_id uuid
)
returns jsonb
language sql
stable
set search_path = public
as $$
  select jsonb_build_object(
    'id', p_storage.id,
    'ownerUserId', p_owner_user_id,
    'source', 'mobile',
    'name', coalesce(nullif(p_storage.display_name, ''), p_storage.item_name),
    'stableName', coalesce(nullif(p_storage.display_name, ''), p_storage.item_name),
    'cityName', case
      when p_storage.character_id is not null then (select character.location_name from public.characters character where character.id = p_storage.character_id)
      else coalesce((select city.name from public.storage_properties storage left join public.cities city on city.city_key = storage.city_key where storage.id = p_storage.property_id), 'Wild')
    end,
    'inventorySlots', case when public.portable_property_kind(p_storage.item_name, p_storage.item_type) = 'house' then p_storage.storage_capacity else 0 end,
    'stableSlots', case when public.portable_property_kind(p_storage.item_name, p_storage.item_type) = 'stable' then p_storage.storage_capacity else 0 end,
    'locked', false,
    'isMain', p_storage.storage_is_main,
    'displayOrder', p_storage.storage_display_order,
    'accessible', public.mobile_property_accessible(p_profile, p_storage, p_actor_character_id),
    'accessReason', case when public.mobile_property_accessible(p_profile, p_storage, p_actor_character_id) then '' else 'The acting character is not with this mobile property.' end,
    'kind', case when public.portable_property_kind(p_storage.item_name, p_storage.item_type) = 'stable' then 'caged-wagon' else 'wagon-home' end,
    'storageItemId', case when public.portable_property_kind(p_storage.item_name, p_storage.item_type) = 'house' then p_storage.id else null end,
    'storageCharacterId', p_storage.character_id,
    'stableStorageItemId', case when public.portable_property_kind(p_storage.item_name, p_storage.item_type) = 'stable' then p_storage.id else null end,
    'stableStorageCharacterId', p_storage.character_id
  )
$$;

drop function if exists public.get_player_homes(text, uuid, uuid, text);
drop function if exists public.get_player_homes(text, uuid, uuid, text, uuid);
create function public.get_player_homes(
  p_session_token text,
  p_owner_user_id uuid,
  p_selected_home_id uuid default null,
  p_selected_source text default null,
  p_actor_character_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_selected_property public.storage_properties%rowtype;
  v_selected_mobile public.inventory_items%rowtype;
  v_selected_source text;
  v_selected_id uuid;
  v_accessible boolean := false;
  v_kind text;
  v_homes jsonb := '[]'::jsonb;
  v_items jsonb := '[]'::jsonb;
  v_house jsonb := null;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  if v_profile.role <> 'dm'::public.user_role and p_owner_user_id is distinct from v_profile.id then
    raise exception 'Only the owner or Dungeon Master can view these properties.';
  end if;

  with homes as (
    select storage.display_order, storage.created_at, storage.id,
      public.storage_property_record_to_json(storage, v_profile, p_actor_character_id) as payload
    from public.storage_properties storage where storage.owner_user_id = p_owner_user_id and storage.property_kind <> 'dm_inventory'
    union all
    select item.storage_display_order, item.created_at, item.id,
      public.mobile_property_record_to_json(item, p_owner_user_id, v_profile, p_actor_character_id)
    from public.inventory_items item
    left join public.characters carrier on carrier.id = item.character_id
    left join public.storage_properties fixed on fixed.id = item.property_id
    where item.parent_item_id is null and item.loadout_slot is null and item.is_storage
      and public.portable_property_kind(item.item_name, item.item_type) is not null
      and not item.storage_recovery and (item.character_id is null or item.storage_active)
      and fixed.property_kind is distinct from 'dm_inventory'
      and coalesce(carrier.owner_user_id, fixed.owner_user_id) = p_owner_user_id
  )
  select coalesce(jsonb_agg(payload order by display_order, created_at, id), '[]'::jsonb) into v_homes from homes;

  if p_selected_home_id is not null and p_selected_source = 'mobile' then
    select item.* into v_selected_mobile
    from public.inventory_items item
    left join public.characters carrier on carrier.id = item.character_id
    left join public.storage_properties fixed on fixed.id = item.property_id
    where item.id = p_selected_home_id and item.parent_item_id is null and item.loadout_slot is null
      and public.portable_property_kind(item.item_name, item.item_type) is not null
      and not item.storage_recovery and (item.character_id is null or item.storage_active)
      and fixed.property_kind is distinct from 'dm_inventory'
      and coalesce(carrier.owner_user_id, fixed.owner_user_id) = p_owner_user_id;
    if v_selected_mobile.id is not null then v_selected_source := 'mobile'; v_selected_id := v_selected_mobile.id; end if;
  elsif p_selected_home_id is not null then
    select * into v_selected_property from public.storage_properties
    where id = p_selected_home_id and owner_user_id = p_owner_user_id and property_kind <> 'dm_inventory';
    if v_selected_property.id is not null then v_selected_source := 'static'; v_selected_id := v_selected_property.id; end if;
  end if;

  if v_selected_id is null then
    select candidate.source, candidate.id into v_selected_source, v_selected_id
    from (
      select 'static'::text as source, storage.id,
        public.storage_property_accessible(v_profile, storage, p_actor_character_id) as accessible,
        storage.property_kind = 'house' and storage.is_main as is_main,
        storage.display_order, storage.created_at, 0 as source_order
      from public.storage_properties storage
      where storage.owner_user_id = p_owner_user_id and storage.property_kind <> 'dm_inventory'
      union all
      select 'mobile'::text, item.id,
        public.mobile_property_accessible(v_profile, item, p_actor_character_id),
        public.portable_property_kind(item.item_name, item.item_type) = 'house' and item.storage_is_main,
        item.storage_display_order, item.created_at, 1
      from public.inventory_items item
      left join public.characters carrier on carrier.id = item.character_id
      left join public.storage_properties fixed on fixed.id = item.property_id
      where item.parent_item_id is null and item.loadout_slot is null
        and public.portable_property_kind(item.item_name, item.item_type) is not null
        and not item.storage_recovery and (item.character_id is null or item.storage_active)
        and fixed.property_kind is distinct from 'dm_inventory'
        and coalesce(carrier.owner_user_id, fixed.owner_user_id) = p_owner_user_id
    ) candidate
    order by candidate.accessible desc, candidate.is_main desc,
      candidate.display_order, candidate.source_order, candidate.created_at, candidate.id
    limit 1;
    if v_selected_source = 'static' then
      select * into v_selected_property from public.storage_properties where id = v_selected_id;
    elsif v_selected_source = 'mobile' then
      select * into v_selected_mobile from public.inventory_items where id = v_selected_id;
    end if;
  end if;

  if v_selected_source = 'static' then
    v_accessible := public.storage_property_accessible(v_profile, v_selected_property, p_actor_character_id);
    v_kind := v_selected_property.property_kind;
    v_house := public.storage_property_record_to_json(v_selected_property, v_profile, p_actor_character_id);
    if v_accessible then
      select coalesce(jsonb_agg(public.inventory_item_record_to_json(item) order by item.parent_item_id nulls first, item.slot_index, item.created_at), '[]'::jsonb)
      into v_items
      from public.inventory_items item
      where item.property_id = v_selected_property.id
        and (
          item.parent_item_id is null
          or public.inventory_portable_property_root(item.id) is null
        );
    end if;
  elsif v_selected_source = 'mobile' then
    v_accessible := public.mobile_property_accessible(v_profile, v_selected_mobile, p_actor_character_id);
    v_kind := public.portable_property_kind(v_selected_mobile.item_name, v_selected_mobile.item_type);
    v_house := public.mobile_property_record_to_json(v_selected_mobile, p_owner_user_id, v_profile, p_actor_character_id);
    if v_accessible then
      with recursive content_ids as (
        select item.id from public.inventory_items item where item.parent_item_id = v_selected_mobile.id
        union all select child.id from public.inventory_items child join content_ids parent on child.parent_item_id = parent.id
      )
      select coalesce(jsonb_agg(public.inventory_item_record_to_json(item) order by item.parent_item_id nulls first, item.slot_index, item.created_at), '[]'::jsonb)
      into v_items from public.inventory_items item join content_ids content on content.id = item.id;
    end if;
  end if;

  return jsonb_build_object(
    'house', v_house,
    'homes', v_homes,
    'items', v_items,
    'access', jsonb_build_object(
      'owner', v_profile.id = p_owner_user_id,
      'dm', v_profile.role = 'dm'::public.user_role,
      'house', v_accessible and v_kind = 'house',
      'stable', v_accessible and v_kind = 'stable'
    )
  );
end;
$$;

drop function if exists public.reorder_player_homes(text, uuid, jsonb);
drop function if exists public.reorder_player_homes(text, uuid, uuid, jsonb);
create function public.reorder_player_homes(
  p_session_token text,
  p_owner_user_id uuid,
  p_actor_character_id uuid,
  p_homes jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_entry jsonb;
  v_order integer := 0;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  if v_profile.role <> 'dm'::public.user_role and v_profile.id is distinct from p_owner_user_id then raise exception 'Only the owner or Dungeon Master can reorder properties.'; end if;
  for v_entry in select value from jsonb_array_elements(coalesce(p_homes, '[]'::jsonb)) loop
    if v_entry->>'source' = 'mobile' then
      update public.inventory_items item set storage_display_order = v_order
      where item.id = (v_entry->>'id')::uuid
        and public.inventory_item_owner_user_id(item) = p_owner_user_id;
    else
      update public.storage_properties set display_order = v_order
      where id = (v_entry->>'id')::uuid and owner_user_id = p_owner_user_id;
    end if;
    v_order := v_order + 10;
  end loop;
  return public.get_player_homes(p_session_token, p_owner_user_id, null, null, p_actor_character_id);
end;
$$;

drop function if exists public.save_player_home(text, uuid, uuid, text, jsonb);
drop function if exists public.save_player_home(text, uuid, uuid, text, uuid, jsonb);
create function public.save_player_home(
  p_session_token text,
  p_owner_user_id uuid,
  p_home_id uuid,
  p_home_source text,
  p_actor_character_id uuid,
  p_patch jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_property public.storage_properties%rowtype;
  v_mobile public.inventory_items%rowtype;
  v_kind text;
  v_name text;
  v_capacity integer;
  v_city_key text;
  v_is_main boolean;
  v_max_slot integer;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  if v_profile.role <> 'dm'::public.user_role and v_profile.id is distinct from p_owner_user_id then raise exception 'Only the owner or Dungeon Master can edit this property.'; end if;

  if p_home_source = 'mobile' then
    select item.* into v_mobile from public.inventory_items item
    where item.id = p_home_id and public.inventory_item_owner_user_id(item) = p_owner_user_id
      and public.portable_property_kind(item.item_name, item.item_type) is not null for update;
    if v_mobile.id is null then raise exception 'Mobile property not found.'; end if;
    if not public.mobile_property_accessible(v_profile, v_mobile, p_actor_character_id) then raise exception 'The acting character is not with this mobile property.'; end if;
    v_kind := public.portable_property_kind(v_mobile.item_name, v_mobile.item_type);
    v_name := coalesce(nullif(left(trim(p_patch->>'name'), 100), ''), v_mobile.display_name, v_mobile.item_name);
    v_capacity := case when v_kind = 'stable' then coalesce((p_patch->>'stableSlots')::integer, v_mobile.storage_capacity) else coalesce((p_patch->>'inventorySlots')::integer, v_mobile.storage_capacity) end;
    select max(slot_index) into v_max_slot from public.inventory_items where parent_item_id = v_mobile.id;
    if v_capacity <= coalesce(v_max_slot, -1) then raise exception 'Empty every slot beyond the new capacity before reducing it.'; end if;
    v_is_main := coalesce((p_patch->>'isMain')::boolean, v_mobile.storage_is_main) and v_kind = 'house';
    if v_is_main then
      update public.storage_properties set is_main = false where owner_user_id = p_owner_user_id and property_kind = 'house';
      update public.inventory_items item set storage_is_main = false
      where item.storage_is_main and public.inventory_item_owner_user_id(item) = p_owner_user_id;
    end if;
    update public.inventory_items set display_name = v_name, storage_capacity = greatest(0, least(500, v_capacity)), storage_is_main = v_is_main, updated_at = now() where id = v_mobile.id;
    return public.get_player_homes(p_session_token, p_owner_user_id, v_mobile.id, 'mobile', p_actor_character_id);
  end if;

  if p_home_id is null then
    if v_profile.role <> 'dm'::public.user_role then raise exception 'Only the Dungeon Master can create fixed properties.'; end if;
    v_kind := case when p_patch->>'kind' = 'stable' then 'stable' else 'house' end;
    v_name := coalesce(nullif(left(trim(p_patch->>'name'), 100), ''), case when v_kind = 'stable' then 'Stable' else 'House' end);
    v_capacity := case when v_kind = 'stable' then coalesce((p_patch->>'stableSlots')::integer, 5) else coalesce((p_patch->>'inventorySlots')::integer, 45) end;
    select city.city_key into v_city_key from public.cities city where lower(trim(city.name)) = lower(trim(p_patch->>'cityName')) limit 1;
    v_city_key := coalesce(v_city_key, case when lower(trim(p_patch->>'cityName')) = 'wild' then 'wild' else null end);
    if v_city_key is null then raise exception 'Choose a valid city or Wild location.'; end if;
    v_is_main := coalesce((p_patch->>'isMain')::boolean, false) and v_kind = 'house';
    if v_is_main then
      update public.storage_properties set is_main = false where owner_user_id = p_owner_user_id and property_kind = 'house';
      update public.inventory_items item set storage_is_main = false where item.storage_is_main and public.inventory_item_owner_user_id(item) = p_owner_user_id;
    end if;
    insert into public.storage_properties(owner_user_id, property_kind, city_key, property_name, capacity, display_order, is_main, is_locked)
    values (p_owner_user_id, v_kind, v_city_key, v_name, greatest(0, least(500, v_capacity)),
      coalesce((
        select max(ordered.display_order) + 10
        from (
          select storage.display_order from public.storage_properties storage where storage.owner_user_id = p_owner_user_id
          union all
          select item.storage_display_order from public.inventory_items item
          where item.parent_item_id is null and item.loadout_slot is null
            and public.portable_property_kind(item.item_name, item.item_type) is not null
            and public.inventory_item_owner_user_id(item) = p_owner_user_id
        ) ordered
      ), 0),
      v_is_main, coalesce((p_patch->>'locked')::boolean, false)) returning * into v_property;
    return public.get_player_homes(p_session_token, p_owner_user_id, v_property.id, 'static', p_actor_character_id);
  end if;

  select * into v_property from public.storage_properties where id = p_home_id and owner_user_id = p_owner_user_id for update;
  if v_property.id is null then raise exception 'Property not found.'; end if;
  if v_profile.role <> 'dm'::public.user_role and not public.storage_property_accessible(v_profile, v_property, p_actor_character_id) then raise exception 'A controlled character must be in the property''s city to edit it.'; end if;
  v_name := coalesce(nullif(left(trim(p_patch->>'name'), 100), ''), v_property.property_name);
  v_capacity := case when v_property.property_kind = 'stable' then coalesce((p_patch->>'stableSlots')::integer, v_property.capacity) else coalesce((p_patch->>'inventorySlots')::integer, v_property.capacity) end;
  select max(slot_index) into v_max_slot from public.inventory_items where property_id = v_property.id and parent_item_id is null and loadout_slot is null;
  if v_capacity <= coalesce(v_max_slot, -1) then raise exception 'Empty every slot beyond the new capacity before reducing it.'; end if;
  v_city_key := v_property.city_key;
  if v_profile.role = 'dm'::public.user_role and p_patch ? 'cityName' then
    select city.city_key into v_city_key from public.cities city where lower(trim(city.name)) = lower(trim(p_patch->>'cityName')) limit 1;
    v_city_key := coalesce(v_city_key, case when lower(trim(p_patch->>'cityName')) = 'wild' then 'wild' else null end);
    if v_city_key is null then raise exception 'Choose a valid city or Wild location.'; end if;
  end if;
  v_is_main := coalesce((p_patch->>'isMain')::boolean, v_property.is_main) and v_property.property_kind = 'house';
  if v_is_main then
    update public.storage_properties set is_main = false where owner_user_id = p_owner_user_id and property_kind = 'house';
    update public.inventory_items item set storage_is_main = false where item.storage_is_main and public.inventory_item_owner_user_id(item) = p_owner_user_id;
  end if;
  update public.storage_properties set property_name = v_name, capacity = greatest(0, least(500, v_capacity)), city_key = v_city_key,
    is_main = v_is_main, is_locked = case when v_profile.role = 'dm'::public.user_role and p_patch ? 'locked' then (p_patch->>'locked')::boolean else is_locked end,
    updated_at = now() where id = v_property.id returning * into v_property;
  return public.get_player_homes(p_session_token, p_owner_user_id, v_property.id, 'static', p_actor_character_id);
end;
$$;

drop function if exists public.delete_player_home(text, uuid, uuid, text);
drop function if exists public.delete_player_home(text, uuid, uuid, text, uuid);
create function public.delete_player_home(p_session_token text, p_owner_user_id uuid, p_home_id uuid, p_home_source text, p_actor_character_id uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_profile public.profiles%rowtype; v_property public.storage_properties%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.role <> 'dm'::public.user_role then raise exception 'Only the Dungeon Master can delete fixed properties.'; end if;
  if p_home_source <> 'static' then raise exception 'Portable properties are items and must be moved or dropped as items.'; end if;
  select * into v_property from public.storage_properties where id = p_home_id and owner_user_id = p_owner_user_id for update;
  if v_property.id is null then raise exception 'Property not found.'; end if;
  if exists (select 1 from public.inventory_items where property_id = v_property.id) then raise exception 'A fixed property must be empty before it can be deleted.'; end if;
  delete from public.storage_properties where id = v_property.id;
  return public.get_player_homes(p_session_token, p_owner_user_id, null, null, p_actor_character_id);
end;
$$;

create or replace function public.first_free_property_slot(p_property_id uuid)
returns integer language sql stable set search_path = public as $$
  select candidate.slot from public.storage_properties storage
  cross join lateral generate_series(0, greatest(0, storage.capacity - 1)) candidate(slot)
  where storage.id = p_property_id and not exists (
    select 1 from public.inventory_items item where item.property_id = storage.id and item.parent_item_id is null and item.loadout_slot is null and item.slot_index = candidate.slot
  ) order by candidate.slot limit 1
$$;

create or replace function public.first_free_container_slot(p_parent_item_id uuid)
returns integer language sql stable set search_path = public as $$
  select candidate.slot from public.inventory_items parent
  cross join lateral generate_series(0, greatest(0, parent.storage_capacity - 1)) candidate(slot)
  where parent.id = p_parent_item_id and parent.storage_capacity > 0
    and public.inventory_recovery_root(parent.id) is null
    and not (parent.character_id is not null and parent.parent_item_id is null and not parent.storage_active
      and public.additional_storage_kind(parent.item_name, parent.item_type) is not null)
    and not exists (
    select 1 from public.inventory_items item where item.parent_item_id = parent.id and item.loadout_slot is null and item.slot_index = candidate.slot
  ) order by candidate.slot limit 1
$$;

create or replace function public.first_free_character_slot(p_character_id uuid)
returns integer language sql stable set search_path = public as $$
  select candidate.slot from public.characters character
  cross join lateral generate_series(0, character.inventory_slots - 1) candidate(slot)
  where character.id = p_character_id and not exists (
    select 1 from public.inventory_items item where item.character_id = character.id and item.parent_item_id is null and item.loadout_slot is null and item.slot_index = candidate.slot
      and not (item.is_storage and item.storage_active)
  ) order by candidate.slot limit 1
$$;

create or replace function public.find_first_free_inventory_slot(
  p_character_id uuid,
  p_parent_item_id uuid,
  p_capacity integer
)
returns integer
language sql
stable
security definer
set search_path = public
as $$
  select candidate.slot
  from generate_series(0, greatest(0, p_capacity - 1)) candidate(slot)
  where p_capacity > 0
    and not exists (
      select 1
      from public.inventory_items item
      where item.character_id = p_character_id
        and item.parent_item_id is not distinct from p_parent_item_id
        and item.loadout_slot is null
        and item.slot_index = candidate.slot
        and (p_parent_item_id is not null or not (item.is_storage and item.storage_active))
    )
  order by candidate.slot
  limit 1
$$;

create or replace function public.next_storage_container_slot(p_character_id uuid)
returns integer
language sql
stable
as $$
  select 0
$$;

drop function if exists public.add_home_inventory_item(text, uuid, uuid, uuid, integer, text, text, text, numeric, boolean, integer, jsonb, text, text, integer, boolean, text, text, text, text, boolean);
drop function if exists public.add_home_inventory_item(text, uuid, uuid, uuid, uuid, integer, text, text, text, numeric, boolean, integer, jsonb, text, text, integer, boolean, text, text, text, text, boolean);
create function public.add_home_inventory_item(
  p_session_token text, p_owner_user_id uuid, p_home_id uuid, p_actor_character_id uuid,
  p_parent_item_id uuid, p_slot_index integer, p_item_name text, p_item_type text,
  p_rarity text, p_quantity numeric, p_is_storage boolean, p_storage_capacity integer,
  p_modifiers jsonb, p_enchantment text, p_material text, p_enhancement_count integer,
  p_is_two_handed boolean, p_potion_strength text, p_potion_property text,
  p_potion_quality text, p_item_description text, p_is_accessory boolean
)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_profile public.profiles%rowtype; v_property public.storage_properties%rowtype; v_item public.inventory_items%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null or v_profile.role <> 'dm'::public.user_role then raise exception 'Only the Dungeon Master can create property items.'; end if;
  v_property := public.assert_storage_property_access(v_profile, p_home_id, p_actor_character_id);
  if v_property.owner_user_id is distinct from p_owner_user_id then raise exception 'That property does not belong to the selected player.'; end if;
  if p_modifiers ? 'itemDetails' then
    v_item.is_independent_item := true;
    v_item.item_type := public.normalize_item_type(p_item_type);
    v_item.item_name := public.normalize_item_name(p_item_name);
    v_item.modifiers := p_modifiers;
    p_quantity := public.assert_inventory_item_quantity(v_item,p_quantity);
  else p_quantity := public.assert_valid_item_quantity(p_item_name,p_item_type,p_quantity);
  end if;
  insert into public.inventory_items(character_id, property_id, parent_item_id, item_name, item_description, item_type, rarity, quantity, slot_index,
    is_accessory, is_storage, storage_active, storage_capacity, modifiers, enchantment, material, enhancement_count, is_two_handed,
    potion_strength, potion_property, potion_quality, is_independent_item)
  values(null, v_property.id, p_parent_item_id, public.normalize_item_name(p_item_name), coalesce(p_item_description, ''), public.normalize_item_type(p_item_type),
    p_rarity::public.item_rarity, p_quantity, p_slot_index,
    coalesce(p_is_accessory, false), coalesce(p_is_storage, false), false, greatest(0, coalesce(p_storage_capacity, 0)),
    coalesce(p_modifiers, '{}'::jsonb), p_enchantment, p_material, greatest(0, least(3, coalesce(p_enhancement_count, 0))),
    coalesce(p_is_two_handed, false), p_potion_strength, p_potion_property, p_potion_quality, true)
  returning * into v_item;
  return public.inventory_item_record_to_json(v_item);
end;
$$;

drop function if exists public.add_mobile_home_inventory_item(text, uuid, uuid, uuid, integer, text, text, text, numeric, boolean, integer, jsonb, text, text, integer, boolean, text, text, text, text, boolean);
create function public.add_mobile_home_inventory_item(
  p_session_token text, p_mobile_home_id uuid, p_actor_character_id uuid,
  p_parent_item_id uuid, p_slot_index integer, p_item_name text, p_item_type text,
  p_rarity text, p_quantity numeric, p_is_storage boolean, p_storage_capacity integer,
  p_modifiers jsonb, p_enchantment text, p_material text, p_enhancement_count integer,
  p_is_two_handed boolean, p_potion_strength text, p_potion_property text,
  p_potion_quality text, p_item_description text, p_is_accessory boolean
)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_profile public.profiles%rowtype;
  v_mobile public.inventory_items%rowtype;
  v_parent_item_id uuid;
  v_item public.inventory_items%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  if v_profile.role <> 'dm'::public.user_role then raise exception 'Only the Dungeon Master can create property items.'; end if;
  select item.* into v_mobile
  from public.inventory_items item
  where item.id = p_mobile_home_id
    and item.parent_item_id is null
    and public.portable_property_kind(item.item_name, item.item_type) is not null;
  if v_mobile.id is null then raise exception 'Mobile property not found.'; end if;
  if not public.mobile_property_accessible(v_profile, v_mobile, p_actor_character_id) then raise exception 'Mobile property is not accessible.'; end if;
  v_parent_item_id := coalesce(p_parent_item_id, v_mobile.id);
  if public.inventory_portable_property_root(v_parent_item_id) is distinct from v_mobile.id then
    raise exception 'The selected slot does not belong to that mobile property.';
  end if;
  if p_modifiers ? 'itemDetails' then
    v_item.is_independent_item := true;
    v_item.item_type := public.normalize_item_type(p_item_type);
    v_item.item_name := public.normalize_item_name(p_item_name);
    v_item.modifiers := p_modifiers;
    p_quantity := public.assert_inventory_item_quantity(v_item,p_quantity);
  else p_quantity := public.assert_valid_item_quantity(p_item_name,p_item_type,p_quantity);
  end if;
  insert into public.inventory_items(
    character_id, property_id, parent_item_id, item_name, item_description, item_type,
    rarity, quantity, slot_index, is_accessory, is_storage, storage_active,
    storage_capacity, modifiers, enchantment, material, enhancement_count,
    is_two_handed, potion_strength, potion_property, potion_quality, is_independent_item
  ) values (
    v_mobile.character_id, v_mobile.property_id, v_parent_item_id,
    public.normalize_item_name(p_item_name), coalesce(p_item_description, ''),
    public.normalize_item_type(p_item_type), p_rarity::public.item_rarity,
    p_quantity, p_slot_index,
    coalesce(p_is_accessory, false), coalesce(p_is_storage, false), false,
    greatest(0, coalesce(p_storage_capacity, 0)), coalesce(p_modifiers, '{}'::jsonb),
    p_enchantment, p_material, greatest(0, least(3, coalesce(p_enhancement_count, 0))),
    coalesce(p_is_two_handed, false), p_potion_strength, p_potion_property, p_potion_quality, true
  ) returning * into v_item;
  return public.inventory_item_record_to_json(v_item);
end;
$$;

create or replace function public.find_local_animal_destination(p_character_id uuid)
returns table(destination_property_id uuid, destination_parent_item_id uuid, destination_slot integer)
language sql
stable
set search_path = public
as $$
  with actor as (
    select character.*, coalesce(character.location_city_key,
      (select city.city_key from public.cities city where lower(trim(city.name)) = lower(trim(character.location_name)) limit 1),
      nullif(public.safe_slug(character.location_name), ''), 'wild') as city_key
    from public.characters character where character.id = p_character_id and character.owner_user_id is not null
  ), destinations as (
    select 0 as source_order, storage.display_order, storage.created_at, storage.id,
      storage.id as property_id, null::uuid as parent_id, public.first_free_property_slot(storage.id) as free_slot
    from actor join public.storage_properties storage on storage.owner_user_id = actor.owner_user_id
    where storage.property_kind = 'stable' and storage.city_key = actor.city_key and not storage.is_locked
    union all
    select 1, item.storage_display_order, item.created_at, item.id,
      item.property_id, item.id, public.first_free_container_slot(item.id)
    from actor
    join public.inventory_items item on item.parent_item_id is null and item.loadout_slot is null
      and public.portable_property_kind(item.item_name, item.item_type) = 'stable'
    left join public.characters carrier on carrier.id = item.character_id
    left join public.storage_properties fixed on fixed.id = item.property_id
    where coalesce(carrier.owner_user_id, fixed.owner_user_id) = actor.owner_user_id
      and (
        (carrier.id is not null and coalesce(carrier.location_city_key, nullif(public.safe_slug(carrier.location_name), ''), 'wild') = actor.city_key)
        or (fixed.id is not null and fixed.city_key = actor.city_key and fixed.property_kind = 'house' and not fixed.is_locked)
      )
  )
  select property_id, parent_id, free_slot from destinations
  where free_slot is not null
  order by display_order, source_order, created_at, id
  limit 1
$$;

create or replace function public.place_pet_item_in_stable_for_character(
  p_character_id uuid,
  p_item_name text,
  p_display_name text,
  p_item_description text,
  p_rarity public.item_rarity,
  p_quantity numeric default 1,
  p_is_accessory boolean default false,
  p_modifiers jsonb default '{}'::jsonb,
  p_enchantment text default null,
  p_rune_name text default null,
  p_material text default null,
  p_enhancement_count integer default 0,
  p_is_two_handed boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_destination record;
  v_item public.inventory_items%rowtype;
  v_location_character_id uuid;
  v_location_property_id uuid;
begin
  select * into v_destination from public.find_local_animal_destination(p_character_id);
  if v_destination.destination_slot is null then
    raise exception 'No local stable or Caged Wagon has room for this animal.';
  end if;
  v_location_property_id := v_destination.destination_property_id;
  if v_location_property_id is null then v_location_character_id := p_character_id; end if;
  if v_destination.destination_parent_item_id is not null then
    select character_id, property_id into v_location_character_id, v_location_property_id
    from public.inventory_items where id = v_destination.destination_parent_item_id;
  end if;
  insert into public.inventory_items(
    character_id, property_id, parent_item_id, item_name, display_name, item_description,
    item_type, rarity, quantity, slot_index, loadout_slot, is_accessory, is_storage,
    storage_active, storage_capacity, modifiers, enchantment, rune_name, material,
    enhancement_count, is_two_handed
  ) values (
    v_location_character_id, v_location_property_id, v_destination.destination_parent_item_id,
    public.normalize_item_name(p_item_name), nullif(left(trim(coalesce(p_display_name, '')), 80), ''), coalesce(p_item_description, ''),
    'pet', p_rarity, public.assert_valid_item_quantity(p_item_name, 'pet', p_quantity),
    v_destination.destination_slot, null, coalesce(p_is_accessory, false), false, false, 0,
    coalesce(p_modifiers, '{}'::jsonb), p_enchantment, p_rune_name, p_material,
    greatest(0, least(3, coalesce(p_enhancement_count, 0))), coalesce(p_is_two_handed, false)
  ) returning * into v_item;
  return public.inventory_item_record_to_json(v_item);
end;
$$;

create or replace function public.place_pet_item_for_character(
  p_character_id uuid,
  p_item_name text,
  p_display_name text,
  p_item_description text,
  p_rarity public.item_rarity,
  p_quantity numeric default 1,
  p_is_accessory boolean default false,
  p_modifiers jsonb default '{}'::jsonb,
  p_enchantment text default null,
  p_rune_name text default null,
  p_material text default null,
  p_enhancement_count integer default 0,
  p_is_two_handed boolean default false
)
returns jsonb language sql security definer set search_path = public, extensions as $$
  select public.place_pet_item_in_stable_for_character(p_character_id, p_item_name, p_display_name, p_item_description,
    p_rarity, p_quantity, p_is_accessory, p_modifiers, p_enchantment, p_rune_name, p_material, p_enhancement_count, p_is_two_handed)
$$;

drop function if exists public.move_inventory_item_to_home(text, uuid, uuid, text, integer, uuid);
drop function if exists public.move_inventory_item_to_home(text, uuid, uuid, uuid, text, integer, uuid);
create function public.move_inventory_item_to_home(
  p_session_token text, p_item_id uuid, p_actor_character_id uuid,
  p_home_id uuid default null, p_home_source text default null,
  p_slot_index integer default null, p_parent_item_id uuid default null
)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_profile public.profiles%rowtype;
  v_item public.inventory_items%rowtype;
  v_character public.characters%rowtype;
  v_property public.storage_properties%rowtype;
  v_mobile public.inventory_items%rowtype;
  v_parent public.inventory_items%rowtype;
  v_animal_destination record;
  v_home_candidate record;
  v_destination_character_id uuid;
  v_destination_property_id uuid;
  v_destination_parent_id uuid;
  v_slot integer;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  select * into v_item from public.inventory_items where id = p_item_id;
  if v_item.id is null then raise exception 'Item not found.'; end if;
  select * into v_character from public.characters where id = p_actor_character_id;
  if v_character.id is null then raise exception 'Choose the acting character.'; end if;
  perform public.assert_inventory_item_control(v_profile, v_item, p_actor_character_id);
  if p_home_id is not null and coalesce(p_home_source, '') not in ('static', 'mobile') then
    raise exception 'Choose a valid fixed or mobile property destination.';
  end if;

  if public.normalize_item_type(v_item.item_type) = 'pet' then
    if p_home_id is not null and p_home_source = 'mobile' then
      select * into v_mobile from public.inventory_items item
      where item.id = p_home_id and public.portable_property_kind(item.item_name, item.item_type) = 'stable';
      if v_mobile.id is null or not public.mobile_property_accessible(v_profile, v_mobile, p_actor_character_id) then
        raise exception 'Caged Wagon is not accessible.';
      end if;
      if public.inventory_item_owner_user_id(v_mobile) is distinct from public.inventory_item_owner_user_id(v_item) then
        raise exception 'The animal and Caged Wagon must have the same owner.';
      end if;
      v_destination_character_id := v_mobile.character_id;
      v_destination_property_id := v_mobile.property_id;
      v_destination_parent_id := coalesce(p_parent_item_id, v_mobile.id);
      if public.inventory_portable_property_root(v_destination_parent_id) is distinct from v_mobile.id then
        raise exception 'The selected stable slot does not belong to that Caged Wagon.';
      end if;
      v_slot := coalesce(p_slot_index, public.first_free_container_slot(v_destination_parent_id));
    elsif p_home_id is not null then
      v_property := public.assert_storage_property_access(v_profile, p_home_id, p_actor_character_id);
      if v_property.property_kind <> 'stable' then raise exception 'Animals require a stable or Caged Wagon.'; end if;
      if v_property.owner_user_id is distinct from public.inventory_item_owner_user_id(v_item) then
        raise exception 'The animal and stable must have the same owner.';
      end if;
      if p_parent_item_id is not null then
        select * into v_parent from public.inventory_items where id = p_parent_item_id;
        if v_parent.id is null or v_parent.property_id is distinct from v_property.id
          or public.inventory_portable_property_root(v_parent.id) is not null
        then raise exception 'The selected stable slot does not belong to that fixed stable.';
        end if;
      end if;
      v_destination_property_id := v_property.id;
      v_destination_parent_id := p_parent_item_id;
      v_slot := coalesce(p_slot_index, case when p_parent_item_id is null
        then public.first_free_property_slot(v_property.id)
        else public.first_free_container_slot(p_parent_item_id) end);
    else
      select * into v_animal_destination from public.find_local_animal_destination(v_character.id);
      if v_animal_destination.destination_slot is null then
        raise exception 'No local stable or Caged Wagon has room for this animal.';
      end if;
      v_destination_property_id := v_animal_destination.destination_property_id;
      v_destination_parent_id := v_animal_destination.destination_parent_item_id;
      v_slot := v_animal_destination.destination_slot;
      if v_destination_parent_id is not null then
        select parent.character_id, parent.property_id
        into v_destination_character_id, v_destination_property_id
        from public.inventory_items parent where parent.id = v_destination_parent_id;
      end if;
    end if;
    if v_slot is null then raise exception 'That stable is full.'; end if;
    perform public.move_inventory_item_instance(v_profile, p_actor_character_id, v_item.id,
      v_destination_character_id, v_destination_property_id, v_destination_parent_id, v_slot, null);
    return public.get_player_homes(p_session_token, v_character.owner_user_id,
      coalesce(p_home_id, v_destination_property_id, v_destination_parent_id),
      case when v_destination_parent_id is not null then 'mobile' else 'static' end,
      p_actor_character_id);
  end if;

  if p_home_id is not null and p_home_source = 'mobile' then
    select * into v_mobile from public.inventory_items item where item.id = p_home_id
      and public.portable_property_kind(item.item_name, item.item_type) = 'house';
    if v_mobile.id is null or not public.mobile_property_accessible(v_profile, v_mobile, p_actor_character_id) then raise exception 'Wagon Home is not accessible.'; end if;
    if public.inventory_item_owner_user_id(v_mobile) is distinct from public.inventory_item_owner_user_id(v_item) then
      raise exception 'The item and Wagon Home must have the same owner.';
    end if;
    v_destination_property_id := v_mobile.property_id;
    v_destination_parent_id := coalesce(p_parent_item_id, v_mobile.id);
    if public.inventory_portable_property_root(v_destination_parent_id) is distinct from v_mobile.id then
      raise exception 'The selected house slot does not belong to that Wagon Home.';
    end if;
    v_slot := coalesce(p_slot_index, public.first_free_container_slot(v_destination_parent_id));
  elsif p_home_id is not null then
    v_property := public.assert_storage_property_access(v_profile, p_home_id, p_actor_character_id);
    if v_property.property_kind <> 'house' then raise exception 'Non-animal items require a house or Wagon Home.'; end if;
    if v_property.owner_user_id is distinct from public.inventory_item_owner_user_id(v_item) then
      raise exception 'The item and house must have the same owner.';
    end if;
    if p_parent_item_id is not null then
      select * into v_parent from public.inventory_items where id = p_parent_item_id;
      if v_parent.id is null or v_parent.property_id is distinct from v_property.id
        or public.inventory_portable_property_root(v_parent.id) is not null
      then raise exception 'The selected house slot does not belong to that fixed house.';
      end if;
    end if;
    v_destination_property_id := v_property.id;
    v_destination_parent_id := p_parent_item_id;
    v_slot := coalesce(p_slot_index, case when p_parent_item_id is null then public.first_free_property_slot(v_property.id) else public.first_free_container_slot(p_parent_item_id) end);
  else
    select * into v_home_candidate
    from (
      select 'static'::text as source, storage.id, storage.is_main,
        storage.display_order, storage.created_at, 0 as source_order
      from public.storage_properties storage
      where storage.owner_user_id = v_character.owner_user_id
        and storage.property_kind = 'house'
        and storage.city_key = coalesce(v_character.location_city_key,
          (select city.city_key from public.cities city where lower(trim(city.name)) = lower(trim(v_character.location_name)) limit 1),
          nullif(public.safe_slug(v_character.location_name), ''), 'wild')
        and not storage.is_locked
        and public.first_free_property_slot(storage.id) is not null
      union all
      select 'mobile'::text, item.id, item.storage_is_main,
        item.storage_display_order, item.created_at, 1
      from public.inventory_items item
      left join public.characters carrier on carrier.id = item.character_id
      left join public.storage_properties fixed on fixed.id = item.property_id
      where item.parent_item_id is null
        and public.portable_property_kind(item.item_name, item.item_type) = 'house'
        and coalesce(carrier.owner_user_id, fixed.owner_user_id) = v_character.owner_user_id
        and public.mobile_property_accessible(v_profile, item, p_actor_character_id)
        and public.first_free_container_slot(item.id) is not null
    ) candidate
    order by candidate.is_main desc, candidate.display_order, candidate.source_order,
      candidate.created_at, candidate.id
    limit 1;
    if v_home_candidate.id is null then raise exception 'No accessible local house or Wagon Home has room.'; end if;
    if v_home_candidate.source = 'static' then
      select * into v_property from public.storage_properties where id = v_home_candidate.id;
      v_destination_property_id := v_property.id;
      v_slot := public.first_free_property_slot(v_property.id);
    else
      select * into v_mobile from public.inventory_items where id = v_home_candidate.id;
      v_destination_property_id := v_mobile.property_id;
      v_destination_parent_id := v_mobile.id;
      v_slot := public.first_free_container_slot(v_mobile.id);
    end if;
  end if;
  if v_slot is null then raise exception 'That destination is full.'; end if;
  perform public.move_inventory_item_instance(v_profile, p_actor_character_id, v_item.id,
    case when v_destination_property_id is null then v_mobile.character_id else null end,
    v_destination_property_id, v_destination_parent_id, v_slot, null);
  return public.get_player_homes(p_session_token, v_character.owner_user_id, coalesce(p_home_id, v_mobile.id, v_destination_property_id),
    case when v_destination_parent_id is not null and v_mobile.id is not null then 'mobile' else 'static' end, p_actor_character_id);
end;
$$;

drop function if exists public.move_home_item_to_inventory(text, uuid, uuid);
drop function if exists public.move_home_item_to_inventory(text, uuid, uuid, uuid);
create function public.move_home_item_to_inventory(p_session_token text, p_house_item_id uuid, p_character_id uuid, p_actor_character_id uuid default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_profile public.profiles%rowtype;
  v_item public.inventory_items%rowtype;
  v_actor public.characters%rowtype;
  v_target_character public.characters%rowtype;
  v_slot integer;
  v_loadout text;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  select * into v_item from public.inventory_items where id = p_house_item_id;
  if v_item.id is null then raise exception 'Property item not found.'; end if;
  p_actor_character_id := coalesce(p_actor_character_id, p_character_id);
  perform public.assert_inventory_item_control(v_profile, v_item, p_actor_character_id);
  select * into v_actor from public.characters where id = p_actor_character_id;
  v_target_character := public.assert_inventory_access(v_profile, p_character_id, false);
  if public.inventory_item_owner_user_id(v_item) is distinct from v_target_character.owner_user_id
    and v_profile.role <> 'dm'::public.user_role
  then
    raise exception 'Items can only move from a property to one of its owner''s characters.';
  end if;
  if v_profile.role <> 'dm'::public.user_role and not public.characters_share_location(v_actor, v_target_character) then
    raise exception 'The receiving character must be in the same location as the property.';
  end if;
  if v_item.is_storage then
    perform public.move_inventory_storage_tree_to_character(v_item.id, p_character_id);
    return public.get_character_inventory(p_session_token, p_character_id);
  end if;
  if public.normalize_item_type(v_item.item_type) = 'pet' then
    if exists (select 1 from public.inventory_items where character_id = p_character_id and loadout_slot = 'active-pet') then raise exception 'That character already has an active pet.'; end if;
    v_slot := 0; v_loadout := 'active-pet';
  else
    v_slot := public.first_free_character_slot(p_character_id);
    if v_slot is null then raise exception 'That character inventory is full.'; end if;
  end if;
  perform public.move_inventory_item_instance(v_profile, p_actor_character_id, v_item.id, p_character_id, null, null, v_slot, v_loadout);
  return public.get_character_inventory(p_session_token, p_character_id);
end;
$$;

drop function if exists public.move_item_between_homes(text, uuid, uuid, text, uuid, text, integer, uuid);
drop function if exists public.move_item_between_homes(text, uuid, uuid, uuid, text, uuid, text, integer, uuid);
create function public.move_item_between_homes(
  p_session_token text, p_actor_character_id uuid, p_item_id uuid,
  p_source_home_id uuid, p_source text, p_destination_home_id uuid,
  p_destination text, p_slot_index integer, p_parent_item_id uuid default null
)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_profile public.profiles%rowtype;
  v_item public.inventory_items%rowtype;
  v_destination_property public.storage_properties%rowtype;
  v_destination_mobile public.inventory_items%rowtype;
  v_destination_parent public.inventory_items%rowtype;
  v_owner_user_id uuid;
  v_destination_character_id uuid;
  v_destination_property_id uuid;
  v_destination_parent_id uuid;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  if p_source not in ('static', 'mobile') or p_destination not in ('static', 'mobile') then
    raise exception 'Choose valid fixed or mobile property locations.';
  end if;
  select * into v_item from public.inventory_items where id = p_item_id;
  if v_item.id is null then raise exception 'Item not found.'; end if;
  v_owner_user_id := public.inventory_item_owner_user_id(v_item);

  if p_source = 'static' and (
    v_item.property_id is distinct from p_source_home_id
    or (
      public.inventory_portable_property_root(v_item.id) is not null
      and public.inventory_portable_property_root(v_item.id) is distinct from v_item.id
    )
  ) then raise exception 'Item is not in the selected source property.'; end if;
  if p_source = 'mobile' and not exists (
    with recursive ancestry as (
      select item.id, item.parent_item_id from public.inventory_items item where item.id = v_item.id
      union all select parent.id, parent.parent_item_id from public.inventory_items parent join ancestry child on child.parent_item_id = parent.id
    ) select 1 from ancestry where id = p_source_home_id
  ) then raise exception 'Item is not in the selected source mobile property.'; end if;

  if p_destination = 'mobile' then
    select * into v_destination_mobile from public.inventory_items item
    where item.id = p_destination_home_id and public.portable_property_kind(item.item_name, item.item_type) is not null;
    if v_destination_mobile.id is null or public.inventory_item_owner_user_id(v_destination_mobile) is distinct from v_owner_user_id then raise exception 'Destination mobile property not found.'; end if;
    if not public.mobile_property_accessible(v_profile, v_destination_mobile, p_actor_character_id) then raise exception 'Destination mobile property is not accessible.'; end if;
    v_destination_character_id := v_destination_mobile.character_id;
    v_destination_property_id := v_destination_mobile.property_id;
    v_destination_parent_id := coalesce(p_parent_item_id, v_destination_mobile.id);
    if public.inventory_portable_property_root(v_destination_parent_id) is distinct from v_destination_mobile.id then
      raise exception 'The selected destination slot does not belong to that Wagon Home or Caged Wagon.';
    end if;
  else
    v_destination_property := public.assert_storage_property_access(v_profile, p_destination_home_id, p_actor_character_id);
    if v_destination_property.owner_user_id is distinct from v_owner_user_id then raise exception 'Properties must have the same owner for a direct transfer.'; end if;
    if p_parent_item_id is not null then
      select * into v_destination_parent from public.inventory_items where id = p_parent_item_id;
      if v_destination_parent.id is null
        or v_destination_parent.property_id is distinct from v_destination_property.id
        or public.inventory_portable_property_root(v_destination_parent.id) is not null
      then
        raise exception 'The selected destination slot does not belong to that fixed property.';
      end if;
    end if;
    v_destination_property_id := v_destination_property.id;
    v_destination_parent_id := p_parent_item_id;
  end if;
  perform public.move_inventory_item_instance(v_profile, p_actor_character_id, v_item.id,
    v_destination_character_id, v_destination_property_id, v_destination_parent_id, p_slot_index, null);
  return public.get_player_homes(p_session_token, v_owner_user_id, p_destination_home_id, p_destination, p_actor_character_id);
end;
$$;

drop function if exists public.update_house_inventory_item_state(text, uuid, jsonb);
drop function if exists public.update_house_inventory_item_state(text, uuid, uuid, jsonb);
create function public.update_house_inventory_item_state(p_session_token text, p_item_id uuid, p_actor_character_id uuid, p_patch jsonb)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_profile public.profiles%rowtype;
  v_item public.inventory_items%rowtype;
  v_slot integer;
  v_parent uuid;
  v_source_mobile_root uuid;
  v_destination_mobile_root uuid;
  v_book_text text;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  select * into v_item from public.inventory_items where id = p_item_id;
  if v_item.id is null then raise exception 'Property item not found.'; end if;
  perform public.assert_inventory_item_control(v_profile, v_item, p_actor_character_id);
  if v_item.item_catalog_id is not null and p_patch ?| array[
    'name','type','rarity','isStorage','isAccessory','storageCapacity','material','isTwoHanded'
  ] then raise exception 'Edit shared fields in the Item Catalog.'; end if;
  if p_patch ? 'bookData' then
    if v_profile.role is distinct from 'dm'::public.user_role or v_item.item_type<>'book' then raise exception 'Only the Dungeon Master can edit book details.'; end if;
    select * into v_item from public.inventory_items where id=p_item_id for update;
    if nullif(p_patch->>'expectedBookRevision','')::integer is distinct from v_item.book_revision then raise exception 'This book changed in another window. Your draft was not saved over it.' using errcode='40001'; end if;
    perform public.assert_book_data(p_patch->'bookData');
    select string_agg(page.value #>> '{}',E'\n\n--- page ---\n\n' order by page.ordinality) into v_book_text
      from jsonb_array_elements(public.book_plain_pages(p_patch->'bookData')) with ordinality page(value,ordinality);
  elsif v_item.book_data is not null and p_patch ? 'itemDescription' then raise exception 'Use the current book editor to preserve formatting.'; end if;
  v_slot := coalesce((p_patch->>'slotIndex')::integer, v_item.slot_index);
  v_parent := case when p_patch ? 'parentItemId' then nullif(p_patch->>'parentItemId', '')::uuid else v_item.parent_item_id end;
  if v_slot <> v_item.slot_index or v_parent is distinct from v_item.parent_item_id then
    v_source_mobile_root := public.inventory_portable_property_root(v_item.id);
    if v_source_mobile_root = v_item.id then v_source_mobile_root := null; end if;
    v_destination_mobile_root := case when v_parent is null then null else public.inventory_portable_property_root(v_parent) end;
    if v_source_mobile_root is distinct from v_destination_mobile_root then
      raise exception 'Use the property transfer control to move an item between properties.';
    end if;
    perform public.move_inventory_item_instance(v_profile, p_actor_character_id, v_item.id, v_item.character_id, v_item.property_id, v_parent, v_slot, null);
  end if;
  if v_profile.role = 'dm'::public.user_role then
    update public.inventory_items set
      item_name = case when p_patch ? 'name' then public.normalize_item_name(p_patch->>'name') else item_name end,
      item_description = case when p_patch ? 'bookData' then v_book_text when p_patch ? 'itemDescription' then coalesce(p_patch->>'itemDescription', '') else item_description end,
      book_data = case when p_patch ? 'bookData' then public.assert_book_data(p_patch->'bookData') else book_data end,
      book_revision = book_revision + case when p_patch ? 'bookData' or v_item.item_type='book' and p_patch ? 'itemDescription' then 1 else 0 end,
      item_type = case when p_patch ? 'type' then public.normalize_item_type(p_patch->>'type') else item_type end,
      rarity = case when p_patch ? 'rarity' then (p_patch->>'rarity')::public.item_rarity else rarity end,
      quantity = case when p_patch ? 'quantity' then public.assert_valid_item_quantity(item_name, item_type, (p_patch->>'quantity')::numeric) else quantity end,
      display_name = case when p_patch ? 'displayName' then nullif(left(trim(p_patch->>'displayName'), 80), '') else display_name end,
      material = case when p_patch ? 'material' then p_patch->>'material' else material end,
      is_two_handed = case when p_patch ? 'isTwoHanded' then (p_patch->>'isTwoHanded')::boolean else is_two_handed end,
      is_accessory = case when p_patch ? 'isAccessory' then (p_patch->>'isAccessory')::boolean else is_accessory end,
      is_storage = case when p_patch ? 'isStorage' then (p_patch->>'isStorage')::boolean else is_storage end,
      storage_capacity = case when p_patch ? 'storageCapacity' then (p_patch->>'storageCapacity')::int else storage_capacity end,
      potion_strength = case when p_patch ? 'potionStrength' then p_patch->>'potionStrength' else potion_strength end,
      potion_property = case when p_patch ? 'potionProperty' then p_patch->>'potionProperty' else potion_property end,
      potion_quality = case when p_patch ? 'potionQuality' then p_patch->>'potionQuality' else potion_quality end,
      modifiers = case when p_patch ? 'modifiers' then p_patch->'modifiers' else modifiers end,
      updated_at = now()
    where id = p_item_id;
  elsif p_patch ? 'displayName' and public.normalize_item_type(v_item.item_type) = 'pet' then
    update public.inventory_items set display_name = nullif(left(trim(p_patch->>'displayName'), 80), ''), updated_at = now() where id = p_item_id;
  end if;
  select * into v_item from public.inventory_items where id = p_item_id;
  return public.inventory_item_record_to_json(v_item);
end;
$$;

drop function if exists public.drop_house_inventory_item_quantity(text, uuid, numeric);
drop function if exists public.drop_house_inventory_item_quantity(text, uuid, uuid, numeric);
create function public.drop_house_inventory_item_quantity(p_session_token text, p_item_id uuid, p_actor_character_id uuid, p_quantity numeric)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare v_profile public.profiles%rowtype; v_item public.inventory_items%rowtype; v_quantity numeric;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  select * into v_item from public.inventory_items where id = p_item_id for update;
  if v_item.id is null then raise exception 'Property item not found.'; end if;
  perform public.assert_inventory_item_control(v_profile, v_item, p_actor_character_id);
  v_quantity := public.assert_inventory_item_quantity(v_item, p_quantity);
  if v_quantity >= v_item.quantity then
    if exists (select 1 from public.inventory_items where parent_item_id = v_item.id) then raise exception 'Move every contained item before dropping this storage item.'; end if;
    delete from public.inventory_items where id = v_item.id;
    return null;
  end if;
  update public.inventory_items set quantity = quantity - v_quantity, updated_at = now() where id = v_item.id returning * into v_item;
  return public.inventory_item_record_to_json(v_item);
end;
$$;

drop function if exists public.update_mobile_home_item_state(text, uuid, jsonb);
drop function if exists public.update_mobile_home_item_state(text, uuid, uuid, jsonb);
create function public.update_mobile_home_item_state(p_session_token text, p_item_id uuid, p_actor_character_id uuid, p_patch jsonb)
returns jsonb language sql security definer set search_path = public, extensions as $$
  select public.update_house_inventory_item_state(p_session_token, p_item_id, p_actor_character_id, p_patch)
$$;
drop function if exists public.drop_mobile_home_item_quantity(text, uuid, numeric);
drop function if exists public.drop_mobile_home_item_quantity(text, uuid, uuid, numeric);
create function public.drop_mobile_home_item_quantity(p_session_token text, p_item_id uuid, p_actor_character_id uuid, p_quantity numeric)
returns jsonb language sql security definer set search_path = public, extensions as $$
  select public.drop_house_inventory_item_quantity(p_session_token, p_item_id, p_actor_character_id, p_quantity)
$$;

create or replace function public.construction_source_item_accessible(
  p_profile public.profiles,
  p_actor public.characters,
  p_item public.inventory_items
)
returns boolean
language plpgsql
stable
set search_path = public
as $$
declare
  v_property public.storage_properties%rowtype;
  v_root public.inventory_items%rowtype;
  v_carrier public.characters%rowtype;
  v_actor_city_key text;
begin
  if p_item.storage_recovery or (p_item.parent_item_id is not null
    and public.inventory_recovery_root(p_item.parent_item_id) is not null) then return false; end if;
  if p_item.character_id = p_actor.id then return true; end if;
  v_actor_city_key := coalesce(p_actor.location_city_key,
    (select city.city_key from public.cities city where lower(trim(city.name)) = lower(trim(p_actor.location_name)) limit 1),
    nullif(public.safe_slug(p_actor.location_name), ''), 'wild');

  if p_item.property_id is not null then
    select * into v_property from public.storage_properties where id = p_item.property_id;
    return v_property.owner_user_id is not distinct from p_actor.owner_user_id
      and v_property.property_kind = 'house'
      and not v_property.is_locked
      and v_property.city_key is not distinct from v_actor_city_key;
  end if;

  with recursive ancestry as (
    select item.* from public.inventory_items item where item.id = p_item.id
    union all
    select parent.* from public.inventory_items parent join ancestry child on child.parent_item_id = parent.id
  )
  select * into v_root from ancestry where parent_item_id is null order by id limit 1;
  if v_root.id is null or v_root.character_id is null then return false; end if;
  if v_root.storage_recovery or not v_root.storage_active then return false; end if;
  select * into v_carrier from public.characters where id = v_root.character_id;
  if v_carrier.owner_user_id is distinct from p_actor.owner_user_id
    or not public.characters_share_location(v_carrier, p_actor)
  then return false; end if;
  if public.portable_property_kind(v_root.item_name, v_root.item_type) = 'house' then
    return public.mobile_property_accessible(p_profile, v_root, p_actor.id);
  end if;
  return public.inventory_storage_visible_to_profile(p_profile, v_root, v_carrier);
end;
$$;

create or replace function public.accessible_crafting_items(p_character_id uuid, p_station_city_name text)
returns table(
  source_order integer, source text, id uuid, item_name text, item_type text,
  rarity public.item_rarity, quantity numeric, properties text[]
)
language sql
stable
set search_path = public
as $$
  with actor as (
    select character.*, coalesce(character.location_city_key,
      (select city.city_key from public.cities city where lower(trim(city.name)) = lower(trim(character.location_name)) limit 1),
      nullif(public.safe_slug(character.location_name), ''), 'wild') as city_key,
      coalesce((select city.city_key from public.cities city where lower(trim(city.name)) = lower(trim(p_station_city_name)) limit 1),
        nullif(public.safe_slug(p_station_city_name), ''), 'wild') as station_city_key
    from public.characters character where character.id = p_character_id
  ), available as (
    select 0 as source_order, 'inventory'::text as source, item.*
    from actor join public.inventory_items item on item.character_id = actor.id
    where item.loadout_slot is null
      and not item.storage_recovery
      and (item.parent_item_id is null or public.inventory_recovery_root(item.parent_item_id) is null)
      and not exists (
        with recursive ancestry as (
          select candidate.id, candidate.parent_item_id, candidate.item_name, candidate.item_type
          from public.inventory_items candidate where candidate.id = item.id
          union all
          select parent.id, parent.parent_item_id, parent.item_name, parent.item_type
          from public.inventory_items parent join ancestry child on child.parent_item_id = parent.id
        )
        select 1 from ancestry root
        where root.parent_item_id is null
          and public.portable_property_kind(root.item_name, root.item_type) = 'house'
      )
    union all
    select case when storage.is_main then 100 else 200 + greatest(0, storage.display_order) end,
      'house'::text, item.*
    from actor
    join public.storage_properties storage on storage.owner_user_id = actor.owner_user_id
      and storage.property_kind = 'house' and not storage.is_locked
      and storage.city_key = actor.city_key and storage.city_key = actor.station_city_key
    join public.inventory_items item on item.property_id = storage.id
    union all
    select case when mobile.storage_is_main then 100 else 200 + greatest(0, mobile.storage_display_order) end,
      'house'::text, item.*
    from actor
    join public.inventory_items mobile on mobile.parent_item_id is null
      and mobile.storage_active and not mobile.storage_recovery
      and public.portable_property_kind(mobile.item_name, mobile.item_type) = 'house'
    join public.characters carrier on carrier.id = mobile.character_id and carrier.owner_user_id = actor.owner_user_id
      and coalesce(carrier.location_city_key, nullif(public.safe_slug(carrier.location_name), ''), 'wild') = actor.city_key
      and actor.city_key = actor.station_city_key
    join lateral (
      with recursive contents as (
        select child.* from public.inventory_items child where child.parent_item_id = mobile.id
        union all select child.* from public.inventory_items child join contents parent on child.parent_item_id = parent.id
      ) select * from contents
    ) item on true
  )
  select available.source_order, available.source, available.id,
    public.normalize_item_name(available.item_name), available.item_type, available.rarity,
    available.quantity, coalesce(catalog.properties, array[]::text[])
  from available
  left join public.item_catalog catalog on catalog.item_key = public.catalog_key_for_name(public.normalize_item_name(available.item_name))
  where available.is_storage = false and public.normalize_item_type(available.item_type) <> 'pet'
$$;

create or replace function public.crafting_house_is_accessible(p_character_id uuid, p_station_city_name text)
returns boolean language sql stable set search_path = public as $$
  select exists(select 1 from public.accessible_crafting_items(p_character_id, p_station_city_name) item where item.source = 'house')
$$;

create or replace function public.house_item_quantity_by_name(p_character_id uuid, p_item_name text, p_station_city_name text)
returns numeric language sql stable set search_path = public as $$
  select coalesce(sum(item.quantity), 0)
  from public.accessible_crafting_items(p_character_id, p_station_city_name) item
  where item.source = 'house' and lower(item.item_name) = lower(public.normalize_item_name(p_item_name))
$$;

create or replace function public.consume_house_item_by_name(p_character_id uuid, p_item_name text, p_quantity numeric, p_station_city_name text)
returns void language plpgsql security definer set search_path = public as $$
declare v_needed numeric := coalesce(p_quantity, 0); v_item record; v_take numeric;
begin
  if v_needed <= 0 then return; end if;
  for v_item in
    select available.id, available.item_name, available.quantity
    from public.accessible_crafting_items(p_character_id, p_station_city_name) available
    where available.source = 'house' and lower(available.item_name) = lower(public.normalize_item_name(p_item_name))
    order by available.source_order, available.id
  loop
    exit when v_needed <= 0;
    v_take := least(v_needed, v_item.quantity);
    if v_take >= v_item.quantity then delete from public.inventory_items where id = v_item.id;
    else update public.inventory_items set quantity = quantity - v_take, updated_at = now() where id = v_item.id;
    end if;
    v_needed := v_needed - v_take;
  end loop;
  if v_needed > 0 then raise exception 'Not enough % in accessible local houses.', p_item_name; end if;
end;
$$;

create or replace function public.crafting_selection_item(p_character_id uuid, p_source text, p_item_id uuid, p_station_city_name text)
returns table(item_name text, item_type text, rarity public.item_rarity, quantity numeric, properties text[])
language sql stable set search_path = public as $$
  select item.item_name, item.item_type, item.rarity, item.quantity, item.properties
  from public.accessible_crafting_items(p_character_id, p_station_city_name) item
  where item.id = p_item_id and item.source = lower(trim(coalesce(p_source, '')))
    and public.normalize_item_type(item.item_type) <> 'potion'
$$;

create or replace function public.consume_crafting_selection(p_character_id uuid, p_source text, p_item_id uuid, p_quantity numeric, p_station_city_name text)
returns void language plpgsql security definer set search_path = public as $$
declare v_item public.inventory_items%rowtype; v_needed numeric := coalesce(p_quantity, 0);
begin
  if v_needed <= 0 then raise exception 'Quantity must be positive.'; end if;
  if not exists (
    select 1 from public.accessible_crafting_items(p_character_id, p_station_city_name) available
    where available.id = p_item_id and available.source = lower(trim(coalesce(p_source, '')))
  ) then raise exception 'Selected crafting item is not accessible.'; end if;
  select * into v_item from public.inventory_items where id = p_item_id for update;
  if v_item.id is null then raise exception 'Selected crafting item is not accessible.'; end if;
  if v_item.quantity < v_needed then raise exception 'Not enough %.', v_item.item_name; end if;
  if v_item.quantity = v_needed then delete from public.inventory_items where id = v_item.id;
  else update public.inventory_items set quantity = quantity - v_needed, updated_at = now() where id = v_item.id;
  end if;
end;
$$;

create or replace function public.brewery_available_items(p_character_id uuid, p_station_city_name text)
returns jsonb language sql stable set search_path = public as $$
  with useful as (
    select * from public.accessible_crafting_items(p_character_id, p_station_city_name) available
    where (public.normalize_item_type(available.item_type) <> 'potion' or lower(available.item_name) = 'arcane nector')
      and (lower(available.item_name) = 'arcane nector' or exists (
        select 1 from unnest(available.properties) property(name)
        where property.name in ('Catalyst', 'Stabilizer')
          or exists (select 1 from public.alchemy_potion_definitions definition where definition.property_key = property.name)
      ))
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'source', source, 'id', id, 'name', item_name, 'type', item_type,
    'rarity', rarity, 'quantity', quantity, 'properties', to_jsonb(properties),
    'catalystBonus', case when 'Catalyst' = any(properties) then public.catalyst_bonus_for_rarity(rarity) else 0 end
  ) order by source_order, item_name, id), '[]'::jsonb) from useful
$$;

create or replace function public.board_pet_at_stable(p_session_token text, p_vendor_id uuid, p_item_id uuid, p_character_id uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_profile public.profiles%rowtype;
  v_vendor public.shop_vendors%rowtype;
  v_section public.shop_sections%rowtype;
  v_character public.characters%rowtype;
  v_item public.inventory_items%rowtype;
  v_used_slots integer;
  v_wallet integer;
  v_free boolean;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  select * into v_vendor from public.shop_vendors where id = p_vendor_id;
  if v_vendor.id is null or v_vendor.blueprint_type <> 'stable' then raise exception 'Stable not found.'; end if;
  select * into v_character from public.characters where id = p_character_id;
  if v_character.id is null then raise exception 'Choose a character to board the animal.'; end if;
  perform public.assert_inventory_access(v_profile, v_character.id, false);
  if v_profile.role <> 'dm'::public.user_role and not public.character_is_in_city(v_character, v_vendor.city_key) then raise exception 'That character is not at this stable.'; end if;
  select * into v_section from public.shop_sections
  where vendor_id = v_vendor.id and section_type = 'holding' and not is_hidden
  order by display_order, section_name limit 1;
  if v_section.id is null then raise exception 'This stable needs a Holding section before animals can board.'; end if;
  select count(*)::integer into v_used_slots from public.market_products product
  where product.vendor_id = v_vendor.id and product.shop_section = v_section.section_name;
  if v_section.slot_count > 0 and v_used_slots >= v_section.slot_count then raise exception 'That stable has no open boarding slots.'; end if;

  select * into v_item from public.inventory_items where id = p_item_id for update;
  if v_item.id is null or public.normalize_item_type(v_item.item_type) <> 'pet' then raise exception 'Animal not found.'; end if;
  perform public.assert_inventory_item_control(v_profile, v_item, p_character_id);
  if public.inventory_item_owner_user_id(v_item) is distinct from v_character.owner_user_id and v_profile.role <> 'dm'::public.user_role then
    raise exception 'The boarding character must belong to the animal owner.';
  end if;

  v_free := v_profile.role = 'dm'::public.user_role or public.profile_runs_shop_vendor(v_profile, v_vendor);
  if v_vendor.boarding_fee_coin > 0 and not v_free then
    v_wallet := public.wallet_total_currency(v_character.id, 'common');
    if v_wallet < v_vendor.boarding_fee_coin then raise exception 'Not enough global currency to board this animal.'; end if;
    perform public.set_wallet_from_currency_value(v_character.id, 'common', v_wallet - v_vendor.boarding_fee_coin);
    perform public.credit_character_wallet_value(v_vendor.payout_character_id, 'common', v_vendor.boarding_fee_coin);
  end if;

  insert into public.market_products(
    vendor_id, product_key, item_name, item_display_name, description, item_type, rarity,
    price_coin, currency_system_key, stock_quantity, catalog_item_key, shop_section,
    stocked_catalog_item_id, stocked_independent,
    quantity_step, product_kind, item_is_accessory, item_is_storage, item_storage_capacity,
    item_modifiers, item_enchantment, item_rune_name, item_material, item_enhancement_count,
    item_is_two_handed, item_potion_strength, item_potion_property, item_potion_quality,
    item_spell_book_form, boarded_item_id, boarded_owner_user_id, boarded_source_character_id, boarded_at,
    is_available, display_order
  ) values (
    v_vendor.id, public.safe_slug(v_vendor.vendor_key || '-boarded-' || v_item.item_name || '-' || substring(v_item.id::text from 1 for 8)),
    v_item.item_name, v_item.display_name, v_item.item_description, 'pet', v_item.rarity,
    0, 'common', 1, public.catalog_key_for_name(v_item.item_name), v_section.section_name,
    v_item.item_catalog_id, v_item.is_independent_item,
    1, 'item', v_item.is_accessory, v_item.is_storage, v_item.storage_capacity,
    v_item.modifiers, v_item.enchantment, v_item.rune_name, v_item.material,
    v_item.enhancement_count, v_item.is_two_handed, v_item.potion_strength,
    v_item.potion_property, v_item.potion_quality, v_item.spell_book_form, v_item.id,
    public.inventory_item_owner_user_id(v_item), v_character.id, now(), true,
    coalesce((select max(display_order) + 10 from public.market_products where vendor_id = v_vendor.id), 10)
  );
  delete from public.inventory_items where id = v_item.id;
  return public.get_discovered_cities(p_session_token);
end;
$$;

create or replace function public.get_stable_boarding_options(p_session_token text, p_vendor_id uuid, p_character_id uuid)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_profile public.profiles%rowtype;
  v_vendor public.shop_vendors%rowtype;
  v_character public.characters%rowtype;
  v_section public.shop_sections%rowtype;
  v_used integer;
  v_animals jsonb;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  select * into v_vendor from public.shop_vendors where id = p_vendor_id;
  select * into v_character from public.characters where id = p_character_id;
  if v_vendor.id is null or v_vendor.blueprint_type <> 'stable' then raise exception 'Stable not found.'; end if;
  if v_character.id is null then raise exception 'Choose a character before boarding an animal.'; end if;
  perform public.assert_inventory_access(v_profile, v_character.id, false);
  if v_profile.role <> 'dm'::public.user_role and not public.character_is_in_city(v_character, v_vendor.city_key) then raise exception 'That character is not at this stable.'; end if;
  select * into v_section from public.shop_sections where vendor_id = v_vendor.id and section_type = 'holding' and not is_hidden order by display_order limit 1;
  if v_section.id is null then raise exception 'This stable needs a visible Holding section before animals can board.'; end if;
  select count(*)::integer into v_used from public.market_products where vendor_id = v_vendor.id and shop_section = v_section.section_name;
  select coalesce(jsonb_agg(jsonb_build_object(
    'itemId', item.id, 'itemName', item.item_name,
    'displayName', coalesce(nullif(item.display_name, ''), item.item_name),
    'rarity', item.rarity,
    'source', case
      when item.loadout_slot = 'active-pet' then 'active-pet'
      when public.inventory_portable_property_root(item.id) is not null then 'caged-wagon'
      else 'stable'
    end,
    'sourceLabel', case
      when item.loadout_slot = 'active-pet' then (select character.name || ' - Active Pet' from public.characters character where character.id = item.character_id)
      when public.inventory_portable_property_root(item.id) is not null then (
        select coalesce(nullif(root.display_name, ''), root.item_name)
        from public.inventory_items root where root.id = public.inventory_portable_property_root(item.id)
      )
      else property.property_name
    end
  ) order by coalesce(item.display_name, item.item_name), item.item_name), '[]'::jsonb) into v_animals
  from public.inventory_items item
  left join public.storage_properties property on property.id = item.property_id
  left join public.characters carrier on carrier.id = item.character_id
  where public.normalize_item_type(item.item_type) = 'pet'
    and coalesce(property.owner_user_id, carrier.owner_user_id) = v_character.owner_user_id
    and (
      (property.id is not null and property.property_kind = 'stable' and property.city_key = v_vendor.city_key and not property.is_locked)
      or (property.id is not null and property.property_kind = 'house' and property.city_key = v_vendor.city_key
        and not property.is_locked and public.inventory_container_property_kind(item.parent_item_id) = 'stable')
      or (carrier.id is not null and coalesce(carrier.location_city_key, nullif(public.safe_slug(carrier.location_name), ''), 'wild') = v_vendor.city_key)
    );
  return jsonb_build_object(
    'vendorId', v_vendor.id, 'vendorName', v_vendor.name,
    'boardingFeeCoin', v_vendor.boarding_fee_coin,
    'freeBoarding', v_profile.role = 'dm'::public.user_role or public.profile_runs_shop_vendor(v_profile, v_vendor),
    'holdingSection', v_section.section_name, 'slotCount', v_section.slot_count,
    'usedSlots', v_used, 'hasRoom', v_section.slot_count = 0 or v_used < v_section.slot_count,
    'animals', v_animals
  );
end;
$$;

create or replace function public.retrieve_boarded_stable_pet(p_session_token text, p_product_id uuid, p_character_id uuid default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_profile public.profiles%rowtype;
  v_product public.market_products%rowtype;
  v_vendor public.shop_vendors%rowtype;
  v_character public.characters%rowtype;
  v_destination record;
  v_location_character_id uuid;
  v_location_property_id uuid;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  select * into v_product from public.market_products where id = p_product_id for update;
  if v_product.id is null or v_product.boarded_owner_user_id is null or public.normalize_item_type(v_product.item_type) <> 'pet' then raise exception 'Boarded animal not found.'; end if;
  select * into v_vendor from public.shop_vendors where id = v_product.vendor_id;
  if v_profile.role <> 'dm'::public.user_role and not public.profile_runs_shop_vendor(v_profile, v_vendor) and v_profile.id is distinct from v_product.boarded_owner_user_id then
    raise exception 'Only the animal owner, stable keeper, or Dungeon Master can return this animal.';
  end if;
  select * into v_character from public.characters character
  where character.id = coalesce(p_character_id, v_product.boarded_source_character_id)
    and character.owner_user_id = v_product.boarded_owner_user_id;
  if v_character.id is null then
    select * into v_character from public.characters character
    where character.owner_user_id = v_product.boarded_owner_user_id and public.character_is_in_city(character, v_vendor.city_key)
    order by character.created_at, character.id limit 1;
  end if;
  if v_character.id is null then raise exception 'Choose one of the owner''s characters at this stable.'; end if;
  if not public.character_is_in_city(v_character, v_vendor.city_key) then
    raise exception 'Choose one of the owner''s characters at this stable.';
  end if;
  select * into v_destination from public.find_local_animal_destination(v_character.id);
  if v_destination.destination_slot is null then raise exception 'No local stable or Caged Wagon has room for this animal.'; end if;
  v_location_property_id := v_destination.destination_property_id;
  if v_destination.destination_parent_item_id is not null then
    select character_id, property_id into v_location_character_id, v_location_property_id
    from public.inventory_items where id = v_destination.destination_parent_item_id;
  end if;
  insert into public.inventory_items(
    id, character_id, property_id, parent_item_id, item_name, display_name, item_description,
    item_type, rarity, quantity, slot_index, is_accessory, is_storage, storage_active,
    storage_capacity, modifiers, enchantment, rune_name, material, enhancement_count,
    is_two_handed, potion_strength, potion_property, potion_quality, spell_book_form,
    item_catalog_id, is_independent_item
  ) values (
    coalesce(v_product.boarded_item_id, gen_random_uuid()), v_location_character_id, v_location_property_id,
    v_destination.destination_parent_item_id, v_product.item_name, v_product.item_display_name,
    v_product.description, 'pet', v_product.rarity, 1, v_destination.destination_slot,
    v_product.item_is_accessory, false, false, 0, v_product.item_modifiers,
    v_product.item_enchantment, v_product.item_rune_name, v_product.item_material,
    v_product.item_enhancement_count, v_product.item_is_two_handed, v_product.item_potion_strength,
    v_product.item_potion_property, v_product.item_potion_quality, v_product.item_spell_book_form,
    v_product.stocked_catalog_item_id, v_product.stocked_independent
  );
  delete from public.market_products where id = v_product.id;
  return public.get_discovered_cities(p_session_token);
end;
$$;

create or replace function public.apply_inventory_item_rune(p_session_token text, p_target_item_id uuid, p_rune_item_id uuid, p_source text default 'inventory')
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  v_profile public.profiles%rowtype;
  v_target public.inventory_items%rowtype;
  v_rune public.inventory_items%rowtype;
  v_rune_name text;
  v_owner_user_id uuid;
  v_actor_character_id uuid;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  select * into v_target from public.inventory_items where id = p_target_item_id for update;
  select * into v_rune from public.inventory_items where id = p_rune_item_id for update;
  if v_target.id is null or v_rune.id is null then raise exception 'The item or rune was not found.'; end if;
  v_owner_user_id := public.inventory_item_owner_user_id(v_target);
  if v_owner_user_id is distinct from public.inventory_item_owner_user_id(v_rune) then raise exception 'The item and rune must have the same owner.'; end if;
  v_actor_character_id := coalesce(v_target.character_id, v_rune.character_id,
    (select character.id from public.characters character
      left join public.storage_properties property on property.id = coalesce(v_target.property_id, v_rune.property_id)
      where character.owner_user_id = v_owner_user_id
        and (v_profile.role = 'dm'::public.user_role
          or coalesce(character.location_city_key, nullif(public.safe_slug(character.location_name), ''), 'wild') = property.city_key)
      order by character.created_at, character.id limit 1));
  perform public.assert_inventory_item_control(v_profile, v_target, v_actor_character_id);
  perform public.assert_inventory_item_control(v_profile, v_rune, v_actor_character_id);
  if not public.inventory_item_is_mythril(v_target.item_name, v_target.material) then raise exception 'Runes can only be applied to Mythril items.'; end if;
  if public.normalize_item_type(v_rune.item_type) <> 'rune' then raise exception 'Choose a rune item.'; end if;
  v_rune_name := regexp_replace(public.normalize_item_name(v_rune.item_name), '\s+Rune$', '', 'i');
  update public.inventory_items set rune_name = v_rune_name, updated_at = now() where id = v_target.id returning * into v_target;
  if v_rune.quantity <= 1 then delete from public.inventory_items where id = v_rune.id;
  else update public.inventory_items set quantity = quantity - 1, updated_at = now() where id = v_rune.id;
  end if;
  return public.inventory_item_record_to_json(v_target);
end;
$$;

create or replace function public.move_inventory_storage_tree_to_character(
  p_storage_item_id uuid,
  p_to_character_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_storage public.inventory_items%rowtype;
  v_target public.characters%rowtype;
  v_storage_kind text;
  v_portable_kind text;
  v_source_owner_user_id uuid;
  v_source_character_id uuid;
  v_activate boolean;
  v_slot integer;
begin
  select * into v_storage from public.inventory_items where id = p_storage_item_id for update;
  select * into v_target from public.characters where id = p_to_character_id;
  if v_storage.id is null or not v_storage.is_storage then raise exception 'Storage container is no longer available.'; end if;
  if v_target.id is null then raise exception 'Receiving character was not found.'; end if;
  if v_storage.storage_recovery then raise exception 'Temporary Storage cannot be gifted or traded.'; end if;
  if v_storage.loadout_slot is not null then raise exception 'Unequip that storage container before moving it.'; end if;

  v_source_owner_user_id := public.inventory_item_owner_user_id(v_storage);
  v_source_character_id := v_storage.character_id;
  v_storage_kind := public.additional_storage_kind(v_storage.item_name, v_storage.item_type);
  v_portable_kind := public.portable_property_kind(v_storage.item_name, v_storage.item_type);
  v_activate := v_storage_kind is not null
    and not exists (
    select 1 from public.inventory_items active
    where active.character_id = v_target.id
      and active.id <> v_storage.id
      and active.parent_item_id is null
      and active.loadout_slot is null
      and active.is_storage
      and active.storage_active and not active.storage_recovery
      and public.additional_storage_kind(active.item_name, active.item_type) = v_storage_kind
    );
  if not v_activate
    and exists (select 1 from public.inventory_items child where child.parent_item_id = v_storage.id) then
    raise exception 'That character already has active % storage. Empty this container before gifting or trading it.', v_storage.item_name;
  end if;
  v_slot := case when v_activate then 0 else public.first_free_character_slot(v_target.id) end;
  if v_slot is null then raise exception 'Receiving character inventory is full.'; end if;

  perform set_config('app.canonical_storage_move', 'on', true);
  with recursive moving as (
    select item.id from public.inventory_items item where item.id = v_storage.id
    union all
    select child.id from public.inventory_items child join moving parent on child.parent_item_id = parent.id
  )
  update public.inventory_items
  set character_id = v_target.id,
      property_id = null,
      loadout_slot = null
  where id in (select id from moving);
  update public.inventory_items
  set parent_item_id = null,
      slot_index = v_slot,
      storage_active = v_activate,
      storage_is_main = case
        when v_portable_kind is not null and v_source_owner_user_id is distinct from v_target.owner_user_id then false
        else storage_is_main
      end,
      updated_at = now()
  where id = v_storage.id;
  perform set_config('app.canonical_storage_move', 'off', true);
  perform public.ensure_character_additional_storage_activation(v_source_character_id);
  perform public.ensure_character_additional_storage_activation(v_target.id);
end;
$$;

create or replace function public.transfer_trade_inventory_item(
  p_item_id uuid,
  p_from_character_id uuid,
  p_to_character_id uuid,
  p_quantity numeric
)
returns text
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_source public.inventory_items%rowtype;
  v_target public.inventory_items%rowtype;
  v_target_character public.characters%rowtype;
  v_destination record;
  v_quantity numeric;
  v_slot integer;
  v_destination_character_id uuid;
  v_destination_property_id uuid;
  v_label text;
begin
  select * into v_source from public.inventory_items where id = p_item_id for update;
  select * into v_target_character from public.characters where id = p_to_character_id;
  if v_source.id is null or v_source.character_id is distinct from p_from_character_id
    or (p_from_character_id is null and not exists (
      select 1 from public.storage_properties s where s.id=v_source.property_id and s.property_kind='dm_inventory'
    )) then raise exception 'The item is no longer in its expected inventory.'; end if;
  if v_target_character.id is null then raise exception 'Receiving character was not found.'; end if;
  if v_source.storage_recovery or (v_source.parent_item_id is not null and public.inventory_recovery_root(v_source.parent_item_id) is not null) then
    raise exception 'Withdraw this item from Temporary Storage before gifting or trading it.';
  end if;
  if v_source.loadout_slot is not null and public.normalize_item_type(v_source.item_type) <> 'pet' then raise exception 'A trade item is currently equipped.'; end if;
  v_quantity := public.assert_inventory_item_quantity(v_source, greatest(0.5, coalesce(p_quantity, 1)));
  if v_quantity > v_source.quantity then raise exception 'A trade item quantity is no longer available.'; end if;
  v_label := public.format_item_quantity(v_quantity) || ' ' || coalesce(v_source.display_name, v_source.item_name);

  if v_source.is_storage then
    if v_quantity <> 1 or v_source.quantity <> 1 then raise exception 'Storage containers must be transferred one at a time.'; end if;
    perform public.move_inventory_storage_tree_to_character(v_source.id, v_target_character.id);
    return '1 ' || coalesce(v_source.display_name, v_source.item_name);
  end if;

  if public.normalize_item_type(v_source.item_type) = 'pet' then
    select * into v_destination from public.find_local_animal_destination(v_target_character.id);
    if v_destination.destination_slot is null then raise exception 'No local stable or Caged Wagon has room for this animal.'; end if;
    v_destination_property_id := v_destination.destination_property_id;
    if v_destination.destination_parent_item_id is not null then
      select parent.character_id, parent.property_id into v_destination_character_id, v_destination_property_id
      from public.inventory_items parent where parent.id = v_destination.destination_parent_item_id;
    end if;
    perform set_config('app.canonical_storage_move', 'on', true);
    update public.inventory_items
    set character_id = v_destination_character_id,
        property_id = v_destination_property_id,
        parent_item_id = v_destination.destination_parent_item_id,
        loadout_slot = null,
        slot_index = v_destination.destination_slot,
        updated_at = now()
    where id = v_source.id;
    perform set_config('app.canonical_storage_move', 'off', true);
    return v_label;
  end if;

  select * into v_target
  from public.inventory_items candidate
  where candidate.character_id = v_target_character.id
    and candidate.parent_item_id is null
    and candidate.loadout_slot is null
    and not (candidate.is_storage and candidate.storage_active)
    and public.inventory_items_stackable(candidate, v_source)
  order by candidate.slot_index, candidate.created_at, candidate.id
  limit 1
  for update;

  if v_target.id is not null then
    update public.inventory_items set quantity = quantity + v_quantity, updated_at = now() where id = v_target.id;
    if v_quantity = v_source.quantity then delete from public.inventory_items where id = v_source.id;
    else update public.inventory_items set quantity = quantity - v_quantity, updated_at = now() where id = v_source.id;
    end if;
    return v_label;
  end if;

  v_slot := public.first_free_character_slot(v_target_character.id);
  if v_slot is null then raise exception 'Receiving character inventory is full.'; end if;
  if v_quantity = v_source.quantity then
    update public.inventory_items
    set character_id = v_target_character.id,
        property_id = null,
        parent_item_id = null,
        loadout_slot = null,
        slot_index = v_slot,
        updated_at = now()
    where id = v_source.id;
  else
    insert into public.inventory_items (
      character_id, property_id, parent_item_id, slot_index, loadout_slot,
      item_name, display_name, item_description, item_type, rarity, quantity,
      is_accessory, is_storage, storage_active, storage_capacity, modifiers,
      enchantment, rune_name, material, enhancement_count, is_two_handed,
      potion_strength, potion_property, potion_quality, spell_book_form, book_data, item_catalog_id, is_independent_item
    ) values (
      v_target_character.id, null, null, v_slot, null,
      v_source.item_name, v_source.display_name, v_source.item_description, v_source.item_type, v_source.rarity, v_quantity,
      v_source.is_accessory, false, false, 0, v_source.modifiers,
      v_source.enchantment, v_source.rune_name, v_source.material, v_source.enhancement_count, v_source.is_two_handed,
      v_source.potion_strength, v_source.potion_property, v_source.potion_quality, v_source.spell_book_form, v_source.book_data,
      v_source.item_catalog_id, v_source.is_independent_item
    );
    update public.inventory_items set quantity = quantity - v_quantity, updated_at = now() where id = v_source.id;
  end if;
  return v_label;
end;
$$;

create or replace function public.gift_inventory_item(
  p_session_token text,
  p_item_id uuid,
  p_target_character_id uuid,
  p_quantity numeric default 1
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_source public.inventory_items%rowtype;
  v_sender public.characters%rowtype;
  v_target public.characters%rowtype;
  v_label text;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  select * into v_source from public.inventory_items where id = p_item_id;
  if v_source.id is null or v_source.character_id is null then raise exception 'Item was not found in a character inventory.'; end if;
  v_sender := public.assert_inventory_access(v_profile, v_source.character_id, false);
  select * into v_target from public.characters where id = p_target_character_id;
  if v_target.id is null or v_target.owner_user_id is null then raise exception 'Target character was not found or assigned.'; end if;
  if v_target.id = v_sender.id then raise exception 'Choose another character to gift this to.'; end if;
  if v_sender.owner_user_id is distinct from v_target.owner_user_id
    and v_profile.role <> 'dm'::public.user_role
    and not coalesce(v_target.gift_inventory_open, true)
  then
    raise exception 'This persons inventory is closed from gifting efforts and grows tired of your pranks';
  end if;
  v_label := public.transfer_trade_inventory_item(v_source.id, v_sender.id, v_target.id, p_quantity);
  perform public.notify_item_gift_recipient(v_profile, v_sender, v_target, v_label);
  return public.get_character_inventory(p_session_token, v_sender.id);
end;
$$;

create or replace function public.inventory_storage_visible_to_profile(
  p_profile public.profiles,
  p_storage public.inventory_items,
  p_owner_character public.characters
)
returns boolean language sql stable set search_path = public as $$
  select coalesce(p_storage.is_storage, false)
    and coalesce(p_storage.storage_active, false)
    and not p_storage.storage_recovery
    and p_storage.parent_item_id is null
    and p_storage.loadout_slot is null
    and (
      (public.inventory_item_is_wagon(p_storage.item_name, p_storage.item_type)
        and not public.inventory_item_is_mobile_home_storage(p_storage.item_name, p_storage.item_type)
        and not public.inventory_item_is_caged_wagon_storage(p_storage.item_name, p_storage.item_type))
      or p_profile.role = 'dm'::public.user_role
      or p_owner_character.owner_user_id is not distinct from p_profile.id
    )
$$;

-- Shared wagon storage remains available to characters at the same location,
-- but Wagon Homes and Caged Wagons are canonical private properties and never
-- pass through the shared-wagon API.
create or replace function public.get_location_wagon_storage(
  p_session_token text,
  p_character_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_character public.characters%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  v_character := public.assert_inventory_access(v_profile, p_character_id, false);

  return jsonb_build_object(
    'wagons', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'wagon', public.inventory_item_record_to_json(wagon),
        'ownerCharacterId', owner_character.id,
        'ownerName', owner_character.name,
        'ownerUserId', owner_character.owner_user_id,
        'locationName', owner_character.location_name,
        'canManage', v_profile.role = 'dm'::public.user_role or owner_character.owner_user_id is not distinct from v_profile.id
      ) order by owner_character.name, wagon.item_name, wagon.id), '[]'::jsonb)
      from public.inventory_items wagon
      join public.characters owner_character on owner_character.id = wagon.character_id
      where wagon.parent_item_id is null
        and wagon.loadout_slot is null
        and public.inventory_item_is_wagon(wagon.item_name, wagon.item_type)
        and public.portable_property_kind(wagon.item_name, wagon.item_type) is null
        and public.inventory_storage_visible_to_profile(v_profile, wagon, owner_character)
        and public.characters_share_location(owner_character, v_character)
    ),
    'items', (
      select coalesce(jsonb_agg(public.inventory_item_record_to_json(child)
        order by child.parent_item_id, child.slot_index, child.item_name, child.id), '[]'::jsonb)
      from public.inventory_items child
      join public.inventory_items wagon on wagon.id = child.parent_item_id
      join public.characters owner_character on owner_character.id = wagon.character_id
      where public.inventory_item_is_wagon(wagon.item_name, wagon.item_type)
        and public.portable_property_kind(wagon.item_name, wagon.item_type) is null
        and public.inventory_storage_visible_to_profile(v_profile, wagon, owner_character)
        and public.characters_share_location(owner_character, v_character)
    ),
    'activity', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', recent.id,
        'wagonId', recent.wagon_item_id,
        'actorCharacterId', recent.actor_character_id,
        'actorName', recent.actor_name,
        'action', recent.action,
        'itemName', recent.item_name,
        'quantity', recent.quantity,
        'createdAt', recent.created_at
      ) order by recent.created_at desc), '[]'::jsonb)
      from (
        select log_entry.*
        from public.wagon_activity_log log_entry
        join public.inventory_items wagon on wagon.id = log_entry.wagon_item_id
        join public.characters owner_character on owner_character.id = wagon.character_id
        where public.inventory_item_is_wagon(wagon.item_name, wagon.item_type)
          and public.portable_property_kind(wagon.item_name, wagon.item_type) is null
          and public.inventory_storage_visible_to_profile(v_profile, wagon, owner_character)
          and public.characters_share_location(owner_character, v_character)
        order by log_entry.created_at desc
        limit 30
      ) recent
    )
  );
end;
$$;

create or replace function public.move_inventory_item_to_wagon(
  p_session_token text,
  p_actor_character_id uuid,
  p_item_id uuid,
  p_wagon_id uuid,
  p_slot_index integer
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_actor public.characters%rowtype;
  v_wagon public.inventory_items%rowtype;
  v_wagon_owner public.characters%rowtype;
  v_item public.inventory_items%rowtype;
  v_target public.inventory_items%rowtype;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  v_actor := public.assert_inventory_access(v_profile, p_actor_character_id, false);

  select * into v_item from public.inventory_items where id = p_item_id for update;
  if v_item.id is null or v_item.character_id is distinct from v_actor.id then
    raise exception 'You can only store this character''s carried items.';
  end if;
  if v_item.loadout_slot is not null then raise exception 'Remove that item from the active loadout first.'; end if;
  if public.normalize_item_type(v_item.item_type) = 'pet' then raise exception 'Animals require a stable or Caged Wagon.'; end if;
  if public.portable_property_kind(v_item.item_name, v_item.item_type) is not null then
    raise exception 'Wagon Homes and Caged Wagons cannot be nested inside shared wagons.';
  end if;
  if v_item.is_storage and exists (select 1 from public.inventory_items child where child.parent_item_id = v_item.id) then
    raise exception 'Empty this storage item before placing it in a shared wagon.';
  end if;

  select * into v_wagon from public.inventory_items where id = p_wagon_id for update;
  if v_wagon.id is null
    or not public.inventory_item_is_wagon(v_wagon.item_name, v_wagon.item_type)
    or public.portable_property_kind(v_wagon.item_name, v_wagon.item_type) is not null
  then raise exception 'Shared wagon storage was not found.'; end if;
  select * into v_wagon_owner from public.characters where id = v_wagon.character_id;
  if v_wagon_owner.id is null or not public.characters_share_location(v_wagon_owner, v_actor) then
    raise exception 'That wagon is not in this character''s location.';
  end if;
  if not public.inventory_storage_visible_to_profile(v_profile, v_wagon, v_wagon_owner) then
    raise exception 'You cannot use that wagon.';
  end if;

  perform public.assert_inventory_item_placement(v_item.id, v_item.item_name, v_item.item_type,
    v_wagon.character_id, null, v_wagon.id, p_slot_index, null);
  select * into v_target from public.inventory_items target
  where target.parent_item_id = v_wagon.id and target.slot_index = p_slot_index
    and target.loadout_slot is null and target.id <> v_item.id
  for update;
  if v_target.id is not null then
    if not public.inventory_items_stackable(v_target, v_item) then raise exception 'That wagon slot is occupied.'; end if;
    update public.inventory_items set quantity = quantity + v_item.quantity, updated_at = now() where id = v_target.id;
    delete from public.inventory_items where id = v_item.id;
  else
    perform set_config('app.canonical_storage_move', 'on', true);
    update public.inventory_items set character_id = v_wagon.character_id, property_id = null,
      parent_item_id = v_wagon.id, slot_index = p_slot_index, loadout_slot = null,
      storage_active = false, updated_at = now()
    where id = v_item.id;
    perform set_config('app.canonical_storage_move', 'off', true);
    perform public.ensure_character_additional_storage_activation(v_actor.id);
  end if;
  insert into public.wagon_activity_log(wagon_item_id, actor_character_id, actor_name, action, item_name, quantity)
  values (v_wagon.id, v_actor.id, v_actor.name, 'stored', v_item.item_name, v_item.quantity);
  return public.get_location_wagon_storage(p_session_token, p_actor_character_id);
end;
$$;

create or replace function public.move_wagon_item_to_inventory(
  p_session_token text,
  p_actor_character_id uuid,
  p_item_id uuid,
  p_parent_item_id uuid default null,
  p_slot_index integer default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_actor public.characters%rowtype;
  v_wagon public.inventory_items%rowtype;
  v_wagon_owner public.characters%rowtype;
  v_item public.inventory_items%rowtype;
  v_target public.inventory_items%rowtype;
  v_slot integer;
  v_capacity integer;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  v_actor := public.assert_inventory_access(v_profile, p_actor_character_id, false);

  select * into v_item from public.inventory_items where id = p_item_id for update;
  if v_item.id is null or v_item.parent_item_id is null then raise exception 'Shared wagon item not found.'; end if;
  select * into v_wagon from public.inventory_items where id = v_item.parent_item_id for update;
  if v_wagon.id is null
    or not public.inventory_item_is_wagon(v_wagon.item_name, v_wagon.item_type)
    or public.portable_property_kind(v_wagon.item_name, v_wagon.item_type) is not null
  then raise exception 'Shared wagon storage was not found.'; end if;
  select * into v_wagon_owner from public.characters where id = v_wagon.character_id;
  if v_wagon_owner.id is null or not public.characters_share_location(v_wagon_owner, v_actor) then
    raise exception 'That wagon is not in this character''s location.';
  end if;
  if not public.inventory_storage_visible_to_profile(v_profile, v_wagon, v_wagon_owner) then
    raise exception 'You cannot use that wagon.';
  end if;

  v_capacity := public.assert_inventory_slot_capacity(v_actor, p_parent_item_id, coalesce(p_slot_index, 0));
  v_slot := p_slot_index;
  if v_slot is null then v_slot := public.find_first_free_inventory_slot(v_actor.id, p_parent_item_id, v_capacity); end if;
  if v_slot is null then raise exception 'No open inventory slot.'; end if;
  perform public.assert_inventory_item_placement(v_item.id, v_item.item_name, v_item.item_type,
    v_actor.id, null, p_parent_item_id, v_slot, null);
  select * into v_target from public.inventory_items target
  where target.character_id = v_actor.id
    and target.parent_item_id is not distinct from p_parent_item_id
    and target.slot_index = v_slot and target.loadout_slot is null
    and not (p_parent_item_id is null and target.is_storage and target.storage_active)
  for update;
  if v_target.id is not null then
    if not public.inventory_items_stackable(v_target, v_item) then raise exception 'That inventory slot is occupied.'; end if;
    update public.inventory_items set quantity = quantity + v_item.quantity, updated_at = now() where id = v_target.id;
    delete from public.inventory_items where id = v_item.id;
  else
    perform set_config('app.canonical_storage_move', 'on', true);
    update public.inventory_items set character_id = v_actor.id, property_id = null,
      parent_item_id = p_parent_item_id, slot_index = v_slot, loadout_slot = null,
      storage_active = false, updated_at = now()
    where id = v_item.id;
    perform set_config('app.canonical_storage_move', 'off', true);
    perform public.ensure_character_additional_storage_activation(v_actor.id);
  end if;
  insert into public.wagon_activity_log(wagon_item_id, actor_character_id, actor_name, action, item_name, quantity)
  values (v_wagon.id, v_actor.id, v_actor.name, 'taken', v_item.item_name, v_item.quantity);
  return public.get_character_inventory(p_session_token, p_actor_character_id);
end;
$$;

-- Final repair catches invalid historical items that were nested inside old containers.
do $$
declare
  v_item public.inventory_items%rowtype;
  v_destination public.storage_properties%rowtype;
  v_source_property public.storage_properties%rowtype;
  v_source_character public.characters%rowtype;
  v_owner_user_id uuid;
  v_city_key text;
  v_needed_kind text;
  v_slot integer;
begin
  perform set_config('app.canonical_storage_move', 'on', true);
  for v_item in
    select item.* from public.inventory_items item
    left join public.storage_properties property on property.id = item.property_id
    where (
      public.normalize_item_type(item.item_type) = 'pet'
      and item.loadout_slot is null
      and not (
        (item.parent_item_id is null and property.property_kind = 'stable')
        or (item.parent_item_id is not null and public.inventory_container_property_kind(item.parent_item_id) = 'stable')
      )
    ) or (
      public.normalize_item_type(item.item_type) <> 'pet'
      and (
        (item.parent_item_id is null and property.property_kind = 'stable')
        or (item.parent_item_id is not null and public.inventory_container_property_kind(item.parent_item_id) = 'stable')
      )
    ) or (
      public.portable_property_kind(item.item_name, item.item_type) is not null
      and item.parent_item_id is not null
    )
    order by item.created_at, item.id
  loop
    v_needed_kind := case when public.normalize_item_type(v_item.item_type) = 'pet' then 'stable' else 'house' end;
    if v_item.property_id is not null then
      select * into v_source_property from public.storage_properties where id = v_item.property_id;
      v_owner_user_id := v_source_property.owner_user_id;
      v_city_key := v_source_property.city_key;
    else
      select * into v_source_character from public.characters where id = v_item.character_id;
      v_owner_user_id := v_source_character.owner_user_id;
      v_city_key := coalesce(v_source_character.location_city_key,
        (select city.city_key from public.cities city where lower(trim(city.name)) = lower(trim(v_source_character.location_name)) limit 1),
        nullif(public.safe_slug(v_source_character.location_name), ''), 'wild');
    end if;
    if v_owner_user_id is null then raise exception 'Cannot preserve invalid item % because it has no owner.', v_item.id; end if;
    v_destination.id := null;
    select storage.* into v_destination from public.storage_properties storage
    where storage.owner_user_id = v_owner_user_id and storage.city_key = v_city_key and storage.property_kind = v_needed_kind
    order by storage.is_main desc, storage.display_order, storage.created_at, storage.id limit 1;
    if v_destination.id is null then
      insert into public.storage_properties(owner_user_id, property_kind, city_key, property_name, capacity, display_order, is_main)
      values(v_owner_user_id, v_needed_kind, v_city_key,
        case when v_needed_kind = 'stable' then 'Recovered Stable' else 'Recovered House' end, 1,
        coalesce((select max(display_order) + 10 from public.storage_properties where owner_user_id = v_owner_user_id), 0),
        v_needed_kind = 'house' and not exists(select 1 from public.storage_properties where owner_user_id = v_owner_user_id and property_kind = 'house' and is_main))
      returning * into v_destination;
    end if;
    v_slot := public.first_free_property_slot(v_destination.id);
    if v_slot is null then
      v_slot := v_destination.capacity;
      update public.storage_properties set capacity = capacity + 1 where id = v_destination.id returning * into v_destination;
    end if;
    update public.inventory_items set parent_item_id = null, loadout_slot = null,
      slot_index = 2147483646, storage_active = false where id = v_item.id;
    with recursive tree as (
      select item.id from public.inventory_items item where item.id = v_item.id
      union all select child.id from public.inventory_items child join tree parent on child.parent_item_id = parent.id
    ) update public.inventory_items set character_id = null, property_id = v_destination.id where id in (select id from tree);
    update public.inventory_items set slot_index = v_slot where id = v_item.id;
  end loop;
  perform set_config('app.canonical_storage_move', 'off', true);

  for v_item in select * from public.inventory_items order by created_at, id loop
    begin
      perform public.assert_inventory_item_placement(v_item.id, v_item.item_name, v_item.item_type,
        v_item.character_id, v_item.property_id, v_item.parent_item_id, v_item.slot_index, v_item.loadout_slot);
    exception when others then
      raise exception 'Canonical storage validation failed for item % (%): %', v_item.id, v_item.item_name, sqlerrm;
    end;
  end loop;

  if exists (
    select 1 from public.inventory_items item
    where item.storage_active and (
      item.character_id is null
      or item.property_id is not null
      or item.parent_item_id is not null
      or item.loadout_slot is not null
      or not item.is_storage
      or public.additional_storage_kind(item.item_name, item.item_type) is null
    )
  ) then
    raise exception 'Canonical storage validation failed: active additional storage has an invalid location or type.';
  end if;

  if exists (
    select 1
    from public.inventory_items item
    where item.character_id is not null
      and item.parent_item_id is null
      and item.loadout_slot is null
      and item.is_storage
      and not item.storage_recovery
      and public.additional_storage_kind(item.item_name, item.item_type) is not null
    group by item.character_id, public.additional_storage_kind(item.item_name, item.item_type)
    having count(*) filter (where item.storage_active) <> 1
  ) then
    raise exception 'Canonical storage validation failed: each owned additional-storage kind must have exactly one active copy.';
  end if;
end;
$$;

drop trigger if exists app_live_storage_properties on public.storage_properties;
create trigger app_live_storage_properties
after insert or update or delete on public.storage_properties
for each row execute function public.touch_app_live_update_trigger('house,inventory,cities');

grant execute on function public.get_player_homes(text, uuid, uuid, text, uuid) to anon, authenticated;
grant execute on function public.reorder_player_homes(text, uuid, uuid, jsonb) to anon, authenticated;
grant execute on function public.save_player_home(text, uuid, uuid, text, uuid, jsonb) to anon, authenticated;
grant execute on function public.delete_player_home(text, uuid, uuid, text, uuid) to anon, authenticated;
grant execute on function public.add_home_inventory_item(text, uuid, uuid, uuid, uuid, integer, text, text, text, numeric, boolean, integer, jsonb, text, text, integer, boolean, text, text, text, text, boolean) to anon, authenticated;
grant execute on function public.add_mobile_home_inventory_item(text, uuid, uuid, uuid, integer, text, text, text, numeric, boolean, integer, jsonb, text, text, integer, boolean, text, text, text, text, boolean) to anon, authenticated;
grant execute on function public.move_inventory_item_to_home(text, uuid, uuid, uuid, text, integer, uuid) to anon, authenticated;
grant execute on function public.move_home_item_to_inventory(text, uuid, uuid, uuid) to anon, authenticated;
grant execute on function public.move_item_between_homes(text, uuid, uuid, uuid, text, uuid, text, integer, uuid) to anon, authenticated;
grant execute on function public.update_house_inventory_item_state(text, uuid, uuid, jsonb) to anon, authenticated;
grant execute on function public.drop_house_inventory_item_quantity(text, uuid, uuid, numeric) to anon, authenticated;
grant execute on function public.update_mobile_home_item_state(text, uuid, uuid, jsonb) to anon, authenticated;
grant execute on function public.drop_mobile_home_item_quantity(text, uuid, uuid, numeric) to anon, authenticated;
revoke execute on function public.place_pet_item_in_stable_for_character(uuid, text, text, text, public.item_rarity, numeric, boolean, jsonb, text, text, text, integer, boolean) from public, anon, authenticated;
revoke execute on function public.place_pet_item_for_character(uuid, text, text, text, public.item_rarity, numeric, boolean, jsonb, text, text, text, integer, boolean) from public, anon, authenticated;
grant execute on function public.accessible_crafting_items(uuid, text) to anon, authenticated;
grant execute on function public.crafting_house_is_accessible(uuid, text) to anon, authenticated;
grant execute on function public.house_item_quantity_by_name(uuid, text, text) to anon, authenticated;
revoke execute on function public.consume_house_item_by_name(uuid, text, numeric, text) from public, anon, authenticated;
grant execute on function public.crafting_selection_item(uuid, text, uuid, text) to anon, authenticated;
revoke execute on function public.consume_crafting_selection(uuid, text, uuid, numeric, text) from public, anon, authenticated;
grant execute on function public.brewery_available_items(uuid, text) to anon, authenticated;
grant execute on function public.board_pet_at_stable(text, uuid, uuid, uuid) to anon, authenticated;
grant execute on function public.get_stable_boarding_options(text, uuid, uuid) to anon, authenticated;
grant execute on function public.retrieve_boarded_stable_pet(text, uuid, uuid) to anon, authenticated;
grant execute on function public.apply_inventory_item_rune(text, uuid, uuid, text) to anon, authenticated;

-- Internal mutation helpers are intentionally unavailable through PostgREST.
-- Only token-authenticated public RPCs above may invoke them.
revoke execute on function public.portable_property_kind(text, text) from public, anon, authenticated;
revoke execute on function public.inventory_container_property_kind(uuid) from public, anon, authenticated;
revoke execute on function public.ensure_character_additional_storage_activation(uuid) from public, anon, authenticated;
revoke execute on function public.move_inventory_item_instance(public.profiles, uuid, uuid, uuid, uuid, uuid, integer, text) from public, anon, authenticated;
revoke execute on function public.inventory_portable_property_root(uuid) from public, anon, authenticated;
revoke execute on function public.storage_property_accessible(public.profiles, public.storage_properties, uuid) from public, anon, authenticated;
revoke execute on function public.assert_storage_property_access(public.profiles, uuid, uuid) from public, anon, authenticated;
revoke execute on function public.inventory_item_owner_user_id(public.inventory_items) from public, anon, authenticated;
revoke execute on function public.assert_inventory_item_control(public.profiles, public.inventory_items, uuid) from public, anon, authenticated;
revoke execute on function public.update_inventory_item_state_impl(text, uuid, jsonb) from public, anon, authenticated;
revoke execute on function public.move_inventory_storage_tree_to_character(uuid, uuid) from public, anon, authenticated;
revoke execute on function public.transfer_trade_inventory_item(uuid, uuid, uuid, numeric) from public, anon, authenticated;
revoke execute on function public.find_local_animal_destination(uuid) from public, anon, authenticated;
revoke execute on function public.place_pet_item_in_stable_for_character(uuid, text, text, text, public.item_rarity, numeric, boolean, jsonb, text, text, text, integer, boolean) from public, anon, authenticated;
revoke execute on function public.place_pet_item_for_character(uuid, text, text, text, public.item_rarity, numeric, boolean, jsonb, text, text, text, integer, boolean) from public, anon, authenticated;
revoke execute on function public.accessible_crafting_items(uuid, text) from public, anon, authenticated;
revoke execute on function public.crafting_house_is_accessible(uuid, text) from public, anon, authenticated;
revoke execute on function public.house_item_quantity_by_name(uuid, text, text) from public, anon, authenticated;
revoke execute on function public.consume_house_item_by_name(uuid, text, numeric, text) from public, anon, authenticated;
revoke execute on function public.crafting_selection_item(uuid, text, uuid, text) from public, anon, authenticated;
revoke execute on function public.consume_crafting_selection(uuid, text, uuid, numeric, text) from public, anon, authenticated;
revoke execute on function public.brewery_available_items(uuid, text) from public, anon, authenticated;
revoke execute on function public.construction_source_item_accessible(public.profiles, public.characters, public.inventory_items) from public, anon, authenticated;

-- ============================================================
-- Velmora Trading Post
-- Listings and offers remain non-reserving until one offer is accepted. The
-- acceptance RPC locks and revalidates every involved row before moving value.

alter table public.shop_vendors
  drop constraint if exists shop_vendors_blueprint_type_check,
  add constraint shop_vendors_blueprint_type_check check (
    blueprint_type in ('market', 'blacksmith', 'armory', 'brewery', 'spell_registrar', 'library', 'stable', 'trading_post')
  );

create table if not exists public.trading_post_listings (
  id uuid primary key default gen_random_uuid(),
  vendor_id uuid not null references public.shop_vendors(id) on delete cascade,
  seller_user_id uuid not null references public.profiles(id) on delete cascade,
  seller_character_id uuid not null references public.characters(id) on delete cascade,
  listed_item_id uuid references public.inventory_items(id) on delete set null,
  item_snapshot jsonb not null check (jsonb_typeof(item_snapshot) = 'object'),
  quantity numeric(12,1) not null check (quantity > 0),
  status text not null default 'pending_approval' check (status in ('pending_approval', 'active', 'declined', 'withdrawn', 'completed', 'removed')),
  review_note text not null default '',
  reviewed_by_user_id uuid references public.profiles(id) on delete set null,
  approved_at timestamptz,
  closed_at timestamptz,
  completed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.trading_post_offers (
  id uuid primary key default gen_random_uuid(),
  listing_id uuid not null references public.trading_post_listings(id) on delete cascade,
  offerer_user_id uuid not null references public.profiles(id) on delete cascade,
  offerer_character_id uuid not null references public.characters(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'accepted', 'declined', 'cancelled', 'unavailable')),
  message text not null default '',
  resolved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.trading_post_offer_items (
  id uuid primary key default gen_random_uuid(),
  offer_id uuid not null references public.trading_post_offers(id) on delete cascade,
  inventory_item_id uuid references public.inventory_items(id) on delete set null,
  item_snapshot jsonb not null check (jsonb_typeof(item_snapshot) = 'object'),
  quantity numeric(12,1) not null check (quantity > 0),
  created_at timestamptz not null default now()
);

create table if not exists public.trading_post_offer_currency (
  offer_id uuid not null references public.trading_post_offers(id) on delete cascade,
  currency_unit_id uuid not null references public.currency_units(id) on delete restrict,
  amount integer not null check (amount > 0),
  created_at timestamptz not null default now(),
  primary key (offer_id, currency_unit_id)
);

create unique index if not exists trading_post_open_item_listing_unique
  on public.trading_post_listings(listed_item_id)
  where listed_item_id is not null and status in ('pending_approval', 'active');
create index if not exists trading_post_listings_vendor_status_idx
  on public.trading_post_listings(vendor_id, status, created_at desc);
create index if not exists trading_post_listings_seller_idx
  on public.trading_post_listings(seller_user_id, created_at desc);
create unique index if not exists trading_post_pending_offer_character_unique
  on public.trading_post_offers(listing_id, offerer_character_id)
  where status = 'pending';
create index if not exists trading_post_offers_listing_idx
  on public.trading_post_offers(listing_id, status, created_at desc);
create index if not exists trading_post_offers_offerer_idx
  on public.trading_post_offers(offerer_user_id, created_at desc);
create unique index if not exists trading_post_offer_item_unique
  on public.trading_post_offer_items(offer_id, inventory_item_id)
  where inventory_item_id is not null;

alter table public.trading_post_listings enable row level security;
alter table public.trading_post_offers enable row level security;
alter table public.trading_post_offer_items enable row level security;
alter table public.trading_post_offer_currency enable row level security;
revoke all on public.trading_post_listings from anon, authenticated;
revoke all on public.trading_post_offers from anon, authenticated;
revoke all on public.trading_post_offer_items from anon, authenticated;
revoke all on public.trading_post_offer_currency from anon, authenticated;

drop trigger if exists trading_post_listings_touch_updated_at on public.trading_post_listings;
create trigger trading_post_listings_touch_updated_at before update on public.trading_post_listings
for each row execute function public.touch_updated_at();
drop trigger if exists trading_post_offers_touch_updated_at on public.trading_post_offers;
create trigger trading_post_offers_touch_updated_at before update on public.trading_post_offers
for each row execute function public.touch_updated_at();

drop trigger if exists app_live_trading_post_listings on public.trading_post_listings;
create trigger app_live_trading_post_listings after insert or update or delete on public.trading_post_listings
for each row execute function public.touch_app_live_update_trigger('trading-post,cities,notifications');
drop trigger if exists app_live_trading_post_offers on public.trading_post_offers;
create trigger app_live_trading_post_offers after insert or update or delete on public.trading_post_offers
for each row execute function public.touch_app_live_update_trigger('trading-post,notifications');
drop trigger if exists app_live_trading_post_offer_items on public.trading_post_offer_items;
create trigger app_live_trading_post_offer_items after insert or update or delete on public.trading_post_offer_items
for each row execute function public.touch_app_live_update_trigger('trading-post,inventory');
drop trigger if exists app_live_trading_post_offer_currency on public.trading_post_offer_currency;
create trigger app_live_trading_post_offer_currency after insert or update or delete on public.trading_post_offer_currency
for each row execute function public.touch_app_live_update_trigger('trading-post,wallet');

do $$
declare
  v_city_key text;
begin
  select city.city_key into v_city_key
  from public.cities city
  where city.city_key in ('velmora', 'the-ruined-city', 'ruined-city')
     or lower(city.name) = 'velmora'
     or lower(city.name) like '%velmora%'
  order by case
    when city.city_key = 'velmora' then 0
    when lower(city.name) = 'velmora' then 1
    when lower(city.name) like '%velmora%' then 2
    when city.city_key = 'the-ruined-city' then 3
    else 4
  end
  limit 1;

  if v_city_key is not null then
    insert into public.shop_vendors (
      city_key, vendor_key, name, npc_name, facility, category,
      blueprint_type, is_custom, is_hidden, display_order
    )
    values (
      v_city_key, 'velmora-trading-post', 'Trading Post', 'Unassigned Shopkeeper',
      'Trading Post', 'Player Exchange', 'trading_post', true, false,
      coalesce((select max(display_order) + 10 from public.shop_vendors where city_key = v_city_key), 10)
    )
    on conflict (vendor_key) do nothing;
  end if;
end;
$$;

create or replace function public.trading_post_item_snapshot(
  p_item public.inventory_items,
  p_quantity numeric
)
returns jsonb
language sql
stable
set search_path = public
as $$
  select jsonb_build_object(
    'itemId', p_item.id,
    'name', coalesce(c.item_name, p_item.item_name),
    'displayName', coalesce(p_item.display_name, ''),
    'description', coalesce(nullif(p_item.item_description, ''), c.notes, ''),
    'type', p_item.item_type,
    'rarity', coalesce(c.rarity, p_item.rarity),
    'quantity', p_quantity,
    'modifiers', public.inventory_item_effective_modifiers(p_item),
    'effects', public.inventory_equipment_effects(p_item),
    'abilities', coalesce(c.default_modifiers->'abilities','[]'::jsonb) || coalesce(p_item.modifiers->'abilities','[]'::jsonb),
    'enchantment', p_item.enchantment,
    'runeName', p_item.rune_name,
    'material', p_item.material,
    'enhancementCount', p_item.enhancement_count,
    'isAccessory', p_item.is_accessory,
    'isTwoHanded', p_item.is_two_handed,
    'potionStrength', p_item.potion_strength,
    'potionProperty', p_item.potion_property,
    'potionQuality', p_item.potion_quality,
    'spellBookForm', p_item.spell_book_form
  )
  from (select 1) anchor
  left join public.item_catalog c on c.id = p_item.item_catalog_id
$$;

create or replace function public.trading_post_listing_record_to_json(
  p_listing public.trading_post_listings
)
returns jsonb
language sql
stable
set search_path = public
as $$
  select jsonb_build_object(
    'id', p_listing.id,
    'vendorId', p_listing.vendor_id,
    'sellerUserId', p_listing.seller_user_id,
    'sellerCharacterId', p_listing.seller_character_id,
    'sellerPlayerName', coalesce((select profile.display_name from public.profiles profile where profile.id = p_listing.seller_user_id), 'Unknown Player'),
    'sellerCharacterName', coalesce((select character.name from public.characters character where character.id = p_listing.seller_character_id), 'Unknown Character'),
    'item', p_listing.item_snapshot || jsonb_build_object('itemId', p_listing.listed_item_id, 'quantity', p_listing.quantity),
    'quantity', p_listing.quantity,
    'status', p_listing.status,
    'reviewNote', p_listing.review_note,
    'reviewedByName', coalesce((select profile.display_name from public.profiles profile where profile.id = p_listing.reviewed_by_user_id), ''),
    'offerCount', (select count(*) from public.trading_post_offers offer where offer.listing_id = p_listing.id and offer.status = 'pending'),
    'createdAt', p_listing.created_at,
    'approvedAt', p_listing.approved_at,
    'closedAt', p_listing.closed_at,
    'completedAt', p_listing.completed_at
  )
$$;

create or replace function public.trading_post_offer_record_to_json(
  p_offer public.trading_post_offers
)
returns jsonb
language sql
stable
set search_path = public
as $$
  select jsonb_build_object(
    'id', p_offer.id,
    'listingId', p_offer.listing_id,
    'offererUserId', p_offer.offerer_user_id,
    'offererCharacterId', p_offer.offerer_character_id,
    'offererPlayerName', coalesce((select profile.display_name from public.profiles profile where profile.id = p_offer.offerer_user_id), 'Unknown Player'),
    'offererCharacterName', coalesce((select character.name from public.characters character where character.id = p_offer.offerer_character_id), 'Unknown Character'),
    'status', p_offer.status,
    'message', p_offer.message,
    'items', (
      select coalesce(jsonb_agg(item.item_snapshot || jsonb_build_object(
        'itemId', item.inventory_item_id,
        'quantity', item.quantity
      ) order by item.created_at, item.id), '[]'::jsonb)
      from public.trading_post_offer_items item
      where item.offer_id = p_offer.id
    ),
    'currency', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'unitId', unit.id,
        'systemKey', unit.currency_system_key,
        'key', unit.unit_key,
        'name', unit.name,
        'symbol', unit.symbol,
        'order', unit.unit_order,
        'amount', currency.amount
      ) order by unit.unit_order), '[]'::jsonb)
      from public.trading_post_offer_currency currency
      join public.currency_units unit on unit.id = currency.currency_unit_id
      where currency.offer_id = p_offer.id
    ),
    'listing', public.trading_post_listing_record_to_json((
      select listing from public.trading_post_listings listing where listing.id = p_offer.listing_id
    )),
    'createdAt', p_offer.created_at,
    'resolvedAt', p_offer.resolved_at
  )
$$;

create or replace function public.create_trading_post_notification(
  p_recipient_user_id uuid,
  p_title text,
  p_body text,
  p_source_type text,
  p_source_id uuid,
  p_location_name text default ''
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_recipient_user_id is null then return; end if;
  insert into public.campaign_notifications (
    recipient_user_id, title, body, notice_kind, source_type, source_id, location_name
  ) values (
    p_recipient_user_id, p_title, p_body, 'trade', p_source_type, p_source_id, coalesce(p_location_name, '')
  );
end;
$$;

create or replace function public.get_trading_post(
  p_session_token text,
  p_vendor_id uuid,
  p_character_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_vendor public.shop_vendors%rowtype;
  v_character public.characters%rowtype;
  v_can_manage boolean := false;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  select * into v_vendor from public.shop_vendors where id = p_vendor_id;
  if v_vendor.id is null or v_vendor.blueprint_type <> 'trading_post' then raise exception 'Trading Post not found.'; end if;
  v_can_manage := v_profile.role = 'dm'::public.user_role or public.profile_runs_shop_vendor(v_profile, v_vendor);

  if p_character_id is not null then
    v_character := public.assert_inventory_access(v_profile, p_character_id, false);
  else
    select character.* into v_character
    from public.characters character
    where character.owner_user_id = v_profile.id or v_profile.role = 'dm'::public.user_role
    order by case when character.owner_user_id = v_profile.id then 0 else 1 end, character.name
    limit 1;
  end if;
  if v_character.id is not null then
    perform public.ensure_dm_testing_wallet(v_character.id);
    perform public.ensure_character_additional_storage_activation(v_character.id);
  end if;

  return jsonb_build_object(
    'vendor', jsonb_build_object(
      'id', v_vendor.id,
      'name', v_vendor.name,
      'cityKey', v_vendor.city_key,
      'shopkeeperName', coalesce((select character.name from public.characters character where character.id = v_vendor.payout_character_id), nullif(v_vendor.npc_name, ''), 'Unassigned Shopkeeper'),
      'canManage', v_can_manage
    ),
    'characters', (
      select coalesce(jsonb_agg(public.character_record_to_json(character) order by character.name), '[]'::jsonb)
      from public.characters character
      where character.owner_user_id = v_profile.id or v_profile.role = 'dm'::public.user_role
    ),
    'selectedCharacterId', v_character.id,
    'inventory', case when v_character.id is null then '[]'::jsonb else (
      select coalesce(jsonb_agg(public.inventory_item_record_to_json(item) order by item.slot_index, item.item_name, item.id), '[]'::jsonb)
      from public.inventory_items item
      where item.character_id = v_character.id
        and item.property_id is null
        and item.loadout_slot is null
        and public.normalize_item_type(item.item_type) <> 'pet'
        and (item.parent_item_id is null or public.inventory_portable_property_root(item.id) is null)
    ) end,
    'wallet', case when v_character.id is null then '[]'::jsonb else (
      select coalesce(jsonb_agg(jsonb_build_object(
        'unit', jsonb_build_object(
          'id', unit.id, 'systemKey', unit.currency_system_key, 'key', unit.unit_key,
          'name', unit.name, 'symbol', unit.symbol, 'order', unit.unit_order
        ),
        'amount', coalesce(balance.amount, 0)
      ) order by unit.unit_order), '[]'::jsonb)
      from public.currency_units unit
      left join public.character_wallet_balances balance
        on balance.currency_unit_id = unit.id and balance.character_id = v_character.id
      where unit.currency_system_key = 'common'
    ) end,
    'activeListings', (
      select coalesce(jsonb_agg(public.trading_post_listing_record_to_json(listing) order by listing.approved_at desc, listing.created_at desc), '[]'::jsonb)
      from public.trading_post_listings listing
      where listing.vendor_id = v_vendor.id and listing.status = 'active'
    ),
    'myListings', (
      select coalesce(jsonb_agg(public.trading_post_listing_record_to_json(listing) order by listing.created_at desc), '[]'::jsonb)
      from public.trading_post_listings listing
      where listing.vendor_id = v_vendor.id
        and (listing.seller_user_id = v_profile.id or v_profile.role = 'dm'::public.user_role)
    ),
    'pendingReview', case when not v_can_manage then '[]'::jsonb else (
      select coalesce(jsonb_agg(public.trading_post_listing_record_to_json(listing) order by listing.created_at), '[]'::jsonb)
      from public.trading_post_listings listing
      where listing.vendor_id = v_vendor.id and listing.status = 'pending_approval'
    ) end,
    'offersReceived', (
      select coalesce(jsonb_agg(public.trading_post_offer_record_to_json(offer) order by offer.created_at desc), '[]'::jsonb)
      from public.trading_post_offers offer
      join public.trading_post_listings listing on listing.id = offer.listing_id
      where listing.vendor_id = v_vendor.id
        and (listing.seller_user_id = v_profile.id or v_profile.role = 'dm'::public.user_role)
    ),
    'offersSent', (
      select coalesce(jsonb_agg(public.trading_post_offer_record_to_json(offer) order by offer.created_at desc), '[]'::jsonb)
      from public.trading_post_offers offer
      join public.trading_post_listings listing on listing.id = offer.listing_id
      where listing.vendor_id = v_vendor.id
        and (offer.offerer_user_id = v_profile.id or v_profile.role = 'dm'::public.user_role)
    )
  );
end;
$$;

create or replace function public.submit_trading_post_listing(
  p_session_token text,
  p_vendor_id uuid,
  p_character_id uuid,
  p_item_id uuid,
  p_quantity numeric
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_vendor public.shop_vendors%rowtype;
  v_character public.characters%rowtype;
  v_item public.inventory_items%rowtype;
  v_listing public.trading_post_listings%rowtype;
  v_quantity numeric;
  v_recipient record;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  select * into v_vendor from public.shop_vendors where id = p_vendor_id;
  if v_vendor.id is null or v_vendor.blueprint_type <> 'trading_post' then raise exception 'Trading Post not found.'; end if;
  v_character := public.assert_inventory_access(v_profile, p_character_id, false);
  if v_character.owner_user_id is null then raise exception 'That character is not assigned to a player.'; end if;
  perform public.assert_character_can_use_vendor(v_character, v_vendor.vendor_key);

  select * into v_item from public.inventory_items where id = p_item_id for update;
  if v_item.id is null or v_item.character_id is distinct from v_character.id
    or v_item.property_id is not null
    or (v_item.parent_item_id is not null and public.inventory_portable_property_root(v_item.id) is not null)
  then raise exception 'That item is not in the selected character inventory.'; end if;
  if v_item.loadout_slot is not null then raise exception 'Unequip that item before listing it.'; end if;
  if public.normalize_item_type(v_item.item_type) = 'pet' then raise exception 'Animals cannot be entered through the Trading Post.'; end if;
  v_quantity := public.assert_inventory_item_quantity(v_item, p_quantity);
  if v_item.is_storage then v_quantity := 1; end if;
  if v_quantity > v_item.quantity then raise exception 'You cannot list more than you currently own.'; end if;
  if exists (select 1 from public.trading_post_listings listing where listing.listed_item_id = v_item.id and listing.status in ('pending_approval', 'active')) then
    raise exception 'That inventory stack already has an open Trading Post listing.';
  end if;

  insert into public.trading_post_listings (
    vendor_id, seller_user_id, seller_character_id, listed_item_id, item_snapshot, quantity
  ) values (
    v_vendor.id, v_character.owner_user_id, v_character.id, v_item.id,
    public.trading_post_item_snapshot(v_item, v_quantity), v_quantity
  ) returning * into v_listing;

  perform public.create_trading_post_notification(
    v_character.owner_user_id, 'Trade goods submitted',
    coalesce(v_item.display_name, v_item.item_name) || ' is awaiting shopkeeper approval.',
    'trading_post_listing', v_listing.id, v_character.location_name
  );
  for v_recipient in
    select distinct recipient.id
    from (
      select profile.id from public.profiles profile where profile.role = 'dm'::public.user_role
      union
      select character.owner_user_id from public.characters character where character.id = v_vendor.payout_character_id
    ) recipient
    where recipient.id is not null and recipient.id is distinct from v_character.owner_user_id
  loop
    perform public.create_trading_post_notification(
      v_recipient.id, 'Trading Post submission awaiting review',
      v_character.name || ' submitted ' || public.format_item_quantity(v_quantity) || ' ' || coalesce(v_item.display_name, v_item.item_name) || '.',
      'trading_post_listing', v_listing.id, v_character.location_name
    );
  end loop;
  return public.get_trading_post(p_session_token, v_vendor.id, v_character.id);
end;
$$;

create or replace function public.review_trading_post_listing(
  p_session_token text,
  p_listing_id uuid,
  p_action text,
  p_review_note text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_listing public.trading_post_listings%rowtype;
  v_vendor public.shop_vendors%rowtype;
  v_item public.inventory_items%rowtype;
  v_action text := lower(trim(coalesce(p_action, '')));
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  select * into v_listing from public.trading_post_listings where id = p_listing_id for update;
  if v_listing.id is null then raise exception 'Listing not found.'; end if;
  select * into v_vendor from public.shop_vendors where id = v_listing.vendor_id;
  if v_profile.role <> 'dm'::public.user_role and not public.profile_runs_shop_vendor(v_profile, v_vendor) then
    raise exception 'Only the Trading Post shopkeeper can review submissions.';
  end if;
  if v_listing.status <> 'pending_approval' then raise exception 'That submission has already been reviewed.'; end if;
  if v_action not in ('approve', 'decline') then raise exception 'Choose approve or decline.'; end if;

  if v_action = 'approve' then
    if not exists (
      select 1 from public.characters character
      where character.id = v_listing.seller_character_id
        and character.owner_user_id = v_listing.seller_user_id
    ) then raise exception 'The submitting character is no longer controlled by the same player.'; end if;
    select * into v_item from public.inventory_items where id = v_listing.listed_item_id for update;
    if v_item.id is null or v_item.character_id is distinct from v_listing.seller_character_id or v_item.quantity < v_listing.quantity then
      raise exception 'The submitted item is no longer available in the required quantity.';
    end if;
    update public.trading_post_listings set
      status = 'active', review_note = trim(coalesce(p_review_note, '')),
      reviewed_by_user_id = v_profile.id, approved_at = now()
    where id = v_listing.id returning * into v_listing;
    perform public.create_trading_post_notification(
      v_listing.seller_user_id, 'Trading Post listing approved',
      coalesce(nullif(v_listing.item_snapshot->>'displayName', ''), v_listing.item_snapshot->>'name', 'Your item') || ' is now visible on the Trading Block.',
      'trading_post_listing', v_listing.id
    );
  else
    update public.trading_post_listings set
      status = 'declined', review_note = trim(coalesce(p_review_note, '')),
      reviewed_by_user_id = v_profile.id, closed_at = now()
    where id = v_listing.id returning * into v_listing;
    perform public.create_trading_post_notification(
      v_listing.seller_user_id, 'Trading Post listing declined',
      case when trim(coalesce(p_review_note, '')) = '' then 'The shopkeeper declined this submission.' else trim(p_review_note) end,
      'trading_post_listing', v_listing.id
    );
  end if;
  return public.get_trading_post(p_session_token, v_vendor.id, null);
end;
$$;

create or replace function public.close_trading_post_listing(
  p_session_token text,
  p_listing_id uuid,
  p_action text
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_listing public.trading_post_listings%rowtype;
  v_vendor public.shop_vendors%rowtype;
  v_action text := lower(trim(coalesce(p_action, '')));
  v_offer record;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  select * into v_listing from public.trading_post_listings where id = p_listing_id for update;
  if v_listing.id is null then raise exception 'Listing not found.'; end if;
  select * into v_vendor from public.shop_vendors where id = v_listing.vendor_id;
  if v_listing.status not in ('pending_approval', 'active') then raise exception 'That listing is already closed.'; end if;
  if v_action = 'withdraw' then
    if v_listing.seller_user_id <> v_profile.id then raise exception 'Only the listing owner can withdraw it.'; end if;
  elsif v_action = 'remove' then
    if v_profile.role <> 'dm'::public.user_role and not public.profile_runs_shop_vendor(v_profile, v_vendor) then
      raise exception 'Only the Trading Post shopkeeper can remove listings.';
    end if;
  else
    raise exception 'Choose withdraw or remove.';
  end if;

  update public.trading_post_listings set
    status = case when v_action = 'withdraw' then 'withdrawn' else 'removed' end,
    closed_at = now()
  where id = v_listing.id returning * into v_listing;

  for v_offer in
    with closed as (
      update public.trading_post_offers set status = 'unavailable', resolved_at = now()
      where listing_id = v_listing.id and status = 'pending'
      returning id, offerer_user_id
    ) select * from closed
  loop
    perform public.create_trading_post_notification(
      v_offer.offerer_user_id, 'Trading Post offer unavailable',
      'The listing was ' || case when v_action = 'withdraw' then 'withdrawn by its owner.' else 'removed by the shopkeeper.' end,
      'trading_post_offer', v_offer.id
    );
  end loop;
  if v_action = 'remove' then
    perform public.create_trading_post_notification(
      v_listing.seller_user_id, 'Trading Post listing removed',
      'The shopkeeper removed your listing from the Trading Block.',
      'trading_post_listing', v_listing.id
    );
  else
    perform public.create_trading_post_notification(
      v_listing.seller_user_id, 'Trading Post listing withdrawn',
      'Your listing was withdrawn and every pending offer was closed.',
      'trading_post_listing', v_listing.id
    );
  end if;
  return public.get_trading_post(p_session_token, v_vendor.id, null);
end;
$$;

create or replace function public.create_trading_post_offer(
  p_session_token text,
  p_listing_id uuid,
  p_character_id uuid,
  p_items jsonb default '[]'::jsonb,
  p_currency jsonb default '[]'::jsonb,
  p_message text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_listing public.trading_post_listings%rowtype;
  v_vendor public.shop_vendors%rowtype;
  v_character public.characters%rowtype;
  v_item public.inventory_items%rowtype;
  v_offer public.trading_post_offers%rowtype;
  v_entry jsonb;
  v_item_id uuid;
  v_unit_id uuid;
  v_quantity numeric;
  v_amount integer;
  v_seen_items uuid[] := array[]::uuid[];
  v_seen_units uuid[] := array[]::uuid[];
  v_item_count integer := 0;
  v_currency_count integer := 0;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  select * into v_listing from public.trading_post_listings where id = p_listing_id for update;
  if v_listing.id is null or v_listing.status <> 'active' then raise exception 'That listing is no longer available.'; end if;
  select * into v_vendor from public.shop_vendors where id = v_listing.vendor_id;
  v_character := public.assert_inventory_access(v_profile, p_character_id, false);
  if v_character.owner_user_id is null then raise exception 'That character is not assigned to a player.'; end if;
  perform public.assert_character_can_use_vendor(v_character, v_vendor.vendor_key);
  if v_character.owner_user_id = v_listing.seller_user_id then raise exception 'You cannot make an offer on your own listing.'; end if;
  if jsonb_typeof(coalesce(p_items, '[]'::jsonb)) <> 'array' or jsonb_typeof(coalesce(p_currency, '[]'::jsonb)) <> 'array' then
    raise exception 'Trade offer contents must be lists.';
  end if;
  if exists (select 1 from public.trading_post_offers offer where offer.listing_id = v_listing.id and offer.offerer_character_id = v_character.id and offer.status = 'pending') then
    raise exception 'This character already has a pending offer on that listing.';
  end if;

  insert into public.trading_post_offers (
    listing_id, offerer_user_id, offerer_character_id, message
  ) values (
    v_listing.id, v_character.owner_user_id, v_character.id, left(trim(coalesce(p_message, '')), 1000)
  ) returning * into v_offer;

  for v_entry in select * from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) loop
    v_item_id := nullif(coalesce(v_entry->>'itemId', v_entry->>'id'), '')::uuid;
    if v_item_id is null then continue; end if;
    if v_item_id = any(v_seen_items) then raise exception 'Each offered inventory stack may only be selected once.'; end if;
    v_seen_items := array_append(v_seen_items, v_item_id);
    select * into v_item from public.inventory_items where id = v_item_id for update;
    if v_item.id is null or v_item.character_id is distinct from v_character.id
      or v_item.property_id is not null
      or (v_item.parent_item_id is not null and public.inventory_portable_property_root(v_item.id) is not null)
    then raise exception 'An offered item is not in the selected character inventory.'; end if;
    if v_item.loadout_slot is not null then raise exception 'Unequip offered items first.'; end if;
    if public.normalize_item_type(v_item.item_type) = 'pet' then raise exception 'Animals cannot be offered through the Trading Post.'; end if;
    v_quantity := public.assert_inventory_item_quantity(v_item, coalesce(nullif(v_entry->>'quantity', '')::numeric, 0));
    if v_item.is_storage then v_quantity := 1; end if;
    if v_quantity > v_item.quantity then raise exception 'An offered item quantity exceeds what is currently owned.'; end if;
    insert into public.trading_post_offer_items (offer_id, inventory_item_id, item_snapshot, quantity)
    values (v_offer.id, v_item.id, public.trading_post_item_snapshot(v_item, v_quantity), v_quantity);
    v_item_count := v_item_count + 1;
  end loop;

  for v_entry in select * from jsonb_array_elements(coalesce(p_currency, '[]'::jsonb)) loop
    v_unit_id := nullif(coalesce(v_entry->>'unitId', v_entry->>'id'), '')::uuid;
    v_amount := greatest(0, floor(coalesce(nullif(v_entry->>'amount', '')::numeric, 0))::integer);
    if v_unit_id is null or v_amount = 0 then continue; end if;
    if v_unit_id = any(v_seen_units) then raise exception 'Each currency denomination may only be entered once.'; end if;
    v_seen_units := array_append(v_seen_units, v_unit_id);
    if not exists (select 1 from public.currency_units unit where unit.id = v_unit_id and unit.currency_system_key = 'common') then
      raise exception 'Velmora Trading Post offers use Global Currency only.';
    end if;
    if coalesce((select balance.amount from public.character_wallet_balances balance where balance.character_id = v_character.id and balance.currency_unit_id = v_unit_id), 0) < v_amount then
      raise exception 'You cannot offer more currency than you currently own.';
    end if;
    insert into public.trading_post_offer_currency (offer_id, currency_unit_id, amount)
    values (v_offer.id, v_unit_id, v_amount);
    v_currency_count := v_currency_count + 1;
  end loop;
  if v_item_count = 0 and v_currency_count = 0 then raise exception 'Add at least one item or currency amount to this offer.'; end if;

  perform public.create_trading_post_notification(
    v_listing.seller_user_id, 'New Trading Post offer',
    v_character.name || ' made an offer for ' || coalesce(nullif(v_listing.item_snapshot->>'displayName', ''), v_listing.item_snapshot->>'name', 'your listing') || '.',
    'trading_post_offer', v_offer.id, v_character.location_name
  );
  return public.get_trading_post(p_session_token, v_vendor.id, v_character.id);
end;
$$;

create or replace function public.resolve_trading_post_offer(
  p_session_token text,
  p_offer_id uuid,
  p_action text
)
returns jsonb
language plpgsql
security definer
set search_path = public, extensions
as $$
declare
  v_profile public.profiles%rowtype;
  v_offer public.trading_post_offers%rowtype;
  v_listing public.trading_post_listings%rowtype;
  v_vendor public.shop_vendors%rowtype;
  v_listed_item public.inventory_items%rowtype;
  v_offered_item public.inventory_items%rowtype;
  v_action text := lower(trim(coalesce(p_action, '')));
  v_currency jsonb;
  v_offer_item record;
  v_other record;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  -- Every offer resolution locks the parent listing first. This gives competing
  -- accept/cancel requests one lock order and prevents cross-offer deadlocks.
  select * into v_offer from public.trading_post_offers where id = p_offer_id;
  if v_offer.id is null then raise exception 'Offer not found.'; end if;
  select * into v_listing from public.trading_post_listings where id = v_offer.listing_id for update;
  if v_listing.id is null then raise exception 'Listing not found.'; end if;
  select * into v_offer from public.trading_post_offers where id = p_offer_id for update;
  if v_offer.id is null then raise exception 'Offer not found.'; end if;
  select * into v_vendor from public.shop_vendors where id = v_listing.vendor_id;
  if v_offer.status <> 'pending' then raise exception 'That offer has already been resolved.'; end if;

  if v_action = 'cancel' then
    if v_offer.offerer_user_id <> v_profile.id then raise exception 'Only the offering player can cancel this offer.'; end if;
    update public.trading_post_offers set status = 'cancelled', resolved_at = now() where id = v_offer.id returning * into v_offer;
    perform public.create_trading_post_notification(
      v_listing.seller_user_id, 'Trading Post offer cancelled',
      'A bidder cancelled an offer on your listing.', 'trading_post_offer', v_offer.id
    );
    return public.get_trading_post(p_session_token, v_vendor.id, v_offer.offerer_character_id);
  end if;

  if v_listing.seller_user_id <> v_profile.id then raise exception 'Only the listing owner can accept or decline offers.'; end if;
  if v_action = 'decline' then
    update public.trading_post_offers set status = 'declined', resolved_at = now() where id = v_offer.id returning * into v_offer;
    perform public.create_trading_post_notification(
      v_offer.offerer_user_id, 'Trading Post offer declined',
      'The listing owner declined your offer.', 'trading_post_offer', v_offer.id
    );
    return public.get_trading_post(p_session_token, v_vendor.id, v_listing.seller_character_id);
  end if;
  if v_action <> 'accept' then raise exception 'Choose accept, decline, or cancel.'; end if;
  if v_listing.status <> 'active' then raise exception 'That listing is no longer active.'; end if;
  if not exists (
    select 1 from public.characters character
    where character.id = v_listing.seller_character_id
      and character.owner_user_id = v_listing.seller_user_id
  ) then raise exception 'The listing owner no longer controls the character holding the listed item.'; end if;
  if not exists (
    select 1 from public.characters character
    where character.id = v_offer.offerer_character_id
      and character.owner_user_id = v_offer.offerer_user_id
  ) then raise exception 'The bidder no longer controls the character that made this offer.'; end if;

  perform 1 from public.inventory_items item
  where item.id = v_listing.listed_item_id
     or item.id in (select offered.inventory_item_id from public.trading_post_offer_items offered where offered.offer_id = v_offer.id)
  order by item.id
  for update;

  select * into v_listed_item from public.inventory_items where id = v_listing.listed_item_id;
  if v_listed_item.id is null or v_listed_item.character_id is distinct from v_listing.seller_character_id
    or v_listed_item.quantity < v_listing.quantity or v_listed_item.loadout_slot is not null
  then raise exception 'The listed item or required quantity is no longer available.'; end if;

  for v_offer_item in
    select item.inventory_item_id, item.quantity
    from public.trading_post_offer_items item
    where item.offer_id = v_offer.id
    order by item.inventory_item_id
  loop
    select * into v_offered_item from public.inventory_items where id = v_offer_item.inventory_item_id;
    if v_offered_item.id is null or v_offered_item.character_id is distinct from v_offer.offerer_character_id
      or v_offered_item.quantity < v_offer_item.quantity or v_offered_item.loadout_slot is not null
    then raise exception 'One or more offered items are no longer available in the promised quantity.'; end if;
  end loop;

  select coalesce(jsonb_agg(jsonb_build_object('unitId', currency.currency_unit_id, 'amount', currency.amount) order by currency.currency_unit_id), '[]'::jsonb)
  into v_currency
  from public.trading_post_offer_currency currency
  where currency.offer_id = v_offer.id;
  perform 1 from public.character_wallet_balances balance
  where balance.character_id in (v_offer.offerer_character_id, v_listing.seller_character_id)
    and balance.currency_unit_id in (select currency.currency_unit_id from public.trading_post_offer_currency currency where currency.offer_id = v_offer.id)
  order by balance.character_id, balance.currency_unit_id
  for update;
  perform public.assert_trade_currency_available(v_offer.offerer_character_id, v_currency);

  perform public.transfer_trade_inventory_item(
    v_listed_item.id, v_listing.seller_character_id, v_offer.offerer_character_id, v_listing.quantity
  );
  for v_offer_item in
    select item.inventory_item_id, item.quantity
    from public.trading_post_offer_items item
    where item.offer_id = v_offer.id
    order by item.inventory_item_id
  loop
    perform public.transfer_trade_inventory_item(
      v_offer_item.inventory_item_id, v_offer.offerer_character_id, v_listing.seller_character_id, v_offer_item.quantity
    );
  end loop;
  perform public.transfer_trade_currency(v_offer.offerer_character_id, v_listing.seller_character_id, v_currency);

  update public.trading_post_offers set status = 'accepted', resolved_at = now()
  where id = v_offer.id returning * into v_offer;
  update public.trading_post_listings set status = 'completed', completed_at = now(), closed_at = now()
  where id = v_listing.id returning * into v_listing;

  for v_other in
    with closed as (
      update public.trading_post_offers set status = 'unavailable', resolved_at = now()
      where listing_id = v_listing.id and id <> v_offer.id and status = 'pending'
      returning id, offerer_user_id
    ) select * from closed
  loop
    perform public.create_trading_post_notification(
      v_other.offerer_user_id, 'Trading Post listing completed',
      'Another offer was accepted, so your pending offer is no longer available.',
      'trading_post_offer', v_other.id
    );
  end loop;
  perform public.create_trading_post_notification(
    v_listing.seller_user_id, 'Trading Post trade completed',
    'You accepted an offer and the exchange completed successfully.',
    'trading_post_offer', v_offer.id
  );
  perform public.create_trading_post_notification(
    v_offer.offerer_user_id, 'Trading Post offer accepted',
    'Your offer was accepted and the exchange completed successfully.',
    'trading_post_offer', v_offer.id
  );
  return public.get_trading_post(p_session_token, v_vendor.id, v_listing.seller_character_id);
end;
$$;

grant execute on function public.get_trading_post(text, uuid, uuid) to anon, authenticated;
grant execute on function public.submit_trading_post_listing(text, uuid, uuid, uuid, numeric) to anon, authenticated;
grant execute on function public.review_trading_post_listing(text, uuid, text, text) to anon, authenticated;
grant execute on function public.close_trading_post_listing(text, uuid, text) to anon, authenticated;
grant execute on function public.create_trading_post_offer(text, uuid, uuid, jsonb, jsonb, text) to anon, authenticated;
grant execute on function public.resolve_trading_post_offer(text, uuid, text) to anon, authenticated;
revoke execute on function public.trading_post_item_snapshot(public.inventory_items, numeric) from public, anon, authenticated;
revoke execute on function public.trading_post_listing_record_to_json(public.trading_post_listings) from public, anon, authenticated;
revoke execute on function public.trading_post_offer_record_to_json(public.trading_post_offers) from public, anon, authenticated;
revoke execute on function public.create_trading_post_notification(uuid, text, text, text, uuid, text) from public, anon, authenticated;

-- BOOK_INVENTORY_CREATE_BEGIN
create or replace function public.create_inventory_book(p_session_token text, p_location jsonb, p_name text, p_rarity text, p_book_data jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_profile public.profiles; v_character public.characters; v_property public.storage_properties;
  v_mobile public.inventory_items; v_item public.inventory_items;
  v_character_id uuid; v_property_id uuid; v_parent uuid := nullif(p_location->>'parentItemId','')::uuid;
  v_text text;
begin
  select * into v_profile from public.profile_from_campaign_session(p_session_token);
  if v_profile.id is null or v_profile.role is distinct from 'dm'::public.user_role then raise exception 'Only the Dungeon Master can create inventory books.'; end if;
  perform public.assert_book_data(p_book_data);
  if length(trim(coalesce(p_name,'')))=0 then raise exception 'A book title is required.'; end if;
  if p_location->>'homeSource'='static' then
    v_property := public.assert_storage_property_access(v_profile,(p_location->>'homeId')::uuid,nullif(p_location->>'actorCharacterId','')::uuid);
    if v_property.property_kind is distinct from 'house' then raise exception 'Books belong in house or inventory slots, not stable slots.'; end if;
    v_property_id := v_property.id;
  elsif p_location->>'homeSource'='mobile' then
    select * into v_mobile from public.inventory_items where id=(p_location->>'homeId')::uuid for update;
    if v_mobile.id is null or public.portable_property_kind(v_mobile.item_name,v_mobile.item_type) is distinct from 'house' then raise exception 'Choose a Wagon Home for this book.'; end if;
    if not public.mobile_property_accessible(v_profile,v_mobile,nullif(p_location->>'actorCharacterId','')::uuid) then raise exception 'This Wagon Home is not accessible.'; end if;
    v_character_id := v_mobile.character_id; v_property_id := v_mobile.property_id;
    v_parent := coalesce(v_parent,v_mobile.id);
    if v_parent<>v_mobile.id and public.inventory_portable_property_root(v_parent) is distinct from v_mobile.id then raise exception 'Choose a slot inside this Wagon Home.'; end if;
  else
    v_character := public.assert_inventory_access(v_profile,(p_location->>'characterId')::uuid,true);
    v_character_id := v_character.id;
  end if;
  select string_agg(page.value #>> '{}',E'\n\n--- page ---\n\n' order by page.ordinality) into v_text
    from jsonb_array_elements(public.book_plain_pages(p_book_data)) with ordinality page(value,ordinality);
  insert into public.inventory_items(character_id,property_id,parent_item_id,slot_index,item_name,item_description,item_type,rarity,quantity,book_data,is_independent_item)
    values(v_character_id,v_property_id,v_parent,(p_location->>'slotIndex')::integer,p_name,v_text,'book',p_rarity::public.item_rarity,1,p_book_data,true)
    returning * into v_item;
  return public.inventory_item_record_to_json(v_item);
end $$;
revoke all on function public.create_inventory_book(text,jsonb,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.create_inventory_book(text,jsonb,text,text,jsonb) to anon,authenticated;

-- Shared parsing is used by the writer and the hypothetical loadout. No item
-- row is created here, including when the function is used for a preview.
create or replace function public.item_design_candidate(p_draft jsonb, p_permanent boolean)
returns public.inventory_items language plpgsql stable set search_path = public,pg_temp as $$
declare
  v_item public.inventory_items;
  v_document jsonb := coalesce(p_draft->'defaultModifiers','{}'::jsonb);
  v_defaults jsonb := v_document->'grantDefaults';
  v_stats jsonb;
  v_mythril boolean;
begin
  if jsonb_typeof(p_draft) is distinct from 'object' or jsonb_typeof(v_document) <> 'object' then
    raise exception 'Enter a valid item design.';
  end if;
  v_item.item_name := trim(coalesce(p_draft->>'name',''));
  v_item.item_type := p_draft->>'type';
  if length(v_item.item_name) not between 1 and 120 or v_item.item_type is null
     or v_item.item_type <> public.normalize_item_type(v_item.item_type) or v_item.item_type='currency'
     or length(p_draft->>'notes')>1500 or length(p_draft->>'material')>80 then raise exception 'Enter a valid item name and type.'; end if;
  v_item.item_description := coalesce(p_draft->>'notes','');
  v_item.rarity := coalesce(p_draft->>'rarity','Common')::public.item_rarity;
  v_item.material := trim(coalesce(p_draft->>'material',''));
  v_item.is_independent_item := not p_permanent;
  v_item.is_accessory := v_item.item_type='accessory' or coalesce((p_draft->>'isAccessory')::boolean,false);
  v_item.is_storage := v_item.item_type='storage';
  v_item.is_two_handed := coalesce((p_draft->>'isTwoHanded')::boolean,false);
  v_item.storage_capacity := coalesce((p_draft->>'storageCapacity')::int,0);
  if (v_item.is_two_handed and v_item.item_type <> 'weapon') or
    (v_item.is_storage and v_item.storage_capacity not between 1 and 500) then
    raise exception 'Review handedness or storage capacity.';
  end if;
  v_mythril := lower(v_item.material)='mythril';
  perform public.validate_equipment_effects(v_document, v_item.item_type in ('weapon','armor','shield','accessory') or v_item.is_accessory);
  perform public.validate_item_authoring_metadata(v_document,v_item.item_type,v_item.rarity::text,
    v_item.item_type in ('weapon','shield','armor','tool') and
      (case when p_permanent then coalesce((p_draft->>'canBeEnhanced')::boolean,false) else v_mythril end),
    v_item.item_type in ('weapon','shield','tool') and
      (case when p_permanent then coalesce((p_draft->>'canBeEnchanted')::boolean,false) else v_mythril end));
  v_item.potion_strength := v_defaults->>'potionStrength';
  v_item.potion_property := v_defaults->>'potionProperty';
  v_item.potion_quality := nullif(v_defaults->>'potionQuality','');
  v_item.enhancement_count := jsonb_array_length(coalesce(v_defaults->'enhancements','[]'::jsonb));
  v_item.enchantment := case when v_defaults ? 'spellId' then
    (select name from public.spell_catalog where id=(v_defaults->>'spellId')::uuid) end;
  v_stats := public.item_starting_enhancement_modifiers(v_defaults);
  v_item.modifiers := (v_document - 'grantDefaults')
    || public.equipment_flat_totals(v_document,v_stats)
    || jsonb_build_object('itemDetails',jsonb_strip_nulls(jsonb_build_object(
        'category',p_draft->>'category','properties',p_draft->'properties','visualIcon',nullif(p_draft->>'visualIcon',''),
        'quantityStep',coalesce(p_draft->'quantityStep','1'::jsonb),'stackable',coalesce(p_draft->'stackable','true'::jsonb))));
  perform public.validate_item_authoring_metadata(v_item.modifiers,v_item.item_type,v_item.rarity::text,false,false);
  return v_item;
end
$$;

create or replace function public.inventory_design_state(p_item public.inventory_items)
returns jsonb language sql stable set search_path=public,pg_temp as $$
  select (p.value - array['category','visualIcon','potionStrength','potionProperty','potionQuality','material','legendaryWeapon']) ||
    jsonb_strip_nulls(jsonb_build_object(
      'category',nullif(p.value->>'category',''),'visualIcon',nullif(p.value->>'visualIcon',''),
      'material',nullif(p.value->>'material',''),'potionStrength',nullif(p.value->>'potionStrength',''),
      'potionProperty',nullif(p.value->>'potionProperty',''),'potionQuality',nullif(p.value->>'potionQuality',''),
      'legendaryWeapon',coalesce((p.value->>'legendaryWeapon')::boolean,false)
    ))
  from (select public.inventory_item_record_to_json(p_item) - array[
    'id','characterId','propertyId','parentItemId','slotIndex','loadoutSlot','quantity','displayName','storageActive',
    'storageRecovery','catalogItemId','independent','enchantment','runeName','enhancementCount','spellBookForm',
    'bookData','bookRevision','canBeEnhanced','canBeEnchanted'
  ] as value) p
$$;

create or replace function public.edit_inventory_design(
  p_profile public.profiles, p_id uuid, p_design public.inventory_items,
  p_actor uuid, p_draft jsonb, p_quantity numeric
)
returns jsonb language plpgsql set search_path=public,pg_temp as $$
declare
  v_item public.inventory_items;
  v_next public.inventory_items := p_design;
  v_defaults jsonb;
  v_book jsonb;
  v_amount numeric;
  v_slot integer;
  v_modifiers jsonb;
begin
  select * into v_item from public.inventory_items where id=p_id for update;
  if not found then raise exception 'This inventory item no longer exists.'; end if;
  perform public.assert_inventory_item_control(p_profile,v_item,p_actor);
  if public.inventory_recovery_root(v_item.id) is not null then raise exception 'Withdraw this item from Temporary Storage before editing it.'; end if;
  v_book := v_item.book_data;
  if v_item.book_data is not null and v_next.item_type <> 'book' then raise exception 'A written book must stay a book.'; end if;
  if v_next.item_type='book' and p_draft->'bookData' is not null
     and p_draft->'bookData'<>'null'::jsonb and p_draft->'bookData' is distinct from v_book then
    if coalesce(p_draft->>'expectedBookRevision','0')::int is distinct from v_item.book_revision then
      raise exception 'This book changed in another window. Reopen the editor.' using errcode='40001';
    end if;
    v_book := public.assert_book_data(p_draft->'bookData');
    select coalesce(string_agg(page.value #>> '{}',E'\n\n--- page ---\n\n' order by page.ordinality),'')
      into v_next.item_description
    from jsonb_array_elements(public.book_plain_pages(v_book)) with ordinality page(value,ordinality);
  elsif v_book is not null then
    v_next.item_description := v_item.item_description;
  end if;
  if public.inventory_design_state(v_item) = public.inventory_design_state(v_next)
    and v_book is not distinct from v_item.book_data then
    return public.inventory_item_record_to_json(v_item);
  end if;

  v_amount := public.assert_inventory_item_quantity(v_item,coalesce(p_quantity,v_item.quantity));
  if v_amount > v_item.quantity then raise exception 'That quantity is no longer in this stack.'; end if;
  if v_item.quantity>1 and p_quantity is null then raise exception 'Choose how many items in this stack to edit.'; end if;
  if (v_item.storage_active and (not v_next.is_storage or
        public.additional_storage_kind(v_item.item_name,v_item.item_type) is distinct from public.additional_storage_kind(v_next.item_name,v_next.item_type)))
    or exists (select 1 from public.inventory_items child where child.parent_item_id=v_item.id
      and (not v_next.is_storage or child.slot_index>=v_next.storage_capacity or
        public.portable_property_kind(v_item.item_name,v_item.item_type) is distinct from public.portable_property_kind(v_next.item_name,v_next.item_type)))
  then raise exception 'Move the affected storage or contents before changing this item.'; end if;
  if v_item.loadout_slot is not null and (
      not public.loadout_slot_accepts_item(v_item.loadout_slot,v_next.item_type,v_next.is_accessory)
      or (v_item.loadout_slot='weapon' and v_next.is_two_handed and exists (
        select 1 from public.inventory_items i where i.character_id=v_item.character_id and i.loadout_slot='shield'))
    ) then raise exception 'Unequip this item before changing how it fits the loadout.'; end if;
  if not public.inventory_item_stack_policy(v_next) and v_amount<>1 then
    raise exception 'Choose one item when changing a stack into individual items.';
  end if;
  perform public.assert_inventory_item_quantity(v_next,v_amount);

  select default_modifiers into v_defaults from public.item_catalog where id=v_item.item_catalog_id for share;
  v_defaults := coalesce(v_defaults,'{}');
  -- Copy non-editor metadata too; numeric and structured effects in the draft are already effective totals.
  select coalesce(jsonb_object_agg(entry.key,entry.value),'{}') into v_modifiers
  from jsonb_each(v_defaults || v_item.modifiers) entry
  where entry.key not in ('effects','abilities','legendaryWeapon','itemDetails','grantDefaults')
    and not (public.equipment_flat_totals('{}',v_defaults || v_item.modifiers) ? entry.key);
  v_modifiers := v_modifiers || v_next.modifiers;
  v_modifiers := jsonb_set(v_modifiers,'{itemDetails}',coalesce(v_item.modifiers->'itemDetails','{}')
    || v_next.modifiers->'itemDetails'
    || jsonb_build_object(
      'category',coalesce(v_next.modifiers #> '{itemDetails,category}','null'::jsonb),
      'visualIcon',coalesce(v_next.modifiers #> '{itemDetails,visualIcon}','null'::jsonb),
      'canBeEnhanced',case when (v_item.item_type,v_item.material) is not distinct from (v_next.item_type,v_next.material)
        then public.inventory_item_forge_allowed(v_item,false) else public.inventory_item_forge_allowed(v_next,false) end,
      'canBeEnchanted',case when (v_item.item_type,v_item.material) is not distinct from (v_next.item_type,v_next.material)
        then public.inventory_item_forge_allowed(v_item,true) else public.inventory_item_forge_allowed(v_next,true) end));
  if exists (select 1 from public.household_item_effects effect where effect.item_catalog_id=v_item.item_catalog_id) then
    v_modifiers := v_modifiers || jsonb_build_object('householdEffectOrigin',v_item.item_catalog_id);
  end if;
  if (v_item.item_type,coalesce(v_item.material,'')) is distinct from (v_next.item_type,v_next.material)
    and ((nullif(v_item.enchantment,'') is not null and not public.inventory_item_forge_allowed(v_next,true))
      or (v_item.enhancement_count>0 and not public.inventory_item_forge_allowed(v_next,false))) then
    raise exception 'Choose a type and material that support the existing forge effects.';
  end if;

  v_slot := v_item.slot_index;
  if v_amount<v_item.quantity then
    if not public.inventory_item_stack_policy(v_item) or v_item.loadout_slot is not null then
      raise exception 'This item cannot be split.';
    end if;
    if v_item.parent_item_id is not null then
      v_slot := public.first_free_container_slot(v_item.parent_item_id);
    elsif v_item.property_id is not null then
      v_slot := public.first_free_property_slot(v_item.property_id);
    else
      v_slot := public.first_free_character_slot(v_item.character_id);
    end if;
    if v_slot is null then raise exception 'An empty slot in this inventory is required to edit part of a stack.'; end if;
  end if;
  v_next := jsonb_populate_record(v_item,jsonb_build_object(
    'item_catalog_id',null,'is_independent_item',true,'quantity',v_amount,'slot_index',v_slot,
    'item_name',v_next.item_name,'item_type',v_next.item_type,'rarity',v_next.rarity,
    'item_description',v_next.item_description,'is_accessory',v_next.is_accessory,'is_storage',v_next.is_storage,
    'storage_capacity',v_next.storage_capacity,'material',nullif(v_next.material,''),'is_two_handed',v_next.is_two_handed,
    'potion_strength',v_next.potion_strength,'potion_property',v_next.potion_property,'potion_quality',v_next.potion_quality,
    'modifiers',v_modifiers,'book_data',v_book,
    'book_revision',v_item.book_revision+(v_book is distinct from v_item.book_data)::int));
  if v_amount<v_item.quantity then
    update public.inventory_items set quantity=quantity-v_amount where id=v_item.id;
    v_next.id := gen_random_uuid();
    v_next.created_at := now();
    v_next.updated_at := now();
    insert into public.inventory_items select (v_next).* returning * into v_next;
  else
    update public.inventory_items set
      item_catalog_id=null,is_independent_item=true,item_name=v_next.item_name,item_type=v_next.item_type,rarity=v_next.rarity,
      item_description=v_next.item_description,is_accessory=v_next.is_accessory,is_storage=v_next.is_storage,
      storage_capacity=v_next.storage_capacity,material=v_next.material,is_two_handed=v_next.is_two_handed,
      potion_strength=v_next.potion_strength,potion_property=v_next.potion_property,potion_quality=v_next.potion_quality,
      modifiers=v_next.modifiers,book_data=v_next.book_data,book_revision=v_next.book_revision
    where id=v_item.id returning * into v_next;
  end if;
  return public.inventory_item_record_to_json(v_next);
end
$$;
revoke execute on function public.inventory_design_state(public.inventory_items),
  public.edit_inventory_design(public.profiles,uuid,public.inventory_items,uuid,jsonb,numeric) from public,anon,authenticated;

create or replace function public.save_guided_item(
  p_session_token text, p_draft jsonb, p_destination jsonb default null,
  p_catalog_id uuid default null, p_source_id uuid default null, p_instance_id uuid default null
)
returns jsonb language plpgsql security definer set search_path=public, pg_temp as $$
declare
  v_profile public.profiles;
  v_design public.inventory_items;
  v_existing public.inventory_items;
  v_definition jsonb;
  v_saved jsonb;
  v_character uuid := nullif(p_destination->>'characterId','')::uuid;
  v_actor uuid := coalesce(nullif(p_destination->>'actorCharacterId','')::uuid,v_character);
  v_home uuid := nullif(p_destination->>'homeId','')::uuid;
  v_dm_inventory uuid := nullif(p_destination->>'dmInventoryId','')::uuid;
  v_parent uuid := nullif(p_destination->>'parentItemId','')::uuid;
  v_slot int := nullif(p_destination->>'slotIndex','')::integer;
  v_quantity numeric := coalesce((p_destination->>'quantity')::numeric,1);
  v_permanent boolean := p_draft->>'persistence'='permanent';
begin
  v_profile := public.require_dm_profile(p_session_token);
  if coalesce(p_draft->>'persistence','') not in ('permanent','one-off')
    or (v_permanent and p_instance_id is not null) or (not v_permanent and (p_catalog_id is not null or p_source_id is not null))
    or (p_catalog_id is not null and p_source_id is not null)
    or (p_catalog_id is not null and v_character is not null)
    or (v_permanent and v_home is not null)
    or (v_dm_inventory is not null and (v_permanent or v_home is not null or v_character is not null))
    then raise exception 'Choose a valid item destination.'; end if;
  if p_draft->>'type'<>'currency' or not (v_permanent and p_catalog_id is not null) then
    v_design := public.item_design_candidate(p_draft,v_permanent);
  end if;
  if v_permanent then
    v_definition := public.save_item_catalog_definition(p_session_token,p_catalog_id,p_source_id,
      p_draft - array['persistence','isAccessory','bookData','expectedBookRevision']::text[]);
    if v_character is not null then
      if v_quantity <= 0 or mod(v_quantity,(v_definition->>'quantityStep')::numeric)<>0 then
        raise exception 'Choose a positive quantity in the item''s allowed increments.';
      end if;
      v_saved := public.add_character_inventory_item(p_session_token,v_character,v_parent,v_slot,
        '', '', '', v_quantity,p_catalog_item_id=>(v_definition->>'id')::uuid);
    end if;
    return jsonb_build_object('definition',v_definition,'item',v_saved);
  end if;

  if p_instance_id is not null then
    v_saved := public.edit_inventory_design(v_profile,p_instance_id,v_design,v_actor,p_draft,(p_destination->>'editQuantity')::numeric);
  elsif v_dm_inventory is not null then
    if v_design.item_type='book' and p_draft->'bookData' is not null and p_draft->'bookData'<>'null'::jsonb then
      v_design.book_data := public.assert_book_data(p_draft->'bookData');
    end if;
    v_saved := public.insert_dm_inventory_item(v_profile,v_dm_inventory,v_slot,v_quantity,v_design);
  else
    if v_character is null and v_home is null then raise exception 'Choose a character or a property for this one-off.'; end if;
    perform public.assert_inventory_item_quantity(v_design,v_quantity);
    if not public.inventory_item_stack_policy(v_design) and v_quantity<>1 then raise exception 'Grant this item one at a time.'; end if;
    if v_design.item_type='book' and p_draft ? 'bookData' and p_draft->'bookData'<>'null'::jsonb then
      if v_slot is null and v_home is null then
        perform 1 from public.characters where id=v_character for update;
        v_slot := public.first_free_character_slot(v_character);
        if v_slot is null then raise exception 'Inventory full.'; end if;
      end if;
      v_saved := public.create_inventory_book(p_session_token,p_destination || jsonb_build_object('slotIndex',v_slot),
        v_design.item_name,v_design.rarity::text,p_draft->'bookData');
      update public.inventory_items set modifiers=v_design.modifiers where id=(v_saved->>'id')::uuid returning * into v_existing;
      v_saved := public.inventory_item_record_to_json(v_existing);
    elsif v_home is not null and p_destination->>'homeSource'='static' then
      v_saved := public.add_home_inventory_item(p_session_token,(p_destination->>'ownerUserId')::uuid,v_home,v_actor,
        v_parent,v_slot,v_design.item_name,v_design.item_type,v_design.rarity::text,v_quantity,v_design.is_storage,v_design.storage_capacity,
        v_design.modifiers,v_design.enchantment,v_design.material,v_design.enhancement_count,v_design.is_two_handed,v_design.potion_strength,
        v_design.potion_property,v_design.potion_quality,v_design.item_description,v_design.is_accessory);
    elsif v_home is not null and p_destination->>'homeSource'='mobile' then
      v_saved := public.add_mobile_home_inventory_item(p_session_token,v_home,v_actor,
        v_parent,v_slot,v_design.item_name,v_design.item_type,v_design.rarity::text,v_quantity,v_design.is_storage,v_design.storage_capacity,
        v_design.modifiers,v_design.enchantment,v_design.material,v_design.enhancement_count,v_design.is_two_handed,v_design.potion_strength,
        v_design.potion_property,v_design.potion_quality,v_design.item_description,v_design.is_accessory);
    elsif v_home is null then
      v_saved := public.add_character_inventory_item(p_session_token,v_character,v_parent,v_slot,
        v_design.item_name,v_design.item_type,v_design.rarity::text,v_quantity,v_design.is_storage,v_design.storage_capacity,
        v_design.modifiers,v_design.enchantment,v_design.material,v_design.enhancement_count,v_design.is_two_handed,v_design.potion_strength,
        v_design.potion_property,v_design.potion_quality,v_design.item_description,v_design.is_accessory,p_independent=>true);
    else raise exception 'Choose a valid property slot.';
    end if;
  end if;
  return jsonb_build_object('item',v_saved);
end
$$;

create or replace function public.preview_item_equipment(
  p_session_token text, p_character_id uuid, p_slot text, p_draft jsonb, p_instance_id uuid default null
)
returns jsonb language plpgsql stable security definer set search_path=public, pg_temp as $$
declare
  v_character public.characters;
  v_item public.inventory_items;
  v_occupied public.inventory_items;
  v_current public.inventory_items[];
  v_projected jsonb;
  v_before jsonb;
  v_conflict text;
begin
  perform public.require_dm_profile(p_session_token);
  select * into v_character from public.characters where id=p_character_id;
  if not found then raise exception 'Choose an existing character.'; end if;
  v_item := public.item_design_candidate(p_draft,p_draft->>'persistence'='permanent');
  if not public.loadout_slot_accepts_item(p_slot,v_item.item_type,v_item.is_accessory) or p_slot='active-pet' then
    raise exception 'Choose an eligible equipment slot.';
  end if;
  v_item.loadout_slot := p_slot;
  v_current := array(select i from public.inventory_items i where i.character_id=p_character_id and i.loadout_slot is not null);
  select i.* into v_occupied from unnest(v_current) i where i.loadout_slot=p_slot;
  v_conflict := case
    when p_slot='weapon' and v_item.is_two_handed and exists (select 1 from unnest(v_current) i where i.loadout_slot='shield') then 'Remove the shield before equipping a two-handed weapon.'
    when p_slot='shield' and exists (select 1 from unnest(v_current) i where i.loadout_slot='weapon' and i.is_two_handed) then 'Remove the two-handed weapon before equipping this shield.'
    end;
  v_before := public.compute_equipment_stats(v_character,v_current);
  if v_conflict is not null then return jsonb_build_object('conflict',v_conflict,'current',v_before); end if;
  v_projected := public.compute_equipment_stats(v_character,
    array(select i from unnest(v_current) i where i.loadout_slot<>p_slot and i.id is distinct from p_instance_id) || array[v_item]);
  return jsonb_build_object('current',v_before,'projected',v_projected,
    'replaced', coalesce(v_occupied.display_name,(select c.item_name from public.item_catalog c where c.id=v_occupied.item_catalog_id),v_occupied.item_name),
    'hp',least(v_character.current_hp,(v_before->>'health')::int),
    'mana',least(v_character.current_mana,(v_before->>'mana')::int),
    'projectedHp',least(v_character.current_hp,(v_before->>'health')::int,(v_projected->>'health')::int),
    'projectedMana',least(v_character.current_mana,(v_before->>'mana')::int,(v_projected->>'mana')::int));
end
$$;
revoke execute on function public.item_design_candidate(jsonb,boolean) from public,anon,authenticated;
revoke execute on function public.save_guided_item(text,jsonb,jsonb,uuid,uuid,uuid),
  public.preview_item_equipment(text,uuid,text,jsonb,uuid) from public,anon,authenticated;
grant execute on function public.save_guided_item(text,jsonb,jsonb,uuid,uuid,uuid) to anon,authenticated;
grant execute on function public.preview_item_equipment(text,uuid,text,jsonb,uuid) to anon,authenticated;

-- New entry points deliberately have no old-schema fallback. This keeps a freshly
-- deployed editor from reaching a pre-update writer that truncates plain text.
create or replace function public.save_library_book(p_session_token text, p_product_id uuid, p_vendor_id uuid, p_patch jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not(p_patch ? 'bookData') then raise exception 'Book content is required.'; end if;
  if p_product_id is null then
    return public.create_market_product(p_session_token,p_vendor_id,p_patch || jsonb_build_object('kind','document'));
  end if;
  return public.update_market_product(p_session_token,p_product_id,p_patch);
end $$;

create or replace function public.save_inventory_book(p_session_token text, p_item_id uuid, p_actor_character_id uuid, p_patch jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare v_item public.inventory_items;
begin
  if not(p_patch ? 'bookData') then raise exception 'Book content is required.'; end if;
  select * into v_item from public.inventory_items where id=p_item_id;
  if v_item.id is null then raise exception 'Book not found.'; end if;
  if v_item.property_id is not null or public.inventory_portable_property_root(v_item.id) is not null then
    return public.update_house_inventory_item_state(p_session_token,p_item_id,p_actor_character_id,p_patch);
  end if;
  return public.update_inventory_item_state(p_session_token,p_item_id,p_patch);
end $$;
revoke all on function public.save_library_book(text,uuid,uuid,jsonb), public.save_inventory_book(text,uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.save_library_book(text,uuid,uuid,jsonb) to anon,authenticated;
grant execute on function public.save_inventory_book(text,uuid,uuid,jsonb) to anon,authenticated;
-- BOOK_INVENTORY_CREATE_END

-- Controlled workbook imports and their recoverable snapshots.
create table if not exists public.item_workbook_versions (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('import','export','configuration')),
  approved_by uuid references public.profiles(id) on delete set null,
  approver_name text not null,
  created_at timestamptz not null default now(),
  filename text not null,
  original_file bytea,
  before_state jsonb not null,
  approved_state jsonb not null,
  summary jsonb not null
);
alter table public.item_workbook_versions enable row level security;
revoke all on public.item_workbook_versions from public,anon,authenticated;

create or replace function public.item_workbook_snapshot()
returns jsonb language sql stable set search_path=public,pg_temp as $$
  select jsonb_build_object(
    'catalog',coalesce((select jsonb_agg(public.catalog_record_to_json(c) order by c.id) from public.item_catalog c),'[]'::jsonb),
    'loot',coalesce((select jsonb_agg(public.loot_item_record_to_json(l) || jsonb_build_object(
      'catalogId',coalesce(l.catalog_item_id,(select c.id from public.item_catalog c
        where c.item_key=public.catalog_key_for_name(l.item_name) limit 1))) order by l.id) from public.loot_items l),'[]'::jsonb),
    'conversions',coalesce((
      select jsonb_agg(jsonb_build_object('name',coalesce(r.item_name,d.item_name),
        'convertible',r.recipe_key is not null,
        'convertScaleItem',coalesce(r.scale_item_name,''),
        'convertScaleNumber',coalesce(r.scale_quantity,0),
        'dragonFragment',d.item_key is not null) order by coalesce(r.recipe_key,d.item_key))
      from (select * from public.material_conversion_recipes where is_active) r
      full join (select * from public.dragon_scale_fragment_catalog where is_active) d on d.item_key=r.recipe_key
    ),'[]'::jsonb),
    'settings',coalesce((select settings from public.loot_workbook_settings where id='default'),'{}'::jsonb),
    'biomes',coalesce((select settings->'biomes' from public.loot_workbook_settings where id='default'),'["Any","Caves","Goblins","Elven","Volcano","Mountains","Snow","Voidlands"]'::jsonb),
    'difficulties',coalesce((select settings->'difficulties' from public.loot_workbook_settings where id='default'),'[1,2,3,4,5]'::jsonb))
$$;
revoke execute on function public.item_workbook_snapshot() from public,anon,authenticated;

create or replace function public.get_item_workbook_state(
  p_session_token text, p_version uuid default null, p_variant text default 'approved'
)
returns jsonb language plpgsql stable security definer set search_path=public,pg_temp as $$
declare v_state jsonb; v_version public.item_workbook_versions;
begin
  perform public.require_dm_profile(p_session_token);
  if p_version is not null then
    select * into v_version from public.item_workbook_versions where id=p_version;
    if not found then raise exception 'Workbook version not found.'; end if;
    if p_variant='original' then
      if v_version.original_file is null then raise exception 'This version has no original upload.'; end if;
      return jsonb_build_object('data',encode(v_version.original_file,'base64'),'filename',v_version.filename);
    elsif p_variant='before' then return v_version.before_state;
    elsif p_variant='approved' then return v_version.approved_state;
    else raise exception 'Choose a valid workbook version.'; end if;
  end if;
  v_state := public.item_workbook_snapshot();
  return v_state || jsonb_build_object('fingerprint',md5(v_state::text),'history',(
    select coalesce(jsonb_agg(jsonb_build_object('id',id,'kind',kind,'createdAt',created_at,
      'actor',approver_name,'filename',filename,'summary',summary) order by created_at desc),'[]'::jsonb)
    from (select id,kind,created_at,approver_name,filename,summary from public.item_workbook_versions order by created_at desc,id desc limit 100) history
  ));
end
$$;

create or replace function public.write_item_workbook_loot(p_patch jsonb, p_loot uuid, p_catalog uuid, p_state jsonb)
returns void language plpgsql set search_path=public,pg_temp as $$
declare
  v_catalog public.item_catalog;
  v_old public.loot_items;
  v_pool uuid;
  v_biomes text[];
  v_rarity public.item_rarity := (p_patch->>'rarity')::public.item_rarity;
  v_type text := p_patch->>'type';
  v_name text := p_patch->>'name';
  v_active boolean := (p_patch->>'active')::boolean;
  v_weight numeric := (p_patch->>'weight')::numeric;
  v_min numeric := (p_patch->>'minQuantity')::numeric;
  v_max numeric := (p_patch->>'maxQuantity')::numeric;
  v_min_diff int := (p_patch->>'minDifficulty')::int;
  v_max_diff int := (p_patch->>'maxDifficulty')::int;
  v_approved boolean := (p_patch->>'ascendantApproved')::boolean;
  v_legacy boolean;
  v_link uuid;
begin
  select * into v_old from public.loot_items where id=p_loot for update;
  if p_loot is not null and v_old.id is null then raise exception 'The loot entry no longer exists.'; end if;
  select * into v_catalog from public.item_catalog where id=coalesce(p_catalog,v_old.catalog_item_id);
  v_legacy := v_old.id is not null and v_old.catalog_item_id is null and row(v_name,v_type,v_rarity) is not distinct from
    row(v_old.item_name,v_old.item_type,v_old.rarity);
  if p_catalog is not null and (v_catalog.id is null
     or (v_old.catalog_item_id is not null and v_old.catalog_item_id<>p_catalog)
     or (row(v_catalog.item_name,v_catalog.item_type,v_catalog.rarity) is distinct from row(v_name,v_type,v_rarity) and not v_legacy)) then
    raise exception 'The loot identity must match its catalog definition.';
  end if;
  if v_name is null or length(v_name) not between 1 and 120 or v_type is null or public.normalize_item_type(v_type)<>v_type
    or v_rarity is null or v_active is null or v_approved is null or v_weight is null or v_weight not between 0 and 1000000000
    or v_min is null or v_max is null or v_min<0.5 or v_max<v_min or v_max>1000000000 or mod(v_min,0.5)<>0 or mod(v_max,0.5)<>0
    or v_min_diff is null or v_max_diff is null or not (p_state->'difficulties' @> jsonb_build_array(v_min_diff,v_max_diff)) or v_max_diff<v_min_diff
    or jsonb_typeof(p_patch->'biomes') is distinct from 'array' or jsonb_typeof(p_patch->'stackable') is distinct from 'boolean'
    or jsonb_typeof(p_patch->'towerBaseOnly') is distinct from 'boolean' or length(coalesce(p_patch->>'notes',''))>1500 then
    raise exception 'Review loot quantities, weights, type, and difficulty range.';
  end if;
  if v_active and v_catalog.id is not null and not v_catalog.is_active then raise exception 'Restore this catalog item before enabling its loot.'; end if;
  if v_active and v_rarity::text='Ascendant' and (not v_approved or v_weight<=0) then raise exception 'Approve an independent positive Ascendant weight.'; end if;
  if p_loot is null and v_catalog.id is null then raise exception 'Create a catalog definition before enabling loot.'; end if;
  if v_old.id is null or v_old.catalog_item_id is not null or not v_legacy then
    v_link := v_catalog.id;
  end if;
  if v_link is not null and v_type<>'currency' and
    (mod(v_min,v_catalog.quantity_step)<>0 or mod(v_max,v_catalog.quantity_step)<>0
     or ((not v_catalog.is_stackable or v_type in ('storage','pet','book','spell book')) and (v_min<>1 or v_max<>1))) then
    raise exception 'Loot quantities must match catalog units. Individual items are granted one at a time.';
  end if;
  if v_type='currency' and (v_old.id is null or not public.is_currency_loot_item(v_old) or lower(v_old.item_name)<>lower(v_name)) then
    raise exception 'Currency loot must use an existing configured wallet unit.';
  end if;
  if exists(select 1 from public.loot_items i where lower(trim(i.item_name))=lower(trim(v_name)) and i.id is distinct from p_loot) then
    raise exception 'Another loot entry already uses that name.';
  end if;
  select array_agg(value order by ord) into v_biomes from jsonb_array_elements_text(p_patch->'biomes') with ordinality biome(value,ord);
  if cardinality(coalesce(v_biomes,'{}')) not between 1 and 30 or not p_state->'biomes' @> to_jsonb(v_biomes)
    or cardinality(v_biomes)<>(select count(distinct entry) from unnest(v_biomes) entry) then raise exception 'Choose valid, unique biomes.'; end if;
  v_pool := v_old.pool_id;
  if v_old.id is null or v_old.item_type<>v_type then
    insert into public.loot_pools(pool_key,name,description,display_order)
    values ('catalog-'||replace(v_type,' ','-'),initcap(v_type)||' Catalog','Workbook loot group.',100)
    on conflict (pool_key) do nothing;
    select id into v_pool from public.loot_pools where pool_key='catalog-'||replace(v_type,' ','-');
  end if;
  insert into public.loot_items(id,pool_id,item_name,item_type,rarity,generator_biomes,difficulty_min,difficulty_max,loot_weight,
    tower_base_only,is_stackable,min_quantity,max_quantity,notes,is_active,catalog_item_id,ascendant_approved)
  values (coalesce(p_loot,gen_random_uuid()),v_pool,v_name,v_type,v_rarity,v_biomes,v_min_diff,v_max_diff,v_weight,
    (p_patch->>'towerBaseOnly')::boolean,(p_patch->>'stackable')::boolean,v_min,v_max,coalesce(p_patch->>'notes',''),v_active,
    v_link,v_approved)
  on conflict (id) do update set pool_id=excluded.pool_id,item_name=excluded.item_name,item_type=excluded.item_type,rarity=excluded.rarity,
    generator_biomes=excluded.generator_biomes,difficulty_min=excluded.difficulty_min,difficulty_max=excluded.difficulty_max,
    loot_weight=excluded.loot_weight,tower_base_only=excluded.tower_base_only,is_stackable=excluded.is_stackable,
    min_quantity=excluded.min_quantity,max_quantity=excluded.max_quantity,notes=excluded.notes,is_active=excluded.is_active,
    catalog_item_id=excluded.catalog_item_id,ascendant_approved=excluded.ascendant_approved
  where (to_jsonb(loot_items)-array['updated_at','created_at']) is distinct from (to_jsonb(excluded)-array['updated_at','created_at']);
end
$$;
revoke execute on function public.write_item_workbook_loot(jsonb,uuid,uuid,jsonb) from public,anon,authenticated;

create or replace function public.apply_item_workbook(
  p_session_token text, p_fingerprint text, p_changes jsonb, p_filename text, p_original text,
  p_kind text default 'import', p_validate boolean default false
)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare
  v_dm public.profiles;
  v_before jsonb; v_after jsonb; v_row jsonb; v_patch jsonb; v_result jsonb;
  v_catalog_id uuid; v_loot uuid; v_item public.item_catalog; v_catalog_before public.item_catalog;
  v_recipe jsonb; v_recipe_key text; v_old_key text; v_scale text; v_summary jsonb; v_version uuid;
  v_file bytea; v_label text; v_action text;
begin
  v_dm := public.require_dm_profile(p_session_token);
  if p_kind is null or p_kind not in ('import','configuration','export') or jsonb_typeof(p_changes) is distinct from 'array'
    or jsonb_array_length(p_changes)>2500 or (p_kind='export' and p_changes<>'[]'::jsonb)
    or length(coalesce(p_filename,''))>160 or length(coalesce(p_original,''))>1200000 then raise exception 'Invalid or oversized workbook request.'; end if;
  if p_kind='import' and not p_validate then
    v_file := decode(coalesce(p_original,''),'base64');
    if octet_length(v_file) not between 4 and 900000 or substring(v_file for 4)<>decode('504b0304','hex') then
      raise exception 'The original .xlsx file is required.';
    end if;
  elsif p_original is not null then raise exception 'Unexpected workbook data.'; end if;
  lock table public.item_catalog,public.loot_items,public.material_conversion_recipes,public.dragon_scale_fragment_catalog in share row exclusive mode;
  v_before := public.item_workbook_snapshot();
  if p_fingerprint is distinct from md5(v_before::text) then raise exception 'The catalog or loot configuration changed. Review the file again.' using errcode='40001'; end if;
  begin
    for v_row in select value from jsonb_array_elements(p_changes) with ordinality change(value,position)
      order by (value->'patch'->>'type' in ('material','ore')) desc nulls last,position loop
      v_label := left(coalesce(v_row->>'name','Item'),120);
      v_catalog_id := nullif(v_row->>'catalogId','')::uuid;
      v_loot := nullif(v_row->>'lootId','')::uuid;
      v_action := v_row->>'action';
      v_patch := v_row->'patch';
      select * into v_catalog_before from public.item_catalog where id=v_catalog_id;
      if v_action is not null then
        if v_action not in ('archive','remove') or v_catalog_id is null and v_loot is null then raise exception 'Invalid missing-item action.'; end if;
        if v_action='remove' and v_catalog_id is not null then
          if exists (select 1 from public.inventory_items i where i.item_catalog_id=v_catalog_id)
            or exists (select 1 from public.market_products i where i.stocked_catalog_item_id=v_catalog_id or i.catalog_item_key=v_catalog_before.item_key)
            or exists (select 1 from public.loot_items i where i.catalog_item_id=v_catalog_id or lower(i.item_name)=lower(v_catalog_before.item_name))
            or exists (select 1 from public.material_conversion_recipes i where i.recipe_key=v_catalog_before.item_key or lower(i.item_name)=lower(v_catalog_before.item_name) or lower(i.scale_item_name)=lower(v_catalog_before.item_name))
            or exists (select 1 from public.dragon_scale_fragment_catalog i where i.item_key=v_catalog_before.item_key or lower(i.item_name)=lower(v_catalog_before.item_name))
            or exists (select 1 from public.daily_reward_schedule i where i.item_catalog_id=v_catalog_id)
            or exists (select 1 from public.daily_reward_claims i where i.item_catalog_id=v_catalog_id)
            or exists (select 1 from public.city_construction_requirements i where i.item_catalog_id=v_catalog_id)
            or exists (select 1 from public.city_construction_contributions i where i.item_catalog_id=v_catalog_id)
            or v_catalog_before.item_key not like 'dm:%' then raise exception 'This definition has references or belongs to the original catalog. Archive it instead.'; end if;
          delete from public.item_catalog where id=v_catalog_id;
        elsif v_catalog_id is not null then
          if v_catalog_before.is_active then
            perform public.save_item_catalog_definition(p_session_token,v_catalog_id,null,jsonb_build_object('active',false,'expectedRevision',v_catalog_before.revision));
          end if;
          update public.loot_items set is_active=false where is_active and (catalog_item_id=v_catalog_id
            or (catalog_item_id is null and lower(item_name)=lower(v_catalog_before.item_name)));
        elsif v_loot is not null then
          update public.loot_items set is_active=false where id=v_loot and is_active;
        end if;
        continue;
      end if;
      if v_patch is not null then
        if v_catalog_id is null and exists(select 1 from public.item_catalog where lower(item_name)=lower(v_patch->>'name')) then
          raise exception 'A definition already uses this name. Use its Catalog ID.';
        end if;
        v_result := public.save_item_catalog_definition(p_session_token,v_catalog_id,null,v_patch);
        v_catalog_id := (v_result->>'id')::uuid;
      end if;
      select * into v_item from public.item_catalog where id=v_catalog_id;
      if v_row ? 'loot' then perform public.write_item_workbook_loot(v_row->'loot',v_loot,v_catalog_id,v_before); end if;
      if v_item.id is not null and not v_item.is_active then
        update public.loot_items set is_active=false where is_active and (catalog_item_id=v_item.id
          or (catalog_item_id is null and lower(item_name)=lower(v_item.item_name)));
      end if;
      v_recipe := v_row->'conversion';
      if v_item.id is not null and (v_recipe is not null or v_catalog_before.item_name is distinct from v_item.item_name and v_catalog_before.id is not null) then
        v_old_key := public.catalog_key_for_name(coalesce(v_catalog_before.item_name,v_item.item_name));
        v_recipe_key := public.catalog_key_for_name(v_item.item_name);
        if v_recipe is null then
          select value - 'name' into v_recipe from jsonb_array_elements(v_before->'conversions') value where lower(value->>'name')=lower(v_catalog_before.item_name);
        end if;
        if v_recipe is not null then
          if coalesce((v_recipe->>'convertible')::boolean,false) then
            v_scale := v_recipe->>'convertScaleItem';
            if not exists(select 1 from public.item_catalog where lower(item_name)=lower(v_scale) and item_type in ('ore','material')) then
              raise exception 'Choose an existing scale or material for the conversion.';
            end if;
            perform public.upsert_material_conversion_recipe(v_recipe_key,v_item.item_name,v_item.item_type,v_item.rarity::text,
              coalesce(nullif(v_item.material,''),regexp_replace(v_scale,' Scale$','','i')),v_scale,(v_recipe->>'convertScaleNumber')::numeric,100);
          else update public.material_conversion_recipes set is_active=false where recipe_key=v_recipe_key and is_active;
          end if;
          if coalesce((v_recipe->>'dragonFragment')::boolean,false) then
            perform public.upsert_dragon_scale_fragment(v_item.item_name,v_item.item_type,v_item.rarity::text,100);
          else update public.dragon_scale_fragment_catalog set is_active=false where item_key=v_recipe_key and is_active;
          end if;
          if v_old_key<>v_recipe_key then
            update public.material_conversion_recipes set is_active=false where recipe_key=v_old_key and is_active;
            update public.dragon_scale_fragment_catalog set is_active=false where item_key=v_old_key and is_active;
          end if;
        end if;
      end if;
    end loop;
    if (select count(*) from public.loot_items)>999 then raise exception 'The Excel layout supports 999 configured loot entries.'; end if;
    if p_validate then raise sqlstate 'ZX001'; end if;
  exception when sqlstate 'ZX001' then
    return jsonb_build_object('valid',true);
  when others then
    raise exception '%: %', coalesce(v_label,'Workbook'), SQLERRM using errcode=SQLSTATE;
  end;
  v_after := public.item_workbook_snapshot();
  v_summary := jsonb_build_object('entries',jsonb_array_length(p_changes),'catalog',jsonb_array_length(v_after->'catalog'),
    'loot',jsonb_array_length(v_after->'loot'),'changed',v_before<>v_after,
    'new',(select count(*) from jsonb_array_elements(p_changes) item where item->>'kind'='new'),
    'retired',(select count(*) from jsonb_array_elements(p_changes) item where item ? 'action'));
  insert into public.item_workbook_versions(kind,approved_by,approver_name,filename,original_file,before_state,approved_state,summary)
  values(p_kind,v_dm.id,v_dm.display_name,coalesce(p_filename,'Item workbook.xlsx'),v_file,v_before,v_after,v_summary)
  returning id into v_version;
  return jsonb_build_object('id',v_version,'summary',v_summary);
end
$$;
revoke execute on function public.get_item_workbook_state(text,uuid,text) from public,anon,authenticated;
revoke execute on function public.apply_item_workbook(text,text,jsonb,text,text,text,boolean) from public,anon,authenticated;
grant execute on function public.get_item_workbook_state(text,uuid,text) to anon,authenticated;
grant execute on function public.apply_item_workbook(text,text,jsonb,text,text,text,boolean) to anon,authenticated;

create or replace function public.sync_catalog_workbook_loot()
returns trigger language plpgsql set search_path=public,pg_temp as $$
begin
  if row(new.item_name,new.item_type,new.rarity,new.is_active,new.is_stackable,new.quantity_step)
    is not distinct from row(old.item_name,old.item_type,old.rarity,old.is_active,old.is_stackable,old.quantity_step) then return new; end if;
  if new.item_name is distinct from old.item_name and exists(select 1 from public.loot_items where catalog_item_id=new.id)
    and exists(select 1 from public.loot_items where catalog_item_id is distinct from new.id and lower(item_name)=lower(new.item_name)) then
    raise exception 'Another loot entry already uses that name.';
  end if;
  update public.loot_items set item_name=new.item_name,item_type=new.item_type,rarity=new.rarity,is_stackable=new.is_stackable,
    is_active=is_active and new.is_active and (new.rarity::text<>'Ascendant' or (old.rarity=new.rarity and ascendant_approved))
      and mod(min_quantity,new.quantity_step)=0 and mod(max_quantity,new.quantity_step)=0
      and ((new.is_stackable and new.item_type not in ('pet','storage','book','spell book')) or (min_quantity=1 and max_quantity=1)),
    ascendant_approved=ascendant_approved and old.rarity=new.rarity
  where catalog_item_id=new.id;
  if old.is_active and not new.is_active then
    update public.loot_items set is_active=false
    where catalog_item_id is null and is_active and lower(item_name)=lower(old.item_name);
  end if;
  return new;
end
$$;
revoke execute on function public.sync_catalog_workbook_loot() from public,anon,authenticated;
drop trigger if exists sync_catalog_workbook_loot_trigger on public.item_catalog;
create trigger sync_catalog_workbook_loot_trigger after update of item_name,item_type,rarity,is_active,is_stackable,quantity_step
on public.item_catalog for each row execute function public.sync_catalog_workbook_loot();

-- AVAILABILITY_AND_SESSIONS_BEGIN
-- This installation hosts one campaign. The explicit roster is independent of character count.
create table if not exists public.campaign_schedule_settings (
  id boolean primary key default true check (id),
  time_zone text not null default 'America/New_York'
);
create table if not exists public.campaign_schedule_members (
  user_id uuid primary key references public.profiles(id) on delete cascade
);
create table if not exists public.campaign_weekly_availability (
  user_id uuid not null references public.profiles(id) on delete cascade,
  effective_from date not null,
  weekdays integer[] not null check (cardinality(weekdays) <= 7 and weekdays <@ array[0,1,2,3,4,5,6] and array_position(weekdays, null) is null),
  primary key (user_id, effective_from)
);
create table if not exists public.campaign_availability_overrides (
  user_id uuid not null references public.profiles(id) on delete cascade,
  available_date date not null,
  status text not null check (status in ('available', 'unavailable')),
  primary key (user_id, available_date)
);
create table if not exists public.campaign_blocked_dates (
  blocked_date date primary key,
  reason text not null default '' check (length(reason) <= 500)
);
create table if not exists public.campaign_scheduled_sessions (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(trim(title)) between 1 and 120),
  session_date date not null,
  starts_at timestamptz not null,
  ends_at timestamptz,
  time_zone text not null,
  description text not null default '' check (length(description) <= 8000),
  location text not null default '' check (length(location) <= 1000),
  status text not null default 'scheduled' check (status in ('scheduled', 'cancelled')),
  version integer not null default 1,
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (ends_at is null or (ends_at > starts_at and ends_at <= starts_at + interval '24 hours'))
);
create unique index if not exists campaign_one_session_per_date on public.campaign_scheduled_sessions(session_date) where status = 'scheduled';
create index if not exists campaign_sessions_chronological on public.campaign_scheduled_sessions(starts_at, id);
create table if not exists public.campaign_session_rsvps (
  session_id uuid not null references public.campaign_scheduled_sessions(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  response text not null check (response in ('attending', 'maybe', 'declined')),
  primary key (session_id, user_id)
);

do $$
declare v_first boolean;
begin
  insert into public.campaign_schedule_settings(id) values (true) on conflict do nothing returning id into v_first;
  if v_first then
    insert into public.campaign_schedule_members(user_id)
    select p.id from public.profiles p where p.role = 'player' and exists (
      select 1 from public.characters c where c.owner_user_id = p.id and c.kind = 'player'
    ) on conflict do nothing;
  end if;
end $$;

alter table public.campaign_schedule_settings enable row level security;
alter table public.campaign_schedule_members enable row level security;
alter table public.campaign_weekly_availability enable row level security;
alter table public.campaign_availability_overrides enable row level security;
alter table public.campaign_blocked_dates enable row level security;
alter table public.campaign_scheduled_sessions enable row level security;
alter table public.campaign_session_rsvps enable row level security;
revoke all on public.campaign_schedule_settings, public.campaign_schedule_members, public.campaign_weekly_availability,
  public.campaign_availability_overrides, public.campaign_blocked_dates, public.campaign_scheduled_sessions,
  public.campaign_session_rsvps from public, anon, authenticated;

create or replace function public.schedule_actor(p_session_token text, p_dm_only boolean default false)
returns public.profiles language plpgsql security definer set search_path = public, pg_temp as $$
declare v_actor public.profiles;
begin
  select * into v_actor from public.profile_from_campaign_session(p_session_token);
  if v_actor.id is null then raise exception 'Log in to view the campaign calendar.' using errcode = '28000'; end if;
  if p_dm_only and v_actor.role <> 'dm' then raise exception 'Only the DM can manage the campaign schedule.' using errcode = '42501'; end if;
  if v_actor.role <> 'dm' and not exists (select 1 from public.campaign_schedule_members m where m.user_id = v_actor.id) then
    raise exception 'The DM has not added you to the scheduling roster.' using errcode = '42501';
  end if;
  return v_actor;
end $$;

create or replace function public.schedule_local_instant(p_day date, p_time text, p_zone text, p_fold text default 'earlier')
returns timestamptz language plpgsql stable set search_path = public, pg_temp as $$
declare v_local timestamp; v_candidates timestamptz[];
begin
  if p_day is null or p_time is null or p_time !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or p_fold not in ('earlier','later') or p_fold is null then
    raise exception 'Choose a valid date, start time, and repeated-hour preference.';
  end if;
  if not exists(select 1 from pg_catalog.pg_timezone_names z where z.name = p_zone) then raise exception 'Unknown campaign time zone.'; end if;
  v_local := p_day + p_time::time;
  -- Ask PostgreSQL's time-zone engine for the offsets around this date, not a fixed DST assumption.
  select array_agg(c.instant order by c.instant) into v_candidates from (
    select distinct (v_local - ((probe at time zone p_zone) - (probe at time zone 'UTC'))) at time zone 'UTC' as instant
    from generate_series((v_local at time zone 'UTC') - interval '36 hours', (v_local at time zone 'UTC') + interval '36 hours', interval '6 hours') probe
  ) c where c.instant at time zone p_zone = v_local;
  if coalesce(cardinality(v_candidates),0) = 0 then raise exception 'That local time does not exist because the clocks change. Choose another time.'; end if;
  return case when p_fold = 'later' then v_candidates[cardinality(v_candidates)] else v_candidates[1] end;
end $$;

create or replace function public.schedule_session_json(p_session public.campaign_scheduled_sessions)
returns jsonb language sql stable set search_path = public, pg_temp as $$
  select jsonb_build_object('id', p_session.id, 'title', p_session.title, 'date', p_session.session_date,
    'startsAt', p_session.starts_at, 'endsAt', p_session.ends_at, 'timeZone', p_session.time_zone,
    'description', p_session.description, 'location', p_session.location, 'status', p_session.status, 'version', p_session.version,
    'rsvps', (select coalesce(jsonb_agg(jsonb_build_object('userId',r.user_id,'response',r.response) order by r.user_id),'[]'::jsonb)
      from public.campaign_session_rsvps r join public.campaign_schedule_members m on m.user_id = r.user_id where r.session_id = p_session.id))
$$;

create or replace function public.get_campaign_schedule(
  p_session_token text, p_start date, p_end date, p_session_id uuid default null, p_history_before uuid default null
)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare v_actor public.profiles; v_zone text; v_today date; v_cursor public.campaign_scheduled_sessions;
begin
  v_actor := public.schedule_actor(p_session_token);
  select s.time_zone into v_zone from public.campaign_schedule_settings s where s.id;
  v_today := (now() at time zone v_zone)::date;
  if p_start is null or p_end is null or p_end < p_start or p_end - p_start > 62 then raise exception 'Choose a calendar range of no more than 63 days.'; end if;
  if p_history_before is not null then select * into v_cursor from public.campaign_scheduled_sessions where id = p_history_before; end if;
  return jsonb_build_object(
    'viewerId',v_actor.id,'today',v_today,'timeZone',v_zone,
    'members',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'name',p.display_name) order by p.display_name,p.id),'[]'::jsonb)
      from public.campaign_schedule_members m join public.profiles p on p.id=m.user_id where p.role='player'),
    'eligiblePlayers',case when v_actor.role='dm' then (select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'name',p.display_name) order by p.display_name,p.id),'[]'::jsonb) from public.profiles p where p.role='player') else '[]'::jsonb end,
    'rules',(select coalesce(jsonb_agg(jsonb_build_object('userId',r.user_id,'effectiveFrom',r.effective_from,'weekdays',r.weekdays) order by r.effective_from),'[]'::jsonb)
      from public.campaign_weekly_availability r join public.campaign_schedule_members m on m.user_id=r.user_id
      where r.effective_from between p_start and p_end or r.effective_from between v_today and v_today+90
        or r.effective_from=(select max(old.effective_from) from public.campaign_weekly_availability old where old.user_id=r.user_id and old.effective_from<=p_start)
        or r.effective_from=(select max(old.effective_from) from public.campaign_weekly_availability old where old.user_id=r.user_id and old.effective_from<=v_today)),
    'overrides',(select coalesce(jsonb_agg(jsonb_build_object('userId',o.user_id,'date',o.available_date,'status',o.status)),'[]'::jsonb)
      from public.campaign_availability_overrides o join public.campaign_schedule_members m on m.user_id=o.user_id
      where o.available_date between p_start and p_end or o.available_date between v_today and v_today+90),
    'blocks',(select coalesce(jsonb_agg(jsonb_build_object('date',b.blocked_date,'reason',b.reason)),'[]'::jsonb) from public.campaign_blocked_dates b
      where b.blocked_date between p_start and p_end or b.blocked_date between v_today and v_today+90),
    'sessions',(select coalesce(jsonb_agg(public.schedule_session_json(s) order by s.starts_at),'[]'::jsonb) from public.campaign_scheduled_sessions s where s.status='scheduled'
      and (s.starts_at < ((p_end+1)::timestamp at time zone v_zone) and coalesce(s.ends_at,s.starts_at+interval '1 minute') > (p_start::timestamp at time zone v_zone)
        or s.starts_at < ((v_today+91)::timestamp at time zone v_zone) and coalesce(s.ends_at,s.starts_at+interval '1 minute') > (v_today::timestamp at time zone v_zone))),
    'upcoming',(select coalesce(jsonb_agg(public.schedule_session_json(s) order by s.starts_at),'[]'::jsonb) from (
      select * from public.campaign_scheduled_sessions where status='scheduled' and coalesce(ends_at,starts_at)>=now() order by starts_at limit 12) s),
    'history',(select coalesce(jsonb_agg(public.schedule_session_json(s) order by s.starts_at desc,s.id desc),'[]'::jsonb) from (
      select * from public.campaign_scheduled_sessions s where (s.status='cancelled' or coalesce(s.ends_at,s.starts_at)<now())
        and (p_history_before is null or (s.starts_at,s.id)<(v_cursor.starts_at,v_cursor.id)) order by s.starts_at desc,s.id desc limit 21) s),
    'requestedSession',(select public.schedule_session_json(s) from public.campaign_scheduled_sessions s where s.id=p_session_id)
  );
end $$;

create or replace function public.save_campaign_availability(p_session_token text, p_changes jsonb)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_actor public.profiles; v_today date; v_change jsonb; v_day date; v_status text;
begin
  v_actor := public.schedule_actor(p_session_token);
  perform 1 from public.campaign_schedule_settings where id for update;
  v_actor := public.schedule_actor(p_session_token);
  select (now() at time zone s.time_zone)::date into v_today from public.campaign_schedule_settings s where s.id;
  if jsonb_typeof(p_changes) is distinct from 'array' or jsonb_array_length(p_changes)>366 then raise exception 'Save no more than 366 date changes at once.'; end if;
  if jsonb_array_length(p_changes)=0 then return; end if;
  for v_change in select value from jsonb_array_elements(p_changes) loop
    v_day := (v_change->>'date')::date; v_status := v_change->>'status';
    if v_day is null or v_day<v_today or v_day>v_today+730 then raise exception 'Availability can be changed from today through the next two years.'; end if;
    if exists(select 1 from public.campaign_blocked_dates b where b.blocked_date=v_day) then raise exception 'That date is blocked by the DM. Your existing availability is preserved.'; end if;
    if v_status='inherit' then delete from public.campaign_availability_overrides where user_id=v_actor.id and available_date=v_day;
    elsif v_status in ('available','unavailable') then
      insert into public.campaign_availability_overrides(user_id,available_date,status) values(v_actor.id,v_day,v_status)
      on conflict(user_id,available_date) do update set status=excluded.status;
    else raise exception 'Unknown availability state.'; end if;
  end loop;
  perform public.touch_app_live_update('availability');
end $$;

create or replace function public.save_campaign_weekly_availability(p_session_token text, p_weekdays integer[])
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_actor public.profiles; v_today date; v_days integer[];
begin
  v_actor := public.schedule_actor(p_session_token);
  perform 1 from public.campaign_schedule_settings where id for update;
  v_actor := public.schedule_actor(p_session_token);
  select (now() at time zone s.time_zone)::date into v_today from public.campaign_schedule_settings s where s.id;
  if p_weekdays is null or cardinality(p_weekdays)>7 or not p_weekdays <@ array[0,1,2,3,4,5,6] or array_position(p_weekdays,null) is not null then raise exception 'Choose weekdays from Sunday through Saturday.'; end if;
  select coalesce(array_agg(distinct d order by d),array[]::integer[]) into v_days from unnest(p_weekdays) d;
  if (select r.weekdays from public.campaign_weekly_availability r where r.user_id=v_actor.id and r.effective_from<=v_today order by r.effective_from desc limit 1) is not distinct from v_days then return; end if;
  insert into public.campaign_weekly_availability(user_id,effective_from,weekdays) values(v_actor.id,v_today,v_days)
  on conflict(user_id,effective_from) do update set weekdays=excluded.weekdays;
  perform public.touch_app_live_update('availability');
end $$;

create or replace function public.save_campaign_schedule_settings(p_session_token text, p_zone text, p_members uuid[])
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_actor public.profiles; v_old_zone text;
begin
  v_actor := public.schedule_actor(p_session_token,true);
  select s.time_zone into v_old_zone from public.campaign_schedule_settings s where s.id for update;
  if not exists(select 1 from pg_catalog.pg_timezone_names z where z.name=p_zone) then raise exception 'Choose a valid IANA time zone.'; end if;
  if p_members is null or cardinality(p_members)>200 or array_position(p_members,null) is not null
    or exists(select 1 from unnest(p_members) u where not exists(select 1 from public.profiles p where p.id=u and p.role='player')) then raise exception 'Choose valid player accounts for the campaign roster.'; end if;
  if p_zone<>v_old_zone and exists(select 1 from public.campaign_scheduled_sessions s where s.status='scheduled' and coalesce(s.ends_at,s.starts_at)>=now()) then
    raise exception 'Cancel or finish upcoming sessions before changing the campaign time zone.';
  end if;
  update public.campaign_schedule_settings set time_zone=p_zone where id;
  delete from public.campaign_schedule_members where not(user_id=any(p_members));
  insert into public.campaign_schedule_members(user_id) select distinct u from unnest(p_members) u on conflict do nothing;
  perform public.touch_app_live_update('availability');
end $$;

create or replace function public.save_campaign_blocked_dates(p_session_token text, p_changes jsonb)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_actor public.profiles; v_today date; v_zone text; v_change jsonb; v_day date;
begin
  v_actor := public.schedule_actor(p_session_token,true);
  select s.time_zone into v_zone from public.campaign_schedule_settings s where s.id for update;
  v_today := (now() at time zone v_zone)::date;
  if jsonb_typeof(p_changes) is distinct from 'array' or jsonb_array_length(p_changes)>366 then raise exception 'Block no more than 366 dates at once.'; end if;
  for v_change in select value from jsonb_array_elements(p_changes) loop
    v_day := (v_change->>'date')::date;
    if jsonb_typeof(v_change->'blocked') is distinct from 'boolean' then raise exception 'Specify whether each date is blocked.'; end if;
    if v_day is null or v_day<v_today or v_day>v_today+730 then raise exception 'Choose a date from today through the next two years.'; end if;
    if (v_change->>'blocked')::boolean then
      if exists(select 1 from public.campaign_scheduled_sessions s where s.status='scheduled'
        and s.starts_at<((v_day+1)::timestamp at time zone v_zone)
        and coalesce(s.ends_at,s.starts_at+interval '1 minute')>(v_day::timestamp at time zone v_zone)) then
        raise exception 'Cancel or reschedule the existing session before blocking this date.';
      end if;
      insert into public.campaign_blocked_dates(blocked_date,reason) values(v_day,coalesce(v_change->>'reason',''))
      on conflict(blocked_date) do update set reason=excluded.reason;
    else delete from public.campaign_blocked_dates where blocked_date=v_day; end if;
  end loop;
  perform public.touch_app_live_update('availability');
end $$;

create or replace function public.save_campaign_session(p_session_token text, p_session_id uuid, p_expected_version integer, p_details jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare v_actor public.profiles; v_zone text; v_old public.campaign_scheduled_sessions; v_session public.campaign_scheduled_sessions;
  v_day date; v_start timestamptz; v_end timestamptz; v_duration integer; v_title text; v_description text; v_location text; v_changed_time boolean; v_notice text;
begin
  v_actor := public.schedule_actor(p_session_token,true);
  select s.time_zone into v_zone from public.campaign_schedule_settings s where s.id for update;
  v_day := (p_details->>'date')::date;
  v_start := public.schedule_local_instant(v_day,p_details->>'time',v_zone,coalesce(p_details->>'fold','earlier'));
  if v_start<=now() or v_day>(now() at time zone v_zone)::date+730 then raise exception 'Choose a future session within the next two years.'; end if;
  v_duration := nullif(p_details->>'duration','')::integer;
  if v_duration is not null and (v_duration<1 or v_duration>1440) then raise exception 'Duration must be between 1 and 1440 minutes.'; end if;
  v_end := case when v_duration is not null then v_start+make_interval(mins=>v_duration) end;
  v_title := coalesce(nullif(trim(p_details->>'title'),''),'D&D Session');
  v_description := coalesce(p_details->>'description',''); v_location := coalesce(trim(p_details->>'location'),'');
  if exists(select 1 from public.campaign_blocked_dates b where v_start<((b.blocked_date+1)::timestamp at time zone v_zone)
    and coalesce(v_end,v_start+interval '1 minute')>(b.blocked_date::timestamp at time zone v_zone)) then raise exception 'This session would overlap a DM-blocked date.'; end if;
  if p_session_id is not null then
    select * into v_old from public.campaign_scheduled_sessions where id=p_session_id for update;
    if v_old.id is null then raise exception 'Session not found.'; end if;
    if v_old.status<>'scheduled' then raise exception 'A cancelled session cannot be edited.'; end if;
    if v_old.starts_at<=now() then raise exception 'Past sessions cannot be edited.'; end if;
    if p_expected_version is distinct from v_old.version then raise exception 'This session changed in another window. Reload its details before saving.' using errcode='40001'; end if;
    if (v_old.title,v_old.starts_at,v_old.ends_at,v_old.description,v_old.location) is not distinct from (v_title,v_start,v_end,v_description,v_location) then return public.schedule_session_json(v_old); end if;
  end if;
  if exists(select 1 from public.campaign_scheduled_sessions s where s.status='scheduled' and s.id is distinct from p_session_id
    and (s.session_date=v_day or s.starts_at<coalesce(v_end,v_start+interval '1 minute') and coalesce(s.ends_at,s.starts_at+interval '1 minute')>v_start)) then
    raise exception 'Another session is already scheduled on this date or overlaps this time.';
  end if;
  if p_session_id is null then
    insert into public.campaign_scheduled_sessions(title,session_date,starts_at,ends_at,time_zone,description,location,created_by)
      values(v_title,v_day,v_start,v_end,v_zone,v_description,v_location,v_actor.id) returning * into v_session;
    v_notice := 'Session scheduled';
  else
    v_changed_time := v_old.starts_at is distinct from v_start;
    update public.campaign_scheduled_sessions set title=v_title, session_date=v_day, starts_at=v_start, ends_at=v_end,
      time_zone=v_zone,description=v_description,location=v_location,version=version+1,updated_at=now()
      where id=p_session_id returning * into v_session;
    if v_changed_time then delete from public.campaign_session_rsvps where session_id=p_session_id; end if;
    v_notice := case when v_changed_time then 'Session rescheduled' else 'Session details updated' end;
  end if;
  insert into public.campaign_notifications(recipient_user_id,title,body,notice_kind,source_type,source_id)
  select m.user_id,v_notice,v_session.title||E'\n'||to_char(v_start at time zone v_zone,'FMDay, FMMonth DD, YYYY HH24:MI')||' ('||v_zone||')'
    ||case when coalesce(v_changed_time,false) then E'\nPlease RSVP again for the new time.' else '' end,
    'notice','campaign_session',v_session.id from public.campaign_schedule_members m;
  perform public.touch_app_live_update('availability');
  return public.schedule_session_json(v_session);
end $$;

create or replace function public.cancel_campaign_session(p_session_token text, p_session_id uuid, p_expected_version integer)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_actor public.profiles; v_session public.campaign_scheduled_sessions;
begin
  v_actor := public.schedule_actor(p_session_token,true);
  perform 1 from public.campaign_schedule_settings where id for update;
  select * into v_session from public.campaign_scheduled_sessions where id=p_session_id for update;
  if v_session.id is null then raise exception 'Session not found.'; end if;
  if v_session.version is distinct from p_expected_version then raise exception 'Session changed. Reload before cancelling.' using errcode='40001'; end if;
  if v_session.status='cancelled' then return; end if;
  if coalesce(v_session.ends_at,v_session.starts_at)<=now() then raise exception 'Past sessions cannot be cancelled.'; end if;
  update public.campaign_scheduled_sessions set status='cancelled',version=version+1,updated_at=now() where id=p_session_id;
  insert into public.campaign_notifications(recipient_user_id,title,body,notice_kind,source_type,source_id)
    select m.user_id,'Session cancelled',v_session.title,'notice','campaign_session',p_session_id from public.campaign_schedule_members m;
  perform public.touch_app_live_update('availability');
end $$;

create or replace function public.save_campaign_rsvp(p_session_token text, p_session_id uuid, p_expected_version integer, p_response text)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_actor public.profiles; v_session public.campaign_scheduled_sessions; v_previous text;
begin
  v_actor := public.schedule_actor(p_session_token);
  perform 1 from public.campaign_schedule_settings where id for update;
  v_actor := public.schedule_actor(p_session_token);
  if not exists(select 1 from public.campaign_schedule_members m where m.user_id=v_actor.id) then raise exception 'Only roster players can RSVP.' using errcode='42501'; end if;
  select * into v_session from public.campaign_scheduled_sessions where id=p_session_id for update;
  if v_session.id is null or v_session.status<>'scheduled' or v_session.starts_at<=now() then raise exception 'RSVPs are only open before a scheduled session starts.'; end if;
  if v_session.version is distinct from p_expected_version then raise exception 'The session changed. Reload its time and details before sending your RSVP.' using errcode='40001'; end if;
  if p_response is null or p_response not in ('attending','maybe','declined') then raise exception 'Choose Attending, Maybe, or Cannot Attend.'; end if;
  select r.response into v_previous from public.campaign_session_rsvps r where r.session_id=p_session_id and r.user_id=v_actor.id;
  if v_previous is not distinct from p_response then return; end if;
  insert into public.campaign_session_rsvps(session_id,user_id,response) values(p_session_id,v_actor.id,p_response)
    on conflict(session_id,user_id) do update set response=excluded.response;
  insert into public.campaign_notifications(recipient_user_id,title,body,notice_kind,source_type,source_id)
    select p.id,'Session RSVP updated',v_actor.display_name||': '||case p_response when 'declined' then 'Cannot attend' else initcap(p_response) end||E'\n'||v_session.title,
      'notice','campaign_session',p_session_id from public.profiles p where p.role='dm';
  perform public.touch_app_live_update('availability');
end $$;

revoke all on function public.schedule_actor(text,boolean), public.schedule_local_instant(date,text,text,text),
  public.schedule_session_json(public.campaign_scheduled_sessions) from public,anon,authenticated;
revoke all on function public.get_campaign_schedule(text,date,date,uuid,uuid), public.save_campaign_availability(text,jsonb),
  public.save_campaign_weekly_availability(text,integer[]), public.save_campaign_schedule_settings(text,text,uuid[]),
  public.save_campaign_blocked_dates(text,jsonb), public.save_campaign_session(text,uuid,integer,jsonb),
  public.cancel_campaign_session(text,uuid,integer), public.save_campaign_rsvp(text,uuid,integer,text) from public,anon,authenticated;
grant execute on function public.get_campaign_schedule(text,date,date,uuid,uuid) to anon,authenticated;
grant execute on function public.save_campaign_availability(text,jsonb) to anon,authenticated;
grant execute on function public.save_campaign_weekly_availability(text,integer[]) to anon,authenticated;
grant execute on function public.save_campaign_schedule_settings(text,text,uuid[]) to anon,authenticated;
grant execute on function public.save_campaign_blocked_dates(text,jsonb) to anon,authenticated;
grant execute on function public.save_campaign_session(text,uuid,integer,jsonb) to anon,authenticated;
grant execute on function public.cancel_campaign_session(text,uuid,integer) to anon,authenticated;
grant execute on function public.save_campaign_rsvp(text,uuid,integer,text) to anon,authenticated;
-- AVAILABILITY_AND_SESSIONS_END

create or replace function public.travel_campaign_party(p_session_token text, p_character_ids uuid[], p_destination_key text)
returns integer language plpgsql security definer set search_path = public as $$
declare
  v_location record;
  v_invalid text;
  v_count integer;
begin
  perform public.require_dm_profile(p_session_token);
  if coalesce(cardinality(p_character_ids), 0) not between 1 and 100 or nullif(trim(p_destination_key), '') is null then
    raise exception 'Choose a destination and at least one party member.';
  end if;
  select * into v_location from public.resolve_character_location(p_destination_key, null);
  perform 1 from public.characters where id = any(p_character_ids) order by id for update;
  select string_agg(coalesce(c.name, 'Unknown character'), ', ' order by c.name) into v_invalid
  from (select distinct id from unnest(p_character_ids) ids(id)) input
  left join public.characters c on c.id = input.id
  left join public.profiles owner on owner.id = c.owner_user_id
  where c.kind is distinct from 'player'::public.character_kind or owner.role is distinct from 'player'::public.user_role;
  if v_invalid is not null then raise exception 'These characters are no longer eligible for party travel: %.', v_invalid; end if;
  update public.characters set location_city_key = v_location.location_city_key, location_name = v_location.location_name
  where id = any(p_character_ids)
    and (location_city_key, location_name) is distinct from (v_location.location_city_key, v_location.location_name);
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

create or replace function public.save_character_portrait(p_session_token text, p_character_id uuid, p_image text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_profile public.profiles := public.profile_from_campaign_session(p_session_token);
  v_character public.characters%rowtype;
  v_image bytea;
begin
  if v_profile.id is null then raise exception 'Invalid or expired session.'; end if;
  select * into v_character from public.characters where id = p_character_id for update;
  if v_character.id is null or (v_profile.role <> 'dm' and v_character.owner_user_id is distinct from v_profile.id) then
    raise exception 'You may only change a portrait for a character you manage.';
  end if;
  if p_image is null then
    delete from public.character_portraits where character_id = p_character_id;
  else
    if length(p_image) > 349528 then raise exception 'Portrait is too large.'; end if;
    v_image := decode(p_image, 'base64');
    if octet_length(v_image) not between 32 and 262144
      or substring(v_image from 1 for 4) <> decode('52494646','hex')
      or substring(v_image from 9 for 8) <> decode('5745425056503820','hex')
      or substring(v_image from 24 for 7) <> decode('9d012a80018001','hex')
    then raise exception 'Upload an optimized portrait through the character sheet.'; end if;
    insert into public.character_portraits(character_id, image) values (p_character_id, v_image)
    on conflict (character_id) do update set image = excluded.image, revision = gen_random_uuid();
  end if;
  perform public.touch_app_live_update('characters', p_character_id::text);
  return public.character_record_to_json(v_character);
end;
$$;

create or replace function public.get_character_portrait(p_session_token text, p_character_id uuid, p_revision uuid)
returns text language sql stable security definer set search_path = public as $$
  select replace(encode(portrait.image, 'base64'), E'\n', '')
  from public.profile_from_campaign_session(p_session_token) viewer
  join public.character_portraits portrait on portrait.character_id = p_character_id and portrait.revision = p_revision
  join public.characters c on c.id = portrait.character_id
  left join public.profiles owner on owner.id = c.owner_user_id
  where viewer.id is not null and (viewer.role = 'dm' or owner.role is distinct from 'dm')
$$;

create or replace function public.advance_battle_turn(p_session_token text, p_battle_id uuid, p_expected_revision int, p_expected_character_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_battle public.battles%rowtype;
  v_turn record;
  v_next record;
begin
  perform public.require_dm_profile(p_session_token);
  select * into v_battle from public.battles where id = p_battle_id and status = 'active' for update;
  if not found then raise exception 'That encounter is no longer active.'; end if;
  select * into v_turn from public.battle_turn_state(v_battle);
  if v_turn.active_character_id is null or v_turn.active_character_id is distinct from p_expected_character_id
    or v_battle.turn_revision is distinct from p_expected_revision then
    raise exception 'The active turn changed. Refresh the battlefield and try again.' using errcode = '40001';
  end if;
  v_battle.round_number := v_turn.round_number;
  v_battle.turn_completed := array_append(v_turn.completed, v_turn.active_character_id);
  v_battle.turn_character_id := null;
  select * into v_next from public.battle_turn_state(v_battle);
  update public.battles set round_number = v_next.round_number, turn_completed = v_next.completed,
    turn_character_id = v_next.active_character_id, turn_revision = turn_revision + 1
  where id = v_battle.id;
  return public.get_battle_room(p_session_token);
end;
$$;

revoke all on function public.travel_campaign_party(text,uuid[],text), public.save_character_portrait(text,uuid,text),
  public.get_character_portrait(text,uuid,uuid), public.advance_battle_turn(text,uuid,int,uuid) from public,anon,authenticated;
grant execute on function public.travel_campaign_party(text,uuid[],text) to anon,authenticated;
grant execute on function public.save_character_portrait(text,uuid,text) to anon,authenticated;
grant execute on function public.get_character_portrait(text,uuid,uuid) to anon,authenticated;
grant execute on function public.advance_battle_turn(text,uuid,int,uuid) to anon,authenticated;

drop function if exists public.adjust_battle_resources(text,uuid,uuid[],text,int,int);
drop function if exists public.adjust_battle_resources(text,uuid,uuid[],text,int,int,text[]);
create or replace function public.adjust_battle_resources(
  p_session_token text, p_battle_id uuid, p_character_ids uuid[],
  p_mode text, p_health int, p_mana int, p_effects jsonb default '[]'::jsonb
)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_effect jsonb;
  v_key text;
  v_count int;
  v_turns int;
  v_template jsonb;
begin
  perform public.require_dm_profile(p_session_token);
  if jsonb_typeof(p_effects) is distinct from 'array' then raise exception 'Choose a list of effects.'; end if;
  if jsonb_array_length(p_effects) > 13 or (p_mode = 'reset' and jsonb_array_length(p_effects) > 0) then
    raise exception 'Choose valid battle effects.';
  end if;
  if p_mode is null or p_mode not in ('reset','adjust','set') then raise exception 'Choose a valid adjustment.'; end if;
  if p_mode <> 'reset' and (coalesce(cardinality(p_character_ids),0) not between 1 and 100
    or (p_health is null and p_mana is null and coalesce(jsonb_array_length(p_effects),0)=0) or abs(p_health::bigint) > 1000000 or abs(p_mana::bigint) > 1000000
    or (p_mode = 'set' and (p_health < 0 or p_mana < 0))) then
    raise exception 'Select participants and enter valid whole-number adjustments.';
  end if;
  perform public.begin_battle_undo(p_battle_id, case when p_mode = 'reset' then 'Reset Health & Mana' else 'Mass Adjustments' end);
  perform 1 from public.combatants c where c.battle_id=p_battle_id and (p_mode='reset' or c.character_id=any(p_character_ids))
    order by c.id for update;
  if p_mode <> 'reset' and exists (
    select 1 from unnest(p_character_ids) chosen(id)
    where not exists (
      select 1 from public.combatants c
      where c.battle_id=p_battle_id and c.character_id=chosen.id
    )
  ) then raise exception 'A selected participant is no longer in this encounter.'; end if;
  with source as materialized (
    select distinct on (c.character_id) c.character_id,c.current_hp,c.current_mana,c.statuses,
      public.character_effective_stats(ch) as stats
    from public.combatants c join public.characters ch on ch.id=c.character_id
    where c.battle_id=p_battle_id and (p_mode='reset' or c.character_id=any(p_character_ids))
    order by c.character_id,c.created_at,c.id
  ), target as (
    select character_id, case when p_mode='reset' then (stats->>'health')::int else public.battle_resource_value(
      current_hp,case when p_mode='set' then p_health else current_hp::bigint+p_health end,(stats->>'health')::int,statuses) end as hp,
      case when p_mode='reset' then (stats->>'mana')::int else public.battle_resource_value(
      current_mana,case when p_mode='set' then p_mana else current_mana::bigint+p_mana end,(stats->>'mana')::int,'[]') end as mana
    from source
  ), updated as (
    update public.combatants c
    set current_hp=case when p_mode='reset' or p_health is not null then t.hp else c.current_hp end,
        current_mana=case when p_mode='reset' or p_mana is not null then t.mana else c.current_mana end
    from target t
    where c.battle_id=p_battle_id and c.character_id=t.character_id
      and (((p_mode='reset' or p_health is not null) and c.current_hp is distinct from t.hp)
        or ((p_mode='reset' or p_mana is not null) and c.current_mana is distinct from t.mana))
    returning c.character_id
  )
  update public.characters ch
  set current_hp=case when p_mode='reset' or p_health is not null then t.hp else ch.current_hp end,
      current_mana=case when p_mode='reset' or p_mana is not null then t.mana else ch.current_mana end
  from target t where ch.id=t.character_id and exists (select 1 from updated u where u.character_id=ch.id);
  -- Calculate HP and mana against the effects visible in the preview first.
  for v_effect in select value from jsonb_array_elements(p_effects) loop
    if jsonb_typeof(v_effect) = 'string' then
      -- Requests from the previous battlefield editor use the original stacking rules.
      update public.combatants c set statuses = public.add_battle_effect(c.statuses, v_effect #>> '{}')
      where c.battle_id = p_battle_id and c.character_id = any(p_character_ids);
      continue;
    end if;
    v_key := v_effect->>'key';
    if coalesce(v_effect->>'count','') !~ '^[1-9][0-9]?$'
      or coalesce(v_effect->>'duration','') !~ '^[1-9][0-9]?$' then
      raise exception 'Copies and turns must each be whole numbers from 1 to 99.';
    end if;
    v_count := (v_effect->>'count')::int;
    v_turns := (v_effect->>'duration')::int;
    v_template := (public.add_battle_effect('[]'::jsonb, v_key)->0) - 'id';
    -- Independent IDs keep each copy editable and preserve earlier durations.
    update public.combatants c
    set statuses = coalesce(c.statuses, '[]'::jsonb) || (
      select jsonb_agg(v_template || jsonb_build_object(
        'id', gen_random_uuid()::text, 'duration', v_turns, 'timed', true
      ) order by n)
      from generate_series(1, v_count) as copies(n)
      where c.id is not null
    )
    where c.battle_id = p_battle_id and c.character_id = any(p_character_ids);
  end loop;
  perform set_config('app.battle_undo_id','',true);
  return public.get_battle_room(p_session_token);
end;
$$;

create or replace function public.undo_battle_action(p_session_token text, p_battle_id uuid, p_action_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_battle public.battles%rowtype;
  v_history public.battle_undo%rowtype;
  v_entry record;
  v_id uuid;
  v_current jsonb;
  v_before public.combatants%rowtype;
begin
  perform public.require_dm_profile(p_session_token);
  select * into v_battle from public.battles where id=p_battle_id and status='active' for update;
  select * into v_history from public.battle_undo where battle_id=p_battle_id;
  if v_battle.id is null or v_history.action_id is null or v_history.action_id is distinct from p_action_id
    or v_history.turn_revision <> v_battle.turn_revision then raise exception 'That action is no longer the latest action in this turn.'; end if;
  perform set_config('app.battle_undo_id','',true);
  for v_entry in select * from jsonb_each(v_history.changes) order by key desc loop
    v_id := split_part(v_entry.key,':',2)::uuid;
    if split_part(v_entry.key,':',1)='combatants' then
      select to_jsonb(c) into v_current from public.combatants c where id=v_id and battle_id=p_battle_id for update;
      if v_current is distinct from v_entry.value->'after' then raise exception 'A combatant changed since that action. Undo did not overwrite it.'; end if;
      v_before := jsonb_populate_record(null::public.combatants,v_entry.value->'before');
      if (v_before.x,v_before.y) is distinct from ((v_current->>'x')::int,(v_current->>'y')::int)
        and (exists(select 1 from public.combatants where battle_id=p_battle_id and id<>v_id and x=v_before.x and y=v_before.y)
          or exists(select 1 from public.battle_terrain where battle_id=p_battle_id and x=v_before.x and y=v_before.y)) then
        raise exception 'The original square is no longer open.';
      end if;
      update public.combatants set x=v_before.x,y=v_before.y,current_hp=v_before.current_hp,
        current_mana=v_before.current_mana,initiative=v_before.initiative,statuses=v_before.statuses where id=v_id;
    else
      select jsonb_build_array(current_hp,current_mana) into v_current from public.characters where id=v_id for update;
      if v_current is distinct from v_entry.value->'after' then raise exception 'A character changed since that action. Undo did not overwrite it.'; end if;
      update public.characters set current_hp=(v_entry.value->'before'->>0)::int,current_mana=(v_entry.value->'before'->>1)::int where id=v_id;
    end if;
  end loop;
  delete from public.battle_undo where battle_id=p_battle_id;
  return public.get_battle_room(p_session_token);
end;
$$;
revoke all on function public.adjust_battle_resources(text,uuid,uuid[],text,int,int,jsonb),public.undo_battle_action(text,uuid,uuid) from public,anon,authenticated;
grant execute on function public.adjust_battle_resources(text,uuid,uuid[],text,int,int,jsonb) to anon,authenticated;
grant execute on function public.undo_battle_action(text,uuid,uuid) to anon,authenticated;

-- Inspect final locations, not the transient slots used during swaps.
create constraint trigger reconcile_additional_storage_trigger
after insert or update or delete on public.inventory_items deferrable initially deferred
for each row execute function public.reconcile_additional_storage_after_move();
create trigger settle_recovery_after_capacity_change
after update of inventory_slots on public.characters for each row
when (new.inventory_slots > old.inventory_slots)
execute function public.reconcile_additional_storage_after_move();

-- HEARTHSTONE_INSTALL_BEGIN
do $hearthstone$
declare
  v_name constant text := 'Hearthstone of Might and Wisdom';
  v_grant_key constant text := 'hearthstone-of-might-and-wisdom-rylas-grant-v1';
  v_catalog public.item_catalog%rowtype;
  v_rylas public.characters%rowtype;
  v_home public.storage_properties%rowtype;
  v_wagon public.inventory_items%rowtype;
  v_destination record;
  v_slot integer;
  v_copies integer;
  v_instance uuid;
begin
  insert into public.item_catalog (item_key, item_name, item_type, rarity, category, is_stackable, properties, notes)
  values (public.catalog_key_for_name(v_name), v_name, 'misc', 'Legendary', 'Other', false,
    array['While stored in a house or active Wagon Home, grants +3 Strength and +3 Intelligence to every character on the owner''s account. Multiple copies do not stack.'],
    'An ancient hearthstone infused with the strength of warriors and the wisdom of scholars. Its enchantment radiates throughout its owner''s household, empowering those under their command.')
  on conflict (item_key) do nothing;
  select * into strict v_catalog from public.item_catalog where item_key = public.catalog_key_for_name(v_name);

  if not exists (select 1 from public.app_data_repairs where repair_key = 'hearthstone-catalog-definition-v1') then
    if (v_catalog.item_name, v_catalog.item_type, v_catalog.rarity, v_catalog.is_stackable, v_catalog.is_active)
      is distinct from (v_name, 'misc'::text, 'Legendary'::public.item_rarity, false, true) then
      raise exception 'The Hearthstone catalog key is already in use by a different definition.';
    end if;
    insert into public.household_item_effects (item_catalog_id, stat, flat)
    values (v_catalog.id, 'strength', 3), (v_catalog.id, 'intelligence', 3)
    on conflict (item_catalog_id, stat) do nothing;
    insert into public.app_data_repairs (repair_key) values ('hearthstone-catalog-definition-v1') on conflict do nothing;
    perform public.touch_app_live_update('characters');
    perform public.touch_app_live_update('battle');
  end if;

  if exists (select 1 from public.app_data_repairs where repair_key = v_grant_key) then return; end if;
  select count(*) into v_copies from public.characters
    where kind = 'player' and lower(trim(name)) in ('rylas', 'rylas the luminarch');
  if v_copies = 0 then
    raise notice 'Hearthstone installed; Rylas is not on this roster, so no item was granted.';
    return;
  end if;
  if v_copies <> 1 then raise exception 'More than one player character matches Rylas; no Hearthstone was granted.'; end if;
  select * into strict v_rylas from public.characters
    where kind = 'player' and lower(trim(name)) in ('rylas', 'rylas the luminarch') for update;
  if v_rylas.owner_user_id is null then raise exception 'Assign Rylas to his player account before granting this item.'; end if;

  insert into public.app_data_repairs (repair_key) values (v_grant_key) on conflict do nothing;
  if not found then return; end if;

  if exists (
    select 1 from public.inventory_items item
    where (item.item_catalog_id = v_catalog.id or public.catalog_key_for_name(item.item_name) = v_catalog.item_key)
      and public.inventory_item_owner_user_id(item) = v_rylas.owner_user_id
  ) then raise exception 'This account already has a Hearthstone. No duplicate was granted.'; end if;
  if (v_catalog.item_type, v_catalog.rarity, v_catalog.is_stackable, v_catalog.is_active)
    is distinct from ('misc'::text, 'Legendary'::public.item_rarity, false, true) then
    raise exception 'The Hearthstone definition changed; no item was granted.';
  end if;

  select candidate.* into v_destination
  from (
    select home.id, 'static' as source, home.is_main, home.display_order, home.created_at
    from public.storage_properties home
    where home.owner_user_id = v_rylas.owner_user_id and home.property_kind = 'house'
      and home.capacity > 0 and public.first_free_property_slot(home.id) is not null
    union all
    select wagon.id, 'mobile', wagon.storage_is_main, wagon.storage_display_order, wagon.created_at
    from public.inventory_items wagon
    where (wagon.character_id = v_rylas.id or (wagon.property_id is not null
        and public.inventory_item_owner_user_id(wagon) = v_rylas.owner_user_id))
      and wagon.is_storage and wagon.parent_item_id is null and wagon.loadout_slot is null
      and not wagon.storage_recovery and (wagon.character_id is null or wagon.storage_active)
      and public.portable_property_kind(wagon.item_name, wagon.item_type) = 'house'
      and public.first_free_container_slot(wagon.id) is not null
  ) candidate
  order by candidate.is_main desc, candidate.display_order, candidate.created_at, candidate.id
  limit 1;
  if v_destination.id is null then
    raise exception 'Rylas has no existing house or active Wagon Home with an open slot. No item was granted.';
  end if;

  if v_destination.source = 'static' then
    select * into strict v_home from public.storage_properties
      where id = v_destination.id and owner_user_id = v_rylas.owner_user_id and property_kind = 'house'
        and capacity > 0 for update;
    v_slot := public.first_free_property_slot(v_home.id);
  else
    select * into strict v_wagon from public.inventory_items wagon
      where wagon.id = v_destination.id and wagon.is_storage and wagon.parent_item_id is null
        and wagon.loadout_slot is null and not wagon.storage_recovery
        and ((wagon.character_id = v_rylas.id and wagon.storage_active)
          or (wagon.property_id is not null and public.inventory_item_owner_user_id(wagon) = v_rylas.owner_user_id))
        and public.portable_property_kind(wagon.item_name, wagon.item_type) = 'house' for update;
    v_slot := public.first_free_container_slot(v_wagon.id);
  end if;
  if v_slot is null then raise exception 'Rylas''s selected house no longer has an open slot. No item was granted.'; end if;

  insert into public.inventory_items
    (character_id, property_id, parent_item_id, slot_index, item_catalog_id, item_name, item_type, rarity, quantity)
  values
    (v_wagon.character_id, coalesce(v_home.id, v_wagon.property_id), v_wagon.id, v_slot,
     v_catalog.id, v_catalog.item_name, v_catalog.item_type, v_catalog.rarity, 1)
  returning id into v_instance;

  if (select count(*) from public.household_stat_bonuses(v_rylas.owner_user_id) bonus
      where bonus.flat = 3 and bonus.stat in ('strength', 'intelligence')) < 2 then
    raise exception 'Hearthstone placement did not activate both household effects. No item was granted.';
  end if;
  raise notice 'Granted Hearthstone % to % in % % (slot %).', v_instance, v_rylas.name,
    v_destination.source, v_destination.id, v_slot + 1;
end
$hearthstone$;
-- HEARTHSTONE_INSTALL_END

-- Preset keys are the original forge recipes (plus the recipe-backed Dragonscale Bow).
-- Existing per-instance modifiers and independent items are never rewritten.
do $preset_equipment$
begin
  insert into public.app_data_repairs(repair_key) values ('verified-preset-equipment-inherent-v1') on conflict do nothing;
  if not found then return; end if;
  insert into public.item_catalog(item_key,item_name,item_type,rarity,category,material,is_stackable)
  values ('dragonscale-shield','Dragonscale Shield','shield','Legendary','Shield Creation','Dragonscale',false)
  on conflict(item_key) do nothing;
  with prescribed as (
    select c.id, c.default_modifiers, c.item_key,
      public.forge_material_modifiers(recipe.material,recipe.item_type) as expected
    from (values
      ('steel-sword','Steel','weapon'),('steel-battleaxe','Steel','weapon'),('steel-mace','Steel','weapon'),
      ('steel-dagger','Steel','weapon'),('steel-shield','Steel','shield'),('steel-armor','Steel','armor'),
      ('mythril-shield','Mythril','shield'),('iron-armor','Iron','armor'),('leather-armor','Leather','armor'),
      ('vaylium-shield','Vaylium','shield'),('vaylium-armor','Vaylium','armor'),
      ('vaylium-sword','Vaylium','weapon'),('vaylium-dagger','Vaylium','weapon'),
      ('vaylium-mace','Vaylium','weapon'),('vaylium-battleaxe','Vaylium','weapon'),
      ('vaylium-pickaxe','Vaylium','tool'),('vaylium-axe','Vaylium','tool'),
      ('dragonscale-shield','Dragonscale','shield'),('dragonscale-armor','Dragonscale','armor'),
      ('dragonscale-bow','Dragonscale','weapon'),('dragonscale-sword','Dragonscale','weapon'),
      ('dragonscale-dagger','Dragonscale','weapon'),('dragonscale-mace','Dragonscale','weapon'),
      ('dragonscale-battleaxe','Dragonscale','weapon'),('dragonscale-pickaxe','Dragonscale','tool'),('dragonscale-axe','Dragonscale','tool')
    ) recipe(key,material,item_type)
    join public.item_catalog c on c.item_key=recipe.key and c.item_type=recipe.item_type
      and (recipe.key='dragonscale-shield' or lower(c.material)=lower(recipe.material))
  ), corrected as (
    select id, case when item_key='dragonscale-shield' then default_modifiers || expected
      else expected || default_modifiers end as modifiers from prescribed
  )
  update public.item_catalog c set default_modifiers=corrected.modifiers,revision=c.revision+1
  from corrected where corrected.id=c.id and corrected.modifiers is distinct from c.default_modifiers;
end
$preset_equipment$;

-- DM inventories are private roots in the existing storage/slot model.
create table if not exists public.dm_inventory_gift_receipts (
  owner_user_id uuid not null references public.profiles(id) on delete cascade,
  request_id uuid not null,
  intent jsonb not null,
  primary key(owner_user_id,request_id)
);
alter table public.dm_inventory_gift_receipts enable row level security;
revoke all on public.dm_inventory_gift_receipts from public,anon,authenticated;

create or replace function public.insert_dm_inventory_item(
  p_dm public.profiles, p_inventory uuid, p_slot integer, p_quantity numeric, p_template public.inventory_items
)
returns jsonb language plpgsql set search_path=public,pg_temp as $$
declare
  v_store public.storage_properties;
  v_item public.inventory_items := p_template;
begin
  select * into v_store from public.storage_properties
    where id=p_inventory and property_kind='dm_inventory' and owner_user_id=p_dm.id and p_dm.role='dm' for update;
  if not found then raise exception 'DM inventory not found.' using errcode='42501'; end if;
  v_item.quantity := public.assert_inventory_item_quantity(v_item,p_quantity);
  if not public.inventory_item_stack_policy(v_item) and p_quantity<>1 then
    raise exception 'Add this item one at a time.';
  end if;
  p_slot := coalesce(p_slot,public.first_free_property_slot(v_store.id));
  if p_slot is null or p_slot<0 or p_slot>=v_store.capacity then raise exception 'This DM inventory has no available slot.'; end if;
  if exists (select 1 from public.inventory_items where property_id=v_store.id and parent_item_id is null and slot_index=p_slot) then
    raise exception 'That slot is occupied. Choose an empty slot.';
  end if;
  insert into public.inventory_items(property_id,slot_index,quantity,item_catalog_id,is_independent_item,
    item_name,item_description,item_type,rarity,material,is_accessory,is_storage,storage_capacity,is_two_handed,
    modifiers,enchantment,enhancement_count,potion_strength,potion_property,potion_quality,book_data)
  values (v_store.id,p_slot,v_item.quantity,v_item.item_catalog_id,v_item.is_independent_item,
    v_item.item_name,coalesce(v_item.item_description,''),v_item.item_type,v_item.rarity,v_item.material,
    v_item.is_accessory,v_item.is_storage,v_item.storage_capacity,v_item.is_two_handed,v_item.modifiers,
    v_item.enchantment,v_item.enhancement_count,v_item.potion_strength,v_item.potion_property,v_item.potion_quality,v_item.book_data)
  returning * into v_item;
  return public.inventory_item_record_to_json(v_item);
end
$$;

create or replace function public.get_dm_inventories(p_session_token text,p_inventory uuid default null)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare
  v_dm public.profiles := public.require_dm_profile(p_session_token);
  v_inventory uuid;
begin
  select id into v_inventory from public.storage_properties
  where property_kind='dm_inventory' and owner_user_id=v_dm.id
  order by (p_inventory is not null and id=p_inventory) desc,created_at,id limit 1;
  return jsonb_build_object(
    'selectedId',v_inventory,
    'inventories',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',property_name,'capacity',capacity)
      order by created_at,id),'[]') from public.storage_properties where property_kind='dm_inventory' and owner_user_id=v_dm.id),
    'items',(select coalesce(jsonb_agg(public.inventory_item_record_to_json(i) order by slot_index,id),'[]')
      from public.inventory_items i where property_id=v_inventory)
  );
end
$$;

create or replace function public.manage_dm_inventory(p_session_token text,p_inventory uuid,p_action text,p_details jsonb)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare
  v_dm public.profiles := public.require_dm_profile(p_session_token);
  v_store public.storage_properties;
  v_item public.inventory_items;
  v_target public.characters;
  v_name text;
  v_capacity int;
  v_slot int;
  v_label text;
  v_quantity numeric;
  v_intent jsonb;
begin
  if p_inventory is not null then
    select * into v_store from public.storage_properties
      where id=p_inventory and property_kind='dm_inventory' and owner_user_id=v_dm.id for update;
    if not found then raise exception 'DM inventory not found.' using errcode='42501'; end if;
  end if;
  if p_action='save' then
    v_name := trim(coalesce(p_details->>'name',''));
    v_capacity := (p_details->>'capacity')::int;
    if length(v_name) not between 1 and 80 or v_capacity is null or v_capacity not between 1 and 500 then
      raise exception 'Enter a name and a capacity from 1 to 500 slots.';
    end if;
    if v_store.id is null then
      insert into public.storage_properties(owner_user_id,property_kind,property_name,capacity)
      values(v_dm.id,'dm_inventory',v_name,v_capacity) returning id into p_inventory;
    else
      if exists (select 1 from public.inventory_items where property_id=v_store.id and parent_item_id is null and slot_index>=v_capacity) then
        raise exception 'Move the items in the slots that would be removed before reducing capacity.';
      end if;
      update public.storage_properties set property_name=v_name,capacity=v_capacity,updated_at=now() where id=v_store.id;
    end if;
  elsif v_store.id is null then
    raise exception 'Choose a DM inventory.';
  elsif p_action='catalog' then
    v_slot := (p_details->>'slotIndex')::int;
    v_item := public.new_catalog_inventory_item((p_details->>'catalogItemId')::uuid);
    perform public.insert_dm_inventory_item(v_dm,v_store.id,v_slot,(p_details->>'quantity')::numeric,v_item);
  else
    if p_action='gift' then
      if p_details->>'requestId' is null then raise exception 'A gift confirmation ID is required.'; end if;
      v_intent := jsonb_build_object('inventory',v_store.id,'item',p_details->'itemId',
        'character',p_details->'characterId','quantity',(p_details->>'quantity')::numeric);
      insert into public.dm_inventory_gift_receipts(owner_user_id,request_id,intent)
      values(v_dm.id,(p_details->>'requestId')::uuid,v_intent) on conflict do nothing;
      if not found then
        if not exists (select 1 from public.dm_inventory_gift_receipts
          where owner_user_id=v_dm.id and request_id=(p_details->>'requestId')::uuid and intent=v_intent) then
          raise exception 'This confirmation was already used. Review the inventory before starting a new gift.';
        end if;
        return public.get_dm_inventories(p_session_token,p_inventory);
      end if;
    end if;
    select * into v_item from public.inventory_items
      where id=(p_details->>'itemId')::uuid and property_id=v_store.id and parent_item_id is null for update;
    if not found then raise exception 'This item is no longer in this inventory.'; end if;
    case p_action
      when 'move' then
        perform public.move_inventory_item_instance(v_dm,null,v_item.id,null,v_store.id,null,(p_details->>'slotIndex')::int,null);
      when 'remove' then
        perform public.drop_house_inventory_item_quantity(p_session_token,v_item.id,null,v_item.quantity);
      when 'gift' then
        select c.* into v_target from public.characters c join public.profiles p on p.id=c.owner_user_id
          where c.id=(p_details->>'characterId')::uuid and c.kind='player' and p.role='player' for update of c;
        if not found then raise exception 'Choose an assigned player character.'; end if;
        v_quantity := public.assert_inventory_item_quantity(v_item,(p_details->>'quantity')::numeric);
        if not public.inventory_item_stack_policy(v_item) and v_quantity<>1 then raise exception 'Gift this item one at a time.'; end if;
        v_label := public.transfer_trade_inventory_item(v_item.id,null,v_target.id,v_quantity);
        perform public.notify_item_gift_recipient(v_dm,null::public.characters,v_target,v_label);
      else raise exception 'Unknown DM inventory action.';
    end case;
  end if;
  perform public.touch_app_live_update('dm-inventories',p_inventory::text);
  return public.get_dm_inventories(p_session_token,p_inventory);
end
$$;
revoke execute on function public.insert_dm_inventory_item(public.profiles,uuid,integer,numeric,public.inventory_items),
  public.get_dm_inventories(text,uuid),public.manage_dm_inventory(text,uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.get_dm_inventories(text,uuid) to anon,authenticated;
grant execute on function public.manage_dm_inventory(text,uuid,text,jsonb) to anon,authenticated;

create table if not exists public.plot_objectives (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(trim(title)) between 1 and 120),
  description text not null default '' check (length(description)<=2500),
  classification text not null check (classification in ('main','side')),
  completed boolean not null default false,
  display_order int not null default 0 check (display_order between 0 and 10000)
);
create table if not exists public.plot_images (
  kind text primary key check (kind in ('icon','portrait')),
  revision uuid not null default gen_random_uuid(),
  image bytea not null check (octet_length(image) between 32 and 786432)
);
alter table public.plot_objectives enable row level security;
alter table public.plot_images enable row level security;
revoke all on public.plot_objectives,public.plot_images from public,anon,authenticated;

create or replace function public.get_the_plot(p_session_token text)
returns jsonb language plpgsql stable security definer set search_path=public,pg_temp as $$
begin
  if (public.profile_from_campaign_session(p_session_token)).id is null then
    raise exception 'Log in to view The Plot.' using errcode='28000';
  end if;
  return jsonb_build_object(
    'objectives',(select coalesce(jsonb_agg(jsonb_build_object(
      'id',id,'title',title,'description',description,'classification',classification,'completed',completed,'order',display_order)
      order by classification,display_order,title,id),'[]') from public.plot_objectives),
    'images',(select coalesce(jsonb_object_agg(kind,revision),'{}') from public.plot_images));
end
$$;

create or replace function public.save_plot_objective(p_session_token text,p_id uuid,p_details jsonb)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
begin
  perform public.require_dm_profile(p_session_token);
  if p_details is null then
    delete from public.plot_objectives where id=p_id;
  elsif p_id is null then
    insert into public.plot_objectives(title,description,classification,completed,display_order)
    values(trim(p_details->>'title'),trim(coalesce(p_details->>'description','')),p_details->>'classification',
      coalesce((p_details->>'completed')::boolean,false),coalesce((p_details->>'order')::int,0));
  else
    update public.plot_objectives set title=trim(p_details->>'title'),description=trim(coalesce(p_details->>'description','')),
      classification=p_details->>'classification',completed=coalesce((p_details->>'completed')::boolean,false),
      display_order=coalesce((p_details->>'order')::int,0) where id=p_id;
    if not found then raise exception 'That objective was removed.'; end if;
  end if;
  perform public.touch_app_live_update('plot');
  return public.get_the_plot(p_session_token);
end
$$;

create or replace function public.get_plot_image(p_session_token text,p_kind text,p_revision uuid)
returns text language plpgsql stable security definer set search_path=public,pg_temp as $$
begin
  if (public.profile_from_campaign_session(p_session_token)).id is null then raise exception 'Log in first.' using errcode='28000'; end if;
  return (select encode(image,'base64') from public.plot_images where kind=p_kind and revision=p_revision);
end
$$;

create or replace function public.save_plot_image(p_session_token text,p_kind text,p_image text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare v_image bytea;
begin
  perform public.require_dm_profile(p_session_token);
  if p_kind is null or p_kind not in ('icon','portrait') then raise exception 'Choose the button icon or NPC portrait.'; end if;
  if p_image is null then
    delete from public.plot_images where kind=p_kind;
  else
    if length(p_image)>1048576 then raise exception 'This image is too large.'; end if;
    v_image := decode(p_image,'base64');
    if substring(v_image from 1 for 4) <> decode('52494646','hex')
      or substring(v_image from 9 for 4) <> decode('57454250','hex') then raise exception 'Invalid WebP image.'; end if;
    insert into public.plot_images(kind,image) values(p_kind,v_image)
    on conflict(kind) do update set image=excluded.image,revision=gen_random_uuid();
  end if;
  perform public.touch_app_live_update('plot');
  return public.get_the_plot(p_session_token);
end
$$;
revoke execute on function public.get_the_plot(text),public.save_plot_objective(text,uuid,jsonb),
  public.get_plot_image(text,text,uuid),public.save_plot_image(text,text,text) from public,anon,authenticated;
grant execute on function public.get_the_plot(text) to anon,authenticated;
grant execute on function public.save_plot_objective(text,uuid,jsonb) to anon,authenticated;
grant execute on function public.get_plot_image(text,text,uuid) to anon,authenticated;
grant execute on function public.save_plot_image(text,text,text) to anon,authenticated;

commit;
