import { forwardRef, useId, type ButtonHTMLAttributes, type HTMLAttributes, type InputHTMLAttributes, type ReactNode } from 'react';
import { Icon } from './Icon';
import type { IconName } from './Icon';
import { useI18n } from '../lib/i18n';
import type { StatusTone } from '../domain/types';

export function Brand({ compact = false }: { compact?: boolean }) {
  const { t } = useI18n();
  return <div className={`brand ${compact ? 'brand--compact' : ''}`}>
    <span className="brand__mark" aria-hidden="true"><Icon name="home" size={21} /></span>
    <span className="brand__name">{t('app.name')}</span>
  </div>;
}

export function LanguageToggle() {
  const { language, toggleLanguage } = useI18n();
  return <button className="language-toggle" type="button" onClick={toggleLanguage} aria-label={language === 'en' ? '切换为中文' : 'Switch to English'}>
    <Icon name="globe" size={17} />
    <span>{language === 'en' ? '中文' : 'EN'}</span>
  </button>;
}

type ButtonProps = ButtonHTMLAttributes<HTMLButtonElement> & {
  variant?: 'primary' | 'secondary' | 'ghost';
  icon?: IconName;
  fullWidth?: boolean;
};

export const Button = forwardRef<HTMLButtonElement, ButtonProps>(function Button(
  { variant = 'primary', icon, fullWidth, className = '', children, ...props }, ref,
) {
  return <button ref={ref} className={`button button--${variant} ${fullWidth ? 'button--full' : ''} ${className}`} {...props}>
    <span>{children}</span>{icon && <Icon name={icon} size={19} />}
  </button>;
});

export function Card({ children, className = '', ...props }: HTMLAttributes<HTMLDivElement>) {
  return <div className={`card ${className}`} {...props}>{children}</div>;
}

export function Badge({ children, tone = 'neutral' }: { children: ReactNode; tone?: StatusTone }) {
  return <span className={`badge badge--${tone}`}><span className="badge__dot" />{children}</span>;
}

export const Field = forwardRef<HTMLInputElement, InputHTMLAttributes<HTMLInputElement> & { label: string; help?: string }>(
  function Field({ label, help, id, ...props }, ref) {
    const generatedId = useId();
    const inputId = id ?? `field-${generatedId}`;
    const helpId = `${inputId}-help`;
    return <div className="field">
      <label className="field__label" htmlFor={inputId}>{label}</label>
      <input ref={ref} id={inputId} className="field__input" aria-describedby={help ? helpId : undefined} {...props} />
      {help && <span id={helpId} className="field__help">{help}</span>}
    </div>;
  },
);

export function StatePanel({ tone = 'neutral', icon = 'check', title, body, action }: { tone?: StatusTone; icon?: IconName; title: string; body: string; action?: ReactNode }) {
  return <div className={`state-panel state-panel--${tone}`}>
    <span className="state-panel__icon"><Icon name={icon} size={22} /></span>
    <div><h3>{title}</h3><p>{body}</p>{action}</div>
  </div>;
}

export function SectionTitle({ eyebrow, title, action }: { eyebrow?: string; title: string; action?: ReactNode }) {
  return <div className="section-title">
    <div>{eyebrow && <span className="eyebrow">{eyebrow}</span>}<h2>{title}</h2></div>
    {action}
  </div>;
}
