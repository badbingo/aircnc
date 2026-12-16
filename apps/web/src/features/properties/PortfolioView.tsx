import { useMemo, useState } from 'react';
import { Badge, Button, Card, StatePanel } from '../../components/ui';
import { Icon } from '../../components/Icon';
import { useI18n } from '../../lib/i18n';
import { usageState, usageTone, filterProperties, propertyLocation, type PropertyGroup, type UsageFilter, type UsageState } from '../../domain/portfolio';
import type { Membership } from '../../domain/auth';
import type { ListingRecord } from '../../data/marketplace';
import type { IncompleteProperty } from '../../data/portfolio';

const FILTERS: UsageFilter[] = ['all', 'occupied', 'rental_ready', 'owner_occupied', 'unavailable', 'unknown'];

export function UsageBadge({ state }: { state: UsageState }) {
  const { t } = useI18n();
  return <Badge tone={usageTone(state)}>{t(`portfolio.filter.${state}` as const)}</Badge>;
}

function listingStatusKey(status: ListingRecord['status']): `portfolio.market${Capitalize<ListingRecord['status']>}` {
  const suffix = status[0].toUpperCase() + status.slice(1) as Capitalize<ListingRecord['status']>;
  return `portfolio.market${suffix}`;
}

export function PortfolioView({ groups, allGroups, role, selectedKey, unreadByUnit, unreadByProperty = {}, listings, creationRecovery, onResumeCreation, onOpen, onAdd, onSelectOnly, onOpenInvitation, onBrowseMarket, onOpenApplications, endedCount = 0, onViewHistory }: {
  groups: PropertyGroup[];
  allGroups: PropertyGroup[];
  role: 'landlord' | 'tenant';
  selectedKey: string;
  unreadByUnit: Record<string, number>;
  unreadByProperty?: Record<string, number>;
  listings: ListingRecord[];
  creationRecovery?: IncompleteProperty[];
  onResumeCreation?: (propertyId: string) => void;
  onOpen: (row: Membership) => void;
  onSelectOnly: (row: Membership) => void;
  onAdd?: () => void;
  onOpenInvitation?: () => void;
  onBrowseMarket?: () => void;
  onOpenApplications?: () => void;
  endedCount?: number;
  onViewHistory?: () => void;
}) {
  const { t } = useI18n();
  const [filter, setFilter] = useState<UsageFilter>('all');
  const [query, setQuery] = useState('');
  const filtered = useMemo(() => filterProperties(groups, filter, query), [groups, filter, query]);
  const unitCount = allGroups.reduce((sum, group) => sum + group.memberships.length, 0);
  const occupiedCount = allGroups.reduce((sum, group) => sum + group.memberships.filter(row => usageState(row) === 'occupied').length, 0);
  const unknownCount = allGroups.reduce((sum, group) => sum + group.memberships.filter(row => usageState(row) === 'unknown').length, 0);
  const latestListing = useMemo(() => {
    const map = new Map<string, ListingRecord>();
    for (const listing of listings) {
      if (!listing.unit_id) continue;
      const current = map.get(listing.unit_id);
      if (!current || listing.updated_at > current.updated_at) map.set(listing.unit_id, listing);
    }
    return map;
  }, [listings]);
  const selected = allGroups.flatMap(group =>
    group.propertyMembership?.unit_id === null
      ? [group.propertyMembership, ...group.memberships]
      : group.memberships
  ).find(row => [row.role, row.property_id, row.unit_id, row.tenancy_id ?? '-'].join(':') === selectedKey) ?? null;

  return <div className="portfolio-page">
    <header className="page-heading portfolio-heading">
      <div><span className="eyebrow">{t('portfolio.overview')}</span><h1>{t(role === 'landlord' ? 'portfolio.title' : 'portfolio.tenantTitle')}</h1><p>{t('portfolio.subtitle')}</p></div>
      {role === 'landlord' && onAdd && <Button icon="plus" onClick={onAdd}>{t('portfolio.add')}</Button>}
    </header>

    {allGroups.length > 0 && <section className="portfolio-stats" aria-label={t('portfolio.overview')}>
      <Card><strong>{allGroups.length}</strong><span>{t('portfolio.properties')}</span></Card>
      <Card><strong>{unitCount}</strong><span>{t('portfolio.units')}</span></Card>
      <Card><strong>{occupiedCount}</strong><span>{t('portfolio.occupied')}</span></Card>
      <Card className={unknownCount ? 'portfolio-stat--attention' : ''}><strong>{unknownCount}</strong><span>{t('portfolio.attention')}</span></Card>
    </section>}

    {selected && <Card className="selected-context portfolio-current-context" data-testid="selected-context">
      <div><span>{t('home.selectedUnit')}</span><strong>{selected.unit_name}</strong><small>{selected.property_name} · {t(role === 'landlord' ? 'home.roleLandlord' : 'home.roleTenant')}</small></div>
      <span className="selected-context__icon"><Icon name="shield" size={24} /></span>
      <p>{t('home.contextIsolation')}</p>
    </Card>}

    {role === 'landlord' && (creationRecovery ?? []).map(property => <Card key={property.propertyId} className="portfolio-recovery" data-testid="property-creation-recovery" data-property-id={property.propertyId}>
      <span className="selected-context__icon"><Icon name="building" size={24} /></span>
      <div><h2>{t('createProperty.recoveryTitle')}</h2><strong>{property.name || t('createProperty.unnamedProperty')}</strong><p>{t('createProperty.recoveryBody')}</p></div>
      {onResumeCreation && <Button icon="plus" onClick={() => onResumeCreation(property.propertyId)}>{t('createProperty.recoveryAction')}</Button>}
    </Card>)}

    {allGroups.length > 0 && <div className="portfolio-toolbar">
      <label className="portfolio-search"><span className="sr-only">{t('portfolio.search')}</span><Icon name="search" size={18} /><input value={query} onChange={event => setQuery(event.target.value)} placeholder={t('portfolio.searchPlaceholder')} aria-label={t('portfolio.search')} /></label>
      <label className="portfolio-filter"><span>{t('portfolio.filter')}</span><select aria-label={t('portfolio.filter')} data-testid="portfolio-filter" value={filter} onChange={event => setFilter(event.target.value as UsageFilter)}>
        {FILTERS.map(value => <option key={value} value={value}>{t(`portfolio.filter.${value}` as const)}</option>)}
      </select></label>
    </div>}

    {allGroups.length === 0 ? <Card className="empty-home-card portfolio-empty">
      <span className="empty-home-card__icon"><Icon name={role === 'landlord' ? 'building' : 'key'} size={28} /></span>
      <h2>{t(role === 'landlord' ? 'home.emptyTitle' : 'tenantHome.noMemberships')}</h2>
      <p>{t(role === 'landlord' ? 'home.emptyBody' : 'home.tenantEmpty')}</p>
      {role === 'landlord' && <ul className="portfolio-first-features">
        {([
          ['image', 'home.firstFeatureProfile'],
          ['wrench', 'home.firstFeatureMaintenance'],
          ['document', 'home.firstFeatureAssets'],
          ['users', 'home.firstFeatureTenants'],
        ] as const).map(([icon, key]) => <li key={key}><span className="portfolio-first-feature__icon"><Icon name={icon} size={17} /></span><span>{t(key)}</span></li>)}
      </ul>}
      {role === 'landlord' && onAdd && <Button icon="plus" onClick={onAdd}>{t('portfolio.addFirst')}</Button>}
    </Card> : filtered.length === 0 ? <StatePanel icon="search" title={t('portfolio.emptyFiltered')} body={t('portfolio.subtitle')} action={<Button variant="secondary" onClick={() => { setFilter('all'); setQuery(''); }}>{t('portfolio.clearFilters')}</Button>} /> : <div className="property-grid">
      {filtered.map(group => {
        const sourceGroup = allGroups.find(item => item.propertyId === group.propertyId) ?? group;
        const stateRows = sourceGroup.memberships.length > 0
          ? sourceGroup.memberships
          : sourceGroup.propertyMembership ? [sourceGroup.propertyMembership] : [];
        const states = new Set(stateRows.map(usageState));
        const primaryState = states.size === 1 ? [...states][0] : null;
        const primaryRow = group.propertyMembership ?? group.memberships[0];
        if (!primaryRow) return null;
        return <Card key={group.propertyId} className="property-card" data-property-id={group.propertyId}>
          <button type="button" className="property-card__main" onClick={() => onOpen(primaryRow)} aria-label={`${t('portfolio.open')}: ${group.propertyName}`} data-testid={`property-card-${group.propertyId}`}>
            <span className="property-card__cover"><Icon name={role === 'landlord' ? 'building' : 'home'} size={30} /><span>{group.propertyType ? t(group.propertyType === 'single_family' ? 'market.propertySingle' : group.propertyType === 'multi_family' ? 'market.propertyMulti' : group.propertyType === 'condo' ? 'market.propertyCondo' : group.propertyType === 'townhouse' ? 'market.propertyTownhouse' : group.propertyType === 'adu' ? 'market.propertyAdu' : 'market.propertyOther') : t('portfolio.properties')}</span></span>
            <span className="property-card__heading"><strong>{group.propertyName}</strong><small>{propertyLocation(sourceGroup) || t('portfolio.unitCount', { count: sourceGroup.memberships.length })}</small></span>
            <span className="property-card__status">{primaryState ? <UsageBadge state={primaryState} /> : <Badge tone="neutral">{t('portfolio.mixed')}</Badge>}</span>
          </button>
          <div className="property-card__units">
            {group.memberships.map(row => {
              const key = [row.role, row.property_id, row.unit_id, row.tenancy_id ?? '-'].join(':');
              const listing = row.unit_id
                ? listings.find(item => item.unit_id === row.unit_id) ?? latestListing.get(row.unit_id)
                : listings.find(item => item.property_id === row.property_id && item.unit_id === null);
              return <div className="property-unit-row" key={`${row.role}-${row.unit_id}-${row.tenancy_id ?? ''}`}>
                <button type="button" className="membership-card property-unit-button" data-testid={`membership-${row.role}`} data-unit-id={row.unit_id} aria-pressed={key === selectedKey} onClick={() => onSelectOnly(row)}>
                  <span className="unit-icon"><Icon name={role === 'landlord' ? 'home' : 'key'} size={19} /></span>
                  <span className="membership-card__copy"><strong>{row.unit_name ?? row.property_name}</strong><small><UsageBadge state={usageState(row)} />{role === 'landlord' && <span className="market-status-label">{listing ? t(listingStatusKey(listing.status)) : t('portfolio.marketNone')}</span>}</small></span>
                  <span className="membership-card__open">{(() => {
                    const unread = row.unit_id ? unreadByUnit[row.unit_id] ?? 0 : unreadByProperty[row.property_id] ?? 0;
                    return unread > 0 ? <span className="unread-badge" aria-label={t('messages.unread', { count: unread })}>{unread > 99 ? '99+' : unread}</span> : null;
                  })()}<Icon name="chevron" size={18} /></span>
                </button>
                <Button variant="ghost" className="property-unit-open" onClick={() => onOpen(row)}>{t('portfolio.open')}</Button>
              </div>;
            })}
          </div>
        </Card>;
      })}
    </div>}
    <div className="portfolio-footer-actions" data-testid="portfolio-footer">
      {onOpenInvitation && (role === 'tenant' || allGroups.length > 0) && <Button variant="ghost" onClick={onOpenInvitation}>{t('home.haveInvitationLink')}</Button>}
      {role === 'tenant' && onBrowseMarket && <Button variant="secondary" onClick={onBrowseMarket}>{t('nav.market')}</Button>}
      {role === 'tenant' && onOpenApplications && <Button variant="ghost" onClick={onOpenApplications}>{t('tenantHome.applications')}</Button>}
      {endedCount > 0 && onViewHistory && <Button variant="ghost" onClick={onViewHistory}>{t('tenantHome.endedTitle')} ({endedCount})</Button>}
    </div>
  </div>;
}
