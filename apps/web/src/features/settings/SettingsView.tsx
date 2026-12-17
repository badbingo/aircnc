import { useEffect, useState, type FormEvent } from 'react';
import type { Session } from '@supabase/supabase-js';
import { Button, Card, Field, LanguageToggle } from '../../components/ui';
import { Icon, type IconName } from '../../components/Icon';
import { useI18n, type Language } from '../../lib/i18n';
import { signOut, updateProfile } from '../../data/auth';

function SettingsSectionTitle({ icon, title, body }: { icon: IconName; title: string; body?: string }) {
  return <div className="settings-section-title">
    <span className="settings-card__icon"><Icon name={icon} size={20} /></span>
    <div><h2>{title}</h2>{body && <p>{body}</p>}</div>
  </div>;
}

export function SettingsView({ session, displayName, preferredLanguage, hasLandlord, hasTenant, role, onRoleChange, onProfileSaved, onSignedOut, onOpenNotifications, onOpenInvitation, onDirtyChange }: {
  session: Session;
  displayName: string;
  preferredLanguage: Language;
  hasLandlord: boolean;
  hasTenant: boolean;
  role: 'landlord' | 'tenant';
  onRoleChange: (role: 'landlord' | 'tenant') => void;
  onProfileSaved: (name: string, language: Language) => void;
  onSignedOut: () => void;
  onOpenNotifications: () => void;
  onOpenInvitation: () => void;
  onDirtyChange?: (dirty: boolean) => void;
}) {
  const { t, setLanguage } = useI18n();
  const [name, setName] = useState(displayName);
  const [language, setPreferredLanguage] = useState<Language>(preferredLanguage);
  const [saving, setSaving] = useState(false);
  const [signingOut, setSigningOut] = useState(false);
  const [saved, setSaved] = useState(false);
  const [error, setError] = useState(false);
  const dirty = name !== displayName || language !== preferredLanguage;
  const accountName = displayName.trim() || session.user.email?.split('@')[0] || 'Aircnc';
  const accountInitial = accountName.charAt(0).toUpperCase();
  useEffect(() => { onDirtyChange?.(dirty); }, [dirty, onDirtyChange]);
  useEffect(() => () => onDirtyChange?.(false), [onDirtyChange]);

  async function saveProfile(event: FormEvent) {
    event.preventDefault();
    setSaving(true);
    setSaved(false);
    setError(false);
    try {
      await updateProfile(session.user.id, { display_name: name.trim(), preferred_language: language });
      setLanguage(language);
      onProfileSaved(name.trim(), language);
      setSaved(true);
    } catch { setError(true); } finally { setSaving(false); }
  }

  async function logout() {
    setSigningOut(true);
    setError(false);
    try {
      await signOut();
      onSignedOut();
    } catch { setError(true); } finally { setSigningOut(false); }
  }

  return <div className="settings-page">
    <header className="page-heading settings-heading">
      <div className="page-heading__copy">
        <span className="eyebrow"><Icon name="settings" size={15} />{t('shell.account')}</span>
        <h1>{t('settings.title')}</h1>
        <p>{t('settings.subtitle')}</p>
      </div>
    </header>
    {error && <div className="form-error" role="alert">{t('gallery.errorBody')}</div>}

    <div className="settings-layout">
      <aside className="settings-sidebar" aria-label={t('settings.profile')}>
        <Card className="settings-account-card">
          <div className="settings-account-card__avatar" aria-hidden="true">{accountInitial}</div>
          <span className="eyebrow">{t('settings.profile')}</span>
          <h2>{accountName}</h2>
          <p className="settings-card__email">{session.user.email}</p>
          <span className="settings-account-card__role">
            <Icon name={role === 'landlord' ? 'building' : 'home'} size={15} />
            {role === 'landlord' ? t('home.roleLandlord') : t('home.roleTenant')}
          </span>
        </Card>
        <Card className="settings-signout">
          <div><strong>{t('settings.signOut')}</strong><p>{t('settings.signOutBody')}</p></div>
          <Button variant="secondary" onClick={() => void logout()} disabled={signingOut}>{signingOut ? t('common.saving') : t('settings.signOut')}</Button>
        </Card>
      </aside>

      <div className="settings-content">
        <Card className="settings-card settings-profile-card">
          <SettingsSectionTitle icon="users" title={t('settings.profile')} />
          <form onSubmit={saveProfile}>
            <Field label={t('home.displayName')} value={name} maxLength={80} onChange={event => setName(event.target.value)} autoComplete="name" />
            <fieldset className="language-field"><legend>{t('home.preferredLanguage')}</legend><div>
              <label><input type="radio" name="preferred-language" value="en" checked={language === 'en'} onChange={() => setPreferredLanguage('en')} /> English</label>
              <label><input type="radio" name="preferred-language" value="zh-Hans" checked={language === 'zh-Hans'} onChange={() => setPreferredLanguage('zh-Hans')} /> 简体中文</label>
            </div></fieldset>
            {saved && <p className="form-success" role="status">{t('home.profileSaved')}</p>}
            <div className="settings-form-actions">
              <Button type="submit" disabled={saving}>{saving ? t('common.saving') : t('home.saveProfile')}</Button>
            </div>
          </form>
        </Card>

        <div className="settings-grid">
          <Card className="settings-card">
            <SettingsSectionTitle icon="spark" title={t('settings.role')} body={t('settings.roleHelp')} />
            <div className="settings-role-switch" role="group" aria-label={t('settings.role')}>
              <Button variant={role === 'landlord' ? 'primary' : 'secondary'} aria-pressed={role === 'landlord'} onClick={() => onRoleChange('landlord')}>{t('home.roleLandlord')}</Button>
              <Button variant={role === 'tenant' ? 'primary' : 'secondary'} aria-pressed={role === 'tenant'} onClick={() => onRoleChange('tenant')}>{t('home.roleTenant')}</Button>
            </div>
            {!hasLandlord && <p className="field__help">{t('settings.noLandlordRole')}</p>}
            {!hasTenant && <p className="field__help">{t('settings.noTenantRole')}</p>}
          </Card>

          <Card className="settings-card">
            <SettingsSectionTitle icon="bell" title={t('settings.notifications')} body={t('settings.notificationsBody')} />
            <Button variant="secondary" onClick={onOpenNotifications} icon="arrow">{t('settings.openNotifications')}</Button>
          </Card>

          <Card className="settings-card">
            <SettingsSectionTitle icon="shield" title={t('settings.privacy')} body={t('settings.privacyBody')} />
          </Card>

          <Card className="settings-card">
            <SettingsSectionTitle icon="key" title={t('settings.help')} body={t('settings.helpBody')} />
            <Button variant="secondary" onClick={onOpenInvitation} icon="arrow">{t('settings.openInvitation')}</Button>
          </Card>

          <Card className="settings-card settings-about-card">
            <SettingsSectionTitle icon="document" title={t('settings.about')} body={t('settings.aboutBody')} />
            <LanguageToggle />
          </Card>
        </div>
      </div>
    </div>
  </div>;
}
