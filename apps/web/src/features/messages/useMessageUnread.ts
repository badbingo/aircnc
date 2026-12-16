import { useCallback, useEffect, useRef, useState } from 'react';
import {
  listMessageConversations,
  summarizeMessageUnread,
  type MessageUnreadSummary,
} from '../../data/messages';

export const MESSAGE_UNREAD_POLL_MS = 12_000;

const EMPTY_SUMMARY: MessageUnreadSummary = { total: 0, byUnit: {}, byProperty: {}, byTenancy: {} };

function sameCounts(a: Record<string, number>, b: Record<string, number>): boolean {
  const aKeys = Object.keys(a);
  const bKeys = Object.keys(b);
  return aKeys.length === bKeys.length && aKeys.every(key => a[key] === b[key]);
}

function sameSummary(a: MessageUnreadSummary, b: MessageUnreadSummary): boolean {
  return a.total === b.total
    && sameCounts(a.byUnit, b.byUnit)
    && sameCounts(a.byProperty, b.byProperty)
    && sameCounts(a.byTenancy, b.byTenancy);
}

export function useMessageUnread(userId: string, scopeKey = '') {
  const [summary, setSummary] = useState<MessageUnreadSummary>(EMPTY_SUMMARY);
  const [conversations, setConversations] = useState<ReturnType<typeof listMessageConversations> extends Promise<infer R> ? R : never>([]);
  const generationRef = useRef(0);
  const requestSeqRef = useRef(0);
  const controllersRef = useRef(new Set<AbortController>());

  const invalidate = useCallback(() => {
    generationRef.current += 1;
    requestSeqRef.current += 1;
    for (const controller of controllersRef.current) controller.abort();
    controllersRef.current.clear();
  }, []);

  const applySummary = useCallback((next: MessageUnreadSummary) => {
    // A conversation list loaded after a read receipt is fresher than an
    // older background poll. Cancel that poll so its delayed response cannot
    // overwrite the badge with the pre-read count.
    requestSeqRef.current += 1;
    for (const controller of controllersRef.current) controller.abort();
    controllersRef.current.clear();
    setSummary(previous => sameSummary(previous, next) ? previous : next);
  }, []);

  const refresh = useCallback(async () => {
    if (!userId || document.visibilityState === 'hidden') return;
    const generation = generationRef.current;
    const requestId = ++requestSeqRef.current;
    for (const controller of controllersRef.current) controller.abort();
    controllersRef.current.clear();
    const controller = new AbortController();
    controllersRef.current.add(controller);
    const current = () => generation === generationRef.current
      && requestId === requestSeqRef.current
      && !controller.signal.aborted;
    try {
      const rows = await listMessageConversations(controller.signal);
      if (!current()) return;
      setConversations(rows);
      const next = summarizeMessageUnread(rows);
      setSummary(previous => sameSummary(previous, next) ? previous : next);
    } catch {
      // Keep the last good badge if a background refresh fails. A later poll
      // or window focus will retry without showing a blocking error.
    } finally {
      controllersRef.current.delete(controller);
    }
  }, [userId]);

  // Never carry one account's count into another account. Unit/scope changes
  // invalidate late responses without briefly clearing the global badge.
  useEffect(() => {
    invalidate();
    setSummary(EMPTY_SUMMARY);
    setConversations([]);
  }, [userId, invalidate]);

  useEffect(() => {
    invalidate();
    void refresh();

    const onVisible = () => {
      if (document.visibilityState === 'visible') void refresh();
      else invalidate();
    };
    const onFocus = () => void refresh();
    const timer = window.setInterval(() => void refresh(), MESSAGE_UNREAD_POLL_MS);
    window.addEventListener('focus', onFocus);
    document.addEventListener('visibilitychange', onVisible);
    return () => {
      window.clearInterval(timer);
      window.removeEventListener('focus', onFocus);
      document.removeEventListener('visibilitychange', onVisible);
      invalidate();
    };
  }, [invalidate, refresh, scopeKey]);

  return { summary, conversations, refresh, invalidate, applySummary };
}
