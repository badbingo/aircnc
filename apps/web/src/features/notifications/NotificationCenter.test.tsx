import { act, render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { I18nProvider } from '../../lib/i18n';
import { NotificationCenter, type NotificationNavigation } from './NotificationCenter';
import type { Notification, NotificationPreference } from '../../data/notifications';

const {
  getInbox, getUnread, getPreferences, openNotification,
  markAllRead, setPreference,
} = vi.hoisted(() => ({
  getInbox: vi.fn(),
  getUnread: vi.fn(),
  getPreferences: vi.fn(),
  openNotification: vi.fn(),
  markAllRead: vi.fn(),
  setPreference: vi.fn(),
}));

vi.mock('../../data/notifications', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/notifications')>(),
  getNotificationInbox: getInbox,
  getNotificationUnreadCount: getUnread,
  getNotificationPreferences: getPreferences,
  openNotification,
  markAllNotificationsRead: markAllRead,
  setNotificationPreference: setPreference,
}));

function notification(overrides: Partial<Notification> = {}): Notification {
  return {
    id: 'notification-message-1',
    category: 'message',
    kind: 'message.new',
    title_key: 'notification.title.message',
    body_key: 'notification.body.message',
    body_params: {},
    resource_type: 'message',
    resource_id: 'message-resource-9',
    tenancy_id: 'tenancy-a',
    unit_id: 'unit-a',
    read_at: null,
    created_at: new Date().toISOString(),
    can_open: true,
    ...overrides,
  };
}

const emailPreferences: NotificationPreference[] = [
  { category: 'message', channel: 'email', enabled: true },
  { category: 'maintenance', channel: 'email', enabled: true },
  { category: 'invitation', channel: 'email', enabled: true },
  { category: 'system', channel: 'email', enabled: true },
];

function renderCenter(userId = 'user-a', onNavigate = vi.fn()) {
  const user = userEvent.setup();
  const view = render(<I18nProvider><NotificationCenter userId={userId} onNavigate={onNavigate} /></I18nProvider>);
  return { ...view, user, onNavigate };
}

function deferred<T>() {
  let resolve!: (value: T) => void;
  let reject!: (error: unknown) => void;
  const promise = new Promise<T>((res, rej) => { resolve = res; reject = rej; });
  return { promise, resolve, reject };
}

describe('NotificationCenter', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    localStorage.setItem('aircnc.language', 'en');
    getUnread.mockResolvedValue(2);
    getInbox.mockResolvedValue([
      notification(),
      notification({
        id: 'notification-maintenance-1',
        category: 'maintenance',
        kind: 'comment',
        title_key: 'notification.title.maintenance',
        body_key: 'notification.body.maintenance.comment',
        body_params: { reference: 'MR-000123' },
        resource_type: 'maintenance_request',
        resource_id: 'request-123',
        read_at: '2026-12-01T10:00:00Z',
      }),
    ]);
    getPreferences.mockResolvedValue(emailPreferences);
    openNotification.mockImplementation(async (id: string) => notification({
      id,
      read_at: new Date().toISOString(),
    }));
    markAllRead.mockResolvedValue(undefined);
    setPreference.mockImplementation(async input => ({
      category: input.category, channel: input.channel, enabled: input.enabled,
    }));
  });

  it('shows unread count and inbox, marks all read, and renders only safe reference params', async () => {
    const { user } = renderCenter();
    await user.click(screen.getByRole('button', { name: /Notifications/ }));
    const dialog = await screen.findByRole('dialog', { name: 'Notifications' });
    expect(screen.getByRole('button', { name: 'Notifications: 2 Unread' })).toBeInTheDocument();
    expect(await within(dialog).findByText('You have a new message in your conversation.')).toBeInTheDocument();
    expect(within(dialog).getByText('New comment on maintenance request MR-000123.')).toBeInTheDocument();
    expect(getInbox).toHaveBeenCalledWith({ limit: 30, signal: expect.any(AbortSignal) });

    await user.click(within(dialog).getByRole('button', { name: 'Mark all as read' }));
    await waitFor(() => expect(markAllRead).toHaveBeenCalledWith(expect.any(AbortSignal)));
    await waitFor(() => expect(screen.getByRole('button', { name: 'Notifications' })).toBeInTheDocument());
    expect(within(dialog).queryByText('2 Unread')).not.toBeInTheDocument();
  });

  it('calls open before navigation and uses the resource id and returned tenancy', async () => {
    const events: string[] = [];
    openNotification.mockImplementationOnce(async (id: string) => {
      events.push('open');
      return notification({ id, read_at: new Date().toISOString() });
    });
    const onNavigate = vi.fn((_target: NotificationNavigation) => { events.push('navigate'); });
    const { user } = renderCenter('user-a', onNavigate);
    await user.click(screen.getByRole('button', { name: /Notifications/ }));
    const dialog = await screen.findByRole('dialog');
    const row = await within(dialog).findByRole('button', { name: /You have a new message/ });
    expect(dialog).toBeInTheDocument();

    await user.click(row);

    await waitFor(() => expect(onNavigate).toHaveBeenCalledOnce());
    expect(openNotification).toHaveBeenCalledWith('notification-message-1', expect.any(AbortSignal));
    expect(onNavigate).toHaveBeenCalledWith({
      resourceType: 'message',
      resourceId: 'message-resource-9',
      tenancyId: 'tenancy-a',
      unitId: 'unit-a',
    });
    expect(events).toEqual(['open', 'navigate']);
    expect(openNotification.mock.invocationCallOrder[0]).toBeLessThan(onNavigate.mock.invocationCallOrder[0]);
    expect(markAllRead).not.toHaveBeenCalled();
    expect(screen.queryByRole('dialog')).not.toBeInTheDocument();
  });

  it('does not navigate when open returns empty authorization result', async () => {
    openNotification.mockResolvedValueOnce(null);
    const onNavigate = vi.fn();
    const { user } = renderCenter('user-a', onNavigate);
    await user.click(screen.getByRole('button', { name: /Notifications/ }));
    const row = await screen.findByRole('button', { name: /You have a new message/ });

    await user.click(row);

    expect(await screen.findByText('You no longer have access to this item.')).toBeInTheDocument();
    expect(onNavigate).not.toHaveBeenCalled();
    expect(markAllRead).not.toHaveBeenCalled();
    // Empty open means the server did not mark it read.
    expect(screen.getByRole('button', { name: 'Notifications: 2 Unread' })).toBeInTheDocument();
  });

  it('does not navigate from a list-denied context even if the open response is inconsistent', async () => {
    getInbox.mockResolvedValueOnce([notification({ can_open: false })]);
    openNotification.mockResolvedValueOnce(notification({ can_open: true, read_at: new Date().toISOString() }));
    const onNavigate = vi.fn();
    const { user } = renderCenter('user-a', onNavigate);
    await user.click(screen.getByRole('button', { name: /Notifications/ }));
    const row = await screen.findByRole('button', { name: /You have a new message/ });
    expect(screen.getByText('You no longer have access to this item.')).toBeInTheDocument();

    await user.click(row);
    await waitFor(() => expect(openNotification).toHaveBeenCalled());
    expect(onNavigate).not.toHaveBeenCalled();
  });

  it('does not navigate when reauthorization itself returns can_open=false', async () => {
    openNotification.mockResolvedValueOnce(notification({ can_open: false }));
    const onNavigate = vi.fn();
    const { user } = renderCenter('user-a', onNavigate);
    await user.click(screen.getByRole('button', { name: /Notifications/ }));
    const row = await screen.findByRole('button', { name: /You have a new message/ });

    await user.click(row);

    expect(await screen.findByText('You no longer have access to this item.')).toBeInTheDocument();
    expect(onNavigate).not.toHaveBeenCalled();
  });

  it('rolls back an optimistic email preference when the RPC fails', async () => {
    setPreference.mockRejectedValueOnce(new Error('network'));
    const { user } = renderCenter();
    await user.click(screen.getByRole('button', { name: /Notifications/ }));
    const toggle = await screen.findByRole('switch', { name: 'Messages · Email' });
    await waitFor(() => expect(toggle).toBeChecked());

    await user.click(toggle);
    await waitFor(() => expect(screen.getByText('Your preference couldn’t be saved. The previous setting was restored.')).toBeInTheDocument());
    expect(toggle).toBeChecked();
    expect(setPreference).toHaveBeenCalledWith({
      category: 'message', channel: 'email', enabled: false, signal: expect.any(AbortSignal),
    });
  });

  it('shows loading, empty and recoverable error states', async () => {
    const firstInbox = deferred<Notification[]>();
    getInbox.mockReturnValueOnce(firstInbox.promise);
    const { user, unmount } = renderCenter();
    await user.click(screen.getByRole('button', { name: /Notifications/ }));
    expect(screen.getByText('Loading…')).toBeInTheDocument();
    await act(async () => { firstInbox.resolve([]); await firstInbox.promise; });
    expect(await screen.findByText('You’re all caught up.')).toBeInTheDocument();
    unmount();

    getInbox.mockRejectedValueOnce(new Error('offline'));
    const second = renderCenter();
    await second.user.click(screen.getByRole('button', { name: /Notifications/ }));
    expect(await screen.findByText('Notifications couldn’t be loaded.')).toBeInTheDocument();
    getInbox.mockResolvedValueOnce([]);
    await second.user.click(screen.getByRole('button', { name: 'Try again' }));
    expect(await screen.findByText('You’re all caught up.')).toBeInTheDocument();
  });

  it('drops a delayed open result after account switch and never navigates with old resource context', async () => {
    const oldOpen = deferred<Notification | null>();
    openNotification.mockReturnValueOnce(oldOpen.promise);
    const onNavigate = vi.fn();
    const view = renderCenter('user-a', onNavigate);
    await view.user.click(screen.getByRole('button', { name: /Notifications/ }));
    const row = await screen.findByRole('button', { name: /You have a new message/ });
    await view.user.click(row);
    await waitFor(() => expect(openNotification).toHaveBeenCalledWith('notification-message-1', expect.any(AbortSignal)));

    view.rerender(<I18nProvider><NotificationCenter userId="user-b" onNavigate={onNavigate} /></I18nProvider>);
    await act(async () => {
      oldOpen.resolve(notification({ read_at: new Date().toISOString() }));
      await oldOpen.promise;
    });

    expect(onNavigate).not.toHaveBeenCalled();
    expect(screen.queryByRole('dialog')).not.toBeInTheDocument();
  });

  it('invalidates old inbox and unread responses after account switch', async () => {
    const oldUnread = deferred<number>();
    const oldInbox = deferred<Notification[]>();
    getUnread.mockReturnValueOnce(oldUnread.promise).mockResolvedValue(0);
    getInbox.mockReturnValueOnce(oldInbox.promise).mockResolvedValueOnce([]);
    const onNavigate = vi.fn();
    const view = renderCenter('user-a', onNavigate);
    await view.user.click(screen.getByRole('button', { name: /Notifications/ }));
    await waitFor(() => expect(getInbox).toHaveBeenCalledTimes(1));

    view.rerender(<I18nProvider><NotificationCenter userId="user-b" onNavigate={onNavigate} /></I18nProvider>);
    await act(async () => {
      oldUnread.resolve(99);
      oldInbox.resolve([notification({ id: 'old-account-row' })]);
      await Promise.all([oldUnread.promise, oldInbox.promise]);
    });

    await waitFor(() => expect(screen.getByRole('button', { name: 'Notifications' })).toBeInTheDocument());
    expect(screen.queryByText('99')).not.toBeInTheDocument();
    await view.user.click(screen.getByRole('button', { name: 'Notifications' }));
    expect(await screen.findByText('You’re all caught up.')).toBeInTheDocument();
    expect(screen.queryByText('You have a new message in your conversation.')).not.toBeInTheDocument();
    expect(getInbox).toHaveBeenLastCalledWith({ limit: 30, signal: expect.any(AbortSignal) });
  });
});
