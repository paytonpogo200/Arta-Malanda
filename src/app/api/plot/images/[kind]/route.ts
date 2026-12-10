import { NextResponse, type NextRequest } from 'next/server';
import { PORTRAIT_INPUT_BYTES } from '@/features/characters/portraitLimits';
import { optimizePlotImage } from '@/features/plot/image';
import { UUID, campaignToolResult, campaignToolSession } from '@/lib/api/campaignTool';

type Context = { params: Promise<{ kind: string }> };

export async function GET(request: NextRequest, { params }: Context) {
  const { kind } = await params;
  const revision = request.nextUrl.searchParams.get('v');
  if ((kind !== 'icon' && kind !== 'portrait') || !revision || !UUID.test(revision)) return new NextResponse(null, { status: 404 });
  const session = await campaignToolSession();
  if (session instanceof NextResponse) return session;
  const { data, error } = await session.db.rpc('get_plot_image', {
    p_session_token: session.token, p_kind: kind, p_revision: revision
  });
  if (error || typeof data !== 'string') return new NextResponse(null, { status: error?.code === '28000' ? 401 : 404 });
  return new NextResponse(new Uint8Array(Buffer.from(data, 'base64')), {
    headers: { 'Content-Type': 'image/webp', 'X-Content-Type-Options': 'nosniff', 'Cache-Control': 'private, max-age=300', Vary: 'Cookie' }
  });
}

async function saveImage(request: NextRequest | null, { params }: Context) {
  const { kind } = await params;
  if (kind !== 'icon' && kind !== 'portrait') return new NextResponse(null, { status: 404 });
  const session = await campaignToolSession();
  if (session instanceof NextResponse) return session;
  const auth = await session.db.rpc('get_campaign_session', { p_session_token: session.token });
  const profile = Array.isArray(auth.data) ? auth.data[0] : auth.data;
  if (profile?.role !== 'dm') return NextResponse.json({ error: 'Only the Dungeon Master can change these images.' }, { status: 403 });
  let image: string | null = null;
  if (request) {
    if (Number(request.headers.get('content-length')) > PORTRAIT_INPUT_BYTES + 8192) {
      return NextResponse.json({ error: 'Choose an image no larger than 3 MB.' }, { status: 413 });
    }
    try {
      const file = (await request.formData()).get('image');
      if (!(file instanceof File)) throw new Error('Choose an image first.');
      image = (await optimizePlotImage(file, kind)).toString('base64');
    } catch (cause) {
      return NextResponse.json({ error: cause instanceof Error ? cause.message : 'This image could not be opened.' }, { status: 400 });
    }
  }
  const { data, error } = await session.db.rpc('save_plot_image', { p_session_token: session.token, p_kind: kind, p_image: image });
  return campaignToolResult(data, error);
}

export const POST = (request: NextRequest, context: Context) => saveImage(request, context);
export const DELETE = (_request: NextRequest, context: Context) => saveImage(null, context);
