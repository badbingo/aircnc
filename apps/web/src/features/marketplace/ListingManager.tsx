import { useCallback, useEffect, useMemo, useRef, useState, type FormEvent } from 'react';
import type { Session } from '@supabase/supabase-js';
import { Button, Card, StatePanel } from '../../components/ui';
import { loadMemberships } from '../../data/auth';
import {
  allowedListingTransitions,
  createListing,
  deleteDraftListing,
  getManagedListing,
  isMarketPhotoPathForListing,
  listManagedListingPhotos,
  listManagedListings,
  listUnitPhotoOptions,
  MarketplaceError,
  prepareListingPhotos,
  retryListingPhoto,
  saveListing,
  transitionListing,
  validateListingValues,
  type ListingRecord,
  type ListingValues,
  type ManagedListingPhoto,
  type MarketPhotoProgress,
  type UnitPhotoOption,
} from '../../data/marketplace';
import { useI18n } from '../../lib/i18n';
import { useMarketCopy } from './marketCopy';
import { ApplicationFormBuilder } from './ApplicationFormBuilder';
import { listingStatusKey, MarketError, StatusBadge } from './marketplaceUi';
import './marketplace.css';

export type ListingManagerProps = {
  session: Session;
  /** Property scope from PropertyHub. Absent only for legacy standalone callers. */
  propertyId?: string;
  /** null means property/public; undefined means aggregate the property's listings. */
  unitId?: string | null;
  /** Explicit multi-unit property overview aggregates all listings. */
  overview?: boolean;
  propertyName?: string;
  propertyLayout?: 'whole_home' | 'multi_unit' | null;
  /** Optional owner-managed units. If omitted, current memberships are read through the existing authorized API. */
  units?: Array<{ id: string; label: string; propertyName?: string; propertyId?: string }>;
  initialListingId?: string | null;
  onReviewApplications?: (listingId: string) => void;
};

type Draft = {
  title: string;
  description: string;
  rent_amount: string;
  rent_currency: string;
  rental_type: string;
  property_type: string;
  bedrooms: string;
  bathrooms: string;
  square_feet: string;
  available_from: string;
  highlights: string;
  pets_allowed: boolean;
};

function toDraft(listing: ListingRecord): Draft {
  return {
    title: listing.title ?? '', description: listing.description ?? '',
    rent_amount: listing.rent_amount == null ? '' : String(listing.rent_amount),
    rent_currency: listing.rent_currency || 'USD', rental_type: listing.rental_type ?? '',
    property_type: listing.property_type ?? '', bedrooms: listing.bedrooms == null ? '' : String(listing.bedrooms),
    bathrooms: listing.bathrooms == null ? '' : String(listing.bathrooms),
    square_feet: listing.square_feet == null ? '' : String(listing.square_feet),
    available_from: listing.available_from ?? '', highlights: (listing.highlights ?? []).join(', '),
    pets_allowed: Boolean(listing.pets_allowed),
  };
}

function emptyDraft(): Draft {
  return {
    title: '', description: '', rent_amount: '', rent_currency: 'USD', rental_type: '',
    property_type: '', bedrooms: '', bathrooms: '', square_feet: '', available_from: '', highlights: '', pets_allowed: false,
  };
}

const PHOTO_COPY = {
  en: {
    title: 'Marketing photos: select, save and prepare',
    help: 'Saving persists this exact order and cover. Newly added originals are then copied into the private market-photos bucket and registered for this listing. Selecting or saving IDs alone never makes them public.',
    save: 'Save and prepare photos',
    saving: 'Saving and preparing…',
    unsaved: 'Selection changes are not saved or prepared yet.',
    allReady: '{{count}} selected photo(s) are copied and registered.',
    emptyAllowed: 'The saved marketing set is empty. The database allows publishing with zero photos; public cards will use a placeholder.',
    pending: '{{ready}} of {{total}} saved photos are ready. Failed or unprocessed photos block publishing until retried or removed from the selection.',
    publishBlocked: 'Save the selection and prepare every selected photo before publishing. An intentionally empty set is allowed.',
    noOriginals: 'No active owner photos are available for this unit.',
    ready: 'Ready',
    reused: 'Existing copy reused; not uploaded again',
    waiting: 'Saved; waiting to copy',
    downloading: 'Downloading private original…',
    validating: 'Validating JPEG/PNG/WebP bytes and 10MB limit…',
    uploading: 'Uploading private marketing copy…',
    registering: 'Registering listing photo path…',
    failed: 'Preparation failed.',
    retry: 'Retry this photo',
    retrying: 'Retrying…',
    done: 'Photo selection saved; all selected photos are ready.',
    partial: 'Selection saved, but {{count}} photo(s) failed. Retry each failed photo before publishing.',
    errorSize: 'The original is empty or larger than 10MB.',
    errorType: 'The file is not a valid JPEG, PNG or WebP image (magic-byte check).',
    errorDownload: 'The private original could not be downloaded. Check access/network and retry.',
    errorScope: 'Photo, unit or listing scope/path validation failed. Reload and try again.',
    errorPath: 'The generated market path was rejected. Reload before retrying.',
    errorUpload: 'Upload or registration failed. You can safely retry this photo; unchanged photos are not uploaded again.',
  },
  'zh-Hans': {
    title: '营销图片：选择、保存并准备',
    help: '保存会持久化当前顺序和封面；随后仅为新增图片下载私有原图、复制到私有 market-photos 存储桶并注册到当前房源。仅勾选或保存 ID 不会公开原图。',
    save: '保存并准备图片',
    saving: '正在保存并准备…',
    unsaved: '勾选顺序或封面尚未保存、准备。',
    allReady: '已复制并注册 {{count}} 张所选图片。',
    emptyAllowed: '当前保存的营销图片集为空。数据库允许零张图片发布；公开卡片会显示占位图。',
    pending: '已保存图片中 {{ready}}/{{total}} 张就绪。失败或未处理图片会阻止发布，可重试或从选择中移除。',
    publishBlocked: '发布前请保存选择并让所有所选图片就绪；有意保存为空集时可以发布。',
    noOriginals: '该单元没有可用的未归档业主原图。',
    ready: '已就绪',
    reused: '已有副本可复用，未重复上传',
    waiting: '已保存，等待复制',
    downloading: '正在下载私有原图…',
    validating: '正在校验 JPEG/PNG/WebP 魔数及 10MB 限制…',
    uploading: '正在上传私有营销副本…',
    registering: '正在注册房源图片路径…',
    failed: '准备失败。',
    retry: '重试此图片',
    retrying: '重试中…',
    done: '图片选择已保存，全部所选图片已就绪。',
    partial: '图片选择已保存，但有 {{count}} 张失败。发布前请逐张重试，或将其移出选择。',
    errorSize: '原图为空或超过 10MB。',
    errorType: '文件不是有效的 JPEG、PNG 或 WebP（已检查文件魔数）。',
    errorDownload: '无法下载私有原图，请检查权限或网络后重试。',
    errorScope: '图片、单元或房源范围/路径校验失败，请刷新后重试。',
    errorPath: '生成的营销路径被拒绝，请刷新后再重试。',
    errorUpload: '上传或注册失败。可安全重试此图片；未变化的图片不会重复上传。',
  },
} as const;

function optionalNumber(value: string): number | null {
  return value.trim() === '' ? null : Number(value);
}

function valuesFromDraft(draft: Draft): ListingValues {
  return {
    title: draft.title.trim(),
    description: draft.description.trim(),
    rent_amount: optionalNumber(draft.rent_amount),
    rent_currency: draft.rent_currency.trim().toUpperCase(),
    rental_type: (draft.rental_type || null) as ListingValues['rental_type'],
    property_type: (draft.property_type || null) as ListingValues['property_type'],
    bedrooms: optionalNumber(draft.bedrooms),
    bathrooms: optionalNumber(draft.bathrooms),
    square_feet: optionalNumber(draft.square_feet),
    available_from: draft.available_from || null,
    highlights: draft.highlights.split(',').map(item => item.trim()).filter(Boolean),
    pets_allowed: draft.pets_allowed,
  };
}

export function ListingManager({ session: _session, propertyId, unitId, overview = false, propertyName, propertyLayout, units: providedUnits, initialListingId = null, onReviewApplications }: ListingManagerProps) {
  const t = useMarketCopy();
  const { language, t: appT } = useI18n();
  const pt = (key: keyof typeof PHOTO_COPY.en, variables?: Record<string, string | number>) => {
    let value: string = PHOTO_COPY[language][key] ?? PHOTO_COPY.en[key];
    for (const [name, replacement] of Object.entries(variables ?? {})) {
      value = value.replaceAll(`{{${name}}}`, String(replacement));
    }
    return value;
  };
  const [listings, setListings] = useState<ListingRecord[]>([]);
  const [units, setUnits] = useState<Array<{ id: string; label: string; propertyName?: string; propertyId?: string }>>(providedUnits ?? []);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<unknown>(null);
  const [selectedId, setSelectedId] = useState<string | null>(initialListingId);
  const [creatingUnitId, setCreatingUnitId] = useState('');
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState('');
  const [draft, setDraft] = useState<Draft>(emptyDraft());
  const [revision, setRevision] = useState<number | undefined>();
  const [photos, setPhotos] = useState<ManagedListingPhoto[]>([]);
  const [unitPhotos, setUnitPhotos] = useState<UnitPhotoOption[]>([]);
  const [selectedPhotoIds, setSelectedPhotoIds] = useState<string[]>([]);
  const [coverPhotoId, setCoverPhotoId] = useState('');
  const [photosError, setPhotosError] = useState<unknown>(null);
  const [photoProgress, setPhotoProgress] = useState<Record<string, MarketPhotoProgress>>({});
  const [photoBusy, setPhotoBusy] = useState(false);
  const [retryingPhotoId, setRetryingPhotoId] = useState<string | null>(null);
  const photoRequestRef = useRef(0);
  const photoAbortRef = useRef<AbortController | null>(null);
  const detailRequestRef = useRef(0);
  const selectedIdRef = useRef<string | null>(initialListingId);
  const photoBusyRef = useRef(false);
  const deleteInFlightRef = useRef(false);
  const [deletePending, setDeletePending] = useState(false);
  const [detailReady, setDetailReady] = useState(false);

  const load = useCallback(async (deletedListingId?: string) => {
    setLoading(true);
    setError(null);
    try {
      const [rows, memberships] = await Promise.all([
        listManagedListings(propertyId, overview ? undefined : unitId),
        providedUnits ? Promise.resolve([]) : loadMemberships(),
      ]);
      setListings(rows);
      const scopedProvidedUnits = providedUnits?.filter(unit => !propertyId || unit.propertyId == null || unit.propertyId === propertyId);
      if (!providedUnits) {
        const ownerUnits = memberships.filter(row => row.role === 'landlord' && (!propertyId || row.property_id === propertyId))
          .flatMap(row => row.unit_id && row.unit_name
            ? [{ id: row.unit_id, label: row.unit_name, propertyName: row.property_name }]
            : (row.unit_summaries ?? []).map(unit => ({ id: unit.id, label: unit.name, propertyName: row.property_name })));
        setUnits(ownerUnits);
        setCreatingUnitId(current => current || (unitId ? unitId : propertyLayout === 'whole_home' ? '' : ownerUnits[0]?.id) || '');
      } else {
        setUnits(scopedProvidedUnits ?? providedUnits);
        setCreatingUnitId(current => current || (unitId ?? scopedProvidedUnits?.[0]?.id) || '');
      }
      setSelectedId(current => {
        const retained = current === deletedListingId ? null : current;
        const next = retained && rows.some(row => row.id === retained)
          ? retained
          : deletedListingId
            ? null
            : initialListingId && rows.some(row => row.id === initialListingId)
              ? initialListingId
              : rows[0]?.id ?? null;
        selectedIdRef.current = next;
        return next;
      });
    } catch (cause) { setError(cause); }
    finally { setLoading(false); }
  }, [providedUnits, initialListingId, propertyId, unitId, overview, propertyLayout]);

  useEffect(() => { void load(); }, [load]);

  const loadDetail = useCallback(async (listingId: string) => {
    const requestId = ++detailRequestRef.current;
    if (photoBusyRef.current) {
      photoRequestRef.current += 1;
      photoAbortRef.current?.abort();
      photoBusyRef.current = false;
      setPhotoBusy(false);
      setRetryingPhotoId(null);
    }
    selectedIdRef.current = listingId;
    setDetailReady(false);
    setError(null);
    setNotice('');
    setPhotosError(null);
    setPhotoProgress({});
    setPhotos([]);
    setSelectedPhotoIds([]);
    setCoverPhotoId('');
    setUnitPhotos([]);
    try {
      const [listing, listingPhotos] = await Promise.all([getManagedListing(listingId), listManagedListingPhotos(listingId)]);
      if (requestId !== detailRequestRef.current || selectedIdRef.current !== listingId) return;
      if (!listing) throw new Error('not_found');
      setSelectedId(listingId);
      setDraft(toDraft(listing));
      setRevision(listing.revision);
      setPhotos(listingPhotos);
      setSelectedPhotoIds(listingPhotos.map(photo => photo.unit_photo_id));
      setCoverPhotoId(listingPhotos.find(photo => photo.is_cover)?.unit_photo_id ?? '');
      setDetailReady(true);
      setPhotosError(null);
      try {
        const options = listing.unit_id ? await listUnitPhotoOptions(listing.unit_id) : [];
        if (requestId === detailRequestRef.current && selectedIdRef.current === listingId) setUnitPhotos(options);
      } catch (cause) {
        if (requestId === detailRequestRef.current && selectedIdRef.current === listingId) setPhotosError(cause);
      }
    } catch (cause) {
      if (requestId === detailRequestRef.current) setError(cause);
    }
  }, []);

  useEffect(() => {
    // The previous request's finally is intentionally ignored when stale.
    // Reset its busy state for the newly selected listing instead of leaving
    // every photo control disabled until a response that will never land.
    photoBusyRef.current = false;
    setPhotoBusy(false);
    setRetryingPhotoId(null);
    setPhotoProgress({});
    if (selectedId) void loadDetail(selectedId);
    return () => {
      detailRequestRef.current += 1;
      photoRequestRef.current += 1;
      photoAbortRef.current?.abort();
    };
  }, [selectedId, loadDetail]);

  const selected = listings.find(listing => listing.id === selectedId) ?? null;
  const values = useMemo(() => valuesFromDraft(draft), [draft]);
  const validation = useMemo(() => validateListingValues(values), [values]);
  const readyPhotoCount = photos.filter(photo => photo.public_storage_path
    && isMarketPhotoPathForListing(photo.public_storage_path, selected?.id ?? '')).length;
  const canEditPhotos = selected?.status === 'draft' || selected?.status === 'paused';
  const selectionDirty = useMemo(() => {
    const savedIds = photos.map(photo => photo.unit_photo_id);
    const effectiveCover = coverPhotoId || selectedPhotoIds[0] || '';
    return savedIds.length !== selectedPhotoIds.length
      || savedIds.some((id, index) => id !== selectedPhotoIds[index])
      || (photos.find(photo => photo.is_cover)?.unit_photo_id ?? '') !== effectiveCover;
  }, [photos, selectedPhotoIds, coverPhotoId]);
  const photoFailureCount = Object.values(photoProgress).filter(item => item.status === 'error').length;
  const hasUnreadySavedPhotos = photos.some(photo => !photo.public_storage_path
    || !isMarketPhotoPathForListing(photo.public_storage_path, selected?.id ?? ''));
  const publishPhotosBlocked = canEditPhotos && (!detailReady || selectionDirty || photoBusy || hasUnreadySavedPhotos || photoFailureCount > 0);
  const unitById = useMemo(() => new Map(unitPhotos.map(photo => [photo.id, photo])), [unitPhotos]);
  const displayPhotoRows = selectedPhotoIds.map((unitPhotoId, index) => {
    const saved = photos.find(photo => photo.unit_photo_id === unitPhotoId);
    return {
      unitPhotoId,
      saved: saved ?? null,
      sortOrder: saved?.sort_order ?? index,
      isCover: saved?.is_cover ?? false,
      caption: saved?.caption_snapshot || unitById.get(unitPhotoId)?.caption || unitPhotoId.slice(0, 8),
    };
  });

  function selectListing(listingId: string): void {
    selectedIdRef.current = listingId;
    setSelectedId(listingId);
  }

  const canCreatePropertyListing = Boolean(propertyId) && !overview
    && (propertyLayout === 'whole_home' || (propertyLayout == null && unitId === null && units.length === 0));
  const canCreateListing = propertyId
    ? Boolean(creatingUnitId || canCreatePropertyListing)
    : Boolean(creatingUnitId);

  async function create() {
    if (!canCreateListing) return;
    setBusy(true);
    setError(null);
    try {
      const listing = propertyId
        ? await createListing(propertyId, creatingUnitId || null)
        : await createListing(creatingUnitId);
      setListings(current => [listing, ...current]);
      selectListing(listing.id);
    } catch (cause) { setError(cause); }
    finally { setBusy(false); }
  }

  async function save(event: FormEvent) {
    event.preventDefault();
    if (!selected || photoBusyRef.current) return;
    setBusy(true);
    setError(null);
    setNotice('');
    try {
      const saved = await saveListing(selected.id, values, revision);
      setListings(current => current.map(row => row.id === saved.id ? saved : row));
      setRevision(saved.revision);
      setNotice(t('market.saved'));
    } catch (cause) { setError(cause); }
    finally { setBusy(false); }
  }

  async function deleteDraft() {
    if (!selected || selected.status !== 'draft' || busy || photoBusyRef.current || deleteInFlightRef.current) return;
    const listingId = selected.id;
    if (!window.confirm(t('market.confirmDeleteDraft'))) return;
    deleteInFlightRef.current = true;
    setDeletePending(true);
    setBusy(true);
    setError(null);
    setNotice('');
    try {
      await deleteDraftListing(listingId);

      // Invalidate any in-flight detail/photo work before clearing the parent
      // selection. The effect also performs these guards on selectedId change.
      detailRequestRef.current += 1;
      photoRequestRef.current += 1;
      photoAbortRef.current?.abort();
      photoAbortRef.current = null;
      photoBusyRef.current = false;
      setPhotoBusy(false);
      setRetryingPhotoId(null);
      setSelectedId(null);
      selectedIdRef.current = null;
      setDraft(emptyDraft());
      setRevision(undefined);
      setPhotos([]);
      setSelectedPhotoIds([]);
      setCoverPhotoId('');
      setUnitPhotos([]);
      setPhotoProgress({});
      setPhotosError(null);
      setDetailReady(false);
      setListings(current => current.filter(row => row.id !== listingId));
      setNotice(t('market.draftDeleted'));
      await load(listingId);

      // A failed list refresh must not hide the confirmed deletion. The row is
      // already removed locally and the success notice remains available.
      setNotice(t('market.draftDeleted'));
    } catch (cause) {
      // Do not reload the detail or reset draft: unsaved input and selection
      // must survive a rejected/failed delete exactly as they were.
      setError(cause);
    } finally {
      deleteInFlightRef.current = false;
      setDeletePending(false);
      setBusy(false);
    }
  }

  async function transition(to: ListingRecord['status']) {
    if (!selected || photoBusyRef.current) return;
    if (to === 'closed' && !window.confirm(t('market.confirmClose'))) return;
    if (to === 'rented' && !window.confirm(t('market.confirmRented'))) return;
    if (to === 'published' && publishPhotosBlocked) {
      setPhotosError(new MarketplaceError('photos_not_ready'));
      return;
    }
    setBusy(true);
    setError(null);
    setNotice('');
    try {
      if (to === 'published' && (selected.status === 'draft' || selected.status === 'paused')) {
        if (Object.keys(validation).length) throw new Error('invalid_listing_values');
        const savedValues = await saveListing(selected.id, values, revision);
        setRevision(savedValues.revision);
      }
      const saved = await transitionListing(selected.id, to);
      setListings(current => current.map(row => row.id === saved.id ? saved : row));
      setDraft(toDraft(saved));
      setRevision(saved.revision);
      if (to === 'paused' || to === 'published') await loadDetail(saved.id);
    } catch (cause) { setError(cause); }
    finally { setBusy(false); }
  }

  function isCurrentPhotoRequest(listingId: string, requestId: number): boolean {
    return requestId === photoRequestRef.current && selectedIdRef.current === listingId;
  }

  async function refreshListingRevision(listingId: string, requestId: number): Promise<void> {
    const refreshed = await getManagedListing(listingId);
    if (refreshed && isCurrentPhotoRequest(listingId, requestId)) {
      setListings(current => current.map(row => row.id === refreshed.id ? refreshed : row));
      setRevision(refreshed.revision);
    }
  }

  async function savePhotos() {
    if (!selected || photoBusyRef.current || !canEditPhotos) return;
    if (selectedPhotoIds.some(id => !unitById.has(id))
      || (coverPhotoId && !selectedPhotoIds.includes(coverPhotoId))) {
      setPhotosError(new MarketplaceError('listing/photo scope mismatch'));
      return;
    }
    const listingId = selected.id;
    const unitId = selected.unit_id;
    const requestId = ++photoRequestRef.current;
    const controller = new AbortController();
    photoAbortRef.current = controller;
    photoBusyRef.current = true;
    setPhotoBusy(true);
    setPhotosError(null);
    setNotice('');
    setPhotoProgress(Object.fromEntries(selectedPhotoIds.map(id => [id, { unitPhotoId: id, status: 'waiting' }])));
    try {
      if (selectedPhotoIds.length > 0 && !unitId) {
        setPhotosError(new MarketplaceError('property_scope_mismatch'));
        return;
      }
      const result = await prepareListingPhotos({
        listingId,
        unitId,
        unitPhotoIds: selectedPhotoIds,
        coverUnitPhotoId: coverPhotoId || null,
        unitPhotos,
        signal: controller.signal,
        onProgress: progress => {
          if (!isCurrentPhotoRequest(listingId, requestId)) return;
          setPhotoProgress(current => ({ ...current, [progress.unitPhotoId]: progress }));
        },
      });
      if (!isCurrentPhotoRequest(listingId, requestId)) return;
      setPhotos(result.photos);
      const failures = result.failures as Record<string, unknown>;
      setPhotoProgress(current => {
        const next = { ...current };
        for (const photo of result.photos) {
          const error = failures[photo.unit_photo_id];
          next[photo.unit_photo_id] = error
            ? { unitPhotoId: photo.unit_photo_id, listingPhotoId: photo.id, status: 'error', error }
            : { unitPhotoId: photo.unit_photo_id, listingPhotoId: photo.id, status: photo.public_storage_path ? 'ready' : 'waiting' };
        }
        for (const [unitPhotoId, error] of Object.entries(failures)) {
          if (!next[unitPhotoId]) next[unitPhotoId] = { unitPhotoId, status: 'error', error };
        }
        return next;
      });
      setSelectedPhotoIds(result.photos.map(photo => photo.unit_photo_id));
      setCoverPhotoId(result.photos.find(photo => photo.is_cover)?.unit_photo_id ?? result.photos[0]?.unit_photo_id ?? '');
      const failureCount = Object.keys(result.failures).length;
      setNotice(failureCount === 0 ? pt('done') : pt('partial', { count: failureCount }));
      await refreshListingRevision(listingId, requestId);
    } catch (cause) {
      if (isCurrentPhotoRequest(listingId, requestId) && !controller.signal.aborted) setPhotosError(cause);
    } finally {
      if (isCurrentPhotoRequest(listingId, requestId)) {
        photoBusyRef.current = false;
        photoAbortRef.current = null;
        setPhotoBusy(false);
      }
    }
  }

  async function retryPhoto(photo: ManagedListingPhoto) {
    if (!selected || photoBusyRef.current || photo.public_storage_path) return;
    const unitPhoto = unitById.get(photo.unit_photo_id);
    if (!unitPhoto) {
      setPhotoProgress(current => ({ ...current, [photo.unit_photo_id]: { unitPhotoId: photo.unit_photo_id, listingPhotoId: photo.id, status: 'error', error: new MarketplaceError('listing/photo scope mismatch') } }));
      return;
    }
    const listingId = selected.id;
    if (!selected.unit_id) return;
    const requestId = ++photoRequestRef.current;
    const controller = new AbortController();
    photoAbortRef.current = controller;
    photoBusyRef.current = true;
    setPhotoBusy(true);
    setRetryingPhotoId(photo.id);
    setPhotosError(null);
    setNotice('');
    const update = (progress: MarketPhotoProgress) => {
      if (isCurrentPhotoRequest(listingId, requestId)) {
        setPhotoProgress(current => ({ ...current, [photo.unit_photo_id]: progress }));
      }
    };
    update({ unitPhotoId: photo.unit_photo_id, listingPhotoId: photo.id, status: 'downloading' });
    try {
      const updated = await retryListingPhoto({
        listingId,
        unitId: selected.unit_id,
        photo,
        unitPhoto,
        signal: controller.signal,
        onStage: status => update({ unitPhotoId: photo.unit_photo_id, listingPhotoId: photo.id, status }),
      });
      if (!isCurrentPhotoRequest(listingId, requestId)) return;
      setPhotos(current => current.map(row => row.id === updated.id ? updated : row));
      update({ unitPhotoId: photo.unit_photo_id, listingPhotoId: photo.id, status: 'ready' });
      const refreshed = await listManagedListingPhotos(listingId);
      if (isCurrentPhotoRequest(listingId, requestId)) setPhotos(refreshed);
      setNotice(pt('done'));
    } catch (cause) {
      if (isCurrentPhotoRequest(listingId, requestId) && !controller.signal.aborted) {
        update({ unitPhotoId: photo.unit_photo_id, listingPhotoId: photo.id, status: 'error', error: cause });
      }
    } finally {
      if (isCurrentPhotoRequest(listingId, requestId)) {
        photoBusyRef.current = false;
        photoAbortRef.current = null;
        setPhotoBusy(false);
        setRetryingPhotoId(null);
      }
    }
  }

  function photoErrorText(error: unknown): string {
    const code = error instanceof MarketplaceError
      ? error.code
      : error && typeof error === 'object' && 'code' in error && typeof error.code === 'string'
        ? error.code
        : '';
    if (code === 'photo too large') return pt('errorSize');
    if (code === 'unsupported photo format') return pt('errorType');
    if (code === 'photo download failed') return pt('errorDownload');
    if (code === 'property_scope_mismatch' || code === 'listing/photo scope mismatch' || code === 'market photo scope mismatch') return pt('errorScope');
    if (code === 'invalid marketing photo path' || code === 'invalid_photo_response') return pt('errorPath');
    return pt('errorUpload');
  }

  function photoStatusText(photo: ManagedListingPhoto | null, explicitStatus?: MarketPhotoProgress['status']): string {
    const status = explicitStatus ?? (photo?.public_storage_path ? 'ready' : 'waiting');
    if (status === 'reused') return pt('reused');
    if (status === 'ready') return pt('ready');
    if (status === 'error') return pt('failed');
    if (status === 'uploading') return pt('uploading');
    if (status === 'registering') return pt('registering');
    if (status === 'validating') return pt('validating');
    if (status === 'downloading') return pt('downloading');
    return pt('waiting');
  }

  function update<K extends keyof Draft>(key: K, value: Draft[K]) {
    setDraft(current => ({ ...current, [key]: value }));
  }

  const transitions = selected ? allowedListingTransitions(selected.status) : [];

  return <main className="market-shell listing-manager">
    <header className="market-section-heading">
      <div><span className="market-eyebrow">AIRCNC · HOST</span><h1>{t('market.listingManager')}</h1><p>{t('market.listingManagerSubtitle')}</p></div>
      <Button variant="ghost" disabled={deletePending} onClick={() => void load()}>{t('market.reload')}</Button>
    </header>
    {error != null && <MarketError error={error} onRetry={() => void load()} />}
    {notice && !selected && <p className="form-success" role="status">{notice}</p>}
    {loading ? <p role="status">{t('market.loadingWorkspace')}</p> : <div className="listing-manager-grid">
      <aside>
        <Card className="listing-create">
          <h2>{t('market.createDraft')}</h2>
          {!canCreatePropertyListing && <label>{t('market.selectListing')}<select value={creatingUnitId} onChange={event => setCreatingUnitId(event.target.value)} disabled={units.length === 0 || busy}>
            {units.length === 0 && <option value="">{propertyId ? appT('propertyHub.selectUnitForListing') : '—'}</option>}
            {units.map(unit => <option key={unit.id} value={unit.id}>{unit.propertyName ? `${unit.propertyName} · ` : ''}{unit.label}</option>)}
          </select></label>}
          {canCreatePropertyListing && <p>{propertyName ? `${propertyName} · ` : ''}{appT('propertyHub.wholeHomeListing')}</p>}
          <Button onClick={() => void create()} disabled={busy || !canCreateListing}>{busy ? t('market.creating') : t('market.createDraft')}</Button>
        </Card>
        <div className="listing-manager-list">
          {listings.length === 0 ? <StatePanel icon="home" title={t('market.listingManager')} body={t('market.noManagedListings')} /> : listings.map(listing => <button type="button" key={listing.id} className={selectedId === listing.id ? 'is-selected' : ''} aria-pressed={selectedId === listing.id} disabled={deletePending} onClick={() => selectListing(listing.id)}>
            <strong>{listing.title || t('market.titleLabel')}</strong>
            <span><StatusBadge status={listing.status} kind="listing" /><small>{listing.id.slice(0, 8)}</small></span>
          </button>)}
        </div>
      </aside>

      <section>
        {!selected ? <StatePanel icon="home" title={t('market.selectListing')} body={t('market.listingManagerSubtitle')} /> : <>
          <Card className="listing-editor">
            <div className="listing-editor__heading"><div><h2>{draft.title || selected.id}</h2><code>{selected.id}</code></div><StatusBadge status={selected.status} kind="listing" /></div>
            <form onSubmit={save}>
              <div className="market-form-grid">
                <label className="market-span-2">{t('market.titleLabel')}<input required maxLength={120} value={draft.title} onChange={event => update('title', event.target.value)} /></label>
                <label className="market-span-2">{t('market.descriptionLabel')}<textarea rows={5} maxLength={5000} value={draft.description} onChange={event => update('description', event.target.value)} /></label>
                <div className="market-readonly"><span>{t('market.areaSummary')}</span><strong>{selected.area_summary || '—'}</strong><small>{t('market.areaDerivedHint')}</small></div>
                <label>{t('market.rent')}<input type="number" min={0} step="0.01" value={draft.rent_amount} onChange={event => update('rent_amount', event.target.value)} /></label>
                <label>{t('market.currency')}<input maxLength={3} value={draft.rent_currency} onChange={event => update('rent_currency', event.target.value.toUpperCase())} /></label>
                <label>{t('market.rentalType')}<select value={draft.rental_type} onChange={event => update('rental_type', event.target.value)}>
                  <option value="">{t('market.any')}</option>
                  <option value="entire_unit">{t('market.rentalEntire')}</option><option value="private_room">{t('market.rentalPrivate')}</option><option value="shared_room">{t('market.rentalShared')}</option>
                </select></label>
                <label>{t('market.propertyTypeLabel')}<select value={draft.property_type} onChange={event => update('property_type', event.target.value)}>
                  <option value="">{t('market.any')}</option>
                  {(['single_family', 'multi_family', 'condo', 'townhouse', 'adu', 'other'] as const).map(type => <option key={type} value={type}>{t(type === 'single_family' ? 'market.propertySingle' : type === 'multi_family' ? 'market.propertyMulti' : type === 'condo' ? 'market.propertyCondo' : type === 'townhouse' ? 'market.propertyTownhouse' : type === 'adu' ? 'market.propertyAdu' : 'market.propertyOther')}</option>)}
                </select></label>
                <label>{t('market.bedrooms')}<input type="number" min={0} max={50} step="0.5" value={draft.bedrooms} onChange={event => update('bedrooms', event.target.value)} /></label>
                <label>{t('market.bathrooms')}<input type="number" min={0} max={50} step="0.5" value={draft.bathrooms} onChange={event => update('bathrooms', event.target.value)} /></label>
                <label>{t('market.squareFeet')}<input type="number" min={1} max={1000000} step={1} value={draft.square_feet} onChange={event => update('square_feet', event.target.value)} /></label>
                <label>{t('market.availableFrom')}<input type="date" value={draft.available_from} onChange={event => update('available_from', event.target.value)} /></label>
                <label className="market-span-2">{t('market.highlightsLabel')}<input value={draft.highlights} onChange={event => update('highlights', event.target.value)} /></label>
              </div>
              <label className="market-check"><input type="checkbox" checked={draft.pets_allowed} onChange={event => update('pets_allowed', event.target.checked)} />{t('market.petsAllowed')}</label>
              {Object.keys(validation).length > 0 && <p className="market-field-error" role="alert">{t('market.errorInvalid')}</p>}
              {notice && <p className="form-success" role="status">{notice}</p>}
              <div className="market-actions">
                {(selected.status === 'draft' || selected.status === 'paused') && <Button type="submit" disabled={busy || photoBusy || Object.keys(validation).length > 0}>{busy ? t('market.saving') : t('market.save')}</Button>}
                {transitions.map(status => <Button
                  type="button"
                  key={status}
                  variant={status === 'published' ? 'primary' : 'secondary'}
                  disabled={busy || (status === 'published' && (publishPhotosBlocked || !draft.title.trim() || optionalNumber(draft.rent_amount) == null || Object.keys(validation).length > 0))}
                  title={status === 'published' && publishPhotosBlocked ? pt('publishBlocked') : undefined}
                  onClick={() => void transition(status)}
                >{t(listingStatusKey(status) === 'market.statusPublished' ? 'market.publish' : listingStatusKey(status) === 'market.statusPaused' ? 'market.pause' : listingStatusKey(status) === 'market.statusRented' ? 'market.markRented' : 'market.close')}</Button>)}
                {onReviewApplications && <Button type="button" variant="ghost" onClick={() => onReviewApplications(selected.id)}>{t('market.manageApplications')}</Button>}
                {selected.status === 'draft' && <Button
                  type="button"
                  variant="ghost"
                  className="market-delete-draft"
                  disabled={busy || photoBusy}
                  onClick={() => void deleteDraft()}
                >{deletePending ? t('market.deletingDraft') : t('market.deleteDraft')}</Button>}
              </div>
              {selected.status === 'published' && <p className="market-help">{t('market.photoSelectionUnavailable')}</p>}
            </form>
          </Card>

          <ApplicationFormBuilder listingId={selected.id} />

          <Card className="listing-photo-manager">
            <h2>{pt('title')}</h2>
            <p className="market-help">{pt('help')}</p>
            {detailReady && (photos.length > 0
              ? <p className={readyPhotoCount === photos.length ? 'form-success' : 'market-field-error'} role="status">
                {readyPhotoCount === photos.length
                  ? pt('allReady', { count: readyPhotoCount })
                  : pt('pending', { ready: readyPhotoCount, total: photos.length })}
              </p>
              : <p className="market-help" role="status">{pt('emptyAllowed')}</p>)}
            {selectionDirty && <p className="market-field-error" role="status">{pt('unsaved')}</p>}
            <p className="market-help">{t('market.publicPathHidden')}</p>
            {displayPhotoRows.length > 0 && <ul className="listing-photo-state">
              {displayPhotoRows.map(row => {
                const progress = photoProgress[row.unitPhotoId];
                const failed = progress?.status === 'error';
                const busyHere = photoBusy && (retryingPhotoId === row.saved?.id
                  || ['waiting', 'downloading', 'validating', 'uploading', 'registering'].includes(progress?.status ?? ''));
                return <li key={row.unitPhotoId} data-testid={`listing-photo-${row.saved?.id ?? row.unitPhotoId}`}>
                  <span>{row.caption}{row.isCover ? ' · cover' : ''} · <span data-testid="listing-photo-status">{photoStatusText(row.saved, progress?.status)}</span></span>
                  {failed && <span className="market-field-error" role="alert">{photoErrorText(progress?.error ?? null)}</span>}
                  {failed && row.saved && <Button type="button" variant="ghost" disabled={photoBusy} onClick={() => void retryPhoto(row.saved!)}>
                    {retryingPhotoId === row.saved.id ? pt('retrying') : pt('retry')}
                  </Button>}
                  {busyHere && <progress aria-label={photoStatusText(row.saved, progress?.status)} />}
                </li>;
              })}
            </ul>}
            {canEditPhotos ? <>
              {unitPhotos.length === 0 ? <p className="market-muted">{pt('noOriginals')}</p> : <fieldset disabled={busy || photoBusy}>
                <legend>{t('market.photoSelection')}</legend>
                <div className="market-checks">
                  {unitPhotos.map(photo => <label key={photo.id}>
                    <input type="checkbox" checked={selectedPhotoIds.includes(photo.id)} onChange={() => {
                      const removing = selectedPhotoIds.includes(photo.id);
                      const next = removing
                        ? selectedPhotoIds.filter(id => id !== photo.id)
                        : [...selectedPhotoIds, photo.id];
                      setSelectedPhotoIds(next);
                      if (removing && coverPhotoId === photo.id) setCoverPhotoId(next[0] ?? '');
                    }} />
                    {photo.caption || photo.id.slice(0, 8)}
                  </label>)}
                </div>
                <label>{t('market.coverPhoto')}<select value={coverPhotoId} onChange={event => setCoverPhotoId(event.target.value)}>
                  <option value="">{t('market.any')}</option>
                  {unitPhotos.filter(photo => selectedPhotoIds.includes(photo.id)).map(photo => <option key={photo.id} value={photo.id}>{photo.caption || photo.id.slice(0, 8)}</option>)}
                </select></label>
              </fieldset>}
              {photosError != null && <MarketError compact error={photosError} />}
              <div className="market-actions">
                <Button type="button" variant="secondary" disabled={busy || photoBusy || !detailReady} onClick={() => void savePhotos()}>
                  {photoBusy ? pt('saving') : pt('save')}
                </Button>
              </div>
            </> : <p className="market-muted">{t('market.photoSelectionUnavailable')}</p>}
          </Card>
        </>}
      </section>
    </div>}
  </main>;
}
