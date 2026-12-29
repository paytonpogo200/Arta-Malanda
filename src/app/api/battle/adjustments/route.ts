import { NextResponse, type NextRequest } from 'next/server';
import { normalizeBattleRoomPayload } from '@/features/battle/data';
import { createAuthDatabaseClient } from '@/lib/auth/database';
import { readSessionToken } from '@/lib/auth/session';

export async function POST(request: NextRequest) {
  const token = await readSessionToken();
  if (!token) return NextResponse.json({ error: 'Log in to manage the encounter.' }, { status: 401 });
  const body = await request.json().catch(() => null);
  if (typeof body?.battleId !== 'string' || !['adjust', 'set', 'reset', 'undo'].includes(body.mode)) {
    return NextResponse.json({ error: 'Choose a valid encounter action.' }, { status: 400 });
  }
  const database = createAuthDatabaseClient();
  if (!database) return NextResponse.json({ error: 'The campaign database is not connected yet.' }, { status: 503 });
  const validNumber = (value: unknown) => value == null || (typeof value === 'number' && Number.isSafeInteger(value) && Math.abs(value) <= 1_000_000);
  if (body.mode === 'undo' ? typeof body.undoId !== 'string' : body.mode !== 'reset' &&
    (!Array.isArray(body.characterIds) || body.characterIds.length < 1 || body.characterIds.length > 100
      || body.characterIds.some((id: unknown) => typeof id !== 'string') || !validNumber(body.health) || !validNumber(body.mana))) {
    return NextResponse.json({ error: 'This encounter action is incomplete.' }, { status: 400 });
  }
  const { data, error } = body.mode === 'undo'
    ? await database.rpc('undo_battle_action', { p_session_token: token, p_battle_id: body.battleId, p_action_id: body.undoId })
    : await database.rpc('adjust_battle_resources', {
      p_session_token: token, p_battle_id: body.battleId, p_character_ids: body.mode === 'reset' ? null : body.characterIds,
      p_mode: body.mode, p_health: body.health ?? null, p_mana: body.mana ?? null,
      p_effects: body.mode === 'reset' ? [] : body.effects ?? []
    });
  if (error) return NextResponse.json({ error: error.message }, { status: 400 });
  return NextResponse.json(normalizeBattleRoomPayload(data));
}
