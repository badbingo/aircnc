import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { I18nProvider } from '../../lib/i18n';
import { MyRental, formatRentalAddress } from './MyRental';
import { RentalPhotoGallery } from './RentalPhotoGallery';
import { downloadRentalAttachment, getMyRental, searchMyRentalItems, subscribeRentalChanges, type RentalDetails } from '../../data/rentals';
import { downloadRentalPhoto } from './rentalPhotos';

vi.mock('./rentalPhotos', () => ({ downloadRentalPhoto: vi.fn() }));

vi.mock('../../data/rentals', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/rentals')>(),
  getMyRental: vi.fn(),
  searchMyRentalItems: vi.fn(),
  downloadRentalAttachment: vi.fn(),
  subscribeRentalChanges: vi.fn(),
}));

const rental: RentalDetails = {
  tenancy: { id: 'tenancy-a', role: 'tenant', starts_on: '2026-01-01', ends_on: null },
  property: {
    id: 'property-a', name: 'Garden Property', address_line1: '123 Maple Street', address_line2: 'ADU',
    city: 'Austin', state: 'TX', postal_code: '78701', country: 'US',
  },
  unit: { id: 'unit-a', name: 'Garden ADU', bedrooms: 1, bathrooms: 1, square_feet: 650 },
  photos: [
    { id: 'photo-cover', caption: 'Sunlit living room', storage_path: 'unit-a/cover-secret.jpg', sort_order: 0, is_cover: true, width: 1600, height: 1000 },
    { id: 'photo-kitchen', caption: 'Kitchen entrance', storage_path: 'unit-a/kitchen-secret.jpg', sort_order: 1, is_cover: false, width: 1200, height: 900 },
  ],
  items: [
    {
      id: 'item-guide', category: 'check_in', title: 'Arrival instructions', body: 'Gate code 4321',
      sort_order: 0, created_at: '', updated_at: '',
      attachments: [{ id: 'attachment-a', original_name: 'Wi-Fi guide.pdf', mime_type: 'application/pdf', size_bytes: 240_000, created_at: '' }],
    },
    {
      id: 'item-utility', category: 'utilities', title: 'Utilities', body: 'Water valve behind the planter.',
      sort_order: 1, created_at: '', updated_at: '', attachments: [],
    },
  ],
};

function renderRental() {
  return render(<I18nProvider><MyRental tenancyId="tenancy-a" /></I18nProvider>);
}

describe('tenant My Rental', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    let objectUrlSequence = 0;
    vi.stubGlobal('URL', {
      ...URL,
      createObjectURL: vi.fn(() => `blob:rental-photo-${++objectUrlSequence}`),
      revokeObjectURL: vi.fn(),
    });
    vi.mocked(downloadRentalPhoto).mockResolvedValue(new Blob(['photo'], { type: 'image/jpeg' }));
    vi.mocked(getMyRental).mockResolvedValue(rental);
    vi.mocked(searchMyRentalItems).mockResolvedValue([{
      id: 'item-guide', category: 'check_in', title: 'Arrival instructions', body: 'Gate code 4321',
      sort_order: 0, updated_at: '', matched_field: 'body',
    }]);
    vi.mocked(downloadRentalAttachment).mockResolvedValue({ blob: new Blob(['test'], { type: 'application/pdf' }), name: 'Wi-Fi guide.pdf' });
    vi.mocked(subscribeRentalChanges).mockReturnValue(() => {});
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it('renders only whitelisted shared content grouped by category with full address', async () => {
    renderRental();
    expect(await screen.findByRole('heading', { name: 'Garden ADU' })).toBeInTheDocument();
    expect(screen.getByText(/123 Maple Street, ADU · Austin, TX 78701 · US/)).toBeInTheDocument();
    expect(screen.getByRole('heading', { name: /Check-in/ })).toBeInTheDocument();
    expect(screen.getByText('Gate code 4321')).toBeInTheDocument();
    expect(screen.getByText('Water valve behind the planter.')).toBeInTheDocument();
    expect(screen.queryByText(/Mortgage/)).not.toBeInTheDocument();
    expect(screen.getByTestId('my-rental')).toHaveTextContent('separate records');
  });

  it('searches within the active tenancy and clears back to all shared items', async () => {
    const user = userEvent.setup();
    renderRental();
    await screen.findByRole('heading', { name: 'Utilities' });
    await user.type(screen.getByLabelText('Search shared home details'), 'GATE');
    await user.click(screen.getByRole('button', { name: 'Search' }));
    await waitFor(() => expect(searchMyRentalItems).toHaveBeenCalledWith('tenancy-a', 'GATE'));
    await waitFor(() => expect(screen.queryByText('Water valve behind the planter.')).not.toBeInTheDocument());
    await user.click(screen.getByRole('button', { name: 'Clear search' }));
    expect(screen.getByText('Water valve behind the planter.')).toBeInTheDocument();
  });

  it('shows an empty search result without inventing hidden content', async () => {
    const user = userEvent.setup();
    vi.mocked(searchMyRentalItems).mockResolvedValue([]);
    renderRental();
    await screen.findByRole('heading', { name: 'Utilities' });
    await user.type(screen.getByLabelText('Search shared home details'), 'mortgage');
    await user.click(screen.getByRole('button', { name: 'Search' }));
    expect(await screen.findByRole('heading', { name: 'No matching shared details' })).toBeInTheDocument();
    expect(screen.queryByTestId('rental-item')).not.toBeInTheDocument();
  });

  it('downloads via the authenticated data layer and surfaces revoked-file failure', async () => {
    const user = userEvent.setup();
    renderRental();
    const download = await screen.findByRole('button', { name: 'Open attachment Wi-Fi guide.pdf' });
    await user.click(download);
    await waitFor(() => expect(downloadRentalAttachment).toHaveBeenCalledWith('attachment-a'));
    vi.mocked(downloadRentalAttachment).mockRejectedValueOnce(new Error('attachment_not_shared'));
    await user.click(download);
    expect(await screen.findByRole('alert')).toHaveTextContent('no longer shared');
  });

  it('distinguishes an empty default-private rental from a load failure', async () => {
    vi.mocked(getMyRental).mockResolvedValueOnce({ ...rental, items: [] });
    const { unmount } = renderRental();
    expect(await screen.findByRole('heading', { name: 'No shared home details yet' })).toBeInTheDocument();
    unmount();
    vi.mocked(getMyRental).mockRejectedValueOnce(new Error('active tenancy not found'));
    renderRental();
    expect(await screen.findByRole('heading', { name: "Couldn't refresh" })).toBeInTheDocument();
  });

  it('refreshes on grant changes and removes a newly revoked item from an active search', async () => {
    const user = userEvent.setup();
    let notify = () => {};
    vi.mocked(subscribeRentalChanges).mockImplementation((_unitId, onChange) => {
      notify = onChange;
      return () => {};
    });
    renderRental();
    await screen.findByRole('heading', { name: 'Utilities' });
    await user.type(screen.getByLabelText('Search shared home details'), 'GATE');
    await user.click(screen.getByRole('button', { name: 'Search' }));
    await waitFor(() => expect(screen.queryByText('Water valve behind the planter.')).not.toBeInTheDocument());
    vi.mocked(getMyRental).mockResolvedValue({ ...rental, items: [] });
    vi.mocked(searchMyRentalItems).mockResolvedValue([]);
    notify();
    await waitFor(() => expect(screen.getByRole('heading', { name: 'No shared home details yet' })).toBeInTheDocument());
    expect(subscribeRentalChanges).toHaveBeenCalledWith('unit-a', expect.any(Function));
  });

  it('ignores an earlier search response after clearing', async () => {
    const user = userEvent.setup();
    let resolveSearch: (value: Array<{ id: string; category: 'check_in'; title: string; body: string; sort_order: number; updated_at: string; matched_field: 'body' }>) => void = () => {};
    vi.mocked(searchMyRentalItems).mockReturnValueOnce(new Promise(resolve => { resolveSearch = resolve; }));
    renderRental();
    await screen.findByRole('heading', { name: 'Utilities' });
    await user.type(screen.getByLabelText('Search shared home details'), 'GATE');
    await user.click(screen.getByRole('button', { name: 'Search' }));
    await user.click(screen.getByRole('button', { name: 'Clear search' }));
    resolveSearch([]);
    await waitFor(() => expect(screen.getByText('Water valve behind the planter.')).toBeInTheDocument());
    expect(screen.getByText('Gate code 4321')).toBeInTheDocument();
  });

  it('keeps loaded guidance visible when a silent refresh fails', async () => {
    let notify = () => {};
    vi.mocked(subscribeRentalChanges).mockImplementation((_unitId, onChange) => {
      notify = onChange;
      return () => {};
    });
    renderRental();
    expect(await screen.findByText('Gate code 4321')).toBeInTheDocument();
    vi.mocked(getMyRental).mockRejectedValueOnce(new Error('network unavailable'));
    notify();
    expect(await screen.findByText(/couldn't check for the latest access changes/i)).toBeInTheDocument();
    expect(screen.getByText('Gate code 4321')).toBeInTheDocument();
    expect(screen.queryByRole('heading', { name: "Couldn't refresh" })).not.toBeInTheDocument();
  });

  it('formats address without duplicating the unit nickname', () => {
    expect(formatRentalAddress(rental.property)).toBe('123 Maple Street, ADU · Austin, TX 78701 · US');
  });

  it('loads private photos into object URLs and supports thumbnails, expansion and captions', async () => {
    const user = userEvent.setup();
    const { container } = renderRental();
    const cover = await screen.findByRole('img', { name: 'Sunlit living room' });
    await waitFor(() => expect(cover).toHaveAttribute('src', expect.stringMatching(/^blob:rental-photo-/)));
    expect(downloadRentalPhoto).toHaveBeenCalledWith('unit-a/cover-secret.jpg', expect.any(AbortSignal));
    expect(downloadRentalPhoto).toHaveBeenCalledWith('unit-a/kitchen-secret.jpg', expect.any(AbortSignal));
    expect(container.innerHTML).not.toContain('cover-secret.jpg');
    expect(container.innerHTML).not.toContain('kitchen-secret.jpg');
    expect(screen.getByText('Cover')).toBeInTheDocument();

    await user.click(screen.getByRole('button', { name: 'View photo: Kitchen entrance' }));
    expect(await screen.findByRole('img', { name: 'Kitchen entrance' })).toBeInTheDocument();
    expect(screen.getByText('2 / 2')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'View all 2 photos' }));
    expect(screen.getByRole('region', { name: 'All shared photos' })).toBeInTheDocument();
    expect(screen.getAllByRole('img', { name: 'Kitchen entrance' }).length).toBeGreaterThan(1);
    await user.click(screen.getByRole('button', { name: 'Show fewer photos' }));
    expect(screen.queryByRole('region', { name: 'All shared photos' })).not.toBeInTheDocument();
  });

  it('keeps the guide usable when a photo fails and retries only that photo', async () => {
    const user = userEvent.setup();
    vi.mocked(downloadRentalPhoto).mockRejectedValueOnce(new Error('photo_not_shared'));
    renderRental();
    expect(await screen.findByText('Sunlit living room')).toBeInTheDocument();
    expect(await screen.findByRole('heading', { name: 'Photo unavailable' })).toBeInTheDocument();
    expect(screen.getByText('Gate code 4321')).toBeInTheDocument();
    expect(await screen.findByRole('button', { name: 'View photo: Kitchen entrance' })).toBeInTheDocument();

    vi.mocked(downloadRentalPhoto).mockResolvedValueOnce(new Blob(['retry'], { type: 'image/jpeg' }));
    await user.click(screen.getByRole('button', { name: 'Try again' }));
    expect(await screen.findByRole('img', { name: 'Sunlit living room' })).toHaveAttribute('src', expect.stringMatching(/^blob:rental-photo-/));
    expect(downloadRentalPhoto).toHaveBeenCalledTimes(3);
  });

  it('revokes ready object URLs on unmount and ignores late completions', async () => {
    let resolveDownload: ((blob: Blob) => void) | undefined;
    vi.mocked(downloadRentalPhoto).mockImplementationOnce(() => new Promise(resolve => {
      resolveDownload = resolve;
    }));
    const photos = rental.photos ?? [];
    const view = render(<I18nProvider><RentalPhotoGallery photos={[photos[0]]} tenancyId="tenancy-a" /></I18nProvider>);
    await waitFor(() => expect(downloadRentalPhoto).toHaveBeenCalledOnce());
    resolveDownload?.(new Blob(['ready'], { type: 'image/jpeg' }));
    expect(await screen.findByRole('img', { name: 'Sunlit living room' })).toBeInTheDocument();
    view.unmount();
    expect(URL.revokeObjectURL).toHaveBeenCalledWith('blob:rental-photo-1');
  });

  it('revokes the old URL and does not reuse it after switching tenancy', async () => {
    vi.mocked(downloadRentalPhoto)
      .mockResolvedValueOnce(new Blob(['old-ready'], { type: 'image/jpeg' }))
      .mockImplementationOnce(() => new Promise(() => {}));
    const photos = rental.photos ?? [];
    const view = render(<I18nProvider><RentalPhotoGallery photos={[photos[0]]} tenancyId="tenancy-a" /></I18nProvider>);
    expect(await screen.findByRole('img', { name: 'Sunlit living room' })).toBeInTheDocument();
    view.rerender(<I18nProvider><RentalPhotoGallery photos={[photos[0]]} tenancyId="tenancy-b" /></I18nProvider>);
    await waitFor(() => expect(downloadRentalPhoto).toHaveBeenCalledTimes(2));
    await waitFor(() => expect(URL.revokeObjectURL).toHaveBeenCalledWith('blob:rental-photo-1'));
    expect(screen.queryByRole('img', { name: 'Sunlit living room' })).not.toBeInTheDocument();
  });

  it('shows the designed no-photo state and accepts older fixtures without photos', async () => {
    vi.mocked(getMyRental).mockResolvedValueOnce({ ...rental, photos: [] });
    const { unmount } = renderRental();
    expect(await screen.findByTestId('rental-photo-empty')).toBeInTheDocument();
    expect(screen.getByRole('heading', { name: 'Your home story starts here' })).toBeInTheDocument();
    expect(screen.getByText('Only photos explicitly shared with you are shown.')).toBeInTheDocument();
    expect(downloadRentalPhoto).not.toHaveBeenCalled();
    unmount();

    const legacy = { ...rental } as Partial<RentalDetails>;
    delete legacy.photos;
    vi.mocked(getMyRental).mockResolvedValueOnce(legacy as RentalDetails);
    renderRental();
    expect(await screen.findByTestId('rental-photo-empty')).toBeInTheDocument();
  });
});
