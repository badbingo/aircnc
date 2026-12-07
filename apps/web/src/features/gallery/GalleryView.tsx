import { useI18n } from '../../lib/i18n';
import { Brand, Button, Card, LanguageToggle, SectionTitle, StatePanel, Field, Badge } from '../../components/ui';

export function GalleryView({ onBack }: { onBack: () => void }) {
  const { t } = useI18n();
  return <main className="app-shell gallery-screen">
    <header className="gallery-header"><Brand compact /><LanguageToggle /></header>
    <button className="text-button gallery-back" onClick={onBack}>← {t('gallery.backToWelcome')}</button>
    <SectionTitle eyebrow="HOME PILOT / UI FOUNDATION" title={t('gallery.title')} />
    <p className="gallery-subtitle">{t('gallery.subtitle')}</p>

    <Card className="gallery-section">
      <h3>{t('gallery.buttons')}</h3>
      <div className="gallery-row"><Button>{t('gallery.primary')}</Button><Button variant="secondary">{t('gallery.secondary')}</Button></div>
    </Card>

    <Card className="gallery-section">
      <h3>{t('gallery.states')}</h3>
      <div className="badge-row"><Badge tone="info">{t('gallery.badgeNew')}</Badge><Badge tone="warning">{t('gallery.badgeProgress')}</Badge><Badge tone="success">{t('gallery.badgeResolved')}</Badge></div>
      <div className="state-stack">
        <StatePanel tone="neutral" icon="wrench" title={t('gallery.emptyTitle')} body={t('gallery.emptyBody')} />
        <StatePanel tone="danger" icon="bell" title={t('gallery.errorTitle')} body={t('gallery.errorBody')} action={<Button variant="ghost">{t('common.retry')}</Button>} />
      </div>
    </Card>

    <Card className="gallery-section">
      <h3>{t('gallery.form')}</h3>
      <Field label={t('gallery.fieldLabel')} placeholder={t('gallery.fieldPlaceholder')} help={t('gallery.fieldHelp')} />
    </Card>
    <Card className="gallery-section gallery-long-text"><p>{t('gallery.longTextPreview')}</p></Card>
    <Button variant="secondary" fullWidth onClick={onBack}>{t('gallery.backToWelcome')}</Button>
  </main>;
}
