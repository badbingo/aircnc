import { Button, Card } from '../../components/ui';
import { Icon, type IconName } from '../../components/Icon';
import { useI18n } from '../../lib/i18n';

export function TasksView({ role, onOpenNotifications, onOpenMarket, onOpenProperties }: {
  role: 'landlord' | 'tenant';
  onOpenNotifications: () => void;
  onOpenMarket: () => void;
  onOpenProperties: () => void;
}) {
  const { t } = useI18n();
  const isLandlord = role === 'landlord';
  const tasks: Array<{
    icon: IconName;
    title: string;
    body: string;
    action: string;
    onClick: () => void;
  }> = [
    {
      icon: 'bell',
      title: t('common.notifications'),
      body: t('settings.notificationsBody'),
      action: t('tasks.openInbox'),
      onClick: onOpenNotifications,
    },
    {
      icon: 'wrench',
      title: t('tasks.maintenanceTitle'),
      body: t('tasks.maintenanceBody'),
      action: t('nav.properties'),
      onClick: onOpenProperties,
    },
    {
      icon: isLandlord ? 'users' : 'search',
      title: isLandlord ? t('tasks.marketTitle') : t('tenantHome.applications'),
      body: isLandlord ? t('tasks.marketBody') : t('tenantHome.applicationsBody'),
      action: isLandlord ? t('tasks.openLandlord') : t('tenantHome.applications'),
      onClick: onOpenMarket,
    },
  ];

  return <div className="tasks-page">
    <header className="page-heading tasks-heading">
      <div className="page-heading__copy">
        <span className="eyebrow"><Icon name="check" size={15} />{t('nav.tasks')}</span>
        <h1>{t('tasks.title')}</h1>
        <p>{t('tasks.subtitle')}</p>
      </div>
    </header>

    <section className="tasks-welcome" aria-labelledby="tasks-welcome-title">
      <div className="tasks-welcome__copy">
        <span className="eyebrow">{isLandlord ? t('home.roleLandlord') : t('home.roleTenant')}</span>
        <h2 id="tasks-welcome-title">{t('tasks.welcomeTitle')}</h2>
        <p>{t('tasks.welcomeBody')}</p>
      </div>
      <div className="tasks-welcome__visual">
        <img src="/images/tasks-home.webp" alt="" width="1600" height="1200" decoding="async" />
      </div>
    </section>

    <section className="tasks-section" aria-labelledby="tasks-workspace-title">
      <div className="tasks-section__heading">
        <h2 id="tasks-workspace-title">{t('tasks.quickAccess')}</h2>
        <span className="tasks-section__count" aria-hidden="true">0{tasks.length}</span>
      </div>
      <div className="task-grid">
        {tasks.map((task, index) => <Card className="task-card" key={task.title}>
          <div className="task-card__top">
            <span className="task-card__icon"><Icon name={task.icon} size={22} /></span>
            <span className="task-card__number" aria-hidden="true">0{index + 1}</span>
          </div>
          <h3>{task.title}</h3>
          <p>{task.body}</p>
          <Button className="task-card__action" variant="secondary" onClick={task.onClick} icon="arrow">{task.action}</Button>
        </Card>)}
      </div>
    </section>
  </div>;
}
