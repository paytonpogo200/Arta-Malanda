# Arta Malanda

Campaign dashboard for the Arta Malanda table.

The app uses Next.js and Supabase RPC functions. Its rerunnable database setup is split into two ordered SQL files so each fits comfortably in the Supabase editor. Keep schema, function, seed, import, and data-transition work in those files and run Part 1 before Part 2.

## Local setup

1. Copy `.env.example` to `.env.local`.
2. Add fresh Supabase project values when ready.
3. Install dependencies.
4. Run `npm run dev`.

## Supabase

Use one SQL source only:

- `supabase/RUN_THIS_IN_SUPABASE_PART_1.sql`
- `supabase/RUN_THIS_IN_SUPABASE_PART_2.sql`

Do not add numbered migration folders or separate data migration files. If schema or seed behavior changes, rewrite the affected section in the runner cleanly.

## Project discipline

See `docs/project-rules.md`.

## Availability and sessions

Calendar selection, recurring availability, DM date blocks, scheduling, and RSVPs use the existing accounts, notifications, and live-update channel. See [the scheduling notes](docs/availability-scheduling.md) for installation, implementation, tests, and production checks.

## Books

See [book formatting and preservation](docs/book-formatting.md) for the shared rich-text editor, cover colors, pagination, backward-compatible storage, installation, and safe-copy tests.

## Item Catalog

See [Item Catalog Phase 2](docs/item-catalog-phase-2.md) for linked and one-off items, Ascendant, seed safeguards, and release checks.

See [Phase 3 equipment effects](docs/equipment-effects-phase-3.md) for modifier rules, DM editing, and staged verification.

See [Phases 4 and 5: guided item creation](docs/item-creator-phases-4-5.md) for the wizard, read-only equipment testing, persistence, and the release gate.

See [Phase 6: workbook operation and release](docs/item-workbook-phase-6.md) for import, export, recovery, and the staged database checklist.

See [Final item system polish](docs/item-system-final-polish.md) for the catalog, import review, book spacing, and the narrow follow-up SQL.
