import { getSupabase, readPublicSupabaseConfig } from './supabase';

export type TranslationKind = 'message' | 'maintenance_event' | 'maintenance_request';
export type TargetLanguage = 'en' | 'zh-Hans';

type TranslationResponse = {
  translated_text?: unknown;
  target_language?: unknown;
  cached?: unknown;
};

export async function translateResource(
  kind: TranslationKind,
  resourceId: string,
  targetLanguage: TargetLanguage,
): Promise<string> {
  const supabase = getSupabase();
  const { data: { session } } = await supabase.auth.getSession();
  if (!session) throw new Error('unauthorized');
  const { url, anonKey } = readPublicSupabaseConfig();
  const response = await fetch(`${url}/functions/v1/translate-text`, {
    method: 'POST',
    headers: {
      apikey: anonKey,
      Authorization: `Bearer ${session.access_token}`,
      'Content-Type': 'application/json',
      'x-request-id': crypto.randomUUID(),
    },
    signal: AbortSignal.timeout(15_000),
    body: JSON.stringify({
      kind,
      resource_id: resourceId,
      target_language: targetLanguage,
      field: kind === 'maintenance_request' ? 'description' : 'body',
    }),
  });
  if (response.status === 429) throw new Error('rate-limited');
  if (!response.ok) throw new Error('unavailable');
  const data = await response.json() as TranslationResponse;
  if (typeof data.translated_text !== 'string' || !data.translated_text.trim()
    || data.target_language !== targetLanguage) throw new Error('invalid-response');
  return data.translated_text;
}
