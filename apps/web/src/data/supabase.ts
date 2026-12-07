import { createClient, type SupabaseClient } from '@supabase/supabase-js';

export type PublicSupabaseConfig = {
  url: string;
  anonKey: string;
};

export function readPublicSupabaseConfig(
  env: Record<string, string | undefined> = import.meta.env,
): PublicSupabaseConfig {
  const url = env.VITE_SUPABASE_URL?.trim();
  const anonKey = env.VITE_SUPABASE_ANON_KEY?.trim();
  if (!url || !anonKey || anonKey === 'replace-with-local-anon-key') {
    throw new Error('Supabase public configuration is missing. Copy .env.example to .env.local.');
  }
  return { url, anonKey };
}

let client: SupabaseClient | null = null;

export function getSupabase(): SupabaseClient {
  if (!client) {
    const { url, anonKey } = readPublicSupabaseConfig();
    client = createClient(url, anonKey, {
      auth: {
        persistSession: true,
        autoRefreshToken: true,
        detectSessionInUrl: true,
      },
    });
  }
  return client;
}
