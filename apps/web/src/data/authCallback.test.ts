import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import vm from 'node:vm';
import { describe, expect, it } from 'vitest';
import { shouldHandoffNativeAuthorizationCode } from './authCallbackRoute';

const context: Record<string, unknown> = { URL, URLSearchParams };
vm.createContext(context);
vm.runInContext(
  readFileSync(resolve(process.cwd(), 'public/auth/callback/callback.js'), 'utf8'),
  context,
);
const callback = context.AircncAuthCallback as {
  callbackMode: (search: string, hash: string) => string;
  nativeCallbackURL: (location: URL) => string;
  browserCallbackURL: (location: URL) => string;
};

describe('auth callback handoff', () => {
  it('distinguishes native authorization codes from web implicit sessions', () => {
    expect(callback.callbackMode('?code=one-time&state=xyz', '')).toBe('code');
    expect(callback.callbackMode('', '#access_token=access&refresh_token=refresh')).toBe('implicit');
    expect(callback.callbackMode('?error=access_denied', '')).toBe('error');
    expect(callback.callbackMode('', '')).toBe('empty');
  });

  it('preserves the complete native authorization-code callback', () => {
    const location = new URL('https://aircnc.cc/auth/callback?code=one-time&state=xyz');
    const target = new URL(callback.nativeCallbackURL(location));
    expect(target.protocol).toBe('aircnc:');
    expect(target.host).toBe('auth');
    expect(target.pathname).toBe('/callback');
    expect(target.searchParams.get('code')).toBe('one-time');
    expect(target.searchParams.get('state')).toBe('xyz');
  });

  it('preserves implicit fragments for the browser auth client', () => {
    const location = new URL('https://aircnc.cc/auth/callback#access_token=access&refresh_token=refresh&token_type=bearer');
    const target = new URL(callback.browserCallbackURL(location));
    expect(target.origin).toBe('https://aircnc.cc');
    expect(target.pathname).toBe('/');
    expect(target.hash).toBe(location.hash);
  });

  it('routes legacy Site URL authorization codes to the app handoff', () => {
    expect(shouldHandoffNativeAuthorizationCode({ pathname: '/', search: '?code=one-time' })).toBe(true);
    expect(shouldHandoffNativeAuthorizationCode({
      pathname: '/', search: '?code=web-code', hasWebPKCEVerifier: true,
    })).toBe(false);
    expect(shouldHandoffNativeAuthorizationCode({
      pathname: '/', search: '?invite_callback=1&invite_token=invite&code=one-time',
    })).toBe(false);
    expect(shouldHandoffNativeAuthorizationCode({ pathname: '/auth/callback', search: '?code=one-time' })).toBe(false);
    expect(shouldHandoffNativeAuthorizationCode({ pathname: '/', search: '?error=access_denied' })).toBe(false);
  });
});
