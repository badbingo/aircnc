import { useI18n, type CopyKey } from '../../lib/i18n';
import type { Role } from '../../domain/types';
import { Badge, Button, Card, SectionTitle } from '../../components/ui';
import { Icon } from '../../components/Icon';

export function RolePreview({ role, onBack }: { role: Role; onBack: () => void }) {
  const { t } = useI18n();
  const c = (key: CopyKey) => t(key);
  const isLandlord = role === 'landlord';

  return <main className="app-shell preview-screen">
    <div className="preview-top"><span className="preview-chip"><span />{c('preview.sample')}</span><button className="text-button" onClick={onBack}>{c('preview.backToRoles')}</button></div>
    <header className="preview-header">
      <div className="avatar" aria-hidden="true">{isLandlord ? 'O' : 'J'}</div>
      <div><h1>{c(isLandlord ? 'preview.landlordGreeting' : 'preview.tenantGreeting')}</h1><p>{c(isLandlord ? 'preview.landlordSubtitle' : 'preview.tenantSubtitle')}</p></div>
      <button className="icon-button" aria-label={c('common.notifications')}><Icon name="bell" size={20} /></button>
    </header>

    {isLandlord ? <>
      <div className="metric-grid">
        <Card className="metric-card"><span>{c('preview.portfolio')}</span><strong>2</strong><small>{c('preview.portfolioSummary')}</small></Card>
        <Card className="metric-card metric-card--accent"><span>{c('preview.repairRequest')}</span><strong>1</strong><small>{c('preview.updatedMinutes')}</small></Card>
      </div>
      <SectionTitle title={c('preview.portfolio')} action={<button className="icon-button icon-button--small" aria-label={c('common.addUnit')}><Icon name="plus" size={18} /></button>} />
      <div className="unit-list">
        <Card className="unit-card">
          <span className="unit-icon"><Icon name="home" /></span>
          <div className="unit-card__body"><h3>{c('preview.mainHouse')}</h3><p>1234 La Jolla Ave · San Diego</p><Badge tone="success">{c('preview.occupied')}</Badge></div>
          <Icon name="chevron" size={18} />
        </Card>
        <Card className="unit-card">
          <span className="unit-icon unit-icon--warm"><Icon name="building" /></span>
          <div className="unit-card__body"><h3>{c('preview.adu')}</h3><p>1234 La Jolla Ave · San Diego</p><Badge>{c('preview.vacant')}</Badge></div>
          <Icon name="chevron" size={18} />
        </Card>
      </div>
    </> : <>
      <Card className="tenant-home-card">
        <div className="tenant-home-card__art" aria-hidden="true"><Icon name="home" size={44} /><span /></div>
        <div><span>{c('preview.landlordContact')}</span><h2>{c('preview.mainHouse')}</h2><p>{c('preview.tenantName')}</p></div>
        <Badge tone="success">{c('preview.occupied')}</Badge>
      </Card>
      <div className="tenant-actions">
        <button><Icon name="home" /><span>{c('preview.sharedProfile')}</span><small>{c('preview.homeInfo')}</small><Icon name="chevron" size={17} /></button>
        <button><Icon name="wrench" /><span>{c('preview.repairHistory')}</span><small>{c('preview.repairCount')}</small><Badge tone="info">{c('preview.updatedMinutes')}</Badge></button>
      </div>
    </>}

    <SectionTitle title={c('preview.messages')} />
    <Card className="message-preview">
      <span className="avatar avatar--small" aria-hidden="true">{isLandlord ? 'J' : 'O'}</span>
      <div><h3>{isLandlord ? 'Jessica' : 'Owen'}</h3><p>{c('preview.messageBody')}</p></div>
      <span className="unread-dot" />
    </Card>
    <Button variant="secondary" fullWidth onClick={onBack}>{c('preview.backToRoles')}</Button>
  </main>;
}
