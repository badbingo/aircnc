import type { AuthError, Session, User } from '@supabase/supabase-js';
import { getSupabase } from './supabase';
import type { Membership, Profile } from '../domain/auth';

export type AuthErrorCode = 'invalid' | 'rateLimit' | 'network' | 'unknown';

export function classifyAuthError(error: unknown): AuthErrorCode {
  const authError = error as AuthError;
  const status = authError?.status;
  const code = authError?.code ?? '';
  const message = (authError?.message ?? '').toLowerCase();
  if (status === 429 || code.includes('rate') || message.includes('too many')) return 'rateLimit';
  if (status === 400 || status === 401 || status === 403 || code.includes('otp') || message.includes('invalid') || message.includes('expired')) return 'invalid';
  if (message.includes('fetch') || message.includes('network') || message.includes('load failed')) return 'network';
  return 'unknown';
}

export async function requestEmailCode(email: string): Promise<void> {
  const { error } = await getSupabase().auth.signInWithOtp({
    email,
    options: { shouldCreateUser: true },
  });
  if (error) throw error;
}

export async function verifyEmailCode(email: string, token: string): Promise<Session> {
  const { data, error } = await getSupabase().auth.verifyOtp({ email, token, type: 'email' });
  if (error) throw error;
  if (!data.session) throw new Error('Verification succeeded without a session.');
  return data.session;
}

export async function restoreSession(): Promise<Session | null> {
  const { data, error } = await getSupabase().auth.getSession();
  if (error) throw error;
  return data.session;
}

export function observeSession(callback: (session: Session | null) => void): () => void {
  const { data } = getSupabase().auth.onAuthStateChange((_event, session) => callback(session));
  return () => data.subscription.unsubscribe();
}

export async function signOut(): Promise<void> {
  const { error } = await getSupabase().auth.signOut();
  if (error) throw error;
}

export async function loadProfile(user: User): Promise<Profile> {
  const { data, error } = await getSupabase()
    .from('profiles')
    .select('id, display_name, preferred_language')
    .eq('id', user.id)
    .single();
  if (error) throw error;
  return data as Profile;
}

export async function updateProfile(userId: string, profile: Pick<Profile, 'display_name' | 'preferred_language'>): Promise<void> {
  const { error } = await getSupabase().from('profiles').update({
    display_name: profile.display_name,
    preferred_language: profile.preferred_language,
  }).eq('id', userId);
  if (error) throw error;
}

export async function loadMemberships(): Promise<Membership[]> {
  const { data, error } = await getSupabase()
    .from('memberships')
    .select('membership_id, property_id, property_name, unit_id, unit_name, tenancy_id, role, status, joined_at')
    .order('property_name', { ascending: true })
    .order('unit_name', { ascending: true });
  if (error) throw error;
  return (data ?? []) as Membership[];
}
