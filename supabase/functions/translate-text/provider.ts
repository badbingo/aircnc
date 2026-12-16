export type TargetLanguage = 'en' | 'zh-Hans';
export type TranslationProvider = 'glm' | 'deepseek';

export type ProviderSettings = {
  apiKey: string;
  model: string;
  baseUrl: string;
  timeoutMs: number;
};

export type TranslationResult = {
  text: string;
  model: string;
  provider: TranslationProvider;
};

type FetchLike = typeof fetch;

export function translationPrompt(source: string, target: TargetLanguage): string {
  const language = target === 'zh-Hans' ? 'Simplified Chinese (简体中文)' : 'English';
  return [
    `Translate the following property-management message into ${language}.`,
    'Preserve meaning, tone, paragraph breaks, numbers, dates, names, addresses and identifiers.',
    'Use natural residential landlord/tenant terminology. Do not answer the message, add commentary,',
    'explain uncertainties, censor content, or turn the text into a template. Return only the translation.',
    '',
    '<source_text>',
    source,
    '</source_text>',
  ].join('\n');
}

export function extractTranslation(payload: unknown): string | null {
  if (!payload || typeof payload !== 'object') return null;
  const choices = (payload as { choices?: unknown }).choices;
  if (!Array.isArray(choices) || choices.length === 0) return null;
  const message = choices[0] && typeof choices[0] === 'object'
    ? (choices[0] as { message?: unknown }).message
    : null;
  const content = message && typeof message === 'object'
    ? (message as { content?: unknown }).content
    : null;
  if (typeof content !== 'string') return null;
  const translated = content.trim();
  if (!translated || translated.length > 12_000) return null;
  return translated;
}

export function providerSettings(
  provider: TranslationProvider,
  env: (name: string) => string | undefined = name => Deno.env.get(name),
): ProviderSettings | null {
  if (provider === 'glm') {
    return {
      apiKey: env('GLM_API_KEY') || '',
      model: env('GLM_MODEL') || 'glm-5.3-flash',
      baseUrl: (env('GLM_BASE_URL') || 'https://open.bigmodel.cn/api/paas/v4').replace(/\/$/, ''),
      timeoutMs: 10_000,
    };
  }
  return {
    apiKey: env('DEEPSEEK_API_KEY') || '',
    model: env('DEEPSEEK_MODEL') || 'deepseek-flash',
    baseUrl: (env('DEEPSEEK_BASE_URL') || 'https://api.deepseek.com').replace(/\/$/, ''),
    timeoutMs: 15_000,
  };
}

async function requestTranslation(
  provider: TranslationProvider,
  settings: ProviderSettings,
  source: string,
  target: TargetLanguage,
  fetchImpl: FetchLike,
): Promise<TranslationResult> {
  if (!settings.apiKey) throw new Error('provider_not_configured');

  const body: Record<string, unknown> = {
    model: settings.model,
    messages: [{ role: 'user', content: translationPrompt(source, target) }],
    temperature: 0.1,
    stream: false,
    max_tokens: 8000,
  };
  if (provider === 'deepseek') {
    // Translation does not need a reasoning trace. This reduces latency and
    // token usage while preserving the same OpenAI-compatible response shape.
    body.thinking = { type: 'disabled' };
  }

  let response: Response;
  try {
    response = await fetchImpl(`${settings.baseUrl}/chat/completions`, {
      method: 'POST',
      signal: AbortSignal.timeout(settings.timeoutMs),
      headers: {
        Authorization: `Bearer ${settings.apiKey}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(body),
    });
  } catch {
    // Network failures, DNS errors and timeouts are safe to retry on the backup.
    throw new Error('provider_network_or_timeout');
  }

  if (!response.ok) {
    // Cancel the error body without parsing or logging provider error text.
    await response.body?.cancel().catch(() => undefined);
    throw new Error(`provider_http_${response.status}`);
  }

  let payload: unknown;
  try {
    payload = await response.json();
  } catch {
    throw new Error('provider_invalid_json');
  }
  const text = extractTranslation(payload);
  if (!text) throw new Error('provider_invalid_translation');
  return { text, model: settings.model.slice(0, 80), provider };
}

export async function translateTextWithFallback(
  source: string,
  target: TargetLanguage,
  options: {
    env?: (name: string) => string | undefined;
    fetch?: FetchLike;
    providers?: Partial<Record<TranslationProvider, ProviderSettings | null>>;
  } = {},
): Promise<TranslationResult> {
  const fetchImpl = options.fetch ?? fetch;
  const configured = options.providers ?? {
    glm: providerSettings('glm', options.env),
    deepseek: providerSettings('deepseek', options.env),
  };
  const failures: string[] = [];

  for (const provider of ['glm', 'deepseek'] as const) {
    const settings = configured[provider];
    if (!settings?.apiKey) {
      failures.push(`${provider}:not_configured`);
      continue;
    }
    try {
      return await requestTranslation(provider, settings, source, target, fetchImpl);
    } catch (error) {
      const reason = error instanceof Error ? error.message : 'provider_failure';
      failures.push(`${provider}:${reason}`);
      // Only provider name and sanitized reason are logged. Never log request
      // headers, provider response bodies, source text or API credentials.
      console.warn(JSON.stringify({ event: 'translation.provider_fallback', provider, reason }));
    }
  }

  throw new Error(`all_translation_providers_failed:${failures.join(',')}`);
}
