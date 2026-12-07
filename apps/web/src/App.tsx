import { useEffect, useState } from 'react';
import type { Session } from '@supabase/supabase-js';
import type { PreviewScreen, Role } from './domain/types';
import { WelcomeView } from './features/welcome/WelcomeView';
import { GalleryView } from './features/gallery/GalleryView';
import { RolePreview } from './features/preview/RolePreview';
import { AuthView } from './features/auth/AuthView';
import { HomeView } from './features/home/HomeView';
import { observeSession, restoreSession } from './data/auth';
import { readPublicSupabaseConfig } from './data/supabase';
import { StatePanel } from './components/ui';
import { useI18n } from './lib/i18n';

type Screen = PreviewScreen | 'auth' | 'home';

export default function App({ previewOnly = false }: { previewOnly?: boolean }) {
  const { t } = useI18n();
  const [screen, setScreen] = useState<Screen>('welcome');
  const [role, setRole] = useState<Role>('landlord');
  const [session, setSession] = useState<Session | null>(null);
  const [configError, setConfigError] = useState(false);
  const [restoring, setRestoring] = useState(true);

  useEffect(() => {
    if (previewOnly) { setRestoring(false); return; }
    try { readPublicSupabaseConfig(); } catch { setConfigError(true); setRestoring(false); return; }
    let active = true;
    void restoreSession().then(current => {
      if (!active) return;
      setSession(current);
      if (current) setScreen('home');
    }).catch(() => { /* The auth screen provides retry/sign-in. */ }).finally(() => { if (active) setRestoring(false); });
    const unsubscribe = observeSession(current => {
      setSession(current);
      if (current) setScreen('home');
    });
    return () => { active = false; unsubscribe(); };
  }, [previewOnly]);

  if (restoring) return <main className="app-shell"><StatePanel icon="home" title={t('common.loading')} body={t('home.loadingMemberships')} /></main>;
  if (screen === 'home' && session) return <HomeView session={session} onSignedOut={() => { setSession(null); setScreen('welcome'); }} onOpenGallery={() => setScreen('gallery')} />;
  if (screen === 'auth') return configError
    ? <main className="auth-page"><StatePanel tone="danger" icon="bell" title={t('auth.configurationTitle')} body={t('auth.configurationBody')} action={<button className="button button--secondary" onClick={() => setScreen('welcome')}>{t('common.back')}</button>} /></main>
    : <AuthView onAuthenticated={() => setScreen('home')} onBack={() => setScreen('welcome')} onOpenGallery={() => setScreen('gallery')} />;
  if (screen === 'preview') return <RolePreview role={role} onBack={() => setScreen('welcome')} />;
  if (screen === 'gallery') return <GalleryView onBack={() => setScreen(session ? 'home' : 'welcome')} />;
  return <WelcomeView onSignIn={() => setScreen('auth')} onPreview={(next, selectedRole) => { if (selectedRole) setRole(selectedRole); setScreen(next); }} />;
}
