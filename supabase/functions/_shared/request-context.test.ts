import { assertEquals, assertMatch } from 'jsr:@std/assert@1';
import { errorResponse, requestIdFrom, securityHeaders } from './request-context.ts';

Deno.test('accepts a safe request id and replaces malformed or oversized values', () => {
  assertEquals(requestIdFrom(new Request('http://localhost', { headers: { 'x-request-id': 'trace-12345678' } })), 'trace-12345678');
  const generated = requestIdFrom(new Request('http://localhost', { headers: { 'x-request-id': 'bad id with spaces' } }));
  assertMatch(generated, /^[0-9a-f-]{36}$/);
  const oversized = requestIdFrom(new Request('http://localhost', { headers: { 'x-request-id': 'a'.repeat(200) } }));
  assertMatch(oversized, /^[0-9a-f-]{36}$/);
});

Deno.test('errors carry the same request id and no-store/security headers', async () => {
  const response = errorResponse('trace-12345678', 429, 'Too many requests', { 'Retry-After': '12' });
  assertEquals(response.status, 429);
  assertEquals(response.headers.get('x-request-id'), 'trace-12345678');
  assertEquals(response.headers.get('retry-after'), '12');
  assertEquals(response.headers.get('cache-control'), 'no-store');
  const body = await response.json();
  assertEquals(body.request_id, 'trace-12345678');
  assertEquals(body.error.code, 'rate_limited');
  const headers = securityHeaders('trace-12345678');
  assertEquals(headers['X-Content-Type-Options'], 'nosniff');
});
