import { render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { StrictMode, type ComponentProps } from 'react';
import type { Session } from '@supabase/supabase-js';
import { HomeView } from './HomeView';
import { I18nProvider } from '../../lib/i18n';
import { loadMemberships, loadProfile, signOut, updateProfile } from '../../data/auth';
import type { Membership } from '../../domain/auth';
import { listInvitations, listMembers, listTenancies } from '../../data/invitations';
import { getNotificationInbox, getNotificationPreferences, getNotificationUnreadCount, openNotification } from '../../data/notifications';
import { listMessageConversations, type MessageConversation } from '../../data/messages';
import { createPropertyWithUnit, deletePropertySafely, deleteUnitSafely, listIncompleteOwnedProperties, listPropertyUnits, PropertyUnitCreationError } from '../../data/portfolio';
import { filterProperties, groupProperties, usageState } from '../../domain/portfolio';

vi.mock('../../data/messages', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/messages')>(),
  listMessageConversations: vi.fn(),
}));

vi.mock('../../data/notifications', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/notifications')>(),
  getNotificationInbox: vi.fn(),
  getNotificationPreferences: vi.fn(),
  getNotificationUnreadCount: vi.fn(),
  openNotification: vi.fn(),
  markAllNotificationsRead: vi.fn(),
  setNotificationPreference: vi.fn(),
}));

vi.mock('../messages/Messages', () => ({
  Messages: ({ tenancyId, propertyId, unitId, overview, focusNonce, onUnreadSummary, onTenancyUnavailable, autoSelectFirst }: {
    tenancyId?: string | null;
    propertyId?: string;
    unitId?: string | null;
    overview?: boolean;
    focusNonce?: number;
    onUnreadSummary?: (summary: { total: number; byUnit: Record<string, number> }) => void;
    onTenancyUnavailable?: (tenancyId: string) => void;
    autoSelectFirst?: boolean;
  }) =>
    <div data-testid="messages-stub" data-tenancy={tenancyId ?? ''} data-property-id={propertyId ?? ''} data-unit-id={unitId ?? ''} data-overview={overview ? 'true' : 'false'} data-nonce={focusNonce ?? 0} data-auto-select={autoSelectFirst === false ? 'false' : 'true'}>
      <button type="button" onClick={() => onUnreadSummary?.({ total: 0, byUnit: {} })}>Mark messages read</button>
      <button type="button" onClick={() => tenancyId && onTenancyUnavailable?.(tenancyId)}>Simulate unavailable tenancy</button>
    </div>,
}));

vi.mock('../maintenance/Maintenance', () => ({
  Maintenance: ({ requestFocus, propertyId, unitId, overview }: { requestFocus?: { requestId: string; nonce: number } | null; propertyId?: string; unitId?: string | null; overview?: boolean }) =>
    <div data-testid="maintenance-stub" data-request={requestFocus?.requestId ?? ''} data-property-id={propertyId ?? ''} data-unit-id={unitId ?? ''} data-overview={overview ? 'true' : 'false'} data-nonce={requestFocus?.nonce ?? 0} />,
}));

vi.mock('../invitations/InvitationManager', () => ({
  InvitationManager: () => <div data-testid="invitations-stub" />,
}));

vi.mock('../properties/PropertyV2Workspace', () => ({
  PropertyV2Workspace: ({ initialTab, onDirtyChange }: { initialTab: string; onDirtyChange?: (dirty: boolean) => void }) =>
    <div data-testid="property-v2-stub" data-tab={initialTab}>
      {initialTab === 'private' && <input aria-label="Private note" onChange={event => onDirtyChange?.(event.target.value.length > 0)} />}
    </div>,
}));

vi.mock('../../data/auth', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/auth')>(),
  loadMemberships: vi.fn(),
  loadProfile: vi.fn(),
  signOut: vi.fn(),
  updateProfile: vi.fn(),
}));

vi.mock('../../data/portfolio', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/portfolio')>(),
  createPropertyWithUnit: vi.fn(),
  listIncompleteOwnedProperties: vi.fn(),
  listPropertyUnits: vi.fn(),
  deletePropertySafely: vi.fn(),
  deleteUnitSafely: vi.fn(),
}));

vi.mock('../../data/invitations', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/invitations')>(),
  listInvitations: vi.fn(),
  listMembers: vi.fn(),
  listTenancies: vi.fn(),
}));

vi.mock('../../data/propertyV2', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/propertyV2')>(),
  loadPrivateDetails: vi.fn(async () => null),
}));

const memberships: Membership[] = [
  { membership_id: 'landlord-membership', property_id: 'property-a', property_name: 'Maple Property', unit_id: 'unit-a', unit_name: 'Main House', tenancy_id: null, role: 'landlord', status: 'active', joined_at: null },
  { membership_id: 'tenant-membership', property_id: 'property-b', property_name: 'Oak Property', unit_id: 'unit-b', unit_name: 'Garden ADU', tenancy_id: 'tenancy-b', role: 'tenant', status: 'active', joined_at: null },
];
const session = { user: { id: 'user-1', email: 'dual@example.com' } } as Session;

function messageConversation(unitId: string, tenancyId: string, unread: number): MessageConversation {
  return {
    tenancy: { id: tenancyId, unit_id: unitId, status: 'active' },
    property: { id: `property-${unitId}`, name: 'Property' },
    unit: { id: unitId, name: unitId },
    viewer_role: 'landlord', member_id: null, last_message: null,
    unread_count: unread, last_read_seq: 1, last_delivered_seq: 1,
  };
}

function renderHome(props: Partial<ComponentProps<typeof HomeView>> = {}) {
  const signedOut = vi.fn();
  const onOpenMarket = vi.fn();
  const onOpenInvitation = vi.fn();
  const view = render(<I18nProvider><HomeView session={session} onSignedOut={signedOut} onOpenGallery={vi.fn()} onOpenMarket={onOpenMarket} onOpenInvitation={onOpenInvitation} {...props} /></I18nProvider>);
  return { ...view, signedOut, onOpenMarket, onOpenInvitation };
}

describe('secure account home', () => {
  beforeEach(() => {
    sessionStorage.clear();
    vi.clearAllMocks();
    if (!Element.prototype.scrollIntoView) {
      Element.prototype.scrollIntoView = vi.fn();
    }
    vi.mocked(loadMemberships).mockResolvedValue(memberships);
    vi.mocked(loadProfile).mockResolvedValue({ id: 'user-1', display_name: 'Dual User', preferred_language: 'en' });
    vi.mocked(listInvitations).mockResolvedValue([]);
    vi.mocked(listTenancies).mockResolvedValue([]);
    vi.mocked(listMembers).mockResolvedValue([]);
    vi.mocked(getNotificationUnreadCount).mockResolvedValue(0);
    vi.mocked(getNotificationInbox).mockResolvedValue([]);
    vi.mocked(getNotificationPreferences).mockResolvedValue([]);
    vi.mocked(listMessageConversations).mockResolvedValue([]);
    vi.mocked(listIncompleteOwnedProperties).mockResolvedValue([]);
    vi.mocked(listPropertyUnits).mockResolvedValue([]);
    vi.mocked(deletePropertySafely).mockResolvedValue({ deleted: true, dependencies: [] });
    vi.mocked(deleteUnitSafely).mockResolvedValue({ deleted: true, dependencies: [] });
  });

  it('keeps the property scope separate from real landlord Units and counts them', () => {
    const propertyId = '505e444c-93d5-451f-9d28-d6cf7ee4d076';
    const rows: Membership[] = [
      { membership_id: propertyId, property_id: propertyId, property_name: 'La Jolla 海景房', unit_id: null, unit_name: null, tenancy_id: null, role: 'landlord', status: 'active', joined_at: null, unit_summaries: [
        { id: 'unit-1', name: '1-bed', usage_mode: 'rented', status: 'occupied' },
        { id: 'unit-2', name: '2-bed', usage_mode: 'rental_ready', status: 'available' },
      ] },
    ];
    const groups = groupProperties(rows, 'landlord');
    expect(groups).toHaveLength(1);
    expect(groups[0].memberships.map(row => row.unit_id)).toEqual(['unit-1', 'unit-2']);
    expect(groups[0].propertyMembership?.unit_id).toBeNull();
    expect(usageState(groups[0].memberships[0])).toBe('occupied');
    expect(filterProperties(groups, 'occupied', '').flatMap(group => group.memberships).map(row => row.unit_id)).toEqual(['unit-1']);
    expect(filterProperties(groups, 'all', '').flatMap(group => group.memberships)).toHaveLength(2);
  });

  it('renders both contexts and switches only the selected unit context', async () => {
    const user = userEvent.setup();
    renderHome();
    const landlord = await screen.findByTestId('membership-landlord');
    expect(landlord).toHaveAttribute('aria-pressed', 'true');
    expect(screen.getByTestId('selected-context')).toHaveTextContent('Main House');

    await user.click(screen.getByRole('button', { name: 'Tenant', pressed: false }));
    const tenant = await screen.findByTestId('membership-tenant');
    expect(tenant).toHaveAttribute('aria-pressed', 'true');
    expect(screen.getByTestId('selected-context')).toHaveTextContent('Garden ADU');
    expect(screen.getByTestId('selected-context')).toHaveTextContent('Tenant');
    expect(updateProfile).not.toHaveBeenCalled();
  });

  it('keeps a null landlord property row usable and switches to a real unit scope', async () => {
    const user = userEvent.setup();
    vi.mocked(loadMemberships).mockResolvedValue([{ ...memberships[0], unit_id: null, unit_name: null }]);
    vi.mocked(listPropertyUnits).mockResolvedValue([
      { id: 'unit-a', property_id: 'property-a', name: 'Unit A', archived_at: null },
      { id: 'unit-b', property_id: 'property-a', name: 'Unit B', archived_at: null },
    ]);
    const supabase = (await import('../../data/supabase')).getSupabase();
    vi.spyOn(supabase, 'from').mockReturnValue({
      select: vi.fn(() => ({ eq: vi.fn(() => ({ maybeSingle: vi.fn(async () => ({ data: { layout_mode: 'multi_unit' }, error: null })) })) })),
    } as never);
    renderHome({ initialRoute: { destination: 'properties', propertyId: 'property-a', section: 'repairs' } });

    const hub = await screen.findByTestId('property-hub');
    await waitFor(() => expect(hub).toHaveAttribute('data-layout-mode', 'multi_unit'));
    expect(screen.getByTestId('maintenance-stub')).toHaveAttribute('data-property-id', 'property-a');
    expect(screen.getByTestId('maintenance-stub')).toHaveAttribute('data-unit-id', '');
    expect(screen.getByTestId('maintenance-stub')).toHaveAttribute('data-overview', 'true');

    await user.selectOptions(screen.getByLabelText('Current unit'), 'unit-b');
    await waitFor(() => expect(screen.getByTestId('maintenance-stub')).toHaveAttribute('data-unit-id', 'unit-b'));
    expect(screen.getByTestId('maintenance-stub')).toHaveAttribute('data-overview', 'false');
    expect(hub).toHaveAttribute('data-unit-id', 'unit-b');
  });

  it('does not treat a whole-home null scope as a multi-unit overview', async () => {
    vi.mocked(loadMemberships).mockResolvedValue([{ ...memberships[0], unit_id: null, unit_name: null }]);
    vi.mocked(listPropertyUnits).mockResolvedValue([]);
    const supabase = (await import('../../data/supabase')).getSupabase();
    vi.spyOn(supabase, 'from').mockReturnValue({
      select: vi.fn(() => ({ eq: vi.fn(() => ({ maybeSingle: vi.fn(async () => ({ data: { layout_mode: 'whole_home' }, error: null })) })) })),
    } as never);
    renderHome({ initialRoute: { destination: 'properties', propertyId: 'property-a', section: 'messages' } });

    const hub = await screen.findByTestId('property-hub');
    await waitFor(() => expect(hub).toHaveAttribute('data-layout-mode', 'whole_home'));
    expect(hub).toHaveAttribute('data-unit-id', 'property');
    expect(screen.getByTestId('messages-stub')).toHaveAttribute('data-property-id', 'property-a');
    expect(screen.getByTestId('messages-stub')).toHaveAttribute('data-unit-id', '');
    expect(screen.getByTestId('messages-stub')).toHaveAttribute('data-overview', 'false');
  });

  it('distinguishes two units from the same property when membership_id repeats', async () => {
    const user = userEvent.setup();
    const twoUnits: Membership[] = [
      { ...memberships[0], unit_id: 'unit-a', unit_name: 'Main House' },
      { ...memberships[0], unit_id: 'unit-adu', unit_name: 'ADU' },
    ];
    vi.mocked(loadMemberships).mockResolvedValueOnce(twoUnits);
    renderHome();

    const cards = await screen.findAllByTestId('membership-landlord');
    expect(cards).toHaveLength(2);
    const mainHouse = cards.find(card => card.dataset.unitId === 'unit-a');
    const adu = cards.find(card => card.dataset.unitId === 'unit-adu');
    expect(mainHouse).toBeDefined();
    expect(adu).toBeDefined();
    await waitFor(() => expect(mainHouse).toHaveAttribute('aria-pressed', 'true'));
    expect(adu).toHaveAttribute('aria-pressed', 'false');

    await user.click(adu!);
    expect(mainHouse).toHaveAttribute('aria-pressed', 'false');
    expect(adu).toHaveAttribute('aria-pressed', 'true');
    expect(screen.getByTestId('selected-context')).toHaveTextContent('ADU');
    expect(screen.getByTestId('selected-context')).not.toHaveTextContent('Main House');
  });

  it('clears the selected property after deletion and stays on the portfolio while refreshing', async () => {
    const user = userEvent.setup();
    const secondProperty: Membership = { ...memberships[0], membership_id: 'landlord-second', property_id: 'property-a2', property_name: 'Second Home', unit_id: 'unit-a2', unit_name: 'Second Unit' };
    vi.mocked(loadMemberships)
      .mockResolvedValueOnce([memberships[0], secondProperty])
      .mockResolvedValueOnce([secondProperty]);
    vi.spyOn(window, 'confirm').mockReturnValue(true);
    renderHome({ initialRoute: { destination: 'properties', propertyId: 'property-a', unitId: 'unit-a', section: 'settings' } });

    await user.click(await screen.findByRole('button', { name: 'Delete property permanently' }));
    await waitFor(() => expect(deletePropertySafely).toHaveBeenCalledWith('property-a'));
    await waitFor(() => expect(screen.queryByTestId('property-hub')).not.toBeInTheDocument());
    await waitFor(() => expect(loadMemberships).toHaveBeenCalledTimes(2));
    await waitFor(() => expect(screen.queryByTestId('property-card-property-a')).not.toBeInTheDocument());
    expect(screen.getByTestId('property-card-property-a2')).toBeInTheDocument();
    const remainingUnit = screen.getByTestId('membership-landlord');
    expect(remainingUnit).toHaveAttribute('data-unit-id', 'unit-a2');
    expect(remainingUnit).toHaveAttribute('aria-pressed', 'false');
  });

  it('switches to the next unit in the same property after deleting the current unit', async () => {
    const user = userEvent.setup();
    const secondUnit: Membership = { ...memberships[0], membership_id: 'landlord-unit-a2', unit_id: 'unit-a2', unit_name: 'Garden Unit' };
    vi.mocked(loadMemberships)
      .mockResolvedValueOnce([memberships[0], secondUnit])
      .mockResolvedValueOnce([secondUnit]);
    vi.mocked(listPropertyUnits).mockResolvedValue([
      { id: 'unit-a', property_id: 'property-a', name: 'Main House', archived_at: null },
      { id: 'unit-a2', property_id: 'property-a', name: 'Garden Unit', archived_at: null },
    ]);
    vi.spyOn(window, 'confirm').mockReturnValue(true);
    renderHome({ initialRoute: { destination: 'properties', propertyId: 'property-a', unitId: 'unit-a', section: 'settings' } });

    await user.click(await screen.findByRole('button', { name: 'Delete Main House permanently' }));
    await waitFor(() => expect(deleteUnitSafely).toHaveBeenCalledWith('unit-a', 'property-a'));
    await waitFor(() => expect(screen.getByTestId('property-hub')).toHaveAttribute('data-unit-id', 'unit-a2'));
    expect(screen.getByTestId('property-hub')).toHaveTextContent('Garden Unit');
  });

  it('saves profile with the authenticated user id and signs out in settings', async () => {
    const user = userEvent.setup();
    const { signedOut } = renderHome();
    await screen.findByTestId('membership-landlord');
    await user.click(within(screen.getByRole('navigation', { name: 'Primary navigation' })).getByRole('button', { name: 'Settings' }));
    const name = await screen.findByLabelText('Display name');
    await user.clear(name);
    await user.type(name, 'Updated Name');
    vi.mocked(updateProfile).mockResolvedValueOnce();
    await user.click(screen.getByRole('button', { name: 'Save profile' }));
    await waitFor(() => expect(updateProfile).toHaveBeenCalledWith('user-1', { display_name: 'Updated Name', preferred_language: 'en' }));
    expect(await screen.findByText('Profile saved.')).toBeInTheDocument();

    vi.mocked(signOut).mockResolvedValueOnce();
    await user.click(screen.getByRole('button', { name: 'Sign out' }));
    await waitFor(() => expect(signedOut).toHaveBeenCalledOnce());
  });

  it('uses the opened message resource to select its tenancy and focus the conversation', async () => {
    const user = userEvent.setup();
    const notice = {
      id: 'notice-1', category: 'message', kind: 'message.new',
      title_key: 'notification.title.message', body_key: 'notification.body.message',
      body_params: {}, resource_type: 'message', resource_id: 'message-1',
      tenancy_id: 'tenancy-b', unit_id: 'unit-b', read_at: null,
      created_at: new Date().toISOString(), can_open: true,
    } as const;
    vi.mocked(getNotificationInbox).mockResolvedValue([notice]);
    vi.mocked(openNotification).mockResolvedValue({ ...notice, read_at: new Date().toISOString() });
    renderHome();
    await user.click(await within(screen.getByRole('banner')).findByRole('button', { name: /Notifications/ }));
    await user.click(await screen.findByRole('button', { name: /New message/ }));

    await waitFor(() => expect(screen.getByTestId('messages-stub')).toHaveAttribute('data-tenancy', 'tenancy-b'));
    const hub = screen.getByTestId('property-hub');
    expect(hub).toHaveAttribute('data-unit-id', 'unit-b');
    expect(hub).toHaveAttribute('data-property-id', 'property-b');
    expect(screen.getByRole('button', { name: 'Tenant', pressed: true })).toBeInTheDocument();
    expect(Number(screen.getByTestId('messages-stub').getAttribute('data-nonce'))).toBeGreaterThan(0);
  });

  it('opens a landlord conversation when the unit matches but landlord tenancy_id is null', async () => {
    const user = userEvent.setup();
    const notice = {
      id: 'notice-landlord-message', category: 'message', kind: 'message.new',
      title_key: 'notification.title.message', body_key: 'notification.body.message',
      body_params: {}, resource_type: 'message', resource_id: 'message-2',
      tenancy_id: 'historical-tenancy-a', unit_id: 'unit-a', read_at: null,
      created_at: new Date().toISOString(), can_open: true,
    } as const;
    vi.mocked(getNotificationInbox).mockResolvedValue([notice]);
    vi.mocked(openNotification).mockResolvedValue({ ...notice, read_at: new Date().toISOString() });
    renderHome();
    await user.click(await within(screen.getByRole('banner')).findByRole('button', { name: /Notifications/ }));
    await user.click(await screen.findByRole('button', { name: /New message/ }));

    await waitFor(() => expect(screen.getByTestId('messages-stub')).toHaveAttribute('data-tenancy', 'historical-tenancy-a'));
    const hub = screen.getByTestId('property-hub');
    expect(hub).toHaveAttribute('data-unit-id', 'unit-a');
    expect(hub).toHaveAttribute('data-property-id', 'property-a');
    expect(hub).toHaveTextContent('Main House');
  });

  it('keeps dirty protection after confirming an inaccessible notification target that cannot navigate', async () => {
    const user = userEvent.setup();
    renderHome({ initialRoute: { destination: 'properties', propertyId: 'property-a', unitId: 'unit-a', section: 'private' } });
    const note = await screen.findByLabelText('Private note');
    await user.type(note, 'Still needs protection');
    const notice = {
      id: 'notice-missing-unit', category: 'maintenance', kind: 'maintenance.submitted',
      title_key: 'notification.title.maintenance', body_key: 'notification.body.maintenance.submitted',
      body_params: {}, resource_type: 'maintenance_request', resource_id: 'request-missing',
      tenancy_id: null, unit_id: 'unit-missing', read_at: null,
      created_at: new Date().toISOString(), can_open: true,
    } as const;
    vi.mocked(getNotificationInbox).mockResolvedValue([notice]);
    vi.mocked(openNotification).mockResolvedValue({ ...notice, read_at: new Date().toISOString() });

    const topbar = document.querySelector('.app-topbar') as HTMLElement;
    await user.click(within(topbar).getByRole('button', { name: /Notifications/ }));
    await user.click(await screen.findByRole('button', { name: /Maintenance request/ }));
    await screen.findByRole('alertdialog');
    await user.click(screen.getByRole('button', { name: 'Discard & leave' }));
    await waitFor(() => expect(screen.queryByRole('alertdialog')).not.toBeInTheDocument());
    expect(screen.getByLabelText('Private note')).toHaveValue('Still needs protection');

    await user.click(screen.getByRole('button', { name: /All properties/ }));
    expect(await screen.findByRole('alertdialog')).toBeInTheDocument();
    expect(screen.getByLabelText('Private note')).toHaveValue('Still needs protection');
  });

  it('blocks leaving while property creation is in flight and restores navigation after failure', async () => {
    const user = userEvent.setup();
    let rejectCreate: ((cause: unknown) => void) | undefined;
    vi.mocked(createPropertyWithUnit).mockReturnValueOnce(new Promise((_resolve, reject) => { rejectCreate = reject; }));
    const { onOpenMarket } = renderHome();
    await user.click(await screen.findByRole('button', { name: 'Add property' }));
    await user.type(screen.getByLabelText('Property name'), 'In-flight Home');
    await user.click(screen.getByRole('radio', { name: 'Multi-unit' }));
    await user.type(screen.getByLabelText('First unit name'), 'Unit One');
    await user.click(screen.getByRole('button', { name: 'Create property & unit' }));
    const cancel = screen.getByRole('button', { name: 'Cancel' });
    await waitFor(() => expect(cancel).toBeDisabled());
    await user.click(cancel);
    expect(screen.getByLabelText('Property name')).toHaveValue('In-flight Home');
    expect(screen.queryByRole('alertdialog')).not.toBeInTheDocument();

    await user.click(within(screen.getByRole('navigation', { name: 'Primary navigation' })).getByRole('button', { name: 'Market' }));
    expect(onOpenMarket).not.toHaveBeenCalled();
    expect(screen.queryByRole('alertdialog')).not.toBeInTheDocument();

    rejectCreate?.({ name: 'PropertyUnitCreationError', message: 'network failed', propertyId: 'property-inflight', unitId: 'unit-inflight' });
    await waitFor(() => expect(cancel).toBeEnabled());
    await user.click(cancel);
    expect(await screen.findByRole('alertdialog')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Keep editing' }));
    expect(screen.getByLabelText('Property name')).toHaveValue('In-flight Home');
  });

  it('completes property creation successfully under StrictMode effect replay', async () => {
    const user = userEvent.setup();
    vi.mocked(createPropertyWithUnit).mockResolvedValue({ propertyId: 'property-new', unitId: 'unit-new' });
    const view = render(<StrictMode><I18nProvider><HomeView session={session} onSignedOut={vi.fn()} onOpenGallery={vi.fn()} onOpenMarket={vi.fn()} onOpenInvitation={vi.fn()} /></I18nProvider></StrictMode>);
    await user.click(await screen.findByRole('button', { name: 'Add property' }));
    await user.type(screen.getByLabelText('Property name'), 'Strict Home');
    await user.click(screen.getByRole('radio', { name: 'Multi-unit' }));
    await user.type(screen.getByLabelText('First unit name'), 'Unit One');
    await user.click(screen.getByRole('button', { name: 'Create property & unit' }));
    await waitFor(() => expect(createPropertyWithUnit).toHaveBeenCalledTimes(1));
    await waitFor(() => expect(screen.queryByRole('button', { name: 'Create property & unit' })).not.toBeInTheDocument());
    expect(view.queryByLabelText('Property name')).not.toBeInTheDocument();
    expect(sessionStorage.getItem('aircnc.property-creation.user-1')).toBeNull();
  });

  it('keeps automatic first-conversation selection for ordinary messages navigation without a tenancy target', async () => {
    renderHome({ initialRoute: { destination: 'messages', propertyId: 'property-a', unitId: 'unit-a', section: 'messages' } });
    const messages = await screen.findByTestId('messages-stub');
    expect(messages).toHaveAttribute('data-tenancy', '');
    expect(messages).toHaveAttribute('data-auto-select', 'true');
    expect(window.location.hash).not.toContain('tenancy=');
  });

  it('shows total unread in the header and per-unit unread on each home card', async () => {
    vi.mocked(listMessageConversations).mockResolvedValue([
      messageConversation('unit-a', 'tenancy-a', 2),
      messageConversation('unit-b', 'tenancy-b', 3),
    ]);
    renderHome();
    const landlord = await screen.findByTestId('membership-landlord');
    await waitFor(() => expect(within(landlord).getByLabelText('2 unread')).toBeInTheDocument());
    const user = userEvent.setup();
    await user.click(screen.getByRole('button', { name: 'Tenant', pressed: false }));
    const tenant = await screen.findByTestId('membership-tenant');
    await waitFor(() => expect(within(tenant).getByLabelText('3 unread')).toBeInTheDocument());

    const messagesLink = await within(screen.getByRole('navigation', { name: 'Primary navigation' })).findByRole('button', { name: 'Messages · 5 unread' });
    expect(within(messagesLink).getByText('5')).toBeInTheDocument();
  });

  it('clears the global and selected-unit badges as soon as Messages reports read state', async () => {
    const user = userEvent.setup();
    vi.mocked(listMessageConversations).mockResolvedValue([
      messageConversation('unit-a', 'tenancy-a', 2),
    ]);
    renderHome();
    const primaryNav = within(screen.getByRole('navigation', { name: 'Primary navigation' }));
    const messagesButton = await primaryNav.findByRole('button', { name: 'Messages · 2 unread' });
    const landlord = await screen.findByTestId('membership-landlord');
    expect(within(landlord).getByLabelText('2 unread')).toBeInTheDocument();

    await user.click(messagesButton);
    await user.click(await screen.findByRole('button', { name: 'Mark messages read' }));
    expect(primaryNav.getByRole('button', { name: 'Messages' })).toBeInTheDocument();
    await user.click(primaryNav.getByRole('button', { name: 'Properties' }));
    expect(screen.getByTestId('membership-landlord')).toHaveAttribute('aria-pressed', 'true');
    expect(within(screen.getByTestId('membership-landlord')).queryByLabelText('2 unread')).not.toBeInTheDocument();
    expect(screen.getByRole('status')).toHaveTextContent('');
  });

  it('opens a unit with unread messages when the current unit has none', async () => {
    const user = userEvent.setup();
    vi.mocked(listMessageConversations).mockResolvedValue([
      messageConversation('unit-b', 'tenancy-b', 3),
    ]);
    renderHome();
    await screen.findByTestId('membership-landlord');
    await user.click(screen.getByRole('button', { name: 'Tenant', pressed: false }));
    const tenant = await screen.findByTestId('membership-tenant');
    await waitFor(() => expect(within(tenant).getByLabelText('3 unread')).toBeInTheDocument());

    await user.click(within(screen.getByRole('navigation', { name: 'Primary navigation' })).getByRole('button', { name: 'Messages · 3 unread' }));
    await waitFor(() => expect(screen.getByRole('button', { name: 'Tenant', pressed: true })).toBeInTheDocument());
    expect(screen.getByTestId('property-hub')).toHaveAttribute('data-unit-id', 'unit-b');
    expect(screen.getByTestId('messages-stub')).toHaveAttribute('data-tenancy', 'tenancy-b');
  });

  it('creates a second property with an explicit usage mode and refreshes the portfolio', async () => {
    const user = userEvent.setup();
    const created: Membership = { ...memberships[0], membership_id: 'new-property', property_id: 'property-new', property_name: 'Second Home', unit_id: 'unit-new', unit_name: 'Garden Unit', usage_mode: 'owner_occupied' };
    vi.mocked(loadMemberships).mockResolvedValueOnce([memberships[0]]).mockResolvedValueOnce([memberships[0], created]);
    vi.mocked(createPropertyWithUnit).mockResolvedValue({ propertyId: 'property-new', unitId: 'unit-new' });
    renderHome();
    await screen.findByTestId('membership-landlord');
    await user.click(screen.getByRole('button', { name: 'Add property' }));
    await user.type(await screen.findByLabelText('Property name'), 'Second Home');
    await user.click(screen.getByRole('radio', { name: 'Multi-unit' }));
    await user.type(screen.getByLabelText('First unit name'), 'Garden Unit');
    await user.selectOptions(screen.getByLabelText('Current use'), 'owner_occupied');
    await user.click(screen.getByRole('button', { name: 'Create property & unit' }));

    await waitFor(() => expect(createPropertyWithUnit).toHaveBeenCalledWith('user-1', expect.objectContaining({ name: 'Second Home', unitName: 'Garden Unit', usageMode: 'owner_occupied' }), undefined, expect.any(String), expect.any(Function)));
    await waitFor(() => expect(screen.getByTestId('property-hub')).toHaveAttribute('data-unit-id', 'unit-new'));
    await user.click(screen.getByRole('button', { name: /All properties/ }));
    expect(await screen.findByTestId('property-card-property-new')).toBeInTheDocument();
    expect(screen.getByTestId('selected-context')).toHaveTextContent('Garden Unit');
  });

  it('resumes a partially created property without inserting it again', async () => {
    const user = userEvent.setup();
    sessionStorage.clear();
    vi.mocked(loadMemberships).mockResolvedValue([memberships[0]]);
    vi.mocked(createPropertyWithUnit)
      .mockRejectedValueOnce(new PropertyUnitCreationError('temporary unit failure', 'property-partial'))
      .mockResolvedValueOnce({ propertyId: 'property-partial', unitId: 'unit-retry' });
    renderHome();
    await screen.findByTestId('membership-landlord');
    await user.click(screen.getByRole('button', { name: 'Add property' }));
    await user.type(await screen.findByLabelText('Property name'), 'Partial Home');
    await user.click(screen.getByRole('radio', { name: 'Multi-unit' }));
    await user.type(screen.getByLabelText('First unit name'), 'Retry Unit');
    await user.click(screen.getByRole('button', { name: 'Create property & unit' }));

    await waitFor(() => expect(JSON.parse(sessionStorage.getItem('aircnc.property-creation.user-1') ?? '{}').propertyId).toBe('property-partial'));
    expect(screen.getByRole('alert')).toHaveTextContent('If the property was created but the unit failed');
    expect(screen.getByLabelText('Property name')).toBeDisabled();
    expect(screen.getByLabelText('City / area')).toBeDisabled();
    expect(screen.getByLabelText('State / region')).toBeDisabled();
    expect(screen.getByLabelText('Country code')).toBeDisabled();
    expect(screen.getByRole('combobox', { name: 'Property type' })).toBeDisabled();
    expect(screen.getByText(/property-level fields are locked/)).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Create property & unit' }));
    await waitFor(() => expect(createPropertyWithUnit).toHaveBeenCalledTimes(2));
    expect(vi.mocked(createPropertyWithUnit).mock.calls[1][2]).toBe('property-partial');
    expect(sessionStorage.getItem('aircnc.property-creation.user-1')).toBeNull();
    await waitFor(() => expect(screen.queryByRole('button', { name: 'Create property & unit' })).not.toBeInTheDocument());
  });

  it('keeps a recoverable incomplete-property card after discard and remount, then finishes only the unit', async () => {
    const user = userEvent.setup();
    vi.mocked(loadMemberships).mockResolvedValue([memberships[0]]);
    vi.mocked(createPropertyWithUnit)
      .mockRejectedValueOnce(new PropertyUnitCreationError('temporary unit failure', 'property-partial'))
      .mockResolvedValueOnce({ propertyId: 'property-partial', unitId: 'unit-retry' });
    const first = renderHome();
    await screen.findByTestId('membership-landlord');
    await user.click(screen.getByRole('button', { name: 'Add property' }));
    await user.type(await screen.findByLabelText('Property name'), 'Partial Home');
    await user.click(screen.getByRole('radio', { name: 'Multi-unit' }));
    await user.type(screen.getByLabelText('First unit name'), 'Retry Unit');
    await user.click(screen.getByRole('button', { name: 'Create property & unit' }));
    await waitFor(() => expect(JSON.parse(sessionStorage.getItem('aircnc.property-creation.user-1') ?? '{}').propertyId).toBe('property-partial'));

    await user.click(screen.getByRole('button', { name: 'Cancel' }));
    const dialog = await screen.findByRole('alertdialog');
    expect(dialog).toHaveTextContent('incomplete-property card');
    await user.click(within(dialog).getByRole('button', { name: 'Discard & leave' }));
    const recovery = await screen.findByTestId('property-creation-recovery');
    expect(recovery).toHaveTextContent('Partial Home');
    expect(sessionStorage.getItem('aircnc.property-creation.user-1')).not.toBeNull();

    first.unmount();
    renderHome();
    const recovered = await screen.findByTestId('property-creation-recovery');
    await user.click(within(recovered).getByRole('button', { name: 'Finish first unit' }));
    expect(await screen.findByLabelText('Property name')).toHaveValue('Partial Home');
    expect(screen.getByLabelText('Property name')).toBeDisabled();
    expect(screen.getByLabelText('First unit name')).toHaveValue('Retry Unit');
    await user.click(screen.getByRole('button', { name: 'Create property & unit' }));

    await waitFor(() => expect(createPropertyWithUnit).toHaveBeenCalledTimes(2));
    const firstOperationId = vi.mocked(createPropertyWithUnit).mock.calls[0][3];
    expect(firstOperationId).toMatch(/^[0-9a-f-]{36}$/);
    expect(vi.mocked(createPropertyWithUnit).mock.calls[1][2]).toBe('property-partial');
    expect(vi.mocked(createPropertyWithUnit).mock.calls[1][3]).toBe(firstOperationId);
    expect(sessionStorage.getItem('aircnc.property-creation.user-1')).toBeNull();
    await waitFor(() => expect(screen.queryByTestId('property-creation-recovery')).not.toBeInTheDocument());
  });

  it('recovers a server-side empty property after tab storage is cleared', async () => {
    const user = userEvent.setup();
    const incomplete = {
      propertyId: 'property-server-empty', name: 'Recovered Server Home', propertyType: 'condo' as const,
      city: 'Seattle', state: 'WA', country: 'US', layoutMode: 'multi_unit' as const,
    };
    vi.mocked(listIncompleteOwnedProperties).mockResolvedValue([incomplete]);
    vi.mocked(createPropertyWithUnit).mockResolvedValue({ propertyId: incomplete.propertyId, unitId: 'unit-recovered' });
    renderHome();

    const recovery = await screen.findByTestId('property-creation-recovery');
    expect(recovery).toHaveTextContent('Recovered Server Home');
    await user.click(within(recovery).getByRole('button', { name: 'Finish first unit' }));
    expect(await screen.findByLabelText('Property name')).toHaveValue('Recovered Server Home');
    expect(screen.getByLabelText('Property name')).toBeDisabled();
    expect(screen.getByLabelText('City / area')).toHaveValue('Seattle');
    expect(screen.getByRole('radio', { name: 'Multi-unit' })).toBeChecked();
    await user.type(screen.getByLabelText('First unit name'), 'Recovered Unit');
    await user.click(screen.getByRole('button', { name: 'Create property & unit' }));

    await waitFor(() => expect(createPropertyWithUnit).toHaveBeenCalledWith('user-1', expect.objectContaining({
      name: 'Recovered Server Home', city: 'Seattle', unitName: 'Recovered Unit',
    }), 'property-server-empty', expect.any(String), expect.any(Function)));
  });

  it('completes property creation with keyboard-only form navigation', async () => {
    const user = userEvent.setup();
    vi.mocked(loadMemberships).mockResolvedValue([memberships[0]]);
    vi.mocked(createPropertyWithUnit).mockResolvedValue({ propertyId: 'property-keyboard', unitId: 'unit-keyboard' });
    renderHome();
    const add = await screen.findByRole('button', { name: 'Add property' });
    add.focus();
    await user.keyboard('{Enter}');

    const propertyName = await screen.findByLabelText('Property name');
    propertyName.focus();
    await user.keyboard('Keyboard Home');
    const layoutRadio = screen.getByRole('radio', { name: 'Whole home' });
    for (let i = 0; i < 12 && document.activeElement !== layoutRadio; i += 1) await user.keyboard('{Tab}');
    expect(document.activeElement).toBe(layoutRadio);
    await user.keyboard('{ArrowDown}');
    await user.keyboard('{Tab}');
    const unitName = screen.getByLabelText('First unit name');
    expect(document.activeElement).toBe(unitName);
    await user.keyboard('Keyboard Unit{Tab}');
    const currentUse = screen.getByLabelText('Current use') as HTMLSelectElement;
    expect(document.activeElement).toBe(currentUse);
    await user.keyboard('{ArrowDown}');
    const submit = screen.getByRole('button', { name: 'Create property & unit' });
    for (let i = 0; i < 20 && document.activeElement !== submit; i += 1) await user.keyboard('{Tab}');
    expect(document.activeElement).toBe(submit);
    await user.keyboard('{Enter}');

    await waitFor(() => expect(createPropertyWithUnit).toHaveBeenCalledWith('user-1', expect.objectContaining({
      name: 'Keyboard Home', unitName: 'Keyboard Unit',
    }), undefined, expect.any(String), expect.any(Function)));
  });

  it('keeps create-property input when navigation is cancelled and discards after confirmation', async () => {
    const user = userEvent.setup();
    renderHome();
    await screen.findByTestId('membership-landlord');
    await user.click(screen.getByRole('button', { name: 'Add property' }));
    const name = await screen.findByLabelText('Property name');
    await user.type(name, 'Unsaved Home');
    await user.click(screen.getByRole('button', { name: 'Cancel' }));

    const dialog = await screen.findByRole('alertdialog');
    expect(within(dialog).getByRole('button', { name: 'Keep editing' })).toHaveFocus();
    await user.click(within(dialog).getByRole('button', { name: 'Keep editing' }));
    expect(screen.queryByRole('alertdialog')).not.toBeInTheDocument();
    expect(screen.getByLabelText('Property name')).toHaveValue('Unsaved Home');

    await user.click(screen.getByRole('button', { name: 'Cancel' }));
    await user.click(await screen.findByRole('button', { name: 'Discard & leave' }));
    expect(screen.queryByLabelText('Property name')).not.toBeInTheDocument();
    expect(screen.getByTestId('portfolio-filter')).toBeInTheDocument();
    expect(sessionStorage.getItem('aircnc.property-creation.user-1')).toBeNull();
  });

  it('confirms leaving dirty global settings before changing destination', async () => {
    const user = userEvent.setup();
    renderHome();
    await screen.findByTestId('membership-landlord');
    await user.click(within(screen.getByRole('navigation', { name: 'Primary navigation' })).getByRole('button', { name: 'Settings' }));
    const name = await screen.findByLabelText('Display name');
    const initialName = (name as HTMLInputElement).value;
    await user.type(name, ' Unsaved');
    await user.click(within(screen.getByRole('navigation', { name: 'Primary navigation' })).getByRole('button', { name: 'Properties' }));
    expect(await screen.findByRole('alertdialog')).toBeInTheDocument();
    expect(screen.getByLabelText('Display name')).toHaveValue(`${initialName} Unsaved`);
    await user.keyboard('{Escape}');
    await waitFor(() => expect(screen.getByLabelText('Display name')).toHaveFocus());
    await user.click(within(screen.getByRole('navigation', { name: 'Primary navigation' })).getByRole('button', { name: 'Properties' }));
    await user.click(await screen.findByRole('button', { name: 'Discard & leave' }));
    expect(screen.getByTestId('portfolio-filter')).toBeInTheDocument();
  });

  it('confirms leaving dirty house settings before changing hub section', async () => {
    const user = userEvent.setup();
    renderHome({ initialRoute: { destination: 'properties', propertyId: 'property-a', unitId: 'unit-a', section: 'settings' } });
    const name = await screen.findByLabelText('Property name');
    await user.type(name, ' Unsaved');
    await user.click(screen.getByRole('button', { name: /Photos/ }));
    expect(await screen.findByRole('alertdialog')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Keep editing' }));
    expect(screen.getByLabelText('Property name')).toHaveValue('Maple Property Unsaved');
    await user.click(screen.getByRole('button', { name: /Photos/ }));
    await user.click(await screen.findByRole('button', { name: 'Discard & leave' }));
    await waitFor(() => expect(screen.queryByLabelText('Property name')).not.toBeInTheDocument());
    expect(screen.getByTestId('property-hub')).toBeInTheDocument();
  });

  it('guards browser history navigation and applies the pending route only after discard', async () => {
    const user = userEvent.setup();
    renderHome();
    await screen.findByTestId('membership-landlord');
    await user.click(within(screen.getByRole('navigation', { name: 'Primary navigation' })).getByRole('button', { name: 'Settings' }));
    const name = await screen.findByLabelText('Display name');
    await user.type(name, ' Unsaved');
    const originalHash = window.location.hash;
    window.location.hash = '#/properties';
    await waitFor(() => expect(screen.findByRole('alertdialog')).toBeTruthy());
    expect(window.location.hash).toBe(originalHash);
    expect((screen.getByLabelText('Display name') as HTMLInputElement).value).toContain('Unsaved');
    await user.click(screen.getByRole('button', { name: 'Discard & leave' }));
    await waitFor(() => expect(screen.getByTestId('portfolio-filter')).toBeInTheDocument());
    expect(window.location.hash).toBe('#/properties');
  });

  it('guards private property details across internal workspace tabs', async () => {
    const user = userEvent.setup();
    renderHome({ initialRoute: { destination: 'properties', propertyId: 'property-a', unitId: 'unit-a', section: 'private' } });
    const note = await screen.findByLabelText('Private note');
    await user.type(note, 'Draft private note');
    await user.click(screen.getByRole('button', { name: /Photos & guides/ }));
    expect(await screen.findByRole('alertdialog')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Keep editing' }));
    expect(screen.getByLabelText('Private note')).toHaveValue('Draft private note');
    await user.click(screen.getByRole('button', { name: /Photos & guides/ }));
    await user.click(await screen.findByRole('button', { name: 'Discard & leave' }));
    await waitFor(() => expect(screen.queryByLabelText('Private note')).not.toBeInTheDocument());
    expect(screen.getByTestId('property-v2-stub')).toHaveAttribute('data-tab', 'photos');
  });

  it('filters only matching units while preserving the property mixed-state badge', async () => {
    const user = userEvent.setup();
    const mixed: Membership[] = [
      { ...memberships[0], unit_id: 'unit-a', unit_name: 'Rented Unit', active_tenancy_id: 'tenancy-a', usage_mode: 'rental_ready' },
      { ...memberships[0], unit_id: 'unit-b', unit_name: 'Unknown Unit', active_tenancy_id: null, usage_mode: null, unit_status: 'available' },
    ];
    vi.mocked(loadMemberships).mockResolvedValue(mixed);
    renderHome();
    expect(await screen.findAllByTestId('membership-landlord')).toHaveLength(2);
    const filter = screen.getByTestId('portfolio-filter');
    await user.selectOptions(filter, 'unknown');
    await waitFor(() => expect(screen.getAllByTestId('membership-landlord')).toHaveLength(1));
    expect(screen.getByTestId('membership-landlord')).toHaveAttribute('data-unit-id', 'unit-b');
    const propertyCard = screen.getByTestId('property-card-property-a');
    expect(propertyCard).toHaveTextContent('Mixed');
    expect(within(propertyCard).queryByText('Rented Unit')).not.toBeInTheDocument();

    await user.selectOptions(filter, 'rental_ready');
    expect(screen.queryByTestId('property-card-property-a')).not.toBeInTheDocument();
    expect(screen.getByText('No properties match this filter.')).toBeInTheDocument();
  });

  it('does not open a different unit for an inaccessible deep link', async () => {
    renderHome({ initialRoute: { destination: 'properties', propertyId: 'property-a', unitId: 'unit-missing', section: 'private' } });
    expect(await screen.findByTestId('selected-context')).toHaveTextContent('Main House');
    expect(screen.getByTestId('property-card-property-a')).toBeVisible();
    expect(screen.queryByTestId('property-hub')).not.toBeInTheDocument();
    expect(window.location.hash).toContain('#/properties');
    expect(window.location.hash).not.toContain('unit-missing');
  });

  it('normalizes a forbidden unit changed in the address bar after startup', async () => {
    const tenantOnly = memberships.filter(row => row.role === 'tenant');
    vi.mocked(loadMemberships).mockResolvedValue(tenantOnly);
    window.location.hash = '#/properties?property=property-b&unit=unit-b';
    renderHome({ initialRoute: { destination: 'properties', propertyId: 'property-b', unitId: 'unit-b' } });
    expect(await screen.findByTestId('property-hub')).toHaveAttribute('data-unit-id', 'unit-b');

    window.location.hash = '#/properties?property=property-b&unit=unit-forbidden&section=private';
    await waitFor(() => expect(window.location.hash).not.toContain('unit-forbidden'));
    expect(window.location.hash).toContain('property=property-b');
    expect(window.location.hash).toContain('unit=unit-b');
    expect(screen.getByTestId('property-hub')).toHaveAttribute('data-unit-id', 'unit-b');

    window.location.hash = '#/properties?property=property-b&unit=unit-b&section=assets';
    await waitFor(() => expect(window.location.hash).not.toContain('section=assets'));
    expect(screen.getByRole('heading', { name: 'Everything for this home' })).toBeInTheDocument();
  });

  it('matches an explicit tenancy before another membership on the same unit', async () => {
    const previous = { ...memberships[1], membership_id: 'previous-tenant', tenancy_id: 'tenancy-a-old', status: 'ended' };
    vi.mocked(loadMemberships).mockResolvedValue([memberships[0], previous, memberships[1]]);
    renderHome({ initialRoute: {
      destination: 'messages', propertyId: 'property-b', unitId: 'unit-b',
      tenancyId: 'tenancy-b', section: 'messages',
    } });

    expect(await screen.findByTestId('messages-stub')).toHaveAttribute('data-tenancy', 'tenancy-b');
    expect(screen.getByTestId('property-hub')).toHaveAttribute('data-unit-id', 'unit-b');
    expect(screen.getByTestId('property-hub')).toHaveAttribute('data-property-id', 'property-b');
  });

  it('keeps an explicit landlord historical conversation with a realistic null membership tenancy', async () => {
    vi.mocked(loadMemberships).mockResolvedValue([memberships[0]]);
    renderHome({ initialRoute: {
      destination: 'messages', propertyId: 'property-a', unitId: 'unit-a',
      tenancyId: 'tenancy-history', section: 'messages',
    } });

    expect(await screen.findByTestId('messages-stub')).toHaveAttribute('data-tenancy', 'tenancy-history');
    expect(screen.getByTestId('property-hub')).toHaveAttribute('data-unit-id', 'unit-a');
    expect(window.location.hash).toContain('tenancy=tenancy-history');
    expect(window.location.hash).toContain('section=messages');
  });

  it.each([
    ['00000000-0000-4000-8000-000000000000', 'nonexistent'],
    ['tenancy-other-unit', 'cross-unit'],
    ['tenancy-forbidden', 'inaccessible'],
  ])('normalizes an unavailable landlord target (%s / %s) without substituting a conversation', async tenancyId => {
    vi.mocked(loadMemberships).mockResolvedValue([memberships[0]]);
    renderHome({ initialRoute: {
      destination: 'messages', propertyId: 'property-a', unitId: 'unit-a',
      tenancyId, section: 'messages',
    } });

    const messages = await screen.findByTestId('messages-stub');
    await userEvent.click(within(messages).getByRole('button', { name: 'Simulate unavailable tenancy' }));
    await waitFor(() => expect(screen.getByTestId('messages-stub')).toHaveAttribute('data-tenancy', ''));
    expect(screen.getByTestId('messages-stub')).toHaveAttribute('data-auto-select', 'false');
    expect(window.location.hash).not.toContain(`tenancy=${tenancyId}`);
    expect(window.location.hash).toContain('unit=unit-a');
    expect(window.location.hash).toContain('section=messages');
  });

  it('does not substitute another tenancy for an inaccessible tenancy deep link', async () => {
    const other = { ...memberships[1], membership_id: 'other-tenant', tenancy_id: 'tenancy-other' };
    vi.mocked(loadMemberships).mockResolvedValue([memberships[0], other]);
    renderHome({ initialRoute: {
      destination: 'properties', propertyId: 'property-b', unitId: 'unit-b',
      tenancyId: 'tenancy-missing', section: 'messages',
    } });

    expect(await screen.findByTestId('selected-context')).toHaveTextContent('Main House');
    expect(screen.queryByTestId('property-hub')).not.toBeInTheDocument();
    expect(window.location.hash).not.toContain('tenancy-missing');
  });

  it('keeps the confirmed empty landlord portfolio focused on first-property creation', async () => {
    vi.mocked(loadMemberships).mockResolvedValue([]);
    const { onOpenInvitation } = renderHome();
    const create = await screen.findByRole('button', { name: 'Create your first property' });
    expect(create).toBeInTheDocument();
    expect(screen.getByText('Home facts, photos and documents')).toBeInTheDocument();
    expect(screen.getByText('Repairs from request to resolution')).toBeInTheDocument();
    expect(screen.getByText('Appliances, warranties and private records')).toBeInTheDocument();
    expect(screen.getByText('Tenant invitations only if you rent')).toBeInTheDocument();
    expect(screen.queryByRole('region', { name: 'Overview' })).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Already have an invitation link?' })).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'All work orders' })).not.toBeInTheDocument();
    expect(onOpenInvitation).not.toHaveBeenCalled();
  });

  it('routes the market tab and tenant empty-state actions without requiring a lease', async () => {
    const user = userEvent.setup();
    vi.mocked(loadMemberships).mockResolvedValue([]);
    const { onOpenMarket, onOpenInvitation } = renderHome();
    await screen.findByRole('button', { name: 'Create your first property' });
    await user.click(screen.getByRole('button', { name: 'Tenant', pressed: false }));
    expect(await screen.findByText('Your residence will appear here after you accept an invitation.')).toBeInTheDocument();
    const footer = within(await screen.findByTestId('portfolio-footer'));
    await user.click(footer.getByRole('button', { name: 'Market' }));
    expect(onOpenMarket).toHaveBeenCalledOnce();
    await user.click(footer.getByRole('button', { name: 'Already have an invitation link?' }));
    expect(onOpenInvitation).toHaveBeenCalledOnce();
    await user.click(within(screen.getByRole('navigation', { name: 'Primary navigation' })).getByRole('button', { name: 'Market' }));
    expect(onOpenMarket).toHaveBeenCalledTimes(2);
  });

  it('opens ended tenancy history as read-only messages without an active lease', async () => {
    const user = userEvent.setup();
    const ended = {
      ...messageConversation('unit-b', 'tenancy-ended', 0),
      tenancy: { id: 'tenancy-ended', unit_id: 'unit-b', status: 'ended' },
      viewer_role: 'tenant',
    } satisfies MessageConversation;
    vi.mocked(listMessageConversations).mockResolvedValue([ended]);
    renderHome();
    const tenant = await screen.findByRole('button', { name: 'Tenant', pressed: false });
    await user.click(tenant);
    await user.click(await screen.findByRole('button', { name: 'Rental history (1)' }));

    expect(await screen.findByRole('heading', { name: 'Rental history' })).toBeInTheDocument();
    expect(screen.getByText(/Ended tenancies retain only authorized read-only history/)).toBeInTheDocument();
    expect(screen.getByTestId('messages-stub')).toHaveAttribute('data-tenancy', 'tenancy-ended');
  });

  it('resets a previously viewed hub section and clears its route on global settings', async () => {
    const user = userEvent.setup();
    renderHome();
    const landlord = await screen.findByTestId('membership-landlord');
    await user.click(within(landlord.parentElement!).getByRole('button', { name: 'Open home' }));
    await screen.findByTestId('property-hub');
    await user.click(screen.getByRole('button', { name: 'Open messages' }));
    expect(await screen.findByTestId('messages-stub')).toBeInTheDocument();
    await user.click(within(screen.getByRole('navigation', { name: 'Primary navigation' })).getByRole('button', { name: 'Settings' }));
    expect(await screen.findByRole('heading', { name: 'Settings', level: 1 })).toBeInTheDocument();
    expect(window.location.hash).toBe('#/settings');

    await user.click(within(screen.getByRole('navigation', { name: 'Primary navigation' })).getByRole('button', { name: 'Properties' }));
    expect(screen.queryByTestId('property-hub')).not.toBeInTheDocument();
    const reopened = screen.getByTestId('membership-landlord');
    await user.click(within(reopened.parentElement!).getByRole('button', { name: 'Open home' }));
    expect(await screen.findByTestId('property-hub')).toHaveTextContent('Overview');
    expect(screen.queryByTestId('messages-stub')).not.toBeInTheDocument();
    expect(window.location.hash).not.toContain('section=messages');
  });

  it('restores the portfolio scroll position after leaving a property hub', async () => {
    const user = userEvent.setup();
    renderHome();
    const landlord = await screen.findByTestId('membership-landlord');
    Object.defineProperty(window, 'scrollY', { configurable: true, value: 640 });
    await user.click(within(landlord.parentElement!).getByRole('button', { name: 'Open home' }));
    await screen.findByTestId('property-hub');
    expect(window.scrollTo).toHaveBeenLastCalledWith(0, 0);

    await user.click(screen.getByRole('button', { name: '← All properties' }));
    await waitFor(() => expect(screen.getByTestId('property-card-property-a')).toBeInTheDocument());
    expect(window.scrollTo).toHaveBeenLastCalledWith(0, 640);
  });

  it('keeps memberships visible when a profile update fails', async () => {
    const user = userEvent.setup();
    renderHome();
    await screen.findByTestId('membership-landlord');
    await user.click(within(screen.getByRole('navigation', { name: 'Primary navigation' })).getByRole('button', { name: 'Settings' }));
    vi.mocked(updateProfile).mockRejectedValueOnce(new Error('permission denied'));
    await user.click(screen.getByRole('button', { name: 'Save profile' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('Check your connection');
    await user.click(within(screen.getByRole('navigation', { name: 'Primary navigation' })).getByRole('button', { name: 'Properties' }));
    expect(screen.getByTestId('membership-landlord')).toBeInTheDocument();
  });
});
