import { beforeEach, describe, expect, it, vi } from 'vitest';

const mocks = vi.hoisted(() => ({
  from: vi.fn(),
  rpc: vi.fn(),
  storageRemove: vi.fn(),
}));

vi.mock('./supabase', () => ({
  getSupabase: () => ({
    from: mocks.from,
    rpc: mocks.rpc,
    storage: { from: () => ({ remove: mocks.storageRemove }) },
  }),
}));

import { deletePropertySafely, deleteUnitSafely, listPropertyUnits } from './portfolio';
import { deleteAssetDocument, deletePrivateDetails, loadPrivateDetails, PRIVATE_DETAIL_COLUMNS } from './propertyV2';
import { makeAsset, PROPERTY_ID, UNIT_ID } from '../features/properties/propertyTestFixtures';

const UNIT_ID_2 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const DOCUMENT_ID = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const PRIVATE_ID = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';

function scopedDelete(result: { data?: unknown; error?: unknown }) {
  const query = {
    eq: vi.fn(() => query),
    select: vi.fn(() => query),
    single: vi.fn(async () => result),
  };
  return query;
}

describe('R7 safe property and unit deletion data API', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('passes only the property id and validates the deleted response id', async () => {
    mocks.rpc.mockResolvedValue({ data: { deleted: true, property_id: PROPERTY_ID }, error: null });
    await expect(deletePropertySafely(PROPERTY_ID)).resolves.toEqual({ deleted: true, dependencies: [] });
    expect(mocks.rpc).toHaveBeenCalledWith('delete_property_safely', { p_property_id: PROPERTY_ID });
  });

  it('passes the expected property id for unit deletion and normalizes dependencies', async () => {
    mocks.rpc.mockResolvedValue({
      data: {
        deleted: false,
        reason: 'dependencies',
        dependencies: [{ table: 'tenancies', count: 2 }, { table: 'audit_events', count: 7 }],
      },
      error: null,
    });
    await expect(deleteUnitSafely(UNIT_ID, PROPERTY_ID)).resolves.toEqual({
      deleted: false,
      reason: 'dependencies',
      dependencies: [{ table: 'tenancies', count: 2 }, { table: 'audit_events', count: 7 }],
    });
    expect(mocks.rpc).toHaveBeenCalledWith('delete_unit_safely', {
      p_unit_id: UNIT_ID,
      p_expected_property_id: PROPERTY_ID,
    });
  });

  it('preserves last_unit and rejects a successful response for another id', async () => {
    mocks.rpc.mockResolvedValueOnce({ data: { deleted: false, reason: 'last_unit' }, error: null });
    await expect(deleteUnitSafely(UNIT_ID, PROPERTY_ID)).resolves.toMatchObject({ deleted: false, reason: 'last_unit' });

    mocks.rpc.mockResolvedValueOnce({ data: { deleted: true, unit_id: UNIT_ID_2 }, error: null });
    await expect(deleteUnitSafely(UNIT_ID, PROPERTY_ID)).rejects.toThrow('property_scope_mismatch');
  });

  it('loads all units including archived rows using the current property scope', async () => {
    const order = vi.fn(async () => ({ data: [], error: null }));
    const eq = vi.fn(() => ({ order }));
    const select = vi.fn(() => ({ eq }));
    mocks.from.mockReturnValue({ select });
    await listPropertyUnits(PROPERTY_ID);
    expect(mocks.from).toHaveBeenCalledWith('units');
    expect(select).toHaveBeenCalledWith('id,property_id,name,archived_at,usage_mode');
    expect(eq).toHaveBeenCalledWith('property_id', PROPERTY_ID);
  });
});

describe('R7 scoped metadata deletion', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mocks.storageRemove.mockResolvedValue({ error: null });
  });

  it('deletes an asset document by id and all available asset/property/unit scopes and requires one row', async () => {
    const query = scopedDelete({
      data: { id: DOCUMENT_ID, asset_id: makeAsset().id, property_id: PROPERTY_ID, unit_id: UNIT_ID },
      error: null,
    });
    mocks.from.mockReturnValue({ delete: () => query });
    const asset = makeAsset();
    const document = {
      id: DOCUMENT_ID,
      asset_id: asset.id,
      property_id: PROPERTY_ID,
      unit_id: UNIT_ID,
      storage_path: `${UNIT_ID}/${asset.id}/${DOCUMENT_ID}-document.pdf`,
      original_name: 'invoice.pdf',
      mime_type: 'application/pdf' as const,
      size_bytes: 100,
      archived_at: null,
    };
    await deleteAssetDocument(document, asset);
    expect(mocks.from).toHaveBeenCalledWith('asset_documents');
    expect(query.eq.mock.calls).toEqual([
      ['id', DOCUMENT_ID], ['asset_id', asset.id], ['property_id', PROPERTY_ID], ['unit_id', UNIT_ID],
    ]);
    expect(query.select).toHaveBeenCalledWith('id,asset_id,property_id,unit_id');
    expect(query.single).toHaveBeenCalledTimes(1);
    expect(mocks.storageRemove).toHaveBeenCalledWith([document.storage_path]);

    const empty = scopedDelete({ data: null, error: null });
    mocks.from.mockReturnValue({ delete: () => empty });
    await expect(deleteAssetDocument(document, asset)).rejects.toThrow('document_delete_empty');
  });

  it('resolves after DB deletion even when best-effort Storage cleanup rejects', async () => {
    const asset = makeAsset();
    const document = {
      id: DOCUMENT_ID, asset_id: asset.id, property_id: PROPERTY_ID, unit_id: UNIT_ID,
      storage_path: `${UNIT_ID}/${asset.id}/${DOCUMENT_ID}-document.pdf`,
      original_name: 'invoice.pdf', mime_type: 'application/pdf' as const,
      size_bytes: 100, archived_at: null,
    };
    const query = scopedDelete({
      data: { id: DOCUMENT_ID, asset_id: asset.id, property_id: PROPERTY_ID, unit_id: UNIT_ID }, error: null,
    });
    mocks.from.mockReturnValue({ delete: () => query });
    mocks.storageRemove.mockRejectedValue(new Error('storage unavailable'));
    await expect(deleteAssetDocument(document, asset)).resolves.toBeUndefined();
  });

  it('also ignores a synchronous Storage cleanup exception after the metadata delete', async () => {
    const asset = makeAsset();
    const document = {
      id: DOCUMENT_ID, asset_id: asset.id, property_id: PROPERTY_ID, unit_id: UNIT_ID,
      storage_path: `${UNIT_ID}/${asset.id}/${DOCUMENT_ID}-document.pdf`,
      original_name: 'invoice.pdf', mime_type: 'application/pdf' as const,
      size_bytes: 100, archived_at: null,
    };
    const query = scopedDelete({
      data: { id: DOCUMENT_ID, asset_id: asset.id, property_id: PROPERTY_ID, unit_id: UNIT_ID }, error: null,
    });
    mocks.from.mockReturnValue({ delete: () => query });
    mocks.storageRemove.mockImplementationOnce(() => { throw new Error('sync storage failure'); });
    await expect(deleteAssetDocument(document, asset)).resolves.toBeUndefined();
  });

  it('deletes a private profile by id and property_id and verifies the returned row', async () => {
    const query = scopedDelete({ data: { id: PRIVATE_ID, property_id: PROPERTY_ID }, error: null });
    mocks.from.mockReturnValue({ delete: () => query });
    await deletePrivateDetails({
      id: PRIVATE_ID,
      property_id: PROPERTY_ID,
      year_built: 2000,
      renovated_year: null,
      purchased_on: null,
      purchase_year: null,
      purchase_price: null,
      purchase_currency: 'USD',
      lot_square_feet: null,
      insurance_note: 'insurance',
      tax_note: '',
      private_note: '',
    });
    expect(mocks.from).toHaveBeenCalledWith('property_private_details');
    expect(query.eq.mock.calls).toEqual([['id', PRIVATE_ID], ['property_id', PROPERTY_ID]]);
    expect(query.select).toHaveBeenCalledWith('id,property_id');
    expect(query.single).toHaveBeenCalledTimes(1);
  });

  it('loads the private row id required for precise deletion in the same property scope', async () => {
    const maybeSingle = vi.fn(async () => ({ data: { id: PRIVATE_ID, property_id: PROPERTY_ID }, error: null }));
    const eq = vi.fn(() => ({ maybeSingle }));
    const select = vi.fn(() => ({ eq }));
    mocks.from.mockReturnValue({ select });
    await expect(loadPrivateDetails(PROPERTY_ID)).resolves.toMatchObject({ id: PRIVATE_ID, property_id: PROPERTY_ID });
    expect(select).toHaveBeenCalledWith(PRIVATE_DETAIL_COLUMNS);
    expect(PRIVATE_DETAIL_COLUMNS.startsWith('id,property_id,')).toBe(true);
    expect(eq).toHaveBeenCalledWith('property_id', PROPERTY_ID);
  });
});
