import { getSupabase, readPublicSupabaseConfig } from '../../data/supabase';

/**
 * Home photos are private. The path comes from the authorized rental RPC but
 * is deliberately never placed in an <img src>; only a short-lived object URL
 * reaches the DOM.
 */
export async function downloadRentalPhoto(storagePath: string, signal?: AbortSignal): Promise<Blob> {
  const supabase = getSupabase();
  const { data: sessionData } = await supabase.auth.getSession();
  const token = sessionData.session?.access_token;
  if (!token) throw new Error('authentication_required');

  const config = readPublicSupabaseConfig();
  const encodedPath = storagePath.split('/').map(encodeURIComponent).join('/');
  const url = `${config.url}/storage/v1/object/authenticated/home-photos/${encodedPath}`;
  const response = await fetch(url, {
    headers: { apikey: config.anonKey, Authorization: `Bearer ${token}` },
    cache: 'no-store',
    signal,
  });
  if (!response.ok) throw new Error('photo_download_failed');
  return response.blob();
}
