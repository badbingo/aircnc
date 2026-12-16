import { useState, type FormEvent, type KeyboardEvent } from 'react';
import { Button } from '../../components/ui';
import { validatePhotoEdit, type FieldErrors } from '../../data/propertyV2';
import type { PropertyTranslator } from './propertyCopy';
import { FormNotice, TextField } from './PropertyFields';

type Props = {
  caption: string;
  sortOrder: number;
  busy: boolean;
  t: PropertyTranslator;
  onCancel: () => void;
  onSave: (caption: string, sortOrder: number) => Promise<void>;
};

type EditDraft = { caption: string; sort_order: string };

export function PhotoEditForm({ caption, sortOrder, busy, t, onCancel, onSave }: Props) {
  const [draft, setDraft] = useState<EditDraft>({ caption, sort_order: String(sortOrder) });
  const [errors, setErrors] = useState<FieldErrors<EditDraft>>({});
  const [saving, setSaving] = useState(false);
  const [saveError, setSaveError] = useState(false);

  async function submit(event: FormEvent) {
    event.preventDefault();
    const order = draft.sort_order.trim() === '' ? null : Number(draft.sort_order);
    const parsedErrors = validatePhotoEdit(draft.caption, order);
    if (Object.keys(parsedErrors).length || order === null) {
      setErrors(parsedErrors);
      return;
    }
    setSaving(true);
    setSaveError(false);
    try {
      await onSave(draft.caption.trim(), order);
    } catch {
      setSaveError(true);
    } finally {
      setSaving(false);
    }
  }

  function cancel() {
    if (!saving) onCancel();
  }

  function onKeyDown(event: KeyboardEvent<HTMLFormElement>) {
    if (event.key === 'Escape') {
      event.stopPropagation();
      cancel();
    }
  }

  return <form className="pv2-photo-edit" onSubmit={event => void submit(event)} onKeyDown={onKeyDown} noValidate>
    <TextField label={t('property.photo.caption')} value={draft.caption} maxLength={240} autoFocus
      error={errors.caption} t={t} onChange={event => {
        setDraft(current => ({ ...current, caption: event.target.value }));
        setErrors(current => ({ ...current, caption: undefined }));
      }} />
    <TextField label={t('property.photo.sortOrder')} type="number" inputMode="numeric" min={0} max={9999} step={1}
      value={draft.sort_order} error={errors.sort_order} t={t} onChange={event => {
        setDraft(current => ({ ...current, sort_order: event.target.value }));
        setErrors(current => ({ ...current, sort_order: undefined }));
      }} />
    {saveError && <FormNotice tone="error">{t('property.common.actionError')}</FormNotice>}
    <div className="pv2-form-actions">
      <Button type="submit" disabled={saving || busy}>{saving ? t('property.common.saving') : t('property.common.save')}</Button>
      <Button type="button" variant="secondary" disabled={saving} onClick={cancel}>{t('property.common.cancel')}</Button>
    </div>
  </form>;
}
