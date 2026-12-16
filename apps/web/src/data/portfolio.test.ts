import { beforeEach, describe, expect, it, vi } from 'vitest';

const { from, propertyInsert, unitInsert, ownedPropertyQuery, unitSelect, propertyUpdate } = vi.hoisted(() => ({
  from: vi.fn(),
  propertyInsert: vi.fn(),
  unitInsert: vi.fn(),
  ownedPropertyQuery: vi.fn(),
  unitSelect: vi.fn(),
  propertyUpdate: vi.fn(),
}));

vi.mock('./supabase', () => ({ getSupabase: () => ({ from }) }));

import { createPropertyWithUnit, listIncompleteOwnedProperties, PropertyUnitCreationError } from './portfolio';

const input = {
  name: 'Retry Home', propertyType: 'single_family' as const,
  city: '', state: '', country: 'US', unitName: 'Unit One', usageMode: 'unknown' as const,
  layoutMode: 'multi_unit' as const,
};
const PROPERTY_UUID = '11111111-1111-4111-8111-111111111111';
const UNIT_UUID = '22222222-2222-4222-8222-222222222222';

describe('createPropertyWithUnit partial failure recovery', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    from.mockImplementation((table: string) => table === 'properties'
      ? { insert: propertyInsert, select: ownedPropertyQuery, update: propertyUpdate }
      : { insert: unitInsert, select: unitSelect });
    propertyInsert.mockReturnValue({ select: () => ({ single: async () => ({ data: { id: PROPERTY_UUID }, error: null }) }) });
  });

  it('creates whole_home directly at property scope without requiring or inserting a Unit', async () => {
    const onPropertyReady = vi.fn();
    await expect(createPropertyWithUnit('user-1', {
      ...input, layoutMode: 'whole_home', unitName: undefined,
    }, undefined, undefined, onPropertyReady)).resolves.toEqual({ propertyId: PROPERTY_UUID, unitId: null });
    expect(propertyInsert).toHaveBeenCalledWith(expect.objectContaining({ layout_mode: 'whole_home' }));
    expect(unitInsert).not.toHaveBeenCalled();
    expect(onPropertyReady).toHaveBeenCalledWith(PROPERTY_UUID);
  });

  it('keeps multi_unit first-unit creation mandatory and fails closed without a name', async () => {
    await expect(createPropertyWithUnit('user-1', {
      ...input, unitName: '   ',
    })).rejects.toThrow('property_name_and_unit_required');
    expect(propertyInsert).not.toHaveBeenCalled();
    expect(unitInsert).not.toHaveBeenCalled();
  });

  it('retries only the failed unit and never inserts a second property', async () => {
    unitInsert.mockReturnValueOnce({ select: () => ({ single: async () => ({ data: null, error: { message: 'temporary' } }) }) });
    await expect(createPropertyWithUnit('user-1', input)).rejects.toMatchObject({
      name: 'PropertyUnitCreationError', propertyId: PROPERTY_UUID,
    });
    expect(propertyInsert).toHaveBeenCalledTimes(1);

    unitInsert.mockReturnValueOnce({ select: () => ({ single: async () => ({ data: { id: UNIT_UUID }, error: null }) }) });
    await expect(createPropertyWithUnit('user-1', input, PROPERTY_UUID)).resolves.toEqual({ propertyId: PROPERTY_UUID, unitId: UNIT_UUID });
    expect(propertyInsert).toHaveBeenCalledTimes(1);
    expect(unitInsert).toHaveBeenLastCalledWith(expect.objectContaining({ property_id: PROPERTY_UUID, name: 'Unit One' }));
    expect(propertyInsert).toHaveBeenCalledWith(expect.objectContaining({ rental_intent: 'undecided' }));
  });

  it('preserves the property id when the unit request rejects at network level', async () => {
    unitInsert.mockReturnValueOnce({ select: () => ({ single: async () => { throw new Error('network unavailable'); } }) });
    const onPropertyReady = vi.fn();
    await expect(createPropertyWithUnit('user-1', input, undefined, undefined, onPropertyReady)).rejects.toMatchObject({
      name: 'PropertyUnitCreationError', propertyId: PROPERTY_UUID,
    });
    expect(propertyInsert).toHaveBeenCalledTimes(1);
    expect(onPropertyReady).toHaveBeenCalledWith(PROPERTY_UUID);
    expect(onPropertyReady.mock.invocationCallOrder[0]).toBeLessThan(unitInsert.mock.invocationCallOrder[0]);
  });

  it('recovers a committed unit after a lost network response using the same primary key', async () => {
    const operationUnitId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    unitInsert.mockReturnValueOnce({ select: () => ({ single: async () => { throw new Error('network unavailable'); } }) });
    await expect(createPropertyWithUnit('user-1', input, undefined, operationUnitId)).rejects.toMatchObject({
      name: 'PropertyUnitCreationError', propertyId: PROPERTY_UUID, unitId: operationUnitId,
    });

    unitInsert.mockReturnValueOnce({ select: () => ({ single: async () => ({ data: null, error: { code: '23505', message: 'duplicate key' } }) }) });
    unitSelect.mockReturnValue({ eq: () => ({ eq: () => ({ is: () => ({ maybeSingle: async () => ({
      data: { id: operationUnitId, property_id: PROPERTY_UUID, archived_at: null }, error: null,
    }) }) }) }) });

    await expect(createPropertyWithUnit('user-1', input, PROPERTY_UUID, operationUnitId))
      .resolves.toEqual({ propertyId: PROPERTY_UUID, unitId: operationUnitId });
    expect(unitInsert).toHaveBeenCalledTimes(2);
    for (const call of unitInsert.mock.calls) expect(call[0]).toMatchObject({ id: operationUnitId, property_id: PROPERTY_UUID });
    expect(propertyInsert).toHaveBeenCalledTimes(1);
  });

  it.each([
    ['missing', null, null],
    ['other property', { id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', property_id: 'property-2', archived_at: null }, null],
    ['lookup error', null, { message: 'read denied' }],
  ])('fails closed when a duplicate unit cannot be verified: %s', async (_label, data, error) => {
    const operationUnitId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    unitInsert.mockReturnValueOnce({ select: () => ({ single: async () => ({ data: null, error: { code: '23505', message: 'duplicate key' } }) }) });
    unitSelect.mockReturnValue({ eq: () => ({ eq: () => ({ is: () => ({ maybeSingle: async () => ({ data, error }) }) }) }) });
    await expect(createPropertyWithUnit('user-1', input, PROPERTY_UUID, operationUnitId))
      .rejects.toMatchObject({ name: 'PropertyUnitCreationError', propertyId: PROPERTY_UUID, unitId: operationUnitId });
    expect(unitInsert).toHaveBeenCalledTimes(1);
  });

  it('does not expose a retryable property id when the property insert itself fails', async () => {
    propertyInsert.mockReturnValueOnce({ select: () => ({ single: async () => ({ data: null, error: { message: 'denied' } }) }) });
    await expect(createPropertyWithUnit('user-1', input)).rejects.not.toBeInstanceOf(PropertyUnitCreationError);
    expect(unitInsert).not.toHaveBeenCalled();
  });
});

describe('listIncompleteOwnedProperties', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    from.mockImplementation((table: string) => table === 'properties' ? { select: ownedPropertyQuery } : { select: unitSelect });
  });

  it('returns only owned properties without a visible active unit and normalizes fields', async () => {
    ownedPropertyQuery.mockReturnValue({
      eq: () => ({ is: async () => ({ data: [
        { id: 'empty-1', name: 'Empty One', property_type: 'condo', city: null, state: null, country: null, layout_mode: 'multi_unit' },
        { id: 'whole-home', name: 'Whole Home', property_type: 'single_family', layout_mode: 'whole_home' },
        { id: 'legacy-null', name: 'Legacy', property_type: 'condo', layout_mode: null },
        { id: 'with-unit', name: 'Has Unit', property_type: 'adu', city: 'Portland', state: 'OR', country: 'US', layout_mode: 'multi_unit' },
      ], error: null }) }),
    });
    unitSelect.mockReturnValue({ is: async () => ({ data: [{ property_id: 'with-unit' }], error: null }) });

    await expect(listIncompleteOwnedProperties('user-1')).resolves.toEqual([
      { propertyId: 'empty-1', name: 'Empty One', propertyType: 'condo', city: '', state: '', country: 'US', rentalIntent: null, layoutMode: 'multi_unit' },
    ]);
    expect(ownedPropertyQuery).toHaveBeenCalled();
  });

  it('preserves a valid rental intent and tolerates legacy null or unknown values', async () => {
    ownedPropertyQuery.mockReturnValue({
      eq: () => ({ is: async () => ({ data: [
        { id: 'empty-1', name: 'Empty One', property_type: 'condo', rental_intent: 'not_renting', layout_mode: 'multi_unit' },
      ], error: null }) }),
    });
    unitSelect.mockReturnValue({ is: async () => ({ data: [], error: null }) });
    await expect(listIncompleteOwnedProperties('user-1')).resolves.toEqual([
      expect.objectContaining({ rentalIntent: 'not_renting' }),
    ]);
  });

  it('fails closed and surfaces a recovery lookup error without returning all properties', async () => {
    ownedPropertyQuery.mockReturnValue({ eq: () => ({ is: async () => ({ data: null, error: { message: 'denied' } }) }) });
    unitSelect.mockReturnValue({ is: async () => ({ data: [], error: null }) });
    await expect(listIncompleteOwnedProperties('user-1')).rejects.toEqual({ message: 'denied' });
  });
});
