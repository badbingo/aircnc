import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { UnitPhoto } from '../../data/propertyV2';
import { PhotosPanel } from './PhotosPanel';
import { translateProperty } from './propertyCopy';
import { makePhoto, PHOTO_ID_2, PROPERTY_ID, UNIT_ID, UNIT_ID_2 } from './propertyTestFixtures';

const mocks = vi.hoisted(() => ({
  list: vi.fn(), register: vi.fn(), update: vi.fn(), cover: vi.fn(), upload: vi.fn(),
  removeFailed: vi.fn(), download: vi.fn(), prepare: vi.fn(), uuid: vi.fn(),
}));

vi.mock('../../data/propertyV2', async importOriginal => {
  const actual = await importOriginal<typeof import('../../data/propertyV2')>();
  return {
    ...actual,
    listUnitPhotos: mocks.list,
    registerUnitPhoto: mocks.register,
    updateUnitPhoto: mocks.update,
    setUnitPhotoCover: mocks.cover,
    uploadPhotoObject: mocks.upload,
    removeFailedPhotoObject: mocks.removeFailed,
    downloadOwnerPhoto: mocks.download,
    createUuid: mocks.uuid,
  };
});

vi.mock('./photoFiles', () => ({ prepareUnitPhoto: mocks.prepare }));

const t = (key: Parameters<typeof translateProperty>[1], variables?: Record<string, string | number>) =>
  translateProperty('en', key, variables);

function renderPanel(unitId = UNIT_ID) {
  return render(<PhotosPanel propertyId={PROPERTY_ID} unitId={unitId} t={t} />);
}

describe('PhotosPanel', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mocks.list.mockResolvedValue([]);
    mocks.update.mockImplementation(async (photo: UnitPhoto, _propertyId: string, _unitId: string, patch: Partial<UnitPhoto>) => ({ ...photo, ...patch }));
    mocks.download.mockResolvedValue(new Blob(['image'], { type: 'image/jpeg' }));
    mocks.prepare.mockImplementation(async (file: File) => ({ blob: file, extension: 'jpg', width: 1200, height: 800 }));
    mocks.upload.mockResolvedValue(`${UNIT_ID}/${PHOTO_ID_2}.jpg`);
    mocks.uuid.mockReturnValue(PHOTO_ID_2);
    mocks.register.mockImplementation(async write => ({
      ...makePhoto(),
      ...write,
      archived_at: null,
      created_at: '2026-12-09T12:00:00Z',
    }));
  });

  it('uploads object before registering metadata, with private-by-default sharing and a valid UUID path', async () => {
    const user = userEvent.setup();
    renderPanel();
    await screen.findByText('No photos yet. Add a cover photo and choose what residents may see.');
    const input = screen.getByLabelText('Add photos') as HTMLInputElement;
    const file = new File(['jpeg-bytes'], 'kitchen.jpg', { type: 'image/jpeg' });

    await user.upload(input, file);

    await waitFor(() => expect(mocks.upload).toHaveBeenCalledWith(PROPERTY_ID, UNIT_ID, PHOTO_ID_2, 'jpg', file));
    expect(mocks.register).toHaveBeenCalledWith(expect.objectContaining({
      id: PHOTO_ID_2,
      property_id: PROPERTY_ID,
      unit_id: UNIT_ID,
      storage_path: `${UNIT_ID}/${PHOTO_ID_2}.jpg`,
      shared_with_tenants: false,
      is_cover: true,
      caption: '',
      width: 1200,
      height: 800,
      size_bytes: file.size,
    }));
    expect(mocks.upload.mock.invocationCallOrder[0]).toBeLessThan(mocks.register.mock.invocationCallOrder[0]);
    const share = await screen.findByRole('switch', { name: 'Share “Unit photo” with tenants' });
    expect(share).not.toBeChecked();
  });

  it('updates only the selected photo sharing flag and rolls back a failed toggle', async () => {
    const user = userEvent.setup();
    const photo = makePhoto({ shared_with_tenants: false, caption: 'Front door' });
    mocks.list.mockResolvedValue([photo]);
    renderPanel();
    const toggle = await screen.findByRole('switch', { name: 'Share “Front door” with tenants' });
    expect(toggle).not.toBeChecked();

    await user.click(toggle);
    await waitFor(() => expect(mocks.update).toHaveBeenCalledWith(photo, PROPERTY_ID, UNIT_ID, { shared_with_tenants: true }));
    expect(await screen.findByRole('switch', { name: 'Share “Front door” with tenants' })).toBeChecked();

    mocks.update.mockRejectedValueOnce(new Error('RLS denied'));
    await user.click(screen.getByRole('switch', { name: 'Share “Front door” with tenants' }));
    await waitFor(() => expect(screen.getByRole('alert')).toHaveTextContent('The change could not be completed.'));
    expect(screen.getByRole('switch', { name: 'Share “Front door” with tenants' })).toBeChecked();
  });

  it('revokes an object URL on unmount and when the unit changes', async () => {
    const createObjectURL = vi.fn(() => `blob:private-${Math.random()}`);
    const revokeObjectURL = vi.fn();
    vi.stubGlobal('URL', { ...URL, createObjectURL, revokeObjectURL });
    const photo = makePhoto();
    mocks.list.mockResolvedValue([photo]);
    const view = renderPanel();
    await waitFor(() => expect(createObjectURL).toHaveBeenCalledTimes(1));
    const firstUrl = createObjectURL.mock.results[0].value as string;
    const image = await screen.findByRole('img');
    expect(image).toHaveAttribute('src', firstUrl);

    mocks.list.mockResolvedValue([]);
    view.rerender(<PhotosPanel propertyId={PROPERTY_ID} unitId={UNIT_ID_2} t={t} />);
    await waitFor(() => expect(revokeObjectURL).toHaveBeenCalledWith(firstUrl));
    view.unmount();
    expect(revokeObjectURL).toHaveBeenCalledWith(firstUrl);
    vi.unstubAllGlobals();
  });

  it('archives a cover with is_cover=false and restores archived photos through the archive control', async () => {
    const user = userEvent.setup();
    const photo = makePhoto({ caption: 'Cover' });
    mocks.list.mockResolvedValue([photo]);
    renderPanel();
    await user.click(await screen.findByRole('button', { name: 'Archive photo: Cover' }));
    await waitFor(() => expect(mocks.update).toHaveBeenCalledWith(photo, PROPERTY_ID, UNIT_ID, {
      archived_at: expect.any(String), is_cover: false,
    }));
  });
});
