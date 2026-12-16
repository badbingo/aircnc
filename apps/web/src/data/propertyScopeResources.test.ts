import { beforeEach, describe, expect, it, vi } from 'vitest';

const { from, query } = vi.hoisted(() => ({ from: vi.fn(), query: vi.fn() }));
vi.mock('./supabase', () => ({ getSupabase: () => ({ from }) }));

import {
  assertPhotoScope, assetDocumentPath, listAssets, listUnitPhotos,
  photoStoragePath, type PropertyAsset, type UnitPhoto,
} from './propertyV2';

const PROPERTY_ID = '11111111-1111-4111-8111-111111111111';
const OTHER_PROPERTY_ID = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const UNIT_ID = '22222222-2222-4222-8222-222222222222';
const PHOTO_ID = '33333333-3333-4333-8333-333333333333';
const ASSET_ID = '44444444-4444-4444-8444-444444444444';
const DOCUMENT_ID = '55555555-5555-4555-8555-555555555555';

const filters: Array<[string, string, unknown]> = [];
function builder(result: unknown) {
  const value = {
    ...(result as object),
    eq(column: string, expected: unknown) { filters.push(['eq', column, expected]); return value; },
    is(column: string, expected: null) { filters.push(['is', column, expected]); return value; },
    order() { return value; },
  };
  return value;
}

beforeEach(() => {
  vi.clearAllMocks();
  filters.length = 0;
  from.mockImplementation(() => ({ select: query }));
});

describe('property-level assets and photos', () => {
  it('lists only public assets with unit_id IS NULL and validates returned scope', async () => {
    const row = { id: ASSET_ID, property_id: PROPERTY_ID, unit_id: null } as PropertyAsset;
    query.mockReturnValue(builder({ data: [row], error: null }));
    await expect(listAssets(PROPERTY_ID, '')).resolves.toEqual([row]);
    expect(filters).toEqual([
      ['eq', 'property_id', PROPERTY_ID],
      ['is', 'unit_id', null],
    ]);
  });

  it('uses an explicit all-units mode without dropping property ownership or UUID validation', async () => {
    const row = { id: ASSET_ID, property_id: PROPERTY_ID, unit_id: UNIT_ID } as PropertyAsset;
    query.mockReturnValue(builder({ data: [row], error: null }));
    await expect(listAssets(PROPERTY_ID, null, true)).resolves.toEqual([row]);
    expect(filters).toEqual([['eq', 'property_id', PROPERTY_ID]]);

    filters.length = 0;
    const malformed = { ...row, unit_id: 'not-a-uuid' };
    query.mockReturnValue(builder({ data: [malformed], error: null }));
    await expect(listAssets(PROPERTY_ID, null, true)).rejects.toThrow('property_scope_mismatch');
  });

  it('keeps unit assets on eq and rejects a public row returned for a unit scope', async () => {
    const row = { id: ASSET_ID, property_id: PROPERTY_ID, unit_id: null } as PropertyAsset;
    query.mockReturnValue(builder({ data: [row], error: null }));
    await expect(listAssets(PROPERTY_ID, UNIT_ID)).rejects.toThrow('property_scope_mismatch');
    expect(filters).toContainEqual(['eq', 'unit_id', UNIT_ID]);
    expect(filters).not.toContainEqual(['is', 'unit_id', null]);
  });

  it('lists public photos with IS NULL and accepts the property storage namespace', async () => {
    const photo = {
      id: PHOTO_ID, property_id: PROPERTY_ID, unit_id: null,
      storage_path: `${PROPERTY_ID}/${PHOTO_ID}.jpg`,
      archived_at: null, sort_order: 0, created_at: '2026-12-15T00:00:00Z',
    } as UnitPhoto;
    query.mockReturnValue(builder({ data: [photo], error: null }));
    await expect(listUnitPhotos(PROPERTY_ID, null)).resolves.toEqual([photo]);
    expect(filters).toEqual([
      ['eq', 'property_id', PROPERTY_ID],
      ['is', 'unit_id', null],
    ]);
    expect(() => assertPhotoScope(photo, PROPERTY_ID, null)).not.toThrow();
    expect(() => assertPhotoScope({ ...photo, property_id: OTHER_PROPERTY_ID }, PROPERTY_ID, null))
      .toThrow('property_scope_mismatch');
    expect(() => assertPhotoScope({ ...photo, unit_id: UNIT_ID }, PROPERTY_ID, null))
      .toThrow('property_scope_mismatch');
  });

  it('uses coalesce(unit_id, property_id) storage namespaces for photos and documents', () => {
    expect(photoStoragePath(PROPERTY_ID, null, PHOTO_ID, 'webp'))
      .toBe(`${PROPERTY_ID}/${PHOTO_ID}.webp`);
    expect(photoStoragePath(PROPERTY_ID, '', PHOTO_ID, 'jpg'))
      .toBe(`${PROPERTY_ID}/${PHOTO_ID}.jpg`);
    expect(photoStoragePath(PROPERTY_ID, UNIT_ID, PHOTO_ID, 'jpg'))
      .toBe(`${UNIT_ID}/${PHOTO_ID}.jpg`);
    expect(assetDocumentPath(PROPERTY_ID, null, ASSET_ID, DOCUMENT_ID, 'pdf'))
      .toBe(`${PROPERTY_ID}/${ASSET_ID}/${DOCUMENT_ID}-document.pdf`);
    expect(assetDocumentPath(PROPERTY_ID, UNIT_ID, ASSET_ID, DOCUMENT_ID, 'pdf'))
      .toBe(`${UNIT_ID}/${ASSET_ID}/${DOCUMENT_ID}-document.pdf`);
    expect(() => photoStoragePath(OTHER_PROPERTY_ID, UNIT_ID, PHOTO_ID, 'jpg')).not.toThrow();
    expect(() => photoStoragePath(PROPERTY_ID, 'not-a-uuid', PHOTO_ID, 'jpg'))
      .toThrow('property_scope_mismatch');
  });

  it('fails before querying when property or placeholder UUID is invalid', async () => {
    await expect(listAssets('property-1', null)).rejects.toThrow('property_scope_mismatch');
    await expect(listUnitPhotos(PROPERTY_ID, '00000000-0000-0000-0000-000000000000'))
      .rejects.toThrow('property_scope_mismatch');
    expect(from).not.toHaveBeenCalled();
  });
});
