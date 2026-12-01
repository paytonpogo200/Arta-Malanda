# Item Catalog Phase 2

Phase 2 uses the existing `item_catalog` and inventory tables. It has not been deployed. No production data, project settings, or credentials were accessed or changed.

## DM workflow

- **Update Assets > Item Catalog:** Search by item name, filter by type, rarity and archive status, or sort by name, rarity or category. Open an item to inspect, edit, duplicate, archive or restore it. Create and duplicate use the same compact editor.
- **Character inventory > Add Item > Catalog:** Grants a copy linked to the selected definition's UUID. A duplicate definition gets a new UUID even if its display name matches another entry.
- **Custom inventory item:** Creates an independent copy. A matching name never links it to a definition. Neither legacy items nor existing unique books are automatically backfilled by name.
- **Shared fields:** Linked item reads resolve the current catalog name, rarity, default icon, description and supported properties. Existing instance-specific descriptions and names take precedence where present. Existing flat modifiers are the shared baseline plus the instance delta; this does not implement the Phase 3 modifier engine.
- **Instance fields:** Ownership, slots, quantities, enhancement counts, enchantments, potion data and book contents remain on the item. A definition which already has copies cannot be edited into an incompatible type or change quantity increment, stacking, two-handed status, material or storage capacity. Duplicate it for those changes.
- **Archive:** Hides a definition from new catalog selection, not from its existing owners. Inspect and restore it through the Archived filter. Previously scheduled daily rewards remain claimable. There is no hard-delete action.
- **Ascendant:** A distinct stored rarity between Legendary and Mythical, with a static ruby gradient and crimson accents. Ascendant weapons can use the existing Legendary flat-bonus editing rules, but do not receive an automatic ability. The icon control reuses existing item artwork; there is no new image-upload or ability editor.

Historically generated loot and default shop products keep their previous acquisition behavior. The inventory catalog picker explicitly grants linked copies. Shop stock created from an owned copy retains its link or one-off status through a purchase or animal checkout. No existing inventory row has been guessed into a catalog link.

## Implementation Map

| File | Responsibility |
| --- | --- |
| `src/components/assets/UpdateAssetsPanel.tsx`, `ItemCatalogPanel.tsx` | Catalog navigation, filtering and revision-aware CRUD. |
| `src/app/api/assets/items/route.ts`, `[id]/route.ts`, `src/lib/catalog/database.ts` | Campaign-session API for the single catalog writer. |
| `src/components/inventory/InventoryPanel.tsx`, inventory API and `src/features/inventory/data.ts` | UUID grants, independent items, effective item normalization and stack identity. |
| `src/lib/utils/rarity.ts`, `src/app/globals.css`, inventory and loadout cards | Shared rarity order, Legendary eligibility and Ascendant appearance. |
| `supabase/RUN_THIS_IN_SUPABASE_PART_1.sql` | Rarity enum, nullable catalog foreign keys, inventory rules, one-time baseline data, shop acquisition. |
| `supabase/RUN_THIS_IN_SUPABASE_PART_2.sql` | DM writer, final serialization, transfers and stock, loot boundary, one-time seed and Bow repair. |
| `scripts/test-catalog.mjs`, `test-catalog-browser.mjs`, `check-loot-workbook.mjs` | Database integration, desktop/mobile workflow and workbook comparison. |

## Database Safety

The catalog writer calls the server-side DM session check before reading or mutating a definition. A row lock and expected revision prevent stale edits. The browser uses the normal publishable-key transport and campaign session, not a privileged service credential. Catalog storage uses RLS; the checked-in inventory, crafting and currency helpers that accept no campaign-session token are no longer granted as direct frontend operations. Authorized gameplay RPCs still invoke them internally.

One-time bootstrap markers separate catalog and workbook initialization from routine installs. Existing catalogs and loot pools are not reseeded by the runners. A deliberate DM workbook import is a separate operation and excludes already linked or DM-revised catalog definitions from overwrite; no new spreadsheet import or export feature is part of this phase. Reapplying the SQL no longer grants starter armor to every existing character or runs legacy animal placement on a database with canonical stables. Character creation still uses its normal starter gear.

The workbook and embedded seed both specify **1 Dragonscale Scale** for Dragonscale Bow. The versioned repair updates only an existing `dragonscale-bow` recipe with the old two-scale cost and expected material. It does not touch other recipes, item IDs, loot weights, quantities or probabilities. Ascendant is excluded from the workbook and random-loot editors and rejected by the loot-table constraint.

## Verification and Release

- `npm run test:catalog` runs both SQL files in isolated PostgreSQL, exercises campaign tokens and inventory, and snapshots catalog, inventory, recipes, and loot before and after reruns.
- `npm run test:catalog:browser` starts a temporary local preview against an isolated database and exercises the actual Update Assets page and catalog API.
- `npm run check:loot-workbook -- "<path to Loot Drops.xlsx>"` compares 165 rows and all 3,360 generator combinations. It is read-only. A shared reader can pass base64 through `--base64-stdin` for a workbook open in Excel.

Before a release, verify a recoverable backup and rehearse the two ordered SQL files on a recent, isolated copy of production. The fresh in-memory harness defers SQL function-body checks during setup for legacy forward references from Part 1 to Part 2, then restores them before exercising RPCs. This does not certify live schema drift or Supabase's existing grants. Check a DM and ordinary player account against staging; compare catalog and loot counts, a sample of equipped and unique items, and the pre/post Bow cost. Apply Part 1 and Part 2 before publishing the matching app, so the catalog APIs are present before the UI calls them. No production SQL or Vercel deployment is authorized by this task.

Later phases should build their percentage and class-specific calculations on the existing shared-definition/instance distinction, and give the wizard and preview the same presentation and calculation paths. No new ability engine, guided creator, character tester or workbook synchronizer is activated here.
