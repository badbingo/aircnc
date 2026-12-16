import { useCallback, useEffect, useRef, useState, type ChangeEvent, type FormEvent } from 'react';
import type { Session } from '@supabase/supabase-js';
import { Badge, Button, Card, StatePanel } from '../../components/ui';
import { Icon } from '../../components/Icon';
import { TranslateText } from '../translation/TranslateText';
import { useI18n, type CopyKey } from '../../lib/i18n';
import {
  addMaintenanceEvent,
  canWriteMaintenanceRequest,
  downloadMaintenanceAttachment,
  getMaintenanceRequest,
  listMaintenanceRequests,
  MaintenanceError,
  newClientId,
  newMaintenanceStoragePath,
  submitMaintenanceRequest,
  submitLandlordMaintenanceRequest,
  uploadMaintenanceFile,
  validMaintenancePhoto,
  type MaintenanceAttachment,
  type MaintenanceCategory,
  type MaintenanceEvent,
  type MaintenanceListItem,
  type MaintenanceRequest,
  type MaintenanceRole,
  type MaintenanceStatus,
  type MaintenanceSubmission,
  type MaintenanceUrgency,
} from '../../data/maintenance';
import {
  MaintenanceV2Error,
  normalizeCurrencyInput,
  parseMoneyInput,
  submitMaintenanceRequestV2,
  validateInitialQuoteWrite,
} from '../../data/maintenanceV2';
import { MaintenanceWorkflow } from './MaintenanceWorkflow';
import { MaintenancePolicyPanel, PolicyActionError } from './MaintenancePolicyPanel';
import { HouseRulesPanel } from './HouseRulesPanel';
import { useMaintenanceCopy } from './maintenanceV2Copy';
import { useDiscardConfirmation, useUnsavedChanges } from '../../lib/unsavedChanges';

const categories: MaintenanceCategory[] = ['plumbing', 'electrical', 'heating_cooling', 'appliance', 'lock_security', 'water_leak', 'pest', 'other'];
const urgencies: MaintenanceUrgency[] = ['routine', 'urgent', 'emergency'];

function categoryKey(value: string): CopyKey {
  const normalized = value.replaceAll('_', '-');
  return `maintenance.category.${normalized}` as CopyKey;
}
function statusKey(value: string): CopyKey {
  return `maintenance.status.${value.replaceAll('_', '-')}` as CopyKey;
}
function urgencyKey(value: string): CopyKey {
  return `maintenance.urgency.${value}` as CopyKey;
}
function errorKey(error: unknown): CopyKey {
  const code = error instanceof MaintenanceError ? String(error.code) : 'server';
  const map: Record<string, CopyKey> = {
    configuration: 'maintenance.error.configuration', network: 'maintenance.error.network',
    unauthorized: 'maintenance.error.unauthorized', forbidden: 'maintenance.error.forbidden',
    not_found: 'maintenance.error.not-found', response: 'maintenance.error.response',
    input: 'maintenance.error.input', photo: 'maintenance.error.photo',
    too_many_photos: 'maintenance.error.too-many-photos', conflict: 'maintenance.error.conflict',
    resolution_required: 'maintenance.error.resolution-required', reopen_required: 'maintenance.error.reopen-required',
    rate_limit: 'maintenance.error.rate-limit', server: 'maintenance.error.server',
  };
  return map[code] ?? 'maintenance.error.server';
}

function StatusBadge({ status }: { status: string }) {
  const { t } = useI18n();
  const mt = useMaintenanceCopy();
  const tone = status === 'resolved' ? 'success' : status === 'closed' || status === 'cancelled' ? 'neutral' : status === 'reopened' ? 'danger' : status === 'in_progress' ? 'info' : 'warning';
  const label = status === 'cancelled' ? mt('mt.status.cancelled') : t(statusKey(status));
  return <Badge tone={tone}>{label}</Badge>;
}

function UrgencyBadge({ urgency }: { urgency: string }) {
  const { t } = useI18n();
  return <span className={`mt-urgency mt-urgency--${urgency}`}>{t(urgencyKey(urgency))}</span>;
}

function EmergencyNote({ compact = false }: { compact?: boolean }) {
  const { t } = useI18n();
  return <div className={`mt-emergency ${compact ? 'mt-emergency--compact' : ''}`} role="note">
    <Icon name="bell" size={compact ? 17 : 21} />
    <div><strong>{t('maintenance.emergency.title')}</strong>{!compact && <p>{t('maintenance.emergency.body')}</p>}</div>
  </div>;
}

function formatDate(value: string | null | undefined, language: string): string {
  if (!value) return '';
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return '';
  return new Intl.DateTimeFormat(language === 'zh-Hans' ? 'zh-CN' : 'en-US', {
    month: 'short', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit',
  }).format(date);
}

type DraftPhoto = {
  localId: string;
  file: File;
  preview: string;
  storagePath?: string;
  state: 'ready' | 'uploading' | 'uploaded' | 'error';
};

function RequestComposer({ propertyId, unitId, tenancyId, role, userId, onCancel, onSubmitted, onDirtyChange }: {
  propertyId?: string;
  unitId: string | null;
  tenancyId?: string | null;
  role: MaintenanceRole;
  userId: string;
  onCancel: () => void;
  onSubmitted: (submission: MaintenanceSubmission, openDetail?: boolean) => void | Promise<void>;
  onDirtyChange?: (dirty: boolean) => void;
}) {
  const { t } = useI18n();
  const mt = useMaintenanceCopy();
  const submissionScope = role === 'landlord'
    ? propertyId ? { kind: 'landlord' as const, propertyId } : null
    : tenancyId ? { kind: 'tenant' as const, tenancyId } : null;
  const storageScopeId = submissionScope?.kind === 'landlord'
    ? unitId ?? submissionScope.propertyId
    : submissionScope?.tenancyId;
  const canSubmit = Boolean(submissionScope && storageScopeId);
  const [category, setCategory] = useState<MaintenanceCategory>('plumbing');
  const [urgency, setUrgency] = useState<MaintenanceUrgency>('routine');
  const [description, setDescription] = useState('');
  const [accessWindow, setAccessWindow] = useState('');
  const [photos, setPhotos] = useState<DraftPhoto[]>([]);
  const photosRef = useRef<DraftPhoto[]>([]);
  const [busy, setBusy] = useState(false);
  const [locked, setLocked] = useState(false);
  const [error, setError] = useState<unknown>(null);
  const [estimateOpen, setEstimateOpen] = useState(false);
  const [estimatedAmount, setEstimatedAmount] = useState('');
  const [quoteAmount, setQuoteAmount] = useState('');
  const [currency, setCurrency] = useState('USD');
  const [vendorName, setVendorName] = useState('');
  const [vendorContact, setVendorContact] = useState('');
  const [quoteReference, setQuoteReference] = useState('');
  const [success, setSuccess] = useState<MaintenanceSubmission | null>(null);
  const clientRequestId = useRef(newClientId());
  const busyRef = useRef(false);
  const previews = useRef(new Set<string>());
  const fileRef = useRef<HTMLInputElement>(null);
  const dirty = !success && (category !== 'plumbing' || urgency !== 'routine' || Boolean(
    description || accessWindow || photos.length || estimatedAmount || quoteAmount
    || vendorName || vendorContact || quoteReference,
  ));
  useUnsavedChanges(dirty || (locked && !success), onDirtyChange, false);
  function requestCancel() {
    if (!busy) onCancel();
  }

  function updatePhotos(next: DraftPhoto[]) {
    photosRef.current = next;
    setPhotos(next);
  }
  useEffect(() => () => { previews.current.forEach(url => URL.revokeObjectURL(url)); }, []);

  function chooseFiles(event: ChangeEvent<HTMLInputElement>) {
    const selected = Array.from(event.target.files ?? []);
    event.target.value = '';
    if (locked || busy) return;
    const scopeId = storageScopeId;
    if (!scopeId) { setError(new MaintenanceError('not_found')); return; }
    if (photosRef.current.length + selected.length > 6) { setError(new MaintenanceError('too_many_photos')); return; }
    if (selected.some(file => !validMaintenancePhoto(file))) { setError(new MaintenanceError('photo')); return; }
    const added = selected.map(file => {
      const preview = URL.createObjectURL(file);
      previews.current.add(preview);
      return {
        localId: newClientId(), file, preview, state: 'ready' as const,
        // Persist the destination before the first upload attempt so an
        // uncertain response can always be retried at the same object key.
        storagePath: newMaintenanceStoragePath(scopeId, userId, file),
      };
    });
    updatePhotos([...photosRef.current, ...added]);
    setError(null);
  }

  function removePhoto(localId: string) {
    if (locked || busy) return;
    const target = photosRef.current.find(photo => photo.localId === localId);
    if (target) { URL.revokeObjectURL(target.preview); previews.current.delete(target.preview); }
    updatePhotos(photosRef.current.filter(photo => photo.localId !== localId));
  }

  async function submit(event: FormEvent) {
    event.preventDefault();
    if (busyRef.current || !canSubmit || !storageScopeId) return;
    const scopeId = storageScopeId;
    if (!description.trim()) { setError(new MaintenanceError('input')); return; }
    busyRef.current = true;
    setBusy(true);
    setLocked(true);
    setError(null);
    try {
      let current = photosRef.current.map(photo => ({ ...photo }));
      for (const photo of current) {
        if (photo.state === 'uploaded') continue;
        photo.state = 'uploading';
        updatePhotos([...current]);
        const path = await uploadMaintenanceFile(scopeId, userId, photo.file, photo.storagePath);
        photo.storagePath = path;
        photo.state = 'uploaded';
        updatePhotos([...current]);
      }
      updatePhotos(current);
      const hasEstimateInput = estimateOpen || Boolean(
        estimatedAmount.trim() || quoteAmount.trim() || vendorName.trim()
        || vendorContact.trim() || quoteReference.trim(),
      );
      const estimate = {
        estimatedAmount: hasEstimateInput && estimatedAmount.trim()
          ? parseMoneyInput(estimatedAmount) : null,
        quoteAmount: hasEstimateInput && quoteAmount.trim() ? parseMoneyInput(quoteAmount) : null,
        currency: normalizeCurrencyInput(currency) ?? '',
        vendorName, vendorContact, quoteReference,
      };
      if (estimatedAmount.trim() && estimate.estimatedAmount === null) {
        throw new MaintenanceV2Error('validation', 'invalid_estimatedAmount', 'estimatedAmount');
      }
      if (quoteAmount.trim() && estimate.quoteAmount === null) {
        throw new MaintenanceV2Error('validation', 'invalid_quoteAmount', 'quoteAmount');
      }
      if (hasEstimateInput) validateInitialQuoteWrite(estimate);
      const attachments = current.map(photo => ({
        storage_path: photo.storagePath!, mime_type: photo.file.type,
        size_bytes: photo.file.size, kind: 'photo' as const,
      }));
      if (!submissionScope) throw new MaintenanceError('not_found');
      const result = submissionScope.kind === 'landlord'
        ? await submitLandlordMaintenanceRequest({
          propertyId: submissionScope.propertyId, unitId, clientRequestId: clientRequestId.current, category,
          description: description.trim(), urgency, accessWindow, attachments,
        })
        : hasEstimateInput
          ? await submitMaintenanceRequestV2({
            tenancyId: submissionScope.tenancyId, clientRequestId: clientRequestId.current, category,
            description: description.trim(), urgency, accessWindow, attachments,
            estimate, context: { unitId, tenancyId: submissionScope.tenancyId, role: 'tenant' },
          })
          : await submitMaintenanceRequest({
            tenancyId: submissionScope.tenancyId, clientRequestId: clientRequestId.current, category,
            description: description.trim(), urgency, accessWindow, attachments,
          });
      setSuccess(result);
      await onSubmitted(result, false);
    } catch (caught) {
      setError(caught);
      const current = photosRef.current.map(photo => photo.state === 'uploading' ? { ...photo, state: 'error' as const } : photo);
      updatePhotos(current);
    } finally {
      busyRef.current = false;
      setBusy(false);
    }
  }

  if (success) return <div className="mt-success" role="status" data-testid="maintenance-success">
    <span className="mt-success__icon"><Icon name="check" size={28} /></span>
    <h3>{t('maintenance.success.title')}</h3>
    <strong className="mt-reference">{success.reference}</strong>
    {success.duplicate && <p>{t('maintenance.success.duplicate')}</p>}
    <p>{t('maintenance.success.body')}</p>
    <EmergencyNote compact />
    <div className="mt-form-actions"><Button onClick={() => onSubmitted(success, true)}>{t('maintenance.success.view-details')}</Button><Button variant="secondary" onClick={onCancel}>{t('maintenance.success.done')}</Button></div>
  </div>;

  return <form className="mt-form" onSubmit={submit} data-testid="maintenance-new">
    <div className="mt-form-heading"><div><span className="eyebrow">{t('maintenance.new-request')}</span><h3>{t('maintenance.form.title')}</h3></div><button type="button" className="mt-icon-button" onClick={requestCancel} disabled={busy} aria-label={t('maintenance.action.cancel')}>×</button></div>
    <EmergencyNote />
    <div className="mt-field">
      <label htmlFor="mt-category">{t('maintenance.form.category')}</label>
      <select id="mt-category" value={category} disabled={locked || busy} onChange={event => setCategory(event.target.value as MaintenanceCategory)}>
        {categories.map(value => <option key={value} value={value}>{t(categoryKey(value))}</option>)}
      </select>
    </div>
    <fieldset className="mt-urgency-field"><legend>{t('maintenance.form.urgency')}</legend><div>
      {urgencies.map(value => <label key={value} className={`mt-urgency-option mt-urgency-option--${value}`}>
        <input type="radio" name="mt-urgency" value={value} checked={urgency === value} disabled={locked || busy} onChange={() => setUrgency(value)} />
        <span><strong>{t(urgencyKey(value))}</strong><small>{t(`maintenance.urgency.${value}-detail` as CopyKey)}</small></span>
      </label>)}
    </div></fieldset>
    <div className="mt-field"><label htmlFor="mt-description">{t('maintenance.form.description')}</label><textarea id="mt-description" value={description} disabled={locked || busy} maxLength={2000} rows={4} required placeholder={t('maintenance.form.description-placeholder')} onChange={event => setDescription(event.target.value)} /></div>
    <div className="mt-field"><label htmlFor="mt-access-window">{t('maintenance.form.access-window')}</label><input id="mt-access-window" value={accessWindow} disabled={locked || busy} maxLength={200} placeholder={t('maintenance.form.access-placeholder')} onChange={event => setAccessWindow(event.target.value)} /></div>
    <div className="mt-field">
      <span>{t('maintenance.form.photos')}</span><small className="mt-help">{t('maintenance.form.photos-hint')}</small>
      <input ref={fileRef} className="mt-visually-hidden" type="file" accept="image/jpeg,image/png,image/webp" multiple disabled={locked || busy} onChange={chooseFiles} data-testid="maintenance-photo-input" />
      <Button type="button" variant="secondary" icon="plus" disabled={locked || busy || photos.length >= 6} onClick={() => fileRef.current?.click()}>{t('maintenance.form.add-photo')}</Button>
      {photos.length > 0 && <div className="mt-photo-drafts">{photos.map(photo => <figure key={photo.localId} className="mt-photo-draft">
        <img src={photo.preview} alt={t('maintenance.photo.selected-preview')} />
        <figcaption>{photo.state === 'uploaded' ? t('maintenance.photo.uploaded') : photo.state === 'uploading' ? t('maintenance.form.uploading') : photo.state === 'error' ? t('maintenance.photo.failed') : t('maintenance.photo.ready')}</figcaption>
        {!locked && <button type="button" onClick={() => removePhoto(photo.localId)} aria-label={t('maintenance.form.remove-photo')}>×</button>}
      </figure>)}</div>}
    </div>
    {submissionScope?.kind === 'tenant' && <details className="mt-v2-estimate" open={estimateOpen} onToggle={event => {
      const next = (event.currentTarget as HTMLDetailsElement).open;
      setEstimateOpen(next);
    }}>
      <summary>{mt('mt.workflow.estimate')} / {mt('mt.workflow.quote')} ({mt('mt.common.optional')})</summary>
      <div className="mt-v2-form-grid">
        <label>{mt('mt.workflow.estimatedAmount')}<input inputMode="decimal" value={estimatedAmount} readOnly={locked || busy} onChange={event => setEstimatedAmount(event.target.value)} maxLength={15} /></label>
        <label>{mt('mt.workflow.quoteAmount')}<input inputMode="decimal" value={quoteAmount} readOnly={locked || busy} onChange={event => setQuoteAmount(event.target.value)} maxLength={15} /></label>
        <label>{mt('mt.workflow.currency')}<input value={currency} readOnly={locked || busy} maxLength={3} onChange={event => setCurrency(event.target.value.toUpperCase())} /></label>
        <label>{mt('mt.workflow.vendorName')}<input value={vendorName} readOnly={locked || busy} maxLength={160} onChange={event => setVendorName(event.target.value)} /></label>
        <label>{mt('mt.workflow.vendorContact')}<input value={vendorContact} readOnly={locked || busy} maxLength={200} onChange={event => setVendorContact(event.target.value)} /></label>
        <label>{mt('mt.workflow.quoteReference')}<input value={quoteReference} readOnly={locked || busy} maxLength={160} onChange={event => setQuoteReference(event.target.value)} /></label>
      </div>
      <p className="mt-v2-help">{mt('mt.workflow.approveHint')}</p>
    </details>}
    {error instanceof MaintenanceV2Error
      ? <PolicyActionError error={error} t={mt} />
      : Boolean(error) && <div className="form-error" role="alert">{t(errorKey(error))}</div>}
    <p className="mt-privacy"><Icon name="shield" size={15} />{t('maintenance.privacy')}</p>
    <div className="mt-form-actions"><Button type="submit" disabled={busy || !canSubmit}>{busy ? t('maintenance.form.submitting') : locked ? t('maintenance.form.retry-submit') : t('maintenance.form.submit')}</Button><Button type="button" variant="ghost" onClick={requestCancel} disabled={busy}>{t('maintenance.action.cancel')}</Button></div>
    {locked && <p className="mt-help" role="status">{t('maintenance.submission.unsaved')}</p>}
  </form>;
}

function Attachment({ attachment }: { attachment: MaintenanceAttachment }) {
  const { t } = useI18n();
  const [url, setUrl] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState(false);
  const version = useRef(0);
  const urlRef = useRef<string | null>(null);
  useEffect(() => {
    setUrl(null);
    setError(false);
    void load();
    return () => {
      version.current += 1;
      if (urlRef.current) URL.revokeObjectURL(urlRef.current);
      urlRef.current = null;
    };
  }, [attachment.id]);

  async function load() {
    if (url) {
      const anchor = document.createElement('a');
      anchor.href = url; anchor.download = `maintenance-${attachment.id}`; anchor.click();
      return;
    }
    const current = ++version.current;
    setLoading(true); setError(false);
    try {
      const blob = await downloadMaintenanceAttachment(attachment.id);
      if (current !== version.current) return;
      const next = URL.createObjectURL(blob);
      urlRef.current = next;
      setUrl(next);
      if (blob.type === 'application/pdf') window.open(next, '_blank', 'noopener,noreferrer');
    } catch {
      if (current === version.current) setError(true);
    } finally {
      if (current === version.current) setLoading(false);
    }
  }
  const isImage = attachment.mime_type.startsWith('image/');
  const label = attachment.kind === 'completion' ? t('maintenance.attachment.completion') : attachment.kind === 'invoice' ? t('maintenance.attachment.invoice') : t('maintenance.attachment.photo');
  return <span className="mt-attachment">
    <button type="button" onClick={() => void load()} disabled={loading} aria-label={`${label}: ${t('maintenance.attachment.open')}`}>
      {url && isImage ? <img src={url} alt={label} /> : <span className="mt-attachment__file"><Icon name={isImage ? 'home' : 'bell'} size={20} />{loading ? t('maintenance.attachment.loading') : error ? t('maintenance.attachment.failed') : label}</span>}
    </button>
    {error && <button type="button" className="mt-text-button" onClick={() => void load()}>{t('maintenance.attachment.retry')}</button>}
  </span>;
}

function eventTitle(event: MaintenanceEvent, t: (key: CopyKey) => string): string {
  if (event.event_type === 'submitted') return t('maintenance.event.submitted');
  if (event.event_type === 'comment') return t('maintenance.event.comment');
  if (event.event_type === 'acknowledge') return t('maintenance.event.acknowledged');
  if (event.event_type === 'resolve') return t('maintenance.event.resolved');
  if (event.event_type === 'close') return t('maintenance.event.closed');
  if (event.event_type === 'reopen') return t('maintenance.event.reopened');
  return event.event_type;
}

function TimelineTitle({ event }: { event: MaintenanceEvent }) {
  const { t } = useI18n();
  const mt = useMaintenanceCopy();
  if (event.event_type === 'cancel') return <>{mt('mt.event.cancelled')}</>;
  return <>{eventTitle(event, t)}</>;
}

function StatusTransition({ event }: { event: MaintenanceEvent }) {
  const { t } = useI18n();
  const mt = useMaintenanceCopy();
  if (!event.from_status || !event.to_status) return null;
  const from = event.from_status === 'cancelled' ? mt('mt.status.cancelled') : t(statusKey(event.from_status));
  const to = event.to_status === 'cancelled' ? mt('mt.status.cancelled') : t(statusKey(event.to_status));
  return <> · {t('maintenance.status.from-to', { from, to })}</>;
}

function RequestDetail({ request, role, propertyId, overview = false, currentTenancyId, onBack, onReload, onChanged, onOpenMessages }: {
  request: MaintenanceRequest;
  role: MaintenanceRole;
  propertyId?: string;
  overview?: boolean;
  currentTenancyId?: string | null;
  onBack: () => void;
  onReload: () => Promise<void>;
  onChanged: () => Promise<void>;
  onOpenMessages: (tenancyId: string) => void;
}) {
  const { t, language } = useI18n();
  const mt = useMaintenanceCopy();
  const [showPolicy, setShowPolicy] = useState(false);
  const [showWorkflow, setShowWorkflow] = useState(false);
  const [comment, setComment] = useState('');
  const [resolution, setResolution] = useState('');
  const [reopenReason, setReopenReason] = useState('');
  const [cancelReason, setCancelReason] = useState('');
  const [showResolution, setShowResolution] = useState(false);
  const [showReopen, setShowReopen] = useState(false);
  const [showCancel, setShowCancel] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);
  const [stale, setStale] = useState(false);
  const busyRef = useRef(false);
  const eventIds = useRef<Record<string, string>>({});
  const expected = useRef<Record<string, MaintenanceStatus | null>>({});
  const status = request.status as MaintenanceStatus;
  const isCancelled = status === 'cancelled';
  const canWrite = !isCancelled && canWriteMaintenanceRequest(request, { propertyId, unitId: request.unit_id, overview, tenancyId: currentTenancyId });

  useEffect(() => {
    setComment(''); setResolution(''); setReopenReason(''); setCancelReason('');
    setShowResolution(false); setShowReopen(false); setShowCancel(false);
    setShowPolicy(false); setShowWorkflow(false);
    setError(null); setStale(false); eventIds.current = {}; expected.current = {};
  }, [request.id]);

  async function run(action: 'comment' | 'acknowledge' | 'resolve' | 'close' | 'reopen' | 'cancel', body = '') {
    if (busyRef.current || !canWrite || request.status === 'cancelled') return;
    if (action === 'comment' && !body.trim()) { setError(new MaintenanceError('input')); return; }
    if (action === 'resolve' && !body.trim()) { setError(new MaintenanceError('resolution_required')); return; }
    if (action === 'reopen' && body.trim().length < 5) { setError(new MaintenanceError('reopen_required')); return; }
    busyRef.current = true; setBusy(true); setError(null); setStale(false);
    eventIds.current[action] ??= newClientId();
    expected.current[action] ??= action === 'comment' ? null : request.status as MaintenanceStatus;
    try {
      await addMaintenanceEvent({
        requestId: request.id, clientEventId: eventIds.current[action], action,
        body, expectedStatus: expected.current[action],
      });
      delete eventIds.current[action]; delete expected.current[action];
      setComment(''); setResolution(''); setReopenReason(''); setCancelReason('');
      setShowResolution(false); setShowReopen(false); setShowCancel(false);
      await onChanged();
    } catch (caught) {
      setError(caught);
      if (caught instanceof MaintenanceError && caught.code === 'conflict') {
        delete eventIds.current[action]; delete expected.current[action];
        setStale(true);
        await onReload();
      }
    } finally {
      busyRef.current = false; setBusy(false);
    }
  }

  return <section className="mt-detail" data-testid="maintenance-detail" data-request-id={request.id} data-status={status}>
    <div className="mt-detail-top"><button className="mt-text-button mt-back" onClick={onBack}>← {t('maintenance.back-to-list')}</button><span className="mt-reference">{request.reference}</span></div>
    <header className="mt-detail-header"><div><h3>{t(categoryKey(request.category))}</h3><p>{request.property.name}{request.unit?.name ? ` · ${request.unit.name}` : ` · ${t('propertyHub.publicScope')}`}</p></div><StatusBadge status={request.status} /></header>
    <div className="mt-meta-row"><UrgencyBadge urgency={request.urgency} /><span>{formatDate(request.created_at, language)}</span></div>
    {request.urgency === 'emergency' && <EmergencyNote compact />}
    {isCancelled
      ? <p className="mt-readonly" role="status" data-testid="maintenance-cancelled-readonly">{mt('mt.cancel.readonly')}</p>
      : !canWrite && <p className="mt-readonly" role="status">{t('maintenance.readonly')}</p>}
    <div className="mt-facts">
      <div><span>{t('maintenance.detail.reported-at')}</span><strong>{formatDate(request.created_at, language)}</strong></div>
      <div><span>{t('maintenance.detail.access')}</span><strong>{request.access_window || t('maintenance.access.not-provided')}</strong></div>
    </div>
    <div className="mt-description"><span>{t('maintenance.detail.description')}</span>
      <TranslateText kind="maintenance_request" resourceId={request.id} sourceText={request.description} />
    </div>

    <div className="mt-v2-disclosure-bar">
      <Button variant="secondary" onClick={() => setShowWorkflow(value => !value)} aria-expanded={showWorkflow} aria-controls={`mt-workflow-${request.id}`}>
        {showWorkflow ? mt('mt.common.collapse') : mt('mt.workflow.title')}
      </Button>
      <Button variant="ghost" onClick={() => setShowPolicy(value => !value)} aria-expanded={showPolicy} aria-controls={`mt-policy-${request.id}`}>
        {showPolicy ? mt('mt.common.collapse') : mt('mt.policy.title')}
      </Button>
    </div>
    <div id={`mt-workflow-${request.id}`} hidden={!showWorkflow}>
      {showWorkflow && <MaintenanceWorkflow request={request} role={role} tenancyId={request.tenancy_id}
        readOnly={isCancelled}
        onUpdated={async () => { await onReload(); await onChanged(); }} />}
    </div>
    <div id={`mt-policy-${request.id}`} hidden={!showPolicy}>
      {showPolicy && <MaintenancePolicyPanel propertyId={request.property_id} unitId={request.unit_id} tenancyId={request.tenancy_id}
        role={role} allowTenancyOverride={role === 'landlord'} />}
    </div>

    <div className="mt-timeline-heading"><h4>{t('maintenance.detail.timeline')}</h4><span>{request.events.length}</span></div>
    <ol className="mt-timeline">
      {request.events.map(event => <TimelineItem key={event.id} event={event} role={role} language={language} />)}
      {isCancelled && request.events.length === 0 && <li className="mt-v2-note">{mt('mt.cancel.readonly')}</li>}
    </ol>

    {canWrite && <div className="mt-actions">
      {role === 'landlord' && ['submitted', 'reopened'].includes(status) && <Button disabled={busy} onClick={() => void run('acknowledge')}>{t('maintenance.action.acknowledge')}</Button>}
      {role === 'landlord' && status === 'in_progress' && !showResolution && <Button onClick={() => setShowResolution(true)} disabled={busy}>{t('maintenance.action.resolve')}</Button>}
      {role === 'landlord' && status === 'resolved' && <Button variant="secondary" disabled={busy} onClick={() => void run('close')}>{t('maintenance.action.close')}</Button>}
      {role === 'landlord' && ['submitted', 'reopened', 'in_progress'].includes(status) && !showCancel && <Button variant="secondary" onClick={() => setShowCancel(true)} disabled={busy}>{mt('mt.cancel.action')}</Button>}
      {role === 'tenant' && ['resolved', 'closed'].includes(status) && !showReopen && <Button variant="secondary" onClick={() => setShowReopen(true)} disabled={busy}>{t('maintenance.action.reopen')}</Button>}

      {showResolution && <div className="mt-inline-form"><label htmlFor="mt-resolution">{t('maintenance.resolve.note-label')}</label><textarea id="mt-resolution" rows={3} value={resolution} readOnly={busy} onChange={event => setResolution(event.target.value)} placeholder={t('maintenance.resolve.placeholder')} /><div className="mt-form-actions"><Button disabled={busy || !resolution.trim()} onClick={() => void run('resolve', resolution)}>{busy ? t('maintenance.action.resolving') : t('maintenance.resolve.confirm')}</Button><Button variant="ghost" disabled={busy} onClick={() => setShowResolution(false)}>{t('maintenance.action.cancel')}</Button></div></div>}
      {showReopen && <div className="mt-inline-form"><label htmlFor="mt-reopen">{t('maintenance.reopen.reason-label')}</label><textarea id="mt-reopen" rows={3} value={reopenReason} readOnly={busy} onChange={event => setReopenReason(event.target.value)} placeholder={t('maintenance.reopen.placeholder')} /><small className="mt-help">{t('maintenance.reopen.hint')}</small><div className="mt-form-actions"><Button disabled={busy || reopenReason.trim().length < 5} onClick={() => void run('reopen', reopenReason)}>{t('maintenance.reopen.confirm')}</Button><Button variant="ghost" disabled={busy} onClick={() => setShowReopen(false)}>{t('maintenance.action.cancel')}</Button></div></div>}
      {showCancel && <div className="mt-inline-form" data-testid="maintenance-cancel-form">
        <h4>{mt('mt.cancel.title')}</h4>
        <p className="mt-help">{mt('mt.cancel.hint')}</p>
        <label htmlFor="mt-cancel-reason">{mt('mt.cancel.reason')}</label>
        <textarea id="mt-cancel-reason" rows={2} value={cancelReason} readOnly={busy} maxLength={2000} onChange={event => setCancelReason(event.target.value)} />
        <div className="mt-form-actions"><Button variant="secondary" disabled={busy} onClick={() => void run('cancel', cancelReason)}>{busy ? t('maintenance.comment.sending') : mt('mt.cancel.confirm')}</Button><Button variant="ghost" disabled={busy} onClick={() => setShowCancel(false)}>{t('maintenance.action.cancel')}</Button></div>
      </div>}

      <div className="mt-comment-form"><label htmlFor="mt-comment">{t('maintenance.detail.comment')}</label><textarea id="mt-comment" rows={2} value={comment} readOnly={busy} onChange={event => setComment(event.target.value)} placeholder={t('maintenance.detail.comment-placeholder')} maxLength={2000} /><Button variant="secondary" disabled={busy || !comment.trim()} onClick={() => void run('comment', comment)}>{busy ? t('maintenance.comment.sending') : t('maintenance.detail.send-comment')}</Button></div>
      {Boolean(error) && <div className="form-error" role="alert">{t(errorKey(error))}</div>}
      {stale && <p className="form-success" role="status">{t('maintenance.action.stale-reloaded')}</p>}
    </div>}
    {request.tenancy_id && <div className="mt-v2-detail-links">
      <Button variant="ghost" icon="message" onClick={() => onOpenMessages(request.tenancy_id!)}>{t('maintenance.message.open-conversation')}</Button>
    </div>}
  </section>;
}

function TimelineItem({ event, role, language }: { event: MaintenanceEvent; role: MaintenanceRole; language: string }) {
  const { t } = useI18n();
  const actor = event.actor_name?.trim() || (event.actor_id ? (role === 'landlord' ? t('maintenance.actor.participant') : t('maintenance.detail.unknown-actor')) : t('maintenance.actor.participant'));
  return <li className={`mt-event mt-event--${event.event_type}`} data-event-type={event.event_type}>
    <span className="mt-event__dot" aria-hidden="true" />
    <div className="mt-event__body"><div className="mt-event__title"><strong><TimelineTitle event={event} /></strong><time dateTime={event.created_at}>{formatDate(event.created_at, language)}</time></div>
      <small>{actor}<StatusTransition event={event} /></small>
      {event.event_type !== 'submitted' && event.body &&
        <TranslateText kind="maintenance_event" resourceId={event.id} sourceText={event.body} />}
      {event.attachments.length > 0 && <div className="mt-attachments">{event.attachments.map(attachment => <Attachment key={attachment.id} attachment={attachment} />)}</div>}
    </div>
  </li>;
}

export function Maintenance({ session, propertyId, unitId, overview = false, units = [], tenancyId, role, onOpenMessages, requestFocus, showHouseRules = true, onDirtyChange }: {
  session: Session;
  propertyId?: string;
  unitId: string | null;
  /** Explicit property-level view: load all requests, with optional local unit filter. */
  overview?: boolean;
  units?: Array<{ id: string; name: string; archived_at?: string | null }>;
  tenancyId?: string | null;
  role: MaintenanceRole;
  onOpenMessages: (tenancyId: string) => void;
  requestFocus?: { requestId: string; nonce: number } | null;
  /** Set false when HomeView mounts the standalone HouseRulesPanel separately. */
  showHouseRules?: boolean;
  onDirtyChange?: (dirty: boolean) => void;
}) {
  const { t, language } = useI18n();
  const mt = useMaintenanceCopy();
  const [showUnitRules, setShowUnitRules] = useState(false);
  const [showUnitPolicy, setShowUnitPolicy] = useState(false);
  const [requests, setRequests] = useState<MaintenanceListItem[]>([]);
  const [listLoading, setListLoading] = useState(true);
  const [listError, setListError] = useState(false);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [detail, setDetail] = useState<MaintenanceRequest | null>(null);
  const [detailLoading, setDetailLoading] = useState(false);
  const [detailError, setDetailError] = useState(false);
  const [showComposer, setShowComposer] = useState(false);
  const [composerScope, setComposerScope] = useState<string>('choose');
  const [unitFilter, setUnitFilter] = useState<string>('all');
  const [composerDirty, setComposerDirty] = useState(false);
  const confirmComposerDiscard = useDiscardConfirmation();
  const [mobileDetail, setMobileDetail] = useState(false);
  const listVersion = useRef(0);
  const detailVersion = useRef(0);

  const loadList = useCallback(async (silent = false) => {
    const version = ++listVersion.current;
    if (!silent) setListLoading(true);
    try {
      const rows = await listMaintenanceRequests({ propertyId, unitId, overview, tenancyId });
      if (version !== listVersion.current) return;
      setRequests(rows);
      setSelectedId(current => current && rows.some(row => row.id === current) ? current : rows[0]?.id ?? null);
      setListError(false);
    } catch {
      if (version === listVersion.current) setListError(true);
    } finally {
      if (version === listVersion.current) setListLoading(false);
    }
  }, [propertyId, unitId, overview, tenancyId]);

  useEffect(() => {
    listVersion.current += 1; detailVersion.current += 1;
    setRequests([]); setSelectedId(null); setDetail(null); setShowComposer(false); setMobileDetail(false);
    setComposerScope('choose'); setUnitFilter('all');
    void loadList();
  }, [loadList]);

  const loadDetail = useCallback(async (id: string, silent = false) => {
    const version = ++detailVersion.current;
    if (!silent) { setDetailLoading(true); setDetailError(false); }
    try {
      const scope = propertyId || overview
        ? { propertyId, unitId, overview, tenancyId }
        : { unitId, tenancyId };
      const row = await getMaintenanceRequest(id, scope);
      if (version !== detailVersion.current) return;
      setDetail(row);
      setDetailError(!row);
    } catch {
      if (version === detailVersion.current) setDetailError(true);
    } finally {
      if (version === detailVersion.current) setDetailLoading(false);
    }
  }, [propertyId, unitId, overview, tenancyId]);

  useEffect(() => {
    if (!selectedId) { setDetail(null); return; }
    setDetail(null);
    void loadDetail(selectedId);
  }, [selectedId, loadDetail]);

  async function changed() {
    if (selectedId) await loadDetail(selectedId, true);
    await loadList(true);
  }

  function closeComposer(action: () => void) {
    if (showComposer && composerDirty && !confirmComposerDiscard()) return;
    setComposerDirty(false);
    action();
  }

  function openRequest(id: string) {
    closeComposer(() => { setShowComposer(false); setSelectedId(id); setMobileDetail(true); });
  }

  const handledRequestFocus = useRef(0);
  useEffect(() => {
    if (!requestFocus?.nonce || handledRequestFocus.current === requestFocus.nonce || listLoading || listError) return;
    handledRequestFocus.current = requestFocus.nonce;
    // Select only an ID returned by the scoped list RPC. A notification ID is
    // never reused as a request ID, and a hidden/out-of-scope row is not opened.
    // A failed list leaves the focus unconsumed so Retry can still select it.
    if (requests.some(row => row.id === requestFocus.requestId)) openRequest(requestFocus.requestId);
  }, [requestFocus, requests, listLoading, listError]);

  const visibleRequests = overview && unitFilter !== 'all'
    ? requests.filter(row => unitFilter === 'public' ? row.unit_id === null : row.unit_id === unitFilter)
    : requests;
  const canCreate = role === 'landlord' ? Boolean(propertyId) : Boolean(tenancyId);
  const composerUnitId = role === 'landlord' && overview
    ? composerScope === 'public' ? null : composerScope !== 'choose' ? composerScope : null
    : unitId;
  const composerReady = role === 'tenant'
    ? Boolean(tenancyId)
    : Boolean(propertyId && (!overview || (composerScope !== 'choose' && (composerScope === 'public' || units.some(unit => unit.id === composerScope && !unit.archived_at)))));
  const openComposer = () => {
    setComposerScope('choose');
    setShowComposer(true);
    setMobileDetail(true);
  };

  return <Card className="maintenance-card" data-testid="maintenance" data-property-id={propertyId} data-unit-id={unitId}>
    <div className="maintenance-heading"><div><span className="eyebrow">{t('maintenance.subtitle')}</span><h2>{t('maintenance.title')}</h2></div><Button icon="plus" onClick={openComposer} disabled={!canCreate} data-testid="maintenance-new-button">{t('maintenance.new-request')}</Button></div>
    <p className="maintenance-context">{t(role === 'landlord' ? 'maintenance.context.landlord' : 'maintenance.context.tenant')}</p>
    {overview && <label className="form-field"><span>{t('propertyHub.filterRequests')}</span><select value={unitFilter} onChange={event => setUnitFilter(event.target.value)} data-testid="maintenance-unit-filter">
      <option value="all">{t('propertyHub.allPropertyRequests')}</option>
      <option value="public">{t('propertyHub.publicScope')}</option>
      {units.filter(unit => !unit.archived_at).map(unit => <option key={unit.id} value={unit.id}>{unit.name}</option>)}
    </select></label>}
    {overview && showComposer && role === 'landlord' && <label className="form-field"><span>{t('propertyHub.requestLocation')}</span><select value={composerScope} disabled={composerDirty} onChange={event => setComposerScope(event.target.value)} data-testid="maintenance-composer-scope">
      <option value="choose">{t('propertyHub.selectRequestLocation')}</option>
      <option value="public">{t('propertyHub.publicScope')}</option>
      {units.filter(unit => !unit.archived_at).map(unit => <option key={unit.id} value={unit.id}>{unit.name}</option>)}
    </select></label>}
    {!overview && <div className="mt-v2-unit-rules">
      <Button variant="secondary" onClick={() => setShowUnitPolicy(value => !value)} aria-expanded={showUnitPolicy} aria-controls="mt-unit-maintenance-policy">
        {showUnitPolicy ? mt('mt.common.collapse') : mt('mt.policy.title')}
      </Button>
      <div id="mt-unit-maintenance-policy" hidden={!showUnitPolicy}>
        {showUnitPolicy && <MaintenancePolicyPanel propertyId={propertyId} unitId={unitId} tenancyId={role === 'tenant' ? tenancyId ?? null : null} role={role} allowTenancyOverride={role === 'landlord'} />}
      </div>
    </div>}
    {showHouseRules && !overview && <div className="mt-v2-unit-rules">
      <Button variant="secondary" onClick={() => setShowUnitRules(value => !value)} aria-expanded={showUnitRules} aria-controls="mt-unit-house-rules">
        {showUnitRules ? mt('mt.common.collapse') : mt('mt.rules.title')}
      </Button>
      <div id="mt-unit-house-rules" hidden={!showUnitRules}>
        {showUnitRules && <HouseRulesPanel propertyId={propertyId} unitId={unitId} tenancyId={role === 'tenant' ? tenancyId ?? null : null} role={role} compact />}
      </div>
    </div>}
    {!tenancyId && role === 'tenant' ? <StatePanel icon="wrench" title={t('maintenance.context.select')} body={t('maintenance.context.tenant')} /> : listError ? <StatePanel tone="danger" icon="bell" title={t('maintenance.list.error')} body={t('maintenance.error.network')} action={<Button variant="secondary" onClick={() => void loadList()}>{t('common.retry')}</Button>} /> : <div className={`mt-layout ${mobileDetail || showComposer ? 'mt-layout--detail' : ''}`}>
      <aside className="mt-list" aria-label={t('maintenance.title')}>
        {listLoading && requests.length === 0 ? <p className="mt-list-message">{t('common.loading')}</p> : visibleRequests.map(row => <button key={row.id} type="button" className={`mt-request-row ${selectedId === row.id && !showComposer ? 'active' : ''}`} onClick={() => openRequest(row.id)} data-testid={`maintenance-request-${row.id}`}>
          <span className="mt-request-row__top"><strong>{row.reference}</strong><UrgencyBadge urgency={row.urgency} /></span>
          {overview && <small>{row.unit?.name ?? t('propertyHub.publicScope')}</small>}
          <span className="mt-request-row__category">{t(categoryKey(row.category))}</span>
          <span className="mt-request-row__description">{row.description}</span>
          <span className="mt-request-row__bottom"><StatusBadge status={row.status} /><small>{formatDate(row.last_event_at, language)}</small></span>
          {row.photo_count > 0 && <small className="mt-photo-count">{t('maintenance.photo.count-label', { count: row.photo_count })}</small>}
        </button>)}
      </aside>
      <section className="mt-detail-panel" aria-label={t('maintenance.detail.title')}>
        {showComposer && (role === 'tenant' ? tenancyId : composerReady) ? <RequestComposer propertyId={propertyId} unitId={composerUnitId} tenancyId={tenancyId} role={role} userId={session.user.id} onDirtyChange={dirty => { setComposerDirty(dirty); onDirtyChange?.(dirty); }} onCancel={() => closeComposer(() => { setShowComposer(false); setMobileDetail(false); void loadList(true); })} onSubmitted={async (result, openDetail = true) => { setComposerDirty(false); await loadList(true); if (result.id && openDetail) { setShowComposer(false); setSelectedId(result.id); setMobileDetail(true); } }} /> : showComposer && role === 'landlord' && overview && !composerReady ? <StatePanel icon="wrench" title={t('propertyHub.requestLocation')} body={t('propertyHub.selectRequestLocation')} /> : selectedId ? (detailLoading && !detail ? <p className="mt-list-message">{t('common.loading')}</p> : detailError || !detail ? <StatePanel tone="danger" icon="bell" title={t('maintenance.detail.load-error')} body={t('maintenance.error.not-found')} action={<Button variant="secondary" onClick={() => void loadDetail(selectedId)}>{t('maintenance.detail.retry')}</Button>} /> : detail && <RequestDetail request={detail} role={role} propertyId={propertyId} overview={overview} currentTenancyId={tenancyId} onBack={() => setMobileDetail(false)} onReload={() => loadDetail(detail.id)} onChanged={changed} onOpenMessages={onOpenMessages} />) : requests.length > 0 ? <div className="mt-select"><Icon name="wrench" size={28} /><h3>{t('maintenance.select-title')}</h3><p>{t('maintenance.select-body')}</p></div> : !listLoading && <div className="mt-select"><Icon name="wrench" size={28} /><h3>{t('maintenance.empty.title')}</h3><p>{t('maintenance.empty.body')}</p>{canCreate && <Button onClick={openComposer}>{t('maintenance.new-request')}</Button>}</div>}
      </section>
    </div>}
  </Card>;
}
