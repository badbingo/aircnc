import { beforeEach, describe, expect, it, vi } from 'vitest';

const { rpc, order, is, eq, select, from } = vi.hoisted(() => {
  const order = vi.fn();
  const is = vi.fn();
  const eq = vi.fn();
  const select = vi.fn();
  const from = vi.fn();
  return { rpc: vi.fn(), order, is, eq, select, from };
});

vi.mock('./supabase', () => ({
  getSupabase: () => ({ rpc, from }),
}));

import {
  acceptRentalOffer,
  createInvitation,
  createRentalOffer,
  createRentalOfferForApplication,
  declineRentalOffer,
  listInvitations,
  listTenancies,
  previewInvitationDetails,
} from './invitations';

describe('invitation property scope', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    order.mockResolvedValue({ data: [], error: null });
    is.mockReturnValue({ order });
    eq.mockImplementation(() => ({ eq, is, order }));
    select.mockReturnValue({ eq });
    from.mockReturnValue({ select });
  });

  it('uses IS NULL for property/public invitations and eq for a real unit', async () => {
    await listInvitations('property-a', null);
    expect(from).toHaveBeenCalledWith('invitations');
    expect(eq).toHaveBeenCalledWith('property_id', 'property-a');
    expect(is).toHaveBeenCalledWith('unit_id', null);

    await listInvitations('property-a', 'unit-a');
    expect(eq).toHaveBeenLastCalledWith('unit_id', 'unit-a');
    expect(is).toHaveBeenCalledTimes(1);
  });

  it('uses the same null semantics for active tenancies', async () => {
    await listTenancies('property-a', null);
    expect(from).toHaveBeenCalledWith('tenancies');
    expect(eq).toHaveBeenCalledWith('property_id', 'property-a');
    expect(is).toHaveBeenCalledWith('unit_id', null);

    await listTenancies('property-a', 'unit-a');
    expect(eq).toHaveBeenLastCalledWith('unit_id', 'unit-a');
  });

  it('creates a whole-home invitation with explicit property and null unit', async () => {
    rpc.mockResolvedValueOnce({ data: [{ id: 'invite-1', token: 'raw-token' }], error: null });
    await createInvitation({
      propertyId: 'property-a', unitId: null, email: 'resident@example.com',
      role: 'tenant', expiresInSeconds: 604800,
    });
    expect(rpc).toHaveBeenCalledWith('create_unit_invitation', {
      p_property_id: 'property-a',
      p_unit_id: null,
      p_email: 'resident@example.com',
      p_role: 'tenant',
      p_expires_in_seconds: 604800,
      p_tenancy_id: null,
    });
  });
});

describe('rental offer data API', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('sends commercial terms and optional rule update to send_rental_offer', async () => {
    rpc.mockResolvedValueOnce({ data: [{ token: 'offer-token', offer_id: 'offer-1' }], error: null });
    await createRentalOffer({
      propertyId: 'property-a', unitId: 'unit-a', email: 'tenant@example.com',
      terms: { monthly_rent: '2500', currency: 'USD', deposit: '2500', starts_on: '2027-01-01' },
      ruleTitle: 'House rules', ruleBody: 'No smoking.', ruleChangeSummary: 'Initial version',
      expiresInSeconds: 604800, role: 'tenant',
    });
    expect(rpc).toHaveBeenCalledWith('send_rental_offer', {
      p_property_id: 'property-a', p_unit_id: 'unit-a', p_email: 'tenant@example.com',
      p_terms: { monthly_rent: '2500', currency: 'USD', deposit: '2500', starts_on: '2027-01-01' },
      p_rule_version_id: null, p_rule_title: 'House rules', p_rule_body: 'No smoking.',
      p_rule_change_summary: 'Initial version', p_expires_in_seconds: 604800,
      p_role: 'tenant', p_tenancy_id: null,
    });
  });

  it('creates an application offer with exact RPC defaults and preserves response snapshot', async () => {
    rpc.mockResolvedValueOnce({ data: [{
      invitation_id: 'invitation-1', offer_id: 'offer-1', application_id: 'application-1', listing_id: 'listing-1',
      property_id: 'property-1', unit_id: 'unit-1', tenancy_id: null, email: 'applicant@example.com',
      role: 'tenant', status: 'sent', expires_at: '2027-01-01T00:00:00Z', created_at: '2026-12-16T00:00:00Z',
      token: 'raw-offer-token', terms_hash: 'terms-snapshot', rules_hash: 'rules-snapshot',
    }], error: null });
    const result = await createRentalOfferForApplication({
      applicationId: 'application-1',
      terms: { monthly_rent: 1800, currency: 'USD', deposit: null, starts_on: '2027-01-01' },
      ruleTitle: 'Rules', ruleBody: 'Body', ruleChangeSummary: 'Update',
    });
    expect(rpc).toHaveBeenCalledWith('create_rental_offer_for_application', {
      p_application_id: 'application-1',
      p_terms: { monthly_rent: 1800, currency: 'USD', deposit: null, starts_on: '2027-01-01' },
      p_rule_version_id: null, p_rule_title: 'Rules', p_rule_body: 'Body', p_rule_change_summary: 'Update',
      p_expires_in_seconds: 604800, p_role: 'tenant', p_tenancy_id: null,
    });
    expect(result).toMatchObject({ token: 'raw-offer-token', application_id: 'application-1', terms_hash: 'terms-snapshot', rules_hash: 'rules-snapshot' });
  });

  it('uses null rule fields for current rules and maps application offer server errors', async () => {
    rpc.mockResolvedValueOnce({ data: [{ token: 'token', application_id: 'application-1' }], error: null });
    await createRentalOfferForApplication({ applicationId: 'application-1', terms: { monthly_rent: 1800 }, ruleChangeSummary: '  ' });
    expect(rpc).toHaveBeenLastCalledWith('create_rental_offer_for_application', expect.objectContaining({
      p_rule_title: null, p_rule_body: null, p_rule_change_summary: '', p_role: 'tenant',
    }));
    rpc.mockResolvedValueOnce({ data: null, error: { message: 'rental offer requires current house rules' } });
    await expect(createRentalOfferForApplication({ applicationId: 'application-1', terms: {} }))
      .rejects.toMatchObject({ code: 'rulesRequired' });
    rpc.mockResolvedValueOnce({ data: null, error: { message: 'applicant_email_unavailable' } });
    await expect(createRentalOfferForApplication({ applicationId: 'application-1', terms: {} }))
      .rejects.toMatchObject({ code: 'applicantEmailUnavailable' });
  });

  it('normalizes the jsonb preview object and numeric terms', async () => {
    rpc.mockResolvedValueOnce({ data: {
      status: 'pending', unit_name: 'Unit A', property_name: 'Home', property_city: 'Austin',
      invited_email_hint: 't***@example.com', expires_at: '2027-01-01T00:00:00Z',
      property_id: 'property-a', unit_id: 'unit-a', role: 'tenant',
      offer: {
        id: 'offer-1', status: 'sent', version: 2,
        terms: { monthly_rent: '2500.50', currency: 'USD', deposit: null },
        terms_hash: 'terms-hash', rules_hash: 'rules-hash', requires_rule_confirmation: true,
        rules: { rule_version_id: 'rule-1', version: 3, title: 'Rules', body: 'Body' },
      },
    }, error: null });
    const preview = await previewInvitationDetails('token');
    expect(rpc).toHaveBeenCalledWith('preview_invitation_details', { p_token: 'token' });
    expect(preview.offer?.terms.monthly_rent).toBe(2500.5);
    expect(preview.offer?.terms.deposit).toBeNull();
    expect(preview.offer?.rules?.version).toBe(3);
  });

  it('falls back to the legacy preview with offer null when the new function is absent', async () => {
    rpc.mockResolvedValueOnce({ data: null, error: { code: '42883', message: 'function preview_invitation_details does not exist' } });
    rpc.mockResolvedValueOnce({ data: [{ status: 'pending', unit_name: 'Unit A' }], error: null });
    const preview = await previewInvitationDetails('old-token');
    expect(rpc).toHaveBeenNthCalledWith(2, 'preview_unit_invitation', { p_token: 'old-token' });
    expect(preview.offer).toBeNull();
    expect(preview.unit_name).toBe('Unit A');
  });

  it('passes exact hashes and explicit confirmation to acceptance and declines by token', async () => {
    rpc.mockResolvedValueOnce({ data: [{ tenancy_id: 'tenancy-1' }], error: null });
    await acceptRentalOffer({ token: 'token', termsHash: 'terms-hash', rulesHash: 'rules-hash', confirmed: true });
    expect(rpc).toHaveBeenCalledWith('accept_rental_offer', {
      p_token: 'token', p_terms_hash: 'terms-hash', p_rules_hash: 'rules-hash', p_confirmed: true,
    });
    rpc.mockResolvedValueOnce({ data: null, error: null });
    await declineRentalOffer('token');
    expect(rpc).toHaveBeenLastCalledWith('decline_rental_offer', { p_token: 'token' });
  });

  it.each([
    ['rental_offer_confirmation_required', 'confirmationRequired'],
    ['rental_offer_terms_changed', 'termsChanged'],
    ['rental_offer_rules_changed', 'rulesChanged'],
    ['rental_offer_not_pending', 'notPending'],
    ['active_tenancy_already_exists', 'activeTenancyExists'],
  ])('maps %s to %s', async (message, code) => {
    rpc.mockResolvedValueOnce({ data: null, error: { message } });
    await expect(acceptRentalOffer({ token: 'token', termsHash: 'hash', confirmed: true }))
      .rejects.toMatchObject({ code });
  });
});
