import { createContext, useContext, useEffect, useMemo, useState, type ReactNode } from 'react';
import en from '../../../../shared/Copy/en.json';
import zhHans from '../../../../shared/Copy/zh-Hans.json';

export const dictionaries = {
  en,
  'zh-Hans': zhHans,
} as const;

export type Language = keyof typeof dictionaries;
export type CopyKey = keyof typeof en;

type I18nValue = {
  language: Language;
  setLanguage: (language: Language) => void;
  toggleLanguage: () => void;
  t: (key: CopyKey, variables?: Record<string, string | number>) => string;
};

const I18nContext = createContext<I18nValue | null>(null);
const STORAGE_KEY = 'aircnc.language';

function detectLanguage(): Language {
  const stored = localStorage.getItem(STORAGE_KEY);
  if (stored === 'en' || stored === 'zh-Hans') return stored;
  return navigator.language.toLowerCase().startsWith('zh') ? 'zh-Hans' : 'en';
}

export function I18nProvider({ children }: { children: ReactNode }) {
  const [language, setLanguage] = useState<Language>(detectLanguage);

  useEffect(() => {
    localStorage.setItem(STORAGE_KEY, language);
    document.documentElement.lang = language;
  }, [language]);

  const value = useMemo<I18nValue>(() => ({
    language,
    setLanguage,
    toggleLanguage: () => setLanguage((current) => current === 'en' ? 'zh-Hans' : 'en'),
    t: (key, variables) => {
      let value = dictionaries[language][key] ?? dictionaries.en[key] ?? key;
      for (const [name, replacement] of Object.entries(variables ?? {})) {
        // Shared Copy uses {{name}} for newer templates and {name} for older
        // ones. Replace the double-brace form first to avoid leaving braces.
        value = value
          .replaceAll(`{{${name}}}`, String(replacement))
          .replaceAll(`{${name}}`, String(replacement));
      }
      return value;
    },
  }), [language]);

  return <I18nContext.Provider value={value}>{children}</I18nContext.Provider>;
}

export function useI18n() {
  const value = useContext(I18nContext);
  if (!value) throw new Error('useI18n must be used inside I18nProvider');
  return value;
}
