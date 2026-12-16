import { getSupabase } from './supabase';

export const NOTIFICATION_REQUEST_TIMEOUT_MS = 15_000;

export type NotificationCategory = 'message' | 'maintenance' | 'invitation' | 'system';
export type NotificationResourceType = 'message' | 'maintenance_request' | 'invitation';
export type NotificationPreferenceChannel = 'push' | 'email';

/** Unknown server values are retained as strings so a future category/resource
 * cannot crash the inbox. Navigation still requires a known resource type. */
export type Notification = {
  id: string;
  category: NotificationCategory | string;
  kind: string;
  title_key: string;
  body_key: string;
  body_params: { reference?: string };
  resource_type: NotificationResourceType | string;
  resource_id: string;
  property_id?: string | null;
  tenancy_id: string | null;
  unit_id: string | null;
  read_at: string | null;
  created_at: string | null;
  can_open: boolean;
};

export type NotificationPreference = {
  category: NotificationCategory | string;
  channel: NotificationPreferenceChannel | string;
  enabled: boolean;
};

export type NotificationErrorCode =
  | 'configuration' | 'network' | 'timeout' | 'unauthorized'
  | 'forbidden' | 'not_found' | 'invalid' | 'rate_limit' | 'server';

export class NotificationError extends Error {
  code: NotificationErrorCode;

  constructor(code: NotificationErrorCode, message?: string) {
    super(message || code);
    this.name = 'NotificationError';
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

export function normalizeNotificationError(error: unknown): NotificationError {
  if (error instanceof NotificationError) return error;
  const text = errorText(error);
  let code: NotificationErrorCode = 'server';
  if (/abort|timeout|timed out/.test(text)) code = 'timeout';
  else if (/failed to fetch|networkerror|network request failed|load failed|internet connection/.test(text)) code = 'network';
  else if (/not authenticated|jwt|session|unauthorized|401|42501/.test(text)) code = 'unauthorized';
  else if (/rate limit|too many|retry after|429/.test(text)) code = 'rate_limit';
  else if (/invalid notification|invalid notification preference|invalid input|22p02|23514|400/.test(text)) code = 'invalid';
  else if (/not found|404|zero rows/.test(text)) code = 'not_found';
  else if (/permission denied|access denied|forbidden|403/.test(text)) code = 'forbidden';
  else if (/configuration|not configured|42p01|could not find the function|schema cache/.test(text)) code = 'configuration';
  return new NotificationError(code, text || undefined);
}

function jsonRows<T>(data: T | T[] | T[][] | null | undefined): T[] {
  if (Array.isArray(data) && data.length === 1 && Array.isArray(data[0])) return data[0] as T[];
  return (Array.isArray(data) ? data : data ? [data] : []) as T[];
}

function textOrNull(value: unknown): string | null {
  return typeof value === 'string' && value.length > 0 ? value : null;
}

function timestampOrNull(value: unknown): string | null {
  const text = textOrNull(value);
  return text && !Number.isNaN(Date.parse(text)) ? text : null;
}

function booleanValue(value: unknown): boolean {
  return value === true || value === 'true' || value === 1 || value === '1';
}

/** Accepts JSON body_params only as an object. Only `reference` survives;
 * arbitrary keys, nested values, HTML and source text never reach the UI. */
export function safeNotificationParams(value: unknown): { reference?: string } {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return {};
  const reference = (value as Record<string, unknown>).reference;
  if (typeof reference !== 'string') return {};
  const trimmed = reference.trim();
  return trimmed ? { reference: trimmed.slice(0, 80) } : {};
}

export function parseNotification(value: unknown): Notification | null {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return null;
  const row = value as Record<string, unknown>;
  const id = textOrNull(row.id);
  const resourceId = textOrNull(row.resource_id);
  const titleKey = textOrNull(row.title_key);
  const bodyKey = textOrNull(row.body_key);
  const category = textOrNull(row.category);
  const resourceType = textOrNull(row.resource_type);
  if (!id || !resourceId || !titleKey || !bodyKey || !category || !resourceType) return null;
  return {
    id,
    category,
    kind: typeof row.kind === 'string' ? row.kind : '',
    title_key: titleKey,
    body_key: bodyKey,
    body_params: safeNotificationParams(row.body_params),
    resource_type: resourceType,
    resource_id: resourceId,
    property_id: textOrNull(row.property_id),
    tenancy_id: textOrNull(row.tenancy_id),
    unit_id: textOrNull(row.unit_id),
    read_at: timestampOrNull(row.read_at),
    created_at: timestampOrNull(row.created_at),
    can_open: booleanValue(row.can_open),
  };
}

export function parseNotificationPreference(value: unknown): NotificationPreference | null {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return null;
  const row = value as Record<string, unknown>;
  const category = textOrNull(row.category);
  const channel = textOrNull(row.channel);
  if (!category || !channel) return null;
  return { category, channel, enabled: booleanValue(row.enabled) };
}

async function notificationRpc<T>(
  name: string,
  args: Record<string, unknown>,
  signal?: AbortSignal,
): Promise<T> {
  if (signal?.aborted) throw new NotificationError('timeout', 'aborted');
  let timeout: ReturnType<typeof setTimeout> | undefined;
  let result: { data: T | null; error: unknown };
  let rejectAborted: ((error: Error) => void) | undefined;
  const aborted = new Promise<never>((_, reject) => { rejectAborted = reject; });
  const abort = () => rejectAborted?.(new NotificationError('timeout', 'aborted'));
  signal?.addEventListener('abort', abort, { once: true });
  if (signal?.aborted) abort();
  const timeoutPromise = new Promise<never>((_, reject) => {
    timeout = setTimeout(() => reject(new NotificationError('timeout', 'timeout')), NOTIFICATION_REQUEST_TIMEOUT_MS);
  });
  try {
    const supabase = getSupabase();
    const request = Promise.resolve(supabase.rpc(name, args) as PromiseLike<{ data: T | null; error: unknown }>);
    result = await Promise.race([request, timeoutPromise, aborted]);
  } catch (error) {
    throw normalizeNotificationError(error);
  } finally {
    if (timeout) clearTimeout(timeout);
    signal?.removeEventListener('abort', abort);
  }
  if (result.error) throw normalizeNotificationError(result.error);
  return result.data as T;
}

export async function getNotificationInbox(input: {
  limit?: number;
  before?: string | null;
  signal?: AbortSignal;
} = {}): Promise<Notification[]> {
  const limit = input.limit ?? 30;
  if (!Number.isInteger(limit) || limit < 1 || limit > 100) throw new NotificationError('invalid');
  const data = await notificationRpc<unknown>('get_notification_inbox', {
    p_limit: limit,
    p_before: input.before ?? null,
  }, input.signal);
  return jsonRows<unknown>(data).map(parseNotification).filter((row): row is Notification => row !== null);
}

export async function getNotificationUnreadCount(signal?: AbortSignal): Promise<number> {
  const data = await notificationRpc<unknown>('get_notification_unread_count', {}, signal);
  const row = jsonRows<unknown>(data)[0];
  if (!row || typeof row !== 'object') return 0;
  const raw = (row as Record<string, unknown>).unread_count;
  // PostgREST may encode bigint as a string or number. Clamp only to the safe
  // integer range used by the badge; the authoritative count stays server-side.
  const count = typeof raw === 'number' ? raw : typeof raw === 'string' ? Number(raw) : NaN;
  if (!Number.isFinite(count) || count < 0) return 0;
  return Math.min(Number.MAX_SAFE_INTEGER, Math.trunc(count));
}

/** Empty array is meaningful: the notification does not exist or its current
 * resource authorization failed. It must not be treated as a successful open. */
export async function openNotification(notificationId: string, signal?: AbortSignal): Promise<Notification | null> {
  if (!notificationId) throw new NotificationError('invalid');
  const data = await notificationRpc<unknown>('open_notification', {
    p_notification_id: notificationId,
  }, signal);
  const row = jsonRows<unknown>(data)[0];
  return row ? parseNotification(row) : null;
}

export async function markNotificationRead(notificationId: string, signal?: AbortSignal): Promise<void> {
  if (!notificationId) throw new NotificationError('invalid');
  await notificationRpc<unknown>('mark_notification_read', {
    p_notification_id: notificationId,
  }, signal);
}

export async function markAllNotificationsRead(signal?: AbortSignal): Promise<void> {
  await notificationRpc<unknown>('mark_all_notifications_read', {}, signal);
}

export async function getNotificationPreferences(signal?: AbortSignal): Promise<NotificationPreference[]> {
  const data = await notificationRpc<unknown>('get_notification_preferences', {}, signal);
  return jsonRows<unknown>(data)
    .map(parseNotificationPreference)
    .filter((row): row is NotificationPreference => row !== null);
}

export async function setNotificationPreference(input: {
  category: NotificationCategory;
  channel: NotificationPreferenceChannel;
  enabled: boolean;
  signal?: AbortSignal;
}): Promise<NotificationPreference> {
  const data = await notificationRpc<unknown>('set_notification_preference', {
    p_category: input.category,
    p_channel: input.channel,
    p_enabled: input.enabled,
  }, input.signal);
  const row = jsonRows<unknown>(data)[0];
  const parsed = parseNotificationPreference(row);
  if (!parsed) throw new NotificationError('server', 'empty_preference_result');
  return parsed;
}
