import { useCallback, useEffect, useRef, useState, type FormEvent } from 'react';
import { Button } from '../../components/ui';
import { useI18n } from '../../lib/i18n';
import {
  confirmHouseRules,
  getHouseRules,
  MaintenanceV2Error,
  publishHouseRules,
  validateHouseRuleInput,
  type HouseRuleVersion,
  type HouseRules,
  type MaintenanceRole,
} from '../../data/maintenanceV2';
import { PolicyActionError } from './MaintenancePolicyPanel';
import { useMaintenanceCopy } from './maintenanceV2Copy';
import './maintenanceV2.css';

function formatRuleDate(value: string | null, language: string): string {
  if (!value) return '';
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return '';
  return new Intl.DateTimeFormat(language === 'zh-Hans' ? 'zh-CN' : 'en-US', {
    year: 'numeric', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit',
  }).format(date);
}

function RuleBody({ rule }: { rule: HouseRuleVersion }) {
  const t = useMaintenanceCopy();
  if (!rule.body) return <p className="mt-v2-help">{t('mt.rules.emptyBody')}</p>;
  return <div className="mt-rules-body mt-prewrap">{rule.body}</div>;
}

/**
 * Embeddable house-rules workspace.
 *
 * HomeView can mount it with the active unit and tenancy:
 * <HouseRulesPanel unitId={activeUnitId} tenancyId={activeTenancyId} role={role} />
 * `role` is optional; get_house_rules derives the authoritative viewer role.
 * A landlord may omit tenancyId. A tenant must pass the active tenancy ID.
 */
export function HouseRulesPanel({ propertyId, unitId, tenancyId = null, role, compact = false, className = '' }: {
  propertyId?: string;
  unitId: string | null;
  tenancyId?: string | null;
  role?: MaintenanceRole;
  compact?: boolean;
  className?: string;
}) {
  const t = useMaintenanceCopy();
  const { language } = useI18n();
  const [rules, setRules] = useState<HouseRules | null>(null);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState<unknown>(null);
  const [actionError, setActionError] = useState<unknown>(null);
  const [success, setSuccess] = useState('');
  const [confirmingId, setConfirmingId] = useState<string | null>(null);
  const [locallyConfirmedIds, setLocallyConfirmedIds] = useState<Set<string>>(() => new Set());
  const confirmedIdsRef = useRef<Set<string>>(new Set());
  const [publishing, setPublishing] = useState(false);
  const [editorOpen, setEditorOpen] = useState(false);
  const [title, setTitle] = useState('');
  const [body, setBody] = useState('');
  const [changeSummary, setChangeSummary] = useState('');
  const requestVersion = useRef(0);
  const confirmationBusy = useRef(false);
  const publishBusy = useRef(false);
  const scopeRef = useRef({ propertyId, unitId, tenancyId });
  scopeRef.current = { propertyId, unitId, tenancyId };
  const scopeKey = `${propertyId ?? ''}:${unitId ?? ''}:${tenancyId ?? ''}:${role ?? ''}`;

  const load = useCallback(async (silent = false) => {
    const version = ++requestVersion.current;
    if (!silent) setLoading(true);
    setLoadError(null);
    try {
      const next = await getHouseRules({ propertyId, unitId, tenancyId, role });
      if (version !== requestVersion.current) return null;
      setRules(next);
      return next;
    } catch (error) {
      if (version === requestVersion.current) setLoadError(error);
      return null;
    } finally {
      if (version === requestVersion.current) setLoading(false);
    }
  }, [propertyId, unitId, tenancyId, role]);

  useEffect(() => {
    setRules(null);
    setActionError(null);
    setSuccess('');
    setEditorOpen(false);
    setConfirmingId(null);
    confirmedIdsRef.current = new Set();
    setLocallyConfirmedIds(new Set());
    void load();
  }, [load, scopeKey]);

  const current = rules?.versions.find(version => version.id === rules.current_rule_id)
    ?? rules?.versions[0]
    ?? null;
  const effectiveRole = rules?.viewer_role ?? role;

  function openEditor() {
    // Both fields start blank for a new revision; the current version remains
    // visible behind the editor and is available in history for reference.
    setTitle('');
    setBody('');
    setChangeSummary('');
    setActionError(null);
    setSuccess('');
    setEditorOpen(true);
  }

  async function publish(event: FormEvent) {
    event.preventDefault();
    if (publishBusy.current || effectiveRole !== 'landlord') return;
    try {
      validateHouseRuleInput({ title, body, changeSummary });
    } catch (error) {
      setActionError(error);
      return;
    }
    publishBusy.current = true;
    setPublishing(true);
    setActionError(null);
    setSuccess('');
    const publishScope = { ...scopeRef.current };
    try {
      const result = await publishHouseRules({ propertyId: publishScope.propertyId, unitId: publishScope.unitId, title, body, changeSummary });
      if (scopeRef.current.unitId !== publishScope.unitId
        || scopeRef.current.tenancyId !== publishScope.tenancyId) return;
      setEditorOpen(false);
      setTitle(''); setBody(''); setChangeSummary('');
      setSuccess(t('mt.rules.published', { version: result.version }));
      await load(true);
    } catch (error) {
      if (scopeRef.current.unitId === publishScope.unitId
        && scopeRef.current.tenancyId === publishScope.tenancyId) setActionError(error);
    } finally {
      publishBusy.current = false;
      setPublishing(false);
    }
  }

  async function confirm(rule: HouseRuleVersion) {
    const confirmationTenancyId = tenancyId ?? rules?.tenancy_id ?? null;
    if (confirmationBusy.current || !confirmationTenancyId || effectiveRole !== 'tenant'
      || rule.id !== rules?.current_rule_id || rule.confirmed || confirmedIdsRef.current.has(rule.id)) return;
    confirmationBusy.current = true;
    confirmedIdsRef.current.add(rule.id);
    setConfirmingId(rule.id);
    setActionError(null);
    setSuccess('');
    const confirmationScope = { ...scopeRef.current };
    try {
      const result = await confirmHouseRules({ ruleVersionId: rule.id, tenancyId: confirmationTenancyId });
      if (scopeRef.current.unitId !== confirmationScope.unitId
        || scopeRef.current.tenancyId !== confirmationScope.tenancyId) return;
      if (result.currentVersion != null && rules?.current_version != null
        && result.currentVersion !== rules.current_version) {
        setActionError(new MaintenanceV2Error('stale', 'stale_rule_version'));
      } else {
        setSuccess(t('mt.common.saved'));
        setLocallyConfirmedIds(current => new Set(current).add(rule.id));
      }
      await load(true);
    } catch (error) {
      if (scopeRef.current.unitId === confirmationScope.unitId
        && scopeRef.current.tenancyId === confirmationScope.tenancyId) {
        setActionError(error);
        if (error instanceof MaintenanceV2Error && error.code === 'stale') await load(true);
      }
    } finally {
      confirmationBusy.current = false;
      setConfirmingId(null);
    }
  }

  if (role === 'tenant' && !tenancyId) {
    return <section className={`mt-v2-panel mt-rules ${className}`} data-testid="house-rules">
      <h3>{t('mt.rules.title')}</h3><p className="mt-v2-note">{t('mt.rules.tenantRequired')}</p>
    </section>;
  }
  if (loading) return <section className={`mt-v2-panel mt-rules ${className}`} aria-busy="true">
    <p className="mt-v2-note" role="status">{t('mt.common.loading')}</p>
  </section>;
  if (loadError || !rules) {
    const unsupported = loadError instanceof MaintenanceV2Error && loadError.code === 'unsupported';
    return <section className={`mt-v2-panel mt-rules ${className}`} data-testid="house-rules">
      <h3>{t('mt.rules.title')}</h3>
      <div className="mt-v2-error" role="alert">
        <p>{unsupported ? t('mt.rules.unsupported') : t('mt.rules.loadError')}</p>
        <Button variant="secondary" onClick={() => void load()}>{t('mt.common.retry')}</Button>
      </div>
    </section>;
  }

  return <section className={`mt-v2-panel mt-rules ${compact ? 'mt-rules--compact' : ''} ${className}`} data-testid="house-rules" data-unit-id={unitId} data-tenancy-id={tenancyId ?? ''}>
    <div className="mt-v2-section-heading">
      <div>
        <h3>{t('mt.rules.title')}{rules.current_version != null && <span className="mt-v2-version">{t('mt.rules.version', { version: rules.current_version })}</span>}</h3>
        {!compact && <p>{t(effectiveRole === 'landlord' ? 'mt.rules.subtitle' : 'mt.rules.tenantSubtitle')}</p>}
      </div>
      {effectiveRole === 'landlord' && !editorOpen && <Button variant="secondary" onClick={openEditor}>
        {current ? t('mt.rules.revise') : t('mt.rules.publish')}
      </Button>}
    </div>

    {success && <p className="form-success" role="status">{success}</p>}
    {actionError != null && <PolicyActionError error={actionError} t={t} />}

    {editorOpen && effectiveRole === 'landlord' && <form className="mt-v2-form mt-rules-editor" onSubmit={publish}>
      <h4>{t(current ? 'mt.rules.editorTitleRevision' : 'mt.rules.editorTitleNew')}</h4>
      <label>{t('mt.rules.titleLabel')}<input value={title} maxLength={160} readOnly={publishing} required onChange={event => setTitle(event.target.value)} /></label>
      <label>{t('mt.rules.bodyLabel')}<textarea rows={10} maxLength={50000} value={body} readOnly={publishing} required onChange={event => setBody(event.target.value)} /></label>
      <label>{t('mt.rules.changeSummary')}<textarea rows={2} maxLength={1000} value={changeSummary} readOnly={publishing} onChange={event => setChangeSummary(event.target.value)} /><small>{t('mt.rules.changeSummaryHint')}</small></label>
      <div className="mt-v2-actions">
        <Button type="submit" disabled={publishing}>{publishing ? t('mt.rules.publishing') : t('mt.rules.publishAction', { version: (rules.current_version ?? 0) + 1 })}</Button>
        <Button type="button" variant="ghost" disabled={publishing} onClick={() => setEditorOpen(false)}>{t('mt.common.cancel')}</Button>
      </div>
    </form>}

    {current ? <article className="mt-rules-current" data-testid="house-rule-current" data-rule-id={current.id}>
      <header><h4>{current.title || t('mt.rules.version', { version: current.version })}</h4>
        {current.published_at && <time dateTime={current.published_at}>{formatRuleDate(current.published_at, language)}</time>}
      </header>
      {current.change_summary && <p className="mt-rules-change">{current.change_summary}</p>}
      <RuleBody rule={current} />
      {effectiveRole === 'tenant' && <div className="mt-rules-confirmation">
        {current.confirmed || locallyConfirmedIds.has(current.id)
          ? <p className="form-success" role="status">
            {t('mt.rules.confirmed')}
            {current.confirmed_at && ` · ${t('mt.rules.confirmedAt', { date: formatRuleDate(current.confirmed_at, language) })}`}
          </p>
          : rules.needs_reconfirmation && current.id === rules.current_rule_id && (tenancyId || rules.tenancy_id)
            ? <Button onClick={() => void confirm(current)} disabled={confirmingId !== null}>
              {confirmingId === current.id ? t('mt.rules.confirming') : t('mt.rules.confirm')}
            </Button>
            : <p className="mt-v2-note">{t('mt.rules.notConfirmed')}</p>}
      </div>}
      {effectiveRole === 'landlord' && typeof current.confirmation_count === 'number' && <p className="mt-v2-help">{t('mt.rules.confirmationCount', { count: current.confirmation_count })}</p>}
    </article> : !editorOpen && <p className="mt-v2-note">{t('mt.rules.none')}</p>}

    <details className="mt-rules-history">
      <summary>{t('mt.rules.history')} · {t('mt.rules.historyCount', { count: rules.versions.length })}</summary>
      <ol>
        {rules.versions.map(rule => {
          const superseded = rules.versions.find(candidate => candidate.supersedes_version_id === rule.id);
          return <li key={rule.id} data-rule-version={rule.version}>
            <details>
              <summary><strong>{t('mt.rules.version', { version: rule.version })}</strong> · {rule.title}
                {effectiveRole === 'landlord' && typeof rule.confirmation_count === 'number' && <small>{t('mt.rules.confirmationCount', { count: rule.confirmation_count })}</small>}
                {effectiveRole === 'tenant' && (rule.confirmed || locallyConfirmedIds.has(rule.id)) && <small>✓ {t('mt.rules.confirmedThisVersion')}</small>}
              </summary>
              {rule.change_summary && <p className="mt-rules-change">{rule.change_summary}</p>}
              <RuleBody rule={rule} />
              {rule.confirmed_at && <p className="mt-v2-help">{t('mt.rules.confirmedAt', { date: formatRuleDate(rule.confirmed_at, language) })}</p>}
              {superseded && <p className="mt-v2-help">{t('mt.rules.supersedes', { version: superseded.version })}</p>}
            </details>
          </li>;
        })}
      </ol>
    </details>
    <p className="mt-v2-legal">{t('mt.rules.legal')}</p>
  </section>;
}

export default HouseRulesPanel;
