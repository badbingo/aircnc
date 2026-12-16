import { beforeEach, describe, expect, it, vi } from 'vitest';
import { downloadRentalPhoto } from './rentalPhotos';

const { getSession } = vi.hoisted(() => ({ getSession: vi.fn() }));

vi.mock('../../data/supabase', () => ({
  getSupabase: () => ({ auth: { getSession } }),
  readPublicSupabaseConfig: () => ({ url: 'https://supabase.test', anonKey: 'anon-test-key' }),
}));

describe('downloadRentalPhoto', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    getSession.mockResolvedValue({ data: { session: { access_token: 'fake-session-token' } } });
  });

  it('uses the current session and authenticated private home-photos endpoint', async () => {
    const blob = new Blob(['image'], { type: 'image/jpeg' });
    const fetchMock = vi.fn().mockResolvedValue({ ok: true, blob: vi.fn().mockResolvedValue(blob) });
    vi.stubGlobal('fetch', fetchMock);
    const controller = new AbortController();

    await expect(downloadRentalPhoto('unit-a/photo one.jpg', controller.signal)).resolves.toBe(blob);
    expect(getSession).toHaveBeenCalledOnce();
    expect(fetchMock).toHaveBeenCalledWith(
      'https://supabase.test/storage/v1/object/authenticated/home-photos/unit-a/photo%20one.jpg',
      expect.objectContaining({
        headers: { apikey: 'anon-test-key', Authorization: 'Bearer fake-session-token' },
        cache: 'no-store',
        signal: controller.signal,
      }),
    );
    vi.unstubAllGlobals();
  });

  it('rejects a non-success private storage response', async () => {
    vi.stubGlobal('fetch', vi.fn().mockResolvedValue({ ok: false, status: 403 }));
    await expect(downloadRentalPhoto('unit-a/revoked.jpg')).rejects.toThrow('photo_download_failed');
    vi.unstubAllGlobals();
  });

  it('does not fetch without a current session token', async () => {
    getSession.mockResolvedValue({ data: { session: null } });
    const fetchMock = vi.fn();
    vi.stubGlobal('fetch', fetchMock);
    await expect(downloadRentalPhoto('unit-a/private.jpg')).rejects.toThrow('authentication_required');
    expect(fetchMock).not.toHaveBeenCalled();
    vi.unstubAllGlobals();
  });
});
