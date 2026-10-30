import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import http from 'node:http';
import { spawn } from 'node:child_process';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright';
import { scheduleDatabase, id } from './test-support/schedule-database.mjs';

const require = createRequire(import.meta.url);
const { WebSocketServer } = require('next/dist/compiled/ws');
const root = fileURLToPath(new URL('..', import.meta.url));
const output = path.join(root, 'outputs', 'availability-browser'); fs.mkdirSync(output, { recursive: true });
const db = await scheduleDatabase();
const scalar = async (sql, args = []) => { const row = (await db.query(sql, args)).rows[0]; return row ? Object.values(row)[0] : null; };
const today = await scalar("select (now() at time zone 'America/New_York')::date::text");
const add = (amount) => new Date(Date.parse(`${today}T12:00:00Z`) + amount * 86_400_000).toISOString().slice(0, 10);
const day = add(1); const blockedDay = add(2); const sessionDay = add(4);
await db.query('select public.save_campaign_availability($1,$2::jsonb)', ['a', JSON.stringify([{ date: blockedDay, status: 'available' }, { date: sessionDay, status: 'available' }])]);
await db.query('select public.save_campaign_blocked_dates($1,$2::jsonb)', ['dm', JSON.stringify([{ date: blockedDay, blocked: true, reason: 'Party unavailable' }])]);
const initialSession = await scalar('select public.save_campaign_session($1,null,null,$2::jsonb)', ['dm', JSON.stringify({ date: sessionDay, time: '19:00', duration: 180, title: 'The Velmora Expedition', location: 'The Ruined City', description: 'A new chapter beyond the walls.' })]);

const calls = []; const sockets = new Set(); const versions = new Map(); let delayNextSave = false; let failNextSave = false;
async function broadcast() {
  for (const row of (await db.query('select * from public.app_live_updates')).rows) {
    if (versions.get(row.scope) === row.version) continue;
    versions.set(row.scope, row.version);
    for (const socket of sockets) for (const topic of socket.topics ?? []) {
      const message = { topic, event: 'postgres_changes', payload: { ids: [1], data: { schema: 'public', table: 'app_live_updates', commit_timestamp: new Date().toISOString(), type: 'UPDATE', columns: [{ name: 'scope', type: 'text' }, { name: 'version', type: 'int4' }], record: row, old_record: {} } }, ref: null };
      socket.send(JSON.stringify(socket.arrayWire ? [null, null, topic, message.event, message.payload] : message));
    }
  }
}
const rpcDefinitions = {
  get_campaign_schedule: [['p_session_token','p_start','p_end','p_session_id','p_history_before'], ['text','date','date','uuid','uuid']],
  save_campaign_availability: [['p_session_token','p_changes'], ['text','jsonb']],
  save_campaign_weekly_availability: [['p_session_token','p_weekdays'], ['text','integer[]']],
  save_campaign_blocked_dates: [['p_session_token','p_changes'], ['text','jsonb']],
  save_campaign_schedule_settings: [['p_session_token','p_zone','p_members'], ['text','text','uuid[]']],
  save_campaign_session: [['p_session_token','p_session_id','p_expected_version','p_details'], ['text','uuid','integer','jsonb']],
  cancel_campaign_session: [['p_session_token','p_session_id','p_expected_version'], ['text','uuid','integer']],
  save_campaign_rsvp: [['p_session_token','p_session_id','p_expected_version','p_response'], ['text','uuid','integer','text']]
};
const fixture = http.createServer(async (request, response) => {
  response.setHeader('Content-Type', 'application/json'); response.setHeader('Access-Control-Allow-Origin', '*');
  if (request.method === 'OPTIONS') { response.setHeader('Access-Control-Allow-Headers', '*'); response.end('{}'); return; }
  try {
    const chunks = []; for await (const chunk of request) chunks.push(chunk);
    const args = JSON.parse(Buffer.concat(chunks).toString() || '{}');
    const name = new URL(request.url, 'http://localhost').pathname.split('/').at(-1);
    calls.push({ name, args }); let result;
    if (name === 'get_campaign_session') {
      result = (await db.query('select p.id as user_id,p.display_name,p.role::text,p.role::text as username from public.profiles p join public.test_sessions t on t.profile_id=p.id where t.token=$1', [args.p_session_token])).rows;
    } else if (name === 'get_dashboard_state') {
      const recipient = await scalar('select profile_id from public.test_sessions where token=$1', [args.p_session_token]);
      const notices = (await db.query('select id,title,body,notice_kind as kind,source_type as "sourceType",source_id as "sourceId",created_at as "createdAt" from public.campaign_notifications where recipient_user_id=$1 and read_at is null order by created_at desc', [recipient])).rows;
      result = { activeBattle: false, activeBattleId: null, notifications: notices, dailyRewards: { available: false, today } };
    } else if (name === 'mark_notification_read') {
      await db.query('update public.campaign_notifications set read_at=now() where id=$1 and recipient_user_id=(select profile_id from public.test_sessions where token=$2)', [args.p_notification_id, args.p_session_token]); result = { ok: true };
    } else if (rpcDefinitions[name]) {
      if (name === 'save_campaign_availability' && delayNextSave) { delayNextSave = false; await new Promise((resolve) => setTimeout(resolve, 900)); }
      if (name === 'save_campaign_availability' && failNextSave) { failNextSave = false; throw Object.assign(new Error('Test save interruption. Retry your changes.'), { code: 'P0001' }); }
      const [keys, types] = rpcDefinitions[name];
      const values = keys.map((key, index) => types[index] === 'jsonb' ? JSON.stringify(args[key]) : args[key] ?? null);
      result = await scalar(`select public.${name}(${types.map((type, index) => `$${index + 1}::${type}`).join(',')})`, values);
      if (name.startsWith('save_') || name.startsWith('cancel_')) await broadcast();
    } else { response.statusCode = 404; response.end(JSON.stringify({ message: `Test fixture does not implement ${name}`, code: 'PGRST202' })); return; }
    response.end(JSON.stringify(result ?? null));
  } catch (error) { response.statusCode = 400; response.end(JSON.stringify({ message: error.message, code: error.code ?? 'P0001' })); }
});
const ws = new WebSocketServer({ server: fixture });
ws.on('connection', (socket) => {
  sockets.add(socket); socket.topics = new Set();
  socket.on('close', () => sockets.delete(socket));
  socket.on('message', (raw) => {
    const incoming = JSON.parse(String(raw)); socket.arrayWire = Array.isArray(incoming);
    const message = socket.arrayWire ? { join_ref: incoming[0], ref: incoming[1], topic: incoming[2], event: incoming[3], payload: incoming[4] } : incoming;
    if (message.event === 'phx_join') socket.topics.add(message.topic);
    if (message.event === 'phx_leave') socket.topics.delete(message.topic);
    const payload = { status: 'ok', response: message.event === 'phx_join' ? { postgres_changes: (message.payload.config?.postgres_changes ?? []).map((filter) => ({ ...filter, id: 1 })) } : {} };
    const reply = { event: 'phx_reply', topic: message.topic, ref: message.ref, payload };
    socket.send(JSON.stringify(socket.arrayWire ? [message.join_ref, message.ref, message.topic, 'phx_reply', payload] : reply));
  });
});
await new Promise((resolve) => fixture.listen(0, '127.0.0.1', resolve));
const databaseUrl = `http://127.0.0.1:${fixture.address().port}`;
const free = http.createServer(); await new Promise((resolve) => free.listen(0, '127.0.0.1', resolve)); const port = free.address().port; await new Promise((resolve) => free.close(resolve));
const baseUrl = `http://127.0.0.1:${port}`;
const child = spawn(process.execPath, [path.join(root, 'node_modules', 'next', 'dist', 'bin', 'next'), 'dev', '--webpack', '--hostname', '127.0.0.1', '--port', String(port)], {
  cwd: root, windowsHide: true, env: { ...process.env, NEXT_TELEMETRY_DISABLED: '1', NEXT_PUBLIC_SUPABASE_URL: databaseUrl, NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: 'schedule-test-publishable-key' }, stdio: ['ignore','pipe','pipe']
});
let logs = ''; child.stdout.on('data', (chunk) => { logs += chunk; }); child.stderr.on('data', (chunk) => { logs += chunk; });
const checks = []; const errors = []; const pages = []; let browser;
async function waitFor(check, label, timeout = 30_000) {
  const end = Date.now() + timeout;
  while (Date.now() < end) { if (await check()) return; await new Promise((resolve) => setTimeout(resolve, 100)); }
  throw new Error(`Timed out: ${label}`);
}
async function check(label, fn) { await fn(); checks.push(label); console.log(`PASS ${label}`); }
const cell = (page, date) => page.locator(`.availability-day[data-date="${date}"]`);
try {
  await waitFor(async () => { try { return (await fetch(`${baseUrl}/login`, { signal: AbortSignal.timeout(5000) })).ok; } catch { return false; } }, 'Next dev server readiness', 90_000);
  const edge = process.platform === 'win32' && fs.existsSync('C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe');
  browser = await chromium.launch({ headless: true, ...(process.env.ARTA_BROWSER_EXECUTABLE ? { executablePath: process.env.ARTA_BROWSER_EXECUTABLE } : edge ? { channel: 'msedge' } : {}) });
  const desktop = await browser.newContext({ viewport: { width: 1440, height: 1000 }, timezoneId: 'Pacific/Auckland' });
  const dmContext = await browser.newContext({ viewport: { width: 1440, height: 1000 } });
  await desktop.addCookies([{ name: 'arta_campaign_session', value: 'a', url: baseUrl }]);
  await dmContext.addCookies([{ name: 'arta_campaign_session', value: 'dm', url: baseUrl }]);
  const player = await desktop.newPage(); const dm = await dmContext.newPage();
  pages.push(player, dm);
  for (const page of [player, dm]) page.on('pageerror', (error) => errors.push(error.message));
  await player.goto(`${baseUrl}/dashboard?tab=availability`); await player.locator('.availability-grid').waitFor();
  await dm.goto(`${baseUrl}/dashboard?tab=availability`); await dm.locator('.availability-grid').waitFor();
  await player.bringToFront(); await player.locator('.availability-day').first().waitFor();
  await check('desktop calendar uses 42 dates, dark session priority and opaque blocks over saved availability', async () => {
    assert.equal(await player.getByRole('gridcell').count(), 42);
    assert.equal(await cell(player, blockedDay).getAttribute('data-state'), 'blocked');
    assert.equal(await cell(player, blockedDay).evaluate((node) => getComputedStyle(node).backgroundColor), 'rgb(80, 44, 51)');
    assert.equal(await cell(player, blockedDay).evaluate((node) => getComputedStyle(node).opacity), '1');
    assert.equal(await cell(player, sessionDay).getAttribute('data-state'), 'session');
    assert.equal(await cell(player, sessionDay).evaluate((node) => getComputedStyle(node).backgroundColor), 'rgb(29, 22, 11)');
    assert.equal(await cell(player, sessionDay).locator('.availability-own-dot').count(), 1);
    await player.screenshot({ path: path.join(output, 'desktop.png'), fullPage: true });
  });
  await check('click selection saves and survives a full refresh in a different browser time zone', async () => {
    await player.getByRole('button', { name: 'Choose Availability', exact: true }).click();
    await cell(player, day).click();
    await waitFor(async () => (await scalar('select status from public.campaign_availability_overrides where user_id=$1 and available_date=$2', [id(2), day])) === 'available', 'availability save');
    await player.getByRole('button', { name: 'Done', exact: true }).click();
    await player.reload(); await player.locator('.availability-grid').waitFor();
    assert.equal(await cell(player, day).getAttribute('aria-selected'), 'true');
  });
  await check('a late first save cannot overwrite a newer toggle; failed save has a working retry', async () => {
    await player.getByRole('button', { name: 'Choose Availability', exact: true }).click();
    const startCount = calls.filter((call) => call.name === 'save_campaign_availability').length;
    delayNextSave = true;
    await cell(player, day).click();
    await waitFor(() => calls.filter((call) => call.name === 'save_campaign_availability').length > startCount, 'first slow request');
    await cell(player, day).click();
    await waitFor(async () => calls.filter((call) => call.name === 'save_campaign_availability').length >= startCount + 2 && (await scalar('select status from public.campaign_availability_overrides where user_id=$1 and available_date=$2', [id(2), day])) === 'available', 'newest toggle persisted');
    assert.equal(await cell(player, day).getAttribute('aria-selected'), 'true');
    failNextSave = true; await cell(player, day).click();
    await player.getByRole('button', { name: 'Retry Save', exact: true }).waitFor(); await player.getByRole('button', { name: 'Retry Save', exact: true }).click();
    await waitFor(async () => !(await scalar('select count(*)::integer from public.campaign_availability_overrides where user_id=$1 and available_date=$2', [id(2), day])), 'retry persisted removal');
    await player.getByRole('button', { name: 'Done', exact: true }).click();
  });
  await check('keyboard selection, mouse drag batching, recurring form, and dialog focus work', async () => {
    await player.getByRole('button', { name: 'Choose Availability', exact: true }).click();
    if (!await cell(player, add(8)).count()) { await player.getByRole('button', { name: 'Next month', exact: true }).click(); await cell(player, add(8)).waitFor(); }
    await cell(player, add(7)).focus(); await player.keyboard.press('ArrowRight');
    assert.equal(await player.locator(':focus').getAttribute('data-date'), add(8)); await player.keyboard.press('Space');
    await cell(player, add(5)).evaluate((node) => node.scrollIntoView({ block: 'center' }));
    const wanted = await cell(player, add(5)).getAttribute('aria-selected') !== 'true';
    const one = await cell(player, add(5)).boundingBox(); const two = await cell(player, add(6)).boundingBox();
    const nav = await player.locator('.campaign-nav').boundingBox();
    assert(one.y + one.height / 2 < nav.y && two.y + two.height / 2 < nav.y);
    await player.mouse.move(one.x + one.width / 2, one.y + one.height / 2); await player.mouse.down(); await player.mouse.move(two.x + two.width / 2, two.y + two.height / 2, { steps: 8 }); await player.mouse.up();
    await player.getByRole('button', { name: 'Done', exact: true }).click();
    await player.getByRole('button', { name: 'Choose Availability', exact: true }).waitFor();
    assert.equal(await cell(player, add(5)).getAttribute('aria-selected'), String(wanted));
    assert.equal(await cell(player, add(6)).getAttribute('aria-selected'), String(wanted));
    assert.equal(await scalar('select status from public.campaign_availability_overrides where user_id=$1 and available_date=$2', [id(2), add(8)]), 'available');
    await player.getByRole('button', { name: 'Recurring Availability', exact: true }).click();
    const modal = player.getByRole('dialog', { name: 'Set Recurring Availability' }); await modal.waitFor();
    await modal.getByRole('checkbox', { name: 'Friday', exact: true }).click(); await modal.getByRole('checkbox', { name: 'Saturday', exact: true }).click();
    await modal.getByRole('button', { name: 'Save Weekly Availability', exact: true }).click(); await modal.waitFor({ state: 'detached' });
    assert.deepEqual(await scalar('select weekdays from public.campaign_weekly_availability where user_id=$1 order by effective_from desc limit 1', [id(2)]), [5,6]);
  });
  await check('interrupted unsaved edits recover after a full page reload', async () => {
    await player.getByRole('button', { name: 'Choose Availability', exact: true }).click();
    const target = add(3);
    failNextSave = true; await cell(player, target).click();
    await player.getByRole('button', { name: 'Retry Save', exact: true }).waitFor();
    assert(await player.evaluate((key) => Boolean(localStorage.getItem(key)), `arta:availability-edits:${id(2)}`));
    player.once('dialog', (dialog) => dialog.accept());
    await player.reload(); await player.locator('.availability-grid').waitFor();
    await waitFor(async () => (await scalar('select status from public.campaign_availability_overrides where user_id=$1 and available_date=$2', [id(2), target])) === 'available', 'restored draft saved');
    assert.equal(await cell(player, target).getAttribute('aria-selected'), 'true');
    await waitFor(async () => !(await player.evaluate((key) => localStorage.getItem(key), `arta:availability-edits:${id(2)}`)), 'durable draft cleared');
  });
  await check('DM recommendations and live events reflect player changes without a page refresh', async () => {
    await dm.getByRole('tab', { name: 'Best Dates', exact: true }).click(); await dm.locator('.schedule-best-row').first().waitFor();
    assert(await dm.locator('.schedule-best-row').count() > 0);
    await dm.getByRole('tab', { name: 'Calendar', exact: true }).click();
    const before = calls.filter((call) => call.name === 'get_campaign_schedule' && call.args.p_session_token === 'dm').length;
    await player.getByRole('button', { name: 'Choose Availability', exact: true }).click(); await cell(player, add(6)).click(); await player.getByRole('button', { name: 'Done', exact: true }).click();
    await waitFor(() => calls.filter((call) => call.name === 'get_campaign_schedule' && call.args.p_session_token === 'dm').length > before, 'DM realtime refresh', 8_000);
  });
  await check('session notifications open the correct session and RSVP updates reach the DM', async () => {
    await player.getByRole('button', { name: 'Open notifications', exact: true }).click();
    const hub = player.getByRole('dialog', { name: 'Notifications', exact: true }); await hub.getByRole('button', { name: 'View Session', exact: true }).first().click();
    const detail = player.getByRole('dialog').filter({ hasText: initialSession.title }); await detail.waitFor();
    await detail.getByRole('button', { name: 'Attending', exact: true }).click();
    await waitFor(async () => (await scalar('select response from public.campaign_session_rsvps where session_id=$1 and user_id=$2', [initialSession.id, id(2)])) === 'attending', 'RSVP persistence');
    await player.keyboard.press('Escape'); await detail.waitFor({ state: 'detached' });
    assert(!new URL(player.url()).searchParams.has('session'));
  });
  await check('DM can create, confirm a reschedule and cancel through the actual forms', async () => {
    await dm.getByRole('button', { name: 'Schedule Session', exact: true }).click();
    let form = dm.getByRole('dialog', { name: 'Schedule Session', exact: true });
    await form.getByLabel('Session title', { exact: true }).fill('Council of the Dawn'); await form.getByLabel('Date', { exact: true }).fill(add(12));
    await form.getByLabel('Start time', { exact: true }).fill('18:30'); await form.getByRole('button', { name: 'Schedule Session', exact: true }).click();
    await form.waitFor({ state: 'detached' });
    let detail = dm.getByRole('dialog').filter({ hasText: 'Council of the Dawn' }); await detail.getByRole('button', { name: 'Edit session', exact: true }).click();
    form = dm.getByRole('dialog', { name: 'Edit Session', exact: true }); await form.getByLabel('Date', { exact: true }).fill(add(13)); await form.getByRole('button', { name: 'Save Session', exact: true }).click();
    form = dm.getByRole('dialog', { name: 'Confirm Reschedule', exact: true }); await form.waitFor(); await form.getByRole('button', { name: 'Confirm Reschedule', exact: true }).click(); await form.waitFor({ state: 'detached' });
    detail = dm.getByRole('dialog').filter({ hasText: 'Council of the Dawn' }); await detail.getByRole('button', { name: 'Cancel session', exact: true }).click();
    const cancellation = dm.getByRole('dialog', { name: 'Cancel Session?', exact: true }); await cancellation.getByRole('button', { name: 'Confirm Cancellation', exact: true }).click(); await cancellation.waitFor({ state: 'detached' });
    assert.equal(await scalar("select status from public.campaign_scheduled_sessions where title='Council of the Dawn'"), 'cancelled');
    await dm.keyboard.press('Escape');
  });
  await check('a newer notification opens its own session, not the previously inspected one', async () => {
    await player.bringToFront();
    await player.getByRole('button', { name: 'Open notifications', exact: true }).click();
    const hub = player.getByRole('dialog', { name: 'Notifications', exact: true });
    const notice = hub.locator('article').filter({ hasText: 'Council of the Dawn' }).first();
    await notice.getByRole('button', { name: 'View Session', exact: true }).click();
    const detail = player.getByRole('dialog').filter({ hasText: 'Council of the Dawn' });
    await detail.waitFor(); assert.equal(await detail.locator('.schedule-section-label').textContent(), 'Cancelled session');
    assert.equal(await detail.getByRole('button', { name: 'Attending', exact: true }).count(), 0);
    await player.keyboard.press('Escape');
  });
  await check('mobile calendar, forms and navigation fit without horizontal overflow or hidden actions', async () => {
    const mobile = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true, deviceScaleFactor: 1 });
    await mobile.addCookies([{ name: 'arta_campaign_session', value: 'a', url: baseUrl }]); const page = await mobile.newPage(); page.on('pageerror', (error) => errors.push(error.message));
    await page.goto(`${baseUrl}/dashboard?tab=availability`); await page.locator('.availability-grid').waitFor();
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    await page.screenshot({ path: path.join(output, 'mobile.png'), fullPage: true });
    await page.getByRole('button', { name: 'Recurring Availability', exact: true }).click();
    const dialog = page.getByRole('dialog', { name: 'Set Recurring Availability' }); const save = dialog.getByRole('button', { name: 'Save Weekly Availability', exact: true });
    await save.scrollIntoViewIfNeeded(); const buttonBox = await save.boundingBox(); const navBox = await page.locator('.campaign-nav').boundingBox();
    assert(buttonBox.y + buttonBox.height <= navBox.y);
    await page.screenshot({ path: path.join(output, 'mobile-recurring.png'), fullPage: true });
    await page.keyboard.press('Escape');
    await page.setViewportSize({ width: 320, height: 740 });
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
    await page.screenshot({ path: path.join(output, 'mobile-320.png'), fullPage: true });
    await mobile.close();
  });
  assert.deepEqual(errors, []);
  console.log(`Browser checks passed: ${checks.length}. No production accounts or live database were used.`);
} catch (error) {
  fs.writeFileSync(path.join(output, 'failure.txt'), error.stack);
  for (const [index, page] of pages.entries()) if (!page.isClosed()) {
    await page.screenshot({ path: path.join(output, `failure-${index}.png`), fullPage: true }).catch(() => {});
    fs.writeFileSync(path.join(output, `failure-${index}.html`), await page.content());
  }
  throw error;
}
finally {
  fs.writeFileSync(path.join(output, 'next.log'), logs); fs.writeFileSync(path.join(output, 'results.json'), JSON.stringify({ checks, errors, source: 'Actual Next application with isolated PostgreSQL and simulated Supabase transport; not production Supabase replication' }, null, 2));
  if (browser) await browser.close();
  if (process.platform === 'win32' && child.pid) await new Promise((resolve) => { const stop = spawn('taskkill', ['/pid', String(child.pid), '/T', '/F'], { windowsHide: true }); stop.on('exit', resolve); stop.on('error', resolve); }); else child.kill('SIGTERM');
  for (const socket of sockets) socket.terminate(); ws.close(); fixture.closeAllConnections(); await new Promise((resolve) => fixture.close(resolve));
  await db.close();
}
