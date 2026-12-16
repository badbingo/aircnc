import type { Membership, UnitSummary, UnitUsageMode } from './auth';
import { toAppRole } from './auth';

export type UsageState = 'occupied' | 'rental_ready' | 'owner_occupied' | 'unavailable' | 'unknown';
export type UsageFilter = 'all' | UsageState;

export type PropertyGroup = {
  propertyId: string;
  propertyName: string;
  city: string | null;
  state: string | null;
  propertyType: string | null;
  role: 'landlord' | 'tenant';
  /** Real Unit rows, except a whole-home/zero-Unit property's property-level row. */
  memberships: Membership[];
  /** Property-wide scope for opening the multi-unit overview, never a fake Unit. */
  propertyMembership?: Membership;
};

/**
 * Display precedence is deliberate: an active tenancy is evidence of occupancy;
 * explicit owner intent only applies when there is no active lease. Missing
 * fields (pre-migration clients) remain unknown rather than inferring intent
 * from the legacy units.status value.
 */
export function usageState(row: Pick<Membership, 'role' | 'usage_mode' | 'active_tenancy_id' | 'tenancy_id'>): UsageState {
  if (row.active_tenancy_id || (toAppRole(row.role) === 'tenant' && row.tenancy_id)) return 'occupied';
  const mode: UnitUsageMode | null | undefined = row.usage_mode;
  if (mode === 'rented') return 'occupied';
  if (mode === 'rental_ready' || mode === 'owner_occupied' || mode === 'unavailable') return mode;
  return 'unknown';
}

export function usageTone(state: UsageState): 'success' | 'info' | 'warning' | 'neutral' {
  if (state === 'occupied') return 'info';
  if (state === 'rental_ready') return 'success';
  if (state === 'owner_occupied') return 'warning';
  return 'neutral';
}

export function propertyLocation(row: Pick<Membership, 'city' | 'state'>): string {
  return [row.city, row.state].filter((value): value is string => Boolean(value?.trim())).join(' · ');
}

function membershipFromSummary(row: Membership, unit: UnitSummary): Membership {
  return {
    ...row,
    unit_id: unit.id,
    unit_name: unit.name,
    tenancy_id: null,
    usage_mode: unit.usage_mode ?? null,
    active_tenancy_id: unit.active_tenancy_id ?? null,
    bedrooms: unit.bedrooms ?? null,
    bathrooms: unit.bathrooms ?? null,
    square_feet: unit.square_feet ?? null,
    unit_status: unit.status ?? null,
    unit_summaries: undefined,
  };
}

export function groupProperties(rows: Membership[], role: 'landlord' | 'tenant'): PropertyGroup[] {
  const groups = new Map<string, PropertyGroup>();
  for (const row of rows) {
    if (toAppRole(row.role) !== role) continue;
    const current = groups.get(row.property_id);
    const propertyLevel = role === 'landlord' && row.unit_id === null;
    const summarizedUnits = propertyLevel ? (row.unit_summaries ?? []).map(unit => membershipFromSummary(row, unit)) : [];
    if (current) {
      if (propertyLevel) current.propertyMembership = row;
      current.memberships.push(...(propertyLevel ? summarizedUnits : [row]));
      continue;
    }
    groups.set(row.property_id, {
      propertyId: row.property_id,
      propertyName: row.property_name,
      city: row.city ?? null,
      state: row.state ?? null,
      propertyType: row.property_type ?? null,
      role,
      memberships: propertyLevel ? summarizedUnits : [row],
      propertyMembership: propertyLevel ? row : undefined,
    });
  }
  return [...groups.values()]
    .map(group => ({
      ...group,
      // A whole-home or not-yet-set-up property still opens at property scope.
      propertyMembership: group.propertyMembership ?? (group.memberships.length === 1 ? group.memberships[0] : undefined),
      memberships: [...new Map(group.memberships.filter(row => row.unit_id).map(row => [row.unit_id, row])).values()]
        .sort((a, b) => (a.unit_name ?? a.property_name).localeCompare(b.unit_name ?? b.property_name)),
    }))
    .sort((a, b) => a.propertyName.localeCompare(b.propertyName));
}

export function filterProperties(groups: PropertyGroup[], filter: UsageFilter, query = ''): PropertyGroup[] {
  const needle = query.trim().toLocaleLowerCase();
  return groups.flatMap(group => {
    const matchingUnits = group.memberships.filter(row => filter === 'all' || usageState(row) === filter);
    const matchesQuery = !needle || [group.propertyName, group.city, group.state, ...group.memberships.map(row => row.unit_name)]
      .some(value => value?.toLocaleLowerCase().includes(needle));
    if (!matchesQuery || (filter !== 'all' && !matchingUnits.length)) return [];
    return [{ ...group, memberships: matchingUnits }];
  });
}
