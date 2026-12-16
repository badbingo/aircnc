import { useState } from 'react';
import { useI18n } from '../../lib/i18n';
import type { PreviewScreen, Role } from '../../domain/types';
import { Brand, Button, LanguageToggle } from '../../components/ui';
import { Icon } from '../../components/Icon';

export function WelcomeView({ onPreview, onSignIn, onOpenInvitation, onOpenMarket }: { onPreview: (screen: PreviewScreen, role?: Role) => void; onSignIn: () => void; onOpenInvitation: () => void; onOpenMarket?: () => void }) {
  const { t, language } = useI18n();
  const [role, setRole] = useState<Role>('landlord');

  return <div className="welcome-page">
    <header className="welcome-header">
      <Brand />
      <div className="welcome-header__actions">{onOpenMarket && <button className="text-button" type="button" onClick={onOpenMarket}>{language === 'zh-Hans' ? '租房市场' : 'Rental market'}</button>}{import.meta.env.DEV && <button className="text-button welcome-gallery-link" onClick={() => onPreview('gallery')}>{t('welcome.gallery')}</button>}<LanguageToggle /></div>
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
        <button type="button" className="text-button welcome-invitation-link" onClick={onOpenInvitation}>{t('home.haveInvitationLink')}</button>
        <button className="text-button preview-only-link" onClick={() => onPreview('preview', role)}>{t('welcome.previewOnly')} →</button>
        <div className="role-panel__footer"><Icon name="shield" size={16} /><span>{t('welcome.footer')}</span></div>
      </section>
    </div>
    <footer className="welcome-footer"><span>{t('welcome.previewNote')}</span><span>© 2026 Aircnc</span></footer>
  </div>;
}
