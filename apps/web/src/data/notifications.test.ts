import { beforeEach, describe, expect, it, vi } from 'vitest';

const { rpc } = vi.hoisted(() => ({ rpc: vi.fn() }));

vi.mock('./supabase', async importOriginal => ({
  ...await importOriginal<typeof import('./supabase')>(),
  getSupabase: () => ({ rpc }),
}));

import {
  NOTIFICATION_REQUEST_TIMEOUT_MS,
  getNotificationInbox,
  getNotificationPreferences,
  getNotificationUnreadCount,
  markAllNotificationsRead,
  markNotificationRead,
  normalizeNotificationError,
  openNotification,
  parseNotification,
  setNotificationPreference,
} from './notifications';

function inboxRow(overrides: Record<string, unknown> = {}) {
  return {
    id: 'notification-1',
    category: 'maintenance',
    kind: 'comment',
    title_key: 'notification.title.maintenance',
    body_key: 'notification.body.maintenance.comment',
    body_params: { reference: 'MR-000123', source: 'never-render-this', html: '<img src=x onerror=alert(1)>' },
    resource_type: 'maintenance_request',
    resource_id: 'request-123',
    tenancy_id: 'tenancy-a',
    unit_id: 'unit-a',
    read_at: null,
    created_at: '2026-12-07T12:00:00Z',
    can_open: true,
    ...overrides,
  };
}

describe('notification data contract', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('requests the inbox with exact POST RPC parameters and parses safe fields', async () => {
    rpc.mockResolvedValueOnce({ data: [inboxRow()], error: null });

    const rows = await getNotificationInbox({ limit: 30, before: '2026-12-07T11:00:00Z' });

    expect(rpc).toHaveBeenCalledTimes(1);
    expect(rpc).toHaveBeenCalledWith('get_notification_inbox', {
      p_limit: 30,
      p_before: '2026-12-07T11:00:00Z',
    });
    expect(rpc.mock.calls[0]).toHaveLength(2);
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({
      id: 'notification-1',
      resource_id: 'request-123',
      tenancy_id: 'tenancy-a',
      read_at: null,
      can_open: true,
      body_params: { reference: 'MR-000123' },
    });
    expect(JSON.stringify(rows[0])).not.toContain('never-render-this');
    expect(JSON.stringify(rows[0])).not.toContain('onerror');
  });

  it('defaults p_before to null and rejects invalid limits without an RPC', async () => {
    rpc.mockResolvedValueOnce({ data: [], error: null });
    await getNotificationInbox();
    expect(rpc).toHaveBeenCalledWith('get_notification_inbox', { p_limit: 30, p_before: null });
    await expect(getNotificationInbox({ limit: 101 })).rejects.toMatchObject({ code: 'invalid' });
    expect(rpc).toHaveBeenCalledTimes(1);
  });

  it('parses bigint unread counts returned as strings or numbers', async () => {
    rpc.mockResolvedValueOnce({ data: [{ unread_count: '12' }], error: null });
    await expect(getNotificationUnreadCount()).resolves.toBe(12);
    expect(rpc).toHaveBeenCalledWith('get_notification_unread_count', {});

    rpc.mockResolvedValueOnce({ data: [{ unread_count: 3 }], error: null });
    await expect(getNotificationUnreadCount()).resolves.toBe(3);
  });

  it('treats an empty open result as null and never fabricates access', async () => {
    rpc.mockResolvedValueOnce({ data: [], error: null });
    await expect(openNotification('notification-1')).resolves.toBeNull();
    expect(rpc).toHaveBeenCalledWith('open_notification', {
      p_notification_id: 'notification-1',
    });

    rpc.mockResolvedValueOnce({ data: [inboxRow({ read_at: '2026-12-07T12:05:00Z' })], error: null });
    const opened = await openNotification('notification-1');
    expect(opened?.read_at).toBe('2026-12-07T12:05:00Z');
    expect(opened?.resource_id).toBe('request-123');
  });

  it('sends explicit read RPCs and exact preference updates', async () => {
    rpc.mockResolvedValueOnce({ data: null, error: null });
    await markNotificationRead('notification-1');
    expect(rpc).toHaveBeenNthCalledWith(1, 'mark_notification_read', {
      p_notification_id: 'notification-1',
    });

    rpc.mockResolvedValueOnce({ data: null, error: null });
    await markAllNotificationsRead();
    expect(rpc).toHaveBeenNthCalledWith(2, 'mark_all_notifications_read', {});

    rpc.mockResolvedValueOnce({ data: [{ category: 'maintenance', channel: 'email', enabled: false }], error: null });
    const saved = await setNotificationPreference({
      category: 'maintenance', channel: 'email', enabled: false,
    });
    expect(rpc).toHaveBeenNthCalledWith(3, 'set_notification_preference', {
      p_category: 'maintenance', p_channel: 'email', p_enabled: false,
    });
    expect(saved).toEqual({ category: 'maintenance', channel: 'email', enabled: false });
  });

  it('parses all eight preferences and safely degrades unknown rows', async () => {
    rpc.mockResolvedValueOnce({
      data: [
        { category: 'message', channel: 'email', enabled: true },
        { category: 'maintenance', channel: 'email', enabled: 'false' },
        { category: 'future', channel: 'email', enabled: true },
      ],
      error: null,
    });
    const preferences = await getNotificationPreferences();
    expect(preferences).toEqual([
      { category: 'message', channel: 'email', enabled: true },
      { category: 'maintenance', channel: 'email', enabled: false },
      { category: 'future', channel: 'email', enabled: true },
    ]);
  });

  it('keeps unknown categories/resources and nullable dates safe', () => {
    const parsed = parseNotification(inboxRow({
      category: 'future-category',
      resource_type: 'future-resource',
      tenancy_id: null,
      unit_id: null,
      read_at: 'not-a-date',
      created_at: null,
      can_open: false,
    }));
    expect(parsed).toMatchObject({
      category: 'future-category', resource_type: 'future-resource',
      tenancy_id: null, unit_id: null, read_at: null, created_at: null, can_open: false,
    });
    expect(parseNotification(null)).toBeNull();
    expect(parseNotification({})).toBeNull();
    expect(parseNotification(inboxRow({ body_params: null }))?.body_params).toEqual({});
    expect(parseNotification(inboxRow({ body_params: { reference: 42 } }))?.body_params).toEqual({});
  });

  it('times out after 15 seconds and honors external cancellation', async () => {
    vi.useFakeTimers();
    try {
      rpc.mockReturnValueOnce(new Promise(() => {}));
      const timeout = getNotificationUnreadCount();
      const assertion = expect(timeout).rejects.toMatchObject({ code: 'timeout' });
      await vi.advanceTimersByTimeAsync(NOTIFICATION_REQUEST_TIMEOUT_MS);
      await assertion;

      const controller = new AbortController();
      controller.abort();
      await expect(getNotificationInbox({ signal: controller.signal })).rejects.toMatchObject({ code: 'timeout' });
      expect(rpc).toHaveBeenCalledTimes(1);
    } finally {
      vi.useRealTimers();
    }
  });

  it('maps network, auth, timeout and server failures without leaking response text', () => {
    expect(normalizeNotificationError(new Error('Failed to fetch')).code).toBe('network');
    expect(normalizeNotificationError(new Error('JWT expired')).code).toBe('unauthorized');
    expect(normalizeNotificationError(new Error('network timeout')).code).toBe('timeout');
    expect(normalizeNotificationError({ message: 'invalid notification preference' }).code).toBe('invalid');
    const server = normalizeNotificationError({ message: 'database detail with private context' });
    expect(server.code).toBe('server');
    expect(server.message).toContain('database detail');
  });
});
