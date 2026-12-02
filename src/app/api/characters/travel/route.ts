import { NextResponse, type NextRequest } from 'next/server';
import { createAuthDatabaseClient } from '@/lib/auth/database';
import { readSessionToken } from '@/lib/auth/session';

export async function POST(request: NextRequest) {
  const token = await readSessionToken();
  if (!token) return NextResponse.json({ error: 'Log in before moving the party.' }, { status: 401 });
  const body = await request.json().catch(() => null);
  const ids: unknown = body?.characterIds;
  if (!Array.isArray(ids) || ids.length < 1 || ids.length > 100 || ids.some(id => typeof id !== 'string')
    || typeof body?.destinationKey !== 'string' || !body.destinationKey.trim()) {
    return NextResponse.json({ error: 'Choose a destination and party members.' }, { status: 400 });
  }
  const database = createAuthDatabaseClient();
  if (!database) return NextResponse.json({ error: 'The campaign database is not connected yet.' }, { status: 503 });
  const { data, error } = await database.rpc('travel_campaign_party', {
    p_session_token: token, p_character_ids: ids, p_destination_key: body.destinationKey
  });
  if (error) return NextResponse.json({ error: error.message }, { status: 400 });
  return NextResponse.json({ moved: data });
}
