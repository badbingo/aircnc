import { useEffect, useRef, useState, type FormEvent, type ReactNode } from 'react';
import { Button } from '../../components/ui';
import { useI18n } from '../../lib/i18n';
import {
  approveMaintenanceRequest,
  decideMaintenanceQuote,
  getMaintenanceRequestV2,
  MaintenanceV2Error,
  normalizeMaintenanceV2Error,
  parseMoneyInput,
  requestMaintenanceApproval,
  requestMaintenanceInfo,
  respondMaintenanceInfo,
  revokeMaintenanceApproval,
  rejectMaintenanceRequest,
  updateMaintenanceQuote,
  validateApprovalWrite,
  validateDecisionNote,
  validateQuoteWrite,
  type MaintenanceRequestV2,
  type MaintenanceRole,
} from '../../data/maintenanceV2';
import { PolicyActionError } from './MaintenancePolicyPanel';
import { useMaintenanceCopy, type MaintenanceCopyKey } from './maintenanceV2Copy';
import './maintenanceV2.css';

type ActionKind =
  | 'requestApproval' | 'approve' | 'selfApprove' | 'reject' | 'revoke'
  | 'requestInfo' | 'requestQuote' | 'respondInfo' | 'updateQuote'
  | 'acceptQuote' | 'rejectQuote';

type OpenForm = { kind: ActionKind; note: string; amount: string; currency: string };

const STATUS_KEYS: Record<string, MaintenanceCopyKey> = {
  not_required: 'mt.workflow.status.not_required',
  info_requested: 'mt.workflow.status.info_requested',
  pending_approval: 'mt.workflow.status.pending_approval',
  approved: 'mt.workflow.status.approved',
  rejected: 'mt.workflow.status.rejected',
  revoked: 'mt.workflow.status.revoked',
  blocked: 'mt.workflow.status.blocked',
};
const QUOTE_KEYS: Record<string, MaintenanceCopyKey> = {
  not_requested: 'mt.workflow.quote.not_requested',
  requested: 'mt.workflow.quote.requested',
  received: 'mt.workflow.quote.received',
  accepted: 'mt.workflow.quote.accepted',
  rejected: 'mt.workflow.quote.rejected',
};
const AUDIT_KEYS: Record<string, MaintenanceCopyKey> = {
  requested: 'mt.workflow.action.requested',
  info_requested: 'mt.workflow.action.info_requested',
  info_received: 'mt.workflow.action.info_received',
  quote_requested: 'mt.workflow.action.quote_requested',
  quote_received: 'mt.workflow.action.quote_received',
  quote_accepted: 'mt.workflow.action.quote_accepted',
  quote_rejected: 'mt.workflow.action.quote_rejected',
  approved: 'mt.workflow.action.approved',
  self_approved: 'mt.workflow.action.self_approved',
  rejected: 'mt.workflow.action.rejected',
  revoked: 'mt.workflow.action.revoked',
};
const REASON_KEYS: Record<string, MaintenanceCopyKey> = {
  amount_missing: 'mt.reason.amount_missing',
  currency_mismatch: 'mt.reason.currency_mismatch',
  category_not_allowed: 'mt.reason.category_not_allowed',
  amount_over_limit: 'mt.reason.amount_over_limit',
  quote_required: 'mt.reason.quote_required',
  policy_required: 'mt.reason.policy_required',
  landlord_approval_required: 'mt.reason.landlord_approval_required',
  self_arrange_allowed: 'mt.reason.self_arrange_allowed',
  no_policy: 'mt.reason.no_policy',
};

function workflowDate(value: string, language: string): string {
  if (!value) return '';
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return '';
  return new Intl.DateTimeFormat(language === 'zh-Hans' ? 'zh-CN' : 'en-US', {
    month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit',
  }).format(date);
}

function defaultAmount(request: MaintenanceRequestV2): string {
  return String(request.quote_amount ?? request.estimated_amount ?? '');
}

function FormShell({ title, children, onCancel, onSubmit, busy, testId }: {
  title: string; children: ReactNode; onCancel: () => void;
  onSubmit: (event: FormEvent) => void; busy: boolean; testId: string;
}) {
  const t = useMaintenanceCopy();
  return <form className="mt-v2-form mt-workflow-form" data-testid={testId} onSubmit={onSubmit}>
    <h4>{title}</h4>{children}
    <div className="mt-v2-actions">
      <Button type="button" variant="ghost" onClick={onCancel} disabled={busy}>{t('mt.common.cancel')}</Button>
    </div>
  </form>;
}

export function MaintenanceWorkflow({ request: inputRequest, role, tenancyId, readOnly = false, onUpdated }: {
  request: MaintenanceRequestV2 | import('../../data/maintenance').MaintenanceRequest;
  role: MaintenanceRole;
  tenancyId?: string | null;
  readOnly?: boolean;
  onUpdated: (request: MaintenanceRequestV2, duplicate: boolean) => void | Promise<void>;
}) {
  const t = useMaintenanceCopy();
  const { language } = useI18n();
  const [request, setRequest] = useState<MaintenanceRequestV2 | null>(
    'workflow_version' in inputRequest ? inputRequest : null,
  );
  const [loading, setLoading] = useState(!('workflow_version' in inputRequest));
  const [loadError, setLoadError] = useState<unknown>(null);
  const [form, setForm] = useState<OpenForm | null>(null);
  const [vendor, setVendor] = useState({ name: '', contact: '', reference: '' });
  const [busyAction, setBusyAction] = useState<ActionKind | null>(null);
  const busyRef = useRef(false);
  const requestVersion = useRef(0);
  const currentRequestRef = useRef<MaintenanceRequestV2 | null>(
    'workflow_version' in inputRequest ? inputRequest : null,
  );
  const mountedScope = useRef({ requestId: inputRequest.id, tenancyId, role });
  const [actionError, setActionError] = useState<unknown>(null);
  const [notice, setNotice] = useState('');
  const [stale, setStale] = useState(false);
  const [duplicate, setDuplicate] = useState(false);

  currentRequestRef.current = request;
  const requestId = inputRequest.id;
  const propertyId = inputRequest.property_id;
  const unitId = inputRequest.unit_id;
  mountedScope.current = { requestId, tenancyId, role };
  const context = { propertyId, unitId, tenancyId, role };

  async function load(silent = false) {
    const version = ++requestVersion.current;
    if (!silent) setLoading(true);
    setLoadError(null);
    try {
      const next = await getMaintenanceRequestV2(requestId, context);
      if (version !== requestVersion.current || mountedScope.current.requestId !== requestId) return;
      if (!next) throw new MaintenanceV2Error('not_found');
      setRequest(next);
      currentRequestRef.current = next;
    } catch (error) {
      if (version === requestVersion.current) setLoadError(error);
    } finally {
      if (version === requestVersion.current) setLoading(false);
    }
  }

  useEffect(() => {
    requestVersion.current += 1;
    setRequest('workflow_version' in inputRequest ? inputRequest : null);
    setForm(null); setVendor({ name: '', contact: '', reference: '' });
    setActionError(null); setNotice(''); setStale(false); setDuplicate(false);
    setLoadError(null);
    if ('workflow_version' in inputRequest) {
      setLoading(false);
      currentRequestRef.current = inputRequest;
    } else {
      setLoading(true);
      void load();
    }
    // Only request identity/scope changes reset this section. Parent refreshes
    // must not erase an in-progress note or replace it with stale props.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [inputRequest.id, tenancyId, role]);

  // A parent reload may provide newer data after a legacy action. Accept it
  // only when no mutation is in flight and no local draft is open.
  useEffect(() => {
    if (!('workflow_version' in inputRequest) || busyRef.current || form) return;
    if (!currentRequestRef.current || inputRequest.workflow_version >= currentRequestRef.current.workflow_version) {
      setRequest(inputRequest);
      currentRequestRef.current = inputRequest;
    }
  }, [inputRequest, form]);

  async function refreshAfterStale() {
    const version = ++requestVersion.current;
    try {
      const next = await getMaintenanceRequestV2(requestId, context);
      if (version !== requestVersion.current || !next) return;
      setRequest(next);
      currentRequestRef.current = next;
    } catch (error) {
      setLoadError(error);
    }
  }

  function openAction(kind: ActionKind) {
    if (workflowReadOnly || busyRef.current || !currentRequestRef.current) return;
    const current = currentRequestRef.current;
    setActionError(null); setNotice(''); setStale(false); setDuplicate(false);
    setForm({ kind, note: '', amount: defaultAmount(current), currency: current.currency ?? current.policy?.currency ?? '' });
    setVendor({
      name: current.vendor_name ?? '',
      contact: current.vendor_contact ?? '',
      reference: current.quote_reference ?? '',
    });
  }

  function closeForm() {
    if (busyRef.current) return;
    setForm(null);
    setActionError(null);
  }

  async function run(kind: ActionKind, event?: FormEvent) {
    event?.preventDefault();
    const current = currentRequestRef.current;
    if (workflowReadOnly || busyRef.current || !current || !form || form.kind !== kind) return;
    const expectedVersion = current.workflow_version;
    const note = form.note;
    try {
      if (kind === 'reject' || kind === 'revoke' || kind === 'requestInfo' || kind === 'requestQuote') {
        validateDecisionNote(note, 3);
      }
      if (kind === 'respondInfo') validateDecisionNote(note, 1);
      if (kind === 'updateQuote') {
        const parsed = parseMoneyInput(form.amount);
        if (parsed === null) throw new MaintenanceV2Error('validation', 'invalid_quoteAmount', 'quoteAmount');
        const input = {
          quoteAmount: parsed, currency: form.currency, vendorName: vendor.name,
          vendorContact: vendor.contact, quoteReference: vendor.reference,
          note, expectedVersion,
        };
        validateQuoteWrite(input);
      }
      if (kind === 'approve' || kind === 'selfApprove') {
        const parsed = parseMoneyInput(form.amount);
        if (parsed === null) throw new MaintenanceV2Error('validation', 'invalid_amount', 'amount');
        const input = { amount: parsed, currency: form.currency || null, note, expectedVersion };
        validateApprovalWrite(input);
        const requested = current.quote_amount ?? current.estimated_amount;
        if (requested != null && parsed > requested) {
          throw new MaintenanceV2Error('validation', 'amount_exceeds_request', 'amount');
        }
      }
    } catch (error) {
      setActionError(error);
      return;
    }

    busyRef.current = true;
    setBusyAction(kind);
    setActionError(null); setNotice(''); setStale(false); setDuplicate(false);
    const scope = mountedScope.current;
    try {
      let result: MaintenanceRequestV2;
      let isDuplicate = false;
      const common = { requestId: current.id, expectedVersion, context };
      if (kind === 'requestApproval') result = await requestMaintenanceApproval({ ...common, note });
      else if (kind === 'approve' || kind === 'selfApprove') {
        const parsed = parseMoneyInput(form.amount)!;
        result = await approveMaintenanceRequest({
          ...common, amount: parsed, currency: form.currency || null, note,
        });
      } else if (kind === 'reject') result = await rejectMaintenanceRequest({ ...common, note });
      else if (kind === 'revoke') result = await revokeMaintenanceApproval({ ...common, note });
      else if (kind === 'requestInfo') result = await requestMaintenanceInfo({ ...common, note, requestType: 'info' });
      else if (kind === 'requestQuote') result = await requestMaintenanceInfo({ ...common, note, requestType: 'quote' });
      else if (kind === 'respondInfo') result = await respondMaintenanceInfo({ ...common, note });
      else if (kind === 'updateQuote') {
        const parsed = parseMoneyInput(form.amount)!;
        result = await updateMaintenanceQuote({
          ...common, quoteAmount: parsed, currency: form.currency,
          vendorName: vendor.name, vendorContact: vendor.contact,
          quoteReference: vendor.reference, note,
        });
      } else {
        result = await decideMaintenanceQuote({
          ...common, decision: kind === 'acceptQuote' ? 'accepted' : 'rejected', note,
        });
      }
      // A response from a previous unit/tenancy/role or request must never be
      // written into the newly selected detail.
      if (mountedScope.current.requestId !== scope.requestId
        || mountedScope.current.tenancyId !== scope.tenancyId
        || mountedScope.current.role !== scope.role) return;
      isDuplicate = result.duplicate === true;
      setRequest(result);
      currentRequestRef.current = result;
      setForm(null);
      setDuplicate(isDuplicate);
      setNotice(isDuplicate ? '' : t('mt.common.saved'));
      await onUpdated(result, isDuplicate);
    } catch (error) {
      if (mountedScope.current.requestId !== scope.requestId
        || mountedScope.current.tenancyId !== scope.tenancyId
        || mountedScope.current.role !== scope.role) return;
      const normalized = normalizeMaintenanceV2Error(error);
      setActionError(normalized);
      if (normalized.code === 'stale') {
        setStale(true);
        await refreshAfterStale();
      }
      // Keep form.note and vendor draft on every failure, including stale.
    } finally {
      busyRef.current = false;
      setBusyAction(null);
    }
  }

  if (loading && !request) return <section className="mt-v2-panel mt-workflow" aria-busy="true">
    <p className="mt-v2-note" role="status">{t('mt.common.loading')}</p>
  </section>;

  if (!request) {
    return <section className="mt-v2-panel mt-workflow" data-testid="maintenance-workflow-unavailable">
      <h4>{t('mt.workflow.title')}</h4>
      <p className="mt-v2-note">{t('mt.workflow.legacy')}</p>
      <PolicyActionError error={loadError} t={t} />
      <Button variant="secondary" onClick={() => void load()}>{t('mt.common.retry')}</Button>
    </section>;
  }

  const isLandlord = request.viewer_role === 'landlord';
  const workflowReadOnly = readOnly || request.status === 'cancelled';
  const approval = request.approval_status;
  const quote = request.quote_status;
  const requestedAmount = request.quote_amount ?? request.estimated_amount;
  const currentAmount = request.approved_amount ?? requestedAmount;
  const amountCurrency = request.approved_currency ?? request.currency;
  const canEditQuote = approval !== 'approved' && quote !== 'accepted';
  const canDecideQuote = isLandlord && quote === 'received' && approval !== 'approved';
  const canRequestInfo = isLandlord && !['approved', 'revoked'].includes(approval);
  const canRespondInfo = !isLandlord && approval === 'info_requested';
  const canReject = isLandlord && !['approved', 'revoked', 'rejected'].includes(approval);
  const canRequestApproval = !isLandlord && !['pending_approval', 'approved', 'revoked'].includes(approval);
  const canApprove = approval !== 'approved' && approval !== 'rejected'
    && (approval !== 'revoked' || isLandlord);
  const canSelfApprove = !isLandlord && request.can_self_arrange && canApprove;
  const canLandlordApprove = isLandlord && canApprove;
  const policyNext = request.policy_assessment?.next_action ?? '';
  const busy = busyAction !== null;
  const noteMin = form?.kind === 'reject' || form?.kind === 'revoke'
    || form?.kind === 'requestInfo' || form?.kind === 'requestQuote' || form?.kind === 'rejectQuote' ? 3
    : form?.kind === 'respondInfo' ? 1 : 0;

  return <section className="mt-v2-panel mt-workflow" data-testid="maintenance-workflow" data-request-id={request.id} data-workflow-version={request.workflow_version}>
    <div className="mt-v2-section-heading">
      <div><h4>{t('mt.workflow.title')}</h4><span className="mt-v2-version">{t('mt.workflow.version', { version: request.workflow_version })}</span></div>
      <Button variant="ghost" disabled={busy} onClick={() => void load(true)}>{t('mt.common.refresh')}</Button>
    </div>
    <p className="mt-v2-legal">{t('mt.disclaimer')}</p>

    <div className="mt-workflow-statuses">
      <span className={`mt-status-pill mt-status-pill--${approval === 'approved' ? 'success' : approval === 'rejected' || approval === 'blocked' ? 'danger' : 'info'}`} data-testid="approval-status">{t(STATUS_KEYS[approval] ?? 'mt.workflow.status.blocked')}</span>
      <span className="mt-status-pill" data-testid="quote-status">{t(QUOTE_KEYS[quote] ?? 'mt.workflow.quote.not_requested')}</span>
    </div>

    <dl className="mt-policy-grid mt-amount-grid">
      <div><dt>{t(request.approved_amount != null ? 'mt.workflow.approvedAmount' : 'mt.workflow.requestedAmount')}</dt>
        <dd data-testid="workflow-current-amount">{currentAmount == null ? t('mt.workflow.noAmount') : `${currentAmount.toFixed(2)} ${amountCurrency ?? ''}`}</dd></div>
      {request.estimated_amount != null && <div><dt>{t('mt.workflow.estimate')}</dt><dd>{request.estimated_amount.toFixed(2)} {request.currency ?? ''}</dd></div>}
      {request.quote_amount != null && <div><dt>{t('mt.workflow.quote')}</dt><dd>{request.quote_amount.toFixed(2)} {request.currency ?? ''}</dd></div>}
    </dl>

    {(request.vendor_name || request.vendor_contact || request.quote_reference) && <div className="mt-vendor-info">
      <h5>{t('mt.workflow.vendorInfo')}</h5>
      {request.vendor_name && <p><strong>{t('mt.common.vendor')}:</strong> {request.vendor_name}</p>}
      {request.vendor_contact && <p><strong>{t('mt.common.contact')}:</strong> {request.vendor_contact}</p>}
      {request.quote_reference && <p><strong>{t('mt.common.reference')}:</strong> {request.quote_reference}</p>}
    </div>}

    {request.policy_assessment && <details className="mt-policy-assessment">
      <summary>{t('mt.workflow.policyNext')}: {t(REASON_KEYS[policyNext] ?? 'mt.workflow.policyNext')}</summary>
      {request.policy_assessment.blocked_reasons.length > 0 ? <ul>{request.policy_assessment.blocked_reasons.map(reason => <li key={reason}>{t(REASON_KEYS[reason] ?? 'mt.reason.no_policy')} <code>{reason}</code></li>)}</ul> : <p>{t('mt.workflow.noBlocks')}</p>}
      <p className="mt-v2-help">{request.policy_assessment.quote_required ? t('mt.reason.quote_required') : ''}</p>
    </details>}

    {workflowReadOnly && <p className="mt-v2-note" role="status">{t('mt.cancel.readonly')}</p>}
    <div className="mt-workflow-actions" hidden={workflowReadOnly}>
      {canRequestApproval && <Button disabled={busy} onClick={() => openAction('requestApproval')}>{approval === 'rejected' ? t('mt.workflow.resubmit') : t('mt.workflow.requestApproval')}</Button>}
      {canSelfApprove && <Button disabled={busy} onClick={() => openAction('selfApprove')}>{t('mt.workflow.selfApprove')}</Button>}
      {canLandlordApprove && <Button disabled={busy} onClick={() => openAction('approve')}>{t('mt.workflow.approve')}</Button>}
      {canReject && <Button variant="secondary" disabled={busy} onClick={() => openAction('reject')}>{t('mt.workflow.reject')}</Button>}
      {isLandlord && approval === 'approved' && <Button variant="secondary" disabled={busy} onClick={() => openAction('revoke')}>{t('mt.workflow.revoke')}</Button>}
      {canRequestInfo && <Button variant="secondary" disabled={busy} onClick={() => openAction('requestInfo')}>{t('mt.workflow.requestInfo')}</Button>}
      {canRequestInfo && <Button variant="secondary" disabled={busy} onClick={() => openAction('requestQuote')}>{t('mt.workflow.requestQuote')}</Button>}
      {canRespondInfo && <Button variant="secondary" disabled={busy} onClick={() => openAction('respondInfo')}>{t('mt.workflow.respondInfo')}</Button>}
      {canEditQuote && <Button variant="secondary" disabled={busy} onClick={() => openAction('updateQuote')}>{t('mt.workflow.updateQuote')}</Button>}
      {canDecideQuote && <Button variant="secondary" disabled={busy} onClick={() => openAction('acceptQuote')}>{t('mt.workflow.acceptQuote')}</Button>}
      {canDecideQuote && <Button variant="ghost" disabled={busy} onClick={() => openAction('rejectQuote')}>{t('mt.workflow.rejectQuote')}</Button>}
    </div>

    {form && <FormShell onSubmit={event => void run(form.kind, event)} title={t(form.kind === 'approve' || form.kind === 'selfApprove' ? 'mt.workflow.approveTitle'
      : form.kind === 'requestInfo' ? 'mt.workflow.infoFormTitle'
        : form.kind === 'requestQuote' ? 'mt.workflow.quoteFormTitle'
          : form.kind === 'respondInfo' ? 'mt.workflow.responseFormTitle'
            : form.kind === 'updateQuote' ? 'mt.workflow.quoteFormTitleEdit'
              : 'mt.workflow.decisionNote')} onCancel={closeForm} busy={busy} testId={`workflow-form-${form.kind}`}>
      {(form.kind === 'approve' || form.kind === 'selfApprove') && <>
        <p className="mt-v2-help">{t('mt.workflow.approveHint')}</p>
        <div className="mt-v2-form-grid">
          <label>{t('mt.workflow.amount')}<input inputMode="decimal" value={form.amount} readOnly={busyAction !== null} maxLength={15} onChange={event => setForm({ ...form, amount: event.target.value })} /></label>
          <label>{t('mt.workflow.currency')}<input value={form.currency} readOnly={busyAction !== null} maxLength={3} onChange={event => setForm({ ...form, currency: event.target.value.toUpperCase() })} /></label>
        </div>
        <p className="mt-v2-help">{t('mt.workflow.amountHint')}</p>
      </>}
      {form.kind === 'updateQuote' && <>
        <div className="mt-v2-form-grid">
          <label>{t('mt.workflow.quoteAmount')}<input inputMode="decimal" value={form.amount} readOnly={busyAction !== null} maxLength={15} onChange={event => setForm({ ...form, amount: event.target.value })} /></label>
          <label>{t('mt.workflow.currency')}<input value={form.currency} readOnly={busyAction !== null} maxLength={3} onChange={event => setForm({ ...form, currency: event.target.value.toUpperCase() })} /></label>
          <label>{t('mt.workflow.vendorName')}<input value={vendor.name} readOnly={busyAction !== null} maxLength={160} onChange={event => setVendor({ ...vendor, name: event.target.value })} /></label>
          <label>{t('mt.workflow.vendorContact')}<input value={vendor.contact} readOnly={busyAction !== null} maxLength={200} onChange={event => setVendor({ ...vendor, contact: event.target.value })} /></label>
          <label>{t('mt.workflow.quoteReference')}<input value={vendor.reference} readOnly={busyAction !== null} maxLength={160} onChange={event => setVendor({ ...vendor, reference: event.target.value })} /></label>
        </div>
      </>}
      {form.kind !== 'approve' && form.kind !== 'selfApprove' && form.kind !== 'updateQuote' && <label>
        {t(form.kind === 'reject' ? 'mt.workflow.declineReason'
          : form.kind === 'revoke' ? 'mt.workflow.revokeReason'
            : form.kind === 'requestInfo' ? 'mt.workflow.infoNote'
              : form.kind === 'requestQuote' ? 'mt.workflow.infoNote'
                : form.kind === 'respondInfo' ? 'mt.workflow.responseNote'
                  : form.kind === 'rejectQuote' ? 'mt.workflow.declineReason'
                    : 'mt.workflow.decisionNote')}
        <textarea rows={3} maxLength={2000} value={form.note} readOnly={busyAction !== null}
          onChange={event => setForm({ ...form, note: event.target.value })} />
        {noteMin > 0 && <small>{t(noteMin === 3 ? 'mt.workflow.noteRequired3' : 'mt.workflow.noteRequired1')}</small>}
      </label>}
      {form.kind === 'updateQuote' && <label>{t('mt.workflow.quoteNote')}<textarea rows={2} maxLength={2000} value={form.note} readOnly={busyAction !== null} onChange={event => setForm({ ...form, note: event.target.value })} /></label>}
      {(form.kind === 'approve' || form.kind === 'selfApprove') && <label>{t('mt.common.note')}<textarea rows={2} maxLength={2000} value={form.note} readOnly={busyAction !== null} onChange={event => setForm({ ...form, note: event.target.value })} /></label>}
      <div className="mt-v2-actions">
        <Button type="submit" disabled={busyAction !== null}>
          {busyAction === form.kind ? t('mt.workflow.processing')
            : t(form.kind === 'approve' || form.kind === 'selfApprove' ? 'mt.workflow.confirmApprove'
              : form.kind === 'reject' ? 'mt.workflow.confirmReject'
                : form.kind === 'revoke' ? 'mt.workflow.confirmRevoke'
                  : form.kind === 'requestInfo' || form.kind === 'requestQuote' ? 'mt.workflow.confirmRequest'
                    : form.kind === 'respondInfo' ? 'mt.workflow.confirmResponse'
                      : form.kind === 'updateQuote' ? 'mt.workflow.submitQuote'
                        : 'mt.workflow.confirmDecision')}
        </Button>
      </div>
    </FormShell>}

    {actionError != null && <PolicyActionError error={actionError} t={t} />}
    {stale && <p className="form-success" role="status">{t('mt.workflow.stale')}</p>}
    {duplicate && <p className="form-success" role="status">{t('mt.workflow.duplicate')}</p>}
    {notice && !actionError && <p className="form-success" role="status">{notice}</p>}

    <div className="mt-workflow-audit">
      <h5>{t('mt.workflow.auditTitle')}</h5>
      {request.authorization_events.length === 0 ? <p className="mt-v2-note">{t('mt.workflow.auditEmpty')}</p> : <ol>
        {request.authorization_events.map(event => <li key={event.id} data-audit-action={event.action}>
          <div><strong>{t(AUDIT_KEYS[event.action] ?? 'mt.workflow.auditTitle')}</strong><time dateTime={event.created_at}>{workflowDate(event.created_at, language)}</time></div>
          <small>{t('mt.workflow.byRole', {
            actor: event.actor_name || t('mt.workflow.systemActor'),
            role: t(event.actor_role === 'landlord' ? 'mt.workflow.landlordRole' : 'mt.workflow.tenantRole'),
            version: event.request_version,
          })}</small>
          {event.amount != null && <p>{event.amount.toFixed(2)} {event.currency ?? ''}</p>}
          {event.note && <p className="mt-prewrap">{event.note}</p>}
        </li>)}
      </ol>}
    </div>
  </section>;
}
