import { errorResponse, jsonResponse, logRequest, requestIdFrom, securityHeaders } from '../_shared/request-context.ts';
import { consumeServerRateLimit, RATE_LIMITS, rateLimitSubject, serviceRoleClient } from '../_shared/rate-limit.ts';

Deno.serve(async (request: Request) => {
  const started = performance.now();
  const requestId = requestIdFrom(request);
  const path = new URL(request.url).pathname;
  let response: Response;

  if (request.method === 'OPTIONS') {
    response = new Response(null, { status: 200, headers: securityHeaders(requestId) });
  } else if (request.method !== 'GET') {
    response = errorResponse(requestId, 405, 'Method not allowed', { Allow: 'GET, OPTIONS' });
  } else {
    try {
      const limit = await consumeServerRateLimit(serviceRoleClient(), rateLimitSubject(null, request), RATE_LIMITS.health);
      response = limit.allowed
        ? jsonResponse(requestId, 200, { status: 'ok', service: 'aircnc-api', version: '0.1.0' }, { 'X-RateLimit-Remaining': String(limit.remaining) })
        : errorResponse(requestId, 429, 'Too many requests', { 'Retry-After': String(limit.retryAfterSeconds) });
    } catch {
      response = errorResponse(requestId, 503, 'Service temporarily unavailable');
    }
  }

  logRequest({ requestId, method: request.method, path, status: response.status, durationMs: Math.round(performance.now() - started) });
  return response;
});
