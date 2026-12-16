import { useCallback, useEffect, useState } from 'react';
import { Button, Card } from '../../components/ui';
import {
  createApplicationForm,
  getApplicationFormForListing,
  publishApplicationFormVersion,
  saveApplicationFormVersion,
  validateFieldConfigs,
  type ApplicationFieldConfig,
  type ApplicationFieldType,
} from '../../data/marketplace';
import { useMarketCopy } from './marketCopy';
import { MarketError } from './marketplaceUi';
import './marketplace.css';

const FIELD_TYPES: ApplicationFieldType[] = ['text', 'textarea', 'number', 'date', 'select', 'multiselect'];

function newField(index: number): ApplicationFieldConfig {
  return { key: `question_${index + 1}`, label: '', type: 'text', required: false, options: [] };
}

export function ApplicationFormBuilder({ listingId }: { listingId: string }) {
  const t = useMarketCopy();
  const [formId, setFormId] = useState<string | null>(null);
  const [fields, setFields] = useState<ApplicationFieldConfig[]>([]);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);
  const [notice, setNotice] = useState('');
  const [version, setVersion] = useState<number | null>(null);

  const load = useCallback(async () => {
    setLoading(true);
    setError(null);
    try {
      const published = await getApplicationFormForListing(listingId);
      setFormId(published?.form_id || null);
      setVersion(published?.version ?? null);
      setFields(published?.fields.map(field => ({
        key: field.key, label: field.label, type: field.type, required: field.required, options: field.options,
      })) ?? []);
    } catch (cause) { setError(cause); }
    finally { setLoading(false); }
  }, [listingId]);

  useEffect(() => { void load(); }, [load]);

  function update(index: number, patch: Partial<ApplicationFieldConfig>) {
    setFields(current => current.map((field, fieldIndex) => fieldIndex === index ? { ...field, ...patch } : field));
  }

  async function ensureForm(): Promise<string> {
    if (formId) return formId;
    const created = await createApplicationForm(listingId);
    setFormId(created.id);
    return created.id;
  }

  async function save(publish: boolean) {
    setError(null);
    setNotice('');
    const errors = validateFieldConfigs(fields);
    if (Object.keys(errors).length) { setError(new Error('invalid_application_field')); return; }
    setBusy(true);
    try {
      const id = await ensureForm();
      const saved = await saveApplicationFormVersion(id, fields, null);
      if (publish) await publishApplicationFormVersion(saved.version_id);
      setVersion(saved.version);
      setNotice(t(publish ? 'market.formPublished' : 'market.formSaved'));
      if (publish) await load();
    } catch (cause) { setError(cause); }
    finally { setBusy(false); }
  }

  const fieldErrors = validateFieldConfigs(fields);

  return <Card className="market-subsection form-builder">
    <div className="market-section-heading"><div><h2>{t('market.formBuilder')}</h2><p>{t('market.formBuilderHelp')}</p></div>{version != null && <span className="market-muted">v{version}</span>}</div>
    <p className="market-help">{t('market.formPrivacyDefault')}</p>
    {loading ? <p role="status">{t('market.loadingWorkspace')}</p> : <>
      {!formId && fields.length === 0 && <p className="market-muted">{t('market.noFormYet')}</p>}
      {error != null && <MarketError compact error={error} onRetry={() => void load()} />}
      {notice && <p className="form-success" role="status">{notice}</p>}
      <div className="form-builder-fields">
        {fields.map((field, index) => <fieldset key={`field-${index}`} className="form-builder-field">
          <legend>{index + 1}</legend>
          <div className="market-form-grid">
            <label>{t('market.fieldLabel')}<input required maxLength={120} value={field.label} onChange={event => update(index, { label: event.target.value })} /></label>
            <label>{t('market.fieldKey')}<input required maxLength={64} pattern="[a-z][a-z0-9_]{0,63}" value={field.key} onChange={event => update(index, { key: event.target.value })} /></label>
            <label>{t('market.propertyType')}<select value={field.type} onChange={event => update(index, { type: event.target.value as ApplicationFieldType })}>
              {FIELD_TYPES.map(type => <option key={type} value={type}>{type}</option>)}
            </select></label>
            {['select', 'multiselect'].includes(field.type) && <label>{t('market.fieldOptions')}<textarea rows={3} value={field.options.join('\n')} onChange={event => update(index, { options: event.target.value.split('\n').map(option => option.trim()).filter(Boolean) })} /></label>}
          </div>
          <div className="market-actions">
            <label className="market-check"><input type="checkbox" checked={field.required} onChange={event => update(index, { required: event.target.checked })} />{t('market.requiredField')}</label>
            <Button type="button" variant="ghost" onClick={() => setFields(current => current.filter((_, fieldIndex) => fieldIndex !== index))}>{t('market.removeField')}</Button>
          </div>
          {fieldErrors[index] && <small className="market-field-error" role="alert">{t('market.errorInvalid')}: {fieldErrors[index]}</small>}
        </fieldset>)}
      </div>
      <div className="market-actions">
        <Button type="button" variant="secondary" disabled={busy || fields.length >= 50} onClick={() => setFields(current => [...current, newField(current.length)])}>{t('market.addField')}</Button>
        <Button type="button" variant="secondary" disabled={busy || Object.keys(fieldErrors).length > 0} onClick={() => void save(false)}>{t('market.saveDraftVersion')}</Button>
        <Button type="button" disabled={busy || Object.keys(fieldErrors).length > 0} onClick={() => void save(true)}>{t('market.publishVersion')}</Button>
      </div>
      <p className="market-help">{t('market.formKeyHint')}</p>

      {fields.length > 0 && <section className="form-builder-preview">
        <h3>{t('market.formPreview')}</h3>
        {fields.map(field => <div key={field.key} className="market-field">
          <div className="market-field__label"><span>{field.label || field.key}</span><span>{t(field.required ? 'market.required' : 'market.optional')}</span></div>
          {field.type === 'textarea' ? <textarea disabled rows={3} /> : field.type === 'select' ? <select disabled><option>{field.options[0] ?? ''}</option></select> : field.type === 'multiselect' ? <div className="market-checks">{field.options.map(option => <label key={option}><input disabled type="checkbox" />{option}</label>)}</div> : <input disabled type={field.type} />}
        </div>)}
      </section>}
    </>}
  </Card>;
}
