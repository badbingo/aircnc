import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { I18nProvider } from '../../lib/i18n';
import { HouseSettingsPanel } from './HouseSettingsPanel';
import { PROPERTY_ID, UNIT_ID, UNIT_ID_2 } from './propertyTestFixtures';
import type { Membership } from '../../domain/auth';

const mocks = vi.hoisted(() => ({
  listUnits: vi.fn(),
  deleteProperty: vi.fn(),
  deleteUnit: vi.fn(),
  updateProperty: vi.fn(),
  updateUsage: vi.fn(),
  getRentalIntent: vi.fn(),
}));

vi.mock('../../data/portfolio', async importOriginal => {
  const actual = await importOriginal<typeof import('../../data/portfolio')>();
  return {
    ...actual,
    listPropertyUnits: mocks.listUnits,
    deletePropertySafely: mocks.deleteProperty,
    deleteUnitSafely: mocks.deleteUnit,
    updatePropertyDetails: mocks.updateProperty,
    updateUnitUsageMode: mocks.updateUsage,
    getPropertyRentalIntent: mocks.getRentalIntent,
  };
});

const membership: Membership = {
  membership_id: PROPERTY_ID,
  property_id: PROPERTY_ID,
  property_name: 'Maple House',
  unit_id: UNIT_ID,
  unit_name: 'Main unit',
  tenancy_id: null,
  role: 'landlord',
  status: 'active',
  joined_at: null,
  city: 'Austin',
  state: 'TX',
  usage_mode: 'unknown',
};

const units = [
  { id: UNIT_ID, property_id: PROPERTY_ID, name: 'Main unit', archived_at: null },
  { id: UNIT_ID_2, property_id: PROPERTY_ID, name: 'Garden unit', archived_at: null },
];

function renderPanel(props: Partial<Parameters<typeof HouseSettingsPanel>[0]> = {}) {
  return render(<I18nProvider><HouseSettingsPanel membership={membership} {...props} /></I18nProvider>);
}

describe('HouseSettingsPanel permanent deletion', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.spyOn(window, 'confirm').mockReturnValue(true);
    mocks.listUnits.mockResolvedValue(units);
    mocks.deleteProperty.mockResolvedValue({ deleted: true, dependencies: [] });
    mocks.deleteUnit.mockResolvedValue({ deleted: true, dependencies: [] });
    mocks.updateProperty.mockResolvedValue(undefined);
    mocks.updateUsage.mockResolvedValue(undefined);
    mocks.getRentalIntent.mockResolvedValue(null);
  });

  it('saves a deliberately selected rental intent with the property details', async () => {
    mocks.getRentalIntent.mockResolvedValue('undecided');
    const user = userEvent.setup();
    renderPanel();
    const intent = await screen.findByRole('combobox', { name: /Rental intention/ });
    await waitFor(() => expect(intent).toHaveValue('undecided'));
    await user.selectOptions(intent, 'not_renting');
    await user.click(screen.getByRole('button', { name: 'Save house settings' }));
    await waitFor(() => expect(mocks.updateProperty).toHaveBeenCalledWith(PROPERTY_ID, {
      name: 'Maple House', city: 'Austin', state: 'TX', rentalIntent: 'not_renting',
    }));
  });

  it('cancels property deletion before calling the RPC', async () => {
    vi.mocked(window.confirm).mockReturnValue(false);
    const user = userEvent.setup();
    renderPanel();
    await screen.findByRole('button', { name: 'Delete Main unit permanently' });
    await user.click(screen.getByRole('button', { name: 'Delete property permanently' }));
    expect(window.confirm).toHaveBeenCalledWith(expect.stringContaining('cannot be undone'));
    expect(mocks.deleteProperty).not.toHaveBeenCalled();
  });

  it('deletes a property once, clears dirty state and invokes the success callback', async () => {
    let resolveDelete!: (value: { deleted: true; dependencies: [] }) => void;
    mocks.deleteProperty.mockReturnValue(new Promise(resolve => { resolveDelete = resolve; }));
    const user = userEvent.setup();
    const onPropertyDeleted = vi.fn();
    const onDirtyChange = vi.fn();
    renderPanel({ onPropertyDeleted, onDirtyChange });
    const button = await screen.findByRole('button', { name: 'Delete property permanently' });
    await user.click(button);
    expect(button).toBeDisabled();
    await user.click(button);
    expect(mocks.deleteProperty).toHaveBeenCalledTimes(1);
    resolveDelete({ deleted: true, dependencies: [] });
    await waitFor(() => expect(onPropertyDeleted).toHaveBeenCalledWith(PROPERTY_ID));
    expect(onDirtyChange).toHaveBeenCalledWith(false);
  });

  it('keeps the property and shows understandable dependency counts when blocked', async () => {
    mocks.deleteProperty.mockResolvedValue({
      deleted: false,
      reason: 'dependencies',
      dependencies: [{ table: 'tenancies', count: 2 }, { table: 'audit_events', count: 5 }],
    });
    const user = userEvent.setup();
    const onPropertyDeleted = vi.fn();
    renderPanel({ onPropertyDeleted });
    await user.click(await screen.findByRole('button', { name: 'Delete property permanently' }));
    const alert = await screen.findByRole('alert');
    expect(alert).toHaveTextContent('leases (2)');
    expect(alert).toHaveTextContent('audit events (5)');
    expect(onPropertyDeleted).not.toHaveBeenCalled();
    expect(screen.getByDisplayValue('Maple House')).toBeInTheDocument();
  });

  it('does not use last_unit as a property deletion explanation', async () => {
    mocks.deleteProperty.mockResolvedValue({ deleted: false, reason: 'last_unit', dependencies: [] });
    const user = userEvent.setup();
    renderPanel();
    await user.click(await screen.findByRole('button', { name: 'Delete property permanently' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('server did not allow this deletion');
    expect(screen.queryByText(/last unit/i)).not.toBeInTheDocument();
  });

  it('passes the current property id for unit deletion and removes only the successful row', async () => {
    mocks.listUnits.mockResolvedValueOnce(units).mockResolvedValueOnce([units[0]]);
    const user = userEvent.setup();
    const onUnitDeleted = vi.fn();
    renderPanel({ onUnitDeleted });
    await user.click(await screen.findByRole('button', { name: 'Delete Garden unit permanently' }));
    await waitFor(() => expect(mocks.deleteUnit).toHaveBeenCalledWith(UNIT_ID_2, PROPERTY_ID));
    await waitFor(() => expect(screen.queryByRole('button', { name: 'Delete Garden unit permanently' })).not.toBeInTheDocument());
    expect(onUnitDeleted).toHaveBeenCalledWith(UNIT_ID_2, false);
    expect(screen.getByRole('button', { name: 'Delete Main unit permanently' })).toBeInTheDocument();
  });

  it('shows last_unit and retains the unit after a blocked delete', async () => {
    mocks.deleteUnit.mockResolvedValue({ deleted: false, reason: 'last_unit', dependencies: [] });
    const user = userEvent.setup();
    renderPanel();
    const button = await screen.findByRole('button', { name: 'Delete Main unit permanently' });
    await user.click(button);
    expect(await screen.findByRole('alert')).toHaveTextContent('last unit');
    expect(button).toBeInTheDocument();
    expect(screen.getByText('Main unit')).toBeInTheDocument();
  });

  it('retains the unit and shows the generic history fallback for an empty dependency list', async () => {
    mocks.deleteUnit.mockResolvedValue({ deleted: false, reason: 'dependencies', dependencies: [] });
    const user = userEvent.setup();
    renderPanel();
    await user.click(await screen.findByRole('button', { name: 'Delete Main unit permanently' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('leases, work orders, applications, audit events');
    expect(screen.getByText('Main unit')).toBeInTheDocument();
  });

  it('keeps units and settings visible after a network failure', async () => {
    mocks.deleteUnit.mockRejectedValue(new Error('network'));
    const user = userEvent.setup();
    renderPanel();
    await user.click(await screen.findByRole('button', { name: 'Delete Main unit permanently' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('Deletion did not complete');
    expect(screen.getByText('Main unit')).toBeInTheDocument();
    expect(screen.getByDisplayValue('Maple House')).toBeInTheDocument();
  });
});
