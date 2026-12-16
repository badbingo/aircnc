import { beforeEach, describe, expect, it, vi } from 'vitest';

const { rpc } = vi.hoisted(() => ({ rpc: vi.fn() }));

vi.mock('./supabase', () => ({ getSupabase: () => ({ rpc }) }));

import {
  approveMaintenanceRequest,
  confirmHouseRules,
  getHouseRules,
  getMaintenancePolicy,
  getMaintenanceRequestV2,
  MaintenanceV2Error,
  normalizeMaintenanceV2Error,
  parseMoneyInput,
  policyDraft,
  updateMaintenanceQuote,
  upsertMaintenancePolicy,
  validatePolicyWrite,
  type MaintenanceCategory,
  type PolicyWrite,
} from './maintenanceV2';

const unitId = '00000000-0000-4000-8000-000000000001';
const tenancyId = '00000000-0000-4000-8000-000000000002';
const requestId = '00000000-0000-4000-8000-000000000003';
const ruleId = '00000000-0000-4000-8000-000000000004';

function policyRow(overrides: Record<string, unknown> = {}) {
  return {
    id: 'policy-1', property_id: 'property-1', unit_id: unitId, tenancy_id: null,
    currency: 'USD', per_request_limit: 5000, self_arrange_limit: 200,
    tenant_can_self_arrange: true, quote_threshold: 500,
    allowed_categories: ['plumbing', 'electrical'] as MaintenanceCategory[], emergency_contact: '',
    emergency_instructions: '', emergency_self_arrange: false,
    emergency_quote_waiver: false, notes: 'landlord private note',
    created_by: 'private-user', updated_by: 'private-user', ...overrides,
  };
}

function requestRow(overrides: Record<string, unknown> = {}) {
  return {
    id: requestId, reference: 'MR-V2', category: 'plumbing', urgency: 'routine',
    description: 'Leak', access_window: null, status: 'submitted',
    created_at: '2026-12-09T10:00:00Z', last_event_at: '2026-12-09T10:00:00Z',
    tenancy_id: tenancyId, unit_id: unitId, property_id: 'property-1',
    viewer_role: 'tenant', property: { id: 'property-1', name: 'Maple' },
    unit: { id: unitId, name: '2B' }, photo_count: 0, event_count: 0,
    created_by: 'private-user', can_write: true, events: [],
    estimated_amount: 120, currency: 'USD', vendor_name: 'Fix Co',
    vendor_contact: 'vendor@example.com', quote_reference: 'Q-1', quote_amount: null,
    quote_status: 'not_requested', approval_status: 'pending_approval',
    requires_approval: true, requires_quote: false, can_self_arrange: false,
    workflow_version: 4, approved_amount: null, approved_currency: null,
    approved_by: 'private-approver', approved_at: null,
    policy: policyRow(), policy_assessment: {
      has_policy: true, quote_required: false, quote_received: false,
      quote_waived: false, can_tenant_self_approve: false,
      requires_landlord_approval: true, blocked_reasons: [], next_action: 'landlord_approval_required',
    },
    authorization_events: [{
      id: 'audit-1', action: 'requested', actor_id: 'private-actor', actor_name: 'Tenant A',
      actor_role: 'tenant', amount: 120, currency: 'USD', note: '',
      from_approval_status: 'not_required', to_approval_status: 'pending_approval',
      from_quote_status: 'not_requested', to_quote_status: 'not_requested',
      request_version: 1, metadata: { private: 'x' }, created_at: '2026-12-09T10:00:00Z',
    }],
    represents_payment: false, ...overrides,
  };
}

describe('maintenance V2 parsing and privacy', () => {
  beforeEach(() => vi.clearAllMocks());

  it('parses numeric strings and hides private policy/user identifiers for tenants', async () => {
    rpc.mockResolvedValueOnce({ data: requestRow({
      estimated_amount: '120.00', workflow_version: '4',
      policy: policyRow({ notes: 'must be stripped' }),
    }), error: null });

    const row = await getMaintenanceRequestV2(requestId, {
      unitId, tenancyId, role: 'tenant',
    });

    expect(rpc).toHaveBeenCalledWith('get_maintenance_request_v2', { p_request_id: requestId });
    expect(row?.workflow_version).toBe(4);
    expect(row?.estimated_amount).toBe(120);
    expect(row?.policy?.notes).toBeUndefined();
    expect(row).not.toHaveProperty('approved_by');
    expect(row?.authorization_events[0]).not.toHaveProperty('actor_id');
    expect(row?.authorization_events[0]).not.toHaveProperty('metadata');
    expect(row?.authorization_events[0].actor_name).toBe('Tenant A');
    expect(row?.represents_payment).toBe(false);
  });

  it('keeps landlord notes only in the explicit landlord projection', async () => {
    rpc.mockResolvedValueOnce({ data: {
      unit_id: unitId, tenancy_id: null, unit_default: policyRow(),
      effective: policyRow(), has_tenancy_override: false,
    }, error: null });
    const landlord = await getMaintenancePolicy(unitId, null, 'landlord');
    expect(landlord?.unit_default?.notes).toBe('landlord private note');

    rpc.mockResolvedValueOnce({ data: {
      unit_id: unitId, tenancy_id: tenancyId, unit_default: policyRow({ notes: undefined }),
      effective: policyRow({ notes: undefined, tenancy_id: tenancyId }), has_tenancy_override: true,
    }, error: null });
    const tenant = await getMaintenancePolicy(unitId, tenancyId, 'tenant');
    expect(tenant?.effective?.notes).toBeUndefined();
  });

  it('rejects a response scoped to another unit/tenancy or role', async () => {
    rpc.mockResolvedValueOnce({ data: requestRow({ unit_id: 'other-unit' }), error: null });
    await expect(getMaintenanceRequestV2(requestId, {
      unitId, tenancyId, role: 'tenant',
    })).rejects.toMatchObject({ code: 'not_found' });

    rpc.mockResolvedValueOnce({ data: {
      unit_id: unitId, tenancy_id: tenancyId, viewer_role: 'landlord', current_version: 1,
      current_rule_id: ruleId, needs_reconfirmation: false, versions: [],
    }, error: null });
    await expect(getHouseRules({ unitId, tenancyId, role: 'tenant' }))
      .rejects.toMatchObject({ code: 'forbidden' });
  });

  it('normalizes 40001 stale versions and missing RPCs without inventing fallback', () => {
    expect(normalizeMaintenanceV2Error({ code: '40001', message: 'maintenance workflow changed' }).code).toBe('stale');
    expect(normalizeMaintenanceV2Error({ code: 'PGRST202', message: 'Could not find the function' }).code).toBe('unsupported');
  });
});

describe('maintenance V2 writes', () => {
  beforeEach(() => vi.clearAllMocks());

  it('passes quote vendor fields and expected workflow version exactly once', async () => {
    rpc.mockResolvedValueOnce({ data: requestRow({ workflow_version: 7, quote_amount: 180 }), error: null });
    await updateMaintenanceQuote({
      requestId, quoteAmount: 180.5, currency: 'usd', vendorName: ' Fix Co ',
      vendorContact: ' 555-0100 ', quoteReference: ' Q-9 ', note: ' quote ', expectedVersion: 6,
    });
    expect(rpc).toHaveBeenCalledWith('update_maintenance_quote', {
      p_request_id: requestId, p_quote_amount: 180.5, p_currency: 'USD',
      p_vendor_name: 'Fix Co', p_vendor_contact: '555-0100',
      p_quote_reference: 'Q-9', p_note: 'quote', p_expected_version: 6,
    });
  });

  it('passes approval amount/currency/note/version and parses duplicate marker', async () => {
    rpc.mockResolvedValueOnce({ data: requestRow({
      approval_status: 'approved', approved_amount: 120, duplicate: true,
    }), error: null });
    const result = await approveMaintenanceRequest({
      requestId, amount: 120, currency: 'USD', note: 'ok', expectedVersion: 4,
    });
    expect(rpc).toHaveBeenCalledWith('approve_maintenance_request', {
      p_request_id: requestId, p_amount: 120, p_currency: 'USD',
      p_note: 'ok', p_expected_version: 4,
    });
    expect(result.duplicate).toBe(true);
    expect(result.approved_amount).toBe(120);
  });

  it('loads and saves the existing setter RPC with all policy fields', async () => {
    const policy: PolicyWrite = { ...policyDraft(policyRow()), notes: 'private' };
    rpc.mockResolvedValueOnce({ data: policyRow(), error: null });
    await upsertMaintenancePolicy({ unitId, tenancyId: null, policy });
    expect(rpc).toHaveBeenCalledWith('upsert_maintenance_policy', expect.objectContaining({
      p_unit_id: unitId, p_tenancy_id: null, p_currency: 'USD',
      p_per_request_limit: 5000, p_self_arrange_limit: 200,
      p_tenant_can_self_arrange: true, p_quote_threshold: 500,
      p_allowed_categories: ['plumbing', 'electrical'], p_notes: 'private',
    }));
  });

  it('validates money, limit ordering and non-empty categories before RPC', () => {
    expect(parseMoneyInput('0')).toBe(0);
    expect(parseMoneyInput('0.01')).toBe(0.01);
    expect(parseMoneyInput('1.234')).toBeNull();
    expect(parseMoneyInput('-1')).toBeNull();
    const invalid = { ...policyDraft(policyRow()), selfArrangeLimit: 6000 };
    expect(() => validatePolicyWrite(invalid)).toThrow(MaintenanceV2Error);
    expect(rpc).not.toHaveBeenCalled();
  });

  it('confirms the exact current rule version for the tenancy', async () => {
    rpc.mockResolvedValueOnce({ data: {
      confirmation_id: 'confirmation-1', rule_version_id: ruleId, tenancy_id: tenancyId,
      confirmed_at: '2026-12-09T12:00:00Z', duplicate: false, current_version: 3,
    }, error: null });
    const result = await confirmHouseRules({ ruleVersionId: ruleId, tenancyId });
    expect(rpc).toHaveBeenCalledWith('confirm_house_rules', {
      p_rule_version_id: ruleId, p_tenancy_id: tenancyId,
    });
    expect(result.currentVersion).toBe(3);
  });
});
