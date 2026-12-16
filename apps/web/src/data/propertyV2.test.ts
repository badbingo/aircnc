import { describe, expect, it } from 'vitest';
import {
  dialHref, emptyAssetDraft, emptyPrivateDetails, filterAssets, formatAssetPrice,
  isUnitPhotoPathValid, parseAssetDraft, parsePrivateDetailsDraft, photoStoragePath,
  privateDetailsDraft, privateDetailsPatch,
  safeHttpUrl, toSharedRentalPhotoDTO, validatePhotoEdit, warrantyState,
  type PropertyAsset, type UnitPhoto,
} from './propertyV2';

export const PROPERTY_ID = '11111111-1111-4111-8111-111111111111';
export const UNIT_ID = '22222222-2222-4222-8222-222222222222';
export const PHOTO_ID = '33333333-3333-4333-8333-333333333333';
export const ASSET_ID = '44444444-4444-4444-8444-444444444444';

export function makePhoto(overrides: Partial<UnitPhoto> = {}): UnitPhoto {
  return {
    id: PHOTO_ID,
    property_id: PROPERTY_ID,
    unit_id: UNIT_ID,
    storage_path: `${UNIT_ID}/${PHOTO_ID}.jpg`,
    caption: 'Kitchen',
    sort_order: 0,
    is_cover: true,
    shared_with_tenants: true,
    width: 1200,
    height: 800,
    size_bytes: 12345,
    archived_at: null,
    created_at: '2026-12-09T10:00:00Z',
    ...overrides,
  };
}

export function makeAsset(overrides: Partial<PropertyAsset> = {}): PropertyAsset {
  return {
    id: ASSET_ID,
    property_id: PROPERTY_ID,
    unit_id: UNIT_ID,
    category: 'hvac',
    brand: 'Carrier',
    model: '25VNA',
    serial_number: 'SECRET-SERIAL-123',
    installed_on: '2025-01-10',
    purchased_on: '2024-12-01',
    purchase_price: 8500,
    purchase_currency: 'USD',
    supplier_name: 'Local HVAC',
    supplier_phone: '+1 (512) 555-0100',
    supplier_website: 'https://supplier.example',
    warranty_starts_on: '2025-01-10',
    warranty_ends_on: '2027-01-10',
    support_phone: '+1 800 555 0199',
    support_website: 'https://manufacturer.example/support',
    notes: 'Private note',
    archived_at: null,
    created_at: '2026-01-01T00:00:00Z',
    ...overrides,
  };
}

describe('private details validation', () => {
  it('normalizes valid values and sends null for blank optional fields', () => {
    const result = parsePrivateDetailsDraft(PROPERTY_ID, {
      ...emptyPrivateDetails(),
      year_built: '2001', renovated_year: '2020', purchased_on: '2024-02-29',
      purchase_price: '125000.50', purchase_currency: 'usd', lot_square_feet: '6500',
      insurance_note: ' policy ', tax_note: 'tax', private_note: 'private',
    });
    expect(result.ok).toBe(true);
    if (!result.ok) return;
    expect(result.value).toMatchObject({
      property_id: PROPERTY_ID,
      year_built: 2001,
      renovated_year: 2020,
      purchased_on: '2024-02-29',
      purchase_year: 2024,
      purchase_price: 125000.5,
      purchase_currency: 'USD',
      lot_square_feet: 6500,
    });
  });

  it('accepts a purchase year without requiring a full purchase date', () => {
    const result = parsePrivateDetailsDraft(PROPERTY_ID, {
      ...emptyPrivateDetails(),
      purchase_year: '2024',
    });
    expect(result.ok).toBe(true);
    if (!result.ok) return;
    expect(result.value.purchase_year).toBe(2024);
    expect(result.value.purchased_on).toBeNull();
  });

  it('normalizes a full purchase date entered into the single acquisition input', () => {
    const result = parsePrivateDetailsDraft(PROPERTY_ID, {
      ...emptyPrivateDetails(),
      purchase_year: '2019/6/18',
      purchased_on: '2018-03-02',
    });
    expect(result.ok).toBe(true);
    if (!result.ok) return;
    expect(result.value.purchase_year).toBe(2019);
    expect(result.value.purchased_on).toBe('2019-06-18');
  });

  it('clears an old exact purchase date when only a year remains', () => {
    const result = parsePrivateDetailsDraft(PROPERTY_ID, {
      ...emptyPrivateDetails(),
      purchase_year: '2019',
      purchased_on: '2018-03-02',
    });
    expect(result.ok).toBe(true);
    if (!result.ok) return;
    expect(result.value.purchase_year).toBe(2019);
    expect(result.value.purchased_on).toBeNull();
  });

  it('derives a blank purchase year from a valid full purchase date', () => {
    const result = parsePrivateDetailsDraft(PROPERTY_ID, {
      ...emptyPrivateDetails(),
      purchased_on: '2019-06-30',
      purchase_year: '',
    });
    expect(result.ok).toBe(true);
    if (!result.ok) return;
    expect(result.value.purchased_on).toBe('2019-06-30');
    expect(result.value.purchase_year).toBe(2019);
  });

  it('rejects invalid purchase years', () => {
    for (const purchaseYear of ['1799', '2201', 'not-a-year']) {
      const result = parsePrivateDetailsDraft(PROPERTY_ID, {
        ...emptyPrivateDetails(),
        purchase_year: purchaseYear,
      });
      expect(result.ok).toBe(false);
      if (!result.ok) expect(result.errors.purchase_year).toBe('yearRange');
    }
  });

  it('rejects impossible dates, reversed renovation years, negative money and bad currency', () => {
    const result = parsePrivateDetailsDraft(PROPERTY_ID, {
      ...emptyPrivateDetails(),
      year_built: '2020', renovated_year: '2019', purchased_on: '2025-02-29',
      purchase_price: '-1', purchase_currency: 'US', lot_square_feet: '0',
    });
    expect(result.ok).toBe(false);
    if (result.ok) return;
    expect(result.errors).toMatchObject({
      renovated_year: 'yearOrder', purchased_on: 'invalidDate', purchase_price: 'invalidPrice',
      purchase_currency: 'currency', lot_square_feet: 'areaRange',
    });
  });

  it('rejects a property id outside the current scope', () => {
    const result = parsePrivateDetailsDraft('not-a-uuid', {
      ...emptyPrivateDetails(), private_note: 'valid content',
    });
    expect(result.ok).toBe(false);
    if (!result.ok) expect(result.errors.purchase_currency).toBe('scope');
  });

  it.each([
    ['entirely blank', emptyPrivateDetails()],
    ['whitespace text', { ...emptyPrivateDetails(), ownership_entity: '   ', parcel_apn: '\t', private_note: '\n' }],
    ['default currency only', { ...emptyPrivateDetails(), purchase_currency: 'USD' }],
    ['HOA frequency only', { ...emptyPrivateDetails(), hoa_frequency: 'monthly' }],
  ])('blocks an empty private draft: %s', (_label, draft) => {
    const result = parsePrivateDetailsDraft(PROPERTY_ID, draft);
    expect(result.ok).toBe(false);
    if (!result.ok) expect(result.errors.form).toBe('privateEmpty');
  });

  it.each([
    ['ownership type', { ownership_type: 'trust' }, { ownership_type: 'trust' }],
    ['single new text field', { insurance_policy_number: ' POLICY-42 ' }, { insurance_policy_number: 'POLICY-42' }],
    ['single amount zero', { hoa_amount: '0' }, { hoa_amount: 0 }],
    ['single renewal date', { insurance_renews_on: '2027-01-15' }, { insurance_renews_on: '2027-01-15' }],
  ])('allows one meaningful field and keeps every other field optional: %s', (_label, changes, expected) => {
    const result = parsePrivateDetailsDraft(PROPERTY_ID, { ...emptyPrivateDetails(), ...changes });
    expect(result.ok).toBe(true);
    if (!result.ok) return;
    expect(result.value).toMatchObject(expected);
    expect(result.value.annual_property_tax).toBeNull();
    expect(result.value.mortgage_monthly_amount).toBeNull();
  });

  it('round-trips all R8 fields, trims text and normalizes enums and amounts', () => {
    const draft = {
      ...emptyPrivateDetails(),
      ownership_type: 'llc', ownership_entity: '  Maple Holdings LLC ', parcel_apn: ' 123-456-789 ',
      insurance_provider: ' Acme Insurance ', insurance_policy_number: ' P-001 ',
      insurance_coverage_amount: '750000.25', insurance_renews_on: '2027-03-01',
      annual_property_tax: '12000', hoa_name: ' Oak HOA ', hoa_amount: '450.50',
      hoa_frequency: 'quarterly', mortgage_lender: ' Example Bank ', mortgage_monthly_amount: '2100',
    };
    const result = parsePrivateDetailsDraft(PROPERTY_ID, draft);
    expect(result.ok).toBe(true);
    if (!result.ok) return;
    expect(result.value).toMatchObject({
      ownership_type: 'llc', ownership_entity: 'Maple Holdings LLC', parcel_apn: '123-456-789',
      insurance_provider: 'Acme Insurance', insurance_policy_number: 'P-001',
      insurance_coverage_amount: 750000.25, insurance_renews_on: '2027-03-01',
      annual_property_tax: 12000, hoa_name: 'Oak HOA', hoa_amount: 450.5,
      hoa_frequency: 'quarterly', mortgage_lender: 'Example Bank', mortgage_monthly_amount: 2100,
    });
    const restored = privateDetailsDraft({
      ...result.value, id: PRIVATE_ROW_ID, property_id: PROPERTY_ID,
    });
    expect(restored).toMatchObject({
      ownership_type: 'llc', ownership_entity: 'Maple Holdings LLC', parcel_apn: '123-456-789',
      insurance_provider: 'Acme Insurance', insurance_policy_number: 'P-001',
      insurance_coverage_amount: '750000.25', insurance_renews_on: '2027-03-01',
      annual_property_tax: '12000', hoa_name: 'Oak HOA', hoa_amount: '450.5',
      hoa_frequency: 'quarterly', mortgage_lender: 'Example Bank', mortgage_monthly_amount: '2100',
    });
  });

  it('defaults missing R8 JSON fields without treating a legacy row as new content', () => {
    const draft = privateDetailsDraft({
      id: PRIVATE_ROW_ID, property_id: PROPERTY_ID,
      year_built: null, renovated_year: null, purchased_on: null, purchase_year: null,
      purchase_price: null, purchase_currency: 'USD', lot_square_feet: null,
      insurance_note: 'Legacy', tax_note: '', private_note: '',
    });
    expect(draft).toMatchObject({
      ownership_type: '', ownership_entity: '', parcel_apn: '', insurance_provider: '',
      insurance_policy_number: '', insurance_coverage_amount: '', insurance_renews_on: '',
      annual_property_tax: '', hoa_name: '', hoa_amount: '', hoa_frequency: '',
      mortgage_lender: '', mortgage_monthly_amount: '', insurance_note: 'Legacy',
    });
  });

  it('validates new dates, money precision/range, enums and text lengths', () => {
    const invalid = parsePrivateDetailsDraft(PROPERTY_ID, {
      ...emptyPrivateDetails(),
      ownership_type: 'corporation', hoa_frequency: 'weekly', insurance_renews_on: '2027-02-29',
      insurance_coverage_amount: '-1', annual_property_tax: '1.234', hoa_amount: '1000000000000',
      mortgage_monthly_amount: '1e3', ownership_entity: 'x'.repeat(201), parcel_apn: 'p'.repeat(81),
      insurance_policy_number: 'i'.repeat(121),
    });
    expect(invalid.ok).toBe(false);
    if (invalid.ok) return;
    expect(invalid.errors).toMatchObject({
      ownership_type: 'invalidEnum', hoa_frequency: 'invalidEnum', insurance_renews_on: 'invalidDate',
      insurance_coverage_amount: 'invalidPrice', annual_property_tax: 'invalidPrice',
      hoa_amount: 'invalidPrice', mortgage_monthly_amount: 'invalidPrice',
      ownership_entity: 'textLong', parcel_apn: 'textLong', insurance_policy_number: 'textLong',
    });

    const atLimits = parsePrivateDetailsDraft(PROPERTY_ID, {
      ...emptyPrivateDetails(), ownership_entity: 'x'.repeat(200), parcel_apn: 'p'.repeat(80),
      insurance_provider: 'i'.repeat(160), insurance_policy_number: 'p'.repeat(120),
      hoa_name: 'h'.repeat(160), mortgage_lender: 'm'.repeat(160),
    });
    expect(atLimits.ok).toBe(true);
  });

  it('builds a known-column PATCH without id, property_id or unknown future fields', () => {
    const parsed = parsePrivateDetailsDraft(PROPERTY_ID, {
      ...emptyPrivateDetails(), annual_property_tax: '100',
    });
    expect(parsed.ok).toBe(true);
    if (!parsed.ok) return;
    const patch = privateDetailsPatch({ ...parsed.value, unknown_future_field: 'preserve-me' } as typeof parsed.value);
    expect(patch).not.toHaveProperty('id');
    expect(patch).not.toHaveProperty('property_id');
    expect(patch).not.toHaveProperty('unknown_future_field');
    expect(patch.annual_property_tax).toBe(100);
  });
});

const PRIVATE_ROW_ID = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';

describe('asset validation and links', () => {
  it('accepts valid asset fields and trims text but preserves private notes', () => {
    const result = parseAssetDraft(PROPERTY_ID, UNIT_ID, {
      ...emptyAssetDraft(),
      brand: ' Carrier ', model: ' 25VNA ', serial_number: ' SECRET ',
      purchase_price: '8500', purchase_currency: 'usd',
      supplier_website: 'https://supplier.example/path',
      support_website: 'http://manufacturer.example/support',
      warranty_starts_on: '2025-01-10', warranty_ends_on: '2027-01-10',
      notes: ' keep whitespace ',
    });
    expect(result.ok).toBe(true);
    if (!result.ok) return;
    expect(result.value).toMatchObject({
      brand: 'Carrier', model: '25VNA', serial_number: 'SECRET',
      purchase_currency: 'USD', notes: ' keep whitespace ',
      supplier_website: 'https://supplier.example/path',
      support_website: 'http://manufacturer.example/support',
    });
  });

  it('accepts year-only and normalized exact dates without fabricating month/day', () => {
    const result = parseAssetDraft(PROPERTY_ID, UNIT_ID, {
      ...emptyAssetDraft(),
      installed_on: '2020',
      purchased_on: '2019/6/18',
      warranty_starts_on: '2020',
      warranty_ends_on: '2027-06-30',
    });
    expect(result.ok).toBe(true);
    if (!result.ok) return;
    expect(result.value).toMatchObject({
      installed_on: null, installed_year: 2020,
      purchased_on: '2019-06-18', purchased_year: 2019,
      warranty_starts_on: null, warranty_starts_year: 2020,
      warranty_ends_on: '2027-06-30', warranty_ends_year: 2027,
    });
  });

  it('rejects impossible dates and keeps year-level warranty order validation', () => {
    const invalid = parseAssetDraft(PROPERTY_ID, UNIT_ID, {
      ...emptyAssetDraft(), purchased_on: '2026-02-30',
    });
    expect(invalid.ok).toBe(false);
    if (!invalid.ok) expect(invalid.errors.purchased_on).toBe('invalidDate');
    const reversed = parseAssetDraft(PROPERTY_ID, UNIT_ID, {
      ...emptyAssetDraft(), warranty_starts_on: '2027', warranty_ends_on: '2026',
    });
    expect(reversed.ok).toBe(false);
    if (!reversed.ok) expect(reversed.errors.warranty_ends_on).toBe('warrantyOrder');
  });

  it.each([
    'javascript:alert(1)',
    'data:text/html,<script>alert(1)</script>',
    'file:///etc/passwd',
    'not a url',
    'https://',
  ])('does not make non-HTTP(S) or malformed website text clickable: %s', value => {
    expect(safeHttpUrl(value)).toBeNull();
    const result = parseAssetDraft(PROPERTY_ID, UNIT_ID, { ...emptyAssetDraft(), support_website: value });
    expect(result.ok).toBe(true);
    if (result.ok) expect(result.value.support_website).toBe(value);
  });

  it('stores website contact text without requiring a URL format', () => {
    const result = parseAssetDraft(PROPERTY_ID, UNIT_ID, {
      ...emptyAssetDraft(),
      supplier_website: 'Www.samsung.com',
      support_website: '客服微信：samsung-support',
    });
    expect(result.ok).toBe(true);
    if (result.ok) {
      expect(result.value.supplier_website).toBe('Www.samsung.com');
      expect(result.value.support_website).toBe('客服微信：samsung-support');
    }
    expect(new URL(safeHttpUrl('Www.samsung.com')!).hostname).toBe('www.samsung.com');
    expect(safeHttpUrl(' https://example.com/support?x=1 ')).toBe('https://example.com/support?x=1');
    expect(safeHttpUrl('http://example.com')).toBe('http://example.com/');
  });

  it('builds tel links from validated digits rather than raw URL input', () => {
    expect(dialHref('+1 (512) 555-0100')).toBe('tel:+15125550100');
    expect(dialHref('512-555-0100')).toBe('tel:5125550100');
    expect(dialHref('12345')).toBe('tel:12345');
    expect(dialHref('javascript:alert(1)')).toBeNull();
    expect(dialHref('12')).toBeNull();
    expect(dialHref('')).toBeNull();
  });

  it('rejects reversed warranty dates and invalid photo edit values', () => {
    const asset = parseAssetDraft(PROPERTY_ID, UNIT_ID, {
      ...emptyAssetDraft(), warranty_starts_on: '2027-01-01', warranty_ends_on: '2026-01-01',
    });
    expect(asset.ok).toBe(false);
    if (!asset.ok) expect(asset.errors.warranty_ends_on).toBe('warrantyOrder');
    expect(validatePhotoEdit('x'.repeat(241), 0).caption).toBe('captionLong');
    expect(validatePhotoEdit('ok', 1.5).sort_order).toBe('sortRange');
    expect(validatePhotoEdit('ok', 10_000).sort_order).toBe('sortRange');
  });

  it('computes inclusive warranty states in local calendar dates', () => {
    const now = new Date(2026, 0, 10, 12);
    expect(warrantyState({ warranty_starts_on: '2026-01-10', warranty_ends_on: '2026-01-10' }, now)).toBe('active');
    expect(warrantyState({ warranty_starts_on: '2026-01-11', warranty_ends_on: null }, now)).toBe('upcoming');
    expect(warrantyState({ warranty_starts_on: null, warranty_ends_on: '2026-01-09' }, now)).toBe('expired');
    expect(warrantyState({ warranty_starts_on: '2025-01-01', warranty_ends_on: null }, now)).toBe('openEnded');
    expect(warrantyState({ warranty_starts_on: null, warranty_ends_on: null }, now)).toBe('none');
  });

  it('does not invent an exact warranty boundary from a year in the current year', () => {
    const now = new Date(2026, 0, 10, 12);
    expect(warrantyState({ warranty_starts_on: null, warranty_starts_year: null, warranty_ends_on: '2026', warranty_ends_year: 2026 }, now)).toBe('uncertain');
    expect(warrantyState({ warranty_starts_on: null, warranty_starts_year: null, warranty_ends_on: '2025', warranty_ends_year: 2025 }, now)).toBe('expired');
    expect(warrantyState({ warranty_starts_on: null, warranty_starts_year: null, warranty_ends_on: '2027', warranty_ends_year: 2027 }, now)).toBe('active');
  });

  it('filters by private identifiers and archived visibility', () => {
    const active = makeAsset();
    const archived = makeAsset({ id: ASSET_ID.replace('4', '5'), archived_at: '2026-02-01T00:00:00Z', brand: 'LG' });
    expect(filterAssets([active, archived], 'secret-serial', 'all', false)).toEqual([active]);
    expect(filterAssets([active, archived], '', 'all', true)).toHaveLength(2);
    expect(filterAssets([active, archived], '', 'appliance', true)).toHaveLength(0);
  });

  it('formats valid currency and falls back safely for unknown codes', () => {
    expect(formatAssetPrice(makeAsset(), 'en')).toContain('8,500');
    expect(formatAssetPrice(makeAsset({ purchase_currency: 'ZZZ' }), 'en')).toContain('ZZZ');
  });
});

describe('photo paths and tenant DTO boundary', () => {
  it('creates and validates exactly <unitUUID>/<photoUUID>.<ext>', () => {
    const path = photoStoragePath(PROPERTY_ID, UNIT_ID, PHOTO_ID, 'jpg');
    expect(path).toBe(`${UNIT_ID}/${PHOTO_ID}.jpg`);
    expect(isUnitPhotoPathValid(path, PROPERTY_ID, UNIT_ID)).toBe(true);
    expect(isUnitPhotoPathValid(`${UNIT_ID}/${PHOTO_ID}.jpg?x=1`, PROPERTY_ID, UNIT_ID)).toBe(false);
    expect(isUnitPhotoPathValid(`${UNIT_ID}/../${PHOTO_ID}.jpg`, PROPERTY_ID, UNIT_ID)).toBe(false);
    expect(isUnitPhotoPathValid(`${PROPERTY_ID}/${PHOTO_ID}.jpg`, PROPERTY_ID, UNIT_ID)).toBe(false);
    expect(() => photoStoragePath(PROPERTY_ID, '../unit', PHOTO_ID, 'jpg')).toThrow('property_scope_mismatch');
  });

  it('returns only explicit shared photo fields and never private asset/acquisition values', () => {
    const withPrivateExtras = {
      ...makePhoto(),
      purchase_price: 125000,
      insurance_note: 'policy secret',
      private_note: 'private secret',
      serial_number: 'SECRET-SERIAL-123',
    } as UnitPhoto;
    const dto = toSharedRentalPhotoDTO(withPrivateExtras);
    expect(dto).toEqual({
      id: PHOTO_ID,
      caption: 'Kitchen',
      storage_path: `${UNIT_ID}/${PHOTO_ID}.jpg`,
      sort_order: 0,
      is_cover: true,
      width: 1200,
      height: 800,
    });
    expect(Object.keys(dto ?? {}).sort()).toEqual([
      'caption', 'height', 'id', 'is_cover', 'sort_order', 'storage_path', 'width',
    ]);
    expect(JSON.stringify(dto)).not.toMatch(/purchase_price|insurance_note|private_note|serial_number|shared_with_tenants|archived_at/);
    expect(toSharedRentalPhotoDTO(makePhoto({ shared_with_tenants: false }))).toBeNull();
    expect(toSharedRentalPhotoDTO(makePhoto({ archived_at: '2026-03-01T00:00:00Z' }))).toBeNull();
  });
});
