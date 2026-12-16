import { render, screen } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { I18nProvider, useI18n } from '../../lib/i18n';
import { translateResource } from '../../data/translation';
import { TranslateText } from './TranslateText';

vi.mock('../../data/translation', () => ({ translateResource: vi.fn() }));

function LanguageToggle() {
  const { language, setLanguage } = useI18n();
  return <button type="button" onClick={() => setLanguage(language === 'en' ? 'zh-Hans' : 'en')}>Switch language</button>;
}

function TranslationHarness({ resourceId, sourceText }: { resourceId: string; sourceText: string }) {
  return <I18nProvider><LanguageToggle /><TranslateText kind="maintenance_event" resourceId={resourceId} sourceText={sourceText} /></I18nProvider>;
}

function renderTranslation(resourceId = 'event-1', sourceText = '厨房水槽下面漏水') {
  return render(<TranslationHarness resourceId={resourceId} sourceText={sourceText} />);
}

describe('TranslateText', () => {
  beforeEach(() => {
    vi.resetAllMocks();
    window.history.pushState({}, '', '/');
    Object.defineProperty(window.navigator, 'language', { configurable: true, value: 'en-US' });
  });

  it('requests only the resource id and keeps the original body unchanged', async () => {
    const user = userEvent.setup();
    vi.mocked(translateResource).mockResolvedValueOnce('Water is leaking under the kitchen sink');
    renderTranslation();
    expect(screen.getByText('厨房水槽下面漏水')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Translate to English' }));
    expect(await screen.findByText('Water is leaking under the kitchen sink')).toBeInTheDocument();
    expect(screen.queryByText('厨房水槽下面漏水')).not.toBeInTheDocument();
    expect(translateResource).toHaveBeenCalledWith('maintenance_event', 'event-1', 'en');
    expect(vi.mocked(translateResource).mock.calls[0]).toHaveLength(3);
    await user.click(screen.getByRole('button', { name: 'Show original' }));
    expect(screen.getByRole('button', { name: 'Show translation' })).toBeInTheDocument();
    expect(screen.getByText('厨房水槽下面漏水')).toBeInTheDocument();
    expect(screen.queryByText('Water is leaking under the kitchen sink')).not.toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Show translation' }));
    expect(screen.getByText('Water is leaking under the kitchen sink')).toBeInTheDocument();
  });

  it('keeps the source visible after failure and retries the same resource', async () => {
    const user = userEvent.setup();
    vi.mocked(translateResource).mockRejectedValueOnce(new Error('unavailable')).mockResolvedValueOnce('The heater is broken');
    renderTranslation('event-2', '暖气坏了');
    await user.click(screen.getByRole('button', { name: 'Translate to English' }));
    expect(await screen.findByRole('alert')).toHaveTextContent('original text is unchanged');
    expect(screen.getByText('暖气坏了')).toBeInTheDocument();
    await user.click(screen.getByRole('button', { name: 'Try translation again' }));
    expect(await screen.findByText('The heater is broken')).toBeInTheDocument();
    expect(translateResource).toHaveBeenCalledTimes(2);
    expect(vi.mocked(translateResource).mock.calls.every(call => call[1] === 'event-2')).toBe(true);
  });

  it('uses the current interface language as the target language', async () => {
    const user = userEvent.setup();
    vi.mocked(translateResource).mockResolvedValue('检修已安排在明天上午');
    renderTranslation('event-en', 'Repair is scheduled for tomorrow morning');
    await user.click(screen.getByRole('button', { name: 'Switch language' }));
    await user.click(screen.getByRole('button', { name: '翻译成中文' }));
    expect(await screen.findByText('检修已安排在明天上午')).toBeInTheDocument();
    expect(translateResource).toHaveBeenCalledWith('maintenance_event', 'event-en', 'zh-Hans');
  });

  it('does not fill a newly selected event with an older response', async () => {
    const user = userEvent.setup();
    let resolveFirst!: (value: string) => void;
    let resolveSecond!: (value: string) => void;
    vi.mocked(translateResource)
      .mockReturnValueOnce(new Promise(resolve => { resolveFirst = resolve; }))
      .mockReturnValueOnce(new Promise(resolve => { resolveSecond = resolve; }));
    const view = renderTranslation('event-old', 'Old source');
    await user.click(screen.getByRole('button', { name: 'Translate to English' }));
    view.rerender(<TranslationHarness resourceId="event-new" sourceText="New source" />);
    await user.click(screen.getByRole('button', { name: 'Translate to English' }));
    resolveSecond('New translation');
    expect(await screen.findByText('New translation')).toBeInTheDocument();
    resolveFirst('Stale translation');
    await new Promise(resolve => setTimeout(resolve, 0));
    expect(screen.queryByText('Stale translation')).not.toBeInTheDocument();
    expect(screen.getByText('New translation')).toBeInTheDocument();
  });
});
