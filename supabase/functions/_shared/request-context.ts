export const REQUEST_ID_HEADER = 'x-request-id';

export function requestIdFrom(request: Request): string {
  const supplied = request.headers.get(REQUEST_ID_HEADER)?.trim() ?? '';
  return /^[A-Za-z0-9._:-]{8,128}$/.test(supplied) ? supplied : crypto.randomUUID();
}

export function securityHeaders(requestId: string, extra: Record<string, string> = {}): Record<string, string> {
  return {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-request-id',
    'Access-Control-Allow-Methods': 'GET, POST, PATCH, DELETE, OPTIONS',
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff',
    [REQUEST_ID_HEADER]: requestId,
    ...extra,
  };
}

export function errorCode(status: number): string {
  if (status === 400) return 'invalid_request';
  if (status === 401) return 'unauthorized';
  if (status === 403) return 'forbidden';
  if (status === 404) return 'not_found';
  if (status === 413) return 'payload_too_large';
  if (status === 429) return 'rate_limited';
  return status >= 500 ? 'internal_error' : 'request_failed';
}

export function jsonResponse(requestId: string, status: number, body: unknown, extra: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: securityHeaders(requestId, { 'Content-Type': 'application/json; charset=utf-8', ...extra }),
  });
}

export function errorResponse(requestId: string, status: number, message: string, extra: Record<string, string> = {}): Response {
  return jsonResponse(requestId, status, { error: { code: errorCode(status), message }, request_id: requestId }, extra);
}

export function logRequest(entry: { requestId: string; method: string; path: string; status: number; durationMs: number }): void {
  // Never log query strings, headers, user identifiers, bodies, URLs or errors
  // containing them. These fields are sufficient for request correlation.
  console.log(JSON.stringify({
    event: 'edge.request',
    request_id: entry.requestId,
    method: entry.method,
    path: entry.path,
    status: entry.status,
    duration_ms: entry.durationMs,
  }));
}

export function clientIp(request: Request): string {
  const forwarded = request.headers.get('x-forwarded-for');
  const candidate = forwarded?.split(',')[0]?.trim() || request.headers.get('cf-connecting-ip') || 'unknown';
  return candidate.slice(0, 80);
}
