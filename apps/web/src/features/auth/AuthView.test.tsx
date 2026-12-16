import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { AuthView } from './AuthView';
import { I18nProvider } from '../../lib/i18n';
import { classifyAuthError, requestEmailCode, requestInvitationEmailCode, verifyEmailCode } from '../../data/auth';

vi.mock('../../data/auth', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/auth')>(),
  requestEmailCode: vi.fn(),
  requestInvitationEmailCode: vi.fn(),
  verifyEmailCode: vi.fn(),
}));

const requestMock = vi.mocked(requestEmailCode);
const verifyMock = vi.mocked(verifyEmailCode);

function renderAuth() {
  const authenticated = vi.fn();
  render(<I18nProvider><AuthView onAuthenticated={authenticated} onBack={vi.fn()} onOpenGallery={vi.fn()} /></I18nProvider>);
  return { authenticated };
}

describe('email verification form', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('validates email and six-digit code without making requests', async () => {
    const user = userEvent.setup();
    renderAuth();
    await user.click(screen.getByRole('button', { name: 'Send sign-in email' }));
    expect(screen.getByRole('alert')).toHaveTextContent('valid email');
    expect(requestMock).not.toHaveBeenCalled();

    await user.type(screen.getByLabelText('Email address'), 'owner@example.com');
    requestMock.mockResolvedValueOnce();
    await user.click(screen.getByRole('button', { name: 'Send sign-in email' }));
    expect(requestMock).toHaveBeenCalledWith('owner@example.com');
    const code = await screen.findByLabelText('Email verification code (not a password)');
    expect(screen.getByText(/Open the sign-in link in the email/)).toBeInTheDocument();
    await user.type(code, '12');
    await user.click(screen.getByRole('button', { name: 'Verify and continue' }));
    expect(screen.getByRole('alert')).toHaveTextContent('6-digit');
    expect(verifyMock).not.toHaveBeenCalled();
  });

  it('uses the invite callback with invite_token and returns the verified session', async () => {
    const user = userEvent.setup();
    const authenticated = vi.fn();
    const current = { user: { email: 'tenant@example.com' } };
    vi.mocked(requestInvitationEmailCode).mockResolvedValueOnce();
    verifyMock.mockResolvedValueOnce(current as Awaited<ReturnType<typeof verifyEmailCode>>);
    sessionStorage.setItem('aircnc.pendingInviteToken', 'callback-token');
    render(<I18nProvider><AuthView returnToInvite initialEmail="tenant@example.com" onAuthenticated={authenticated} onBack={vi.fn()} onOpenGallery={vi.fn()} /></I18nProvider>);

    await user.click(screen.getByRole('button', { name: 'Send sign-in email' }));
    expect(requestInvitationEmailCode).toHaveBeenCalledWith(
      'tenant@example.com',
      expect.stringContaining('invite_callback=1&invite_token=callback-token'),
    );
    expect(requestMock).not.toHaveBeenCalled();
    await user.type(await screen.findByLabelText('Email verification code (not a password)'), '123456');
    await user.click(screen.getByRole('button', { name: 'Verify and continue' }));
    await waitFor(() => expect(authenticated).toHaveBeenCalledWith(current));
    sessionStorage.clear();
  });

  it('submits the trimmed email and code and reports verification failure', async () => {
    const user = userEvent.setup();
    const { authenticated } = renderAuth();
    requestMock.mockResolvedValueOnce();
    verifyMock.mockRejectedValueOnce({ status: 400, message: 'invalid otp' });
    await user.type(screen.getByLabelText('Email address'), ' owner@example.com ');
    await user.click(screen.getByRole('button', { name: 'Send sign-in email' }));
    await user.type(await screen.findByLabelText('Email verification code (not a password)'), '000000');
    await user.click(screen.getByRole('button', { name: 'Verify and continue' }));
    await waitFor(() => expect(verifyMock).toHaveBeenCalledWith('owner@example.com', '000000'));
    expect(await screen.findByRole('alert')).toHaveTextContent('invalid or expired');
    expect(authenticated).not.toHaveBeenCalled();
  });

  it('classifies rate limits, network failures and invalid codes without leaking server internals', () => {
    expect(classifyAuthError({ status: 429 })).toBe('rateLimit');
    expect(classifyAuthError({ status: 400 })).toBe('invalid');
    expect(classifyAuthError({ status: 400, code: '42703', message: 'column properties.address_line1 does not exist' })).toBe('unknown');
    expect(classifyAuthError({ status: 404, code: 'PGRST205', message: 'Could not find the table public.notifications in the schema cache' })).toBe('unknown');
    expect(classifyAuthError({ status: 400, message: 'User does not exist' })).toBe('invalid');
    expect(classifyAuthError({ message: 'fetch failed' })).toBe('network');
    expect(classifyAuthError({})).toBe('unknown');
  });
});
