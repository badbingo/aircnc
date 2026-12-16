import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

describe('main Supabase client implicit invitation callback', () => {
  beforeEach(() => {
    vi.resetModules();
    localStorage.clear();
    sessionStorage.clear();
    window.history.replaceState(null, '', '/?invite_callback=1&invite_token=synthetic-invite#access_token=synthetic-access&refresh_token=synthetic-refresh&expires_in=3600&token_type=bearer&type=magiclink');
    vi.stubEnv('VITE_SUPABASE_URL', 'http://127.0.0.1:54321');
    vi.stubEnv('VITE_SUPABASE_ANON_KEY', 'public-test-key');
  });

  afterEach(() => {
    vi.unstubAllEnvs();
    vi.unstubAllGlobals();
    window.history.replaceState(null, '', '/');
  });

  it('restores the session from the implicit fragment before App calls getSession', async () => {
    const fetchMock = vi.fn(async (_input: RequestInfo | URL) => new Response(JSON.stringify({
      id: 'user-1',
      aud: 'authenticated',
      role: 'authenticated',
      email: 'tenant@example.com',
      email_confirmed_at: '2026-12-01T00:00:00Z',
      app_metadata: {},
      user_metadata: {},
    }), { status: 200, headers: { 'Content-Type': 'application/json' } }));
    vi.stubGlobal('fetch', fetchMock);

    const { getSupabase } = await import('./supabase');
    const session = await getSupabase().auth.getSession();
    expect(session.data.session?.user.email).toBe('tenant@example.com');
    expect(fetchMock).toHaveBeenCalledOnce();
    expect(String(fetchMock.mock.calls[0]?.[0])).toContain('/auth/v1/user');
    getSupabase().auth.stopAutoRefresh();
  });
});
