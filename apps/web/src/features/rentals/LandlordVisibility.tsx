import { useEffect, useMemo, useState } from 'react';
import type { ActiveTenancy, LandlordItem, ProfileGrant, TenantMember } from '../../data/rentals';
import {
  isShareableCategory, listActiveMembers, listActiveTenancies, listItemGrants,
  listLandlordItems, setItemGrant, setUnitGrants,
} from '../../data/rentals';
import { Badge, Button, Card, StatePanel } from '../../components/ui';
import { useI18n, type CopyKey } from '../../lib/i18n';

const categoryKey = (category: string): CopyKey => {
  const keys: Record<string, CopyKey> = {
    check_in: 'property.categoryCheckIn', check_out: 'property.categoryCheckOut',
    parking_access: 'property.categoryParking', utilities: 'property.categoryUtilities',
    internet: 'property.categoryInternet', appliances: 'property.categoryAppliances',
    instructions: 'property.categoryInstructions', warranty: 'property.categoryWarranty',
    maintenance: 'property.categoryMaintenance', financial: 'property.categoryFinancial',
    private_note: 'property.categoryPrivate', other: 'property.categoryOther',
  };
  return keys[category] ?? 'property.categoryOther';
};

type Props = { propertyId: string; unitId: string | null; initialTenancyId?: string | null };

export function LandlordVisibility({ propertyId, unitId, initialTenancyId }: Props) {
  const scope = useMemo(() => ({ propertyId, unitId }), [propertyId, unitId]);
  const { t } = useI18n();
  const [tenancies, setTenancies] = useState<ActiveTenancy[]>([]);
  const [tenancyId, setTenancyId] = useState(initialTenancyId ?? '');
  const [members, setMembers] = useState<TenantMember[]>([]);
  const [memberId, setMemberId] = useState('');
  const [items, setItems] = useState<LandlordItem[]>([]);
  const [grants, setGrants] = useState<ProfileGrant[]>([]);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(false);
  const [notice, setNotice] = useState('');

  const scopeMember = memberId || null;
  const activeGrants = useMemo(() => new Set(grants
    .filter(grant => grant.revoked_at === null && (scopeMember === null || grant.member_id === scopeMember || grant.member_id === null))
    .map(grant => grant.profile_item_id)), [grants, scopeMember]);

  async function load(active: () => boolean = () => true) {
    setLoading(true);
    setError(false);
    try {
      const [nextTenancies, nextItems] = await Promise.all([listActiveTenancies(scope), listLandlordItems(scope)]);
      if (!active()) return;
      setTenancies(nextTenancies);
      setItems(nextItems);
      setTenancyId(current => nextTenancies.some(row => row.id === current) ? current : nextTenancies[0]?.id ?? '');
    } catch {
      if (active()) setError(true);
    } finally {
      if (active()) setLoading(false);
    }
  }

  useEffect(() => {
    let active = true;
    void load(() => active);
    return () => { active = false; };
    // load captures the current unit for this effect invocation.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [scope]);

  useEffect(() => {
    if (!tenancyId) { setMembers([]); setGrants([]); return; }
    let active = true;
    setMemberId('');
    Promise.all([listActiveMembers(tenancyId), listItemGrants(scope, tenancyId)]).then(([nextMembers, nextGrants]) => {
      if (!active) return;
      setMembers(nextMembers);
      setGrants(nextGrants);
    }).catch(() => { if (active) setError(true); });
    return () => { active = false; };
  }, [scope, tenancyId]);

  async function toggle(item: LandlordItem, enabled: boolean) {
    if (!tenancyId || !isShareableCategory(item.category)) return;
    if (scopeMember && !enabled && grants.some(grant => grant.profile_item_id === item.id && grant.member_id === null && grant.revoked_at === null)) {
      setError(false);
      setNotice(t('visibility.inheritedGrant'));
      return;
    }
    setBusy(true);
    setError(false);
    setNotice('');
    try {
      const saved = await setItemGrant(item.id, tenancyId, enabled, scopeMember);
      setGrants(current => [...current.filter(grant => !(grant.profile_item_id === item.id && (grant.member_id ?? null) === scopeMember)), saved]);
      setNotice(t('visibility.saved'));
    } catch {
      setError(true);
    } finally {
      setBusy(false);
    }
  }

  async function bulk(mode: 'all' | 'none' | 'recommended') {
    if (!tenancyId || scopeMember) return;
    setBusy(true);
    setError(false);
    setNotice('');
    try {
      await setUnitGrants(unitId, tenancyId, mode);
      setGrants(await listItemGrants(scope, tenancyId));
      setNotice(t('visibility.bulkSaved'));
    } catch {
      setError(true);
    } finally {
      setBusy(false);
    }
  }

  if (loading) return <Card className="visibility-panel"><StatePanel icon="shield" title={t('visibility.title')} body={t('common.loading')} /></Card>;
  if (!tenancies.length) return <Card className="visibility-panel"><StatePanel icon="shield" title={t('visibility.title')} body={t('visibility.noTenancy')} /></Card>;

  return <Card className="visibility-panel" data-testid="landlord-visibility">
    <div className="visibility-heading">
      <span className="unit-icon"><svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" aria-hidden="true"><path d="M12 3 5 6v5c0 4.6 2.9 8.4 7 10 4.1-1.6 7-5.4 7-10V6l-7-3Z" /><path d="m9 12 2 2 4-4" /></svg></span>
      <div><h2>{t('visibility.title')}</h2><p>{t('visibility.subtitle')}</p></div>
    </div>

    <div className="visibility-controls">
      <label><span>{t('visibility.tenancy')}</span><select value={tenancyId} onChange={event => setTenancyId(event.target.value)} disabled={busy}>{tenancies.map(row => <option key={row.id} value={row.id}>{t('visibility.tenancyOption', { date: row.starts_on ?? '—' })}</option>)}</select></label>
      <label><span>{t('visibility.audience')}</span><select value={memberId} onChange={event => setMemberId(event.target.value)} disabled={busy}><option value="">{t('visibility.allMembers')}</option>{members.map(row => <option key={row.id} value={row.id}>{t(row.role === 'tenant' ? 'home.roleTenant' : 'visibility.coTenant')}{row.joined_at ? ` · ${row.joined_at.slice(0, 10)}` : ''}</option>)}</select></label>
    </div>
    <p className="field__help">{scopeMember ? t('visibility.memberScopeHint') : t('visibility.tenancyScopeHint')}</p>

    {!scopeMember && <div className="visibility-bulk" aria-label={t('visibility.bulk')}>
      <Button variant="secondary" disabled={busy} onClick={() => void bulk('recommended')}>{t('visibility.recommended')}</Button>
      <Button variant="ghost" disabled={busy} onClick={() => void bulk('all')}>{t('visibility.shareAll')}</Button>
      <Button variant="ghost" disabled={busy} onClick={() => void bulk('none')}>{t('visibility.hideAll')}</Button>
    </div>}

    {error && <p className="form-error" role="alert">{t('visibility.error')}</p>}
    {notice && <p className="form-success" role="status">{notice}</p>}
    {!items.length ? <p className="visibility-empty">{t('visibility.noItems')}</p> : <ul className="visibility-list">
      {items.map(item => {
        const shareable = isShareableCategory(item.category);
        const checked = activeGrants.has(item.id);
        return <li key={item.id} className={checked ? 'is-shared' : ''}>
          <div className="visibility-item-copy"><strong>{item.title}</strong><Badge tone={!shareable ? 'warning' : checked ? 'success' : 'neutral'}>{t(!shareable ? 'visibility.permanentlyPrivate' : checked ? 'visibility.shared' : 'visibility.private')}</Badge><small>{t(categoryKey(item.category))}</small></div>
          {shareable ? <label className="visibility-switch"><input type="checkbox" role="switch" checked={checked} disabled={busy || !tenancyId} onChange={event => void toggle(item, event.target.checked)} aria-label={t('visibility.shareItem', { title: item.title })} /><span aria-hidden="true" /></label> : <span className="visibility-lock" title={t('visibility.privateExplanation')} aria-label={t('visibility.privateExplanation')}>
            <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" aria-hidden="true"><rect x="5" y="10" width="14" height="10" rx="2" /><path d="M8 10V7a4 4 0 0 1 8 0v3" /></svg>
          </span>}
        </li>;
      })}
    </ul>}
    <p className="visibility-private-note">{t('visibility.privateExplanation')}</p>
  </Card>;
}
