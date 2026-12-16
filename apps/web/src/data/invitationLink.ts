export const INVITE_STORAGE_KEY = 'aircnc.pendingInviteToken';
export const INVITE_CALLBACK_PARAM = 'invite_callback';
export const INVITE_TOKEN_PARAM = 'invite_token';

function tokenFromInviteHash(hash: string): string {
  if (hash.startsWith('#token=') || hash.startsWith('#invite_token=')) {
    return new URLSearchParams(hash.slice(1)).get('token')
      ?? new URLSearchParams(hash.slice(1)).get('invite_token')
      ?? '';
  }
  if (!hash.startsWith('#/invite')) return '';
  const queryIndex = hash.indexOf('?');
  if (queryIndex >= 0) {
    return new URLSearchParams(hash.slice(queryIndex + 1)).get('token')?.trim() ?? '';
  }
  const path = hash.slice(1).split('/');
  return path.length >= 3 ? decodeURIComponent(path[2]).trim() : '';
}

function tokenFromRawValue(value: string | null): string {
  const raw = value?.trim() ?? '';
  if (!raw) return '';
  if (/^(?:invite_token|token)=/.test(raw)) {
    return new URLSearchParams(raw).get(INVITE_TOKEN_PARAM)
      ?? new URLSearchParams(raw).get('token')
      ?? '';
  }
  if (!raw.includes('://') && !raw.includes('token=')) return raw;
  try {
    const url = new URL(raw, window.location.origin);
    return url.searchParams.get(INVITE_TOKEN_PARAM)
      ?? url.searchParams.get('token')
      ?? tokenFromInviteHash(url.hash);
  } catch {
    return '';
  }
}

export function rememberInvitationToken(token: string): string {
  const clean = token.trim();
  if (!clean) return '';
  sessionStorage.setItem(INVITE_STORAGE_KEY, clean);
  return clean;
}

export function storedInvitationToken(): string {
  return sessionStorage.getItem(INVITE_STORAGE_KEY)?.trim() ?? '';
}

export function clearInvitationToken(): void {
  sessionStorage.removeItem(INVITE_STORAGE_KEY);
}

/**
 * Recover the one-time invitation token before Auth handling. The token is not
 * an auth credential, but it is still kept out of logs and unrelated URLs.
 */
export function recoverInvitationToken(search = window.location.search, hash = window.location.hash): string {
  const params = new URLSearchParams(search);
  const pathToken = window.location.pathname.endsWith('/invite.html')
    ? tokenFromRawValue(params.get('token'))
    : '';
  const fromSearch = tokenFromRawValue(params.get(INVITE_TOKEN_PARAM))
    || tokenFromRawValue(params.get('token'))
    || pathToken;
  const fromHash = tokenFromInviteHash(hash);
  const recovered = fromSearch || fromHash;
  if (recovered) return rememberInvitationToken(recovered);

  // Auth redirects historically omitted invite_token. In that case the token
  // saved before leaving for the mail provider is the only recovery source.
  if (params.get(INVITE_CALLBACK_PARAM) === '1') return storedInvitationToken();
  return '';
}

export function hasInvitationRoute(hash = window.location.hash): boolean {
  return hash.startsWith('#/invite');
}

/** Strip only our invite handoff parameters; never touch auth code/token params. */
export function cleanInvitationCallbackUrl(): void {
  const url = new URL(window.location.href);
  const hadInviteParams = url.searchParams.has(INVITE_CALLBACK_PARAM) || url.searchParams.has(INVITE_TOKEN_PARAM);
  const hadToken = Boolean(url.searchParams.get('token')?.trim());
  if (!hadInviteParams && !hadToken) return;
  url.searchParams.delete(INVITE_CALLBACK_PARAM);
  url.searchParams.delete(INVITE_TOKEN_PARAM);
  url.searchParams.delete('token');
  const search = url.searchParams.toString();
  history.replaceState(null, '', `${url.pathname}${search ? `?${search}` : ''}${url.hash}`);
}

export function showInvitationRoute(token: string): void {
  if (!token) return;
  const nextHash = `#/invite?token=${encodeURIComponent(token)}`;
  if (window.location.hash !== nextHash) history.replaceState(null, '', `${window.location.pathname}${window.location.search}${nextHash}`);
}

export function invitationCallbackURL(token: string): string {
  const base = new URL('/invite', window.location.origin);
  base.searchParams.set(INVITE_CALLBACK_PARAM, '1');
  base.searchParams.set(INVITE_TOKEN_PARAM, token);
  return base.toString();
}

export function clearInvitationRoute(): void {
  clearInvitationToken();
  history.replaceState(null, '', window.location.pathname);
}

export function invitationTokenFromInput(value: string): string {
  return tokenFromRawValue(value);
}
