import { render, screen, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { describe, expect, it } from 'vitest';
import App from './App';
import { I18nProvider, dictionaries } from './lib/i18n';

function renderApp() {
  return render(<I18nProvider><App previewOnly /></I18nProvider>);
}

describe('localization dictionary', () => {
  it('keeps English and Simplified Chinese keys aligned', () => {
    expect(Object.keys(dictionaries['zh-Hans']).sort()).toEqual(Object.keys(dictionaries.en).sort());
  });
});

describe('welcome experience', () => {
  it('switches language without losing the selected role', async () => {
    const user = userEvent.setup();
    renderApp();
    const tenant = screen.getByRole('button', { name: /I'm a tenant/ });
    await user.click(tenant);
    await user.click(screen.getByRole('button', { name: '切换为中文' }));
    expect(screen.getByRole('button', { name: /我是房客/ })).toHaveAttribute('aria-pressed', 'true');
    expect(screen.getByRole('heading', { name: '你将如何使用 Aircnc？' })).toBeInTheDocument();
  });

  it('opens the tenant role preview and returns home', async () => {
    const user = userEvent.setup();
    renderApp();
    await user.click(screen.getByRole('button', { name: /I'm a tenant/ }));
    await user.click(screen.getByRole('button', { name: /Explore the interactive preview/ }));
    expect(screen.getByRole('heading', { name: 'Welcome home, Jessica' })).toBeInTheDocument();
    expect(screen.getByText('Move-in guide, Wi-Fi & appliances')).toBeInTheDocument();
    await user.click(screen.getAllByRole('button', { name: 'Back to role selection' })[0]);
    expect(screen.getByRole('heading', { name: 'How will you use Aircnc?' })).toBeInTheDocument();
  });

  it('shows shared buttons, badges, form and feedback states in the gallery', async () => {
    const user = userEvent.setup();
    renderApp();
    await user.click(screen.getByRole('button', { name: 'View design system' }));
    expect(screen.getByRole('heading', { name: 'A calm, clear foundation' })).toBeInTheDocument();
    expect(screen.getByLabelText('Unit nickname')).toBeInTheDocument();
    const repairs = screen.getByText('No repairs yet').closest('div');
    expect(repairs).toBeTruthy();
    expect(within(document.body).getByText('In progress')).toBeInTheDocument();
  });
});
