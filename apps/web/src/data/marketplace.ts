import type { Session } from '@supabase/supabase-js';
import { downloadOwnerPhoto, isUnitPhotoPathValid } from './propertyV2';
import { getSupabase } from './supabase';

export type ListingStatus = 'draft' | 'published' | 'paused' | 'rented' | 'closed';
export type ApplicationStatus = 'new' | 'reviewing' | 'shortlisted' | 'accepted' | 'rejected' | 'withdrawn';
export type RentalType = 'entire_unit' | 'private_room' | 'shared_room';
export type PropertyType = 'single_family' | 'multi_family' | 'condo' | 'townhouse' | 'adu' | 'other';
export type ApplicationFieldType = 'text' | 'number' | 'date' | 'select' | 'multiselect' | 'textarea';
export type DisclosureField = 'address' | 'phone' | 'email';
export type ApplicationAnswers = Record<string, unknown>;

export type MarketPhoto = {
  photo_id: string;
  caption: string;
  public_path: string | null;
  sort_order?: number;
  is_cover?: boolean;
  width?: number | null;
  height?: number | null;
};

export type MarketListing = {
  id: string;
  title: string;
  description: string;
  area_summary: string | null;
  rent_amount: number | string | null;
  rent_currency: string;
  rental_type: RentalType | null;
  property_type: PropertyType | null;
  bedrooms: number | null;
  bathrooms: number | null;
  square_feet: number | null;
  available_from: string | null;
  highlights: string[];
  pets_allowed: boolean;
  published_version: number;
  published_at: string | null;
  last_published_at: string | null;
  updated_at: string | null;
  cover_photo: MarketPhoto | null;
  photos: MarketPhoto[];
};

export type ListingRecord = {
  id: string;
  property_id: string;
  unit_id: string | null;
  unit_name?: string | null;
  property_name?: string | null;
  status: ListingStatus;
  title: string;
  description: string;
  area_summary: string;
  rent_amount: number | string | null;
  rent_currency: string;
  rental_type: RentalType | null;
  property_type: PropertyType | null;
  bedrooms: number | null;
  bathrooms: number | null;
  square_feet: number | null;
  available_from: string | null;
  highlights: string[];
  pets_allowed: boolean;
  revision: number;
  published_version: number;
  application_form_id: string | null;
  published_at: string | null;
  last_published_at: string | null;
  paused_at: string | null;
  rented_at: string | null;
  closed_at: string | null;
  created_at: string;
  updated_at: string;
};

export type ApplicationField = {
  key: string;
  label: string;
  type: ApplicationFieldType;
  required: boolean;
  options: string[];
  order: number;
};

export type ApplicationForm = {
  form_id: string;
  version_id: string;
  version: number;
  fields: ApplicationField[];
};

export type ApplicationFieldConfig = {
  key: string;
  label: string;
  type: ApplicationFieldType;
  required: boolean;
  options: string[];
};

export type ApplicationRecord = {
  id: string;
  listing_id: string;
  applicant_id: string;
  form_version_id: string;
  form_snapshot: ApplicationForm | (Record<string, unknown> & { fields?: ApplicationField[] });
  answers: ApplicationAnswers;
  client_submission_id: string;
  status: ApplicationStatus;
  submitted_at: string;
  last_status_at: string;
  created_at: string;
  updated_at: string;
};

export type ApplicationMessage = {
  id: string;
  application_id: string;
  sender_id: string | null;
  body: string;
  created_at: string;
};

export type MarketInquiryStatus = 'waiting_landlord' | 'waiting_applicant' | 'closed';
export type MarketInquiryScope = 'all' | 'mine' | 'landlord';

/** Public conversation DTO: intentionally has no applicant/profile/contact fields. */
export type MarketInquirySummary = {
  id: string;
  listing_id: string;
  listing_title: string;
  area_summary: string | null;
  status: MarketInquiryStatus;
  last_message_at: string | null;
  created_at: string;
  updated_at: string;
  closed_at: string | null;
  viewer_role: 'applicant' | 'landlord';
  unread_count: number;
  last_message_body: string | null;
};

export type MarketInquiryMessage = {
  id: string;
  inquiry_id: string;
  sender_id: string | null;
  sender_role: 'applicant' | 'landlord';
  mine: boolean;
  body: string;
  created_at: string;
  inquiry_status?: MarketInquiryStatus;
};

export type ApplicationDisclosure = {
  application_id: string;
  applicant_id: string;
  disclosed_fields: DisclosureField[];
  address_line1: string | null;
  address_line2: string | null;
  city: string | null;
  state: string | null;
  postal_code: string | null;
  country: string | null;
  phone: string | null;
  email: string | null;
  disclosed_at: string | null;
  withdrawn_at: string | null;
  updated_at: string;
};

export type ApplicationReview = {
  application_id: string;
  landlord_id: string | null;
  note: string;
  rating: number | null;
  created_at: string;
  updated_at: string;
};

export type ApplicationStatusEvent = {
  id: number;
  application_id: string;
  actor_id: string | null;
  from_status: ApplicationStatus | null;
  to_status: ApplicationStatus;
  created_at: string;
};

export type ListingMetrics = {
  impressions: number;
  detail_views: number;
  applications: number;
  shortlisted: number;
  accepted: number;
  invitations: number;
};

/** Owner-only query result. storage_path must never enter a public DTO. */
export type UnitPhotoOption = {
  id: string;
  unit_id: string;
  storage_path: string;
  caption: string;
  sort_order: number;
  is_cover: boolean;
  width: number | null;
  height: number | null;
};

export type ListingPhotoSelection = {
  photo_id: string;
  unit_photo_id: string;
  caption: string;
  sort_order: number;
  is_cover: boolean;
};

export type ManagedListingPhoto = {
  id: string;
  listing_id: string;
  unit_photo_id: string;
  public_storage_path: string | null;
  caption_snapshot: string;
  sort_order: number;
  is_cover: boolean;
};

export type ListingValues = {
  title?: string;
  description?: string;
  rent_amount?: number | null;
  rent_currency?: string;
  rental_type?: RentalType | null;
  property_type?: PropertyType | null;
  bedrooms?: number | null;
  bathrooms?: number | null;
  square_feet?: number | null;
  available_from?: string | null;
  highlights?: string[];
  pets_allowed?: boolean;
};

export type MarketSearchFilters = {
  query?: string;
  city?: string;
  state?: string;
  minRent?: number | null;
  maxRent?: number | null;
  bedrooms?: number | null;
  bathrooms?: number | null;
  propertyType?: PropertyType | '';
  petsOnly?: boolean;
  limit?: number;
  offset?: number;
};

export type ApplicationInvitation = {
  id: string;
  unit_id: string;
  tenancy_id: string | null;
  application_id: string;
  listing_id: string;
  email: string;
  role: string;
  status: string;
  expires_at: string;
  created_at: string;
  /** Returned once by the RPC. Never persist it in analytics or display it in logs. */
  token: string;
};

export class MarketplaceError extends Error {
  code: string;

  constructor(code: string, message?: string) {
    super(message || code);
    this.name = 'MarketplaceError';
    this.code = code;
  }
}

export type ListingDependency = { table: string; count: number };

export class DraftListingHasDependenciesError extends MarketplaceError {
  dependencies: ListingDependency[];

  constructor(dependencies: ListingDependency[]) {
    super('draft_listing_has_dependencies');
    this.name = 'DraftListingHasDependenciesError';
    this.dependencies = dependencies;
  }
}

function errorText(error: unknown): string {
  if (!error || typeof error !== 'object') return String(error ?? '');
  const row = error as { message?: unknown; details?: unknown; code?: unknown; error_description?: unknown };
  return [row.message, row.details, row.code, row.error_description]
    .filter(value => typeof value === 'string')
    .join(' ');
}

export function normalizeMarketplaceError(error: unknown): MarketplaceError {
  if (error instanceof MarketplaceError) return error;
  const text = errorText(error);
  const lower = text.toLowerCase();
  const known = [
    'market inquiry not found or access denied',
    'authentication_required', 'client_submission_id_required', 'listing_not_available',
    'landlord_cannot_apply_to_own_listing', 'application_form_not_available',
    'published_form_version_not_found', 'client_submission_id_reused_for_another_application',
    'invalid_application_status_transition', 'application_closed_for_messages',
    'application_closed_for_disclosure', 'active_listing_exists_for_unit',
    'title_and_rent_required_before_publish', 'published_application_form_required',
    'listing_revision_conflict', 'invalid listing status transition',
    'only draft or paused listings can be edited', 'only draft listings can be deleted',
    'draft_listing_has_dependencies',
    'pause listing before changing photos',
    'client_message_id_reused_with_different_content', 'invalid message body',
    'required field missing', 'unknown field', 'invalid text answer', 'invalid number answer',
    'invalid date answer', 'invalid select answer', 'invalid multiselect answer',
    'invalid disclosure fields', 'complete address required for address disclosure',
    'phone required for phone disclosure', 'valid email required for email disclosure',
    'application_closed_for_invitation', 'not authorized', 'access denied',
    'invalid rent range', 'query too long', 'too many listing photos', 'duplicate listing photo',
    'invalid marketing photo path', 'listing photo not found', 'listing/photo scope mismatch',
    'cover photo is not in the marketing set',
    'photo too large', 'unsupported photo format', 'photo download failed',
    'property_scope_mismatch', 'market photo scope mismatch', 'market_photo_upload_failed',
    'authentication_and_client_message_id_required', 'invalid inquiry scope',
    'landlord_cannot_inquire_about_own_listing', 'market_inquiry_closed',
  ];
  const match = known.find(code => lower.includes(code.toLowerCase()));
  if (match) return new MarketplaceError(match, text || match);
  if (/failed to fetch|networkerror|network request failed|load failed|timeout/i.test(text)) {
    return new MarketplaceError('network', text);
  }
  if (/rate limit|too many requests|429/i.test(text)) return new MarketplaceError('rate_limited', text);
  if (/not found|404|zero rows|p0002/i.test(text)) return new MarketplaceError('not_found', text);
  return new MarketplaceError('server', text || 'server');
}

async function rpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  let result;
  try {
    result = await getSupabase().rpc(name, args);
  } catch (error) {
    throw normalizeMarketplaceError(error);
  }
  if (result.error) throw normalizeMarketplaceError(result.error);
  return result.data as T;
}

function single<T>(data: T | T[] | null | undefined): T | null {
  if (Array.isArray(data)) return (data[0] as T | undefined) ?? null;
  return (data as T | null | undefined) ?? null;
}

export function newClientId(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') return crypto.randomUUID();
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = Array.from(bytes, byte => byte.toString(16).padStart(2, '0')).join('');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const STORAGE_UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const PUBLIC_PHOTO_PATH_PATTERN = new RegExp(
  `^([0-9a-f-]{36})/([0-9a-f-]{36})\\.(jpg|png|webp)$`,
  'i',
);
export const MARKET_PHOTO_MAX_BYTES = 10_485_760;
export type MarketPhotoExtension = 'jpg' | 'png' | 'webp';
export type ValidatedMarketPhoto = {
  blob: Blob;
  extension: MarketPhotoExtension;
  mimeType: 'image/jpeg' | 'image/png' | 'image/webp';
};

export function isUuid(value: string): boolean {
  return UUID_PATTERN.test(value);
}

function isStorageUuid(value: string): boolean {
  return STORAGE_UUID_PATTERN.test(value);
}

function sameUuid(left: string, right: string): boolean {
  return isStorageUuid(left) && left.toLowerCase() === right.toLowerCase();
}

/** Only the RPC's public_path may be rendered; original unit photo paths are rejected. */
export function safePublicPhotoPath(path: unknown): string | null {
  if (typeof path !== 'string') return null;
  const match = PUBLIC_PHOTO_PATH_PATTERN.exec(path);
  if (!match || path.includes('\\') || path.includes('..') || path.startsWith('/')) return null;
  if (!isStorageUuid(match[1]) || !isStorageUuid(match[2])) return null;
  return path;
}

/** Owner-side path check. The original home-photos path must never be used as a market path. */
export function marketPhotoObjectPath(listingId: string, objectId: string, extension: string): string {
  if (!isStorageUuid(listingId) || !isStorageUuid(objectId)) throw new MarketplaceError('invalid marketing photo path');
  if (!['jpg', 'png', 'webp'].includes(extension)) throw new MarketplaceError('unsupported photo format');
  return `${listingId.toLowerCase()}/${objectId.toLowerCase()}.${extension}`;
}

export function isMarketPhotoPathForListing(path: unknown, listingId: string): path is string {
  if (!isStorageUuid(listingId) || typeof path !== 'string') return false;
  const safePath = safePublicPhotoPath(path);
  return Boolean(safePath && safePath.slice(0, 36).toLowerCase() === listingId.toLowerCase());
}

/** Validate actual bytes rather than trusting a Blob's declared MIME type. */
export function validateMarketPhotoBytes(bytes: Uint8Array, declaredSize?: number): ValidatedMarketPhoto['extension'] | null {
  if (bytes.byteLength === 0 || bytes.byteLength > MARKET_PHOTO_MAX_BYTES
    || (declaredSize != null && (!Number.isFinite(declaredSize) || declaredSize <= 0 || declaredSize > MARKET_PHOTO_MAX_BYTES))) {
    return null;
  }
  const isJpeg = bytes.length >= 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff;
  const isPng = bytes.length >= 8
    && bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47
    && bytes[4] === 0x0d && bytes[5] === 0x0a && bytes[6] === 0x1a && bytes[7] === 0x0a;
  const isWebp = bytes.length >= 12
    && bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x46
    && bytes[8] === 0x57 && bytes[9] === 0x45 && bytes[10] === 0x42 && bytes[11] === 0x50;
  return isJpeg ? 'jpg' : isPng ? 'png' : isWebp ? 'webp' : null;
}

function readBlobHeader(blob: Blob, length: number): Promise<Uint8Array> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(new Uint8Array(reader.result as ArrayBuffer));
    reader.onerror = () => reject(reader.error ?? new Error('photo_read_failed'));
    reader.onabort = () => reject(new Error('photo_read_aborted'));
    reader.readAsArrayBuffer(blob.slice(0, length));
  });
}

export async function validateMarketPhotoBlob(blob: Blob): Promise<ValidatedMarketPhoto> {
  if (!blob || blob.size <= 0 || blob.size > MARKET_PHOTO_MAX_BYTES) {
    throw new MarketplaceError('photo too large');
  }
  let header: Uint8Array;
  try {
    // Only a small header is needed; the size limit still applies to the whole blob.
    header = await readBlobHeader(blob, 16);
  } catch {
    throw new MarketplaceError('unsupported photo format');
  }
  const extension = validateMarketPhotoBytes(header, blob.size);
  if (!extension) throw new MarketplaceError('unsupported photo format');
  return {
    blob,
    extension,
    mimeType: extension === 'jpg' ? 'image/jpeg' : `image/${extension}` as ValidatedMarketPhoto['mimeType'],
  };
}

function sanitizePhoto(photo: MarketPhoto | null | undefined, detail: boolean): MarketPhoto | null {
  if (!photo || typeof photo.photo_id !== 'string') return null;
  const publicPath = safePublicPhotoPath(photo.public_path);
  if (!publicPath) return null;
  return {
    photo_id: photo.photo_id,
    caption: typeof photo.caption === 'string' ? photo.caption.slice(0, 240) : '',
    public_path: publicPath,
    ...(detail ? {
      sort_order: Number.isInteger(photo.sort_order) ? photo.sort_order : 0,
      is_cover: Boolean(photo.is_cover),
      width: typeof photo.width === 'number' ? photo.width : null,
      height: typeof photo.height === 'number' ? photo.height : null,
    } : {}),
  };
}

const LISTING_KEYS: Array<keyof MarketListing> = [
  'id', 'title', 'description', 'area_summary', 'rent_amount', 'rent_currency',
  'rental_type', 'property_type', 'bedrooms', 'bathrooms', 'square_feet',
  'available_from', 'highlights', 'pets_allowed', 'published_version',
  'published_at', 'last_published_at', 'updated_at',
];

/** Drop unexpected keys defensively, even if a future RPC accidentally adds one. */
export function sanitizePublicListing(input: unknown, detail = false): MarketListing | null {
  if (!input || typeof input !== 'object') return null;
  const row = input as Record<string, unknown>;
  if (typeof row.id !== 'string' || !isUuid(row.id)) return null;
  const result: Record<string, unknown> = {};
  for (const key of LISTING_KEYS) {
    if (key in row) result[key] = row[key];
  }
  result.title = typeof row.title === 'string' ? row.title.slice(0, 120) : '';
  result.description = detail && typeof row.description === 'string' ? row.description.slice(0, 5000) : '';
  result.area_summary = typeof row.area_summary === 'string' ? row.area_summary.slice(0, 160) : null;
  result.highlights = Array.isArray(row.highlights)
    ? row.highlights.filter((item): item is string => typeof item === 'string').slice(0, 20).map(item => item.slice(0, 80))
    : [];
  result.pets_allowed = row.pets_allowed === true;
  const photos = detail && Array.isArray(row.photos)
    ? row.photos.map(photo => sanitizePhoto(photo as MarketPhoto, true)).filter((photo): photo is MarketPhoto => Boolean(photo))
    : [];
  result.photos = photos;
  const cover = sanitizePhoto(row.cover_photo as MarketPhoto | null, false);
  result.cover_photo = cover ?? (detail ? photos[0] ?? null : null);
  return result as unknown as MarketListing;
}

export function sanitizePublicListings(data: unknown): MarketListing[] {
  if (!Array.isArray(data)) return [];
  return data.map(row => sanitizePublicListing(row)).filter((row): row is MarketListing => Boolean(row));
}

export async function searchMarketplace(filters: MarketSearchFilters = {}): Promise<MarketListing[]> {
  const limit = Math.max(1, Math.min(50, Math.trunc(filters.limit ?? 24)));
  const offset = Math.max(0, Math.trunc(filters.offset ?? 0));
  if ((filters.query ?? '').trim().length > 120) throw new MarketplaceError('query too long');
  if (filters.minRent != null && filters.minRent < 0) throw new MarketplaceError('invalid rent range');
  if (filters.maxRent != null && filters.maxRent < 0) throw new MarketplaceError('invalid rent range');
  if (filters.minRent != null && filters.maxRent != null && filters.minRent > filters.maxRent) {
    throw new MarketplaceError('invalid rent range');
  }
  for (const value of [filters.bedrooms, filters.bathrooms]) {
    if (value != null && (!Number.isFinite(value) || value < 0 || value > 50)) throw new MarketplaceError('invalid room count');
  }
  const data = await rpc<unknown>('search_marketplace', {
    p_query: filters.query?.trim() || null,
    p_city: filters.city?.trim() || null,
    p_state: filters.state?.trim() || null,
    p_min_rent: filters.minRent ?? null,
    p_max_rent: filters.maxRent ?? null,
    p_bedrooms: filters.bedrooms ?? null,
    p_bathrooms: filters.bathrooms ?? null,
    p_property_type: filters.propertyType || null,
    p_pets_only: filters.petsOnly ?? false,
    p_limit: limit,
    p_offset: offset,
  });
  return sanitizePublicListings(data);
}

export async function getMarketplaceListing(listingId: string): Promise<MarketListing | null> {
  if (!isUuid(listingId)) return null;
  const data = await rpc<unknown>('get_marketplace_listing', { p_listing_id: listingId });
  return sanitizePublicListing(data, true);
}

export function normalizeApplicationForm(data: unknown): ApplicationForm | null {
  if (!data || typeof data !== 'object') return null;
  const row = data as Record<string, unknown>;
  if (typeof row.version_id !== 'string' || !isUuid(row.version_id) || !Array.isArray(row.fields)) return null;
  const fields = row.fields.map((value, index): ApplicationField | null => {
    if (!value || typeof value !== 'object') return null;
    const field = value as Record<string, unknown>;
    const type = field.type as ApplicationFieldType;
    if (!['text', 'number', 'date', 'select', 'multiselect', 'textarea'].includes(type)) return null;
    if (typeof field.key !== 'string' || !/^[a-z][a-z0-9_]{0,63}$/.test(field.key)) return null;
    return {
      key: field.key,
      label: typeof field.label === 'string' ? field.label.slice(0, 120) : field.key,
      type,
      required: field.required === true,
      options: Array.isArray(field.options) ? field.options.filter((option): option is string => typeof option === 'string').slice(0, 50) : [],
      order: Number.isInteger(field.order) ? Number(field.order) : index,
    };
  }).filter((field): field is ApplicationField => Boolean(field));
  return {
    form_id: typeof row.form_id === 'string' ? row.form_id : '',
    version_id: row.version_id,
    version: Number(row.version ?? 1),
    fields: fields.sort((a, b) => a.order - b.order),
  };
}

export function validateFieldConfigs(fields: ApplicationFieldConfig[]): Record<number, string> {
  const errors: Record<number, string> = {};
  if (fields.length > 50) errors[fields.length - 1] = 'too_many_fields';
  const keys = new Set<string>();
  fields.forEach((field, index) => {
    if (!/^[a-z][a-z0-9_]{0,63}$/.test(field.key) || keys.has(field.key)) errors[index] = 'key';
    keys.add(field.key);
    if (!field.label.trim() || field.label.trim().length > 120) errors[index] = 'label';
    if (!['text', 'number', 'date', 'select', 'multiselect', 'textarea'].includes(field.type)) errors[index] = 'type';
    if (!Array.isArray(field.options) || field.options.length > 50
      || field.options.some(option => !option.trim() || option.length > 120)) errors[index] = 'options';
    if (['select', 'multiselect'].includes(field.type) && field.options.length === 0) errors[index] = 'options';
    if (!['select', 'multiselect'].includes(field.type) && field.options.length > 0) errors[index] = 'options';
    if (new Set(field.options.map(option => option.trim())).size !== field.options.length) errors[index] = 'options';
  });
  return errors;
}

export async function createApplicationForm(listingId: string, name = 'Rental application'): Promise<{ id: string }> {
  const data = await rpc<{ id: string } | { id: string }[] | null>('create_application_form', {
    p_listing_id: listingId,
    p_name: name.trim().slice(0, 120) || 'Rental application',
  });
  const row = single(data);
  if (!row?.id) throw new MarketplaceError('invalid_form_response');
  return row;
}

export async function saveApplicationFormVersion(formId: string, fields: ApplicationFieldConfig[], versionId?: string | null): Promise<{ version_id: string; version: number; status: string }> {
  if (Object.keys(validateFieldConfigs(fields)).length) throw new MarketplaceError('invalid_application_field');
  const data = await rpc<{ version_id: string; version: number; status: string } | { version_id: string; version: number; status: string }[] | null>(
    'save_application_form_version',
    { p_form_id: formId, p_fields: fields.map(field => ({ ...field, label: field.label.trim(), options: field.options.map(option => option.trim()) })), p_version_id: versionId ?? null },
  );
  const row = single(data);
  if (!row?.version_id) throw new MarketplaceError('invalid_form_response');
  return row;
}

export async function publishApplicationFormVersion(versionId: string): Promise<unknown> {
  return rpc<unknown>('publish_application_form_version', { p_version_id: versionId });
}

export async function getApplicationFormForListing(listingId: string): Promise<ApplicationForm | null> {
  const data = await rpc<unknown>('get_application_form_for_listing', { p_listing_id: listingId });
  return normalizeApplicationForm(data);
}

/** Validate against the published version before the request. The RPC remains authoritative. */
export function validateApplicationAnswers(form: ApplicationForm, answers: ApplicationAnswers): Record<string, string> {
  const errors: Record<string, string> = {};
  const known = new Set(form.fields.map(field => field.key));
  for (const key of Object.keys(answers)) if (!known.has(key)) errors[key] = 'unknown';
  for (const field of form.fields) {
    const value = answers[field.key];
    const empty = value == null || value === '' || (Array.isArray(value) && value.length === 0)
      || (typeof value === 'string' && value.trim() === '');
    if (field.required && empty) { errors[field.key] = 'required'; continue; }
    if (empty) continue;
    if (field.type === 'text' || field.type === 'textarea') {
      const max = field.type === 'text' ? 2000 : 10000;
      if (typeof value !== 'string' || value.length > max) errors[field.key] = 'invalid';
    } else if (field.type === 'number') {
      if (typeof value !== 'number' || !Number.isFinite(value) || value < -1_000_000_000_000 || value > 1_000_000_000_000) {
        errors[field.key] = 'invalid';
      }
    } else if (field.type === 'date') {
      const date = typeof value === 'string' ? new Date(`${value}T00:00:00Z`) : null;
      if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)
        || !date || Number.isNaN(date.getTime()) || date.toISOString().slice(0, 10) !== value) {
        errors[field.key] = 'invalid';
      }
    } else if (field.type === 'select') {
      if (typeof value !== 'string' || !field.options.includes(value)) errors[field.key] = 'invalid';
    } else if (field.type === 'multiselect') {
      if (!Array.isArray(value) || value.length > 50 || new Set(value).size !== value.length
        || value.some(option => typeof option !== 'string' || !field.options.includes(option))) {
        errors[field.key] = 'invalid';
      }
    }
  }
  return errors;
}

export function cleanApplicationAnswers(form: ApplicationForm, answers: ApplicationAnswers): ApplicationAnswers {
  const cleaned: ApplicationAnswers = {};
  for (const field of form.fields) {
    const value = answers[field.key];
    if (value == null || value === '') continue;
    if (typeof value === 'string') {
      const trimmed = value.trim();
      if (trimmed) cleaned[field.key] = field.type === 'text' || field.type === 'textarea' ? trimmed : trimmed;
    } else if (Array.isArray(value)) {
      if (value.length) cleaned[field.key] = value;
    } else if (typeof value === 'number') {
      cleaned[field.key] = value;
    }
  }
  return cleaned;
}

function requireSession(session: Session | null): Session {
  if (!session?.user?.id) throw new MarketplaceError('authentication_required');
  return session;
}

export async function submitApplication(input: {
  session: Session | null;
  listingId: string;
  form: ApplicationForm;
  answers: ApplicationAnswers;
  clientSubmissionId: string;
}): Promise<ApplicationRecord> {
  requireSession(input.session);
  if (!isUuid(input.clientSubmissionId)) throw new MarketplaceError('client_submission_id_required');
  const errors = validateApplicationAnswers(input.form, input.answers);
  if (Object.keys(errors).length) throw new MarketplaceError('invalid_application_answers');
  const data = await rpc<ApplicationRecord | ApplicationRecord[] | null>('submit_application', {
    p_listing_id: input.listingId,
    p_answers: cleanApplicationAnswers(input.form, input.answers),
    p_client_submission_id: input.clientSubmissionId,
    p_form_version_id: input.form.version_id,
  });
  const row = single(data);
  if (!row?.id) throw new MarketplaceError('invalid_application_response');
  return row;
}

export function canWithdrawApplication(status: ApplicationStatus): boolean {
  return status === 'new' || status === 'reviewing' || status === 'shortlisted';
}

export function canMessageApplication(status: ApplicationStatus): boolean {
  return status === 'new' || status === 'reviewing' || status === 'shortlisted' || status === 'accepted';
}

export function canShareDisclosure(status: ApplicationStatus): boolean {
  return canMessageApplication(status);
}

export function allowedApplicationTransitions(status: ApplicationStatus, actor: 'applicant' | 'landlord'): ApplicationStatus[] {
  if (actor === 'applicant') return canWithdrawApplication(status) ? ['withdrawn'] : [];
  if (status === 'new') return ['reviewing', 'shortlisted', 'rejected'];
  if (status === 'reviewing') return ['shortlisted', 'rejected'];
  if (status === 'shortlisted') return ['rejected'];
  return [];
}

export async function transitionApplication(applicationId: string, toStatus: ApplicationStatus): Promise<ApplicationRecord> {
  const data = await rpc<ApplicationRecord | ApplicationRecord[] | null>('transition_application', {
    p_application_id: applicationId,
    p_to_status: toStatus,
  });
  const row = single(data);
  if (!row?.id) throw new MarketplaceError('invalid_application_response');
  return row;
}

export async function sendApplicationMessage(input: {
  applicationId: string;
  body: string;
  clientMessageId: string;
}): Promise<ApplicationMessage> {
  const body = input.body.trim();
  if (body.length < 1 || body.length > 4000) throw new MarketplaceError('invalid message body');
  if (!isUuid(input.clientMessageId)) throw new MarketplaceError('authentication_and_client_message_id_required');
  const data = await rpc<ApplicationMessage | ApplicationMessage[] | null>('send_application_message', {
    p_application_id: input.applicationId,
    p_body: body,
    p_client_message_id: input.clientMessageId,
  });
  const row = single(data);
  if (!row?.id) throw new MarketplaceError('invalid_message_response');
  return row;
}

export async function listApplicationMessages(applicationId: string): Promise<ApplicationMessage[]> {
  const { data, error } = await getSupabase()
    .from('application_messages')
    .select('id,application_id,sender_id,body,created_at')
    .eq('application_id', applicationId)
    .order('created_at', { ascending: true })
    .order('id', { ascending: true });
  if (error) throw normalizeMarketplaceError(error);
  return (data ?? []) as ApplicationMessage[];
}

export const MARKET_INQUIRY_BODY_MAX = 4000;

export function validateMarketInquiryBody(body: string): 'empty' | 'too_long' | null {
  const trimmed = body.trim();
  if (!trimmed) return 'empty';
  if (trimmed.length > MARKET_INQUIRY_BODY_MAX) return 'too_long';
  return null;
}

function inquirySummary(input: unknown): MarketInquirySummary | null {
  if (!input || typeof input !== 'object') return null;
  const row = input as Record<string, unknown>;
  if (typeof row.id !== 'string' || typeof row.listing_id !== 'string'
    || typeof row.listing_title !== 'string') return null;
  return {
    id: row.id,
    listing_id: row.listing_id,
    listing_title: row.listing_title.slice(0, 120),
    area_summary: typeof row.area_summary === 'string' ? row.area_summary.slice(0, 160) : null,
    status: row.status === 'waiting_applicant' || row.status === 'closed' ? row.status : 'waiting_landlord',
    last_message_at: typeof row.last_message_at === 'string' ? row.last_message_at : null,
    created_at: typeof row.created_at === 'string' ? row.created_at : '',
    updated_at: typeof row.updated_at === 'string' ? row.updated_at : '',
    closed_at: typeof row.closed_at === 'string' ? row.closed_at : null,
    viewer_role: row.viewer_role === 'landlord' ? 'landlord' : 'applicant',
    unread_count: Number.isFinite(Number(row.unread_count)) ? Math.max(0, Number(row.unread_count)) : 0,
    last_message_body: typeof row.last_message_body === 'string' ? row.last_message_body.slice(0, 240) : null,
  };
}

function inquiryMessage(input: unknown): MarketInquiryMessage | null {
  if (!input || typeof input !== 'object') return null;
  const row = input as Record<string, unknown>;
  if (typeof row.id !== 'string' || typeof row.inquiry_id !== 'string' || typeof row.body !== 'string') return null;
  return {
    id: row.id,
    inquiry_id: row.inquiry_id,
    sender_id: typeof row.sender_id === 'string' ? row.sender_id : null,
    sender_role: row.sender_role === 'landlord' ? 'landlord' : 'applicant',
    mine: row.mine === true,
    body: row.body,
    created_at: typeof row.created_at === 'string' ? row.created_at : '',
    ...(row.inquiry_status === 'waiting_landlord' || row.inquiry_status === 'waiting_applicant' || row.inquiry_status === 'closed'
      ? { inquiry_status: row.inquiry_status } : {}),
  };
}

export async function listMarketInquiries(scope: MarketInquiryScope = 'all'): Promise<MarketInquirySummary[]> {
  const data = await rpc<unknown>('list_market_inquiries', { p_scope: scope });
  if (!Array.isArray(data)) throw new MarketplaceError('invalid_market_inquiry_response');
  return data.map(inquirySummary).filter((row): row is MarketInquirySummary => Boolean(row));
}

export async function getMarketInquiry(inquiryId: string): Promise<MarketInquirySummary | null> {
  const data = await rpc<unknown>('get_market_inquiry', { p_inquiry_id: inquiryId });
  return inquirySummary(single(data));
}

export async function listMarketInquiryMessages(inquiryId: string, limit = 200): Promise<MarketInquiryMessage[]> {
  const safeLimit = Math.max(1, Math.min(500, Math.trunc(limit)));
  const data = await rpc<unknown>('list_market_inquiry_messages', {
    p_inquiry_id: inquiryId,
    p_limit: safeLimit,
  });
  if (!Array.isArray(data)) throw new MarketplaceError('invalid_market_inquiry_response');
  return data.map(inquiryMessage).filter((row): row is MarketInquiryMessage => Boolean(row));
}

export async function startMarketInquiry(input: {
  session: Session | null;
  listingId: string;
  body: string;
  clientMessageId: string;
}): Promise<MarketInquirySummary> {
  requireSession(input.session);
  if (!isUuid(input.listingId) || !isUuid(input.clientMessageId)) {
    throw new MarketplaceError('authentication_and_client_message_id_required');
  }
  const validation = validateMarketInquiryBody(input.body);
  if (validation) throw new MarketplaceError('invalid message body');
  const data = await rpc<unknown>('start_market_inquiry', {
    p_listing_id: input.listingId,
    p_body: input.body.trim(),
    p_client_message_id: input.clientMessageId,
  });
  const row = inquirySummary(single(data));
  if (!row) throw new MarketplaceError('invalid_market_inquiry_response');
  return row;
}

export async function sendMarketInquiryMessage(input: {
  inquiryId: string;
  body: string;
  clientMessageId: string;
  reopen?: boolean;
}): Promise<MarketInquiryMessage> {
  if (!isUuid(input.inquiryId) || !isUuid(input.clientMessageId)) {
    throw new MarketplaceError('authentication_and_client_message_id_required');
  }
  if (validateMarketInquiryBody(input.body)) throw new MarketplaceError('invalid message body');
  const data = await rpc<unknown>('send_market_inquiry_message', {
    p_inquiry_id: input.inquiryId,
    p_body: input.body.trim(),
    p_client_message_id: input.clientMessageId,
    p_reopen: input.reopen ?? false,
  });
  const row = inquiryMessage(single(data));
  if (!row) throw new MarketplaceError('invalid_market_inquiry_response');
  return row;
}

export async function closeMarketInquiry(inquiryId: string): Promise<MarketInquirySummary> {
  const data = await rpc<unknown>('close_market_inquiry', { p_inquiry_id: inquiryId });
  const row = inquirySummary(single(data));
  if (!row) throw new MarketplaceError('invalid_market_inquiry_response');
  return row;
}

export async function markMarketInquiryRead(inquiryId: string): Promise<void> {
  await rpc<unknown>('mark_market_inquiry_read', { p_inquiry_id: inquiryId });
}

export type DisclosureInput = {
  fields: DisclosureField[];
  addressLine1?: string;
  addressLine2?: string;
  city?: string;
  state?: string;
  postalCode?: string;
  country?: string;
  phone?: string;
  email?: string;
};

export function validateDisclosureInput(input: DisclosureInput): Record<string, string> {
  const errors: Record<string, string> = {};
  const fields = [...new Set(input.fields)];
  if (!fields.length || fields.some(field => !['address', 'phone', 'email'].includes(field))) {
    errors.fields = 'invalid';
  }
  if (fields.includes('address')) {
    if (!input.addressLine1?.trim()) errors.addressLine1 = 'required';
    if (!input.city?.trim()) errors.city = 'required';
    if (!input.state?.trim()) errors.state = 'required';
    if (!input.postalCode?.trim()) errors.postalCode = 'required';
    if (!input.country?.trim() || !/^[A-Za-z]{2}$/.test(input.country.trim())) errors.country = 'invalid';
  }
  if (fields.includes('phone') && !input.phone?.trim()) errors.phone = 'required';
  if (fields.includes('email') && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(input.email?.trim() ?? '')) errors.email = 'invalid';
  return errors;
}

export async function shareApplicationDisclosure(applicationId: string, input: DisclosureInput): Promise<ApplicationDisclosure> {
  if (Object.keys(validateDisclosureInput(input)).length) throw new MarketplaceError('invalid_disclosure');
  const data = await rpc<ApplicationDisclosure | ApplicationDisclosure[] | null>('share_application_disclosure', {
    p_application_id: applicationId,
    p_fields: [...new Set(input.fields)].sort(),
    p_address_line1: input.fields.includes('address') ? input.addressLine1!.trim() : null,
    p_address_line2: input.fields.includes('address') ? input.addressLine2?.trim() || null : null,
    p_city: input.fields.includes('address') ? input.city!.trim() : null,
    p_state: input.fields.includes('address') ? input.state!.trim() : null,
    p_postal_code: input.fields.includes('address') ? input.postalCode!.trim() : null,
    p_country: input.fields.includes('address') ? input.country!.trim().toUpperCase() : 'US',
    p_phone: input.fields.includes('phone') ? input.phone!.trim() : null,
    p_email: input.fields.includes('email') ? input.email!.trim() : null,
  });
  const row = single(data);
  if (!row?.application_id) throw new MarketplaceError('invalid_disclosure_response');
  return row;
}

export async function withdrawApplicationDisclosure(applicationId: string): Promise<void> {
  const data = await rpc<unknown>('withdraw_application_disclosure', { p_application_id: applicationId });
  if (data != null && typeof data === 'object' && 'error' in data) throw normalizeMarketplaceError(data);
}

/** Never render values for fields absent from disclosed_fields or after withdrawal. */
export function visibleDisclosure(disclosure: ApplicationDisclosure | null | undefined): Partial<ApplicationDisclosure> {
  if (!disclosure || disclosure.withdrawn_at || !Array.isArray(disclosure.disclosed_fields)) return {};
  const fields = new Set(disclosure.disclosed_fields);
  return {
    ...(fields.has('address') ? {
      address_line1: disclosure.address_line1,
      address_line2: disclosure.address_line2,
      city: disclosure.city,
      state: disclosure.state,
      postal_code: disclosure.postal_code,
      country: disclosure.country,
    } : {}),
    ...(fields.has('phone') ? { phone: disclosure.phone } : {}),
    ...(fields.has('email') ? { email: disclosure.email } : {}),
  };
}

export async function getApplicationDisclosure(applicationId: string): Promise<ApplicationDisclosure | null> {
  const { data, error } = await getSupabase()
    .from('application_disclosures')
    .select('application_id,applicant_id,disclosed_fields,address_line1,address_line2,city,state,postal_code,country,phone,email,disclosed_at,withdrawn_at,updated_at')
    .eq('application_id', applicationId)
    .maybeSingle();
  if (error) throw normalizeMarketplaceError(error);
  return (data as ApplicationDisclosure | null) ?? null;
}

export async function upsertApplicationReview(applicationId: string, note: string, rating: number | null): Promise<ApplicationReview> {
  if (note.length > 4000 || (rating != null && (!Number.isInteger(rating) || rating < 1 || rating > 5))) {
    throw new MarketplaceError('invalid review');
  }
  const data = await rpc<ApplicationReview | ApplicationReview[] | null>('upsert_application_review', {
    p_application_id: applicationId,
    p_note: note,
    p_rating: rating,
  });
  const row = single(data);
  if (!row?.application_id) throw new MarketplaceError('invalid_review_response');
  return row;
}

export async function getApplicationReview(applicationId: string): Promise<ApplicationReview | null> {
  const { data, error } = await getSupabase()
    .from('application_landlord_reviews')
    .select('application_id,landlord_id,note,rating,created_at,updated_at')
    .eq('application_id', applicationId)
    .maybeSingle();
  if (error) throw normalizeMarketplaceError(error);
  return (data as ApplicationReview | null) ?? null;
}

export async function listApplicationStatusEvents(applicationId: string): Promise<ApplicationStatusEvent[]> {
  const { data, error } = await getSupabase()
    .from('application_status_events')
    .select('id,application_id,actor_id,from_status,to_status,created_at')
    .eq('application_id', applicationId)
    .order('created_at', { ascending: true })
    .order('id', { ascending: true });
  if (error) throw normalizeMarketplaceError(error);
  return (data ?? []) as ApplicationStatusEvent[];
}

export async function listMyApplications(): Promise<ApplicationRecord[]> {
  const { data, error } = await getSupabase()
    .from('applications')
    .select('id,listing_id,applicant_id,form_version_id,form_snapshot,answers,client_submission_id,status,submitted_at,last_status_at,created_at,updated_at')
    .order('submitted_at', { ascending: false });
  if (error) throw normalizeMarketplaceError(error);
  return (data ?? []) as ApplicationRecord[];
}

export async function listListingApplications(listingId: string): Promise<ApplicationRecord[]> {
  const { data, error } = await getSupabase()
    .from('applications')
    .select('id,listing_id,applicant_id,form_version_id,form_snapshot,answers,client_submission_id,status,submitted_at,last_status_at,created_at,updated_at')
    .eq('listing_id', listingId)
    .order('submitted_at', { ascending: false });
  if (error) throw normalizeMarketplaceError(error);
  return (data ?? []) as ApplicationRecord[];
}

export async function getApplication(applicationId: string): Promise<ApplicationRecord | null> {
  const { data, error } = await getSupabase()
    .from('applications')
    .select('id,listing_id,applicant_id,form_version_id,form_snapshot,answers,client_submission_id,status,submitted_at,last_status_at,created_at,updated_at')
    .eq('id', applicationId)
    .maybeSingle();
  if (error) throw normalizeMarketplaceError(error);
  return (data as ApplicationRecord | null) ?? null;
}

export async function listListingMetrics(listingId: string): Promise<ListingMetrics> {
  const data = await rpc<Partial<ListingMetrics> | null>('get_listing_metrics', { p_listing_id: listingId });
  return {
    impressions: Number(data?.impressions ?? 0),
    detail_views: Number(data?.detail_views ?? 0),
    applications: Number(data?.applications ?? 0),
    shortlisted: Number(data?.shortlisted ?? 0),
    accepted: Number(data?.accepted ?? 0),
    invitations: Number(data?.invitations ?? 0),
  };
}

export async function createInvitationForApplication(input: {
  applicationId: string;
  email: string;
  role?: 'tenant' | 'co_tenant';
  expiresInSeconds?: number;
}): Promise<ApplicationInvitation> {
  const data = await rpc<ApplicationInvitation[] | ApplicationInvitation | null>('create_invitation_for_application', {
    p_application_id: input.applicationId,
    p_email: input.email.trim(),
    p_role: input.role ?? 'tenant',
    p_expires_in_seconds: input.expiresInSeconds ?? 604800,
  });
  const row = single(data);
  if (!row?.token || row.application_id !== input.applicationId) throw new MarketplaceError('invalid_invitation_response');
  return row;
}

// ---------------------------------------------------------------------------
// Landlord listing management. There is deliberately no "list all listings"
// RPC; the owner-only RLS SELECT policy is the authorized read path.
// ---------------------------------------------------------------------------

const LISTING_COLUMNS = 'id,property_id,unit_id,status,title,description,area_summary,rent_amount,rent_currency,rental_type,property_type,bedrooms,bathrooms,square_feet,available_from,highlights,pets_allowed,revision,published_version,application_form_id,published_at,last_published_at,paused_at,rented_at,closed_at,created_at,updated_at';

export async function listManagedListings(propertyId?: string, unitId?: string | null): Promise<ListingRecord[]> {
  let query = getSupabase().from('listings').select(LISTING_COLUMNS).order('updated_at', { ascending: false });
  if (propertyId) query = query.eq('property_id', propertyId);
  // Passing propertyId alone deliberately aggregates all its listings for the
  // property manager. An exact public/whole-home scope must pass null explicitly.
  if (unitId !== undefined) query = unitId === null ? query.is('unit_id', null) : query.eq('unit_id', unitId);
  const { data, error } = await query;
  if (error) throw normalizeMarketplaceError(error);
  return (data ?? []) as ListingRecord[];
}

export async function getManagedListing(listingId: string): Promise<ListingRecord | null> {
  const { data, error } = await getSupabase().from('listings').select(LISTING_COLUMNS).eq('id', listingId).maybeSingle();
  if (error) throw normalizeMarketplaceError(error);
  return (data as ListingRecord | null) ?? null;
}

export async function createListing(propertyIdOrUnitId: string, unitIdOrValues: string | null | ListingValues = {}, maybeValues: ListingValues = {}): Promise<ListingRecord> {
  const legacyCall = typeof unitIdOrValues !== 'string' && unitIdOrValues !== null;
  const propertyId = legacyCall ? null : propertyIdOrUnitId;
  const unitId = legacyCall ? propertyIdOrUnitId : unitIdOrValues;
  const values = legacyCall ? unitIdOrValues : maybeValues;
  if ((legacyCall && !unitId) || (!legacyCall && !propertyId)) throw new MarketplaceError('invalid_listing_values');
  const data = await rpc<ListingRecord | ListingRecord[] | null>('create_listing', {
    ...(propertyId ? { p_property_id: propertyId } : {}),
    p_unit_id: unitId,
    p_values: values,
  });
  const row = single(data);
  if (!row?.id) throw new MarketplaceError('invalid_listing_response');
  return row;
}

export function validateListingValues(values: ListingValues): Record<string, string> {
  const errors: Record<string, string> = {};
  if (values.title != null && values.title.length > 120) errors.title = 'invalid';
  if (values.description != null && values.description.length > 5000) errors.description = 'invalid';
  if (values.rent_amount != null && (!Number.isFinite(values.rent_amount) || values.rent_amount < 0 || values.rent_amount > 9_999_999_999.99)) errors.rent_amount = 'invalid';
  if (values.rent_currency != null && !/^[A-Z]{3}$/.test(values.rent_currency)) errors.rent_currency = 'invalid';
  if (values.bedrooms != null && (!Number.isFinite(values.bedrooms) || values.bedrooms < 0 || values.bedrooms > 50)) errors.bedrooms = 'invalid';
  if (values.bathrooms != null && (!Number.isFinite(values.bathrooms) || values.bathrooms < 0 || values.bathrooms > 50)) errors.bathrooms = 'invalid';
  if (values.square_feet != null && (!Number.isInteger(values.square_feet) || values.square_feet < 1 || values.square_feet > 1_000_000)) errors.square_feet = 'invalid';
  if (values.available_from != null) {
    const date = new Date(`${values.available_from}T00:00:00Z`);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(values.available_from) || Number.isNaN(date.getTime()) || date.toISOString().slice(0, 10) !== values.available_from) errors.available_from = 'invalid';
  }
  if (values.highlights && (values.highlights.length > 20 || values.highlights.some(item => item.trim().length < 1 || item.trim().length > 80))) errors.highlights = 'invalid';
  return errors;
}

export async function saveListing(listingId: string, values: ListingValues, expectedRevision?: number): Promise<ListingRecord> {
  if (Object.keys(validateListingValues(values)).length) throw new MarketplaceError('invalid_listing_values');
  const data = await rpc<ListingRecord | ListingRecord[] | null>('save_listing', {
    p_listing_id: listingId,
    p_values: values,
    p_expected_revision: expectedRevision ?? null,
  });
  const row = single(data);
  if (!row?.id) throw new MarketplaceError('invalid_listing_response');
  return row;
}

export function allowedListingTransitions(status: ListingStatus): ListingStatus[] {
  if (status === 'draft') return ['published', 'closed'];
  if (status === 'published') return ['paused', 'rented', 'closed'];
  if (status === 'paused') return ['published', 'rented', 'closed'];
  if (status === 'rented') return ['closed'];
  return [];
}

export async function transitionListing(listingId: string, toStatus: ListingStatus): Promise<ListingRecord> {
  const data = await rpc<ListingRecord | ListingRecord[] | null>('transition_listing', {
    p_listing_id: listingId,
    p_to_status: toStatus,
  });
  const row = single(data);
  if (!row?.id) throw new MarketplaceError('invalid_listing_response');
  return row;
}

/**
 * Delete a draft through the owner-only RPC. The database transaction is the
 * source of truth. Once it commits, Storage cleanup is strictly best effort:
 * neither a thrown client error nor a Storage error response may turn this
 * into a failed deletion or make the UI retain a now-deleted selection.
 */
export async function deleteDraftListing(listingId: string): Promise<{ storagePaths: string[] }> {
  if (!isUuid(listingId)) throw new MarketplaceError('invalid_listing_id');
  const data = await rpc<unknown>('delete_draft_listing', { p_listing_id: listingId });
  const row = single(data) as Record<string, unknown> | null;
  if (row?.deleted !== true) {
    if (row?.reason === 'dependencies') {
      const dependencies = Array.isArray(row.dependencies)
        ? row.dependencies.flatMap(value => {
          if (!value || typeof value !== 'object') return [];
          const dependency = value as Record<string, unknown>;
          return typeof dependency.table === 'string'
            ? [{ table: dependency.table, count: Number(dependency.count) || 0 }]
            : [];
        })
        : [];
      throw new DraftListingHasDependenciesError(dependencies);
    }
    throw new MarketplaceError(
      typeof row?.reason === 'string' ? row.reason : 'draft_listing_delete_rejected',
    );
  }
  if (typeof row.listing_id !== 'string' || row.listing_id.toLowerCase() !== listingId.toLowerCase()
    || !Array.isArray(row.storage_paths)) {
    throw new MarketplaceError('invalid_draft_listing_delete_response');
  }

  const storagePaths = [...new Set(row.storage_paths.filter((path): path is string =>
    isMarketPhotoPathForListing(path, listingId)))];
  if (storagePaths.length > 0) {
    try {
      const { error } = await getSupabase().storage.from('market-photos').remove(storagePaths);
      if (error) {
        // Private objects become unreadable as soon as their listing is gone;
        // orphaned bytes can be reclaimed by a separate storage lifecycle job.
      }
    } catch {
      // Best effort only; deliberately ignored after the committed DB delete.
    }
  }
  return { storagePaths };
}

export async function listManagedListingPhotos(listingId: string): Promise<ManagedListingPhoto[]> {
  const { data, error } = await getSupabase()
    .from('listing_photos')
    .select('id,listing_id,unit_photo_id,public_storage_path,caption_snapshot,sort_order,is_cover')
    .eq('listing_id', listingId)
    .order('sort_order', { ascending: true })
    .order('created_at', { ascending: true });
  if (error) throw normalizeMarketplaceError(error);
  return (data ?? []) as ManagedListingPhoto[];
}

export async function listUnitPhotoOptions(unitId: string): Promise<UnitPhotoOption[]> {
  const { data, error } = await getSupabase()
    .from('unit_photos')
    .select('id,unit_id,storage_path,caption,sort_order,is_cover,width,height')
    .eq('unit_id', unitId)
    .is('archived_at', null)
    .order('sort_order', { ascending: true })
    .order('created_at', { ascending: true });
  if (error) throw normalizeMarketplaceError(error);
  return (data ?? []) as UnitPhotoOption[];
}

export async function setListingPhotos(listingId: string, unitPhotoIds: string[], coverUnitPhotoId?: string | null): Promise<ListingPhotoSelection[]> {
  if (unitPhotoIds.length > 30 || new Set(unitPhotoIds.map(id => id.toLowerCase())).size !== unitPhotoIds.length) {
    throw new MarketplaceError('too many listing photos');
  }
  if (!isStorageUuid(listingId) || unitPhotoIds.some(id => !isStorageUuid(id))
    || (coverUnitPhotoId != null && coverUnitPhotoId !== '' && !isStorageUuid(coverUnitPhotoId))) {
    throw new MarketplaceError('listing/photo scope mismatch');
  }
  const data = await rpc<ListingPhotoSelection[] | null>('set_listing_photos', {
    p_listing_id: listingId,
    p_unit_photo_ids: unitPhotoIds,
    p_cover_unit_photo_id: coverUnitPhotoId || null,
  });
  if (!Array.isArray(data) || data.length !== unitPhotoIds.length) throw new MarketplaceError('invalid_photo_response');
  const byUnitPhoto = new Set(data.map(photo => photo.unit_photo_id.toLowerCase()));
  if (byUnitPhoto.size !== unitPhotoIds.length || unitPhotoIds.some(id => !byUnitPhoto.has(id.toLowerCase()))) {
    throw new MarketplaceError('invalid_photo_response');
  }
  return data;
}

export async function registerListingPhotoPublicPath(listingPhotoId: string, publicPath: string, expectedListingId?: string): Promise<{ id: string; public_path: string }> {
  if (!isStorageUuid(listingPhotoId) || !safePublicPhotoPath(publicPath)
    || (expectedListingId != null && !isMarketPhotoPathForListing(publicPath, expectedListingId))) {
    throw new MarketplaceError('invalid marketing photo path');
  }
  const data = await rpc<{ id: string; public_path: string } | { id: string; public_path: string }[] | null>(
    'register_listing_photo_public_path',
    { p_listing_photo_id: listingPhotoId, p_public_storage_path: publicPath },
  );
  const row = single(data);
  if (!row || row.id !== listingPhotoId || row.public_path !== publicPath
    || (expectedListingId != null && !isMarketPhotoPathForListing(row.public_path, expectedListingId))) {
    throw new MarketplaceError('invalid_photo_response');
  }
  return row;
}

/** Download through the Supabase Storage client so auth headers and errors follow the configured client. */
export async function downloadMarketPhoto(publicPath: string, _session: Session | null, signal?: AbortSignal): Promise<Blob> {
  const safePath = safePublicPhotoPath(publicPath);
  if (!safePath) throw new MarketplaceError('invalid marketing photo path');
  signal?.throwIfAborted();
  const { data, error } = await getSupabase().storage.from('market-photos').download(safePath);
  signal?.throwIfAborted();
  if (error || !data) throw normalizeMarketplaceError(error ?? new Error('photo unavailable'));
  return data;
}

export type MarketPhotoUploadStage = 'downloading' | 'validating' | 'uploading' | 'registering';
export type MarketPhotoUploadInput = {
  listingId: string;
  listingPhotoId: string;
  unitId: string;
  unitPhotoId: string;
  sourceStoragePath: string;
  signal?: AbortSignal;
  onStage?: (stage: MarketPhotoUploadStage) => void;
};

function throwIfAborted(signal?: AbortSignal): void {
  signal?.throwIfAborted();
}

/**
 * Copy one owner original into the private market bucket. The object UUID is
 * the current listing_photos.id, so Storage ownership and the registration RPC
 * agree. upsert is limited to that same row/object and makes a retry after an
 * uncertain upload safe; unchanged registered photos never call this.
 */
export async function uploadMarketPhoto(input: MarketPhotoUploadInput): Promise<{ id: string; public_path: string }> {
  const { listingId, listingPhotoId, unitId, unitPhotoId, sourceStoragePath, signal, onStage } = input;
  if (!isStorageUuid(listingId) || !isStorageUuid(listingPhotoId)
    || !isStorageUuid(unitId) || !isStorageUuid(unitPhotoId)
    || !isUnitPhotoPathValid(sourceStoragePath, unitId)
    || !sameUuid(sourceStoragePath.slice(0, 36), unitId)
    || !sameUuid(sourceStoragePath.slice(37, 73), unitPhotoId)) {
    throw new MarketplaceError('property_scope_mismatch');
  }
  throwIfAborted(signal);
  onStage?.('downloading');
  let original: Blob;
  try {
    original = await downloadOwnerPhoto(unitId, sourceStoragePath, signal);
  } catch (error) {
    if (signal?.aborted) throw error;
    throw new MarketplaceError('photo download failed', errorText(error));
  }
  throwIfAborted(signal);
  onStage?.('validating');
  const validated = await validateMarketPhotoBlob(original);
  const publicPath = marketPhotoObjectPath(listingId, listingPhotoId, validated.extension);
  throwIfAborted(signal);

  onStage?.('uploading');
  const { error } = await getSupabase().storage.from('market-photos').upload(publicPath, validated.blob, {
    contentType: validated.mimeType,
    cacheControl: '3600',
    upsert: true,
  });
  throwIfAborted(signal);
  if (error) throw normalizeMarketplaceError(error);

  onStage?.('registering');
  return registerListingPhotoPublicPath(listingPhotoId, publicPath, listingId);
}

export type MarketPhotoPrepareStatus =
  | 'waiting' | 'downloading' | 'validating' | 'uploading' | 'registering'
  | 'ready' | 'reused' | 'error';

export type MarketPhotoProgress = {
  unitPhotoId: string;
  listingPhotoId?: string;
  status: MarketPhotoPrepareStatus;
  error?: unknown;
};

export type PrepareListingPhotosInput = {
  listingId: string;
  unitId: string | null;
  unitPhotoIds: string[];
  coverUnitPhotoId?: string | null;
  unitPhotos: UnitPhotoOption[];
  signal?: AbortSignal;
  onProgress?: (progress: MarketPhotoProgress) => void;
};

export type PrepareListingPhotosResult = {
  photos: ManagedListingPhoto[];
  /** Failures keyed by stable unit_photo_id; other photos continue processing. */
  failures: Record<string, unknown>;
};

function assertSelectedUnitPhotos(unitId: string | null, unitPhotoIds: string[], unitPhotos: UnitPhotoOption[]): Map<string, UnitPhotoOption> {
  // Clearing a listing's photo set does not read or copy any unit object.
  // Whole-home listings with no unit must be able to publish an empty set.
  if (unitPhotoIds.length === 0 && unitPhotos.length === 0) return new Map();
  if (!unitId || !isStorageUuid(unitId)) throw new MarketplaceError('property_scope_mismatch');
  const verifiedUnitId: string = unitId;
  const options = new Map<string, UnitPhotoOption>();
  for (const option of unitPhotos) {
    if (!sameUuid(option.unit_id, verifiedUnitId) || !isStorageUuid(option.id)
      || !isUnitPhotoPathValid(option.storage_path, verifiedUnitId)
      || !sameUuid(option.storage_path.slice(37, 73), option.id)) {
      throw new MarketplaceError('property_scope_mismatch');
    }
    options.set(option.id.toLowerCase(), option);
  }
  for (const id of unitPhotoIds) {
    const option = options.get(id.toLowerCase());
    if (!option || option.id.toLowerCase() !== id.toLowerCase()) throw new MarketplaceError('listing/photo scope mismatch');
  }
  return options;
}

/**
 * Persist the selected set first (SQL preserves paths by unit_photo_id), then
 * prepare only missing copies sequentially. A failure is isolated to its
 * photo and can be retried without resetting the other registered paths.
 */
export async function prepareListingPhotos(input: PrepareListingPhotosInput): Promise<PrepareListingPhotosResult> {
  const { listingId, unitId, unitPhotoIds, coverUnitPhotoId, unitPhotos, signal, onProgress } = input;
  const options = assertSelectedUnitPhotos(unitId, unitPhotoIds, unitPhotos);
  if (unitPhotoIds.length > 0 && !unitId) throw new MarketplaceError('property_scope_mismatch');
  throwIfAborted(signal);
  await setListingPhotos(listingId, unitPhotoIds, coverUnitPhotoId);
  throwIfAborted(signal);
  let photos = await listManagedListingPhotos(listingId);
  if (photos.length !== unitPhotoIds.length) throw new MarketplaceError('invalid_photo_response');

  const failures: Record<string, unknown> = {};
  for (const photo of photos) {
    throwIfAborted(signal);
    const key = photo.unit_photo_id;
    const option = options.get(key.toLowerCase());
    if (!option || !sameUuid(photo.listing_id, listingId) || !sameUuid(photo.unit_photo_id, key)) {
      failures[key] = new MarketplaceError('listing/photo scope mismatch');
      onProgress?.({ unitPhotoId: key, listingPhotoId: photo.id, status: 'error', error: failures[key] });
      continue;
    }
    if (photo.public_storage_path && isMarketPhotoPathForListing(photo.public_storage_path, listingId)) {
      onProgress?.({ unitPhotoId: key, listingPhotoId: photo.id, status: 'reused' });
      continue;
    }
    // A malformed/foreign legacy value is never rendered. Replace it with a
    // freshly validated copy rather than permanently blocking this row.

    try {
      if (!unitId) throw new MarketplaceError('property_scope_mismatch');
      const registered = await uploadMarketPhoto({
        listingId,
        listingPhotoId: photo.id,
        unitId,
        unitPhotoId: key,
        sourceStoragePath: option.storage_path,
        signal,
        onStage: status => onProgress?.({ unitPhotoId: key, listingPhotoId: photo.id, status }),
      });
      photo.public_storage_path = registered.public_path;
      onProgress?.({ unitPhotoId: key, listingPhotoId: photo.id, status: 'ready' });
    } catch (error) {
      if (signal?.aborted) throw error;
      failures[key] = error;
      onProgress?.({ unitPhotoId: key, listingPhotoId: photo.id, status: 'error', error });
    }
  }
  throwIfAborted(signal);
  photos = await listManagedListingPhotos(listingId);
  return { photos, failures };
}

export async function retryListingPhoto(input: {
  listingId: string;
  unitId: string;
  photo: ManagedListingPhoto;
  unitPhoto: UnitPhotoOption;
  signal?: AbortSignal;
  onStage?: MarketPhotoUploadInput['onStage'];
}): Promise<ManagedListingPhoto> {
  const { photo, unitPhoto } = input;
  if (!sameUuid(photo.listing_id, input.listingId) || !sameUuid(photo.unit_photo_id, unitPhoto.id)
    || !sameUuid(unitPhoto.unit_id, input.unitId)
    || (photo.public_storage_path && isMarketPhotoPathForListing(photo.public_storage_path, input.listingId))) {
    throw new MarketplaceError('market photo scope mismatch');
  }
  const registered = await uploadMarketPhoto({
    listingId: input.listingId,
    listingPhotoId: photo.id,
    unitId: input.unitId,
    unitPhotoId: photo.unit_photo_id,
    sourceStoragePath: unitPhoto.storage_path,
    signal: input.signal,
    onStage: input.onStage,
  });
  return { ...photo, public_storage_path: registered.public_path };
}

const VIEWER_KEY_STORAGE = 'aircnc.marketplace.viewer-key';

/** First-party pseudonymous key only; no fingerprint or third-party identifier. */
export function marketplaceViewerKey(): string {
  try {
    const existing = localStorage.getItem(VIEWER_KEY_STORAGE);
    if (existing && isUuid(existing)) return existing;
    const created = newClientId();
    localStorage.setItem(VIEWER_KEY_STORAGE, created);
    return created;
  } catch {
    return newClientId();
  }
}

export async function recordMarketplaceEvent(
  listingId: string,
  eventType: 'impression' | 'detail',
  viewerKey: string,
): Promise<void> {
  await rpc<unknown>('record_marketplace_event', {
    p_listing_id: listingId,
    p_event_type: eventType,
    p_viewer_key: viewerKey,
  });
}

export function listingShareUrl(listingId: string): string {
  const base = `${window.location.origin}${window.location.pathname}`;
  return `${base}#/market?listing=${encodeURIComponent(listingId)}`;
}
