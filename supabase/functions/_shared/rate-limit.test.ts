import { assertEquals } from 'jsr:@std/assert@1';
import { consumeMemoryRateLimit, resetMemoryRateLimitsForTests, RATE_LIMITS } from './rate-limit.ts';

Deno.test('fixed-window limit denies over budget and resets next window', () => {
  resetMemoryRateLimitsForTests();
  const rule = { bucket: 'test', limit: 2, windowSeconds: 60 };
  const start = 1_700_000_000_000 - (1_700_000_000_000 % 60_000);
  assertEquals(consumeMemoryRateLimit('user:1', rule, start), { allowed: true, remaining: 1, retryAfterSeconds: 60 });
  assertEquals(consumeMemoryRateLimit('user:1', rule, start + 1000), { allowed: true, remaining: 0, retryAfterSeconds: 59 });
  const denied = consumeMemoryRateLimit('user:1', rule, start + 2000);
  assertEquals(denied.allowed, false);
  assertEquals(denied.remaining, 0);
  assertEquals(denied.retryAfterSeconds, 58);
  const next = consumeMemoryRateLimit('user:1', rule, start + 60_000);
  assertEquals(next.allowed, true);
  assertEquals(next.remaining, 1);
});

Deno.test('rate limits isolate subjects and sensitive operation budgets', () => {
  resetMemoryRateLimitsForTests();
  const rule = { bucket: 'test-isolation', limit: 1, windowSeconds: 60 };
  const now = 1_700_000_000_000;
  assertEquals(consumeMemoryRateLimit('user:a', rule, now).allowed, true);
  assertEquals(consumeMemoryRateLimit('user:a', rule, now).allowed, false);
  assertEquals(consumeMemoryRateLimit('user:b', rule, now).allowed, true);
  assertEquals(RATE_LIMITS.invite.limit, 20);
  assertEquals(RATE_LIMITS.translation.limit, 30);
  assertEquals(RATE_LIMITS.export.limit, 5);
});
