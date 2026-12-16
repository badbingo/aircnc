import { useEffect, useMemo, useRef, useState, type FormEvent } from 'react';
import type { RentalDetails, RentalItem } from '../../data/rentals';
import { downloadRentalAttachment, formatAttachmentSize, getMyRental, searchMyRentalItems, subscribeRentalChanges } from '../../data/rentals';
import { Badge, Button, Card, StatePanel } from '../../components/ui';
import { useI18n, type CopyKey } from '../../lib/i18n';
import { RentalPhotoGallery } from './RentalPhotoGallery';

const categoryKey = (category: string): CopyKey => {
  const keys: Record<string, CopyKey> = {
    check_in: 'property.categoryCheckIn', check_out: 'property.categoryCheckOut',
    parking_access: 'property.categoryParking', utilities: 'property.categoryUtilities',
    internet: 'property.categoryInternet', appliances: 'property.categoryAppliances',
    instructions: 'property.categoryInstructions', warranty: 'property.categoryWarranty',
    maintenance: 'property.categoryMaintenance', financial: 'property.categoryFinancial',
    private_note: 'property.categoryPrivate', other: 'property.categoryOther',
  };
  return keys[category] ?? 'property.categoryOther';
};

export function formatRentalAddress(rental: RentalDetails['property']): string {
  const street = [rental.address_line1, rental.address_line2].filter(Boolean).join(', ');
  const cityState = [rental.city, rental.state].filter(Boolean).join(', ');
  const cityStateZip = [cityState, rental.postal_code].filter(Boolean).join(' ');
  return [street, cityStateZip, rental.country].filter(Boolean).join(' · ');
}

export function MyRental({ tenancyId }: { tenancyId?: string | null }) {
  const { t } = useI18n();
  const [rental, setRental] = useState<RentalDetails | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState(false);
  const [query, setQuery] = useState('');
  const [appliedQuery, setAppliedQuery] = useState('');
  const [searching, setSearching] = useState(false);
  const [searchIds, setSearchIds] = useState<string[] | null>(null);
  const [downloadingId, setDownloadingId] = useState<string | null>(null);
  const [downloadError, setDownloadError] = useState(false);
  const [refreshError, setRefreshError] = useState(false);
  const objectUrls = useRef(new Map<string, { url: string; timer: number }>());
  const requestVersion = useRef(0);
  const mountedRef = useRef(true);
  const searchRequestVersion = useRef(0);
  const rentalRef = useRef<RentalDetails | null>(null);
  const appliedQueryRef = useRef('');

  async function load(silent = false) {
    const version = ++requestVersion.current;
    if (!silent) setLoading(true);
    if (!silent) setError(false);
    setRefreshError(false);
    try {
      const next = await getMyRental(tenancyId ?? undefined);
      if (version !== requestVersion.current || !mountedRef.current) return;
      const visibleAttachmentIds = new Set(next.items.flatMap(item => item.attachments.map(file => file.id)));
      for (const [attachmentId, entry] of objectUrls.current) {
        if (!visibleAttachmentIds.has(attachmentId)) {
          clearTimeout(entry.timer);
          URL.revokeObjectURL(entry.url);
          objectUrls.current.delete(attachmentId);
        }
      }
      rentalRef.current = next;
      setRental(next);
      if (appliedQueryRef.current) {
        const searchVersion = ++searchRequestVersion.current;
        const rows = await searchMyRentalItems(next.tenancy.id, appliedQueryRef.current);
        if (version === requestVersion.current && searchVersion === searchRequestVersion.current) setSearchIds(rows.map(row => row.id));
      } else {
        searchRequestVersion.current += 1;
        setSearchIds(null);
      }
    } catch {
      if (version === requestVersion.current && mountedRef.current) {
        if (silent && rentalRef.current) setRefreshError(true);
        else setError(true);
      }
    } finally {
      if (version === requestVersion.current && !silent && mountedRef.current) setLoading(false);
    }
  }

  useEffect(() => {
    mountedRef.current = true;
    void load();
    return () => { mountedRef.current = false; requestVersion.current += 1; };
    // load is request-versioned and intentionally follows tenancy changes.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [tenancyId]);
  useEffect(() => {
    const unitId = rental?.unit?.id;
    if (!unitId) return;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const schedule = () => {
      if (timer) clearTimeout(timer);
      timer = setTimeout(() => { void load(true); }, 350);
    };
    const onVisible = () => { if (document.visibilityState === 'visible') schedule(); };
    const unsubscribe = subscribeRentalChanges(unitId, schedule);
    window.addEventListener('focus', schedule);
    document.addEventListener('visibilitychange', onVisible);
    return () => {
      if (timer) clearTimeout(timer);
      unsubscribe();
      window.removeEventListener('focus', schedule);
      document.removeEventListener('visibilitychange', onVisible);
    };
  }, [rental?.unit?.id, tenancyId]);
  useEffect(() => () => {
    for (const entry of objectUrls.current.values()) {
      clearTimeout(entry.timer);
      URL.revokeObjectURL(entry.url);
    }
    objectUrls.current.clear();
  }, []);

  async function search(event: FormEvent) {
    event.preventDefault();
    const trimmed = query.trim();
    if (!trimmed) { clearSearch(); return; }
    const searchVersion = ++searchRequestVersion.current;
    setSearching(true);
    setDownloadError(false);
    try {
      const rows = await searchMyRentalItems(rentalRef.current?.tenancy.id ?? tenancyId ?? '', trimmed.slice(0, 120));
      if (searchVersion !== searchRequestVersion.current) return;
      setSearchIds(rows.map(row => row.id));
      setAppliedQuery(trimmed);
      appliedQueryRef.current = trimmed;
    } catch {
      if (searchVersion === searchRequestVersion.current) setError(true);
    } finally {
      if (searchVersion === searchRequestVersion.current) setSearching(false);
    }
  }

  function clearSearch() {
    searchRequestVersion.current += 1;
    setSearching(false);
    setQuery('');
    setAppliedQuery('');
    appliedQueryRef.current = '';
    setSearchIds(null);
  }

  async function download(attachmentId: string, filename: string) {
    setDownloadingId(attachmentId);
    setDownloadError(false);
    try {
      const file = await downloadRentalAttachment(attachmentId);
      const url = URL.createObjectURL(file.blob);
      const existing = objectUrls.current.get(attachmentId);
      if (existing) {
        clearTimeout(existing.timer);
        URL.revokeObjectURL(existing.url);
      }
      const timer = window.setTimeout(() => {
        URL.revokeObjectURL(url);
        objectUrls.current.delete(attachmentId);
      }, 60_000);
      objectUrls.current.set(attachmentId, { url, timer });
      const anchor = document.createElement('a');
      anchor.href = url;
      anchor.download = file.name || filename;
      anchor.rel = 'noopener';
      document.body.appendChild(anchor);
      anchor.click();
      anchor.remove();
    } catch {
      setDownloadError(true);
    } finally {
      setDownloadingId(null);
    }
  }

  const visibleItems = useMemo(() => {
    if (!rental) return [];
    if (!searchIds) return rental.items;
    const ids = new Set(searchIds);
    return rental.items.filter(item => ids.has(item.id));
  }, [rental, searchIds]);

  const groups = useMemo(() => {
    const result = new Map<string, RentalItem[]>();
    for (const item of visibleItems) {
      const rows = result.get(item.category) ?? [];
      rows.push(item);
      result.set(item.category, rows);
    }
    return [...result.entries()];
  }, [visibleItems]);

  if (loading) return <Card className="rental-view"><StatePanel icon="home" title={t('rental.title')} body={t('common.loading')} /></Card>;
  if (error || !rental) return <Card className="rental-view"><StatePanel tone="danger" icon="bell" title={t('gallery.errorTitle')} body={t('gallery.errorBody')} action={<Button variant="secondary" onClick={() => void load()}>{t('common.refresh')}</Button>} /></Card>;

  return <section className="rental-view" data-testid="my-rental" aria-label={t('rental.title')}>
    <Card className="rental-address-card">
      <span className="rental-address-icon"><svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" aria-hidden="true"><path d="m3 11 9-8 9 8" /><path d="M5 10v10h14V10" /><path d="M9 20v-6h6v6" /></svg></span>
      <div><span className="eyebrow">{t('rental.yourHome')}</span><h2>{rental.unit?.name ?? rental.property.name}</h2><p>{formatRentalAddress(rental.property)}</p><Badge tone="success">{t(rental.tenancy.role === 'tenant' ? 'home.roleTenant' : 'visibility.coTenant')}</Badge></div>
    </Card>

    <RentalPhotoGallery key={rental.tenancy.id} photos={rental.photos ?? []} tenancyId={rental.tenancy.id} />

    <Card className="rental-guide">
      <div className="rental-guide__heading"><div><h2>{t('rental.guideTitle')}</h2><p>{t('rental.guideSubtitle')}</p></div><Badge>{t('rental.sharedCount', { count: rental.items.length })}</Badge></div>
      <form className="rental-search" role="search" onSubmit={search}>
        <label htmlFor="rental-search">{t('rental.searchLabel')}</label>
        <div><input id="rental-search" type="search" value={query} maxLength={120} placeholder={t('rental.searchPlaceholder')} onChange={event => setQuery(event.target.value)} /></div>
        <Button type="submit" variant="secondary" disabled={searching || !query.trim()}>{searching ? t('common.loading') : t('rental.search')}</Button>
        {(appliedQuery || searching) && <button type="button" className="text-button" onClick={clearSearch}>{t('rental.clearSearch')}</button>}
      </form>
      {refreshError && <p className="form-error" role="status">{t('rental.refreshError')}</p>}
      {downloadError && <p className="form-error" role="alert">{t('rental.downloadError')}</p>}

      {!rental.items.length ? <StatePanel icon="shield" title={t('rental.emptyTitle')} body={t('rental.emptyBody')} /> : visibleItems.length === 0 ? <StatePanel icon="key" title={t('rental.noResultsTitle')} body={t('rental.noResultsBody', { query: appliedQuery })} /> : <div className="rental-groups">
        {groups.map(([category, items]) => <section key={category} className="rental-group" aria-labelledby={`rental-category-${category}`}>
          <h3 id={`rental-category-${category}`}>{t(categoryKey(category))}<span>{items.length}</span></h3>
          {items.map(item => <article key={item.id} className="rental-item" data-testid="rental-item">
            <h4>{item.title}</h4>
            {item.body && <p className="rental-item__body">{item.body}</p>}
            {item.attachments.length > 0 && <ul className="rental-attachments" aria-label={t('property.attachments')}>
              {item.attachments.map(file => <li key={file.id}>
                <button type="button" disabled={downloadingId === file.id} onClick={() => void download(file.id, file.original_name)} aria-label={t('rental.downloadAttachment', { name: file.original_name })}>
                  <svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" aria-hidden="true"><path d="M14 3H6v18h12V7l-4-4Z" /><path d="M14 3v4h4M12 11v6m-2-2 2 2 2-2" /></svg>
                  <span>{file.original_name}</span><small>{formatAttachmentSize(file.size_bytes)}</small><strong>{downloadingId === file.id ? t('common.loading') : t('property.openAttachment')}</strong>
                </button>
              </li>)}
            </ul>}
          </article>)}
        </section>)}
      </div>}
    </Card>
    <p className="rental-separate-note">{t('rental.separateNote')}</p>
  </section>;
}
