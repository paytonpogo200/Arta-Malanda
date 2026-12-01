# Phase 6: Item Workbook and Release

## Managing Items

**Update Assets > Spreadsheet Management** holds the workbook tools. Export the current workbook, edit the item rows in Excel, then upload that file for review. Item Details is the full permanent catalog, including catalog-only and archived records. Loot Table is the configured loot subset; its original seventeen columns stay in place. Site-only columns at the right carry stable IDs, eligibility, retained disabled weights, Ascendant approval, loot notes, and the derived roll quantity step. Use the exported catalog ID for renames. Leave IDs blank for a genuinely new item.

The review compares individual fields, keeps missing entries by default, and allows individual changes to be skipped. For missing entries, archiving is preferred. Hard deletion is only permitted for a DM-added definition without inventory, shop, loot, or conversion references. An import from the original four-sheet layout can update items by unambiguous name, but it cannot infer that a missing catalog-only item should be removed. A new four-sheet row does not enable loot automatically.

**Loot Configuration** handles eligibility, biome, difficulty, weights, quantities, and Tower/Base eligibility. Catalog fields and conversion rules can be changed in the catalog or through the reviewed workbook. Disabling eligibility does not delete the definition or its saved weight. A new Ascendant drop needs an explicit approval and a positive, independent per-item weight; no Legendary luck multiplier or assumed balancing value is assigned.

## Fidelity and Storage

The held template is the latest provided Desktop workbook, kept unchanged as `src/features/exploration/loot-workbook-template.xlsx`. The exporter writes into its existing OOXML parts instead of rebuilding the workbook. It preserves workbook order, dropdowns, styles, and settings; it adds Item Details. The source SWITCH expressions are emitted as equivalent IF branches for desktop Excel installations that cannot calculate the original formulas. The Generator's 254-row reference ceiling is automatically expanded alongside matching helper formulas, up to the template's 999 configured loot rows. For newly linked half-unit loot only, the quantity formula uses the catalog's half-unit step.

Unexpected formula, dropdown, named-range, and Settings differences are flagged separately. Approval retains the trusted formulas and Settings; it never adopts arbitrary spreadsheet formulas. If the site's approved generator settings differ from this reference, export fails with a reconciliation message rather than emitting a workbook with incorrect odds.

The deployed item catalog and inventory tables remain authoritative. The loot table stores an optional catalog foreign key for explicitly managed linked entries; existing legacy awards and rules are not bulk-converted. Existing writers still enforce the linked-copy restrictions. Import, validated loot updates, and conversion changes commit in one transaction guarded against stale reviews. Uploads are restricted to DM sessions and bounded XLSX archives. No uploaded formulas are executed by the website.

## History and Recovery

Approved imports keep the source file, before/after snapshots, approver, change counts, and version ID. Exports record the approved snapshot and configuration changes also create a history entry. Historical approved and before-update workbooks are generated from their recorded snapshots. Download a before-update workbook and review it as a new import to undo the affected definitions and loot rows without restoring ownership, wallets, or inventory. Leave unrelated changes unchecked. A hard-deleted, unreferenced item can be recreated from the saved properties with a blank ID; it receives a fresh ID. Use archiving when the original identity should be recoverable.

## Release Procedure

The release requires a **recent isolated production copy** with equivalent Supabase roles and extensions, plus a recoverable production backup. A disposable development database is not that copy. Do not push to the Vercel-linked branch or touch the live database until the rehearsal passes.

1. Obtain a recent backup or clone, record its timestamp, and verify that the isolated project can be restored. Confirm the connection and project identity before running SQL. Use separate staging credentials and an isolated site preview.
2. Save pre-migration inventory, catalog, loot, shop, reward, and configuration snapshots. Use ID-sorted rows and keep the snapshots private. In particular preserve inventory IDs, characters/properties, parent/root slot, quantities, loadout, enchantments, enhancement counts, modifiers, and book data.
3. Run [SQL Part 1](../supabase/RUN_THIS_IN_SUPABASE_PART_1.sql) first: core schema, item identities, equipment calculation, placement and shared item writers.
4. Run [SQL Part 2](../supabase/RUN_THIS_IN_SUPABASE_PART_2.sql) second: catalog and guided item operations, workbook metadata, versions, validation, and synchronization. The two runners include all pending Phases 2 through 6; do not run an older copy after them.
5. Verify stable ownership and placement, catalogue customizations, active loot and settings, and role restrictions. Repeat both runners and verify that no DM-approved values revert. Use the actual staging site to test a linked grant, a gift or trade, book reading, an export/re-import, and a failed import. Compare with the initial snapshot; do not treat a successful SQL execution as data-preservation evidence.
6. Back up production and record the live app deployment and database baseline. After an approved rehearsal, apply the same two runners to production in order, verify key read-only checks, then commit and push through the existing Git/Vercel workflow. Verify the resulting live deployment using DM and player accounts without granting or editing real player items. For rollback, use the previous deployment if the app is affected; use verified backups or narrowly scoped recovery for data changes, depending on the incident.

### Read-Only Staging Checks

```sql
select count(*) as item_count, md5(coalesce(string_agg(
  (to_jsonb(i) - 'updated_at' - 'item_catalog_id' - 'is_independent_item')::text,
  E'\n' order by i.id
), '')) as inventory_fingerprint from public.inventory_items i;

select count(*) as active_loot, md5(coalesce(string_agg(
  (to_jsonb(l) - 'updated_at' - 'catalog_item_id' - 'ascendant_approved')::text,
  E'\n' order by l.id
), '')) as active_loot_fingerprint from public.loot_items l where l.is_active;

select c.relname,c.relrowsecurity,
  has_table_privilege('anon',c.oid,'SELECT') anon_select,
  has_table_privilege('authenticated',c.oid,'INSERT') authenticated_insert
from pg_class c where c.oid in ('public.item_workbook_versions'::regclass,
  'public.item_catalog'::regclass,'public.loot_items'::regclass);

select count(*) dangling_links from public.inventory_items i
left join public.item_catalog c on i.item_catalog_id=c.id
where i.item_catalog_id is not null and c.id is null;
```

## Verification and Release Status

- The 37 local database and regression tests passed, including a second SQL install with an approved import and Ascendant record present. Failed imports rolled back, direct player access was denied, a linked loot award kept its catalog ID, and recovery changed only the intended loot value.
- The original 165 source rows and all 3,360 loot combinations matched. The database regression repeated the 3,360 comparisons after adding and then disabling a new loot entry.
- Desktop Excel recalculated the standard export, preserved the five dropdowns, and rolled an exclusive half-unit fixture from row 266 of the expanded export. A standard export saved again by Excel returned no formula, dropdown, or item differences.
- The catalog and workbook browser tests covered desktop and mobile, including review, confirmation, download, and history. SQL validation, TypeScript, ESLint, and the production build passed; the build trace includes the preserved template.
- No recent isolated production copy or verified backup was available in this workspace. Staging and live smoke tests remain outstanding. No Git push, live SQL, or Vercel deployment was performed.
- The production-only npm audit also reported six advisories against pre-existing dependency versions, including a critical advisory on the pinned Next.js version and a high advisory on the existing `xlsx` package. The new XLSX upload endpoint uses bounded ZIP/XML parsing, not the old `xlsx` upload parser. Resolve or explicitly assess the existing advisories and retest the release build before going live.
