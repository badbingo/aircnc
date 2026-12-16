import { useEffect, useState, type KeyboardEvent } from 'react';
import { Card } from '../../components/ui';
import { useI18n } from '../../lib/i18n';
import type { PropertyUnit } from '../../data/portfolio';
import { AssetsPanel } from './AssetsPanel';
import { PhotosPanel } from './PhotosPanel';
import { PrivateDetailsPanel } from './PrivateDetailsPanel';
import { translateProperty, type PropertyTranslator } from './propertyCopy';
import './properties.css';

export type PropertyV2Tab = 'photos' | 'assets' | 'private';

export type PropertyV2WorkspaceProps = {
  propertyId: string;
  unitId: string | null;
  units?: PropertyUnit[];
  propertyOverview?: boolean;
  /** Optional display-only unit name from the already-loaded landlord membership. */
  unitName?: string;
  initialTab?: PropertyV2Tab;
  onRequestTabChange?: (next: PropertyV2Tab, apply: () => void) => void;
  onDirtyChange?: (dirty: boolean) => void;
};

const TABS: PropertyV2Tab[] = ['photos', 'assets', 'private'];

export function PropertyV2Workspace({ propertyId, unitId, units, propertyOverview = false, unitName, initialTab = 'photos', onRequestTabChange, onDirtyChange }: PropertyV2WorkspaceProps) {
  const { language } = useI18n();
  const [tab, setTab] = useState<PropertyV2Tab>(initialTab);
  const t: PropertyTranslator = (key, variables) => translateProperty(language, key, variables);

  useEffect(() => { setTab(initialTab); }, [propertyId, unitId, initialTab]);

  function requestTab(next: PropertyV2Tab, focus = false) {
    const apply = () => {
      setTab(next);
      if (focus) document.getElementById(`pv2-tab-${next}`)?.focus();
    };
    if (next === tab) return;
    if (onRequestTabChange) onRequestTabChange(next, apply);
    else apply();
  }

  function onTabKeyDown(event: KeyboardEvent<HTMLButtonElement>, index: number) {
    let next: number | null = null;
    if (event.key === 'ArrowRight') next = (index + 1) % TABS.length;
    if (event.key === 'ArrowLeft') next = (index - 1 + TABS.length) % TABS.length;
    if (event.key === 'Home') next = 0;
    if (event.key === 'End') next = TABS.length - 1;
    if (next === null) return;
    event.preventDefault();
    requestTab(TABS[next], true);
  }

  return <Card className="pv2-workspace" data-testid="property-v2-workspace" data-property-id={propertyId} data-unit-id={unitId}>
    <header className="pv2-header">
      <div>
        <span className="eyebrow">{t('property.workspace.ownerOnly')}</span>
        <h2>{unitName ? `${unitName} · ${t('property.workspace.title')}` : t('property.workspace.title')}</h2>
        <p>{propertyOverview && unitId === null ? t('property.common.allUnitsHint') : t('property.workspace.subtitle')}</p>
      </div>
      <span className="pv2-owner-shield" aria-hidden="true">
        <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8"><rect x="5" y="10" width="14" height="11" rx="2" /><path d="M8 10V7a4 4 0 0 1 8 0v3" /></svg>
      </span>
    </header>

    <div className="pv2-tabs" role="tablist" aria-label={t('property.workspace.title')}>
      {TABS.map((value, index) => <button
        key={value}
        id={`pv2-tab-${value}`}
        type="button"
        role="tab"
        aria-selected={tab === value}
        aria-controls={`pv2-panel-${value}`}
        tabIndex={tab === value ? 0 : -1}
        className={tab === value ? 'is-active' : ''}
        onClick={() => requestTab(value)}
        onKeyDown={event => onTabKeyDown(event, index)}
      >{t(`property.tab.${value}`)}</button>)}
    </div>

    <div id={`pv2-panel-${tab}`} role="tabpanel" aria-labelledby={`pv2-tab-${tab}`} className="pv2-panel">
      {tab === 'photos' && <PhotosPanel key={`photos-${propertyId}-${unitId}`} propertyId={propertyId} unitId={unitId} t={t} />}
      {tab === 'assets' && <AssetsPanel key={`assets-${propertyId}-${unitId}-${propertyOverview ? 'all' : 'scope'}`} propertyId={propertyId} unitId={unitId} units={units} propertyOverview={propertyOverview} language={language} t={t} />}
      {tab === 'private' && <PrivateDetailsPanel key={`private-${propertyId}`} propertyId={propertyId} language={language} t={t} onDirtyChange={onDirtyChange} />}
    </div>
  </Card>;
}
