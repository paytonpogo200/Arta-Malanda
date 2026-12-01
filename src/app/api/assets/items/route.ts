import { NextResponse, type NextRequest } from 'next/server';
import { saveCatalogDefinition } from '@/lib/catalog/database';

export async function POST(request: NextRequest) {
  const body = await request.json().catch(() => null);
  if (!body || typeof body !== 'object' || Array.isArray(body)) {
    return NextResponse.json({ error: 'Enter item details before saving.' }, { status: 400 });
  }
  const { sourceId, ...patch } = body;
  return saveCatalogDefinition(null, typeof sourceId === 'string' ? sourceId : null, patch);
}
