import { useCallback, useEffect, useState } from 'react';
import type { Session } from '@supabase/supabase-js';
import { Badge, Button, Card } from '../../components/ui';
import { Icon, type IconName } from '../../components/Icon';
import { useI18n, type CopyKey } from '../../lib/i18n';
import type { Membership } from '../../domain/auth';
import { membershipContextKey, toAppRole } from '../../domain/auth';
import { propertyLocation } from '../../domain/portfolio';
import { createUuid, isConfirmedWholeHome, propertyHeaderScopeLabel, propertyUnitOptionLabel, showLandlordUnitSwitcher } from '../../data/propertyScope';
import { createPropertyWithUnit, listPropertyUnits, type PropertyUnit } from '../../data/portfolio';
import { getSupabase } from '../../data/supabase';
import type { MessageUnreadSummary } from '../../data/messages';
import { UsageBadge } from './PortfolioView';
import { PropertyV2Workspace, type PropertyV2Tab } from './PropertyV2Workspace';
import { HouseSettingsPanel } from './HouseSettingsPanel';
import { LandlordVisibility } from '../rentals/LandlordVisibility';
import { MyRental } from '../rentals/MyRental';
import { InvitationManager } from '../invitations/InvitationManager';
import { Messages } from '../messages/Messages';
import { Maintenance } from '../maintenance/Maintenance';
import { MaintenancePolicyPanel } from '../maintenance/MaintenancePolicyPanel';
import { HouseRulesPanel } from '../maintenance/HouseRulesPanel';

export type HubSection = 'overview' | 'rental' | 'photos' | 'assets' | 'private' | 'maintenance' | 'repairs' | 'rules' | 'invitations' | 'sharing' | 'messages' | 'listings' | 'settings';
export type HubRequest = { section: HubSection; nonce: number; requestId?: string };

type HubEntry = { id: HubSection; label: CopyKey; icon: IconName; owner?: boolean; tenant?: boolean; hint?: CopyKey };

const ENTRIES: HubEntry[] = [
  { id: 'rental', label: 'tenantHome.rentalGuide', icon: 'image', tenant: true },
  { id: 'photos', label: 'propertyHub.photos', icon: 'image', owner: true },
  { id: 'assets', label: 'propertyHub.assets', icon: 'document', owner: true },
  { id: 'private', label: 'propertyHub.private', icon: 'shield', owner: true, hint: 'propertyHub.ownerOnly' },
  { id: 'maintenance', label: 'propertyHub.maintenance', icon: 'settings' },
  { id: 'repairs', label: 'propertyHub.repairs', icon: 'wrench' },
  { id: 'rules', label: 'propertyHub.rules', icon: 'document' },
  { id: 'invitations', label: 'propertyHub.invitations', icon: 'users', owner: true },
  { id: 'sharing', label: 'propertyHub.sharing', icon: 'shield', owner: true, hint: 'propertyHub.sharedWithTenants' },
  { id: 'messages', label: 'propertyHub.messages', icon: 'message' },
  { id: 'listings', label: 'propertyHub.listings', icon: 'search', owner: true },
  { id: 'settings', label: 'propertyHub.settings', icon: 'settings', owner: true },
];

export function PropertyHub({ session, membership, propertyMemberships, initialSection = 'overview', request, messageFocus, maintenanceFocus, messageOverview = false, onTenancyUnavailable, onBack, onSelectMembership, onOpenListingManager, selectedUnitId, onSelectUnit, onUnreadSummary, onDataChanged, onPropertyDeleted, onUnitDeleted, onRequestSectionChange, onDirtyChange }: {
  session: Session;
  membership: Membership;
  propertyMemberships: Membership[];
  initialSection?: HubSection;
  request?: HubRequest | null;
  messageFocus?: { tenancyId: string; nonce: number } | null;
  messageOverview?: boolean;
  onTenancyUnavailable?: (tenancyId: string) => void;
  maintenanceFocus?: { requestId: string; nonce: number } | null;
  onBack: () => void;
  onSelectMembership: (row: Membership) => void;
  onOpenListingManager: (unitId: string | null, overview?: boolean, layout?: 'whole_home' | 'multi_unit' | null) => void;
  /** Deep-link/notification unit selection, independent of membership rows. */
  selectedUnitId?: string | null;
  onSelectUnit?: (unitId: string | null) => void;
  onUnreadSummary?: (summary: MessageUnreadSummary) => void;
  onDataChanged?: () => void;
  onPropertyDeleted?: (propertyId: string) => void;
  onUnitDeleted?: (unitId: string, wasCurrent: boolean) => void;
  onRequestSectionChange?: (section: HubSection) => void;
  onDirtyChange?: (form: 'house-settings' | 'invitation' | 'maintenance' | 'private', dirty: boolean) => void;
}) {
  const { t } = useI18n();
  const role = toAppRole(membership.role);
  const [section, setSection] = useState<HubSection>(initialSection);
  const [units, setUnits] = useState<PropertyUnit[]>([]);
  const [layoutMode, setLayoutMode] = useState<'whole_home' | 'multi_unit' | null>(null);
  const [unitDirectoryError, setUnitDirectoryError] = useState(false);
  const [unitDirectoryLoading, setUnitDirectoryLoading] = useState(role === 'landlord');
  const [showCreateUnit, setShowCreateUnit] = useState(false);
  const [newUnitName, setNewUnitName] = useState('');
  const [creatingUnit, setCreatingUnit] = useState(false);
  const [unitCreateError, setUnitCreateError] = useState(false);
  const contextKey = membershipContextKey(membership);
  const activeUnits = units.filter(unit => !unit.archived_at);
  const legacyUnitId = membership.unit_id;
  const currentUnitId = selectedUnitId !== undefined ? selectedUnitId : legacyUnitId;
  const currentUnit = activeUnits.find(unit => unit.id === currentUnitId)
    ?? (currentUnitId === legacyUnitId && legacyUnitId ? {
      id: legacyUnitId,
      property_id: membership.property_id,
      name: membership.unit_name ?? '',
      archived_at: null,
      usage_mode: membership.usage_mode,
    } : null);
  const isPropertyOverview = role === 'landlord' && currentUnitId === null && (layoutMode === 'multi_unit' || activeUnits.length > 0);
  const wholeHomeConfirmed = isConfirmedWholeHome({
    layoutMode, activeUnitCount: activeUnits.length,
    loading: unitDirectoryLoading, error: unitDirectoryError,
  });
  const landlordUnitSwitcherVisible = showLandlordUnitSwitcher({
    currentUnitId, layoutMode, activeUnitCount: activeUnits.length,
    loading: unitDirectoryLoading, error: unitDirectoryError,
  });
  const scopeKey = `${membership.property_id}:${currentUnitId ?? 'property'}`;
  const headerScopeLabel = propertyHeaderScopeLabel({ currentUnitId, layoutMode, isPropertyOverview });
  const headerScopeCopyKey: CopyKey | null = headerScopeLabel === 'whole_home'
    ? 'property.layoutWholeHomeBadge'
    : headerScopeLabel === 'property_overview'
      ? 'propertyHub.propertyOverview'
      : headerScopeLabel === 'property_public'
        ? 'propertyHub.publicScope'
        : null;
  const unitOptionLabel = propertyUnitOptionLabel({ layoutMode, activeUnitCount: activeUnits.length, loading: unitDirectoryLoading, error: unitDirectoryError });
  const unitOptionCopyKey: CopyKey = unitOptionLabel === 'all_property'
    ? 'propertyHub.allPropertyRequests'
    : unitOptionLabel === 'whole_home'
      ? 'property.layoutWholeHomeBadge'
      : 'propertyHub.publicScope';

  const loadUnits = useCallback(async () => {
    if (role !== 'landlord') return;
    setUnitDirectoryError(false);
    setUnitDirectoryLoading(true);
    try {
      const [unitResult, propertyResult] = await Promise.allSettled([
        listPropertyUnits(membership.property_id),
        getSupabase().from('properties').select('layout_mode').eq('id', membership.property_id).maybeSingle(),
      ]);
      if (unitResult.status === 'rejected') throw unitResult.reason;
      setUnits(unitResult.value);
      const layout = propertyResult.status === 'fulfilled' && !propertyResult.value.error
        ? propertyResult.value.data?.layout_mode
        : null;
      setLayoutMode(layout === 'multi_unit' || layout === 'whole_home' ? layout : null);
    } catch {
      // Keep the property public scope usable even if the optional directory
      // read fails. Do not invent units or hide the entire property.
      setUnitDirectoryError(true);
    } finally {
      setUnitDirectoryLoading(false);
    }
  }, [membership.property_id, role]);

  useEffect(() => { void loadUnits(); }, [loadUnits]);

  useEffect(() => {
    setSection(initialSection);
    // Both unit changes and an explicit destination/section navigation must
    // replace the previous local tab (for example after opening Messages).
  }, [scopeKey, initialSection]);

  useEffect(() => {
    if (selectedUnitId && activeUnits.length > 0 && !activeUnits.some(unit => unit.id === selectedUnitId)
      && selectedUnitId !== legacyUnitId) onSelectUnit?.(null);
  }, [selectedUnitId, activeUnits, legacyUnitId, onSelectUnit]);

  function selectUnit(unitId: string | null) {
    if (onSelectUnit) onSelectUnit(unitId);
    else if (unitId !== currentUnitId) {
      const row = propertyMemberships.find(item => item.unit_id === unitId)
        ?? (unitId === null ? propertyMemberships.find(item => item.unit_id === null) : null);
      if (row) onSelectMembership(row);
    }
  }

  async function createUnit() {
    const name = newUnitName.trim();
    if (!name || creatingUnit) return;
    setCreatingUnit(true);
    setUnitCreateError(false);
    try {
      const created = await createPropertyWithUnit(session.user.id, {
        name: membership.property_name,
        propertyType: (membership.property_type as 'single_family') ?? 'multi_family',
        city: membership.city ?? '',
        state: membership.state ?? '',
        country: '',
        unitName: name,
        layoutMode: 'multi_unit',
      }, membership.property_id, createUuid());
      if (!created.unitId) throw new Error('unit_create_failed');
      setNewUnitName('');
      setShowCreateUnit(false);
      await loadUnits();
      selectUnit(created.unitId);
      onDataChanged?.();
    } catch { setUnitCreateError(true); }
    finally { setCreatingUnit(false); }
  }

  useEffect(() => {
    if (!request?.section) return;
    setSection(request.section);
  }, [request?.nonce]);

  const houseSettingsDirtyChange = useCallback((dirty: boolean) => onDirtyChange?.('house-settings', dirty), [onDirtyChange]);
  const invitationDirtyChange = useCallback((dirty: boolean) => onDirtyChange?.('invitation', dirty), [onDirtyChange]);
  const maintenanceDirtyChange = useCallback((dirty: boolean) => onDirtyChange?.('maintenance', dirty), [onDirtyChange]);
  const privateDirtyChange = useCallback((dirty: boolean) => onDirtyChange?.('private', dirty), [onDirtyChange]);

  function open(next: HubSection) {
    if (next === section) return;
    if (onRequestSectionChange) onRequestSectionChange(next);
    else setSection(next);
  }

  const entries = ENTRIES.filter(entry => role === 'landlord' ? entry.owner : entry.tenant || (!entry.owner && !entry.tenant));
  const tabs: HubEntry[] = [{ id: 'overview', label: 'propertyHub.overview', icon: 'home' }, ...entries];
  const workspaceTab: PropertyV2Tab = section === 'assets' ? 'assets' : section === 'private' ? 'private' : 'photos';

  return <div className="property-hub" data-testid="property-hub" data-property-id={membership.property_id} data-unit-id={currentUnitId ?? 'property'} data-layout-mode={layoutMode ?? undefined}>
    <div className="property-hub__back"><Button variant="ghost" onClick={onBack}>← {t('propertyHub.back')}</Button></div>
    <header className="property-hub__header">
      <div className="property-hub__cover"><Icon name={role === 'landlord' ? 'building' : 'home'} size={34} /></div>
      <div className="property-hub__title"><span className="eyebrow">{propertyLocation(membership) || t('portfolio.properties')}</span><h1>{membership.property_name}</h1><p>{currentUnit?.name ? `${currentUnit.name} · ` : headerScopeCopyKey ? `${t(headerScopeCopyKey)} · ` : ''}{t(role === 'landlord' ? 'home.roleLandlord' : 'home.roleTenant')}</p></div>
      <div className="property-hub__status"><UsageBadge state={membership.active_tenancy_id || (role === 'tenant' && membership.tenancy_id) ? 'occupied' : membership.usage_mode === 'rental_ready' || membership.usage_mode === 'owner_occupied' || membership.usage_mode === 'unavailable' ? membership.usage_mode : 'unknown'} /></div>
      {role === 'landlord' && (landlordUnitSwitcherVisible || (layoutMode === 'multi_unit' || activeUnits.length > 0)) && <div className="property-hub__unit">
        {landlordUnitSwitcherVisible && <label><span>{t('propertyHub.switchUnit')}</span><select aria-label={t('propertyHub.switchUnit')} value={currentUnitId ?? ''} onChange={event => selectUnit(event.target.value || null)}>
          <option value="">{t(unitOptionCopyKey)}</option>
          {activeUnits.map(unit => <option key={unit.id} value={unit.id}>{unit.name}</option>)}
          {currentUnit && !activeUnits.some(unit => unit.id === currentUnit.id) && <option value={currentUnit.id}>{currentUnit.name}</option>}
        </select></label>}
        {(layoutMode === 'multi_unit' || activeUnits.length > 0) && <Button variant="ghost" onClick={() => setShowCreateUnit(value => !value)}>{t('propertyHub.addUnit')}</Button>}
      </div>}
      {role === 'tenant' && propertyMemberships.length > 1 && <label className="property-hub__unit"><span>{t('propertyHub.switchUnit')}</span><select value={contextKey} onChange={event => {
        const next = propertyMemberships.find(row => membershipContextKey(row) === event.target.value);
        if (next) onSelectMembership(next);
      }}>{propertyMemberships.map(row => <option key={membershipContextKey(row)} value={membershipContextKey(row)}>{row.unit_name ?? row.property_name}</option>)}</select></label>}
    </header>
    {showCreateUnit && <Card className="hub-create-unit"><label>{t('propertyHub.unitName')}<input value={newUnitName} onChange={event => setNewUnitName(event.target.value)} maxLength={80} /></label><Button disabled={!newUnitName.trim() || creatingUnit} onClick={() => void createUnit()}>{t('propertyHub.createUnit')}</Button>{unitCreateError && <p role="alert">{t('propertyHub.unitCreateError')}</p>}</Card>}
    {unitDirectoryError && role === 'landlord' && <p role="alert">{t('propertyHub.unitDirectoryError')} <Button variant="ghost" onClick={() => void loadUnits()}>{t('common.retry')}</Button></p>}

    <nav className="hub-section-nav" aria-label={t('propertyHub.overviewTitle')}>
      {tabs.map(entry => <button key={entry.id} type="button" className={section === entry.id ? 'is-active' : ''} aria-current={section === entry.id ? 'page' : undefined} onClick={() => open(entry.id)}><Icon name={entry.icon} size={17} /><span>{t(entry.label)}</span></button>)}
    </nav>

    <div className="hub-content">
      {section === 'overview' && <div className="hub-overview">
        <Card className="hub-overview__intro"><span className="eyebrow">{t('propertyHub.overview')}</span><h2>{t('propertyHub.overviewTitle')}</h2><p>{t(wholeHomeConfirmed ? 'propertyHub.overviewBodyWholeHome' : 'propertyHub.overviewBody')}</p><div className="hub-quick-actions">
          <Button variant="secondary" onClick={() => open('repairs')}><Icon name="wrench" size={17} />{t('propertyHub.quickRepair')}</Button>
          <Button variant="secondary" onClick={() => open('messages')}><Icon name="message" size={17} />{t('propertyHub.quickMessage')}</Button>
          {role === 'landlord' && <Button onClick={() => open('listings')}><Icon name="search" size={17} />{t('propertyHub.quickListing')}</Button>}
        </div></Card>
        <div className="hub-entry-grid">{entries.slice(0, 8).map(entry => <button type="button" key={entry.id} onClick={() => open(entry.id)}><span><Icon name={entry.icon} size={22} /></span><strong>{t(entry.label)}</strong>{entry.hint && <small>{t(entry.hint)}</small>}</button>)}</div>
        {role === 'tenant' && <Card><h2>{t('tenantHome.currentHome')}</h2><p>{t('home.contextIsolation')}</p><Badge tone="success">{t('propertyHub.sharedWithTenants')}</Badge></Card>}
      </div>}

      {section === 'rental' && role === 'tenant' && <MyRental key={`rental-${membership.tenancy_id ?? membership.unit_id}`} tenancyId={membership.tenancy_id} />}
      {(section === 'photos' || section === 'assets' || section === 'private') && role === 'landlord' && <PropertyV2Workspace key={`${workspaceTab}-${scopeKey}`} propertyId={membership.property_id} unitId={currentUnitId} units={activeUnits} propertyOverview={isPropertyOverview && section === 'assets'} unitName={currentUnit?.name ?? undefined} initialTab={workspaceTab} onRequestTabChange={(next, apply) => onRequestSectionChange ? onRequestSectionChange(next) : apply()} onDirtyChange={privateDirtyChange} />}
      {section === 'maintenance' && (isPropertyOverview
        ? <Card><h2>{t('propertyHub.propertyOverview')}</h2><p>{t('propertyHub.propertyOverviewHelp')}</p><Button onClick={() => open('repairs')}>{t('propertyHub.quickRepair')}</Button></Card>
        : <MaintenancePolicyPanel propertyId={membership.property_id} unitId={currentUnitId} tenancyId={membership.tenancy_id} role={role} />)}
      {section === 'repairs' && <div id="maintenance-section"><Maintenance key={`maintenance-${scopeKey}-${role}`} session={session} propertyId={membership.property_id} unitId={currentUnitId} overview={isPropertyOverview} units={activeUnits} tenancyId={membership.tenancy_id} role={role} onOpenMessages={() => open('messages')} requestFocus={maintenanceFocus} showHouseRules={false} onDirtyChange={maintenanceDirtyChange} /></div>}
      {section === 'rules' && !isPropertyOverview && <HouseRulesPanel propertyId={membership.property_id} unitId={currentUnitId} tenancyId={membership.tenancy_id} role={role} />}
      {section === 'rules' && isPropertyOverview && <Card><p>{t('propertyHub.propertyOverviewHelp')}</p></Card>}
      {section === 'invitations' && role === 'landlord' && <div id="invitations-section">
        {currentUnitId || (!unitDirectoryLoading && !unitDirectoryError && (layoutMode === 'whole_home' || (layoutMode === null && activeUnits.length === 0)))
          ? <InvitationManager key={`invite-${scopeKey}`} propertyId={membership.property_id} unitId={currentUnitId} tenancyId={membership.tenancy_id} unitName={currentUnit?.name ?? undefined} propertyName={membership.property_name} onDirtyChange={invitationDirtyChange} />
          : <Card><p>{t('propertyHub.selectUnitForInvitation')}</p>{activeUnits.map(unit => <Button key={unit.id} variant="secondary" onClick={() => selectUnit(unit.id)}>{unit.name}</Button>)}</Card>}
      </div>}
      {section === 'sharing' && role === 'landlord' && (currentUnitId || wholeHomeConfirmed
        ? <LandlordVisibility key={`visibility-${currentUnitId ?? 'property'}`} propertyId={membership.property_id} unitId={currentUnitId} initialTenancyId={membership.tenancy_id} />
        : <Card><p>{t('propertyHub.selectUnitForSharing')}</p></Card>)}
      {section === 'messages' && <div id="messages-section"><Messages key={`messages-${session.user.id}-${scopeKey}-${messageFocus?.tenancyId ?? (messageOverview || isPropertyOverview ? 'overview' : membership.tenancy_id) ?? 'landlord'}`} session={session} propertyId={membership.property_id} unitId={currentUnitId} overview={messageOverview || isPropertyOverview} tenancyId={messageFocus?.tenancyId ?? (messageOverview || isPropertyOverview ? null : membership.tenancy_id)} focusNonce={messageFocus?.nonce ?? 0} onUnreadSummary={onUnreadSummary} onTenancyUnavailable={onTenancyUnavailable} autoSelectFirst={!messageOverview && !isPropertyOverview} /></div>}
      {section === 'listings' && role === 'landlord' && <Card className="hub-listings-entry"><Icon name="search" size={28} /><h2>{t('propertyHub.quickListing')}</h2><p>{t('propertyHub.marketStatus')}</p><Button onClick={() => onOpenListingManager(currentUnitId, isPropertyOverview, layoutMode)}>{t('nav.listings')}</Button></Card>}
      {section === 'settings' && role === 'landlord' && <HouseSettingsPanel key={`house-settings-${scopeKey}`} membership={{ ...membership, unit_id: currentUnitId, unit_name: currentUnit?.name ?? null, usage_mode: currentUnit?.usage_mode ?? null }} onSaved={onDataChanged}
          onPropertyDeleted={onPropertyDeleted} onUnitDeleted={onUnitDeleted} onDirtyChange={houseSettingsDirtyChange} />}
    </div>
  </div>;
}
