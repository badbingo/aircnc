import { useCallback, useEffect, useRef, useState } from 'react';
import type { MessageConversation } from '../../data/messages';

export type IncomingMessageAlert = {
  id: string;
  tenancyId: string;
  unitName: string;
};

type AudioContextCtor = typeof AudioContext;

function audioContextConstructor(): AudioContextCtor | null {
  if (typeof window === 'undefined') return null;
  return window.AudioContext
    ?? (window as Window & { webkitAudioContext?: AudioContextCtor }).webkitAudioContext
    ?? null;
}

/** Small two-note chime. No remote asset, notification permission or service worker. */
export function playMessageChime(context: AudioContext) {
  if (context.state !== 'running') return;
  const now = context.currentTime;
  const gain = context.createGain();
  gain.gain.setValueAtTime(0.0001, now);
  gain.gain.exponentialRampToValueAtTime(0.075, now + 0.018);
  gain.gain.exponentialRampToValueAtTime(0.0001, now + 0.34);
  gain.connect(context.destination);
  for (const [index, frequency] of [659.25, 880] .entries()) {
    const oscillator = context.createOscillator();
    const start = now + index * 0.13;
    oscillator.type = 'sine';
    oscillator.frequency.setValueAtTime(frequency, start);
    oscillator.connect(gain);
    oscillator.start(start);
    oscillator.stop(start + 0.18);
    oscillator.onended = () => {
      if (index === 1) {
        gain.disconnect();
        oscillator.disconnect();
      }
    };
  }
}

export function useIncomingMessageAlerts(
  rows: MessageConversation[],
  userId: string,
  activeTenancyId: string | null,
) {
  const previous = useRef<Map<string, string | null> | null>(null);
  const activeRef = useRef(activeTenancyId);
  const [alert, setAlert] = useState<IncomingMessageAlert | null>(null);
  const contextRef = useRef<AudioContext | null>(null);
  const dismissTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  activeRef.current = activeTenancyId;

  const dismiss = useCallback(() => {
    if (dismissTimer.current) clearTimeout(dismissTimer.current);
    dismissTimer.current = null;
    setAlert(null);
  }, []);

  useEffect(() => {
    const Ctor = audioContextConstructor();
    if (!Ctor) return;
    const unlock = () => {
      try {
        const context = contextRef.current ?? new Ctor();
        contextRef.current = context;
        if (context.state === 'suspended') void context.resume().catch(() => {});
      } catch { /* Audio is optional; the visual alert still works. */ }
    };
    window.addEventListener('pointerdown', unlock, { once: true });
    window.addEventListener('keydown', unlock, { once: true });
    return () => {
      window.removeEventListener('pointerdown', unlock);
      window.removeEventListener('keydown', unlock);
      if (dismissTimer.current) clearTimeout(dismissTimer.current);
      const context = contextRef.current;
      contextRef.current = null;
      if (context && context.state !== 'closed') void context.close().catch(() => {});
    };
  }, []);

  useEffect(() => {
    const next = new Map(rows.map(row => [row.tenancy.id, row.last_message?.id ?? null]));
    const before = previous.current;
    previous.current = next;
    // Never ring for pre-existing unread history when the page/account opens.
    if (!before) return;
    let incoming: MessageConversation | null = null;
    for (const row of rows) {
      const last = row.last_message;
      if (!last || last.kind !== 'user' || last.sender_id === userId) continue;
      if (!before.has(row.tenancy.id) || before.get(row.tenancy.id) === last.id) continue;
      const activelyVisible = !document.hidden && activeRef.current === row.tenancy.id;
      if (activelyVisible) continue;
      incoming = row;
      break;
    }
    if (!incoming) return;
    setAlert({
      id: incoming.last_message!.id,
      tenancyId: incoming.tenancy.id,
      unitName: incoming.unit?.name ?? incoming.property?.name ?? '',
    });
    if (dismissTimer.current) clearTimeout(dismissTimer.current);
    dismissTimer.current = setTimeout(() => setAlert(null), 7000);
    const context = contextRef.current;
    if (context) {
      if (context.state === 'suspended') void context.resume().then(() => playMessageChime(context)).catch(() => {});
      else playMessageChime(context);
    }
  }, [rows, userId]);

  return { alert, dismiss };
}
