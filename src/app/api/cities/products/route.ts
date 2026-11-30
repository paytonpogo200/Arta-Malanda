import { NextResponse, type NextRequest } from 'next/server';
import { normalizeCitiesPayload } from '@/features/cities/data';
import { createAuthDatabaseClient } from '@/lib/auth/database';
import { readSessionToken } from '@/lib/auth/session';
import { bookWriteError } from '@/lib/books/database';

export async function POST(request: NextRequest) {
  try {
    const token = await readSessionToken();
    if (!token) return NextResponse.json({ error: 'Log in as the Dungeon Master before adding shop items.' }, { status: 401 });

    const body = await request.json().catch(() => ({}));
    const supabase = createAuthDatabaseClient();
    if (!supabase) return NextResponse.json({ error: 'The campaign database is not connected yet.' }, { status: 503 });

    const { data, error } = body.bookData ? await supabase.rpc('save_library_book', {
      p_session_token: token,p_product_id: null,p_vendor_id: body.vendorId,p_patch: body
    }) : await supabase.rpc('create_market_product', {
      p_session_token: token,
      p_vendor_id: body.vendorId,
      p_patch: body
    });

    if (error) return NextResponse.json({ error: bookWriteError(error,body.bookData), code: error.code, details: error.details, hint: error.hint }, { status: 400 });
    return NextResponse.json(normalizeCitiesPayload(data));
  } catch (error) {
    return NextResponse.json({ error: error instanceof Error ? error.message : 'Shop item could not be added.' }, { status: 500 });
  }
}
