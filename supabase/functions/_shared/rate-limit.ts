import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2.86.0';

export type RateLimitResult = { allowed: boolean; remaining: number; retryAfterSeconds: number };
export type RateLimitRule = { bucket: string; limit: number; windowSeconds: number };

const memoryBuckets = new Map<string, { start: number; count: number }>();

/**
 * Deterministic fallback for isolated function tests. Production handlers pass
 * the service-role Supabase client so counters are atomic across instances.
 */
export function consumeMemoryRateLimit(key: string, rule: RateLimitRule, now = Date.now()): RateLimitResult {
  const windowMs = rule.windowSeconds * 1000;
  const start = Math.floor(now / windowMs) * windowMs;
  const entry = memoryBuckets.get(key);
  const count = entry?.start === start ? entry.count + 1 : 1;
  memoryBuckets.set(key, { start, count });
  if (memoryBuckets.size > 5000) {
    for (const [storedKey, value] of memoryBuckets) {
      if (value.start !== start) memoryBuckets.delete(storedKey);
    }
  }
  return {
    allowed: count <= rule.limit,
    remaining: Math.max(0, rule.limit - count),
    retryAfterSeconds: Math.max(1, Math.ceil((start + windowMs - now) / 1000)),
  };
}

export function resetMemoryRateLimitsForTests(): void {
  memoryBuckets.clear();
}

export function serviceRoleClient(): SupabaseClient {
  const url = Deno.env.get('SUPABASE_URL');
  const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? Deno.env.get('SUPABASE_SECRET_KEY');
  if (!url || !key) throw new Error('Server Supabase configuration is missing');
  return createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
}

export async function consumeServerRateLimit(
  client: SupabaseClient,
  subject: string,
  rule: RateLimitRule,
): Promise<RateLimitResult> {
  const { data, error } = await client.rpc('edge_consume_rate_limit', {
    p_bucket: rule.bucket,
    p_subject: subject.slice(0, 160),
    p_limit: rule.limit,
    p_window_seconds: rule.windowSeconds,
  });
  if (error) throw new Error('rate limit unavailable');
  const row = Array.isArray(data) ? data[0] : data;
  if (!row) throw new Error('rate limit returned no result');
  return {
    allowed: Boolean(row.allowed),
    remaining: Number(row.remaining),
    retryAfterSeconds: Number(row.retry_after_seconds),
  };
}

export function rateLimitSubject(userId: string | null, request: Request): string {
  return userId ? `user:${userId}` : `ip:${clientIp(request)}`;
}

function clientIp(request: Request): string {
  return request.headers.get('x-forwarded-for')?.split(',')[0]?.trim().slice(0, 80)
    || request.headers.get('cf-connecting-ip')?.slice(0, 80)
    || 'unknown';
}

export const RATE_LIMITS = {
  health: { bucket: 'health', limit: 120, windowSeconds: 60 },
  invite: { bucket: 'invite', limit: 20, windowSeconds: 3600 },
  message: { bucket: 'message', limit: 60, windowSeconds: 60 },
  upload: { bucket: 'upload', limit: 30, windowSeconds: 3600 },
  translation: { bucket: 'translation', limit: 30, windowSeconds: 3600 },
  export: { bucket: 'export', limit: 5, windowSeconds: 3600 },
} as const satisfies Record<string, RateLimitRule>;
