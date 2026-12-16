import { beforeEach, describe, expect, it, vi } from 'vitest';

const from = vi.fn();
const getSupabase = vi.fn(() => ({ from }));

vi.mock('./supabase', () => ({
  getSupabase: () => getSupabase(),
  getInvitationEmailSupabase: vi.fn(),
}));

import { loadMemberships } from './auth';

function query(result: { data?: unknown; error?: unknown }) {
  const builder: Record<string, unknown> = {
    select: vi.fn(),
    order: vi.fn(),
  };
  builder.select = vi.fn(() => builder);
  builder.order = vi.fn(() => builder);
  builder.then = (resolve: (value: unknown) => unknown, reject: (reason?: unknown) => unknown) =>
    Promise.resolve(result).then(resolve, reject);
  return builder;
}

describe('membership portfolio schema compatibility', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('keeps the current columns and usage fields when migration is applied', async () => {
    const row = { membership_id: 'm1', unit_id: 'u1', usage_mode: 'owner_occupied', active_tenancy_id: null };
    const current = query({ data: [row], error: null });
    from.mockReturnValue(current);

    await expect(loadMemberships()).resolves.toEqual([row]);
    expect(current.select).toHaveBeenCalledWith(expect.stringContaining('usage_mode'));
    expect(from).toHaveBeenCalledTimes(1);
  });

  it('falls back to the original nine columns only for a missing usage migration column', async () => {
    const legacyRow = { membership_id: 'm1', unit_id: 'u1', role: 'landlord' };
    const current = query({ data: null, error: { code: '42703', message: 'column memberships.usage_mode does not exist' } });
    const legacy = query({ data: [legacyRow], error: null });
    from.mockReturnValueOnce(current).mockReturnValueOnce(legacy);

    await expect(loadMemberships()).resolves.toEqual([legacyRow]);
    expect(legacy.select).toHaveBeenCalledWith('membership_id, property_id, property_name, unit_id, unit_name, tenancy_id, role, status, joined_at');
    expect(from).toHaveBeenCalledTimes(2);
  });

  it.each([
    { code: '42501', message: 'permission denied for view memberships' },
    { code: undefined, message: 'network request failed' },
    { code: '23503', message: 'foreign key violation' },
  ])('does not hide non-migration failure $message', async error => {
    const current = query({ data: null, error });
    from.mockReturnValue(current);

    await expect(loadMemberships()).rejects.toBe(error);
    expect(from).toHaveBeenCalledTimes(1);
  });
});
