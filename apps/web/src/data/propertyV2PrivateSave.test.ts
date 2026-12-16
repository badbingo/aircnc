import { beforeEach, describe, expect, it, vi } from 'vitest';
import { emptyPrivateDetails, parsePrivateDetailsDraft, savePrivateDetails, type PrivateDetailsWrite } from './propertyV2';

const mocks = vi.hoisted(() => ({ from: vi.fn(), insert: vi.fn(), update: vi.fn() }));
vi.mock('./supabase', () => ({ getSupabase: () => ({ from: mocks.from }) }));

const PROPERTY_ID = '11111111-1111-4111-8111-111111111111';
const ROW_ID = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
const OTHER_PROPERTY_ID = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';

function write(): PrivateDetailsWrite {
  const parsed = parsePrivateDetailsDraft(PROPERTY_ID, {
    ...emptyPrivateDetails(), insurance_provider: 'Acme', annual_property_tax: '10000',
  });
  if (!parsed.ok) throw new Error('test fixture invalid');
  return parsed.value;
}

function savedRow(overrides: Record<string, unknown> = {}) {
  return {
    ...write(), id: ROW_ID, property_id: PROPERTY_ID, ...overrides,
  };
}

function terminal(result: { data?: unknown; error?: { code?: string; message: string } | null }) {
  return {
    select: vi.fn(() => ({
      single: vi.fn(async () => result),
    })),
  };
}

describe('savePrivateDetails scoped persistence', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mocks.from.mockReturnValue({ insert: mocks.insert, update: mocks.update });
  });

  it('PATCHes only known fields with both record id and property scope for an existing row', async () => {
    const select = vi.fn(() => ({ single: async () => ({ data: savedRow(), error: null }) }));
    const eq = vi.fn();
    const query = { eq, select };
    eq.mockReturnValue(query);
    mocks.update.mockReturnValue({ eq });

    await savePrivateDetails(write(), ROW_ID);
    expect(mocks.update).toHaveBeenCalledTimes(1);
    const patch = mocks.update.mock.calls[0][0];
    expect(patch).toMatchObject({ insurance_provider: 'Acme', annual_property_tax: 10000 });
    expect(patch).not.toHaveProperty('id');
    expect(patch).not.toHaveProperty('property_id');
    expect(mocks.insert).not.toHaveBeenCalled();
    expect(eq.mock.calls).toEqual([
      ['id', ROW_ID], ['property_id', PROPERTY_ID],
    ]);
  });

  it('POSTs the full scoped write only when no existing row is known', async () => {
    mocks.insert.mockReturnValue(terminal({ data: savedRow(), error: null }));
    await savePrivateDetails(write(), null);
    expect(mocks.insert).toHaveBeenCalledWith(expect.objectContaining({
      property_id: PROPERTY_ID, insurance_provider: 'Acme', annual_property_tax: 10000,
    }));
    expect(mocks.update).not.toHaveBeenCalled();
  });

  it('falls back from a duplicate POST to a property-scoped PATCH, never upsert', async () => {
    mocks.insert.mockReturnValue(terminal({ error: { code: '23505', message: 'duplicate property_id' } }));
    const eq = vi.fn().mockReturnValue({
      select: vi.fn(() => ({ single: async () => ({ data: savedRow(), error: null }) })),
    });
    mocks.update.mockReturnValue({ eq });

    await savePrivateDetails(write(), null);
    expect(mocks.insert).toHaveBeenCalledTimes(1);
    expect(mocks.update).toHaveBeenCalledTimes(1);
    expect(eq.mock.calls).toEqual([['property_id', PROPERTY_ID]]);
  });

  it('rejects a response whose property scope does not match the requested property', async () => {
    mocks.insert.mockReturnValue(terminal({ data: savedRow({ property_id: OTHER_PROPERTY_ID }), error: null }));
    await expect(savePrivateDetails(write(), null)).rejects.toThrow('property_scope_mismatch');
  });
});
