import { useCallback, useEffect, useMemo, useRef, useState, type FormEvent } from 'react';
import type { Session } from '@supabase/supabase-js';
import { Button, Card, StatePanel } from '../../components/ui';
import {
  allowedApplicationTransitions,
  createInvitationForApplication,
  getApplicationReview,
  listListingApplications,
  listListingMetrics,
  listManagedListings,
  transitionApplication,
  upsertApplicationReview,
  type ApplicationRecord,
  type ApplicationReview,
  type ApplicationStatus,
  type ListingMetrics,
  type ListingRecord,
} from '../../data/marketplace';
import {
  createRentalOfferForApplication,
  invitationURL,
  InvitationError,
  type CreatedApplicationRentalOffer,
} from '../../data/invitations';
import { useI18n } from '../../lib/i18n';
import { useMarketCopy, type MarketCopyKey } from './marketCopy';
import {
  ApplicationAnswersCard,
  applicationStatusKey,
  CopyLink,
  DisclosurePanel,
  formatMarketDate,
  MarketError,
  MessagesPanel,
  StatusBadge,
} from './marketplaceUi';
import { StatusTimeline } from './ApplicationFlow';
import { LandlordInquiries } from './MarketInquiries';
import './marketplace.css';

const APPLICATION_STATUSES: ApplicationStatus[] = ['new', 'reviewing', 'shortlisted', 'accepted', 'rejected', 'withdrawn'];

function isValidIsoDate(value: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const date = new Date(`${value}T00:00:00.000Z`);
  return !Number.isNaN(date.getTime()) && date.toISOString().slice(0, 10) === value;
}

export type LandlordWorkspaceProps = {
  session: Session;
  initialListingId?: string | null;
  onCreateListing?: () => void;
  onOpenPublicListing?: (listingId: string) => void;
};

export function LandlordWorkspace({ session, initialListingId = null, onCreateListing, onOpenPublicListing }: LandlordWorkspaceProps) {
  const t = useMarketCopy();
  const { language } = useI18n();
  const [listings, setListings] = useState<ListingRecord[]>([]);
  const [listingsLoading, setListingsLoading] = useState(true);
  const [listingsError, setListingsError] = useState<unknown>(null);
  const [listingId, setListingId] = useState(initialListingId ?? '');
  const [applications, setApplications] = useState<ApplicationRecord[]>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<unknown>(null);
  const [statusFilter, setStatusFilter] = useState<ApplicationStatus | 'all'>('all');
  const [query, setQuery] = useState('');
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [metrics, setMetrics] = useState<ListingMetrics | null>(null);
  const [workspaceTab, setWorkspaceTab] = useState<'applications' | 'inquiries'>('applications');

  const loadListings = useCallback(async () => {
    setListingsLoading(true);
    setListingsError(null);
    try {
      const rows = await listManagedListings();
      setListings(rows);
      setListingId(current => current && rows.some(row => row.id === current) ? current : initialListingId && rows.some(row => row.id === initialListingId) ? initialListingId : rows[0]?.id ?? '');
    } catch (cause) { setListingsError(cause); }
    finally { setListingsLoading(false); }
  }, [initialListingId]);

  useEffect(() => { void loadListings(); }, [loadListings]);

  const loadApplications = useCallback(async (silent = false) => {
    if (!listingId) { setApplications([]); return; }
    if (!silent) setLoading(true);
    setError(null);
    try {
      const [rows, metricRow] = await Promise.all([listListingApplications(listingId), listListingMetrics(listingId)]);
      setApplications(rows);
      setMetrics(metricRow);
      setSelectedId(current => current && rows.some(row => row.id === current) ? current : rows[0]?.id ?? null);
    } catch (cause) { setError(cause); }
    finally { if (!silent) setLoading(false); }
  }, [listingId]);

  useEffect(() => {
    if (workspaceTab === 'applications') void loadApplications();
  }, [loadApplications, workspaceTab]);

  const filtered = useMemo(() => applications.filter(application => {
    if (statusFilter !== 'all' && application.status !== statusFilter) return false;
    const q = query.trim().toLowerCase();
    if (!q) return true;
    return application.id.toLowerCase().includes(q) || application.applicant_id.toLowerCase().includes(q)
      || JSON.stringify(application.answers).toLowerCase().includes(q);
  }), [applications, statusFilter, query]);
  const selected = applications.find(application => application.id === selectedId) ?? null;
  const selectedListing = listings.find(listing => listing.id === listingId) ?? null;

  function updateApplication(next: ApplicationRecord) {
    setApplications(current => current.map(row => row.id === next.id ? next : row));
  }

  return <main className="market-shell landlord-workspace">
    <header className="market-section-heading">
      <div><span className="market-eyebrow">AIRCNC · LANDLORD</span><h1>{t('market.landlordWorkspace')}</h1><p>{t('market.landlordWorkspaceSubtitle')}</p></div>
      <div className="market-actions">
        {onCreateListing && <Button variant="secondary" onClick={onCreateListing}>{t('market.listingManager')}</Button>}
        <Button variant="ghost" data-testid="landlord-workspace-reload" onClick={() => {
        void loadListings();
        if (workspaceTab === 'applications') void loadApplications();
      }}>{t('market.reload')}</Button>
      </div>
    </header>

    <div className="market-workspace-tabs" role="tablist" aria-label={t('market.workspaceSections')}>
      <button type="button" role="tab" aria-selected={workspaceTab === 'applications'} className={workspaceTab === 'applications' ? 'is-active' : ''} onClick={() => setWorkspaceTab('applications')}>{t('market.applicationsTab')}</button>
      <button type="button" role="tab" aria-selected={workspaceTab === 'inquiries'} className={workspaceTab === 'inquiries' ? 'is-active' : ''} onClick={() => setWorkspaceTab('inquiries')} data-testid="landlord-inquiries-tab">{t('market.inquiriesTab')}</button>
    </div>

    {workspaceTab === 'inquiries' ? <LandlordInquiries session={session} /> : listingsLoading ? <p role="status">{t('market.loadingWorkspace')}</p> : listingsError ? <MarketError error={listingsError} onRetry={() => void loadListings()} /> : listings.length === 0 ? <StatePanel icon="home" title={t('market.noManagedListings')} body={t('market.listingManagerSubtitle')} action={onCreateListing ? <Button onClick={onCreateListing}>{t('market.listingManager')}</Button> : undefined} /> : <>
      <Card className="market-workspace-toolbar">
        <label>{t('market.selectListing')}<select value={listingId} onChange={event => { setListingId(event.target.value); setSelectedId(null); }}>
          {listings.map(listing => <option key={listing.id} value={listing.id}>{listing.title || listing.id.slice(0, 8)} · {t(`market.status${listing.status[0].toUpperCase()}${listing.status.slice(1)}` as Parameters<typeof t>[0])}</option>)}
        </select></label>
        <label>{t('market.status')}<select value={statusFilter} onChange={event => setStatusFilter(event.target.value as ApplicationStatus | 'all')}>
          <option value="all">{t('market.allStatuses')}</option>
          {APPLICATION_STATUSES.map(status => <option key={status} value={status}>{t(applicationStatusKey(status))}</option>)}
        </select></label>
        <label>{t('market.search')}<input value={query} maxLength={100} placeholder={t('market.answers')} onChange={event => setQuery(event.target.value)} /></label>
        {selectedListing && onOpenPublicListing && <Button variant="secondary" onClick={() => onOpenPublicListing(selectedListing.id)}>{t('market.viewListing')}</Button>}
      </Card>

      {metrics && <section className="market-metrics" aria-label={t('market.metrics')}>
        {([
          ['impressions', 'market.impressions'], ['detail_views', 'market.detailViews'],
          ['applications', 'market.applicationsCount'], ['shortlisted', 'market.shortlistedCount'],
          ['accepted', 'market.acceptedCount'], ['invitations', 'market.invitationsCount'],
        ] as const).map(([key, label]) => <Card key={key}><strong>{metrics[key]}</strong><span>{t(label)}</span></Card>)}
      </section>}

      {error ? <MarketError error={error} onRetry={() => void loadApplications()} /> : loading ? <p role="status">{t('market.loadingWorkspace')}</p> : filtered.length === 0 ? <StatePanel icon="message" title={t('market.allStatuses')} body={t('market.noApplications')} /> : <div className="market-workspace-grid">
        <aside className="market-application-list" aria-label={t('market.myApplications')}>
          {filtered.map(application => <button
            type="button"
            key={application.id}
            className={`market-application-list-item ${application.id === selectedId ? 'is-selected' : ''}`}
            aria-pressed={application.id === selectedId}
            onClick={() => setSelectedId(application.id)}
          >
            <span><strong>{t('market.applicant')} {application.applicant_id.slice(0, 8)}</strong><small>{t('market.submitted', { date: formatMarketDate(application.submitted_at, language, true) })}</small></span>
            <StatusBadge status={application.status} />
          </button>)}
        </aside>
        <section className="market-application-detail">
          {selected ? <LandlordApplicationDetail
            key={selected.id}
            application={selected}
            listing={selectedListing}
            session={session}
            onChanged={updateApplication}
            onAfterOffer={() => loadApplications(true)}
          /> : <p>{t('market.noApplications')}</p>}
        </section>
      </div>}
    </>}
  </main>;
}

function LandlordApplicationDetail({ application, listing, session, onChanged, onAfterOffer }: {
  application: ApplicationRecord;
  listing: ListingRecord | null;
  session: Session;
  onChanged: (application: ApplicationRecord) => void;
  onAfterOffer: () => Promise<void>;
}) {
  const t = useMarketCopy();
  const [error, setError] = useState<unknown>(null);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState('');
  const [review, setReview] = useState<ApplicationReview | null>(null);
  const [note, setNote] = useState('');
  const [rating, setRating] = useState('');
  const [inviteEmail, setInviteEmail] = useState('');
  const [inviteRole, setInviteRole] = useState<'tenant' | 'co_tenant'>('tenant');
  const [inviteUrl, setInviteUrl] = useState('');
  const [inviteBusy, setInviteBusy] = useState(false);
  const inviteInFlight = useRef(false);
  const [offerRent, setOfferRent] = useState(listing?.rent_amount != null ? String(listing.rent_amount) : '');
  const [offerCurrency, setOfferCurrency] = useState(listing?.rent_currency || 'USD');
  const [offerDeposit, setOfferDeposit] = useState('');
  const [offerStartsOn, setOfferStartsOn] = useState(listing?.available_from ?? '');
  const [offerEndsOn, setOfferEndsOn] = useState('');
  const [offerPaymentNote, setOfferPaymentNote] = useState('');
  const [offerAdditionalTerms, setOfferAdditionalTerms] = useState('');
  const [offerRuleTitle, setOfferRuleTitle] = useState('');
  const [offerRuleBody, setOfferRuleBody] = useState('');
  const [offerRuleSummary, setOfferRuleSummary] = useState('');
  const [offerBusy, setOfferBusy] = useState(false);
  const [offerErrorKey, setOfferErrorKey] = useState<MarketCopyKey | null>(null);
  const [offerResult, setOfferResult] = useState<CreatedApplicationRentalOffer | null>(null);
  const offerInFlight = useRef(false);
  const allowed = allowedApplicationTransitions(application.status, 'landlord');
  const canInvite = ['new', 'reviewing', 'shortlisted'].includes(application.status);

  useEffect(() => {
    let active = true;
    setReview(null);
    setNote('');
    setRating('');
    setInviteUrl('');
    setInviteEmail('');
    setOfferResult(null);
    setOfferErrorKey(null);
    setError(null);
    setNotice('');
    void getApplicationReview(application.id).then(row => {
      if (!active) return;
      setReview(row);
      setNote(row?.note ?? '');
      setRating(row?.rating ? String(row.rating) : '');
    }).catch(cause => { if (active) setError(cause); });
    return () => { active = false; };
  }, [application.id]);

  async function transition(to: ApplicationStatus) {
    setBusy(true);
    setError(null);
    setNotice('');
    try {
      onChanged(await transitionApplication(application.id, to));
      if (to === 'rejected' || to === 'withdrawn') {
        setInviteUrl('');
        setOfferResult(null);
        setNotice(t('market.offersRevokedOnClose'));
        await onAfterOffer();
      }
    }
    catch (cause) { setError(cause); }
    finally { setBusy(false); }
  }

  async function saveReview(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError(null);
    setNotice('');
    try {
      const saved = await upsertApplicationReview(application.id, note, rating ? Number(rating) : null);
      setReview(saved);
      setNotice(t('market.reviewSaved'));
    } catch (cause) { setError(cause); }
    finally { setBusy(false); }
  }

  async function createInvitation(event: FormEvent) {
    event.preventDefault();
    if (inviteInFlight.current) return;
    inviteInFlight.current = true;
    setInviteBusy(true);
    setError(null);
    setInviteUrl('');
    try {
      const invitation = await createInvitationForApplication({ applicationId: application.id, email: inviteEmail, role: inviteRole });
      const url = `${window.location.origin}${window.location.pathname}#/invite?token=${encodeURIComponent(invitation.token)}`;
      setInviteUrl(url);
      setNotice(t('market.inviteCreated'));
    } catch (cause) { setError(cause); }
    finally { inviteInFlight.current = false; setInviteBusy(false); }
  }

  async function createOffer(event: FormEvent) {
    event.preventDefault();
    if (offerInFlight.current) return;
    const rent = Number(offerRent);
    const deposit = offerDeposit.trim() === '' ? null : Number(offerDeposit);
    const title = offerRuleTitle.trim();
    const body = offerRuleBody.trim();
    const summary = offerRuleSummary.trim();
    setOfferErrorKey(null);
    if (!Number.isFinite(rent) || rent <= 0 || rent > 100000000
      || (deposit != null && (!Number.isFinite(deposit) || deposit < 0 || deposit > 100000000))) {
      setOfferErrorKey('market.offerValidation');
      return;
    }
    if (!/^[A-Za-z]{3}$/.test(offerCurrency.trim())) {
      setOfferErrorKey('market.offerInvalidTerms');
      return;
    }
    if ((offerStartsOn && !isValidIsoDate(offerStartsOn)) || (offerEndsOn && !isValidIsoDate(offerEndsOn))
      || (offerStartsOn && offerEndsOn && offerEndsOn < offerStartsOn)) {
      setOfferErrorKey('market.offerDateInvalid');
      return;
    }
    if ((title || body) && (!title || !body)) {
      setOfferErrorKey('market.offerRulePair');
      return;
    }

    offerInFlight.current = true;
    setOfferBusy(true);
    setOfferResult(null);
    setError(null);
    setNotice('');
    try {
      const created = await createRentalOfferForApplication({
        applicationId: application.id,
        terms: {
          monthly_rent: offerRent.trim(),
          currency: offerCurrency.trim().toUpperCase(),
          deposit: offerDeposit.trim() || null,
          starts_on: offerStartsOn || null,
          ends_on: offerEndsOn || null,
          payment_note: offerPaymentNote.trim() || null,
          additional_terms: offerAdditionalTerms.trim() || null,
        },
        ruleTitle: title || null,
        ruleBody: body || null,
        ruleChangeSummary: summary || '',
        expiresInSeconds: 604800,
        role: 'tenant',
        tenancyId: null,
      });
      setOfferResult(created);
      await onAfterOffer();
    } catch (cause) {
      const code = cause instanceof InvitationError ? cause.code : 'server';
      if (code === 'rulesRequired') setOfferErrorKey('market.offerRulesRequired');
      else if (code === 'invalidTerms') setOfferErrorKey('market.offerInvalidTerms');
      else if (code === 'applicationClosed') setOfferErrorKey('market.offerApplicationClosed');
      else if (code === 'applicationAlreadyAccepted') setOfferErrorKey('market.offerAlreadyAccepted');
      else if (code === 'applicantEmailUnavailable') setOfferErrorKey('market.offerApplicantEmailUnavailable');
      else if (code === 'authentication') setOfferErrorKey('market.errorAuth');
      else if (code === 'network') setOfferErrorKey('market.errorNetwork');
      else setOfferErrorKey('market.offerError');
    } finally {
      offerInFlight.current = false;
      setOfferBusy(false);
    }
  }

  return <>
    <Card className="market-application-detail__header">
      <div><h2>{t('market.applicant')} {application.applicant_id.slice(0, 8)}</h2><p>{t('market.submitted', { date: formatMarketDate(application.submitted_at, useI18n().language, true) })}</p><code>{application.id}</code></div>
      <StatusBadge status={application.status} />
    </Card>
    {error != null && <MarketError compact error={error} />}
    {notice && <p className="form-success" role="status">{notice}</p>}

    <ApplicationAnswersCard application={application} />

    <Card className="market-subsection">
      <h3>{t('market.status')}</h3>
      {application.status === 'accepted' && <p className="market-help">{t('market.acceptedHint')}</p>}
      {allowed.length === 0 ? <p className="market-muted">{t('market.statusUnavailable')}</p> : <div className="market-actions">
        {allowed.map(status => <Button key={status} variant={status === 'shortlisted' ? 'primary' : 'secondary'} disabled={busy} onClick={() => void transition(status)}>{t(applicationStatusKey(status))}</Button>)}
      </div>}
    </Card>

    <Card className="market-subsection">
      <h3>{t('market.privateReview')}</h3>
      <form onSubmit={saveReview} className="market-review-form">
        <label>{t('market.privateNote')}<textarea rows={4} maxLength={4000} value={note} onChange={event => setNote(event.target.value)} /></label>
        <label>{t('market.rating')}<select value={rating} onChange={event => setRating(event.target.value)}>
          <option value="">{t('market.ratingPlaceholder')}</option>
          {[1, 2, 3, 4, 5].map(value => <option key={value} value={value}>{value}</option>)}
        </select></label>
        <Button type="submit" disabled={busy}>{t('market.saveReview')}</Button>
        {review?.updated_at && <small>{formatMarketDate(review.updated_at, useI18n().language, true)}</small>}
      </form>
    </Card>

    <Card><MessagesPanel applicationId={application.id} viewerId={session.user.id} viewerRole="landlord" status={application.status} /></Card>
    <Card><DisclosurePanel applicationId={application.id} role="landlord" status={application.status} onVisibleEmail={email => setInviteEmail(current => current && current !== email ? current : email ?? '')} /></Card>
    <Card><StatusTimeline key={`${application.id}:${application.status}:${application.last_status_at}`} applicationId={application.id} /></Card>

    {canInvite && <Card className="market-subsection market-offer-card">
      <h3>{t('market.offerTitle')}</h3>
      <form onSubmit={createOffer} className="market-invite-form" noValidate>
        <p className="market-help">{t('market.offerHint')}</p>
        <div className="market-form-grid">
          <label>{t('market.offerMonthlyRent')}<input type="number" required min="0.01" step="0.01" value={offerRent} onChange={event => setOfferRent(event.target.value)} /></label>
          <label>{t('market.currency')}<input required maxLength={3} pattern="[A-Za-z]{3}" value={offerCurrency} onChange={event => setOfferCurrency(event.target.value.toUpperCase())} /></label>
          <label>{t('market.offerDeposit')}<input type="number" min="0" step="0.01" value={offerDeposit} onChange={event => setOfferDeposit(event.target.value)} /></label>
          <label>{t('market.offerStartsOn')}<input type="date" value={offerStartsOn} onChange={event => setOfferStartsOn(event.target.value)} /></label>
          <label>{t('market.offerEndsOn')}<input type="date" value={offerEndsOn} onChange={event => setOfferEndsOn(event.target.value)} /></label>
        </div>
        <label>{t('market.offerPaymentNote')}<textarea rows={2} maxLength={2000} value={offerPaymentNote} onChange={event => setOfferPaymentNote(event.target.value)} /></label>
        <label>{t('market.offerAdditionalTerms')}<textarea rows={3} maxLength={10000} value={offerAdditionalTerms} onChange={event => setOfferAdditionalTerms(event.target.value)} /></label>
        <div className="market-offer-rules">
          <p className="market-help">{t('market.offerRulesHint')}</p>
          <label>{t('market.offerRuleTitle')}<input maxLength={160} value={offerRuleTitle} onChange={event => setOfferRuleTitle(event.target.value)} /></label>
          <label>{t('market.offerRuleBody')}<textarea rows={5} maxLength={50000} value={offerRuleBody} onChange={event => setOfferRuleBody(event.target.value)} /></label>
          <label>{t('market.offerRuleChangeSummary')}<input maxLength={1000} value={offerRuleSummary} onChange={event => setOfferRuleSummary(event.target.value)} /></label>
        </div>
        {offerErrorKey && <div className="market-error market-error--compact" role="alert"><p>{t(offerErrorKey)}</p></div>}
        <Button type="submit" disabled={offerBusy}>{offerBusy ? t('market.offerCreating') : t('market.offerCreate')}</Button>
      </form>
      {offerResult && <div className="market-invite-result market-offer-result">
        <p className="form-success" role="status">{t('market.offerCreated')}</p>
        <p role="alert">{t('market.invitationTokenWarning')}</p>
        <CopyLink value={invitationURL(offerResult.token)} label={t('market.invitationLinkLabel')} />
        <dl className="market-offer-hashes">
          <div><dt>{t('market.offerTermsHash')}</dt><dd><code>{offerResult.terms_hash}</code></dd></div>
          <div><dt>{t('market.offerRulesHash')}</dt><dd><code>{offerResult.rules_hash || t('market.offerNoRulesHash')}</code></dd></div>
        </dl>
      </div>}
    </Card>}

    <Card className="market-subsection">
      <h3>{t('market.invite')}</h3>
      {!canInvite ? <p className="market-muted">{t(application.status === 'accepted' ? 'market.acceptedInvitationClosed' : 'market.invitationClosed')}</p> : <form onSubmit={createInvitation} className="market-invite-form">
        <p className="market-help">{t('market.invitationEmailPrefillHelp')}</p>
        <label>{t('market.inviteEmail')}<input type="email" required maxLength={254} value={inviteEmail} onChange={event => setInviteEmail(event.target.value)} /></label>
        <label>{t('market.inviteRole')}<select value={inviteRole} onChange={event => setInviteRole(event.target.value as 'tenant' | 'co_tenant')}>
          <option value="tenant">{t('market.inviteTenant')}</option>
          <option value="co_tenant">{t('market.inviteCoTenant')}</option>
        </select></label>
        <Button type="submit" disabled={inviteBusy}>{inviteBusy ? t('market.inviteCreating') : t('market.invite')}</Button>
      </form>}
      {inviteUrl && <div className="market-invite-result">
        <p role="alert">{t('market.invitationTokenWarning')}</p>
        <CopyLink value={inviteUrl} label={t('market.invitationLinkLabel')} />
      </div>}
    </Card>
  </>;
}
