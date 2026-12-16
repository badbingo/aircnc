import { useEffect, useMemo, useState } from 'react';
import { Badge, Button } from '../../components/ui';
import {
  ASSET_CATEGORIES, assetDraft, createAsset, dialHref, filterAssets, formatAssetPrice,
  listAssets, parseAssetDraft, safeHttpUrl, setAssetArchived, updateAsset, warrantyState,
  emptyAssetDraft,
  type AssetCategory, type AssetDraft, type PropertyAsset,
} from '../../data/propertyV2';
import type { PropertyUnit } from '../../data/portfolio';
import type { PropertyCopyKey, PropertyTranslator } from './propertyCopy';
import { AssetDocuments } from './AssetDocuments';
import { AssetForm } from './AssetForm';
import { FormNotice, SelectField, TextField } from './PropertyFields';

type Props = {
  propertyId: string;
  unitId: string | null;
  units?: PropertyUnit[];
  /** Property overview: NULL selection means explicit all-unit collection. */
  propertyOverview?: boolean;
  language: 'en' | 'zh-Hans';
  t: PropertyTranslator;
};

function assetTitle(asset: PropertyAsset): string {
  return [asset.brand, asset.model].filter(Boolean).join(' ') || 'Unnamed equipment';
}

const NO_UNITS: PropertyUnit[] = [];

export function AssetsPanel({ propertyId, unitId, units = NO_UNITS, propertyOverview = false, language, t }: Props) {
  const scopedUnits = useMemo(
    () => units.filter(unit => unit.property_id === propertyId),
    [units, propertyId],
  );
  const activeUnits = useMemo(() => scopedUnits.filter(unit => !unit.archived_at), [scopedUnits]);
  const unitIds = useMemo(() => new Set(scopedUnits.map(unit => unit.id)), [scopedUnits]);
  const [assets, setAssets] = useState<PropertyAsset[]>([]);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState(false);
  const [query, setQuery] = useState('');
  const [category, setCategory] = useState<AssetCategory | 'all'>('all');
  const [showArchived, setShowArchived] = useState(false);
  const [editing, setEditing] = useState<PropertyAsset | 'new' | null>(null);
  const [draft, setDraft] = useState<AssetDraft>(emptyAssetDraft);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [actionError, setActionError] = useState(false);
  const [notice, setNotice] = useState('');
  const [documentsFor, setDocumentsFor] = useState<string | null>(null);
  const [editorUnitId, setEditorUnitId] = useState<string | null>(unitId);

  async function load() {
    setLoading(true);
    setLoadError(false);
    try {
      setAssets(await listAssets(propertyId, unitId, propertyOverview));
    } catch {
      setLoadError(true);
    } finally {
      setLoading(false);
    }
  }

  useEffect(() => { void load(); }, [propertyId, unitId, propertyOverview]);

  const visible = useMemo(() => filterAssets(assets, query, category, showArchived), [assets, query, category, showArchived]);

  function beginNew() {
    setEditing('new');
    setEditorUnitId(unitId);
    setDraft(emptyAssetDraft());
    setNotice('');
    setActionError(false);
  }

  function beginEdit(asset: PropertyAsset) {
    setEditing(asset);
    setEditorUnitId(asset.unit_id);
    setDraft(assetDraft(asset));
    setNotice('');
    setActionError(false);
  }

  async function persist(nextDraft: AssetDraft): Promise<PropertyAsset> {
    const targetUnitId = editorUnitId;
    if (targetUnitId !== null && !unitIds.has(targetUnitId)) throw new Error('property_scope_mismatch');
    const parsed = parseAssetDraft(propertyId, targetUnitId, nextDraft);
    if (!parsed.ok) throw new Error('invalid_asset_input');
    if (editing && editing !== 'new') return updateAsset(editing, parsed.value);
    return createAsset(parsed.value);
  }

  function saved(asset: PropertyAsset) {
    setAssets(current => {
      const exists = current.some(row => row.id === asset.id);
      return exists ? current.map(row => row.id === asset.id ? asset : row) : [asset, ...current];
    });
    setEditing(null);
    setNotice(t('property.asset.saved'));
    setActionError(false);
  }

  async function toggleArchived(asset: PropertyAsset) {
    setBusyId(asset.id);
    setActionError(false);
    setNotice('');
    try {
      const updated = await setAssetArchived(asset, !asset.archived_at);
      setAssets(current => current.map(row => row.id === asset.id ? updated : row));
      if (updated.archived_at) setShowArchived(true);
      setNotice(t(updated.archived_at ? 'property.asset.archived' : 'property.asset.restored'));
    } catch {
      setActionError(true);
    } finally {
      setBusyId(null);
    }
  }

  if (loading) return <div className="pv2-state" role="status">{t('property.common.loading')}</div>;
  if (loadError) return <div className="pv2-state pv2-state--error" role="alert">
    <p>{t('property.common.loadError')}</p>
    <Button variant="secondary" onClick={() => void load()}>{t('property.common.retry')}</Button>
  </div>;

  return <section className="pv2-assets" aria-label={t('property.asset.title')}>
    <div className="pv2-toolbar">
      <TextField label={t('property.common.searchLabel')} placeholder={t('property.common.search')} value={query}
        t={t} onChange={event => setQuery(event.target.value)} />
      <SelectField label={t('property.common.categoryFilter')} value={category} t={t}
        onChange={event => setCategory(event.target.value as AssetCategory | 'all')}>
        <option value="all">{t('property.common.allCategories')}</option>
        {ASSET_CATEGORIES.map(value => <option key={value} value={value}>{t(`property.category.${value}` as PropertyCopyKey)}</option>)}
      </SelectField>
      <label className="pv2-check pv2-toolbar__archive">
        <input type="checkbox" checked={showArchived} onChange={event => setShowArchived(event.target.checked)} />
        <span>{t('property.common.showArchived')}</span>
      </label>
      <Button type="button" icon="plus" onClick={beginNew} disabled={editing !== null}>{t('property.asset.add')}</Button>
    </div>

    {actionError && <FormNotice tone="error">{t('property.common.actionError')}</FormNotice>}
    {notice && <FormNotice tone="success">{notice}</FormNotice>}

    {editing && <section className="pv2-editor" aria-label={t(editing === 'new' ? 'property.asset.newTitle' : 'property.asset.editTitle')}>
      <div className="pv2-section-heading">
        <h3>{t(editing === 'new' ? 'property.asset.newTitle' : 'property.asset.editTitle')}</h3>
        <Button type="button" variant="ghost" onClick={() => setEditing(null)} aria-label={t('property.common.close')}>{t('property.common.close')}</Button>
      </div>
      <AssetForm propertyId={propertyId} unitId={editorUnitId} units={activeUnits}
        showUnitPicker={activeUnits.length > 0}
        onUnitChange={setEditorUnitId} initial={editing === 'new' ? null : editing}
        draft={draft} onDraftChange={setDraft} onCancel={() => setEditing(null)} onSaved={saved}
        saveAsset={persist} t={t} />
    </section>}

    {visible.length === 0 ? <div className="pv2-empty">
      <h3>{assets.length === 0 ? t('property.asset.empty') : t('property.asset.noResults')}</h3>
    </div> : <div className="pv2-asset-list">
      {visible.map(asset => {
        const title = assetTitle(asset);
        const warranty = warrantyState(asset);
        const website = safeHttpUrl(asset.support_website) ?? safeHttpUrl(asset.supplier_website);
        const phone = dialHref(asset.support_phone) ?? dialHref(asset.supplier_phone);
        const warrantyCopy = warranty === 'expired' && asset.warranty_ends_on
          ? t('property.asset.warrantyEndedOn', { date: asset.warranty_ends_on })
          : warranty === 'active' && asset.warranty_ends_on
            ? t('property.asset.warrantyEndsOn', { date: asset.warranty_ends_on })
            : warranty === 'uncertain'
              ? t('property.asset.warrantyUncertain')
              : t(`property.asset.warranty${warranty === 'none' ? 'None' : warranty === 'active' ? 'Active' : warranty === 'upcoming' ? 'Upcoming' : warranty === 'expired' ? 'Expired' : 'OpenEnded'}` as PropertyCopyKey);
        const documentsOpen = documentsFor === asset.id;
        const documentPanelId = `pv2-documents-${asset.id}`;
        return <article key={asset.id} className={`pv2-asset-card ${asset.archived_at ? 'is-archived' : ''}`} data-testid={`asset-${asset.id}`}>
          <header className="pv2-asset-card__header">
            <div>
              <div className="pv2-badges">
                <Badge tone="info">{t(`property.category.${asset.category}` as PropertyCopyKey)}</Badge>
                <Badge tone={asset.archived_at ? 'neutral' : 'success'}>{t(asset.archived_at ? 'property.common.archived' : 'property.common.active')}</Badge>
                <Badge tone="info">{asset.unit_id === null
                  ? t('property.common.publicScope')
                  : scopedUnits.find(unit => unit.id === asset.unit_id)?.name ?? t('property.common.unit')}</Badge>
                {!asset.model && <Badge tone="warning">{t('property.asset.missingModel')}</Badge>}
              </div>
              <h3>{title}</h3>
              <p className="pv2-asset-serial">{t('property.asset.serialLabel')}: <span>{asset.serial_number || '—'}</span></p>
            </div>
            <div className="pv2-card-actions">
              <Button type="button" variant="secondary" onClick={() => beginEdit(asset)} aria-label={`${t('property.common.edit')}: ${title}`}>{t('property.common.edit')}</Button>
              <Button type="button" variant="ghost" disabled={busyId === asset.id} onClick={() => void toggleArchived(asset)}
                aria-label={`${t(asset.archived_at ? 'property.common.restore' : 'property.common.archive')}: ${title}`}>
                {t(asset.archived_at ? 'property.common.restore' : 'property.common.archive')}
              </Button>
            </div>
          </header>

          <dl className="pv2-asset-facts">
            <div><dt>{t('property.asset.price')}</dt><dd>{formatAssetPrice(asset, language) ?? '—'}</dd></div>
            <div><dt>{t('property.asset.purchasedOn')}</dt><dd>{asset.purchased_on || asset.purchased_year || '—'}</dd></div>
            <div><dt>{t('property.asset.installedOn')}</dt><dd>{asset.installed_on || asset.installed_year || '—'}</dd></div>
            <div><dt>{t('property.asset.warranty')}</dt><dd className={`pv2-warranty pv2-warranty--${warranty}`}>{warrantyCopy}</dd></div>
          </dl>
          {asset.notes && <p className="pv2-asset-notes">{asset.notes}</p>}

          <div className="pv2-contact-row">
            <span className="pv2-private-lock">{t('property.common.private')}</span>
            {phone && <a className="pv2-link" href={phone} aria-label={`${t('property.common.call')}: ${title}`}>{t('property.common.call')}</a>}
            {website && <a className="pv2-link" href={website} target="_blank" rel="noopener noreferrer"
              aria-label={`${t('property.common.viewWebsite')}: ${title}`}>{t('property.common.viewWebsite')}</a>}
            <Button type="button" variant="ghost" aria-expanded={documentsOpen} aria-controls={documentPanelId}
              onClick={() => setDocumentsFor(documentsOpen ? null : asset.id)}>
              {t('property.asset.documents')}
            </Button>
          </div>
          {documentsOpen && <div id={documentPanelId}>
            <AssetDocuments key={asset.id} asset={asset} t={t} />
          </div>}
        </article>;
      })}
    </div>}
  </section>;
}
