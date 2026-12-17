import { useEffect, useRef, useState } from 'react';
import type { Session } from '@supabase/supabase-js';
import type { PreviewScreen, Role } from './domain/types';
import { WelcomeView } from './features/welcome/WelcomeView';
import { GalleryView } from './features/gallery/GalleryView';
import { RolePreview } from './features/preview/RolePreview';
import { AuthView } from './features/auth/AuthView';
import { HomeView, parseHomeHash, type HomeNavigationGuard } from './features/home/HomeView';
import { InvitationLandingView } from './features/invitations/InvitationLandingView';
import { MarketPage } from './features/marketplace/MarketPage';
import { LandlordWorkspace } from './features/marketplace/LandlordWorkspace';
import { ListingManager } from './features/marketplace/ListingManager';
import { observeSession, restoreSession } from './data/auth';
import {
  cleanInvitationCallbackUrl,
  clearInvitationRoute,
  clearInvitationToken,
  hasInvitationRoute,
  recoverInvitationToken,
  rememberInvitationToken,
  showInvitationRoute,
  storedInvitationToken,
} from './data/invitationLink';
import { readPublicSupabaseConfig } from './data/supabase';
import { StatePanel } from './components/ui';
import { useI18n } from './lib/i18n';
import { discardConfirmationMessage, hasExternalUnsavedChanges, lastAcceptedHash, rememberAcceptedHash } from './lib/unsavedChanges';

type Screen = PreviewScreen | 'auth' | 'home' | 'invite' | 'market' | 'landlord-market' | 'landlord-listings';
type AuthDestination = 'home' | 'market' | 'landlord-market' | 'landlord-listings';

const AUTH_RETURN_KEY = 'aircnc.authReturn';
const MARKET_LISTING_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function listingFromMarketHash(hash = window.location.hash): string | null {
  if (!hash.startsWith('#/market')) return null;
  const value = new URLSearchParams(hash.includes('?') ? hash.slice(hash.indexOf('?') + 1) : '').get('listing');
  return value && MARKET_LISTING_RE.test(value) ? value : null;
}

function routeFromHash(hash = window.location.hash): Screen | null {
  if (hash.startsWith('#/market')) return 'market';
  if (hash.startsWith('#/landlord-market')) return 'landlord-market';
  if (hash.startsWith('#/landlord-listings')) return 'landlord-listings';
  if (parseHomeHash(hash)) return 'home';
  return null;
}

function storedAuthReturn(): { destination: AuthDestination; listingId: string | null } {
  const fallback = (): { destination: AuthDestination; listingId: string | null } => {
    const route = routeFromHash();
    const destination: AuthDestination = route === 'landlord-market' || route === 'landlord-listings' ? route : 'home';
    return { destination, listingId: listingFromMarketHash() };
  };
  try {
    const raw = sessionStorage.getItem(AUTH_RETURN_KEY);
    const parsed = raw ? JSON.parse(raw) as { destination?: string; listingId?: string | null } : null;
    const destinations: AuthDestination[] = ['home', 'market', 'landlord-market', 'landlord-listings'];
    const stored = parsed?.destination && destinations.includes(parsed.destination as AuthDestination)
      ? {
        destination: parsed.destination as AuthDestination,
        listingId: parsed.listingId && MARKET_LISTING_RE.test(parsed.listingId) ? parsed.listingId : null,
      } : null;
    return stored ?? fallback();
  } catch { return fallback(); }
}

function isInvitationPath(): boolean {
  return /\/invite(?:\.html)?\/?$/.test(window.location.pathname);
}

function hasInvitationEntry(): boolean {
  const params = new URLSearchParams(window.location.search);
  return hasInvitationRoute()
    || isInvitationPath()
    || params.get('invite_callback') === '1'
    || params.has('invite_token')
    || params.has('token');
}

function hasAuthCallbackMaterial(): boolean {
  const hashParams = new URLSearchParams(window.location.hash.startsWith('#') ? window.location.hash.slice(1) : window.location.hash);
  const searchParams = new URLSearchParams(window.location.search);
  return ['access_token', 'refresh_token', 'code', 'error', 'error_description']
    .some(key => hashParams.has(key) || searchParams.has(key));
}

export default function App({ previewOnly = false }: { previewOnly?: boolean }) {
  const { t, language: i18nLanguage } = useI18n();
  const [inviteToken, setInviteToken] = useState(() => recoverInvitationToken());
  const [initialAuthReturn] = useState(storedAuthReturn);
  const [screen, setScreen] = useState<Screen>(() => {
    if (window.location.hash.startsWith('#/auth')) return 'auth';
    if (inviteToken || hasInvitationEntry()) return 'invite';
    return routeFromHash() ?? (hasAuthCallbackMaterial() ? initialAuthReturn.destination : 'welcome');
  });
  const [role, setRole] = useState<Role>('landlord');
  const [session, setSession] = useState<Session | null>(null);
  const [configError, setConfigError] = useState(false);
  const [restoring, setRestoring] = useState(true);
  const [homeRevision, setHomeRevision] = useState(0);
  const [authEmail, setAuthEmail] = useState('');
  const [authDestination, setAuthDestination] = useState<AuthDestination>(() => {
    const route = routeFromHash();
    if (initialAuthReturn.destination === 'home' && (route === 'landlord-market' || route === 'landlord-listings')) return route;
    return initialAuthReturn.destination;
  });
  const [selectedMarketListing, setSelectedMarketListing] = useState<string | null>(() => listingFromMarketHash() ?? initialAuthReturn.listingId);
  const [selectedLandlordListing, setSelectedLandlordListing] = useState<string | null>(null);
  const [landlordListingScope, setLandlordListingScope] = useState<{ propertyId: string; unitId: string | null; overview?: boolean; layout?: 'whole_home' | 'multi_unit' | null; propertyName?: string } | null>(null);
  const inviteTokenRef = useRef(inviteToken);
  const appHashRef = useRef(window.location.hash);
  const homeGuardRef = useRef<HomeNavigationGuard | null>(null);
  const screenRef = useRef(screen);
  screenRef.current = screen;
  const languageRef = useRef(i18nLanguage);
  languageRef.current = i18nLanguage;
  const authDestinationRef = useRef(authDestination);
  const invitationJustAcceptedRef = useRef(false);
  inviteTokenRef.current = inviteToken;
  authDestinationRef.current = authDestination;

  useEffect(() => {
    // Remove only our invitation handoff query. Supabase's code and fragment
    // parameters must remain available until its auth client exchanges them.
    cleanInvitationCallbackUrl();
    const applyHashRoute = (hash: string, allowUnknown = false) => {
      if (hasInvitationRoute(hash)) {
        rememberAcceptedHash(hash);
        appHashRef.current = hash;
        const next = recoverInvitationToken(window.location.search, hash);
        if (next) setInviteToken(next);
        setScreen('invite');
        return true;
      }
      if (hash.startsWith('#/auth')) {
        appHashRef.current = hash;
        setScreen('auth');
        return true;
      }
      const route = routeFromHash(hash);
      if (route) {
        rememberAcceptedHash(hash);
        appHashRef.current = hash;
        if (route === 'market') setSelectedMarketListing(listingFromMarketHash(hash));
        setScreen(route);
        return true;
      }
      if (allowUnknown) {
        // Keep legacy fallback address-bar behavior, but never make an
        // unroutable hash the destination restored by a later cancel.
        appHashRef.current = hash;
      }
      return false;
    };
    const restoreHash = (hash: string) => {
      history.replaceState(null, '', `${window.location.pathname}${window.location.search}${hash}`);
      appHashRef.current = hash;
    };
    const onHashChange = (event: HashChangeEvent) => {
      const nextHash = window.location.hash;
      const homeGuard = screenRef.current === 'home' ? homeGuardRef.current : null;
      if (homeGuard?.isCreationBusy()) {
        restoreHash(lastAcceptedHash() || appHashRef.current);
        event.stopImmediatePropagation();
        return;
      }
      if (homeGuard?.hasDirtyForm() && parseHomeHash(nextHash)) {
        // Home's own listener restores its route and shows the contextual
        // confirmation. Do not remember a route that may be cancelled.
        return;
      }
      if (homeGuard?.hasDirtyForm() && !parseHomeHash(nextHash)) {
        // Home owns its contextual dialog and dirty refs. Restore the complete
        // accepted URL before asking; confirming applies the captured target.
        const previous = lastAcceptedHash() || appHashRef.current;
        restoreHash(previous);
        event.stopImmediatePropagation();
        homeGuard.requestNavigation(() => {
          // An unknown target cannot be applied. Return false so Home restores
          // the dirty ref instead of treating a still-mounted form as clean.
          if (!hasInvitationRoute(nextHash) && !routeFromHash(nextHash)) return false;
          restoreHash(nextHash);
          return applyHashRoute(nextHash);
        }, () => restoreHash(previous));
        return;
      }
      const hadExternalDirtyForm = hasExternalUnsavedChanges();
      const previous = lastAcceptedHash() || appHashRef.current;
      if (hadExternalDirtyForm && !window.confirm(discardConfirmationMessage(languageRef.current))) {
        restoreHash(previous);
        setSelectedMarketListing(listingFromMarketHash(previous));
        return;
      }
      if (!applyHashRoute(nextHash, true) && hadExternalDirtyForm) {
        // A confirmed discard must not leave a still-mounted form at an
        // unroutable URL. Restore the last valid external-workspace route.
        restoreHash(previous);
        setSelectedMarketListing(listingFromMarketHash(previous));
      }
    };
    window.addEventListener('hashchange', onHashChange);
    return () => window.removeEventListener('hashchange', onHashChange);
  }, []);

  useEffect(() => {
    // Supabase must consume implicit/PKCE callback material before this
    // effect replaces the hash with a client route.
    if (restoring && hasAuthCallbackMaterial()) return;
    if (screen === 'invite' || screen === 'auth' || screen === 'welcome' || screen === 'gallery') return;
    const hash = screen === 'market'
      ? `#/market${selectedMarketListing ? `?listing=${encodeURIComponent(selectedMarketListing)}` : ''}`
      : screen === 'landlord-market'
        ? '#/landlord-market'
        : screen === 'landlord-listings' ? '#/landlord-listings' : '';
    if (hash && window.location.hash !== hash) {
      history.replaceState(null, '', `${window.location.pathname}${window.location.search}${hash}`);
      appHashRef.current = hash;
      rememberAcceptedHash(hash);
    }
    if (!hash && window.location.hash.startsWith('#/') && !(screen === 'home' && parseHomeHash())) {
      history.replaceState(null, '', window.location.pathname);
    }
  }, [screen, selectedMarketListing, restoring]);

  useEffect(() => {
    if (session || (screen !== 'landlord-market' && screen !== 'landlord-listings')) return;
    try {
      sessionStorage.setItem(AUTH_RETURN_KEY, JSON.stringify({ destination: screen, listingId: null }));
    } catch { /* Same-tab callback still has the in-memory destination. */ }
  }, [screen, session]);

  useEffect(() => {
    if (screen !== 'invite' || !inviteToken || restoring || hasAuthCallbackMaterial()) return;
    showInvitationRoute(inviteToken);
  }, [screen, inviteToken, restoring, session]);

  useEffect(() => {
    if (previewOnly) { setRestoring(false); return; }
    try { readPublicSupabaseConfig(); } catch { setConfigError(true); setRestoring(false); return; }
    let active = true;
    void restoreSession().then(current => {
      if (!active) return;
      setSession(current);
      const pending = inviteTokenRef.current || storedInvitationToken();
      if (pending && !invitationJustAcceptedRef.current && (current || screenRef.current !== 'auth')) {
        setInviteToken(pending);
        setScreen('invite');
      } else if (current && screenRef.current !== 'invite') {
        const next = screenRef.current === 'auth' ? authDestinationRef.current : screenRef.current;
        setScreen(next === 'welcome' ? 'home' : next);
      }
    }).catch(() => { /* The auth screen provides retry/sign-in. */ }).finally(() => { if (active) setRestoring(false); });
    const unsubscribe = observeSession(current => {
      setSession(current);
      const pending = inviteTokenRef.current || storedInvitationToken();
      if (current && pending && !invitationJustAcceptedRef.current) {
        setInviteToken(pending);
        setScreen('invite');
      } else if (current && screenRef.current !== 'invite') {
        const next = screenRef.current === 'auth' ? authDestinationRef.current : screenRef.current;
        setScreen(next === 'welcome' ? 'home' : next);
      }
    });
    return () => { active = false; unsubscribe(); };
    // Auth restoration is owned by this mount; navigation uses refs/state setters.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [previewOnly]);

  function openInvitation(email = '') {
    sessionStorage.removeItem(AUTH_RETURN_KEY);
    const token = inviteToken || recoverInvitationToken();
    if (token) {
      rememberInvitationToken(token);
      setInviteToken(token);
      setScreen('invite');
      return;
    }
    setInviteToken('');
    setAuthEmail(email);
    setAuthDestination('home');
    setScreen('invite');
  }

  function signInTo(destination: AuthDestination, email = '') {
    setAuthDestination(destination);
    try {
      sessionStorage.setItem(AUTH_RETURN_KEY, JSON.stringify({
        destination,
        listingId: destination === 'market' ? selectedMarketListing ?? listingFromMarketHash() : null,
      }));
    } catch { /* In-memory fallback still works for same-tab sign-in. */ }
    setAuthEmail(email);
    setScreen('auth');
  }

  function openFromHome(destination: 'market' | 'landlord-market' | 'landlord-listings') {
    const open = () => setScreen(destination);
    const guard = homeGuardRef.current;
    if (guard?.isCreationBusy()) return;
    if (guard?.hasDirtyForm()) guard.requestNavigation(open);
    else open();
  }

  function handleAuthenticated(current: Session, destination: AuthDestination = authDestination) {
    invitationJustAcceptedRef.current = false;
    setSession(current);
    const pending = inviteTokenRef.current || storedInvitationToken();
    setScreen(pending ? 'invite' : destination);
    if (!pending) {
      sessionStorage.removeItem(AUTH_RETURN_KEY);
      setAuthDestination('home');
    }
  }

  if (restoring) return <main className="app-shell"><StatePanel icon="home" title={t('common.loading')} body={t('home.loadingMemberships')} /></main>;
  if (screen === 'invite') {
    if (configError) return <main className="auth-page"><StatePanel tone="danger" icon="bell" title={t('auth.configurationTitle')} body={t('auth.configurationBody')} /></main>;
    return <InvitationLandingView
      token={inviteToken}
      session={session}
      onSignIn={email => {
        // Keep the invite token for the post-auth return, but leave the
        // invitation preview so the user can actually register or sign in.
        setAuthEmail(email ?? '');
        setAuthDestination('home');
        history.replaceState(null, '', `${window.location.pathname}${window.location.search}#/auth`);
        setScreen('auth');
      }}
      onAuthenticated={async current => { handleAuthenticated(current); }}
      onTokenChange={token => { setInviteToken(token); setScreen('invite'); }}
      onAccepted={() => {
        // Keep this success screen until the user explicitly enters home.
        invitationJustAcceptedRef.current = true;
        clearInvitationToken();
        setHomeRevision(value => value + 1);
      }}
      onGoHome={() => {
        invitationJustAcceptedRef.current = false;
        clearInvitationRoute();
        setInviteToken('');
        setScreen(session ? 'home' : 'welcome');
      }}
    />;
  }
  if (screen === 'market' || screen === 'landlord-market' || screen === 'landlord-listings') {
    if (configError) return <main className="app-shell"><StatePanel tone="danger" icon="bell" title={t('auth.configurationTitle')} body={t('auth.configurationBody')} /></main>;
    if (screen !== 'market' && !session) {
      const destination = screen;
      return <AuthView initialEmail={authEmail} onAuthenticated={current => handleAuthenticated(current, destination)} onBack={() => setScreen('market')} onOpenGallery={import.meta.env.DEV ? () => setScreen('gallery') : undefined} />;
    }
    if (screen === 'landlord-listings' && session) return <ListingManager
      session={session}
      propertyId={landlordListingScope?.propertyId}
      unitId={landlordListingScope?.unitId}
      overview={landlordListingScope?.overview}
      propertyLayout={landlordListingScope?.layout}
      propertyName={landlordListingScope?.propertyName}
      initialListingId={selectedLandlordListing}
      onReviewApplications={listingId => { setSelectedLandlordListing(listingId); setScreen('landlord-market'); }}
    />;
    if (screen === 'landlord-market' && session) return <LandlordWorkspace
      key={selectedLandlordListing ?? 'all-listings'}
      session={session}
      initialListingId={selectedLandlordListing}
      onCreateListing={() => setScreen('landlord-listings')}
      onOpenPublicListing={listingId => { setSelectedMarketListing(listingId); setScreen('market'); }}
    />;
    return <MarketPage
      session={session}
      initialListingId={selectedMarketListing}
      onSignIn={() => signInTo('market')}
      onBackHome={() => {
        const homeHash = session ? '#/properties' : '';
        history.replaceState(null, '', `${window.location.pathname}${window.location.search}${homeHash}`);
        rememberAcceptedHash(homeHash);
        setScreen(session ? 'home' : 'welcome');
      }}
      onOpenLandlordWorkspace={session ? () => setScreen('landlord-market') : () => signInTo('landlord-market')}
    />;
  }
  if (screen === 'home' && session) return <HomeView
    key={homeRevision}
    session={session}
    initialRoute={parseHomeHash()}
    onSignedOut={() => { setSession(null); setScreen('welcome'); }}
    onOpenGallery={import.meta.env.DEV ? () => setScreen('gallery') : undefined}
    onOpenMarket={() => openFromHome('market')}
    onOpenLandlordMarket={scope => {
      setLandlordListingScope(scope ?? null);
      openFromHome(scope ? 'landlord-listings' : 'landlord-market');
    }}
    onOpenInvitation={() => {
      const guard = homeGuardRef.current;
      if (guard?.isCreationBusy()) return;
      if (guard?.hasDirtyForm()) guard.requestNavigation(() => openInvitation());
      else openInvitation();
    }}
    onRouteChange={rememberAcceptedHash}
    onNavigationGuardChange={guard => { homeGuardRef.current = guard; }}
  />;
  if (screen === 'auth') return configError
    ? <main className="auth-page"><StatePanel tone="danger" icon="bell" title={t('auth.configurationTitle')} body={t('auth.configurationBody')} action={<button className="button button--secondary" onClick={() => setScreen('welcome')}>{t('common.back')}</button>} /></main>
    : <AuthView initialEmail={authEmail} returnToInvite={Boolean(inviteToken || storedInvitationToken())} onAuthenticated={handleAuthenticated} onBack={() => {
      if (!inviteToken && !storedInvitationToken() && authDestination === 'home') sessionStorage.removeItem(AUTH_RETURN_KEY);
      setScreen(inviteToken || storedInvitationToken() ? 'invite' : authDestination === 'home' ? 'welcome' : authDestination);
    }} onOpenGallery={import.meta.env.DEV ? () => setScreen('gallery') : undefined} />;
  if (screen === 'preview') return <RolePreview role={role} onBack={() => setScreen('welcome')} />;
  if (screen === 'gallery') return <GalleryView onBack={() => setScreen(session ? 'home' : 'welcome')} />;
  return <WelcomeView onOpenInvitation={() => setScreen('invite')} onSignIn={() => setScreen('auth')} onOpenMarket={() => setScreen('market')} onPreview={(next, selectedRole) => { if (selectedRole) setRole(selectedRole); setScreen(next); }} />;
}
