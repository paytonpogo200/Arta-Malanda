# Storage integrity and book spacing

## Before releasing

Run [AUDIT_ADDITIONAL_STORAGE_READ_ONLY.sql](../supabase/AUDIT_ADDITIONAL_STORAGE_READ_ONLY.sql) in the production SQL Editor as an authorized administrator. It writes nothing and can be discarded after use. Keep its results for comparison: each row shows the original container ID, owner, assignment, capacity, direct contents, and proposed action. Rylas is listed first when present. The totals count all inventory instances, containers, and contained instances. Rows marked for manual review need inspection, not a replacement item.

Obtain and verify a restorable backup of the live database before running the write scripts. The GitHub SQL files are not a copy of live player data. Rehearse the same release against the backup or an approved isolated database, resolve ambiguous rows, and avoid concurrent gameplay during the two production scripts.

## Release order

1. [RUN_THIS_IN_SUPABASE_PART_1.sql](../supabase/RUN_THIS_IN_SUPABASE_PART_1.sql) adds the recovery marker and updates the shared classification and inventory writers.
2. [RUN_THIS_IN_SUPABASE_PART_2.sql](../supabase/RUN_THIS_IN_SUPABASE_PART_2.sql) reconciles existing assignments in a transaction and installs the uniqueness, withdrawal, and retirement rules. Do not leave the release between the two parts.
3. Rerun the read-only audit. Compare the original container IDs, ownership, capacities, contents counts, and overall totals. Confirm zero duplicate active assignments. Verify Rylas's original Wagon Home specifically, then publish the matching application build through Vercel.

Keep the versioned scripts on GitHub; the successful SQL Editor query tabs are not required for the site to run. Neither write script is a rollback: restore from the verified database backup for data rollback. Reverting only the application code does not undo database changes.

## What is preserved

Wagon Homes and Caged Wagons previously bypassed additional storage activation and were explicitly repacked by the canonical SQL. Older duplicate reconciliation could also move contents to another container and inflate storage capacity. The replacement keeps a single valid active unit; absent a unique valid assignment, it prefers an occupied unit, then a previously active unit, then oldest creation time and ID. No contents are merged or recreated during repair. The transaction compares every item ID and fingerprints its ownership, contents links, and metadata before and after reconciliation; only eligible root assignment fields and their update timestamp may differ.

An occupied duplicate appears under **Temporary Storage**. The owner or DM can withdraw its items to valid destinations, but cannot deposit, spend, sell, gift, or trade from it. When empty, the original owned container returns to a free base slot. If none exists, it is packed and held pending a free slot; it does not grant capacity. Normal fixed houses and stables remain separate.

Both book modes use the same paragraph and line-spacing rules. The five multipliers are **1.52, 1.62, 1.72, 1.82, 1.92**. Enter still creates a paragraph; ordinary paragraphs add no extra gap, while empty paragraphs take a line and heading/list semantics remain unchanged. There is no rewrite of existing book data.

## Local verification

`npm run test:storage` exercises the complete SQL files, read-only audit, deterministic repair, idempotency, owner-scoped reads, prohibited deposits, withdrawal and retirement, full inventories, wagon grants and transfers, and named animals. These fixtures are synthetic and do not establish live results.

`npm run test:books:browser` compares wrapped, Enter-created, and intentionally blank lines in the real editor and reader, alongside existing book formatting and pagination coverage.
