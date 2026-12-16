import { useEffect, useRef, useState } from 'react';
import { Badge, Button } from '../../components/ui';
import {
  createUuid, listUnitPhotos, registerUnitPhoto, removeFailedPhotoObject,
  setUnitPhotoCover, sortPhotos, updateUnitPhoto, uploadPhotoObject,
  type UnitPhoto,
} from '../../data/propertyV2';
import type { PropertyTranslator } from './propertyCopy';
import { prepareUnitPhoto } from './photoFiles';
import { PhotoEditForm } from './PhotoEditForm';
import { PhotoThumbnail } from './PhotoThumbnail';
import { FormNotice } from './PropertyFields';

const MAX_BATCH = 20;

type Props = { propertyId: string; unitId: string | null; t: PropertyTranslator };

export function PhotosPanel({ propertyId, unitId, t }: Props) {
  const inputRef = useRef<HTMLInputElement>(null);
  const [photos, setPhotos] = useState<UnitPhoto[]>([]);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState(false);
  const [uploading, setUploading] = useState(false);
  const [uploadDone, setUploadDone] = useState(0);
  const [uploadTotal, setUploadTotal] = useState(0);
  const [actionId, setActionId] = useState<string | null>(null);
  const [editingId, setEditingId] = useState<string | null>(null);
  const [showArchived, setShowArchived] = useState(false);
  const [actionError, setActionError] = useState(false);
  const [uploadError, setUploadError] = useState(false);
  const [notice, setNotice] = useState('');

  async function load() {
    setLoading(true);
    setLoadError(false);
    try {
      setPhotos(await listUnitPhotos(propertyId, unitId));
    } catch {
      setLoadError(true);
    } finally {
      setLoading(false);
    }
  }

  useEffect(() => { void load(); }, [propertyId, unitId]);

  const active = photos.filter(photo => !photo.archived_at);
  const archived = photos.filter(photo => Boolean(photo.archived_at));

  function upsert(photo: UnitPhoto) {
    setPhotos(current => sortPhotos(current.some(row => row.id === photo.id)
      ? current.map(row => row.id === photo.id ? photo : row)
      : [...current, photo]));
  }

  async function upload(files: FileList | null) {
    const selected = Array.from(files ?? []).slice(0, MAX_BATCH);
    if (!selected.length || uploading) return;
    setUploading(true);
    setUploadError(false);
    setNotice('');
    setUploadTotal(selected.length);
    setUploadDone(0);
    let failures = 0;
    let successes = 0;
    for (const file of selected) {
      let storagePath: string | null = null;
      try {
        const prepared = await prepareUnitPhoto(file);
        const id = createUuid();
        storagePath = await uploadPhotoObject(propertyId, unitId, id, prepared.extension, prepared.blob);
        const nextOrder = Math.min(9_999, (active.reduce((max, photo) => Math.max(max, photo.sort_order), -1) + 1) + uploadDone);
        const created = await registerUnitPhoto({
          id,
          property_id: propertyId,
          unit_id: unitId,
          storage_path: storagePath,
          caption: '',
          sort_order: nextOrder,
          is_cover: active.length === 0 && successes === 0,
          shared_with_tenants: false,
          width: prepared.width,
          height: prepared.height,
          size_bytes: prepared.blob.size,
        });
        upsert(created);
        successes += 1;
      } catch {
        failures += 1;
        if (storagePath) await removeFailedPhotoObject(storagePath);
      }
      setUploadDone(done => done + 1);
    }
    if (failures) setUploadError(true);
    else setNotice(t('property.photo.uploaded'));
    setUploading(false);
    if (inputRef.current) inputRef.current.value = '';
  }

  async function toggleSharing(photo: UnitPhoto, shared: boolean) {
    setActionId(photo.id);
    setActionError(false);
    setNotice('');
    // Reflect the explicit opt-in immediately; a failed write restores server truth.
    const previous = photo.shared_with_tenants;
    upsert({ ...photo, shared_with_tenants: shared });
    try {
      const updated = await updateUnitPhoto(photo, propertyId, unitId, { shared_with_tenants: shared });
      upsert(updated);
    } catch {
      upsert({ ...photo, shared_with_tenants: previous });
      setActionError(true);
    } finally {
      setActionId(null);
    }
  }

  async function saveDetails(photo: UnitPhoto, caption: string, sortOrder: number) {
    setActionError(false);
    try {
      const updated = await updateUnitPhoto(photo, propertyId, unitId, { caption, sort_order: sortOrder });
      upsert(updated);
      setEditingId(null);
      setNotice(t('property.photo.saved'));
    } catch (error) {
      setActionError(true);
      throw error;
    }
  }

  async function makeCover(photo: UnitPhoto) {
    setActionId(photo.id);
    setActionError(false);
    try {
      await setUnitPhotoCover(photo, propertyId, unitId);
      setPhotos(current => current.map(row => ({ ...row, is_cover: row.id === photo.id })));
      setNotice(t('property.photo.saved'));
    } catch {
      setActionError(true);
    } finally {
      setActionId(null);
    }
  }

  async function archive(photo: UnitPhoto, archived: boolean) {
    setActionId(photo.id);
    setActionError(false);
    setNotice('');
    try {
      const updated = await updateUnitPhoto(photo, propertyId, unitId, {
        archived_at: archived ? new Date().toISOString() : null,
        ...(archived && photo.is_cover ? { is_cover: false } : {}),
        ...(!archived && active.length === 0 && photos.filter(row => row.archived_at).length === 1 ? { is_cover: true } : {}),
      });
      upsert(updated);
      if (editingId === photo.id) setEditingId(null);
    } catch {
      setActionError(true);
    } finally {
      setActionId(null);
    }
  }

  if (loading) return <div className="pv2-state" role="status">{t('property.common.loading')}</div>;
  if (loadError) return <div className="pv2-state pv2-state--error" role="alert">
    <p>{t('property.photo.loadError')}</p>
    <Button variant="secondary" onClick={() => void load()}>{t('property.common.retry')}</Button>
  </div>;

  function renderPhoto(photo: UnitPhoto) {
    const caption = photo.caption || t('property.photo.captionFallback');
    const editing = editingId === photo.id;
    return <article key={photo.id} className={`pv2-photo-card ${photo.archived_at ? 'is-archived' : ''}`} data-testid={`photo-${photo.id}`}>
      <div className="pv2-photo-thumb">
        <PhotoThumbnail photo={photo} propertyId={propertyId} unitId={unitId} t={t} />
        {photo.is_cover && !photo.archived_at && <span className="pv2-photo-cover">{t('property.photo.cover')}</span>}
      </div>
      <div className="pv2-photo-card__body">
        <div className="pv2-badges">
          <Badge tone={photo.shared_with_tenants && !photo.archived_at ? 'info' : 'neutral'}>
            {photo.archived_at ? t('property.common.archived') : photo.shared_with_tenants ? t('property.common.shared') : t('property.common.private')}
          </Badge>
          <span className="pv2-photo-order">{t('property.photo.sortLabel', { order: photo.sort_order })}</span>
        </div>
        <h3>{caption}</h3>

        {!photo.archived_at && <label className="pv2-share-row">
          <input type="checkbox" role="switch" checked={photo.shared_with_tenants} disabled={actionId === photo.id || uploading}
            aria-label={t('property.photo.shareSwitch', { caption })}
            onChange={event => void toggleSharing(photo, event.target.checked)} />
          <span>{t('property.photo.share')}</span>
        </label>}
        <p className="pv2-hint">{t('property.photo.shareHint')}</p>
        {photo.archived_at && <p className="pv2-hint">{t('property.photo.archivedHint')}</p>}

        {editing ? <PhotoEditForm caption={photo.caption} sortOrder={photo.sort_order} busy={actionId === photo.id}
          t={t} onCancel={() => setEditingId(null)} onSave={(nextCaption, order) => saveDetails(photo, nextCaption, order)} /> : <div className="pv2-card-actions">
          <Button type="button" variant="secondary" disabled={actionId === photo.id || uploading} onClick={() => {
            setEditingId(photo.id);
            setActionError(false);
          }} aria-label={`${t('property.photo.edit')}: ${caption}`}>{t('property.common.edit')}</Button>
          {!photo.is_cover && !photo.archived_at && <Button type="button" variant="ghost" disabled={actionId === photo.id || uploading}
            onClick={() => void makeCover(photo)}>{t('property.photo.setCover')}</Button>}
          <Button type="button" variant="ghost" disabled={actionId === photo.id || uploading} onClick={() => void archive(photo, !photo.archived_at)}
            aria-label={`${photo.archived_at ? t('property.photo.restore') : t('property.photo.archive')}: ${caption}`}>
            {photo.archived_at ? t('property.common.restore') : t('property.common.archive')}
          </Button>
        </div>}
      </div>
    </article>;
  }

  return <section className="pv2-photos" aria-label={t('property.photo.title')}>
    <div className="pv2-upload-bar">
      <input ref={inputRef} className="pv2-visually-hidden" type="file" multiple
        accept="image/jpeg,image/png,image/webp,.jpg,.jpeg,.png,.webp"
        aria-label={t('property.photo.add')} disabled={uploading}
        onChange={event => void upload(event.target.files)} />
      <Button type="button" icon="plus" disabled={uploading} onClick={() => inputRef.current?.click()}>{t('property.photo.add')}</Button>
      <p className="pv2-hint">{t('property.photo.hint')}</p>
    </div>
    {uploading && <div className="pv2-upload-progress" role="status" aria-live="polite">
      <progress max={Math.max(1, uploadTotal)} value={uploadDone} />
      <span>{t('property.photo.uploadProgress', { done: uploadDone, total: uploadTotal })}</span>
    </div>}
    {uploadError && <FormNotice tone="error">{t('property.photo.uploadError')}</FormNotice>}
    {actionError && <FormNotice tone="error">{t('property.common.actionError')}</FormNotice>}
    {notice && <FormNotice tone="success">{notice}</FormNotice>}

    {active.length === 0 && archived.length === 0 ? <div className="pv2-empty">
      <h3>{t('property.photo.empty')}</h3>
    </div> : <div className="pv2-photo-grid">{active.map(renderPhoto)}</div>}

    {archived.length > 0 && <section className="pv2-archived">
      <Button type="button" variant="ghost" aria-expanded={showArchived} aria-controls="pv2-archived-photos"
        onClick={() => setShowArchived(value => !value)}>
        {t('property.photo.archivedSection', { count: archived.length })}
      </Button>
      {showArchived && <div id="pv2-archived-photos" className="pv2-photo-grid">{archived.map(renderPhoto)}</div>}
    </section>}
  </section>;
}
