# Item integrity, The Plot, and DM Inventories

## Equipment audit

**Baseline:** the repository at `414b8e3` was loaded into an isolated database before the repair. The “Before” column is that catalog, not an unverified reading of production. Sources were the historical material conversion recipes and `forge_material_modifiers` in [Part 1](../supabase/RUN_THIS_IN_SUPABASE_PART_1.sql), the Armory's scale descriptions, its armor seed, the workbook-import recipe records in [Part 2](../supabase/RUN_THIS_IN_SUPABASE_PART_2.sql), the tracked loot workbook template, and the available `Loot Drops.xlsx` Loot Table. The workbook identifies presets and types but has no inherent-stat column. The pre-catalog forge function gives the exact values by material **and** item type.

| Preset item(s) | Expected inherent stats | Before | Result / source |
| --- | --- | --- | --- |
| Dragonscale Shield | +2 Vitality, +3 Magic Resist | No modifiers | Corrected. DM specification, Armory scale description and forge recipe. |
| Dragonscale Sword, Dagger, Battleaxe, Mace, Bow | +2 Strength, +3 Magic Resist | No modifiers | Restored. Weapon recipes (including the workbook-import Bow recipe) and Dragonscale weapon rule. |
| Dragonscale Axe, Pickaxe | +3 Magic Resist | No modifiers | Restored as forge metadata. These are tools, not a new loadout slot. |
| Dragonscale Armor | +2 Vitality, +5 Magic Resist | Matching | Unchanged. Original armor catalog/forge rules. |
| Vaylium Shield | +1 Vitality, +1 Intelligence | No modifiers | Restored. Armory scale description and shield recipe. |
| Vaylium Sword, Dagger, Mace, Battleaxe | +1 Intelligence | No modifiers | Restored. Recipes and Vaylium weapon rule. |
| Vaylium Axe, Pickaxe | +1 Intelligence | No modifiers | Restored as forge metadata. Tool recipes and Vaylium tool rule. |
| Vaylium Armor | +3 Intelligence, +1 Magic Resist | Matching | Unchanged. Original armor catalog/forge rules. |
| Steel Shield | +1 Vitality | No modifiers | Restored. Shield recipe and material scale rule. |
| Steel Sword, Mace, Battleaxe | +1 Strength | No modifiers | Restored. Recipes and Steel weapon rule. |
| Steel Armor | +1 Vitality | Matching | Unchanged. Original armor catalog/forge rules. |
| Steel Axe, Pickaxe, Shovel | No inherent stats | Matching | Unchanged. Forge rules. |
| Mythril Shield | +1 Vitality | No modifiers | Restored. Shield recipe and Mythril shield rule. |
| Mythril Sword, Battleaxe, Dagger, Mace, Armor, Axe, Pickaxe | No inherent stats | Matching | Unchanged. Mythril enchantment/enhancement eligibility is separate. |
| Iron Armor; Iron Sword | -1 Agility; no inherent stats, respectively | Matching | Unchanged. Original armor catalog/forge rules. |
| Leather Armor | -1 Vitality | Matching | Unchanged. Original armor catalog/forge rules. |

The confirmed gap was in shared catalog data, not rounding or equipment activation: the legacy forge path attached material stats but the later loot catalog entries did not have those same defaults. The repair fills documented keys for the exact material/type presets. It enforces both explicitly requested Dragonscale Shield keys, preserves other existing fields, and never converts loot weights, rarities, or independent item rows. A linked copy immediately reads the repaired definition via the existing equipment engine.

**Not auto-repaired:** the Steel Dagger has an original conversion recipe (+1 Strength) but no catalog definition in the inspected baseline. Nothing creates a new Steel Dagger listing or drop. Generic equipment and commissions, Magic Bow / Magic Longbow, and named weapons without a trustworthy recipe or inherent-stat source have no guessed bonuses. A production preset with custom values for a known key other than the Dragonscale Shield is left alone. Old copies without a catalog link can be distinguished from explicit one-offs, but there is no reliable per-copy provenance for deciding whether a missing or different modifier was intended.

Run this read-only check to review live recipe-backed equipment and old copies. The first result shows mismatches, including missing definitions. The second lists only item IDs that need a DM decision. It compares inherent keys but does not attempt to subtract enhancements from old copies or assume which numbers are custom.

```sql
with expected as (
  select distinct on (r.recipe_key) r.recipe_key,r.item_name,r.item_type,r.material,
    public.forge_material_modifiers(r.material,r.item_type) as mods
  from public.material_conversion_recipes r
  where r.item_type in ('weapon','armor','shield','tool')
  order by r.recipe_key, r.display_order
)
select e.item_name,e.material,e.mods as expected,c.default_modifiers as catalog,
  case when c.id is null then 'No matching catalog definition'
    when c.item_type<>e.item_type then 'Type differs'
    when not (c.default_modifiers @> e.mods) then 'Modifier difference'
    else 'Matches' end as comparison
from expected e left join public.item_catalog c on c.item_key=e.recipe_key
order by e.material,e.item_type,e.item_name;

select i.id,i.item_name,i.item_type,i.material,i.is_independent_item,
  i.character_id,i.property_id,i.slot_index,i.loadout_slot,i.enhancement_count,i.modifiers,
  public.forge_material_modifiers(r.material,r.item_type) as recipe_inherent
from public.inventory_items i join public.material_conversion_recipes r
  on r.recipe_key=public.catalog_key_for_name(i.item_name) and r.item_type=i.item_type and lower(r.material)=lower(i.material)
where i.item_catalog_id is null
  and not i.modifiers @> public.forge_material_modifiers(r.material,r.item_type)
order by i.item_name,i.id;
```

## Workflows and data

- **Edit individual item** now opens for linked items, including home and wagon copies. The server locks and compares the selected row's effective design, then snapshots the combined definition and instance metadata only on a real change. A full-item edit retains the item ID, slot and owner. Entering a smaller quantity leaves the rest of the original stack linked and requires a free slot for the edited portion. Cancel and unchanged saves leave the link intact. Book changes use the existing revision guard. **Edit catalog definition** remains separate.
- **The Plot** lives above the bottom-left tab bar. Main Story precedes Side Plot; display order applies within each group. The DM can create, edit, order, complete and remove objectives. The circle and full portrait have separate upload and removal controls. Uploads are decoded and resized without flattening alpha, and are served privately through normal campaign sessions.
- **DM Inventories** appears beside Daily Rewards for DMs only. Named inventories use the canonical storage table, slot constraints and item records, not character or player-home placeholders. Catalog additions and one-offs use the same item definitions as player loot. Gifts use the existing transaction, capacity and stable routing rules plus a per-confirmation receipt so a retry cannot double-transfer. Players cannot query or edit these inventories.

## Release and verification

1. In the **production Supabase SQL Editor**, run the entire [SQL Part 1](../supabase/RUN_THIS_IN_SUPABASE_PART_1.sql), then the entire [SQL Part 2](../supabase/RUN_THIS_IN_SUPABASE_PART_2.sql). Stop on an error. Both are the canonical rerunnable scripts; the repair is recorded once. They also include the preceding Hearthstone update, so there is no need to run the older standalone Hearthstone query afterward.
2. Refresh the site. Inspect a linked Dragonscale Shield and verify both bonuses in the item inspection and on an active loadout. Check The Plot from a DM and player account. Confirm DM Inventories can receive and gift an item safely. Use the read-only query above to review any unlinked legacy copies before editing them.

The isolated tests cover the two full SQL runners, the repair against an already installed schema, no-op and copy-on-write saves, fixed-home and prepared inventory editing, partial stack edits and gifts, full-destination rollback, and preservation of independent items. The Edge suite exercises the real dashboard components and Next routes against isolated PostgreSQL, including artwork alpha, mobile and desktop layouts, DM commands, and player permission denials. These checks do not replace authenticated production verification.
