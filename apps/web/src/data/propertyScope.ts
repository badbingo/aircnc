export const PROPERTY_SCOPE_MISMATCH = 'property_scope_mismatch';

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const NIL_UUID = '00000000-0000-0000-0000-000000000000';

export type PropertyScope = Readonly<{
  propertyId: string;
  /** Null is the explicit property/public scope, never a wildcard. */
  unitId: string | null;
}>;


export function isUuid(value: unknown): value is string {
  return typeof value === 'string'
    && UUID_PATTERN.test(value)
    && value.toLowerCase() !== NIL_UUID;
}

export function createUuid(): string {
  const cryptoApi = globalThis.crypto;
  if (!cryptoApi?.getRandomValues) throw new Error('secure_uuid_unavailable');
  const bytes = cryptoApi.getRandomValues(new Uint8Array(16));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const hex = Array.from(bytes, byte => byte.toString(16).padStart(2, '0')).join('');
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

function normalizeRequiredUuid(value: unknown): string {
  if (typeof value !== 'string') throw new Error(PROPERTY_SCOPE_MISMATCH);
  const normalized = value.trim().toLowerCase();
  // The nil UUID is a placeholder, not a valid property/unit/resource scope.
  if (!isUuid(normalized) || normalized === NIL_UUID) throw new Error(PROPERTY_SCOPE_MISMATCH);
  return normalized;
}

/** Empty/whitespace unit input means property scope; invalid non-empty IDs fail closed. */
export function normalizeUnitId(unitId?: string | null): string | null {
  if (unitId == null) return null;
  if (typeof unitId !== 'string') throw new Error(PROPERTY_SCOPE_MISMATCH);
  const normalized = unitId.trim();
  if (!normalized) return null;
  return normalizeRequiredUuid(normalized);
}

export function parsePropertyScope(propertyId: unknown, unitId?: string | null): PropertyScope {
  return {
    propertyId: normalizeRequiredUuid(propertyId),
    unitId: normalizeUnitId(unitId),
  };
}

/** Validate a loaded unit row against the requested property before using it. */
export function assertUnitBelongsToProperty(
  scope: PropertyScope,
  unit: { id?: unknown; property_id?: unknown; archived_at?: string | null } | null | undefined,
): asserts unit is { id: string; property_id: string; archived_at: null } {
  if (scope.unitId === null || !unit
    || unit.id !== scope.unitId
    || unit.property_id !== scope.propertyId
    || unit.archived_at) {
    throw new Error(PROPERTY_SCOPE_MISMATCH);
  }
}

/** A whole-home layout must not show a fake/current-unit picker. Unknown or
 * failed unit directories stay conservative and keep the switcher available. */
export function showLandlordUnitSwitcher(input: {
  currentUnitId: string | null;
  layoutMode: 'whole_home' | 'multi_unit' | null;
  activeUnitCount: number;
  loading: boolean;
  error: boolean;
}): boolean {
  return input.currentUnitId !== null
    || input.layoutMode === 'multi_unit'
    || input.activeUnitCount > 0
    || input.loading
    || input.error;
}

export function isConfirmedWholeHome(input: {
  layoutMode: 'whole_home' | 'multi_unit' | null;
  activeUnitCount: number;
  loading: boolean;
  error: boolean;
}): boolean {
  return input.layoutMode === 'whole_home'
    || (!input.loading && !input.error && input.activeUnitCount === 0);
}

export type PropertyHeaderScopeLabel = 'whole_home' | 'property_overview' | 'property_public' | null;
export type PropertyUnitOptionLabel = 'all_property' | 'property_public' | 'whole_home';

/** The top-level property destination aggregates units; it is not the public-only filter. */
export function propertyUnitOptionLabel(input: {
  layoutMode: 'whole_home' | 'multi_unit' | null;
  activeUnitCount: number;
  loading?: boolean;
  error?: boolean;
}): PropertyUnitOptionLabel {
  if (input.layoutMode === 'multi_unit' || input.activeUnitCount > 0) return 'all_property';
  if (input.layoutMode === 'whole_home') return 'whole_home';
  if (input.loading || input.error) return 'property_public';
  return 'whole_home';
}

/** Header terminology distinguishes a whole home from multi-unit aggregation. */
export function propertyHeaderScopeLabel(input: {
  currentUnitId: string | null;
  layoutMode: 'whole_home' | 'multi_unit' | null;
  isPropertyOverview: boolean;
}): PropertyHeaderScopeLabel {
  if (input.currentUnitId !== null) return null;
  if (input.layoutMode === 'whole_home') return 'whole_home';
  return input.isPropertyOverview ? 'property_overview' : 'property_public';
}

/** Compare nullable scope columns without turning NULL into a query wildcard. */
export function recordMatchesScope(
  record: { property_id?: unknown; unit_id?: unknown } | null | undefined,
  scope: PropertyScope,
): boolean {
  return Boolean(record
    && record.property_id === scope.propertyId
    && record.unit_id === scope.unitId);
}
