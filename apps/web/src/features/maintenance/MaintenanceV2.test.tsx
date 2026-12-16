import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { I18nProvider } from '../../lib/i18n';
import type { MaintenanceRequestV2 } from '../../data/maintenanceV2';
import { MaintenanceWorkflow } from './MaintenanceWorkflow';
import { HouseRulesPanel } from './HouseRulesPanel';
import { MaintenancePolicyPanel } from './MaintenancePolicyPanel';

const api = vi.hoisted(() => ({
  getV2: vi.fn(), approve: vi.fn(), reject: vi.fn(), revoke: vi.fn(),
  requestApproval: vi.fn(), requestInfo: vi.fn(), respondInfo: vi.fn(),
  updateQuote: vi.fn(), decideQuote: vi.fn(),
  getPolicy: vi.fn(), upsertPolicy: vi.fn(),
  getRules: vi.fn(), publishRules: vi.fn(), confirmRules: vi.fn(),
}));

vi.mock('../../data/maintenanceV2', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/maintenanceV2')>(),
  getMaintenanceRequestV2: api.getV2,
  approveMaintenanceRequest: api.approve,
  rejectMaintenanceRequest: api.reject,
  revokeMaintenanceApproval: api.revoke,
  requestMaintenanceApproval: api.requestApproval,
  requestMaintenanceInfo: api.requestInfo,
  respondMaintenanceInfo: api.respondInfo,
  updateMaintenanceQuote: api.updateQuote,
  decideMaintenanceQuote: api.decideQuote,
  getMaintenancePolicy: api.getPolicy,
  upsertMaintenancePolicy: api.upsertPolicy,
  getHouseRules: api.getRules,
  publishHouseRules: api.publishRules,
  confirmHouseRules: api.confirmRules,
}));

const unitId = 'unit-a';
const tenancyId = 'tenancy-a';
const requestId = 'request-a';

function v2Request(overrides: Partial<MaintenanceRequestV2> = {}): MaintenanceRequestV2 {
  return {
    id: requestId, reference: 'MR-V2', category: 'plumbing', urgency: 'routine',
    description: 'Leak', access_window: null, status: 'submitted',
    created_at: '2026-12-09T10:00:00Z', last_event_at: '2026-12-09T10:00:00Z',
    tenancy_id: tenancyId, unit_id: unitId, property_id: 'property-a',
    viewer_role: 'landlord', property: { id: 'property-a', name: 'Maple' },
    unit: { id: unitId, name: '2B' }, photo_count: 0, event_count: 0,
    created_by: null, can_write: true, events: [],
    estimated_amount: 120, currency: 'USD', vendor_name: 'Fix Co',
    vendor_contact: '555-0100', quote_reference: 'Q-1', quote_amount: 180,
    quote_status: 'received', approval_status: 'pending_approval',
    requires_approval: true, requires_quote: false, can_self_arrange: false,
    workflow_version: 6, approval_requested_at: null, last_decision_at: null,
    approved_amount: null, approved_currency: null, approved_at: null,
    policy: null, policy_assessment: {
      has_policy: true, currency: 'USD', per_request_limit: 5000,
      self_arrange_limit: 200, effective_self_limit: 200, quote_threshold: 500,
      amount: 180, within_self_arrange_limit: true, within_per_request_limit: true,
      category_allowed: true, currency_matches: true, emergency_exception: false,
      quote_required: false, quote_received: true, quote_waived: false,
      self_arrange_permitted: true, can_tenant_self_approve: false,
      requires_landlord_approval: true, blocked_reasons: [],
      next_action: 'landlord_approval_required',
    },
    authorization_events: [{
      id: 'audit-1', action: 'quote_received', actor_name: 'Tenant A', actor_role: 'tenant',
      amount: 180, currency: 'USD', note: 'vendor quote', from_approval_status: null,
      to_approval_status: 'pending_approval', from_quote_status: 'requested',
      to_quote_status: 'received', request_version: 6,
      created_at: '2026-12-09T11:00:00Z',
    }],
    represents_payment: false, ...overrides,
  };
}

function renderUi(ui: React.ReactElement) {
  return render(<I18nProvider>{ui}</I18nProvider>);
}

describe('MaintenanceWorkflow role actions', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    api.getV2.mockResolvedValue(v2Request());
    api.approve.mockResolvedValue(v2Request({ approval_status: 'approved', approved_amount: 180 }));
    api.reject.mockResolvedValue(v2Request({ approval_status: 'rejected' }));
    api.updateQuote.mockResolvedValue(v2Request({ quote_amount: 190, workflow_version: 7 }));
    api.decideQuote.mockResolvedValue(v2Request({ quote_status: 'accepted', workflow_version: 7 }));
  });

  it('landlord approves with current amount and expected version; repeated clicks call once', async () => {
    const user = userEvent.setup();
    const onUpdated = vi.fn().mockResolvedValue(undefined);
    let release!: () => void;
    api.approve.mockReturnValueOnce(new Promise(resolve => {
      release = () => resolve(v2Request({ approval_status: 'approved', workflow_version: 7 }));
    }));
    renderUi(<MaintenanceWorkflow request={v2Request()} role="landlord" onUpdated={onUpdated} />);

    await user.click(screen.getByRole('button', { name: 'Approve permission' }));
    expect(screen.getByLabelText('Authorization amount')).toHaveValue('180');
    const confirm = screen.getByRole('button', { name: 'Confirm approval' });
    await user.click(confirm);
    await user.dblClick(confirm);
    expect(api.approve).toHaveBeenCalledTimes(1);
    expect(api.approve).toHaveBeenCalledWith(expect.objectContaining({
      amount: 180, currency: 'USD', expectedVersion: 6, requestId,
    }));
    release();
    expect(await screen.findByTestId('approval-status')).toHaveTextContent('Permission approved');
    await waitFor(() => expect(onUpdated).toHaveBeenCalledTimes(1));
  });

  it('requires a three-character decline reason and preserves it after a stale conflict', async () => {
    const user = userEvent.setup();
    const { MaintenanceV2Error } = await import('../../data/maintenanceV2');
    api.reject.mockRejectedValueOnce(new MaintenanceV2Error('stale', 'stale_version', undefined, 'maintenance workflow changed'));
    api.getV2.mockResolvedValueOnce(v2Request({ workflow_version: 9 }));
    renderUi(<MaintenanceWorkflow request={v2Request()} role="landlord" onUpdated={vi.fn()} />);

    await user.click(screen.getByRole('button', { name: 'Decline request' }));
    const reason = screen.getByRole('textbox', { name: /Reason for declining/ });
    await user.type(reason, 'no');
    await user.click(screen.getByRole('button', { name: 'Confirm decline' }));
    expect(api.reject).not.toHaveBeenCalled();
    await user.clear(reason);
    await user.type(reason, 'Missing access details');
    await user.click(screen.getByRole('button', { name: 'Confirm decline' }));

    expect(await screen.findByRole('alert')).toHaveTextContent('version');
    await waitFor(() => expect(api.getV2).toHaveBeenCalled());
    expect(screen.getByTestId('maintenance-workflow')).toHaveAttribute('data-workflow-version', '9');
    // The draft is retained so the landlord does not have to retype the reason.
    expect(screen.getByRole('textbox', { name: /Reason for declining/ })).toHaveValue('Missing access details');
    expect(api.reject).toHaveBeenCalledWith(expect.objectContaining({ expectedVersion: 6, note: 'Missing access details' }));
  });

  it('tenant sees self-approval only when policy allows and cannot use landlord controls', () => {
    renderUi(<MaintenanceWorkflow request={v2Request({
      viewer_role: 'tenant', can_self_arrange: true,
      policy_assessment: { ...v2Request().policy_assessment!, can_tenant_self_approve: true },
    })} role="tenant" tenancyId={tenancyId} onUpdated={vi.fn()} />);
    expect(screen.getByRole('button', { name: 'Self-approve within policy' })).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Approve permission' })).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Decline request' })).not.toBeInTheDocument();
  });

  it('does not apply a late mutation response after switching tenancy', async () => {
    const user = userEvent.setup();
    let release!: (value: MaintenanceRequestV2) => void;
    api.approve.mockReturnValueOnce(new Promise(resolve => { release = resolve; }));
    const first = v2Request();
    const { rerender } = renderUi(<MaintenanceWorkflow request={first} role="landlord" tenancyId={tenancyId} onUpdated={vi.fn()} />);
    await user.click(screen.getByRole('button', { name: 'Approve permission' }));
    await user.click(screen.getByRole('button', { name: 'Confirm approval' }));

    rerender(<I18nProvider><MaintenanceWorkflow request={v2Request({ id: 'request-b', tenancy_id: 'tenancy-b', unit_id: 'unit-b' })} role="landlord" tenancyId="tenancy-b" onUpdated={vi.fn()} /></I18nProvider>);
    release(v2Request({ approval_status: 'approved' }));
    await waitFor(() => expect(api.approve).toHaveBeenCalled());
    expect(screen.getByTestId('maintenance-workflow')).toHaveAttribute('data-request-id', 'request-b');
    expect(screen.getByTestId('maintenance-workflow')).toHaveAttribute('data-workflow-version', '6');
    expect(screen.getByTestId('approval-status')).toHaveTextContent('Pending landlord approval');
  });
});

describe('HouseRulesPanel', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('tenant confirms current revision once and sees re-confirmation after a new version', async () => {
    const user = userEvent.setup();
    const current = {
      id: 'rule-2', version: 2, title: 'Updated rules', body: 'Keep common areas clear.',
      change_summary: 'Added recycling.', published_at: '2026-12-09T10:00:00Z',
      effective_at: null, supersedes_version_id: 'rule-1', confirmation_id: null,
      confirmed_at: null, confirmed: false,
    };
    api.getRules.mockResolvedValue({
      unit_id: unitId, tenancy_id: tenancyId, viewer_role: 'tenant', current_version: 2,
      current_rule_id: 'rule-2', needs_reconfirmation: true,
      versions: [current, { ...current, id: 'rule-1', version: 1, title: 'Rules', body: 'Old', confirmed: true }],
      is_legal_contract: false,
    });
    api.confirmRules.mockResolvedValue({
      confirmationId: 'confirm-2', confirmedAt: '2026-12-09T12:00:00Z', currentVersion: 2, duplicate: false,
    });
    renderUi(<HouseRulesPanel unitId={unitId} tenancyId={tenancyId} role="tenant" />);
    const confirm = await screen.findByRole('button', { name: 'I have read and confirm this version' });
    await user.click(confirm);
    await user.dblClick(confirm);
    expect(api.confirmRules).toHaveBeenCalledTimes(1);
    expect(api.confirmRules).toHaveBeenCalledWith({ ruleVersionId: 'rule-2', tenancyId });
    expect(await screen.findByText(/You confirmed the current version/)).toBeInTheDocument();
    expect(screen.getByText(/not a new legal lease|not a payment authorization/)).toBeInTheDocument();
  });

  it('landlord publishes a revision and refreshes history; empty body is blocked client-side', async () => {
    const user = userEvent.setup();
    api.getRules.mockResolvedValue({
      unit_id: unitId, tenancy_id: null, viewer_role: 'landlord', current_version: 1,
      current_rule_id: 'rule-1', needs_reconfirmation: false,
      versions: [{
        id: 'rule-1', version: 1, title: 'Rules', body: 'Old body', change_summary: '',
        published_at: null, effective_at: null, supersedes_version_id: null,
        confirmation_id: null, confirmed_at: null, confirmed: false, confirmation_count: 2,
      }], is_legal_contract: false,
    });
    api.publishRules.mockResolvedValue({ id: 'rule-2', version: 2, revision: true });
    renderUi(<HouseRulesPanel unitId={unitId} role="landlord" />);
    await user.click(await screen.findByRole('button', { name: 'Publish revision' }));
    await user.click(screen.getByRole('button', { name: 'Publish version 2' }));
    expect(api.publishRules).not.toHaveBeenCalled();
    await user.type(screen.getByLabelText('Title'), 'Updated rules');
    await user.type(screen.getByLabelText('Rules body'), 'New body');
    await user.click(screen.getByRole('button', { name: 'Publish version 2' }));
    await waitFor(() => expect(api.publishRules).toHaveBeenCalledWith({
      unitId, title: 'Updated rules', body: 'New body', changeSummary: '',
    }));
  });
});

describe('MaintenancePolicyPanel', () => {
  beforeEach(() => vi.clearAllMocks());

  it('tenant sees effective policy but no landlord notes or edit controls', async () => {
    api.getPolicy.mockResolvedValue({
      unit_id: unitId, tenancy_id: tenancyId, unit_default: {
        ...policy(), id: 'default', notes: undefined,
      }, effective: { ...policy(), id: 'override', tenancy_id: tenancyId, notes: undefined },
      has_tenancy_override: true,
    });
    renderUi(<MaintenancePolicyPanel unitId={unitId} tenancyId={tenancyId} role="tenant" />);
    expect(await screen.findByTestId('maintenance-policy')).toHaveTextContent('Tenancy override');
    expect(screen.queryByRole('button', { name: 'Edit policy' })).not.toBeInTheDocument();
    expect(screen.queryByText('Landlord-only notes')).not.toBeInTheDocument();
  });
});

function policy() {
  return {
    id: 'policy-1', property_id: 'property-a', unit_id: unitId, tenancy_id: null,
    currency: 'USD', per_request_limit: 5000, self_arrange_limit: 200,
    tenant_can_self_arrange: true, quote_threshold: 500,
    allowed_categories: ['plumbing'], emergency_contact: '', emergency_instructions: '',
    emergency_self_arrange: false, emergency_quote_waiver: false,
  };
}
