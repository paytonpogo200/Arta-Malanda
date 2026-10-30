import assert from 'node:assert/strict';
import fs from 'node:fs';
import { test } from 'node:test';
import ts from 'typescript';
import { featureSql as sql, id, scheduleDatabase } from './test-support/schedule-database.mjs';

const loadTs = async (path) => import(`data:text/javascript;base64,${Buffer.from(ts.transpileModule(fs.readFileSync(new URL(path, import.meta.url), 'utf8'), { compilerOptions: { module: ts.ModuleKind.ESNext, target: ts.ScriptTarget.ES2022 } }).outputText).toString('base64')}`);
const calendar = await loadTs('../src/features/availability/calendar.ts');
const models = await loadTs('../src/features/availability/data.ts');
const db = await scheduleDatabase();
const query = async (statement, args = []) => (await db.query(statement, args)).rows;
const scalar = async (statement, args = []) => Object.values((await query(statement, args))[0])[0];
const today = await scalar("select (now() at time zone 'America/New_York')::date::text");
const future = calendar.addDays(today, 10);
const snapshot = async (token = 'a', start = today, end = calendar.addDays(today, 41)) => scalar('select public.get_campaign_schedule($1,$2::date,$3::date)', [token, start, end]);
const availability = (changes, token = 'a') => db.query('select public.save_campaign_availability($1,$2::jsonb)', [token, JSON.stringify(changes)]);
const block = (date, blocked = true, token = 'dm', reason = 'No session') => db.query('select public.save_campaign_blocked_dates($1,$2::jsonb)', [token, JSON.stringify([{ date, blocked, reason }])]);
const createSession = (date, extras = {}, token = 'dm', sessionId = null, version = null) => scalar('select public.save_campaign_session($1,$2::uuid,$3::integer,$4::jsonb)', [token, sessionId, version, JSON.stringify({ date, time: '19:00', title: 'Test Session', duration: 120, ...extras })]);

test('calendar arithmetic does not shift across host time zones, leap days, or year boundaries', () => {
  assert.equal(calendar.moveMonth('2026-12-01', 1), '2027-01-01');
  assert.equal(calendar.moveMonth('2027-01-01', -1), '2026-12-01');
  assert.equal(calendar.addDays('2028-02-28', 1), '2028-02-29');
  assert.equal(calendar.calendarDays('2026-11-01').length, 42);
  assert.equal(calendar.isCalendarDate('2026-02-30'), false);
  assert.equal(calendar.isCalendarDate('2026-03-08'), true);
});
test('Intl and PostgreSQL reject DST gaps and agree on both repeated-hour instants', async () => {
  assert.deepEqual(calendar.localTimeCandidates('2026-03-08', '02:30', 'America/New_York'), []);
  await assert.rejects(() => query("select public.schedule_local_instant('2026-03-08','02:30','America/New_York')"), /does not exist/);
  const candidates = calendar.localTimeCandidates('2026-11-01', '01:30', 'America/New_York');
  assert.equal(candidates.length, 2); assert.equal(candidates[1] - candidates[0], 3_600_000);
  for (const [fold, index] of [['earlier', 0], ['later', 1]]) {
    const instant = await scalar("select public.schedule_local_instant('2026-11-01','01:30','America/New_York',$1)", [fold]);
    assert.equal(new Date(instant).valueOf(), candidates[index]);
  }
  assert.equal(calendar.localTimeCandidates('2026-01-15', '19:00', 'Asia/Kathmandu').length, 1);
  assert.equal(calendar.localTimeCandidates('2026-04-05', '01:45', 'Australia/Lord_Howe').length, 2);
});
test('single-campaign roster counts accounts once, excludes unrelated accounts, and survives reruns', async () => {
  let data = await snapshot();
  assert.equal(data.members.length, 2); assert.equal(data.members.filter((m) => m.id === id(2)).length, 1);
  await assert.rejects(() => snapshot('outsider'), /not added/);
  await assert.rejects(() => snapshot('bad token'), /Log in/);
  await db.query('select public.save_campaign_schedule_settings($1,$2,$3::uuid[])', ['dm', 'America/New_York', [id(2)]]);
  await db.exec(sql);
  data = await snapshot(); assert.equal(data.members.length, 1);
  await db.query('select public.save_campaign_schedule_settings($1,$2,$3::uuid[])', ['dm', 'America/New_York', [id(2), id(3)]]);
});
test('weekly history, overrides, and missing responses use identical frontend attendance rules', async () => {
  await db.query('insert into public.campaign_weekly_availability values ($1,$2::date,$3)', [id(2), calendar.addDays(today, -14), [5, 6]]);
  const weekday = new Date(`${future}T12:00:00Z`).getUTCDay();
  await db.query('select public.save_campaign_weekly_availability($1,$2)', ['a', [weekday]]);
  let data = await snapshot();
  assert.equal(calendar.availabilityFor(data, id(2), future).status, 'available');
  assert.equal(calendar.availabilityFor(data, id(3), future).status, 'unknown');
  await availability([{ date: future, status: 'unavailable' }]);
  data = await snapshot(); assert.equal(calendar.daySummary(data, future).unavailable, 1); assert.equal(calendar.daySummary(data, future).unknown, 1);
  await availability([{ date: future, status: 'inherit' }]);
  await availability([{ date: calendar.addDays(future, 1), status: 'available' }]);
  await db.query('select public.save_campaign_weekly_availability($1,$2::integer[])', ['a', []]);
  data = await snapshot();
  assert.equal(calendar.availabilityFor(data, id(2), future).status, 'unavailable');
  assert.equal(calendar.availabilityFor(data, id(2), calendar.addDays(future, 1)).status, 'available');
  assert.deepEqual(await scalar('select weekdays from public.campaign_weekly_availability where user_id=$1 and effective_from=$2::date', [id(2), calendar.addDays(today, -14)]), [5, 6]);
  assert.equal(calendar.toggleOverride(data, id(3), future, true), 'available');
  assert.equal(calendar.toggleOverride({ ...data, overrides: [{ userId: id(3), date: future, status: 'available' }] }, id(3), future), 'inherit');
});
test('blocked dates preserve availability, reject player writes/bookings, and batch failures are atomic', async () => {
  await availability([{ date: future, status: 'available' }]);
  await block(future);
  await assert.rejects(() => availability([{ date: calendar.addDays(future, 2), status: 'available' }, { date: future, status: 'unavailable' }]), /blocked/);
  assert.equal(await scalar('select count(*)::integer from public.campaign_availability_overrides where user_id=$1 and available_date=$2::date', [id(2), calendar.addDays(future, 2)]), 0);
  await assert.rejects(() => createSession(future), /blocked/);
  await assert.rejects(() => block(calendar.addDays(future, 3), true, 'a'), /Only the DM/);
  await block(future, false);
  assert.equal(calendar.availabilityFor(await snapshot(), id(2), future).status, 'available');
});
let session;
test('session creation and RSVP notify only roster players/DM and keep availability separate', async () => {
  await assert.rejects(() => createSession(future, {}, 'a'), /Only the DM/);
  session = await createSession(future);
  const notices = await query('select * from public.campaign_notifications where source_id=$1', [session.id]);
  assert.equal(notices.length, 2); assert(notices.every((notice) => [id(2), id(3)].includes(notice.recipient_user_id)));
  await db.query('select public.save_campaign_rsvp($1,$2,$3,$4)', ['a', session.id, session.version, 'maybe']);
  let data = await snapshot(); const saved = data.sessions.find((entry) => entry.id === session.id);
  assert.equal(calendar.rsvpSummary(saved, data.members).maybe, 1);
  assert.equal(calendar.availabilityFor(data, id(2), future).status, 'available');
  const before = await scalar('select count(*)::integer from public.campaign_notifications');
  await db.query('select public.save_campaign_rsvp($1,$2,$3,$4)', ['a', session.id, session.version, 'maybe']);
  assert.equal(await scalar('select count(*)::integer from public.campaign_notifications'), before);
  assert.equal(await scalar('select recipient_user_id from public.campaign_notifications where title=$1 limit 1', ['Session RSVP updated']), id(1));
  await assert.rejects(() => db.query('select public.save_campaign_rsvp($1,$2,$3,$4)', ['outsider', session.id, session.version, 'attending']), /not added/);
});
test('existing sessions reject blocking, duplication, and stale edits; rescheduling clears prior RSVPs', async () => {
  await assert.rejects(() => block(future), /Cancel or reschedule/);
  await assert.rejects(() => createSession(future), /already scheduled/);
  const before = await scalar('select count(*)::integer from public.campaign_notifications');
  const same = await createSession(future, {}, 'dm', session.id, session.version);
  assert.equal(same.version, session.version); assert.equal(await scalar('select count(*)::integer from public.campaign_notifications'), before);
  session = await createSession(calendar.addDays(future, 2), {}, 'dm', session.id, session.version);
  assert.equal(session.rsvps.length, 0); assert.equal(session.version, 2);
  await assert.rejects(() => db.query('select public.save_campaign_rsvp($1,$2,$3,$4)', ['a', session.id, 1, 'attending']), /session changed/);
  await assert.rejects(() => createSession(future, {}, 'dm', session.id, 1), /changed in another window/);
  await assert.rejects(() => db.query('select public.save_campaign_schedule_settings($1,$2,$3::uuid[])', ['dm', 'UTC', [id(2), id(3)]]), /upcoming sessions/);
});
test('overnight sessions respect next-day blocks and interval collisions', async () => {
  const day = calendar.addDays(future, 6);
  await block(calendar.addDays(day, 1));
  await assert.rejects(() => createSession(day, { time: '23:00', duration: 180 }), /blocked/);
  await block(calendar.addDays(day, 1), false);
  const overnight = await createSession(day, { time: '23:00', duration: 180 });
  await assert.rejects(() => block(calendar.addDays(day, 1)), /Cancel or reschedule/);
  await assert.rejects(() => createSession(calendar.addDays(day, 1), { time: '01:00' }), /overlaps/);
  assert(calendar.sessionOnDate(overnight, calendar.addDays(day, 1), 'America/New_York'));
  await db.query('select public.cancel_campaign_session($1,$2,$3)', ['dm', overnight.id, overnight.version]);
});
test('best dates rank counts then earlier dates, excluding blocks/sessions without 0/0 full-party claims', async () => {
  const data = await snapshot();
  const ranked = calendar.bestDates(data, 30);
  assert(!ranked.some((entry) => entry.date === session.date));
  for (let i = 1; i < ranked.length; i++) assert(ranked[i - 1].available > ranked[i].available || ranked[i - 1].available === ranked[i].available && ranked[i - 1].date < ranked[i].date);
  assert.deepEqual(calendar.bestDates({ ...data, members: [] }), []);
});
test('cancelled sessions leave history, free the date and close RSVP changes', async () => {
  await db.query('select public.cancel_campaign_session($1,$2,$3)', ['dm', session.id, session.version]);
  const data = await snapshot();
  assert(!data.upcoming.some((entry) => entry.id === session.id)); assert(data.history.some((entry) => entry.id === session.id));
  await assert.rejects(() => db.query('select public.save_campaign_rsvp($1,$2,$3,$4)', ['a', session.id, session.version, 'attending']), /only open/);
  await block(session.date);
  await block(session.date, false);
  await createSession(session.date);
});
test('RLS and function grants deny direct access and private helpers, while authenticated RPC verifies its token', async () => {
  const tables = await query("select relname,relrowsecurity from pg_class where relname in ('campaign_schedule_settings','campaign_schedule_members','campaign_weekly_availability','campaign_availability_overrides','campaign_blocked_dates','campaign_scheduled_sessions','campaign_session_rsvps')");
  assert.equal(tables.length, 7); assert(tables.every((table) => table.relrowsecurity));
  await db.exec('set role anon');
  try {
    await assert.rejects(() => query('select * from public.campaign_scheduled_sessions'), /permission denied/);
    await assert.rejects(() => query("select public.schedule_actor('dm')"), /permission denied/);
    await assert.rejects(() => query("select public.schedule_local_instant('2026-11-01','01:30','America/New_York')"), /permission denied/);
    await assert.rejects(() => snapshot('no-session'), /Log in/);
    const data = await snapshot('a'); assert.equal(data.viewerId, id(2)); assert.deepEqual(data.eligiblePlayers, []);
    await assert.rejects(() => block(calendar.addDays(future, 28), true, 'a'), /Only the DM/);
  } finally { await db.exec('reset role'); }
});
test('calendar projection preserves newer optimistic date edits independently of server snapshots', async () => {
  const data = await snapshot();
  const updated = models.applyCalendarChanges(data, 'availability', [{ date: future, status: 'unavailable' }]);
  assert.equal(calendar.availabilityFor(updated, id(2), future).status, 'unavailable');
  assert.equal(data.overrides.find((entry) => entry.date === future && entry.userId === id(2))?.status, 'available');
  assert.equal(await scalar("select version from public.app_live_updates where scope='availability'") > 0, true);
});
test('historical calendar queries retain the effective weekly baseline and paginate sessions without duplicates', async () => {
  const past = calendar.addDays(today, -40);
  await db.query('insert into public.campaign_weekly_availability(user_id,effective_from,weekdays) values ($1,$2::date,$3)', [id(3), calendar.addDays(past, -10), [0,1,2,3,4,5,6]]);
  const oldCalendar = await snapshot('a', past, calendar.addDays(past, 6));
  assert.equal(calendar.availabilityFor(oldCalendar, id(3), past).status, 'available');
  await assert.rejects(() => snapshot('a', today, calendar.addDays(today, 63)), /no more than 63/);
  await db.query(`insert into public.campaign_scheduled_sessions(title,session_date,starts_at,time_zone,created_by)
    select 'Archived session '||n,($1::date-n),($1::date-n)::timestamp at time zone 'America/New_York','America/New_York',$2::uuid
    from generate_series(1,25) n`, [today, id(1)]);
  const first = (await snapshot()).history.slice(0,20);
  const second = await scalar('select public.get_campaign_schedule($1,$2::date,$3::date,null,$4::uuid)', ['a',today,calendar.addDays(today,41),first.at(-1).id]);
  assert.equal(first.length,20); assert(second.history.length>=5);
  assert(second.history.every((session) => !first.some((entry) => entry.id===session.id)));
});

test('Supabase authenticated role cannot bypass schedule tables or DM authorization', async () => {
  await db.exec('set role authenticated');
  try {
    await assert.rejects(() => query('delete from public.campaign_schedule_members'), /permission denied/);
    await assert.rejects(() => db.query('select public.save_campaign_schedule_settings($1,$2,$3::uuid[])', ['a','UTC',[id(2)]]), /Only the DM/);
    assert.equal((await snapshot('a')).viewerId,id(2));
  } finally { await db.exec('reset role'); }
});

test.after(async () => { await db.close(); });
