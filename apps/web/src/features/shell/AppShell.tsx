import { useEffect, useState, type ReactNode } from 'react';
import { Brand, LanguageToggle } from '../../components/ui';
import { Icon, type IconName } from '../../components/Icon';
import { useI18n, type CopyKey } from '../../lib/i18n';

export type AppDestination = 'properties' | 'market' | 'messages' | 'tasks' | 'settings';

const navigation: Array<{ id: AppDestination; label: CopyKey; icon: IconName }> = [
  { id: 'properties', label: 'nav.properties', icon: 'home' },
  { id: 'market', label: 'nav.market', icon: 'search' },
  { id: 'messages', label: 'nav.messages', icon: 'message' },
  { id: 'tasks', label: 'nav.tasks', icon: 'bell' },
  { id: 'settings', label: 'nav.settings', icon: 'settings' },
];

export function AppShell({ destination, role, unreadCount = 0, onNavigate, actions, children }: {
  destination: AppDestination;
  role: 'landlord' | 'tenant';
  unreadCount?: number;
  onNavigate: (destination: AppDestination) => void;
  actions?: ReactNode;
  children: ReactNode;
}) {
  const { t } = useI18n();
  const [menuOpen, setMenuOpen] = useState(false);

  useEffect(() => { setMenuOpen(false); }, [destination]);
  useEffect(() => {
    if (!menuOpen) return;
    const closeOnEscape = (event: KeyboardEvent) => { if (event.key === 'Escape') setMenuOpen(false); };
    document.addEventListener('keydown', closeOnEscape);
    return () => document.removeEventListener('keydown', closeOnEscape);
  }, [menuOpen]);

  function go(next: AppDestination) {
    setMenuOpen(false);
    onNavigate(next);
  }

  return <div className="aircnc-app">
    <a className="skip-link" href="#main-content">{t('nav.skip')}</a>
    {menuOpen && <button className="app-nav-backdrop" type="button" aria-label={t('nav.close')} onClick={() => setMenuOpen(false)} />}
    <aside className={`app-sidebar ${menuOpen ? 'is-open' : ''}`} aria-label={t('nav.properties')}>
      <div className="app-sidebar__brand"><button type="button" className="brand-button" onClick={() => go('properties')} aria-label={t('nav.properties')}><Brand /></button><button type="button" className="icon-button app-sidebar__close" aria-label={t('nav.close')} onClick={() => setMenuOpen(false)}>×</button></div>
      <div className="app-workspace-switch"><span className="app-workspace-switch__icon"><Icon name={role === 'landlord' ? 'building' : 'key'} size={18} /></span><span><small>{t('shell.account')}</small><strong>{t(role === 'landlord' ? 'shell.hostSpace' : 'shell.tenantSpace')}</strong></span></div>
      <nav className="app-primary-nav" aria-label={t('shell.desktopNavigation')}>
        {navigation.map(item => <button
          key={item.id}
          type="button"
          className={destination === item.id ? 'is-active' : ''}
          aria-current={destination === item.id ? 'page' : undefined}
          aria-label={item.id === 'messages' && unreadCount > 0 ? `${t(`nav.${item.id}`)} · ${t('messages.unread', { count: unreadCount })}` : undefined}
          onClick={() => go(item.id)}
        >
          <Icon name={item.icon} size={20} />
          <span>{t(item.label)}</span>
          {item.id === 'messages' && unreadCount > 0 && <span className="nav-count" aria-label={t('messages.unread', { count: unreadCount })}>{unreadCount > 99 ? '99+' : unreadCount}</span>}
          {item.id === 'tasks' && <span className="nav-dot" aria-hidden="true" />}
        </button>)}
      </nav>
      <div className="app-sidebar__footer">
        {actions && <div className="app-sidebar__actions">{actions}</div>}
        <div className="app-sidebar__language"><LanguageToggle /></div>
      </div>
    </aside>

    <div className="app-main-column">
      <header className="app-topbar">
        <button type="button" className="icon-button app-menu-button" aria-label={t('nav.menu')} aria-expanded={menuOpen} onClick={() => setMenuOpen(true)}><Icon name="menu" size={21} /></button>
        <button type="button" className="brand-button app-topbar__brand" onClick={() => go('properties')}><Brand compact /></button>
        <div className="app-topbar__actions">
          {actions}
          <button type="button" className="app-topbar__settings" onClick={() => go('settings')} aria-label={t('nav.settings')}><Icon name="settings" size={19} /></button>
        </div>
      </header>
      <main id="main-content" className="app-content" tabIndex={-1}>{children}</main>
    </div>

    <nav className="app-bottom-nav" aria-label={t('shell.mobileNavigation')}>
      {navigation.map(item => <button key={item.id} type="button" className={destination === item.id ? 'is-active' : ''} aria-current={destination === item.id ? 'page' : undefined} aria-label={item.id === 'messages' && unreadCount > 0 ? `${t(`nav.${item.id}`)} · ${t('messages.unread', { count: unreadCount })}` : undefined} onClick={() => go(item.id)}>
        <span className="app-bottom-nav__icon"><Icon name={item.icon} size={21} />{item.id === 'messages' && unreadCount > 0 && <span className="nav-count">{unreadCount > 99 ? '99+' : unreadCount}</span>}</span>
        <span>{t(item.id === 'properties' && role === 'tenant' ? 'nav.home' : item.label)}</span>
      </button>)}
    </nav>
  </div>;
}
