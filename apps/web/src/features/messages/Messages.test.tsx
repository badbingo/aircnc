import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import type { Session } from '@supabase/supabase-js';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { I18nProvider } from '../../lib/i18n';
import { translateResource } from '../../data/translation';
import { Messages } from './Messages';
import {
  downloadMessageImage, getMessages, listMessageConversations, markMessagesRead,
  sendMessage, markMessagesDelivered, subscribeTenancyMessages, type ChatMessage, type MessageConversation,
} from '../../data/messages';

vi.mock('../../data/translation', () => ({ translateResource: vi.fn() }));

vi.mock('../../data/messages', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/messages')>(),
  listMessageConversations: vi.fn(),
  getMessages: vi.fn(),
  sendMessage: vi.fn(),
  markMessagesRead: vi.fn(),
  markMessagesDelivered: vi.fn(),
  downloadMessageImage: vi.fn(),
  subscribeTenancyMessages: vi.fn(),
  uploadMessageImage: vi.fn(),
}));

const session = { user: { id: 'user-landlord' } } as Session;

function conversation(id = 'tenancy-a', status: 'active' | 'ended' = 'active'): MessageConversation {
  return {
    tenancy: { id, unit_id: `unit-${id}`, status },
    property: { id: `property-${id}`, name: 'Garden Property' },
    unit: { id: `unit-${id}`, name: 'Garden ADU' },
    viewer_role: 'landlord', member_id: null, last_message: null,
    unread_count: 2, last_read_seq: 4, last_delivered_seq: 8,
  };
}

function message(id: string, seq: number, body: string, extra: Partial<ChatMessage> = {}): ChatMessage {
  return {
    id, seq, tenancy_id: 'tenancy-a', sender_id: 'user-tenant', sender_name: 'Tenant',
    body, kind: 'user', event_code: null, created_at: '2026-12-07T10:00:00Z', attachment: null, ...extra,
  };
}

function page(messages: ChatMessage[], hasMore = false) {
  return { messages, has_more: hasMore, last_read_seq: messages.at(-1)?.seq ?? 0 };
}

function renderMessages(tenancyId = 'tenancy-a') {
  return render(<I18nProvider><Messages session={session} tenancyId={tenancyId} /></I18nProvider>);
}

describe('private tenancy messages', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(translateResource).mockReset();
    vi.mocked(listMessageConversations).mockResolvedValue([conversation()]);
    vi.mocked(getMessages).mockResolvedValue(page([message('m8', 8, 'Can I pick up the key?')]));
    vi.mocked(markMessagesRead).mockResolvedValue({ last_read_seq: 8, last_delivered_seq: 8 });
    vi.mocked(markMessagesDelivered).mockResolvedValue({ last_read_seq: 0, last_delivered_seq: 8 });
    vi.mocked(sendMessage).mockImplementation(async ({ clientMessageId }) => ({
      id: 'sent-1', seq: 9, tenancy_id: 'tenancy-a', created_at: '2026-12-07T10:05:00Z',
      client_message_id: clientMessageId, duplicate: false,
    }));
    vi.mocked(downloadMessageImage).mockResolvedValue(new Blob(['image'], { type: 'image/png' }));
    vi.mocked(subscribeTenancyMessages).mockReturnValue(() => {});
  });

  it('renders unread conversations, long text and fixed system events', async () => {
    const longText = `Maintenance access ${'A'.repeat(180)}`;
    vi.mocked(getMessages).mockResolvedValue(page([
      message('m7', 7, longText),
      message('m8', 8, '', { kind: 'system', event_code: 'member.removed', sender_id: 'system' }),
    ]));
    renderMessages();
    expect(await screen.findByText(longText)).toBeInTheDocument();
    expect(screen.getByText("A member's access to this conversation was removed.")).toBeInTheDocument();
    expect(screen.getByLabelText('2 unread')).toBeInTheDocument();
    expect(screen.getByText('Chat is for everyday coordination, not legal delivery or urgent emergency response.')).toBeInTheDocument();
    await waitFor(() => expect(markMessagesRead).toHaveBeenCalledWith('tenancy-a', 8));
  });

  it('reports the authoritative unread summary again after opening and reading a thread', async () => {
    const onUnreadSummary = vi.fn();
    const read = { ...conversation(), unread_count: 0 };
    vi.mocked(listMessageConversations).mockResolvedValue([read]).mockResolvedValueOnce([conversation()]);
    render(<I18nProvider><Messages session={session} tenancyId="tenancy-a" onUnreadSummary={onUnreadSummary} /></I18nProvider>);

    expect(await screen.findByText('Can I pick up the key?')).toBeInTheDocument();
    await waitFor(() => expect(onUnreadSummary).toHaveBeenCalledWith({
      total: 2,
      byUnit: { 'unit-tenancy-a': 2 },
      byProperty: { 'property-tenancy-a': 2 },
      byTenancy: { 'tenancy-a': 2 },
    }));
    await waitFor(() => expect(markMessagesRead).toHaveBeenCalledWith('tenancy-a', 8));
    await waitFor(() => expect(onUnreadSummary).toHaveBeenLastCalledWith({
      total: 0, byUnit: {}, byProperty: {}, byTenancy: {},
    }));
  });

  it('keeps the original conversation and composer usable after translation fails', async () => {
    const user = userEvent.setup();
    vi.mocked(translateResource).mockRejectedValueOnce(new Error('unavailable'));
    renderMessages();
    await screen.findByText('Can I pick up the key?');
    await user.click(screen.getByRole('button', { name: 'Translate to English' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('original text is unchanged');
    expect(screen.getByText('Can I pick up the key?')).toBeInTheDocument();
    const composer = screen.getByLabelText('Write a message…');
    await user.type(composer, 'Yes, six works.');
    expect(composer).toHaveValue('Yes, six works.');
    await user.click(screen.getByRole('button', { name: 'Send message' }));
    await waitFor(() => expect(sendMessage).toHaveBeenCalledTimes(1));
    expect(vi.mocked(sendMessage).mock.calls[0][0].body).toBe('Yes, six works.');
  });

  it('reuses the same client UUID after a failed send and never duplicates it', async () => {
    const user = userEvent.setup();
    vi.mocked(sendMessage).mockRejectedValueOnce(new Error('network')).mockResolvedValueOnce({
      id: 'sent-1', seq: 9, tenancy_id: 'tenancy-a', created_at: '2026-12-07T10:05:00Z',
      client_message_id: 'same', duplicate: false,
    });
    renderMessages();
    const composer = await screen.findByLabelText('Write a message…');
    await user.type(composer, 'I will be there at six.');
    await user.click(screen.getByRole('button', { name: 'Send message' }));
    expect(await screen.findByText('Not sent')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Retry' }));
    await waitFor(() => expect(sendMessage).toHaveBeenCalledTimes(2));
    const first = vi.mocked(sendMessage).mock.calls[0][0];
    const second = vi.mocked(sendMessage).mock.calls[1][0];
    expect(first.clientMessageId).toBe(second.clientMessageId);
    expect(first.body).toBe('I will be there at six.');
    expect(screen.queryByText('Not sent')).not.toBeInTheDocument();
  });

  it('accepts a duplicate response after an uncertain send outcome and retries with the same key', async () => {
    const user = userEvent.setup();
    vi.mocked(sendMessage).mockRejectedValueOnce(new Error('timeout')).mockResolvedValueOnce({
      id: 'sent-timeout', seq: 9, tenancy_id: 'tenancy-a', created_at: '2026-12-07T10:05:00Z',
      client_message_id: 'same', duplicate: true,
    });
    renderMessages();
    const composer = await screen.findByLabelText('Write a message…');
    await user.type(composer, 'Timeout may have committed.');
    await user.click(screen.getByRole('button', { name: 'Send message' }));
    await user.click(await screen.findByRole('button', { name: 'Retry' }));
    await waitFor(() => expect(sendMessage).toHaveBeenCalledTimes(2));
    const first = vi.mocked(sendMessage).mock.calls[0][0];
    const second = vi.mocked(sendMessage).mock.calls[1][0];
    expect(second.clientMessageId).toBe(first.clientMessageId);
    expect(screen.queryByText('Not sent')).not.toBeInTheDocument();
    expect(screen.queryByTestId(/^pending-/)).not.toBeInTheDocument();
  });

  it('loads earlier messages with the oldest loaded seq and keeps stable order', async () => {
    const user = userEvent.setup();
    vi.mocked(getMessages).mockImplementation(async (_id, beforeSeq) => beforeSeq
      ? page([message('m1', 1, 'Earlier message')], false)
      : page([message('m21', 21, 'Newest loaded')], true));
    renderMessages();
    expect(await screen.findByText('Newest loaded')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Earlier messages' }));
    expect(await screen.findByText('Earlier message')).toBeInTheDocument();
    expect(getMessages).toHaveBeenLastCalledWith('tenancy-a', 21);
    expect(screen.queryByRole('button', { name: 'Earlier messages' })).not.toBeInTheDocument();
  });

  it('makes an ended tenancy read-only', async () => {
    vi.mocked(listMessageConversations).mockResolvedValue([conversation('tenancy-ended', 'ended')]);
    renderMessages('tenancy-ended');
    expect(await screen.findByText('This lease has ended. Landlords can keep the history; sending is disabled.')).toBeInTheDocument();
    expect(screen.getByLabelText('Write a message…')).toBeDisabled();
    expect(screen.getByRole('button', { name: 'Send message' })).toBeDisabled();
  });

  it('surfaces revoked image access without exposing a storage path', async () => {
    const user = userEvent.setup();
    vi.mocked(getMessages).mockResolvedValue(page([
      message('m8', 8, 'Photo', { attachment: { id: 'attachment-secret', mime_type: 'image/png', size_bytes: 100 } }),
    ]));
    vi.mocked(downloadMessageImage).mockRejectedValueOnce(new Error('image_not_accessible'));
    renderMessages();
    await user.click(await screen.findByRole('button', { name: 'Open photo' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('This photo is no longer available.');
    expect(document.body).not.toHaveTextContent('storage_path');
  });

  it('keeps loaded message images alive when a draft image is removed', async () => {
    const user = userEvent.setup();
    const revoke = vi.fn();
    const createUrl = vi.fn().mockReturnValueOnce('blob:loaded-message').mockReturnValueOnce('blob:draft-image');
    vi.stubGlobal('URL', { ...URL, createObjectURL: createUrl, revokeObjectURL: revoke });
    vi.mocked(getMessages).mockResolvedValue(page([
      message('m8', 8, '', { attachment: { id: 'attachment-1', mime_type: 'image/png', size_bytes: 100 } }),
    ]));
    const { container } = renderMessages();
    await user.click(await screen.findByRole('button', { name: 'Open photo' }));
    await waitFor(() => expect(createUrl).toHaveBeenCalledTimes(1));
    const file = new File(['image'], 'photo.png', { type: 'image/png' });
    const input = container.querySelector('input[type="file"]') as HTMLInputElement;
    await user.upload(input, file);
    await user.click(screen.getByRole('button', { name: 'Remove selected photo' }));
    expect(revoke).toHaveBeenCalledTimes(1);
    expect(revoke).toHaveBeenCalledWith('blob:draft-image');
    expect(revoke).not.toHaveBeenCalledWith('blob:loaded-message');
    vi.unstubAllGlobals();
  });

  it('only auto-selects and displays conversations for the current unit', async () => {
    const otherUnit = { ...conversation('tenancy-b'), tenancy: { id: 'tenancy-b', unit_id: 'unit-b', status: 'active' as const }, unit: { id: 'unit-b', name: 'Other Unit' } };
    const currentUnit = { ...conversation('tenancy-a'), tenancy: { id: 'tenancy-a', unit_id: 'unit-a', status: 'active' as const } };
    vi.mocked(listMessageConversations).mockResolvedValue([otherUnit, currentUnit]);
    vi.mocked(getMessages).mockImplementation(async id => page([message('m-'+id, 8, `Message for ${id}`, { tenancy_id: id })]));
    render(<I18nProvider><Messages session={session} unitId="unit-a" /></I18nProvider>);
    expect(await screen.findByText('Message for tenancy-a')).toBeInTheDocument();
    expect(screen.queryByTestId('conversation-tenancy-b')).not.toBeInTheDocument();
    expect(screen.queryByText('Message for tenancy-b')).not.toBeInTheDocument();
    expect(getMessages).not.toHaveBeenCalledWith('tenancy-b');
  });

  it('opens an explicitly requested ended conversation in the landlord unit instead of the current one', async () => {
    const current = { ...conversation('tenancy-current'), tenancy: { id: 'tenancy-current', unit_id: 'unit-a', status: 'active' as const } };
    const history = { ...conversation('tenancy-history', 'ended'), tenancy: { id: 'tenancy-history', unit_id: 'unit-a', status: 'ended' as const } };
    vi.mocked(listMessageConversations).mockResolvedValue([current, history]);
    vi.mocked(getMessages).mockImplementation(async id => page([message(`m-${id}`, 8, `Thread ${id}`, { tenancy_id: id })]));
    const onUnavailable = vi.fn();
    render(<I18nProvider><Messages session={session} unitId="unit-a" tenancyId="tenancy-history" onTenancyUnavailable={onUnavailable} /></I18nProvider>);

    expect(await screen.findByText('Thread tenancy-history')).toBeInTheDocument();
    expect(getMessages).toHaveBeenCalledWith('tenancy-history');
    expect(getMessages).not.toHaveBeenCalledWith('tenancy-current');
    expect(onUnavailable).not.toHaveBeenCalled();
  });

  it.each(['00000000-0000-4000-8000-000000000000', 'tenancy-other-unit', 'tenancy-forbidden'])('does not substitute another conversation for unavailable target %s', async target => {
    const current = { ...conversation('tenancy-current'), tenancy: { id: 'tenancy-current', unit_id: 'unit-a', status: 'active' as const } };
    const otherUnit = { ...conversation('tenancy-other-unit'), tenancy: { id: 'tenancy-other-unit', unit_id: 'unit-b', status: 'active' as const } };
    vi.mocked(listMessageConversations).mockResolvedValue([current, otherUnit]);
    const onUnavailable = vi.fn();
    render(<I18nProvider><Messages session={session} unitId="unit-a" tenancyId={target} onTenancyUnavailable={onUnavailable} autoSelectFirst={false} /></I18nProvider>);

    await waitFor(() => expect(onUnavailable).toHaveBeenCalledWith(target));
    expect(getMessages).not.toHaveBeenCalled();
    expect(screen.getByTestId(`conversation-tenancy-current`)).toBeInTheDocument();
    expect(screen.queryByTestId('conversation-tenancy-other-unit')).not.toBeInTheDocument();
    expect(screen.queryByText(/Can I pick up the key/)).not.toBeInTheDocument();
  });

  it('reauthorizes an already loaded image and removes it if access was revoked', async () => {
    const user = userEvent.setup();
    vi.mocked(getMessages).mockResolvedValue(page([
      message('m8', 8, 'Photo', { attachment: { id: 'attachment-secret', mime_type: 'image/png', size_bytes: 100 } }),
    ]));
    vi.mocked(downloadMessageImage).mockResolvedValueOnce(new Blob(['image'], { type: 'image/png' })).mockRejectedValueOnce(new Error('revoked'));
    renderMessages();
    const open = await screen.findByRole('button', { name: 'Open photo' });
    await user.click(open);
    await waitFor(() => expect(screen.getByRole('img', { name: 'Image attachment' })).toBeInTheDocument());
    await user.click(screen.getByRole('button', { name: 'Open photo' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('This photo is no longer available.');
    expect(screen.queryByRole('img', { name: 'Photo attachment' })).not.toBeInTheDocument();
    expect(downloadMessageImage).toHaveBeenCalledTimes(2);
  });

  it('does not let a delayed response from the previous tenancy replace the new thread', async () => {
    let resolveOld: (value: ReturnType<typeof page>) => void = () => {};
    vi.mocked(listMessageConversations).mockResolvedValue([conversation('tenancy-a'), conversation('tenancy-b')]);
    vi.mocked(getMessages).mockImplementation((id) => {
      if (id === 'tenancy-a') return new Promise(resolve => { resolveOld = resolve; });
      return Promise.resolve(page([message('mb', 2, 'New thread message', { tenancy_id: 'tenancy-b' })]));
    });
    const view = renderMessages('tenancy-a');
    await waitFor(() => expect(getMessages).toHaveBeenCalledWith('tenancy-a'));
    view.rerender(<I18nProvider><Messages session={session} tenancyId="tenancy-b" /></I18nProvider>);
    expect(await screen.findByText('New thread message')).toBeInTheDocument();
    resolveOld(page([message('old-secret', 99, 'OLD PRIVATE MESSAGE')]));
    await waitFor(() => expect(getMessages).toHaveBeenCalledWith('tenancy-b'));
    await new Promise(resolve => setTimeout(resolve, 20));
    expect(screen.queryByText('OLD PRIVATE MESSAGE')).not.toBeInTheDocument();
    expect(screen.getByText('New thread message')).toBeInTheDocument();
  });
});
