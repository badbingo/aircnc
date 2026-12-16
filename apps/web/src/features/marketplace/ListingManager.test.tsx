import { cleanup, render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Session } from '@supabase/supabase-js';
import { I18nProvider } from '../../lib/i18n';
import { loadMemberships } from '../../data/auth';
import {
  deleteDraftListing,
  DraftListingHasDependenciesError,
  getManagedListing,
  listManagedListingPhotos,
  listManagedListings,
  listUnitPhotoOptions,
  prepareListingPhotos,
  retryListingPhoto,
  saveListing,
  transitionListing,
  type ListingRecord,
  type ManagedListingPhoto,
  type UnitPhotoOption,
} from '../../data/marketplace';
import { ListingManager } from './ListingManager';

vi.mock('../../data/auth', () => ({ loadMemberships: vi.fn() }));
vi.mock('../../data/marketplace', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/marketplace')>(),
  deleteDraftListing: vi.fn(),
  listManagedListings: vi.fn(),
  getManagedListing: vi.fn(),
  listManagedListingPhotos: vi.fn(),
  listUnitPhotoOptions: vi.fn(),
  saveListing: vi.fn(),
  transitionListing: vi.fn(),
  getApplicationFormForListing: vi.fn().mockResolvedValue(null),
  createListing: vi.fn(),
  setListingPhotos: vi.fn(),
  prepareListingPhotos: vi.fn(),
  retryListingPhoto: vi.fn(),
}));

const LISTING_ID = '11111111-1111-4111-8111-111111111111';
const LISTING_ID_2 = '22222222-2222-4222-8222-222222222222';
const UNIT_ID = '99999999-9999-4999-8999-999999999999';
const UNIT_PHOTO_1 = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const LISTING_PHOTO_1 = 'cccccccc-cccc-4ccc-8ccc-cccccccccccc';
const PUBLIC_PATH = `${LISTING_ID}/${LISTING_PHOTO_1}.jpg`;
const session = { user: { id: '88888888-8888-4888-8888-888888888888' } } as Session;

function listing(status: ListingRecord['status']): ListingRecord {
  return {
    id: LISTING_ID, property_id: 'p1', unit_id: 'u1', status, title: 'Sunny ADU',
    description: 'Public description', area_summary: 'Austin, TX', rent_amount: 1800, rent_currency: 'USD',
    rental_type: 'entire_unit', property_type: 'adu', bedrooms: 1, bathrooms: 1, square_feet: 650,
    available_from: null, highlights: ['Private entry'], pets_allowed: true, revision: 1, published_version: 0,
    application_form_id: null, published_at: null, last_published_at: null, paused_at: null,
    rented_at: null, closed_at: null, created_at: '2026-12-01T00:00:00Z', updated_at: '2026-12-01T00:00:00Z',
  };
}

function renderManager() {
  return render(<I18nProvider><ListingManager session={session} /></I18nProvider>);
}

function unitPhoto(): UnitPhotoOption {
  return {
    id: UNIT_PHOTO_1, unit_id: UNIT_ID, storage_path: `${UNIT_ID}/${UNIT_PHOTO_1}.jpg`,
    caption: 'Living room', sort_order: 0, is_cover: true, width: null, height: null,
  };
}

type PreparationResult = { photos: ManagedListingPhoto[]; failures: Record<string, unknown> };
type Deferred<T> = { promise: Promise<T>; resolve: (value: T) => void };
function deferred<T>(): Deferred<T> {
  let resolve!: (value: T) => void;
  const promise = new Promise<T>(done => { resolve = done; });
  return { promise, resolve };
}

function managedPhoto(publicPath: string | null = null): ManagedListingPhoto {
  return {
    id: LISTING_PHOTO_1, listing_id: LISTING_ID, unit_photo_id: UNIT_PHOTO_1,
    public_storage_path: publicPath, caption_snapshot: 'Living room', sort_order: 0, is_cover: true,
  };
}

beforeEach(() => {
  localStorage.setItem('aircnc.language', 'en');
  vi.clearAllMocks();
  vi.mocked(loadMemberships).mockResolvedValue([]);
  vi.mocked(listManagedListingPhotos).mockResolvedValue([]);
  vi.mocked(listUnitPhotoOptions).mockResolvedValue([]);
  vi.mocked(prepareListingPhotos).mockReset();
  vi.mocked(retryListingPhoto).mockReset();
  vi.mocked(deleteDraftListing).mockReset();
  vi.spyOn(window, 'confirm').mockReturnValue(true);
  vi.mocked(getManagedListing).mockImplementation(async id => ({ ...listing('draft'), id, unit_id: UNIT_ID }));
});

afterEach(cleanup);

describe('ListingManager state and revision behavior', () => {
  it('saves current draft values with the loaded revision before publishing', async () => {
    const draft = listing('draft');
    vi.mocked(listManagedListings).mockResolvedValue([draft]);
    vi.mocked(getManagedListing).mockResolvedValue(draft);
    vi.mocked(saveListing).mockImplementation(async (_id, values, revision) => ({ ...draft, ...values, revision: (revision ?? 0) + 1 } as ListingRecord));
    vi.mocked(transitionListing).mockResolvedValue({ ...draft, status: 'published', revision: 2 });
    const user = userEvent.setup();
    renderManager();

    expect(await screen.findByDisplayValue('Sunny ADU')).toBeInTheDocument();
    expect(screen.getByText('Austin, TX')).toBeInTheDocument();
    await user.clear(screen.getByLabelText('Public description'));
    await user.type(screen.getByLabelText('Public description'), 'Updated before publish');
    await user.click(screen.getByRole('button', { name: /^Publish$/ }));

    await waitFor(() => expect(saveListing).toHaveBeenCalledWith(LISTING_ID, expect.objectContaining({
      title: 'Sunny ADU', description: 'Updated before publish', rent_amount: 1800,
    }), 1));
    const values = vi.mocked(saveListing).mock.calls[0][1];
    expect('area_summary' in values).toBe(false);
    await waitFor(() => expect(transitionListing).toHaveBeenCalledWith(LISTING_ID, 'published'));
  });

  it('does not offer photo-setting edits while published', async () => {
    const published = listing('published');
    vi.mocked(listManagedListings).mockResolvedValue([published]);
    vi.mocked(getManagedListing).mockResolvedValue(published);
    renderManager();
    expect(await screen.findByDisplayValue('Sunny ADU')).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Save photo selection' })).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Save changes' })).not.toBeInTheDocument();
    expect(screen.getAllByText('Photo selection is available only for draft or paused listings.').length).toBeGreaterThan(0);
  });

  it('blocks dirty or busy photo changes, prevents duplicate preparation and allows empty-set publishing', async () => {
    const draft = listing('draft');
    vi.mocked(listManagedListings).mockResolvedValue([draft]);
    vi.mocked(getManagedListing).mockResolvedValue(draft);
    vi.mocked(listUnitPhotoOptions).mockResolvedValue([unitPhoto()]);
    const firstPreparation = deferred<PreparationResult>();
    const emptyPreparation = deferred<PreparationResult>();
    vi.mocked(prepareListingPhotos)
      .mockReturnValueOnce(firstPreparation.promise)
      .mockReturnValueOnce(emptyPreparation.promise);
    vi.mocked(saveListing).mockImplementation(async (_id, values, revision) => ({ ...draft, ...values, revision: (revision ?? 0) + 1 } as ListingRecord));
    vi.mocked(transitionListing).mockResolvedValue({ ...draft, status: 'published', revision: 2 });
    const user = userEvent.setup();
    renderManager();

    const checkbox = await screen.findByRole('checkbox', { name: 'Living room' });
    const publish = screen.getByRole('button', { name: /^Publish$/ });
    await waitFor(() => expect(publish).toBeEnabled());
    await user.click(checkbox);
    await waitFor(() => expect(publish).toBeDisabled());
    const savePhotos = screen.getByRole('button', { name: 'Save and prepare photos' });
    await user.click(savePhotos);
    await user.click(savePhotos);
    expect(prepareListingPhotos).toHaveBeenCalledTimes(1);
    expect(publish).toBeDisabled();
    expect(screen.getByText('Saving and preparing…')).toBeInTheDocument();

    firstPreparation.resolve({ photos: [managedPhoto(PUBLIC_PATH)], failures: {} });
    await waitFor(() => expect(screen.getAllByTestId('listing-photo-status').some(node => node.textContent === 'Ready')).toBe(true));
    await waitFor(() => expect(publish).toBeEnabled());

    await user.click(checkbox);
    await waitFor(() => expect(publish).toBeDisabled());
    await user.click(screen.getByRole('button', { name: 'Save and prepare photos' }));
    await waitFor(() => expect(prepareListingPhotos).toHaveBeenCalledTimes(2));
    emptyPreparation.resolve({ photos: [], failures: {} });
    await waitFor(() => expect(screen.getByText(/database allows publishing with zero photos/)).toBeInTheDocument());
    await waitFor(() => expect(publish).toBeEnabled());
    await user.click(publish);
    await waitFor(() => expect(transitionListing).toHaveBeenCalledWith(LISTING_ID, 'published'));
  });

  it('shows per-photo failure and retries only the failed persisted row', async () => {
    const draft = listing('draft');
    vi.mocked(listManagedListings).mockResolvedValue([draft]);
    vi.mocked(listUnitPhotoOptions).mockResolvedValue([unitPhoto()]);
    const failed = managedPhoto(null);
    vi.mocked(listManagedListingPhotos).mockResolvedValue([failed]);
    vi.mocked(prepareListingPhotos).mockResolvedValue({
      photos: [failed], failures: { [UNIT_PHOTO_1]: { code: 'unsupported photo format' } },
    });
    vi.mocked(retryListingPhoto).mockResolvedValue({ ...failed, public_storage_path: PUBLIC_PATH });
    vi.mocked(listManagedListingPhotos).mockResolvedValue([{ ...failed, public_storage_path: PUBLIC_PATH }]);
    const user = userEvent.setup();
    renderManager();

    await screen.findByRole('checkbox', { name: 'Living room' });
    await user.click(screen.getByRole('button', { name: 'Save and prepare photos' }));
    expect(await screen.findByText(/not a valid JPEG/)).toBeInTheDocument();
    const publish = screen.getByRole('button', { name: /^Publish$/ });
    expect(publish).toBeDisabled();
    await user.click(screen.getByRole('button', { name: 'Retry this photo' }));
    await waitFor(() => expect(retryListingPhoto).toHaveBeenCalledWith(expect.objectContaining({
      listingId: LISTING_ID, unitId: UNIT_ID, photo: failed, unitPhoto: unitPhoto(),
    })));
    await waitFor(() => expect(screen.getAllByTestId('listing-photo-status').some(node => node.textContent === 'Ready')).toBe(true));
    await waitFor(() => expect(publish).toBeEnabled());
  });

  it('shows permanent deletion only for drafts and does not call RPC after cancellation', async () => {
    const published = listing('published');
    vi.mocked(listManagedListings).mockResolvedValue([published]);
    vi.mocked(getManagedListing).mockResolvedValue(published);
    const user = userEvent.setup();
    const { unmount } = renderManager();
    expect(await screen.findByDisplayValue('Sunny ADU')).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Delete draft permanently' })).not.toBeInTheDocument();
    unmount();

    const draft = listing('draft');
    vi.mocked(listManagedListings).mockResolvedValue([draft]);
    vi.mocked(getManagedListing).mockResolvedValue(draft);
    vi.spyOn(window, 'confirm').mockReturnValue(false);
    renderManager();
    const deleteButton = await screen.findByRole('button', { name: 'Delete draft permanently' });
    await user.click(deleteButton);
    expect(window.confirm).toHaveBeenCalledWith(expect.stringContaining('cannot be recovered'));
    expect(deleteDraftListing).not.toHaveBeenCalled();
    expect(screen.getByDisplayValue('Sunny ADU')).toBeInTheDocument();
  });

  it('keeps selection and unsaved input when deletion is blocked by history', async () => {
    const draft = listing('draft');
    vi.mocked(listManagedListings).mockResolvedValue([draft]);
    vi.mocked(getManagedListing).mockResolvedValue(draft);
    vi.mocked(deleteDraftListing).mockRejectedValue(
      new DraftListingHasDependenciesError([{ table: 'applications', count: 1 }]),
    );
    const user = userEvent.setup();
    renderManager();

    const description = await screen.findByLabelText('Public description');
    await waitFor(() => expect(description).toHaveValue('Public description'));
    await user.clear(description);
    await user.type(description, 'Unsaved deletion recovery text');
    await user.click(screen.getByRole('button', { name: 'Delete draft permanently' }));

    expect(await screen.findByText(/applications, invitations, status history or other records/)).toBeInTheDocument();
    expect(deleteDraftListing).toHaveBeenCalledWith(LISTING_ID);
    expect(screen.getByDisplayValue('Unsaved deletion recovery text')).toBeInTheDocument();
    expect(screen.getByDisplayValue('Sunny ADU')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Delete draft permanently' })).toBeEnabled();
    expect(listManagedListings).toHaveBeenCalledTimes(1);
  });

  it('clears selection and input after a confirmed deletion and refreshes without auto-selecting', async () => {
    const draft = listing('draft');
    vi.mocked(listManagedListings).mockResolvedValueOnce([draft]).mockResolvedValueOnce([]);
    vi.mocked(getManagedListing).mockResolvedValue(draft);
    vi.mocked(deleteDraftListing).mockResolvedValue({ storagePaths: [] });
    const user = userEvent.setup();
    renderManager();

    const description = await screen.findByLabelText('Public description');
    await waitFor(() => expect(description).toHaveValue('Public description'));
    await user.clear(description);
    await user.type(description, 'Discard me after deletion');
    await user.click(screen.getByRole('button', { name: 'Delete draft permanently' }));

    expect(await screen.findByRole('heading', { name: 'Select a listing' })).toBeInTheDocument();
    await waitFor(() => expect(listManagedListings).toHaveBeenCalledTimes(2));
    expect(deleteDraftListing).toHaveBeenCalledWith(LISTING_ID);
    expect(screen.queryByDisplayValue('Discard me after deletion')).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Delete draft permanently' })).not.toBeInTheDocument();
    expect(screen.getByText(/Draft permanently deleted and the list refreshed/)).toBeInTheDocument();
  });

  it('ignores stale preparation progress after switching listings', async () => {
    const first = listing('draft');
    const second = { ...listing('paused'), id: LISTING_ID_2, title: 'Second home', unit_id: UNIT_ID };
    vi.mocked(listManagedListings).mockResolvedValue([first, second]);
    vi.mocked(getManagedListing).mockImplementation(async id => id === LISTING_ID_2 ? second : first);
    vi.mocked(listUnitPhotoOptions).mockResolvedValue([unitPhoto()]);
    vi.mocked(listManagedListingPhotos).mockResolvedValue([]);
    let progress!: (item: { unitPhotoId: string; status: 'uploading' | 'ready' }) => void;
    const stalePreparation = deferred<PreparationResult>();
    vi.mocked(prepareListingPhotos).mockImplementation(input => {
      progress = input.onProgress!;
      return stalePreparation.promise;
    });
    const user = userEvent.setup();
    renderManager();

    const checkbox = await screen.findByRole('checkbox', { name: 'Living room' });
    await user.click(checkbox);
    await user.click(screen.getByRole('button', { name: 'Save and prepare photos' }));
    await user.click(screen.getByRole('button', { name: /Second home/ }));
    await screen.findByDisplayValue('Second home');
    progress({ unitPhotoId: UNIT_PHOTO_1, status: 'uploading' });
    expect(screen.queryByText('Uploading private marketing copy…')).not.toBeInTheDocument();
  });
});
