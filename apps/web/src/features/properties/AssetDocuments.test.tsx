import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { AssetDocuments } from './AssetDocuments';
import { translateProperty } from './propertyCopy';
import { makeAsset, ASSET_ID, PROPERTY_ID, UNIT_ID } from './propertyTestFixtures';
import type { AssetDocument } from '../../data/propertyV2';

const mocks = vi.hoisted(() => ({
  list: vi.fn(),
  remove: vi.fn(),
  download: vi.fn(),
  upload: vi.fn(),
}));

vi.mock('../../data/propertyV2', async importOriginal => {
  const actual = await importOriginal<typeof import('../../data/propertyV2')>();
  return {
    ...actual,
    listAssetDocuments: mocks.list,
    deleteAssetDocument: mocks.remove,
    downloadAssetDocument: mocks.download,
    uploadAssetDocument: mocks.upload,
  };
});

const t = (key: Parameters<typeof translateProperty>[1], variables?: Record<string, string | number>) =>
  translateProperty('en', key, variables);

const DOCUMENT_ID = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
const document: AssetDocument = {
  id: DOCUMENT_ID,
  asset_id: ASSET_ID,
  property_id: PROPERTY_ID,
  unit_id: UNIT_ID,
  storage_path: `${UNIT_ID}/${ASSET_ID}/${DOCUMENT_ID}-document.pdf`,
  original_name: 'invoice.pdf',
  mime_type: 'application/pdf',
  size_bytes: 1024,
  archived_at: null,
};

function renderDocuments() {
  return render(<AssetDocuments asset={makeAsset()} t={t} />);
}

describe('AssetDocuments permanent deletion', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.spyOn(window, 'confirm').mockReturnValue(true);
    mocks.list.mockResolvedValue([document]);
    mocks.remove.mockResolvedValue(undefined);
  });

  it('cancels without calling delete', async () => {
    vi.mocked(window.confirm).mockReturnValue(false);
    const user = userEvent.setup();
    renderDocuments();
    await user.click(await screen.findByRole('button', { name: 'Delete document permanently: invoice.pdf' }));
    expect(mocks.remove).not.toHaveBeenCalled();
    expect(screen.getByText('invoice.pdf')).toBeInTheDocument();
  });

  it('disables the row while deleting and removes the document after one successful delete', async () => {
    let resolveDelete!: () => void;
    mocks.remove.mockReturnValue(new Promise<void>(resolve => { resolveDelete = resolve; }));
    const user = userEvent.setup();
    renderDocuments();
    const button = await screen.findByRole('button', { name: 'Delete document permanently: invoice.pdf' });
    await user.click(button);
    expect(button).toBeDisabled();
    await user.click(button);
    expect(mocks.remove).toHaveBeenCalledTimes(1);
    expect(mocks.remove).toHaveBeenCalledWith(document, expect.objectContaining({ id: ASSET_ID }));
    resolveDelete();
    await waitFor(() => expect(screen.queryByText('invoice.pdf')).not.toBeInTheDocument());
    expect(await screen.findByText('Document permanently deleted.')).toBeInTheDocument();
  });

  it('keeps the document and shows an error when deletion fails', async () => {
    mocks.remove.mockRejectedValue(new Error('RLS denied'));
    const user = userEvent.setup();
    renderDocuments();
    await user.click(await screen.findByRole('button', { name: 'Delete document permanently: invoice.pdf' }));
    expect(await screen.findByText('The document was not deleted. It remains in the list; please retry.')).toBeInTheDocument();
    expect(screen.getByText('invoice.pdf')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Delete document permanently: invoice.pdf' })).toBeEnabled();
  });
});
