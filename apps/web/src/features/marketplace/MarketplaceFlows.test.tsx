import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Session } from '@supabase/supabase-js';
import { I18nProvider } from '../../lib/i18n';
import {
  getApplicationDisclosure,
  getApplicationFormForListing,
  getApplicationReview,
  listApplicationMessages,
  listApplicationStatusEvents,
  listListingApplications,
  listListingMetrics,
  listManagedListings,
  listMyApplications,
  listMarketInquiries,
  getMarketInquiry,
  listMarketInquiryMessages,
  startMarketInquiry,
  sendMarketInquiryMessage,
  closeMarketInquiry,
  markMarketInquiryRead,
  searchMarketplace,
  submitApplication,
  transitionApplication,
  MarketplaceError,
  type MarketInquirySummary,
  type MarketInquiryMessage,
  type ApplicationRecord,
  type ApplicationForm,
  type ListingRecord,
  type MarketListing,
} from '../../data/marketplace';
import { ApplicationFormPanel, ApplicantApplicationDetail } from './ApplicationFlow';
import { DisclosurePanel, AnswerList } from './marketplaceUi';
import { LandlordWorkspace } from './LandlordWorkspace';
import { MarketPage } from './MarketPage';
import { ListingInquiryPanel, MyInquiries, LandlordInquiries } from './MarketInquiries';

vi.mock('../../data/marketplace', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/marketplace')>(),
  searchMarketplace: vi.fn(),
  getMarketplaceListing: vi.fn(),
  recordMarketplaceEvent: vi.fn().mockResolvedValue(undefined),
  listMyApplications: vi.fn(),
  getApplicationFormForListing: vi.fn(),
  submitApplication: vi.fn(),
  transitionApplication: vi.fn(),
  listApplicationStatusEvents: vi.fn(),
  listApplicationMessages: vi.fn(),
  getApplicationDisclosure: vi.fn(),
  shareApplicationDisclosure: vi.fn(),
  withdrawApplicationDisclosure: vi.fn(),
  listManagedListings: vi.fn(),
  listListingApplications: vi.fn(),
  listListingMetrics: vi.fn(),
  getApplicationReview: vi.fn(),
  upsertApplicationReview: vi.fn(),
  createInvitationForApplication: vi.fn(),
  listMarketInquiries: vi.fn(),
  getMarketInquiry: vi.fn(),
  listMarketInquiryMessages: vi.fn(),
  startMarketInquiry: vi.fn(),
  sendMarketInquiryMessage: vi.fn(),
  closeMarketInquiry: vi.fn(),
  markMarketInquiryRead: vi.fn(),
}));
import { createInvitationForApplication } from '../../data/marketplace';
import { createRentalOfferForApplication, InvitationError } from '../../data/invitations';

vi.mock('../../data/invitations', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/invitations')>(),
  createRentalOfferForApplication: vi.fn(),
}));

const LISTING_ID = '11111111-1111-4111-8111-111111111111';
const APPLICATION_ID = '44444444-4444-4444-8444-444444444444';
const APPLICANT_ID = '55555555-5555-4555-8555-555555555555';
const LANDLORD_ID = '88888888-8888-4888-8888-888888888888';
const INQUIRY_ID = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';
const INQUIRY_MESSAGE_ID = 'ffffffff-ffff-4fff-8fff-ffffffffffff';
const session = { user: { id: APPLICANT_ID, email: 'applicant@example.com' } } as Session;
const landlordSession = { user: { id: LANDLORD_ID, email: 'owner@example.com' } } as Session;

const form: ApplicationForm = {
  form_id: 'form-1', version_id: '33333333-3333-4333-8333-333333333333', version: 1,
  fields: [
    { key: 'full_name', label: 'Full name', type: 'text', required: true, options: [], order: 1 },
    { key: 'pets', label: 'Pets', type: 'select', required: true, options: ['none', 'cat'], order: 2 },
  ],
};

function application(overrides: Partial<ApplicationRecord> = {}): ApplicationRecord {
  return {
    id: APPLICATION_ID, listing_id: LISTING_ID, applicant_id: APPLICANT_ID,
    form_version_id: form.version_id, form_snapshot: form as unknown as Record<string, unknown>,
    answers: { full_name: 'Alice Applicant', pets: 'cat', private_note: 'do not expose publicly' },
    client_submission_id: '66666666-6666-4666-8666-666666666666',
    status: 'new', submitted_at: '2026-12-08T01:00:00Z', last_status_at: '2026-12-08T01:00:00Z',
    created_at: '2026-12-08T01:00:00Z', updated_at: '2026-12-08T01:00:00Z', ...overrides,
  };
}

function managedListing(): ListingRecord {
  return {
    id: LISTING_ID, property_id: 'p1', unit_id: 'u1', status: 'published', title: 'Sunny ADU',
    description: '', area_summary: 'Austin', rent_amount: 1800, rent_currency: 'USD',
    rental_type: 'entire_unit', property_type: 'adu', bedrooms: 1, bathrooms: 1, square_feet: 650,
    available_from: null, highlights: [], pets_allowed: false, revision: 1, published_version: 1,
    application_form_id: null, published_at: null, last_published_at: null, paused_at: null,
    rented_at: null, closed_at: null, created_at: '2026-12-01T00:00:00Z', updated_at: '2026-12-01T00:00:00Z',
  };
}

function listing(overrides: Partial<MarketListing> = {}): MarketListing {
  return {
    id: LISTING_ID, title: 'Sunny ADU', description: 'A public home', area_summary: 'Austin, TX',
    rent_amount: 1800, rent_currency: 'USD', rental_type: 'entire_unit', property_type: 'adu',
    bedrooms: 1, bathrooms: 1, square_feet: 650, available_from: '2027-01-01', highlights: [],
    pets_allowed: true, published_version: 1, published_at: null, last_published_at: null,
    updated_at: null, cover_photo: null, photos: [], ...overrides,
  };
}

function inquiry(overrides: Partial<MarketInquirySummary> = {}): MarketInquirySummary {
  return {
    id: INQUIRY_ID, listing_id: LISTING_ID, listing_title: 'Sunny ADU', area_summary: 'Austin, TX',
    status: 'waiting_landlord', last_message_at: '2026-12-16T01:00:00Z',
    created_at: '2026-12-16T00:00:00Z', updated_at: '2026-12-16T01:00:00Z', closed_at: null,
    viewer_role: 'applicant', unread_count: 1, last_message_body: 'Is it available?', ...overrides,
  };
}

function inquiryMessage(overrides: Partial<MarketInquiryMessage> = {}): MarketInquiryMessage {
  return {
    id: INQUIRY_MESSAGE_ID, inquiry_id: INQUIRY_ID, sender_id: APPLICANT_ID,
    sender_role: 'applicant', mine: true, body: 'Is it available?',
    created_at: '2026-12-16T01:00:00Z', ...overrides,
  };
}

function renderWithI18n(ui: React.ReactNode) {
  return render(<I18nProvider>{ui}</I18nProvider>);
}

beforeEach(() => {
  localStorage.setItem('aircnc.language', 'en');
  vi.clearAllMocks();
  vi.mocked(listApplicationMessages).mockResolvedValue([]);
  vi.mocked(listApplicationStatusEvents).mockResolvedValue([]);
  vi.mocked(getApplicationDisclosure).mockResolvedValue(null);
  vi.mocked(listMarketInquiries).mockResolvedValue([]);
  vi.mocked(getMarketInquiry).mockImplementation(async id => inquiry({ id }));
  vi.mocked(listMarketInquiryMessages).mockResolvedValue([]);
  vi.mocked(markMarketInquiryRead).mockResolvedValue(undefined);
  vi.mocked(closeMarketInquiry).mockImplementation(async id => inquiry({ id, status: 'closed' }));
});

afterEach(() => { cleanup(); });

describe('application submission UI', () => {
  it('validates required answers and submits once for repeated clicks with stable client id', async () => {
    const user = userEvent.setup();
    let resolveSubmit!: (row: ApplicationRecord) => void;
    vi.mocked(getApplicationFormForListing).mockResolvedValue(form);
    vi.mocked(submitApplication).mockImplementation(() => new Promise(resolve => { resolveSubmit = resolve; }));
    renderWithI18n(<ApplicationFormPanel session={session} listingId={LISTING_ID} />);

    await screen.findByLabelText('Full name');
    await user.click(screen.getByRole('button', { name: 'Submit application' }));
    expect(await screen.findAllByText('Please complete this required field.')).toHaveLength(2);
    expect(submitApplication).not.toHaveBeenCalled();

    await user.type(screen.getByLabelText('Full name'), 'Alice');
    await user.selectOptions(screen.getByLabelText('Pets'), 'cat');
    const submit = screen.getByRole('button', { name: 'Submit application' });
    await user.click(submit);
    await waitFor(() => expect(submitApplication).toHaveBeenCalledTimes(1));
    await user.click(submit);
    expect(submitApplication).toHaveBeenCalledTimes(1);
    const firstInput = vi.mocked(submitApplication).mock.calls[0][0];
    expect(firstInput.clientSubmissionId).toMatch(/^[0-9a-f-]{36}$/);
    expect(firstInput.answers).toEqual({ full_name: 'Alice', pets: 'cat' });

    resolveSubmit(application());
    expect(await screen.findByTestId('applicant-application')).toBeInTheDocument();
    expect(screen.getByText('Application submitted')).toBeInTheDocument();
  });

  it('registers browser unload protection while answers are unsaved and releases after submit', async () => {
    const user = userEvent.setup();
    vi.mocked(getApplicationFormForListing).mockResolvedValue(form);
    vi.mocked(submitApplication).mockResolvedValue(application());
    renderWithI18n(<ApplicationFormPanel session={session} listingId={LISTING_ID} />);
    const name = await screen.findByLabelText('Full name');
    const beforeUnload = vi.fn();
    window.addEventListener('beforeunload', beforeUnload);
    await user.type(name, 'Alice');
    await user.selectOptions(screen.getByLabelText('Pets'), 'cat');
    const unloadEvent = new Event('beforeunload', { cancelable: true });
    window.dispatchEvent(unloadEvent);
    expect(unloadEvent.defaultPrevented).toBe(true);
    await user.click(screen.getByRole('button', { name: 'Submit application' }));
    expect(await screen.findByTestId('applicant-application')).toBeInTheDocument();
    const submittedUnloadEvent = new Event('beforeunload', { cancelable: true });
    window.dispatchEvent(submittedUnloadEvent);
    expect(submittedUnloadEvent.defaultPrevented).toBe(false);
    window.removeEventListener('beforeunload', beforeUnload);
  });

  it('does not fetch or resubmit the form when an existing application is supplied', async () => {
    renderWithI18n(<ApplicationFormPanel session={session} listingId={LISTING_ID} existing={application()} />);
    expect(await screen.findByTestId('applicant-application')).toBeInTheDocument();
    expect(getApplicationFormForListing).not.toHaveBeenCalled();
    expect(submitApplication).not.toHaveBeenCalled();
    expect(screen.getByRole('button', { name: 'Withdraw application' })).toBeInTheDocument();
  });

  it('routes anonymous users to sign in and does not show answer fields', async () => {
    vi.mocked(getApplicationFormForListing).mockResolvedValue(form);
    const onSignIn = vi.fn();
    renderWithI18n(<ApplicationFormPanel session={null} listingId={LISTING_ID} onSignIn={onSignIn} />);
    const button = await screen.findByRole('button', { name: 'Sign in to apply' });
    await userEvent.click(button);
    expect(onSignIn).toHaveBeenCalledOnce();
    expect(screen.queryByLabelText('Full name')).not.toBeInTheDocument();
    expect(submitApplication).not.toHaveBeenCalled();
  });
});

describe('private answers and disclosure rendering', () => {
  it('renders labeled snapshot answers without any public-listing applicant fields', () => {
    renderWithI18n(<AnswerList answers={{ full_name: 'Alice', income: 5000 }} snapshot={form as unknown as Record<string, unknown>} />);
    expect(screen.getByText('Full name')).toBeInTheDocument();
    expect(screen.getByText('Alice')).toBeInTheDocument();
    expect(screen.getByText('5000')).toBeInTheDocument();
  });

  it('landlord view shows only email when address and phone are present but not disclosed', async () => {
    vi.mocked(getApplicationDisclosure).mockResolvedValue({
      application_id: APPLICATION_ID, applicant_id: APPLICANT_ID, disclosed_fields: ['email'],
      address_line1: '123 Secret Street', address_line2: null, city: 'Austin', state: 'TX', postal_code: '78701',
      country: 'US', phone: '555-0100', email: 'alice@example.com', disclosed_at: '2026-12-08T00:00:00Z',
      withdrawn_at: null, updated_at: '2026-12-08T00:00:00Z',
    });
    renderWithI18n(<DisclosurePanel applicationId={APPLICATION_ID} role="landlord" status="new" />);
    expect(await screen.findByText('alice@example.com')).toBeInTheDocument();
    expect(screen.queryByText('123 Secret Street')).not.toBeInTheDocument();
    expect(screen.queryByText('555-0100')).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Share selected fields' })).not.toBeInTheDocument();
  });

  it('withdrawn disclosure renders no private values', async () => {
    vi.mocked(getApplicationDisclosure).mockResolvedValue({
      application_id: APPLICATION_ID, applicant_id: APPLICANT_ID, disclosed_fields: ['address', 'phone', 'email'],
      address_line1: '123 Secret Street', address_line2: null, city: 'Austin', state: 'TX', postal_code: '78701',
      country: 'US', phone: '555-0100', email: 'alice@example.com', disclosed_at: '2026-12-08T00:00:00Z',
      withdrawn_at: '2026-12-09T00:00:00Z', updated_at: '2026-12-09T00:00:00Z',
    });
    renderWithI18n(<DisclosurePanel applicationId={APPLICATION_ID} role="landlord" status="withdrawn" />);
    expect(await screen.findByText('No active disclosure for this application.')).toBeInTheDocument();
    expect(screen.queryByText(/123 Secret Street/)).not.toBeInTheDocument();
    expect(screen.queryByText('555-0100')).not.toBeInTheDocument();
    expect(screen.queryByText('alice@example.com')).not.toBeInTheDocument();
  });
});

describe('applicant and landlord role views', () => {
  it('applicant can withdraw but has no landlord assessment or status-transition buttons', async () => {
    vi.mocked(transitionApplication).mockResolvedValue(application({ status: 'withdrawn' }));
    const user = userEvent.setup();
    vi.spyOn(window, 'confirm').mockReturnValue(true);
    renderWithI18n(<ApplicantApplicationDetail initialApplication={application()} />);
    expect(screen.queryByText('Private landlord review')).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Shortlisted' })).not.toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Withdraw application' }));
    await waitFor(() => expect(transitionApplication).toHaveBeenCalledWith(APPLICATION_ID, 'withdrawn'));
    expect(await screen.findByText('Application withdrawn')).toBeInTheDocument();
    expect(screen.getByText('Application closed. Unused invitations and rental offers were revoked; accepted offers and tenancy records were not changed.')).toBeInTheDocument();
  });

  it('accepted applicant sees a successful terminal state without withdrawal or closed-message handling', async () => {
    renderWithI18n(<ApplicantApplicationDetail initialApplication={application({ status: 'accepted' })} />);

    expect(await screen.findByRole('heading', { name: 'Accepted' })).toBeInTheDocument();
    expect(screen.getByText('Accepted by the system after the rental offer is accepted.')).toBeInTheDocument();
    expect(document.querySelector('.badge--success')).toHaveTextContent('Accepted');
    expect(screen.queryByRole('button', { name: 'Withdraw application' })).not.toBeInTheDocument();
    expect(screen.queryByText('Messaging is closed for rejected or withdrawn applications.')).not.toBeInTheDocument();
    expect(screen.getByPlaceholderText('Write a message to the landlord…')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Send message' })).toBeInTheDocument();
    expect(await screen.findByRole('checkbox', { name: 'Email' })).toBeEnabled();
    expect(transitionApplication).not.toHaveBeenCalled();
  });

  it('does not refresh applications or metrics after switching to landlord inquiries', async () => {
    const user = userEvent.setup();
    vi.mocked(listManagedListings).mockResolvedValue([managedListing()]);
    vi.mocked(listListingApplications).mockResolvedValue([]);
    vi.mocked(listListingMetrics).mockResolvedValue({ impressions: 0, detail_views: 0, applications: 0, shortlisted: 0, accepted: 0, invitations: 0 });
    vi.mocked(listMarketInquiries).mockResolvedValue([]);
    renderWithI18n(<LandlordWorkspace session={landlordSession} />);
    await waitFor(() => expect(listListingApplications).toHaveBeenCalledTimes(1));
    vi.mocked(listListingApplications).mockClear();
    vi.mocked(listListingMetrics).mockClear();

    await user.click(screen.getByTestId('landlord-inquiries-tab'));
    expect(await screen.findByTestId('landlord-inquiries')).toBeInTheDocument();
    await waitFor(() => expect(listMarketInquiries).toHaveBeenCalledWith('landlord'));
    await user.click(screen.getByTestId('landlord-workspace-reload'));
    await waitFor(() => expect(listManagedListings).toHaveBeenCalledTimes(2));
    expect(listListingApplications).not.toHaveBeenCalled();
    expect(listListingMetrics).not.toHaveBeenCalled();
    expect(getApplicationReview).not.toHaveBeenCalled();
  });

  it('landlord sees answers/review/disclosure and valid transitions, but never applicant withdraw control', async () => {
    const user = userEvent.setup();
    vi.mocked(listManagedListings).mockResolvedValue([managedListing()]);
    vi.mocked(listListingApplications).mockResolvedValue([application()]);
    vi.mocked(listListingMetrics).mockResolvedValue({ impressions: 4, detail_views: 3, applications: 1, shortlisted: 0, accepted: 0, invitations: 0 });
    vi.mocked(getApplicationReview).mockResolvedValue(null);
    vi.mocked(transitionApplication).mockResolvedValue(application({ status: 'reviewing' }));
    renderWithI18n(<LandlordWorkspace session={landlordSession} />);

    expect(await screen.findByText('Alice Applicant')).toBeInTheDocument();
    expect(screen.getByText('Private landlord review')).toBeInTheDocument();
    expect(screen.getByText('do not expose publicly')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Shortlisted' })).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Withdraw application' })).not.toBeInTheDocument();
    expect(screen.getByRole('heading', { name: 'Create linked invitation' })).toBeInTheDocument();

    await user.click(screen.getByRole('button', { name: 'Reviewing' }));
    await waitFor(() => expect(transitionApplication).toHaveBeenCalledWith(APPLICATION_ID, 'reviewing'));
  });

  it('creates a linked one-time invitation only for an eligible application', async () => {
    const user = userEvent.setup();
    vi.mocked(listManagedListings).mockResolvedValue([managedListing()]);
    vi.mocked(listListingApplications).mockResolvedValue([application({ status: 'shortlisted' })]);
    vi.mocked(listListingMetrics).mockResolvedValue({ impressions: 0, detail_views: 0, applications: 1, shortlisted: 1, accepted: 0, invitations: 0 });
    vi.mocked(getApplicationReview).mockResolvedValue(null);
    vi.mocked(createInvitationForApplication).mockResolvedValue({
      id: '77777777-7777-4777-8777-777777777777', unit_id: 'u1', tenancy_id: null,
      application_id: APPLICATION_ID, listing_id: LISTING_ID, email: 'applicant@example.com',
      role: 'tenant', status: 'pending', expires_at: '2027-01-01T00:00:00Z',
      created_at: '2026-12-08T00:00:00Z', token: 'fixture-invitation-token',
    });
    renderWithI18n(<LandlordWorkspace session={landlordSession} />);

    const email = await screen.findByLabelText('Applicant email for invitation');
    await user.type(email, 'applicant@example.com');
    await user.click(screen.getByRole('button', { name: 'Create linked invitation' }));
    await waitFor(() => expect(createInvitationForApplication).toHaveBeenCalledWith({
      applicationId: APPLICATION_ID, email: 'applicant@example.com', role: 'tenant',
    }));
    const invitationLink = await screen.findByLabelText('One-time invitation link') as HTMLInputElement;
    expect(invitationLink.value).toContain('#/invite?token=fixture-invitation-token');
    expect(screen.getByText(/no tenancy exists until the invitation is accepted/)).toBeInTheDocument();
  });

  it('creates a tenant offer without an email field, shows link and hashes, then refreshes applications', async () => {
    const user = userEvent.setup();
    vi.mocked(listManagedListings).mockResolvedValue([managedListing()]);
    vi.mocked(listListingApplications)
      .mockResolvedValueOnce([application()])
      .mockResolvedValueOnce([application({ status: 'shortlisted', last_status_at: '2026-12-16T01:00:00Z' })]);
    vi.mocked(listListingMetrics).mockResolvedValue({ impressions: 0, detail_views: 0, applications: 1, shortlisted: 0, accepted: 0, invitations: 0 });
    vi.mocked(getApplicationReview).mockResolvedValue(null);
    vi.mocked(createRentalOfferForApplication).mockResolvedValue({
      invitation_id: 'invitation-1', offer_id: 'offer-1', application_id: APPLICATION_ID, listing_id: LISTING_ID,
      property_id: 'p1', unit_id: 'u1', tenancy_id: null, email: 'applicant@example.com', role: 'tenant',
      status: 'sent', expires_at: '2027-01-01T00:00:00Z', created_at: '2026-12-16T00:00:00Z',
      token: 'application-offer-token', terms_hash: 'terms-snapshot-hash', rules_hash: 'rules-snapshot-hash',
    });
    renderWithI18n(<LandlordWorkspace session={landlordSession} />);

    const rent = await screen.findByLabelText('Monthly rent') as HTMLInputElement;
    expect(rent.value).toBe('1800');
    expect(screen.getByLabelText('Currency')).toHaveValue('USD');
    expect(screen.queryByLabelText('Applicant email for invitation')).toBeInTheDocument();
    await user.type(screen.getByLabelText('Deposit'), '1800');
    await user.type(screen.getByLabelText('Lease start date'), '2027-01-01');
    await user.type(screen.getByLabelText('Lease end date'), '2027-12-31');
    await user.type(screen.getByLabelText('Payment instructions'), 'ACH on day one');
    await user.type(screen.getByLabelText('Additional terms'), 'No pets');
    await user.click(screen.getByRole('button', { name: 'Create formal offer' }));

    await waitFor(() => expect(createRentalOfferForApplication).toHaveBeenCalledWith({
      applicationId: APPLICATION_ID,
      terms: expect.objectContaining({
        monthly_rent: '1800', currency: 'USD', deposit: '1800', starts_on: '2027-01-01', ends_on: '2027-12-31',
        payment_note: 'ACH on day one', additional_terms: 'No pets',
      }),
      ruleTitle: null, ruleBody: null, ruleChangeSummary: '',
      expiresInSeconds: 604800, role: 'tenant', tenancyId: null,
    }));
    const link = await screen.findByLabelText('One-time invitation link') as HTMLInputElement;
    expect(link.value).toContain('application-offer-token');
    expect(screen.getByText('terms-snapshot-hash')).toBeInTheDocument();
    expect(screen.getByText('rules-snapshot-hash')).toBeInTheDocument();
    expect(screen.getByText(/No email was sent by this action/)).toBeInTheDocument();
    await waitFor(() => expect(listListingApplications).toHaveBeenCalledTimes(2));
    await waitFor(() => expect(listApplicationStatusEvents).toHaveBeenCalledTimes(2));
    expect(createInvitationForApplication).not.toHaveBeenCalled();
  });

  it('shows server rule errors for an offer and preserves the legacy invitation action', async () => {
    const user = userEvent.setup();
    vi.mocked(listManagedListings).mockResolvedValue([managedListing()]);
    vi.mocked(listListingApplications).mockResolvedValue([application({ status: 'shortlisted' })]);
    vi.mocked(listListingMetrics).mockResolvedValue({ impressions: 0, detail_views: 0, applications: 1, shortlisted: 1, accepted: 0, invitations: 0 });
    vi.mocked(getApplicationReview).mockResolvedValue(null);
    vi.mocked(createRentalOfferForApplication).mockRejectedValue(new InvitationError('rulesRequired'));
    vi.mocked(createInvitationForApplication).mockResolvedValue({
      id: 'legacy-invitation', unit_id: 'u1', tenancy_id: null, application_id: APPLICATION_ID,
      listing_id: LISTING_ID, email: 'applicant@example.com', role: 'tenant', status: 'pending',
      expires_at: '2027-01-01T00:00:00Z', created_at: '2026-12-08T00:00:00Z', token: 'legacy-token',
    });
    renderWithI18n(<LandlordWorkspace session={landlordSession} />);

    await user.click(await screen.findByRole('button', { name: 'Create formal offer' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('No current house rules exist');
    expect(listListingApplications).toHaveBeenCalledTimes(1);

    await user.type(screen.getByLabelText('Applicant email for invitation'), 'applicant@example.com');
    await user.click(screen.getByRole('button', { name: 'Create linked invitation' }));
    await waitFor(() => expect(createInvitationForApplication).toHaveBeenCalledWith({
      applicationId: APPLICATION_ID, email: 'applicant@example.com', role: 'tenant',
    }));
    expect(await screen.findByDisplayValue(/#\/invite\?token=legacy-token/)).toBeInTheDocument();
  });

  it('validates positive rent and ISO lease dates before calling the offer RPC', async () => {
    const user = userEvent.setup();
    vi.mocked(listManagedListings).mockResolvedValue([managedListing()]);
    vi.mocked(listListingApplications).mockResolvedValue([application()]);
    vi.mocked(listListingMetrics).mockResolvedValue({ impressions: 0, detail_views: 0, applications: 1, shortlisted: 0, accepted: 0, invitations: 0 });
    vi.mocked(getApplicationReview).mockResolvedValue(null);
    renderWithI18n(<LandlordWorkspace session={landlordSession} />);

    const rent = await screen.findByLabelText('Monthly rent');
    await user.clear(rent);
    await user.type(rent, '0');
    await user.click(screen.getByRole('button', { name: 'Create formal offer' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('monthly rent greater than zero');
    expect(createRentalOfferForApplication).not.toHaveBeenCalled();
  });

  it('accepted landlord application shows metrics and filter, with no manual transition or new offer form', async () => {
    const user = userEvent.setup();
    vi.mocked(listManagedListings).mockResolvedValue([managedListing()]);
    vi.mocked(listListingApplications).mockResolvedValue([
      application({ status: 'accepted', last_status_at: '2026-12-17T01:00:00Z' }),
    ]);
    vi.mocked(listListingMetrics).mockResolvedValue({
      impressions: 4, detail_views: 3, applications: 1, shortlisted: 1, accepted: 1, invitations: 0,
    });
    vi.mocked(getApplicationReview).mockResolvedValue(null);
    vi.mocked(listApplicationStatusEvents).mockResolvedValue([{
      id: 1, application_id: APPLICATION_ID, actor_id: null,
      from_status: 'shortlisted', to_status: 'accepted', created_at: '2026-12-17T01:00:00Z',
    }]);
    renderWithI18n(<LandlordWorkspace session={landlordSession} />);

    expect(await screen.findByText('Accepted by the system after the rental offer is accepted.')).toBeInTheDocument();
    expect(screen.getByRole('option', { name: 'Accepted' })).toHaveValue('accepted');
    const metrics = screen.getByLabelText('Listing metrics');
    const acceptedMetric = within(metrics).getByText('Accepted', { selector: 'span' }).closest('.card');
    expect(acceptedMetric).toHaveTextContent('1');
    const detail = document.querySelector('.market-application-detail') as HTMLElement;
    expect(detail.querySelector('.market-application-detail__header .badge--success')).toHaveTextContent('Accepted');
    const timeline = detail.querySelector('.market-timeline') as HTMLElement;
    expect(await within(timeline).findByText('Accepted', { selector: '.badge' })).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Reviewing' })).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Shortlisted' })).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Rejected' })).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Create formal offer' })).not.toBeInTheDocument();
    expect(screen.queryByLabelText('Monthly rent')).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Create linked invitation' })).not.toBeInTheDocument();
    expect(screen.getByText('The application was accepted through offer acceptance. No new offer can be sent.')).toBeInTheDocument();
    expect(screen.getByPlaceholderText('Write a message to the landlord…')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Send message' })).toBeInTheDocument();

    await user.selectOptions(screen.getByLabelText('Status'), 'accepted');
    expect(detail.querySelectorAll('.badge--success')).toHaveLength(2);
    expect(transitionApplication).not.toHaveBeenCalled();
    expect(createRentalOfferForApplication).not.toHaveBeenCalled();
    expect(createInvitationForApplication).not.toHaveBeenCalled();
  });

  it('withdrawn landlord application cannot be invited or transitioned', async () => {
    vi.mocked(listManagedListings).mockResolvedValue([managedListing()]);
    vi.mocked(listListingApplications).mockResolvedValue([application({ status: 'withdrawn' })]);
    vi.mocked(listListingMetrics).mockResolvedValue({ impressions: 0, detail_views: 0, applications: 1, shortlisted: 0, accepted: 0, invitations: 0 });
    vi.mocked(getApplicationReview).mockResolvedValue(null);
    renderWithI18n(<LandlordWorkspace session={landlordSession} />);
    expect(await screen.findByText('Rejected or withdrawn applications cannot receive a new invitation. Any unused offer link was revoked.')).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Create linked invitation' })).not.toBeInTheDocument();
  });

  it('clears created offer and invitation links after rejection and refreshes applications and metrics', async () => {
    const user = userEvent.setup();
    vi.mocked(listManagedListings).mockResolvedValue([managedListing()]);
    vi.mocked(listListingApplications)
      .mockResolvedValueOnce([application({ status: 'shortlisted' })])
      .mockResolvedValueOnce([application({ status: 'shortlisted' })])
      .mockResolvedValueOnce([application({ status: 'rejected', last_status_at: '2026-12-17T02:00:00Z' })]);
    vi.mocked(listListingMetrics).mockResolvedValue({ impressions: 0, detail_views: 0, applications: 1, shortlisted: 1, accepted: 0, invitations: 0 });
    vi.mocked(getApplicationReview).mockResolvedValue(null);
    vi.mocked(transitionApplication).mockResolvedValue(application({ status: 'rejected' }));
    vi.mocked(createRentalOfferForApplication).mockResolvedValue({
      invitation_id: 'invitation-1', offer_id: 'offer-1', application_id: APPLICATION_ID, listing_id: LISTING_ID,
      property_id: 'p1', unit_id: 'u1', tenancy_id: null, email: 'applicant@example.com', role: 'tenant',
      status: 'sent', expires_at: '2027-01-01T00:00:00Z', created_at: '2026-12-16T00:00:00Z',
      token: 'application-offer-token', terms_hash: 'terms-snapshot-hash', rules_hash: 'rules-snapshot-hash',
    });
    vi.mocked(createInvitationForApplication).mockResolvedValue({
      id: '77777777-7777-4777-8777-777777777777', unit_id: 'u1', tenancy_id: null,
      application_id: APPLICATION_ID, listing_id: LISTING_ID, email: 'applicant@example.com',
      role: 'tenant', status: 'pending', expires_at: '2027-01-01T00:00:00Z',
      created_at: '2026-12-08T00:00:00Z', token: 'fixture-invitation-token',
    });
    renderWithI18n(<LandlordWorkspace session={landlordSession} />);

    await user.click(await screen.findByRole('button', { name: 'Create formal offer' }));
    const offerLink = await screen.findByLabelText('One-time invitation link') as HTMLInputElement;
    expect(offerLink.value).toContain('application-offer-token');

    await user.type(screen.getByLabelText('Applicant email for invitation'), 'applicant@example.com');
    await user.click(screen.getByRole('button', { name: 'Create linked invitation' }));
    await waitFor(() => expect(screen.getByDisplayValue(/#\/invite\?token=fixture-invitation-token/)).toBeInTheDocument());
    expect(screen.getAllByLabelText('One-time invitation link')).toHaveLength(2);

    await user.click(screen.getByRole('button', { name: 'Rejected' }));

    expect(await screen.findByText('Application closed. Unused invitations and rental offers were revoked; accepted offers and tenancy records were not changed.')).toBeInTheDocument();
    expect(screen.queryByLabelText('One-time invitation link')).not.toBeInTheDocument();
    expect(screen.queryByText('terms-snapshot-hash')).not.toBeInTheDocument();
    await waitFor(() => expect(transitionApplication).toHaveBeenCalledWith(APPLICATION_ID, 'rejected'));
    await waitFor(() => expect(listListingApplications).toHaveBeenCalledTimes(3));
    expect(listListingMetrics).toHaveBeenCalledTimes(3);
  });
});

describe('market inquiry flows', () => {
  it('blocks anonymous start at the sign-in prompt without calling RPC', async () => {
    const onSignIn = vi.fn();
    const user = userEvent.setup();
    renderWithI18n(<ListingInquiryPanel session={null} listingId={LISTING_ID} onSignIn={onSignIn} />);
    expect(screen.getByTestId('listing-inquiry-signin')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Sign in to ask the landlord' }));
    expect(onSignIn).toHaveBeenCalledOnce();
    expect(startMarketInquiry).not.toHaveBeenCalled();
    expect(listMarketInquiries).not.toHaveBeenCalled();
  });

  it('starts without an application, validates empty body and clears after success', async () => {
    const user = userEvent.setup();
    vi.mocked(startMarketInquiry).mockResolvedValue(inquiry());
    renderWithI18n(<ListingInquiryPanel session={session} listingId={LISTING_ID} />);
    await user.click(screen.getByTestId('open-listing-inquiry'));
    await user.click(screen.getByTestId('start-inquiry'));
    expect(await screen.findByText('Enter a message before sending.')).toBeInTheDocument();
    expect(startMarketInquiry).not.toHaveBeenCalled();

    fireEvent.change(screen.getByTestId('inquiry-first-message'), { target: { value: 'x'.repeat(4001) } });
    await user.click(screen.getByTestId('start-inquiry'));
    expect(await screen.findByText(/between 1 and 4000 characters/)).toBeInTheDocument();
    expect(startMarketInquiry).not.toHaveBeenCalled();

    await user.clear(screen.getByTestId('inquiry-first-message'));
    await user.type(screen.getByTestId('inquiry-first-message'), 'Is the home available?');
    await user.click(screen.getByTestId('start-inquiry'));
    await waitFor(() => expect(startMarketInquiry).toHaveBeenCalledWith(expect.objectContaining({
      session, listingId: LISTING_ID, body: 'Is the home available?', clientMessageId: expect.any(String),
    })));
    expect(await screen.findByTestId('inquiry-conversation')).toBeInTheDocument();
    expect(screen.queryByTestId('inquiry-first-message')).not.toBeInTheDocument();
  });

  it('loads and marks read, closes, preserves failed draft, then explicitly reopens and sends', async () => {
    const user = userEvent.setup();
    const initial = inquiry();
    let current = initial;
    const closed = inquiry({ status: 'closed', closed_at: '2026-12-16T03:00:00Z', unread_count: 0 });
    vi.mocked(listMarketInquiries).mockImplementation(async () => [{ ...current }]);
    vi.mocked(getMarketInquiry).mockImplementation(async () => ({ ...current }));
    vi.mocked(listMarketInquiryMessages).mockResolvedValue([inquiryMessage()]);
    vi.mocked(closeMarketInquiry).mockImplementation(async () => {
      current = closed;
      return closed;
    });
    vi.mocked(sendMarketInquiryMessage)
      .mockRejectedValueOnce(new MarketplaceError('market_inquiry_closed'))
      .mockResolvedValueOnce(inquiryMessage({ body: 'Can we reopen this?', inquiry_status: 'waiting_landlord' }));
    renderWithI18n(<MyInquiries session={session} />);

    const thread = await screen.findByTestId('inquiry-conversation');
    expect(await within(thread).findByText('Is it available?')).toBeInTheDocument();
    await waitFor(() => expect(markMarketInquiryRead).toHaveBeenCalledWith(INQUIRY_ID));
    await waitFor(() => expect(getMarketInquiry).toHaveBeenCalledWith(INQUIRY_ID));
    expect(screen.getByTestId('inquiry-unread')).toBeInTheDocument();

    await user.click(screen.getByTestId('inquiry-close'));
    await waitFor(() => expect(within(thread).getByTestId('inquiry-status')).toHaveTextContent('Closed'));
    expect(screen.getByTestId('inquiry-send')).toBeDisabled();
    expect(screen.getByTestId('inquiry-reopen-send')).toBeInTheDocument();

    const input = screen.getByTestId('inquiry-message-input');
    await user.type(input, 'Can we reopen this?');
    await user.click(screen.getByTestId('inquiry-reopen-send'));
    await waitFor(() => expect(sendMarketInquiryMessage).toHaveBeenCalledTimes(1));
    expect(vi.mocked(sendMarketInquiryMessage).mock.calls[0][0]).toMatchObject({
      inquiryId: INQUIRY_ID, body: 'Can we reopen this?', reopen: true, clientMessageId: expect.any(String),
    });
    // A closed-server rejection or any failed send keeps the exact draft and key.
    expect(screen.getByTestId('inquiry-message-input')).toHaveValue('Can we reopen this?');
    await user.click(screen.getByTestId('inquiry-reopen-send'));
    await waitFor(() => expect(sendMarketInquiryMessage).toHaveBeenCalledTimes(2));
    const firstId = vi.mocked(sendMarketInquiryMessage).mock.calls[0][0].clientMessageId;
    const secondId = vi.mocked(sendMarketInquiryMessage).mock.calls[1][0].clientMessageId;
    expect(secondId).toBe(firstId);
    await waitFor(() => expect(screen.getByTestId('inquiry-message-input')).toHaveValue(''));
  });

  it('landlord uses landlord scope and replies without application answers', async () => {
    const user = userEvent.setup();
    vi.mocked(listMarketInquiries).mockResolvedValue([inquiry({ viewer_role: 'landlord', status: 'waiting_applicant', unread_count: 1 })]);
    vi.mocked(listMarketInquiryMessages).mockResolvedValue([
      inquiryMessage({ sender_role: 'applicant', mine: false }),
    ]);
    vi.mocked(sendMarketInquiryMessage).mockResolvedValue(inquiryMessage({
      sender_id: LANDLORD_ID, sender_role: 'landlord', mine: true,
      body: 'Yes, it is available.', inquiry_status: 'waiting_applicant',
    }));
    renderWithI18n(<LandlordInquiries session={landlordSession} />);

    await waitFor(() => expect(listMarketInquiries).toHaveBeenCalledWith('landlord'));
    const thread = await screen.findByTestId('inquiry-conversation');
    expect(await within(thread).findByText('Is it available?')).toBeInTheDocument();
    expect(screen.queryByTestId('application-answers')).not.toBeInTheDocument();
    const input = screen.getByTestId('inquiry-message-input');
    fireEvent.change(input, { target: { value: 'Yes, it is available.' } });
    await user.click(screen.getByTestId('inquiry-send'));
    await waitFor(() => expect(sendMarketInquiryMessage).toHaveBeenCalledWith(expect.objectContaining({
      inquiryId: INQUIRY_ID, body: 'Yes, it is available.', reopen: false,
    })));
  });

  it('shows closed-send and access-denied server errors while retaining the draft', async () => {
    const user = userEvent.setup();
    vi.mocked(listMarketInquiries).mockResolvedValue([inquiry({ status: 'closed' })]);
    vi.mocked(getMarketInquiry).mockResolvedValue(inquiry({ status: 'closed' }));
    vi.mocked(listMarketInquiryMessages).mockRejectedValueOnce(new MarketplaceError('market inquiry not found or access denied'));
    renderWithI18n(<LandlordInquiries session={landlordSession} />);

    expect(await screen.findByRole('alert')).toHaveTextContent('not found or access was denied');
    await user.click(screen.getByRole('button', { name: 'Try again' }));
    expect(listMarketInquiryMessages).toHaveBeenCalledTimes(2);
    expect(screen.getByTestId('inquiry-message-input')).toBeInTheDocument();
    fireEvent.change(screen.getByTestId('inquiry-message-input'), { target: { value: 'Can I reopen?' } });
    vi.mocked(sendMarketInquiryMessage).mockRejectedValueOnce(new MarketplaceError('market_inquiry_closed'));
    await user.click(screen.getByTestId('inquiry-reopen-send'));
    expect(await screen.findByRole('alert')).toHaveTextContent('Write your message and choose');
    expect(screen.getByTestId('inquiry-message-input')).toHaveValue('Can I reopen?');
  });
});

describe('public market states', () => {
  it('submits normalized filters and keeps mobile filters behind a native disclosure', async () => {
    vi.mocked(searchMarketplace).mockResolvedValue([listing()]);
    const user = userEvent.setup();
    renderWithI18n(<MarketPage session={null} />);
    await screen.findByRole('button', { name: 'View details' });
    const disclosure = document.querySelector('.market-filters details') as HTMLDetailsElement;
    expect(disclosure).not.toBeNull();
    expect(disclosure.querySelector('summary')?.textContent).toBe('Filters');
    await user.click(screen.getByText('Filters'));
    expect(disclosure.open).toBe(true);
    await user.type(screen.getByLabelText('City'), 'Austin');
    await user.clear(screen.getByLabelText('Min rent'));
    await user.type(screen.getByLabelText('Min rent'), '1500');
    await user.click(screen.getByRole('checkbox', { name: 'Pet-friendly only' }));
    await user.click(screen.getAllByRole('button', { name: 'Search' })[1]);
    await waitFor(() => expect(searchMarketplace).toHaveBeenLastCalledWith(expect.objectContaining({
      city: 'Austin', minRent: 1500, petsOnly: true,
    })));
  });

  it('shows empty state instead of fabricating listings', async () => {
    vi.mocked(searchMarketplace).mockResolvedValue([]);
    renderWithI18n(<MarketPage session={null} />);
    expect(await screen.findByText('No published homes match these filters')).toBeInTheDocument();
  });

  it('keeps a dirty application open when closing is rejected and closes after confirmation', async () => {
    vi.mocked(listMyApplications).mockResolvedValue([]);
    vi.mocked(searchMarketplace).mockResolvedValue([listing()]);
    const { getMarketplaceListing } = await import('../../data/marketplace');
    vi.mocked(getMarketplaceListing).mockResolvedValue(listing());
    vi.mocked(getApplicationFormForListing).mockResolvedValue(form);
    const user = userEvent.setup();
    const confirmSpy = vi.spyOn(window, 'confirm').mockReturnValueOnce(false).mockReturnValueOnce(true);
    renderWithI18n(<MarketPage session={session} />);
    await user.click(await screen.findByRole('button', { name: 'View details' }));
    const name = await screen.findByLabelText('Full name');
    await user.type(name, 'Draft Applicant');
    await user.click(screen.getByRole('button', { name: 'Close application' }));
    expect(confirmSpy).toHaveBeenCalledOnce();
    expect(screen.getByLabelText('Full name')).toHaveValue('Draft Applicant');
    await user.click(screen.getByRole('button', { name: 'Close application' }));
    await waitFor(() => expect(screen.queryByLabelText('Full name')).not.toBeInTheDocument());
    confirmSpy.mockRestore();
  });

  it('offers inquiry entry on public detail and routes anonymous users to sign in', async () => {
    vi.mocked(searchMarketplace).mockResolvedValue([listing()]);
    const { getMarketplaceListing } = await import('../../data/marketplace');
    vi.mocked(getMarketplaceListing).mockResolvedValue(listing());
    const onSignIn = vi.fn();
    const user = userEvent.setup();
    renderWithI18n(<MarketPage session={null} onSignIn={onSignIn} />);

    await user.click(await screen.findByRole('button', { name: 'View details' }));
    await user.click(await screen.findByTestId('ask-landlord-entry'));
    expect(await screen.findByTestId('listing-inquiry-signin')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Sign in to ask the landlord' }));
    expect(onSignIn).toHaveBeenCalledOnce();
    expect(startMarketInquiry).not.toHaveBeenCalled();
  });

  it('shows unavailable state when detail RPC returns null and keeps anonymous browsing usable', async () => {
    vi.mocked(searchMarketplace).mockResolvedValue([listing()]);
    const { getMarketplaceListing } = await import('../../data/marketplace');
    vi.mocked(getMarketplaceListing).mockResolvedValue(null);
    renderWithI18n(<MarketPage session={null} />);
    const user = userEvent.setup();
    await user.click(await screen.findByRole('button', { name: 'View details' }));
    expect(await screen.findByText('This listing is no longer available')).toBeInTheDocument();
    expect(screen.queryByLabelText('Full name')).not.toBeInTheDocument();
  });
});
