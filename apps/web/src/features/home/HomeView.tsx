import { useEffect, useState, type FormEvent } from 'react';
import type { Session } from '@supabase/supabase-js';
import { useI18n, type Language } from '../../lib/i18n';
import type { Membership } from '../../domain/auth';
import { toAppRole } from '../../domain/auth';
import { loadMemberships, loadProfile, signOut, updateProfile } from '../../data/auth';
import { Badge, Button, Card, Field, LanguageToggle, SectionTitle, StatePanel } from '../../components/ui';
import { Icon } from '../../components/Icon';

type Props = {
  session: Session;
  onSignedOut: () => void;
  onOpenGallery: () => void;
};

export function HomeView({ session, onSignedOut, onOpenGallery }: Props) {
  const { t, language, setLanguage } = useI18n();
  const user = session.user;
  const [memberships, setMemberships] = useState<Membership[]>([]);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState(false);
  const [actionError, setActionError] = useState(false);
  const [displayName, setDisplayName] = useState('');
  const [preferredLanguage, setPreferredLanguage] = useState<Language>(language);
  const [saving, setSaving] = useState(false);
  const [saved, setSaved] = useState(false);

  async function load() {
    setLoading(true);
    setLoadError(false);
    try {
      const [rows, profile] = await Promise.all([loadMemberships(), loadProfile(user)]);
      setMemberships(rows);
      setSelectedId(current => rows.some(row => row.membership_id === current) ? current : rows[0]?.membership_id ?? null);
      setDisplayName(profile.display_name);
      setPreferredLanguage(profile.preferred_language);
    } catch {
      setLoadError(true);
    } finally {
      setLoading(false);
    }
  }

  useEffect(() => { void load(); }, [user.id]);

  async function saveProfile(event: FormEvent) {
    event.preventDefault();
    setSaving(true);
    setSaved(false);
    setActionError(false);
    try {
      await updateProfile(user.id, { display_name: displayName.trim(), preferred_language: preferredLanguage });
      setLanguage(preferredLanguage);
      setSaved(true);
    } catch {
      setActionError(true);
    } finally {
      setSaving(false);
    }
  }

  async function logout() {
    setSaving(true);
    setActionError(false);
    try {
      await signOut();
      onSignedOut();
    } catch {
      setActionError(true);
    } finally {
      setSaving(false);
    }
  }

  const selected = memberships.find(row => row.membership_id === selectedId) ?? null;

  return <main className="app-shell authenticated-shell">
    <header className="welcome-header authenticated-header">
      <div className="brand"><span className="brand__mark"><Icon name="home" size={21} /></span><span className="brand__name">{t('app.name')}</span></div>
      <div className="welcome-header__actions"><button className="text-button welcome-gallery-link" onClick={onOpenGallery}>{t('welcome.gallery')}</button><LanguageToggle /><Button variant="ghost" onClick={logout} disabled={saving}>{t('common.logout')}</Button></div>
    </header>

    <section className="account-heading">
      <div><span className="eyebrow"><span className="eyebrow__line" />{t('home.session')}</span><h1>{displayName || user.email}</h1><p>{user.email}</p></div>
      <span className="account-avatar" aria-hidden="true">{(displayName || user.email || '?').slice(0, 1).toUpperCase()}</span>
    </section>

    {actionError && <div className="form-error" role="alert">{t('gallery.errorBody')}</div>}
    {loading ? <StatePanel icon="home" title={t('common.loading')} body={t('home.loadingMemberships')} /> : loadError ? <StatePanel tone="danger" icon="bell" title={t('gallery.errorTitle')} body={t('gallery.errorBody')} action={<Button variant="secondary" onClick={load}>{t('common.refresh')}</Button>} /> : <>
      <SectionTitle title={t('home.membershipsTitle')} eyebrow={t('home.membershipsSubtitle')} />
      {memberships.length === 0 ? <Card className="empty-home-card">
        <span className="empty-home-card__icon"><Icon name="key" size={28} /></span>
        <h2>{t('home.emptyTitle')}</h2>
        <p>{t('home.emptyBody')}</p>
        <div className="empty-role-notes"><span><Badge tone="info">{t('home.roleLandlord')}</Badge>{t('home.landlordEmpty')}</span><span><Badge tone="success">{t('home.roleTenant')}</Badge>{t('home.tenantEmpty')}</span></div>
      </Card> : <div className="membership-list">
        {memberships.map(row => {
          const role = toAppRole(row.role);
          const active = row.membership_id === selectedId;
          return <button key={row.membership_id} className={`membership-card ${active ? 'membership-card--active' : ''}`} onClick={() => setSelectedId(row.membership_id)} aria-pressed={active} data-testid={`membership-${row.role}`}>
            <span className="unit-icon"><Icon name={role === 'landlord' ? 'building' : 'key'} /></span>
            <span className="membership-card__copy"><strong>{row.unit_name}</strong><small>{row.property_name}</small><Badge tone={role === 'landlord' ? 'info' : 'success'}>{t(role === 'landlord' ? 'home.roleLandlord' : 'home.roleTenant')}</Badge></span>
            <span className="membership-card__open">{active ? <Icon name="check" size={18} /> : <Icon name="chevron" size={18} />}<span>{t('home.openContext')}</span></span>
          </button>;
        })}
      </div>}

      {selected && <Card className="selected-context" data-testid="selected-context">
        <div><span>{t('home.selectedUnit')}</span><strong>{selected.unit_name}</strong><small>{selected.property_name} · {t(toAppRole(selected.role) === 'landlord' ? 'home.roleLandlord' : 'home.roleTenant')}</small></div>
        <span className="selected-context__icon"><Icon name="shield" size={24} /></span>
        <p>{t('home.securePreviewNote')}</p>
      </Card>}
    </>}

    <SectionTitle title={t('home.accountSettings')} />
    <Card className="profile-settings">
      <form onSubmit={saveProfile}>
        <Field label={t('home.displayName')} value={displayName} maxLength={80} onChange={event => setDisplayName(event.target.value)} autoComplete="name" />
        <fieldset className="language-field"><legend>{t('home.preferredLanguage')}</legend><div><label><input type="radio" name="preferred-language" value="en" checked={preferredLanguage === 'en'} onChange={() => setPreferredLanguage('en')} /> English</label><label><input type="radio" name="preferred-language" value="zh-Hans" checked={preferredLanguage === 'zh-Hans'} onChange={() => setPreferredLanguage('zh-Hans')} /> 简体中文</label></div></fieldset>
        {saved && <p className="form-success" role="status">{t('home.profileSaved')}</p>}
        <Button type="submit" disabled={saving}>{saving ? t('common.saving') : t('home.saveProfile')}</Button>
      </form>
    </Card>
  </main>;
}
