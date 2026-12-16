import { useCallback, useEffect, useRef } from 'react';
import { useI18n } from './i18n';

const dirtyForms = new Set<symbol>();
let acceptedHash = typeof window === 'undefined' ? '' : window.location.hash;

export function hasExternalUnsavedChanges() { return dirtyForms.size > 0; }
export function lastAcceptedHash() { return acceptedHash; }
export function rememberAcceptedHash(hash: string) { acceptedHash = hash; }
export function discardConfirmationMessage(language: 'en' | 'zh-Hans') {
  return language === 'zh-Hans'
    ? '当前表单还有未保存的内容，确定放弃修改吗？'
    : 'This form has unsaved changes. Discard them?';
}

/** Browser-level protection for forms that are not owned by HomeView's router. */
export function useUnsavedChanges(dirty: boolean, onDirtyChange?: (dirty: boolean) => void, registerRouteGuard = true) {
  const dirtyRef = useRef(dirty);
  const callbackRef = useRef(onDirtyChange);
  const formId = useRef(Symbol('unsaved-form'));
  dirtyRef.current = dirty;
  callbackRef.current = onDirtyChange;

  useEffect(() => {
    if (dirty && registerRouteGuard) dirtyForms.add(formId.current);
    else dirtyForms.delete(formId.current);
    return () => { dirtyForms.delete(formId.current); };
  }, [dirty, registerRouteGuard]);

  useEffect(() => {
    const beforeUnload = (event: BeforeUnloadEvent) => {
      if (!dirtyRef.current) return;
      event.preventDefault();
      event.returnValue = '';
    };
    window.addEventListener('beforeunload', beforeUnload);
    return () => window.removeEventListener('beforeunload', beforeUnload);
  }, []);

  useEffect(() => {
    callbackRef.current?.(dirty);
  }, [dirty]);

  useEffect(() => () => callbackRef.current?.(false), []);
}

export function useDiscardConfirmation() {
  const { language } = useI18n();
  return useCallback(() => window.confirm(language === 'zh-Hans'
    ? '当前表单还有未保存的内容，确定放弃修改吗？'
    : 'This form has unsaved changes. Discard them?'), [language]);
}
