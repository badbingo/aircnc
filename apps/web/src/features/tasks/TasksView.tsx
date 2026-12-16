import { Button, Card } from '../../components/ui';
import { Icon } from '../../components/Icon';
import { useI18n } from '../../lib/i18n';

export function TasksView({ role, onOpenNotifications, onOpenMarket, onOpenProperties }: {
  role: 'landlord' | 'tenant';
  onOpenNotifications: () => void;
  onOpenMarket: () => void;
  onOpenProperties: () => void;
}) {
  const { t } = useI18n();
  return <div className="tasks-page">
    <header className="page-heading"><span className="eyebrow"><Icon name="check" size={15} />{t('nav.tasks')}</span><h1>{t('tasks.title')}</h1><p>{t('tasks.subtitle')}</p></header>
    <div className="task-grid">
      <Card className="task-card"><span className="task-card__icon"><Icon name="bell" size={23} /></span><h2>{t('common.notifications')}</h2><p>{t('settings.notificationsBody')}</p><Button variant="secondary" onClick={onOpenNotifications}>{t('tasks.openInbox')}</Button></Card>
      <Card className="task-card"><span className="task-card__icon"><Icon name="wrench" size={23} /></span><h2>{t('tasks.maintenanceTitle')}</h2><p>{t('tasks.maintenanceBody')}</p><Button variant="secondary" onClick={onOpenProperties}>{t('nav.properties')}</Button></Card>
      <Card className="task-card"><span className="task-card__icon"><Icon name={role === 'landlord' ? 'users' : 'search'} size={23} /></span><h2>{role === 'landlord' ? t('tasks.marketTitle') : t('tenantHome.applications')}</h2><p>{role === 'landlord' ? t('tasks.marketBody') : t('tenantHome.noLeaseBody')}</p><Button variant="secondary" onClick={onOpenMarket}>{role === 'landlord' ? t('tasks.openLandlord') : t('tenantHome.applications')}</Button></Card>
    </div>
  </div>;
}
