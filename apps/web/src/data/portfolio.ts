import { getSupabase } from './supabase';
import { createUuid, isUuid, parsePropertyScope } from './propertyScope';
import type { UnitUsageMode } from '../domain/auth';

export type PropertyType = 'single_family' | 'multi_family' | 'condo' | 'townhouse' | 'adu' | 'other';
export type RentalIntent = 'undecided' | 'whole_home' | 'multi_unit' | 'not_renting';
export type StoredRentalIntent = RentalIntent | null;

const RENTAL_INTENTS: readonly RentalIntent[] = ['undecided', 'whole_home', 'multi_unit', 'not_renting'];

export function normalizeRentalIntent(value: unknown): StoredRentalIntent {
  return RENTAL_INTENTS.includes(value as RentalIntent) ? value as RentalIntent : null;
}

export type CreatePropertyInput = {
  name: string;
  propertyType: PropertyType;
  city: string;
  state: string;
  country: string;
  /** Required only for multi_unit creation; ignored for whole_home. */
  unitName?: string;
  usageMode?: UnitUsageMode;
  /** Defaults to undecided for new properties. Existing legacy rows keep NULL. */
  rentalIntent?: RentalIntent;
  /** Explicit IA selector. Falls back to rentalIntent for older callers. */
  layoutMode?: PropertyLayoutMode;
};

export type PropertyLayoutMode = 'whole_home' | 'multi_unit';

export type CreatedProperty = { propertyId: string; unitId: string | null };
export class PropertyUnitCreationError extends Error {
  constructor(message: string, readonly propertyId?: string, readonly unitId?: string | null) { super(message); this.name = 'PropertyUnitCreationError'; }
}

type UnitRow = { id?: string; property_id?: string; archived_at?: string | null };

export type PropertyUnit = {
  id: string;
  property_id: string;
  name: string;
  archived_at: string | null;
  usage_mode?: UnitUsageMode | null;
};

export type DeleteDependency = { table: string; count: number };

export type SafeDeleteResult = {
  deleted: boolean;
  reason?: string | null;
  dependencies: DeleteDependency[];
};

function safeDeleteResult(data: unknown, expectedId: string, idField: 'property_id' | 'unit_id'): SafeDeleteResult {
  if (!data || typeof data !== 'object') throw new Error('delete_response_invalid');
  const row = data as {
    deleted?: unknown;
    reason?: unknown;
    dependencies?: unknown;
    property_id?: unknown;
    unit_id?: unknown;
  };
  if (typeof row.deleted !== 'boolean') throw new Error('delete_response_invalid');
  if (row.deleted) {
    if (row[idField] !== expectedId) throw new Error('property_scope_mismatch');
    return { deleted: true, dependencies: [] };
  }
  const dependencies = Array.isArray(row.dependencies) ? row.dependencies.flatMap(item => {
    if (!item || typeof item !== 'object') return [];
    const dependency = item as { table?: unknown; count?: unknown };
    if (typeof dependency.table !== 'string' || !dependency.table
      || typeof dependency.count !== 'number' || !Number.isSafeInteger(dependency.count) || dependency.count < 0) return [];
    return [{ table: dependency.table, count: dependency.count }];
  }) : [];
  return {
    deleted: false,
    reason: typeof row.reason === 'string' ? row.reason : 'unknown',
    dependencies,
  };
}

export async function listPropertyUnits(propertyId: string): Promise<PropertyUnit[]> {
  if (!isUuid(propertyId)) throw new Error('property_scope_mismatch');
  const { data, error } = await getSupabase()
    .from('units')
    .select('id,property_id,name,archived_at,usage_mode')
    .eq('property_id', propertyId)
    .order('created_at', { ascending: true });
  if (error) throw error;
  const units = (data ?? []) as PropertyUnit[];
  if (units.some(unit => unit.property_id !== propertyId || !isUuid(unit.id))) throw new Error('property_scope_mismatch');
  return units;
}

export async function deletePropertySafely(propertyId: string): Promise<SafeDeleteResult> {
  if (!isUuid(propertyId)) throw new Error('property_scope_mismatch');
  const { data, error } = await getSupabase().rpc('delete_property_safely', { p_property_id: propertyId });
  if (error) throw error;
  return safeDeleteResult(data, propertyId, 'property_id');
}

export async function deleteUnitSafely(unitId: string, expectedPropertyId: string): Promise<SafeDeleteResult> {
  if (!isUuid(unitId) || !isUuid(expectedPropertyId)) throw new Error('property_scope_mismatch');
  const { data, error } = await getSupabase().rpc('delete_unit_safely', {
    p_unit_id: unitId,
    p_expected_property_id: expectedPropertyId,
  });
  if (error) throw error;
  return safeDeleteResult(data, unitId, 'unit_id');
}

async function findCommittedUnit(propertyId: string, unitId: string): Promise<string | null> {
  const { data, error } = await getSupabase()
    .from('units')
    .select('id, property_id, archived_at')
    .eq('id', unitId)
    .eq('property_id', propertyId)
    .is('archived_at', null)
    .maybeSingle();
  // Any error fails closed. In particular, do not turn an unavailable
  // verification read into permission to insert another unit id.
  if (error) throw new PropertyUnitCreationError(error.message, propertyId, unitId);
  const unit = data as UnitRow | null;
  return unit?.id === unitId && unit.property_id === propertyId && !unit.archived_at ? unit.id : null;
}

/**
 * Uses the existing owner-insert RLS policies; no service role or transaction
 * bypass. A property whose first unit insert fails remains visible for retry.
 */
export async function createPropertyWithUnit(userId: string, input: CreatePropertyInput, existingPropertyId?: string, operationUnitId?: string, onPropertyReady?: (propertyId: string) => void): Promise<CreatedProperty> {
  const name = input.name.trim();
  if (!name) throw new Error('property_name_required');
  const layoutMode: PropertyLayoutMode = input.layoutMode
    ?? (input.rentalIntent === 'multi_unit' ? 'multi_unit' : 'whole_home');
  const unitName = input.unitName?.trim() ?? '';
  if (layoutMode === 'multi_unit' && !unitName) throw new Error('property_name_and_unit_required');
  const unitId = layoutMode === 'multi_unit' ? operationUnitId ?? createUuid() : null;
  if (unitId !== null && !isUuid(unitId)) throw new Error('unit_operation_id_invalid');
  const supabase = getSupabase();
  let propertyId = existingPropertyId ? parsePropertyScope(existingPropertyId).propertyId : undefined;
  if (!propertyId) {
    const { data: property, error: propertyError } = await supabase
      .from('properties')
      .insert({
        name,
        property_type: input.propertyType,
        city: input.city.trim() || null,
        state: input.state.trim() || null,
        country: input.country.trim().toUpperCase() || 'US',
        rental_intent: input.rentalIntent ?? 'undecided',
        layout_mode: layoutMode,
        owner_id: userId,
      })
      .select('id')
      .single();
    if (propertyError) throw propertyError;
    if (!property?.id || !isUuid(property.id)) throw new Error('property_create_response_invalid');
    propertyId = property.id.toLowerCase();
  }
  onPropertyReady?.(propertyId);

  // Whole-home properties have no Unit row at all. Null is the explicit
  // property scope; never manufacture a placeholder residence.
  if (layoutMode === 'whole_home') return { propertyId, unitId: null };

  // The primary key is the idempotency key. The caller persists this ID before
  // the first attempt and reuses it after a lost response or network failure.
  let unit: { id?: string } | null = null;
  let unitError: { message: string; code?: string } | null = null;
  try {
    const result = await supabase
      .from('units')
      .insert({ id: unitId, property_id: propertyId, name: unitName, status: input.usageMode === 'rented' ? 'occupied' : input.usageMode === 'unavailable' ? 'unavailable' : 'available', usage_mode: input.usageMode ?? 'unknown' })
      .select('id')
      .single();
    unit = result.data;
    unitError = result.error;
  } catch (cause) {
    // Network and transformed-client rejections still happen after the
    // property row exists; preserve both IDs for the same retry path.
    unitError = { message: cause instanceof Error ? cause.message : 'unit_create_network_error' };
  }
  if (unitError) {
    // A primary-key conflict can mean the previous attempt committed but its
    // response was lost. Verify that exact ID and property; never generate a
    // fresh ID or merge by unit name. Other errors remain retryable with the
    // same operation ID.
    if (unitError.code === '23505' && unitId) {
      const committedUnitId = await findCommittedUnit(propertyId, unitId);
      if (committedUnitId) return { propertyId, unitId: committedUnitId };
    }
    throw new PropertyUnitCreationError(unitError.message, propertyId, unitId);
  }
  if (!unit?.id || !isUuid(unit.id)) throw new PropertyUnitCreationError('unit_create_response_invalid', propertyId, unitId);
  return { propertyId, unitId: unit.id };
}

export type IncompleteProperty = {
  propertyId: string;
  name: string;
  propertyType: PropertyType;
  city: string;
  state: string;
  country: string;
  rentalIntent?: StoredRentalIntent;
  layoutMode?: PropertyLayoutMode | null;
};

/**
 * The memberships view intentionally requires a unit. Read owned properties
 * separately so a failed first-unit insert remains recoverable after tab or
 * storage loss. RLS restricts this query to owners and active tenants; the
 * explicit owner predicate keeps tenant-accessible properties out.
 */
function normalizeLayoutMode(value: unknown): PropertyLayoutMode | null {
  return value === 'whole_home' || value === 'multi_unit' ? value : null;
}

function ownedProperty(row: {
  id: string; name: string; property_type: PropertyType; city?: string | null;
  state?: string | null; country?: string | null; rental_intent?: unknown; layout_mode?: unknown;
}): IncompleteProperty {
  return {
    propertyId: row.id,
    name: row.name,
    propertyType: row.property_type,
    city: row.city ?? '',
    state: row.state ?? '',
    country: row.country ?? 'US',
    rentalIntent: normalizeRentalIntent(row.rental_intent),
    layoutMode: normalizeLayoutMode(row.layout_mode),
  };
}

export async function listIncompleteOwnedProperties(userId: string): Promise<IncompleteProperty[]> {
  const supabase = getSupabase();
  const [{ data: properties, error: propertyError }, { data: units, error: unitError }] = await Promise.all([
    supabase.from('properties').select('id, name, property_type, city, state, country, rental_intent, layout_mode').eq('owner_id', userId).is('archived_at', null),
    supabase.from('units').select('property_id').is('archived_at', null),
  ]);
  if (propertyError) throw propertyError;
  if (unitError) throw unitError;
  const withUnits = new Set((units ?? []).map(unit => unit.property_id));
  return (properties ?? [])
    // Only multi-unit properties can be missing their required first unit.
    // NULL is the legacy/pre-IA value; do not resurrect whole-home recovery
    // cards or encourage inserting a fabricated unit for those rows.
    .filter(property => normalizeLayoutMode(property.layout_mode) === 'multi_unit' && !withUnits.has(property.id))
    .map(ownedProperty);
}

export async function getOwnedProperty(propertyId: string, userId: string): Promise<IncompleteProperty | null> {
  if (!isUuid(propertyId)) throw new Error('property_scope_mismatch');
  const { data, error } = await getSupabase()
    .from('properties')
    .select('id, name, property_type, city, state, country, rental_intent, layout_mode')
    .eq('id', propertyId)
    .eq('owner_id', userId)
    .is('archived_at', null)
    .maybeSingle();
  if (error) throw error;
  if (data && data.id !== propertyId) throw new Error('property_scope_mismatch');
  return data ? ownedProperty(data) : null;
}

export async function getPropertyRentalIntent(propertyId: string): Promise<StoredRentalIntent> {
  if (!isUuid(propertyId)) throw new Error('property_scope_mismatch');
  const { data, error } = await getSupabase()
    .from('properties')
    .select('rental_intent')
    .eq('id', propertyId)
    .maybeSingle();
  if (error) throw error;
  return normalizeRentalIntent(data?.rental_intent);
}

export async function updateUnitUsageMode(unitId: string | null, mode: Exclude<UnitUsageMode, 'unknown'> | 'unknown'): Promise<void> {
  // Property-level landlord rows (whole home and multi-unit overview) have no
  // Unit whose usage could be updated. Other property details still save.
  if (unitId === null) return;
  if (!isUuid(unitId)) throw new Error('property_scope_mismatch');
  const status = mode === 'rented' ? 'occupied' : mode === 'unavailable' ? 'unavailable' : 'available';
  const { error } = await getSupabase().from('units').update({ usage_mode: mode, status }).eq('id', unitId);
  if (error) throw error;
}

export async function updatePropertyDetails(propertyId: string, input: { name: string; city: string; state: string; rentalIntent?: RentalIntent }): Promise<void> {
  const name = input.name.trim();
  if (!name) throw new Error('property_name_required');
  const patch: { name: string; city: string | null; state: string | null; rental_intent?: RentalIntent } = {
    name,
    city: input.city.trim() || null,
    state: input.state.trim() || null,
  };
  if (input.rentalIntent) patch.rental_intent = input.rentalIntent;
  const { error } = await getSupabase().from('properties').update(patch).eq('id', propertyId);
  if (error) throw error;
}
