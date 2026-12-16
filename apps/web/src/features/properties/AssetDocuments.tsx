import { useEffect, useRef, useState } from 'react';
import { Button } from '../../components/ui';
import {
  deleteAssetDocument, downloadAssetDocument, listAssetDocuments, uploadAssetDocument,
  type AssetDocument, type PropertyAsset,
} from '../../data/propertyV2';
import type { PropertyTranslator } from './propertyCopy';
import { FormNotice } from './PropertyFields';

type Props = { asset: PropertyAsset; t: PropertyTranslator };

function formatBytes(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${Math.round(bytes / 1024)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

function saveBlob(blob: Blob, name: string) {
  const url = URL.createObjectURL(blob);
  const anchor = document.createElement('a');
  anchor.href = url;
  anchor.download = name;
  anchor.rel = 'noopener';
  document.body.appendChild(anchor);
  anchor.click();
  anchor.remove();
  window.setTimeout(() => URL.revokeObjectURL(url), 60_000);
}

export function AssetDocuments({ asset, t }: Props) {
  const inputRef = useRef<HTMLInputElement>(null);
  const deleteInFlight = useRef(false);
  const [documents, setDocuments] = useState<AssetDocument[]>([]);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState(false);
  const [uploading, setUploading] = useState(false);
  const [uploadError, setUploadError] = useState(false);
  const [uploaded, setUploaded] = useState(false);
  const [openingId, setOpeningId] = useState<string | null>(null);
  const [openError, setOpenError] = useState(false);
  const [deletingId, setDeletingId] = useState<string | null>(null);
  const [deleteError, setDeleteError] = useState(false);
  const [deleted, setDeleted] = useState(false);

  async function load() {
    setLoading(true);
    setLoadError(false);
    try {
      setDocuments(await listAssetDocuments(asset));
    } catch {
      setLoadError(true);
    } finally {
      setLoading(false);
    }
  }

  useEffect(() => { void load(); }, [asset.id]);

  async function upload(file: File | undefined) {
    if (!file || uploading) return;
    setUploading(true);
    setUploadError(false);
    setUploaded(false);
    try {
      const created = await uploadAssetDocument(asset, file);
      setDocuments(current => [created, ...current]);
      setUploaded(true);
    } catch {
      setUploadError(true);
    } finally {
      setUploading(false);
      if (inputRef.current) inputRef.current.value = '';
    }
  }

  async function remove(document: AssetDocument) {
    if (deleteInFlight.current || uploading) return;
    if (!window.confirm(`${t('property.document.deleteTitle', { name: document.original_name })}\n\n${t('property.document.deleteMessage')}`)) return;
    deleteInFlight.current = true;
    setDeletingId(document.id);
    setDeleteError(false);
    setDeleted(false);
    try {
      await deleteAssetDocument(document, asset);
      setDocuments(current => current.filter(row => row.id !== document.id));
      setDeleted(true);
    } catch {
      setDeleteError(true);
    } finally {
      deleteInFlight.current = false;
      setDeletingId(null);
    }
  }

  async function open(document: AssetDocument) {
    setOpeningId(document.id);
    setOpenError(false);
    try {
      const blob = await downloadAssetDocument(document, asset);
      saveBlob(blob, document.original_name);
    } catch {
      setOpenError(true);
    } finally {
      setOpeningId(null);
    }
  }

  return <section className="pv2-documents" aria-label={t('property.asset.documents')}>
    <p className="pv2-hint">{t('property.asset.documentsHint')}</p>
    <div className="pv2-document-actions">
      <input
        ref={inputRef}
        className="pv2-visually-hidden"
        type="file"
        accept="image/jpeg,image/png,image/webp,application/pdf,.jpg,.jpeg,.png,.webp,.pdf"
        aria-label={t('property.asset.uploadDocument')}
        disabled={uploading || deletingId !== null}
        onChange={event => void upload(event.target.files?.[0])}
      />
      <Button type="button" variant="secondary" disabled={uploading || deletingId !== null} onClick={() => inputRef.current?.click()}>
        {uploading ? t('property.asset.uploadingDocument') : t('property.asset.uploadDocument')}
      </Button>
    </div>
    {uploadError && <FormNotice tone="error">{t('property.asset.documentError')}</FormNotice>}
    {uploaded && <FormNotice tone="success">{t('property.asset.documentUploaded')}</FormNotice>}
    {openError && <FormNotice tone="error">{t('property.asset.documentOpenError')}</FormNotice>}
    {deleteError && <FormNotice tone="error">{t('property.document.deleteError')}</FormNotice>}
    {deleted && <FormNotice tone="success">{t('property.document.deleted')}</FormNotice>}
    {loading ? <p className="pv2-hint" role="status">{t('property.common.loading')}</p> : loadError ? <div>
      <FormNotice tone="error">{t('property.common.loadError')}</FormNotice>
      <Button type="button" variant="ghost" onClick={() => void load()}>{t('property.common.retry')}</Button>
    </div> : documents.length === 0 ? <p className="pv2-empty-small">{t('property.asset.documentsEmpty')}</p> : <ul className="pv2-document-list">
      {documents.map(document => <li key={document.id}>
        <span className="pv2-document-icon" aria-hidden="true">{document.mime_type === 'application/pdf' ? 'PDF' : 'IMG'}</span>
        <span className="pv2-document-copy"><strong>{document.original_name}</strong><small>{formatBytes(document.size_bytes)}</small></span>
        <Button type="button" variant="ghost" disabled={openingId === document.id || deletingId !== null} onClick={() => void open(document)}>
          {openingId === document.id ? t('property.common.loading') : t('property.common.download')}
        </Button>
        <Button type="button" variant="ghost" className="house-delete-button"
          aria-label={t('property.document.delete', { name: document.original_name })}
          disabled={deletingId !== null || uploading} onClick={() => void remove(document)}>
          {deletingId === document.id ? t('property.common.deleting') : t('property.common.delete')}
        </Button>
      </li>)}
    </ul>}
  </section>;
}
