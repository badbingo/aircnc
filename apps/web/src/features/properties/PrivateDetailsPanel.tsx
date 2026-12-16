import { useEffect, useRef, useState, type FormEvent, type ReactNode } from 'react';
import { Button } from '../../components/ui';
import {
  deletePrivateDetails, emptyPrivateDetails, HOA_FREQUENCIES, loadPrivateDetails,
  OWNERSHIP_TYPES, parsePrivateDetailsDraft, privateDetailsDraft, savePrivateDetails,
  type FieldErrors, type PrivateDetailsDraft, type PropertyPrivateDetails,
} from '../../data/propertyV2';
import type { PropertyTranslator } from './propertyCopy';
import { FormNotice, SelectField, TextAreaField, TextField } from './PropertyFields';
import { useUnsavedChanges } from '../../lib/unsavedChanges';

type Props = {
  propertyId: string;
  language?: 'en' | 'zh-Hans';
  t: PropertyTranslator;
  onDirtyChange?: (dirty: boolean) => void;
};

type UpdateField = <K extends keyof PrivateDetailsDraft>(key: K, value: string) => void;

function PrivateGroup({ title, children }: { title: string; children: ReactNode }) {
  return <details className="pv2-private-group" open>
    <summary><span className="pv2-private-group__title">{title}</span></summary>
    <div className="pv2-grid pv2-grid--two pv2-private-group__body">{children}</div>
  </details>;
}

export function PrivateDetailsPanel({ propertyId, t, onDirtyChange }: Props) {
  const writeInFlight = useRef(false);
  const writeSequence = useRef(0);
  const loadSequence = useRef(0);
  const activePropertyId = useRef(propertyId);
  const [draft, setDraft] = useState<PrivateDetailsDraft>(emptyPrivateDetails);
  const [savedDraft, setSavedDraft] = useState<PrivateDetailsDraft>(emptyPrivateDetails);
  const [errors, setErrors] = useState<FieldErrors<PrivateDetailsDraft>>({});
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState(false);
  const [saving, setSaving] = useState(false);
  const [saveError, setSaveError] = useState(false);
  const [saved, setSaved] = useState(false);
  const [savedRecord, setSavedRecord] = useState<PropertyPrivateDetails | null>(null);
  const [deleting, setDeleting] = useState(false);
  const [deleteError, setDeleteError] = useState(false);
  const [deleted, setDeleted] = useState(false);
  const dirty = !loading && !loadError && JSON.stringify(draft) !== JSON.stringify(savedDraft);
  useUnsavedChanges(dirty && !saving && !deleting, onDirtyChange, false);

  async function load() {
    const sequence = ++loadSequence.current;
    const expectedPropertyId = propertyId;
    setLoading(true);
    setLoadError(false);
    try {
      const record = await loadPrivateDetails(expectedPropertyId);
      if (sequence !== loadSequence.current || activePropertyId.current !== expectedPropertyId) return;
      const initial = privateDetailsDraft(record);
      setSavedRecord(record);
      setDraft(initial);
      setSavedDraft(initial);
      setErrors({});
    } catch {
      if (sequence !== loadSequence.current || activePropertyId.current !== expectedPropertyId) return;
      setLoadError(true);
    } finally {
      if (sequence === loadSequence.current && activePropertyId.current === expectedPropertyId) setLoading(false);
    }
  }

  useEffect(() => {
    activePropertyId.current = propertyId;
    ++loadSequence.current;
    // A write belongs to the previous property. Its late response must not
    // release the new property's mutation lock or show success/failure here.
    ++writeSequence.current;
    writeInFlight.current = false;
    setSaving(false);
    setDeleting(false);
    setLoading(true);
    setLoadError(false);
    setSavedRecord(null);
    setDraft(emptyPrivateDetails());
    setSavedDraft(emptyPrivateDetails());
    setErrors({});
    setSaved(false);
    setSaveError(false);
    setDeleted(false);
    setDeleteError(false);
    void load();
    return () => {
      ++loadSequence.current;
      ++writeSequence.current;
      activePropertyId.current = '';
    };
    // load() captures the current propertyId and has no other dependencies.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [propertyId]);

  function update<K extends keyof PrivateDetailsDraft>(key: K, value: string) {
    setDraft(current => ({
      ...current,
      [key]: value,
      // Keep the legacy exact-date state in sync so clearing the single
      // acquisition-date control cannot resurrect the previous date.
      ...(key === 'purchase_year' ? { purchased_on: value } : {}),
    }));
    setErrors(current => ({ ...current, [key]: undefined, form: undefined }));
    setSaved(false);
    setSaveError(false);
    setDeleted(false);
    setDeleteError(false);
  }

  const updateField: UpdateField = update;

  async function submit(event: FormEvent) {
    event.preventDefault();
    if (writeInFlight.current || saving || deleting) return;
    const expectedPropertyId = propertyId;
    const sequence = loadSequence.current;
    const mutation = ++writeSequence.current;
    const parsed = parsePrivateDetailsDraft(expectedPropertyId, draft);
    if (!parsed.ok) {
      setErrors(parsed.errors);
      return;
    }
    writeInFlight.current = true;
    setSaving(true);
    setSaveError(false);
    setSaved(false);
    setDeleted(false);
    setDeleteError(false);
    try {
      const record = await savePrivateDetails(parsed.value, savedRecord?.id ?? null);
      if (activePropertyId.current !== expectedPropertyId || sequence !== loadSequence.current || mutation !== writeSequence.current) return;
      const savedValue = privateDetailsDraft(record);
      setSavedRecord(record);
      setDraft(savedValue);
      setSavedDraft(savedValue);
      setErrors({});
      setSaved(true);
    } catch {
      if (activePropertyId.current !== expectedPropertyId || sequence !== loadSequence.current || mutation !== writeSequence.current) return;
      setSaveError(true);
    } finally {
      if (mutation === writeSequence.current) {
        writeInFlight.current = false;
        setSaving(false);
      }
    }
  }

  async function removeRecord() {
    if (!savedRecord || writeInFlight.current) return;
    if (!window.confirm(`${t('property.private.deleteTitle')}\n\n${t('property.private.deleteMessage')}`)) return;
    const expectedPropertyId = propertyId;
    const sequence = loadSequence.current;
    const mutation = ++writeSequence.current;
    writeInFlight.current = true;
    setDeleting(true);
    setDeleteError(false);
    setDeleted(false);
    setSaveError(false);
    try {
      await deletePrivateDetails(savedRecord);
      if (activePropertyId.current !== expectedPropertyId || sequence !== loadSequence.current || mutation !== writeSequence.current) return;
      // The delete RPC clears known values while preserving the row for R7.
      // Replace local state directly: an extra read failure must not turn a
      // successful deletion into an error or restore stale visible values.
      ++loadSequence.current;
      const empty = emptyPrivateDetails();
      setLoadError(false);
      setSavedRecord(null);
      setDraft(empty);
      setSavedDraft(empty);
      setErrors({});
      setSaved(false);
      setDeleted(true);
      onDirtyChange?.(false);
    } catch {
      if (activePropertyId.current !== expectedPropertyId || sequence !== loadSequence.current || mutation !== writeSequence.current) return;
      setDeleteError(true);
    } finally {
      if (mutation === writeSequence.current) {
        writeInFlight.current = false;
        setDeleting(false);
      }
    }
  }

  if (loading) return <div className="pv2-state" role="status">{t('property.common.loading')}</div>;
  if (loadError) return <div className="pv2-state pv2-state--error" role="alert">
    <p>{t('property.common.loadError')}</p>
    <Button variant="secondary" onClick={() => void load()}>{t('property.common.retry')}</Button>
  </div>;

  return <form className="pv2-private-form" onSubmit={event => void submit(event)} noValidate>
    <div className="pv2-private-owner-notice">
      <span className="pv2-private-lock">{t('property.common.private')}</span>
      <p>{t('property.private.subtitle')}</p>
    </div>

    <div className="pv2-private-groups">
      <PrivateGroup title={t('property.private.sectionAcquisition')}>
        <TextField label={t('property.privatePurchaseYear')} inputMode="text" maxLength={10}
          placeholder="YYYY / YYYY-MM-DD" value={draft.purchase_year}
          hint={t('property.privatePurchaseDateHint')}
          error={errors.purchase_year || errors.purchased_on} t={t}
          onChange={event => updateField('purchase_year', event.target.value)} />
        <TextField label={t('property.private.purchasePrice')} inputMode="decimal" maxLength={15} value={draft.purchase_price}
          error={errors.purchase_price} t={t} onChange={event => updateField('purchase_price', event.target.value)} />
        <TextField label={t('property.private.currency')} maxLength={3} autoCapitalize="characters" value={draft.purchase_currency}
          error={errors.purchase_currency} t={t} onChange={event => updateField('purchase_currency', event.target.value.toUpperCase())} />
        <TextField label={t('property.private.yearBuilt')} inputMode="numeric" maxLength={4} value={draft.year_built}
          error={errors.year_built} t={t} onChange={event => updateField('year_built', event.target.value)} />
        <TextField label={t('property.private.renovatedYear')} inputMode="numeric" maxLength={4} value={draft.renovated_year}
          error={errors.renovated_year} t={t} onChange={event => updateField('renovated_year', event.target.value)} />
        <TextField label={t('property.private.lotArea')} inputMode="numeric" value={draft.lot_square_feet}
          error={errors.lot_square_feet} t={t} onChange={event => updateField('lot_square_feet', event.target.value)} />
      </PrivateGroup>

      <PrivateGroup title={t('property.private.sectionOwnership')}>
        <SelectField label={t('property.private.ownershipType')} value={draft.ownership_type}
          error={errors.ownership_type} t={t} onChange={event => updateField('ownership_type', event.target.value)}>
          <option value="">{t('property.common.notSet')}</option>
          {OWNERSHIP_TYPES.map(value => <option key={value} value={value}>{t(`property.private.ownership.${value}`)}</option>)}
        </SelectField>
        <TextField label={t('property.private.ownershipEntity')} maxLength={200} autoComplete="off" value={draft.ownership_entity}
          error={errors.ownership_entity} t={t} onChange={event => updateField('ownership_entity', event.target.value)} />
        <TextField label={t('property.private.parcelApn')} maxLength={80} autoComplete="off" value={draft.parcel_apn}
          error={errors.parcel_apn} t={t} onChange={event => updateField('parcel_apn', event.target.value)} />
      </PrivateGroup>

      <PrivateGroup title={t('property.private.sectionInsurance')}>
        <TextField label={t('property.private.insuranceProvider')} maxLength={160} autoComplete="off" value={draft.insurance_provider}
          error={errors.insurance_provider} t={t} onChange={event => updateField('insurance_provider', event.target.value)} />
        <TextField label={t('property.private.insurancePolicyNumber')} maxLength={120} autoComplete="off" value={draft.insurance_policy_number}
          error={errors.insurance_policy_number} t={t} onChange={event => updateField('insurance_policy_number', event.target.value)} />
        <TextField label={t('property.private.insuranceCoverageAmount')} inputMode="decimal" maxLength={15} value={draft.insurance_coverage_amount}
          error={errors.insurance_coverage_amount} t={t} onChange={event => updateField('insurance_coverage_amount', event.target.value)} />
        <TextField label={t('property.private.insuranceRenewsOn')} inputMode="text" maxLength={10}
          placeholder="YYYY / YYYY-MM-DD" value={draft.insurance_renews_on}
          hint={t('property.privatePurchaseDateHint')}
          error={errors.insurance_renews_on} t={t} onChange={event => updateField('insurance_renews_on', event.target.value)} />
        <div className="pv2-private-wide">
          <TextAreaField label={t('property.private.insuranceNote')} rows={3} maxLength={4_000} value={draft.insurance_note}
            hint={t('property.private.insuranceHelp')} error={errors.insurance_note} t={t}
            onChange={event => updateField('insurance_note', event.target.value)} />
        </div>
      </PrivateGroup>

      <PrivateGroup title={t('property.private.sectionTax')}>
        <TextField label={t('property.private.annualPropertyTax')} inputMode="decimal" maxLength={15} value={draft.annual_property_tax}
          error={errors.annual_property_tax} t={t} onChange={event => updateField('annual_property_tax', event.target.value)} />
        <div className="pv2-private-wide">
          <TextAreaField label={t('property.private.taxNote')} rows={3} maxLength={4_000} value={draft.tax_note}
            hint={t('property.private.taxHelp')} error={errors.tax_note} t={t}
            onChange={event => updateField('tax_note', event.target.value)} />
        </div>
      </PrivateGroup>

      <PrivateGroup title={t('property.private.sectionHoldingCosts')}>
        <TextField label={t('property.private.hoaName')} maxLength={160} autoComplete="off" value={draft.hoa_name}
          error={errors.hoa_name} t={t} onChange={event => updateField('hoa_name', event.target.value)} />
        <TextField label={t('property.private.hoaAmount')} inputMode="decimal" maxLength={15} value={draft.hoa_amount}
          error={errors.hoa_amount} t={t} onChange={event => updateField('hoa_amount', event.target.value)} />
        <SelectField label={t('property.private.hoaFrequency')} value={draft.hoa_frequency}
          error={errors.hoa_frequency} t={t} onChange={event => updateField('hoa_frequency', event.target.value)}>
          <option value="">{t('property.common.notSet')}</option>
          {HOA_FREQUENCIES.map(value => <option key={value} value={value}>{t(`property.private.frequency.${value}`)}</option>)}
        </SelectField>
        <TextField label={t('property.private.mortgageLender')} maxLength={160} autoComplete="off" value={draft.mortgage_lender}
          error={errors.mortgage_lender} t={t} onChange={event => updateField('mortgage_lender', event.target.value)} />
        <TextField label={t('property.private.mortgageMonthlyAmount')} inputMode="decimal" maxLength={15} value={draft.mortgage_monthly_amount}
          error={errors.mortgage_monthly_amount} t={t} onChange={event => updateField('mortgage_monthly_amount', event.target.value)} />
      </PrivateGroup>

      <PrivateGroup title={t('property.private.sectionPrivateNotes')}>
        <div className="pv2-private-wide">
          <TextAreaField label={t('property.private.privateNote')} rows={5} maxLength={8_000} value={draft.private_note}
            hint={t('property.private.noteHelp')} error={errors.private_note} t={t}
            onChange={event => updateField('private_note', event.target.value)} />
        </div>
      </PrivateGroup>
    </div>

    {errors.form === 'privateEmpty' && <FormNotice tone="error">{t('property.error.privateEmpty')}</FormNotice>}
    {saveError && <FormNotice tone="error">{t('property.common.actionError')}</FormNotice>}
    {deleteError && <FormNotice tone="error">{t('property.private.deleteError')}</FormNotice>}
    {saved && <FormNotice tone="success">{t('property.private.saved')}</FormNotice>}
    {deleted && <FormNotice tone="success">{t('property.private.deleted')}</FormNotice>}
    <div className="pv2-form-actions">
      <Button type="submit" disabled={saving || deleting}>{saving ? t('property.common.saving') : t('property.common.save')}</Button>
      {savedRecord && <Button type="button" variant="ghost" className="house-delete-button"
        disabled={saving || deleting} onClick={() => void removeRecord()}>
        {deleting ? t('property.common.deleting') : t('property.private.delete')}
      </Button>}
    </div>
  </form>;
}
