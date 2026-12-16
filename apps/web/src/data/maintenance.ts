import { getSupabase, readPublicSupabaseConfig } from './supabase';

export type MaintenanceCategory =
  | 'plumbing' | 'electrical' | 'heating_cooling' | 'appliance'
  | 'lock_security' | 'water_leak' | 'pest' | 'other';
export type MaintenanceUrgency = 'routine' | 'urgent' | 'emergency';
export type MaintenanceStatus = 'submitted' | 'in_progress' | 'resolved' | 'closed' | 'reopened' | 'cancelled';
export type MaintenanceAction = 'comment' | 'acknowledge' | 'resolve' | 'close' | 'reopen' | 'cancel';
export type MaintenanceEventType = 'submitted' | MaintenanceAction;
export type MaintenanceRole = 'landlord' | 'tenant';

export type MaintenanceRef = { id: string; name: string };

export type MaintenanceListItem = {
  id: string;
  reference: string;
  category: string;
  urgency: string;
  description: string;
  access_window: string | null;
  status: string;
  created_at: string;
  last_event_at: string;
  tenancy_id: string | null;
  unit_id: string | null;
  property_id: string;
  viewer_role: MaintenanceRole;
  can_write: boolean;
  property: MaintenanceRef;
  unit: MaintenanceRef | null;
  photo_count: number;
  event_count: number;
};

export type MaintenanceAttachment = {
  id: string;
  mime_type: string;
  size_bytes: number | null;
  kind: 'photo' | 'completion' | 'invoice' | string;
  created_at: string | null;
};

export type MaintenanceEvent = {
  id: string;
  actor_id: string | null;
  actor_name: string | null;
  event_type: string;
  from_status: string | null;
  to_status: string | null;
  body: string;
  created_at: string;
  attachments: MaintenanceAttachment[];
};

export type MaintenanceRequest = MaintenanceListItem & {
  created_by: string | null;
  updated_at?: string | null;
  events: MaintenanceEvent[];
};

export type MaintenanceAttachmentInput = {
  storage_path: string;
  mime_type: string;
  size_bytes: number;
  kind: 'photo';
};

export type MaintenanceSubmission = {
  id: string;
  reference: string;
  status: string;
  created_at: string | null;
  duplicate: boolean;
};

export type MaintenanceEventResult = {
  id: string;
  request_id: string;
  status?: string | null;
  created_at: string | null;
  duplicate: boolean;
};

export type MaintenanceErrorCode =
  | 'configuration' | 'network' | 'unauthorized' | 'forbidden' | 'not_found'
  | 'response' | 'input' | 'photo' | 'too_many_photos' | 'conflict'
  | 'resolution_required' | 'reopen_required' | 'rate_limit' | 'server';

export class MaintenanceError extends Error {
  code: MaintenanceErrorCode;

  constructor(code: MaintenanceErrorCode, message?: string) {
    super(message || code);
    this.name = 'MaintenanceError';
    this.code = code;
  }
}

function errorText(error: unknown): string {
  if (!error || typeof error !== 'object') return String(error ?? '');
  const row = error as { message?: unknown; details?: unknown; code?: unknown; error_description?: unknown };
  return [row.message, row.details, row.code, row.error_description]
    .filter(value => typeof value === 'string')
    .join(' ')
    .toLowerCase();
}

export function normalizeMaintenanceError(error: unknown): MaintenanceError {
  if (error instanceof MaintenanceError) return error;
  const text = errorText(error);
  let code: MaintenanceErrorCode = 'server';
  if (/failed to fetch|networkerror|network request failed|load failed|timeout|timed out|internet connection/.test(text)) code = 'network';
  if (/not authenticated|jwt|session|unauthorized|401/.test(text)) code = 'unauthorized';
  if (/rate limit|too many|retry after|429/.test(text)) code = 'rate_limit';
  if (/resolution note is required/.test(text)) code = 'resolution_required';
  if (/reopen reason|at least 5/.test(text)) code = 'reopen_required';
  if (/status changed|only submitted|only in-progress|only resolved|only resolved or closed|only the resident|only the landlord|invalid maintenance action|invalid status|cancelled maintenance|can be cancelled/.test(text)) code = 'conflict';
  if (/access denied|not found or access denied|doesn't exist|permission denied|42501|403/.test(text)) code = 'forbidden';
  if (/maintenance request not found|not accessible|not found|404|zero rows/.test(text)) code = 'not_found';
  if (/invalid maintenance description|description|access window|category|urgency|invalid input|23505|idempotency/.test(text)) code = 'input';
  if (/attachment|mime|size|photo|storage|upload/.test(text)) code = 'photo';
  if (/configuration|missing|not configured|42p01|could not find the function|schema cache/.test(text)) code = 'configuration';
  return new MaintenanceError(code, text || undefined);
}

function jsonRows<T>(data: T | T[] | T[][] | null | undefined): T[] {
  if (Array.isArray(data) && data.length === 1 && Array.isArray(data[0])) return data[0] as T[];
  return (Array.isArray(data) ? data : data ? [data] : []) as T[];
}

function rpcRow<T>(data: T | T[] | T[][] | null | undefined): T | null {
  if (data == null) return null;
  if (Array.isArray(data) && data.length === 1 && Array.isArray(data[0])) {
    return (data[0][0] as T | undefined) ?? null;
  }
  if (Array.isArray(data)) return (data[0] as T | undefined) ?? null;
  return data as T;
}

async function maintenanceRpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const supabase = getSupabase();
  let result;
  try {
    result = await supabase.rpc(name, args);
  } catch (error) {
    throw normalizeMaintenanceError(error);
  }
  if (result.error) throw normalizeMaintenanceError(result.error);
  return result.data as T;
}

export function newClientId(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') return crypto.randomUUID();
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = Array.from(bytes, byte => byte.toString(16).padStart(2, '0')).join('');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

export type MaintenanceScope = {
  /** Required for property/public scope; legacy real-unit callers may omit it. */
  propertyId?: string;
  /** Exact unit/public scope. `overview` is only for an explicit property overview. */
  unitId: string | null;
  overview?: boolean;
  tenancyId?: string | null;
};

/** Older unit-only callers remain valid for real units, never for null scope. */
export type LegacyMaintenanceScope = { unitId: string; tenancyId?: string | null };
export type MaintenanceContextInput = MaintenanceScope | LegacyMaintenanceScope | string;

function normalizeMaintenanceContext(context: MaintenanceContextInput): {
  propertyId: string | null;
  unitId: string | null;
  overview: boolean;
  tenancyId: string | null | undefined;
} {
  if (typeof context === 'string') return { propertyId: null, unitId: context, overview: false, tenancyId: null };
  return {
    propertyId: 'propertyId' in context ? context.propertyId ?? null : null,
    unitId: context.unitId,
    overview: 'overview' in context && context.overview === true,
    tenancyId: context.tenancyId,
  };
}

export function maintenanceRowMatchesScope(
  row: Pick<MaintenanceListItem, 'property_id' | 'unit_id'>,
  context: MaintenanceContextInput,
): boolean {
  const scope = normalizeMaintenanceContext(context);
  if (scope.propertyId && row.property_id !== scope.propertyId) return false;
  return scope.overview || row.unit_id === scope.unitId;
}

async function resolvePropertyIdForUnit(unitId: string): Promise<string> {
  const { data, error } = await getSupabase()
    .from('units')
    .select('property_id')
    .eq('id', unitId)
    .maybeSingle();
  if (error) throw normalizeMaintenanceError(error);
  const propertyId = data?.property_id;
  if (typeof propertyId !== 'string' || !propertyId) {
    throw new MaintenanceError('not_found', 'property_id could not be resolved for unit');
  }
  return propertyId;
}

export async function listMaintenanceRequests(
  context: MaintenanceContextInput,
  legacyTenancyId?: string | null,
): Promise<MaintenanceListItem[]> {
  const scope = normalizeMaintenanceContext(context);
  let propertyId = scope.propertyId;
  if (!propertyId && scope.unitId) propertyId = await resolvePropertyIdForUnit(scope.unitId);
  if (!propertyId) {
    throw new MaintenanceError('not_found', 'property_id is required for property/public maintenance scope');
  }
  const data = await maintenanceRpc<MaintenanceListItem[] | MaintenanceListItem[][] | null>(
    'list_maintenance_requests', {
      // p_scope makes public/null exact on servers that support it. The
      // client filter below remains defense-in-depth for older responses.
      p_property_id: propertyId,
      p_unit_id: scope.overview ? null : scope.unitId,
      p_scope: scope.overview ? 'property_all' : scope.unitId === null ? 'public' : 'unit',
    },
  );
  const rows = jsonRows<MaintenanceListItem>(data);
  const tenancyId = scope.tenancyId ?? legacyTenancyId;
  return rows.filter(row => {
    if (!row?.id || row.property?.id && row.property.id !== row.property_id) return false;
    if (!maintenanceRowMatchesScope(row, context)) return false;
    // Landlords intentionally retain read-only history for earlier tenancies
    // of this scope. Residents see their current tenancy plus NULL-tenancy
    // property/shared rows in the exact property/unit scope; SQL remains the
    // authorization boundary for those rows.
    if (row.viewer_role === 'landlord' || row.tenancy_id == null) return true;
    return Boolean(tenancyId && row.tenancy_id === tenancyId);
  });
}

export function canWriteMaintenanceRequest(
  row: Pick<MaintenanceRequest, 'viewer_role' | 'can_write' | 'tenancy_id' | 'unit_id' | 'property_id'> & { status?: string },
  context: MaintenanceContextInput,
): boolean {
  if (row.status === 'cancelled' || !row.can_write || !maintenanceRowMatchesScope(row, context)) return false;
  if (row.viewer_role === 'tenant' && row.tenancy_id != null) {
    const tenancyId = normalizeMaintenanceContext(context).tenancyId;
    return Boolean(tenancyId && row.tenancy_id === tenancyId);
  }
  // Property-scoped landlord memberships and NULL-tenancy shared requests use
  // the RPC's can_write flag, which is authoritative for lifecycle permissions.
  return row.can_write;
}

export function canReadMaintenanceRequest(
  row: Pick<MaintenanceRequest, 'viewer_role' | 'tenancy_id' | 'unit_id' | 'property_id' | 'property'>,
  context: MaintenanceContextInput,
): boolean {
  if (!maintenanceRowMatchesScope(row, context)) return false;
  if (row.property?.id && row.property.id !== row.property_id) return false;
  if (row.viewer_role === 'tenant' && row.tenancy_id != null) {
    const tenancyId = normalizeMaintenanceContext(context).tenancyId;
    return Boolean(tenancyId && row.tenancy_id === tenancyId);
  }
  return true;
}

export async function getMaintenanceRequest(
  requestId: string,
  context?: MaintenanceContextInput,
): Promise<MaintenanceRequest | null> {
  const data = await maintenanceRpc<MaintenanceRequest | MaintenanceRequest[] | MaintenanceRequest[][] | null>(
    'get_maintenance_request', { p_request_id: requestId },
  );
  const row = rpcRow<MaintenanceRequest>(data);
  if (!row) return null;
  if (row.id !== requestId || (context && !canReadMaintenanceRequest(row, context))) {
    throw new MaintenanceError('not_found');
  }
  return { ...row, events: Array.isArray(row.events) ? row.events : [] };
}

export async function submitMaintenanceRequest(input: {
  tenancyId: string;
  clientRequestId: string;
  category: MaintenanceCategory;
  description: string;
  urgency: MaintenanceUrgency;
  accessWindow?: string | null;
  attachments: MaintenanceAttachmentInput[];
}): Promise<MaintenanceSubmission> {
  const data = await maintenanceRpc<MaintenanceSubmission | MaintenanceSubmission[] | null>(
    'submit_maintenance_request',
    {
      p_tenancy_id: input.tenancyId,
      p_client_request_id: input.clientRequestId,
      p_category: input.category,
      p_description: input.description,
      p_urgency: input.urgency,
      p_access_window: input.accessWindow?.trim() || null,
      p_attachments: input.attachments,
    },
  );
  const row = rpcRow<MaintenanceSubmission>(data);
  if (!row?.id) throw new MaintenanceError('response');
  return row;
}

export async function submitLandlordMaintenanceRequest(input: {
  propertyId: string;
  unitId: string | null;
  clientRequestId: string;
  category: MaintenanceCategory;
  description: string;
  urgency: MaintenanceUrgency;
  accessWindow?: string | null;
  attachments: MaintenanceAttachmentInput[];
}): Promise<MaintenanceSubmission> {
  if (!input.propertyId) throw new MaintenanceError('not_found', 'property_id is required for landlord maintenance');
  const data = await maintenanceRpc<MaintenanceSubmission | MaintenanceSubmission[] | null>(
    'submit_landlord_maintenance_request',
    {
      p_property_id: input.propertyId,
      p_unit_id: input.unitId,
      p_client_request_id: input.clientRequestId,
      p_category: input.category,
      p_description: input.description,
      p_urgency: input.urgency,
      p_access_window: input.accessWindow?.trim() || null,
      p_attachments: input.attachments,
    },
  );
  const row = rpcRow<MaintenanceSubmission>(data);
  if (!row?.id) throw new MaintenanceError('response');
  return row;
}

export async function addMaintenanceEvent(input: {
  requestId: string;
  clientEventId: string;
  action: MaintenanceAction;
  body?: string;
  expectedStatus?: MaintenanceStatus | null;
  attachments?: MaintenanceAttachmentInput[];
}): Promise<MaintenanceEventResult> {
  const data = await maintenanceRpc<MaintenanceEventResult | MaintenanceEventResult[] | null>(
    'add_maintenance_event',
    {
      p_request_id: input.requestId,
      p_client_event_id: input.clientEventId,
      p_action: input.action,
      p_body: input.body?.trim() || '',
      p_expected_status: input.expectedStatus ?? null,
      p_attachments: input.attachments ?? [],
    },
  );
  const row = rpcRow<MaintenanceEventResult>(data);
  if (!row?.id) throw new MaintenanceError('response');
  return row;
}

export const MAX_MAINTENANCE_FILE_BYTES = 10 * 1024 * 1024;
export const MAX_MAINTENANCE_PHOTOS = 6;

export function validMaintenancePhoto(file: File): boolean {
  return ['image/jpeg', 'image/png', 'image/webp'].includes(file.type)
    && file.size > 0 && file.size <= MAX_MAINTENANCE_FILE_BYTES;
}

export function maintenanceFileExtension(mimeType: string): 'jpg' | 'png' | 'webp' | 'pdf' | null {
  if (mimeType === 'image/jpeg') return 'jpg';
  if (mimeType === 'image/png') return 'png';
  if (mimeType === 'image/webp') return 'webp';
  if (mimeType === 'application/pdf') return 'pdf';
  return null;
}

function encodedStoragePath(path: string): string {
  if (!path.split('/').every(Boolean) || path.includes('..')) throw new MaintenanceError('photo');
  return path.split('/').map(encodeURIComponent).join('/');
}

export function newMaintenanceStoragePath(scopeId: string, userId: string, file: File): string {
  const extension = maintenanceFileExtension(file.type);
  if (!extension || !scopeId) throw new MaintenanceError('photo');
  return `${scopeId}/${userId}/${newClientId()}.${extension}`;
}

export async function uploadMaintenanceFile(
  scopeId: string,
  userId: string,
  file: File,
  existingPath?: string | null,
): Promise<string> {
  const extension = maintenanceFileExtension(file.type);
  if (!extension || file.size <= 0 || file.size > MAX_MAINTENANCE_FILE_BYTES || !scopeId) throw new MaintenanceError('photo');
  const storagePath = existingPath || newMaintenanceStoragePath(scopeId, userId, file);
  const supabase = getSupabase();
  const { data: sessionData, error: sessionError } = await supabase.auth.getSession();
  if (sessionError) throw normalizeMaintenanceError(sessionError);
  const token = sessionData.session?.access_token;
  if (!token) throw new MaintenanceError('unauthorized');
  const config = readPublicSupabaseConfig();
  let response: Response;
  try {
    response = await fetch(`${config.url}/storage/v1/object/maintenance-files/${encodedStoragePath(storagePath)}`, {
      method: 'POST',
      headers: {
        apikey: config.anonKey,
        Authorization: `Bearer ${token}`,
        'Content-Type': file.type,
        // The bucket permits replacing an unreferenced object owned by the
        // uploader. A random path makes an uncertain-response retry safe.
        'x-upsert': 'true',
      },
      body: file,
      cache: 'no-store',
    });
  } catch (error) {
    throw normalizeMaintenanceError(error);
  }
  if (!response.ok) {
    if (response.status === 401) throw new MaintenanceError('unauthorized');
    if (response.status === 403) throw new MaintenanceError('forbidden');
    if (response.status === 429) throw new MaintenanceError('rate_limit');
    if (response.status === 413 || response.status === 415) throw new MaintenanceError('photo');
    throw new MaintenanceError('network', `upload_failed_${response.status}`);
  }
  return storagePath;
}

export async function getMaintenanceAttachmentAccess(attachmentId: string): Promise<{
  storage_path: string; mime_type: string; size_bytes: number; kind: string;
}> {
  const data = await maintenanceRpc<{
    storage_path: string; mime_type: string; size_bytes: number; kind: string;
  }[] | { storage_path: string; mime_type: string; size_bytes: number; kind: string } | null>(
    'get_maintenance_attachment_access', { p_attachment_id: attachmentId },
  );
  const row = rpcRow(data);
  if (!row?.storage_path) throw new MaintenanceError('forbidden');
  return row;
}

export async function downloadMaintenanceAttachment(attachmentId: string): Promise<Blob> {
  const access = await getMaintenanceAttachmentAccess(attachmentId);
  const supabase = getSupabase();
  const { data: sessionData, error: sessionError } = await supabase.auth.getSession();
  if (sessionError) throw normalizeMaintenanceError(sessionError);
  const token = sessionData.session?.access_token;
  if (!token) throw new MaintenanceError('unauthorized');
  const config = readPublicSupabaseConfig();
  let response: Response;
  try {
    response = await fetch(
      `${config.url}/storage/v1/object/authenticated/maintenance-files/${encodedStoragePath(access.storage_path)}`,
      { headers: { apikey: config.anonKey, Authorization: `Bearer ${token}` }, cache: 'no-store' },
    );
  } catch (error) {
    throw normalizeMaintenanceError(error);
  }
  if (!response.ok) {
    if (response.status === 401) throw new MaintenanceError('unauthorized');
    if (response.status === 403 || response.status === 404) throw new MaintenanceError('forbidden');
    throw new MaintenanceError('network', `download_failed_${response.status}`);
  }
  return response.blob();
}
