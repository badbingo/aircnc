import { act, renderHook } from '@testing-library/react';
import { describe, expect, it, beforeEach, afterEach, vi } from 'vitest';
import type { MessageConversation } from '../../data/messages';
import { useIncomingMessageAlerts } from './useIncomingMessageAlerts';

function conversation(tenancyId: string, messageId: string, senderId = 'tenant-a'): MessageConversation {
  return {
    tenancy: { id: tenancyId, unit_id: `unit-${tenancyId}`, status: 'active' },
    property: { id: 'property', name: 'Property' },
    unit: { id: `unit-${tenancyId}`, name: `Home ${tenancyId}` },
    viewer_role: 'landlord', member_id: null,
    last_message: { id: messageId, body: 'Hello', sender_id: senderId, kind: 'user', event_code: null, created_at: '2026-12-08T00:00:00Z', has_image: false },
    unread_count: 1, last_read_seq: 1, last_delivered_seq: 1,
  };
}

describe('incoming message alerts', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    vi.spyOn(document, 'hidden', 'get').mockReturnValue(false);
  });
  afterEach(() => { vi.useRealTimers(); vi.restoreAllMocks(); });

  it('does not ring for history, own messages or the open conversation', () => {
    const { result, rerender } = renderHook(
      ({ rows, active }: { rows: MessageConversation[]; active: string | null }) => useIncomingMessageAlerts(rows, 'landlord', active),
      { initialProps: { rows: [conversation('tenancy-a', 'old')], active: 'tenancy-a' } },
    );
    expect(result.current.alert).toBeNull();

    rerender({ rows: [conversation('tenancy-a', 'own', 'landlord')], active: 'tenancy-a' });
    expect(result.current.alert).toBeNull();

    rerender({ rows: [conversation('tenancy-a', 'new')], active: 'tenancy-a' });
    expect(result.current.alert).toBeNull();
  });

  it('alerts for another conversation and dismisses automatically', () => {
    const { result, rerender } = renderHook(
      ({ rows, active }) => useIncomingMessageAlerts(rows, 'landlord', active),
      { initialProps: { rows: [conversation('tenancy-a', 'old')], active: null as string | null } },
    );
    rerender({ rows: [conversation('tenancy-a', 'new')], active: null });
    expect(result.current.alert).toMatchObject({ id: 'new', tenancyId: 'tenancy-a' });

    act(() => { vi.advanceTimersByTime(7000); });
    expect(result.current.alert).toBeNull();
  });

  it('alerts for an open conversation while the tab is hidden', () => {
    const { result, rerender } = renderHook(
      ({ rows, active }) => useIncomingMessageAlerts(rows, 'landlord', active),
      { initialProps: { rows: [conversation('tenancy-a', 'old')], active: 'tenancy-a' } },
    );
    Object.defineProperty(document, 'hidden', { configurable: true, get: () => true });
    rerender({ rows: [conversation('tenancy-a', 'new')], active: 'tenancy-a' });
    expect(result.current.alert?.tenancyId).toBe('tenancy-a');
  });
});
