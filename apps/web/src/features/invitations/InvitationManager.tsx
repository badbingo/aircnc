import { useCallback, useEffect, useRef, useState, type FormEvent } from 'react';
import { useI18n } from '../../lib/i18n';
import { Badge, Button, Card, Field } from '../../components/ui';
import { classifyAuthError, requestInvitationEmailCode } from '../../data/auth';
import { invitationCallbackURL } from '../../data/invitationLink';
import { useUnsavedChanges } from '../../lib/unsavedChanges';
import {
  createInvitation,
  createRentalOffer,
  endTenancy,
  InvitationError,
  invitationURL,
  listInvitations,
  listMembers,
  listTenancies,
  removeMember,
  revokeInvitation,
  type InvitationRecord,
  type TenantMember,
} from '../../data/invitations';
import { useInvitationCopy, type InvitationLocalCopyKey } from './invitationCopy';
import './rentalOffer.css';

const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

type Props = { propertyId: string; unitId: string | null; tenancyId: string | null; unitName?: string; propertyName?: string; onDirtyChange?: (dirty: boolean) => void };

type EmailRequestState = 'requested' | 'failed' | 'rateLimited' | null;

export function InvitationManager({ propertyId, unitId, tenancyId, unitName, propertyName, onDirtyChange }: Props) {
  const { t } = useI18n();
  const { it } = useInvitationCopy();
  const [invitations, setInvitations] = useState<InvitationRecord[]>([]);
  const [members, setMembers] = useState<TenantMember[]>([]);
  const [activeTenancies, setActiveTenancies] = useState<Array<{ id: string; status: string }>>([]);
  const [email, setEmail] = useState('');
  const [role, setRole] = useState<'tenant' | 'co_tenant'>('tenant');
  const [expiresInSeconds, setExpiresInSeconds] = useState(604800);
  const [sharedTenancyId, setSharedTenancyId] = useState('');
  const [offerMode, setOfferMode] = useState(false);
  const [rent, setRent] = useState('');
  const [currency, setCurrency] = useState('USD');
  const [deposit, setDeposit] = useState('');
  const [startsOn, setStartsOn] = useState('');
  const [endsOn, setEndsOn] = useState('');
  const [paymentNote, setPaymentNote] = useState('');
  const [additionalTerms, setAdditionalTerms] = useState('');
  const [ruleTitle, setRuleTitle] = useState('');
  const [ruleBody, setRuleBody] = useState('');
  const [ruleChangeSummary, setRuleChangeSummary] = useState('');
  const [offerError, setOfferError] = useState<InvitationLocalCopyKey | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(false);
  const [notice, setNotice] = useState<'created' | 'revoked' | 'removed' | 'ended' | 'copied' | null>(null);
  const [newLink, setNewLink] = useState<string | null>(null);
  const [newToken, setNewToken] = useState<string | null>(null);
  const [newEmail, setNewEmail] = useState('');
  const [newOffer, setNewOffer] = useState(false);
  const [emailRequest, setEmailRequest] = useState<EmailRequestState>(null);
  const [sendingEmail, setSendingEmail] = useState(false);
  const emailRequestInFlight = useRef<number | null>(null);
  const emailRequestSequence = useRef(0);
  const emailContextGeneration = useRef(0);
  const dirty = Boolean(email || role !== 'tenant' || expiresInSeconds !== 604800
    || (offerMode && [rent, deposit, startsOn, endsOn, paymentNote, additionalTerms, ruleTitle, ruleBody, ruleChangeSummary].some(Boolean)));
  useUnsavedChanges(dirty, onDirtyChange, false);

  const load = useCallback(async () => {
    setLoading(true);
    setError(false);
    try {
      const [inviteRows, tenancies] = await Promise.all([listInvitations(propertyId, unitId), listTenancies(propertyId, unitId)]);
      const effectiveTenancyId = tenancyId ?? (tenancies.length === 1 ? tenancies[0].id : null);
      const memberRows = await listMembers(effectiveTenancyId ? [effectiveTenancyId] : tenancies.map(row => row.id));
      setInvitations(inviteRows);
      setActiveTenancies(tenancies);
      setMembers(memberRows);
      setSharedTenancyId(current => tenancies.some(row => row.id === current) ? current : effectiveTenancyId ?? '');
    } catch {
      setError(true);
    } finally {
      setLoading(false);
    }
  }, [propertyId, unitId, tenancyId]);

  useEffect(() => {
    emailContextGeneration.current += 1;
    emailRequestSequence.current += 1;
    emailRequestInFlight.current = null;
    setInvitations([]);
    setMembers([]);
    setNewLink(null);
    setNewToken(null);
    setNewEmail('');
    setNewOffer(false);
    setEmailRequest(null);
    setSendingEmail(false);
    setNotice(null);
    setOfferError(null);
    void load();
  }, [load]);

  async function requestInvitationEmail(targetEmail: string, token: string) {
    if (!targetEmail || !token || emailRequestInFlight.current !== null) return;
    const generation = emailContextGeneration.current;
    const requestId = ++emailRequestSequence.current;
    emailRequestInFlight.current = requestId;
    setSendingEmail(true);
    setEmailRequest(null);
    try {
      await requestInvitationEmailCode(targetEmail, invitationCallbackURL(token));
      if (generation === emailContextGeneration.current && requestId === emailRequestSequence.current) {
        setEmailRequest('requested');
      }
    } catch (cause) {
      if (generation === emailContextGeneration.current && requestId === emailRequestSequence.current) {
        setEmailRequest(classifyAuthError(cause) === 'rateLimit' ? 'rateLimited' : 'failed');
      }
    } finally {
      if (emailRequestInFlight.current === requestId) {
        emailRequestInFlight.current = null;
        setSendingEmail(false);
      }
    }
  }

  async function create(event: FormEvent) {
    event.preventDefault();
    const invitedEmail = email.trim();
    if (!EMAIL_PATTERN.test(invitedEmail) || busy) { setError(true); return; }
    setBusy(true);
    setError(false);
    setNotice(null);
    try {
      const created = await createInvitation({
        propertyId,
        unitId,
        email: invitedEmail,
        role,
        expiresInSeconds,
        tenancyId: role === 'co_tenant' ? sharedTenancyId || null : null,
      });
      const link = invitationURL(created.token);
      setNewLink(link);
      setNewToken(created.token);
      setNewEmail(created.email || email.trim());
      setNewOffer(false);
      setEmail('');
      setNotice('created');
      setEmailRequest(null);
      await load();
      await requestInvitationEmail(created.email || email.trim(), created.token);
    } catch {
      setError(true);
    } finally {
      setBusy(false);
    }
  }

  async function createOffer(event: FormEvent) {
    event.preventDefault();
    const invitedEmail = email.trim();
    const trimmedTitle = ruleTitle.trim();
    const trimmedBody = ruleBody.trim();
    if (!EMAIL_PATTERN.test(invitedEmail) || busy) { setError(true); return; }
    if ((trimmedTitle === '') !== (trimmedBody === '')) {
      setOfferError('rental.rulePairRequired');
      return;
    }
    if (startsOn && endsOn && endsOn < startsOn) {
      setOfferError('rental.termsInvalid');
      return;
    }
    if ([rent, deposit].some(value => value.trim() !== '' && (!Number.isFinite(Number(value)) || Number(value) < 0))) {
      setOfferError('rental.termsInvalid');
      return;
    }
    if (!/^[A-Za-z]{3}$/.test(currency.trim())) {
      setOfferError('rental.termsInvalid');
      return;
    }
    setBusy(true);
    setError(false);
    setOfferError(null);
    setNotice(null);
    try {
      const created = await createRentalOffer({
        propertyId,
        unitId,
        email: invitedEmail,
        terms: {
          monthly_rent: rent.trim() || null,
          currency: currency.trim().toUpperCase(),
          deposit: deposit.trim() || null,
          starts_on: startsOn || null,
          ends_on: endsOn || null,
          payment_note: paymentNote.trim() || null,
          additional_terms: additionalTerms.trim() || null,
        },
        ruleTitle: trimmedTitle || null,
        ruleBody: trimmedBody || null,
        ruleChangeSummary: ruleChangeSummary.trim() || null,
        expiresInSeconds,
        role,
        tenancyId: role === 'co_tenant' ? sharedTenancyId || null : null,
      });
      setNewLink(invitationURL(created.token));
      setNewToken(created.token);
      const targetEmail = created.email || invitedEmail;
      setNewEmail(targetEmail);
      setNewOffer(true);
      setEmail('');
      setRent('');
      setDeposit('');
      setStartsOn('');
      setEndsOn('');
      setPaymentNote('');
      setAdditionalTerms('');
      setRuleTitle('');
      setRuleBody('');
      setRuleChangeSummary('');
      setNotice('created');
      setEmailRequest(null);
      await load();
      await requestInvitationEmail(targetEmail, created.token);
    } catch (cause) {
      const code = cause instanceof InvitationError ? cause.code : 'server';
      if (code === 'rulesRequired') setOfferError('rental.rulesRequired');
      else if (code === 'invalidTerms') setOfferError('rental.termsInvalid');
      else if (code === 'activeTenancyExists') setOfferError('rental.activeTenancyExists');
      else setError(true);
    } finally {
      setBusy(false);
    }
  }

  async function copyLink() {
    if (!newLink) return;
    try {
      await navigator.clipboard.writeText(newLink);
      setNotice('copied');
    } catch {
      // The readonly input remains selectable when clipboard permission is denied.
      setNotice(null);
    }
  }

  async function revoke(id: string) {
    setBusy(true);
    setError(false);
    try {
      await revokeInvitation(id);
      setNotice('revoked');
      await load();
    } catch { setError(true); } finally { setBusy(false); }
  }

  async function remove(id: string) {
    setBusy(true);
    setError(false);
    try {
      await removeMember(id);
      setNotice('removed');
      await load();
    } catch { setError(true); } finally { setBusy(false); }
  }

  async function end(id: string) {
    if (!window.confirm(t('invitation.endTenancy')) || busy) return;
    setBusy(true);
    setError(false);
    try {
      await endTenancy(id);
      setNotice('ended');
      await load();
    } catch { setError(true); } finally { setBusy(false); }
  }

  const statusLabel = (status: InvitationRecord['status'] | 'expired', expiresAt: string) => {
    if (status === 'pending' && new Date(expiresAt).getTime() <= Date.now()) return t('invitation.statusExpired');
    return t(status === 'pending' ? 'invitation.statusPending' : status === 'accepted' ? 'invitation.statusAccepted' : 'invitation.statusRevoked');
  };

  return <Card className="invitation-manager" data-unit-id={unitId}>
    <div className="invitation-manager__heading">
      <div><h2>{t('invitation.title')}</h2><p>{t('invitation.subtitle')}</p></div>
      <Badge tone="info">{t('home.roleLandlord')}</Badge>
    </div>

    <div className="invitation-mode-switch" role="group" aria-label={t('invitation.title')}>
      <Button type="button" variant={!offerMode ? 'primary' : 'secondary'} aria-pressed={!offerMode} disabled={busy} onClick={() => { setOfferMode(false); setOfferError(null); }}>{it('rental.modeStandard')}</Button>
      <Button type="button" variant={offerMode ? 'primary' : 'secondary'} aria-pressed={offerMode} disabled={busy} onClick={() => { setOfferMode(true); setError(false); }}>{it('rental.modeOffer')}</Button>
    </div>
    <p className="invitation-lease-help">{it(offerMode ? 'rental.modeOfferHint' : 'rental.modeStandardHint')}</p>

    <form className="invitation-form" onSubmit={offerMode ? createOffer : create}>
      <Field label={t('invitation.email')} type="email" value={email} onChange={event => setEmail(event.target.value)} placeholder={t('invitation.emailPlaceholder')} autoComplete="off" />
      <div className="invitation-form__row">
        <label>{t('invitation.role')}<select value={role} onChange={event => setRole(event.target.value as 'tenant' | 'co_tenant')}>
          <option value="tenant">{t('invitation.roleTenant')}</option>
          <option value="co_tenant">{t('invitation.roleCoTenant')}</option>
        </select><small className="invitation-field-help">{t('invitation.roleHelp')}</small></label>
        <label>{t('invitation.expires')}<select value={expiresInSeconds} onChange={event => setExpiresInSeconds(Number(event.target.value))}>
          <option value={604800}>{t('invitation.expiry7Days')}</option>
          <option value="2592000">{t('invitation.expiry30Days')}</option>
        </select><small className="invitation-field-help">{t('invitation.expiryHelp')}</small></label>
      </div>
      {offerMode && <>
        <p className="invitation-lease-help">{it('rental.offerHint')}</p>
        <div className="invitation-form__row">
          <Field label={it('rental.monthlyRent')} type="number" min="0" step="0.01" inputMode="decimal" value={rent} onChange={event => setRent(event.target.value)} />
          <Field label={it('rental.currency')} value={currency} maxLength={3} autoCapitalize="characters" onChange={event => setCurrency(event.target.value.toUpperCase())} />
          <Field label={it('rental.deposit')} type="number" min="0" step="0.01" inputMode="decimal" value={deposit} onChange={event => setDeposit(event.target.value)} />
          <Field label={it('rental.startsOn')} type="date" value={startsOn} onChange={event => setStartsOn(event.target.value)} />
          <Field label={it('rental.endsOn')} type="date" value={endsOn} onChange={event => setEndsOn(event.target.value)} />
        </div>
        <label>{it('rental.paymentNote')}<textarea className="rental-offer__textarea" rows={2} maxLength={2000} value={paymentNote} onChange={event => setPaymentNote(event.target.value)} /></label>
        <label>{it('rental.additionalTerms')}<textarea className="rental-offer__textarea" rows={3} maxLength={10000} value={additionalTerms} onChange={event => setAdditionalTerms(event.target.value)} /></label>
        <div className="rental-offer__rules">
          <strong>{it('rental.houseRules')}</strong>
          <small className="invitation-field-help">{it('rental.ruleHint')}</small>
          <Field label={it('rental.ruleTitle')} value={ruleTitle} maxLength={160} onChange={event => setRuleTitle(event.target.value)} />
          <label>{it('rental.ruleBody')}<textarea className="rental-offer__textarea" rows={6} maxLength={50000} value={ruleBody} onChange={event => setRuleBody(event.target.value)} /></label>
          <Field label={it('rental.ruleChangeSummary')} value={ruleChangeSummary} maxLength={1000} onChange={event => setRuleChangeSummary(event.target.value)} />
        </div>
      </>}
      {role === 'co_tenant' && activeTenancies.length > 0 && <label>{t('invitation.membersTitle')}<select value={sharedTenancyId} onChange={event => setSharedTenancyId(event.target.value)}>
        {activeTenancies.map(tenancy => <option key={tenancy.id} value={tenancy.id}>{`${t('invitation.displayLeaseWithUnit', { unit: unitName || propertyName || t('invitation.displayTenantFallback') })} · ${tenancy.id.slice(0, 8)}`}</option>)}
      </select></label>}
      {offerError && <div className="form-error" role="alert">{it(offerError)}</div>}
      <Button type="submit" disabled={busy || loading}>{busy ? (offerMode ? it('rental.creatingOffer') : t('invitation.creating')) : (offerMode ? it('rental.createOffer') : t('invitation.sendEmail'))}</Button>
    </form>

    {newLink && <div className="invitation-new-link">
      <p role="status">{newOffer ? it('rental.offerCreated') : t('invitation.created')}</p>
      {sendingEmail && <p role="status" className="invitation-email-status">{t('invitation.sendingEmail')}</p>}
      {!sendingEmail && emailRequest === 'requested' && <p role="status" className="form-success invitation-email-status">{t('invitation.emailRequested')}</p>}
      {!sendingEmail && emailRequest === 'failed' && <p role="alert" className="form-error invitation-email-status">{t('invitation.emailFailed')}</p>}
      {!sendingEmail && emailRequest === 'rateLimited' && <p role="alert" className="form-error invitation-email-status">{t('invitation.emailRateLimited')}</p>}
      {!sendingEmail && emailRequest && <p className="invitation-manual-help">{t('invitation.emailDeliveryHelp')}</p>}
      <input aria-label={t('invitation.copyLink')} readOnly value={newLink} onFocus={event => event.target.select()} />
      <div className="invitation-new-link__actions">
        <Button variant="primary" onClick={() => void requestInvitationEmail(newEmail, newToken!)} disabled={sendingEmail || busy}>
          {sendingEmail ? t('invitation.sendingEmail') : t(emailRequest ? 'invitation.resendEmail' : 'invitation.sendEmail')}
        </Button>
        <Button variant="secondary" onClick={copyLink}>{t('invitation.copyToSend')}</Button>
      </div>
      <p className="invitation-manual-help">{t('invitation.manualLinkHelp')}</p>
    </div>}
    {notice && <p className="form-success" role="status">{t(notice === 'created' ? 'invitation.created' : notice === 'revoked' ? 'invitation.revoked' : notice === 'removed' ? 'invitation.memberRemoved' : notice === 'ended' ? 'invitation.tenancyEnded' : 'invitation.copied')}</p>}
    {error && <div className="form-error" role="alert">{t('invitation.actionError')}</div>}

    <section className="invitation-section">
      <h3>{t('invitation.membersTitle')}</h3>
      {loading ? <p>{t('common.loading')}</p> : activeTenancies.length === 0 ? <p className="invitation-empty">{t('invitation.noMembers')}</p> : <div className="invitation-tenancy-list">
        {activeTenancies.map(tenancy => {
          const tenancyMembers = members.filter(member => member.tenancy_id === tenancy.id);
          return <div className="invitation-tenancy" key={tenancy.id} data-tenancy-id={tenancy.id}>
            <div className="invitation-tenancy__heading">
              <strong>{unitName || propertyName || t('invitation.displayLease')}{` · ${t('invitation.displayLease')}`}</strong>
              <Button variant="secondary" disabled={busy} onClick={() => end(tenancy.id)}>{t('invitation.endTenancy')}</Button>
            </div>
            {tenancyMembers.length === 0 ? <p className="invitation-empty">{t('invitation.noMembers')}</p> : tenancyMembers.map(member => <div className="invitation-row" key={member.id} data-member-id={member.id}>
              <div><strong>{member.profile?.display_name?.trim() || t(member.role === 'co_tenant' ? 'invitation.roleCoTenant' : 'invitation.displayTenantFallback')}</strong><small>{t(member.role === 'co_tenant' ? 'invitation.roleCoTenant' : 'invitation.roleTenant')} · {member.user_id.slice(0, 8)}</small></div>
              <Button variant="ghost" disabled={busy} onClick={() => remove(member.id)}>{t('invitation.removeMember')}</Button>
            </div>)}
          </div>;
        })}
      </div>}
    </section>

    <section className="invitation-section">
      <h3>{t('invitation.historyTitle')}</h3>
      {loading ? <p>{t('common.loading')}</p> : invitations.length === 0 ? <p className="invitation-empty">{t('invitation.empty')}</p> : <div className="invitation-list">
        {invitations.map(invite => <div className="invitation-row" key={invite.id} data-invitation-id={invite.id}>
          <div><strong>{invite.email}</strong><small>{t(invite.role === 'co_tenant' ? 'invitation.roleCoTenant' : 'invitation.roleTenant')} · {statusLabel(invite.status, invite.expires_at)}</small></div>
          {invite.status === 'pending' && new Date(invite.expires_at).getTime() > Date.now() && <Button variant="ghost" disabled={busy} onClick={() => revoke(invite.id)}>{t('invitation.revoke')}</Button>}
        </div>)}
      </div>}
    </section>
  </Card>;
}
