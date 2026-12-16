import { useEffect, useRef, useState, type FormEvent } from 'react';
import type { Session } from '@supabase/supabase-js';
import { useI18n, type CopyKey } from '../../lib/i18n';
import { Brand, Button, Field, LanguageToggle } from '../../components/ui';
import { classifyAuthError, requestEmailCode, requestInvitationEmailCode, verifyEmailCode } from '../../data/auth';
import { invitationCallbackURL, recoverInvitationToken, storedInvitationToken } from '../../data/invitationLink';

const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

type Props = {
  onAuthenticated: (session: Session) => void;
  onBack: () => void;
  onOpenGallery?: () => void;
  onApple?: () => void;
  appleAvailable?: boolean;
  returnToInvite?: boolean;
  initialEmail?: string;
};

export function AuthView({ onAuthenticated, onBack, onOpenGallery, onApple, appleAvailable = false, returnToInvite = false, initialEmail = '' }: Props) {
  const { t } = useI18n();
  const [email, setEmail] = useState(initialEmail);
  const [code, setCode] = useState('');
  const [stage, setStage] = useState<'email' | 'code'>('email');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<CopyKey | null>(null);
  const [resendAfter, setResendAfter] = useState(0);
  const codeRef = useRef<HTMLInputElement>(null);

  useEffect(() => {
    if (resendAfter <= 0) return;
    const timer = window.setInterval(() => setResendAfter(value => Math.max(0, value - 1)), 1000);
    return () => window.clearInterval(timer);
  }, [resendAfter]);

  useEffect(() => {
    if (stage === 'code') codeRef.current?.focus();
  }, [stage]);

  function handleError(errorValue: unknown) {
    const kind = classifyAuthError(errorValue);
    setError(kind === 'rateLimit' ? 'auth.errorRateLimit' : kind === 'network' ? 'auth.errorNetwork' : kind === 'invalid' ? 'auth.errorInvalid' : 'auth.errorNetwork');
  }

  async function requestCode(targetEmail: string): Promise<void> {
    const token = recoverInvitationToken() || storedInvitationToken();
    const redirect = returnToInvite && token ? invitationCallbackURL(token) : undefined;
    if (redirect) await requestInvitationEmailCode(targetEmail, redirect);
    else await requestEmailCode(targetEmail);
  }

  async function sendCode(event?: FormEvent) {
    event?.preventDefault();
    if (!EMAIL_PATTERN.test(email.trim())) {
      setError('auth.errorEmail');
      return;
    }
    setBusy(true);
    setError(null);
    try {
      await requestCode(email.trim());
      setStage('code');
      setResendAfter(30);
    } catch (requestError) {
      handleError(requestError);
    } finally {
      setBusy(false);
    }
  }

  async function verify(event: FormEvent) {
    event.preventDefault();
    if (!/^\d{6}$/.test(code.trim())) {
      setError('auth.errorCode');
      return;
    }
    setBusy(true);
    setError(null);
    try {
      const current = await verifyEmailCode(email.trim(), code.trim());
      onAuthenticated(current);
    } catch (verifyError) {
      handleError(verifyError);
    } finally {
      setBusy(false);
    }
  }

  async function resend() {
    if (resendAfter > 0 || busy) return;
    setBusy(true);
    setError(null);
    try {
      await requestCode(email.trim());
      setResendAfter(30);
    } catch (requestError) {
      handleError(requestError);
    } finally {
      setBusy(false);
    }
  }

  return <main className="auth-page">
    <header className="welcome-header">
      <Brand />
      <div className="welcome-header__actions">{onOpenGallery && <button className="text-button welcome-gallery-link" onClick={onOpenGallery}>{t('welcome.gallery')}</button>}<LanguageToggle /></div>
    </header>
    <section className="auth-card" aria-labelledby="auth-title">
      <button className="text-button auth-back" onClick={onBack}>← {t('common.back')}</button>
      <span className="eyebrow"><span className="eyebrow__line" />{t('welcome.eyebrow')}</span>
      <h1 id="auth-title">{t(stage === 'email' ? 'auth.title' : 'auth.codeTitle')}</h1>
      <p className="auth-subtitle">{t(stage === 'email' ? 'auth.subtitle' : 'auth.codeSubtitle', { email })}</p>

      {stage === 'email' ? <form onSubmit={sendCode} noValidate>
        <Field label={t('common.email')} name="email" type="email" autoComplete="email" inputMode="email" value={email} onChange={event => setEmail(event.target.value)} placeholder={t('auth.emailPlaceholder')} autoFocus />
        {error && <div className="form-error" role="alert">{t(error)}</div>}
        <Button type="submit" fullWidth disabled={busy}>{busy ? t('common.loading') : t('auth.sendCode')}</Button>
      </form> : <form onSubmit={verify} noValidate>
        <Field ref={codeRef} label={t('auth.codeLabel')} name="code" type="text" inputMode="numeric" autoComplete="one-time-code" pattern="[0-9]{6}" maxLength={6} value={code} onChange={event => setCode(event.target.value.replace(/\D/g, '').slice(0, 6))} placeholder={t('auth.codePlaceholder')} />
        {error && <div className="form-error" role="alert">{t(error)}</div>}
        <Button type="submit" fullWidth disabled={busy}>{busy ? t('common.loading') : t('auth.verify')}</Button>
        <div className="auth-code-actions">
          <button type="button" className="text-button" onClick={() => { setStage('email'); setCode(''); setError(null); }}>{t('auth.changeEmail')}</button>
          <button type="button" className="text-button" onClick={resend} disabled={resendAfter > 0 || busy}>{resendAfter > 0 ? t('auth.resendIn', { seconds: resendAfter }) : t('auth.resend')}</button>
        </div>
      </form>}
      <p className="auth-email-link-hint">{t('auth.emailLinkHint')}</p>
      {appleAvailable && <><div className="auth-divider"><span /></div><Button variant="secondary" fullWidth onClick={onApple}>{t('auth.apple')}</Button></>}
      {import.meta.env.DEV && <p className="auth-dev-hint">{t('auth.devHint')}</p>}
    </section>
  </main>;
}
