import { useCallback, useEffect, useRef, useState, type FormEvent } from 'react';
import { Button, Card, Field } from '../../components/ui';
import { useI18n } from '../../lib/i18n';
import {
  deletePropertySafely, deleteUnitSafely, getPropertyRentalIntent, listPropertyUnits,
  updatePropertyDetails, updateUnitUsageMode, type PropertyUnit, type StoredRentalIntent,
} from '../../data/portfolio';
import type { Membership, UnitUsageMode } from '../../domain/auth';
import { safeDeleteBlockMessage } from './deleteFeedback';
import { translateProperty, type PropertyTranslator } from './propertyCopy';

type Props = {
  membership: Membership;
  onSaved?: () => void;
  onPropertyDeleted?: (propertyId: string) => void;
  onUnitDeleted?: (unitId: string, wasCurrent: boolean) => void;
  onDirtyChange?: (dirty: boolean) => void;
};

export function HouseSettingsPanel({ membership, onSaved, onPropertyDeleted, onUnitDeleted, onDirtyChange }: Props) {
  const { t, language } = useI18n();
  const tp: PropertyTranslator = (key, variables) => translateProperty(language, key, variables);
  const [name, setName] = useState(membership.property_name);
  const [city, setCity] = useState(membership.city ?? '');
  const [state, setState] = useState(membership.state ?? '');
  const [usage, setUsage] = useState<UnitUsageMode>(membership.usage_mode ?? 'unknown');
  const [rentalIntent, setRentalIntent] = useState<StoredRentalIntent>(null);
  const [savedRentalIntent, setSavedRentalIntent] = useState<StoredRentalIntent>(null);
  const [busy, setBusy] = useState(false);
  const [saved, setSaved] = useState(false);
  const [error, setError] = useState(false);

  const [units, setUnits] = useState<PropertyUnit[]>([]);
  const [unitsLoading, setUnitsLoading] = useState(true);
  const [unitsError, setUnitsError] = useState(false);
  const [unitsReloadKey, setUnitsReloadKey] = useState(0);
  const [deletingUnitId, setDeletingUnitId] = useState<string | null>(null);
  const [propertyDeleting, setPropertyDeleting] = useState(false);
  const [unitDeleteError, setUnitDeleteError] = useState<string | null>(null);
  const [propertyDeleteError, setPropertyDeleteError] = useState<string | null>(null);
  const [unitDeleted, setUnitDeleted] = useState(false);
  const mutationInFlight = useRef(false);

  const propertyId = membership.property_id;
  const dirty = name !== membership.property_name
    || city !== (membership.city ?? '')
    || state !== (membership.state ?? '')
    || usage !== (membership.usage_mode ?? 'unknown')
    || rentalIntent !== savedRentalIntent;
  useEffect(() => { onDirtyChange?.(dirty); }, [dirty, onDirtyChange]);
  useEffect(() => () => onDirtyChange?.(false), [onDirtyChange]);

  const loadUnits = useCallback(async () => {
    setUnitsLoading(true);
    setUnitsError(false);
    try {
      setUnits(await listPropertyUnits(propertyId));
    } catch {
      setUnitsError(true);
    } finally {
      setUnitsLoading(false);
    }
  }, [propertyId]);

  useEffect(() => { void loadUnits(); }, [loadUnits, unitsReloadKey]);

  useEffect(() => {
    let active = true;
    setRentalIntent(null);
    setSavedRentalIntent(null);
    getPropertyRentalIntent(propertyId)
      .then(intent => {
        if (!active) return;
        setRentalIntent(intent);
        setSavedRentalIntent(intent);
      })
      // Optional settings enhancement: the existing name/use form remains
      // usable if this read fails, and no intent is written in that case.
      .catch(() => { if (active) setRentalIntent(null); });
    return () => { active = false; };
  }, [propertyId]);

  async function submit(event: FormEvent) {
    event.preventDefault();
    if (mutationInFlight.current || !name.trim()) return;
    mutationInFlight.current = true;
    setBusy(true);
    setSaved(false);
    setError(false);
    try {
      await updatePropertyDetails(propertyId, {
        name,
        city,
        state,
        ...(rentalIntent ? { rentalIntent } : {}),
      });
      // A property-row membership has unit_id=null. Property details are
      // saved above; usage_mode belongs to a real unit only.
      if (membership.unit_id) await updateUnitUsageMode(membership.unit_id, usage);
      setSavedRentalIntent(rentalIntent);
      onDirtyChange?.(false);
      setSaved(true);
      onSaved?.();
    } catch { setError(true); } finally {
      mutationInFlight.current = false;
      setBusy(false);
    }
  }

  async function removeProperty() {
    if (mutationInFlight.current || busy) return;
    if (!window.confirm(`${tp('property.delete.propertyTitle')}\n\n${tp('property.delete.propertyMessage')}`)) return;
    mutationInFlight.current = true;
    setPropertyDeleting(true);
    setPropertyDeleteError(null);
    try {
      const result = await deletePropertySafely(propertyId);
      if (!result.deleted) {
        setPropertyDeleteError(result.reason === 'last_unit'
          ? tp('property.delete.blockedUnknown')
          : safeDeleteBlockMessage(result, tp));
        return;
      }
      onDirtyChange?.(false);
      onPropertyDeleted?.(propertyId);
    } catch {
      setPropertyDeleteError(tp('property.delete.error'));
    } finally {
      mutationInFlight.current = false;
      setPropertyDeleting(false);
    }
  }

  async function removeUnit(unit: PropertyUnit) {
    if (mutationInFlight.current || busy) return;
    if (!window.confirm(`${tp('property.delete.unitTitle', { name: unit.name })}\n\n${tp('property.delete.unitMessage')}`)) return;
    mutationInFlight.current = true;
    setDeletingUnitId(unit.id);
    setUnitDeleteError(null);
    setUnitDeleted(false);
    try {
      const result = await deleteUnitSafely(unit.id, propertyId);
      if (!result.deleted) {
        setUnitDeleteError(result.reason === 'dependencies' && !result.dependencies.length
          ? tp('property.delete.blockedGeneric')
          : safeDeleteBlockMessage(result, tp));
        return;
      }
      setUnits(current => current.filter(row => row.id !== unit.id));
      setUnitDeleted(true);
      onUnitDeleted?.(unit.id, unit.id === membership.unit_id);
      void loadUnits();
    } catch {
      setUnitDeleteError(tp('property.delete.error'));
    } finally {
      mutationInFlight.current = false;
      setDeletingUnitId(null);
    }
  }

  return <div className="house-settings-grid">
    <Card className="house-settings-form">
      <h2>{t('propertyHub.details')}</h2>
      <p>{t('propertyHub.settingsBody')}</p>
      <form onSubmit={submit}>
        <Field label={t('createProperty.name')} value={name} maxLength={120} required onChange={event => setName(event.target.value)} />
        <div className="form-grid-two">
          <Field label={t('createProperty.city')} value={city} maxLength={100} onChange={event => setCity(event.target.value)} />
          <Field label={t('createProperty.state')} value={state} maxLength={60} onChange={event => setState(event.target.value)} />
        </div>
        {membership.unit_id && <label className="form-field"><span>{t('propertyHub.usageIntent')}</span><select value={usage} onChange={event => setUsage(event.target.value as UnitUsageMode)}>
          <option value="unknown">{t('portfolio.filter.unknown')}</option>
          <option value="rented">{t('portfolio.filter.occupied')}</option>
          <option value="rental_ready">{t('portfolio.filter.rental_ready')}</option>
          <option value="owner_occupied">{t('portfolio.filter.owner_occupied')}</option>
          <option value="unavailable">{t('portfolio.filter.unavailable')}</option>
        </select><small className="field__help">{t('propertyHub.usageHelp')}</small></label>}
        <label className="form-field"><span>{t('createProperty.rentalIntent')}</span><select value={rentalIntent ?? ''} onChange={event => setRentalIntent(event.target.value ? event.target.value as Exclude<StoredRentalIntent, null> : null)}>
          {rentalIntent === null && <option value="">{t('createProperty.rentalIntentLegacy')}</option>}
          {(['undecided', 'whole_home', 'multi_unit', 'not_renting'] as const).map(intent => <option key={intent} value={intent}>{t(`createProperty.rentalIntent.${intent}`)}</option>)}
        </select><small className="field__help">{t('createProperty.rentalIntentHelp')}</small></label>
        {saved && <p className="form-success" role="status">{t('propertyHub.settingsSaved')}</p>}
        {error && <p className="form-error" role="alert">{t('propertyHub.settingsError')}</p>}
        <Button type="submit" disabled={busy || propertyDeleting || deletingUnitId !== null}>{busy ? t('common.saving') : t('propertyHub.saveSettings')}</Button>
      </form>
    </Card>

    <Card className="house-units-card">
      <h2>{tp('property.delete.unitsTitle')}</h2>
      <p>{tp('property.delete.unitsBody')}</p>
      {unitsLoading ? <p className="pv2-hint" role="status">{tp('property.common.loading')}</p> : unitsError ? <div>
        <p className="form-error" role="alert">{tp('property.delete.unitsError')}</p>
        <Button type="button" variant="secondary" onClick={() => setUnitsReloadKey(key => key + 1)}>{tp('property.delete.retryUnits')}</Button>
      </div> : units.length === 0 ? <p className="pv2-empty-small">{tp('property.delete.unitsEmpty')}</p> : <ul className="house-unit-list">
        {units.map(unit => <li key={unit.id}>
          <span className="house-unit-list__name">
            <strong>{unit.name}</strong>
            <small>{unit.id === membership.unit_id ? tp('property.delete.unitCurrent') : unit.archived_at ? tp('property.delete.unitArchived') : tp('property.common.unit')}</small>
          </span>
          <Button type="button" variant="ghost" className="house-delete-button"
            aria-label={tp('property.delete.unitTitle', { name: unit.name }).replace(/\?$/, '')}
            disabled={propertyDeleting || deletingUnitId !== null || busy}
            onClick={() => void removeUnit(unit)}>
            {deletingUnitId === unit.id ? tp('property.common.deleting') : tp('property.common.delete')}
          </Button>
        </li>)}
      </ul>}
      {unitDeleted && <p className="form-success" role="status">{tp('property.delete.unitSuccess')}</p>}
      {unitDeleteError && <p className="form-error" role="alert">{unitDeleteError}</p>}
    </Card>

    <Card className="house-danger-zone">
      <h2>{tp('property.delete.propertyTitle')}</h2>
      <p>{tp('property.delete.propertyMessage')}</p>
      {propertyDeleteError && <p className="form-error" role="alert">{propertyDeleteError}</p>}
      <Button type="button" variant="secondary" className="house-delete-button"
        disabled={propertyDeleting || deletingUnitId !== null || busy} onClick={() => void removeProperty()}>
        {propertyDeleting ? tp('property.common.deleting') : tp('property.delete.propertyConfirm')}
      </Button>
    </Card>
  </div>;
}
