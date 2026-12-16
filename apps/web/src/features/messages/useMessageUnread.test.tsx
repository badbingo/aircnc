import { act, render, screen } from '@testing-library/react';
import { beforeEach, afterEach, describe, expect, it, vi } from 'vitest';
import type { MessageConversation } from '../../data/messages';
import { listMessageConversations } from '../../data/messages';
import { MESSAGE_UNREAD_POLL_MS, useMessageUnread } from './useMessageUnread';

vi.mock('../../data/messages', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/messages')>(),
  listMessageConversations: vi.fn(),
}));

function conversation(unitId: string, unread: number): MessageConversation {
  return {
    tenancy: { id: `tenancy-${unitId}`, unit_id: unitId, status: 'active' },
    property: { id: `property-${unitId}`, name: 'Property' },
    unit: { id: unitId, name: `Unit ${unitId}` },
    viewer_role: 'landlord', member_id: null, last_message: null,
    unread_count: unread, last_read_seq: 1, last_delivered_seq: 1,
  };
}

function deferred<T>() {
  let resolve!: (value: T) => void;
  const promise = new Promise<T>(next => { resolve = next; });
  return { promise, resolve };
}

function Harness({ userId, scopeKey = '' }: { userId: string; scopeKey?: string }) {
  const { summary } = useMessageUnread(userId, scopeKey);
  return <>
    <output data-testid="total">{summary.total}</output>
    <output data-testid="unit-a">{summary.byUnit['unit-a'] ?? 0}</output>
    <output data-testid="unit-b">{summary.byUnit['unit-b'] ?? 0}</output>
  </>;
}

async function flush() {
  await act(async () => { await Promise.resolve(); await Promise.resolve(); });
}

describe('global message unread refresh', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    vi.clearAllMocks();
    vi.mocked(listMessageConversations).mockResolvedValue([]);
    vi.spyOn(document, 'visibilityState', 'get').mockReturnValue('visible');
  });

  afterEach(() => {
    vi.useRealTimers();
    vi.restoreAllMocks();
  });

  it('refreshes on the 12-second poll, window focus and visible tab', async () => {
    vi.mocked(listMessageConversations).mockResolvedValue([
      conversation('unit-a', 2), conversation('unit-b', 3),
    ]);
    render(<Harness userId="user-a" />);
    await flush();
    expect(screen.getByTestId('total')).toHaveTextContent('5');
    expect(screen.getByTestId('unit-a')).toHaveTextContent('2');
    expect(listMessageConversations).toHaveBeenCalledTimes(1);

    await act(async () => { await vi.advanceTimersByTimeAsync(MESSAGE_UNREAD_POLL_MS - 1); });
    expect(listMessageConversations).toHaveBeenCalledTimes(1);
    await act(async () => { await vi.advanceTimersByTimeAsync(1); });
    expect(listMessageConversations).toHaveBeenCalledTimes(2);

    act(() => { window.dispatchEvent(new Event('focus')); });
    expect(listMessageConversations).toHaveBeenCalledTimes(3);

    Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => 'hidden' });
    act(() => { document.dispatchEvent(new Event('visibilitychange')); });
    Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => 'visible' });
    act(() => { document.dispatchEvent(new Event('visibilitychange')); });
    expect(listMessageConversations).toHaveBeenCalledTimes(4);
  });

  it('clears the account badge and ignores a late response after account switch', async () => {
    const oldRequest = deferred<MessageConversation[]>();
    const newRequest = deferred<MessageConversation[]>();
    vi.mocked(listMessageConversations)
      .mockImplementationOnce(() => oldRequest.promise)
      .mockImplementationOnce(() => newRequest.promise);
    const view = render(<Harness userId="user-a" />);
    const oldSignal = vi.mocked(listMessageConversations).mock.calls[0][0];
    expect(oldSignal?.aborted).toBe(false);

    view.rerender(<Harness userId="user-b" />);
    expect(screen.getByTestId('total')).toHaveTextContent('0');
    expect(oldSignal?.aborted).toBe(true);
    const newSignal = vi.mocked(listMessageConversations).mock.calls[1][0];

    oldRequest.resolve([conversation('unit-a', 9)]);
    await flush();
    expect(screen.getByTestId('total')).toHaveTextContent('0');
    expect(screen.getByTestId('unit-a')).toHaveTextContent('0');

    newRequest.resolve([conversation('unit-b', 4)]);
    await flush();
    expect(newSignal?.aborted).toBe(false);
    expect(screen.getByTestId('total')).toHaveTextContent('4');
    expect(screen.getByTestId('unit-b')).toHaveTextContent('4');
  });

  it('aborts the old unit request on scope change and on unmount', async () => {
    const first = deferred<MessageConversation[]>();
    const second = deferred<MessageConversation[]>();
    vi.mocked(listMessageConversations)
      .mockImplementationOnce(() => first.promise)
      .mockImplementationOnce(() => second.promise);
    const view = render(<Harness userId="user-a" scopeKey="unit-a" />);
    const firstSignal = vi.mocked(listMessageConversations).mock.calls[0][0];

    view.rerender(<Harness userId="user-a" scopeKey="unit-b" />);
    expect(firstSignal?.aborted).toBe(true);
    const secondSignal = vi.mocked(listMessageConversations).mock.calls[1][0];
    view.unmount();
    expect(secondSignal?.aborted).toBe(true);

    first.resolve([conversation('unit-a', 7)]);
    second.resolve([conversation('unit-b', 8)]);
    await flush();
    expect(firstSignal?.aborted).toBe(true);
    expect(secondSignal?.aborted).toBe(true);
  });
});
