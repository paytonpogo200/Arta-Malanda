import { NextResponse } from 'next/server';
import { createAuthDatabaseClient } from '@/lib/auth/database';
import { readSessionToken } from '@/lib/auth/session';

export const UUID = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;

export async function campaignToolSession() {
  const token = await readSessionToken();
  if (!token) return NextResponse.json({ error: 'Log in to continue.' }, { status: 401 });
  const db = createAuthDatabaseClient();
  if (!db) return NextResponse.json({ error: 'The campaign database is not connected.' }, { status: 503 });
  return { token, db };
}

export function campaignToolResult(data: unknown, error: { code: string; message: string } | null) {
  if (!error) return NextResponse.json(data, { headers: { 'Cache-Control': 'private, no-store' } });
  const status = error.code === '28000' ? 401 : error.code === '42501' ? 403
    : error.code === '40001' || error.code === '23505' ? 409 : error.code === 'PGRST202' ? 503 : 400;
  const message = error.code === 'PGRST202' ? 'Install the latest campaign SQL to use this feature.'
    : error.code === '23505' ? 'The selected slot just changed. Refresh and try again.' : error.message;
  return NextResponse.json({ error: message }, { status });
}
