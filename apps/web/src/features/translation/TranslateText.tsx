import { useEffect, useRef, useState } from 'react';
import { useI18n } from '../../lib/i18n';
import { translateResource, type TranslationKind, type TargetLanguage } from '../../data/translation';

type Props = {
  kind: TranslationKind;
  resourceId: string;
  /** Stable source text is used only to reset stale local state. It is never sent by this component. */
  sourceText: string;
};

type TranslationState = {
  status: 'idle' | 'loading' | 'translated' | 'error';
  text: string;
  showingOriginal: boolean;
  error: 'unavailable' | 'rate-limited';
};

const idle: TranslationState = { status: 'idle', text: '', showingOriginal: false, error: 'unavailable' };

export function TranslateText({ kind, resourceId, sourceText }: Props) {
  const { t, language } = useI18n();
  const target: TargetLanguage = language === 'zh-Hans' ? 'zh-Hans' : 'en';
  const [state, setState] = useState<TranslationState>(idle);
  const version = useRef(0);
  const mounted = useRef(true);

  useEffect(() => {
    mounted.current = true;
    return () => { mounted.current = false; version.current += 1; };
  }, []);

  useEffect(() => {
    version.current += 1;
    setState(idle);
  }, [kind, resourceId, sourceText, target]);

  async function translate() {
    const current = ++version.current;
    setState(previous => ({ ...previous, status: 'loading' }));
    try {
      const text = await translateResource(kind, resourceId, target);
      if (!mounted.current || current !== version.current) return;
      setState({ status: 'translated', text, showingOriginal: false, error: 'unavailable' });
    } catch (error) {
      if (!mounted.current || current !== version.current) return;
      setState(previous => ({
        ...previous,
        status: 'error',
        error: error instanceof Error && error.message === 'rate-limited' ? 'rate-limited' : 'unavailable',
      }));
    }
  }

  if (!sourceText.trim()) return null;
  const actionLabel = target === 'zh-Hans' ? t('translation.action.zh-Hans') : t('translation.action.en');
  const busy = state.status === 'loading';

  const showingTranslation = state.status === 'translated' && !state.showingOriginal;
  return <div className="mt-translate">
    {!showingTranslation && <p className="mt-translation-source">{sourceText}</p>}
    {showingTranslation && <div className="mt-translation-result">
      <span>{t('translation.translated-label')}</span>
      <p>{state.text}</p>
    </div>}
    {state.status === 'error' && <p className="form-error" role="alert">
      {state.error === 'rate-limited' ? t('translation.rate-limited') : t('translation.error')}
    </p>}
    <div className="mt-translate-actions">
      {state.status !== 'translated'
        ? <button type="button" className="mt-translate-button" disabled={busy} onClick={() => void translate()}>
          {busy ? t('translation.translating') : state.status === 'error' ? t('translation.retry') : actionLabel}
        </button>
        : <button type="button" className="mt-translate-button" onClick={() => setState(previous => ({
          ...previous, showingOriginal: !previous.showingOriginal,
        }))}>
          {state.showingOriginal ? t('translation.show-translation') : t('translation.show-original')}
        </button>}
    </div>
  </div>;
}
