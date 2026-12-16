import { useCallback, useEffect, useRef, useState, type FormEvent } from 'react';
import type { Session } from '@supabase/supabase-js';
import { Button, Card, StatePanel } from '../../components/ui';
import {
  canWithdrawApplication,
  cleanApplicationAnswers,
  getApplicationFormForListing,
  listApplicationStatusEvents,
  listMyApplications,
  newClientId,
  submitApplication,
  transitionApplication,
  validateApplicationAnswers,
  type ApplicationAnswers,
  type ApplicationForm,
  type ApplicationRecord,
  type ApplicationStatusEvent,
} from '../../data/marketplace';
import { useI18n } from '../../lib/i18n';
import { useMarketCopy } from './marketCopy';
import { useUnsavedChanges } from '../../lib/unsavedChanges';
import {
  AnswerList,
  DisclosurePanel,
  formatMarketDate,
  MarketError,
  MessagesPanel,
  StatusBadge,
} from './marketplaceUi';

function FieldInput({ field, value, error, onChange }: {
  field: ApplicationForm['fields'][number];
  value: unknown;
  error?: string;
  onChange: (value: unknown) => void;
}) {
  const t = useMarketCopy();
  const id = `application-field-${field.key}`;
  const describedBy = error ? `${id}-error` : undefined;
  const common = {
    id, name: field.key, required: field.required, 'aria-invalid': Boolean(error),
    'aria-describedby': describedBy,
  };
  let input;
  if (field.type === 'textarea') {
    input = <textarea {...common} rows={4} maxLength={10000} value={typeof value === 'string' ? value : ''} onChange={event => onChange(event.target.value)} />;
  } else if (field.type === 'select') {
    input = <select {...common} value={typeof value === 'string' ? value : ''} onChange={event => onChange(event.target.value)}>
      <option value="">{t('market.any')}</option>
      {field.options.map(option => <option key={option} value={option}>{option}</option>)}
    </select>;
  } else if (field.type === 'multiselect') {
    const selected = Array.isArray(value) ? value : [];
    input = <div className="market-checks" role="group" aria-labelledby={`${id}-label`}>
      {field.options.map(option => <label key={option}>
        <input
          type="checkbox"
          checked={selected.includes(option)}
          onChange={() => onChange(selected.includes(option) ? selected.filter(item => item !== option) : [...selected, option])}
        />{option}
      </label>)}
    </div>;
  } else {
    input = <input
      {...common}
      type={field.type === 'number' ? 'number' : field.type === 'date' ? 'date' : 'text'}
      step={field.type === 'number' ? 'any' : undefined}
      maxLength={field.type === 'text' ? 2000 : undefined}
      value={typeof value === 'string' || typeof value === 'number' ? value : ''}
      onChange={event => onChange(field.type === 'number' ? (event.target.value === '' ? '' : Number(event.target.value)) : event.target.value)}
    />;
  }
  return <div className={`market-field ${error ? 'market-field--invalid' : ''}`}>
    <div className="market-field__label">
      <label id={`${id}-label`} htmlFor={field.type === 'multiselect' ? undefined : id}>{field.label}</label>
      <span>{t(field.required ? 'market.required' : 'market.optional')}</span>
    </div>
    {input}
    {error && <small id={`${id}-error`} role="alert">{t(error === 'required' ? 'market.errorRequired' : error === 'unknown' ? 'market.answerUnknown' : 'market.errorInvalid')}</small>}
  </div>;
}

export function ApplicationFormPanel({ session, listingId, existing, onSignIn, onSubmitted }: {
  session: Session | null;
  listingId: string;
  existing?: ApplicationRecord | null;
  onSignIn?: () => void;
  onSubmitted?: (application: ApplicationRecord) => void;
}) {
  const t = useMarketCopy();
  const [form, setForm] = useState<ApplicationForm | null>(null);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState<unknown>(null);
  const [answers, setAnswers] = useState<ApplicationAnswers>({});
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [submitError, setSubmitError] = useState<unknown>(null);
  const [busy, setBusy] = useState(false);
  const clientSubmissionId = useRef(newClientId());
  const inFlight = useRef(false);
  const [submitted, setSubmitted] = useState<ApplicationRecord | null>(existing ?? null);
  const dirty = !submitted && Object.values(answers).some(value => Array.isArray(value) ? value.length > 0 : value !== '' && value !== null && value !== undefined);
  useUnsavedChanges(dirty);

  const load = useCallback(async () => {
    setLoading(true);
    setLoadError(null);
    try { setForm(await getApplicationFormForListing(listingId)); }
    catch (cause) { setLoadError(cause); }
    finally { setLoading(false); }
  }, [listingId]);

  useEffect(() => {
    setSubmitted(existing ?? null);
    if (!existing) void load();
    else setLoading(false);
  }, [existing, load]);

  if (submitted) return <ApplicantApplicationDetail initialApplication={submitted} onChanged={next => { setSubmitted(next); onSubmitted?.(next); }} />;

  if (!session) return <Card className="market-application-signin">
    <h3>{t('market.signInToApply')}</h3>
    <p>{t('market.signInHelp')}</p>
    <p className="market-help">{t('market.applicationPrivacy')}</p>
    {onSignIn && <Button type="button" onClick={onSignIn}>{t('market.signInToApply')}</Button>}
  </Card>;

  if (loading) return <p className="market-muted" role="status">{t('market.applicationLoading')}</p>;
  if (loadError) return <MarketError error={loadError} onRetry={() => void load()} />;
  if (!form) return <StatePanel tone="warning" icon="bell" title={t('market.applicationUnavailable')} body={t('market.applicationPrivacy')} />;

  async function submit(event: FormEvent) {
    event.preventDefault();
    if (!form || inFlight.current || !session) return;
    const validation = validateApplicationAnswers(form, answers);
    setErrors(validation);
    setSubmitError(null);
    if (Object.keys(validation).length) { setSubmitError(new Error('invalid_application_answers')); return; }
    inFlight.current = true;
    setBusy(true);
    try {
      const application = await submitApplication({
        session, listingId, form, answers,
        clientSubmissionId: clientSubmissionId.current,
      });
      setSubmitted(application);
      onSubmitted?.(application);
    } catch (cause) { setSubmitError(cause); }
    finally { inFlight.current = false; setBusy(false); }
  }

  return <Card className="market-application-form" data-testid="application-form">
    <h3>{t('market.apply')}</h3>
    <p className="market-privacy" role="note">{t('market.applicationPrivacy')}</p>
    {form.fields.length === 0 && <p className="market-muted">{t('market.noFormFields')}</p>}
    <form onSubmit={submit} noValidate>
      {form.fields.map(field => <FieldInput
        key={field.key}
        field={field}
        value={answers[field.key]}
        error={errors[field.key]}
        onChange={value => {
          setAnswers(current => ({ ...current, [field.key]: value }));
          setErrors(current => {
            if (!current[field.key]) return current;
            const next = { ...current };
            delete next[field.key];
            return next;
          });
        }}
      />)}
      {submitError != null && <MarketError compact error={submitError} />}
      <Button type="submit" disabled={busy}>{busy ? t('market.submitting') : t('market.submitApplication')}</Button>
    </form>
  </Card>;
}

export function StatusTimeline({ applicationId }: { applicationId: string }) {
  const t = useMarketCopy();
  const { language } = useI18n();
  const [events, setEvents] = useState<ApplicationStatusEvent[]>([]);
  const [error, setError] = useState<unknown>(null);
  const load = useCallback(async () => {
    try { setEvents(await listApplicationStatusEvents(applicationId)); }
    catch (cause) { setError(cause); }
  }, [applicationId]);
  useEffect(() => { void load(); }, [load]);
  return <section className="market-subsection">
    <h4>{t('market.statusTimeline')}</h4>
    {error ? <MarketError compact error={error} onRetry={() => void load()} /> : <ol className="market-timeline">
      {events.map(event => <li key={event.id}>
        <StatusBadge status={event.to_status} />
        <time dateTime={event.created_at}>{formatMarketDate(event.created_at, language, true)}</time>
      </li>)}
    </ol>}
  </section>;
}

export function ApplicantApplicationDetail({ initialApplication, onChanged, onOpenListing }: {
  initialApplication: ApplicationRecord;
  onChanged?: (application: ApplicationRecord) => void;
  onOpenListing?: (listingId: string) => void;
}) {
  const t = useMarketCopy();
  const [application, setApplication] = useState(initialApplication);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>(null);
  const [notice, setNotice] = useState('');
  useEffect(() => setApplication(initialApplication), [initialApplication]);

  async function withdraw() {
    if (!window.confirm(t('market.withdrawConfirm'))) return;
    setBusy(true);
    setError(null);
    try {
      const next = await transitionApplication(application.id, 'withdrawn');
      setApplication(next);
      onChanged?.(next);
      setNotice(t('market.withdrawn'));
    } catch (cause) { setError(cause); }
    finally { setBusy(false); }
  }

  return <Card className="market-application-success" data-testid="applicant-application">
    <div className="market-success-heading">
      <span className="market-success-check" aria-hidden="true">✓</span>
      <div><h3>{t(application.status === 'accepted' ? 'market.accepted' : 'market.applicationSent')}</h3><p>{t(application.status === 'accepted' ? 'market.acceptedHint' : 'market.applicationSentBody')}</p></div>
      <StatusBadge status={application.status} />
    </div>
    <p className="market-reference"><span>{t('market.applicationId')}</span><code>{application.id}</code></p>
    {notice && <p className="form-success" role="status">{notice}</p>}
    {(application.status === 'rejected' || application.status === 'withdrawn') && <p className="market-help">{t('market.offersRevokedOnClose')}</p>}
    {error != null && <MarketError compact error={error} />}
    {canWithdrawApplication(application.status) && <Button type="button" variant="secondary" disabled={busy} onClick={() => void withdraw()}>{t('market.withdrawApplication')}</Button>}
    <section className="market-subsection">
      <h4>{t('market.submittedAnswers')}</h4>
      <AnswerList answers={application.answers} snapshot={application.form_snapshot} />
    </section>
    <MessagesPanel applicationId={application.id} viewerId={application.applicant_id} viewerRole="applicant" status={application.status} />
    <DisclosurePanel applicationId={application.id} role="applicant" status={application.status} />
    <StatusTimeline applicationId={application.id} />
    {onOpenListing && <Button type="button" variant="ghost" onClick={() => onOpenListing(application.listing_id)}>{t('market.viewListing')}</Button>}
  </Card>;
}

export function MyApplications({ session, onOpenListing, onSignIn }: {
  session: Session | null;
  onOpenListing?: (listingId: string) => void;
  onSignIn?: () => void;
}) {
  const t = useMarketCopy();
  const { language } = useI18n();
  const [applications, setApplications] = useState<ApplicationRecord[]>([]);
  const [loading, setLoading] = useState(Boolean(session));
  const [error, setError] = useState<unknown>(null);
  const [selectedId, setSelectedId] = useState<string | null>(null);

  const load = useCallback(async () => {
    if (!session) { setLoading(false); return; }
    setLoading(true);
    setError(null);
    try { setApplications(await listMyApplications()); }
    catch (cause) { setError(cause); }
    finally { setLoading(false); }
  }, [session?.user.id]);

  useEffect(() => { void load(); }, [load]);

  if (!session) return <Card><h2>{t('market.myApplications')}</h2><p>{t('market.notSignedIn')}</p>{onSignIn && <Button onClick={onSignIn}>{t('market.signInToApply')}</Button>}</Card>;
  if (loading) return <p role="status">{t('market.loadingWorkspace')}</p>;
  if (error) return <MarketError error={error} onRetry={() => void load()} />;

  return <section className="market-my-applications">
    <header className="market-section-heading"><div><span className="eyebrow">AIRCNC</span><h2>{t('market.myApplications')}</h2><p>{t('market.myApplicationsSubtitle')}</p></div><Button variant="secondary" onClick={() => void load()}>{t('market.reload')}</Button></header>
    {applications.length === 0 ? <StatePanel icon="home" title={t('market.myApplications')} body={t('market.noMyApplications')} /> : <div className="market-application-list">
      {applications.map(application => <Card key={application.id} className="market-application-row">
        <button type="button" className="market-application-row__summary" aria-expanded={selectedId === application.id} onClick={() => setSelectedId(current => current === application.id ? null : application.id)}>
          <span><strong>{application.listing_id.slice(0, 8)}</strong><small>{t('market.submitted', { date: formatMarketDate(application.submitted_at, language) })}</small></span>
          <StatusBadge status={application.status} />
          <span>{selectedId === application.id ? t('market.closeApplication') : t('market.openApplication')}</span>
        </button>
        {selectedId === application.id && <ApplicantApplicationDetail
          initialApplication={application}
          onChanged={next => setApplications(current => current.map(row => row.id === next.id ? next : row))}
          onOpenListing={onOpenListing}
        />}
      </Card>)}
    </div>}
  </section>;
}

// Re-exported for tests and callers that need the exact cleaned payload.
export { cleanApplicationAnswers };
