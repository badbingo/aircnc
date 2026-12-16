import { useCallback, useEffect, useRef, useState, type FormEvent } from 'react';
import type { Session } from '@supabase/supabase-js';
import { useI18n, type CopyKey } from '../../lib/i18n';
import { Brand, Button, Field, LanguageToggle } from '../../components/ui';
import { Icon } from '../../components/Icon';
import { classifyAuthError, requestEmailCode, signOut, verifyEmailCode } from '../../data/auth';
import { invitationTokenFromInput, rememberInvitationToken, showInvitationRoute } from '../../data/invitationLink';
import {
  acceptInvitation,
  acceptRentalOffer,
  declineRentalOffer,
  InvitationError,
  previewInvitation,
  type AcceptanceResult,
  type InvitationPreview,
  type InvitationPreviewStatus,
} from '../../data/invitations';
import { useInvitationCopy, type InvitationLocalCopyKey } from './invitationCopy';
import './rentalOffer.css';

const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

type Props = {
  token: string;
  session: Session | null;
  onSignIn: (email?: string) => void;
  onAuthenticated: (session: Session) => void | Promise<void>;
  onAccepted: (result: AcceptanceResult) => void;
  onGoHome: () => void;
  onTokenChange: (token: string) => void;
};

function statusCopy(status: InvitationPreviewStatus | 'mismatch'): { title: CopyKey; body: CopyKey } {
  switch (status) {
    case 'expired': return { title: 'invitation.expiredTitle', body: 'invitation.expiredBody' };
    case 'revoked': return { title: 'invitation.revokedTitle', body: 'invitation.revokedBody' };
    case 'accepted': return { title: 'invitation.usedTitle', body: 'invitation.usedBody' };
    case 'mismatch': return { title: 'invitation.mismatchTitle', body: 'invitation.mismatchBody' };
    default: return { title: 'invitation.notFoundTitle', body: 'invitation.notFoundBody' };
  }
}

function authErrorKey(cause: unknown): CopyKey {
  const kind = classifyAuthError(cause);
  if (kind === 'rateLimit') return 'auth.errorRateLimit';
  if (kind === 'network') return 'auth.errorNetwork';
  if (kind === 'invalid') return 'auth.errorInvalid';
  return 'auth.errorServer';
}

export function InvitationLandingView({ token, session, onSignIn, onAuthenticated, onAccepted, onGoHome, onTokenChange }: Props) {
  const { t, language } = useI18n();
  const { it } = useInvitationCopy();
  const [preview, setPreview] = useState<InvitationPreview | null>(null);
  const [loading, setLoading] = useState(Boolean(token));
  const [loadFailed, setLoadFailed] = useState(false);
  const [accepting, setAccepting] = useState(false);
  const [error, setError] = useState<CopyKey | null>(null);
  const [accepted, setAccepted] = useState<AcceptanceResult | null>(null);
  const [code, setCode] = useState('');
  const [otpOpen, setOtpOpen] = useState(!session);
  const [otpStage, setOtpStage] = useState<'email' | 'code'>('email');
  const [otpEmail, setOtpEmail] = useState('');
  const [otpCode, setOtpCode] = useState('');
  const [otpBusy, setOtpBusy] = useState(false);
  const [otpError, setOtpError] = useState<CopyKey | null>(null);
  const [offerError, setOfferError] = useState<InvitationLocalCopyKey | null>(null);
  const [confirmed, setConfirmed] = useState(false);
  const [declining, setDeclining] = useState(false);
  const [declineConfirmOpen, setDeclineConfirmOpen] = useState(false);
  const [declined, setDeclined] = useState(false);
  const [resendAfter, setResendAfter] = useState(0);
  const requestGeneration = useRef(0);
  const codeRef = useRef<HTMLInputElement>(null);

  const load = useCallback(async () => {
    const generation = ++requestGeneration.current;
    if (!token) { setLoading(false); setLoadFailed(false); return; }
    setLoading(true);
    setLoadFailed(false);
    setError(null);
    try {
      const nextPreview = await previewInvitation(token);
      if (generation !== requestGeneration.current) return;
      setPreview(nextPreview);
    } catch {
      if (generation === requestGeneration.current) setLoadFailed(true);
    } finally {
      if (generation === requestGeneration.current) setLoading(false);
    }
  }, [token]);

  useEffect(() => {
    setPreview(null);
    setAccepted(null);
    setError(null);
    setOfferError(null);
    setConfirmed(false);
    setDeclining(false);
    setDeclineConfirmOpen(false);
    setDeclined(false);
    setOtpOpen(!session);
    setOtpStage('email');
    setOtpCode('');
    setOtpError(null);
    setResendAfter(0);
    void load();
    return () => { requestGeneration.current += 1; };
    // Session changes after OTP verification must not reset the code stage.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [load]);

  useEffect(() => {
    if (resendAfter <= 0) return;
    const timer = window.setInterval(() => setResendAfter(value => Math.max(0, value - 1)), 1000);
    return () => window.clearInterval(timer);
  }, [resendAfter]);

  useEffect(() => {
    if (otpStage === 'code') codeRef.current?.focus();
  }, [otpStage]);

  async function accept(authenticated = Boolean(session)) {
    if (!token || !authenticated || accepting || declining) return;
    const offer = preview?.offer ?? null;
    if (offer && !confirmed) {
      setOfferError('rental.confirmationRequired');
      return;
    }
    setAccepting(true);
    setError(null);
    setOfferError(null);
    try {
      const result = offer
        ? await acceptRentalOffer({
          token,
          termsHash: offer.terms_hash,
          rulesHash: offer.rules_hash,
          confirmed: true,
        })
        : await acceptInvitation(token);
      setAccepted(result);
      onAccepted(result);
    } catch (cause) {
      const code = cause instanceof InvitationError ? cause.code : 'server';
      if (code === 'mismatch') {
        setError('invitation.emailMismatchError');
        setOtpOpen(true);
      } else if (code === 'expired') setError('invitation.expiredError');
      else if (code === 'revoked') setError('invitation.revokedError');
      else if (code === 'used') {
        setError('invitation.usedError');
        await load();
      } else if (code === 'notFound') setError('invitation.notFoundError');
      else if (code === 'authentication') setError('auth.errorForbidden');
      else if (code === 'confirmationRequired') setOfferError('rental.confirmationRequired');
      else if (code === 'termsChanged' || code === 'rulesChanged' || code === 'notPending') {
        setOfferError(code === 'termsChanged' ? 'rental.termsChanged' : code === 'rulesChanged' ? 'rental.rulesChanged' : 'rental.notPending');
        setConfirmed(false);
        await load();
      } else if (code === 'activeTenancyExists') setOfferError('rental.activeTenancyExists');
      else if (offer) setOfferError('rental.acceptError');
      else setError('invitation.actionError');
    } finally {
      setAccepting(false);
    }
  }

  async function decline() {
    if (!token || !preview?.offer || declining || accepting) return;
    if (!declineConfirmOpen) {
      setDeclineConfirmOpen(true);
      return;
    }
    setDeclining(true);
    setOfferError(null);
    try {
      await declineRentalOffer(token);
      setDeclineConfirmOpen(false);
      setDeclined(true);
    } catch (cause) {
      const code = cause instanceof InvitationError ? cause.code : 'server';
      if (code === 'authentication') setError('auth.errorForbidden');
      else if (code === 'mismatch') setError('invitation.emailMismatchError');
      else setOfferError('rental.declineFailed');
    } finally {
      setDeclining(false);
    }
  }

  async function switchAccount() {
    try { await signOut(); } catch { /* Local sign-out still lets the auth screen change email. */ }
    onSignIn();
  }

  async function sendOtp(event?: FormEvent) {
    event?.preventDefault();
    const email = otpEmail.trim();
    if (!EMAIL_PATTERN.test(email)) {
      setOtpError('auth.errorEmail');
      return;
    }
    setOtpBusy(true);
    setOtpError(null);
    try {
      // No redirect: the 6-digit code works on this device even when the
      // invitation email was first opened on another device.
      await requestEmailCode(email);
      setOtpEmail(email);
      setOtpStage('code');
      setResendAfter(30);
    } catch (cause) {
      setOtpError(authErrorKey(cause));
    } finally {
      setOtpBusy(false);
    }
  }

  async function resendOtp() {
    if (resendAfter > 0 || otpBusy) return;
    setOtpBusy(true);
    setOtpError(null);
    try {
      await requestEmailCode(otpEmail);
      setResendAfter(30);
    } catch (cause) {
      setOtpError(authErrorKey(cause));
    } finally {
      setOtpBusy(false);
    }
  }

  async function verifyAndAccept(event: FormEvent) {
    event.preventDefault();
    if (!/^\d{6}$/.test(otpCode.trim())) {
      setOtpError('invitation.codeRequired');
      return;
    }
    if (preview?.offer && !confirmed) {
      setOfferError('rental.confirmationRequired');
      return;
    }
    setOtpBusy(true);
    setOtpError(null);
    try {
      const nextSession = await verifyEmailCode(otpEmail, otpCode.trim());
      await onAuthenticated(nextSession);
      await accept(true);
    } catch (cause) {
      setOtpError(authErrorKey(cause));
    } finally {
      setOtpBusy(false);
    }
  }

  function submitCode(event: FormEvent) {
    event.preventDefault();
    const raw = invitationTokenFromInput(code);
    if (!raw) return;
    rememberInvitationToken(raw);
    showInvitationRoute(raw);
    setCode('');
    onTokenChange(raw);
  }

  const offer = preview?.offer ?? null;
  const showDeclined = declined || offer?.status === 'declined';
  const terminal = accepted || showDeclined ? null : preview?.status && preview.status !== 'pending' ? preview.status : null;
  const terminalCopy = terminal ? statusCopy(terminal) : null;
  const showManualCode = !token;
  const dateFormatter = new Intl.DateTimeFormat(language === 'zh-Hans' ? 'zh-CN' : 'en-US', { dateStyle: 'medium' });
  const expiryLabel = preview?.expires_at ? dateFormatter.format(new Date(preview.expires_at)) : null;
  const formatDate = (value: string | null) => value ? dateFormatter.format(new Date(`${value}T00:00:00`)) : it('rental.notProvided');
  const formatMoney = (value: number | null, currency: string | null) => {
    if (value == null) return it('rental.notProvided');
    try {
      return new Intl.NumberFormat(language === 'zh-Hans' ? 'zh-CN' : 'en-US', {
        style: currency ? 'currency' : 'decimal',
        currency: currency ?? undefined,
        maximumFractionDigits: 2,
      }).format(value);
    } catch {
      return `${value} ${currency ?? ''}`.trim();
    }
  };

  const otpPanel = otpOpen && preview?.status === 'pending' && !accepted && !showDeclined && <section className="invitation-otp" aria-labelledby="invitation-otp-title">
    <h2 id="invitation-otp-title">{t('invitation.emailCodeTitle')}</h2>
    {otpStage === 'email' ? <form onSubmit={sendOtp} noValidate>
      <Field label={t('invitation.email')} name="invite-email" type="email" autoComplete="email" inputMode="email" value={otpEmail} onChange={event => setOtpEmail(event.target.value)} placeholder={t('auth.emailPlaceholder')} />
      {otpError && <div className="form-error" role="alert">{t(otpError)}</div>}
      <Button type="submit" fullWidth disabled={otpBusy}>{otpBusy ? t('common.loading') : t('invitation.sendCodeToContinue')}</Button>
    </form> : <form onSubmit={verifyAndAccept} noValidate>
      <p className="invitation-body">{t('invitation.emailCodeBody', { email: otpEmail })}</p>
      <Field ref={codeRef} label={t('auth.codeLabel')} name="invite-otp" type="text" inputMode="numeric" autoComplete="one-time-code" pattern="[0-9]{6}" maxLength={6} value={otpCode} onChange={event => setOtpCode(event.target.value.replace(/\D/g, '').slice(0, 6))} placeholder={t('auth.codePlaceholder')} />
      {otpError && <div className="form-error" role="alert">{t(otpError)}</div>}
      <Button type="submit" fullWidth disabled={otpBusy || accepting}>{otpBusy || accepting ? t('invitation.verifying') : t('invitation.verifyAndAccept')}</Button>
      <div className="auth-code-actions">
        <button type="button" className="text-button" onClick={() => { setOtpStage('email'); setOtpCode(''); setOtpError(null); }}>{t('auth.changeEmail')}</button>
        <button type="button" className="text-button" onClick={() => void resendOtp()} disabled={resendAfter > 0 || otpBusy}>{resendAfter > 0 ? t('auth.resendIn', { seconds: resendAfter }) : t('invitation.resendEmail')}</button>
      </div>
    </form>}
    <p className="invitation-footnote">{t('invitation.wrongAccountHelp')}</p>
  </section>;

  return <main className="invitation-page">
    <header className="welcome-header invitation-header">
      <Brand compact />
      <LanguageToggle />
    </header>

    <section className="invitation-card" aria-labelledby="invitation-title">
      <span className="invitation-card__icon"><Icon name={accepted ? 'check' : 'key'} size={28} /></span>
      {loading ? <>
        <h1 id="invitation-title">{t('common.loading')}</h1>
        <p className="invitation-body">{t('home.loadingMemberships')}</p>
      </> : !token ? <>
        <h1 id="invitation-title">{t('invitation.haveLinkTitle')}</h1>
        <p className="invitation-body">{t('invitation.haveLinkBody')}</p>
      </> : loadFailed ? <>
        <h1 id="invitation-title">{t('invitation.notFoundTitle')}</h1>
        <p className="invitation-body">{t('invitation.notFoundBody')}</p>
        <Button fullWidth variant="secondary" onClick={load}>{t('common.retry')}</Button>
      </> : showDeclined ? <>
        <span className="eyebrow">{it('rental.reviewTitle')}</span>
        <h1 id="invitation-title">{it('rental.declinedTitle')}</h1>
        <p className="invitation-body">{it('rental.declinedBody')}</p>
        <Button fullWidth onClick={onGoHome}>{t('common.back')}</Button>
      </> : accepted ? <>
        <span className="eyebrow">{t('invitation.landingEyebrow')}</span>
        <h1 id="invitation-title">{t('invitation.acceptedTitle')}</h1>
        <p className="invitation-body">{t('invitation.acceptedBody')}</p>
        <div className="invitation-property"><strong>{accepted.unit_name}</strong><span>{accepted.property_name}</span></div>
        <p className="invitation-footnote">{t('invitation.refreshAfterAccept')}</p>
        <Button fullWidth onClick={onGoHome}>{t('invitation.acceptedViewHome')}</Button>
      </> : terminalCopy ? <>
        <h1 id="invitation-title">{t(terminalCopy.title)}</h1>
        <p className="invitation-body">{t(terminal === 'accepted' && session ? 'invitation.alreadyAcceptedSignedIn' : terminalCopy.body)}</p>
        {terminal === 'accepted' && (session
          ? <>
            <Button fullWidth onClick={onGoHome}>{t('invitation.acceptedViewHome')}</Button>
            <button className="text-button invitation-switch" onClick={() => void switchAccount()}>{t('invitation.switchAccount')}</button>
          </>
          : <Button fullWidth onClick={() => onSignIn()}>{t('invitation.continueSignIn')}</Button>)}
        {(terminal === 'expired' || terminal === 'revoked' || terminal === 'not_found') && <Button fullWidth variant="secondary" onClick={onGoHome}>{t('common.back')}</Button>}
      </> : preview ? <>
        <span className="eyebrow"><span className="eyebrow__line" />{offer ? it('rental.reviewTitle') : t('invitation.landingEyebrow')}</span>
        <h1 id="invitation-title">{offer ? it('rental.reviewTitle') : t('invitation.landingTitle')}</h1>
        <p className="invitation-body">{offer ? it('rental.reviewBody') : t('invitation.landingBody')}</p>
        <div className="invitation-property">
          <span>{t('invitation.invitedTo')}</span>
          <strong>{preview.unit_name || t('property.wholeUnitName')}</strong>
          <small>{preview.property_name}{preview.property_city ? ` · ${preview.property_city}` : ''}</small>
          {expiryLabel && <small>{t('invitation.expires')}: {expiryLabel}</small>}
        </div>
        <div className="invitation-email"><Icon name="shield" size={18} /><span>{t('invitation.invitedEmail')}</span><strong>{preview.invited_email_hint}</strong></div>
        {offer ? <section className="rental-offer-details" aria-label={it('rental.reviewTitle')}>
          <dl className="rental-offer-terms">
            <div><dt>{it('rental.rent')}</dt><dd>{formatMoney(offer.terms.monthly_rent, offer.terms.currency)}{offer.terms.monthly_rent != null && <small>{it('rental.perMonth')}</small>}</dd></div>
            <div><dt>{it('rental.depositLabel')}</dt><dd>{formatMoney(offer.terms.deposit, offer.terms.currency)}</dd></div>
            <div><dt>{it('rental.leaseTerm')}</dt><dd>{offer.terms.starts_on || offer.terms.ends_on ? `${formatDate(offer.terms.starts_on)} – ${formatDate(offer.terms.ends_on)}` : it('rental.openEnded')}</dd></div>
            <div><dt>{it('rental.paymentNoteLabel')}</dt><dd className="rental-offer-prewrap">{offer.terms.payment_note || it('rental.notProvided')}</dd></div>
            <div><dt>{it('rental.additionalTermsLabel')}</dt><dd className="rental-offer-prewrap">{offer.terms.additional_terms || it('rental.notProvided')}</dd></div>
          </dl>
          {offer.rules ? <article className="rental-offer-rules">
            <div className="rental-offer-rules__heading">
              <h2>{offer.rules.title}</h2>
              <span>{it('rental.ruleVersion', { version: offer.rules.version })}</span>
            </div>
            {offer.rules.change_summary && <div className="rental-offer-rules__changes"><strong>{it('rental.ruleChanges')}</strong><p className="rental-offer-prewrap">{offer.rules.change_summary}</p></div>}
            <p className="rental-offer-rules__body rental-offer-prewrap">{offer.rules.body}</p>
          </article> : <p className="invitation-footnote">{it('rental.notProvided')}</p>}
        </section> : <dl className="invitation-explanations">
          <div><dt>{t('invitation.role')}</dt><dd>{t('invitation.roleHelp')}</dd></div>
          <div><dt>{t('invitation.expires')}</dt><dd>{t('invitation.expiryHelp')}</dd></div>
          <div><dt>{t('invitation.displayLease')}</dt><dd>{t('invitation.leaseHelp')}</dd></div>
        </dl>}

        {offer && <div className="rental-offer-confirmation">
          <label><input type="checkbox" checked={confirmed} disabled={accepting || declining} onChange={event => { setConfirmed(event.target.checked); if (event.target.checked) setOfferError(null); }} />{it('rental.confirm')}</label>
        </div>}
        {offerError && <div className="form-error" role="alert">{it(offerError)}</div>}
        {!session ? <div className="invitation-actions">
          {error && <div className="form-error" role="alert">{t(error)}</div>}
          <Button fullWidth onClick={() => onSignIn()}>{t('invitation.continueSignIn')}</Button>
          <p className="invitation-footnote">{t('auth.emailLinkHint')}</p>
        </div> : <div className="invitation-actions">
          <p className="invitation-signed-in">{session.user.email}</p>
          {error && <div className="form-error" role="alert">{t(error)}</div>}
          <Button fullWidth onClick={() => void accept()} disabled={accepting || declining || Boolean(offer && !confirmed)}>{accepting ? (offer ? it('rental.acceptingOffer') : t('invitation.accepting')) : (offer ? it('rental.acceptOffer') : t('invitation.accept'))}</Button>
          {offer && !declineConfirmOpen && <Button fullWidth variant="ghost" disabled={accepting || declining} onClick={() => void decline()}>{it('rental.decline')}</Button>}
          {offer && declineConfirmOpen && <div className="rental-offer-decline-confirm" role="alertdialog" aria-label={it('rental.declineTitle')}>
            <strong>{it('rental.declineTitle')}</strong>
            <p>{it('rental.declineBody')}</p>
            <div className="rental-offer-decline-confirm__actions">
              <Button variant="secondary" disabled={declining || accepting} onClick={() => setDeclineConfirmOpen(false)}>{t('common.cancel')}</Button>
              <Button variant="primary" disabled={declining || accepting} onClick={() => void decline()}>{declining ? it('rental.declining') : it('rental.declineConfirm')}</Button>
            </div>
          </div>}
          <button className="text-button invitation-switch" onClick={() => void switchAccount()}>{t('invitation.switchAccount')}</button>
          {error === 'invitation.emailMismatchError' && !otpOpen && <Button variant="secondary" fullWidth onClick={() => setOtpOpen(true)}>{t('invitation.sendCodeToContinue')}</Button>}
        </div>}
        {otpPanel}
        <a className="invitation-app-link" href={token ? `aircnc://invite?token=${encodeURIComponent(token)}` : undefined}>{t('invitation.openApp')}</a>
      </> : null}

      {showManualCode && !accepted && <form className="invitation-code" onSubmit={submitCode}>
        <label htmlFor="invite-code">{t('invitation.haveLinkTitle')}</label>
        <p className="invitation-footnote">{t('invitation.haveLinkBody')}</p>
        <div><input id="invite-code" value={code} onChange={event => setCode(event.target.value)} placeholder={t('invitation.codePlaceholder')} /><Button type="submit" variant="secondary">{t('invitation.previewAction')}</Button></div>
      </form>}
    </section>
  </main>;
}
