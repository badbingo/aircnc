import { render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { Session } from '@supabase/supabase-js';
import App from './App';
import { I18nProvider } from './lib/i18n';
import { rememberAcceptedHash } from './lib/unsavedChanges';
import { loadMemberships, loadProfile, observeSession, restoreSession } from './data/auth';
import { listInvitations, listMembers, listTenancies, previewInvitation } from './data/invitations';
import { getNotificationInbox, getNotificationPreferences, getNotificationUnreadCount, openNotification } from './data/notifications';
import { listMessageConversations } from './data/messages';
import { listManagedListings } from './data/marketplace';
import { createPropertyWithUnit } from './data/portfolio';
import { translateProperty } from './features/properties/propertyCopy';
import type { Membership } from './domain/auth';

const session = { user: { id: 'user-guard', email: 'guard@example.com' } } as Session;
const membership: Membership = {
  membership_id: 'membership-a', property_id: 'property-a', property_name: 'Maple',
  unit_id: 'unit-a', unit_name: 'Main House', tenancy_id: null,
  role: 'landlord', status: 'active', joined_at: null,
};

vi.mock('./data/auth', async importOriginal => ({
  ...await importOriginal<typeof import('./data/auth')>(),
  restoreSession: vi.fn(),
  observeSession: vi.fn(),
  loadMemberships: vi.fn(),
  loadProfile: vi.fn(),
}));
vi.mock('./data/invitations', async importOriginal => ({
  ...await importOriginal<typeof import('./data/invitations')>(),
  listInvitations: vi.fn(), listMembers: vi.fn(), listTenancies: vi.fn(), previewInvitation: vi.fn(),
}));
vi.mock('./data/notifications', async importOriginal => ({
  ...await importOriginal<typeof import('./data/notifications')>(),
  getNotificationInbox: vi.fn(), getNotificationPreferences: vi.fn(), getNotificationUnreadCount: vi.fn(), openNotification: vi.fn(),
}));
vi.mock('./data/messages', async importOriginal => ({
  ...await importOriginal<typeof import('./data/messages')>(),
  listMessageConversations: vi.fn(),
}));
vi.mock('./data/marketplace', async importOriginal => ({
  ...await importOriginal<typeof import('./data/marketplace')>(),
  listManagedListings: vi.fn(),
}));
vi.mock('./data/portfolio', async importOriginal => ({
  ...await importOriginal<typeof import('./data/portfolio')>(),
  listIncompleteOwnedProperties: vi.fn(async () => []),
  createPropertyWithUnit: vi.fn(),
}));
vi.mock('./data/propertyV2', async importOriginal => ({
  ...await importOriginal<typeof import('./data/propertyV2')>(),
  loadPrivateDetails: vi.fn(async () => null),
}));
vi.mock('./features/properties/PropertyHub', async () => {
  const { PrivateDetailsPanel } = await import('./features/properties/PrivateDetailsPanel');
  return {
    PropertyHub: ({ initialSection, onDirtyChange }: { initialSection: string; onDirtyChange?: (form: 'private', dirty: boolean) => void }) => {
      if (initialSection !== 'private') return <div>Property section: {initialSection}{initialSection === 'repairs' && <span>Request focus from notification</span>}</div>;
      return <PrivateDetailsPanel
        propertyId="property-a"
        language="en"
        t={key => translateProperty('en', key)}
        onDirtyChange={dirty => onDirtyChange?.('private', dirty)}
      />;
    },
  };
});
vi.mock('./features/marketplace/MarketPage', async () => {
  const { useState } = await import('react');
  const { useUnsavedChanges } = await import('./lib/unsavedChanges');
  return {
    MarketPage: () => {
      const [dirty, setDirty] = useState(false);
      useUnsavedChanges(dirty);
      return <div>
        <h1>Public market fixture</h1>
        <input aria-label="Application draft" onChange={event => setDirty(event.target.value.length > 0)} />
        <a href="#/properties?property=property-a&unit=unit-a&section=private">Back to dirty home</a>
      </div>;
    },
  };
});

const homeHash = '#/properties?property=property-a&unit=unit-a&section=private';

function emitHashChange(hash: string) {
  history.replaceState(null, '', `${location.pathname}${location.search}${hash}`);
  window.dispatchEvent(new HashChangeEvent('hashchange'));
}

async function openDirtyPrivateForm(user: ReturnType<typeof userEvent.setup>) {
  await screen.findByLabelText('Private note');
  const input = screen.getByLabelText('Private note');
  await user.type(input, 'Do not lose this draft');
  await waitFor(() => expect(input).toHaveValue('Do not lose this draft'));
  return input;
}

beforeEach(() => {
  sessionStorage.clear();
  history.replaceState(null, '', `${location.pathname}${location.search}${homeHash}`);
  rememberAcceptedHash(homeHash);
  vi.clearAllMocks();
  vi.mocked(restoreSession).mockResolvedValue(session);
  vi.mocked(observeSession).mockReturnValue(() => undefined);
  vi.mocked(loadMemberships).mockResolvedValue([membership]);
  vi.mocked(loadProfile).mockResolvedValue({ id: session.user.id, display_name: 'Guard User', preferred_language: 'en' });
  vi.mocked(listInvitations).mockResolvedValue([]);
  vi.mocked(listMembers).mockResolvedValue([]);
  vi.mocked(listTenancies).mockResolvedValue([]);
  vi.mocked(getNotificationInbox).mockResolvedValue([]);
  vi.mocked(getNotificationPreferences).mockResolvedValue([]);
  vi.mocked(getNotificationUnreadCount).mockResolvedValue(0);
  vi.mocked(listMessageConversations).mockResolvedValue([]);
  vi.mocked(listManagedListings).mockResolvedValue([]);
});

describe('App + Home + real private-details cross-application guard', () => {
  it('restores the complete URL and input on cancel, then leaves once on discard', async () => {
    const user = userEvent.setup();
    render(<I18nProvider><App /></I18nProvider>);
    await openDirtyPrivateForm(user);

    emitHashChange('#/market');
    const keepEditing = await screen.findByRole('button', { name: 'Keep editing' });
    expect(screen.getAllByRole('alertdialog')).toHaveLength(1);
    expect(location.hash).toBe(homeHash);
    await user.click(keepEditing);
    expect(screen.queryByRole('alertdialog')).not.toBeInTheDocument();
    expect(location.hash).toBe(homeHash);
    expect(screen.getByLabelText('Private note')).toHaveValue('Do not lose this draft');
    expect(screen.queryByRole('heading', { name: 'Public market fixture' })).not.toBeInTheDocument();

    emitHashChange('#/market');
    await screen.findByRole('alertdialog');
    await user.click(screen.getByRole('button', { name: 'Discard & leave' }));
    expect(await screen.findByRole('heading', { name: 'Public market fixture' })).toBeInTheDocument();
    expect(location.hash).toBe('#/market');
    expect(screen.queryByRole('alertdialog')).not.toBeInTheDocument();
  });

  it('guards browser back to market and preserves the dirty form on cancel', async () => {
    history.replaceState(null, '', `${location.pathname}${location.search}#/market`);
    history.pushState(null, '', `${location.pathname}${location.search}${homeHash}`);
    rememberAcceptedHash(homeHash);
    const user = userEvent.setup();
    render(<I18nProvider><App /></I18nProvider>);
    await openDirtyPrivateForm(user);

    history.back();
    await screen.findByRole('alertdialog', undefined, { timeout: 5000 });
    expect(screen.getAllByRole('alertdialog')).toHaveLength(1);
    expect(location.hash).toBe(homeHash);
    await user.click(screen.getByRole('button', { name: 'Keep editing' }));
    expect(screen.getByLabelText('Private note')).toHaveValue('Do not lose this draft');
    expect(location.hash).toBe(homeHash);
    expect(screen.queryByRole('heading', { name: 'Public market fixture' })).not.toBeInTheDocument();
  });

  it('guards notification navigation with one dialog and resumes the same target after discard', async () => {
    const notice = {
      id: 'notice-maintenance', category: 'maintenance', kind: 'maintenance.submitted',
      title_key: 'notification.title.maintenance', body_key: 'notification.body.maintenance.submitted',
      body_params: { reference: 'MR-42' }, resource_type: 'maintenance_request', resource_id: 'request-42',
      tenancy_id: null, unit_id: 'unit-a', read_at: null, created_at: '2026-12-09T00:00:00Z', can_open: true,
    };
    vi.mocked(getNotificationInbox).mockResolvedValue([notice]);
    vi.mocked(openNotification).mockResolvedValue({ ...notice, read_at: '2026-12-09T00:01:00Z' });
    const user = userEvent.setup();
    render(<I18nProvider><App /></I18nProvider>);
    await openDirtyPrivateForm(user);

    await user.click(within(screen.getByRole('banner')).getByRole('button', { name: /Notifications/ }));
    await user.click(await screen.findByRole('button', { name: /Maintenance request MR-42/ }));
    await screen.findByRole('alertdialog');
    expect(screen.getAllByRole('alertdialog')).toHaveLength(1);
    await user.click(screen.getByRole('button', { name: 'Keep editing' }));
    expect(screen.getByLabelText('Private note')).toHaveValue('Do not lose this draft');
    expect(screen.queryByText('Property section: repairs')).not.toBeInTheDocument();
    expect(location.hash).toContain('section=private');

    await user.click(within(screen.getByRole('banner')).getByRole('button', { name: /Notifications/ }));
    await user.click(await screen.findByRole('button', { name: /Maintenance request MR-42/ }));
    await screen.findByRole('alertdialog');
    await user.click(screen.getByRole('button', { name: 'Discard & leave' }));
    expect(await screen.findByText('Property section: repairs')).toBeInTheDocument();
    expect(location.hash).toContain('section=repairs');
    expect(screen.queryByRole('alertdialog')).not.toBeInTheDocument();
  });

  it('keeps dirty protection after confirming an unroutable hash that cannot replace the form', async () => {
    const user = userEvent.setup();
    render(<I18nProvider><App /></I18nProvider>);
    await openDirtyPrivateForm(user);
    const previousHash = location.hash;

    emitHashChange('#/definitely-not-a-route');
    await screen.findByRole('alertdialog');
    await user.click(screen.getByRole('button', { name: 'Discard & leave' }));
    await waitFor(() => expect(screen.queryByRole('alertdialog')).not.toBeInTheDocument());
    expect(screen.getByLabelText('Private note')).toHaveValue('Do not lose this draft');
    expect(location.hash).toBe(previousHash);

    emitHashChange('#/market');
    expect(await screen.findByRole('alertdialog')).toBeInTheDocument();
    expect(screen.getByLabelText('Private note')).toBeInTheDocument();
  });

  it('opens the captured invitation target after confirming discard', async () => {
    vi.mocked(previewInvitation).mockResolvedValue({
      status: 'not_found', unit_name: null, property_name: null,
      property_city: null, invited_email_hint: null, expires_at: null,
    });
    const user = userEvent.setup();
    render(<I18nProvider><App /></I18nProvider>);
    await openDirtyPrivateForm(user);

    emitHashChange('#/invite?token=invite-fixture-token');
    await screen.findByRole('alertdialog');
    await user.click(screen.getByRole('button', { name: 'Discard & leave' }));

    await waitFor(() => {
      expect(previewInvitation).toHaveBeenCalledWith('invite-fixture-token');
      expect(location.hash).toBe('#/invite?token=invite-fixture-token');
    });
    expect(screen.queryByLabelText('Private note')).not.toBeInTheDocument();
    expect(screen.queryByRole('alertdialog')).not.toBeInTheDocument();
  });

  it('restores the last valid Home hash after an unknown hash preceded editing', async () => {
    const user = userEvent.setup();
    render(<I18nProvider><App /></I18nProvider>);
    await screen.findByLabelText('Private note');

    emitHashChange('#/definitely-not-a-route');
    await waitFor(() => expect(location.hash).toBe('#/definitely-not-a-route'));
    const input = await openDirtyPrivateForm(user);

    emitHashChange('#/market');
    await screen.findByRole('alertdialog');
    await user.click(screen.getByRole('button', { name: 'Keep editing' }));

    await waitFor(() => expect(location.hash).toBe(homeHash));
    expect(input).toHaveValue('Do not lose this draft');
    expect(screen.getByLabelText('Private note')).toBeInTheDocument();
  });

  it('restores the market listing URL when a confirmed external-form discard targets an unknown hash', async () => {
    const marketHash = '#/market?listing=11111111-1111-4111-8111-111111111111';
    history.replaceState(null, '', `${location.pathname}${location.search}${marketHash}`);
    rememberAcceptedHash(marketHash);
    const user = userEvent.setup();
    render(<I18nProvider><App /></I18nProvider>);
    const input = await screen.findByLabelText('Application draft');
    await user.type(input, 'Preserve this application');
    const confirmSpy = vi.spyOn(window, 'confirm').mockReturnValue(true);

    try {
      emitHashChange('#/definitely-not-a-route');
      await waitFor(() => expect(location.hash).toBe(marketHash));
      expect(confirmSpy).toHaveBeenCalledTimes(1);
      expect(screen.getByLabelText('Application draft')).toHaveValue('Preserve this application');
      expect(screen.getByRole('heading', { name: 'Public market fixture' })).toBeInTheDocument();
    } finally {
      confirmSpy.mockRestore();
    }
  });

  it('restores browser history without a discard prompt while creation is in flight', async () => {
    let rejectCreate: ((cause: unknown) => void) | undefined;
    vi.mocked(createPropertyWithUnit).mockReturnValueOnce(new Promise((_resolve, reject) => { rejectCreate = reject; }));
    const portfolioHash = '#/properties';
    history.replaceState(null, '', `${location.pathname}${location.search}#/market`);
    history.pushState(null, '', `${location.pathname}${location.search}${portfolioHash}`);
    rememberAcceptedHash(portfolioHash);
    const user = userEvent.setup();
    render(<I18nProvider><App /></I18nProvider>);
    await user.click(await screen.findByRole('button', { name: 'Add property' }));
    await user.type(screen.getByLabelText('Property name'), 'App in-flight');
    await user.click(screen.getByRole('radio', { name: 'Multi-unit' }));
    await user.type(screen.getByLabelText('First unit name'), 'Unit One');
    await user.click(screen.getByRole('button', { name: 'Create property & unit' }));
    await waitFor(() => expect(screen.getByRole('button', { name: 'Cancel' })).toBeDisabled());

    history.back();
    await waitFor(() => expect(location.hash).toBe(portfolioHash));
    expect(screen.queryByRole('alertdialog')).not.toBeInTheDocument();
    expect(screen.getByLabelText('Property name')).toHaveValue('App in-flight');

    rejectCreate?.({ name: 'PropertyUnitCreationError', message: 'network failed', propertyId: 'property-a', unitId: 'unit-operation' });
    await waitFor(() => expect(screen.getByRole('button', { name: 'Cancel' })).toBeEnabled());
  });

  it('guards an in-app Market button without a hash race', async () => {
    const user = userEvent.setup();
    render(<I18nProvider><App /></I18nProvider>);
    await openDirtyPrivateForm(user);
    const primaryNavigation = screen.getByRole('navigation', { name: 'Primary navigation' });
    await user.click(within(primaryNavigation).getByRole('button', { name: 'Market' }));
    await screen.findByRole('alertdialog');
    await user.click(screen.getByRole('button', { name: 'Keep editing' }));
    expect(screen.getByLabelText('Private note')).toHaveValue('Do not lose this draft');
    expect(location.hash).toBe(homeHash);

    await user.click(within(primaryNavigation).getByRole('button', { name: 'Market' }));
    await user.click(await screen.findByRole('button', { name: 'Discard & leave' }));
    expect(await screen.findByRole('heading', { name: 'Public market fixture' })).toBeInTheDocument();
  });
});
