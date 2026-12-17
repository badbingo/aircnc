import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { I18nProvider } from '../../lib/i18n';
import { LandlordVisibility } from './LandlordVisibility';
import {
  listActiveMembers, listActiveTenancies, listItemGrants, listLandlordItems,
  setItemGrant, setUnitGrants, type LandlordItem, type ProfileGrant,
} from '../../data/rentals';

vi.mock('../../data/rentals', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/rentals')>(),
  listActiveTenancies: vi.fn(),
  listActiveMembers: vi.fn(),
  listItemGrants: vi.fn(),
  listLandlordItems: vi.fn(),
  setItemGrant: vi.fn(),
  setUnitGrants: vi.fn(),
}));

const items: LandlordItem[] = [
  { id: 'item-guide', category: 'check_in', title: 'Arrival guide with a long title', body: 'Gate code', sort_order: 0, archived_at: null },
  { id: 'item-warranty', category: 'warranty', title: 'Water heater warranty', body: '', sort_order: 1, archived_at: null },
  { id: 'item-finance', category: 'financial', title: 'Mortgage statement', body: 'Private', sort_order: 2, archived_at: null },
  { id: 'item-note', category: 'private_note', title: 'Landlord reminder', body: 'Private', sort_order: 3, archived_at: null },
];

const grants: ProfileGrant[] = [
  { id: 'grant-guide', profile_item_id: 'item-guide', tenancy_id: 'tenancy-a', member_id: null, revoked_at: null },
];

function renderPanel(unitId: string | null = 'unit-a') {
  return render(<I18nProvider><LandlordVisibility propertyId="property-a" unitId={unitId} initialTenancyId="tenancy-a" /></I18nProvider>);
}

const unitScope = { propertyId: 'property-a', unitId: 'unit-a' } as const;
const propertyScope = { propertyId: 'property-a', unitId: null } as const;

describe('landlord item visibility', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(listActiveTenancies).mockResolvedValue([{ id: 'tenancy-a', status: 'active', starts_on: '2026-01-01', ends_on: null }]);
    vi.mocked(listLandlordItems).mockResolvedValue(items);
    vi.mocked(listActiveMembers).mockResolvedValue([
      { id: 'member-a', tenancy_id: 'tenancy-a', role: 'tenant', joined_at: null },
      { id: 'member-b', tenancy_id: 'tenancy-a', role: 'co_tenant', joined_at: null },
    ]);
    vi.mocked(listItemGrants).mockResolvedValue(grants);
    vi.mocked(setItemGrant).mockImplementation(async (itemId, tenancyId, enabled, memberId) => ({
      id: `grant-${itemId}`, profile_item_id: itemId, tenancy_id: tenancyId,
      member_id: memberId ?? null, revoked_at: enabled ? null : new Date().toISOString(),
    }));
    vi.mocked(setUnitGrants).mockResolvedValue(2);
  });

  it('shows actual shared state and never renders switches for financial or private notes', async () => {
    renderPanel();
    const guide = await screen.findByRole('switch', { name: 'Share Arrival guide with a long title' });
    expect(listActiveTenancies).toHaveBeenCalledWith(unitScope);
    expect(listLandlordItems).toHaveBeenCalledWith(unitScope);
    await waitFor(() => expect(listItemGrants).toHaveBeenCalledWith(unitScope, 'tenancy-a'));
    expect(guide).toBeChecked();
    expect(screen.getByRole('switch', { name: 'Share Water heater warranty' })).not.toBeChecked();
    expect(screen.queryByRole('switch', { name: /Mortgage statement/ })).not.toBeInTheDocument();
    expect(screen.queryByRole('switch', { name: /Landlord reminder/ })).not.toBeInTheDocument();
    expect(screen.getAllByText('Never shared')).toHaveLength(2);
    expect(screen.getByTestId('landlord-visibility')).toHaveTextContent('always landlord-only');
  });

  it('toggles one item for the whole tenancy and refreshes immediate feedback', async () => {
    const user = userEvent.setup();
    renderPanel();
    const warranty = await screen.findByRole('switch', { name: 'Share Water heater warranty' });
    await user.click(warranty);
    await waitFor(() => expect(setItemGrant).toHaveBeenCalledWith('item-warranty', 'tenancy-a', true, null));
    expect(await screen.findByRole('status')).toHaveTextContent(/access changes apply immediately/i);
  });

  it('runs recommended, all-safe and hide-all bulk actions at tenancy scope', async () => {
    const user = userEvent.setup();
    renderPanel();
    await screen.findAllByRole('switch');
    await user.click(screen.getByRole('button', { name: 'Recommended essentials' }));
    await waitFor(() => expect(setUnitGrants).toHaveBeenCalledWith('unit-a', 'tenancy-a', 'recommended'));
    await user.click(screen.getByRole('button', { name: 'Share all safe' }));
    await waitFor(() => expect(setUnitGrants).toHaveBeenCalledWith('unit-a', 'tenancy-a', 'all'));
    await user.click(screen.getByRole('button', { name: 'Hide all' }));
    await waitFor(() => expect(setUnitGrants).toHaveBeenCalledWith('unit-a', 'tenancy-a', 'none'));
  });

  it('keeps tenancy-wide inheritance visible in member scope and explains how to revoke it', async () => {
    const user = userEvent.setup();
    renderPanel();
    await screen.findAllByRole('switch');
    await user.selectOptions(screen.getByLabelText('Audience'), 'member-b');
    const guide = screen.getByRole('switch', { name: 'Share Arrival guide with a long title' });
    expect(guide).toBeChecked();
    await user.click(guide);
    expect(setItemGrant).not.toHaveBeenCalled();
    expect(await screen.findByRole('status')).toHaveTextContent('shared with everyone on the lease');
    expect(screen.queryByRole('button', { name: 'Hide all' })).not.toBeInTheDocument();
  });

  it('loads and manages explicit property-level sharing for a whole home', async () => {
    const user = userEvent.setup();
    renderPanel(null);
    const warranty = await screen.findByRole('switch', { name: 'Share Water heater warranty' });

    expect(listActiveTenancies).toHaveBeenCalledWith(propertyScope);
    expect(listLandlordItems).toHaveBeenCalledWith(propertyScope);
    await waitFor(() => expect(listItemGrants).toHaveBeenCalledWith(propertyScope, 'tenancy-a'));

    await user.click(warranty);
    await waitFor(() => expect(setItemGrant).toHaveBeenCalledWith('item-warranty', 'tenancy-a', true, null));
    await user.click(screen.getByRole('button', { name: 'Recommended essentials' }));
    await waitFor(() => expect(setUnitGrants).toHaveBeenCalledWith(null, 'tenancy-a', 'recommended'));
  });

  it('does not offer sharing before an active tenancy exists', async () => {
    vi.mocked(listActiveTenancies).mockResolvedValue([]);
    renderPanel();
    expect(await screen.findByText(/No active lease yet/)).toBeInTheDocument();
    expect(screen.queryByRole('switch')).not.toBeInTheDocument();
  });
});
