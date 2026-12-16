import { useCallback, useEffect, useRef, useState } from 'react';
import { Button } from '../../components/ui';
import { Icon, type IconName } from '../../components/Icon';
import { useI18n, type CopyKey } from '../../lib/i18n';
import {
  getNotificationInbox,
  getNotificationPreferences,
  getNotificationUnreadCount,
  markAllNotificationsRead,
  openNotification,
  setNotificationPreference,
  type Notification,
  type NotificationCategory,
} from '../../data/notifications';

export type NotificationNavigation = {
  resourceType: 'message' | 'maintenance_request' | 'invitation';
  resourceId: string;
  propertyId?: string | null;
  tenancyId: string | null;
  unitId: string | null;
};

type Props = {
  userId: string | null;
  onNavigate?: (target: NotificationNavigation) => void;
  /** Increment from global settings/tasks to open the same secure inbox. */
  openSignal?: number;
};

const categories: NotificationCategory[] = ['message', 'maintenance', 'invitation', 'system'];

const categoryIcons: Record<string, IconName> = {
  message: 'message',
  maintenance: 'wrench',
  invitation: 'key',
  system: 'bell',
};

const categoryLabels: Record<string, CopyKey> = {
  message: 'notification.preferences.category.message',
  maintenance: 'notification.preferences.category.maintenance',
  invitation: 'notification.preferences.category.invitation',
  system: 'notification.preferences.category.system',
};

const titleKeys: Record<string, CopyKey> = {
  'notification.title.message': 'notification.title.message',
  'notification.title.maintenance': 'notification.title.maintenance',
  'notification.title.invitation': 'notification.title.invitation',
  'notification.title.system': 'notification.title.system',
};

const bodyKeys: Record<string, CopyKey> = {
  'notification.body.message': 'notification.body.message',
  'notification.body.system': 'notification.body.system',
  'notification.body.invitation.accepted': 'notification.body.invitation.accepted',
  'notification.body.maintenance.submitted': 'notification.body.maintenance.submitted',
  'notification.body.maintenance.comment': 'notification.body.maintenance.comment',
  'notification.body.maintenance.acknowledge': 'notification.body.maintenance.acknowledge',
  'notification.body.maintenance.resolve': 'notification.body.maintenance.resolve',
  'notification.body.maintenance.close': 'notification.body.maintenance.close',
  'notification.body.maintenance.reopen': 'notification.body.maintenance.reopen',
};

const maintenanceCancelBody: Record<'en' | 'zh-Hans', string> = {
  en: 'Maintenance request {{reference}} was cancelled.',
  'zh-Hans': '维修工单 {{reference}} 已取消。',
};

function notificationTitle(row: Notification): CopyKey {
  return titleKeys[row.title_key]
    ?? titleKeys[`notification.title.${row.category}`]
    ?? 'notification.inbox.title';
}

function notificationBody(row: Notification): CopyKey | undefined {
  if (bodyKeys[row.body_key]) return bodyKeys[row.body_key];
  if (row.category !== 'maintenance') return undefined;
  // Unknown future maintenance event kinds must not reuse a message/system
  // summary. Showing only the safe localized title is clearer and lossless.
  return bodyKeys[`notification.body.maintenance.${row.kind}`];
}

function formatNotificationTime(value: string | null, language: string, justNow: string): string {
  if (!value) return '';
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return '';
  const locale = language === 'zh-Hans' ? 'zh-CN' : 'en-US';
  const elapsedSeconds = Math.round((date.getTime() - Date.now()) / 1000);
  const absoluteSeconds = Math.abs(elapsedSeconds);
  if (absoluteSeconds < 60) return justNow;
  try {
    const relative = new Intl.RelativeTimeFormat(locale, { numeric: 'auto' });
    if (absoluteSeconds < 3600) return relative.format(Math.round(elapsedSeconds / 60), 'minute');
    if (absoluteSeconds < 86400) return relative.format(Math.round(elapsedSeconds / 3600), 'hour');
    if (absoluteSeconds < 7 * 86400) return relative.format(Math.round(elapsedSeconds / 86400), 'day');
  } catch {
    // Older browsers fall through to the absolute local timestamp.
  }
  return new Intl.DateTimeFormat(locale, {
    month: 'short', day: 'numeric', year: 'numeric', hour: 'numeric', minute: '2-digit',
  }).format(date);
}

export function NotificationCenter({ userId, onNavigate, openSignal = 0 }: Props) {
  const { t, language } = useI18n();
  const [open, setOpen] = useState(false);
  const [rows, setRows] = useState<Notification[]>([]);
  const [unread, setUnread] = useState(0);
  const [inboxLoading, setInboxLoading] = useState(false);
  const [inboxLoaded, setInboxLoaded] = useState(false);
  const [inboxError, setInboxError] = useState(false);
  const [actionError, setActionError] = useState(false);
  const [markingAll, setMarkingAll] = useState(false);
  const [openingId, setOpeningId] = useState<string | null>(null);
  const [deniedIds, setDeniedIds] = useState<Record<string, boolean>>({});
  const [preferences, setPreferences] = useState<Record<string, boolean> | null>(null);
  const [preferencesLoading, setPreferencesLoading] = useState(false);
  const [preferencesError, setPreferencesError] = useState(false);
  const [savingCategory, setSavingCategory] = useState<string | null>(null);

  const generationRef = useRef(0);
  const controllersRef = useRef(new Set<AbortController>());
  const bellRef = useRef<HTMLButtonElement>(null);
  const panelRef = useRef<HTMLElement>(null);
  const mountedRef = useRef(true);

  type RequestScope = {
    signal: AbortSignal;
    current: () => boolean;
    done: () => void;
  };

  function beginRequest(): RequestScope {
    const generation = generationRef.current;
    const controller = new AbortController();
    controllersRef.current.add(controller);
    return {
      signal: controller.signal,
      // A timeout aborts this controller but does not change generation, so
      // timeout errors still reach the visible loading/error state.
      current: () => mountedRef.current && generation === generationRef.current,
      done: () => controllersRef.current.delete(controller),
    };
  }

  const refreshUnread = useCallback(async () => {
    if (!userId) return;
    const request = beginRequest();
    try {
      const count = await getNotificationUnreadCount(request.signal);
      if (request.current()) setUnread(count);
    } catch {
      // The inbox remains usable if only the badge refresh fails.
    } finally {
      request.done();
    }
  }, [userId]);

  const loadInbox = useCallback(async () => {
    if (!userId) return;
    const request = beginRequest();
    setInboxLoading(true);
    setInboxError(false);
    try {
      const next = await getNotificationInbox({ limit: 30, signal: request.signal });
      if (!request.current()) return;
      setRows(next);
      setDeniedIds({});
      setInboxLoaded(true);
      setInboxError(false);
    } catch {
      if (request.current()) setInboxError(true);
    } finally {
      if (request.current()) setInboxLoading(false);
      request.done();
    }
  }, [userId]);

  const loadPreferences = useCallback(async () => {
    if (!userId) return;
    const request = beginRequest();
    setPreferencesLoading(true);
    setPreferencesError(false);
    try {
      const next = await getNotificationPreferences(request.signal);
      if (!request.current()) return;
      const email: Record<string, boolean> = {
        message: true, maintenance: true, invitation: true, system: true,
      };
      for (const row of next) {
        if (row.channel === 'email') email[row.category] = row.enabled;
      }
      setPreferences(email);
    } catch {
      if (request.current()) setPreferencesError(true);
    } finally {
      if (request.current()) setPreferencesLoading(false);
      request.done();
    }
  }, [userId]);

  // Account/session changes invalidate every visible row and every in-flight
  // response, including opens, mark-all and preference mutations.
  useEffect(() => {
    generationRef.current += 1;
    for (const controller of controllersRef.current) controller.abort();
    controllersRef.current.clear();
    setOpen(false);
    setRows([]);
    setUnread(0);
    setInboxLoading(false);
    setInboxLoaded(false);
    setInboxError(false);
    setActionError(false);
    setMarkingAll(false);
    setOpeningId(null);
    setDeniedIds({});
    setPreferences(null);
    setPreferencesLoading(false);
    setPreferencesError(false);
    setSavingCategory(null);
    if (userId) void refreshUnread();
    return () => {
      generationRef.current += 1;
      for (const controller of controllersRef.current) controller.abort();
      controllersRef.current.clear();
    };
  }, [userId, refreshUnread]);

  useEffect(() => {
    mountedRef.current = true;
    return () => { mountedRef.current = false; };
  }, []);

  useEffect(() => {
    if (!open) return;
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        setOpen(false);
        bellRef.current?.focus();
        return;
      }
      if (event.key !== 'Tab' || !panelRef.current) return;
      const focusable = Array.from(panelRef.current.querySelectorAll<HTMLElement>(
        'button:not(:disabled), input:not(:disabled), [href], [tabindex]:not([tabindex="-1"])',
      )).filter(element => element.offsetParent !== null);
      if (focusable.length === 0) return;
      const first = focusable[0];
      const last = focusable[focusable.length - 1];
      if (event.shiftKey && document.activeElement === first) {
        event.preventDefault();
        last.focus();
      } else if (!event.shiftKey && document.activeElement === last) {
        event.preventDefault();
        first.focus();
      }
    };
    document.addEventListener('keydown', onKeyDown);
    return () => document.removeEventListener('keydown', onKeyDown);
  }, [open]);

  async function togglePanel() {
    const next = !open;
    setOpen(next);
    if (next && userId) {
      setActionError(false);
      if (!inboxLoaded) await loadInbox();
      else void refreshUnread();
      if (!preferences && !preferencesLoading) void loadPreferences();
    }
  }

  useEffect(() => {
    if (!openSignal) return;
    setOpen(true);
    setActionError(false);
    if (!inboxLoaded) void loadInbox();
    else void refreshUnread();
    if (!preferences && !preferencesLoading) void loadPreferences();
    // Only an explicit external increment should reopen the panel.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [openSignal]);

  async function refreshInbox() {
    await Promise.all([loadInbox(), refreshUnread()]);
  }

  async function openRow(row: Notification) {
    if (openingId || markingAll || !userId) return;
    const request = beginRequest();
    setOpeningId(row.id);
    setActionError(false);
    try {
      // Never navigate from list metadata alone. The RPC re-checks resource
      // authorization and marks the notification read only on success.
      const opened = await openNotification(row.id, request.signal);
      if (!request.current()) return;
      if (!opened || !opened.can_open) {
        setRows(current => current.map(item => item.id === row.id ? { ...item, can_open: false } : item));
        setDeniedIds(current => ({ ...current, [row.id]: true }));
        return;
      }
      const initiallyDenied = row.can_open === false;
      const becameRead = !row.read_at && Boolean(opened.read_at);
      setRows(current => current.map(item => item.id === row.id ? opened : item));
      setDeniedIds(current => {
        if (initiallyDenied) return { ...current, [row.id]: true };
        if (!current[row.id]) return current;
        const next = { ...current };
        delete next[row.id];
        return next;
      });
      if (becameRead) setUnread(current => Math.max(0, current - 1));

      if (!initiallyDenied && opened.can_open && (opened.resource_type === 'message'
        || opened.resource_type === 'maintenance_request'
        || opened.resource_type === 'invitation')
        && (opened.property_id || opened.unit_id || opened.tenancy_id)) {
        setOpen(false);
        onNavigate?.({
          resourceType: opened.resource_type,
          resourceId: opened.resource_id,
          propertyId: opened.property_id,
          tenancyId: opened.tenancy_id,
          unitId: opened.unit_id,
        });
      }
    } catch {
      if (request.current()) setActionError(true);
    } finally {
      if (request.current()) setOpeningId(null);
      request.done();
    }
  }

  async function markAll() {
    if (markingAll || !userId) return;
    const request = beginRequest();
    setMarkingAll(true);
    setActionError(false);
    try {
      await markAllNotificationsRead(request.signal);
      if (!request.current()) return;
      const readAt = new Date().toISOString();
      setRows(current => current.map(row => row.read_at ? row : { ...row, read_at: readAt }));
      setUnread(0);
    } catch {
      if (request.current()) setActionError(true);
    } finally {
      if (request.current()) setMarkingAll(false);
      request.done();
    }
  }

  async function toggleEmail(category: NotificationCategory, enabled: boolean) {
    if (!preferences || savingCategory || !userId) return;
    const previous = preferences[category] ?? true;
    const request = beginRequest();
    setSavingCategory(category);
    setPreferencesError(false);
    setPreferences(current => current ? { ...current, [category]: enabled } : current);
    try {
      const saved = await setNotificationPreference({ category, channel: 'email', enabled, signal: request.signal });
      if (!request.current()) return;
      setPreferences(current => current ? { ...current, [category]: saved.enabled } : current);
    } catch {
      if (!request.current()) return;
      setPreferences(current => current ? { ...current, [category]: previous } : current);
      setPreferencesError(true);
    } finally {
      if (request.current()) setSavingCategory(null);
      request.done();
    }
  }

  const title = t('notification.inbox.title');
  const hasUnread = unread > 0 || rows.some(row => !row.read_at);
  const bellLabel = unread > 0
    ? `${t('notification.bell.accessibility')}: ${unread} ${t('notification.inbox.unread')}`
    : t('notification.bell.accessibility');

  return <div className="notification-center">
    <button
      ref={bellRef}
      type="button"
      className="icon-button notification-bell"
      aria-label={bellLabel}
      aria-expanded={open}
      aria-controls="notification-panel"
      onClick={() => void togglePanel()}
    >
      <Icon name="bell" size={20} />
      {unread > 0 && <span className="notification-badge" aria-hidden="true">{unread > 99 ? '99+' : unread}</span>}
    </button>

    {open && <div className="notification-layer">
      <button className="notification-backdrop" type="button" tabIndex={-1} aria-label={t('common.back')} onClick={() => setOpen(false)} />
      <section
        id="notification-panel"
        ref={panelRef}
        className="notification-panel"
        role="dialog"
        aria-modal="true"
        aria-label={title}
      >
        <header className="notification-panel__header">
          <div><h2>{title}</h2>{unread > 0 && <p>{t('notification.inbox.unread')} · {unread}</p>}</div>
          <button type="button" className="notification-close" aria-label={t('common.back')} onClick={() => { setOpen(false); bellRef.current?.focus(); }}>×</button>
        </header>

        {userId && <div className="notification-panel__actions">
          <Button variant="secondary" onClick={() => void markAll()} disabled={markingAll || inboxLoading || (inboxLoaded && !hasUnread)}>
            {markingAll ? t('common.saving') : t('notification.inbox.mark-all-read')}
          </Button>
          <button type="button" className="text-button" onClick={() => void refreshInbox()} disabled={inboxLoading}>{t('common.refresh')}</button>
        </div>}

        {actionError && <div className="form-error notification-error" role="alert">{t('notification.inbox.open-error')}</div>}

        <div className="notification-list" aria-live="polite">
          {inboxLoading && rows.length === 0
            ? <p className="notification-message">{t('common.loading')}</p>
            : inboxError && rows.length === 0
              ? <div className="notification-state" role="alert">
                <Icon name="bell" size={24} />
                <h3>{t('notification.inbox.load-error')}</h3>
                <Button variant="secondary" onClick={() => void loadInbox()}>{t('notification.inbox.retry')}</Button>
              </div>
              : rows.length === 0
                ? <div className="notification-state">
                  <Icon name="check" size={26} />
                  <h3>{t('notification.inbox.empty')}</h3>
                  <p>{t('notification.inbox.empty-detail')}</p>
                </div>
                : <ul>
                  {rows.map(row => {
                    const denied = deniedIds[row.id] || row.can_open === false;
                    const titleKey = notificationTitle(row);
                    const bodyKey = notificationBody(row);
                    const variables = row.body_params.reference
                      ? { reference: row.body_params.reference }
                      : undefined;
                    const cancelBody = row.body_key === 'notification.body.maintenance.cancel'
                      ? maintenanceCancelBody[language === 'zh-Hans' ? 'zh-Hans' : 'en']
                        .replace('{{reference}}', row.body_params.reference ?? '—')
                      : null;
                    return <li key={row.id} className={`notification-row ${row.read_at ? 'notification-row--read' : 'notification-row--unread'}`}>
                      <button
                        type="button"
                        className="notification-row__button"
                        disabled={openingId === row.id || markingAll}
                        onClick={() => void openRow(row)}
                        data-notification-id={row.id}
                        data-resource-type={row.resource_type}
                      >
                        <span className="notification-row__icon"><Icon name={categoryIcons[row.category] ?? 'bell'} size={19} /></span>
                        <span className="notification-row__copy">
                          <span className="notification-row__title"><strong>{t(titleKey)}</strong>{!row.read_at && <span className="notification-unread-dot" aria-hidden="true" />}</span>
                          {cancelBody && <span className="notification-row__body">{cancelBody}</span>}
                          {!cancelBody && bodyKey && <span className="notification-row__body">{t(bodyKey, variables)}</span>}
                          <span className="notification-row__meta">
                            <time dateTime={row.created_at ?? undefined}>{formatNotificationTime(row.created_at, language, t('notification.time.just-now'))}</time>
                            {denied && <small className="notification-row__denied">{t('notification.inbox.no-access')}</small>}
                            {openingId === row.id && <small>{t('common.loading')}</small>}
                          </span>
                        </span>
                      </button>
                    </li>;
                  })}
                </ul>}
        </div>

        {userId && <section className="notification-preferences" aria-labelledby="notification-preferences-title">
          <h3 id="notification-preferences-title">{t('notification.preferences.title')}</h3>
          <p>{t('notification.preferences.subtitle')}</p>
          {preferencesError && <div className="form-error" role="alert">{t('notification.preferences.save-error')}</div>}
          {preferencesLoading && !preferences && <p className="notification-message">{t('common.loading')}</p>}
          <div className="notification-preference-list">
            {categories.map(category => {
              const id = `notification-email-${category}`;
              const categoryLabel = t(categoryLabels[category]);
              const emailLabel = `${categoryLabel} · ${t('notification.preferences.channel.email')}`;
              return <div className="notification-preference-row" key={category}>
                <label htmlFor={id}>{categoryLabel}</label>
                <span>{t('notification.preferences.channel.email')}</span>
                <input
                  id={id}
                  type="checkbox"
                  role="switch"
                  aria-label={emailLabel}
                  checked={preferences?.[category] ?? false}
                  disabled={!preferences || savingCategory !== null}
                  onChange={event => void toggleEmail(category, event.target.checked)}
                />
              </div>;
            })}
          </div>
          <p className="notification-preference-note">{t('notification.preferences.push-unavailable')}</p>
          <Button variant="secondary" fullWidth onClick={() => { setOpen(false); bellRef.current?.focus(); }}>{t('notification.preferences.done')}</Button>
        </section>}
      </section>
    </div>}
  </div>;
}
