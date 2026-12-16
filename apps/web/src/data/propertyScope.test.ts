import { describe, expect, it } from 'vitest';
import {
  assertUnitBelongsToProperty, isConfirmedWholeHome, isUuid, normalizeUnitId,
  parsePropertyScope, propertyHeaderScopeLabel, propertyUnitOptionLabel, recordMatchesScope, showLandlordUnitSwitcher,
} from './propertyScope';

const PROPERTY_ID = '11111111-1111-4111-8111-111111111111';
const OTHER_PROPERTY_ID = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const UNIT_ID = '22222222-2222-4222-8222-222222222222';

describe('property scope', () => {
  it('requires a real property UUID and normalizes blank unit to explicit null', () => {
    expect(parsePropertyScope(PROPERTY_ID)).toEqual({ propertyId: PROPERTY_ID, unitId: null });
    expect(parsePropertyScope(PROPERTY_ID, '  ')).toEqual({ propertyId: PROPERTY_ID, unitId: null });
    expect(parsePropertyScope(PROPERTY_ID, UNIT_ID)).toEqual({ propertyId: PROPERTY_ID, unitId: UNIT_ID });
    for (const propertyId of ['', 'property-1', '00000000-0000-0000-0000-000000000000']) {
      expect(() => parsePropertyScope(propertyId)).toThrow('property_scope_mismatch');
    }
    expect(() => parsePropertyScope(PROPERTY_ID, 'not-a-uuid')).toThrow('property_scope_mismatch');
    expect(() => parsePropertyScope(PROPERTY_ID, '00000000-0000-0000-0000-000000000000')).toThrow('property_scope_mismatch');
    expect(normalizeUnitId(undefined)).toBeNull();
    expect(isUuid(OTHER_PROPERTY_ID)).toBe(true);
  });

  it('checks that a non-null Unit belongs to the same active Property', () => {
    const scope = parsePropertyScope(PROPERTY_ID, UNIT_ID);
    expect(() => assertUnitBelongsToProperty(scope, {
      id: UNIT_ID, property_id: PROPERTY_ID, archived_at: null,
    })).not.toThrow();
    for (const unit of [
      { id: UNIT_ID, property_id: OTHER_PROPERTY_ID, archived_at: null },
      { id: UNIT_ID, property_id: PROPERTY_ID, archived_at: '2026-12-15' },
      null,
    ]) expect(() => assertUnitBelongsToProperty(scope, unit)).toThrow('property_scope_mismatch');
  });

  it('distinguishes public NULL scope from every concrete Unit', () => {
    const publicScope = parsePropertyScope(PROPERTY_ID, null);
    expect(recordMatchesScope({ property_id: PROPERTY_ID, unit_id: null }, publicScope)).toBe(true);
    expect(recordMatchesScope({ property_id: PROPERTY_ID, unit_id: UNIT_ID }, publicScope)).toBe(false);
    const unitScope = parsePropertyScope(PROPERTY_ID, UNIT_ID);
    expect(recordMatchesScope({ property_id: PROPERTY_ID, unit_id: UNIT_ID }, unitScope)).toBe(true);
    expect(recordMatchesScope({ property_id: PROPERTY_ID, unit_id: null }, unitScope)).toBe(false);
    expect(recordMatchesScope({ property_id: OTHER_PROPERTY_ID, unit_id: UNIT_ID }, unitScope)).toBe(false);
  });

  it('hides only confirmed whole-home unit pickers', () => {
    expect(showLandlordUnitSwitcher({
      currentUnitId: null, layoutMode: 'whole_home', activeUnitCount: 0, loading: false, error: false,
    })).toBe(false);
    expect(isConfirmedWholeHome({
      layoutMode: null, activeUnitCount: 0, loading: false, error: false,
    })).toBe(true);
    expect(showLandlordUnitSwitcher({
      currentUnitId: null, layoutMode: null, activeUnitCount: 0, loading: true, error: false,
    })).toBe(true);
    expect(showLandlordUnitSwitcher({
      currentUnitId: null, layoutMode: null, activeUnitCount: 0, loading: false, error: true,
    })).toBe(true);
    expect(isConfirmedWholeHome({
      layoutMode: null, activeUnitCount: 0, loading: false, error: true,
    })).toBe(false);
    expect(showLandlordUnitSwitcher({
      currentUnitId: null, layoutMode: 'multi_unit', activeUnitCount: 2, loading: false, error: false,
    })).toBe(true);
    expect(showLandlordUnitSwitcher({
      currentUnitId: UNIT_ID, layoutMode: 'whole_home', activeUnitCount: 0, loading: false, error: false,
    })).toBe(true);
  });

  it('uses whole-home wording instead of calling the home publicly shared', () => {
    expect(propertyHeaderScopeLabel({
      currentUnitId: null, layoutMode: 'whole_home', isPropertyOverview: false,
    })).toBe('whole_home');
    expect(propertyHeaderScopeLabel({
      currentUnitId: null, layoutMode: 'multi_unit', isPropertyOverview: true,
    })).toBe('property_overview');
    expect(propertyHeaderScopeLabel({
      currentUnitId: null, layoutMode: 'multi_unit', isPropertyOverview: false,
    })).toBe('property_public');
    expect(propertyHeaderScopeLabel({
      currentUnitId: UNIT_ID, layoutMode: 'multi_unit', isPropertyOverview: false,
    })).toBeNull();
  });

  it('keeps aggregate and public-only wording distinct in the unit selector', () => {
    expect(propertyUnitOptionLabel({ layoutMode: 'multi_unit', activeUnitCount: 2 })).toBe('all_property');
    expect(propertyUnitOptionLabel({ layoutMode: null, activeUnitCount: 1 })).toBe('all_property');
    expect(propertyUnitOptionLabel({ layoutMode: 'whole_home', activeUnitCount: 0 })).toBe('whole_home');
    expect(propertyUnitOptionLabel({ layoutMode: null, activeUnitCount: 0, loading: true })).toBe('property_public');
    expect(propertyUnitOptionLabel({ layoutMode: null, activeUnitCount: 0, error: true })).toBe('property_public');
    expect(propertyUnitOptionLabel({ layoutMode: null, activeUnitCount: 0 })).toBe('whole_home');
  });
});
