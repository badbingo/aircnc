import { useEffect, useRef, useState, type FormEvent } from 'react';
import type { Session } from '@supabase/supabase-js';
import { Button, Card, Field } from '../../components/ui';
import { useI18n } from '../../lib/i18n';
import { createPropertyWithUnit, getOwnedProperty, normalizeRentalIntent, PropertyUnitCreationError, type IncompleteProperty, type PropertyLayoutMode, type PropertyType, type RentalIntent, type StoredRentalIntent } from '../../data/portfolio';
import { createUuid, isUuid } from '../../data/propertyScope';
import type { UnitUsageMode } from '../../domain/auth';

const TYPES: PropertyType[] = ['single_family', 'multi_family', 'condo', 'townhouse', 'adu', 'other'];

export type CreationDraft = { propertyId?: string; unitOperationId?: string; name?: string; propertyType?: PropertyType; city?: string; state?: string; country?: string; unitName?: string; usageMode?: UnitUsageMode; rentalIntent?: StoredRentalIntent; layoutMode?: PropertyLayoutMode };

export function creationDraftKey(userId: string) { return `aircnc.property-creation.${userId}`; }

export function readCreationDraft(userId: string): CreationDraft {
  try {
    const raw = sessionStorage.getItem(creationDraftKey(userId));
    if (!raw) return {};
    const value = JSON.parse(raw) as CreationDraft;
    return value && typeof value === 'object' ? value : {};
  } catch { return {}; }
}

export function CreatePropertyView({ session, onBack, onCreated, onDirtyChange, onBusyChange, recoveryProperty }: {
  session: Session;
  onBack: () => void;
  onCreated: (propertyId: string, unitId: string | null) => void | Promise<void>;
  onDirtyChange?: (dirty: boolean, partial?: boolean) => void;
  onBusyChange?: (busy: boolean) => void;
  recoveryProperty?: IncompleteProperty | null;
}) {
  const { t } = useI18n();
  const [initialDraft] = useState<CreationDraft>(() => {
    const stored = readCreationDraft(session.user.id);
    // A server card for another property must not inherit an unrelated local
    // operation id. Same-property resumes reuse it to resolve unknown results.
    if (recoveryProperty && stored.propertyId !== recoveryProperty.propertyId) {
      return {
        propertyId: recoveryProperty.propertyId,
        name: recoveryProperty.name,
        propertyType: recoveryProperty.propertyType,
        city: recoveryProperty.city,
        state: recoveryProperty.state,
        country: recoveryProperty.country,
        rentalIntent: recoveryProperty.rentalIntent ?? undefined,
        layoutMode: recoveryProperty.layoutMode ?? undefined,
      };
    }
    return stored;
  });
  const [name, setName] = useState(initialDraft.name ?? '');
  const [propertyType, setPropertyType] = useState<PropertyType>(initialDraft.propertyType ?? 'single_family');
  const [city, setCity] = useState(initialDraft.city ?? '');
  const [state, setState] = useState(initialDraft.state ?? '');
  const [country, setCountry] = useState(initialDraft.country ?? 'US');
  const [unitName, setUnitName] = useState(initialDraft.unitName ?? '');
  const [usageMode, setUsageMode] = useState<UnitUsageMode>(initialDraft.usageMode ?? 'unknown');
  const [layoutMode, setLayoutMode] = useState<PropertyLayoutMode>(() =>
    initialDraft.layoutMode ?? (initialDraft.rentalIntent === 'multi_unit' ? 'multi_unit' : 'whole_home'));
  // A missing value can only come from an older draft/server row. New forms
  // and retries always have an explicit intent; NULL legacy rows remain NULL
  // until the owner deliberately saves a selection in property settings.
  const [rentalIntent, setRentalIntent] = useState<StoredRentalIntent>(() => {
    const storedIntent = normalizeRentalIntent(initialDraft.rentalIntent);
    if (storedIntent) return storedIntent;
    return initialDraft.propertyId ? null : 'undecided';
  });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<'required' | 'server' | 'recovery' | null>(null);
  const [checkingRecovery, setCheckingRecovery] = useState(Boolean(initialDraft.propertyId && !recoveryProperty));
  const submitted = useRef(false);
  const mounted = useRef(true);
  const draftKey = creationDraftKey(session.user.id);
  const [createdPropertyId, setCreatedPropertyId] = useState<string | null>(initialDraft.propertyId ?? null);
  const [unitOperationId] = useState<string>(() =>
    initialDraft.unitOperationId && isUuid(initialDraft.unitOperationId) ? initialDraft.unitOperationId : createUuid());
  const unitRetry = Boolean(createdPropertyId) && layoutMode === 'multi_unit';
  const dirty = Boolean(name || city || state || (layoutMode === 'multi_unit' && unitName) || createdPropertyId)
    || propertyType !== 'single_family' || country !== 'US' || usageMode !== 'unknown'
    || rentalIntent !== 'undecided' || layoutMode !== 'whole_home';
  useEffect(() => { onDirtyChange?.(dirty, unitRetry); }, [dirty, unitRetry, onDirtyChange]);
  useEffect(() => { onBusyChange?.(busy); return () => onBusyChange?.(false); }, [busy, onBusyChange]);
  useEffect(() => {
    // Do not overwrite an existing partial-property recovery record with the
    // blank initial state of a separate add-property flow.
    if (!createdPropertyId && !name && !city && !state && !unitName
      && propertyType === 'single_family' && country === 'US' && usageMode === 'unknown'
      && rentalIntent === 'undecided' && layoutMode === 'whole_home') return;
    try {
      const draft: CreationDraft = { propertyId: createdPropertyId ?? undefined, unitOperationId, name, propertyType, city, state, country, unitName, usageMode, rentalIntent, layoutMode };
      sessionStorage.setItem(draftKey, JSON.stringify(draft));
    } catch { /* Storage may be unavailable; in-memory retry still works. */ }
  }, [draftKey, createdPropertyId, unitOperationId, name, propertyType, city, state, country, unitName, usageMode, rentalIntent, layoutMode]);
  useEffect(() => {
    // StrictMode replays setup → cleanup → setup in development. A cleanup
    // must not leave a remounted instance permanently marked as unmounted.
    mounted.current = true;
    return () => { mounted.current = false; onDirtyChange?.(false); };
  }, [onDirtyChange]);
  useEffect(() => {
    if (!recoveryProperty) return;
    setCreatedPropertyId(recoveryProperty.propertyId);
    setName(recoveryProperty.name);
    setPropertyType(recoveryProperty.propertyType);
    setCity(recoveryProperty.city);
    setState(recoveryProperty.state);
    setCountry(recoveryProperty.country);
    if (recoveryProperty.rentalIntent !== undefined) setRentalIntent(recoveryProperty.rentalIntent);
    if (recoveryProperty.layoutMode) setLayoutMode(recoveryProperty.layoutMode);
    setCheckingRecovery(false);
  }, [recoveryProperty]);
  useEffect(() => {
    if (!checkingRecovery || !initialDraft.propertyId) return;
    let active = true;
    getOwnedProperty(initialDraft.propertyId, session.user.id)
      .then(property => {
        if (!active) return;
        if (!property) { setError('recovery'); return; }
        setName(property.name);
        setPropertyType(property.propertyType);
        setCity(property.city);
        setState(property.state);
        setCountry(property.country);
        if (property.rentalIntent !== undefined) setRentalIntent(property.rentalIntent);
        // Only a verified multi_unit server row can retain a partial-unit
        // retry. Legacy/NULL rows must not be turned into fake Unit creation.
        if (property.layoutMode === 'multi_unit') setLayoutMode('multi_unit');
        else if (property.layoutMode === 'whole_home') setLayoutMode('whole_home');
        else setError('recovery');
      })
      .catch(() => { if (active) setError('recovery'); })
      .finally(() => { if (active) setCheckingRecovery(false); });
    return () => { active = false; };
  }, [checkingRecovery, initialDraft.propertyId, session.user.id]);
  function clearStoredDraft() {
    try { sessionStorage.removeItem(draftKey); } catch { /* no-op */ }
  }
  async function submit(event: FormEvent) {
    event.preventDefault();
    if (submitted.current || busy || checkingRecovery || error === 'recovery') return;
    if (!name.trim() || (layoutMode === 'multi_unit' && !unitName.trim())) { setError('required'); return; }
    submitted.current = true;
    setBusy(true);
    setError(null);
    try {
      const input = {
        name, propertyType, city, state, country,
        ...(layoutMode === 'multi_unit' ? { unitName: unitName.trim() } : {}),
        usageMode, rentalIntent: rentalIntent ?? 'undecided', layoutMode,
      };
      const persistPropertyReady = (propertyId: string) => {
        setCreatedPropertyId(propertyId);
        try {
          const draft: CreationDraft = { propertyId, unitOperationId, name, propertyType, city, state, country, unitName, usageMode, rentalIntent, layoutMode };
          sessionStorage.setItem(draftKey, JSON.stringify(draft));
        } catch { /* React state and the current submit closure still retain it. */ }
      };
      const created = await createPropertyWithUnit(
        session.user.id,
        input,
        createdPropertyId ?? undefined,
        unitOperationId,
        persistPropertyReady,
      );
      if (!mounted.current) return;
      clearStoredDraft();
      await onCreated(created.propertyId, created.unitId);
    } catch (cause) {
      if (!mounted.current) return;
      // A property may already exist. Retry only its missing unit instead of
      // inserting a second property when the first unit request fails.
      const partial = cause as Partial<PropertyUnitCreationError> | null;
      if (partial?.name === 'PropertyUnitCreationError' && typeof partial.propertyId === 'string' && partial.propertyId) {
        setCreatedPropertyId(partial.propertyId);
      }
      submitted.current = false;
      setError('server');
    } finally {
      if (mounted.current) setBusy(false);
    }
  }

  return <div className="create-property-page">
    <Button variant="ghost" onClick={onBack} disabled={busy}>{t('propertyHub.back')}</Button>
    <header className="page-heading"><h1>{t('createProperty.title')}</h1><p>{t('createProperty.subtitle')}</p></header>
    <Card className="create-property-card">
      <form onSubmit={submit}>
        {unitRetry && <p className="form-notice" role="status">{t('createProperty.unitRetryLocked')}</p>}
        <Field label={t('createProperty.name')} value={name} maxLength={120} required disabled={unitRetry} placeholder={t('createProperty.namePlaceholder')} onChange={event => setName(event.target.value)} autoComplete="off" />
        <label className="form-field"><span>{t('createProperty.type')}</span><select value={propertyType} disabled={unitRetry} onChange={event => setPropertyType(event.target.value as PropertyType)}>
          {TYPES.map(type => <option key={type} value={type}>{t(type === 'single_family' ? 'market.propertySingle' : type === 'multi_family' ? 'market.propertyMulti' : type === 'condo' ? 'market.propertyCondo' : type === 'townhouse' ? 'market.propertyTownhouse' : type === 'adu' ? 'market.propertyAdu' : 'market.propertyOther')}</option>)}
        </select></label>
        <div className="form-grid-two">
          <Field label={t('createProperty.city')} value={city} maxLength={100} disabled={unitRetry} onChange={event => setCity(event.target.value)} autoComplete="address-level2" />
          <Field label={t('createProperty.state')} value={state} maxLength={60} disabled={unitRetry} onChange={event => setState(event.target.value)} autoComplete="address-level1" />
        </div>
        <Field label={t('createProperty.country')} value={country} maxLength={2} pattern="[A-Za-z]{2}" disabled={unitRetry} onChange={event => setCountry(event.target.value.toUpperCase())} autoComplete="country" />
        <fieldset className="form-field">
          <legend>{t('property.layoutStructureTitle')}</legend>
          <label><input type="radio" name="layoutMode" value="whole_home" checked={layoutMode === 'whole_home'} disabled={Boolean(createdPropertyId)} onChange={() => {
            setLayoutMode('whole_home');
            if (rentalIntent === 'multi_unit') setRentalIntent('whole_home');
          }} /> {t('property.layoutWholeHomeBadge')}</label>
          <label><input type="radio" name="layoutMode" value="multi_unit" checked={layoutMode === 'multi_unit'} disabled={Boolean(createdPropertyId)} onChange={() => {
            setLayoutMode('multi_unit');
            if (rentalIntent === 'whole_home') setRentalIntent('multi_unit');
          }} /> {t('property.layoutMultiUnitBadge')}</label>
          <small className="field__help">{t('property.layoutStructureHelp')}</small>
        </fieldset>
        {layoutMode === 'multi_unit' && <>
          <Field label={t('createProperty.unitName')} value={unitName} maxLength={120} required placeholder={t('createProperty.unitPlaceholder')} help={t('createProperty.unitHelp')} onChange={event => setUnitName(event.target.value)} />
          <label className="form-field"><span>{t('createProperty.usageMode')}</span><select value={usageMode} onChange={event => setUsageMode(event.target.value as UnitUsageMode)}>
            {(['unknown', 'rented', 'rental_ready', 'owner_occupied', 'unavailable'] as const).map(mode => <option key={mode} value={mode}>{t(`portfolio.filter.${mode === 'rented' ? 'occupied' : mode}`)}</option>)}
          </select></label>
        </>}
        <label className="form-field"><span>{t('createProperty.rentalIntent')}</span><select value={rentalIntent ?? ''} disabled={unitRetry} onChange={event => {
          const intent = event.target.value as RentalIntent;
          setRentalIntent(intent);
          if (intent === 'multi_unit') setLayoutMode('multi_unit');
          if (intent === 'whole_home') setLayoutMode('whole_home');
        }}>
          {rentalIntent === null && <option value="" disabled>{t('createProperty.rentalIntentLegacy')}</option>}
          {(['undecided', 'whole_home', 'multi_unit', 'not_renting'] as const).map(intent => <option key={intent} value={intent}>{t(`createProperty.rentalIntent.${intent}`)}</option>)}
        </select><small className="field__help">{t('createProperty.rentalIntentHelp')}</small></label>
        {error && <div className="form-error" role="alert">{t(error === 'required' ? 'createProperty.required' : error === 'recovery' ? 'createProperty.recoveryError' : 'createProperty.error')}</div>}
        <div className="form-actions"><Button type="button" variant="secondary" onClick={onBack} disabled={busy}>{t('common.cancel')}</Button><Button type="submit" disabled={busy || checkingRecovery || error === 'recovery'}>{busy ? t('createProperty.creating') : checkingRecovery ? t('createProperty.checkingRecovery') : layoutMode === 'multi_unit' ? t('createProperty.submit') : t('property.createProperty')}</Button></div>
      </form>
    </Card>
  </div>;
}
