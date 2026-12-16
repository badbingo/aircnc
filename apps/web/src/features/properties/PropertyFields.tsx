import { useId, type InputHTMLAttributes, type ReactNode, type SelectHTMLAttributes, type TextareaHTMLAttributes } from 'react';
import type { ValidationErrorCode } from '../../data/propertyV2';
import type { PropertyCopyKey, PropertyTranslator } from './propertyCopy';

type ErrorProps = {
  error?: ValidationErrorCode;
  t: PropertyTranslator;
};

function useFieldIds(id: string | undefined, hint?: ReactNode, error?: ValidationErrorCode) {
  const generated = useId();
  const inputId = id ?? `pv2-${generated}`;
  const hintId = hint ? `${inputId}-hint` : undefined;
  const errorId = error ? `${inputId}-error` : undefined;
  return {
    inputId,
    describedBy: [hintId, errorId].filter(Boolean).join(' ') || undefined,
    hintId,
    errorId,
  };
}

export function FieldError({ error, t }: ErrorProps) {
  if (!error) return null;
  return <span className="pv2-field__error" role="alert">{t(`property.error.${error}` as PropertyCopyKey)}</span>;
}

type TextFieldProps = Omit<InputHTMLAttributes<HTMLInputElement>, 'id'> & {
  id?: string;
  label: string;
  hint?: ReactNode;
  error?: ValidationErrorCode;
  t: PropertyTranslator;
};

export function TextField({ id, label, hint, error, t, ...props }: TextFieldProps) {
  const ids = useFieldIds(id, hint, error);
  return <div className={`pv2-field ${error ? 'pv2-field--invalid' : ''}`}>
    <label htmlFor={ids.inputId}>{label}</label>
    <input
      id={ids.inputId}
      aria-invalid={error ? true : undefined}
      aria-describedby={ids.describedBy}
      {...props}
    />
    {hint && <span id={ids.hintId} className="pv2-field__hint">{hint}</span>}
    {error && <span id={ids.errorId}><FieldError error={error} t={t} /></span>}
  </div>;
}

type TextAreaProps = Omit<TextareaHTMLAttributes<HTMLTextAreaElement>, 'id'> & {
  id?: string;
  label: string;
  hint?: ReactNode;
  error?: ValidationErrorCode;
  t: PropertyTranslator;
};

export function TextAreaField({ id, label, hint, error, t, ...props }: TextAreaProps) {
  const ids = useFieldIds(id, hint, error);
  return <div className={`pv2-field ${error ? 'pv2-field--invalid' : ''}`}>
    <label htmlFor={ids.inputId}>{label}</label>
    <textarea
      id={ids.inputId}
      aria-invalid={error ? true : undefined}
      aria-describedby={ids.describedBy}
      {...props}
    />
    {hint && <span id={ids.hintId} className="pv2-field__hint">{hint}</span>}
    {error && <span id={ids.errorId}><FieldError error={error} t={t} /></span>}
  </div>;
}

type SelectProps = Omit<SelectHTMLAttributes<HTMLSelectElement>, 'id'> & {
  id?: string;
  label: string;
  error?: ValidationErrorCode;
  t: PropertyTranslator;
  children: ReactNode;
};

export function SelectField({ id, label, error, t, children, ...props }: SelectProps) {
  const ids = useFieldIds(id, undefined, error);
  return <div className={`pv2-field ${error ? 'pv2-field--invalid' : ''}`}>
    <label htmlFor={ids.inputId}>{label}</label>
    <select id={ids.inputId} aria-invalid={error ? true : undefined} aria-describedby={ids.describedBy} {...props}>{children}</select>
    {error && <span id={ids.errorId}><FieldError error={error} t={t} /></span>}
  </div>;
}

export function FormNotice({ tone, children }: { tone: 'error' | 'success'; children: ReactNode }) {
  return <p className={`pv2-notice pv2-notice--${tone}`} role={tone === 'error' ? 'alert' : 'status'}>{children}</p>;
}
