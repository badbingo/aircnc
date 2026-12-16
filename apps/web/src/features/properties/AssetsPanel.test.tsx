import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { AssetsPanel } from './AssetsPanel';
import { translateProperty } from './propertyCopy';
import { makeAsset, PROPERTY_ID, UNIT_ID } from './propertyTestFixtures';

const UNIT_B = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const units = [
  { id: UNIT_ID, property_id: PROPERTY_ID, name: 'Unit A', archived_at: null },
  { id: UNIT_B, property_id: PROPERTY_ID, name: 'Unit B', archived_at: null },
];

const mocks = vi.hoisted(() => ({
  list: vi.fn(), create: vi.fn(), update: vi.fn(), archive: vi.fn(),
}));

vi.mock('../../data/propertyV2', async importOriginal => {
  const actual = await importOriginal<typeof import('../../data/propertyV2')>();
  return {
    ...actual,
    listAssets: mocks.list,
    createAsset: mocks.create,
    updateAsset: mocks.update,
    setAssetArchived: mocks.archive,
  };
});

vi.mock('./AssetDocuments', () => ({ AssetDocuments: () => null }));

const t = (key: Parameters<typeof translateProperty>[1], variables?: Record<string, string | number>) =>
  translateProperty('en', key, variables);

function renderPanel() {
  return render(<AssetsPanel propertyId={PROPERTY_ID} unitId={UNIT_ID} units={units} language="en" t={t} />);
}

describe('AssetsPanel', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mocks.list.mockResolvedValue([makeAsset()]);
    mocks.archive.mockImplementation(async (asset, archived) => ({
      ...asset, archived_at: archived ? '2026-12-08T12:00:00Z' : null,
    }));
  });

  it('shows owner details, warranty and validated call/website links', async () => {
    renderPanel();
    expect(await screen.findByRole('heading', { name: 'Carrier 25VNA' })).toBeInTheDocument();
    expect(screen.getByText('SECRET-SERIAL-123')).toBeInTheDocument();
    expect(screen.getByText('Warranty ends 2027-01-10')).toBeInTheDocument();
    expect(screen.getByRole('link', { name: 'Call: Carrier 25VNA' })).toHaveAttribute('href', 'tel:+18005550199');
    const website = screen.getByRole('link', { name: 'Open manufacturer or supplier website: Carrier 25VNA' });
    expect(website).toHaveAttribute('href', 'https://manufacturer.example/support');
    expect(website).toHaveAttribute('rel', expect.stringContaining('noopener'));
  });

  it('saves website contact text without requiring a URL format', async () => {
    const user = userEvent.setup();
    const updated = { ...makeAsset(), support_website: 'Www.samsung.com' };
    mocks.update.mockResolvedValue(updated);
    renderPanel();
    await user.click(await screen.findByRole('button', { name: 'Edit: Carrier 25VNA' }));
    const input = screen.getByLabelText('Manufacturer support website');
    await user.clear(input);
    await user.type(input, 'Www.samsung.com');
    await user.click(screen.getByRole('button', { name: 'Save changes' }));

    await waitFor(() => expect(mocks.update).toHaveBeenCalledTimes(1));
    expect(mocks.update.mock.calls[0][1]).toMatchObject({ support_website: 'Www.samsung.com' });
    expect(await screen.findByText('Equipment saved.')).toBeInTheDocument();
    expect(input).not.toHaveAttribute('aria-invalid', 'true');
  });

  it('archives and restores an asset with explicit controls', async () => {
    const user = userEvent.setup();
    renderPanel();
    const archive = await screen.findByRole('button', { name: 'Archive: Carrier 25VNA' });
    await user.click(archive);
    await waitFor(() => expect(mocks.archive).toHaveBeenCalledWith(expect.objectContaining({ id: '44444444-4444-4444-8444-444444444444' }), true));
    expect(await screen.findByRole('button', { name: 'Restore: Carrier 25VNA' })).toBeInTheDocument();
  });

  it('loads explicit property-all only in overview and preserves each edited asset unit', async () => {
    const user = userEvent.setup();
    const unitBAsset = { ...makeAsset(), id: '55555555-5555-4555-8555-555555555555', unit_id: UNIT_B, brand: 'Unit B HVAC' };
    mocks.list.mockResolvedValue([makeAsset(), unitBAsset]);
    mocks.update.mockImplementation(async asset => asset);
    render(<AssetsPanel propertyId={PROPERTY_ID} unitId={null} units={units} propertyOverview language="en" t={t} />);

    expect(await screen.findByRole('heading', { name: 'Unit B HVAC 25VNA' })).toBeInTheDocument();
    expect(mocks.list).toHaveBeenCalledWith(PROPERTY_ID, null, true);
    await user.click(screen.getAllByRole('button', { name: 'Edit: Carrier 25VNA' })[0]);
    await user.click(screen.getByRole('button', { name: 'Save changes' }));
    await waitFor(() => expect(mocks.update).toHaveBeenCalledTimes(1));
    expect(mocks.update.mock.calls[0][1]).toMatchObject({ property_id: PROPERTY_ID, unit_id: UNIT_ID });
  });

  it('uses the selected unit when editing an overview asset', async () => {
    const user = userEvent.setup();
    const unitBAsset = { ...makeAsset(), id: '55555555-5555-4555-8555-555555555555', unit_id: UNIT_B, brand: 'Unit B HVAC' };
    mocks.list.mockResolvedValue([unitBAsset]);
    mocks.update.mockImplementation(async (_asset, draft) => ({ ...unitBAsset, ...draft }));
    render(<AssetsPanel propertyId={PROPERTY_ID} unitId={null} units={units} propertyOverview language="en" t={t} />);

    await user.click(await screen.findByRole('button', { name: 'Edit: Unit B HVAC 25VNA' }));
    const unitSelect = screen.getByLabelText('Unit');
    expect(unitSelect).toHaveValue(UNIT_B);
    await user.selectOptions(unitSelect, UNIT_ID);
    await user.click(screen.getByRole('button', { name: 'Save changes' }));

    await waitFor(() => expect(mocks.update).toHaveBeenCalledTimes(1));
    expect(mocks.update.mock.calls[0][1]).toMatchObject({ property_id: PROPERTY_ID, unit_id: UNIT_ID });
  });

  it('defaults new overview equipment to public and allows a real unit', async () => {
    const user = userEvent.setup();
    mocks.create.mockImplementation(async write => ({ ...makeAsset(), ...write }));
    render(<AssetsPanel propertyId={PROPERTY_ID} unitId={null} units={units} propertyOverview language="en" t={t} />);
    await user.click(await screen.findByRole('button', { name: 'Add equipment' }));
    const unitSelect = screen.getByLabelText('Unit');
    expect(unitSelect).toHaveValue('');
    await user.selectOptions(unitSelect, UNIT_B);
    await user.click(screen.getByRole('button', { name: 'Save changes' }));
    await waitFor(() => expect(mocks.create).toHaveBeenCalledTimes(1));
    expect(mocks.create.mock.calls[0][0]).toMatchObject({ property_id: PROPERTY_ID, unit_id: UNIT_B });
  });

  it('searches serial numbers and hides non-matching equipment', async () => {
    const user = userEvent.setup();
    renderPanel();
    const search = await screen.findByRole('textbox', { name: 'Search equipment' });
    await user.type(search, 'no-such-serial');
    expect(await screen.findByRole('heading', { name: 'No equipment matches this search and filter.' })).toBeInTheDocument();
    expect(screen.queryByRole('heading', { name: 'Carrier 25VNA' })).not.toBeInTheDocument();
  });
});
