import { render, screen, waitFor } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { AuthView } from './AuthView';
import { I18nProvider } from '../../lib/i18n';
import { classifyAuthError, requestEmailCode, verifyEmailCode } from '../../data/auth';

vi.mock('../../data/auth', async importOriginal => ({
  ...await importOriginal<typeof import('../../data/auth')>(),
  requestEmailCode: vi.fn(),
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
    await user.click(screen.getByRole('button', { name: 'Send verification code' }));
    expect(screen.getByRole('alert')).toHaveTextContent('valid email');
    expect(requestMock).not.toHaveBeenCalled();

    await user.type(screen.getByLabelText('Email address'), 'owner@example.com');
    requestMock.mockResolvedValueOnce();
    await user.click(screen.getByRole('button', { name: 'Send verification code' }));
    expect(requestMock).toHaveBeenCalledWith('owner@example.com');
    const code = await screen.findByLabelText('Verification code');
    await user.type(code, '12');
    await user.click(screen.getByRole('button', { name: 'Verify and continue' }));
    expect(screen.getByRole('alert')).toHaveTextContent('6-digit');
    expect(verifyMock).not.toHaveBeenCalled();
  });

  it('submits the trimmed email and code and reports verification failure', async () => {
    const user = userEvent.setup();
    const { authenticated } = renderAuth();
    requestMock.mockResolvedValueOnce();
    verifyMock.mockRejectedValueOnce({ status: 400, message: 'invalid otp' });
    await user.type(screen.getByLabelText('Email address'), ' owner@example.com ');
    await user.click(screen.getByRole('button', { name: 'Send verification code' }));
    await user.type(await screen.findByLabelText('Verification code'), '000000');
    await user.click(screen.getByRole('button', { name: 'Verify and continue' }));
    await waitFor(() => expect(verifyMock).toHaveBeenCalledWith('owner@example.com', '000000'));
    expect(await screen.findByRole('alert')).toHaveTextContent('invalid or expired');
    expect(authenticated).not.toHaveBeenCalled();
  });

  it('classifies rate limits, network failures and invalid codes without leaking server internals', () => {
    expect(classifyAuthError({ status: 429 })).toBe('rateLimit');
    expect(classifyAuthError({ status: 400 })).toBe('invalid');
    expect(classifyAuthError({ message: 'fetch failed' })).toBe('network');
    expect(classifyAuthError({})).toBe('unknown');
  });
});
