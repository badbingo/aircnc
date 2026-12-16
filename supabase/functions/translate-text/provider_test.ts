import { assertEquals, assertRejects, assertStringIncludes } from 'jsr:@std/assert@1';
import {
  extractTranslation,
  translateTextWithFallback,
  type ProviderSettings,
  type TranslationProvider,
} from './provider.ts';

const glm: ProviderSettings = {
  apiKey: 'test-glm-key',
  model: 'glm-test',
  baseUrl: 'https://glm.example/v4',
  timeoutMs: 1000,
};
const deepseek: ProviderSettings = {
  apiKey: 'test-deepseek-key',
  model: 'deepseek-flash',
  baseUrl: 'https://deepseek.example',
  timeoutMs: 1000,
};
const providers = { glm, deepseek };

function translationResponse(text = 'Hello'): Response {
  return new Response(JSON.stringify({ choices: [{ message: { content: text } }] }), {
    status: 200,
    headers: { 'Content-Type': 'application/json' },
  });
}

function mockFetch(handler: (url: string, init: RequestInit) => Promise<Response> | Response) {
  const calls: Array<{ url: string; init: RequestInit }> = [];
  const fetchImpl = (async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = String(input);
    const requestInit = init ?? {};
    calls.push({ url, init: requestInit });
    return await handler(url, requestInit);
  }) as typeof fetch;
  return { calls, fetchImpl };
}

Deno.test('GLM success is returned without calling DeepSeek', async () => {
  const { calls, fetchImpl } = mockFetch(url => {
    assertEquals(url, 'https://glm.example/v4/chat/completions');
    return translationResponse('你好');
  });
  const result = await translateTextWithFallback('Hello', 'zh-Hans', { fetch: fetchImpl, providers });
  assertEquals(result.provider, 'glm');
  assertEquals(result.text, '你好');
  assertEquals(result.model, 'glm-test');
  assertEquals(calls.length, 1);
});

Deno.test('GLM rate limit automatically falls back to DeepSeek with thinking disabled', async () => {
  const { calls, fetchImpl } = mockFetch(url => {
    if (url.startsWith('https://glm.example')) return new Response('rate limited', { status: 429 });
    assertEquals(url, 'https://deepseek.example/chat/completions');
    return translationResponse('Hello from DeepSeek');
  });
  const result = await translateTextWithFallback('你好', 'en', { fetch: fetchImpl, providers });
  assertEquals(result.provider, 'deepseek');
  assertEquals(result.text, 'Hello from DeepSeek');
  assertEquals(result.model, 'deepseek-flash');
  assertEquals(calls.length, 2);
  const body = JSON.parse(String(calls[1].init.body));
  assertEquals(body.model, 'deepseek-flash');
  assertEquals(body.thinking, { type: 'disabled' });
  assertEquals(body.stream, false);
  assertStringIncludes(body.messages[0].content, '<source_text>');
});

for (const [name, response] of [
  ['server error', () => new Response('boom', { status: 503 })],
  ['invalid translation payload', () => new Response(JSON.stringify({ choices: [] }), { status: 200 })],
  ['invalid JSON', () => new Response('not-json', { status: 200 })],
  ['network failure', () => { throw new TypeError('connection failed'); }],
] as const) {
  Deno.test(`GLM ${name} falls back to DeepSeek`, async () => {
    const { calls, fetchImpl } = mockFetch(url => {
      if (url.startsWith('https://glm.example')) return response();
      return translationResponse('Recovered');
    });
    const result = await translateTextWithFallback('你好', 'en', { fetch: fetchImpl, providers });
    assertEquals(result.provider, 'deepseek');
    assertEquals(result.text, 'Recovered');
    assertEquals(calls.length, 2);
  });
}

Deno.test('missing GLM configuration uses DeepSeek directly', async () => {
  const { calls, fetchImpl } = mockFetch(() => translationResponse('Direct backup'));
  const result = await translateTextWithFallback('你好', 'en', {
    fetch: fetchImpl,
    providers: { glm: null, deepseek },
  });
  assertEquals(result.provider, 'deepseek');
  assertEquals(calls.length, 1);
  assertStringIncludes(calls[0].url, 'deepseek.example');
});

Deno.test('both provider failures reject without returning provider error bodies', async () => {
  const { fetchImpl } = mockFetch(() => new Response('sensitive provider detail', { status: 429 }));
  await assertRejects(
    () => translateTextWithFallback('你好', 'en', { fetch: fetchImpl, providers }),
    Error,
    'all_translation_providers_failed',
  );
});

Deno.test('translation response parser rejects empty and oversized content', () => {
  assertEquals(extractTranslation({ choices: [{ message: { content: '  Hello  ' } }] }), 'Hello');
  assertEquals(extractTranslation({ choices: [{ message: { content: '   ' } }] }), null);
  assertEquals(extractTranslation({ choices: [{ message: { content: 'x'.repeat(12_001) } }] }), null);
});

Deno.test('provider order is fixed and does not mutate settings', async () => {
  const order: TranslationProvider[] = [];
  const { fetchImpl } = mockFetch(url => {
    order.push(url.startsWith('https://glm.example') ? 'glm' : 'deepseek');
    return new Response('error', { status: 500 });
  });
  await assertRejects(() => translateTextWithFallback('你好', 'en', { fetch: fetchImpl, providers }));
  assertEquals(order, ['glm', 'deepseek']);
  assertEquals(glm.model, 'glm-test');
  assertEquals(deepseek.model, 'deepseek-flash');
});
