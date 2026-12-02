import { NextResponse, type NextRequest } from 'next/server';
import { normalizeCharacter } from '@/features/characters/data';
import { optimizeCharacterPortrait } from '@/features/characters/portraitImage';
import { PORTRAIT_INPUT_BYTES } from '@/features/characters/portraitLimits';
import { createAuthDatabaseClient } from '@/lib/auth/database';
import { readSessionToken } from '@/lib/auth/session';

type Context = { params: Promise<{ id: string }> };

export async function GET(request: NextRequest, { params }: Context) {
  const token = await readSessionToken();
  if (!token) return new NextResponse(null, { status: 401 });
  const database = createAuthDatabaseClient();
  if (!database) return new NextResponse(null, { status: 503 });
  const revision = request.nextUrl.searchParams.get('v');
  if (!revision) return new NextResponse(null, { status: 404 });
  const { data, error } = await database.rpc('get_character_portrait', {
    p_session_token: token, p_character_id: (await params).id, p_revision: revision
  });
  if (error || typeof data !== 'string') return new NextResponse(null, { status: 404 });
  return new NextResponse(new Uint8Array(Buffer.from(data, 'base64')), {
    headers: { 'Content-Type': 'image/webp', 'X-Content-Type-Options': 'nosniff', 'Cache-Control': 'private, max-age=300', Vary: 'Cookie' }
  });
}

async function writePortrait(request: NextRequest | null, { params }: Context) {
  const token = await readSessionToken();
  if (!token) return NextResponse.json({ error: 'Log in before changing a portrait.' }, { status: 401 });
  const database = createAuthDatabaseClient();
  if (!database) return NextResponse.json({ error: 'The campaign database is not connected yet.' }, { status: 503 });
  let image: string | null = null;
  if (request) {
    if (Number(request.headers.get('content-length')) > PORTRAIT_INPUT_BYTES + 8192) {
      return NextResponse.json({ error: 'Choose an image no larger than 3 MB.' }, { status: 413 });
    }
    try {
      const file = (await request.formData()).get('image');
      if (!(file instanceof File)) throw new Error('Choose a portrait first.');
      image = (await optimizeCharacterPortrait(file)).toString('base64');
    } catch (error) {
      return NextResponse.json({ error: error instanceof Error ? error.message : 'Portrait could not be read.' }, { status: 400 });
    }
  }
  const { data, error } = await database.rpc('save_character_portrait', {
    p_session_token: token, p_character_id: (await params).id, p_image: image
  });
  if (error) return NextResponse.json({ error: error.message }, { status: 400 });
  return NextResponse.json({ character: normalizeCharacter(data) });
}

export function POST(request: NextRequest, context: Context) { return writePortrait(request, context); }
export function DELETE(_request: NextRequest, context: Context) { return writePortrait(null, context); }
