import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2.86.0';
import { errorResponse, jsonResponse, logRequest, requestIdFrom, securityHeaders } from '../_shared/request-context.ts';
import { consumeServerRateLimit, RATE_LIMITS, serviceRoleClient } from '../_shared/rate-limit.ts';

const PROMPT_VERSION = 'glm-property-v1';
const MAX_SOURCE_LENGTH = 6000;
const MAX_RESPONSE_BYTES = 8192;
const GLM_TIMEOUT_MS = 10_000;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

type TranslationKind = 'message' | 'maintenance_event' | 'maintenance_request';
type TargetLanguage = 'en' | 'zh-Hans';
type TranslationField = 'body' | 'description';
type TranslationRequest = {
  kind: TranslationKind; resourceId: string; targetLanguage: TargetLanguage; field: TranslationField;
};

export function parseRequest(value: unknown): TranslationRequest | null {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return null;
  const body = value as Record<string, unknown>;
  if (body.kind !== 'message' && body.kind !== 'maintenance_event' && body.kind !== 'maintenance_request') return null;
  if (typeof body.resource_id !== 'string' || !UUID.test(body.resource_id)) return null;
  if (body.target_language !== 'en' && body.target_language !== 'zh-Hans') return null;
  const expectedField = body.kind === 'maintenance_request' ? 'description' : 'body';
  if (body.field !== undefined && body.field !== expectedField) return null;
  // Deliberately reject source text and all unknown fields. The server must
  // resolve the source itself after authorization.
  const allowed = new Set(['kind', 'resource_id', 'target_language', 'field']);
  if (Object.keys(body).some(key => !allowed.has(key))) return null;
  return { kind: body.kind, resourceId: body.resource_id, targetLanguage: body.target_language, field: expectedField };
}

async function sha256(value: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map(byte => byte.toString(16).padStart(2, '0')).join('');
}

function userClient(accessToken: string): SupabaseClient {
  const url = Deno.env.get('SUPABASE_URL');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  if (!url || !anonKey) throw new Error('Supabase configuration is missing');
  return createClient(url, anonKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: `Bearer ${accessToken}` } },
  });
}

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

function extractTranslation(payload: unknown): string | null {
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

async function translateWithGlm(source: string, target: TargetLanguage): Promise<{ text: string; model: string }> {
  const apiKey = Deno.env.get('GLM_API_KEY');
  const model = Deno.env.get('GLM_MODEL') || 'glm-5.3-flash';
  const baseUrl = (Deno.env.get('GLM_BASE_URL') || 'https://open.bigmodel.cn/api/paas/v4').replace(/\/$/, '');
  if (!apiKey) throw new Error('translation provider is not configured');

  const response = await fetch(`${baseUrl}/chat/completions`, {
    method: 'POST',
    signal: AbortSignal.timeout(GLM_TIMEOUT_MS),
    headers: { Authorization: `Bearer ${apiKey}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({
      model,
      messages: [{ role: 'user', content: translationPrompt(source, target) }],
      temperature: 0.1,
      stream: false,
      max_tokens: 8000,
    }),
  });
  if (!response.ok) throw new Error('translation provider rejected request');
  const translated = extractTranslation(await response.json());
  if (!translated) throw new Error('translation provider returned an invalid response');
  return { text: translated, model: model.slice(0, 80) };
}

Deno.serve(async (request: Request) => {
  const started = performance.now();
  const requestId = requestIdFrom(request);
  const path = new URL(request.url).pathname;
  let response: Response;

  if (request.method === 'OPTIONS') {
    response = new Response(null, { status: 200, headers: securityHeaders(requestId) });
  } else if (request.method !== 'POST') {
    response = errorResponse(requestId, 405, 'Method not allowed', { Allow: 'POST, OPTIONS' });
  } else {
    try {
      const contentLength = Number(request.headers.get('content-length') || 0);
      if (contentLength > MAX_RESPONSE_BYTES) {
        response = errorResponse(requestId, 413, 'Request too large');
      } else {
        const authorization = request.headers.get('authorization') || '';
        const token = authorization.startsWith('Bearer ') ? authorization.slice(7).trim() : '';
        if (!token) {
          response = errorResponse(requestId, 401, 'Authentication required');
        } else {
          let body: unknown;
          try {
            const raw = await request.text();
            if (raw.length > MAX_RESPONSE_BYTES) throw new Error('too large');
            body = JSON.parse(raw);
          } catch {
            body = null;
          }
          const parsed = parseRequest(body);
          if (!parsed) {
            response = errorResponse(requestId, 400, 'Invalid translation request');
          } else {
            const user = userClient(token);
            const { data: authData, error: authError } = await user.auth.getUser();
            if (authError || !authData.user) {
              response = errorResponse(requestId, 401, 'Authentication required');
            } else {
              let limit;
              try {
                limit = await consumeServerRateLimit(serviceRoleClient(), `user:${authData.user.id}`, RATE_LIMITS.translation);
              } catch {
                limit = null;
              }
              if (!limit) {
                response = errorResponse(requestId, 503, 'Translation temporarily unavailable');
              } else if (!limit.allowed) {
                response = errorResponse(requestId, 429, 'Translation rate limit reached', {
                  'Retry-After': String(limit.retryAfterSeconds),
                });
              } else {
                const { data: sources, error: sourceError } = await user.rpc('get_translation_source', {
                  p_kind: parsed.kind,
                  p_resource_id: parsed.resourceId,
                  p_field: parsed.field,
                });
                if (sourceError) {
                  // Authorization failures and missing resources must not reveal
                  // whether an id exists. Genuine resolver outages remain 503.
                  response = sourceError.code === '42501' || sourceError.code === '22023'
                    ? errorResponse(requestId, 404, 'Text not found')
                    : errorResponse(requestId, 503, 'Translation temporarily unavailable');
                } else {
                  const source = Array.isArray(sources) && typeof sources[0]?.source_text === 'string'
                    ? sources[0].source_text as string
                    : '';
                  if (!source || source.length > MAX_SOURCE_LENGTH) {
                    response = errorResponse(requestId, 404, 'Text not found');
                  } else {
                    const sourceHash = await sha256(source);
                    const service = serviceRoleClient();
                    const { data: cached } = await service
                      .from('translation_cache')
                      .select('translated_text, model')
                      .eq('source_hash', sourceHash)
                      .eq('target_language', parsed.targetLanguage)
                      .eq('prompt_version', PROMPT_VERSION)
                      .maybeSingle();

                    if (cached?.translated_text) {
                      response = jsonResponse(requestId, 200, {
                        translated_text: cached.translated_text,
                        target_language: parsed.targetLanguage,
                        cached: true,
                      }, { 'X-RateLimit-Remaining': String(limit.remaining) });
                      try {
                        await service.from('translation_cache')
                          .update({ last_used_at: new Date().toISOString() })
                          .eq('source_hash', sourceHash)
                          .eq('target_language', parsed.targetLanguage)
                          .eq('prompt_version', PROMPT_VERSION);
                      } catch { /* cache metadata is best effort */ }
                    } else {
                      try {
                        const translation = await translateWithGlm(source, parsed.targetLanguage);
                        response = jsonResponse(requestId, 200, {
                          translated_text: translation.text,
                          target_language: parsed.targetLanguage,
                          cached: false,
                        }, { 'X-RateLimit-Remaining': String(limit.remaining) });
                        // A cache write failure must not turn a successful provider
                        // response into a user-visible translation failure.
                        try {
                          await service.from('translation_cache').upsert({
                            source_hash: sourceHash,
                            target_language: parsed.targetLanguage,
                            prompt_version: PROMPT_VERSION,
                            translated_text: translation.text,
                            model: translation.model,
                            last_used_at: new Date().toISOString(),
                          }, {
                            onConflict: 'source_hash,target_language,prompt_version',
                            ignoreDuplicates: true,
                          });
                        } catch { /* the provider response is still usable */ }
                      } catch {
                        response = errorResponse(requestId, 503, 'Translation temporarily unavailable. Try again.');
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    } catch {
      response = errorResponse(requestId, 503, 'Translation temporarily unavailable');
    }
  }

  logRequest({ requestId, method: request.method, path, status: response.status, durationMs: Math.round(performance.now() - started) });
  return response;
});
