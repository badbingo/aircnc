import { useCallback, useEffect, useMemo, useRef, useState, type ChangeEvent, type FormEvent } from 'react';
import type { Session } from '@supabase/supabase-js';
import {
  downloadMessageImage, getMessages, listMessageConversations, markMessagesDelivered, markMessagesRead,
  newClientMessageId, sendMessage, subscribeTenancyMessages, summarizeMessageUnread, uploadMessageImage,
  validMessageImage, type ChatMessage, type MessageConversation, type MessageUnreadSummary,
} from '../../data/messages';
import { Button, Card, StatePanel } from '../../components/ui';
import { TranslateText } from '../translation/TranslateText';
import { useI18n, type CopyKey } from '../../lib/i18n';
import { useIncomingMessageAlerts } from './useIncomingMessageAlerts';

type PendingMessage = {
  clientId: string; tenancyId: string; body: string; file: File | null; localPreview: string | null;
  storagePath?: string; mimeType?: string; sizeBytes?: number;
  status: 'uploading' | 'sending' | 'failed'; error?: string;
};

type Props = {
  session: Session;
  tenancyId?: string | null;
  propertyId?: string;
  /** undefined = legacy unscoped caller; null = explicit property/public scope. */
  unitId?: string | null;
  /** Explicit property overview includes every conversation in the property. */
  overview?: boolean;
  focusNonce?: number;
  onUnreadSummary?: (summary: MessageUnreadSummary) => void;
  onTenancyUnavailable?: (tenancyId: string) => void;
  autoSelectFirst?: boolean;
};

function systemCopy(event: ChatMessage['event_code']): CopyKey {
  return event === 'tenancy.ended' ? 'messages.systemTenancyEnded' : 'messages.systemMemberRemoved';
}

function messageTime(value: string, language: string): string {
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return '';
  return new Intl.DateTimeFormat(language === 'zh-Hans' ? 'zh-CN' : 'en-US', {
    hour: 'numeric', minute: '2-digit',
  }).format(date);
}

export function Messages({ session, tenancyId, propertyId, unitId, overview = false, focusNonce = 0, onUnreadSummary, onTenancyUnavailable, autoSelectFirst = true }: Props) {
  const { t, language } = useI18n();
  const [conversations, setConversations] = useState<MessageConversation[]>([]);
  const [selectedId, setSelectedId] = useState<string | null>(tenancyId ?? null);
  const [loadingList, setLoadingList] = useState(true);
  const [listError, setListError] = useState(false);
  const [messages, setMessages] = useState<ChatMessage[]>([]);
  const [loadingThread, setLoadingThread] = useState(false);
  const [threadError, setThreadError] = useState(false);
  const [refreshError, setRefreshError] = useState(false);
  const [hasMore, setHasMore] = useState(false);
  const [loadingEarlier, setLoadingEarlier] = useState(false);
  const [earlierError, setEarlierError] = useState(false);
  const [draft, setDraft] = useState('');
  const [file, setFile] = useState<File | null>(null);
  const [preview, setPreview] = useState<string | null>(null);
  const [imageError, setImageError] = useState(false);
  const [invalidImage, setInvalidImage] = useState(false);
  const [pending, setPending] = useState<PendingMessage[]>([]);
  const [sending, setSending] = useState(false);
  const sendingRef = useRef(false);
  const [imageUrls, setImageUrls] = useState<Record<string, string>>({});
  const [mobileThread, setMobileThread] = useState(Boolean(tenancyId));
  const filteredConversations = useMemo(() => conversations.filter(row => {
    if (propertyId && (row.property_id ?? row.property?.id) !== propertyId) return false;
    // Only an explicit property overview aggregates units. At property/public
    // scope or a unit scope, null never means "all units".
    return unitId === undefined || overview
      || (row.tenancy?.unit_id ?? row.unit_id ?? row.unit?.id ?? null) === unitId;
  }), [conversations, propertyId, unitId, overview]);
  const preferredId = selectedId ?? tenancyId ?? null;
  const active = filteredConversations.find(row => row.tenancy.id === preferredId) ?? null;
  const activeId = active?.tenancy.id ?? null;
  const activeRef = useRef<string | null>(activeId);
  const messagesRef = useRef<ChatMessage[]>([]);
  const threadVersion = useRef(0);
  const listVersion = useRef(0);
  const listController = useRef<AbortController | null>(null);
  const mountedRef = useRef(true);
  const pendingRef = useRef<PendingMessage[]>([]);
  const tenancyUnavailableRef = useRef(onTenancyUnavailable);
  tenancyUnavailableRef.current = onTenancyUnavailable;
  const draftRef = useRef('');
  const bottomRef = useRef<HTMLDivElement>(null);
  const scrollRef = useRef<HTMLDivElement>(null);
  const atBottomRef = useRef(true);
  const fileInputRef = useRef<HTMLInputElement>(null);
  const objectUrls = useRef(new Set<string>());
  const previewUrlRef = useRef<string | null>(null);

  useEffect(() => { activeRef.current = activeId; }, [activeId]);
  useEffect(() => { messagesRef.current = messages; }, [messages]);
  useEffect(() => { pendingRef.current = pending; }, [pending]);
  useEffect(() => { draftRef.current = draft; }, [draft]);
  useEffect(() => {
    if (tenancyId) { setSelectedId(tenancyId); setMobileThread(true); }
  }, [tenancyId, unitId]);

  const updatePending = useCallback((clientId: string, patch: Partial<PendingMessage> | ((row: PendingMessage) => Partial<PendingMessage>)) => {
    const current = pendingRef.current;
    pendingRef.current = current.map(row => row.clientId === clientId
      ? { ...row, ...(typeof patch === 'function' ? patch(row) : patch) }
      : row);
    setPending(pendingRef.current);
  }, []);

  const addPending = useCallback((row: PendingMessage) => {
    pendingRef.current = [...pendingRef.current, row];
    setPending(pendingRef.current);
  }, []);

  const removePending = useCallback((clientId: string) => {
    pendingRef.current = pendingRef.current.filter(row => row.clientId !== clientId);
    setPending(pendingRef.current);
  }, []);

  const loadConversations = useCallback(async (silent = false) => {
    // A thread/send continuation can finish after unmount; do not start a new
    // conversation request from that stale continuation.
    if (!mountedRef.current) return;
    const version = ++listVersion.current;
    listController.current?.abort();
    const controller = new AbortController();
    listController.current = controller;
    if (!silent) setLoadingList(true);
    try {
      const rows = await listMessageConversations(controller.signal);
      if (version !== listVersion.current || controller.signal.aborted || !mountedRef.current) return;
      const allowedRows = rows.filter(row => {
        if (propertyId && (row.property_id ?? row.property?.id) !== propertyId) return false;
        return unitId === undefined || overview
          || (row.tenancy?.unit_id ?? row.unit_id ?? row.unit?.id ?? null) === unitId;
      });
      const explicitTargetMissing = Boolean(tenancyId && !allowedRows.some(row => row.tenancy.id === tenancyId));
      setConversations(rows);
      onUnreadSummary?.(summarizeMessageUnread(rows));
      if (explicitTargetMissing) {
        // Never substitute another conversation for a requested deep link.
        setSelectedId(null);
        setMobileThread(false);
        tenancyUnavailableRef.current?.(tenancyId!);
      } else {
        setSelectedId(current => current && allowedRows.some(row => row.tenancy.id === current)
          ? current
          : tenancyId && allowedRows.some(row => row.tenancy.id === tenancyId)
            ? tenancyId
            : autoSelectFirst ? allowedRows[0]?.tenancy.id ?? null : null);
      }
      setListError(false);
    } catch {
      if (version === listVersion.current && !controller.signal.aborted && mountedRef.current && !silent) setListError(true);
    } finally {
      if (version === listVersion.current && !controller.signal.aborted && mountedRef.current) setLoadingList(false);
    }
  }, [onUnreadSummary, tenancyId, propertyId, unitId, overview, autoSelectFirst]);

  useEffect(() => {
    mountedRef.current = true;
    return () => {
      mountedRef.current = false;
      listVersion.current += 1;
      listController.current?.abort();
      listController.current = null;
    };
  }, []);

  useEffect(() => { void loadConversations(); }, [loadConversations]);

  useEffect(() => {
    if (focusNonce > 0 && tenancyId) {
      setSelectedId(tenancyId);
      setMobileThread(true);
    }
  }, [focusNonce, tenancyId]);

  const loadThread = useCallback(async (id: string, silent = false) => {
    const version = ++threadVersion.current;
    if (!silent) { setLoadingThread(true); setThreadError(false); }
    try {
      const page = await getMessages(id);
      if (version !== threadVersion.current || activeRef.current !== id) return;
      setMessages(current => {
        if (version !== threadVersion.current || activeRef.current !== id) return current;
        if (silent && current.length) {
          const byId = new Map(current.map(message => [message.id, message]));
          for (const message of page.messages) byId.set(message.id, message);
          return [...byId.values()].sort((a, b) => a.seq - b.seq);
        }
        return page.messages;
      });
      if (activeRef.current !== id) return;
      setHasMore(current => silent && messagesRef.current.length ? current || page.has_more : page.has_more);
      setRefreshError(false);
      const newest = page.messages.at(-1);
      if (newest) {
        await markMessagesDelivered(id, newest.seq).catch(() => undefined);
        if (document.visibilityState === 'visible' && atBottomRef.current) {
          await markMessagesRead(id, newest.seq).catch(() => undefined);
        }
        void loadConversations(true);
      }
    } catch {
      if (version === threadVersion.current) {
        if (silent && messagesRef.current.length) setRefreshError(true);
        else setThreadError(true);
      }
    } finally {
      if (version === threadVersion.current) setLoadingThread(false);
    }
  }, [loadConversations, session.user.id]);

  useEffect(() => {
    if (!activeId) { setMessages([]); return; }
    setMessages([]); setHasMore(false); setThreadError(false); setRefreshError(false); setEarlierError(false);
    setDraft(''); draftRef.current = ''; setFile(null);
    if (previewUrlRef.current) URL.revokeObjectURL(previewUrlRef.current);
    previewUrlRef.current = null;
    setPreview(null); setImageError(false); setInvalidImage(false);
    void loadThread(activeId);
  }, [activeId, loadThread]);

  useEffect(() => {
    if (!activeId) return;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const schedule = () => {
      if (timer) clearTimeout(timer);
      timer = setTimeout(() => { void loadThread(activeId, true); void loadConversations(true); }, 300);
    };
    const unsubscribe = subscribeTenancyMessages(activeId, schedule);
    const onVisible = () => { if (document.visibilityState === 'visible') schedule(); };
    window.addEventListener('focus', schedule);
    document.addEventListener('visibilitychange', onVisible);
    return () => {
      if (timer) clearTimeout(timer);
      unsubscribe();
      window.removeEventListener('focus', schedule);
      document.removeEventListener('visibilitychange', onVisible);
    };
  }, [activeId, loadThread, loadConversations]);

  useEffect(() => {
    if (atBottomRef.current && typeof bottomRef.current?.scrollIntoView === 'function') bottomRef.current.scrollIntoView({ block: 'end' });
  }, [messages.length, pending.length, activeId]);

  function onScroll() {
    const node = scrollRef.current;
    if (!node) return;
    atBottomRef.current = node.scrollHeight - node.scrollTop - node.clientHeight < 72;
    if (atBottomRef.current && document.visibilityState === 'visible') {
      const newest = messagesRef.current.at(-1);
      if (newest) void markMessagesRead(newest.tenancy_id, newest.seq).then(() => void loadConversations(true)).catch(() => undefined);
    }
  }

  useEffect(() => () => {
    for (const url of objectUrls.current) URL.revokeObjectURL(url);
    if (previewUrlRef.current) URL.revokeObjectURL(previewUrlRef.current);
  }, []);

  useEffect(() => {
    for (const url of objectUrls.current) URL.revokeObjectURL(url);
    objectUrls.current.clear();
    if (previewUrlRef.current) URL.revokeObjectURL(previewUrlRef.current);
    previewUrlRef.current = null;
    setImageUrls({});
  }, [activeId]);

  function chooseImage(event: ChangeEvent<HTMLInputElement>) {
    const next = event.target.files?.[0] ?? null;
    event.target.value = '';
    setInvalidImage(false);
    if (!next) return;
    if (!validMessageImage(next)) { setInvalidImage(true); return; }
    if (previewUrlRef.current) URL.revokeObjectURL(previewUrlRef.current);
    const nextPreview = URL.createObjectURL(next);
    previewUrlRef.current = nextPreview;
    setFile(next);
    setPreview(nextPreview);
  }

  function clearImage() {
    if (previewUrlRef.current) URL.revokeObjectURL(previewUrlRef.current);
    previewUrlRef.current = null;
    setFile(null); setPreview(null);
    if (fileInputRef.current) fileInputRef.current.value = '';
  }

  async function deliver(clientId: string) {
    const item = pendingRef.current.find(row => row.clientId === clientId);
    const id = item?.tenancyId;
    if (!item || !id || sendingRef.current) return;
    sendingRef.current = true;
    setSending(true);
    updatePending(clientId, { status: item.storagePath ? 'sending' : 'uploading', error: undefined });
    try {
      let storagePath = item.storagePath;
      let mimeType = item.mimeType ?? item.file?.type ?? null;
      let sizeBytes = item.sizeBytes ?? item.file?.size ?? null;
      if (item.file && !storagePath) {
        storagePath = await uploadMessageImage(id, session.user.id, item.file);
        mimeType = item.file.type;
        sizeBytes = item.file.size;
        updatePending(clientId, { storagePath, mimeType, sizeBytes, status: 'sending' });
      }
      updatePending(clientId, { status: 'sending' });
      const sent = await sendMessage({
        tenancyId: id, clientMessageId: clientId, body: item.body,
        storagePath, mimeType, sizeBytes,
      });
      removePending(clientId);
      if (activeRef.current === id) {
        const optimistic: ChatMessage = {
          id: sent.id, seq: sent.seq, tenancy_id: id, sender_id: session.user.id,
          sender_name: null, body: item.body, kind: 'user', event_code: null,
          created_at: sent.created_at, attachment: null,
        };
        setMessages(current => current.some(message => message.id === sent.id) ? current : [...current, optimistic].sort((a, b) => a.seq - b.seq));
        if (sent.seq && atBottomRef.current && document.visibilityState === 'visible') await markMessagesRead(id, sent.seq).catch(() => undefined);
      }
      void getMessages(id).then(confirmed => {
        if (activeRef.current !== id) return;
        setMessages(current => {
          const byId = new Map(current.map(message => [message.id, message]));
          for (const message of confirmed.messages) byId.set(message.id, message);
          return [...byId.values()].sort((a, b) => a.seq - b.seq);
        });
        setHasMore(confirmed.has_more);
      }).catch(() => { if (activeRef.current === id) setRefreshError(true); });
      void loadConversations(true);
    } catch (error) {
      updatePending(clientId, { status: 'failed', error: error instanceof Error ? error.message : 'send_failed' });
    } finally {
      sendingRef.current = false;
      setSending(false);
    }
  }

  async function submit(event?: FormEvent) {
    event?.preventDefault();
    const body = draftRef.current.trim();
    if ((!body && !file) || !active || active.tenancy.status !== 'active' || sendingRef.current) return;
    const clientId = newClientMessageId();
    const item: PendingMessage = { clientId, tenancyId: active.tenancy.id, body, file, localPreview: preview, status: file ? 'uploading' : 'sending' };
    addPending(item);
    setDraft('');
    draftRef.current = '';
    clearImage();
    await deliver(clientId);
  }

  async function loadEarlier() {
    if (!activeId || !messages[0] || loadingEarlier) return;
    setLoadingEarlier(true);
    setEarlierError(false);
    const version = threadVersion.current;
    try {
      const page = await getMessages(activeId, messages[0].seq);
      if (version !== threadVersion.current || activeRef.current !== activeId) return;
      setMessages(current => {
        const ids = new Set(current.map(message => message.id));
        return [...page.messages.filter(message => !ids.has(message.id)), ...current];
      });
      setHasMore(page.has_more);
    } catch {
      if (version === threadVersion.current && activeRef.current === activeId) setEarlierError(true);
    } finally {
      if (version === threadVersion.current) setLoadingEarlier(false);
    }
  }

  async function openImage(message: ChatMessage) {
    const attachment = message.attachment;
    if (!attachment) return;
    const previousUrl = imageUrls[attachment.id];
    if (previousUrl) {
      URL.revokeObjectURL(previousUrl);
      objectUrls.current.delete(previousUrl);
      setImageUrls(current => {
        const next = { ...current };
        delete next[attachment.id];
        return next;
      });
    }
    try {
      const blob = await downloadMessageImage(attachment.id);
      if (activeRef.current !== message.tenancy_id) return;
      const url = URL.createObjectURL(blob);
      objectUrls.current.add(url);
      setImageUrls(current => ({ ...current, [attachment.id]: url }));
      setImageError(false);
    } catch {
      if (activeRef.current === message.tenancy_id) setImageError(true);
    }
  }

  const readonly = active?.tenancy.status === 'ended';
  const incomingAlert = useIncomingMessageAlerts(conversations, session.user.id, activeId);

  return <>
    {incomingAlert.alert && <div className="message-toast" role="status" aria-live="polite">
      <button type="button" className="message-toast__body" onClick={() => {
        const next = incomingAlert.alert!;
        setSelectedId(next.tenancyId);
        setMobileThread(true);
        setConversations(current => current.map(row => row.tenancy.id === next.tenancyId
          ? { ...row, unread_count: 0 } : row));
        incomingAlert.dismiss();
      }}>
        <strong>{language === 'zh-Hans' ? '收到一条新消息' : 'New message'}</strong>
        <span>{incomingAlert.alert.unitName}</span>
      </button>
      <button type="button" className="message-toast__close" aria-label={language === 'zh-Hans' ? '关闭提醒' : 'Dismiss notification'} onClick={incomingAlert.dismiss}>×</button>
    </div>}
    <Card className="messages-card" data-testid="messages">
    <div className="messages-heading">
      <div><span className="eyebrow">{t('messages.subtitle')}</span><h2>{t('messages.title')}</h2></div>
      <Button variant="ghost" onClick={() => void loadConversations()}>{t('common.refresh')}</Button>
    </div>
    {listError && <StatePanel tone="danger" icon="bell" title={t('gallery.errorTitle')} body={t('messages.refreshError')} action={<Button variant="secondary" onClick={() => void loadConversations()}>{t('common.retry')}</Button>} />}
    {loadingList ? <StatePanel icon="message" title={t('common.loading')} body={t('messages.subtitle')} /> : !listError && filteredConversations.length === 0 ? <StatePanel icon="message" title={t('messages.emptyTitle')} body={t('messages.emptyBody')} /> : <div className={`messages-layout ${mobileThread && activeId ? 'messages-layout--thread' : ''}`}>
      <aside className="conversation-list" aria-label={t('messages.title')}>
        {filteredConversations.map(row => <button
          key={row.tenancy.id}
          className={`conversation-row ${row.tenancy.id === activeId ? 'active' : ''}`}
          onClick={() => { setSelectedId(row.tenancy.id); setMobileThread(true); }}
          data-testid={`conversation-${row.tenancy.id}`}
        >
          <span className="conversation-row__icon">{row.viewer_role === 'landlord' ? '🏠' : '🔑'}</span>
          <span className="conversation-row__copy">
            <strong>{row.unit?.name ?? row.property?.name ?? t('propertyHub.publicScope')}</strong><small>{row.property?.name ?? ''}</small>
            <span>{row.last_message?.kind === 'system' ? t(systemCopy(row.last_message.event_code)) : row.last_message?.body || (row.last_message?.has_image ? t('messages.image') : t('messages.emptyThreadTitle'))}</span>
          </span>
          {row.unread_count > 0 && <span className="unread-badge" aria-label={t('messages.unread', { count: row.unread_count })}>{row.unread_count}</span>}
        </button>)}
      </aside>

      <section className="chat-panel" aria-label={t('messages.title')}>
        {!active ? <StatePanel icon="message" title={t('messages.emptyThreadTitle')} body={t('messages.emptyThreadBody')} /> : <>
          <header className="chat-header">
            <button className="text-button chat-back" onClick={() => setMobileThread(false)}>← {t('messages.backToConversations')}</button>
            <div><strong>{active.unit?.name ?? active.property?.name ?? t('propertyHub.publicScope')}</strong><small>{active.property?.name ?? ''} · {t(active.viewer_role === 'landlord' ? 'messages.landlord' : 'messages.tenant')}</small></div>
          </header>
          <p className="legal-note">{readonly ? t('messages.endedReadonly') : t('messages.legalNote')}</p>
          {refreshError && <p className="form-error" role="status">{t('messages.refreshError')}</p>}
          {threadError ? <StatePanel tone="danger" icon="bell" title={t('gallery.errorTitle')} body={t('messages.refreshError')} action={<Button variant="secondary" onClick={() => void loadThread(active.tenancy.id)}>{t('common.retry')}</Button>} /> : <div ref={scrollRef} className="chat-scroll" aria-live="polite" aria-busy={loadingThread} onScroll={onScroll}>
            {hasMore && <button className="text-button load-earlier" onClick={() => void loadEarlier()} disabled={loadingEarlier}>{loadingEarlier ? t('messages.loadingEarlier') : earlierError ? t('common.retry') : t('messages.loadEarlier')}</button>}
            {earlierError && <p className="form-error" role="status">{t('messages.refreshError')}</p>}
            {!loadingThread && messages.length === 0 && pending.length === 0 && <StatePanel icon="message" title={t('messages.emptyThreadTitle')} body={t('messages.emptyThreadBody')} />}
            {messages.map(message => message.kind === 'system' ? <div className="system-message" key={message.id}>{t(systemCopy(message.event_code))}</div> : <article key={message.id} className={`message-bubble ${message.sender_id === session.user.id ? 'message-bubble--own' : ''}`} data-testid={`message-${message.id}`}>
              <span className="message-sender">{message.sender_id === session.user.id ? t('messages.me') : message.sender_name || t('messages.tenant')}</span>
              {message.body && <TranslateText kind="message" resourceId={message.id} sourceText={message.body} />}
              {message.attachment && <button className="message-image-button" onClick={() => void openImage(message)} aria-label={t('messages.openImage')}>
                {imageUrls[message.attachment.id] ? <img src={imageUrls[message.attachment.id]} alt={t('messages.attachment')} /> : <span className="message-image-placeholder">🖼 {t('messages.image')}</span>}
              </button>}
              <time dateTime={message.created_at}>{messageTime(message.created_at, language)}</time>
              {message.sender_id === session.user.id && message.receipt && <span className="message-status" data-testid={`receipt-${message.id}`}>
                {message.receipt.read_count > 0
                  ? t('messages.receiptRead', { count: message.receipt.read_count, total: message.receipt.recipient_count })
                  : message.receipt.delivered_count > 0
                    ? t('messages.receiptDelivered', { count: message.receipt.delivered_count, total: message.receipt.recipient_count })
                    : t('messages.receiptNone')}
              </span>}
            </article>)}
            {pending.filter(item => item.tenancyId === activeId).map(item => <article key={item.clientId} className="message-bubble message-bubble--own message-bubble--pending" data-testid={`pending-${item.clientId}`}>
              {item.body && <p>{item.body}</p>}
              {item.localPreview && <img src={item.localPreview} alt={t('messages.attachment')} />}
              <span className="message-status">{item.status === 'failed' ? t('messages.sendFailed') : item.status === 'uploading' ? t('messages.uploading') : t('messages.sending')}</span>
              {item.status === 'failed' && <button className="text-button" onClick={() => void deliver(item.clientId)}>{t('messages.retry')}</button>}
            </article>)}
            <div ref={bottomRef} />
          </div>}
          {imageError && <p className="form-error" role="alert">{t('messages.imageUnavailable')}</p>}
          <form className="composer" onSubmit={submit}>
            {(file || preview) && <div className="composer-preview">{preview && <img src={preview} alt={t('messages.attachment')} />}<button type="button" className="text-button" onClick={clearImage}>{t('messages.removeImage')}</button></div>}
            {invalidImage && !file && <p className="form-error" role="alert">{t('messages.invalidImage')}</p>}
            <div className="composer-row">
              <input ref={fileInputRef} type="file" accept="image/jpeg,image/png,image/webp" onChange={chooseImage} aria-label={t('messages.addImage')} disabled={readonly || sending} />
              <textarea value={draft} onChange={event => setDraft(event.target.value)} placeholder={t('messages.placeholder')} aria-label={t('messages.placeholder')} rows={2} maxLength={4000} disabled={readonly} onKeyDown={event => { if (event.key === 'Enter' && !event.shiftKey) { event.preventDefault(); void submit(); } }} />
              <button
                type="submit"
                className="composer-send"
                disabled={readonly || sending || (!draft.trim() && !file)}
                aria-label={sending ? t('messages.sending') : t('messages.send')}
                title={sending ? t('messages.sending') : t('messages.send')}
                data-testid="message-send"
              >
                {sending ? <span className="composer-send__spinner" aria-hidden="true" /> : <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M12 19V5M6.5 10.5 12 5l5.5 5.5" /></svg>}
              </button>
            </div>
          </form>
        </>}
      </section>
    </div>}
  </Card>
  </>;
}
