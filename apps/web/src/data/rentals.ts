import { getSupabase, readPublicSupabaseConfig } from './supabase';
import { parsePropertyScope, type PropertyScope } from './propertyScope';

export type ShareableCategory =
  | 'check_in' | 'check_out' | 'parking_access' | 'utilities' | 'internet'
  | 'appliances' | 'instructions' | 'warranty' | 'maintenance' | 'other';

export type PrivateCategory = 'financial' | 'private_note';
export type ProfileCategory = ShareableCategory | PrivateCategory;

export type RentalAttachment = {
  id: string;
  original_name: string;
  mime_type: string;
  size_bytes: number;
  created_at: string;
};

export type RentalItem = {
  id: string;
  category: ProfileCategory;
  title: string;
  body: string;
  sort_order: number;
  created_at: string;
  updated_at: string;
  attachments: RentalAttachment[];
};

export type RentalPhoto = {
  id: string;
  caption: string;
  storage_path: string;
  sort_order: number;
  is_cover: boolean;
  width: number | null;
  height: number | null;
};

export type RentalDetails = {
  tenancy: { id: string; role: 'tenant' | 'co_tenant'; starts_on: string | null; ends_on: string | null };
  property: {
    id: string; name: string; address_line1: string; address_line2: string | null;
    city: string; state: string; postal_code: string; country: string;
  };
  unit: { id: string | null; name: string | null; bedrooms: number | null; bathrooms: number | null; square_feet: number | null } | null;
  /** Missing in older RPC responses and test fixtures; callers treat it as empty. */
  photos?: RentalPhoto[];
  items: RentalItem[];
};

export type LandlordItem = {
  id: string;
  property_id?: string;
  unit_id?: string | null;
  category: ProfileCategory;
  title: string;
  body: string;
  sort_order: number;
  archived_at: string | null;
};

export type ActiveTenancy = { id: string; status: 'active'; starts_on: string | null; ends_on: string | null };
export type TenantMember = { id: string; tenancy_id: string; role: 'tenant' | 'co_tenant'; joined_at: string | null };
export type ProfileGrant = {
  id: string; profile_item_id: string; tenancy_id: string; member_id: string | null;
  revoked_at: string | null;
};

export const RECOMMENDED_CATEGORIES: ReadonlySet<string> = new Set([
  'check_in', 'check_out', 'parking_access', 'utilities', 'internet',
  'appliances', 'instructions', 'maintenance',
]);

const SHAREABLE_CATEGORIES: ReadonlySet<string> = new Set([
  ...RECOMMENDED_CATEGORIES, 'warranty', 'other',
]);

export function isShareableCategory(category: string): category is ShareableCategory {
  return SHAREABLE_CATEGORIES.has(category);
}

function rpcRow<T>(data: T | T[] | null): T {
  const row = Array.isArray(data) ? data[0] : data;
  if (!row) throw new Error('empty_rpc_result');
  return row;
}

export async function getMyRental(tenancyId?: string): Promise<RentalDetails> {
  const { data, error } = await getSupabase().rpc('get_my_rental', { p_tenancy_id: tenancyId ?? null });
  if (error) throw error;
  const rental = rpcRow(data as RentalDetails | RentalDetails[] | null);
  return { ...rental, photos: Array.isArray(rental.photos) ? rental.photos : [] };
}

export async function searchMyRentalItems(tenancyId: string, query: string) {
  const { data, error } = await getSupabase().rpc('search_my_rental_items', {
    p_tenancy_id: tenancyId,
    p_query: query,
  });
  if (error) throw error;
  return (data ?? []) as Array<Pick<RentalItem, 'id' | 'category' | 'title' | 'body' | 'sort_order' | 'updated_at'> & { matched_field: 'title' | 'body' }>;
}

function applyExactScope<T extends { eq: Function; is: Function }>(
  query: T, scope: PropertyScope, column = 'unit_id',
): T {
  let next = query.eq('property_id', scope.propertyId);
  next = scope.unitId === null ? next.is(column, null) : next.eq(column, scope.unitId);
  return next;
}

export async function listLandlordItems(scopeInput: PropertyScope): Promise<LandlordItem[]> {
  const scope = parsePropertyScope(scopeInput.propertyId, scopeInput.unitId);
  const query = applyExactScope(
    getSupabase()
      .from('profile_items')
      .select('id,property_id,unit_id,category,title,body,sort_order,archived_at'),
    scope,
  );
  const { data, error } = await query
    .is('archived_at', null)
    .order('sort_order')
    .order('created_at');
  if (error) throw error;
  const rows = (data ?? []) as LandlordItem[];
  if (rows.some(row => row.property_id !== scope.propertyId || row.unit_id !== scope.unitId)) {
    throw new Error('property_scope_mismatch');
  }
  return rows;
}

export async function listActiveTenancies(scopeInput: PropertyScope): Promise<ActiveTenancy[]> {
  const scope = parsePropertyScope(scopeInput.propertyId, scopeInput.unitId);
  const query = applyExactScope(
    getSupabase()
      .from('tenancies')
      .select('id,property_id,unit_id,status,starts_on,ends_on'),
    scope,
  );
  const { data, error } = await query
    .eq('status', 'active')
    .order('created_at', { ascending: false });
  if (error) throw error;
  const rows = (data ?? []) as Array<ActiveTenancy & { property_id: string; unit_id: string | null }>;
  if (rows.some(row => row.property_id !== scope.propertyId || row.unit_id !== scope.unitId)) {
    throw new Error('property_scope_mismatch');
  }
  return rows;
}

export async function listActiveMembers(tenancyId: string): Promise<TenantMember[]> {
  const { data, error } = await getSupabase()
    .from('tenant_members')
    .select('id,tenancy_id,role,joined_at')
    .eq('tenancy_id', tenancyId)
    .eq('status', 'active')
    .order('joined_at');
  if (error) throw error;
  return (data ?? []) as TenantMember[];
}

export async function listItemGrants(scopeInput: PropertyScope, tenancyId: string): Promise<ProfileGrant[]> {
  const scope = parsePropertyScope(scopeInput.propertyId, scopeInput.unitId);
  const query = applyExactScope(
    getSupabase()
      .from('profile_item_grants')
      .select('id,profile_item_id,tenancy_id,member_id,revoked_at,property_id,unit_id'),
    scope,
  );
  const { data, error } = await query.eq('tenancy_id', tenancyId);
  if (error) throw error;
  const rows = (data ?? []) as Array<ProfileGrant & { property_id: string; unit_id: string | null }>;
  if (rows.some(row => row.property_id !== scope.propertyId || row.unit_id !== scope.unitId)) {
    throw new Error('property_scope_mismatch');
  }
  return rows;
}

export async function setItemGrant(itemId: string, tenancyId: string, enabled: boolean, memberId?: string | null): Promise<ProfileGrant> {
  const { data, error } = await getSupabase().rpc('set_profile_item_grant', {
    p_item_id: itemId,
    p_tenancy_id: tenancyId,
    p_enabled: enabled,
    p_member_id: memberId ?? null,
  });
  if (error) throw error;
  return rpcRow(data as ProfileGrant | ProfileGrant[] | null);
}

export async function setUnitGrants(unitId: string | null, tenancyId: string, mode: 'all' | 'none' | 'recommended'): Promise<number> {
  const { data, error } = await getSupabase().rpc('set_unit_profile_grants', {
    p_unit_id: unitId,
    p_tenancy_id: tenancyId,
    p_mode: mode,
  });
  if (error) throw error;
  return Number(data ?? 0);
}

export type AttachmentAccess = { storage_path: string; original_name: string; mime_type: string; size_bytes: number };

export async function downloadRentalAttachment(attachmentId: string): Promise<{ blob: Blob; name: string }> {
  const supabase = getSupabase();
  const { data: sessionData } = await supabase.auth.getSession();
  const token = sessionData.session?.access_token;
  if (!token) throw new Error('authentication_required');
  const { data, error } = await supabase.rpc('get_attachment_access', { p_attachment_id: attachmentId });
  if (error) throw error;
  const access = Array.isArray(data) ? data[0] : data as AttachmentAccess | null;
  if (!access?.storage_path) throw new Error('attachment_not_shared');

  const config = readPublicSupabaseConfig();
  const url = `${config.url}/storage/v1/object/authenticated/property-files/${access.storage_path.split('/').map(encodeURIComponent).join('/')}`;
  const response = await fetch(url, {
    headers: { apikey: config.anonKey, Authorization: `Bearer ${token}` },
    cache: 'no-store',
  });
  if (!response.ok) throw new Error('attachment_download_failed');
  return { blob: await response.blob(), name: access.original_name };
}

export function subscribeRentalChanges(unitId: string, onChange: () => void): () => void {
  const supabase = getSupabase();
  const channel = supabase.channel(`unit:${unitId}`, { config: { private: true } });
  channel
    .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'units', filter: `id=eq.${unitId}` }, onChange)
    .on('postgres_changes', { event: '*', schema: 'public', table: 'profile_items', filter: `unit_id=eq.${unitId}` }, onChange)
    .on('postgres_changes', { event: '*', schema: 'public', table: 'attachments', filter: `unit_id=eq.${unitId}` }, onChange)
    .subscribe();
  return () => { void supabase.removeChannel(channel); };
}

export function formatAttachmentSize(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${Math.round(bytes / 1024)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}
