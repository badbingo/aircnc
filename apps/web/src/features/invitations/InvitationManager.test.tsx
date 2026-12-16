import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { I18nProvider } from '../../lib/i18n';
import { InvitationManager } from './InvitationManager';
import { createInvitation, createRentalOffer, endTenancy, listInvitations, listMembers, listTenancies, revokeInvitation } from '../../data/invitations';
import { requestInvitationEmailCode } from '../../data/auth';

vi.mock('../../data/invitations', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/invitations')>(),
  createInvitation: vi.fn(),
  createRentalOffer: vi.fn(),
  listInvitations: vi.fn(),
  listMembers: vi.fn(),
  listTenancies: vi.fn(),
  revokeInvitation: vi.fn(),
  endTenancy: vi.fn(),
}));
vi.mock('../../data/auth', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/auth')>(),
  requestInvitationEmailCode: vi.fn(),
}));

function renderManager() {
  return render(<I18nProvider><InvitationManager propertyId="property-a" unitId="unit-a" tenancyId="tenancy-a" /></I18nProvider>);
}

describe('landlord invitation manager', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(listInvitations).mockResolvedValue([]);
    vi.mocked(listTenancies).mockResolvedValue([{ id: 'tenancy-a', status: 'active', starts_on: null, ends_on: null }]);
    vi.mocked(listMembers).mockResolvedValue([]);
    vi.mocked(requestInvitationEmailCode).mockResolvedValue();
  });

  it('creates a one-time link and only reveals the raw token in that response', async () => {
    const user = userEvent.setup();
    vi.mocked(createInvitation).mockResolvedValue({
      id: 'invite-1', unit_id: 'unit-a', tenancy_id: null, email: 'tenant@example.com', role: 'tenant',
      status: 'pending', expires_at: '2026-12-31T00:00:00Z', accepted_at: null, revoked_at: null,
      created_at: '2026-12-07T00:00:00Z', token: 'raw-secret-token',
    });
    renderManager();
    const email = await screen.findByLabelText('Invited email');
    await user.type(email, 'tenant@example.com');
    await user.click(screen.getByRole('button', { name: 'Send invitation email' }));
    await waitFor(() => expect(createInvitation).toHaveBeenCalledWith({
      propertyId: 'property-a', unitId: 'unit-a', email: 'tenant@example.com', role: 'tenant', expiresInSeconds: 604800, tenancyId: null,
    }));
    const link = await screen.findByLabelText('Copy invite link') as HTMLInputElement;
    expect(link.value).toContain('/invite#token=raw-secret-token');
    expect(link.value).toMatch(/^http:\/\/localhost:3000\//);
    await waitFor(() => expect(requestInvitationEmailCode).toHaveBeenCalledWith(
      'tenant@example.com',
      expect.stringContaining('invite_callback=1&invite_token=raw-secret-token'),
    ));
    expect(await screen.findByText(/email request was accepted/)).toBeInTheDocument();
  });

  it('keeps the created link and offers resend when the email request fails', async () => {
    const user = userEvent.setup();
    vi.mocked(createInvitation).mockResolvedValue({
      id: 'invite-1', unit_id: 'unit-a', tenancy_id: null, email: 'tenant@example.com', role: 'tenant',
      status: 'pending', expires_at: '2026-12-31T00:00:00Z', accepted_at: null, revoked_at: null,
      created_at: '2026-12-07T00:00:00Z', token: 'raw-secret-token',
    });
    vi.mocked(requestInvitationEmailCode).mockRejectedValueOnce({ message: 'smtp unavailable' });
    renderManager();
    await user.type(await screen.findByLabelText('Invited email'), 'tenant@example.com');
    await user.click(screen.getByRole('button', { name: 'Send invitation email' }));

    expect(await screen.findByText(/could not request the email/)).toBeInTheDocument();
    expect((screen.getByLabelText('Copy invite link') as HTMLInputElement).value).toContain('raw-secret-token');
    const resend = screen.getByRole('button', { name: 'Resend invitation email' });
    vi.mocked(requestInvitationEmailCode).mockResolvedValueOnce();
    await user.click(resend);
    expect(await screen.findByText(/email request was accepted/)).toBeInTheDocument();
    expect(requestInvitationEmailCode).toHaveBeenCalledTimes(2);
  });

  it('allows resending after acceptance without duplicating an in-flight request', async () => {
    const user = userEvent.setup();
    vi.mocked(createInvitation).mockResolvedValue({
      id: 'invite-1', unit_id: 'unit-a', tenancy_id: null, email: 'tenant@example.com', role: 'tenant',
      status: 'pending', expires_at: '2026-12-31T00:00:00Z', accepted_at: null, revoked_at: null,
      created_at: '2026-12-07T00:00:00Z', token: 'raw-secret-token',
    });
    let finishFirstRequest: (() => void) | undefined;
    vi.mocked(requestInvitationEmailCode)
      .mockImplementationOnce(() => new Promise<void>(resolve => { finishFirstRequest = resolve; }))
      .mockResolvedValueOnce();
    renderManager();
    await user.type(await screen.findByLabelText('Invited email'), 'tenant@example.com');
    await user.click(screen.getByRole('button', { name: 'Send invitation email' }));
    const sending = await screen.findByRole('button', { name: 'Sending email request…' });
    expect(sending).toBeDisabled();
    await user.click(sending);
    expect(requestInvitationEmailCode).toHaveBeenCalledTimes(1);
    finishFirstRequest?.();
    await screen.findByText(/email request was accepted/);
    expect(screen.getByText(/not delivery confirmation/)).toBeInTheDocument();
    const resend = screen.getByRole('button', { name: 'Resend invitation email' });
    expect(resend).toBeEnabled();
    await user.click(resend);
    await waitFor(() => expect(requestInvitationEmailCode).toHaveBeenCalledTimes(2));
  });

  it('distinguishes rate limiting from other email failures', async () => {
    const user = userEvent.setup();
    vi.mocked(createInvitation).mockResolvedValue({
      id: 'invite-1', unit_id: 'unit-a', tenancy_id: null, email: 'tenant@example.com', role: 'tenant',
      status: 'pending', expires_at: '2026-12-31T00:00:00Z', accepted_at: null, revoked_at: null,
      created_at: '2026-12-07T00:00:00Z', token: 'raw-secret-token',
    });
    vi.mocked(requestInvitationEmailCode).mockRejectedValueOnce({ status: 429 });
    renderManager();
    await user.type(await screen.findByLabelText('Invited email'), 'tenant@example.com');
    await user.click(screen.getByRole('button', { name: 'Send invitation email' }));
    expect(await screen.findByText(/temporarily rate-limited/)).toBeInTheDocument();
    expect(screen.getByLabelText('Copy invite link')).toBeInTheDocument();
  });

  it('revokes only a pending invitation and reloads status', async () => {
    const user = userEvent.setup();
    vi.mocked(listInvitations).mockResolvedValue([{
      id: 'invite-1', unit_id: 'unit-a', tenancy_id: null, email: 'tenant@example.com', role: 'tenant',
      status: 'pending', expires_at: '2099-12-31T00:00:00Z', accepted_at: null, revoked_at: null,
      created_at: '2026-12-07T00:00:00Z',
    }]);
    vi.mocked(revokeInvitation).mockResolvedValue();
    renderManager();
    const revoke = await screen.findByRole('button', { name: 'Revoke' });
    await user.click(revoke);
    await waitFor(() => expect(revokeInvitation).toHaveBeenCalledWith('invite-1'));
  });

  it('ends the tenancy attached to the clicked group when multiple leases are active', async () => {
    const user = userEvent.setup();
    vi.spyOn(window, 'confirm').mockReturnValue(true);
    vi.mocked(listTenancies).mockResolvedValue([
      { id: 'tenancy-a', status: 'active', starts_on: null, ends_on: null },
      { id: 'tenancy-b', status: 'active', starts_on: null, ends_on: null },
    ]);
    vi.mocked(listMembers).mockImplementation(async tenancyIds => (tenancyIds ?? []).map(tenancyId => ({
      id: `member-${tenancyId}`, tenancy_id: tenancyId, user_id: `user-${tenancyId}`,
      role: 'tenant', status: 'active', joined_at: null, removed_at: null,
    })));
    vi.mocked(endTenancy).mockResolvedValue();
    render(<I18nProvider><InvitationManager propertyId="property-a" unitId="unit-a" tenancyId={null} /></I18nProvider>);
    await waitFor(() => expect(document.querySelectorAll('[data-tenancy-id]')).toHaveLength(2));
    const groups = document.querySelectorAll('[data-tenancy-id]');
    const second = groups[1] as HTMLElement;
    await user.click(second.querySelector('button')!);
    await waitFor(() => expect(endTenancy).toHaveBeenCalledWith('tenancy-b'));
  });

  it('creates a formal offer with terms and reuses the raw-token link and email flow', async () => {
    const user = userEvent.setup();
    vi.mocked(createRentalOffer).mockResolvedValue({
      invitation_id: 'invite-1', offer_id: 'offer-1', property_id: 'property-a', unit_id: 'unit-a',
      tenancy_id: null, email: 'tenant@example.com', role: 'tenant', status: 'sent',
      expires_at: '2026-12-31T00:00:00Z', created_at: '2026-12-07T00:00:00Z',
      token: 'offer-secret-token', terms_hash: 'terms-hash', rules_hash: 'rules-hash',
    });
    renderManager();
    await user.click(await screen.findByRole('button', { name: 'Formal rental offer' }));
    await user.type(screen.getByLabelText('Invited email'), 'tenant@example.com');
    await user.type(screen.getByLabelText('Monthly rent'), '2500');
    await user.type(screen.getByLabelText('Deposit'), '2500');
    await user.type(screen.getByLabelText('Lease start'), '2027-01-01');
    await user.type(screen.getByLabelText('Lease end'), '2027-12-31');
    await user.type(screen.getByLabelText('Payment instructions'), 'ACH on the first day.');
    await user.type(screen.getByLabelText('Additional terms'), 'No pets.');
    await user.type(screen.getByLabelText('House-rule title'), 'House rules');
    await user.type(screen.getByLabelText('House-rule body'), 'No smoking indoors.');
    await user.click(screen.getByRole('button', { name: 'Send rental offer' }));

    await waitFor(() => expect(createRentalOffer).toHaveBeenCalledWith(expect.objectContaining({
      propertyId: 'property-a', unitId: 'unit-a', email: 'tenant@example.com',
      terms: expect.objectContaining({ monthly_rent: '2500', currency: 'USD', deposit: '2500', starts_on: '2027-01-01', ends_on: '2027-12-31' }),
      ruleTitle: 'House rules', ruleBody: 'No smoking indoors.', expiresInSeconds: 604800,
    })));
    const link = await screen.findByLabelText('Copy invite link') as HTMLInputElement;
    expect(link.value).toContain('offer-secret-token');
    await waitFor(() => expect(requestInvitationEmailCode).toHaveBeenCalledWith(
      'tenant@example.com', expect.stringContaining('invite_token=offer-secret-token'),
    ));
    expect(createInvitation).not.toHaveBeenCalled();
  });

  it('requires both rule fields when updating rules and does not call the API', async () => {
    const user = userEvent.setup();
    renderManager();
    await user.click(await screen.findByRole('button', { name: 'Formal rental offer' }));
    await user.type(screen.getByLabelText('Invited email'), 'tenant@example.com');
    await user.type(screen.getByLabelText('House-rule title'), 'Only a title');
    await user.click(screen.getByRole('button', { name: 'Send rental offer' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('Enter both the rule title and full body');
    expect(createRentalOffer).not.toHaveBeenCalled();
  });

  it('keeps the standard invitation path unchanged', async () => {
    const user = userEvent.setup();
    vi.mocked(createInvitation).mockResolvedValue({
      id: 'invite-1', unit_id: 'unit-a', tenancy_id: null, email: 'tenant@example.com', role: 'tenant',
      status: 'pending', expires_at: '2026-12-31T00:00:00Z', accepted_at: null, revoked_at: null,
      created_at: '2026-12-07T00:00:00Z', token: 'raw-secret-token',
    });
    renderManager();
    await user.type(await screen.findByLabelText('Invited email'), 'tenant@example.com');
    expect(screen.queryByLabelText('Monthly rent')).not.toBeInTheDocument();
    expect(screen.getByText(/No rent, lease dates, deposit or house-rule acceptance snapshot/)).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Formal rental offer' }));
    expect(screen.getByText(/tenant must review and accept this exact snapshot/)).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Resident access' }));
    await user.click(screen.getByRole('button', { name: 'Send invitation email' }));
    await waitFor(() => expect(createInvitation).toHaveBeenCalledOnce());
    expect(createRentalOffer).not.toHaveBeenCalled();
  });

  it('rejects malformed email before calling the API', async () => {
    const user = userEvent.setup();
    renderManager();
    const email = await screen.findByLabelText('Invited email');
    await user.type(email, 'not-an-email');
    await user.click(screen.getByRole('button', { name: 'Send invitation email' }));
    expect(createInvitation).not.toHaveBeenCalled();
  });
});
