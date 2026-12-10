import { NextResponse, type NextRequest } from 'next/server';
import { UUID, campaignToolResult, campaignToolSession } from '@/lib/api/campaignTool';

export async function GET(request: NextRequest) {
  const session = await campaignToolSession();
  if (session instanceof NextResponse) return session;
  const id = request.nextUrl.searchParams.get('id');
  if (id && !UUID.test(id)) return NextResponse.json({ error: 'Choose a DM inventory.' }, { status: 400 });
  const { data, error } = await session.db.rpc('get_dm_inventories', { p_session_token: session.token, p_inventory: id });
  return campaignToolResult(data, error);
}

export async function POST(request: NextRequest) {
  const session = await campaignToolSession();
  if (session instanceof NextResponse) return session;
  const body = await request.json().catch(() => null);
  if (!body || !['save', 'catalog', 'move', 'remove', 'gift'].includes(body.action)
      || (body.id != null && (typeof body.id !== 'string' || !UUID.test(body.id)))
      || !body.details || typeof body.details !== 'object' || Array.isArray(body.details)) {
    return NextResponse.json({ error: 'Choose a valid inventory action.' }, { status: 400 });
  }
  const { data, error } = await session.db.rpc('manage_dm_inventory', {
    p_session_token: session.token, p_inventory: body.id ?? null, p_action: body.action, p_details: body.details
  });
  return campaignToolResult(data, error);
}
