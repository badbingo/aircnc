import { useEffect, useState, type FormEvent } from 'react';
import type { Session } from '@supabase/supabase-js';
import { Button, Card, Field, LanguageToggle } from '../../components/ui';
import { useI18n, type Language } from '../../lib/i18n';
import { signOut, updateProfile } from '../../data/auth';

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
    <header className="page-heading"><span className="eyebrow">{t('shell.account')}</span><h1>{t('settings.title')}</h1><p>{t('settings.subtitle')}</p></header>
    {error && <div className="form-error" role="alert">{t('gallery.errorBody')}</div>}
    <div className="settings-grid">
      <Card className="settings-card">
        <h2>{t('settings.profile')}</h2>
        <p className="settings-card__email">{session.user.email}</p>
        <form onSubmit={saveProfile}>
          <Field label={t('home.displayName')} value={name} maxLength={80} onChange={event => setName(event.target.value)} autoComplete="name" />
          <fieldset className="language-field"><legend>{t('home.preferredLanguage')}</legend><div>
            <label><input type="radio" name="preferred-language" value="en" checked={language === 'en'} onChange={() => setPreferredLanguage('en')} /> English</label>
            <label><input type="radio" name="preferred-language" value="zh-Hans" checked={language === 'zh-Hans'} onChange={() => setPreferredLanguage('zh-Hans')} /> 简体中文</label>
          </div></fieldset>
          {saved && <p className="form-success" role="status">{t('home.profileSaved')}</p>}
          <Button type="submit" disabled={saving}>{saving ? t('common.saving') : t('home.saveProfile')}</Button>
        </form>
      </Card>

      <Card className="settings-card">
        <h2>{t('settings.role')}</h2>
        <p>{t('settings.roleHelp')}</p>
        <div className="settings-role-switch" role="group" aria-label={t('settings.role')}>
          <Button variant={role === 'landlord' ? 'primary' : 'secondary'} aria-pressed={role === 'landlord'} onClick={() => onRoleChange('landlord')}>{t('home.roleLandlord')}</Button>
          <Button variant={role === 'tenant' ? 'primary' : 'secondary'} aria-pressed={role === 'tenant'} onClick={() => onRoleChange('tenant')}>{t('home.roleTenant')}</Button>
        </div>
        {!hasLandlord && <p className="field__help">{t('settings.noLandlordRole')}</p>}
        {!hasTenant && <p className="field__help">{t('settings.noTenantRole')}</p>}
      </Card>

      <Card className="settings-card">
        <h2>{t('settings.notifications')}</h2><p>{t('settings.notificationsBody')}</p>
        <Button variant="secondary" onClick={onOpenNotifications}>{t('settings.openNotifications')}</Button>
      </Card>
      <Card className="settings-card">
        <h2>{t('settings.privacy')}</h2><p>{t('settings.privacyBody')}</p>
      </Card>
      <Card className="settings-card">
        <h2>{t('settings.help')}</h2><p>{t('settings.helpBody')}</p>
        <Button variant="secondary" onClick={onOpenInvitation}>{t('settings.openInvitation')}</Button>
      </Card>
      <Card className="settings-card">
        <h2>{t('settings.about')}</h2><p>{t('settings.aboutBody')}</p>
        <LanguageToggle />
      </Card>
    </div>
    <Card className="settings-signout"><div><strong>{t('settings.signOut')}</strong><p>{session.user.email}</p></div><Button variant="secondary" onClick={() => void logout()} disabled={signingOut}>{signingOut ? t('common.saving') : t('settings.signOut')}</Button></Card>
  </div>;
}
