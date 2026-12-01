import type { NextRequest } from 'next/server';
import { saveCatalogDefinition } from '@/lib/catalog/database';

export async function PATCH(request: NextRequest, context: { params: Promise<{ id: string }> }) {
  const { id } = await context.params;
  return saveCatalogDefinition(id, null, await request.json().catch(() => null));
}
