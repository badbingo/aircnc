import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { describe, expect, it, vi } from 'vitest';
import { PropertyV2Workspace } from './PropertyV2Workspace';
import { I18nProvider } from '../../lib/i18n';

vi.mock('./PhotosPanel', () => ({ PhotosPanel: () => <div>Photos panel</div> }));
vi.mock('./AssetsPanel', () => ({ AssetsPanel: () => <div>Assets panel</div> }));
vi.mock('./PrivateDetailsPanel', () => ({ PrivateDetailsPanel: () => <div>Private panel</div> }));

describe('PropertyV2Workspace tab navigation', () => {
  it('routes pointer and keyboard tab changes through the unsaved-changes guard', async () => {
    const user = userEvent.setup();
    const request = vi.fn((_next: string, apply: () => void) => apply());
    render(<I18nProvider><PropertyV2Workspace propertyId="property-1" unitId="unit-1" initialTab="private" onRequestTabChange={request} /></I18nProvider>);
    await user.click(screen.getByRole('tab', { name: 'Photos' }));
    expect(request).toHaveBeenLastCalledWith('photos', expect.any(Function));
    expect(screen.getByText('Photos panel')).toBeInTheDocument();

    request.mockClear();
    await user.click(screen.getByRole('tab', { name: 'Photos' }));
    expect(request).not.toHaveBeenCalled();

    const photosTab = screen.getByRole('tab', { name: 'Photos' });
    photosTab.focus();
    await user.keyboard('{ArrowRight}');
    expect(request).toHaveBeenLastCalledWith('assets', expect.any(Function));
    expect(screen.getByRole('tab', { name: 'Equipment' })).toHaveFocus();
  });
});
