import { useEffect, useRef, useState } from 'react';
import { downloadOwnerPhoto, type UnitPhoto } from '../../data/propertyV2';
import type { PropertyTranslator } from './propertyCopy';

type Entry = { status: 'loading' | 'ready' | 'error'; url: string | null };

/**
 * Private object URLs are scoped to this component instance. Changing photo
 * path/unit or unmounting aborts the request and revokes the previous URL.
 */
export function PhotoThumbnail({ photo, propertyId, unitId, t }: { photo: UnitPhoto; propertyId: string; unitId: string | null; t: PropertyTranslator }) {
  const [entry, setEntry] = useState<Entry>({ status: 'loading', url: null });
  const [attempt, setAttempt] = useState(0);
  const urlRef = useRef<string | null>(null);

  useEffect(() => {
    const controller = new AbortController();
    let active = true;
    if (urlRef.current) URL.revokeObjectURL(urlRef.current);
    urlRef.current = null;
    setEntry({ status: 'loading', url: null });
    void downloadOwnerPhoto(propertyId, unitId, photo.storage_path, controller.signal)
      .then(blob => {
        if (!active) return;
        const url = URL.createObjectURL(blob);
        urlRef.current = url;
        setEntry({ status: 'ready', url });
      })
      .catch(() => {
        if (active) setEntry({ status: 'error', url: null });
      });
    return () => {
      active = false;
      controller.abort();
      if (urlRef.current) URL.revokeObjectURL(urlRef.current);
      urlRef.current = null;
    };
  }, [propertyId, unitId, photo.id, photo.storage_path, attempt]);

  if (entry.status === 'ready' && entry.url) {
    return <img className="pv2-photo-thumb__image" src={entry.url} alt={photo.caption || t('property.photo.captionFallback')} loading="lazy" decoding="async" />;
  }
  if (entry.status === 'error') {
    return <button type="button" className="pv2-photo-thumb__state" onClick={() => setAttempt(value => value + 1)}>
      <span>{t('property.photo.imageError')}</span>
      <small>{t('property.photo.retryImage')}</small>
    </button>;
  }
  return <span className="pv2-photo-thumb__state" role="status">{t('property.photo.loadingImage')}</span>;
}
