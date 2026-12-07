import { useState } from 'react';
import { useI18n } from '../../lib/i18n';
import type { PreviewScreen, Role } from '../../domain/types';
import { Brand, Button, LanguageToggle } from '../../components/ui';
import { Icon } from '../../components/Icon';

function HomeIllustration() {
  const { t } = useI18n();
  return <div className="home-illustration" aria-hidden="true">
    <svg viewBox="0 0 420 190" fill="none">
      <circle cx="210" cy="96" r="74" className="home-illustration__halo" />
      <path d="M126 103 210 42l84 61" className="home-illustration__roof" />
      <path d="M145 92v72h130V92" className="home-illustration__house" />
      <path d="M192 164v-46h37v46M164 111h19v20h-19zM240 111h19v20h-19z" className="home-illustration__details" />
      <path d="M91 164h238" className="home-illustration__ground" />
      <circle cx="313" cy="67" r="5" className="home-illustration__pin" />
      <path d="M313 72v35" className="home-illustration__pin-line" />
    </svg>
    <div className="floating-status floating-status--top"><span><Icon name="check" size={14} /></span><div><strong>{t('home.profileUpToDate')}</strong><small>{t('home.upToDate')}</small></div></div>
    <div className="floating-status floating-status--bottom"><span className="floating-status__pulse" /><div><strong>{t('home.repairActive')}</strong><small>{t('home.updatedJustNow')}</small></div></div>
  </div>;
}

export function WelcomeView({ onPreview, onSignIn }: { onPreview: (screen: PreviewScreen, role?: Role) => void; onSignIn: () => void }) {
  const { t, language } = useI18n();
  const [role, setRole] = useState<Role>('landlord');

  return <div className="welcome-page">
    <header className="welcome-header">
      <Brand />
      <div className="welcome-header__actions"><button className="text-button welcome-gallery-link" onClick={() => onPreview('gallery')}>{t('welcome.gallery')}</button><LanguageToggle /></div>
    </header>

    <div className="welcome-grid">
      <section className="welcome-hero">
        <span className="eyebrow"><span className="eyebrow__line" />{t('welcome.eyebrow')}</span>
        <h1 className={language === 'zh-Hans' ? 'welcome-title--zh' : undefined}>{t('welcome.titleLine1')}<br /><span>{t('welcome.titleLine2')}</span></h1>
        <p className="welcome-subtitle">{t('welcome.subtitle')}</p>
        <div className="feature-chips">
          <span><Icon name="home" size={17} />{t('welcome.feature.profile')}</span>
          <span><Icon name="message" size={17} />{t('welcome.feature.messages')}</span>
          <span><Icon name="wrench" size={17} />{t('welcome.feature.repairs')}</span>
        </div>
        <HomeIllustration />
      </section>

      <section className="role-panel" aria-labelledby="role-title">
        <div className="role-panel__heading"><span className="role-panel__index">01</span><div><h2 id="role-title">{t('welcome.roleTitle')}</h2><p>{t('welcome.roleSubtitle')}</p></div></div>
        <div className="role-options">
          <button className={`role-option ${role === 'landlord' ? 'role-option--selected' : ''}`} onClick={() => setRole('landlord')} aria-pressed={role === 'landlord'}>
            <span className="role-option__icon"><Icon name="building" size={25} /></span>
            <span className="role-option__copy"><strong>{t('role.landlord.title')}</strong><small>{t('role.landlord.body')}</small></span>
            <span className="radio-mark">{role === 'landlord' && <Icon name="check" size={13} />}</span>
          </button>
          <button className={`role-option ${role === 'tenant' ? 'role-option--selected' : ''}`} onClick={() => setRole('tenant')} aria-pressed={role === 'tenant'}>
            <span className="role-option__icon role-option__icon--tenant"><Icon name="key" size={25} /></span>
            <span className="role-option__copy"><strong>{t('role.tenant.title')}</strong><small>{t('role.tenant.body')}</small></span>
            <span className="radio-mark">{role === 'tenant' && <Icon name="check" size={13} />}</span>
          </button>
        </div>
        <Button fullWidth icon="arrow" onClick={onSignIn}>{t('common.continue')}</Button>
        <p className="continue-hint">{t('welcome.continueHint')}</p>
        <button className="text-button preview-only-link" onClick={() => onPreview('preview', role)}>{t('welcome.previewOnly')} →</button>
        <div className="role-panel__footer"><Icon name="shield" size={16} /><span>{t('welcome.footer')}</span></div>
      </section>
    </div>
    <footer className="welcome-footer"><span>{t('welcome.previewNote')}</span><span>© 2026 Aircnc</span></footer>
  </div>;
}
