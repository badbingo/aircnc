/**
 * A native email link can fall back to the Site URL when a custom-scheme
 * redirect is blocked. The browser's implicit auth client cannot consume that
 * authorization code, so preserve it for the app handoff page instead.
 *
 * Invitation links have their own token handoff and must keep their existing
 * route. A browser PKCE verifier means this code belongs to the web client.
 */
export function shouldHandoffNativeAuthorizationCode(options: {
  pathname: string;
  search: string;
  hasWebPKCEVerifier?: boolean;
}): boolean {
  const { pathname, search, hasWebPKCEVerifier = false } = options;
  const normalizedPath = pathname.replace(/\/+$/, '');
  if (normalizedPath === '/auth/callback') return false;
  if (normalizedPath !== '') return false;
  if (hasWebPKCEVerifier) return false;
  const params = new URLSearchParams(search);
  if (!params.has('code')) return false;
  return !params.has('invite_token')
    && !params.has('token')
    && params.get('invite_callback') !== '1';
}
