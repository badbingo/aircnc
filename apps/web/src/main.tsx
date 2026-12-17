import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import App from './App';
import { I18nProvider } from './lib/i18n';
import './styles.css';
import { shouldHandoffNativeAuthorizationCode } from './data/authCallbackRoute';

let hasWebPKCEVerifier = false;
try {
  hasWebPKCEVerifier = Object.keys(localStorage).some(key => key.includes('-code-verifier'));
} catch { /* Storage may be unavailable; native handoff remains safe. */ }
if (shouldHandoffNativeAuthorizationCode({
  pathname: window.location.pathname,
  search: window.location.search,
  hasWebPKCEVerifier,
})) {
  const query = `${window.location.search}${window.location.hash}`;
  window.location.replace(`/auth/callback/${query}`);
} else {
  createRoot(document.getElementById('root')!).render(
    <StrictMode>
      <I18nProvider>
        <App />
      </I18nProvider>
    </StrictMode>,
  );
}
