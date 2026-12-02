import { NextResponse } from 'next/server';
import { createAuthDatabaseClient } from '@/lib/auth/database';
import { readSessionToken } from '@/lib/auth/session';
import { normalizeItemCatalogEntry } from '@/features/assets/data';
import { exaltedWeaponText } from '@/features/catalog/exaltedWeapon';

export async function saveCatalogDefinition(itemId: string | null, sourceId: string | null, patch: unknown) {
  const token = await readSessionToken();
  if (!token) return NextResponse.json({ error: 'Log in to manage the Item Catalog.' }, { status: 401 });
  const database = createAuthDatabaseClient();
  if (!database) return NextResponse.json({ error: 'The campaign database is not connected.' }, { status: 503 });
  const { data, error } = await database.rpc('save_item_catalog_definition', {
    p_session_token: token, p_item_id: itemId, p_source_id: sourceId, p_patch: patch
  });
  if (error) return NextResponse.json({
    error: error.code === 'PGRST202' ? 'Apply the Phase 2 database update before saving catalog items.' : exaltedWeaponText(error.message)
  }, { status: error.code === '40001' ? 409 : error.code === 'PGRST202' ? 503
    : error.code === '42501' ? 403 : error.code === '28000' ? 401 : 400 });
  return NextResponse.json({ item: normalizeItemCatalogEntry(data) });
}
