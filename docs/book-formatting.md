# Book Formatting And Preservation

## What Changed

The existing library, inventory, and house book flows now share one editor and reader. The front cover keeps its established decorations, spine, border, and title/author layout. Added matching back covers, eight cover-color presets, a custom picker, and title sizing measured against the available cover width.

The editor uses [Tiptap's React integration](https://tiptap.dev/docs/editor/getting-started/install/react), with a deliberately restricted schema: paragraphs, three heading levels, bold/italic/underline, left/center/right/justified alignment, and bullet/numbered lists. It includes undo, redo, selected-text clearing, keyboard shortcuts, active toolbar states, and page-removal confirmation. Add Page stays outside the scrolling writing area, so it remains reachable without covering text. A newly added page receives focus.

The rich editor is lazy-loaded only when a book is edited; ordinary inventory and shop browsing do not eagerly load its editing engine.

### Five Font Sizes

The compact Font Size selector adds exactly five presets: 1 = 12px, 2 = 14px, 3 = 16px, 4 = 18px, and 5 = 20px at the site's normal 16px root. Sizes use rem units to respect browser font settings. Size 3 retains the original 1rem body text and 1.72 line height; existing text without a size mark is unchanged. Selecting Size 3 removes the explicit size mark rather than rewriting ordinary text. Heading levels and their existing default sizes remain independent.

Sizes 1 through 5 use proportional line heights of 1.64, 1.68, 1.72, 1.76, and 1.8. The normal paragraph baseline remains a minimum for mixed small/normal text; larger spans expand the line box to prevent overlap. Existing paragraph margins and book dimensions are unchanged. The renderer and measurement elements share these exact styles, so smaller text fits more words and larger text flows onto more presentation pages. Authored page boundaries, blank leaves, covers, and stored text are untouched.

The existing Tiptap architecture gains a small `src/components/books/FontSize.ts` mark, not a dependency or new editor. `BookEditor.tsx`, `BookReader.tsx`, `content.ts`, `pagination.ts`, and scoped styles support the mark end to end. SQL Part 1's existing validator accepts only the five numeric presets; no new columns or bulk migration are needed. Apply updated Part 1 before saving sized text (Part 2 has no changes in this follow-up). An older validator rejects the save and leaves the draft open rather than losing formatting.

The follow-up passed 19 database/logic tests and 12 desktop/mobile browser scenarios. Tests cover all five computed sizes, default equivalence, selected text, typing inheritance, mixed existing marks, persistence, invalid-size rejection, and measured long-book pagination at desktop and 320px mobile widths. Size 5 produced more pages than Size 1 with every word retained. Existing blank pages, covers, headings, lists, and legacy text checks remain passing. These are isolated test books, not edits to live campaign books. Pagination remains read-time measurement with debounced resizing, not full-book repagination on each editor keystroke.

## Existing Books

Existing library books use `market_products.document_pages` (an explicit JSON array of strings) and `document_content` (plain text). Carried books previously used `inventory_items.item_description`. Page delimiters in plain text are form feeds or `--- page ---` separators; these are not HTML or Markdown documents.

Readers now respect explicit page arrays, preserve empty leaves and page order, and retain leading/trailing whitespace and paragraph breaks. Plain-text HTML-like strings are displayed literally, not executed or interpreted as formatting. The old 950-character display split, trimming, empty-page filtering, and 950/12,000-character library save truncation are removed. Book purchase no longer truncates the copy or prefers a potentially incomplete summary over explicit pages.

No bulk content conversion is performed. The SQL runner no longer backfills plain text into page arrays merely because an array is empty; the reader handles that fallback. Opening a reader or editor makes no content write. Untouched pages remain `{kind: "plain", text: ...}` when another page is formatted. A page becomes structured rich text only after a real editor change. The editor preserves Windows CRLF line endings when projecting that page back to plain text.

The generated reader fallback `Blank page.` is removed. Empty leaves have no visible placeholder or page number. Literal user-written `Blank page.` remains untouched and visible. Blank binding leaves remain where needed; the back cover occupies the correct final position rather than adding filler content pages.

Compatibility was verified on isolated copies representing short books, long books, many pages, intentional empty leaves, literal placeholder words, unusual spacing, CRLF, accented/combining characters, emoji, CJK text, and long unbroken words. Production books were not accessed or modified for testing. This is not a claim that every live production book has been individually inspected.

## Storage, Permissions, And Saving

The two existing SQL runners remain canonical. Part 1 adds nullable `book_data` and a `book_revision` counter to `market_products` and `inventory_items`, plus private validation/text-projection helpers. Part 2 updates the canonical inventory/property writers and adds authorized book creation and safe-save entry points for libraries, inventory, fixed houses, and Wagon Homes. There is no separate migration file and no destructive migration requiring a content backup.

`book_data` is versioned JSON with separate `coverColor`/optional `author` metadata and ordered mixed plain/rich pages. Rich pages use restricted ProseMirror JSON, not unrestricted HTML. Plain page projections remain in the original text columns for compatibility. Colors are validated six-digit hex values. Old books default to their existing leather brown; no random recoloring is applied.

SQL rejects unsupported nodes, executable attributes, unsafe marks, invalid colors, excessive nesting, and invalid page structures. Library sale listings hide both legacy text and rich pages until authorized; the public `bookCoverColor` field reveals only the cover color. Existing ownership, shop-management, DM item-editing, and delegated display-book editing permissions remain in force. No player gains permission to edit someone else's book.

Edits still use explicit Save/Publish, not database writes on every keystroke. Row locks and expected book revisions reject stale saves. Legacy text edits also increment the revision. Failed saves keep the current editor open and show an error inside the book's modal. Library page/cover drafts additionally use account/book-scoped browser storage with an explicit Restore Draft choice; browser-storage restrictions can prevent that optional recovery, but do not discard the live editor state. Unsaved content edits warn on browser unload.

New `save_library_book` and `save_inventory_book` RPC entry points delegate to the same canonical writers. The application intentionally does not fall back to old save RPCs for formatted books: deploying the frontend before the SQL therefore produces an installation error, not an old writer silently dropping formatting or truncating text. Browser-storage cleanup is best-effort and cannot turn a successful server save into a reported failure.

Purchases copy complete book data, authored leaves, author, and cover before charging/delisting, inside the existing transaction. Full inventories abort before payment or shelf changes. Product row locking prevents duplicate purchases of the same unique listing. Whole-item gifts/trades/property moves retain the item instance; the historical partial-stack transfer path now copies book metadata too.

## Rendering And Pagination

Authored page boundaries are preserved. A long authored leaf may have presentation-only continuations; those continuations are never saved back into the book. Layout waits for fonts, then measures the actual reading width, line heights, headings, marks, lists, and page body height. Left and right pages have consistent content widths, including their border space. Resize triggers remeasurement rather than changing stored text.

Splits prefer whitespace and preserve all characters. Oversized unbroken words can continue at Unicode grapheme boundaries; the renderer uses wrapping/hyphenation without inserting characters into storage. List markers stay with their item, numbered lists keep their numbering, and continuation fragments do not repeat a bullet. Headings are kept with the start of following text where they can fit together. An overflow-safe reading body remains available during a viewport transition rather than silently clipping content.

Mobile retains the site's stacked book spread, with no false center gutter running through an individual page. Toolbar controls wrap instead of overflowing. Cover text switches contrast for light custom colors, and title sizing responds to its container rather than viewport-based font rules.

## Files

- `src/features/books/content.ts`: structured data, exact legacy compatibility, text projection, cover defaults/contrast.
- `src/features/books/pagination.ts`: measured, non-destructive reading continuations.
- `src/components/books/BookEditor.tsx`: focused rich-text controls, authored pages, recovery, cover picker.
- `src/components/books/BookReader.tsx`: shared covers, paper spreads, blank leaves, page navigation.
- `src/components/cities/CitiesPanel.tsx`: library creation/editing/publishing, reader, cover-colored shelf cards.
- `src/components/inventory/ItemEditorFields.tsx` and `InventoryPanel.tsx`: shared book editing/inspection and inline save errors.
- `src/components/houses/HousePanel.tsx`: house/Wagon Home book reading and editing.
- Inventory creation routes under `src/app/api/characters/[id]/inventory`, `src/app/api/houses/[ownerId]/items`, and `src/app/api/houses/mobile-items/[id]`: atomic structured-book creation.
- Library/inventory/property update routes: book-version-aware save entry points; `src/lib/books/database.ts` supplies the missing-update error message.
- `src/features/cities/data.ts`, `src/features/inventory/data.ts`, `src/lib/types.ts`: book metadata/revision normalization and types.
- `src/app/globals.css`: scoped editor, pagination, paper, and cover styles.
- `supabase/RUN_THIS_IN_SUPABASE_PART_1.sql` and `PART_2.sql`: schema, existing RPC corrections, validation, creation, and transfer preservation.
- `scripts/test-books.mjs`, `scripts/test-books-browser.mjs`, and `scripts/test-support/books-*`: safe test fixtures and regression suites.
- `package.json` and lockfile: pinned editor dependencies and test commands.

## Tests And Installation

```text
npm run test:books
npm run test:books:browser
npm run test:availability
npm run validate:sql
npm run typecheck
npm run check:unused
npm run lint
npm run build
```

Book database tests execute the actual feature SQL/functions in isolated PGlite with fixtures for existing account, wallet, and placement dependencies. Browser tests use the actual editor/reader, actual Next book-update API, and those SQL functions through simulated Supabase transport. No production accounts or books are used. Tests cover preservation, save/reload, styles/lists/shortcuts, selection clearing, failure/recovery, measured bounds, covers, and 1280/390/320-pixel layouts. Screenshots/results are in ignored `outputs/books-browser`. The temporary browser-test page is removed on teardown and is not part of deployment.

Results: 17 book database/logic tests and 10 book browser scenarios passed, including a missing-SQL deployment simulation that leaves the saved book untouched. The existing 14 scheduling database tests also passed. SQL validation, typechecking, unused-code checking, lint, and the production build passed. Desktop/mobile screenshots were visually inspected, including title fit and non-overlapping editor actions.

Apply SQL Part 1 then Part 2 in Supabase, deploy the matching application, and refresh open browser tabs. Confirm one existing display book and a safe new sale book in the live campaign, including a delegated editor, purchase into inventory, and movement to/from a house. Those live deployment/integration checks remain separate from local verification.

## Limits And Recovery

New edits have explicit safety limits of 500 authored pages, 4 MB of structured data, and 40 nesting levels. An over-limit save fails with an error instead of truncating anything; reading legacy content is not subject to the save conversion. Very large books or highly unusual nested formatting need live review before claiming universal coverage.

No production content export or backup was taken, because no production content transformation was performed. Do not drop the new columns when rolling application code back: rich JSON and its plain-text projections should be retained. Avoid running older SQL writers, which contain the removed truncation behavior. Previously truncated text that is already absent from both old fields cannot be reconstructed by this update.

The dependency audit still reports pre-existing advisories in the application's older framework/tooling/spreadsheet dependencies. They were not silently upgraded as part of the book change; no Tiptap/ProseMirror package appeared in the reported advisory list.
