import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { translateResource } from './translation';

const getSession = vi.fn();
vi.mock('./supabase', () => ({
  getSupabase: () => ({ auth: { getSession } }),
  readPublicSupabaseConfig: () => ({ url: 'http://local.supabase', anonKey: 'local-anon' }),
}));

describe('translateResource', () => {
  beforeEach(() => {
    getSession.mockResolvedValue({ data: { session: { access_token: 'test-user-jwt' } } });
  });
  afterEach(() => vi.unstubAllGlobals());

  it('sends a resource reference and never sends source text', async () => {
    const fetchMock = vi.fn().mockImplementation(async (_url, init) => {
      const targetLanguage = JSON.parse(init.body).target_language;
      return new Response(JSON.stringify({
        translated_text: 'Repair scheduled', target_language: targetLanguage, cached: false,
      }), { status: 200, headers: { 'content-type': 'application/json' } });
    });
    vi.stubGlobal('fetch', fetchMock);
    await expect(translateResource('maintenance_request', 'request-1', 'en')).resolves.toBe('Repair scheduled');
    const [url, init] = fetchMock.mock.calls[0];
    expect(url).toBe('http://local.supabase/functions/v1/translate-text');
    expect(init.headers.Authorization).toBe('Bearer test-user-jwt');
    expect(init.headers.apikey).toBe('local-anon');
    expect(JSON.parse(init.body)).toEqual({
      kind: 'maintenance_request', resource_id: 'request-1', target_language: 'en', field: 'description',
    });
    expect(Object.keys(JSON.parse(init.body)).sort()).toEqual(['field', 'kind', 'resource_id', 'target_language']);

    await translateResource('message', 'message-1', 'zh-Hans');
    const messageBody = JSON.parse(fetchMock.mock.calls[1][1].body);
    expect(messageBody).toEqual({
      kind: 'message', resource_id: 'message-1', target_language: 'zh-Hans', field: 'body',
    });
  });

  it('maps rate limiting and invalid provider payloads to recoverable errors', async () => {
    vi.stubGlobal('fetch', vi.fn().mockResolvedValue(new Response('{}', { status: 429 })));
    await expect(translateResource('message', 'm1', 'en')).rejects.toThrow('rate-limited');
    vi.stubGlobal('fetch', vi.fn().mockResolvedValue(new Response(JSON.stringify({
      translated_text: '', target_language: 'en',
    }), { status: 200 })));
    await expect(translateResource('message', 'm1', 'en')).rejects.toThrow('invalid-response');
  });
});
