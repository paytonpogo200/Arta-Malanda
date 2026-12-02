import { exaltedWeaponText } from '@/features/catalog/exaltedWeapon';
import { NextResponse, type NextRequest } from 'next/server';
import { createAuthDatabaseClient } from '@/lib/auth/database';
import { readSessionToken } from '@/lib/auth/session';

export async function POST(request: NextRequest) {
  const token = await readSessionToken();
  if (!token) return NextResponse.json({ error:'Log in to test equipment.' }, { status:401 });
  const body = await request.json().catch(() => null);
  if (!body?.characterId || !body?.slot || !body?.draft) return NextResponse.json({ error:'Choose a character and equipment slot.' }, { status:400 });
  const db = createAuthDatabaseClient();
  if (!db) return NextResponse.json({ error:'The campaign database is not connected.' }, { status:503 });
  const { data,error } = await db.rpc('preview_item_equipment', {
    p_session_token:token,p_character_id:body.characterId,p_slot:body.slot,p_draft:body.draft,p_instance_id:body.instanceId ?? null
  });
  if (error) return NextResponse.json({ error:exaltedWeaponText(error.message) }, { status:error.code==='42501' ? 403 : error.code==='28000' ? 401 : 400 });
  return NextResponse.json(data);
}
