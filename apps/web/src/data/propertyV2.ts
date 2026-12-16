import { getSupabase, readPublicSupabaseConfig } from './supabase';
import {
  createUuid, isUuid, parsePropertyScope, recordMatchesScope,
  type PropertyScope,
} from './propertyScope';

export { createUuid, isUuid } from './propertyScope';

export const PHOTO_MAX_BYTES = 10_485_760;
export const DOCUMENT_MAX_BYTES = 10_485_760;
export const PHOTO_CAPTION_MAX = 240;
export const PHOTO_SORT_MAX = 9_999;

export const ASSET_CATEGORIES = [
  'appliance', 'hvac', 'water_heater', 'roof', 'electrical', 'plumbing',
  'smoke_detector', 'security', 'furniture', 'other',
] as const;

export type AssetCategory = typeof ASSET_CATEGORIES[number];
export type PurchaseCurrency = string;
export type OwnershipType = 'individual' | 'joint' | 'trust' | 'llc' | 'other';
export type HoaFrequency = 'monthly' | 'quarterly' | 'annually';

export const OWNERSHIP_TYPES: readonly OwnershipType[] = ['individual', 'joint', 'trust', 'llc', 'other'];
export const HOA_FREQUENCIES: readonly HoaFrequency[] = ['monthly', 'quarterly', 'annually'];

export type PropertyPrivateDetails = {
  // Added by the R7 scoped-delete migration. Legacy rows are backfilled.
  id: string;
  property_id: string;
  year_built: number | null;
  renovated_year: number | null;
  purchased_on: string | null;
  purchase_year: number | null;
  purchase_price: number | null;
  purchase_currency: string;
  lot_square_feet: number | null;
  insurance_note: string;
  tax_note: string;
  private_note: string;
  // Optional when reading JSON from a pre-R8 environment/row. The form treats
  // missing values as blank, while PATCH never rewrites unknown future fields.
  ownership_type?: OwnershipType | null;
  ownership_entity?: string | null;
  parcel_apn?: string | null;
  insurance_provider?: string | null;
  insurance_policy_number?: string | null;
  insurance_coverage_amount?: number | null;
  insurance_renews_on?: string | null;
  insurance_renews_year?: number | null;
  annual_property_tax?: number | null;
  hoa_name?: string | null;
  hoa_amount?: number | null;
  hoa_frequency?: HoaFrequency | null;
  mortgage_lender?: string | null;
  mortgage_monthly_amount?: number | null;
  updated_at?: string | null;
};

export type PrivateDetailsDraft = {
  year_built: string;
  renovated_year: string;
  purchased_on: string;
  purchase_year: string;
  purchase_price: string;
  purchase_currency: string;
  lot_square_feet: string;
  ownership_type: string;
  ownership_entity: string;
  parcel_apn: string;
  insurance_provider: string;
  insurance_policy_number: string;
  insurance_coverage_amount: string;
  insurance_renews_on: string;
  annual_property_tax: string;
  hoa_name: string;
  hoa_amount: string;
  hoa_frequency: string;
  mortgage_lender: string;
  mortgage_monthly_amount: string;
  insurance_note: string;
  tax_note: string;
  private_note: string;
};

export type PrivateDetailsWrite = {
  property_id: string;
  year_built: number | null;
  renovated_year: number | null;
  purchased_on: string | null;
  purchase_year: number | null;
  purchase_price: number | null;
  purchase_currency: string;
  lot_square_feet: number | null;
  ownership_type: OwnershipType | null;
  ownership_entity: string;
  parcel_apn: string;
  insurance_provider: string;
  insurance_policy_number: string;
  insurance_coverage_amount: number | null;
  insurance_renews_on: string | null;
  insurance_renews_year: number | null;
  annual_property_tax: number | null;
  hoa_name: string;
  hoa_amount: number | null;
  hoa_frequency: HoaFrequency | null;
  mortgage_lender: string;
  mortgage_monthly_amount: number | null;
  insurance_note: string;
  tax_note: string;
  private_note: string;
};

export type PropertyAsset = {
  id: string;
  property_id: string;
  unit_id: string | null;
  category: AssetCategory;
  brand: string;
  model: string;
  serial_number: string;
  installed_on: string | null;
  installed_year?: number | null;
  purchased_on: string | null;
  purchased_year?: number | null;
  purchase_price: number | null;
  purchase_currency: string;
  supplier_name: string;
  supplier_phone: string;
  supplier_website: string;
  warranty_starts_on: string | null;
  warranty_starts_year?: number | null;
  warranty_ends_on: string | null;
  warranty_ends_year?: number | null;
  support_phone: string;
  support_website: string;
  notes: string;
  archived_at: string | null;
  created_at?: string | null;
  updated_at?: string | null;
};

export type AssetDraft = {
  category: string;
  brand: string;
  model: string;
  serial_number: string;
  installed_on: string;
  purchased_on: string;
  purchase_price: string;
  purchase_currency: string;
  supplier_name: string;
  supplier_phone: string;
  supplier_website: string;
  warranty_starts_on: string;
  warranty_ends_on: string;
  support_phone: string;
  support_website: string;
  notes: string;
};

export type AssetWrite = Omit<AssetDraft,
  'installed_on' | 'purchased_on' | 'purchase_price' | 'warranty_starts_on' | 'warranty_ends_on'
> & {
  property_id: string;
  unit_id: string | null;
  category: AssetCategory;
  installed_on: string | null;
  installed_year: number | null;
  purchased_on: string | null;
  purchased_year: number | null;
  purchase_price: number | null;
  warranty_starts_on: string | null;
  warranty_starts_year: number | null;
  warranty_ends_on: string | null;
  warranty_ends_year: number | null;
};

export type UnitPhoto = {
  id: string;
  property_id: string;
  unit_id: string | null;
  storage_path: string;
  caption: string;
  sort_order: number;
  is_cover: boolean;
  shared_with_tenants: boolean;
  width: number | null;
  height: number | null;
  size_bytes: number | null;
  archived_at: string | null;
  created_at?: string | null;
  updated_at?: string | null;
};

export type AssetDocument = {
  id: string;
  asset_id: string;
  property_id: string;
  unit_id: string | null;
  storage_path: string;
  original_name: string;
  mime_type: 'image/jpeg' | 'image/png' | 'image/webp' | 'application/pdf';
  size_bytes: number;
  archived_at: string | null;
  created_at?: string | null;
};

export type ValidationErrorCode =
  | 'scope' | 'yearRange' | 'yearOrder' | 'invalidDate' | 'invalidPrice'
  | 'currency' | 'areaRange' | 'noteLong' | 'textLong' | 'invalidPhone'
  | 'invalidWebsite' | 'warrantyOrder' | 'captionLong' | 'sortRange'
  | 'privateEmpty' | 'invalidEnum' | 'purchaseDate';

export type FieldErrors<T> = Partial<Record<keyof T | 'form', ValidationErrorCode>>;
export type ParseResult<D, W> =
  | { ok: true; value: W }
  | { ok: false; errors: FieldErrors<D> };

const DATE_PATTERN = /^(\d{4})-(\d{2})-(\d{2})$/;
const MONEY_PATTERN = /^\d{1,12}(?:\.\d{1,2})?$/;
const PHONE_PATTERN = /^[0-9+() .-]+$/;

export const PRIVATE_DETAIL_COLUMNS = 'id,property_id,year_built,renovated_year,purchased_on,purchase_year,purchase_price,purchase_currency,lot_square_feet,ownership_type,ownership_entity,parcel_apn,insurance_provider,insurance_policy_number,insurance_coverage_amount,insurance_renews_on,insurance_renews_year,annual_property_tax,hoa_name,hoa_amount,hoa_frequency,mortgage_lender,mortgage_monthly_amount,insurance_note,tax_note,private_note,updated_at';

// Only these explicitly known columns may be PATCHed on an existing row. In
// particular, property_id/id/updated_at and unknown future JSON fields are not
// copied from a loaded record or an upsert-style whole-object payload.
const PRIVATE_DETAIL_WRITE_KEYS = [
  'year_built', 'renovated_year', 'purchased_on', 'purchase_year', 'purchase_price',
  'purchase_currency', 'lot_square_feet', 'ownership_type', 'ownership_entity',
  'parcel_apn', 'insurance_provider', 'insurance_policy_number',
  'insurance_coverage_amount', 'insurance_renews_on', 'insurance_renews_year', 'annual_property_tax',
  'hoa_name', 'hoa_amount', 'hoa_frequency', 'mortgage_lender',
  'mortgage_monthly_amount', 'insurance_note', 'tax_note', 'private_note',
] as const satisfies readonly (keyof PrivateDetailsWrite)[];

export type PrivateDetailsPatch = Pick<PrivateDetailsWrite, typeof PRIVATE_DETAIL_WRITE_KEYS[number]>;
export const ASSET_COLUMNS = 'id,property_id,unit_id,category,brand,model,serial_number,installed_on,installed_year,purchased_on,purchased_year,purchase_price,purchase_currency,supplier_name,supplier_phone,supplier_website,warranty_starts_on,warranty_starts_year,warranty_ends_on,warranty_ends_year,support_phone,support_website,notes,archived_at,created_at,updated_at';
const R8_PRIVATE_DETAIL_COLUMNS = 'id,property_id,year_built,renovated_year,purchased_on,purchase_year,purchase_price,purchase_currency,lot_square_feet,ownership_type,ownership_entity,parcel_apn,insurance_provider,insurance_policy_number,insurance_coverage_amount,insurance_renews_on,annual_property_tax,hoa_name,hoa_amount,hoa_frequency,mortgage_lender,mortgage_monthly_amount,insurance_note,tax_note,private_note,updated_at';
const LEGACY_PRIVATE_DETAIL_COLUMNS = 'id,property_id,year_built,renovated_year,purchased_on,purchase_year,purchase_price,purchase_currency,lot_square_feet,insurance_provider,insurance_policy_number,insurance_coverage_amount,insurance_renews_on,annual_property_tax,insurance_note,tax_note,private_note,updated_at';
const LEGACY_ASSET_COLUMNS = 'id,property_id,unit_id,category,brand,model,serial_number,installed_on,purchased_on,purchase_price,purchase_currency,supplier_name,supplier_phone,supplier_website,warranty_starts_on,warranty_ends_on,support_phone,support_website,notes,archived_at,created_at,updated_at';

function isMissingSelectedColumn(error: unknown): boolean {
  if (!error || typeof error !== 'object') return false;
  const candidate = error as { code?: unknown; message?: unknown };
  const code = typeof candidate.code === 'string' ? candidate.code : '';
  const message = typeof candidate.message === 'string' ? candidate.message : '';
  return code === '42703' || code === 'PGRST204'
    || /column .* does not exist/i.test(message)
    || /could not find the .*column/i.test(message);
}
export const PHOTO_COLUMNS = 'id,property_id,unit_id,storage_path,caption,sort_order,is_cover,shared_with_tenants,width,height,size_bytes,archived_at,created_at,updated_at';
export const DOCUMENT_COLUMNS = 'id,asset_id,property_id,unit_id,storage_path,original_name,mime_type,size_bytes,archived_at,created_at';

export function emptyPrivateDetails(): PrivateDetailsDraft {
  return {
    year_built: '', renovated_year: '', purchased_on: '', purchase_year: '', purchase_price: '',
    purchase_currency: 'USD', lot_square_feet: '', ownership_type: '', ownership_entity: '',
    parcel_apn: '', insurance_provider: '', insurance_policy_number: '',
    insurance_coverage_amount: '', insurance_renews_on: '', annual_property_tax: '',
    hoa_name: '', hoa_amount: '', hoa_frequency: '', mortgage_lender: '',
    mortgage_monthly_amount: '', insurance_note: '', tax_note: '', private_note: '',
  };
}

export function privateDetailsDraft(record: PropertyPrivateDetails | null | undefined): PrivateDetailsDraft {
  if (!record) return emptyPrivateDetails();
  const empty = emptyPrivateDetails();
  return {
    ...empty,
    year_built: record.year_built?.toString() ?? '',
    renovated_year: record.renovated_year?.toString() ?? '',
    purchased_on: record.purchased_on ?? '',
    // One acquisition-date control: prefer the exact legacy date when present.
    purchase_year: record.purchased_on ?? record.purchase_year?.toString() ?? '',
    purchase_price: record.purchase_price?.toString() ?? '',
    purchase_currency: record.purchase_currency || 'USD',
    lot_square_feet: record.lot_square_feet?.toString() ?? '',
    ownership_type: record.ownership_type ?? '',
    ownership_entity: record.ownership_entity ?? '',
    parcel_apn: record.parcel_apn ?? '',
    insurance_provider: record.insurance_provider ?? '',
    insurance_policy_number: record.insurance_policy_number ?? '',
    insurance_coverage_amount: record.insurance_coverage_amount?.toString() ?? '',
    insurance_renews_on: record.insurance_renews_on ?? record.insurance_renews_year?.toString() ?? '',
    annual_property_tax: record.annual_property_tax?.toString() ?? '',
    hoa_name: record.hoa_name ?? '',
    hoa_amount: record.hoa_amount?.toString() ?? '',
    hoa_frequency: record.hoa_frequency ?? '',
    mortgage_lender: record.mortgage_lender ?? '',
    mortgage_monthly_amount: record.mortgage_monthly_amount?.toString() ?? '',
    insurance_note: record.insurance_note ?? '',
    tax_note: record.tax_note ?? '',
    private_note: record.private_note ?? '',
  };
}

export function emptyAssetDraft(): AssetDraft {
  return {
    category: 'appliance', brand: '', model: '', serial_number: '',
    installed_on: '', purchased_on: '', purchase_price: '', purchase_currency: 'USD',
    supplier_name: '', supplier_phone: '', supplier_website: '',
    warranty_starts_on: '', warranty_ends_on: '', support_phone: '', support_website: '', notes: '',
  };
}

export function assetDraft(asset: PropertyAsset): AssetDraft {
  return {
    category: asset.category,
    brand: asset.brand,
    model: asset.model,
    serial_number: asset.serial_number,
    installed_on: asset.installed_on ?? asset.installed_year?.toString() ?? '',
    purchased_on: asset.purchased_on ?? asset.purchased_year?.toString() ?? '',
    purchase_price: asset.purchase_price?.toString() ?? '',
    purchase_currency: asset.purchase_currency || 'USD',
    supplier_name: asset.supplier_name,
    supplier_phone: asset.supplier_phone,
    supplier_website: asset.supplier_website,
    warranty_starts_on: asset.warranty_starts_on ?? asset.warranty_starts_year?.toString() ?? '',
    warranty_ends_on: asset.warranty_ends_on ?? asset.warranty_ends_year?.toString() ?? '',
    support_phone: asset.support_phone,
    support_website: asset.support_website,
    notes: asset.notes,
  };
}

export function isValidIsoDate(value: string): boolean {
  const match = DATE_PATTERN.exec(value.trim());
  if (!match) return false;
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  if (year < 1000 || month < 1 || month > 12 || day < 1) return false;
  const leap = year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0);
  const days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  return day <= days[month - 1];
}

function codePointLength(value: string): number {
  return Array.from(value).length;
}

function optionalInteger(value: string): number | null {
  const trimmed = value.trim();
  if (!trimmed) return null;
  if (!/^\d+$/.test(trimmed)) return Number.NaN;
  return Number(trimmed);
}

function optionalMoney(value: string): number | null {
  const trimmed = value.trim();
  if (!trimmed) return null;
  if (!MONEY_PATTERN.test(trimmed)) return Number.NaN;
  const amount = Number(trimmed);
  return Number.isFinite(amount) ? amount : Number.NaN;
}

type DateParts = { date: string | null; year: number | null };

function optionalDateParts(
  value: string,
  errors: Partial<Record<string, ValidationErrorCode>>,
  key: string,
): DateParts {
  const trimmed = value.trim();
  if (!trimmed) return { date: null, year: null };
  const yearOnly = /^[0-9]{4}$/.test(trimmed);
  const fullDateShape = /^[0-9]{4}[-/][0-9]{1,2}[-/][0-9]{1,2}$/.test(trimmed);
  if (yearOnly) {
    const year = Number(trimmed);
    if (year < 1800 || year > 2200) errors[key] = 'yearRange';
    return { date: null, year };
  }
  if (fullDateShape) {
    const parts = trimmed.replaceAll('/', '-').split('-');
    const normalized = `${parts[0]}-${parts[1].padStart(2, '0')}-${parts[2].padStart(2, '0')}`;
    if (!isValidIsoDate(normalized)) {
      errors[key] = 'invalidDate';
      return { date: null, year: null };
    }
    const year = Number(normalized.slice(0, 4));
    if (year < 1800 || year > 2200) errors[key] = 'yearRange';
    return { date: normalized, year };
  }
  errors[key] = 'invalidDate';
  return { date: null, year: null };
}

function optionalDate(value: string, errors: Partial<Record<string, ValidationErrorCode>>, key: string): string | null {
  return optionalDateParts(value, errors, key).date;
}

export function normalizeCurrency(value: string): string {
  return value.trim().toUpperCase();
}

/** Normalize contact text for storage without imposing a URL format. */
export function optionalWebsiteText(value: string): string | null {
  const trimmed = value.trim();
  if (!trimmed) return null;
  return codePointLength(trimmed) <= 500 ? trimmed : null;
}

/** Only HTTP(S) URLs, with an inferred https scheme, are safe in href. */
export function safeHttpUrl(value: string): string | null {
  const trimmed = value.trim();
  if (!trimmed || codePointLength(trimmed) > 500) return null;
  try {
    const candidate = trimmed.includes('://') ? trimmed : `https://${trimmed}`;
    const url = new URL(candidate);
    if (url.protocol !== 'https:' && url.protocol !== 'http:') return null;
    if (!url.hostname) return null;
    return url.href;
  } catch {
    return null;
  }
}

export function isValidPhone(value: string): boolean {
  const trimmed = value.trim();
  if (!trimmed) return true;
  if (codePointLength(trimmed) > 40 || !PHONE_PATTERN.test(trimmed)) return false;
  const digits = trimmed.replace(/\D/g, '');
  return digits.length >= 3 && digits.length <= 15;
}

/** Returns a dial-only URL built from validated digits, never the raw input. */
export function dialHref(value: string): string | null {
  if (!isValidPhone(value) || !value.trim()) return null;
  const hasPlus = value.trim().startsWith('+');
  const digits = value.replace(/\D/g, '');
  return `tel:${hasPlus ? '+' : ''}${digits}`;
}

const PRIVATE_TEXT_LIMITS = {
  ownership_entity: 200,
  parcel_apn: 80,
  insurance_provider: 160,
  insurance_policy_number: 120,
  hoa_name: 160,
  mortgage_lender: 160,
} as const satisfies Partial<Record<keyof PrivateDetailsDraft, number>>;

const LEDGER_AMOUNT_KEYS = [
  'insurance_coverage_amount', 'annual_property_tax', 'hoa_amount', 'mortgage_monthly_amount',
] as const;

function optionalLedgerMoney(value: string): number | null {
  const amount = optionalMoney(value);
  // numeric(14,2) and the R8 CHECK constrain every new amount to strictly
  // below 10^12. Zero remains a meaningful, explicitly entered value.
  return amount !== null && !Number.isNaN(amount) && amount >= 1_000_000_000_000 ? Number.NaN : amount;
}

export function privateDetailsHasContent(draft: PrivateDetailsDraft): boolean {
  const numericOrDateValues = [
    draft.year_built, draft.renovated_year, draft.purchased_on, draft.purchase_year,
    draft.purchase_price, draft.lot_square_feet, draft.insurance_coverage_amount,
    draft.insurance_renews_on, draft.annual_property_tax, draft.hoa_amount,
    draft.mortgage_monthly_amount,
  ];
  if (numericOrDateValues.some(value => value.trim())) return true;
  // purchase_currency and hoa_frequency intentionally do not count on their
  // own. The R8 database CHECK also excludes hoa_frequency from content.
  if (draft.ownership_type.trim()) return true;
  return [
    draft.ownership_entity, draft.parcel_apn, draft.insurance_provider,
    draft.insurance_policy_number, draft.hoa_name, draft.mortgage_lender,
    draft.insurance_note, draft.tax_note, draft.private_note,
  ].some(value => value.trim().length > 0);
}

export function parsePrivateDetailsDraft(
  propertyId: string,
  draft: PrivateDetailsDraft,
): ParseResult<PrivateDetailsDraft, PrivateDetailsWrite> {
  const errors: FieldErrors<PrivateDetailsDraft> = {};
  if (!isUuid(propertyId)) errors.purchase_currency = 'scope';

  const yearBuilt = optionalInteger(draft.year_built);
  if (Number.isNaN(yearBuilt) || (yearBuilt !== null && (yearBuilt < 1800 || yearBuilt > 2200))) {
    errors.year_built = 'yearRange';
  }
  const renovatedYear = optionalInteger(draft.renovated_year);
  if (Number.isNaN(renovatedYear) || (renovatedYear !== null && (renovatedYear < 1800 || renovatedYear > 2200))) {
    errors.renovated_year = 'yearRange';
  } else if (renovatedYear !== null && yearBuilt !== null && !Number.isNaN(yearBuilt) && renovatedYear < yearBuilt) {
    errors.renovated_year = 'yearOrder';
  }

  // The purchase_year draft field is the single acquisition-date input.
  // purchased_on remains in the API model for legacy records and integrations.
  const purchaseInput = draft.purchase_year.trim() || draft.purchased_on.trim();
  let purchasedOn: string | null = null;
  let purchaseYear: number | null = null;
  const yearOnly = /^[0-9]{4}$/.test(purchaseInput);
  const fullDateShape = /^[0-9]{4}[-/][0-9]{1,2}[-/][0-9]{1,2}$/.test(purchaseInput);
  if (purchaseInput && yearOnly) {
    purchaseYear = Number(purchaseInput);
  } else if (purchaseInput && fullDateShape) {
    const parts = purchaseInput.replaceAll('/', '-').split('-');
    const normalized = `${parts[0]}-${parts[1].padStart(2, '0')}-${parts[2].padStart(2, '0')}`;
    purchasedOn = optionalDate(normalized, errors, 'purchase_year');
    if (purchasedOn && isValidIsoDate(purchasedOn)) purchaseYear = Number(purchasedOn.slice(0, 4));
  } else if (purchaseInput) {
    errors.purchase_year = 'yearRange';
  }
  if (purchaseInput && !errors.purchase_year &&
      (purchaseYear === null || purchaseYear < 1800 || purchaseYear > 2200)) {
    errors.purchase_year = 'yearRange';
  }
  // Preserve the legacy error key for existing tests/integrations; the form
  // renders both keys on the same single acquisition-date control.
  if (errors.purchase_year) errors.purchased_on = errors.purchase_year;
  const purchasePrice = optionalMoney(draft.purchase_price);
  if (Number.isNaN(purchasePrice)) errors.purchase_price = 'invalidPrice';
  const purchaseCurrency = normalizeCurrency(draft.purchase_currency);
  if (!/^[A-Z]{3}$/.test(purchaseCurrency)) errors.purchase_currency = 'currency';
  const lotSquareFeet = optionalInteger(draft.lot_square_feet);
  if (Number.isNaN(lotSquareFeet) || (lotSquareFeet !== null && (lotSquareFeet <= 0 || lotSquareFeet > 2_147_483_647))) {
    errors.lot_square_feet = 'areaRange';
  }

  const ownershipType = draft.ownership_type.trim();
  if (ownershipType && !OWNERSHIP_TYPES.includes(ownershipType as OwnershipType)) errors.ownership_type = 'invalidEnum';
  const hoaFrequency = draft.hoa_frequency.trim();
  if (hoaFrequency && !HOA_FREQUENCIES.includes(hoaFrequency as HoaFrequency)) errors.hoa_frequency = 'invalidEnum';
  const renewal = optionalDateParts(draft.insurance_renews_on, errors, 'insurance_renews_on');

  const amounts = Object.fromEntries(LEDGER_AMOUNT_KEYS.map(key => [key, optionalLedgerMoney(draft[key])])) as {
    [K in typeof LEDGER_AMOUNT_KEYS[number]]: number | null;
  };
  for (const key of LEDGER_AMOUNT_KEYS) {
    if (Number.isNaN(amounts[key])) errors[key] = 'invalidPrice';
  }
  for (const [key, limit] of Object.entries(PRIVATE_TEXT_LIMITS) as [keyof typeof PRIVATE_TEXT_LIMITS, number][]) {
    if (codePointLength(draft[key]) > limit) errors[key] = 'textLong';
  }
  if (codePointLength(draft.insurance_note) > 4_000) errors.insurance_note = 'noteLong';
  if (codePointLength(draft.tax_note) > 4_000) errors.tax_note = 'noteLong';
  if (codePointLength(draft.private_note) > 8_000) errors.private_note = 'noteLong';
  if (!privateDetailsHasContent(draft)) errors.form = 'privateEmpty';

  if (Object.keys(errors).length) return { ok: false, errors };
  return {
    ok: true,
    value: {
      property_id: propertyId,
      year_built: yearBuilt,
      renovated_year: renovatedYear,
      purchased_on: purchasedOn,
      purchase_year: purchaseYear,
      purchase_price: purchasePrice,
      purchase_currency: purchaseCurrency,
      lot_square_feet: lotSquareFeet,
      ownership_type: ownershipType ? ownershipType as OwnershipType : null,
      ownership_entity: draft.ownership_entity.trim(),
      parcel_apn: draft.parcel_apn.trim(),
      insurance_provider: draft.insurance_provider.trim(),
      insurance_policy_number: draft.insurance_policy_number.trim(),
      insurance_coverage_amount: amounts.insurance_coverage_amount,
      insurance_renews_on: renewal.date,
      insurance_renews_year: renewal.year,
      annual_property_tax: amounts.annual_property_tax,
      hoa_name: draft.hoa_name.trim(),
      hoa_amount: amounts.hoa_amount,
      hoa_frequency: hoaFrequency ? hoaFrequency as HoaFrequency : null,
      mortgage_lender: draft.mortgage_lender.trim(),
      mortgage_monthly_amount: amounts.mortgage_monthly_amount,
      insurance_note: draft.insurance_note,
      tax_note: draft.tax_note,
      private_note: draft.private_note,
    },
  };
}

export function parseAssetDraft(
  propertyId: string,
  unitId: string | null | undefined,
  draft: AssetDraft,
): ParseResult<AssetDraft, AssetWrite> {
  const errors: FieldErrors<AssetDraft> = {};
  let scope: PropertyScope | null = null;
  try {
    scope = parsePropertyScope(propertyId, unitId);
  } catch {
    errors.category = 'scope';
  }
  if (!ASSET_CATEGORIES.includes(draft.category as AssetCategory)) errors.category = 'scope';
  if (codePointLength(draft.brand) > 120) errors.brand = 'textLong';
  if (codePointLength(draft.model) > 160) errors.model = 'textLong';
  if (codePointLength(draft.serial_number) > 160) errors.serial_number = 'textLong';
  if (codePointLength(draft.supplier_name) > 160) errors.supplier_name = 'textLong';
  if (!isValidPhone(draft.supplier_phone)) errors.supplier_phone = 'invalidPhone';
  if (optionalWebsiteText(draft.supplier_website) === null && draft.supplier_website.trim()) errors.supplier_website = 'textLong';
  if (!isValidPhone(draft.support_phone)) errors.support_phone = 'invalidPhone';
  if (optionalWebsiteText(draft.support_website) === null && draft.support_website.trim()) errors.support_website = 'textLong';
  if (codePointLength(draft.notes) > 8_000) errors.notes = 'noteLong';

  const installed = optionalDateParts(draft.installed_on, errors, 'installed_on');
  const purchased = optionalDateParts(draft.purchased_on, errors, 'purchased_on');
  const warrantyStart = optionalDateParts(draft.warranty_starts_on, errors, 'warranty_starts_on');
  const warrantyEnd = optionalDateParts(draft.warranty_ends_on, errors, 'warranty_ends_on');
  if (warrantyStart.year !== null && warrantyEnd.year !== null && (
    warrantyEnd.year < warrantyStart.year
    || (warrantyEnd.year === warrantyStart.year && warrantyStart.date !== null
      && warrantyEnd.date !== null && warrantyEnd.date < warrantyStart.date)
  )) {
    errors.warranty_ends_on = 'warrantyOrder';
  }
  const purchasePrice = optionalMoney(draft.purchase_price);
  if (Number.isNaN(purchasePrice)) errors.purchase_price = 'invalidPrice';
  const purchaseCurrency = normalizeCurrency(draft.purchase_currency);
  if (!/^[A-Z]{3}$/.test(purchaseCurrency)) errors.purchase_currency = 'currency';

  if (Object.keys(errors).length) return { ok: false, errors };
  return {
    ok: true,
    value: {
      property_id: scope!.propertyId,
      unit_id: scope!.unitId,
      category: draft.category as AssetCategory,
      brand: draft.brand.trim(),
      model: draft.model.trim(),
      serial_number: draft.serial_number.trim(),
      installed_on: installed.date,
      installed_year: installed.year,
      purchased_on: purchased.date,
      purchased_year: purchased.year,
      purchase_price: purchasePrice,
      purchase_currency: purchaseCurrency,
      supplier_name: draft.supplier_name.trim(),
      supplier_phone: draft.supplier_phone.trim(),
      supplier_website: optionalWebsiteText(draft.supplier_website) ?? '',
      warranty_starts_on: warrantyStart.date,
      warranty_starts_year: warrantyStart.year,
      warranty_ends_on: warrantyEnd.date,
      warranty_ends_year: warrantyEnd.year,
      support_phone: draft.support_phone.trim(),
      support_website: optionalWebsiteText(draft.support_website) ?? '',
      notes: draft.notes,
    },
  };
}

export function validatePhotoEdit(caption: string, sortOrder: number | null): FieldErrors<{ caption: string; sort_order: string }> {
  const errors: ReturnType<typeof validatePhotoEdit> = {};
  if (codePointLength(caption) > PHOTO_CAPTION_MAX) errors.caption = 'captionLong';
  if (sortOrder === null || !Number.isInteger(sortOrder) || sortOrder < 0 || sortOrder > PHOTO_SORT_MAX) errors.sort_order = 'sortRange';
  return errors;
}

export function storageScopeNamespace(propertyId: string, unitId?: string | null): string {
  return parsePropertyScope(propertyId, unitId).unitId ?? parsePropertyScope(propertyId).propertyId;
}

export function photoStoragePath(
  propertyId: string,
  unitId: string | null | undefined,
  photoId: string,
  extension: 'jpg' | 'png' | 'webp',
): string {
  if (!isUuid(photoId) || !['jpg', 'png', 'webp'].includes(extension)) throw new Error('property_scope_mismatch');
  return `${storageScopeNamespace(propertyId, unitId).toLowerCase()}/${photoId.toLowerCase()}.${extension}`;
}

export function isUnitPhotoPathValid(path: string, propertyId: string, unitId?: string | null): boolean {
  if (path.includes('\\') || path.includes('..') || path.startsWith('/')) return false;
  let namespace: string;
  try { namespace = storageScopeNamespace(propertyId, unitId); } catch { return false; }
  const match = /^([0-9a-f-]{36})\/([0-9a-f-]{36})\.(jpg|png|webp)$/i.exec(path);
  return Boolean(match && match[1].toLowerCase() === namespace.toLowerCase() && isUuid(match[1]) && isUuid(match[2]));
}

export function assertPhotoScope(photo: UnitPhoto, propertyId: string, unitId?: string | null): void {
  const scope = parsePropertyScope(propertyId, unitId);
  if (!recordMatchesScope(photo, scope) || !isUnitPhotoPathValid(photo.storage_path, propertyId, scope.unitId)) {
    throw new Error('property_scope_mismatch');
  }
}

function assertAssetScope(asset: PropertyAsset, propertyId: string, unitId?: string | null, includeAllUnits = false): void {
  if (includeAllUnits) {
    // Property ownership is enforced by Postgres RLS. UUID validation catches
    // malformed responses without depending on a still-loading unit directory.
    if (asset.property_id !== propertyId || (asset.unit_id !== null && !isUuid(asset.unit_id))) {
      throw new Error('property_scope_mismatch');
    }
    return;
  }
  const scope = parsePropertyScope(propertyId, unitId);
  if (!recordMatchesScope(asset, scope)) throw new Error('property_scope_mismatch');
}

// The Supabase query builder has deeply generic filter types. Keep this small
// boundary dynamically typed so nullable exact-scope filtering does not blow
// up TypeScript instantiation; callers still validate every returned row.
/* eslint-disable-next-line @typescript-eslint/no-explicit-any */
function withinScope(query: any, scope: PropertyScope): any {
  const propertyScoped = query.eq('property_id', scope.propertyId);
  return scope.unitId === null
    ? propertyScoped.is('unit_id', null)
    : propertyScoped.eq('unit_id', scope.unitId);
}

export function sortPhotos(photos: UnitPhoto[]): UnitPhoto[] {
  return [...photos].sort((a, b) => {
    if (Boolean(a.archived_at) !== Boolean(b.archived_at)) return a.archived_at ? 1 : -1;
    if (a.sort_order !== b.sort_order) return a.sort_order - b.sort_order;
    return (a.created_at ?? '').localeCompare(b.created_at ?? '');
  });
}

export function filterAssets(
  assets: PropertyAsset[],
  query: string,
  category: AssetCategory | 'all',
  showArchived: boolean,
): PropertyAsset[] {
  const needle = query.trim().toLocaleLowerCase();
  return assets.filter(asset => {
    if (asset.archived_at && !showArchived) return false;
    if (category !== 'all' && asset.category !== category) return false;
    if (!needle) return true;
    return [asset.brand, asset.model, asset.serial_number, asset.supplier_name, asset.notes]
      .join(' ').toLocaleLowerCase().includes(needle);
  });
}

export type WarrantyState = 'none' | 'upcoming' | 'expired' | 'openEnded' | 'active' | 'uncertain';

function localIsoDate(now: Date): string {
  const year = now.getFullYear();
  const month = String(now.getMonth() + 1).padStart(2, '0');
  const day = String(now.getDate()).padStart(2, '0');
  return `${year}-${month}-${day}`;
}

export function warrantyState(asset: Pick<PropertyAsset,
  'warranty_starts_on' | 'warranty_ends_on' | 'warranty_starts_year' | 'warranty_ends_year'
>, now = new Date()): WarrantyState {
  const startInput = asset.warranty_starts_on ?? asset.warranty_starts_year?.toString() ?? null;
  const endInput = asset.warranty_ends_on ?? asset.warranty_ends_year?.toString() ?? null;
  const start = startInput && /^[0-9]{4}$|^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(startInput)
    ? startInput : null;
  const end = endInput && /^[0-9]{4}$|^[0-9]{4}-[0-9]{2}-[0-9]{2}$/.test(endInput)
    ? endInput : null;
  if (!start && !end) return 'none';
  const today = localIsoDate(now);
  const currentYear = now.getFullYear();
  const startYear = start ? Number(start.slice(0, 4)) : null;
  const endYear = end ? Number(end.slice(0, 4)) : null;
  if (start && startYear !== null && (startYear > currentYear || (start.length === 10 && today < start))) return 'upcoming';
  if (end && endYear !== null && (endYear < currentYear || (end.length === 10 && today > end))) return 'expired';
  if (start?.length === 4 && startYear === currentYear) return 'uncertain';
  if (end?.length === 4 && endYear === currentYear) return 'uncertain';
  if (!end && start) return 'openEnded';
  return 'active';
}

export function formatAssetPrice(asset: Pick<PropertyAsset, 'purchase_price' | 'purchase_currency'>, language: 'en' | 'zh-Hans'): string | null {
  if (asset.purchase_price === null || asset.purchase_price === undefined) return null;
  const locale = language === 'zh-Hans' ? 'zh-CN' : 'en-US';
  try {
    return new Intl.NumberFormat(locale, { style: 'currency', currency: asset.purchase_currency, maximumFractionDigits: 2 }).format(asset.purchase_price);
  } catch {
    return `${asset.purchase_price.toLocaleString(locale)} ${asset.purchase_currency}`;
  }
}

/**
 * Explicit tenant DTO whitelist. Private acquisition fields, asset serials,
 * notes and tenant-sharing flags never cross this boundary.
 */
export type SharedRentalPhotoDTO = Pick<UnitPhoto,
  'id' | 'caption' | 'storage_path' | 'sort_order' | 'is_cover' | 'width' | 'height'
>;

export function toSharedRentalPhotoDTO(photo: UnitPhoto): SharedRentalPhotoDTO | null {
  if (photo.archived_at || !photo.shared_with_tenants) return null;
  return {
    id: photo.id,
    caption: photo.caption,
    storage_path: photo.storage_path,
    sort_order: photo.sort_order,
    is_cover: photo.is_cover,
    width: photo.width,
    height: photo.height,
  };
}

async function singleRow<T>(query: PromiseLike<{ data: T | null; error: unknown }>, emptyError: string): Promise<T> {
  const { data, error } = await query;
  if (error) throw error;
  if (!data) throw new Error(emptyError);
  return data;
}

export async function loadPrivateDetails(propertyId: string): Promise<PropertyPrivateDetails | null> {
  if (!isUuid(propertyId)) throw new Error('property_scope_mismatch');
  const supabase = getSupabase();
  const primary = await supabase
    .from('property_private_details')
    .select(PRIVATE_DETAIL_COLUMNS)
    .eq('property_id', propertyId)
    .maybeSingle();
  let data = primary.data as PropertyPrivateDetails | null;
  let error: unknown = primary.error;
  if (error && isMissingSelectedColumn(error)) {
    const fallback = await supabase
      .from('property_private_details')
      .select(R8_PRIVATE_DETAIL_COLUMNS)
      .eq('property_id', propertyId)
      .maybeSingle();
    data = fallback.data as PropertyPrivateDetails | null;
    error = fallback.error;
  }
  if (error && isMissingSelectedColumn(error)) {
    const fallback = await supabase
      .from('property_private_details')
      .select(LEGACY_PRIVATE_DETAIL_COLUMNS)
      .eq('property_id', propertyId)
      .maybeSingle();
    data = fallback.data as PropertyPrivateDetails | null;
    error = fallback.error;
  }
  if (error) throw error;
  if (data && (data.property_id !== propertyId || !isUuid(data.id))) throw new Error('property_scope_mismatch');
  return (data as PropertyPrivateDetails | null) ?? null;
}

export function privateDetailsPatch(write: PrivateDetailsWrite): PrivateDetailsPatch {
  return Object.fromEntries(PRIVATE_DETAIL_WRITE_KEYS.map(key => [key, write[key]])) as PrivateDetailsPatch;
}

export async function savePrivateDetails(
  write: PrivateDetailsWrite,
  existingRecordId?: string | null,
): Promise<PropertyPrivateDetails> {
  if (!isUuid(write.property_id) || (existingRecordId != null && !isUuid(existingRecordId))) {
    throw new Error('property_scope_mismatch');
  }
  const supabase = getSupabase();
  const table = () => supabase.from('property_private_details');
  const patch = privateDetailsPatch(write);
  const query = existingRecordId
    ? table().update(patch).eq('id', existingRecordId).eq('property_id', write.property_id)
    : table().insert(write);
  let result = await query.select(PRIVATE_DETAIL_COLUMNS).single();
  if (!existingRecordId && result.error && (result.error as { code?: string }).code === '23505') {
    // A lost POST response can leave the unique property row committed. Never
    // retry with upsert; update only known columns within this property scope.
    result = await table()
      .update(patch)
      .eq('property_id', write.property_id)
      .select(PRIVATE_DETAIL_COLUMNS)
      .single();
  }
  const row = await singleRow<PropertyPrivateDetails>(Promise.resolve(result), 'private_details_save_empty');
  if (row.property_id !== write.property_id || !isUuid(row.id)) throw new Error('property_scope_mismatch');
  return row;
}

export async function deletePrivateDetails(record: PropertyPrivateDetails): Promise<void> {
  if (!isUuid(record.id) || !isUuid(record.property_id)) throw new Error('property_scope_mismatch');
  const row = await singleRow<{ id: string; property_id: string }>(getSupabase()
    .from('property_private_details')
    .delete()
    .eq('id', record.id)
    .eq('property_id', record.property_id)
    .select('id,property_id')
    .single(), 'private_details_delete_empty');
  if (row.id !== record.id || row.property_id !== record.property_id) throw new Error('property_scope_mismatch');
}

export async function listAssets(propertyId: string, unitId?: string | null, includeAllUnits = false): Promise<PropertyAsset[]> {
  const scope = parsePropertyScope(propertyId, unitId);
  const supabase = getSupabase();
  const select = (columns: string) => {
    const query = supabase.from('property_assets').select(columns);
    // The explicit boolean opts into the read-only property collection.
    // NULL alone remains public-only and keeps the IS NULL predicate.
    return includeAllUnits ? query.eq('property_id', scope.propertyId) : withinScope(query, scope);
  };
  const primary = await select(ASSET_COLUMNS).order('created_at', { ascending: false });
  let data = primary.data as PropertyAsset[] | null;
  let error: unknown = primary.error;
  if (error && isMissingSelectedColumn(error)) {
    const fallback = await select(LEGACY_ASSET_COLUMNS).order('created_at', { ascending: false });
    data = fallback.data as PropertyAsset[] | null;
    error = fallback.error;
  }
  if (error) throw error;
  const rows = (data ?? []) as PropertyAsset[];
  rows.forEach(asset => assertAssetScope(asset, scope.propertyId, scope.unitId, includeAllUnits));
  return rows;
}

export async function createAsset(write: AssetWrite): Promise<PropertyAsset> {
  const scope = parsePropertyScope(write.property_id, write.unit_id);
  const row = await singleRow<PropertyAsset>(getSupabase()
    .from('property_assets')
    .insert(write)
    .select(ASSET_COLUMNS)
    .single(), 'asset_create_empty');
  assertAssetScope(row, scope.propertyId, scope.unitId);
  return row;
}

export async function updateAsset(asset: PropertyAsset, write: AssetWrite): Promise<PropertyAsset> {
  const target = parsePropertyScope(write.property_id, write.unit_id);
  assertAssetScope(asset, target.propertyId, target.unitId);
  if (!isUuid(asset.id)) throw new Error('property_scope_mismatch');
  const scope = parsePropertyScope(asset.property_id, asset.unit_id);
  const query = withinScope(getSupabase()
    .from('property_assets')
    .update(write)
    .eq('id', asset.id), scope);
  const row = await singleRow<PropertyAsset>(query
    .select(ASSET_COLUMNS)
    .single(), 'asset_update_empty');
  assertAssetScope(row, target.propertyId, target.unitId);
  return row;
}

export async function setAssetArchived(asset: PropertyAsset, archived: boolean): Promise<PropertyAsset> {
  if (!isUuid(asset.id)) throw new Error('property_scope_mismatch');
  const scope = parsePropertyScope(asset.property_id, asset.unit_id);
  const query = withinScope(getSupabase()
    .from('property_assets')
    .update({ archived_at: archived ? new Date().toISOString() : null })
    .eq('id', asset.id), scope);
  const row = await singleRow<PropertyAsset>(query
    .select(ASSET_COLUMNS)
    .single(), 'asset_archive_empty');
  assertAssetScope(row, scope.propertyId, scope.unitId);
  return row;
}

export async function listUnitPhotos(propertyId: string, unitId?: string | null): Promise<UnitPhoto[]> {
  const scope = parsePropertyScope(propertyId, unitId);
  const query = withinScope(getSupabase()
    .from('unit_photos')
    .select(PHOTO_COLUMNS), scope);
  const { data, error } = await query
    .order('sort_order')
    .order('created_at');
  if (error) throw error;
  const rows = (data ?? []) as UnitPhoto[];
  rows.forEach(photo => assertPhotoScope(photo, scope.propertyId, scope.unitId));
  return sortPhotos(rows);
}

export type UnitPhotoWrite = {
  id: string;
  property_id: string;
  unit_id: string | null;
  storage_path: string;
  caption: string;
  sort_order: number;
  is_cover: boolean;
  shared_with_tenants: boolean;
  width: number;
  height: number;
  size_bytes: number;
};

export async function registerUnitPhoto(write: UnitPhotoWrite): Promise<UnitPhoto> {
  if (!isUuid(write.id)) throw new Error('property_scope_mismatch');
  const scope = parsePropertyScope(write.property_id, write.unit_id);
  if (!isUnitPhotoPathValid(write.storage_path, scope.propertyId, scope.unitId)
    || write.storage_path.slice(37, 73).toLowerCase() !== write.id.toLowerCase()) {
    throw new Error('property_scope_mismatch');
  }
  const row = await singleRow<UnitPhoto>(getSupabase()
    .from('unit_photos')
    .insert(write)
    .select(PHOTO_COLUMNS)
    .single(), 'photo_register_empty');
  assertPhotoScope(row, scope.propertyId, scope.unitId);
  return row;
}

export type UnitPhotoPatch = {
  caption?: string;
  sort_order?: number;
  is_cover?: boolean;
  shared_with_tenants?: boolean;
  archived_at?: string | null;
};

export async function updateUnitPhoto(
  photo: UnitPhoto,
  propertyId: string,
  unitId: string | null | undefined,
  patch: UnitPhotoPatch,
): Promise<UnitPhoto> {
  const scope = parsePropertyScope(propertyId, unitId);
  assertPhotoScope(photo, scope.propertyId, scope.unitId);
  const query = withinScope(getSupabase()
    .from('unit_photos')
    .update(patch)
    .eq('id', photo.id), scope);
  const row = await singleRow<UnitPhoto>(query
    .select(PHOTO_COLUMNS)
    .single(), 'photo_update_empty');
  assertPhotoScope(row, scope.propertyId, scope.unitId);
  return row;
}

export async function setUnitPhotoCover(photo: UnitPhoto, propertyId: string, unitId?: string | null): Promise<void> {
  assertPhotoScope(photo, propertyId, unitId);
  if (photo.archived_at) throw new Error('archived_photo_cannot_be_cover');
  const { error } = await getSupabase().rpc('set_unit_photo_cover', { p_photo_id: photo.id });
  if (error) throw error;
}

export async function uploadPhotoObject(
  propertyId: string,
  unitId: string | null | undefined,
  photoId: string,
  extension: 'jpg' | 'png' | 'webp',
  blob: Blob,
): Promise<string> {
  const path = photoStoragePath(propertyId, unitId, photoId, extension);
  const contentType = extension === 'jpg' ? 'image/jpeg' : `image/${extension}`;
  const { error } = await getSupabase().storage.from('home-photos').upload(path, blob, {
    contentType,
    cacheControl: '3600',
    upsert: false,
  });
  if (error) throw error;
  return path;
}

export async function removeFailedPhotoObject(storagePath: string): Promise<void> {
  if (!isUnitPhotoPathValid(storagePath, storagePath.split('/')[0])) return;
  try {
    await getSupabase().storage.from('home-photos').remove([storagePath]);
  } catch {
    // Best-effort rollback only. The unlisted object remains private if this fails.
  }
}

async function authenticatedObject(bucket: 'home-photos' | 'asset-files', path: string, signal?: AbortSignal): Promise<Blob> {
  const supabase = getSupabase();
  const { data: sessionData } = await supabase.auth.getSession();
  const token = sessionData.session?.access_token;
  if (!token) throw new Error('authentication_required');
  const config = readPublicSupabaseConfig();
  const encodedPath = path.split('/').map(encodeURIComponent).join('/');
  const response = await fetch(`${config.url}/storage/v1/object/authenticated/${bucket}/${encodedPath}`, {
    headers: { apikey: config.anonKey, Authorization: `Bearer ${token}` },
    cache: 'no-store',
    signal,
  });
  if (!response.ok) throw new Error(bucket === 'home-photos' ? 'photo_download_failed' : 'document_download_failed');
  return response.blob();
}

export function downloadOwnerPhoto(
  propertyId: string,
  unitId: string | null | undefined,
  storagePath: string,
  signal?: AbortSignal,
): Promise<Blob>;
/** Legacy marketplace caller: validates the exact unit storage namespace. */
export function downloadOwnerPhoto(unitId: string, storagePath: string, signal?: AbortSignal): Promise<Blob>;
export async function downloadOwnerPhoto(
  propertyOrUnitId: string,
  unitIdOrPath?: string | null,
  pathOrSignal?: string | AbortSignal,
  maybeSignal?: AbortSignal,
): Promise<Blob> {
  const explicitScope = typeof pathOrSignal === 'string';
  const storagePath = explicitScope ? pathOrSignal : unitIdOrPath;
  const signal = explicitScope ? maybeSignal : pathOrSignal as AbortSignal | undefined;
  if (!storagePath) throw new Error('property_scope_mismatch');
  const valid = explicitScope
    ? isUnitPhotoPathValid(storagePath, propertyOrUnitId, unitIdOrPath)
    : isUnitPhotoPathValid(storagePath, propertyOrUnitId);
  if (!valid) throw new Error('property_scope_mismatch');
  return authenticatedObject('home-photos', storagePath, signal);
}

export function assetDocumentPath(
  propertyId: string,
  unitId: string | null | undefined,
  assetId: string,
  documentId: string,
  extension: string,
): string {
  if (!isUuid(assetId) || !isUuid(documentId)) throw new Error('property_scope_mismatch');
  const namespace = storageScopeNamespace(propertyId, unitId);
  const safeExtension = extension.toLowerCase().replace(/[^a-z0-9]/g, '').slice(0, 8) || 'bin';
  return `${namespace.toLowerCase()}/${assetId.toLowerCase()}/${documentId.toLowerCase()}-document.${safeExtension}`;
}

function assertDocumentScope(document: AssetDocument, asset: PropertyAsset): void {
  const scope = parsePropertyScope(asset.property_id, asset.unit_id);
  if (!isUuid(asset.id) || !isUuid(document.id) || document.asset_id !== asset.id
    || !recordMatchesScope(document, scope)) {
    throw new Error('property_scope_mismatch');
  }
  const namespace = storageScopeNamespace(scope.propertyId, scope.unitId);
  const prefix = `${namespace}/${asset.id.toLowerCase()}/`;
  const path = document.storage_path;
  if (!path.startsWith(prefix) || path.includes('..') || path.includes('\\')
    || path.startsWith('/') || path.length > 300) {
    throw new Error('property_scope_mismatch');
  }
  const fileName = path.slice(prefix.length);
  if (!/^[0-9a-f-]{36}-document\.[a-z0-9]{1,8}$/i.test(fileName)
    || !isUuid(fileName.slice(0, 36))) {
    throw new Error('property_scope_mismatch');
  }
}

export async function listAssetDocuments(asset: PropertyAsset): Promise<AssetDocument[]> {
  const scope = parsePropertyScope(asset.property_id, asset.unit_id);
  if (!isUuid(asset.id)) throw new Error('property_scope_mismatch');
  const query = withinScope(getSupabase()
    .from('asset_documents')
    .select(DOCUMENT_COLUMNS)
    .eq('asset_id', asset.id), scope);
  const { data, error } = await query
    .is('archived_at', null)
    .order('created_at', { ascending: false });
  if (error) throw error;
  const rows = (data ?? []) as AssetDocument[];
  rows.forEach(document => assertDocumentScope(document, asset));
  return rows;
}

export type PreparedAssetDocument = {
  originalName: string;
  mimeType: AssetDocument['mime_type'];
  sizeBytes: number;
  blob: Blob;
  extension: string;
};

export function documentKind(bytes: Uint8Array, declaredType: string, fileName: string): { mime: AssetDocument['mime_type']; extension: string } | null {
  const isJpeg = bytes.length >= 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff;
  const isPng = bytes.length >= 8 && bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47
    && bytes[4] === 0x0d && bytes[5] === 0x0a && bytes[6] === 0x1a && bytes[7] === 0x0a;
  const isWebp = bytes.length >= 12 && bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x46
    && bytes[8] === 0x57 && bytes[9] === 0x45 && bytes[10] === 0x42 && bytes[11] === 0x50;
  const isPdf = bytes.length >= 5 && bytes[0] === 0x25 && bytes[1] === 0x50 && bytes[2] === 0x44 && bytes[3] === 0x46 && bytes[4] === 0x2d;
  if (isJpeg) return { mime: 'image/jpeg', extension: 'jpg' };
  if (isPng) return { mime: 'image/png', extension: 'png' };
  if (isWebp) return { mime: 'image/webp', extension: 'webp' };
  if (isPdf) return { mime: 'application/pdf', extension: 'pdf' };
  // Reject a mismatched declared type rather than trusting the file picker.
  void declaredType;
  void fileName;
  return null;
}

export async function prepareAssetDocument(file: File): Promise<PreparedAssetDocument> {
  if (file.size <= 0 || file.size > DOCUMENT_MAX_BYTES) throw new Error('document_size_invalid');
  if (codePointLength(file.name) < 1 || codePointLength(file.name) > 240) throw new Error('document_name_invalid');
  const bytes = new Uint8Array(await file.slice(0, 16).arrayBuffer());
  const kind = documentKind(bytes, file.type, file.name);
  if (!kind) throw new Error('document_type_invalid');
  const originalName = file.name.replace(/[\u0000-\u001f\u007f]/g, '').trim().slice(0, 240) || `document.${kind.extension}`;
  return { originalName, mimeType: kind.mime, sizeBytes: file.size, blob: file, extension: kind.extension };
}

export async function uploadAssetDocument(asset: PropertyAsset, file: File): Promise<AssetDocument> {
  const scope = parsePropertyScope(asset.property_id, asset.unit_id);
  if (!isUuid(asset.id)) throw new Error('property_scope_mismatch');
  const prepared = await prepareAssetDocument(file);
  const documentId = createUuid();
  const storagePath = assetDocumentPath(scope.propertyId, scope.unitId, asset.id, documentId, prepared.extension);
  const { error: uploadError } = await getSupabase().storage.from('asset-files').upload(storagePath, prepared.blob, {
    contentType: prepared.mimeType,
    cacheControl: '3600',
    upsert: false,
  });
  if (uploadError) throw uploadError;
  try {
    const row = await singleRow<AssetDocument>(getSupabase()
      .from('asset_documents')
      .insert({
        id: documentId,
        asset_id: asset.id,
        property_id: scope.propertyId,
        unit_id: scope.unitId,
        storage_path: storagePath,
        original_name: prepared.originalName,
        mime_type: prepared.mimeType,
        size_bytes: prepared.sizeBytes,
      })
      .select(DOCUMENT_COLUMNS)
      .single(), 'document_register_empty');
    assertDocumentScope(row, asset);
    return row;
  } catch (error) {
    try { await getSupabase().storage.from('asset-files').remove([storagePath]); } catch { /* private rollback best effort */ }
    throw error;
  }
}

export async function deleteAssetDocument(document: AssetDocument, asset: PropertyAsset): Promise<void> {
  assertDocumentScope(document, asset);
  const scope = parsePropertyScope(asset.property_id, asset.unit_id);
  const query = withinScope(getSupabase()
    .from('asset_documents')
    .delete()
    .eq('id', document.id)
    .eq('asset_id', asset.id), scope);
  const row = await singleRow<{ id: string; asset_id: string; property_id: string; unit_id: string | null }>(query
    .select('id,asset_id,property_id,unit_id')
    .single(), 'document_delete_empty');
  if (row.id !== document.id || row.asset_id !== asset.id
    || row.property_id !== asset.property_id || row.unit_id !== asset.unit_id) {
    throw new Error('property_scope_mismatch');
  }
  // Metadata is already gone. Never turn a Storage cleanup failure into a
  // failed deletion or ask the user to retry the database DELETE. Start the
  // private-object cleanup without blocking the successful metadata result.
  try {
    void getSupabase().storage.from('asset-files').remove([document.storage_path]).catch(() => {
      // Best-effort private object cleanup; see R7 storage contract.
    });
  } catch {
    // A synchronous Storage client error is also post-commit and non-fatal.
  }
}

export async function setAssetDocumentArchived(document: AssetDocument, asset: PropertyAsset, archived: boolean): Promise<AssetDocument> {
  assertDocumentScope(document, asset);
  const scope = parsePropertyScope(asset.property_id, asset.unit_id);
  const query = withinScope(getSupabase()
    .from('asset_documents')
    .update({ archived_at: archived ? new Date().toISOString() : null })
    .eq('id', document.id)
    .eq('asset_id', asset.id), scope);
  const row = await singleRow<AssetDocument>(query
    .select(DOCUMENT_COLUMNS)
    .single(), 'document_update_empty');
  assertDocumentScope(row, asset);
  return row;
}

export async function downloadAssetDocument(document: AssetDocument, asset: PropertyAsset, signal?: AbortSignal): Promise<Blob> {
  assertDocumentScope(document, asset);
  return authenticatedObject('asset-files', document.storage_path, signal);
}
