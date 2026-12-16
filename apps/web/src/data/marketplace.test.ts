import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { Session } from '@supabase/supabase-js';

const { rpc, from, downloadOwnerPhoto, upload, remove } = vi.hoisted(() => ({
  rpc: vi.fn(),
  from: vi.fn(),
  downloadOwnerPhoto: vi.fn(),
  upload: vi.fn(),
  remove: vi.fn(),
}));

vi.mock('./supabase', () => ({
  getSupabase: () => ({
    rpc,
    from,
    storage: { from: vi.fn(() => ({ upload, remove })) },
  }),
  readPublicSupabaseConfig: () => ({ url: 'https://example.supabase.co', anonKey: 'test-anon-key' }),
}));

vi.mock('./propertyV2', async importOriginal => ({
  ...await importOriginal<typeof import('./propertyV2')>(),
  downloadOwnerPhoto,
}));

import {
  allowedApplicationTransitions,
  canMessageApplication,
  canShareDisclosure,
  canWithdrawApplication,
  cleanApplicationAnswers,
  createInvitationForApplication,
  createListing,
  deleteDraftListing,
  DraftListingHasDependenciesError,
  isUuid,
  closeMarketInquiry,
  getMarketInquiry,
  listMarketInquiries,
  listMarketInquiryMessages,
  listListingApplications,
  listListingMetrics,
  markMarketInquiryRead,
  normalizeApplicationForm,
  MARKET_PHOTO_MAX_BYTES,
  marketPhotoObjectPath,
  prepareListingPhotos,
  safePublicPhotoPath,
  sanitizePublicListing,
  sanitizePublicListings,
  searchMarketplace,
  sendMarketInquiryMessage,
  setListingPhotos,
  shareApplicationDisclosure,
  startMarketInquiry,
  submitApplication,
  validateMarketInquiryBody,
  validateApplicationAnswers,
  validateDisclosureInput,
  validateListingValues,
  visibleDisclosure,
  MarketplaceError,
  type ApplicationDisclosure,
  type ApplicationForm,
} from './marketplace';

const LISTING_ID = '11111111-1111-4111-8111-111111111111';
const LISTING_ID_2 = '22222222-2222-4222-8222-222222222222';
const VERSION_ID = '33333333-3333-4333-8333-333333333333';
const APPLICATION_ID = '44444444-4444-4444-8444-444444444444';
const APPLICANT_ID = '55555555-5555-4555-8555-555555555555';
const CLIENT_ID = '66666666-6666-4666-8666-666666666666';
const PHOTO_PATH = `${LISTING_ID}/77777777-7777-4777-8777-777777777777.webp`;
const UNIT_ID = '99999999-9999-4999-8999-999999999999';
const UNIT_PHOTO_1 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const UNIT_PHOTO_2 = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const LISTING_PHOTO_1 = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
const LISTING_PHOTO_2 = 'dddddddd-dddd-4ddd-8ddd-dddddddddddd';
const ORIGINAL_PATH = `${LISTING_ID}/originals/private-original.jpg`;
const JPEG_HEADER = new Uint8Array([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10, 0x4a, 0x46, 0x49, 0x46]);
const PNG_HEADER = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00]);
const session = { user: { id: APPLICANT_ID }, access_token: 'session-token' } as Session;

function form(): ApplicationForm {
  return {
    form_id: 'form-1', version_id: VERSION_ID, version: 2,
    fields: [
      { key: 'full_name', label: 'Full name', type: 'text', required: true, options: [], order: 1 },
      { key: 'income', label: 'Income', type: 'number', required: true, options: [], order: 2 },
      { key: 'move_date', label: 'Move date', type: 'date', required: false, options: [], order: 3 },
      { key: 'pets', label: 'Pets', type: 'select', required: true, options: ['none', 'cat'], order: 4 },
      { key: 'references', label: 'References', type: 'multiselect', required: false, options: ['employer', 'previous_landlord'], order: 5 },
      { key: 'note', label: 'Note', type: 'textarea', required: false, options: [], order: 6 },
    ],
  };
}

function applicationRow(overrides: Record<string, unknown> = {}) {
  return {
    id: APPLICATION_ID, listing_id: LISTING_ID, applicant_id: APPLICANT_ID,
    form_version_id: VERSION_ID, form_snapshot: { fields: [] }, answers: {},
    client_submission_id: CLIENT_ID, status: 'new', submitted_at: '2026-12-08T01:00:00Z',
    last_status_at: '2026-12-08T01:00:00Z', created_at: '2026-12-08T01:00:00Z',
    updated_at: '2026-12-08T01:00:00Z', ...overrides,
  };
}

beforeEach(() => {
  vi.clearAllMocks();
  rpc.mockResolvedValue({ data: [], error: null });
  downloadOwnerPhoto.mockReset();
  upload.mockReset();
  upload.mockResolvedValue({ data: { path: 'uploaded' }, error: null });
  remove.mockReset();
  remove.mockResolvedValue({ data: [], error: null });
  from.mockReturnValue({
    select: vi.fn().mockReturnThis(), eq: vi.fn().mockReturnThis(), order: vi.fn().mockReturnThis(),
    maybeSingle: vi.fn().mockResolvedValue({ data: null, error: null }),
  });
});

describe('public marketplace DTO', () => {
  it('whitelists fields and strips applicant data, exact address and original photo paths', () => {
    const row = {
      id: LISTING_ID, title: 'Sunny ADU', description: 'Public description', area_summary: 'Austin, TX',
      rent_amount: 1800, rent_currency: 'USD', rental_type: 'entire_unit', property_type: 'adu',
      bedrooms: 1, bathrooms: 1, square_feet: 650, available_from: '2027-01-01',
      highlights: ['Private entry'], pets_allowed: true, published_version: 3,
      cover_photo: { photo_id: 'p1', caption: 'Living room', public_path: ORIGINAL_PATH, original_path: ORIGINAL_PATH },
      photos: [{ photo_id: 'p1', caption: 'Living room', public_path: PHOTO_PATH, original_path: ORIGINAL_PATH }],
      // These fields must never be forwarded to the public component.
      applicant_id: APPLICANT_ID, answers: { ssn: '123' }, phone: '555-0100',
      address_line1: '123 Secret Street', unit_id: 'unit-private', property_id: 'property-private',
      landlord_note: 'private',
    };
    const safe = sanitizePublicListing(row, true)!;
    expect(safe).not.toBeNull();
    expect(safe.title).toBe('Sunny ADU');
    expect(JSON.stringify(safe)).not.toContain('123 Secret Street');
    expect(JSON.stringify(safe)).not.toContain(ORIGINAL_PATH);
    expect(JSON.stringify(safe)).not.toContain(APPLICANT_ID);
    expect(JSON.stringify(safe)).not.toContain('ssn');
    expect('address_line1' in safe).toBe(false);
    expect('unit_id' in safe).toBe(false);
    expect('applicant_id' in safe).toBe(false);
    expect(safe.photos).toHaveLength(1);
    expect(safe.photos[0].public_path).toBe(PHOTO_PATH);
    expect(safe.cover_photo?.public_path).toBe(PHOTO_PATH);
  });

  it('drops malformed listing IDs and invalid public photo paths', () => {
    expect(sanitizePublicListing({ id: '../../listings', title: 'bad' })).toBeNull();
    const rows = sanitizePublicListings([
      { id: LISTING_ID, title: 'ok', cover_photo: { photo_id: 'p', public_path: 'https://evil.example/x.jpg' } },
      null,
      { id: LISTING_ID_2, title: 'ok2' },
    ]);
    expect(rows).toHaveLength(2);
    expect(rows[0].cover_photo).toBeNull();
  });

  it('passes only documented search RPC parameters and clamps pagination', async () => {
    rpc.mockResolvedValueOnce({ data: [{ id: LISTING_ID, title: 'ADU' }], error: null });
    await searchMarketplace({
      query: ' garden ', city: ' Austin ', state: 'TX', minRent: 1000, maxRent: 2500,
      bedrooms: 1, bathrooms: 1, propertyType: 'adu', petsOnly: true, limit: 500, offset: 24,
    });
    expect(rpc).toHaveBeenCalledWith('search_marketplace', {
      p_query: 'garden', p_city: 'Austin', p_state: 'TX', p_min_rent: 1000, p_max_rent: 2500,
      p_bedrooms: 1, p_bathrooms: 1, p_property_type: 'adu', p_pets_only: true,
      p_limit: 50, p_offset: 24,
    });
    await expect(searchMarketplace({ minRent: 3000, maxRent: 1000 })).rejects.toMatchObject({ code: 'invalid rent range' });
  });
});

describe('application form validation and idempotency', () => {
  it('normalizes published fields and rejects malformed versions', () => {
    const normalized = normalizeApplicationForm({
      form_id: 'f', version_id: VERSION_ID, version: 4,
      fields: [{ key: 'b', label: 'B', type: 'text', required: false, options: [], order: 2 }, { key: 'a', label: 'A', type: 'number', required: true, order: 1 }],
    });
    expect(normalized?.fields.map(field => field.key)).toEqual(['a', 'b']);
    expect(normalizeApplicationForm({ version_id: 'not-uuid', fields: [] })).toBeNull();
    expect(normalizeApplicationForm({ version_id: VERSION_ID, fields: [{ key: 'bad', type: 'video' }] })).not.toBeNull();
    expect(normalizeApplicationForm({ version_id: VERSION_ID, fields: [{ key: 'bad', type: 'video' }] })?.fields).toHaveLength(0);
  });

  it('validates required, number, date, select, multiselect and unknown answers', () => {
    const current = form();
    const errors = validateApplicationAnswers(current, {
      full_name: 'Alice', income: Number.NaN, move_date: '2026-02-30', pets: 'dog',
      references: ['employer', 'employer'], unexpected: 'leak',
    });
    expect(errors).toMatchObject({ income: 'invalid', move_date: 'invalid', pets: 'invalid', references: 'invalid', unexpected: 'unknown' });
    const missing = validateApplicationAnswers(current, {});
    expect(missing).toMatchObject({ full_name: 'required', income: 'required', pets: 'required' });
    const valid = validateApplicationAnswers(current, {
      full_name: ' Alice ', income: 5000, move_date: '2027-01-01', pets: 'cat',
      references: ['employer'], note: 'Hello',
    });
    expect(valid).toEqual({});
    expect(cleanApplicationAnswers(current, { full_name: ' Alice ', note: '   ', income: 0 })).toEqual({ full_name: 'Alice', income: 0 });
  });

  it('requires a session and UUID client submission ID before calling RPC', async () => {
    await expect(submitApplication({ session: null, listingId: LISTING_ID, form: form(), answers: {}, clientSubmissionId: CLIENT_ID }))
      .rejects.toMatchObject({ code: 'authentication_required' });
    await expect(submitApplication({ session, listingId: LISTING_ID, form: form(), answers: {}, clientSubmissionId: 'not-uuid' }))
      .rejects.toBeInstanceOf(MarketplaceError);
    expect(rpc).not.toHaveBeenCalled();
  });

  it('submits form version and same client id; duplicate RPC error is preserved for UI recovery', async () => {
    rpc.mockResolvedValueOnce({ data: applicationRow(), error: null });
    const input = { session, listingId: LISTING_ID, form: form(), answers: { full_name: 'Alice', income: 5000, pets: 'cat' }, clientSubmissionId: CLIENT_ID };
    const first = await submitApplication(input);
    expect(first.id).toBe(APPLICATION_ID);
    expect(rpc).toHaveBeenNthCalledWith(1, 'submit_application', {
      p_listing_id: LISTING_ID,
      p_answers: { full_name: 'Alice', income: 5000, pets: 'cat' },
      p_client_submission_id: CLIENT_ID,
      p_form_version_id: VERSION_ID,
    });
    rpc.mockResolvedValueOnce({ data: null, error: { message: 'client_submission_id_reused_for_another_application' } });
    await expect(submitApplication(input)).rejects.toMatchObject({ code: 'client_submission_id_reused_for_another_application' });
    expect(rpc).toHaveBeenCalledTimes(2);
  });
});

describe('disclosure and role state rules', () => {
  const disclosure: ApplicationDisclosure = {
    application_id: APPLICATION_ID, applicant_id: APPLICANT_ID, disclosed_fields: ['email'],
    address_line1: 'Secret street', address_line2: null, city: 'Austin', state: 'TX', postal_code: '78701',
    country: 'US', phone: '555-0100', email: 'alice@example.com', disclosed_at: '2026-12-08T00:00:00Z',
    withdrawn_at: null, updated_at: '2026-12-08T00:00:00Z',
  };

  it('renders only fields currently in disclosed_fields and hides all after withdrawal', () => {
    expect(visibleDisclosure(disclosure)).toEqual({ email: 'alice@example.com' });
    expect(visibleDisclosure({ ...disclosure, disclosed_fields: ['address'], withdrawn_at: '2026-12-09T00:00:00Z' })).toEqual({});
    expect(JSON.stringify(visibleDisclosure({ ...disclosure, disclosed_fields: [] }))).not.toContain('Secret street');
  });

  it('validates per-field address/phone/email requirements and sends nulls for unselected values', async () => {
    expect(validateDisclosureInput({ fields: ['address'] })).toMatchObject({ addressLine1: 'required', city: 'required', state: 'required', postalCode: 'required' });
    expect(validateDisclosureInput({ fields: ['phone'] })).toMatchObject({ phone: 'required' });
    expect(validateDisclosureInput({ fields: ['email'], email: 'bad' })).toMatchObject({ email: 'invalid' });
    rpc.mockResolvedValueOnce({ data: { ...disclosure, disclosed_fields: ['email'] }, error: null });
    await shareApplicationDisclosure(APPLICATION_ID, { fields: ['email'], email: 'alice@example.com', phone: '555-0100', addressLine1: 'Secret street' });
    expect(rpc).toHaveBeenCalledWith('share_application_disclosure', expect.objectContaining({
      p_application_id: APPLICATION_ID, p_fields: ['email'], p_phone: null, p_address_line1: null,
      p_email: 'alice@example.com', p_country: 'US',
    }));
  });

  it('only allows applicant withdrawal while active and landlord transitions by state machine', () => {
    expect(canWithdrawApplication('new')).toBe(true);
    expect(canWithdrawApplication('reviewing')).toBe(true);
    expect(canWithdrawApplication('shortlisted')).toBe(true);
    expect(canWithdrawApplication('rejected')).toBe(false);
    expect(canWithdrawApplication('withdrawn')).toBe(false);
    expect(canWithdrawApplication('accepted')).toBe(false);
    expect(canMessageApplication('rejected')).toBe(false);
    expect(canMessageApplication('withdrawn')).toBe(false);
    expect(canMessageApplication('accepted')).toBe(true);
    expect(canShareDisclosure('accepted')).toBe(true);
    expect(allowedApplicationTransitions('accepted', 'applicant')).toEqual([]);
    expect(allowedApplicationTransitions('accepted', 'landlord')).toEqual([]);
    expect(allowedApplicationTransitions('new', 'applicant')).toEqual(['withdrawn']);
    expect(allowedApplicationTransitions('new', 'landlord')).toEqual(['reviewing', 'shortlisted', 'rejected']);
    expect(allowedApplicationTransitions('reviewing', 'landlord')).toEqual(['shortlisted', 'rejected']);
    expect(allowedApplicationTransitions('shortlisted', 'landlord')).toEqual(['rejected']);
    expect(allowedApplicationTransitions('withdrawn', 'landlord')).toEqual([]);
  });
});

describe('market inquiry RPC contracts', () => {
  const INQUIRY_ID = 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee';
  const MESSAGE_ID = 'ffffffff-ffff-4fff-8fff-ffffffffffff';
  const summary = {
    id: INQUIRY_ID, listing_id: LISTING_ID, listing_title: 'Sunny ADU', area_summary: 'Austin, TX',
    status: 'waiting_landlord', last_message_at: '2026-12-16T01:00:00Z',
    created_at: '2026-12-16T00:00:00Z', updated_at: '2026-12-16T01:00:00Z', closed_at: null,
    viewer_role: 'applicant', unread_count: 2, last_message_body: 'Is it available?',
    // Defensive DTO test: none of these may be forwarded to components.
    applicant_id: APPLICANT_ID, answers: { private: 'secret' }, phone: '555-0100',
    address_line1: '123 Secret Street', unit_id: 'private-unit',
  };
  const message = {
    id: MESSAGE_ID, inquiry_id: INQUIRY_ID, sender_id: APPLICANT_ID,
    sender_role: 'applicant', mine: true, body: 'Is it available?',
    created_at: '2026-12-16T01:00:00Z', inquiry_status: 'waiting_landlord',
  };

  it('uses exact list/get/messages/read parameters and whitelists private fields', async () => {
    rpc.mockResolvedValueOnce({ data: [summary], error: null });
    const rows = await listMarketInquiries('landlord');
    expect(rpc).toHaveBeenNthCalledWith(1, 'list_market_inquiries', { p_scope: 'landlord' });
    expect(rows[0]).toMatchObject({ id: INQUIRY_ID, unread_count: 2, viewer_role: 'applicant' });
    expect(JSON.stringify(rows[0])).not.toContain('555-0100');
    expect(JSON.stringify(rows[0])).not.toContain('123 Secret Street');
    expect(rows[0]).not.toHaveProperty('applicant_id');
    expect(rows[0]).not.toHaveProperty('answers');

    rpc.mockResolvedValueOnce({ data: summary, error: null });
    await getMarketInquiry(INQUIRY_ID);
    expect(rpc).toHaveBeenNthCalledWith(2, 'get_market_inquiry', { p_inquiry_id: INQUIRY_ID });

    rpc.mockResolvedValueOnce({ data: [message], error: null });
    const messages = await listMarketInquiryMessages(INQUIRY_ID, 200);
    expect(rpc).toHaveBeenNthCalledWith(3, 'list_market_inquiry_messages', {
      p_inquiry_id: INQUIRY_ID, p_limit: 200,
    });
    expect(messages[0]).toMatchObject({ id: MESSAGE_ID, mine: true, inquiry_status: 'waiting_landlord' });

    await markMarketInquiryRead(INQUIRY_ID);
    expect(rpc).toHaveBeenNthCalledWith(4, 'mark_market_inquiry_read', { p_inquiry_id: INQUIRY_ID });

    rpc.mockResolvedValueOnce({ data: [summary], error: null });
    await listMarketInquiries();
    expect(rpc).toHaveBeenNthCalledWith(5, 'list_market_inquiries', { p_scope: 'all' });
    rpc.mockResolvedValueOnce({ data: [summary], error: null });
    await listMarketInquiries('mine');
    expect(rpc).toHaveBeenNthCalledWith(6, 'list_market_inquiries', { p_scope: 'mine' });
  });

  it('requires login for start and sends stable idempotency key, trimmed body and reopen flag', async () => {
    await expect(startMarketInquiry({ session: null, listingId: LISTING_ID, body: 'Hello', clientMessageId: CLIENT_ID }))
      .rejects.toMatchObject({ code: 'authentication_required' });
    expect(rpc).not.toHaveBeenCalled();
    expect(validateMarketInquiryBody('   ')).toBe('empty');
    expect(validateMarketInquiryBody('x'.repeat(4001))).toBe('too_long');
    await expect(startMarketInquiry({ session, listingId: LISTING_ID, body: '   ', clientMessageId: CLIENT_ID }))
      .rejects.toMatchObject({ code: 'invalid message body' });
    await expect(sendMarketInquiryMessage({ inquiryId: INQUIRY_ID, body: 'x'.repeat(4001), clientMessageId: CLIENT_ID }))
      .rejects.toMatchObject({ code: 'invalid message body' });
    expect(rpc).not.toHaveBeenCalled();

    rpc.mockResolvedValueOnce({ data: summary, error: null });
    const started = await startMarketInquiry({ session, listingId: LISTING_ID, body: '  Hello landlord  ', clientMessageId: CLIENT_ID });
    expect(started.id).toBe(INQUIRY_ID);
    expect(rpc).toHaveBeenCalledWith('start_market_inquiry', {
      p_listing_id: LISTING_ID, p_body: 'Hello landlord', p_client_message_id: CLIENT_ID,
    });

    rpc.mockResolvedValueOnce({ data: message, error: null });
    await sendMarketInquiryMessage({ inquiryId: INQUIRY_ID, body: '  Still interested  ', clientMessageId: CLIENT_ID, reopen: true });
    expect(rpc).toHaveBeenLastCalledWith('send_market_inquiry_message', {
      p_inquiry_id: INQUIRY_ID, p_body: 'Still interested', p_client_message_id: CLIENT_ID, p_reopen: true,
    });

    rpc.mockResolvedValueOnce({ data: summary, error: null });
    await closeMarketInquiry(INQUIRY_ID);
    expect(rpc).toHaveBeenLastCalledWith('close_market_inquiry', { p_inquiry_id: INQUIRY_ID });
  });

  it('preserves closed, ownership, listing and access-denied error codes for UI display', async () => {
    const cases: Array<[string, string]> = [
      ['market_inquiry_closed', 'market_inquiry_closed'],
      ['landlord_cannot_inquire_about_own_listing', 'landlord_cannot_inquire_about_own_listing'],
      ['listing_not_available', 'listing_not_available'],
      ['market inquiry not found or access denied', 'market inquiry not found or access denied'],
      ['client_message_id_reused_with_different_content', 'client_message_id_reused_with_different_content'],
    ];
    for (const [serverMessage, code] of cases) {
      rpc.mockResolvedValueOnce({ data: null, error: { message: serverMessage } });
      await expect(closeMarketInquiry(INQUIRY_ID)).rejects.toMatchObject({ code });
    }
  });
});

describe('landlord RPC contracts', () => {
  it('queries applications by listing and never requests applicant profile columns', async () => {
    const order = vi.fn().mockResolvedValue({ data: [applicationRow()], error: null });
    const eq = vi.fn(() => ({ order }));
    const select = vi.fn(() => ({ eq }));
    from.mockReturnValueOnce({ select });
    const rows = await listListingApplications(LISTING_ID);
    expect(rows).toHaveLength(1);
    expect(select).toHaveBeenCalledWith(expect.stringContaining('form_snapshot'));
    expect(eq).toHaveBeenCalledWith('listing_id', LISTING_ID);
    const selectedColumns = (select as unknown as { mock: { calls: unknown[][] } }).mock.calls[0]?.[0] as string | undefined;
    expect(selectedColumns ?? '').not.toContain('profiles');
  });

  it('reads accepted listing metrics and defaults a missing accepted value to zero', async () => {
    const metrics = {
      impressions: 4, detail_views: 3, applications: 2, shortlisted: 1, accepted: 1, invitations: 0,
    };
    rpc.mockResolvedValueOnce({ data: metrics, error: null });
    await expect(listListingMetrics(LISTING_ID)).resolves.toEqual(metrics);
    expect(rpc).toHaveBeenCalledWith('get_listing_metrics', { p_listing_id: LISTING_ID });

    const { accepted: _accepted, ...legacyMetrics } = metrics;
    rpc.mockResolvedValueOnce({ data: legacyMetrics, error: null });
    await expect(listListingMetrics(LISTING_ID)).resolves.toEqual({ ...legacyMetrics, accepted: 0 });
  });

  it('creates invitation with exact documented RPC arguments and returns one-time token only to caller', async () => {
    rpc.mockResolvedValueOnce({ data: [{ id: 'inv-1', application_id: APPLICATION_ID, token: 'raw-one-time-token' }], error: null });
    const result = await createInvitationForApplication({ applicationId: APPLICATION_ID, email: 'alice@example.com' });
    expect(result.token).toBe('raw-one-time-token');
    expect(rpc).toHaveBeenCalledWith('create_invitation_for_application', {
      p_application_id: APPLICATION_ID, p_email: 'alice@example.com', p_role: 'tenant', p_expires_in_seconds: 604800,
    });
  });

  it('creates whole-home and real-unit listings with explicit property scope', async () => {
    const listing = { id: LISTING_ID };
    rpc.mockResolvedValueOnce({ data: [listing], error: null });
    await createListing('property-a', null, { title: 'Whole home' });
    expect(rpc).toHaveBeenCalledWith('create_listing', {
      p_property_id: 'property-a', p_unit_id: null, p_values: { title: 'Whole home' },
    });

    rpc.mockResolvedValueOnce({ data: [listing], error: null });
    await createListing('property-a', UNIT_ID, { title: 'Unit A' });
    expect(rpc).toHaveBeenLastCalledWith('create_listing', {
      p_property_id: 'property-a', p_unit_id: UNIT_ID, p_values: { title: 'Unit A' },
    });
  });

  it('submits a public application without requiring a listing unit id', async () => {
    const currentForm = form();
    const answers = { full_name: 'Alice', income: 5000, pets: 'cat' };
    const record = applicationRow();
    rpc.mockResolvedValueOnce({ data: [record], error: null });
    await expect(submitApplication({
      session, listingId: LISTING_ID, form: currentForm, answers, clientSubmissionId: CLIENT_ID,
    })).resolves.toMatchObject({ id: APPLICATION_ID });
    expect(rpc).toHaveBeenCalledWith('submit_application', {
      p_listing_id: LISTING_ID,
      p_answers: answers,
      p_client_submission_id: CLIENT_ID,
      p_form_version_id: VERSION_ID,
    });
    expect(rpc.mock.calls[0]?.[1]).not.toHaveProperty('p_unit_id');
  });

  it('rejects duplicate photo IDs locally and validates listing values', async () => {
    await expect(setListingPhotos(LISTING_ID, [UNIT_PHOTO_1, UNIT_PHOTO_1])).rejects.toMatchObject({ code: 'too many listing photos' });
    await expect(setListingPhotos(LISTING_ID, [PHOTO_PATH, PHOTO_PATH])).rejects.toMatchObject({ code: 'too many listing photos' });
    expect(rpc).not.toHaveBeenCalled();
    expect(validateListingValues({ title: 'ok', rent_amount: 1800, bedrooms: 1 })).toEqual({});
    expect(validateListingValues({ rent_amount: -1, square_feet: 1.5, highlights: [''] })).toMatchObject({ rent_amount: 'invalid', square_feet: 'invalid', highlights: 'invalid' });
    expect(isUuid(LISTING_ID)).toBe(true);
  });
});

describe('draft listing permanent deletion', () => {
  it('calls the owner RPC with only the listing id and best-effort removes owned objects', async () => {
    const objectPath = `${LISTING_ID}/${LISTING_PHOTO_1}.jpg`;
    const unregisteredObjectPath = `${LISTING_ID}/${LISTING_PHOTO_2}.png`;
    rpc.mockResolvedValueOnce({
      data: {
        deleted: true,
        listing_id: LISTING_ID,
        storage_paths: [objectPath, unregisteredObjectPath, objectPath, ORIGINAL_PATH],
      },
      error: null,
    });
    const result = await deleteDraftListing(LISTING_ID);
    expect(rpc).toHaveBeenCalledWith('delete_draft_listing', { p_listing_id: LISTING_ID });
    expect(remove).toHaveBeenCalledWith([objectPath, unregisteredObjectPath]);
    expect(result.storagePaths).toEqual([objectPath, unregisteredObjectPath]);
  });

  it('resolves after the committed DB delete even when storage cleanup fails or throws', async () => {
    const objectPath = `${LISTING_ID}/${LISTING_PHOTO_1}.jpg`;
    rpc.mockResolvedValue({
      data: { deleted: true, listing_id: LISTING_ID, storage_paths: [objectPath] },
      error: null,
    });
    remove.mockResolvedValueOnce({ data: null, error: { message: 'storage unavailable' } });
    await expect(deleteDraftListing(LISTING_ID)).resolves.toEqual({ storagePaths: [objectPath] });

    remove.mockRejectedValueOnce(new Error('network down'));
    await expect(deleteDraftListing(LISTING_ID)).resolves.toEqual({ storagePaths: [objectPath] });
  });

  it('surfaces structured dependencies and RPC state errors without storage cleanup', async () => {
    rpc.mockResolvedValueOnce({
      data: {
        deleted: false,
        reason: 'dependencies',
        dependencies: [{ table: 'applications', count: 2 }, { table: 'invitations', count: 1 }],
      },
      error: null,
    });
    const deletion = deleteDraftListing(LISTING_ID);
    await expect(deletion).rejects.toMatchObject({
      name: 'DraftListingHasDependenciesError',
      code: 'draft_listing_has_dependencies',
      dependencies: [{ table: 'applications', count: 2 }, { table: 'invitations', count: 1 }],
    });
    await expect(deletion).rejects.toBeInstanceOf(DraftListingHasDependenciesError);
    expect(remove).not.toHaveBeenCalled();

    rpc.mockResolvedValueOnce({ data: null, error: { message: 'only draft listings can be deleted' } });
    await expect(deleteDraftListing(LISTING_ID)).rejects.toMatchObject({ code: 'only draft listings can be deleted' });
    expect(remove).not.toHaveBeenCalled();
  });

  it('rejects invalid ids and malformed success receipts before treating deletion as complete', async () => {
    await expect(deleteDraftListing('not-a-uuid')).rejects.toMatchObject({ code: 'invalid_listing_id' });
    expect(rpc).not.toHaveBeenCalled();

    rpc.mockResolvedValueOnce({ data: { deleted: true, listing_id: LISTING_ID_2, storage_paths: [] }, error: null });
    await expect(deleteDraftListing(LISTING_ID)).rejects.toMatchObject({ code: 'invalid_draft_listing_delete_response' });
  });
});

describe('market photo preparation', () => {
  const option1 = {
    id: UNIT_PHOTO_1, unit_id: UNIT_ID,
    storage_path: `${UNIT_ID}/${UNIT_PHOTO_1}.jpg`, caption: 'Living', sort_order: 0, is_cover: true, width: null, height: null,
  };
  const option2 = {
    id: UNIT_PHOTO_2, unit_id: UNIT_ID,
    storage_path: `${UNIT_ID}/${UNIT_PHOTO_2}.png`, caption: 'Kitchen', sort_order: 1, is_cover: false, width: null, height: null,
  };
  function managedPhoto(id: string, unitPhotoId: string, publicPath: string | null, sortOrder: number) {
    return {
      id, listing_id: LISTING_ID, unit_photo_id: unitPhotoId, public_storage_path: publicPath,
      caption_snapshot: '', sort_order: sortOrder, is_cover: sortOrder === 0,
    };
  }
  function photoQuery(rows: () => unknown[]) {
    from.mockImplementation(() => {
      const query: { order?: ReturnType<typeof vi.fn> } = {};
      let orderCalls = 0;
      const order = vi.fn(() => {
        orderCalls += 1;
        return orderCalls === 1 ? query : Promise.resolve({ data: rows(), error: null });
      });
      query.order = order;
      const eq = vi.fn(() => query);
      const select = vi.fn(() => ({ eq }));
      return { select };
    });
  }
  function setPhotoResult(args: Record<string, unknown>) {
    const ids = args.p_unit_photo_ids as string[];
    return {
      data: ids.map((unitPhotoId, index) => ({
        photo_id: unitPhotoId === UNIT_PHOTO_1 ? LISTING_PHOTO_1 : LISTING_PHOTO_2,
        unit_photo_id: unitPhotoId, caption: '', sort_order: index, is_cover: index === 0,
      })),
      error: null,
    };
  }
  function selectionRpc() {
    rpc.mockImplementation(async (name: string) => {
      if (name === 'set_listing_photos') {
        return {
          data: [
            { photo_id: LISTING_PHOTO_1, unit_photo_id: UNIT_PHOTO_1, caption: '', sort_order: 0, is_cover: true },
            { photo_id: LISTING_PHOTO_2, unit_photo_id: UNIT_PHOTO_2, caption: '', sort_order: 1, is_cover: false },
          ], error: null,
        };
      }
      if (name === 'register_listing_photo_public_path') {
        return { data: { id: LISTING_PHOTO_1, public_path: `${LISTING_ID}/${LISTING_PHOTO_1}.jpg` }, error: null };
      }
      return { data: null, error: null };
    });
  }

  it('persists selection then downloads, validates and uploads only missing photos in order', async () => {
    const events: string[] = [];
    downloadOwnerPhoto.mockImplementation(async () => {
      events.push('download');
      return new Blob([JPEG_HEADER], { type: 'image/jpeg' });
    });
    upload.mockImplementation(async (path: string) => {
      events.push(`upload:${path}`);
      return { data: { path }, error: null };
    });
    rpc.mockImplementation(async (name: string, args: Record<string, unknown>) => {
      if (name === 'set_listing_photos') {
        events.push('set_listing_photos');
        return setPhotoResult(args);
      }
      if (name === 'register_listing_photo_public_path') {
        events.push(`register:${String(args.p_listing_photo_id)}`);
        return { data: { id: args.p_listing_photo_id, public_path: args.p_public_storage_path }, error: null };
      }
      return { data: null, error: null };
    });
    let reads = 0;
    photoQuery(() => {
      reads += 1;
      return [
        managedPhoto(LISTING_PHOTO_1, UNIT_PHOTO_1, null, 0),
        managedPhoto(LISTING_PHOTO_2, UNIT_PHOTO_2, `${LISTING_ID}/${LISTING_PHOTO_2}.png`, 1),
      ].map(row => reads > 1 && row.unit_photo_id === UNIT_PHOTO_1
        ? { ...row, public_storage_path: `${LISTING_ID}/${LISTING_PHOTO_1}.jpg` }
        : row);
    });

    const result = await prepareListingPhotos({
      listingId: LISTING_ID, unitId: UNIT_ID,
      unitPhotoIds: [UNIT_PHOTO_1, UNIT_PHOTO_2], unitPhotos: [option1, option2],
    });

    expect(events).toEqual([
      'set_listing_photos', 'download', `upload:${LISTING_ID}/${LISTING_PHOTO_1}.jpg`,
      `register:${LISTING_PHOTO_1}`,
    ]);
    expect(downloadOwnerPhoto).toHaveBeenCalledTimes(1);
    expect(downloadOwnerPhoto).toHaveBeenCalledWith(UNIT_ID, option1.storage_path, undefined);
    expect(upload).toHaveBeenCalledTimes(1);
    expect(upload).toHaveBeenCalledWith(`${LISTING_ID}/${LISTING_PHOTO_1}.jpg`, expect.any(Blob), {
      contentType: 'image/jpeg', cacheControl: '3600', upsert: true,
    });
    expect(result.failures).toEqual({});
    expect(result.photos).toHaveLength(2);
    expect(rpc).toHaveBeenCalledWith('set_listing_photos', {
      p_listing_id: LISTING_ID, p_unit_photo_ids: [UNIT_PHOTO_1, UNIT_PHOTO_2], p_cover_unit_photo_id: null,
    });
    await prepareListingPhotos({
      listingId: LISTING_ID, unitId: UNIT_ID,
      unitPhotoIds: [UNIT_PHOTO_1, UNIT_PHOTO_2], coverUnitPhotoId: UNIT_PHOTO_2,
      unitPhotos: [option1, option2],
    });
    expect(rpc).toHaveBeenCalledWith('set_listing_photos', expect.objectContaining({ p_cover_unit_photo_id: UNIT_PHOTO_2 }));
  });

  it('reuses every valid existing path on reorder without download, upload or register', async () => {
    selectionRpc();
    const rows = [
      managedPhoto(LISTING_PHOTO_2, UNIT_PHOTO_2, `${LISTING_ID}/${LISTING_PHOTO_2}.png`, 0),
      managedPhoto(LISTING_PHOTO_1, UNIT_PHOTO_1, `${LISTING_ID}/${LISTING_PHOTO_1}.jpg`, 1),
    ];
    photoQuery(() => rows);
    const progress: string[] = [];

    const result = await prepareListingPhotos({
      listingId: LISTING_ID, unitId: UNIT_ID,
      unitPhotoIds: [UNIT_PHOTO_2, UNIT_PHOTO_1], coverUnitPhotoId: UNIT_PHOTO_2,
      unitPhotos: [option1, option2],
      onProgress: item => progress.push(`${item.unitPhotoId}:${item.status}`),
    });

    expect(result.failures).toEqual({});
    expect(downloadOwnerPhoto).not.toHaveBeenCalled();
    expect(upload).not.toHaveBeenCalled();
    expect(rpc.mock.calls.filter(([name]) => name === 'register_listing_photo_public_path')).toHaveLength(0);
    expect(progress).toEqual([`${UNIT_PHOTO_2}:reused`, `${UNIT_PHOTO_1}:reused`]);
  });

  it('isolates invalid bytes and oversized originals while preparing other photos', async () => {
    selectionRpc();
    let currentRows = [
      managedPhoto(LISTING_PHOTO_1, UNIT_PHOTO_1, null, 0),
      managedPhoto(LISTING_PHOTO_2, UNIT_PHOTO_2, null, 1),
    ];
    photoQuery(() => currentRows);
    downloadOwnerPhoto.mockImplementation(async (_unitId: string, path: string) => new Blob([
      path.endsWith(`${UNIT_PHOTO_1}.jpg`) ? new TextEncoder().encode('not an image') : PNG_HEADER,
    ]));
    rpc.mockImplementation(async (name: string, args: Record<string, unknown>) => {
      if (name === 'set_listing_photos') return setPhotoResult(args);
      return { data: { id: args.p_listing_photo_id, public_path: args.p_public_storage_path }, error: null };
    });

    const result = await prepareListingPhotos({
      listingId: LISTING_ID, unitId: UNIT_ID,
      unitPhotoIds: [UNIT_PHOTO_1, UNIT_PHOTO_2], unitPhotos: [option1, option2],
    });

    expect(result.failures[UNIT_PHOTO_1]).toMatchObject({ code: 'unsupported photo format' });
    expect(result.failures[UNIT_PHOTO_2]).toBeUndefined();
    expect(upload).toHaveBeenCalledTimes(1);
    expect(upload.mock.calls[0][0]).toBe(`${LISTING_ID}/${LISTING_PHOTO_2}.png`);
    expect(rpc).toHaveBeenCalledWith('register_listing_photo_public_path', {
      p_listing_photo_id: LISTING_PHOTO_2, p_public_storage_path: `${LISTING_ID}/${LISTING_PHOTO_2}.png`,
    });

    currentRows = [managedPhoto(LISTING_PHOTO_1, UNIT_PHOTO_1, null, 0)];
    downloadOwnerPhoto.mockImplementationOnce(async () => new Blob([new Uint8Array(MARKET_PHOTO_MAX_BYTES + 1)]));
    await expect(prepareListingPhotos({
      listingId: LISTING_ID, unitId: UNIT_ID, unitPhotoIds: [UNIT_PHOTO_1], unitPhotos: [option1],
    })).resolves.toMatchObject({ failures: { [UNIT_PHOTO_1]: expect.objectContaining({ code: 'photo too large' }) } });
  });

  it('rejects traversal, foreign scopes, malformed UUIDs and unsafe public paths before network uploads', async () => {
    expect(safePublicPhotoPath(`${LISTING_ID}/../${LISTING_PHOTO_1}.jpg`)).toBeNull();
    expect(safePublicPhotoPath(`/${LISTING_ID}/${LISTING_PHOTO_1}.jpg`)).toBeNull();
    expect(safePublicPhotoPath(`${LISTING_ID}\\${LISTING_PHOTO_1}.jpg`)).toBeNull();
    expect(safePublicPhotoPath(`${LISTING_ID}/${LISTING_PHOTO_1}.svg`)).toBeNull();
    expect(safePublicPhotoPath(ORIGINAL_PATH)).toBeNull();
    expect(marketPhotoObjectPath(LISTING_ID, LISTING_PHOTO_1, 'jpg')).toBe(`${LISTING_ID}/${LISTING_PHOTO_1}.jpg`);
    expect(() => marketPhotoObjectPath('../' + LISTING_ID, LISTING_PHOTO_1, 'jpg')).toThrow();
    expect(() => marketPhotoObjectPath(LISTING_ID, '../../etc', 'jpg')).toThrow();
    expect(() => marketPhotoObjectPath(LISTING_ID, LISTING_PHOTO_1, 'svg')).toThrow();

    const foreignOption = { ...option1, storage_path: `${LISTING_ID}/${UNIT_PHOTO_1}.jpg` };
    await expect(prepareListingPhotos({
      listingId: LISTING_ID, unitId: UNIT_ID, unitPhotoIds: [UNIT_PHOTO_1], unitPhotos: [foreignOption],
    })).rejects.toMatchObject({ code: 'property_scope_mismatch' });
    expect(rpc).not.toHaveBeenCalled();
    expect(downloadOwnerPhoto).not.toHaveBeenCalled();
    expect(upload).not.toHaveBeenCalled();
  });
});
