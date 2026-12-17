import { describe, expect, it } from 'vitest';
import { readPublicSupabaseConfig } from './supabase';

describe('public Supabase configuration', () => {
  it('reads only public URL and anon/publishable key', () => {
    expect(readPublicSupabaseConfig({
      VITE_SUPABASE_URL: 'http://127.0.0.1:54321',
      VITE_SUPABASE_ANON_KEY: 'public-test-key',
    })).toEqual({ url: 'http://127.0.0.1:54321', anonKey: 'public-test-key' });
  });

  it('uses the hermetic test configuration instead of local developer settings', () => {
    expect(readPublicSupabaseConfig(import.meta.env)).toEqual({
      url: 'http://127.0.0.1:54321',
      anonKey: 'public-test-anon-key',
    });
  });

  it('rejects missing and placeholder configuration', () => {
    expect(() => readPublicSupabaseConfig({})).toThrow(/missing/i);
    expect(() => readPublicSupabaseConfig({
      VITE_SUPABASE_URL: 'http://127.0.0.1:54321',
      VITE_SUPABASE_ANON_KEY: 'replace-with-local-anon-key',
    })).toThrow(/missing/i);
  });
});
