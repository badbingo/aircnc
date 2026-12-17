import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import App from './App';
import { I18nProvider } from './lib/i18n';
import { acceptInvitation, previewInvitation } from './data/invitations';
import { observeSession, restoreSession } from './data/auth';

vi.mock('./data/supabase', () => ({ readPublicSupabaseConfig: vi.fn(() => ({ url: 'http://localhost', anonKey: 'test' })) }));
vi.mock('./data/auth', async importOriginal => ({
  ...await importOriginal<typeof import('./data/auth')>(),
  restoreSession: vi.fn(),
  observeSession: vi.fn(() => () => {}),
}));
vi.mock('./features/home/HomeView', async importOriginal => ({
  ...await importOriginal<typeof import('./features/home/HomeView')>(),
  HomeView: () => <div data-testid="home-view">Home view</div>,
}));
vi.mock('./data/invitations', async importOriginal => ({
  ...await importOriginal<typeof import('./data/invitations')>(),
  previewInvitation: vi.fn(),
  acceptInvitation: vi.fn(),
}));

const pendingPreview = {
  status: 'pending' as const, unit_name: 'ADU', property_name: 'Maple', property_city: 'Austin',
  invited_email_hint: 't***@example.com', expires_at: null,
};

function renderApp() {
  return render(<I18nProvider><App /></I18nProvider>);
}

describe('invitation auth callback', () => {
  beforeEach(() => {
    sessionStorage.clear();
    window.history.replaceState(null, '', '/');
    vi.mocked(restoreSession).mockResolvedValue(null);
    vi.mocked(observeSession).mockReturnValue(vi.fn());
    vi.mocked(previewInvitation).mockResolvedValue(pendingPreview);
  });
  afterEach(() => {
    sessionStorage.clear();
    window.history.replaceState(null, '', '/');
  });

  it.each([
    ['/#/invite?token=callback-token'],
    ['/invite.html#token=callback-token'],
    ['/?invite_callback=1&invite_token=callback-token'],
    ['/invite.html?token=callback-token'],
    ['/?token=callback-token'],
  ])('recovers the token and normalizes %s to the invitation hash', async entry => {
    window.history.replaceState(null, '', entry);
    renderApp();
    expect(await screen.findByRole('heading', { name: "You're invited to this home" })).toBeInTheDocument();
    await waitFor(() => expect(previewInvitation).toHaveBeenLastCalledWith('callback-token'));
    expect(sessionStorage.getItem('aircnc.pendingInviteToken')).toBe('callback-token');
    await waitFor(() => expect(window.location.hash).toBe('#/invite?token=callback-token'));
    expect(window.location.search).not.toContain('invite_token');
    expect(window.location.search).not.toContain('token=');
  });

  it('keeps the same-tab invite token when a legacy magic link returns without it', async () => {
    window.history.replaceState(null, '', '/#/invite?token=callback-token');
    const user = userEvent.setup();
    const { unmount } = renderApp();
    expect(await screen.findByRole('heading', { name: "You're invited to this home" })).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Sign in or create account' }));
    expect(await screen.findByRole('heading', { name: 'Your home, in one place.' })).toBeInTheDocument();
    expect(window.location.hash).toBe('#/auth');
    expect(sessionStorage.getItem('aircnc.pendingInviteToken')).toBe('callback-token');
    unmount();

    window.history.replaceState(null, '', '/?invite_callback=1');
    renderApp();
    await waitFor(() => expect(previewInvitation).toHaveBeenLastCalledWith('callback-token'));
    expect(await screen.findByRole('heading', { name: "You're invited to this home" })).toBeInTheDocument();
  });

  it('returns to the pending invitation when authentication completes on the auth screen', async () => {
    window.history.replaceState(null, '', '/#/invite?token=callback-token');
    let onSession: ((session: Awaited<ReturnType<typeof restoreSession>>) => void) | undefined;
    vi.mocked(observeSession).mockImplementation(callback => {
      onSession = callback;
      return vi.fn();
    });
    const user = userEvent.setup();
    renderApp();
    await user.click(await screen.findByRole('button', { name: 'Sign in or create account' }));
    expect(await screen.findByRole('heading', { name: 'Your home, in one place.' })).toBeInTheDocument();

    onSession?.({ user: { id: 'user-1', email: 'tenant@example.com' } } as Awaited<ReturnType<typeof restoreSession>>);

    expect(await screen.findByRole('heading', { name: "You're invited to this home" })).toBeInTheDocument();
    expect(window.location.hash).toBe('#/invite?token=callback-token');
  });

  it('opens sign-in directly from an invitation URL after a fresh load', async () => {
    window.history.replaceState(null, '', '/#/auth');
    renderApp();
    expect(await screen.findByRole('heading', { name: 'Your home, in one place.' })).toBeInTheDocument();
  });

  it('does not remove auth verification parameters while recovering invite_token', async () => {
    window.history.replaceState(null, '', '/?invite_callback=1&invite_token=callback-token&code=auth-code');
    renderApp();
    await waitFor(() => expect(window.location.search).toContain('code=auth-code'));
    expect(window.location.search).not.toContain('invite_token');
    expect(window.location.search).not.toContain('invite_callback');
    expect(sessionStorage.getItem('aircnc.pendingInviteToken')).toBe('callback-token');
  });

  it('preserves implicit auth callback material until session restoration finishes', async () => {
    window.history.replaceState(null, '', '/#access_token=callback-token&refresh_token=refresh-token&type=magiclink');
    sessionStorage.setItem('aircnc.authReturn', JSON.stringify({ destination: 'landlord-market', listingId: null }));
    const finishRestores: Array<(session: null) => void> = [];
    vi.mocked(restoreSession).mockImplementation(() => new Promise(resolve => { finishRestores.push(resolve); }));
    renderApp();

    await waitFor(() => expect(restoreSession).toHaveBeenCalled());
    expect(window.location.hash).toContain('access_token=callback-token');
    finishRestores.forEach(resolve => resolve(null));
    await waitFor(() => expect(window.location.hash).toBe('#/landlord-market'));
  });

  it('returns to a freshly mounted home after acceptance', async () => {
    const user = userEvent.setup();
    window.history.replaceState(null, '', '/#/invite?token=callback-token');
    const currentSession = { user: { id: 'user-1', email: 'tenant@example.com' } } as Awaited<ReturnType<typeof restoreSession>>;
    vi.mocked(restoreSession).mockResolvedValue(currentSession);
    vi.mocked(acceptInvitation).mockResolvedValue({
      tenancy_id: 'tenancy-1', membership_id: 'member-1', unit_id: 'unit-1', unit_name: 'ADU',
      property_id: 'property-1', property_name: 'Maple', role: 'tenant',
    });
    renderApp();
    await user.click(await screen.findByRole('button', { name: 'Accept invitation' }));
    expect(await screen.findByRole('heading', { name: "You're in" })).toBeInTheDocument();
    expect(sessionStorage.getItem('aircnc.pendingInviteToken')).toBeNull();
    await user.click(screen.getByRole('button', { name: 'View my home' }));
    expect(await screen.findByTestId('home-view')).toBeInTheDocument();
  });
});
