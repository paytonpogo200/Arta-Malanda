import { NextResponse, type NextRequest } from 'next/server';
import { UUID, campaignToolResult, campaignToolSession } from '@/lib/api/campaignTool';

export async function GET() {
  const session = await campaignToolSession();
  if (session instanceof NextResponse) return session;
  const { data, error } = await session.db.rpc('get_the_plot', { p_session_token: session.token });
  return campaignToolResult(data, error);
}

export async function POST(request: NextRequest) {
  const session = await campaignToolSession();
  if (session instanceof NextResponse) return session;
  const body = await request.json().catch(() => null);
  const details = body?.details;
  if (!body || (body.id != null && (typeof body.id !== 'string' || !UUID.test(body.id)))
      || (details === null ? !body.id : !details || typeof details.title !== 'string'
        || !details.title.trim() || details.title.length > 120 || typeof details.description !== 'string'
        || details.description.length > 2500 || !['main', 'side'].includes(details.classification)
        || !Number.isInteger(details.order) || details.order < 0 || details.order > 10000)) {
    return NextResponse.json({ error: 'Enter a title, classification, and valid display order.' }, { status: 400 });
  }
  const { data, error } = await session.db.rpc('save_plot_objective', {
    p_session_token: session.token, p_id: body.id ?? null, p_details: details
  });
  return campaignToolResult(data, error);
}
