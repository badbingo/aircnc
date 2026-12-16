import { getSupabase, readPublicSupabaseConfig } from './supabase';

export type MessageTenancyStatus = 'active' | 'ended';
export type MessageConversation = {
  tenancy: { id: string; unit_id: string | null; status: MessageTenancyStatus };
  property?: { id: string; name: string } | null;
  unit?: { id: string; name: string } | null;
  property_id?: string | null;
  unit_id?: string | null;
  viewer_role: 'landlord' | 'tenant' | 'co_tenant';
  member_id: string | null;
  last_message: null | {
    id: string; body: string; sender_id: string; kind: 'user' | 'system';
    event_code: 'member.removed' | 'tenancy.ended' | null;
    created_at: string; has_image: boolean;
  };
  unread_count: number;
  last_read_seq: number;
  last_delivered_seq: number;
};

export type MessageImage = { id: string; mime_type: 'image/jpeg' | 'image/png' | 'image/webp'; size_bytes: number };
export type ChatMessage = {
  id: string; seq: number; tenancy_id: string; sender_id: string; sender_name: string | null;
  body: string; kind: 'user' | 'system'; event_code: 'member.removed' | 'tenancy.ended' | null;
  created_at: string; attachment: MessageImage | null;
  receipt?: { recipient_count: number; delivered_count: number; read_count: number } | null;
};
export type MessagePage = {
  messages: ChatMessage[]; has_more: boolean; last_read_seq: number;
};
export type SentMessage = {
  id: string; seq: number; tenancy_id: string; created_at: string;
  client_message_id: string; duplicate: boolean; attachment?: MessageImage | null;
};

function jsonRows<T>(data: T | T[] | T[][] | null): T[] {
  if (Array.isArray(data) && data.length === 1 && Array.isArray(data[0])) return data[0] as T[];
  return (Array.isArray(data) ? data : data ? [data] : []) as T[];
}

function rpcRow<T>(data: T | T[] | null): T {
  const row = Array.isArray(data) ? data[0] : data;
  if (!row) throw new Error('empty_rpc_result');
  return row;
}

export type MessageUnreadSummary = {
  total: number;
  byUnit: Record<string, number>;
  /** Property-level totals include both public and unit conversations. */
  byProperty: Record<string, number>;
  byTenancy: Record<string, number>;
};

export function conversationPropertyId(row: MessageConversation): string | null {
  return row.property_id ?? row.property?.id ?? null;
}

export function conversationUnitId(row: MessageConversation): string | null {
  return row.tenancy?.unit_id ?? row.unit_id ?? row.unit?.id ?? null;
}

export function summarizeMessageUnread(rows: MessageConversation[]): MessageUnreadSummary {
  const byUnit: Record<string, number> = {};
  const byProperty: Record<string, number> = {};
  const byTenancy: Record<string, number> = {};
  let total = 0;
  for (const row of rows) {
    // list_message_conversations already excludes the current user's own
    // messages. Only consume its authoritative per-conversation count.
    const count = Number.isFinite(row.unread_count) ? Math.max(0, Math.trunc(row.unread_count)) : 0;
    if (!count) continue;
    total += count;
    const unitId = conversationUnitId(row);
    const propertyId = conversationPropertyId(row);
    if (unitId) byUnit[unitId] = (byUnit[unitId] ?? 0) + count;
    if (propertyId) byProperty[propertyId] = (byProperty[propertyId] ?? 0) + count;
    if (row.tenancy?.id) byTenancy[row.tenancy.id] = count;
  }
  return { total, byUnit, byProperty, byTenancy };
}

export async function listMessageConversations(signal?: AbortSignal): Promise<MessageConversation[]> {
  const query = getSupabase().rpc('list_message_conversations');
  const { data, error } = await (signal ? query.abortSignal(signal) : query);
  if (error) throw error;
  return jsonRows(data as MessageConversation[] | MessageConversation[][] | null);
}

export async function getMessages(tenancyId: string, beforeSeq?: number, limit = 40): Promise<MessagePage> {
  const { data, error } = await getSupabase().rpc('get_messages', {
    p_tenancy_id: tenancyId,
    p_before_seq: beforeSeq ?? null,
    p_limit: limit,
  });
  if (error) throw error;
  const page = rpcRow(data as MessagePage | MessagePage[] | null);
  return { ...page, messages: Array.isArray(page.messages) ? page.messages : [] };
}

export async function sendMessage(input: {
  tenancyId: string; clientMessageId: string; body?: string;
  storagePath?: string | null; mimeType?: string | null; sizeBytes?: number | null;
}): Promise<SentMessage> {
  const { data, error } = await getSupabase().rpc('send_message', {
    p_tenancy_id: input.tenancyId,
    p_client_message_id: input.clientMessageId,
    p_body: input.body ?? '',
    p_storage_path: input.storagePath ?? null,
    p_mime_type: input.mimeType ?? null,
    p_size_bytes: input.sizeBytes ?? null,
  });
  if (error) throw error;
  return rpcRow(data as SentMessage | SentMessage[] | null);
}

export async function markMessagesDelivered(tenancyId: string, seq: number) {
  const { data, error } = await getSupabase().rpc('mark_messages_delivered', {
    p_tenancy_id: tenancyId, p_seq: seq,
  });
  if (error) throw error;
  return rpcRow(data as { last_read_seq: number; last_delivered_seq: number } | Array<{ last_read_seq: number; last_delivered_seq: number }> | null);
}

export async function markMessagesRead(tenancyId: string, seq: number) {
  const { data, error } = await getSupabase().rpc('mark_messages_read', {
    p_tenancy_id: tenancyId, p_seq: seq,
  });
  if (error) throw error;
  return rpcRow(data as { last_read_seq: number; last_delivered_seq: number } | Array<{ last_read_seq: number; last_delivered_seq: number }> | null);
}

export function newClientMessageId(): string {
  if (typeof crypto.randomUUID === 'function') return crypto.randomUUID();
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = Array.from(bytes, byte => byte.toString(16).padStart(2, '0')).join('');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

export function validMessageImage(file: File): boolean {
  return ['image/jpeg', 'image/png', 'image/webp'].includes(file.type) && file.size > 0 && file.size <= 10 * 1024 * 1024;
}

export async function uploadMessageImage(tenancyId: string, userId: string, file: File): Promise<string> {
  if (!validMessageImage(file)) throw new Error('invalid_message_image');
  const supabase = getSupabase();
  const extension = file.type === 'image/jpeg' ? 'jpg' : file.type === 'image/png' ? 'png' : 'webp';
  const path = `${tenancyId}/${userId}/${newClientMessageId()}.${extension}`;
  const { data: sessionData } = await supabase.auth.getSession();
  const token = sessionData.session?.access_token;
  if (!token) throw new Error('authentication_required');
  const config = readPublicSupabaseConfig();
  const response = await fetch(`${config.url}/storage/v1/object/message-files/${path}`, {
    method: 'POST',
    headers: { apikey: config.anonKey, Authorization: `Bearer ${token}`, 'Content-Type': file.type, 'x-upsert': 'false' },
    body: file,
    cache: 'no-store',
  });
  if (!response.ok) throw new Error('image_upload_failed');
  return path;
}

export async function downloadMessageImage(attachmentId: string): Promise<Blob> {
  const supabase = getSupabase();
  const { data: sessionData } = await supabase.auth.getSession();
  const token = sessionData.session?.access_token;
  if (!token) throw new Error('authentication_required');
  const { data, error } = await supabase.rpc('get_message_attachment_access', { p_attachment_id: attachmentId });
  if (error) throw error;
  const access = (Array.isArray(data) ? data[0] : data) as { storage_path?: string } | null;
  if (!access?.storage_path) throw new Error('image_not_accessible');
  const config = readPublicSupabaseConfig();
  const path = access.storage_path.split('/').map(encodeURIComponent).join('/');
  const response = await fetch(`${config.url}/storage/v1/object/authenticated/message-files/${path}`, {
    headers: { apikey: config.anonKey, Authorization: `Bearer ${token}` }, cache: 'no-store',
  });
  if (!response.ok) throw new Error('image_not_accessible');
  return response.blob();
}

export function subscribeTenancyMessages(tenancyId: string, onChange: () => void): () => void {
  const supabase = getSupabase();
  const channel = supabase.channel(`messages:${tenancyId}`, { config: { private: true } });
  channel.on('postgres_changes', {
    event: 'INSERT', schema: 'public', table: 'messages', filter: `tenancy_id=eq.${tenancyId}`,
  }, onChange).subscribe();
  return () => { void supabase.removeChannel(channel); };
}
