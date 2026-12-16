import { useState, type FormEvent } from 'react';
import { Button } from '../../components/ui';
import {
  ASSET_CATEGORIES, assetDraft, parseAssetDraft, type AssetDraft, type FieldErrors, type PropertyAsset,
} from '../../data/propertyV2';
import type { PropertyUnit } from '../../data/portfolio';
import type { PropertyCopyKey, PropertyTranslator } from './propertyCopy';
import { FormNotice, SelectField, TextAreaField, TextField } from './PropertyFields';

type Props = {
  propertyId: string;
  unitId: string | null;
  units?: PropertyUnit[];
  showUnitPicker?: boolean;
  onUnitChange?: (unitId: string | null) => void;
  initial?: PropertyAsset | null;
  draft: AssetDraft;
  onDraftChange: (draft: AssetDraft) => void;
  onCancel: () => void;
  onSaved: (asset: PropertyAsset) => void;
  saveAsset: (draft: AssetDraft) => Promise<PropertyAsset>;
  t: PropertyTranslator;
};

export function AssetForm({ propertyId, unitId, units = [], showUnitPicker = false, onUnitChange, initial, draft, onDraftChange, onCancel, onSaved, saveAsset, t }: Props) {
  const [errors, setErrors] = useState<FieldErrors<AssetDraft>>({});
  const [saving, setSaving] = useState(false);
  const [saveError, setSaveError] = useState(false);

  function update<K extends keyof AssetDraft>(key: K, value: string) {
    onDraftChange({ ...draft, [key]: value });
    setErrors(current => ({ ...current, [key]: undefined }));
    setSaveError(false);
  }

  async function submit(event: FormEvent) {
    event.preventDefault();
    const parsed = parseAssetDraft(propertyId, unitId, draft);
    if (!parsed.ok) {
      setErrors(parsed.errors);
      return;
    }
    setSaving(true);
    setSaveError(false);
    try {
      const saved = await saveAsset(draft);
      setErrors({});
      onSaved(saved);
    } catch {
      setSaveError(true);
    } finally {
      setSaving(false);
    }
  }

  return <form className="pv2-asset-form" onSubmit={event => void submit(event)} noValidate>
    {showUnitPicker && <div className="pv2-grid pv2-grid--three">
      <SelectField label={t('property.common.unit')} value={unitId ?? ''} t={t}
        onChange={event => onUnitChange?.(event.target.value || null)}>
        <option value="">{t('property.common.publicScope')}</option>
        {units.map(unit => <option key={unit.id} value={unit.id}>{unit.name}</option>)}
      </SelectField>
    </div>}
    <div className="pv2-grid pv2-grid--three">
      <SelectField label={t('property.asset.category')} value={draft.category} error={errors.category} t={t}
        onChange={event => update('category', event.target.value)}>
        {ASSET_CATEGORIES.map(category => <option key={category} value={category}>{t(`property.category.${category}` as PropertyCopyKey)}</option>)}
      </SelectField>
      <TextField label={t('property.asset.brand')} maxLength={120} value={draft.brand} error={errors.brand} t={t}
        onChange={event => update('brand', event.target.value)} />
      <TextField label={t('property.asset.model')} maxLength={160} value={draft.model} error={errors.model} t={t}
        onChange={event => update('model', event.target.value)} />
      <TextField label={t('property.asset.serial')} maxLength={160} autoComplete="off" value={draft.serial_number}
        error={errors.serial_number} t={t} onChange={event => update('serial_number', event.target.value)} />
      <TextField label={t('property.asset.installedOn')} inputMode="text" maxLength={10}
        placeholder="YYYY / YYYY-MM-DD" value={draft.installed_on} hint={t('property.privatePurchaseDateHint')}
        error={errors.installed_on} t={t} onChange={event => update('installed_on', event.target.value)} />
      <TextField label={t('property.asset.purchasedOn')} inputMode="text" maxLength={10}
        placeholder="YYYY / YYYY-MM-DD" value={draft.purchased_on} hint={t('property.privatePurchaseDateHint')}
        error={errors.purchased_on} t={t} onChange={event => update('purchased_on', event.target.value)} />
      <TextField label={t('property.asset.price')} inputMode="decimal" value={draft.purchase_price}
        error={errors.purchase_price} t={t} onChange={event => update('purchase_price', event.target.value)} />
      <TextField label={t('property.asset.currency')} maxLength={3} value={draft.purchase_currency}
        error={errors.purchase_currency} t={t} onChange={event => update('purchase_currency', event.target.value.toUpperCase())} />
    </div>

    <div className="pv2-section-heading"><h4>{t('property.asset.supplier')}</h4></div>
    <div className="pv2-grid pv2-grid--three">
      <TextField label={t('property.asset.supplierName')} maxLength={160} value={draft.supplier_name}
        error={errors.supplier_name} t={t} onChange={event => update('supplier_name', event.target.value)} />
      <TextField label={t('property.asset.supplierPhone')} type="tel" maxLength={40} value={draft.supplier_phone}
        error={errors.supplier_phone} t={t} onChange={event => update('supplier_phone', event.target.value)} />
      <TextField label={t('property.asset.supplierWebsite')} type="url" inputMode="url" maxLength={500} value={draft.supplier_website}
        error={errors.supplier_website} t={t} onChange={event => update('supplier_website', event.target.value)} />
      <TextField label={t('property.asset.supportPhone')} type="tel" maxLength={40} value={draft.support_phone}
        error={errors.support_phone} t={t} onChange={event => update('support_phone', event.target.value)} />
      <TextField label={t('property.asset.supportWebsite')} type="url" inputMode="url" maxLength={500} value={draft.support_website}
        error={errors.support_website} t={t} onChange={event => update('support_website', event.target.value)} />
    </div>

    <div className="pv2-section-heading"><h4>{t('property.asset.warranty')}</h4></div>
    <div className="pv2-grid pv2-grid--two">
      <TextField label={t('property.asset.warrantyStart')} inputMode="text" maxLength={10}
        placeholder="YYYY / YYYY-MM-DD" value={draft.warranty_starts_on} hint={t('property.privatePurchaseDateHint')}
        error={errors.warranty_starts_on} t={t} onChange={event => update('warranty_starts_on', event.target.value)} />
      <TextField label={t('property.asset.warrantyEnd')} inputMode="text" maxLength={10}
        placeholder="YYYY / YYYY-MM-DD" value={draft.warranty_ends_on} hint={t('property.privatePurchaseDateHint')}
        error={errors.warranty_ends_on} t={t} onChange={event => update('warranty_ends_on', event.target.value)} />
    </div>
    <TextAreaField label={t('property.asset.notes')} rows={4} maxLength={8_000} value={draft.notes}
      error={errors.notes} t={t} onChange={event => update('notes', event.target.value)} />

    {saveError && <FormNotice tone="error">{t('property.common.actionError')}</FormNotice>}
    <div className="pv2-form-actions">
      <Button type="submit" disabled={saving}>{saving ? t('property.common.saving') : t('property.common.save')}</Button>
      <Button type="button" variant="secondary" disabled={saving} onClick={() => {
        const pristine = initial && JSON.stringify(draft) === JSON.stringify(assetDraft(initial));
        if (pristine || window.confirm(t('property.common.unsavedConfirm'))) onCancel();
      }}>{t('property.common.cancel')}</Button>
    </div>
  </form>;
}
