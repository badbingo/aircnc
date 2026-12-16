// Server-only notification delivery worker. Call with the service-role JWT or
// a dedicated cron secret. In-app notifications are already committed; provider
// failures only change delivery state and never affect messages or requests.

type Delivery = {
  delivery_id: number;
  notification_id: string;
  recipient_id: string;
  channel: 'push' | 'email';
  category: string;
  kind: string;
  resource_type: string;
  resource_id: string;
  property_id: string | null;
  tenancy_id: string | null;
  unit_id: string | null;
  attempt: number;
  allowed: boolean;
  suppression_code: string | null;
  email: string | null;
  device_tokens: string[] | null;
  preferred_language: 'en' | 'zh-Hans' | string | null;
};

type ProviderResult = { ok: true } | { ok: false; retryable: boolean; code: string };

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, content-type, x-cron-secret',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

const copy = {
  en: {
    message: { title: 'New message', body: 'You have a new message in your conversation.' },
    maintenance: { title: 'Maintenance update', body: 'A maintenance request has a new update.' },
    invitation: { title: 'Invitation update', body: 'Your invitation was accepted.' },
    system: { title: 'Aircnc', body: 'There is a new update in your conversation.' },
    open: 'Open Aircnc to view the update.',
  },
  zh: {
    message: { title: '新消息', body: '你的对话收到一条新消息。' },
    maintenance: { title: '报修更新', body: '你的报修有一条新进展。' },
    invitation: { title: '邀请更新', body: '你的邀请已被接受。' },
    system: { title: 'Aircnc', body: '你的对话有一条新更新。' },
    open: '打开 Aircnc 查看更新。',
  },
} as const;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'content-type': 'application/json' },
  });
}

function timingSafeEqual(a: string, b: string): boolean {
  const aa = new TextEncoder().encode(a);
  const bb = new TextEncoder().encode(b);
  if (aa.length !== bb.length) return false;
  let diff = 0;
  for (let i = 0; i < aa.length; i++) diff |= aa[i] ^ bb[i];
  return diff === 0;
}

async function isAuthorized(req: Request): Promise<boolean> {
  const cronSecret = Deno.env.get('NOTIFICATION_CRON_SECRET');
  const suppliedCron = req.headers.get('x-cron-secret') ?? '';
  if (cronSecret && suppliedCron && timingSafeEqual(suppliedCron, cronSecret)) return true;

  const auth = req.headers.get('authorization') ?? '';
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  if (!auth.toLowerCase().startsWith('bearer ') || !serviceKey) return false;
  return timingSafeEqual(auth.slice(7).trim(), serviceKey);
}

function providerCopy(delivery: Delivery) {
  const language = delivery.preferred_language === 'zh-Hans' ? copy.zh : copy.en;
  const category = delivery.category === 'maintenance' || delivery.category === 'invitation'
    ? delivery.category
    : delivery.category === 'system' ? 'system' : 'message';
  return { ...language[category], open: language.open };
}

async function sendApns(delivery: Delivery): Promise<ProviderResult> {
  const tokens = delivery.device_tokens ?? [];
  if (!tokens.length) return { ok: false, retryable: false, code: 'no_device' };

  const endpoint = Deno.env.get('APNS_ENDPOINT');
  const teamId = Deno.env.get('APNS_TEAM_ID');
  const keyId = Deno.env.get('APNS_KEY_ID');
  const privateKey = Deno.env.get('APNS_PRIVATE_KEY')?.replace(/\\n/g, '\n');
  const bundleId = Deno.env.get('APNS_BUNDLE_ID');
  // JWT signing is intentionally isolated behind APNS_ENDPOINT/credentials.
  // Without all values, fail closed rather than claiming a push was sent.
  if (!endpoint || !teamId || !keyId || !privateKey || !bundleId) {
    return { ok: false, retryable: true, code: 'provider_not_configured' };
  }

  let jwt: string;
  try {
    jwt = await createApnsJwt(teamId, keyId, privateKey);
  } catch {
    return { ok: false, retryable: false, code: 'provider_auth_config_invalid' };
  }

  const text = providerCopy(delivery);
  let last: ProviderResult = { ok: false, retryable: true, code: 'provider_error' };
  let delivered = false;
  for (const token of tokens.slice(0, 20)) {
    try {
      const response = await fetch(`${endpoint.replace(/\/$/, '')}/3/device/${encodeURIComponent(token)}`, {
        method: 'POST',
        headers: {
          authorization: `bearer ${jwt}`,
          'apns-topic': bundleId,
          'apns-push-type': 'alert',
          'apns-priority': '10',
          'content-type': 'application/json',
        },
        body: JSON.stringify({
          aps: { alert: { title: text.title, body: text.body }, sound: 'default' },
          resource_type: delivery.resource_type,
          resource_id: delivery.resource_id,
          property_id: delivery.property_id,
          unit_id: delivery.unit_id,
          notification_id: delivery.notification_id,
        }),
        signal: AbortSignal.timeout(8000),
      });
      if (response.ok) {
        delivered = true;
        last = { ok: true };
        continue;
      }
      // 410 means the token is no longer valid, but other devices may work.
      if (response.status === 410) {
        last = { ok: false, retryable: false, code: 'device_unregistered' };
        continue;
      }
      last = {
        ok: false,
        retryable: response.status === 429 || response.status >= 500,
        code: response.status === 429 ? 'provider_rate_limited' : 'provider_rejected',
      };
      if (!last.retryable) break;
    } catch {
      last = { ok: false, retryable: true, code: 'provider_timeout' };
    }
  }
  return delivered ? { ok: true } : last;
}

async function createApnsJwt(teamId: string, keyId: string, pem: string): Promise<string> {
  const header = { alg: 'ES256', kid: keyId, typ: 'JWT' };
  const now = Math.floor(Date.now() / 1000);
  const payload = { iss: teamId, iat: now };
  const encode = (value: unknown) => btoa(JSON.stringify(value)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  const unsigned = `${encode(header)}.${encode(payload)}`;

  const pemBody = pem.replace(/-----BEGIN PRIVATE KEY-----/g, '')
    .replace(/-----END PRIVATE KEY-----/g, '').replace(/\s/g, '');
  const binary = Uint8Array.from(atob(pemBody), c => c.charCodeAt(0));
  const key = await crypto.subtle.importKey('pkcs8', binary, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  const signature = new Uint8Array(await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, new TextEncoder().encode(unsigned)));
  // WebCrypto returns raw R||S for P-256 in Deno.
  const bytes = new Uint8Array(64);
  bytes.set(signature.slice(0, 32), 0);
  bytes.set(signature.slice(32, 64), 32);
  const encoded = btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return `${unsigned}.${encoded}`;
}

async function sendEmail(delivery: Delivery): Promise<ProviderResult> {
  if (!delivery.email) return { ok: false, retryable: false, code: 'no_confirmed_email' };
  const endpoint = Deno.env.get('EMAIL_ENDPOINT');
  const apiKey = Deno.env.get('EMAIL_API_KEY');
  const from = Deno.env.get('EMAIL_FROM');
  if (!endpoint || !apiKey || !from) {
    // Missing deployment configuration is transient from the outbox's point
    // of view: retain the row for bounded retry instead of discarding it.
    return { ok: false, retryable: true, code: 'provider_not_configured' };
  }
  const text = providerCopy(delivery);
  try {
    const response = await fetch(endpoint, {
      method: 'POST',
      headers: { authorization: `Bearer ${apiKey}`, 'content-type': 'application/json' },
      body: JSON.stringify({
        from,
        to: [delivery.email],
        subject: text.title,
        text: `${text.body}\n\n${text.open}`,
        headers: { 'X-Entity-Ref-ID': delivery.notification_id },
      }),
      signal: AbortSignal.timeout(8000),
    });
    if (response.ok || response.status === 409) return { ok: true };
    return {
      ok: false,
      retryable: response.status === 429 || response.status >= 500,
      code: response.status === 429 ? 'provider_rate_limited' : 'provider_rejected',
    };
  } catch {
    return { ok: false, retryable: true, code: 'provider_timeout' };
  }
}

Deno.serve(async req => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);
  if (!(await isAuthorized(req))) return json({ error: 'unauthorized' }, 401);

  let limit = 10;
  try {
    const raw = await req.text();
    if (raw.length > 2048) return json({ error: 'body_too_large' }, 413);
    if (raw) {
      const body = JSON.parse(raw);
      if (Object.keys(body).some(k => k !== 'limit')) return json({ error: 'invalid_request' }, 400);
      if (body.limit !== undefined) {
        if (!Number.isInteger(body.limit) || body.limit < 1 || body.limit > 50) {
          return json({ error: 'invalid_limit' }, 400);
        }
        limit = body.limit;
      }
    }
  } catch {
    return json({ error: 'invalid_json' }, 400);
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL')
    ?? Deno.env.get('SUPABASE_PUBLIC_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!supabaseUrl || !serviceKey) return json({ error: 'worker_not_configured' }, 503);
  const headers = {
    apikey: serviceKey,
    authorization: `Bearer ${serviceKey}`,
    'content-type': 'application/json',
  };
  const rpc = async <T>(name: string, body: unknown): Promise<T> => {
    const response = await fetch(`${supabaseUrl}/rest/v1/rpc/${name}`, {
      method: 'POST', headers, body: JSON.stringify(body), signal: AbortSignal.timeout(8000),
    });
    if (!response.ok) {
      console.error(JSON.stringify({ event: 'notification_worker_rpc_error', rpc: name, status: response.status }));
      throw new Error(`worker_rpc_${response.status}`);
    }
    if (response.status === 204) return null as T;
    const text = await response.text();
    return (text ? JSON.parse(text) : null) as T;
  };

  const counts = { claimed: 0, sent: 0, suppressed: 0, retry: 0, failed: 0, stale: 0 };
  const complete = async (
    deliveryId: number,
    outcome: string,
    errorCode: string | null,
    attempt: number | null,
  ): Promise<boolean> => {
    const updated = await rpc<boolean>('complete_notification_delivery', {
      p_delivery_id: deliveryId, p_outcome: outcome, p_error_code: errorCode, p_attempt: attempt,
    });
    // A false result means the lease expired or another worker owns the new
    // attempt. Never count that row as a completion by this worker.
    return updated !== false;
  };
  try {
    const ids = await rpc<number[]>('claim_notification_deliveries', { p_limit: limit });
    counts.claimed = ids.length;
    for (const deliveryId of ids) {
      let claimedAttempt: number | null = null;
      try {
        const rows = await rpc<Delivery[]>('get_notification_delivery', { p_delivery_id: deliveryId });
        const delivery = rows[0];
        claimedAttempt = delivery?.attempt ?? null;
        if (!delivery) {
          const updated = await complete(deliveryId, 'failed', 'missing_delivery', null);
          if (updated) counts.failed++; else counts.stale++;
          continue;
        }
        if (!delivery.allowed) {
          const code = delivery.suppression_code ?? 'not_allowed';
          const updated = await complete(deliveryId, 'suppressed', code, delivery.attempt);
          if (updated) counts.suppressed++; else counts.stale++;
          continue;
        }

        const result = delivery.channel === 'push' ? await sendApns(delivery) : await sendEmail(delivery);
        const outcome = result.ok ? 'sent' : result.retryable ? 'retry' : 'failed';
        const updated = await complete(deliveryId, outcome, result.ok ? null : result.code, delivery.attempt);
        if (!updated) {
          counts.stale++;
        } else if (result.ok) {
          counts.sent++;
        } else if (result.retryable) {
          counts.retry++;
        } else {
          counts.failed++;
        }
      } catch (error) {
        // One malformed row or transient completion error must not strand the
        // whole batch. Best-effort release; the stale-lease sweep is the backstop.
        console.error(JSON.stringify({
          event: 'notification_delivery_item_error',
          error_name: error instanceof Error ? error.name : 'unknown',
        }));
        try {
          if (claimedAttempt !== null) {
            await complete(deliveryId, 'retry', 'worker_item_error', claimedAttempt);
          }
        } catch { /* stale lease recovery remains the final backstop */ }
        counts.retry++;
      }
    }
    // Identifiers and recipient details are deliberately absent from logs.
    console.log(JSON.stringify({ event: 'notification_dispatch', ...counts }));
    return json({ ok: true, ...counts });
  } catch (error) {
    console.error(JSON.stringify({
      event: 'notification_dispatch_error',
      error_name: error instanceof Error ? error.name : 'unknown',
    }));
    return json({ error: 'worker_temporarily_unavailable' }, 503);
  }
});
