import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { Session } from '@supabase/supabase-js';
import { HomeView } from './HomeView';
import { I18nProvider } from '../../lib/i18n';
import { loadMemberships, loadProfile, signOut, updateProfile } from '../../data/auth';
import type { Membership } from '../../domain/auth';

vi.mock('../../data/auth', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/auth')>(),
  loadMemberships: vi.fn(),
  loadProfile: vi.fn(),
  signOut: vi.fn(),
  updateProfile: vi.fn(),
}));

const memberships: Membership[] = [
  { membership_id: 'landlord-membership', property_id: 'property-a', property_name: 'Maple Property', unit_id: 'unit-a', unit_name: 'Main House', tenancy_id: null, role: 'landlord', status: 'active', joined_at: null },
  { membership_id: 'tenant-membership', property_id: 'property-b', property_name: 'Oak Property', unit_id: 'unit-b', unit_name: 'Garden ADU', tenancy_id: 'tenancy-b', role: 'tenant', status: 'active', joined_at: null },
];
const session = { user: { id: 'user-1', email: 'dual@example.com' } } as Session;

function renderHome() {
  const signedOut = vi.fn();
  render(<I18nProvider><HomeView session={session} onSignedOut={signedOut} onOpenGallery={vi.fn()} /></I18nProvider>);
  return { signedOut };
}

describe('secure account home', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(loadMemberships).mockResolvedValue(memberships);
    vi.mocked(loadProfile).mockResolvedValue({ id: 'user-1', display_name: 'Dual User', preferred_language: 'en' });
  });

  it('renders both contexts and switches only the selected unit context', async () => {
    const user = userEvent.setup();
    renderHome();
    const landlord = await screen.findByTestId('membership-landlord');
    const tenant = screen.getByTestId('membership-tenant');
    expect(landlord).toHaveAttribute('aria-pressed', 'true');
    expect(tenant).toHaveAttribute('aria-pressed', 'false');
    expect(screen.getByTestId('selected-context')).toHaveTextContent('Main House');

    await user.click(tenant);
    expect(tenant).toHaveAttribute('aria-pressed', 'true');
    expect(landlord).toHaveAttribute('aria-pressed', 'false');
    expect(screen.getByTestId('selected-context')).toHaveTextContent('Garden ADU');
    expect(screen.getByTestId('selected-context')).toHaveTextContent('Tenant');
    expect(updateProfile).not.toHaveBeenCalled();
  });

  it('saves profile with the authenticated user id and signs out', async () => {
    const user = userEvent.setup();
    const { signedOut } = renderHome();
    const name = await screen.findByLabelText('Display name');
    await user.clear(name);
    await user.type(name, 'Updated Name');
    vi.mocked(updateProfile).mockResolvedValueOnce();
    await user.click(screen.getByRole('button', { name: 'Save profile' }));
    await waitFor(() => expect(updateProfile).toHaveBeenCalledWith('user-1', { display_name: 'Updated Name', preferred_language: 'en' }));
    expect(await screen.findByText('Profile saved.')).toBeInTheDocument();

    vi.mocked(signOut).mockResolvedValueOnce();
    await user.click(screen.getByRole('button', { name: 'Sign out' }));
    await waitFor(() => expect(signedOut).toHaveBeenCalledOnce());
  });

  it('keeps memberships visible when a profile update fails', async () => {
    const user = userEvent.setup();
    renderHome();
    await screen.findByTestId('membership-landlord');
    vi.mocked(updateProfile).mockRejectedValueOnce(new Error('permission denied'));
    await user.click(screen.getByRole('button', { name: 'Save profile' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('Check your connection');
    expect(screen.getByTestId('membership-tenant')).toBeInTheDocument();
  });
});
