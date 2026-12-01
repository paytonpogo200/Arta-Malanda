# Item System Final Polish

## Update Assets

The catalog opens first and has compact, paginated rows. Search, type and rarity filters, status, sorting, and Clear Filters are above the list. Create Item stays in the catalog header. Open a row for inspection, editing, duplication, archiving, or restoration. Other Assets separates classes, city stores, spells, and the bestiary into individual views.

Spreadsheet Management puts Import Workbook and Export Current Workbook first. The import explains the workflow before showing the file picker. The existing review shows field differences, defaults missing entries to Keep Existing, and keeps catalog membership separate from loot. Review Summary shows the exact selections before Confirm Import. History and recovery continue using the existing import transaction and stored versions.

The previous release's public workbook route initially returned 404 immediately after the GitHub push. The same production route now returns the expected 401 JSON response for an unauthenticated request. This confirms that the route is deployed; it does not verify the signed-in DM view or identify when a particular user saw the missing controls.

## Books

The existing font-size control applies to selected text: 12, 14, **16**, 18, and 20 px at the normal root scale. Line spacing applies to paragraphs and headings: 1.20, 1.45, **1.72**, 1.95, and 2.20 times the font size. In unformatted legacy books the existing type rules, pagination, blank pages, and covers still apply. Editor and reader share the same layout and spacing styles.

## SQL and Release Gate

The user reported that the earlier Phase 2-6 SQL succeeded on production. The polish release only changes the definition of `public.validate_book_node(jsonb, integer)` in [SQL Part 1](../supabase/RUN_THIS_IN_SUPABASE_PART_1.sql). It allows the new paragraph/heading attribute and does not rewrite book rows.

For an installation starting from the older baseline, the complete order is [SQL Part 1](../supabase/RUN_THIS_IN_SUPABASE_PART_1.sql), then [SQL Part 2](../supabase/RUN_THIS_IN_SUPABASE_PART_2.sql). If the earlier release is already installed, rehearse and run just the complete `create or replace function public.validate_book_node` statement from updated Part 1. Part 2 did not change for this patch.

After applying that statement, this read-only query should return true:

```sql
select position('lineSpacing' in
  pg_get_functiondef('public.validate_book_node(jsonb,integer)'::regprocedure)
) > 0 as book_spacing_supported;
```

The latest brief requires a recoverable production backup and successful rehearsal against an isolated copy. Once those are available, verify the replacement function there, confirm an existing book still reads identically, and save/reopen a disposable book with mixed sizes and spacing. Then apply the validated statement to production before pushing the app through GitHub/Vercel. Signed-in production smoke tests should use read-only checks or a disposable fixture, not real player inventory changes.

## Local Verification

- The 38 integration and regression tests cover books, scheduling, the catalog, item creation, equipment, and workbook transactions.
- The local browser checks cover catalog pagination, filtering and actions; the file picker, reviewed import, and confirmation; and book font size, spacing, legacy pages, and desktop/mobile pagination.
- Native Excel recalculated the workbook, preserved all five dropdowns, selected a half-unit entry beyond row 255, and saved a copy that re-imported without false changes. All 165 reference item rows and 3,360 loot settings combinations still match.
- Next.js was updated to 16.4.6 and SheetJS to the official 0.20.3 distribution. The stale Sharp override was removed; compatible dependency updates brought the local npm audit to zero reported advisories.
