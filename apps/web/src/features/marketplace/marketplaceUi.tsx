import { useCallback, useEffect, useRef, useState, type FormEvent, type ReactNode } from 'react';
import type { Session } from '@supabase/supabase-js';
import { Button, Badge, Card } from '../../components/ui';
import {
  canMessageApplication,
  canShareDisclosure,
  downloadMarketPhoto,
  getApplicationDisclosure,
  listApplicationMessages,
  MarketplaceError,
  newClientId,
  sendApplicationMessage,
  shareApplicationDisclosure,
  withdrawApplicationDisclosure,
  visibleDisclosure,
  type ApplicationAnswers,
  type ApplicationDisclosure,
  type ApplicationField,
  type ApplicationForm,
  type ApplicationMessage,
  type ApplicationStatus,
  type DisclosureField,
  type MarketListing,
  type ListingStatus,
} from '../../data/marketplace';
import { useMarketCopy, type MarketCopyKey } from './marketCopy';
import { useI18n } from '../../lib/i18n';

export function listingStatusKey(status: ListingStatus): MarketCopyKey {
  return `market.status${status[0].toUpperCase()}${status.slice(1)}` as MarketCopyKey;
}

export function applicationStatusKey(status: ApplicationStatus): MarketCopyKey {
  if (status === 'accepted') return 'market.accepted';
  const suffix = status === 'new' ? 'New' : status[0].toUpperCase() + status.slice(1);
  return `market.application${suffix}` as MarketCopyKey;
}

export function StatusBadge({ status, kind = 'application' }: { status: ApplicationStatus | ListingStatus; kind?: 'application' | 'listing' }) {
  const t = useMarketCopy();
  const key = kind === 'application' ? applicationStatusKey(status as ApplicationStatus) : listingStatusKey(status as ListingStatus);
  const tone = status === 'published' || status === 'shortlisted' || status === 'accepted' ? 'success'
    : status === 'rejected' || status === 'closed' ? 'danger'
      : status === 'reviewing' || status === 'rented' ? 'info'
        : status === 'withdrawn' || status === 'paused' ? 'warning' : 'neutral';
  return <Badge tone={tone}>{t(key)}</Badge>;
}

export function formatMoney(listing: Pick<MarketListing, 'rent_amount' | 'rent_currency'>, language: string): string {
  const amount = Number(listing.rent_amount);
  if (!Number.isFinite(amount)) return '';
  try {
    return new Intl.NumberFormat(language === 'zh-Hans' ? 'zh-CN' : 'en-US', {
      style: 'currency', currency: /^[A-Z]{3}$/.test(listing.rent_currency) ? listing.rent_currency : 'USD',
      maximumFractionDigits: 0,
    }).format(amount);
  } catch {
    return `${amount.toLocaleString()} ${listing.rent_currency}`;
  }
}

export function formatMarketDate(value: string | null | undefined, language: string, withTime = false): string {
  if (!value) return '';
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return value.slice(0, 10);
  return new Intl.DateTimeFormat(language === 'zh-Hans' ? 'zh-CN' : 'en-US', {
    year: 'numeric', month: 'short', day: 'numeric', ...(withTime ? { hour: 'numeric', minute: '2-digit' } : {}),
  }).format(date);
}

export function marketErrorKey(error: unknown): MarketCopyKey {
  const code = error instanceof MarketplaceError ? error.code : '';
  if (code === 'authentication_required' || code === 'authentication_and_client_message_id_required') return 'market.errorAuth';
  if (code === 'network') return 'market.errorNetwork';
  if (code === 'listing_not_available' || code === 'active_tenancy_already_exists') return 'market.errorInquiryListingUnavailable';
  if (code === 'landlord_cannot_inquire_about_own_listing') return 'market.errorInquiryOwnListing';
  if (code === 'market_inquiry_closed') return 'market.errorInquiryClosed';
  if (code === 'market inquiry not found or access denied') return 'market.errorInquiryAccess';
  if (code === 'client_message_id_reused_with_different_content') return 'market.errorInquiryDuplicate';
  if (code === 'invalid message body') return 'market.inquiryBodyInvalid';
  if (code === 'required field missing' || code === 'invalid_application_answers') return 'market.errorAnswers';
  if (code === 'application_closed_for_messages') return 'market.errorClosedMessages';
  if (code === 'application_closed_for_disclosure') return 'market.errorClosedDisclosure';
  if (code === 'client_submission_id_reused_for_another_application') return 'market.errorDuplicateClient';
  if (code === 'listing_revision_conflict') return 'market.revisionConflict';
  if (code === 'draft_listing_has_dependencies') return 'market.errorDeleteDependencies';
  if (code === 'only draft listings can be deleted') return 'market.errorDeleteNotDraft';
  if (code.includes('title_and_rent_required')) return 'market.errorTitleRequired';
  if (code.includes('invalid listing status transition') || code.includes('only draft or paused') || code.includes('invalid_application_status_transition')) return 'market.errorConflict';
  return 'market.errorGeneric';
}

export function MarketError({ error, onRetry, compact = false }: { error: unknown; onRetry?: () => void; compact?: boolean }) {
  const t = useMarketCopy();
  return <div className={`market-error ${compact ? 'market-error--compact' : ''}`} role="alert">
    <p>{t(marketErrorKey(error))}</p>
    {onRetry && <Button type="button" variant="secondary" onClick={onRetry}>{t('market.retry')}</Button>}
  </div>;
}

export function MarketPhotoImage({ publicPath, caption, session, eager = false, className = '' }: {
  publicPath: string | null | undefined;
  caption: string;
  session: Session | null;
  eager?: boolean;
  className?: string;
}) {
  const t = useMarketCopy();
  const containerRef = useRef<HTMLSpanElement>(null);
  const [inView, setInView] = useState(eager);
  const [url, setUrl] = useState<string | null>(null);
  const [failed, setFailed] = useState(false);

  useEffect(() => {
    if (eager || inView) return;
    const node = containerRef.current;
    if (!node || typeof IntersectionObserver === 'undefined') { setInView(true); return; }
    const observer = new IntersectionObserver(entries => {
      if (entries.some(entry => entry.isIntersecting)) { setInView(true); observer.disconnect(); }
    }, { rootMargin: '240px' });
    observer.observe(node);
    return () => observer.disconnect();
  }, [eager, inView]);

  useEffect(() => {
    if (!publicPath || !inView) return;
    let active = true;
    let objectUrl: string | null = null;
    const controller = new AbortController();
    setFailed(false);
    void downloadMarketPhoto(publicPath, session, controller.signal).then(blob => {
      if (!active) return;
      objectUrl = URL.createObjectURL(blob);
      setUrl(objectUrl);
    }).catch(() => { if (active && !controller.signal.aborted) setFailed(true); });
    return () => {
      active = false;
      controller.abort();
      if (objectUrl) URL.revokeObjectURL(objectUrl);
    };
  }, [publicPath, inView, session?.access_token]);

  if (!publicPath) return <span ref={containerRef} className={`market-photo-placeholder ${className}`} role="img" aria-label={t('market.noPhoto')}>
    <span aria-hidden="true">⌂</span><small>{t('market.noPhoto')}</small>
  </span>;
  if (failed) return <span ref={containerRef} className={`market-photo-placeholder market-photo-placeholder--error ${className}`} role="img" aria-label={t('market.photoUnavailable')}>
    <span aria-hidden="true">!</span><small>{t('market.photoUnavailable')}</small>
  </span>;
  return <span ref={containerRef} className={`market-photo-frame ${className}`}>
    {url ? <img src={url} alt={caption || t('market.noPhoto')} loading={eager ? 'eager' : 'lazy'} decoding="async" /> : <span className="market-photo-loading" aria-label={t('market.loading')} />}
  </span>;
}

function answerDisplay(value: unknown): string {
  if (value == null || value === '') return '';
  if (Array.isArray(value)) return value.map(item => String(item)).join(', ');
  if (typeof value === 'boolean') return value ? 'Yes' : 'No';
  return String(value);
}

export function formFromSnapshot(snapshot: ApplicationForm | Record<string, unknown> | undefined): ApplicationForm | null {
  if (!snapshot || typeof snapshot !== 'object') return null;
  const fields = Array.isArray(snapshot.fields) ? snapshot.fields as ApplicationField[] : [];
  const versionId = typeof snapshot.version_id === 'string' ? snapshot.version_id : 'snapshot';
  if (!fields.length) return null;
  return {
    form_id: typeof snapshot.form_id === 'string' ? snapshot.form_id : '',
    version_id: versionId,
    version: Number(snapshot.version ?? 1),
    fields: fields.map((field, index) => ({
      key: String(field.key), label: String(field.label ?? field.key),
      type: field.type, required: Boolean(field.required), options: Array.isArray(field.options) ? field.options : [],
      order: Number.isInteger(field.order) ? field.order : index,
    })).sort((a, b) => a.order - b.order),
  };
}

export function AnswerList({ answers, snapshot, emptyText }: {
  answers: ApplicationAnswers;
  snapshot?: ApplicationForm | Record<string, unknown>;
  emptyText?: string;
}) {
  const t = useMarketCopy();
  const form = formFromSnapshot(snapshot);
  const entries: Array<{ key: string; label: string; value: string }> = [];
  const known = new Set<string>();
  if (form) {
    for (const field of form.fields) {
      known.add(field.key);
      const value = answerDisplay(answers[field.key]);
      if (value) entries.push({ key: field.key, label: field.label, value });
    }
  }
  for (const [key, value] of Object.entries(answers ?? {})) {
    if (known.has(key)) continue;
    const display = answerDisplay(value);
    if (display) entries.push({ key, label: key, value: display });
  }
  if (!entries.length) return <p className="market-muted">{emptyText ?? t('market.noAnswers')}</p>;
  return <dl className="market-answers" data-testid="application-answers">
    {entries.map(entry => <div key={entry.key} className="market-answer">
      <dt>{entry.label}</dt><dd>{entry.value}</dd>
    </div>)}
  </dl>;
}

export function CopyLink({ value, label }: { value: string; label: string }) {
  const t = useMarketCopy();
  const [state, setState] = useState<'idle' | 'copied' | 'failed'>('idle');
  async function copy() {
    try {
      await navigator.clipboard.writeText(value);
      setState('copied');
    } catch { setState('failed'); }
  }
  return <div className="market-copy-link">
    <label>{label}<input readOnly value={value} onFocus={event => event.target.select()} aria-label={label} /></label>
    <Button type="button" variant="secondary" onClick={() => void copy()}>{state === 'copied' ? t('market.copied') : t('market.copy')}</Button>
    {state === 'failed' && <p role="alert">{t('market.copyFailed')}</p>}
  </div>;
}

export function MessagesPanel({ applicationId, viewerId, viewerRole, status }: { applicationId: string; viewerId: string; viewerRole: 'applicant' | 'landlord'; status: ApplicationStatus }) {
  const t = useMarketCopy();
  const { language } = useI18n();
  const [messages, setMessages] = useState<ApplicationMessage[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<unknown>(null);
  const [body, setBody] = useState('');
  const [busy, setBusy] = useState(false);
  const clientMessageId = useRef(newClientId());
  const inFlight = useRef(false);
  const canWrite = canMessageApplication(status);

  const load = useCallback(async () => {
    setLoading(true);
    setError(null);
    try { setMessages(await listApplicationMessages(applicationId)); }
    catch (cause) { setError(cause); }
    finally { setLoading(false); }
  }, [applicationId]);

  useEffect(() => { void load(); }, [load]);

  async function send(event: FormEvent) {
    event.preventDefault();
    if (!body.trim() || inFlight.current || !canWrite) return;
    inFlight.current = true;
    setBusy(true);
    setError(null);
    const outgoing = body.trim();
    try {
      const saved = await sendApplicationMessage({ applicationId, body: outgoing, clientMessageId: clientMessageId.current });
      setMessages(current => current.some(message => message.id === saved.id) ? current : [...current, saved]);
      setBody('');
      // A future deliberate retry gets a fresh id; an uncertain in-flight retry
      // must reuse the existing id, so only rotate after a confirmed response.
      clientMessageId.current = newClientId();
    } catch (cause) { setError(cause); }
    finally { inFlight.current = false; setBusy(false); }
  }

  return <section className="market-subsection" data-testid="application-messages">
    <h4>{t('market.messages')}</h4>
    {loading ? <p className="market-muted">{t('market.loadingWorkspace')}</p> : messages.length === 0 ? <p className="market-muted">{t('market.noMessages')}</p> : <div className="market-message-list">
      {messages.map(message => <article key={message.id} className={`market-message ${message.sender_id === viewerId ? 'market-message--own' : ''}`}>
        <span>{message.sender_id === viewerId ? t('market.you') : viewerRole === 'applicant' ? t('market.landlord') : t('market.applicant')}</span>
        <p>{message.body}</p>
        <time dateTime={message.created_at}>{formatMarketDate(message.created_at, language, true)}</time>
      </article>)}
    </div>}
    {error != null && <MarketError error={error} compact onRetry={() => void load()} />}
    {!canWrite ? <p className="market-muted" role="note">{t('market.messageClosed')}</p> : <form className="market-message-form" onSubmit={send}>
      <label htmlFor={`message-${applicationId}`} className="sr-only">{t('market.messagePlaceholder')}</label>
      <textarea id={`message-${applicationId}`} value={body} maxLength={4000} onChange={event => setBody(event.target.value)} placeholder={t('market.messagePlaceholder')} rows={3} />
      <Button type="submit" disabled={busy || !body.trim()}>{busy ? t('market.sending') : t('market.sendMessage')}</Button>
    </form>}
  </section>;
}

const DISCLOSURE_FIELDS: DisclosureField[] = ['address', 'phone', 'email'];

export function DisclosurePanel({ applicationId, role, status, onVisibleEmail }: {
  applicationId: string;
  role: 'applicant' | 'landlord';
  status: ApplicationStatus;
  onVisibleEmail?: (email: string | null) => void;
}) {
  const t = useMarketCopy();
  const { language } = useI18n();
  const [disclosure, setDisclosure] = useState<ApplicationDisclosure | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<unknown>(null);
  const [notice, setNotice] = useState('');
  const [busy, setBusy] = useState(false);
  const [selected, setSelected] = useState<DisclosureField[]>([]);
  const [values, setValues] = useState({ addressLine1: '', addressLine2: '', city: '', state: '', postalCode: '', country: 'US', phone: '', email: '' });
  const canEdit = role === 'applicant' && canShareDisclosure(status);

  const load = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const row = await getApplicationDisclosure(applicationId);
      setDisclosure(row);
      if (row && !row.withdrawn_at) {
        setSelected(row.disclosed_fields);
        setValues(current => ({
          ...current,
          addressLine1: row.address_line1 ?? '', addressLine2: row.address_line2 ?? '',
          city: row.city ?? '', state: row.state ?? '', postalCode: row.postal_code ?? '',
          country: row.country ?? 'US', phone: row.phone ?? '', email: row.email ?? '',
        }));
      }
    } catch (cause) { setError(cause); }
    finally { setLoading(false); }
  }, [applicationId]);

  useEffect(() => { void load(); }, [load]);

  function toggleField(field: DisclosureField) {
    setSelected(current => current.includes(field) ? current.filter(item => item !== field) : [...current, field]);
  }

  async function save(event: FormEvent) {
    event.preventDefault();
    setBusy(true);
    setError(null);
    setNotice('');
    try {
      const saved = await shareApplicationDisclosure(applicationId, { fields: selected, ...values });
      setDisclosure(saved);
      setNotice(t('market.disclosureSaved'));
      await load();
    } catch (cause) { setError(cause); }
    finally { setBusy(false); }
  }

  async function withdraw() {
    if (!window.confirm(t('market.withdrawDisclosure'))) return;
    setBusy(true);
    setError(null);
    try {
      await withdrawApplicationDisclosure(applicationId);
      setDisclosure(null);
      setSelected([]);
      setNotice(t('market.disclosureWithdrawn'));
      await load();
    } catch (cause) { setError(cause); }
    finally { setBusy(false); }
  }

  const visible = visibleDisclosure(disclosure);
  const hasActive = Boolean(disclosure && !disclosure.withdrawn_at && disclosure.disclosed_fields.length);
  const address = [visible.address_line1, visible.address_line2, visible.city, visible.state, visible.postal_code, visible.country].filter(Boolean).join(', ');
  const emailCallback = useRef(onVisibleEmail);
  emailCallback.current = onVisibleEmail;
  useEffect(() => {
    if (role === 'landlord') emailCallback.current?.(visible.email ?? null);
  }, [role, visible.email]);

  return <section className="market-subsection" data-testid="disclosure-panel">
    <h4>{role === 'applicant' ? t('market.disclosure') : t('market.disclosures')}</h4>
    {role === 'applicant' && <p className="market-help">{t('market.disclosureBody')}</p>}
    {loading ? <p className="market-muted">{t('market.loadingWorkspace')}</p> : <>
      {role === 'landlord' && <div className="market-disclosure-readonly">
        {!hasActive ? <p className="market-muted">{t('market.noActiveDisclosure')}</p> : <dl>
          {visible.address_line1 && <div><dt>{t('market.disclosureAddress')}</dt><dd>{address}</dd></div>}
          {visible.phone && <div><dt>{t('market.phone')}</dt><dd>{visible.phone}</dd></div>}
          {visible.email && <div><dt>{t('market.email')}</dt><dd>{visible.email}</dd></div>}
        </dl>}
        <p className="market-help">{t('market.shareOwnerOnly')}</p>
      </div>}
      {role === 'applicant' && <>
        {disclosure?.withdrawn_at && <p className="market-muted">{t('market.disclosureWithdrawnAt')} {formatMarketDate(disclosure.withdrawn_at, language, true)}</p>}
        {!canEdit && <p className="market-muted">{t('market.errorClosedDisclosure')}</p>}
        <form onSubmit={save} className="market-disclosure-form">
          <fieldset disabled={!canEdit || busy}>
            <legend className="sr-only">{t('market.disclosure')}</legend>
            <div className="market-checks">
              {DISCLOSURE_FIELDS.map(field => <label key={field}>
                <input type="checkbox" checked={selected.includes(field)} onChange={() => toggleField(field)} />
                {t(field === 'address' ? 'market.disclosureAddress' : field === 'phone' ? 'market.disclosurePhone' : 'market.disclosureEmail')}
              </label>)}
            </div>
            {selected.includes('address') && <div className="market-form-grid">
              <label>{t('market.addressLine1')}<input required maxLength={160} value={values.addressLine1} onChange={event => setValues({ ...values, addressLine1: event.target.value })} /></label>
              <label>{t('market.addressLine2')}<input maxLength={160} value={values.addressLine2} onChange={event => setValues({ ...values, addressLine2: event.target.value })} /></label>
              <label>{t('market.city')}<input required maxLength={100} value={values.city} onChange={event => setValues({ ...values, city: event.target.value })} /></label>
              <label>{t('market.state')}<input required maxLength={60} value={values.state} onChange={event => setValues({ ...values, state: event.target.value })} /></label>
              <label>{t('market.postalCode')}<input required maxLength={20} value={values.postalCode} onChange={event => setValues({ ...values, postalCode: event.target.value })} /></label>
              <label>{t('market.country')}<input required minLength={2} maxLength={2} value={values.country} onChange={event => setValues({ ...values, country: event.target.value.toUpperCase() })} /></label>
            </div>}
            {selected.includes('phone') && <label>{t('market.phone')}<input required type="tel" maxLength={40} value={values.phone} onChange={event => setValues({ ...values, phone: event.target.value })} /></label>}
            {selected.includes('email') && <label>{t('market.email')}<input required type="email" maxLength={254} value={values.email} onChange={event => setValues({ ...values, email: event.target.value })} /></label>}
            {canEdit && <div className="market-actions">
              <Button type="submit" disabled={busy || selected.length === 0}>{t('market.saveDisclosure')}</Button>
              {hasActive && <Button type="button" variant="secondary" disabled={busy} onClick={() => void withdraw()}>{t('market.withdrawDisclosure')}</Button>}
            </div>}
          </fieldset>
        </form>
      </>}
      {notice && <p className="form-success" role="status">{notice}</p>}
      {error != null && <MarketError compact error={error} onRetry={() => void load()} />}
    </>}
  </section>;
}

export function ApplicationAnswersCard({ application, children }: {
  application: { answers: ApplicationAnswers; form_snapshot?: ApplicationForm | Record<string, unknown> };
  children?: ReactNode;
}) {
  const t = useMarketCopy();
  return <Card className="market-answers-card">
    <h4>{t('market.answers')}</h4>
    <p className="market-help">{t('market.landlordAnswerHint')}</p>
    <AnswerList answers={application.answers} snapshot={application.form_snapshot} />
    {children}
  </Card>;
}
