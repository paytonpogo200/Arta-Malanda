import { exaltedWeaponText } from '@/features/catalog/exaltedWeapon';
import { NextResponse, type NextRequest } from 'next/server';
import { normalizeItemCatalogEntry } from '@/features/assets/data';
import { normalizeInventoryItem } from '@/features/inventory/data';
import { createAuthDatabaseClient } from '@/lib/auth/database';
import { readSessionToken } from '@/lib/auth/session';

export async function POST(request: NextRequest) {
  const token = await readSessionToken();
  if (!token) return NextResponse.json({ error:'Log in to manage items.' }, { status:401 });
  const body = await request.json().catch(() => null);
  if (!body?.draft || typeof body.draft !== 'object') return NextResponse.json({ error:'Enter an item design.' }, { status:400 });
  const db = createAuthDatabaseClient();
  if (!db) return NextResponse.json({ error:'The campaign database is not connected.' }, { status:503 });
  const { data,error } = await db.rpc('save_guided_item', {
    p_session_token:token,p_draft:body.draft,p_destination:body.destination ?? null,
    p_catalog_id:body.catalogId ?? null,p_source_id:body.sourceId ?? null,p_instance_id:body.instanceId ?? null
  });
  if (error) return NextResponse.json({ error:error.code==='PGRST202' ? 'Install the item creator database update first.' : exaltedWeaponText(error.message) }, {
    status:error.code==='42501' ? 403 : error.code==='28000' ? 401 : error.code==='40001' ? 409 : error.code==='PGRST202' ? 503 : 400
  });
  return NextResponse.json({
    definition:data?.definition ? normalizeItemCatalogEntry(data.definition) : undefined,
    item:data?.item ? normalizeInventoryItem(data.item) : undefined
  });
}
