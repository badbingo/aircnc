import { beforeEach, describe, expect, it, vi } from 'vitest';

const { createClientMock } = vi.hoisted(() => ({ createClientMock: vi.fn() }));

vi.mock('@supabase/supabase-js', () => ({ createClient: createClientMock }));

describe('invitation email Supabase client', () => {
  beforeEach(() => {
    vi.resetModules();
    vi.clearAllMocks();
    vi.stubEnv('VITE_SUPABASE_URL', 'http://127.0.0.1:54321');
    vi.stubEnv('VITE_SUPABASE_ANON_KEY', 'public-test-key');
    createClientMock.mockImplementation(() => ({}));
  });

  it('uses an isolated implicit client and keeps URL session detection on the main client', async () => {
    const { getInvitationEmailSupabase, getSupabase } = await import('./supabase');
    const invitationClient = getInvitationEmailSupabase();
    const mainClient = getSupabase();

    expect(invitationClient).not.toBe(mainClient);
    expect(createClientMock).toHaveBeenNthCalledWith(1, 'http://127.0.0.1:54321', 'public-test-key', {
      auth: {
        flowType: 'implicit',
        persistSession: false,
        autoRefreshToken: false,
        detectSessionInUrl: false,
        storageKey: 'aircnc.invitation-email',
      },
    });
    expect(createClientMock).toHaveBeenNthCalledWith(2, 'http://127.0.0.1:54321', 'public-test-key', {
      auth: {
        flowType: 'implicit',
        persistSession: true,
        autoRefreshToken: true,
        detectSessionInUrl: true,
      },
    });
    expect(getInvitationEmailSupabase()).toBe(invitationClient);
  });
});
