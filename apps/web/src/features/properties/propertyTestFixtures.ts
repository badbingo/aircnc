import type { PropertyAsset, UnitPhoto } from '../../data/propertyV2';

export const PROPERTY_ID = '11111111-1111-4111-8111-111111111111';
export const UNIT_ID = '22222222-2222-4222-8222-222222222222';
export const UNIT_ID_2 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
export const PHOTO_ID = '33333333-3333-4333-8333-333333333333';
export const PHOTO_ID_2 = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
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
