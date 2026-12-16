import type { Language } from '../lib/i18n';
import type { Role } from './types';

export type Profile = {
  id: string;
  display_name: string;
  preferred_language: Language;
};

export type UnitUsageMode = 'unknown' | 'rental_ready' | 'rented' | 'owner_occupied' | 'unavailable';

export type UnitSummary = {
  id: string;
  name: string;
  usage_mode?: UnitUsageMode | null;
  active_tenancy_id?: string | null;
  bedrooms?: number | null;
  bathrooms?: number | null;
  square_feet?: number | null;
  status?: string | null;
};

export type Membership = {
  membership_id: string;
  property_id: string;
  property_name: string;
  unit_id: string | null;
  unit_name: string | null;
  tenancy_id: string | null;
  role: Role | 'co_tenant';
  status: string;
  joined_at: string | null;
  // Optional while the coordinated usage-mode migration rolls out. Missing or
  // unknown values must never be presented as vacancy or owner occupancy.
  usage_mode?: UnitUsageMode | null;
  active_tenancy_id?: string | null;
  bedrooms?: number | null;
  bathrooms?: number | null;
  square_feet?: number | null;
  unit_status?: string | null;
  city?: string | null;
  state?: string | null;
  property_type?: string | null;
  property_archived_at?: string | null;
  /** Landlord property-scoped rows only; never synthesized for tenants. */
  unit_summaries?: UnitSummary[] | null;
};

export function toAppRole(role: Membership['role']): Role {
  return role === 'landlord' ? 'landlord' : 'tenant';
}

// Landlord membership_id is currently the property id, so it cannot identify
// individual units. Always include role, property, unit and tenancy.
export function membershipContextKey(row: Membership): string {
  return [row.role, row.property_id, row.unit_id, row.tenancy_id ?? '-'].join(':');
}
