import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { I18nProvider } from '../../lib/i18n';
import { InvitationLandingView } from './InvitationLandingView';
import { acceptInvitation, acceptRentalOffer, declineRentalOffer, previewInvitation, InvitationError } from '../../data/invitations';
import { requestEmailCode, signOut, verifyEmailCode } from '../../data/auth';
import type { Session } from '@supabase/supabase-js';

vi.mock('../../data/invitations', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/invitations')>(),
  previewInvitation: vi.fn(),
  acceptInvitation: vi.fn(),
  acceptRentalOffer: vi.fn(),
  declineRentalOffer: vi.fn(),
}));
vi.mock('../../data/auth', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/auth')>(),
  signOut: vi.fn(),
  requestEmailCode: vi.fn(),
  verifyEmailCode: vi.fn(),
}));

const preview = {
  status: 'pending' as const,
  unit_name: 'Garden ADU',
  property_name: 'Maple House',
  property_city: 'Austin',
  invited_email_hint: 't***@example.com',
  expires_at: '2026-12-31T00:00:00Z',
};
const offerPreview = {
  ...preview,
  property_id: 'property-1', unit_id: 'unit-1', role: 'tenant' as const,
  offer: {
    id: 'offer-1', status: 'sent', version: 1,
    terms: {
      monthly_rent: 2500, currency: 'USD', deposit: 2500,
      starts_on: '2027-01-01', ends_on: '2027-12-31',
      payment_note: 'ACH on the first day.', additional_terms: 'No pets.',
    },
    terms_hash: 'exact-terms-hash',
    rules: {
      rule_version_id: 'rule-1', version: 4, title: 'House rules',
      body: 'No smoking indoors.', change_summary: 'Added smoking rule.', effective_at: null,
    },
    rules_hash: 'exact-rules-hash', requires_rule_confirmation: true,
    expires_at: '2026-12-31T00:00:00Z',
  },
};
const session = { user: { email: 'tenant@example.com' } } as Session;

function renderLanding(loggedIn = false) {
  const onSignIn = vi.fn();
  const onAuthenticated = vi.fn();
  const onAccepted = vi.fn();
  const onGoHome = vi.fn();
  const onTokenChange = vi.fn();
  render(<I18nProvider><InvitationLandingView token="raw-token" session={loggedIn ? session : null} onSignIn={onSignIn} onAuthenticated={onAuthenticated} onAccepted={onAccepted} onGoHome={onGoHome} onTokenChange={onTokenChange} /></I18nProvider>);
  return { onSignIn, onAuthenticated, onAccepted, onGoHome, onTokenChange };
}

const acceptedResult = {
  tenancy_id: 'tenancy-1', membership_id: 'member-1', unit_id: 'unit-1', unit_name: 'Garden ADU',
  property_id: 'property-1', property_name: 'Maple House', role: 'tenant',
};

describe('invitation landing', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(previewInvitation).mockResolvedValue(preview);
    vi.mocked(acceptRentalOffer).mockResolvedValue(acceptedResult);
    vi.mocked(declineRentalOffer).mockResolvedValue();
  });

  it('welcomes a manually entered invitation code without showing an invalid-link error', () => {
    render(<I18nProvider><InvitationLandingView token="" session={null} onSignIn={vi.fn()} onAuthenticated={vi.fn()} onAccepted={vi.fn()} onGoHome={vi.fn()} onTokenChange={vi.fn()} /></I18nProvider>);
    expect(screen.getByRole('heading', { name: 'Already have an invitation?' })).toBeInTheDocument();
    expect(document.querySelector('#invite-code')).toBeInTheDocument();
    expect(screen.queryByRole('heading', { name: 'Invitation not found' })).not.toBeInTheDocument();
    expect(previewInvitation).not.toHaveBeenCalled();
  });

  it('previews only coarse property details and routes anonymous users to sign in', async () => {
    const user = userEvent.setup();
    const { onSignIn } = renderLanding();
    expect(await screen.findByRole('heading', { name: "You're invited to this home" })).toBeInTheDocument();
    expect(screen.getByText('Garden ADU')).toBeInTheDocument();
    expect(screen.getByText(/t\*\*\*@example.com/)).toBeInTheDocument();
    expect(screen.queryByText('tenant@example.com')).not.toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Sign in or create account' }));
    expect(onSignIn).toHaveBeenCalledOnce();
  });

  it('accepts once, refreshes membership through callback and can enter home', async () => {
    const user = userEvent.setup();
    const result = acceptedResult;
    vi.mocked(acceptInvitation).mockResolvedValue(result);
    const { onAccepted, onGoHome } = renderLanding(true);
    await user.click(await screen.findByRole('button', { name: 'Accept invitation' }));
    await waitFor(() => expect(acceptInvitation).toHaveBeenCalledWith('raw-token'));
    expect(onAccepted).toHaveBeenCalledWith(result);
    expect(await screen.findByRole('heading', { name: "You're in" })).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'View my home' }));
    expect(onGoHome).toHaveBeenCalledOnce();
  });

  it('shows email mismatch and offers account switching without accepting', async () => {
    const user = userEvent.setup();
    vi.mocked(acceptInvitation).mockRejectedValue(new InvitationError('mismatch'));
    renderLanding(true);
    await user.click(await screen.findByRole('button', { name: 'Accept invitation' }));
    expect(await screen.findByRole('alert')).toHaveTextContent("The signed-in email doesn't match this invitation.");
    expect(signOut).not.toHaveBeenCalled();
    await user.click(screen.getByRole('button', { name: 'Use another account' }));
    await waitFor(() => expect(signOut).toHaveBeenCalledOnce());
  });

  it('verifies the invited email with a local six-digit code and accepts without a redirect', async () => {
    const user = userEvent.setup();
    const nextSession = { user: { email: 'tenant@example.com' } } as Session;
    vi.mocked(requestEmailCode).mockResolvedValue();
    vi.mocked(verifyEmailCode).mockResolvedValue(nextSession);
    vi.mocked(acceptInvitation).mockResolvedValue(acceptedResult);
    const { onAuthenticated, onAccepted } = renderLanding();

    await user.type(await screen.findByLabelText('Invited email'), 'tenant@example.com');
    await user.click(screen.getByRole('button', { name: 'Email me a verification code' }));
    await waitFor(() => expect(requestEmailCode).toHaveBeenCalledWith('tenant@example.com'));
    expect(requestEmailCode).not.toHaveBeenCalledWith('tenant@example.com', expect.anything());
    const otp = await screen.findByLabelText('Email verification code (not a password)');
    expect(screen.getByText(/it is not a password/)).toBeInTheDocument();
    await user.type(otp, '123456');
    await user.click(screen.getByRole('button', { name: 'Verify & continue' }));

    await waitFor(() => expect(verifyEmailCode).toHaveBeenCalledWith('tenant@example.com', '123456'));
    expect(onAuthenticated).toHaveBeenCalledWith(nextSession);
    expect(acceptInvitation).toHaveBeenCalledWith('raw-token');
    expect(onAccepted).toHaveBeenCalledWith(acceptedResult);
    expect(await screen.findByRole('heading', { name: "You're in" })).toBeInTheDocument();
  });

  it('validates the code and keeps the invitation when verification fails', async () => {
    const user = userEvent.setup();
    vi.mocked(requestEmailCode).mockResolvedValue();
    renderLanding();
    await user.type(await screen.findByLabelText('Invited email'), 'tenant@example.com');
    await user.click(screen.getByRole('button', { name: 'Email me a verification code' }));
    await user.type(await screen.findByLabelText('Email verification code (not a password)'), '12');
    await user.click(screen.getByRole('button', { name: 'Verify & continue' }));
    expect(screen.getByRole('alert')).toHaveTextContent('6-digit code');
    expect(verifyEmailCode).not.toHaveBeenCalled();

    await user.type(screen.getByLabelText('Email verification code (not a password)'), '3456');
    vi.mocked(verifyEmailCode).mockRejectedValueOnce({ status: 400, message: 'invalid otp' });
    await user.click(screen.getByRole('button', { name: 'Verify & continue' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('invalid or expired');
    expect(acceptInvitation).not.toHaveBeenCalled();
  });

  it('allows a mismatched signed-in account to verify the invited email in place', async () => {
    const user = userEvent.setup();
    vi.mocked(acceptInvitation).mockRejectedValueOnce(new InvitationError('mismatch'));
    vi.mocked(requestEmailCode).mockResolvedValue();
    renderLanding(true);
    await user.click(await screen.findByRole('button', { name: 'Accept invitation' }));
    await user.click(await screen.findByRole('button', { name: 'Email me a verification code' }));
    expect(screen.getByRole('heading', { name: 'Verify this email to accept' })).toBeInTheDocument();
    expect(signOut).not.toHaveBeenCalled();
  });

  it('shows offer terms and full rules, then accepts only after confirmation with exact hashes', async () => {
    const user = userEvent.setup();
    vi.mocked(previewInvitation).mockResolvedValue(offerPreview);
    const { onAccepted } = renderLanding(true);

    expect(await screen.findByText('ACH on the first day.')).toBeInTheDocument();
    expect(screen.getByText('No pets.')).toBeInTheDocument();
    expect(screen.getByRole('heading', { name: 'House rules' })).toBeInTheDocument();
    expect(screen.getByText('No smoking indoors.')).toBeInTheDocument();
    expect(screen.getByText('Version 4')).toBeInTheDocument();
    const accept = screen.getByRole('button', { name: 'Accept rental offer' });
    expect(accept).toBeDisabled();
    await user.click(accept);
    expect(acceptRentalOffer).not.toHaveBeenCalled();

    await user.click(screen.getByRole('checkbox', { name: /I have read and agree/ }));
    expect(accept).toBeEnabled();
    await user.click(accept);
    await waitFor(() => expect(acceptRentalOffer).toHaveBeenCalledWith({
      token: 'raw-token', termsHash: 'exact-terms-hash', rulesHash: 'exact-rules-hash', confirmed: true,
    }));
    expect(acceptInvitation).not.toHaveBeenCalled();
    expect(onAccepted).toHaveBeenCalledWith(acceptedResult);
  });

  it('refreshes a changed offer after a terms-hash rejection', async () => {
    const user = userEvent.setup();
    vi.mocked(previewInvitation).mockResolvedValue(offerPreview);
    vi.mocked(acceptRentalOffer).mockRejectedValueOnce(new InvitationError('termsChanged'));
    renderLanding(true);
    await screen.findByText('No smoking indoors.');
    await user.click(screen.getByRole('checkbox', { name: /I have read and agree/ }));
    await user.click(screen.getByRole('button', { name: 'Accept rental offer' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('The rental terms changed');
    await waitFor(() => expect(previewInvitation).toHaveBeenCalledTimes(2));
    expect(screen.getByRole('checkbox')).not.toBeChecked();
  });

  it('requires confirmation before declining and shows the declined state', async () => {
    const user = userEvent.setup();
    vi.mocked(previewInvitation).mockResolvedValue(offerPreview);
    renderLanding(true);
    await screen.findByText('No pets.');
    await user.click(screen.getByRole('button', { name: 'Decline offer' }));
    expect(declineRentalOffer).not.toHaveBeenCalled();
    expect(screen.getByRole('alertdialog')).toHaveTextContent('You cannot undo this action');
    await user.click(screen.getByRole('button', { name: 'Yes, decline offer' }));
    await waitFor(() => expect(declineRentalOffer).toHaveBeenCalledWith('raw-token'));
    expect(await screen.findByRole('heading', { name: 'Rental offer declined' })).toBeInTheDocument();
  });

  it('does not let the email-code acceptance path bypass offer confirmation', async () => {
    const user = userEvent.setup();
    vi.mocked(previewInvitation).mockResolvedValue(offerPreview);
    renderLanding();
    await user.type(await screen.findByLabelText('Invited email'), 'tenant@example.com');
    await user.click(screen.getByRole('button', { name: 'Email me a verification code' }));
    await user.type(await screen.findByLabelText('Email verification code (not a password)'), '123456');
    await user.click(screen.getByRole('button', { name: 'Verify & continue' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('Please confirm that you have read and agree');
    expect(verifyEmailCode).not.toHaveBeenCalled();
    expect(acceptRentalOffer).not.toHaveBeenCalled();
  });

  it.each([
    ['expired', 'Invitation expired', 'Ask your landlord for a new link. No access has been created.'],
    ['revoked', 'Invitation revoked', 'Your landlord cancelled this invitation. Contact them for a new one.'],
    ['accepted', 'Invitation already used', 'This one-time invitation was already accepted. Sign in with the account that accepted it.'],
    ['not_found', 'Invitation not found', 'This link is invalid or incomplete. Ask your landlord for a new invitation.'],
  ] as const)('renders %s terminal state', async (status, title, body) => {
    vi.mocked(previewInvitation).mockResolvedValue({ ...preview, status });
    renderLanding();
    expect(await screen.findByRole('heading', { name: title })).toBeInTheDocument();
    expect(screen.getByText(body)).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Accept invitation' })).not.toBeInTheDocument();
  });
});
