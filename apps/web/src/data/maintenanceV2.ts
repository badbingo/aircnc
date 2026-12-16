import { getSupabase } from './supabase';
import {
  MaintenanceError,
  normalizeMaintenanceError,
  type MaintenanceAttachment,
  type MaintenanceCategory,
  type MaintenanceEvent,
  type MaintenanceListItem,
  type MaintenanceRequest,
  type MaintenanceRole,
  type MaintenanceUrgency,
} from './maintenance';

// Task 6 data adapter. Every operation below calls an existing security-definer
// RPC. No direct table grants, payment operations or private-column selects are
// attempted. Response parsing is deliberately whitelist-based.

export type ApprovalStatus =
  | 'not_required' | 'info_requested' | 'pending_approval'
  | 'approved' | 'rejected' | 'revoked' | 'blocked';
export type QuoteStatus = 'not_requested' | 'requested' | 'received' | 'accepted' | 'rejected';
export type QuoteDecision = 'accepted' | 'rejected';
export type InformationRequestType = 'info' | 'quote';

export type MaintenancePolicy = {
  id: string;
  property_id: string;
  unit_id: string | null;
  tenancy_id: string | null;
  currency: string;
  per_request_limit: number;
  self_arrange_limit: number;
  tenant_can_self_arrange: boolean;
  quote_threshold: number;
  allowed_categories: MaintenanceCategory[];
  emergency_contact: string;
  emergency_instructions: string;
  emergency_self_arrange: boolean;
  emergency_quote_waiver: boolean;
  /** Owner-only. Always omitted for tenant projections, even in a malformed response. */
  notes?: string;
};

export type PolicyAssessment = {
  has_policy: boolean;
  currency: string | null;
  per_request_limit: number | null;
  self_arrange_limit: number | null;
  effective_self_limit: number | null;
  quote_threshold: number | null;
  amount: number | null;
  within_self_arrange_limit: boolean | null;
  within_per_request_limit: boolean | null;
  category_allowed: boolean | null;
  currency_matches: boolean | null;
  emergency_exception: boolean | null;
  quote_required: boolean;
  quote_received: boolean;
  quote_waived: boolean;
  self_arrange_permitted: boolean | null;
  can_tenant_self_approve: boolean;
  requires_landlord_approval: boolean;
  blocked_reasons: string[];
  next_action: string;
};

export type MaintenanceAuthorizationEvent = {
  id: string;
  action: string;
  actor_name: string;
  actor_role: MaintenanceRole;
  amount: number | null;
  currency: string | null;
  note: string;
  from_approval_status: string | null;
  to_approval_status: string | null;
  from_quote_status: string | null;
  to_quote_status: string | null;
  request_version: number;
  created_at: string;
};

export type MaintenanceRequestV2 = MaintenanceRequest & {
  estimated_amount: number | null;
  currency: string | null;
  vendor_name: string | null;
  vendor_contact: string | null;
  quote_reference: string | null;
  quote_amount: number | null;
  quote_status: QuoteStatus;
  approval_status: ApprovalStatus;
  requires_approval: boolean;
  requires_quote: boolean;
  can_self_arrange: boolean;
  workflow_version: number;
  approval_requested_at: string | null;
  last_decision_at: string | null;
  approved_amount: number | null;
  approved_currency: string | null;
  approved_at: string | null;
  policy: MaintenancePolicy | null;
  policy_assessment: PolicyAssessment | null;
  authorization_events: MaintenanceAuthorizationEvent[];
  represents_payment: false;
  /** Mutation RPCs return true when an equivalent terminal action was replayed. */
  duplicate?: boolean;
};

export type MaintenancePolicyResponse = {
  property_id?: string | null;
  unit_id: string | null;
  tenancy_id: string | null;
  unit_default: MaintenancePolicy | null;
  effective: MaintenancePolicy | null;
  has_tenancy_override: boolean;
};

export type HouseRuleVersion = {
  id: string;
  version: number;
  title: string;
  body: string;
  change_summary: string;
  published_at: string | null;
  effective_at: string | null;
  supersedes_version_id: string | null;
  confirmation_id: string | null;
  confirmed_at: string | null;
  confirmed: boolean;
  /** Present only for landlords in the RPC contract. */
  confirmation_count?: number | null;
};

export type HouseRules = {
  property_id?: string | null;
  unit_id: string | null;
  tenancy_id: string | null;
  viewer_role: MaintenanceRole;
  current_version: number | null;
  current_rule_id: string | null;
  needs_reconfirmation: boolean;
  versions: HouseRuleVersion[];
  is_legal_contract: false;
};

export type PolicyWrite = {
  currency: string;
  perRequestLimit: number;
  selfArrangeLimit: number;
  tenantCanSelfArrange: boolean;
  quoteThreshold: number;
  allowedCategories: MaintenanceCategory[];
  emergencyContact: string;
  emergencyInstructions: string;
  emergencySelfArrange: boolean;
  emergencyQuoteWaiver: boolean;
  notes: string;
};

export type InitialQuoteWrite = {
  estimatedAmount: number | null;
  currency: string;
  vendorName: string;
  vendorContact: string;
  quoteReference: string;
  quoteAmount: number | null;
};

export type QuoteWrite = {
  quoteAmount: number;
  currency: string;
  vendorName: string;
  vendorContact: string;
  quoteReference: string;
  note: string;
  expectedVersion: number;
};

export type ApprovalWrite = {
  amount: number;
  currency: string | null;
  note: string;
  expectedVersion: number;
};

export type MaintenanceV2ErrorCode =
  | ReturnType<typeof normalizeMaintenanceError>['code']
  | 'stale' | 'validation' | 'unsupported';

export class MaintenanceV2Error extends Error {
  code: MaintenanceV2ErrorCode;
  field?: string;
  serverMessage?: string;

  constructor(code: MaintenanceV2ErrorCode, message?: string, field?: string, serverMessage?: string) {
    super(message || code);
    this.name = 'MaintenanceV2Error';
    this.code = code;
    this.field = field;
    this.serverMessage = serverMessage;
  }
}

function record(value: unknown): Record<string, unknown> {
  return value && typeof value === 'object' && !Array.isArray(value)
    ? value as Record<string, unknown>
    : {};
}

function text(value: unknown): string {
  return typeof value === 'string' ? value : '';
}

function nullableText(value: unknown): string | null {
  return typeof value === 'string' && value ? value : null;
}

function numberValue(value: unknown): number | null {
  if (typeof value === 'number') return Number.isFinite(value) ? value : null;
  if (typeof value === 'string' && value.trim() !== '') {
    const parsed = Number(value);
    return Number.isFinite(parsed) ? parsed : null;
  }
  return null;
}

function booleanValue(value: unknown, fallback = false): boolean {
  return typeof value === 'boolean' ? value : fallback;
}

function rpcRow<T>(data: T | T[] | T[][] | null | undefined): T | null {
  if (data == null) return null;
  if (Array.isArray(data) && data.length === 1 && Array.isArray(data[0])) {
    return (data[0][0] as T | undefined) ?? null;
  }
  if (Array.isArray(data)) return (data[0] as T | undefined) ?? null;
  return data as T;
}

function errorText(error: unknown): string {
  const row = record(error);
  return [row.message, row.details, row.code, row.error_description]
    .filter((value): value is string => typeof value === 'string')
    .join(' ')
    .toLowerCase();
}

export function normalizeMaintenanceV2Error(error: unknown): MaintenanceV2Error {
  if (error instanceof MaintenanceV2Error) return error;
  const rawMessage = record(error).message;
  const serverMessage = typeof rawMessage === 'string' ? rawMessage.slice(0, 600) : undefined;
  const combined = errorText(error);
  if (/workflow changed|newer house-rule|40001/.test(combined)) {
    return new MaintenanceV2Error('stale', 'stale_version', undefined, serverMessage);
  }
  if (/could not find the function|schema cache|pgrst202|42883/.test(combined)) {
    return new MaintenanceV2Error('unsupported', 'rpc_not_available', undefined, serverMessage);
  }
  const normalized = normalizeMaintenanceError(error);
  return new MaintenanceV2Error(normalized.code, normalized.message, undefined, serverMessage);
}

async function callRpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const supabase = getSupabase();
  let result;
  try {
    result = await supabase.rpc(name, args);
  } catch (error) {
    throw normalizeMaintenanceV2Error(error);
  }
  if (result.error) throw normalizeMaintenanceV2Error(result.error);
  return result.data as T;
}

const MONEY_PATTERN = /^\d{1,12}(?:\.\d{1,2})?$/;
const CURRENCY_PATTERN = /^[A-Za-z]{3}$/;
const CATEGORIES: MaintenanceCategory[] = [
  'plumbing', 'electrical', 'heating_cooling', 'appliance',
  'lock_security', 'water_leak', 'pest', 'other',
];

export function parseMoneyInput(raw: string, allowZero = true): number | null {
  const value = raw.trim();
  if (!MONEY_PATTERN.test(value)) return null;
  const amount = Number(value);
  if (!Number.isFinite(amount) || amount > 9_999_999_999_999) return null;
  if (allowZero ? amount < 0 : amount <= 0) return null;
  return amount;
}

export function normalizeCurrencyInput(raw: string): string | null {
  const value = raw.trim().toUpperCase();
  return CURRENCY_PATTERN.test(value) ? value : null;
}

export function textLength(value: string): number {
  return Array.from(value.trim()).length;
}

function requireTextLimit(value: string, max: number, field: string, min = 0) {
  const length = textLength(value);
  if (length < min || length > max) {
    throw new MaintenanceV2Error('validation', `invalid_${field}`, field);
  }
}

function requireMoney(value: number, allowZero: boolean, field: string) {
  const valid = Number.isFinite(value)
    && value >= (allowZero ? 0 : 0.01)
    && Math.round(value * 100) === value * 100
    && value <= 9_999_999_999_999;
  if (!valid) throw new MaintenanceV2Error('validation', `invalid_${field}`, field);
}

export function validatePolicyWrite(input: PolicyWrite): void {
  requireMoney(input.perRequestLimit, true, 'perRequestLimit');
  requireMoney(input.selfArrangeLimit, true, 'selfArrangeLimit');
  requireMoney(input.quoteThreshold, true, 'quoteThreshold');
  if (input.selfArrangeLimit > input.perRequestLimit) {
    throw new MaintenanceV2Error('validation', 'limit_order', 'selfArrangeLimit');
  }
  if (!normalizeCurrencyInput(input.currency)) {
    throw new MaintenanceV2Error('validation', 'currency', 'currency');
  }
  if (input.allowedCategories.length === 0
    || input.allowedCategories.some(category => !CATEGORIES.includes(category))) {
    throw new MaintenanceV2Error('validation', 'categories', 'allowedCategories');
  }
  requireTextLimit(input.emergencyContact, 200, 'emergencyContact');
  requireTextLimit(input.emergencyInstructions, 2000, 'emergencyInstructions');
  requireTextLimit(input.notes, 4000, 'notes');
}

export function validateInitialQuoteWrite(input: InitialQuoteWrite): void {
  if (input.estimatedAmount !== null) requireMoney(input.estimatedAmount, false, 'estimatedAmount');
  if (input.quoteAmount !== null) requireMoney(input.quoteAmount, false, 'quoteAmount');
  if (input.estimatedAmount !== null || input.quoteAmount !== null) {
    if (!normalizeCurrencyInput(input.currency)) {
      throw new MaintenanceV2Error('validation', 'currency', 'currency');
    }
  }
  requireTextLimit(input.vendorName, 160, 'vendorName');
  requireTextLimit(input.vendorContact, 200, 'vendorContact');
  requireTextLimit(input.quoteReference, 160, 'quoteReference');
  if (input.estimatedAmount === null
    && (input.quoteAmount !== null || input.vendorName.trim()
      || input.vendorContact.trim() || input.quoteReference.trim())) {
    throw new MaintenanceV2Error('validation', 'estimatedRequired', 'estimatedAmount');
  }
}

export function validateQuoteWrite(input: QuoteWrite): void {
  requireMoney(input.quoteAmount, false, 'quoteAmount');
  if (!normalizeCurrencyInput(input.currency)) {
    throw new MaintenanceV2Error('validation', 'currency', 'currency');
  }
  requireTextLimit(input.vendorName, 160, 'vendorName');
  requireTextLimit(input.vendorContact, 200, 'vendorContact');
  requireTextLimit(input.quoteReference, 160, 'quoteReference');
  requireTextLimit(input.note, 2000, 'note');
  if (!Number.isInteger(input.expectedVersion) || input.expectedVersion < 0) {
    throw new MaintenanceV2Error('validation', 'expectedVersion', 'expectedVersion');
  }
}

export function validateApprovalWrite(input: ApprovalWrite): void {
  requireMoney(input.amount, false, 'amount');
  if (input.currency !== null && !normalizeCurrencyInput(input.currency)) {
    throw new MaintenanceV2Error('validation', 'currency', 'currency');
  }
  requireTextLimit(input.note, 2000, 'note');
  if (!Number.isInteger(input.expectedVersion) || input.expectedVersion < 0) {
    throw new MaintenanceV2Error('validation', 'expectedVersion', 'expectedVersion');
  }
}

export function validateDecisionNote(note: string, minimum: number, field = 'note'): void {
  requireTextLimit(note, 2000, field, minimum);
}

function parsePolicy(raw: unknown, role: MaintenanceRole): MaintenancePolicy | null {
  if (!raw || typeof raw !== 'object') return null;
  const row = record(raw);
  const id = text(row.id);
  const unitId = text(row.unit_id);
  if (!id || !unitId) throw new MaintenanceV2Error('response', 'invalid_policy');
  const policy: MaintenancePolicy = {
    id,
    property_id: text(row.property_id),
    unit_id: unitId,
    tenancy_id: nullableText(row.tenancy_id),
    currency: text(row.currency).toUpperCase(),
    per_request_limit: numberValue(row.per_request_limit) ?? 0,
    self_arrange_limit: numberValue(row.self_arrange_limit) ?? 0,
    tenant_can_self_arrange: booleanValue(row.tenant_can_self_arrange),
    quote_threshold: numberValue(row.quote_threshold) ?? 0,
    allowed_categories: Array.isArray(row.allowed_categories)
      ? row.allowed_categories.filter((value): value is MaintenanceCategory =>
        typeof value === 'string' && CATEGORIES.includes(value as MaintenanceCategory))
      : [],
    emergency_contact: text(row.emergency_contact),
    emergency_instructions: text(row.emergency_instructions),
    emergency_self_arrange: booleanValue(row.emergency_self_arrange),
    emergency_quote_waiver: booleanValue(row.emergency_quote_waiver),
  };
  // This is a second explicit privacy boundary after the RPC projection.
  if (role === 'landlord' && typeof row.notes === 'string') policy.notes = row.notes;
  return policy;
}

function parseAssessment(raw: unknown): PolicyAssessment | null {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const row = record(raw);
  return {
    has_policy: booleanValue(row.has_policy),
    currency: nullableText(row.currency),
    per_request_limit: numberValue(row.per_request_limit),
    self_arrange_limit: numberValue(row.self_arrange_limit),
    effective_self_limit: numberValue(row.effective_self_limit),
    quote_threshold: numberValue(row.quote_threshold),
    amount: numberValue(row.amount),
    within_self_arrange_limit: typeof row.within_self_arrange_limit === 'boolean' ? row.within_self_arrange_limit : null,
    within_per_request_limit: typeof row.within_per_request_limit === 'boolean' ? row.within_per_request_limit : null,
    category_allowed: typeof row.category_allowed === 'boolean' ? row.category_allowed : null,
    currency_matches: typeof row.currency_matches === 'boolean' ? row.currency_matches : null,
    emergency_exception: typeof row.emergency_exception === 'boolean' ? row.emergency_exception : null,
    quote_required: booleanValue(row.quote_required),
    quote_received: booleanValue(row.quote_received),
    quote_waived: booleanValue(row.quote_waived),
    self_arrange_permitted: typeof row.self_arrange_permitted === 'boolean' ? row.self_arrange_permitted : null,
    can_tenant_self_approve: booleanValue(row.can_tenant_self_approve),
    requires_landlord_approval: booleanValue(row.requires_landlord_approval),
    blocked_reasons: Array.isArray(row.blocked_reasons)
      ? row.blocked_reasons.filter((value): value is string => typeof value === 'string')
      : [],
    next_action: text(row.next_action),
  };
}

function parseAuthorizationEvents(raw: unknown): MaintenanceAuthorizationEvent[] {
  if (!Array.isArray(raw)) return [];
  return raw.flatMap((value): MaintenanceAuthorizationEvent[] => {
    const row = record(value);
    const id = text(row.id);
    const action = text(row.action);
    if (!id || !action) return [];
    return [{
      id,
      action,
      actor_name: text(row.actor_name),
      actor_role: row.actor_role === 'landlord' ? 'landlord' : 'tenant',
      amount: numberValue(row.amount),
      currency: nullableText(row.currency),
      note: text(row.note),
      from_approval_status: nullableText(row.from_approval_status),
      to_approval_status: nullableText(row.to_approval_status),
      from_quote_status: nullableText(row.from_quote_status),
      to_quote_status: nullableText(row.to_quote_status),
      request_version: numberValue(row.request_version) ?? 0,
      created_at: text(row.created_at),
    }];
  });
}

function parseAttachment(raw: unknown): MaintenanceAttachment | null {
  const row = record(raw);
  const id = text(row.id);
  if (!id) return null;
  return {
    id,
    mime_type: text(row.mime_type),
    size_bytes: numberValue(row.size_bytes),
    kind: text(row.kind) || 'photo',
    created_at: nullableText(row.created_at),
  };
}

function parseLegacyEvent(raw: unknown): MaintenanceEvent | null {
  const row = record(raw);
  const id = text(row.id);
  if (!id) return null;
  return {
    id,
    actor_id: nullableText(row.actor_id),
    actor_name: nullableText(row.actor_name),
    event_type: text(row.event_type),
    from_status: nullableText(row.from_status),
    to_status: nullableText(row.to_status),
    body: text(row.body),
    created_at: text(row.created_at),
    attachments: Array.isArray(row.attachments)
      ? row.attachments.map(parseAttachment).filter((item): item is MaintenanceAttachment => item !== null)
      : [],
  };
}

function parseRequestBase(raw: Record<string, unknown>): MaintenanceRequest {
  const property = record(raw.property);
  const unit = record(raw.unit);
  return {
    id: text(raw.id),
    reference: text(raw.reference),
    category: text(raw.category),
    urgency: text(raw.urgency),
    description: text(raw.description),
    access_window: nullableText(raw.access_window),
    status: text(raw.status),
    created_at: text(raw.created_at),
    last_event_at: text(raw.last_event_at),
    tenancy_id: text(raw.tenancy_id),
    unit_id: nullableText(raw.unit_id),
    property_id: text(raw.property_id),
    viewer_role: raw.viewer_role === 'landlord' ? 'landlord' : 'tenant',
    property: { id: text(property.id), name: text(property.name) },
    unit: unit.id ? { id: text(unit.id), name: text(unit.name) } : null,
    photo_count: numberValue(raw.photo_count) ?? 0,
    event_count: numberValue(raw.event_count) ?? 0,
    created_by: nullableText(raw.created_by),
    updated_at: nullableText(raw.updated_at),
    can_write: booleanValue(raw.can_write),
    events: Array.isArray(raw.events)
      ? raw.events.map(parseLegacyEvent).filter((item): item is MaintenanceEvent => item !== null)
      : [],
  };
}

export type MaintenanceContext = {
  /** Optional only for legacy real-unit callers; required for null/property scope. */
  propertyId?: string;
  unitId: string | null;
  /** Explicit property overview may open any unit's request in that property. */
  overview?: boolean;
  tenancyId?: string | null;
  role?: MaintenanceRole;
};

export function assertRequestV2Context(row: MaintenanceRequestV2, context: MaintenanceContext): void {
  if (!row.id) throw new MaintenanceError('not_found');
  if (context.propertyId && row.property_id !== context.propertyId) throw new MaintenanceError('not_found');
  if (!context.overview && row.unit_id !== context.unitId) throw new MaintenanceError('not_found');
  if (row.property.id && row.property.id !== row.property_id) throw new MaintenanceError('not_found');
  if (context.role && row.viewer_role !== context.role) throw new MaintenanceError('forbidden');
  if (row.viewer_role === 'tenant'
    && (!context.tenancyId || row.tenancy_id !== context.tenancyId)) {
    throw new MaintenanceError('not_found');
  }
}

function parseRequestV2(raw: unknown, requestId: string, context?: MaintenanceContext): MaintenanceRequestV2 {
  const row = record(raw);
  const base = parseRequestBase(row);
  if (!base.id || base.id !== requestId) throw new MaintenanceV2Error('response', 'invalid_request');
  const viewerRole = base.viewer_role;
  const parsed: MaintenanceRequestV2 = {
    ...base,
    estimated_amount: numberValue(row.estimated_amount),
    currency: nullableText(row.currency),
    vendor_name: nullableText(row.vendor_name),
    vendor_contact: nullableText(row.vendor_contact),
    quote_reference: nullableText(row.quote_reference),
    quote_amount: numberValue(row.quote_amount),
    quote_status: (['not_requested', 'requested', 'received', 'accepted', 'rejected'].includes(text(row.quote_status))
      ? text(row.quote_status) : 'not_requested') as QuoteStatus,
    approval_status: (['not_required', 'info_requested', 'pending_approval', 'approved', 'rejected', 'revoked', 'blocked'].includes(text(row.approval_status))
      ? text(row.approval_status) : 'not_required') as ApprovalStatus,
    requires_approval: booleanValue(row.requires_approval),
    requires_quote: booleanValue(row.requires_quote),
    can_self_arrange: booleanValue(row.can_self_arrange),
    workflow_version: numberValue(row.workflow_version) ?? 0,
    approval_requested_at: nullableText(row.approval_requested_at),
    last_decision_at: nullableText(row.last_decision_at),
    approved_amount: numberValue(row.approved_amount),
    approved_currency: nullableText(row.approved_currency),
    approved_at: nullableText(row.approved_at),
    policy: parsePolicy(row.policy, viewerRole),
    policy_assessment: parseAssessment(row.policy_assessment),
    authorization_events: parseAuthorizationEvents(row.authorization_events),
    represents_payment: false,
    duplicate: booleanValue(row.duplicate),
  };
  if (context) assertRequestV2Context(parsed, context);
  return parsed;
}

export async function getMaintenanceRequestV2(
  requestId: string,
  context?: MaintenanceContext,
): Promise<MaintenanceRequestV2 | null> {
  const data = await callRpc<unknown>('get_maintenance_request_v2', { p_request_id: requestId });
  const row = rpcRow(data);
  if (row == null) return null;
  return parseRequestV2(row, requestId, context);
}

async function mutationResult(
  name: string,
  args: Record<string, unknown>,
  requestId: string,
  context?: MaintenanceContext,
): Promise<MaintenanceRequestV2> {
  const data = await callRpc<unknown>(name, args);
  const row = rpcRow(data);
  if (row == null) throw new MaintenanceV2Error('response', 'empty_mutation_result');
  return parseRequestV2(row, requestId, context);
}

export async function requestMaintenanceApproval(input: {
  requestId: string; note?: string; expectedVersion: number; context?: MaintenanceContext;
}): Promise<MaintenanceRequestV2> {
  const note = input.note?.trim() ?? '';
  requireTextLimit(note, 2000, 'note');
  return mutationResult('request_maintenance_approval', {
    p_request_id: input.requestId,
    p_note: note,
    p_expected_version: input.expectedVersion,
  }, input.requestId, input.context);
}

export async function approveMaintenanceRequest(input: ApprovalWrite & {
  requestId: string; context?: MaintenanceContext;
}): Promise<MaintenanceRequestV2> {
  validateApprovalWrite(input);
  return mutationResult('approve_maintenance_request', {
    p_request_id: input.requestId,
    p_amount: input.amount,
    p_currency: input.currency,
    p_note: input.note.trim(),
    p_expected_version: input.expectedVersion,
  }, input.requestId, input.context);
}

export async function rejectMaintenanceRequest(input: {
  requestId: string; note: string; expectedVersion: number; context?: MaintenanceContext;
}): Promise<MaintenanceRequestV2> {
  validateDecisionNote(input.note, 3);
  return mutationResult('reject_maintenance_request', {
    p_request_id: input.requestId,
    p_note: input.note.trim(),
    p_expected_version: input.expectedVersion,
  }, input.requestId, input.context);
}

export async function revokeMaintenanceApproval(input: {
  requestId: string; note: string; expectedVersion: number; context?: MaintenanceContext;
}): Promise<MaintenanceRequestV2> {
  validateDecisionNote(input.note, 3);
  return mutationResult('revoke_maintenance_approval', {
    p_request_id: input.requestId,
    p_note: input.note.trim(),
    p_expected_version: input.expectedVersion,
  }, input.requestId, input.context);
}

export async function requestMaintenanceInfo(input: {
  requestId: string; note: string; expectedVersion: number;
  requestType: InformationRequestType; context?: MaintenanceContext;
}): Promise<MaintenanceRequestV2> {
  validateDecisionNote(input.note, 3);
  if (input.requestType !== 'info' && input.requestType !== 'quote') {
    throw new MaintenanceV2Error('validation', 'requestType', 'requestType');
  }
  return mutationResult('request_maintenance_info', {
    p_request_id: input.requestId,
    p_note: input.note.trim(),
    p_expected_version: input.expectedVersion,
    p_request_type: input.requestType,
  }, input.requestId, input.context);
}

export async function respondMaintenanceInfo(input: {
  requestId: string; note: string; expectedVersion: number; context?: MaintenanceContext;
}): Promise<MaintenanceRequestV2> {
  validateDecisionNote(input.note, 1);
  return mutationResult('respond_maintenance_info', {
    p_request_id: input.requestId,
    p_note: input.note.trim(),
    p_expected_version: input.expectedVersion,
  }, input.requestId, input.context);
}

export async function updateMaintenanceQuote(input: QuoteWrite & {
  requestId: string; context?: MaintenanceContext;
}): Promise<MaintenanceRequestV2> {
  validateQuoteWrite(input);
  return mutationResult('update_maintenance_quote', {
    p_request_id: input.requestId,
    p_quote_amount: input.quoteAmount,
    p_currency: normalizeCurrencyInput(input.currency),
    p_vendor_name: input.vendorName.trim() || null,
    p_vendor_contact: input.vendorContact.trim() || null,
    p_quote_reference: input.quoteReference.trim() || null,
    p_note: input.note.trim(),
    p_expected_version: input.expectedVersion,
  }, input.requestId, input.context);
}

export async function decideMaintenanceQuote(input: {
  requestId: string; decision: QuoteDecision; note: string;
  expectedVersion: number; context?: MaintenanceContext;
}): Promise<MaintenanceRequestV2> {
  if (input.decision !== 'accepted' && input.decision !== 'rejected') {
    throw new MaintenanceV2Error('validation', 'decision', 'decision');
  }
  validateDecisionNote(input.note, input.decision === 'rejected' ? 3 : 0);
  return mutationResult('decide_maintenance_quote', {
    p_request_id: input.requestId,
    p_decision: input.decision,
    p_note: input.note.trim(),
    p_expected_version: input.expectedVersion,
  }, input.requestId, input.context);
}

export async function submitMaintenanceRequestV2(input: {
  tenancyId: string;
  clientRequestId: string;
  category: MaintenanceCategory;
  description: string;
  urgency: MaintenanceUrgency;
  accessWindow?: string | null;
  attachments: Array<{
    storage_path: string; mime_type: string; size_bytes: number; kind: 'photo';
  }>;
  estimate: InitialQuoteWrite;
  context?: MaintenanceContext;
}): Promise<MaintenanceRequestV2 & { duplicate: boolean }> {
  validateInitialQuoteWrite(input.estimate);
  const data = await callRpc<unknown>('submit_maintenance_request_v2', {
    p_tenancy_id: input.tenancyId,
    p_client_request_id: input.clientRequestId,
    p_category: input.category,
    p_description: input.description,
    p_urgency: input.urgency,
    p_access_window: input.accessWindow?.trim() || null,
    p_attachments: input.attachments,
    p_estimated_amount: input.estimate.estimatedAmount,
    p_currency: input.estimate.estimatedAmount !== null
      ? normalizeCurrencyInput(input.estimate.currency) : null,
    p_vendor_name: input.estimate.vendorName.trim() || null,
    p_vendor_contact: input.estimate.vendorContact.trim() || null,
    p_quote_reference: input.estimate.quoteReference.trim() || null,
    p_quote_amount: input.estimate.quoteAmount,
    p_quote_status: input.estimate.quoteAmount !== null ? 'received' : null,
  });
  const row = rpcRow(data);
  if (row == null) throw new MaintenanceV2Error('response', 'empty_submit_result');
  const requestId = text(record(row).id);
  if (!requestId) throw new MaintenanceV2Error('response', 'invalid_submit_result');
  return {
    ...parseRequestV2(row, requestId, input.context),
    duplicate: booleanValue(record(row).duplicate),
  };
}

export async function getMaintenancePolicy(
  unitId: string | null,
  tenancyId: string | null,
  role: MaintenanceRole,
  propertyId?: string,
): Promise<MaintenancePolicyResponse | null> {
  const data = await callRpc<unknown>('get_maintenance_policy', {
    ...(propertyId ? { p_property_id: propertyId } : {}),
    p_unit_id: unitId,
    p_tenancy_id: tenancyId,
  });
  const row = rpcRow(data);
  if (row == null) return null;
  const value = record(row);
  if (nullableText(value.unit_id) !== unitId
    || propertyId && nullableText(value.property_id) !== propertyId) {
    throw new MaintenanceV2Error('response', 'invalid_policy_scope');
  }
  const responseTenancy = nullableText(value.tenancy_id);
  if (responseTenancy !== tenancyId) throw new MaintenanceV2Error('response', 'invalid_policy_scope');
  return {
    property_id: nullableText(value.property_id),
    unit_id: unitId,
    tenancy_id: responseTenancy,
    unit_default: parsePolicy(value.unit_default, role),
    effective: parsePolicy(value.effective, role),
    has_tenancy_override: booleanValue(value.has_tenancy_override),
  };
}

export async function upsertMaintenancePolicy(input: {
  propertyId?: string;
  unitId: string | null;
  tenancyId?: string | null;
  policy: PolicyWrite;
}): Promise<MaintenancePolicy> {
  validatePolicyWrite(input.policy);
  const data = await callRpc<unknown>('upsert_maintenance_policy', {
    ...(input.propertyId ? { p_property_id: input.propertyId } : {}),
    p_unit_id: input.unitId,
    p_tenancy_id: input.tenancyId ?? null,
    p_currency: normalizeCurrencyInput(input.policy.currency),
    p_per_request_limit: input.policy.perRequestLimit,
    p_self_arrange_limit: input.policy.selfArrangeLimit,
    p_tenant_can_self_arrange: input.policy.tenantCanSelfArrange,
    p_quote_threshold: input.policy.quoteThreshold,
    p_allowed_categories: [...new Set(input.policy.allowedCategories)],
    p_emergency_contact: input.policy.emergencyContact.trim(),
    p_emergency_instructions: input.policy.emergencyInstructions.trim(),
    p_emergency_self_arrange: input.policy.emergencySelfArrange,
    p_emergency_quote_waiver: input.policy.emergencyQuoteWaiver,
    p_notes: input.policy.notes.trim(),
  });
  const row = rpcRow(data);
  const policy = parsePolicy(row, 'landlord');
  if (!policy || policy.unit_id !== input.unitId
    || input.propertyId && policy.property_id !== input.propertyId
    || policy.tenancy_id !== (input.tenancyId ?? null)) {
    throw new MaintenanceV2Error('response', 'invalid_saved_policy');
  }
  return policy;
}

export function emptyPolicyDraft(currency = 'USD'): PolicyWrite {
  return {
    currency,
    perRequestLimit: 5000,
    selfArrangeLimit: 200,
    tenantCanSelfArrange: false,
    quoteThreshold: 500,
    allowedCategories: [...CATEGORIES],
    emergencyContact: '',
    emergencyInstructions: '',
    emergencySelfArrange: false,
    emergencyQuoteWaiver: false,
    notes: '',
  };
}

export function policyDraft(policy: MaintenancePolicy | null | undefined): PolicyWrite {
  if (!policy) return emptyPolicyDraft();
  return {
    currency: policy.currency || 'USD',
    perRequestLimit: policy.per_request_limit,
    selfArrangeLimit: policy.self_arrange_limit,
    tenantCanSelfArrange: policy.tenant_can_self_arrange,
    quoteThreshold: policy.quote_threshold,
    allowedCategories: policy.allowed_categories.length > 0
      ? [...policy.allowed_categories]
      : [...CATEGORIES],
    emergencyContact: policy.emergency_contact,
    emergencyInstructions: policy.emergency_instructions,
    emergencySelfArrange: policy.emergency_self_arrange,
    emergencyQuoteWaiver: policy.emergency_quote_waiver,
    notes: policy.notes ?? '',
  };
}

function parseHouseRuleVersion(raw: unknown, role: MaintenanceRole): HouseRuleVersion | null {
  const row = record(raw);
  const id = text(row.id);
  if (!id) return null;
  return {
    id,
    version: numberValue(row.version) ?? 0,
    title: text(row.title),
    body: text(row.body),
    change_summary: text(row.change_summary),
    published_at: nullableText(row.published_at),
    effective_at: nullableText(row.effective_at),
    supersedes_version_id: nullableText(row.supersedes_version_id),
    confirmation_id: nullableText(row.confirmation_id),
    confirmed_at: nullableText(row.confirmed_at),
    confirmed: booleanValue(row.confirmed),
    ...(role === 'landlord' && typeof row.confirmation_count === 'number'
      ? { confirmation_count: row.confirmation_count }
      : {}),
  };
}

export async function getHouseRules(input: {
  propertyId?: string; unitId: string | null; tenancyId?: string | null; role?: MaintenanceRole;
}): Promise<HouseRules | null> {
  const tenancyId = input.tenancyId ?? null;
  if (input.role === 'tenant' && !tenancyId) {
    throw new MaintenanceV2Error('validation', 'tenancy_required', 'tenancyId');
  }
  const data = await callRpc<unknown>('get_house_rules', {
    ...(input.propertyId ? { p_property_id: input.propertyId } : {}),
    p_unit_id: input.unitId,
    p_tenancy_id: tenancyId,
  });
  const row = rpcRow(data);
  if (row == null) return null;
  const value = record(row);
  if (nullableText(value.unit_id) !== input.unitId
    || input.propertyId && nullableText(value.property_id) !== input.propertyId) {
    throw new MaintenanceV2Error('response', 'invalid_rule_scope');
  }
  const viewerRole = value.viewer_role === 'landlord' ? 'landlord' : 'tenant';
  if (input.role && viewerRole !== input.role) throw new MaintenanceV2Error('forbidden', 'role_mismatch');
  const responseTenancy = nullableText(value.tenancy_id);
  if (input.role === 'tenant' && responseTenancy !== tenancyId) {
    throw new MaintenanceV2Error('response', 'invalid_rule_tenancy');
  }
  return {
    property_id: nullableText(value.property_id),
    unit_id: input.unitId,
    tenancy_id: responseTenancy,
    viewer_role: viewerRole,
    current_version: numberValue(value.current_version),
    current_rule_id: nullableText(value.current_rule_id),
    needs_reconfirmation: booleanValue(value.needs_reconfirmation),
    versions: Array.isArray(value.versions)
      ? value.versions.map(version => parseHouseRuleVersion(version, viewerRole))
        .filter((version): version is HouseRuleVersion => version !== null)
      : [],
    is_legal_contract: false,
  };
}

export function validateHouseRuleInput(input: { title: string; body: string; changeSummary: string }): void {
  requireTextLimit(input.title, 160, 'title', 1);
  requireTextLimit(input.body, 50000, 'body', 1);
  requireTextLimit(input.changeSummary, 1000, 'changeSummary');
}

export async function publishHouseRules(input: {
  propertyId?: string; unitId: string | null; title: string; body: string; changeSummary: string;
}): Promise<{ id: string; version: number; revision: boolean }> {
  validateHouseRuleInput(input);
  const data = await callRpc<unknown>('publish_house_rules', {
    ...(input.propertyId ? { p_property_id: input.propertyId } : {}),
    p_unit_id: input.unitId,
    p_title: input.title.trim(),
    p_body: input.body.trim(),
    p_change_summary: input.changeSummary.trim(),
  });
  const row = record(rpcRow(data));
  const id = text(row.id);
  if (!id || text(row.unit_id) !== input.unitId) {
    throw new MaintenanceV2Error('response', 'invalid_published_rule');
  }
  return {
    id,
    version: numberValue(row.version) ?? 0,
    revision: booleanValue(row.revision),
  };
}

export async function confirmHouseRules(input: {
  ruleVersionId: string; tenancyId: string;
}): Promise<{ confirmationId: string; confirmedAt: string | null; currentVersion: number | null; duplicate: boolean }> {
  if (!input.ruleVersionId || !input.tenancyId) {
    throw new MaintenanceV2Error('validation', 'confirmation_scope');
  }
  const data = await callRpc<unknown>('confirm_house_rules', {
    p_rule_version_id: input.ruleVersionId,
    p_tenancy_id: input.tenancyId,
  });
  const row = record(rpcRow(data));
  const confirmationId = text(row.confirmation_id);
  if (!confirmationId || text(row.rule_version_id) !== input.ruleVersionId
    || text(row.tenancy_id) !== input.tenancyId) {
    throw new MaintenanceV2Error('response', 'invalid_confirmation');
  }
  return {
    confirmationId,
    confirmedAt: nullableText(row.confirmed_at),
    currentVersion: numberValue(row.current_version),
    duplicate: booleanValue(row.duplicate),
  };
}

export function currentRequestAmount(request: Pick<MaintenanceRequestV2,
  'approved_amount' | 'approved_currency' | 'quote_amount' | 'estimated_amount' | 'currency'
>): { amount: number | null; currency: string | null; kind: 'approved' | 'quote' | 'estimate' | 'none' } {
  if (request.approved_amount != null) {
    return { amount: request.approved_amount, currency: request.approved_currency, kind: 'approved' };
  }
  if (request.quote_amount != null) {
    return { amount: request.quote_amount, currency: request.currency, kind: 'quote' };
  }
  if (request.estimated_amount != null) {
    return { amount: request.estimated_amount, currency: request.currency, kind: 'estimate' };
  }
  return { amount: null, currency: request.currency, kind: 'none' };
}

export function isV2Request(value: MaintenanceRequest | MaintenanceRequestV2 | null | undefined): value is MaintenanceRequestV2 {
  return Boolean(value && 'workflow_version' in value && typeof value.workflow_version === 'number');
}

// Re-exported for feature-local UI modules and tests.
export type {
  MaintenanceCategory, MaintenanceListItem, MaintenanceRole, MaintenanceUrgency,
};
