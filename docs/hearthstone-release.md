# Hearthstone of Might and Wisdom

The catalog uses its existing `misc` type (labeled **Other**) and Legendary rarity. The item is a non-stackable catalog definition, not a loot drop. Household effects are separate from equipment effects and only apply to a genuine, catalog-linked instance. Two copies of a definition still contribute its effect only once.

The effective-stat calculation adds household effects as flat bonuses, so any equipment percentages still use the original base attributes. Fixed houses and deployed Wagon Homes qualify, even when the account's characters are in other cities. Regular inventory, inactive wagons, stables, and temporary recovery storage do not qualify. Placement and account ownership are evaluated when effective stats are read; normal inventory live updates refresh the character sheets and battlefield.

## Production

Use the production Supabase SQL Editor. The ordinary complete install order is [Part 1](../supabase/RUN_THIS_IN_SUPABASE_PART_1.sql), then [Part 2](../supabase/RUN_THIS_IN_SUPABASE_PART_2.sql). On an already installed production database, the narrower change is just the complete `HOUSEHOLD_STATS` block from Part 1 followed by the complete `HEARTHSTONE_INSTALL` block from Part 2, in **one transaction**. There is no separate SQL source to maintain.

The grant accepts Rylas or Rylas the Luminarch as the roster name. It uses the household's main eligible home first and then existing display order. It only uses an existing house or active Wagon Home with an open slot. An ambiguous match, an existing unrecorded copy, or no free slot stops the grant. Once granted, reinstalling never gives a replacement, even if the Hearthstone is moved, gifted, or dropped.

After the install, an administrator can verify the grant and the effective stats of Rylas's account with this read-only query. `copies` should be 1, `house` should name the destination, and `household_strength` and `household_intelligence` should both be 3. The effective columns also include other modifiers.

```sql
with rylas as (
  select id, owner_user_id
  from public.characters
  where kind = 'player' and lower(trim(name)) in ('rylas', 'rylas the luminarch')
), placed as (
  select r.id, count(i.id) as copies,
    string_agg(coalesce(nullif(wagon.display_name, ''), wagon.item_name, house.property_name, 'Regular inventory'), ', ')
      filter (where i.id is not null) as house
  from rylas r
  join public.item_catalog catalog on catalog.item_key = 'hearthstone-of-might-and-wisdom'
  left join public.inventory_items i on i.item_catalog_id = catalog.id
    and public.inventory_item_owner_user_id(i) = r.owner_user_id
  left join public.storage_properties house on house.id = i.property_id
  left join public.inventory_items wagon on wagon.id = public.inventory_portable_property_root(i.parent_item_id)
  group by r.id
)
select c.name as character, placed.house, placed.copies,
  coalesce((bonuses.value->>'strength')::int, 0) as household_strength,
  coalesce((bonuses.value->>'intelligence')::int, 0) as household_intelligence,
  c.attributes->>'strength' as base_strength, effective.value->>'strength' as effective_strength,
  c.attributes->>'intelligence' as base_intelligence, effective.value->>'intelligence' as effective_intelligence
from rylas r
join public.characters c on c.owner_user_id = r.owner_user_id
join placed on placed.id = r.id
cross join lateral (
  select jsonb_object_agg(stat, flat) as value from (
    select stat, sum(flat) as flat from public.household_stat_bonuses(r.owner_user_id) group by stat
  ) totals
) bonuses
cross join lateral (select public.character_effective_stats(c) as value) effective
order by (c.id = r.id) desc, c.name;
```

## Verification

`npm run test:equipment` runs the production SQL against disposable PostgreSQL fixtures. It checks direct placements into both kinds of home, an atomic refusal when there is no room, item and base-stat preservation, non-stacking, remote allies, withdrawal, gifting, unaffected players, and both the ledger and battle calculation.
