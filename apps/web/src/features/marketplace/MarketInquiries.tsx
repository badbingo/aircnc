import { useCallback, useEffect, useRef, useState, type FormEvent } from 'react';
import type { Session } from '@supabase/supabase-js';
import { Button, Card, StatePanel } from '../../components/ui';
import {
  closeMarketInquiry,
  getMarketInquiry,
  listMarketInquiries,
  listMarketInquiryMessages,
  markMarketInquiryRead,
  newClientId,
  sendMarketInquiryMessage,
  startMarketInquiry,
  validateMarketInquiryBody,
  type MarketInquiryMessage,
  type MarketInquiryScope,
  type MarketInquiryStatus,
  type MarketInquirySummary,
} from '../../data/marketplace';
import { useI18n } from '../../lib/i18n';
import { useMarketCopy } from './marketCopy';
import { formatMarketDate, MarketError } from './marketplaceUi';

export function MarketInquiryStatus({ status }: { status: MarketInquiryStatus }) {
  const t = useMarketCopy();
  const text = t(status === 'closed'
    ? 'market.inquiryStatusClosed'
    : status === 'waiting_applicant' ? 'market.inquiryStatusWaitingApplicant' : 'market.inquiryStatusWaitingLandlord');
  return <span className={`market-inquiry-status market-inquiry-status--${status}`} data-testid="inquiry-status">{text}</span>;
}

export function InquiryConversation({ inquiry, onChanged, onRefresh, onOpenListing }: {
  inquiry: MarketInquirySummary;
  onChanged?: (summary: MarketInquirySummary) => void;
  onRefresh?: () => Promise<void>;
  onOpenListing?: (listingId: string) => void;
}) {
  const t = useMarketCopy();
  const { language } = useI18n();
  const [summary, setSummary] = useState(inquiry);
  const [messages, setMessages] = useState<MarketInquiryMessage[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<unknown>(null);
  const [body, setBody] = useState('');
  const [validation, setValidation] = useState<'empty' | 'too_long' | null>(null);
  const [sending, setSending] = useState(false);
  const [closing, setClosing] = useState(false);
  const clientMessageId = useRef(newClientId());
  const inFlight = useRef(false);
  const sequence = useRef(0);
  const onChangedRef = useRef(onChanged);
  const onRefreshRef = useRef(onRefresh);
  onChangedRef.current = onChanged;
  onRefreshRef.current = onRefresh;

  useEffect(() => setSummary(inquiry), [inquiry]);

  const applySummary = useCallback((next: MarketInquirySummary) => {
    setSummary(next);
    onChangedRef.current?.(next);
  }, []);

  const refreshSummaryAndList = useCallback(async () => {
    const fresh = await getMarketInquiry(summary.id);
    if (fresh) applySummary(fresh);
    await onRefreshRef.current?.();
  }, [applySummary, summary.id]);

  const load = useCallback(async () => {
    const currentSequence = ++sequence.current;
    setLoading(true);
    setError(null);
    try {
      const rows = await listMarketInquiryMessages(summary.id);
      if (currentSequence !== sequence.current) return;
      setMessages(rows);
      await markMarketInquiryRead(summary.id);
      if (currentSequence !== sequence.current) return;
      const fresh = await getMarketInquiry(summary.id);
      if (currentSequence !== sequence.current) return;
      if (fresh) applySummary(fresh);
      await onRefreshRef.current?.();
    } catch (cause) {
      if (currentSequence === sequence.current) setError(cause);
    } finally {
      if (currentSequence === sequence.current) setLoading(false);
    }
  }, [applySummary, summary.id]);

  useEffect(() => {
    setMessages([]);
    setBody('');
    setValidation(null);
    setError(null);
    clientMessageId.current = newClientId();
    void load();
    return () => { sequence.current += 1; };
  }, [load]);

  async function deliver(event: FormEvent | null, reopen: boolean) {
    event?.preventDefault();
    if (inFlight.current) return;
    const invalid = validateMarketInquiryBody(body);
    setValidation(invalid);
    setError(null);
    if (invalid) return;
    if (summary.status === 'closed' && !reopen) return;

    inFlight.current = true;
    setSending(true);
    const outgoing = body.trim();
    try {
      const saved = await sendMarketInquiryMessage({
        inquiryId: summary.id,
        body: outgoing,
        clientMessageId: clientMessageId.current,
        reopen,
      });
      setMessages(current => current.some(message => message.id === saved.id) ? current : [...current, saved]);
      setBody('');
      setValidation(null);
      clientMessageId.current = newClientId();
      if (saved.inquiry_status) {
        applySummary({ ...summary, status: saved.inquiry_status, last_message_body: saved.body.slice(0, 240) });
      }
      try { await refreshSummaryAndList(); }
      catch (cause) { setError(cause); }
    } catch (cause) {
      // The body and client id intentionally survive a failed or uncertain send.
      setError(cause);
    } finally {
      inFlight.current = false;
      setSending(false);
    }
  }

  async function close() {
    if (inFlight.current || closing || summary.status === 'closed') return;
    setClosing(true);
    setError(null);
    try {
      const next = await closeMarketInquiry(summary.id);
      applySummary(next);
      await onRefreshRef.current?.();
    } catch (cause) { setError(cause); }
    finally { setClosing(false); }
  }

  const closed = summary.status === 'closed';
  const inputId = `market-inquiry-message-${summary.id}`;

  return <Card className="market-inquiry-conversation" data-testid="inquiry-conversation" data-inquiry-id={summary.id}>
    <header className="market-inquiry-conversation__header">
      <div>
        <span className="market-eyebrow">{summary.area_summary || t('market.inquiryAboutListing')}</span>
        <h3>{summary.listing_title}</h3>
        <p>{t('market.inquiryRoleHint', { role: summary.viewer_role === 'landlord' ? t('market.landlord') : t('market.applicant') })}</p>
      </div>
      <MarketInquiryStatus status={summary.status} />
    </header>

    <div className="market-inquiry-conversation__actions">
      {onOpenListing && <Button type="button" variant="ghost" onClick={() => onOpenListing(summary.listing_id)}>{t('market.viewListing')}</Button>}
      {!closed && <Button type="button" variant="secondary" disabled={closing || sending} onClick={() => void close()} data-testid="inquiry-close">
        {closing ? t('market.saving') : t('market.closeInquiry')}
      </Button>}
    </div>

    {loading && messages.length === 0
      ? <p className="market-muted" role="status">{t('market.loadingWorkspace')}</p>
      : messages.length === 0
        ? <p className="market-muted">{t('market.noInquiryMessages')}</p>
        : <div className="market-message-list market-inquiry-messages" aria-label={t('market.inquiryMessages')}>
          {messages.map(message => <article
            key={message.id}
            className={`market-message ${message.mine ? 'market-message--own' : ''}`}
            data-testid="inquiry-message"
            data-mine={message.mine}
          >
            <span>{message.mine ? t('market.you') : message.sender_role === 'landlord' ? t('market.landlord') : t('market.applicant')}</span>
            <p>{message.body}</p>
            <time dateTime={message.created_at}>{formatMarketDate(message.created_at, language, true)}</time>
          </article>)}
        </div>}

    {error != null && <MarketError compact error={error} onRetry={() => void load()} />}
    {closed && <p className="market-inquiry-closed-note" role="note">{t('market.inquiryClosedHelp')}</p>}

    <form className="market-message-form market-inquiry-composer" onSubmit={event => void deliver(event, false)} noValidate>
      <label htmlFor={inputId}>{t('market.inquiryMessageLabel')}</label>
      <textarea
        id={inputId}
        data-testid="inquiry-message-input"
        value={body}
        maxLength={4000}
        rows={3}
        aria-invalid={Boolean(validation)}
        aria-describedby={`${inputId}-help ${validation ? `${inputId}-error` : ''}`.trim()}
        placeholder={t('market.inquiryPlaceholder')}
        onChange={event => {
          setBody(event.target.value);
          if (validation) setValidation(null);
        }}
      />
      <div id={`${inputId}-help`} className="market-inquiry-composer__meta">
        <span>{t('market.inquiryPrivacy')}</span>
        <span>{body.length}/4000</span>
      </div>
      {validation && <small id={`${inputId}-error`} className="market-field-error" role="alert">
        {t(validation === 'empty' ? 'market.inquiryBodyEmpty' : 'market.inquiryBodyTooLong')}
      </small>}
      <div className="market-inquiry-composer__send">
        <Button type="submit" disabled={sending || closed} data-testid="inquiry-send">
          {sending ? t('market.sending') : t('market.sendMessage')}
        </Button>
        {closed && <Button type="button" variant="secondary" disabled={sending} onClick={() => void deliver(null, true)} data-testid="inquiry-reopen-send">
          {t('market.reopenAndSend')}
        </Button>}
      </div>
    </form>
  </Card>;
}

function InquiryWorkspace({ session, scope, onSignIn, onOpenListing }: {
  session: Session | null;
  scope: MarketInquiryScope;
  onSignIn?: () => void;
  onOpenListing?: (listingId: string) => void;
}) {
  const t = useMarketCopy();
  const { language } = useI18n();
  const [inquiries, setInquiries] = useState<MarketInquirySummary[]>([]);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [loading, setLoading] = useState(Boolean(session));
  const [error, setError] = useState<unknown>(null);

  const load = useCallback(async (silent = false) => {
    if (!session) { setLoading(false); return; }
    if (!silent) setLoading(true);
    setError(null);
    try {
      const rows = await listMarketInquiries(scope);
      setInquiries(rows);
      setSelectedId(current => current && rows.some(row => row.id === current) ? current : rows[0]?.id ?? null);
    } catch (cause) { setError(cause); }
    finally { if (!silent) setLoading(false); }
  }, [scope, session?.user.id]);

  useEffect(() => { void load(); }, [load]);

  function updateSummary(next: MarketInquirySummary) {
    setInquiries(current => current.map(row => row.id === next.id ? next : row));
  }

  if (!session) return <Card className="market-inquiry-signin">
    <h2>{t('market.myInquiries')}</h2>
    <p>{t('market.inquirySignInHelp')}</p>
    {onSignIn && <Button type="button" onClick={onSignIn}>{t('market.signInToAskLandlord')}</Button>}
  </Card>;

  const mine = scope === 'mine';
  const title = mine ? t('market.myInquiries') : t('market.landlordInquiries');
  const subtitle = mine ? t('market.myInquiriesSubtitle') : t('market.landlordInquiriesSubtitle');
  const selected = inquiries.find(row => row.id === selectedId) ?? null;

  return <section className="market-my-applications market-inquiry-workspace" data-testid={mine ? 'my-inquiries' : 'landlord-inquiries'}>
    <header className="market-section-heading">
      <div><span className="market-eyebrow">AIRCNC · MESSAGES</span><h2>{title}</h2><p>{subtitle}</p></div>
      <Button variant="secondary" onClick={() => void load()}>{t('market.reload')}</Button>
    </header>
    {error != null && <MarketError error={error} onRetry={() => void load()} />}
    {loading ? <p role="status">{t('market.loadingWorkspace')}</p> : !error && inquiries.length === 0
      ? <StatePanel icon="message" title={title} body={mine ? t('market.noMyInquiries') : t('market.noLandlordInquiries')} />
      : <div className="market-workspace-grid">
        <aside className="market-application-list market-inquiry-list" aria-label={title}>
          {inquiries.map(inquiry => <button
            type="button"
            key={inquiry.id}
            className={`market-application-list-item ${inquiry.id === selectedId ? 'is-selected' : ''}`}
            aria-pressed={inquiry.id === selectedId}
            onClick={() => setSelectedId(inquiry.id)}
            data-testid={`inquiry-list-${inquiry.id}`}
          >
            <span>
              <strong>{inquiry.listing_title}</strong>
              <small>{inquiry.area_summary ? `${inquiry.area_summary} · ` : ''}{formatMarketDate(inquiry.last_message_at ?? inquiry.updated_at, language, true)}</small>
              <small className="market-inquiry-list__preview">{inquiry.last_message_body || t('market.noInquiryMessages')}</small>
            </span>
            <span className="market-inquiry-list__meta">
              <MarketInquiryStatus status={inquiry.status} />
              {inquiry.unread_count > 0 && <strong className="market-inquiry-unread" data-testid="inquiry-unread" aria-label={t('market.inquiryUnread', { count: inquiry.unread_count })}>
                {inquiry.unread_count}
              </strong>}
            </span>
          </button>)}
        </aside>
        <section className="market-application-detail">
          {selected
            ? <InquiryConversation
              key={selected.id}
              inquiry={selected}
              onChanged={updateSummary}
              onRefresh={() => load(true)}
              onOpenListing={onOpenListing}
            />
            : <p className="market-muted">{t('market.inquirySelectConversation')}</p>}
        </section>
      </div>}
  </section>;
}

export function MyInquiries(props: {
  session: Session | null;
  onSignIn?: () => void;
  onOpenListing?: (listingId: string) => void;
}) {
  return <InquiryWorkspace {...props} scope="mine" />;
}

export function LandlordInquiries({ session }: { session: Session }) {
  return <InquiryWorkspace session={session} scope="landlord" />;
}

export function ListingInquiryPanel({ session, listingId, onSignIn, onStarted }: {
  session: Session | null;
  listingId: string;
  onSignIn?: () => void;
  onStarted?: (inquiry: MarketInquirySummary) => void;
}) {
  const t = useMarketCopy();
  const [open, setOpen] = useState(false);
  const [checking, setChecking] = useState(false);
  const [loadingError, setLoadingError] = useState<unknown>(null);
  const [inquiry, setInquiry] = useState<MarketInquirySummary | null>(null);
  const [body, setBody] = useState('');
  const [validation, setValidation] = useState<'empty' | 'too_long' | null>(null);
  const [starting, setStarting] = useState(false);
  const [startError, setStartError] = useState<unknown>(null);
  const clientMessageId = useRef(newClientId());
  const inFlight = useRef(false);

  const findExisting = useCallback(async () => {
    setChecking(true);
    setLoadingError(null);
    try {
      const rows = await listMarketInquiries('mine');
      const existing = rows.find(row => row.listing_id === listingId) ?? null;
      setInquiry(existing);
      setOpen(true);
    } catch (cause) { setLoadingError(cause); }
    finally { setChecking(false); }
  }, [listingId]);

  async function start(event: FormEvent) {
    event.preventDefault();
    if (inFlight.current || !session) return;
    const invalid = validateMarketInquiryBody(body);
    setValidation(invalid);
    setStartError(null);
    if (invalid) return;
    inFlight.current = true;
    setStarting(true);
    try {
      const created = await startMarketInquiry({
        session, listingId, body, clientMessageId: clientMessageId.current,
      });
      setInquiry(created);
      setBody('');
      setValidation(null);
      clientMessageId.current = newClientId();
      onStarted?.(created);
    } catch (cause) { setStartError(cause); }
    finally { inFlight.current = false; setStarting(false); }
  }

  if (!session) return <Card id="inquiry-panel" className="market-application-signin market-listing-inquiry" data-testid="listing-inquiry-signin">
    <h3>{t('market.askLandlord')}</h3>
    <p>{t('market.inquirySignInHelp')}</p>
    <p className="market-help">{t('market.inquiryPrivacy')}</p>
    {onSignIn && <Button type="button" onClick={onSignIn}>{t('market.signInToAskLandlord')}</Button>}
  </Card>;

  if (inquiry) return <div id="inquiry-panel" className="market-listing-inquiry" data-testid="listing-inquiry-thread">
    <InquiryConversation
      inquiry={inquiry}
      onChanged={setInquiry}
      onRefresh={async () => {
        const rows = await listMarketInquiries('mine');
        const fresh = rows.find(row => row.id === inquiry.id);
        if (fresh) setInquiry(fresh);
      }}
    />
  </div>;

  return <Card id="inquiry-panel" className="market-listing-inquiry" data-testid="listing-inquiry">
    <h3>{t('market.askLandlord')}</h3>
    <p className="market-help">{t('market.askLandlordHelp')}</p>
    {!open ? <Button type="button" variant="secondary" disabled={checking} onClick={() => void findExisting()} data-testid="open-listing-inquiry">
      {checking ? t('market.loadingWorkspace') : t('market.askLandlord')}
    </Button> : <form className="market-message-form" onSubmit={start} noValidate>
      <label htmlFor={`first-inquiry-${listingId}`}>{t('market.inquiryFirstMessage')}</label>
      <textarea
        id={`first-inquiry-${listingId}`}
        data-testid="inquiry-first-message"
        rows={3}
        maxLength={4000}
        value={body}
        aria-invalid={Boolean(validation)}
        onChange={event => { setBody(event.target.value); if (validation) setValidation(null); }}
        placeholder={t('market.inquiryPlaceholder')}
      />
      <div className="market-inquiry-composer__meta"><span>{t('market.inquiryPrivacy')}</span><span>{body.length}/4000</span></div>
      {validation && <small className="market-field-error" role="alert">{t(validation === 'empty' ? 'market.inquiryBodyEmpty' : 'market.inquiryBodyTooLong')}</small>}
      {startError != null && <MarketError compact error={startError} />}
      <Button type="submit" disabled={starting} data-testid="start-inquiry">{starting ? t('market.sending') : t('market.sendFirstMessage')}</Button>
    </form>}
    {loadingError != null && <MarketError compact error={loadingError} onRetry={() => void findExisting()} />}
  </Card>;
}
