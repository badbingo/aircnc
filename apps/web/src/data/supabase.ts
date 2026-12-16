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
let invitationEmailClient: SupabaseClient | null = null;

export function getSupabase(): SupabaseClient {
  if (!client) {
    const { url, anonKey } = readPublicSupabaseConfig();
    client = createClient(url, anonKey, {
      auth: {
        // Invitation mail uses implicit links so another device needs no PKCE
        // verifier. Keep the main client able to consume that same fragment.
        flowType: 'implicit',
        persistSession: true,
        autoRefreshToken: true,
        detectSessionInUrl: true,
      },
    });
  }
  return client;
}

/**
 * Invitation emails are often opened on another device. Implicit redirects do
 * not depend on a PKCE verifier left in the sender's browser, and this client
 * must never read or persist the landlord's existing session.
 */
export function getInvitationEmailSupabase(): SupabaseClient {
  if (!invitationEmailClient) {
    const { url, anonKey } = readPublicSupabaseConfig();
    invitationEmailClient = createClient(url, anonKey, {
      auth: {
        flowType: 'implicit',
        persistSession: false,
        autoRefreshToken: false,
        detectSessionInUrl: false,
        storageKey: 'aircnc.invitation-email',
      },
    });
  }
  return invitationEmailClient;
}
