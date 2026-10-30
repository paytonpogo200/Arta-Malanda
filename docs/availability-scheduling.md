# Availability And Session Scheduling

## Installation

Database changes live in the existing canonical runner, `supabase/RUN_THIS_IN_SUPABASE_PART_2.sql`, between `AVAILABILITY_AND_SESSIONS_BEGIN` and `AVAILABILITY_AND_SESSIONS_END`. No separate migration file or replacement backend was added. Run the normal Part 1 then Part 2 sequence in Supabase. Reruns preserve saved availability and roster settings.

After deploying the matching application, open **Availability**. The DM should open Scheduling Settings to verify the roster and time zone. Initial membership includes each player account with a player character once, regardless of character count. This installation has one campaign, not a multi-campaign membership model. The initial zone is `America/New_York`, matching the existing daily-reward schedule; it is editable before upcoming sessions are booked.

No environment variables, production dependencies, or authentication changes are required.

## Files

- `src/features/availability/calendar.ts`: date-only arithmetic, weekly rules/overrides, attendance, recommendations, and IANA time-zone conversion.
- `src/features/availability/data.ts`: scheduling types, immutable optimistic projection, and API requests.
- `src/features/availability/useCalendarEdits.ts`: batched serial saves and account-scoped browser draft recovery.
- `src/components/availability/AvailabilityPanel.tsx`: calendar, date inspection, upcoming/history, and DM organization.
- `src/components/availability/CalendarGrid.tsx`: click/drag selection, keyboard navigation, and mutually exclusive date styling.
- `src/components/availability/ScheduleForms.tsx`: weekly, roster/time-zone, and session forms, including reschedule confirmation.
- `src/components/availability/SessionDetails.tsx`: session details and independent RSVP controls.
- `src/components/availability/ScheduleDialog.tsx`: existing modal presentation with focus containment, restoration, and Escape handling.
- `src/app/api/availability/route.ts`: cookie-authenticated read/write boundary.
- `src/components/app-shell/DashboardClient.tsx`, `DashboardShell.tsx`, and `NotificationHub.tsx`: lazy tab, responsive navigation, and session notification links. Notification snapshots compare contents rather than only their count.
- `src/app/globals.css`: scoped styles using the existing fantasy palette and mobile bottom-navigation clearance.
- `supabase/RUN_THIS_IN_SUPABASE_PART_2.sql`: seven private tables, three private helpers, and eight token-authorized RPC entry points.
- `scripts/test-availability.mjs`, `scripts/test-availability-browser.mjs`, and `scripts/test-support/schedule-database.mjs`: isolated database, logic, and browser tests.
- `package.json` and lockfile: test scripts and dev-only PGlite/Playwright dependencies.

## Storage And Rules

Weekly rules store weekdays and an effective date, not thousands of future dates. Changes apply from the current campaign day onward; earlier effective-date versions remain available for historical queries. Date overrides store `available` or `unavailable`; `inherit` deletes the override. A missing rule and missing override mean **not responded**, not unavailable. Toggling a recurring date changes only its exception. The date inspector identifies the source and can restore the weekly rule.

The roster contains accounts, not characters. The DM can maintain it independently of character creation. Nonmembers cannot access the schedule. All seven tables enable RLS and revoke direct table privileges. Existing custom session-token authentication determines every actor; writes never accept a target player ID for availability or RSVP. Private helpers are not callable by anonymous or authenticated API roles.

Blocks are separate from availability, so unblocking reveals original selections. Only the DM can change them. Sessions prevent blocking every date they occupy, including overnight dates. Booking checks blocks and existing intervals atomically. One active official session is allowed per starting date. Edits/bookings are limited to the next two years; reads are bounded to 63 days plus the next 90 days for recommendations.

Session times are absolute instants alongside the campaign's IANA zone. PostgreSQL and browser Intl use real zone offsets. Nonexistent DST times are rejected; repeated hours offer first/second occurrence. Durations are elapsed minutes, up to 24 hours. Zone changes are blocked while upcoming sessions remain, rather than silently moving them. Past sessions retain their recorded zone.

Session edits and RSVPs use versions to reject stale submissions. Moving a start time clears RSVPs and asks players to respond again. Cancellation preserves history. Historical sessions are paginated. RSVP never changes ordinary availability.

## Presentation And Synchronization

Dates use one state: dark gold session, opaque burgundy block, green availability, or neutral brown, in that order. A secondary dot preserves availability on session dates. The grid, legend, sidebar, and dialogs reuse existing fonts, buttons, and modal framing. Mobile counts remain compact; bottom navigation scrolls horizontally instead of squeezing labels.

Calendar edits are optimistic and batched after 400 ms. Saves run serially; older acknowledgments cannot remove newer drafts. Earlier reads are invalidated when a save commits. Failed drafts retain Retry/Discard controls and persist per account in browser storage for reload recovery. No credentials are stored. Browser storage restrictions can prevent reload recovery, but server saving still works.

Session creation, meaningful edits, rescheduling, and cancellation use existing campaign notifications. Only roster players are notified. RSVP changes notify the DM; unchanged responses do not duplicate notices. Availability edits do not send notifications. Notification actions open the corresponding session, including canceled sessions, without a page reload.

Committed writes update existing `app_live_updates` metadata under `availability`; notification triggers keep their existing behavior. Clients refetch through the authenticated API. A visible-page 30-second refresh and focus recovery catch reconnection gaps and campaign midnight changes. Private rows are not exposed in a new public realtime table.

## Verification

Local results for this update: 14 database/date-logic tests and 10 browser scenarios passed. SQL validation passed (320 function definitions and 116 application RPC references), as did typecheck, unused-symbol checks, lint, and the production build. Desktop and 390/320-pixel screenshots were inspected. The production build needed normal process access after the restricted runner prevented Next's style compiler from starting; the successful run used the unchanged build command.

```text
npm run validate:sql
npm run test:availability
npm run test:availability:browser
npm run typecheck
npm run check:unused
npm run lint
npm run build
```

Database tests execute the feature's actual SQL in isolated PostgreSQL-compatible PGlite with minimal existing-service fixtures. Coverage includes recurrence/history, overrides, membership, reruns, authorization/RLS, DST gaps/folds, atomic block failures, overnight conflicts, stale edits/RSVPs, notices, cancellation, history pagination, and recommendations.

Browser tests exercise the actual Next application against that database through simulated Supabase RPC and realtime transport, not production. Coverage includes click/keyboard/drag saves, refresh persistence, delayed acknowledgments, failed-save retry/recovery, weekly forms, DM live refresh, notifications, RSVP, create/reschedule/cancel, and 1440/390/320-pixel layouts. Screenshots/results go to ignored `outputs/availability-browser`. Windows uses installed Edge; override with `ARTA_BROWSER_EXECUTABLE` if necessary.

These tests do not prove production Supabase replication, Vercel configuration, or all unrelated gameplay. After applying SQL and deployment, run this live smoke test with one DM and two roster players:

1. Verify roster/zone; save weekly availability and a one-date exception. Refresh player pages.
2. Watch DM updates without manual refresh. Block/unblock a date; confirm underlying availability survives.
3. Schedule, follow notifications, and send different RSVPs. Confirm DM totals update.
4. Reschedule and confirm; verify RSVPs reset. Cancel and reopen the cancellation notice.
5. Check month navigation, narrow phone layouts, and actions above bottom navigation.
6. Smoke-test existing Characters, Cities/shops, Battlefield, and other notifications. Isolated tests never change live inventory, wallet, shop, or battle data.
