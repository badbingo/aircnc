import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { MaintenanceListItem, MaintenanceRequest } from '../../data/maintenance';

const { rpc, getSession, maybeSingle, eq, from } = vi.hoisted(() => {
  const maybeSingle = vi.fn();
  const eq = vi.fn(() => ({ maybeSingle }));
  const select = vi.fn(() => ({ eq }));
  const from = vi.fn(() => ({ select }));
  return { rpc: vi.fn(), getSession: vi.fn(), maybeSingle, eq, from };
});

vi.mock('../../data/supabase', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/supabase')>(),
  getSupabase: () => ({ rpc, from, auth: { getSession } }),
  readPublicSupabaseConfig: () => ({ url: 'https://example.supabase.co', anonKey: 'anon-test' }),
}));

import {
  canWriteMaintenanceRequest,
  getMaintenanceRequest,
  listMaintenanceRequests,
  submitLandlordMaintenanceRequest,
  uploadMaintenanceFile,
} from '../../data/maintenance';

function listRow(overrides: Partial<MaintenanceListItem> = {}): MaintenanceListItem {
  return {
    id: 'request-current',
    reference: 'MR-000001',
    category: 'plumbing',
    urgency: 'routine',
    description: 'Leaking under the sink',
    access_window: null,
    status: 'submitted',
    created_at: '2026-12-07T10:00:00Z',
    last_event_at: '2026-12-07T10:00:00Z',
    tenancy_id: 'tenancy-current',
    unit_id: 'unit-a',
    property_id: 'property-a',
    viewer_role: 'tenant',
    can_write: true,
    property: { id: 'property-a', name: 'Maple House' },
    unit: { id: 'unit-a', name: 'Main House' },
    photo_count: 0,
    event_count: 1,
    ...overrides,
  };
}

function detailRow(overrides: Partial<MaintenanceRequest> = {}): MaintenanceRequest {
  return {
    ...listRow(),
    created_by: 'user-tenant',
    can_write: true,
    events: [],
    ...overrides,
  };
}

describe('maintenance data scoping', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    maybeSingle.mockResolvedValue({ data: { property_id: 'property-a' }, error: null });
    getSession.mockResolvedValue({ data: { session: { access_token: 'jwt-test' } }, error: null });
  });

  it('keeps all old-tenancy history for a landlord on the selected unit', async () => {
    const current = listRow({ id: 'current', viewer_role: 'landlord' });
    const old = listRow({ id: 'old', tenancy_id: 'tenancy-ended', viewer_role: 'landlord' });
    rpc.mockResolvedValueOnce({ data: [current, old], error: null });

    const rows = await listMaintenanceRequests('unit-a', 'tenancy-current');

    expect(rows.map(row => row.id)).toEqual(['current', 'old']);
    expect(rpc).toHaveBeenCalledWith('list_maintenance_requests', { p_property_id: 'property-a', p_unit_id: 'unit-a', p_scope: 'unit' });
  });

  it('strictly limits residents to their current tenancy and drops other units', async () => {
    const current = listRow();
    const old = listRow({ id: 'old', tenancy_id: 'tenancy-ended' });
    const otherUnit = listRow({ id: 'other-unit', unit_id: 'unit-b' });
    const shared = listRow({ id: 'shared-null-tenancy', tenancy_id: null, can_write: false });
    const mismatchedProperty = listRow({
      id: 'mismatched-property', property: { id: 'property-b', name: 'Wrong' },
    });
    rpc.mockResolvedValueOnce({ data: [current, old, otherUnit, shared, mismatchedProperty], error: null });

    const rows = await listMaintenanceRequests('unit-a', 'tenancy-current');

    expect(rows.map(row => row.id)).toEqual(['request-current', 'shared-null-tenancy']);
    expect(canWriteMaintenanceRequest(shared, { unitId: 'unit-a', tenancyId: 'tenancy-current' })).toBe(false);
  });

  it('keeps property/public null scope exact and aggregates only explicit overview', async () => {
    const publicRow = listRow({ id: 'public', unit_id: null, unit: null, viewer_role: 'landlord' });
    const unitRow = listRow({ id: 'unit', viewer_role: 'landlord' });
    rpc.mockResolvedValueOnce({ data: [publicRow, unitRow], error: null });

    const publicRows = await listMaintenanceRequests({ propertyId: 'property-a', unitId: null });
    expect(publicRows.map(row => row.id)).toEqual(['public']);
    expect(rpc).toHaveBeenLastCalledWith('list_maintenance_requests', {
      p_property_id: 'property-a', p_unit_id: null, p_scope: 'public',
    });

    rpc.mockResolvedValueOnce({ data: [publicRow, unitRow], error: null });
    const overviewRows = await listMaintenanceRequests({ propertyId: 'property-a', unitId: null, overview: true });
    expect(overviewRows.map(row => row.id)).toEqual(['public', 'unit']);
    expect(rpc).toHaveBeenLastCalledWith('list_maintenance_requests', {
      p_property_id: 'property-a', p_unit_id: null, p_scope: 'property_all',
    });
  });

  it('submits a landlord public request with property_id and an explicit null unit', async () => {
    rpc.mockResolvedValueOnce({ data: { id: 'request-public', reference: 'MR-000009' }, error: null });

    await submitLandlordMaintenanceRequest({
      propertyId: 'property-a', unitId: null, clientRequestId: 'client-a',
      category: 'plumbing', description: 'Shared lobby leak', urgency: 'urgent', attachments: [],
    });

    expect(rpc).toHaveBeenCalledWith('submit_landlord_maintenance_request', {
      p_property_id: 'property-a', p_unit_id: null, p_client_request_id: 'client-a',
      p_category: 'plumbing', p_description: 'Shared lobby leak', p_urgency: 'urgent',
      p_access_window: null, p_attachments: [],
    });
  });

  it('resolves property_id before a legacy unit query and fails closed', async () => {
    rpc.mockResolvedValueOnce({ data: [listRow({ viewer_role: 'landlord' })], error: null });
    await listMaintenanceRequests('unit-a', 'tenancy-current');
    expect(from).toHaveBeenCalledWith('units');
    expect(eq).toHaveBeenCalledWith('id', 'unit-a');
    expect(rpc).toHaveBeenLastCalledWith('list_maintenance_requests', {
      p_property_id: 'property-a', p_unit_id: 'unit-a', p_scope: 'unit',
    });

    maybeSingle.mockResolvedValueOnce({ data: null, error: null });
    await expect(listMaintenanceRequests('missing-unit', null)).rejects.toMatchObject({ code: 'not_found' });
  });

  it('allows a landlord to read an old request but makes it read-only', async () => {
    const old = detailRow({
      tenancy_id: 'tenancy-ended', viewer_role: 'landlord', can_write: false,
      events: [{
        id: 'event-1', actor_id: 'user-tenant', actor_name: 'Tenant', event_type: 'submitted',
        from_status: null, to_status: 'submitted', body: 'Old issue', created_at: '2026-12-07T10:00:00Z',
        attachments: [],
      }],
    });
    rpc.mockResolvedValueOnce({ data: old, error: null });

    const loaded = await getMaintenanceRequest('request-current', {
      unitId: 'unit-a', tenancyId: 'tenancy-current',
    });

    expect(loaded?.events).toHaveLength(1);
    expect(canWriteMaintenanceRequest(loaded!, { unitId: 'unit-a', tenancyId: 'tenancy-current' })).toBe(false);
    expect(canWriteMaintenanceRequest(loaded!, { unitId: 'unit-a', tenancyId: 'tenancy-ended' })).toBe(false);
  });

  it('allows writes only for the matching active tenancy context', () => {
    const currentLandlord = detailRow({ viewer_role: 'landlord' });
    const currentTenant = detailRow();
    expect(canWriteMaintenanceRequest(currentLandlord, { unitId: 'unit-a', tenancyId: null })).toBe(true);
    expect(canWriteMaintenanceRequest(currentLandlord, { unitId: 'unit-a' })).toBe(true);
    expect(canWriteMaintenanceRequest(currentTenant, { unitId: 'unit-a', tenancyId: 'tenancy-current' })).toBe(true);
    expect(canWriteMaintenanceRequest(currentTenant, { unitId: 'unit-a', tenancyId: 'tenancy-other' })).toBe(false);
    expect(canWriteMaintenanceRequest(currentLandlord, { unitId: 'unit-b', tenancyId: 'tenancy-current' })).toBe(false);
    expect(canWriteMaintenanceRequest({ ...currentLandlord, can_write: false }, {
      unitId: 'unit-a', tenancyId: 'tenancy-current',
    })).toBe(false);
    expect(canWriteMaintenanceRequest({ ...currentLandlord, status: 'cancelled' }, {
      unitId: 'unit-a', tenancyId: 'tenancy-current',
    })).toBe(false);
  });

  it('passes cancel through RPC and maps terminal-state failures to conflicts', async () => {
    const { addMaintenanceEvent, normalizeMaintenanceError } = await import('../../data/maintenance');
    rpc.mockResolvedValueOnce({ data: { id: 'event-cancel', status: 'cancelled' }, error: null });
    await addMaintenanceEvent({
      requestId: 'request-current', clientEventId: 'event-id', action: 'cancel',
      body: '', expectedStatus: 'submitted',
    });
    expect(rpc).toHaveBeenCalledWith('add_maintenance_event', expect.objectContaining({
      p_action: 'cancel', p_body: '', p_expected_status: 'submitted',
    }));
    expect(normalizeMaintenanceError(new Error('only submitted, reopened or in-progress requests can be cancelled')).code).toBe('conflict');
    expect(normalizeMaintenanceError(new Error('cancelled maintenance requests are read-only')).code).toBe('conflict');
  });

  it('rejects a stale cross-unit or cross-tenancy detail response', async () => {
    const tenantOtherTenancy = detailRow({ tenancy_id: 'tenancy-other' });
    rpc.mockResolvedValueOnce({ data: tenantOtherTenancy, error: null });
    await expect(getMaintenanceRequest('request-current', {
      unitId: 'unit-a', tenancyId: 'tenancy-current',
    })).rejects.toMatchObject({ code: 'not_found' });

    const landlordOtherUnit = detailRow({ viewer_role: 'landlord', unit_id: 'unit-b' });
    rpc.mockResolvedValueOnce({ data: landlordOtherUnit, error: null });
    await expect(getMaintenanceRequest('request-current', {
      unitId: 'unit-a', tenancyId: 'tenancy-current',
    })).rejects.toMatchObject({ code: 'not_found' });
  });
});

describe('maintenance private upload retry', () => {
  it('reuses the random storage path and permits idempotent replacement before attachment binding', async () => {
    const fetchMock = vi.fn<typeof fetch>()
      .mockResolvedValueOnce(new Response(null, { status: 200 }))
      .mockResolvedValueOnce(new Response(null, { status: 200 }));
    vi.stubGlobal('fetch', fetchMock);
    const file = new File(['photo'], 'photo.png', { type: 'image/png' });
    const existingPath = 'tenancy-current/user-1/fixed-random-id.png';

    const first = await uploadMaintenanceFile('tenancy-current', 'user-1', file, existingPath);
    const second = await uploadMaintenanceFile('tenancy-current', 'user-1', file, existingPath);

    expect(first).toBe(existingPath);
    expect(second).toBe(existingPath);
    expect(fetchMock).toHaveBeenCalledTimes(2);
    for (const [url, init] of fetchMock.mock.calls) {
      expect(url).toContain(`/storage/v1/object/maintenance-files/${existingPath}`);
      expect(init?.method).toBe('POST');
      expect((init?.headers as Record<string, string>)['x-upsert']).toBe('true');
      expect((init?.headers as Record<string, string>).Authorization).toBe('Bearer jwt-test');
    }
    vi.unstubAllGlobals();
  });
});
