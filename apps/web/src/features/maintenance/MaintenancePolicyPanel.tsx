import { useEffect, useRef, useState, type FormEvent, type ReactElement } from 'react';
import { Button } from '../../components/ui';
import { useI18n, type CopyKey } from '../../lib/i18n';
import {
  getMaintenancePolicy,
  MaintenanceV2Error,
  parseMoneyInput,
  policyDraft,
  upsertMaintenancePolicy,
  validatePolicyWrite,
  type MaintenanceCategory,
  type MaintenancePolicy,
  type MaintenancePolicyResponse,
  type MaintenanceRole,
  type PolicyWrite,
} from '../../data/maintenanceV2';
import { useMaintenanceCopy, type MaintenanceCopyKey } from './maintenanceV2Copy';
import './maintenanceV2.css';

const CATEGORIES: MaintenanceCategory[] = [
  'plumbing', 'electrical', 'heating_cooling', 'appliance',
  'lock_security', 'water_leak', 'pest', 'other',
];

type AmountField = 'perRequestLimit' | 'selfArrangeLimit' | 'quoteThreshold';
type FormState = Omit<PolicyWrite, AmountField> & Record<AmountField, string>;

function toForm(policy: MaintenancePolicy | null | undefined): FormState {
  const draft = policyDraft(policy);
  return {
    ...draft,
    perRequestLimit: String(draft.perRequestLimit),
    selfArrangeLimit: String(draft.selfArrangeLimit),
    quoteThreshold: String(draft.quoteThreshold),
  };
}

function categoryLabel(category: string, t: (key: CopyKey) => string): string {
  return t(`maintenance.category.${category.replaceAll('_', '-')}` as CopyKey);
}

export function MaintenancePolicyPanel({ propertyId, unitId, tenancyId, role, allowTenancyOverride = false }: {
  propertyId?: string;
  unitId: string | null;
  /** Active/current tenancy for tenant reads, or an active request tenancy for a landlord override. */
  tenancyId?: string | null;
  role: MaintenanceRole;
  allowTenancyOverride?: boolean;
}) {
  const t = useMaintenanceCopy();
  const { t: sharedT } = useI18n();
  const [response, setResponse] = useState<MaintenancePolicyResponse | null>(null);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState<unknown>(null);
  const [editing, setEditing] = useState(false);
  const [scope, setScope] = useState<'default' | 'override'>('default');
  const [form, setForm] = useState<FormState>(() => toForm(null));
  const [fieldError, setFieldError] = useState<string | null>(null);
  const [actionError, setActionError] = useState<unknown>(null);
  const [saving, setSaving] = useState(false);
  const [saved, setSaved] = useState(false);
  const requestVersion = useRef(0);
  const busyRef = useRef(false);
  const scopeRef = useRef(scope);
  scopeRef.current = scope;
  const policyContextRef = useRef({ propertyId, unitId, tenancyId });
  policyContextRef.current = { propertyId, unitId, tenancyId };
  const canManage = role === 'landlord';
  const overrideAvailable = canManage && allowTenancyOverride && Boolean(tenancyId);

  function resetForm(nextResponse: MaintenancePolicyResponse | null, nextScope = scopeRef.current) {
    const source = role === 'tenant' || nextScope === 'override'
      ? nextResponse?.effective : nextResponse?.unit_default;
    setForm(toForm(source));
    setFieldError(null);
  }

  async function load(silent = false) {
    const version = ++requestVersion.current;
    if (!silent) setLoading(true);
    setLoadError(null);
    try {
      // Landlords read the unit default unless they explicitly opened an
      // override-capable request. Tenants always pass their current tenancy so
      // get_maintenance_policy returns the effective override.
      const lookupTenancy = tenancyId ?? null;
      const next = await getMaintenancePolicy(unitId, lookupTenancy, role, propertyId);
      if (version !== requestVersion.current) return;
      setResponse(next);
      resetForm(next);
    } catch (error) {
      if (version === requestVersion.current) setLoadError(error);
    } finally {
      if (version === requestVersion.current) setLoading(false);
    }
  }

  useEffect(() => {
    setEditing(false);
    setSaved(false);
    setActionError(null);
    setScope('default');
    setResponse(null);
    void load();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [propertyId, unitId, tenancyId, role]);

  function changeScope(next: 'default' | 'override') {
    if (saving) return;
    setScope(next);
    setEditing(false);
    setActionError(null);
    setSaved(false);
    resetForm(response, next);
  }

  function startEditing() {
    setForm(toForm(role === 'tenant' || scope === 'override'
      ? response?.effective
      : response?.unit_default));
    setFieldError(null);
    setActionError(null);
    setSaved(false);
    setEditing(true);
  }

  function updateAmount(field: AmountField, value: string) {
    setForm(current => ({ ...current, [field]: value }));
  }

  async function save(event: FormEvent) {
    event.preventDefault();
    if (busyRef.current || !canManage) return;
    const perRequestLimit = parseMoneyInput(form.perRequestLimit, true);
    const selfArrangeLimit = parseMoneyInput(form.selfArrangeLimit, true);
    const quoteThreshold = parseMoneyInput(form.quoteThreshold, true);
    if (perRequestLimit === null || selfArrangeLimit === null || quoteThreshold === null) {
      setFieldError('limits');
      setActionError(new MaintenanceV2Error('validation', 'invalid_amount'));
      return;
    }
    const policy: PolicyWrite = {
      ...form,
      currency: form.currency.trim().toUpperCase(),
      perRequestLimit,
      selfArrangeLimit,
      quoteThreshold,
    };
    try {
      validatePolicyWrite(policy);
    } catch (error) {
      setFieldError(error instanceof MaintenanceV2Error ? error.field ?? null : null);
      setActionError(error);
      return;
    }

    busyRef.current = true;
    setSaving(true);
    setActionError(null);
    setFieldError(null);
    setSaved(false);
    const submitContext = { ...policyContextRef.current };
    const submitScope = scope;
    try {
      const savedPolicy = await upsertMaintenancePolicy({
        propertyId: submitContext.propertyId,
        unitId: submitContext.unitId,
        tenancyId: submitScope === 'override' ? submitContext.tenancyId ?? null : null,
        policy,
      });
      if (policyContextRef.current.unitId !== submitContext.unitId
        || policyContextRef.current.tenancyId !== submitContext.tenancyId) return;
      setSaved(true);
      setEditing(false);
      // Reload both default and effective projections; a saved override can
      // change which policy the tenant actually inherits.
      await load(true);
      if (scope === 'override' && savedPolicy.tenancy_id === tenancyId) {
        setResponse(current => current ? {
          ...current,
          effective: savedPolicy,
          has_tenancy_override: true,
        } : current);
      }
    } catch (error) {
      if (policyContextRef.current.unitId === submitContext.unitId
        && policyContextRef.current.tenancyId === submitContext.tenancyId) {
        setActionError(error);
        setFieldError(error instanceof MaintenanceV2Error ? error.field ?? null : null);
      }
    } finally {
      busyRef.current = false;
      setSaving(false);
    }
  }

  if (role === 'tenant' && !tenancyId) {
    return <p className="mt-v2-note">{t('mt.rules.tenantRequired')}</p>;
  }
  if (loading) return <p className="mt-v2-note" role="status">{t('mt.common.loading')}</p>;
  if (loadError || !response) {
    return <div className="mt-v2-error" role="alert">
      <p>{t('mt.policy.loadError')}</p>
      <Button variant="secondary" onClick={() => void load()}>{t('mt.common.retry')}</Button>
    </div>;
  }

  const effective = response.effective;
  const selectedPolicy = role === 'tenant'
    ? effective
    : scope === 'override'
      ? effective?.tenancy_id === tenancyId ? effective : null
      : response.unit_default;
  const visiblePolicy = editing ? null : selectedPolicy;
  return <section className="mt-policy" aria-label={t('mt.policy.title')} data-testid="maintenance-policy">
    <div className="mt-v2-section-heading">
      <div><h3>{t('mt.policy.title')}</h3><p>{t(canManage ? 'mt.policy.subtitle' : 'mt.policy.tenantSubtitle')}</p></div>
      {canManage && !editing && <Button variant="secondary" onClick={startEditing}>
        {selectedPolicy ? t('mt.policy.edit') : t('mt.policy.new')}
      </Button>}
    </div>

    {overrideAvailable && <div className="mt-segmented" role="group" aria-label={t('mt.policy.scopeTenancy')}>
      <button type="button" className={scope === 'default' ? 'active' : ''} aria-pressed={scope === 'default'} onClick={() => changeScope('default')}>{t('mt.policy.default')}</button>
      <button type="button" className={scope === 'override' ? 'active' : ''} aria-pressed={scope === 'override'} onClick={() => changeScope('override')}>{t('mt.policy.override')}</button>
    </div>}
    {scope === 'override' && <p className="mt-v2-help">{t('mt.policy.scopeTenancy')}</p>}

    {!editing && <>
      {!visiblePolicy ? <p className="mt-v2-note">{t(scope === 'override' ? 'mt.policy.none' : effective ? 'mt.policy.none' : 'mt.policy.none')}</p> : <dl className="mt-policy-grid">
        <div><dt>{t('mt.policy.effective')}</dt><dd>
          <span className={`mt-status-pill ${effective?.tenancy_id ? 'mt-status-pill--info' : ''}`}>
            {effective?.tenancy_id ? t('mt.policy.override') : t('mt.policy.default')}
          </span>
        </dd></div>
        <div><dt>{t('mt.common.currency')}</dt><dd>{visiblePolicy.currency}</dd></div>
        <div><dt>{t('mt.policy.perRequestLimit')}</dt><dd>{visiblePolicy.per_request_limit.toFixed(2)}</dd></div>
        <div><dt>{t('mt.policy.selfArrangeLimit')}</dt><dd>{visiblePolicy.self_arrange_limit.toFixed(2)}</dd></div>
        <div><dt>{t('mt.policy.quoteThreshold')}</dt><dd>{visiblePolicy.quote_threshold.toFixed(2)}</dd></div>
        <div><dt>{t('mt.policy.tenantSelf')}</dt><dd>{visiblePolicy.tenant_can_self_arrange ? t('mt.common.saved').replace('.', '') : '—'}</dd></div>
        <div><dt>{t('mt.policy.emergencySelf')}</dt><dd>{visiblePolicy.emergency_self_arrange ? '✓' : '—'}</dd></div>
        <div><dt>{t('mt.policy.emergencyQuoteWaiver')}</dt><dd>{visiblePolicy.emergency_quote_waiver ? '✓' : '—'}</dd></div>
        <div className="mt-policy-grid__wide"><dt>{t('mt.policy.allowedCategories')}</dt><dd>{visiblePolicy.allowed_categories.map(category => categoryLabel(category, sharedT)).join(' · ')}</dd></div>
        {visiblePolicy.emergency_contact && <div><dt>{t('mt.policy.emergencyContact')}</dt><dd>{visiblePolicy.emergency_contact}</dd></div>}
        {visiblePolicy.emergency_instructions && <div className="mt-policy-grid__wide"><dt>{t('mt.policy.emergencyInstructions')}</dt><dd className="mt-prewrap">{visiblePolicy.emergency_instructions}</dd></div>}
        {canManage && visiblePolicy.notes && <div className="mt-policy-grid__wide mt-policy-private"><dt>{t('mt.policy.notes')}</dt><dd className="mt-prewrap">{visiblePolicy.notes}</dd></div>}
      </dl>}
      {role === 'tenant' && response.unit_default && response.has_tenancy_override && effective && (
        <details className="mt-v2-disclosure"><summary>{t('mt.policy.default')}</summary>
          <p>{response.unit_default.currency} · {response.unit_default.per_request_limit.toFixed(2)} · {response.unit_default.self_arrange_limit.toFixed(2)}</p>
        </details>
      )}
    </>}

    {editing && canManage && <form className="mt-v2-form" onSubmit={save}>
      <div className="mt-v2-form-grid">
        <label>{t('mt.policy.currency')}<input value={form.currency} maxLength={3} readOnly={saving} onChange={event => setForm({ ...form, currency: event.target.value })} aria-invalid={fieldError === 'currency'} /></label>
        <label>{t('mt.policy.perRequestLimit')}<input inputMode="decimal" value={form.perRequestLimit} readOnly={saving} onChange={event => updateAmount('perRequestLimit', event.target.value)} aria-invalid={fieldError === 'perRequestLimit' || fieldError === 'limits'} /></label>
        <label>{t('mt.policy.selfArrangeLimit')}<input inputMode="decimal" value={form.selfArrangeLimit} readOnly={saving} onChange={event => updateAmount('selfArrangeLimit', event.target.value)} aria-invalid={fieldError === 'selfArrangeLimit' || fieldError === 'limits'} /></label>
        <label>{t('mt.policy.quoteThreshold')}<input inputMode="decimal" value={form.quoteThreshold} readOnly={saving} onChange={event => updateAmount('quoteThreshold', event.target.value)} /></label>
      </div>
      <p className="mt-v2-help">{t('mt.policy.limitsHint')}</p>
      <fieldset className="mt-v2-checkboxes"><legend>{t('mt.policy.allowedCategories')}</legend>
        {CATEGORIES.map(category => <label key={category}><input type="checkbox" checked={form.allowedCategories.includes(category)} disabled={saving} onChange={() => setForm(current => ({
          ...current,
          allowedCategories: current.allowedCategories.includes(category)
            ? current.allowedCategories.filter(value => value !== category)
            : [...current.allowedCategories, category],
        }))} />{categoryLabel(category, sharedT)}</label>)}
      </fieldset>
      <label className="mt-v2-check"><input type="checkbox" checked={form.tenantCanSelfArrange} disabled={saving} onChange={event => setForm({ ...form, tenantCanSelfArrange: event.target.checked })} />{t('mt.policy.tenantSelf')}</label>
      <label className="mt-v2-check"><input type="checkbox" checked={form.emergencySelfArrange} disabled={saving} onChange={event => setForm({ ...form, emergencySelfArrange: event.target.checked })} />{t('mt.policy.emergencySelf')}</label>
      <label className="mt-v2-check"><input type="checkbox" checked={form.emergencyQuoteWaiver} disabled={saving} onChange={event => setForm({ ...form, emergencyQuoteWaiver: event.target.checked })} />{t('mt.policy.emergencyQuoteWaiver')}</label>
      <div className="mt-v2-form-grid">
        <label>{t('mt.policy.emergencyContact')}<input value={form.emergencyContact} maxLength={200} readOnly={saving} onChange={event => setForm({ ...form, emergencyContact: event.target.value })} /></label>
      </div>
      <label>{t('mt.policy.emergencyInstructions')}<textarea rows={3} maxLength={2000} value={form.emergencyInstructions} readOnly={saving} onChange={event => setForm({ ...form, emergencyInstructions: event.target.value })} /></label>
      <label>{t('mt.policy.notes')}<textarea rows={3} maxLength={4000} value={form.notes} readOnly={saving} onChange={event => setForm({ ...form, notes: event.target.value })} /><small>{t('mt.policy.notesPrivate')}</small></label>
      {actionError != null && <PolicyActionError error={actionError} t={t} />}
      <div className="mt-v2-actions">
        <Button type="submit" disabled={saving}>{saving ? t('mt.common.saving') : t('mt.common.save')}</Button>
        <Button type="button" variant="ghost" disabled={saving} onClick={() => setEditing(false)}>{t('mt.common.cancel')}</Button>
      </div>
    </form>}

    {!editing && actionError != null && <PolicyActionError error={actionError} t={t} />}
    {saved && <p className="form-success" role="status">{t('mt.policy.saved')}</p>}
  </section>;
}

export function PolicyActionError({ error, t }: {
  error: unknown;
  t: (key: MaintenanceCopyKey, variables?: Record<string, string | number>) => string;
}): ReactElement {
  const v2Error = error instanceof MaintenanceV2Error ? error : null;
  const key: MaintenanceCopyKey = v2Error?.code === 'validation'
    ? v2Error.message === 'invalid_estimatedAmount' ? 'mt.error.estimatedRequired'
      : v2Error.field === 'selfArrangeLimit' && v2Error.message === 'limit_order' ? 'mt.error.limitOrder'
        : v2Error.field === 'currency' ? 'mt.error.currency'
          : v2Error.field === 'allowedCategories' ? 'mt.error.categories'
            : 'mt.error.validation'
    : v2Error?.code === 'stale' ? 'mt.error.stale'
      : v2Error?.code === 'unsupported' ? 'mt.error.unsupported'
        : 'mt.workflow.actionError';
  return <div className="form-error mt-v2-action-error" role="alert">
    <p>{t(key)}</p>
    {v2Error?.serverMessage && <details><summary>{t('mt.common.expand')}</summary><code>{v2Error.serverMessage}</code></details>}
  </div>;
}
