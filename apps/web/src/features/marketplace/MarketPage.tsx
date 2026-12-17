import { useCallback, useEffect, useMemo, useRef, useState, type FormEvent } from 'react';
import type { Session } from '@supabase/supabase-js';
import { Button, Card, StatePanel } from '../../components/ui';
import { Icon } from '../../components/Icon';
import {
  getMarketplaceListing,
  isUuid,
  listMyApplications,
  marketplaceViewerKey,
  recordMarketplaceEvent,
  searchMarketplace,
  type ApplicationRecord,
  type MarketListing,
  type MarketSearchFilters,
  type PropertyType,
  type RentalType,
} from '../../data/marketplace';
import { useI18n } from '../../lib/i18n';
import { discardConfirmationMessage, hasExternalUnsavedChanges, rememberAcceptedHash } from '../../lib/unsavedChanges';
import { useMarketCopy } from './marketCopy';
import { ApplicationFormPanel, MyApplications } from './ApplicationFlow';
import { ListingInquiryPanel, MyInquiries } from './MarketInquiries';
import {
  formatMarketDate,
  formatMoney,
  MarketError,
  MarketPhotoImage,
} from './marketplaceUi';
import './marketplace.css';

const PAGE_SIZE = 12;

type DraftFilters = {
  query: string;
  city: string;
  state: string;
  minRent: string;
  maxRent: string;
  bedrooms: string;
  bathrooms: string;
  propertyType: PropertyType | '';
  petsOnly: boolean;
};

const EMPTY_FILTERS: DraftFilters = {
  query: '', city: '', state: '', minRent: '', maxRent: '', bedrooms: '', bathrooms: '', propertyType: '', petsOnly: false,
};

function toNumber(value: string): number | null {
  if (value.trim() === '') return null;
  const number = Number(value);
  return Number.isFinite(number) ? number : Number.NaN;
}

function normalizeFilters(draft: DraftFilters): MarketSearchFilters {
  return {
    query: draft.query.trim(), city: draft.city.trim(), state: draft.state.trim(),
    minRent: toNumber(draft.minRent), maxRent: toNumber(draft.maxRent),
    bedrooms: toNumber(draft.bedrooms), bathrooms: toNumber(draft.bathrooms),
    propertyType: draft.propertyType, petsOnly: draft.petsOnly,
  };
}

function propertyLabel(type: PropertyType | null, t: ReturnType<typeof useMarketCopy>): string {
  if (!type) return '';
  const map: Record<PropertyType, Parameters<typeof t>[0]> = {
    single_family: 'market.propertySingle', multi_family: 'market.propertyMulti', condo: 'market.propertyCondo',
    townhouse: 'market.propertyTownhouse', adu: 'market.propertyAdu', other: 'market.propertyOther',
  };
  return t(map[type]);
}

function rentalLabel(type: RentalType | null, t: ReturnType<typeof useMarketCopy>): string {
  if (!type) return '';
  return t(type === 'entire_unit' ? 'market.rentalEntire' : type === 'private_room' ? 'market.rentalPrivate' : 'market.rentalShared');
}

export type MarketPageProps = {
  session: Session | null;
  onSignIn?: () => void;
  initialListingId?: string | null;
  onBackHome?: () => void;
  onOpenLandlordWorkspace?: () => void;
};

export function MarketPage({ session, onSignIn, initialListingId = null, onBackHome, onOpenLandlordWorkspace }: MarketPageProps) {
  const t = useMarketCopy();
  const { language } = useI18n();
  const [draft, setDraft] = useState<DraftFilters>(EMPTY_FILTERS);
  const [filters, setFilters] = useState<MarketSearchFilters>({});
  const [page, setPage] = useState(0);
  const [listings, setListings] = useState<MarketListing[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<unknown>(null);
  const [hasMore, setHasMore] = useState(false);
  const [selectedId, setSelectedId] = useState<string | null>(initialListingId);
  const [detail, setDetail] = useState<MarketListing | null>(null);
  const [detailLoading, setDetailLoading] = useState(false);
  const [detailError, setDetailError] = useState<unknown>(null);
  const [copied, setCopied] = useState(false);
  const [reportOpen, setReportOpen] = useState(false);
  const [myApplications, setMyApplications] = useState<ApplicationRecord[]>([]);
  const [view, setView] = useState<'browse' | 'mine' | 'inquiries'>('browse');
  const requestSequence = useRef(0);
  const detailSequence = useRef(0);
  const viewerKey = useMemo(marketplaceViewerKey, []);
  const exposed = useRef(new Set<string>());
  const requestDetailNavigation = useCallback((action: () => void) => {
    if (selectedId && hasExternalUnsavedChanges()
      && !window.confirm(discardConfirmationMessage(language))) return;
    action();
  }, [selectedId, language]);

  const load = useCallback(async () => {
    const sequence = ++requestSequence.current;
    setLoading(true);
    setError(null);
    try {
      const rows = await searchMarketplace({ ...filters, limit: PAGE_SIZE + 1, offset: page * PAGE_SIZE });
      if (sequence !== requestSequence.current) return;
      setHasMore(rows.length > PAGE_SIZE);
      setListings(rows.slice(0, PAGE_SIZE));
      for (const row of rows) {
        if (exposed.current.has(row.id)) continue;
        exposed.current.add(row.id);
        void recordMarketplaceEvent(row.id, 'impression', viewerKey).catch(() => { /* metrics are best-effort */ });
      }
    } catch (cause) {
      if (sequence === requestSequence.current) setError(cause);
    } finally {
      if (sequence === requestSequence.current) setLoading(false);
    }
  }, [filters, page, viewerKey]);

  useEffect(() => { void load(); }, [load]);

  useEffect(() => {
    if (!session) { setMyApplications([]); return; }
    void listMyApplications().then(setMyApplications).catch(() => { /* application panel reports its own errors */ });
  }, [session?.user.id]);

  const openListing = useCallback((listingId: string, updateUrl = true, force = false) => {
    const apply = () => {
      if (!isUuid(listingId)) { setSelectedId(listingId); return; }
      setSelectedId(listingId);
      setView('browse');
      if (updateUrl) {
        const url = new URL(window.location.href);
        url.hash = `#/market?listing=${encodeURIComponent(listingId)}`;
        window.history.replaceState(null, '', url);
        rememberAcceptedHash(url.hash);
      }
    };
    if (force) apply();
    else requestDetailNavigation(apply);
  }, [requestDetailNavigation]);

  const closeDetail = useCallback((force = false) => {
    const apply = () => {
      setSelectedId(null);
      setDetail(null);
      setDetailError(null);
      const url = new URL(window.location.href);
      if (url.hash.startsWith('#/market')) url.hash = '#/market';
      else url.searchParams.delete('listing');
      window.history.replaceState(null, '', url);
      rememberAcceptedHash(url.hash);
    };
    if (force) apply();
    else requestDetailNavigation(apply);
  }, [requestDetailNavigation]);

  useEffect(() => {
    // App owns hash decisions, unsaved-change confirmation and rollback.
    // Keep the visible detail synchronized without writing history itself.
    setSelectedId(initialListingId ?? null);
    setDetail(null);
    setDetailError(null);
  }, [initialListingId]);

  const loadDetail = useCallback(async (listingId: string) => {
    const sequence = ++detailSequence.current;
    setDetailLoading(true);
    setDetailError(null);
    setDetail(null);
    try {
      const row = await getMarketplaceListing(listingId);
      if (sequence !== detailSequence.current) return;
      setDetail(row);
      if (row) void recordMarketplaceEvent(row.id, 'detail', viewerKey).catch(() => {});
    } catch (cause) {
      if (sequence === detailSequence.current) setDetailError(cause);
    } finally {
      if (sequence === detailSequence.current) setDetailLoading(false);
    }
  }, [viewerKey]);

  useEffect(() => {
    if (selectedId) void loadDetail(selectedId);
  }, [selectedId, loadDetail]);

  useEffect(() => {
    if (!selectedId) return;
    const onKey = (event: KeyboardEvent) => { if (event.key === 'Escape') closeDetail(); };
    document.addEventListener('keydown', onKey);
    const previousOverflow = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    return () => {
      document.removeEventListener('keydown', onKey);
      document.body.style.overflow = previousOverflow;
    };
  }, [selectedId, closeDetail]);

  function submitFilters(event: FormEvent) {
    event.preventDefault();
    const next = normalizeFilters(draft);
    if (Number.isNaN(next.minRent ?? 0) || Number.isNaN(next.maxRent ?? 0) || (next.minRent != null && next.maxRent != null && next.minRent > next.maxRent)) {
      setError(new Error('invalid rent range'));
      return;
    }
    setPage(0);
    setFilters(next);
  }

  function resetFilters() {
    setDraft(EMPTY_FILTERS);
    setFilters({});
    setPage(0);
    setError(null);
  }

  async function share() {
    if (!detail) return;
    const url = `${window.location.origin}${window.location.pathname}#/market?listing=${encodeURIComponent(detail.id)}`;
    try {
      if (navigator.share) await navigator.share({ title: detail.title, text: detail.area_summary ?? '', url });
      else await navigator.clipboard.writeText(url);
      setCopied(true);
    } catch { setCopied(false); }
  }

  const existingApplication = selectedId ? myApplications.find(application => application.listing_id === selectedId) ?? null : null;
  const selectedFromResults = listings.find(listing => listing.id === selectedId) ?? null;
  const previousListing = selectedFromResults ? listings[listings.indexOf(selectedFromResults) - 1] : null;
  const nextListing = selectedFromResults ? listings[listings.indexOf(selectedFromResults) + 1] : null;

  return <main className="market-shell">
    {onBackHome && <Button className="market-back-home" variant="ghost" onClick={() => requestDetailNavigation(onBackHome)}>
      <Icon name="chevron" size={17} style={{ transform: 'rotate(180deg)' }} />
      {t('market.backHome')}
    </Button>}
    <header className="market-hero">
      <div className="market-hero__copy">
        <span className="market-eyebrow">AIRCNC · MARKET</span>
        <h1>{t('market.title')}</h1>
        <p>{t('market.subtitle')}</p>
        <div className="market-hero__actions">
          <Button variant={view === 'browse' ? 'primary' : 'secondary'} onClick={() => setView('browse')}>{t('market.search')}</Button>
          <Button variant={view === 'mine' ? 'primary' : 'secondary'} onClick={() => requestDetailNavigation(() => { setView('mine'); setSelectedId(null); setDetail(null); })}>{t('market.myApplications')}</Button>
          <Button variant={view === 'inquiries' ? 'primary' : 'secondary'} onClick={() => requestDetailNavigation(() => { setView('inquiries'); setSelectedId(null); setDetail(null); })} data-testid="my-inquiries-tab">{t('market.myInquiries')}</Button>
          {onOpenLandlordWorkspace && <Button variant="ghost" onClick={() => requestDetailNavigation(onOpenLandlordWorkspace)}>{t('market.landlordWorkspace')}</Button>}
        </div>
      </div>
      <div className="market-hero__visual">
        <img src="/images/market-home.webp" alt="" width="1600" height="1067" decoding="async" />
        <div className="market-hero__privacy" role="note"><span aria-hidden="true">◎</span><p>{t('market.privacyNote')}</p></div>
      </div>
    </header>

    {view === 'inquiries' ? <MyInquiries session={session} onSignIn={onSignIn} onOpenListing={id => openListing(id)} /> : view === 'mine' ? <MyApplications session={session} onSignIn={onSignIn} onOpenListing={id => openListing(id)} /> : <>
      <Card className="market-filters">
        <details className="market-filters__disclosure">
          <summary>{t('market.filters')}</summary>
        <form onSubmit={submitFilters}>
          <div className="market-filter-grid">
            <label className="market-filter-market-keyword">{t('market.keyword')}<input value={draft.query} maxLength={120} placeholder={t('market.keywordPlaceholder')} onChange={event => setDraft({ ...draft, query: event.target.value })} /></label>
            <label>{t('market.city')}<input value={draft.city} maxLength={100} onChange={event => setDraft({ ...draft, city: event.target.value })} /></label>
            <label>{t('market.state')}<input value={draft.state} maxLength={60} onChange={event => setDraft({ ...draft, state: event.target.value })} /></label>
            <label>{t('market.minRent')}<input type="number" min={0} step="1" value={draft.minRent} onChange={event => setDraft({ ...draft, minRent: event.target.value })} /></label>
            <label>{t('market.maxRent')}<input type="number" min={0} step="1" value={draft.maxRent} onChange={event => setDraft({ ...draft, maxRent: event.target.value })} /></label>
            <label>{t('market.minBedrooms')}<input type="number" min={0} max={50} step="0.5" value={draft.bedrooms} onChange={event => setDraft({ ...draft, bedrooms: event.target.value })} /></label>
            <label>{t('market.minBathrooms')}<input type="number" min={0} max={50} step="0.5" value={draft.bathrooms} onChange={event => setDraft({ ...draft, bathrooms: event.target.value })} /></label>
            <label>{t('market.propertyType')}<select value={draft.propertyType} onChange={event => setDraft({ ...draft, propertyType: event.target.value as PropertyType | '' })}>
              <option value="">{t('market.any')}</option>
              {(['single_family', 'multi_family', 'condo', 'townhouse', 'adu', 'other'] as PropertyType[]).map(type => <option key={type} value={type}>{propertyLabel(type, t)}</option>)}
            </select></label>
          </div>
          <div className="market-filter-actions">
            <label className="market-check"><input type="checkbox" checked={draft.petsOnly} onChange={event => setDraft({ ...draft, petsOnly: event.target.checked })} />{t('market.petsOnly')}</label>
            <Button type="submit" disabled={loading}>{t('market.search')}</Button>
            <Button type="button" variant="ghost" onClick={resetFilters}>{t('market.reset')}</Button>
          </div>
          <p className="market-filter-gap">{t('market.filterGap')}</p>
        </form>
        </details>
      </Card>

      {error != null && <MarketError error={error} onRetry={() => void load()} />}
      {loading ? <div className="market-loading" role="status">{t('market.loading')}</div> : !error && listings.length === 0 ? <StatePanel icon="home" title={t('market.emptyTitle')} body={t('market.emptyBody')} action={<Button variant="secondary" onClick={resetFilters}>{t('market.reset')}</Button>} /> : <section className="market-results" aria-label={t('market.title')}>
        <div className="market-grid">
          {listings.map(listing => <article className="market-card" key={listing.id} data-testid="listing-card">
            <button type="button" className="market-card__media" onClick={() => openListing(listing.id)} aria-label={`${t('market.viewDetails')}: ${listing.title}`}>
              <MarketPhotoImage publicPath={listing.cover_photo?.public_path} caption={listing.cover_photo?.caption ?? listing.title} session={session} />
              {listing.pets_allowed && <span className="market-card__pet">{t('market.pets')}</span>}
            </button>
            <div className="market-card__body">
              <div className="market-card__price">{formatMoney(listing, language)}<small>{t('market.perMonth')}</small></div>
              <h2><button type="button" onClick={() => openListing(listing.id)}>{listing.title}</button></h2>
              <p className="market-card__area">{listing.area_summary}</p>
              <div className="market-card__facts">
                {listing.bedrooms != null && <span>{listing.bedrooms} {t('market.bedShort')}</span>}
                {listing.bathrooms != null && <span>{listing.bathrooms} {t('market.bathShort')}</span>}
                {listing.square_feet != null && <span>{listing.square_feet.toLocaleString()} {t('market.sqft')}</span>}
              </div>
              <div className="market-card__meta">{rentalLabel(listing.rental_type, t)}{listing.available_from ? <span>{t('market.available', { date: listing.available_from })}</span> : null}</div>
              <Button variant="secondary" fullWidth onClick={() => openListing(listing.id)}>{t('market.viewDetails')}</Button>
            </div>
          </article>)}
        </div>
        <nav className="market-pagination" aria-label={t('market.page', { page: page + 1 })}>
          <Button variant="secondary" disabled={page === 0 || loading} onClick={() => { setPage(current => Math.max(0, current - 1)); window.scrollTo({ top: 0, behavior: 'smooth' }); }}>{t('market.previous')}</Button>
          <span aria-current="page">{t('market.page', { page: page + 1 })}</span>
          <Button variant="secondary" disabled={!hasMore || loading} onClick={() => { setPage(current => current + 1); window.scrollTo({ top: 0, behavior: 'smooth' }); }}>{t('market.next')}</Button>
        </nav>
      </section>}
    </>}

    {selectedId && <div className="market-modal-backdrop" onMouseDown={event => { if (event.target === event.currentTarget) closeDetail(false); }}>
      <section className="market-detail" role="dialog" aria-modal="true" aria-labelledby="market-detail-title" data-testid="listing-detail">
        <button type="button" className="market-detail__close" onClick={() => closeDetail(false)} aria-label={t('market.closeApplication')}>×</button>
        {detailLoading ? <p className="market-loading" role="status">{t('market.loading')}</p> : detailError || !detail ? <StatePanel tone="warning" icon="home" title={t('market.invalidTitle')} body={isUuid(selectedId) ? t('market.invalidBody') : t('market.invalidId')} action={<Button variant="secondary" onClick={() => closeDetail(false)}>{t('market.backToResults')}</Button>} /> : <div className="market-detail__layout">
          <div className="market-detail__gallery">
            <MarketPhotoImage publicPath={(detail.photos[0] ?? detail.cover_photo)?.public_path} caption={detail.photos[0]?.caption ?? detail.title} session={session} eager />
            {detail.photos.length > 1 && <div className="market-detail__thumbs">
              {detail.photos.map((photo, index) => <MarketPhotoImage key={photo.photo_id} publicPath={photo.public_path} caption={photo.caption || `${detail.title} ${index + 1}`} session={session} />)}
            </div>}
          </div>
          <div className="market-detail__content">
            <span className="market-eyebrow">{detail.area_summary}</span>
            <h2 id="market-detail-title">{detail.title}</h2>
            <p className="market-detail__price">{formatMoney(detail, language)}<small>{t('market.perMonth')}</small></p>
            <div className="market-card__facts">
              {detail.bedrooms != null && <span>{detail.bedrooms} {t('market.bedShort')}</span>}
              {detail.bathrooms != null && <span>{detail.bathrooms} {t('market.bathShort')}</span>}
              {detail.square_feet != null && <span>{detail.square_feet.toLocaleString()} {t('market.sqft')}</span>}
            </div>
            <dl className="market-detail__attributes">
              {detail.rental_type && <div><dt>{t('market.rentalType')}</dt><dd>{rentalLabel(detail.rental_type, t)}</dd></div>}
              {detail.property_type && <div><dt>{t('market.propertyTypeLabel')}</dt><dd>{propertyLabel(detail.property_type, t)}</dd></div>}
              {detail.available_from && <div><dt>{t('market.availableFrom')}</dt><dd>{formatMarketDate(detail.available_from, language)}</dd></div>}
              <div><dt>{t('market.pets')}</dt><dd>{detail.pets_allowed ? t('market.pets') : t('market.any')}</dd></div>
            </dl>
            <section><h3>{t('market.description')}</h3><p className="market-detail__description">{detail.description}</p></section>
            {detail.highlights.length > 0 && <section><h3>{t('market.highlights')}</h3><ul className="market-highlights">{detail.highlights.map(item => <li key={item}>{item}</li>)}</ul></section>}
            <p className="market-privacy">{t('market.privacyNote')}</p>
            <div className="market-actions">
              {previousListing && <Button type="button" variant="ghost" onClick={() => openListing(previousListing.id)}>← {previousListing.title}</Button>}
              {nextListing && <Button type="button" variant="ghost" onClick={() => openListing(nextListing.id)}>→ {nextListing.title}</Button>}
              <Button type="button" onClick={() => document.getElementById('apply-panel')?.scrollIntoView({ behavior: 'smooth' })}>{existingApplication ? t('market.myApplications') : t('market.apply')}</Button>
              <Button type="button" variant="secondary" onClick={() => document.getElementById('inquiry-panel')?.scrollIntoView?.({ behavior: 'smooth', block: 'start' })} data-testid="ask-landlord-entry">{t('market.askLandlord')}</Button>
              <Button type="button" variant="secondary" onClick={() => void share()}>{t('market.share')}</Button>
              <Button type="button" variant="ghost" onClick={() => setReportOpen(current => !current)}>{t('market.report')}</Button>
            </div>
            {copied && <p className="form-success" role="status">{t('market.copied')}</p>}
            {reportOpen && <p className="market-help" role="note">{t('market.reportBody')}</p>}
          </div>
          <div className="market-detail__application market-detail__communication">
            <ListingInquiryPanel
              key={detail.id}
              session={session}
              listingId={detail.id}
              onSignIn={onSignIn}
            />
            <div id="apply-panel" className="market-detail__apply">
            <ApplicationFormPanel
              key={`${detail.id}-${existingApplication?.id ?? 'new'}`}
              session={session}
              listingId={detail.id}
              existing={existingApplication}
              onSignIn={onSignIn}
              onSubmitted={application => setMyApplications(current => [application, ...current.filter(row => row.id !== application.id)])}
            />
            </div>
          </div>
        </div>}
      </section>
    </div>}
  </main>;
}
