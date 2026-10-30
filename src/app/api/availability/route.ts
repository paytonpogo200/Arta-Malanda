import { NextResponse, type NextRequest } from 'next/server';
import { createAuthDatabaseClient } from '@/lib/auth/database';
import { readSessionToken } from '@/lib/auth/session';
import { isCalendarDate } from '@/features/availability/calendar';

function failure(error: { message: string; code?: string }) {
  const status = error.code === '28000' ? 401 : error.code === '42501' ? 403 : error.code === '40001' || error.code === '23505' ? 409 : 400;
  return NextResponse.json({ error: error.message, code: error.code }, { status });
}
export async function GET(request: NextRequest) {
  const token = await readSessionToken();
  if (!token) return NextResponse.json({ error: 'Log in to view availability.' }, { status: 401 });
  const database = createAuthDatabaseClient();
  if (!database) return NextResponse.json({ error: 'The campaign database is not connected.' }, { status: 503 });
  const query = request.nextUrl.searchParams;
  const start = query.get('start') ?? ''; const end = query.get('end') ?? '';
  if (!isCalendarDate(start) || !isCalendarDate(end)) return NextResponse.json({ error: 'Choose a valid calendar range.' }, { status: 400 });
  try {
    const { data, error } = await database.rpc('get_campaign_schedule', { p_session_token: token, p_start: start, p_end: end, p_session_id: query.get('session'), p_history_before: query.get('before') });
    if (error) return failure(error);
    return NextResponse.json(data, { headers: { 'Cache-Control': 'private, no-store' } });
  } catch {
    return NextResponse.json({ error: 'The schedule could not be loaded. Please retry.' }, { status: 500 });
  }
}
export async function POST(request: NextRequest) {
  const token = await readSessionToken();
  if (!token) return NextResponse.json({ error: 'Log in before changing the schedule.' }, { status: 401 });
  const database = createAuthDatabaseClient();
  if (!database) return NextResponse.json({ error: 'The campaign database is not connected.' }, { status: 503 });
  try {
    const raw = await request.text();
    if (raw.length > 64_000) return NextResponse.json({ error: 'This update is too large.' }, { status: 413 });
    const body = JSON.parse(raw) as Record<string, unknown>;
    const argumentsFor = { p_session_token: token };
    let rpc: string; let args: Record<string, unknown>;
    switch (body.action) {
      case 'availability': rpc = 'save_campaign_availability'; args = { p_changes: body.changes }; break;
      case 'weekly': rpc = 'save_campaign_weekly_availability'; args = { p_weekdays: body.weekdays }; break;
      case 'blocks': rpc = 'save_campaign_blocked_dates'; args = { p_changes: body.changes }; break;
      case 'settings':
        if (typeof body.timeZone !== 'string') return NextResponse.json({ error: 'Choose a valid campaign time zone.' }, { status: 400 });
        try { new Intl.DateTimeFormat('en-US', { timeZone: body.timeZone }); } catch { return NextResponse.json({ error: 'Choose a supported IANA time zone.' }, { status: 400 }); }
        rpc = 'save_campaign_schedule_settings'; args = { p_zone: body.timeZone, p_members: body.members }; break;
      case 'session': rpc = 'save_campaign_session'; args = { p_session_id: body.id ?? null, p_expected_version: body.version ?? null, p_details: body.details }; break;
      case 'cancel': rpc = 'cancel_campaign_session'; args = { p_session_id: body.id, p_expected_version: body.version }; break;
      case 'rsvp': rpc = 'save_campaign_rsvp'; args = { p_session_id: body.id, p_expected_version: body.version, p_response: body.response }; break;
      default: return NextResponse.json({ error: 'Unknown schedule action.' }, { status: 400 });
    }
    const { data, error } = await database.rpc(rpc, { ...argumentsFor, ...args });
    if (error) return failure(error);
    return NextResponse.json({ ok: true, session: data }, { headers: { 'Cache-Control': 'private, no-store' } });
  } catch (error) {
    return NextResponse.json({ error: error instanceof SyntaxError ? 'Send a valid schedule update.' : 'The schedule could not be saved. Please retry.' }, { status: 400 });
  }
}
