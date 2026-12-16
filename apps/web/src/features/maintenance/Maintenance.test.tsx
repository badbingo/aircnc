import { render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import type { Session } from '@supabase/supabase-js';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { I18nProvider } from '../../lib/i18n';
import { Maintenance } from './Maintenance';
import {
  addMaintenanceEvent, MaintenanceError, getMaintenanceRequest, listMaintenanceRequests,
  submitMaintenanceRequest, submitLandlordMaintenanceRequest, uploadMaintenanceFile,
  type MaintenanceListItem, type MaintenanceRequest,
} from '../../data/maintenance';

vi.mock('../../data/maintenance', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/maintenance')>(),
  listMaintenanceRequests: vi.fn(),
  getMaintenanceRequest: vi.fn(),
  submitMaintenanceRequest: vi.fn(),
  submitLandlordMaintenanceRequest: vi.fn(),
  uploadMaintenanceFile: vi.fn(),
  addMaintenanceEvent: vi.fn(),
  downloadMaintenanceAttachment: vi.fn(),
}));

const session = { user: { id: 'user-1' } } as Session;
const onOpenMessages = vi.fn();

function listRow(overrides: Partial<MaintenanceListItem> = {}): MaintenanceListItem {
  return {
    id: 'request-1', reference: 'MR-000001', category: 'water_leak', urgency: 'urgent',
    description: 'Kitchen leak', access_window: 'After 6pm', status: 'resolved',
    created_at: '2026-12-07T10:00:00Z', last_event_at: '2026-12-07T11:00:00Z',
    tenancy_id: 'tenancy-a', unit_id: 'unit-a', property_id: 'property-a',
    viewer_role: 'tenant', can_write: true, property: { id: 'property-a', name: 'Maple' },
    unit: { id: 'unit-a', name: '2B' }, photo_count: 0, event_count: 1, ...overrides,
  };
}

function detail(overrides: Partial<MaintenanceRequest> = {}): MaintenanceRequest {
  return { ...listRow(), created_by: 'user-1', can_write: true, events: [], ...overrides };
}

function renderMaintenance(props: Partial<Parameters<typeof Maintenance>[0]> = {}) {
  return render(<I18nProvider><Maintenance
    session={session} unitId="unit-a" tenancyId="tenancy-a" role="tenant"
    onOpenMessages={onOpenMessages} {...props}
  /></I18nProvider>);
}

describe('Maintenance composer recovery', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(listMaintenanceRequests).mockResolvedValue([]);
    vi.mocked(getMaintenanceRequest).mockResolvedValue(null);
    vi.mocked(uploadMaintenanceFile).mockResolvedValue('tenancy-a/user-1/fixed.png');
    const submission = {
      id: 'request-new', reference: 'MR-000002', status: 'submitted',
      created_at: '2026-12-07T12:00:00Z', duplicate: false,
    };
    vi.mocked(submitMaintenanceRequest).mockResolvedValue(submission);
    vi.mocked(submitLandlordMaintenanceRequest).mockResolvedValue(submission);
  });

  it('keeps a dirty request when cancel is rejected and closes only after discard', async () => {
    const user = userEvent.setup();
    const confirmSpy = vi.spyOn(window, 'confirm').mockReturnValueOnce(false).mockReturnValueOnce(true);
    renderMaintenance();
    await user.click(await screen.findByRole('button', { name: 'Report an issue' }));
    const description = screen.getByLabelText('What’s happening?');
    await user.type(description, 'Draft leak details');
    const cancel = () => within(screen.getByTestId('maintenance-new')).getAllByRole('button', { name: 'Cancel' })[1];
    await user.click(cancel());
    expect(confirmSpy).toHaveBeenCalledOnce();
    expect(screen.getByLabelText('What’s happening?')).toHaveValue('Draft leak details');
    await user.click(cancel());
    await waitFor(() => expect(screen.queryByTestId('maintenance-new')).not.toBeInTheDocument());
    confirmSpy.mockRestore();
  });

  it('reuses the same client UUID and reserved storage path after an uncertain upload response', async () => {
    const user = userEvent.setup();
    vi.mocked(uploadMaintenanceFile)
      .mockRejectedValueOnce(new MaintenanceError('network'))
      .mockImplementationOnce(async (_tenancy, _user, _file, existingPath) => existingPath!);
    renderMaintenance();
    await user.click(await screen.findByRole('button', { name: 'Report an issue' }));
    await user.selectOptions(screen.getByLabelText('Category'), 'water_leak');
    await user.type(screen.getByLabelText('What’s happening?'), 'Water is leaking under the kitchen sink.');
    const file = new File(['photo-bytes'], 'leak.png', { type: 'image/png' });
    await user.upload(screen.getByTestId('maintenance-photo-input'), file);
    const submit = screen.getByRole('button', { name: 'Submit request' });
    await user.click(submit);
    expect(await screen.findByRole('alert')).toHaveTextContent('Connection problem');
    await user.click(screen.getByRole('button', { name: 'Retry — your photos are kept' }));
    expect(await screen.findByTestId('maintenance-success')).toBeInTheDocument();

    expect(uploadMaintenanceFile).toHaveBeenCalledTimes(2);
    const firstUpload = vi.mocked(uploadMaintenanceFile).mock.calls[0];
    const secondUpload = vi.mocked(uploadMaintenanceFile).mock.calls[1];
    expect(firstUpload[3]).toBeTruthy();
    expect(secondUpload[3]).toBe(firstUpload[3]);
    expect(secondUpload[3]).toMatch(/^tenancy-a\/user-1\/[0-9a-f-]+\.png$/);
    expect(submitMaintenanceRequest).toHaveBeenCalledTimes(1);
    const submission = vi.mocked(submitMaintenanceRequest).mock.calls[0][0];
    expect(submission.clientRequestId).toMatch(/^[0-9a-f-]{36}$/);
    expect(submission.attachments[0].storage_path).toBe(secondUpload[3]);
  });

  it('ignores repeated submit clicks while a request is in flight', async () => {
    const user = userEvent.setup();
    let release!: () => void;
    vi.mocked(submitMaintenanceRequest).mockReturnValueOnce(new Promise(resolve => {
      release = () => resolve({
        id: 'request-new', reference: 'MR-000003', status: 'submitted',
        created_at: null, duplicate: false,
      });
    }));
    renderMaintenance();
    await user.click(await screen.findByRole('button', { name: 'Report an issue' }));
    await user.type(screen.getByLabelText('What’s happening?'), 'The heater does not work.');
    const submit = screen.getByRole('button', { name: 'Submit request' });
    await user.click(submit);
    await user.dblClick(submit);
    expect(submitMaintenanceRequest).toHaveBeenCalledTimes(1);
    release();
    expect(await screen.findByTestId('maintenance-success')).toBeInTheDocument();
  });
});

describe('Whole-home tenant request creation', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(listMaintenanceRequests).mockResolvedValue([]);
    vi.mocked(getMaintenanceRequest).mockResolvedValue(null);
    vi.mocked(uploadMaintenanceFile).mockResolvedValue('tenancy-whole/user-1/fixed.png');
    vi.mocked(submitMaintenanceRequest).mockResolvedValue({
      id: 'request-whole', reference: 'MR-000011', status: 'submitted',
      created_at: null, duplicate: false,
    });
  });

  it('submits directly at property scope without requiring a unit', async () => {
    const user = userEvent.setup();
    renderMaintenance({
      role: 'tenant', propertyId: 'property-whole', unitId: null,
      tenancyId: 'tenancy-whole', overview: false, units: [],
    });

    await user.click(await screen.findByTestId('maintenance-new-button'));
    expect(screen.queryByTestId('maintenance-composer-scope')).not.toBeInTheDocument();
    await user.type(screen.getByLabelText('What’s happening?'), 'Whole-home heater is not working.');
    await user.click(screen.getByRole('button', { name: 'Submit request' }));

    await waitFor(() => expect(submitMaintenanceRequest).toHaveBeenCalledTimes(1));
    expect(uploadMaintenanceFile).not.toHaveBeenCalled();
    expect(vi.mocked(submitMaintenanceRequest).mock.calls[0][0]).toMatchObject({
      tenancyId: 'tenancy-whole',
      description: 'Whole-home heater is not working.',
    });
    expect(vi.mocked(submitMaintenanceRequest).mock.calls[0][0]).not.toHaveProperty('unitId');
    expect(submitLandlordMaintenanceRequest).not.toHaveBeenCalled();
  });
});

describe('Landlord property-scoped request creation', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(listMaintenanceRequests).mockResolvedValue([]);
    vi.mocked(getMaintenanceRequest).mockResolvedValue(null);
    vi.mocked(uploadMaintenanceFile).mockImplementation(async (_scope, _user, _file, existingPath) => existingPath!);
    vi.mocked(submitLandlordMaintenanceRequest).mockResolvedValue({
      id: 'request-public', reference: 'MR-000010', status: 'submitted',
      created_at: null, duplicate: false,
    });
  });

  it('requires an explicit location in overview and submits public null scope', async () => {
    const user = userEvent.setup();
    renderMaintenance({
      role: 'landlord', tenancyId: null, propertyId: 'property-a', unitId: null, overview: true,
      units: [{ id: 'unit-a', name: '2B' }],
    });

    await user.click(await screen.findByTestId('maintenance-new-button'));
    expect(screen.queryByTestId('maintenance-new')).not.toBeInTheDocument();
    await user.selectOptions(screen.getByTestId('maintenance-composer-scope'), 'public');
    await user.type(screen.getByLabelText('What’s happening?'), 'Shared lobby light is broken.');
    await user.upload(screen.getByTestId('maintenance-photo-input'), new File(['photo-bytes'], 'lobby.png', { type: 'image/png' }));
    await user.click(screen.getByRole('button', { name: 'Submit request' }));

    await waitFor(() => expect(submitLandlordMaintenanceRequest).toHaveBeenCalledTimes(1));
    const uploadedPath = vi.mocked(uploadMaintenanceFile).mock.calls[0][3];
    expect(uploadedPath).toMatch(/^property-a\/user-1\/[0-9a-f-]+\.png$/);
    expect(vi.mocked(submitLandlordMaintenanceRequest).mock.calls[0][0]).toMatchObject({
      propertyId: 'property-a', unitId: null, description: 'Shared lobby light is broken.',
      attachments: [{ storage_path: uploadedPath, kind: 'photo' }],
    });
    expect(submitMaintenanceRequest).not.toHaveBeenCalled();
  });
});

describe('Maintenance actions and context guards', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(listMaintenanceRequests).mockResolvedValue([listRow()]);
  });

  it('validates the reopen reason before calling the RPC and keeps the same event key on retry', async () => {
    const user = userEvent.setup();
    vi.mocked(getMaintenanceRequest).mockResolvedValue(detail());
    vi.mocked(addMaintenanceEvent).mockRejectedValueOnce(new MaintenanceError('network')).mockResolvedValueOnce({
      id: 'event-reopen', request_id: 'request-1', status: 'reopened', created_at: null, duplicate: false,
    });
    renderMaintenance();
    expect(await screen.findByText('Kitchen leak')).toBeInTheDocument();
    await user.click(await screen.findByRole('button', { name: 'Reopen' }));
    const reason = screen.getByLabelText('Reason for reopening');
    await user.type(reason, 'wet');
    const confirm = screen.getByRole('button', { name: 'Reopen request' });
    expect(confirm).toBeDisabled();
    await user.clear(reason);
    await user.type(reason, 'The leak returned after the repair.');
    expect(confirm).toBeEnabled();
    await user.click(confirm);
    expect(await screen.findByRole('alert')).toHaveTextContent('Connection problem');
    await user.click(screen.getByRole('button', { name: 'Reopen request' }));
    await waitFor(() => expect(addMaintenanceEvent).toHaveBeenCalledTimes(2));
    expect(vi.mocked(addMaintenanceEvent).mock.calls[0][0].clientEventId)
      .toBe(vi.mocked(addMaintenanceEvent).mock.calls[1][0].clientEventId);
    expect(vi.mocked(addMaintenanceEvent).mock.calls[0][0].expectedStatus).toBe('resolved');
  });

  it('allows a landlord with no membership tenancy id to act on the active request', async () => {
    const user = userEvent.setup();
    vi.mocked(listMaintenanceRequests).mockResolvedValue([listRow({ viewer_role: 'landlord', status: 'submitted' })]);
    vi.mocked(getMaintenanceRequest).mockResolvedValue(detail({ viewer_role: 'landlord', status: 'submitted' }));
    vi.mocked(addMaintenanceEvent).mockResolvedValue({
      id: 'event-ack', request_id: 'request-1', status: 'in_progress', created_at: null, duplicate: false,
    });
    renderMaintenance({ role: 'landlord', tenancyId: null });
    await user.click(await screen.findByRole('button', { name: 'Accept & start' }));
    await waitFor(() => expect(addMaintenanceEvent).toHaveBeenCalledWith(expect.objectContaining({
      action: 'acknowledge', expectedStatus: 'submitted',
    })));
  });

  it('lets the landlord cancel with an optional reason and retries the same event key after failure', async () => {
    const user = userEvent.setup();
    const open = listRow({ viewer_role: 'landlord', status: 'in_progress' });
    vi.mocked(listMaintenanceRequests).mockResolvedValue([open]);
    vi.mocked(getMaintenanceRequest).mockResolvedValue(detail({ ...open, can_write: true }));
    vi.mocked(addMaintenanceEvent)
      .mockRejectedValueOnce(new MaintenanceError('network'))
      .mockResolvedValueOnce({ id: 'event-cancel', request_id: 'request-1', status: 'cancelled', created_at: null, duplicate: false });
    renderMaintenance({ role: 'landlord', tenancyId: 'tenancy-a' });
    await user.click(await screen.findByRole('button', { name: 'Cancel request' }));
    expect(screen.getByTestId('maintenance-cancel-form')).toBeInTheDocument();
    const reason = screen.getByLabelText('Reason for cancelling (optional)');
    await user.type(reason, 'Created by mistake');
    await user.click(screen.getByRole('button', { name: 'Confirm cancellation' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('Connection problem');
    expect(reason).toHaveValue('Created by mistake');
    expect(screen.getByTestId('maintenance-cancel-form')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Confirm cancellation' }));
    await waitFor(() => expect(addMaintenanceEvent).toHaveBeenCalledTimes(2));
    const first = vi.mocked(addMaintenanceEvent).mock.calls[0][0];
    const second = vi.mocked(addMaintenanceEvent).mock.calls[1][0];
    expect(first).toMatchObject({ action: 'cancel', body: 'Created by mistake', expectedStatus: 'in_progress' });
    expect(second.clientEventId).toBe(first.clientEventId);
  });

  it('hides cancellation for resolved and closed requests and keeps cancelled history read-only', async () => {
    for (const status of ['resolved', 'closed'] as const) {
      const row = listRow({ id: `request-${status}`, viewer_role: 'landlord', status });
      vi.mocked(listMaintenanceRequests).mockResolvedValueOnce([row]);
      vi.mocked(getMaintenanceRequest).mockResolvedValueOnce(detail({ ...row, can_write: true }));
      const { unmount } = renderMaintenance({ role: 'landlord', tenancyId: 'tenancy-a' });
      expect(await screen.findByText('Kitchen leak')).toBeInTheDocument();
      expect(screen.queryByRole('button', { name: 'Cancel request' })).not.toBeInTheDocument();
      unmount();
    }

    const cancelled = listRow({ viewer_role: 'landlord', status: 'cancelled' });
    vi.mocked(listMaintenanceRequests).mockResolvedValue([cancelled]);
    vi.mocked(getMaintenanceRequest).mockResolvedValue(detail({
      ...cancelled, can_write: true,
      events: [{
        id: 'event-cancelled', actor_id: 'user-1', actor_name: 'Landlord', event_type: 'cancel',
        from_status: 'submitted', to_status: 'cancelled', body: '', created_at: '2026-12-12T10:00:00Z', attachments: [],
      }],
    }));
    renderMaintenance({ role: 'landlord', tenancyId: 'tenancy-a' });
    expect(await screen.findByTestId('maintenance-cancelled-readonly')).toBeInTheDocument();
    expect(screen.getByTestId('maintenance-detail')).toHaveAttribute('data-status', 'cancelled');
    expect(screen.queryByRole('button', { name: 'Cancel request' })).not.toBeInTheDocument();
    expect(screen.queryByLabelText('Comment')).not.toBeInTheDocument();
    expect(screen.getByText('Request cancelled')).toBeInTheDocument();
    expect(within(screen.getByTestId('maintenance-detail')).getByText('Cancelled', { selector: '.badge' })).toBeInTheDocument();
    expect(screen.getByTestId('maintenance-detail').querySelector('[data-event-type="cancel"]')).toBeInTheDocument();
  });

  it('does not let an older unit detail response replace the newly selected unit', async () => {
    let releaseOld!: (value: MaintenanceRequest) => void;
    vi.mocked(getMaintenanceRequest).mockImplementationOnce(() => new Promise(resolve => {
      releaseOld = resolve;
    })).mockResolvedValueOnce(detail({ id: 'request-new-unit', unit_id: 'unit-b', tenancy_id: 'tenancy-b' }));
    const { rerender } = renderMaintenance();
    await screen.findByText('Kitchen leak');
    rerender(<I18nProvider><Maintenance
      session={session} unitId="unit-b" tenancyId="tenancy-b" role="tenant" onOpenMessages={onOpenMessages}
    /></I18nProvider>);
    releaseOld(detail());
    await waitFor(() => expect(getMaintenanceRequest).toHaveBeenLastCalledWith('request-1', {
      unitId: 'unit-b', tenancyId: 'tenancy-b',
    }));
  });
});
