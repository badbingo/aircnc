import { getSupabase } from './supabase';

export type InvitationStatus = 'pending' | 'accepted' | 'revoked' | 'expired';
export type InvitationPreviewStatus = InvitationStatus | 'not_found';

export type InvitationPreview = {
  status: InvitationPreviewStatus;
  unit_name: string | null;
  property_name: string | null;
  property_city: string | null;
  invited_email_hint: string | null;
  expires_at: string | null;
  property_id?: string | null;
  unit_id?: string | null;
  role?: 'tenant' | 'co_tenant' | null;
  offer?: RentalOfferPreview | null;
};

export type RentalOfferTerms = {
  monthly_rent: number | null;
  currency: string | null;
  deposit: number | null;
  starts_on: string | null;
  ends_on: string | null;
  payment_note: string | null;
  additional_terms: string | null;
};

export type RentalOfferRules = {
  rule_version_id: string;
  version: number;
  title: string;
  body: string;
  change_summary: string | null;
  effective_at: string | null;
};

export type RentalOfferPreview = {
  id: string;
  status: string;
  version: number;
  terms: RentalOfferTerms;
  terms_hash: string;
  rules: RentalOfferRules | null;
  rules_hash: string | null;
  requires_rule_confirmation: boolean;
  expires_at: string | null;
};

export type CreatedRentalOffer = {
  invitation_id: string;
  offer_id: string;
  property_id: string;
  unit_id: string | null;
  tenancy_id: string | null;
  email: string;
  role: 'tenant' | 'co_tenant';
  status: string;
  expires_at: string;
  created_at: string;
  token: string;
  terms_hash: string;
  rules_hash: string | null;
};

export type CreatedApplicationRentalOffer = CreatedRentalOffer & {
  application_id: string;
  listing_id: string;
};

export type InvitationRecord = {
  id: string;
  property_id?: string;
  unit_id: string | null;
  tenancy_id: string | null;
  email: string;
  role: 'tenant' | 'co_tenant';
  status: Exclude<InvitationStatus, 'expired'>;
  expires_at: string;
  accepted_at: string | null;
  revoked_at: string | null;
  created_at: string;
};

export type CreatedInvitation = InvitationRecord & { token: string };

export type TenantMember = {
  id: string;
  tenancy_id: string;
  user_id: string;
  role: 'tenant' | 'co_tenant';
  status: 'invited' | 'active' | 'removed';
  joined_at: string | null;
  removed_at: string | null;
  profile?: { display_name: string | null } | null;
};

export type AcceptanceResult = {
  tenancy_id: string;
  membership_id: string;
  unit_id: string | null;
  unit_name: string | null;
  property_id: string;
  property_name: string;
  role: string;
};

export type InvitationErrorCode =
  | 'notFound' | 'expired' | 'revoked' | 'used' | 'mismatch'
  | 'confirmationRequired' | 'termsChanged' | 'rulesChanged' | 'notPending'
  | 'activeTenancyExists' | 'rulesRequired' | 'invalidTerms'
  | 'applicationClosed' | 'applicationAlreadyAccepted' | 'applicantEmailUnavailable'
  | 'authentication' | 'network' | 'server';

export class InvitationError extends Error {
  code: InvitationErrorCode;

  constructor(code: InvitationErrorCode) {
    super(code);
    this.code = code;
  }
}

function errorText(error: unknown): string {
  if (!error || typeof error !== 'object') return String(error ?? '').toLowerCase();
  const candidate = error as { message?: unknown; details?: unknown; hint?: unknown; code?: unknown };
  return [candidate.message, candidate.details, candidate.hint, candidate.code]
    .filter(value => value != null)
    .join(' ')
    .toLowerCase();
}

function errorCode(error: unknown): InvitationErrorCode {
  const message = errorText(error);
  if (message.includes('rental_offer_confirmation_required')) return 'confirmationRequired';
  if (message.includes('rental_offer_terms_changed') || message.includes('terms_changed')) return 'termsChanged';
  if (message.includes('rental_offer_rules_changed') || message.includes('rules_changed')) return 'rulesChanged';
  if (message.includes('rental_offer_not_pending') || message.includes('not_pending')) return 'notPending';
  if (message.includes('active_tenancy_already_exists')) return 'activeTenancyExists';
  if (message.includes('application_closed_for_invitation')) return 'applicationClosed';
  if (message.includes('application_invitation_already_accepted')) return 'applicationAlreadyAccepted';
  if (message.includes('applicant_email_unavailable')) return 'applicantEmailUnavailable';
  if (message.includes('rental offer requires current house rules')) return 'rulesRequired';
  if (message.includes('invalid rental terms') || message.includes('invalid rental date range')
    || message.includes('invalid currency') || message.includes('rental terms are too length')) return 'invalidTerms';
  if (message.includes('invitation_not_found')) return 'notFound';
  if (message.includes('invitation_expired')) return 'expired';
  if (message.includes('invitation_revoked')) return 'revoked';
  if (message.includes('invitation_used')) return 'used';
  if (message.includes('email_mismatch')) return 'mismatch';
  if (message.includes('authentication_required') || message.includes('not authenticated') || message.includes('jwt')) return 'authentication';
  if (message.includes('fetch') || message.includes('network') || message.includes('load failed')) return 'network';
  return 'server';
}

function isMissingFunctionError(error: unknown): boolean {
  const message = errorText(error);
  return message.includes('could not find the function')
    || message.includes('function') && message.includes('does not exist')
    || message.includes('pgrst202')
    || message.includes('42883');
}

function asRecord(value: unknown): Record<string, unknown> | null {
  return value && typeof value === 'object' && !Array.isArray(value)
    ? value as Record<string, unknown>
    : null;
}

function nullableString(value: unknown): string | null {
  return value == null || value === '' ? null : String(value);
}

function nullableNumber(value: unknown): number | null {
  if (value == null || value === '') return null;
  const number = Number(value);
  return Number.isFinite(number) ? number : null;
}

function normalizeOffer(value: unknown): RentalOfferPreview | null {
  const raw = asRecord(value);
  if (!raw) return null;
  const terms = asRecord(raw.terms) ?? {};
  const rules = asRecord(raw.rules);
  return {
    id: String(raw.id ?? ''),
    status: String(raw.status ?? 'sent'),
    version: Number(raw.version ?? 1),
    terms: {
      monthly_rent: nullableNumber(terms.monthly_rent),
      currency: nullableString(terms.currency),
      deposit: nullableNumber(terms.deposit),
      starts_on: nullableString(terms.starts_on),
      ends_on: nullableString(terms.ends_on),
      payment_note: nullableString(terms.payment_note),
      additional_terms: nullableString(terms.additional_terms),
    },
    terms_hash: String(raw.terms_hash ?? ''),
    rules: rules ? {
      rule_version_id: String(rules.rule_version_id ?? ''),
      version: Number(rules.version ?? 1),
      title: String(rules.title ?? ''),
      body: String(rules.body ?? ''),
      change_summary: nullableString(rules.change_summary),
      effective_at: nullableString(rules.effective_at),
    } : null,
    rules_hash: nullableString(raw.rules_hash),
    requires_rule_confirmation: Boolean(raw.requires_rule_confirmation),
    expires_at: nullableString(raw.expires_at),
  };
}

function normalizePreview(value: unknown): InvitationPreview | null {
  const raw = asRecord(value);
  if (!raw) return null;
  return {
    status: String(raw.status ?? 'not_found') as InvitationPreviewStatus,
    unit_name: nullableString(raw.unit_name),
    property_name: nullableString(raw.property_name),
    property_city: nullableString(raw.property_city),
    invited_email_hint: nullableString(raw.invited_email_hint),
    expires_at: nullableString(raw.expires_at),
    property_id: nullableString(raw.property_id),
    unit_id: nullableString(raw.unit_id),
    role: nullableString(raw.role) as InvitationPreview['role'],
    offer: normalizeOffer(raw.offer),
  };
}

export async function previewInvitationDetails(token: string): Promise<InvitationPreview> {
  const { data, error } = await getSupabase().rpc('preview_invitation_details', { p_token: token });
  if (error) {
    if (!isMissingFunctionError(error)) throw new InvitationError(errorCode(error));
    const fallback = await getSupabase().rpc('preview_unit_invitation', { p_token: token });
    if (fallback.error) throw new InvitationError(errorCode(fallback.error));
    const row = (fallback.data as InvitationPreview[] | null)?.[0];
    if (!row) throw new InvitationError('notFound');
    return { ...row, offer: null };
  }
  const row = normalizePreview(Array.isArray(data) ? data[0] : data);
  if (!row) throw new InvitationError('notFound');
  return row;
}

export async function previewInvitation(token: string): Promise<InvitationPreview> {
  return previewInvitationDetails(token);
}

export async function acceptInvitation(token: string): Promise<AcceptanceResult> {
  const { data, error } = await getSupabase().rpc('accept_unit_invitation', { p_token: token });
  if (error) throw new InvitationError(errorCode(error));
  const row = (data as AcceptanceResult[] | null)?.[0];
  if (!row) throw new InvitationError('server');
  return row;
}

export type AcceptRentalOfferInput = {
  token: string;
  termsHash: string;
  rulesHash?: string | null;
  confirmed: boolean;
};

export async function acceptRentalOffer(input: AcceptRentalOfferInput): Promise<AcceptanceResult>;
export async function acceptRentalOffer(
  token: string,
  termsHash: string,
  rulesHash?: string | null,
  confirmed?: boolean,
): Promise<AcceptanceResult>;
export async function acceptRentalOffer(
  inputOrToken: AcceptRentalOfferInput | string,
  termsHash?: string,
  rulesHash: string | null = null,
  confirmed = false,
): Promise<AcceptanceResult> {
  const input = typeof inputOrToken === 'string'
    ? { token: inputOrToken, termsHash: termsHash ?? '', rulesHash, confirmed }
    : inputOrToken;
  const { data, error } = await getSupabase().rpc('accept_rental_offer', {
    p_token: input.token,
    p_terms_hash: input.termsHash,
    p_rules_hash: input.rulesHash ?? null,
    p_confirmed: input.confirmed,
  });
  if (error) throw new InvitationError(errorCode(error));
  const row = (data as AcceptanceResult[] | null)?.[0];
  if (!row) throw new InvitationError('server');
  return row;
}

export async function declineRentalOffer(token: string): Promise<void> {
  const { error } = await getSupabase().rpc('decline_rental_offer', { p_token: token });
  if (error) throw new InvitationError(errorCode(error));
}

export async function listInvitations(propertyId: string, unitId: string | null): Promise<InvitationRecord[]> {
  let query = getSupabase()
    .from('invitations')
    .select('id,property_id,unit_id,tenancy_id,email,role,status,expires_at,accepted_at,revoked_at,created_at')
    .eq('property_id', propertyId);
  // null is exact property/public scope. Aggregating every unit requires the
  // explicit listPropertyInvitations overview API.
  query = unitId === null ? query.is('unit_id', null) : query.eq('unit_id', unitId);
  const { data, error } = await query.order('created_at', { ascending: false });
  if (error) throw new InvitationError(errorCode(error));
  return (data ?? []) as InvitationRecord[];
}

export async function listPropertyInvitations(propertyId: string): Promise<InvitationRecord[]> {
  const { data, error } = await getSupabase()
    .from('invitations')
    .select('id,property_id,unit_id,tenancy_id,email,role,status,expires_at,accepted_at,revoked_at,created_at')
    .eq('property_id', propertyId)
    .order('created_at', { ascending: false });
  if (error) throw new InvitationError(errorCode(error));
  return (data ?? []) as InvitationRecord[];
}

export async function createInvitation(input: {
  propertyId: string;
  unitId: string | null;
  email: string;
  role: 'tenant' | 'co_tenant';
  expiresInSeconds: number;
  tenancyId?: string | null;
}): Promise<CreatedInvitation> {
  const { data, error } = await getSupabase().rpc('create_unit_invitation', {
    p_property_id: input.propertyId,
    p_unit_id: input.unitId,
    p_email: input.email,
    p_role: input.role,
    p_expires_in_seconds: input.expiresInSeconds,
    p_tenancy_id: input.tenancyId ?? null,
  });
  if (error) throw new InvitationError(errorCode(error));
  const row = (data as CreatedInvitation[] | null)?.[0];
  if (!row?.token) throw new InvitationError('server');
  return row;
}

export type RentalOfferTermsInput = {
  monthly_rent?: string | number | null;
  currency?: string | null;
  deposit?: string | number | null;
  starts_on?: string | null;
  ends_on?: string | null;
  payment_note?: string | null;
  additional_terms?: string | null;
};

export async function createRentalOffer(input: {
  propertyId: string;
  unitId: string | null;
  email: string;
  terms: RentalOfferTermsInput;
  ruleVersionId?: string | null;
  ruleTitle?: string | null;
  ruleBody?: string | null;
  ruleChangeSummary?: string | null;
  expiresInSeconds: number;
  role: 'tenant' | 'co_tenant';
  tenancyId?: string | null;
}): Promise<CreatedRentalOffer> {
  const { data, error } = await getSupabase().rpc('send_rental_offer', {
    p_property_id: input.propertyId,
    p_unit_id: input.unitId,
    p_email: input.email,
    p_terms: input.terms,
    p_rule_version_id: input.ruleVersionId ?? null,
    p_rule_title: input.ruleTitle?.trim() || null,
    p_rule_body: input.ruleBody?.trim() || null,
    p_rule_change_summary: input.ruleChangeSummary?.trim() || '',
    p_expires_in_seconds: input.expiresInSeconds,
    p_role: input.role,
    p_tenancy_id: input.tenancyId ?? null,
  });
  if (error) throw new InvitationError(errorCode(error));
  const row = (Array.isArray(data) ? data[0] : data) as CreatedRentalOffer | null;
  if (!row?.token) throw new InvitationError('server');
  return row;
}

export async function createRentalOfferForApplication(input: {
  applicationId: string;
  terms: RentalOfferTermsInput;
  ruleVersionId?: string | null;
  ruleTitle?: string | null;
  ruleBody?: string | null;
  ruleChangeSummary?: string | null;
  expiresInSeconds?: number;
  role?: 'tenant';
  tenancyId?: null;
}): Promise<CreatedApplicationRentalOffer> {
  const { data, error } = await getSupabase().rpc('create_rental_offer_for_application', {
    p_application_id: input.applicationId,
    p_terms: input.terms,
    p_rule_version_id: input.ruleVersionId ?? null,
    p_rule_title: input.ruleTitle?.trim() || null,
    p_rule_body: input.ruleBody?.trim() || null,
    p_rule_change_summary: input.ruleChangeSummary?.trim() || '',
    p_expires_in_seconds: input.expiresInSeconds ?? 604800,
    p_role: input.role ?? 'tenant',
    p_tenancy_id: input.tenancyId ?? null,
  });
  if (error) throw new InvitationError(errorCode(error));
  const row = (Array.isArray(data) ? data[0] : data) as CreatedApplicationRentalOffer | null;
  if (!row?.token || row.application_id !== input.applicationId) throw new InvitationError('server');
  return row;
}

export async function revokeInvitation(invitationId: string): Promise<void> {
  const { error } = await getSupabase().rpc('revoke_unit_invitation', { p_invitation_id: invitationId });
  if (error) throw new InvitationError(errorCode(error));
}

export async function listTenancies(propertyId: string, unitId: string | null): Promise<Array<{ id: string; status: string; starts_on: string | null; ends_on: string | null }>> {
  let query = getSupabase()
    .from('tenancies')
    .select('id,status,starts_on,ends_on')
    .eq('property_id', propertyId)
    .eq('status', 'active');
  query = unitId === null ? query.is('unit_id', null) : query.eq('unit_id', unitId);
  const { data, error } = await query.order('created_at', { ascending: false });
  if (error) throw new InvitationError(errorCode(error));
  return (data ?? []) as Array<{ id: string; status: string; starts_on: string | null; ends_on: string | null }>;
}

export async function listMembers(tenancyIds: string[]): Promise<TenantMember[]> {
  if (tenancyIds.length === 0) return [];
  const { data, error } = await getSupabase()
    .from('tenant_members')
    .select('id,tenancy_id,user_id,role,status,joined_at,removed_at,profile:profiles!tenant_members_user_id_fkey(display_name)')
    .in('tenancy_id', tenancyIds)
    .eq('status', 'active')
    .order('joined_at', { ascending: true });
  if (error) throw new InvitationError(errorCode(error));
  return (data ?? []).map(member => ({
    ...member,
    profile: Array.isArray(member.profile) ? member.profile[0] ?? null : member.profile ?? null,
  })) as TenantMember[];
}

export async function removeMember(memberId: string): Promise<void> {
  const { error } = await getSupabase()
    .from('tenant_members')
    .update({ status: 'removed', removed_at: new Date().toISOString() })
    .eq('id', memberId)
    .eq('status', 'active');
  if (error) throw new InvitationError(errorCode(error));
}

export async function endTenancy(tenancyId: string): Promise<void> {
  const { error } = await getSupabase()
    .from('tenancies')
    .update({ status: 'ended', ends_on: new Date().toISOString().slice(0, 10) })
    .eq('id', tenancyId)
    .eq('status', 'active');
  if (error) throw new InvitationError(errorCode(error));
}

export function invitationURL(token: string): string {
  const base = new URL('/invite', window.location.origin);
  base.hash = `token=${encodeURIComponent(token)}`;
  return base.toString();
}
