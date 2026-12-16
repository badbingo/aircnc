import { useEffect, useRef, useState } from 'react';
import { Button, Card } from '../../components/ui';
import { useI18n } from '../../lib/i18n';
import type { RentalPhoto } from '../../data/rentals';
import { downloadRentalPhoto } from './rentalPhotos';

type PhotoEntry = {
  tenancyId: string;
  path: string;
  status: 'loading' | 'ready' | 'error';
  url?: string;
};

function photoSignature(photos: RentalPhoto[]): string {
  return photos.map(photo => `${photo.id}:${photo.storage_path}`).join('|');
}

function HomeEmptyIllustration() {
  return <svg className="rental-home-empty__illustration" viewBox="0 0 360 190" fill="none" aria-hidden="true">
    <circle cx="286" cy="47" r="24" fill="#E7C77D" opacity=".72" />
    <path d="M48 157c54-13 102-12 148 1 38 11 76 10 116-2" stroke="#B8C9B4" strokeWidth="2" strokeLinecap="round" />
    <path d="M102 88 177 31l75 57" stroke="#245B49" strokeWidth="4" strokeLinecap="round" strokeLinejoin="round" />
    <path d="M116 79v76h122V79" fill="#FFFEF8" stroke="#245B49" strokeWidth="3" strokeLinejoin="round" />
    <path d="M164 155v-43h31v43" fill="#DCE8D4" stroke="#245B49" strokeWidth="3" strokeLinejoin="round" />
    <rect x="130" y="96" width="23" height="24" rx="3" fill="#E8EFE1" stroke="#245B49" strokeWidth="2.5" />
    <rect x="205" y="96" width="19" height="24" rx="3" fill="#E8EFE1" stroke="#245B49" strokeWidth="2.5" />
    <path d="M141.5 97v22M131 108h21M214.5 97v22M206 108h17" stroke="#91AA94" strokeWidth="1.5" />
    <path d="M83 154v-31M83 135c-13 1-19-7-19-17 12-1 19 5 19 17ZM83 143c12 0 18-7 18-17-11-1-18 5-18 17Z" fill="#A9C3A4" stroke="#527C61" strokeWidth="2" strokeLinejoin="round" />
    <path d="M73 154h21l-3 17H76l-3-17Z" fill="#D7B27C" stroke="#8C7047" strokeWidth="2" strokeLinejoin="round" />
    <path d="M267 154v-25M267 139c-10 0-15-6-15-14 10-1 15 5 15 14ZM267 145c10 0 16-6 16-14-10-1-16 5-16 14Z" fill="#B7CDAD" stroke="#527C61" strokeWidth="2" strokeLinejoin="round" />
    <path d="M258 154h19l-3 15h-13l-3-15Z" fill="#D7B27C" stroke="#8C7047" strokeWidth="2" strokeLinejoin="round" />
    <path d="M154 169h53M180 156l-10 14h23l-13-14Z" stroke="#C2B493" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
    <path d="M59 57h20M69 47v20M294 101h16M302 93v16" stroke="#A8BCA5" strokeWidth="2" strokeLinecap="round" />
  </svg>;
}

function PhotoPlaceholder({ status, label }: { status: PhotoEntry['status'] | undefined; label: string }) {
  return <span className={`rental-photo-placeholder rental-photo-placeholder--${status ?? 'loading'}`}>
    {status === 'error' ? <svg width="25" height="25" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.6" aria-hidden="true"><rect x="3" y="4" width="18" height="16" rx="3" /><circle cx="9" cy="10" r="2" /><path d="m4 17 5-5 4 4 3-3 4 4" /><path d="m3 3 18 18" /></svg> : <svg width="25" height="25" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.6" aria-hidden="true"><rect x="3" y="4" width="18" height="16" rx="3" /><circle cx="9" cy="10" r="2" /><path d="m4 17 5-5 4 4 3-3 4 4" /></svg>}
    <small>{label}</small>
  </span>;
}

export function RentalPhotoGallery({ photos, tenancyId }: { photos: RentalPhoto[]; tenancyId: string }) {
  const { t } = useI18n();
  const [entries, setEntries] = useState<Record<string, PhotoEntry>>({});
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [expanded, setExpanded] = useState(false);
  const entriesRef = useRef(new Map<string, PhotoEntry>());
  const controllersRef = useRef(new Map<string, AbortController>());
  const versionsRef = useRef(new Map<string, number>());
  const photosRef = useRef(photos);
  const epochRef = useRef(0);
  const previousTenancyRef = useRef(tenancyId);
  const signature = photoSignature(photos);
  photosRef.current = photos;

  function publish() {
    setEntries(Object.fromEntries(entriesRef.current));
  }

  function invalidate(photoId: string) {
    const version = (versionsRef.current.get(photoId) ?? 0) + 1;
    versionsRef.current.set(photoId, version);
    controllersRef.current.get(photoId)?.abort();
    controllersRef.current.delete(photoId);
    return version;
  }

  async function loadPhoto(photo: RentalPhoto) {
    const version = invalidate(photo.id);
    const epoch = epochRef.current;
    const controller = new AbortController();
    controllersRef.current.set(photo.id, controller);
    const previous = entriesRef.current.get(photo.id);
    if (previous?.url) URL.revokeObjectURL(previous.url);
    entriesRef.current.set(photo.id, { tenancyId, path: photo.storage_path, status: 'loading' });
    publish();
    try {
      const blob = await downloadRentalPhoto(photo.storage_path, controller.signal);
      const currentPhoto = photosRef.current.find(candidate => candidate.id === photo.id);
      if (
        versionsRef.current.get(photo.id) !== version
        || epochRef.current !== epoch
        || !currentPhoto
        || currentPhoto.storage_path !== photo.storage_path
      ) return;
      const url = URL.createObjectURL(blob);
      entriesRef.current.set(photo.id, { tenancyId, path: photo.storage_path, status: 'ready', url });
      publish();
    } catch {
      const currentPhoto = photosRef.current.find(candidate => candidate.id === photo.id);
      if (
        versionsRef.current.get(photo.id) !== version
        || epochRef.current !== epoch
        || !currentPhoto
        || currentPhoto.storage_path !== photo.storage_path
      ) return;
      entriesRef.current.set(photo.id, { tenancyId, path: photo.storage_path, status: 'error' });
      publish();
    } finally {
      if (controllersRef.current.get(photo.id) === controller) controllersRef.current.delete(photo.id);
    }
  }

  useEffect(() => {
    const tenancyChanged = previousTenancyRef.current !== tenancyId;
    previousTenancyRef.current = tenancyId;
    if (tenancyChanged) epochRef.current += 1;
    const visible = new Map(photos.map(photo => [photo.id, photo]));
    let pruned = false;
    for (const [id, entry] of entriesRef.current) {
      const photo = visible.get(id);
      if (tenancyChanged || !photo || photo.storage_path !== entry.path) {
        invalidate(id);
        if (entry.url) URL.revokeObjectURL(entry.url);
        entriesRef.current.delete(id);
        pruned = true;
      }
    }
    for (const photo of photos) {
      if (!entriesRef.current.has(photo.id)) void loadPhoto(photo);
    }
    if (pruned) publish();
    // The signature intentionally represents the visible id/path collection;
    // caption-only changes must not restart private image downloads.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [signature, tenancyId]);

  useEffect(() => {
    setExpanded(false);
  }, [tenancyId]);

  useEffect(() => () => {
    epochRef.current += 1;
    for (const [id, controller] of controllersRef.current) {
      controller.abort();
      versionsRef.current.set(id, (versionsRef.current.get(id) ?? 0) + 1);
    }
    controllersRef.current.clear();
    for (const entry of entriesRef.current.values()) {
      if (entry.url) URL.revokeObjectURL(entry.url);
    }
    entriesRef.current.clear();
  }, []);

  if (photos.length === 0) {
    return <Card className="rental-home-empty" data-testid="rental-photo-empty">
      <div className="rental-home-empty__copy">
        <span className="eyebrow">{t('rental.home.emptyEyebrow')}</span>
        <h3>{t('rental.home.emptyTitle')}</h3>
        <p>{t('rental.home.emptyBody')}</p>
        <span className="rental-home-empty__note"><svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" aria-hidden="true"><rect x="5" y="10" width="14" height="11" rx="2" /><path d="M8 10V7a4 4 0 0 1 8 0v3" /></svg>{t('rental.home.emptyNote')}</span>
      </div>
      <HomeEmptyIllustration />
    </Card>;
  }

  const selectedIndex = Math.max(0, photos.findIndex(photo => photo.id === selectedId));
  const selected = photos[selectedIndex];
  const selectedEntry = entries[selected.id]?.tenancyId === tenancyId ? entries[selected.id] : undefined;
  const selectedCaption = selected.caption || t('rental.photo.captionFallback');
  const allPhotosId = 'rental-photo-all';

  function selectRelative(direction: number) {
    setSelectedId(photos[(selectedIndex + direction + photos.length) % photos.length].id);
  }

  return <Card className="rental-photo-card" data-testid="rental-photo-gallery">
    <section className="rental-photo-stage" aria-label={t('rental.photo.galleryLabel')} aria-live="polite" aria-atomic="true">
      {selectedEntry?.status === 'ready' && selectedEntry.url
        ? <img className="rental-photo-stage__image" src={selectedEntry.url} alt={selectedCaption} width={selected.width ?? undefined} height={selected.height ?? undefined} decoding="async" />
        : <PhotoPlaceholder status={selectedEntry?.status} label={t(selectedEntry?.status === 'error' ? 'rental.photo.errorTitle' : 'rental.photo.loading')} />}
      <div className="rental-photo-stage__shade" aria-hidden="true" />
      <div className="rental-photo-stage__top">
        <span className="rental-photo-float-badge"><svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" aria-hidden="true"><rect x="3" y="4" width="18" height="16" rx="3" /><circle cx="9" cy="10" r="2" /><path d="m4 17 5-5 4 4 3-3 4 4" /></svg>{t('rental.photo.galleryLabel')}</span>
        <span className="rental-photo-count">{t('rental.photo.count', { current: selectedIndex + 1, total: photos.length })}</span>
      </div>
      {selected.is_cover && <span className="rental-photo-cover">{t('rental.photo.cover')}</span>}
      {photos.length > 1 && <>
        <button type="button" className="rental-photo-arrow rental-photo-arrow--previous" onClick={() => selectRelative(-1)} aria-label={t('rental.photo.previous')}>
          <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true"><path d="m15 18-6-6 6-6" /></svg>
        </button>
        <button type="button" className="rental-photo-arrow rental-photo-arrow--next" onClick={() => selectRelative(1)} aria-label={t('rental.photo.next')}>
          <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true"><path d="m9 18 6-6-6-6" /></svg>
        </button>
      </>}
      {selectedEntry?.status === 'error' && <div className="rental-photo-error" role="alert">
        <h3>{t('rental.photo.errorTitle')}</h3>
        <p>{t('rental.photo.errorBody')}</p>
        <Button type="button" variant="secondary" onClick={() => void loadPhoto(selected)}>{t('rental.photo.retry')}</Button>
      </div>}
    </section>

    <div className="rental-photo-captionbar">
      <p>{selectedCaption}</p>
      {photos.length > 1 && <button type="button" className="text-button rental-photo-expand" aria-expanded={expanded} aria-controls={allPhotosId} onClick={() => setExpanded(current => !current)}>
        {expanded ? t('rental.photo.collapse') : t('rental.photo.expand', { count: photos.length })}
        <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.9" aria-hidden="true" style={{ transform: expanded ? 'rotate(180deg)' : undefined }}><path d="m6 9 6 6 6-6" /></svg>
      </button>}
    </div>

    {photos.length > 1 && <div className="rental-photo-thumbs" aria-label={t('rental.photo.galleryLabel')}>
      {photos.map((photo, index) => {
        const entry = entries[photo.id]?.tenancyId === tenancyId ? entries[photo.id] : undefined;
        const caption = photo.caption || t('rental.photo.captionFallback');
        return <button
          key={photo.id}
          type="button"
          className={`rental-photo-thumb ${photo.id === selected.id ? 'is-selected' : ''}`}
          aria-label={t('rental.photo.view', { caption })}
          aria-pressed={photo.id === selected.id}
          onClick={() => setSelectedId(photo.id)}
        >
          {entry?.status === 'ready' && entry.url
            ? <img src={entry.url} alt="" decoding="async" />
            : <PhotoPlaceholder status={entry?.status} label={t(entry?.status === 'error' ? 'rental.photo.errorTitle' : 'rental.photo.loading')} />}
          {entry?.status === 'error' && <span className="rental-photo-thumb__dot" aria-hidden="true" />}
          <span className="rental-photo-thumb__number">{index + 1}</span>
        </button>;
      })}
    </div>}

    {expanded && <div id={allPhotosId} className="rental-photo-all" role="region" aria-label={t('rental.photo.allLabel')}>
      {photos.map((photo, index) => {
        const entry = entries[photo.id]?.tenancyId === tenancyId ? entries[photo.id] : undefined;
        const caption = photo.caption || t('rental.photo.captionFallback');
        return <figure key={photo.id} className={photo.id === selected.id ? 'is-selected' : ''}>
          <button type="button" aria-label={t('rental.photo.view', { caption })} aria-pressed={photo.id === selected.id} onClick={() => setSelectedId(photo.id)}>
            {entry?.status === 'ready' && entry.url
              ? <img src={entry.url} alt={caption} loading="lazy" decoding="async" />
              : <PhotoPlaceholder status={entry?.status} label={t(entry?.status === 'error' ? 'rental.photo.errorTitle' : 'rental.photo.loading')} />}
          </button>
          <figcaption>{caption}<span>{index + 1}</span></figcaption>
        </figure>;
      })}
    </div>}
  </Card>;
}
