import { NextResponse, type NextRequest } from 'next/server';
import { normalizeBattleRoomPayload } from '@/features/battle/data';
import { createAuthDatabaseClient } from '@/lib/auth/database';
import { readSessionToken } from '@/lib/auth/session';

export async function POST(request: NextRequest) {
  const token = await readSessionToken();
  if (!token) return NextResponse.json({ error: 'Log in before advancing the turn.' }, { status: 401 });
  const body = await request.json().catch(() => null);
  if (typeof body?.battleId !== 'string' || typeof body?.characterId !== 'string'
    || !Number.isSafeInteger(body?.revision) || body.revision < 0) {
    return NextResponse.json({ error: 'No active turn was selected.' }, { status: 400 });
  }
  const database = createAuthDatabaseClient();
  if (!database) return NextResponse.json({ error: 'The campaign database is not connected yet.' }, { status: 503 });
  const { data, error } = await database.rpc('advance_battle_turn', {
    p_session_token: token, p_battle_id: body.battleId, p_expected_character_id: body.characterId, p_expected_revision: body.revision
  });
  if (error) return NextResponse.json({ error: error.message }, { status: error.code === '40001' ? 409 : 400 });
  return NextResponse.json(normalizeBattleRoomPayload(data));
}
