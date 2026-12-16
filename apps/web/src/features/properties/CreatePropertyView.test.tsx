import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import type { Session } from '@supabase/supabase-js';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { I18nProvider } from '../../lib/i18n';
import { CreatePropertyView, creationDraftKey } from './CreatePropertyView';
import { PROPERTY_ID, UNIT_ID } from './propertyTestFixtures';

const mocks = vi.hoisted(() => ({ create: vi.fn(), getOwned: vi.fn() }));

vi.mock('../../data/portfolio', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/portfolio')>(),
  createPropertyWithUnit: mocks.create,
  getOwnedProperty: mocks.getOwned,
}));

const session = { user: { id: 'user-r8' } } as Session;
const operationUnitId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const wholeHomeCreated = { propertyId: PROPERTY_ID, unitId: null };

async function chooseMultiUnit(user: ReturnType<typeof userEvent.setup>) {
  await user.click(screen.getByRole('radio', { name: /Multi-unit/ }));
}

function renderCreate(onCreated = vi.fn(async () => undefined)) {
  render(<I18nProvider><CreatePropertyView session={session} onBack={vi.fn()} onCreated={onCreated} /></I18nProvider>);
  return onCreated;
}

describe('CreatePropertyView rental intent', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    sessionStorage.clear();
    mocks.create.mockResolvedValue({ propertyId: PROPERTY_ID, unitId: UNIT_ID });
    mocks.getOwned.mockResolvedValue(null);
  });

  it('defaults to whole_home and creates directly at null unit scope', async () => {
    mocks.create.mockResolvedValueOnce(wholeHomeCreated);
    const user = userEvent.setup();
    const onCreated = renderCreate();
    const intent = screen.getByRole('combobox', { name: /Rental intention/ });
    expect(intent).toHaveValue('undecided');
    expect(screen.getByRole('radio', { name: /Whole home/ })).toBeChecked();
    expect(screen.queryByLabelText('First unit name')).not.toBeInTheDocument();
    await user.type(screen.getByLabelText('Property name'), 'Maple Home');
    await user.click(screen.getByRole('button', { name: 'Create property' }));

    await waitFor(() => expect(mocks.create).toHaveBeenCalledTimes(1));
    expect(mocks.create.mock.calls[0][1]).toMatchObject({
      name: 'Maple Home', city: '', state: '', layoutMode: 'whole_home',
      rentalIntent: 'undecided', usageMode: 'unknown',
    });
    expect(mocks.create.mock.calls[0][1]).not.toHaveProperty('unitName');
    expect(onCreated).toHaveBeenCalledWith(PROPERTY_ID, null);
  });

  it('keeps the explicit multi-unit first-unit flow and its usage mode', async () => {
    const user = userEvent.setup();
    const onCreated = renderCreate();
    await chooseMultiUnit(user);
    await user.type(screen.getByLabelText('Property name'), 'Maple Duplex');
    await user.type(screen.getByLabelText('First unit name'), 'Unit 1');
    await user.click(screen.getByRole('button', { name: 'Create property & unit' }));

    await waitFor(() => expect(mocks.create).toHaveBeenCalledTimes(1));
    expect(mocks.create.mock.calls[0][1]).toMatchObject({
      name: 'Maple Duplex', unitName: 'Unit 1', layoutMode: 'multi_unit',
    });
    expect(onCreated).toHaveBeenCalledWith(PROPERTY_ID, UNIT_ID);
  });

  it('submits not_renting independently from the unit usage mode', async () => {
    const user = userEvent.setup();
    renderCreate();
    await chooseMultiUnit(user);
    await user.type(screen.getByLabelText('Property name'), 'Owner occupied');
    await user.type(screen.getByLabelText('First unit name'), 'Main home');
    await user.selectOptions(screen.getByRole('combobox', { name: /Rental intention/ }), 'not_renting');
    await user.selectOptions(screen.getByRole('combobox', { name: /Current use/ }), 'owner_occupied');
    await user.click(screen.getByRole('button', { name: 'Create property & unit' }));

    await waitFor(() => expect(mocks.create).toHaveBeenCalledTimes(1));
    expect(mocks.create.mock.calls[0][1]).toMatchObject({
      rentalIntent: 'not_renting', usageMode: 'owner_occupied',
    });
    expect(screen.queryByLabelText(/address line/i)).not.toBeInTheDocument();
  });

  it('requires a first unit name only after choosing multi-unit', async () => {
    const user = userEvent.setup();
    renderCreate();
    await chooseMultiUnit(user);
    await user.type(screen.getByLabelText('Property name'), 'Maple Residence');
    await user.type(screen.getByLabelText('First unit name'), '   ');
    await user.click(screen.getByRole('button', { name: 'Create property & unit' }));

    await waitFor(() => expect(screen.getByRole('alert')).toHaveTextContent('Property and unit names are required.'));
    expect(mocks.create).not.toHaveBeenCalled();
  });

  it('restores a saved not_renting intent for an incomplete property', async () => {
    sessionStorage.setItem(creationDraftKey(session.user.id), JSON.stringify({
      propertyId: PROPERTY_ID, unitOperationId: operationUnitId,
      name: 'Recovered Home', unitName: 'Main home', rentalIntent: 'not_renting', layoutMode: 'multi_unit',
    }));
    mocks.getOwned.mockResolvedValue({
      propertyId: PROPERTY_ID, name: 'Recovered Home', propertyType: 'single_family',
      city: '', state: '', country: 'US', rentalIntent: 'not_renting', layoutMode: 'multi_unit',
    });
    renderCreate();
    const intent = await screen.findByRole('combobox', { name: /Rental intention/ });
    await waitFor(() => expect(intent).toHaveValue('not_renting'));
    expect(screen.getByLabelText('Property name')).toHaveValue('Recovered Home');
    expect(screen.getByLabelText('First unit name')).toHaveValue('Main home');
  });
});
