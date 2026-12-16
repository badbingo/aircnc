import { render, screen, waitFor } from '@testing-library/react';
import userEvent, { type UserEvent } from '@testing-library/user-event';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { PrivateDetailsPanel } from './PrivateDetailsPanel';
import { translateProperty } from './propertyCopy';
import { PROPERTY_ID } from './propertyTestFixtures';

const mocks = vi.hoisted(() => ({ load: vi.fn(), save: vi.fn(), remove: vi.fn() }));

vi.mock('../../data/propertyV2', async importOriginal => {
  const actual = await importOriginal<typeof import('../../data/propertyV2')>();
  return { ...actual, loadPrivateDetails: mocks.load, savePrivateDetails: mocks.save, deletePrivateDetails: mocks.remove };
});

const PRIVATE_ROW_ID = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
const savedRecord = {
  id: PRIVATE_ROW_ID,
  property_id: PROPERTY_ID,
  year_built: 2001,
  renovated_year: null,
  purchased_on: null,
  purchase_year: null,
  purchase_price: null,
  purchase_currency: 'USD',
  lot_square_feet: null,
  ownership_type: 'trust' as const,
  ownership_entity: 'Family Trust',
  parcel_apn: 'APN-1',
  insurance_provider: 'Acme',
  insurance_policy_number: 'POLICY-1',
  insurance_coverage_amount: 500000,
  insurance_renews_on: '2027-01-01',
  annual_property_tax: 9000,
  hoa_name: 'Oak HOA',
  hoa_amount: 300,
  hoa_frequency: 'monthly' as const,
  mortgage_lender: 'Bank',
  mortgage_monthly_amount: 1800,
  insurance_note: 'Keep insurance',
  tax_note: '',
  private_note: 'Saved private note',
};

const t = (key: Parameters<typeof translateProperty>[1], variables?: Record<string, string | number>) =>
  translateProperty('en', key, variables);

describe('PrivateDetailsPanel', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mocks.load.mockResolvedValue(null);
    mocks.save.mockImplementation(async write => ({ ...write, id: PRIVATE_ROW_ID, updated_at: '2026-12-08T00:00:00Z' }));
    mocks.remove.mockResolvedValue(undefined);
    vi.spyOn(window, 'confirm').mockReturnValue(true);
  });

  it('reports draft dirtiness and clears it only after a successful save', async () => {
    const user = userEvent.setup();
    const onDirtyChange = vi.fn();
    mocks.save.mockImplementation(async write => ({ ...write, id: PRIVATE_ROW_ID, updated_at: '2026-12-08T00:00:00Z' }));
    render(<PrivateDetailsPanel propertyId={PROPERTY_ID} t={t} onDirtyChange={onDirtyChange} />);
    const note = await screen.findByLabelText('Private note');
    await user.type(note, 'Draft');
    await waitFor(() => expect(onDirtyChange).toHaveBeenLastCalledWith(true));
    await user.click(screen.getByRole('button', { name: 'Save changes' }));
    await waitFor(() => expect(onDirtyChange).toHaveBeenLastCalledWith(false));
    expect(mocks.save).toHaveBeenCalledTimes(1);
  });

  it('validates before saving and sends the exact owner-only property write', async () => {
    const user = userEvent.setup();
    render(<PrivateDetailsPanel propertyId={PROPERTY_ID} t={t} />);
    const price = await screen.findByLabelText('Purchase price');
    await user.type(price, '-10');
    await user.click(screen.getByRole('button', { name: 'Save changes' }));
    expect(await screen.findByText('Enter a non-negative amount with at most 12 integer digits and 2 decimals.')).toBeInTheDocument();
    expect(mocks.save).not.toHaveBeenCalled();

    await user.clear(price);
    await user.type(price, '125000.50');
    await user.type(screen.getByLabelText('Private note'), 'Only the owner may read this');
    await user.click(screen.getByRole('button', { name: 'Save changes' }));

    await waitFor(() => expect(mocks.save).toHaveBeenCalledWith(expect.objectContaining({
      property_id: PROPERTY_ID,
      purchase_price: 125000.5,
      private_note: 'Only the owner may read this',
      purchase_currency: 'USD',
    }), null));
    expect(await screen.findByRole('status')).toHaveTextContent('Private property details saved.');
  });

  it.each([
    ['blank', async (user: UserEvent) => {
      await user.type(screen.getByLabelText('Owner / title-holding entity'), '   ');
    }],
    ['default USD only', async (_user: UserEvent) => undefined],
    ['HOA frequency only', async (user: UserEvent) => {
      await user.selectOptions(screen.getByLabelText('HOA billing frequency'), 'monthly');
    }],
  ])('blocks %s without calling save', async (_label, fill) => {
    const user = userEvent.setup();
    render(<PrivateDetailsPanel propertyId={PROPERTY_ID} t={t} />);
    await screen.findByLabelText('Private note');
    await fill(user);
    await user.click(screen.getByRole('button', { name: 'Save changes' }));
    expect(await screen.findByText('Enter at least one private detail before saving. Blank text, currency alone and HOA frequency alone do not count.')).toBeInTheDocument();
    expect(mocks.save).not.toHaveBeenCalled();
  });

  it('allows a new blank profile to be saved with only one meaningful field', async () => {
    const user = userEvent.setup();
    render(<PrivateDetailsPanel propertyId={PROPERTY_ID} t={t} />);
    const provider = await screen.findByLabelText('Insurance provider');
    await user.type(provider, 'Only provider');
    await user.click(screen.getByRole('button', { name: 'Save changes' }));
    await waitFor(() => expect(mocks.save).toHaveBeenCalledTimes(1));
    expect(mocks.save.mock.calls[0][0]).toMatchObject({
      property_id: PROPERTY_ID, insurance_provider: 'Only provider',
      ownership_type: null, annual_property_tax: null, hoa_frequency: null,
    });
    expect(mocks.save.mock.calls[0][1]).toBeNull();
  });

  it('saves a single new field and passes the existing row id for scoped PATCH', async () => {
    const user = userEvent.setup();
    mocks.load.mockResolvedValue(savedRecord);
    render(<PrivateDetailsPanel propertyId={PROPERTY_ID} t={t} />);
    const provider = await screen.findByLabelText('Insurance provider');
    await waitFor(() => expect(provider).toHaveValue('Acme'));
    await user.clear(provider);
    await user.type(provider, 'One Field Insurance');
    await user.click(screen.getByRole('button', { name: 'Save changes' }));

    await waitFor(() => expect(mocks.save).toHaveBeenCalledTimes(1));
    expect(mocks.save.mock.calls[0][1]).toBe(PRIVATE_ROW_ID);
    expect(mocks.save.mock.calls[0][0]).toMatchObject({
      property_id: PROPERTY_ID, insurance_provider: 'One Field Insurance',
      ownership_type: 'trust', annual_property_tax: 9000,
    });
    expect(screen.getByLabelText('Annual property tax')).toHaveValue('9000');
  });

  it('round-trips all new owner-only fields through the form and saved record', async () => {
    const user = userEvent.setup();
    render(<PrivateDetailsPanel propertyId={PROPERTY_ID} t={t} />);
    await screen.findByLabelText('Private note');
    await user.selectOptions(screen.getByLabelText('Ownership type'), 'llc');
    await user.type(screen.getByLabelText('Owner / title-holding entity'), 'Maple LLC');
    await user.type(screen.getByLabelText('Assessor parcel number (APN)'), 'APN-9');
    await user.type(screen.getByLabelText('Insurance provider'), 'Acme');
    await user.type(screen.getByLabelText('Policy number'), 'POL-9');
    await user.type(screen.getByLabelText('Coverage amount'), '750000.25');
    await user.type(screen.getByLabelText('Renewal date'), '2027-03-01');
    await user.type(screen.getByLabelText('Annual property tax'), '12000');
    await user.type(screen.getByLabelText('HOA / association name'), 'Oak HOA');
    await user.type(screen.getByLabelText('HOA amount'), '450.50');
    await user.selectOptions(screen.getByLabelText('HOA billing frequency'), 'quarterly');
    await user.type(screen.getByLabelText('Mortgage lender'), 'Bank');
    await user.type(screen.getByLabelText('Monthly mortgage amount'), '2100');
    await user.click(screen.getByRole('button', { name: 'Save changes' }));

    await waitFor(() => expect(mocks.save).toHaveBeenCalledTimes(1));
    const write = mocks.save.mock.calls[0][0];
    expect(write).toMatchObject({
      ownership_type: 'llc', ownership_entity: 'Maple LLC', parcel_apn: 'APN-9',
      insurance_provider: 'Acme', insurance_policy_number: 'POL-9',
      insurance_coverage_amount: 750000.25, insurance_renews_on: '2027-03-01',
      annual_property_tax: 12000, hoa_name: 'Oak HOA', hoa_amount: 450.5,
      hoa_frequency: 'quarterly', mortgage_lender: 'Bank', mortgage_monthly_amount: 2100,
    });
    expect(screen.getByLabelText('Coverage amount')).toHaveValue('750000.25');
    expect(screen.getByLabelText('HOA billing frequency')).toHaveValue('quarterly');
  });

  it('keeps edits and reports failure when saving fails', async () => {
    mocks.save.mockRejectedValue(new Error('network unavailable'));
    const user = userEvent.setup();
    render(<PrivateDetailsPanel propertyId={PROPERTY_ID} t={t} />);
    const provider = await screen.findByLabelText('Insurance provider');
    await user.type(provider, 'Kept through failure');
    await user.type(screen.getByLabelText('Private note'), 'Unsaved but retained');
    await user.click(screen.getByRole('button', { name: 'Save changes' }));
    expect(await screen.findByText('The change could not be completed. Your input has been kept; please retry.')).toBeInTheDocument();
    expect(provider).toHaveValue('Kept through failure');
    expect(screen.getByLabelText('Private note')).toHaveValue('Unsaved but retained');
    await user.click(screen.getByRole('button', { name: 'Save changes' }));
    await waitFor(() => expect(mocks.save).toHaveBeenCalledTimes(2));
  });

  it('reports dirty state only for unsaved edits and clears it after reverting', async () => {
    const user = userEvent.setup();
    const onDirtyChange = vi.fn();
    mocks.load.mockResolvedValue(savedRecord);
    render(<PrivateDetailsPanel propertyId={PROPERTY_ID} t={t} onDirtyChange={onDirtyChange} />);
    const provider = await screen.findByLabelText('Insurance provider');
    await waitFor(() => expect(provider).toHaveValue('Acme'));
    await user.type(provider, ' changed');
    await waitFor(() => expect(onDirtyChange).toHaveBeenLastCalledWith(true));
    await user.clear(provider);
    await user.type(provider, 'Acme');
    await waitFor(() => expect(onDirtyChange).toHaveBeenLastCalledWith(false));
  });

  it('ignores a slow response from the previous property after switching scope', async () => {
    const otherPropertyId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    let resolveFirst!: (value: typeof savedRecord) => void;
    mocks.load.mockImplementation((id: string) => {
      if (id === PROPERTY_ID) return new Promise(resolve => { resolveFirst = resolve; });
      return Promise.resolve({ ...savedRecord, property_id: otherPropertyId, insurance_provider: 'Other Property' });
    });
    const { rerender } = render(<PrivateDetailsPanel propertyId={PROPERTY_ID} t={t} />);
    await screen.findByText('Loading records…');
    rerender(<PrivateDetailsPanel propertyId={otherPropertyId} t={t} />);
    const provider = await screen.findByLabelText('Insurance provider');
    await waitFor(() => expect(provider).toHaveValue('Other Property'));
    resolveFirst(savedRecord);
    await waitFor(() => expect(provider).toHaveValue('Other Property'));
    expect(screen.getByLabelText('Private note')).toHaveValue('Saved private note');
  });

  it('does not apply a late save response or mutation lock release to a new property', async () => {
    const otherPropertyId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    let resolveSave!: (value: typeof savedRecord) => void;
    mocks.save.mockImplementationOnce(() => new Promise(resolve => { resolveSave = resolve; }));
    const user = userEvent.setup();
    const { rerender } = render(<PrivateDetailsPanel propertyId={PROPERTY_ID} t={t} />);
    const provider = await screen.findByLabelText('Insurance provider');
    await user.type(provider, 'Old Property Draft');
    await user.click(screen.getByRole('button', { name: 'Save changes' }));
    expect(await screen.findByRole('button', { name: 'Saving…' })).toBeDisabled();

    rerender(<PrivateDetailsPanel propertyId={otherPropertyId} t={t} />);
    const nextProvider = await screen.findByLabelText('Insurance provider');
    await waitFor(() => expect(nextProvider).toHaveValue(''));
    resolveSave({ ...savedRecord, insurance_provider: 'Late Old Response' });
    await waitFor(() => expect(screen.getByRole('button', { name: 'Save changes' })).toBeEnabled());
    expect(nextProvider).toHaveValue('');
    expect(screen.queryByText('Private property details saved.')).not.toBeInTheDocument();
  });

  it('cancels clearing a saved profile and preserves all inputs', async () => {
    vi.mocked(window.confirm).mockReturnValue(false);
    const user = userEvent.setup();
    mocks.load.mockResolvedValue(savedRecord);
    render(<PrivateDetailsPanel propertyId={PROPERTY_ID} t={t} />);
    const note = await screen.findByLabelText('Private note');
    await waitFor(() => expect(note).toHaveValue('Saved private note'));
    await user.click(screen.getByRole('button', { name: 'Delete / clear saved private profile' }));
    expect(mocks.remove).not.toHaveBeenCalled();
    expect(note).toHaveValue('Saved private note');
  });

  it('clears to a clean editable state only after successful deletion', async () => {
    const user = userEvent.setup();
    const onDirtyChange = vi.fn();
    mocks.load.mockResolvedValue(savedRecord);
    render(<PrivateDetailsPanel propertyId={PROPERTY_ID} t={t} onDirtyChange={onDirtyChange} />);
    const note = await screen.findByLabelText('Private note');
    await waitFor(() => expect(note).toHaveValue('Saved private note'));
    await user.type(note, ' plus unsaved');
    await user.click(screen.getByRole('button', { name: 'Delete / clear saved private profile' }));
    await waitFor(() => expect(mocks.remove).toHaveBeenCalledWith(savedRecord));
    await waitFor(() => expect(note).toHaveValue(''));
    expect(screen.getByLabelText('Year built')).toHaveDisplayValue('');
    expect(screen.queryByRole('button', { name: 'Delete / clear saved private profile' })).not.toBeInTheDocument();
    expect(await screen.findByText('Private profile deleted. You can enter new details below.')).toBeInTheDocument();
    expect(onDirtyChange).toHaveBeenLastCalledWith(false);
  });

  it('keeps saved and unsaved input after deletion failure and does not clear the record', async () => {
    mocks.remove.mockRejectedValue(new Error('delete failed'));
    const user = userEvent.setup();
    mocks.load.mockResolvedValue(savedRecord);
    render(<PrivateDetailsPanel propertyId={PROPERTY_ID} t={t} />);
    const note = await screen.findByLabelText('Private note');
    await waitFor(() => expect(note).toHaveValue('Saved private note'));
    await user.type(note, ' retained edit');
    await user.click(screen.getByRole('button', { name: 'Delete / clear saved private profile' }));
    expect(await screen.findByText('The private profile was not deleted. Your saved values and unsaved edits remain; please retry.')).toBeInTheDocument();
    expect(note).toHaveValue('Saved private note retained edit');
    expect(screen.getByRole('button', { name: 'Delete / clear saved private profile' })).toBeInTheDocument();
  });
});
