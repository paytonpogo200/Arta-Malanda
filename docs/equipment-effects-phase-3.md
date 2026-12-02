# Phase 3: Unified Equipment Effects

## DM workflow

Open **Update Assets > Item Catalog** and edit a definition, or inspect and edit a custom inventory item. **Effects & Modifiers** can add, change or remove rows for weapons, armor, shields and accessories of any rarity. A row contains a statistic, Flat or Percent, a signed value, and a campaign class or Any class. For example, enter `10` for +10%, not `0.10`. Class conditions do not restrict who may equip the item.

Item inspection shows universal effects and all class groups. Matching conditions are marked Active when equipped; a different class is marked inactive. A catalog inspection without a character shows conditions without declaring them active. Exalted Weapon flat controls remain available for Legendary and Ascendant weapons, and their saved flat numbers are not duplicated in the new editor.

## Single calculation

`public.character_effective_stats` in [Part 1](../supabase/RUN_THIS_IN_SUPABASE_PART_1.sql) is authoritative. It reads the stored character base values and actual loadout rows and computes `round(base + flat total + base * percentage total / 100)`, with percentages measured in percentage points. PostgreSQL numeric rounding breaks exact ties away from zero. Values are rounded once per statistic. For example, 23 Intelligence with +2 flat and +10%, +15%, and -5% becomes 30.

- Class conditions compare the item's stored class key with the character's existing class key. The editor uses the existing campaign class list.
- Class armor still contributes its existing 7, 10 or 13 base Defense when armor is equipped. Defense percentage uses that unmodified armor-and-base-Vitality total. Applicable Vitality bonuses also affect Defense, preserving its existing Vitality dependency without applying a Defense percentage to Vitality bonuses.
- Existing flat keys, their resource/Defense aliases, and instance enhancement deltas each contribute once. Active pets retain their existing flat bonuses; they are not included in the new structured-effect authoring scope. Enchantment spell references and usage rules are unchanged.
- Character and battle payloads carry effective statistics separately from editable base statistics. The ledger, loadout, battle cards and map bars use those values. Turn regeneration, brewery Alchemy, potions, spell mana validation, and Peaceful Restoration consume the same backend calculations. Attack rolls remain manually adjudicated; this change does not invent a damage or accuracy engine. Temporary statuses still apply in their existing order.

Raising a cap does not refill it. Lowering a cap discards only the excess current HP or mana, without producing a combat damage or healing event. Reconciliation runs on the final committed loadout or definition/class change, including active battle copies, so a replacement never clips against a briefly empty slot. The active equipment replacement uses the existing transactional move function and sends the displaced item to the incoming item's former position.

## Data and authorization

Structured rows live in the reserved `effects` list of each existing modifier document. Definitions and item instances keep their own documents. Linked copies read shared definition effects plus instance effects. One-offs keep only their own effects. Keeping the list in the existing document means item transfer, splitting, stock and purchase paths preserve it along with the existing flat data. Existing rows without the list are read as having no new effects; no backfill rewrites inventory, modifiers, loot or images.

The DM-only catalog writer and inventory writes validate the effect schema and campaign class. Non-equipment cannot receive structured effects. Limits are 128 entries per item document and signed values within 10,000 with up to two decimals. Effective HP/mana are nonnegative and results are bounded to the database's integer range. The internal calculation and reconciliation operations are private to the database; frontend clients use existing session-checked RPCs.

## Main files

| File | Responsibility |
| --- | --- |
| `supabase/RUN_THIS_IN_SUPABASE_PART_1.sql` | Modifier parsing, compatibility, effective stats, battle and alchemy consumers. |
| `supabase/RUN_THIS_IN_SUPABASE_PART_2.sql` | Catalog validation, modifier serialization, inventory replacement, resource reconciliation, spells and live updates. |
| `src/components/inventory/EquipmentEffects.tsx` | Shared DM editor and inspection groups. |
| `src/components/inventory/ItemEditorFields.tsx`, `src/components/assets/ItemCatalogPanel.tsx` | Custom items and catalog editing. |
| `src/features/inventory/equipmentEffects.ts`, `src/features/characters/stats.ts` | Structured payload adapters and UI reads, without a second calculator. |
| `src/app/globals.css` | Shared Ascendant treatment: deep ruby into charcoal, muted metallic highlights and readable warm text. Legendary and Mythical styles are unchanged. |
| `scripts/test-equipment-effects.mjs`, `scripts/test-catalog-browser.mjs` | Isolated SQL tests and desktop/mobile editor checks. |

## Verification and rollout

- `npm run test:equipment` exercises real campaign RPCs in isolated PostgreSQL: arithmetic, class conditions, authority, active equipment, replacement, cap changes, linked edits, instance preservation, transfers, potions, Peaceful Restoration, and start-of-turn behavior. The rerun uses PostgreSQL function-body validation and compares saved inventory and loot before and after.
- `npm run test:catalog:browser` exercises the catalog, modifier editing, duplication, archive/restore and the class-condition inspection presentation against the local database.
- The existing workbook comparison remains a read-only check; no workbook, loot weights or seeded drops are changed by this phase.

Nothing was deployed or written to the live database. Before releasing, verify the Phase 2 production permission requirements and a recoverable backup, then rehearse both SQL files in order on a recent copy of live data. Confirm combat and character payloads, gear changes, and Realtime refresh with actual DM and player accounts in staging. Publish the matching app after the database routines are installed.

The shared row model and editor are available to Phase 4. The guided creator, preview/testing panel, general ability engine, and workbook import/export are not part of Phase 3.
