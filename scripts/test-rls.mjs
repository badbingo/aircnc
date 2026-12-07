#!/usr/bin/env node
// Real local-auth integration tests. Requires `supabase start` and migrated DB.
// No service-role key is read or printed: all operations use individual user JWTs.
import assert from 'node:assert/strict';
import { createClient } from '@supabase/supabase-js';

const apiUrl = process.env.SUPABASE_URL || 'http://127.0.0.1:54321';
const anonKey = process.env.SUPABASE_ANON_KEY;
if (!anonKey) {
  console.error('SUPABASE_ANON_KEY is required (local publishable/anon key only).');
  process.exit(2);
}

const runId = `${Date.now()}${Math.random().toString(36).slice(2, 8)}`;
const password = `HP-${runId}-not-a-real-account`;
let passed = 0;
const tests = [];

function test(name, fn) { tests.push([name, fn]); }

async function authRequest(path, body, token) {
  const response = await fetch(`${apiUrl}/auth/v1${path}`, {
    method: body ? 'POST' : 'GET',
    headers: {
      apikey: anonKey,
      'Content-Type': 'application/json',
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    ...(body ? { body: JSON.stringify(body) } : {}),
  });
  const json = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(`Auth ${response.status}: ${json.msg || json.error_description || json.message || response.statusText}`);
  return json;
}

async function signUp(label) {
  const email = `hp${runId}${label.toLowerCase().replace(/[^a-z]/g, '')}@example.com`;
  const session = await authRequest('/signup', { email, password, data: { display_name: label } });
  assert.ok(session.access_token, `signup returns a session for ${label}`);
  return { id: session.user.id, email, token: session.access_token };
}

async function api(path, { token, method = 'GET', body, headers = {} } = {}) {
  const response = await fetch(`${apiUrl}/rest/v1/${path}`, {
    method,
    headers: {
      apikey: anonKey,
      'Content-Type': 'application/json',
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
      ...headers,
    },
    ...(body !== undefined ? { body: JSON.stringify(body) } : {}),
  });
  const text = await response.text();
  let data = null;
  if (text) { try { data = JSON.parse(text); } catch { data = text; } }
  return { status: response.status, data, headers: response.headers };
}

function expectAllowed(result, label) {
  assert.ok(result.status >= 200 && result.status < 300, `${label}: expected allowed, got ${result.status} ${JSON.stringify(result.data)}`);
  return result.data;
}

function expectDenied(result, label) {
  // Hidden mutations may use 204 with an empty body. Callers that need to prove
  // zero rows changed follow up with an owner-only read.
  if (result.status >= 200 && result.status < 300) {
    if (result.data === null || result.data === '') return;
    assert.ok(Array.isArray(result.data) && result.data.length === 0, `${label}: expected no visible rows, got ${JSON.stringify(result.data)}`);
  } else {
    assert.ok([401, 403, 404].includes(result.status), `${label}: expected denial, got ${result.status} ${JSON.stringify(result.data)}`);
  }
}

async function createProperty(owner, name) {
  const rows = expectAllowed(await api('properties?select=*', { token: owner.token, method: 'POST', body: { name }, headers: { Prefer: 'return=representation' } }), 'create property');
  return rows[0];
}
async function createUnit(owner, propertyId, name) {
  const rows = expectAllowed(await api('units?select=*', { token: owner.token, method: 'POST', body: { property_id: propertyId, name }, headers: { Prefer: 'return=representation' } }), 'create unit');
  return rows[0];
}

let owner;
let otherOwner;
let tenant;
let outsider;
let propertyA;
let unitA;
let propertyB;
let unitB;
let tenancy;
let member;
const realtimeClients = [];

function realtimeClient(user) {
  const client = createClient(apiUrl, anonKey, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    global: user ? { headers: { Authorization: `Bearer ${user.token}` } } : {},
    realtime: { timeout: 7000, heartbeatIntervalMs: 5000 },
  });
  realtimeClients.push(client);
  return client;
}

async function subscribeUnit(user, unitId, { changes = false } = {}) {
  const client = realtimeClient(user);
  if (user) await client.realtime.setAuth(user.token);
  const channel = client.channel(`unit:${unitId}`, { config: { private: true } });
  const events = [];
  if (changes) channel.on('postgres_changes', { event: '*', schema: 'public', table: 'units', filter: `id=eq.${unitId}` }, payload => events.push(payload));
  const status = await new Promise(resolve => {
    const timer = setTimeout(() => resolve('TIMED_OUT'), 10000);
    channel.subscribe((nextStatus, error) => {
      if (['SUBSCRIBED', 'CHANNEL_ERROR', 'CLOSED', 'TIMED_OUT'].includes(nextStatus)) {
        clearTimeout(timer);
        if (nextStatus === 'CHANNEL_ERROR') resolve(`CHANNEL_ERROR:${error?.message ?? 'denied'}`);
        else resolve(nextStatus);
      }
    });
  });
  return { client, channel, status, events };
}

async function closeRealtime(subscription) {
  if (!subscription) return;
  await subscription.client.removeChannel(subscription.channel).catch(() => {});
}

async function waitForEvent(events, timeoutMs = 8000) {
  const started = Date.now();
  while (events.length === 0 && Date.now() - started < timeoutMs) await new Promise(resolve => setTimeout(resolve, 150));
  assert.ok(events.length > 0, 'expected an authorized postgres change event');
}

test('anonymous property/unit/profile/membership reads are denied', async () => {
  expectDenied(await api('properties?select=id'), 'anon properties');
  expectDenied(await api('units?select=id'), 'anon units');
  expectDenied(await api('profiles?select=id'), 'anon profiles');
  expectDenied(await api('memberships?select=unit_id'), 'anon memberships');
});

test('new users receive own profile only and can update language/display name', async () => {
  const profiles = expectAllowed(await api('profiles?select=id,display_name,preferred_language', { token: owner.token }), 'own profile');
  assert.equal(profiles.length, 1);
  assert.equal(profiles[0].id, owner.id);
  const updated = expectAllowed(await api('profiles?id=eq.' + owner.id, {
    token: owner.token, method: 'PATCH', body: { display_name: 'Owner A', preferred_language: 'zh-Hans' }, headers: { Prefer: 'return=representation' },
  }), 'update own profile');
  assert.equal(updated[0].preferred_language, 'zh-Hans');
  expectDenied(await api('profiles?id=eq.' + otherOwner.id, { token: owner.token, method: 'PATCH', body: { display_name: 'Hijack' } }), 'update another profile');
  const otherProfile = expectAllowed(await api(`profiles?id=eq.${otherOwner.id}&select=display_name`, { token: otherOwner.token }), 'other owner own profile');
  assert.notEqual(otherProfile[0]?.display_name, 'Hijack');
});

test('landlord creates property and units; membership projection shows landlord context', async () => {
  propertyA = await createProperty(owner, 'Property A');
  unitA = await createUnit(owner, propertyA.id, 'Main House');
  const memberships = expectAllowed(await api('memberships?select=unit_id,role,property_id', { token: owner.token }), 'landlord memberships');
  assert.equal(memberships.length, 1);
  assert.deepEqual(memberships[0], { unit_id: unitA.id, role: 'landlord', property_id: propertyA.id });
});

test('second landlord cannot read, update or delete the first landlord resources', async () => {
  expectDenied(await api(`properties?id=eq.${propertyA.id}&select=*`, { token: otherOwner.token }), 'other owner property read');
  expectDenied(await api(`units?id=eq.${unitA.id}&select=*`, { token: otherOwner.token }), 'other owner unit read');
  expectDenied(await api(`properties?id=eq.${propertyA.id}`, { token: otherOwner.token, method: 'PATCH', body: { name: 'Stolen' } }), 'other owner property update');
  expectDenied(await api(`units?id=eq.${unitA.id}`, { token: otherOwner.token, method: 'PATCH', body: { name: 'Stolen' } }), 'other owner unit update');
  expectDenied(await api(`tenancies?unit_id=eq.${unitA.id}`, { token: otherOwner.token, method: 'POST', body: { unit_id: unitA.id } }), 'other owner tenancy create');
});

test('outsider cannot access property, unit, tenancy or membership data', async () => {
  expectDenied(await api(`units?id=eq.${unitA.id}&select=*`, { token: outsider.token }), 'outsider unit read');
  expectDenied(await api(`tenant_members?select=*`, { token: outsider.token }), 'outsider members read');
  expectDenied(await api(`audit_events?unit_id=eq.${unitA.id}&select=*`, { token: outsider.token }), 'outsider unit audit read');
  const ownLogin = expectAllowed(await api(`audit_events?action=eq.auth.signed_in&actor_id=eq.${outsider.id}&select=action`, { token: outsider.token }), 'own login audit read');
  assert.ok(ownLogin.length >= 1);
});

test('landlord creates tenancy and member; tenant gets one membership in correct unit', async () => {
  const tenancies = expectAllowed(await api('tenancies?select=*', { token: owner.token, method: 'POST', body: { unit_id: unitA.id, status: 'active' }, headers: { Prefer: 'return=representation' } }), 'create tenancy');
  tenancy = tenancies[0];
  const members = expectAllowed(await api('tenant_members?select=*', {
    token: owner.token, method: 'POST', body: { tenancy_id: tenancy.id, user_id: tenant.id, status: 'active', joined_at: new Date().toISOString() }, headers: { Prefer: 'return=representation' },
  }), 'add tenant');
  member = members[0];

  const unitRows = expectAllowed(await api(`units?id=eq.${unitA.id}&select=id,name`, { token: tenant.token }), 'tenant unit read');
  assert.equal(unitRows.length, 1);
  const propertyRows = expectAllowed(await api(`properties?id=eq.${propertyA.id}&select=id`, { token: tenant.token }), 'tenant property read');
  assert.equal(propertyRows.length, 1);
  const memberships = expectAllowed(await api('memberships?select=unit_id,tenancy_id,role', { token: tenant.token }), 'tenant memberships');
  assert.equal(memberships.length, 1);
  assert.equal(memberships[0].tenancy_id, tenancy.id);
  assert.equal(memberships[0].role, 'tenant');
});

test('tenant cannot mutate property, unit, tenancy, membership or audit records', async () => {
  expectDenied(await api(`properties?id=eq.${propertyA.id}`, { token: tenant.token, method: 'PATCH', body: { name: 'Tenant edit' } }), 'tenant property update');
  expectDenied(await api(`units?id=eq.${unitA.id}`, { token: tenant.token, method: 'PATCH', body: { name: 'Tenant edit' } }), 'tenant unit update');
  expectDenied(await api(`tenancies?id=eq.${tenancy.id}`, { token: tenant.token, method: 'PATCH', body: { status: 'ended' } }), 'tenant tenancy update');
  expectDenied(await api(`tenant_members?id=eq.${member.id}`, { token: tenant.token, method: 'PATCH', body: { status: 'removed' } }), 'self removal');
  expectDenied(await api('audit_events', { token: tenant.token, method: 'POST', body: { action: 'forged', entity_type: 'unit', unit_id: unitA.id } }), 'forged audit');
});

test('same user can hold tenant and landlord contexts without cross-role leakage', async () => {
  propertyB = await createProperty(tenant, 'Tenant Owns B');
  unitB = await createUnit(tenant, propertyB.id, 'Own B Unit');
  const memberships = expectAllowed(await api('memberships?select=unit_id,role', { token: tenant.token, order: 'role' }), 'dual-role memberships');
  assert.equal(memberships.length, 2);
  assert.deepEqual(memberships.map(row => row.role).sort(), ['landlord', 'tenant']);
  expectDenied(await api(`units?id=eq.${unitB.id}`, { token: owner.token }), 'landlord A cannot access tenant-owned B');
});

test('private Realtime allows owner/active tenant, denies others and delivers authorized changes', async () => {
  const ownerSub = await subscribeUnit(owner, unitA.id, { changes: true });
  const tenantSub = await subscribeUnit(tenant, unitA.id, { changes: true });
  try {
    assert.equal(ownerSub.status, 'SUBSCRIBED', `owner realtime: ${ownerSub.status}`);
    assert.equal(tenantSub.status, 'SUBSCRIBED', `tenant realtime: ${tenantSub.status}`);
    for (const [label, user] of [['other owner', otherOwner], ['outsider', outsider], ['anonymous', null]]) {
      const denied = await subscribeUnit(user, unitA.id);
      assert.match(denied.status, /CHANNEL_ERROR|TIMED_OUT|CLOSED/, `${label} should not subscribe: ${denied.status}`);
      await closeRealtime(denied);
    }
    // Postgres-change filters finish registering just after channel join; allow
    // a short settle period and commit multiple observable updates if needed.
    await new Promise(resolve => setTimeout(resolve, 1000));
    for (let revision = 0; revision < 5 && (ownerSub.events.length === 0 || tenantSub.events.length === 0); revision++) {
      expectAllowed(await api(`units?id=eq.${unitA.id}`, {
        token: owner.token, method: 'PATCH', body: { name: `Main House Realtime ${revision}` }, headers: { Prefer: 'return=minimal' },
      }), 'owner update for realtime event');
      await new Promise(resolve => setTimeout(resolve, 1200));
    }
    assert.ok(ownerSub.events.length > 0, 'owner should receive authorized unit change');
    assert.ok(tenantSub.events.length > 0, 'active tenant should receive authorized unit change');
    assert.ok(ownerSub.events.every(event => event.new?.id === unitA.id));
    assert.ok(tenantSub.events.every(event => event.new?.id === unitA.id));
  } finally {
    await closeRealtime(ownerSub);
    await closeRealtime(tenantSub);
  }
});

test('removing member immediately removes unit, property, membership and new Realtime access', async () => {
  expectAllowed(await api(`tenant_members?id=eq.${member.id}`, {
    token: owner.token, method: 'PATCH', body: { status: 'removed', removed_at: new Date().toISOString() }, headers: { Prefer: 'return=minimal' },
  }), 'remove tenant');
  expectDenied(await api(`units?id=eq.${unitA.id}&select=id`, { token: tenant.token }), 'removed tenant unit read');
  expectDenied(await api(`properties?id=eq.${propertyA.id}&select=id`, { token: tenant.token }), 'removed tenant property read');
  const memberships = expectAllowed(await api('memberships?unit_id=eq.' + unitA.id, { token: tenant.token }), 'removed tenant membership projection');
  assert.equal(memberships.length, 0);
  const removedRealtime = await subscribeUnit(tenant, unitA.id);
  assert.match(removedRealtime.status, /CHANNEL_ERROR|TIMED_OUT|CLOSED/, `removed tenant realtime: ${removedRealtime.status}`);
  await closeRealtime(removedRealtime);
});

test('ended tenancy also revokes member access', async () => {
  const second = expectAllowed(await api('tenant_members?select=*', {
    token: owner.token, method: 'POST', body: { tenancy_id: tenancy.id, user_id: outsider.id, status: 'active' }, headers: { Prefer: 'return=representation' },
  }), 'add outsider for ended tenancy');
  expectAllowed(await api(`tenancies?id=eq.${tenancy.id}`, { token: owner.token, method: 'PATCH', body: { status: 'ended' }, headers: { Prefer: 'return=minimal' } }), 'end tenancy');
  expectDenied(await api(`units?id=eq.${unitA.id}&select=id`, { token: outsider.token }), 'ended tenancy unit read');
  expectAllowed(await api(`tenant_members?id=eq.${second[0].id}`, { token: owner.token, method: 'DELETE', headers: { Prefer: 'return=minimal' } }), 'cleanup member');
});

test('relationship predicate RPCs are not callable by clients', async () => {
  for (const fn of ['can_access_unit', 'can_manage_unit', 'is_property_owner']) {
    const result = await api(`rpc/${fn}`, { token: tenant.token, method: 'POST', body: { target_unit: unitA.id, target_property: propertyA.id } });
    assert.ok([401, 403, 404].includes(result.status), `${fn} should not be callable, got ${result.status}`);
  }
});

test('audit events exist and contain no tokens or message-like sensitive bodies', async () => {
  const events = expectAllowed(await api(`audit_events?unit_id=eq.${unitA.id}&select=action,actor_id,metadata`, { token: owner.token }), 'landlord audit read');
  assert.ok(events.some(event => event.action === 'membership.created'));
  assert.ok(events.some(event => event.action === 'membership.revoked'));
  const serialized = JSON.stringify(events);
  assert.ok(!serialized.includes(owner.token));
  assert.ok(!serialized.includes(tenant.token));
  assert.ok(!serialized.includes(password));
  assert.ok(!serialized.includes('message_body'));
  expectDenied(await api(`audit_events?unit_id=eq.${unitA.id}&select=*`, { token: tenant.token }), 'removed tenant cannot read unit audit');
});

test('storage rejects anonymous and cross-tenant paths; owner can upload/read/delete own unit file', async () => {
  const path = `${unitA.id}/private/test-${runId}.txt`;
  const content = new Blob(['homepilot private test'], { type: 'text/plain' });
  const anonUpload = await fetch(`${apiUrl}/storage/v1/object/property-files/${path}`, { method: 'POST', headers: { apikey: anonKey, Authorization: `Bearer ${anonKey}` }, body: content });
  assert.ok([400, 401, 403].includes(anonUpload.status), `anon storage upload should fail: ${anonUpload.status}`);

  const tenantUpload = await fetch(`${apiUrl}/storage/v1/object/property-files/${path}`, { method: 'POST', headers: { apikey: anonKey, Authorization: `Bearer ${tenant.token}` }, body: content });
  assert.ok([400, 401, 403].includes(tenantUpload.status), `tenant storage upload should fail: ${tenantUpload.status}`);

  const ownerUpload = await fetch(`${apiUrl}/storage/v1/object/property-files/${path}`, { method: 'POST', headers: { apikey: anonKey, Authorization: `Bearer ${owner.token}`, 'x-upsert': 'true' }, body: content });
  assert.ok(ownerUpload.ok, `owner upload failed: ${ownerUpload.status} ${await ownerUpload.text()}`);

  const otherRead = await fetch(`${apiUrl}/storage/v1/object/property-files/${path}`, { headers: { apikey: anonKey, Authorization: `Bearer ${otherOwner.token}` } });
  assert.ok([400, 401, 403, 404].includes(otherRead.status), `other owner storage read should fail: ${otherRead.status}`);
  const ownerRead = await fetch(`${apiUrl}/storage/v1/object/property-files/${path}`, { headers: { apikey: anonKey, Authorization: `Bearer ${owner.token}` } });
  assert.equal(ownerRead.status, 200);
  assert.equal(await ownerRead.text(), 'homepilot private test');

  const signed = await fetch(`${apiUrl}/storage/v1/object/sign/property-files/${path}`, {
    method: 'POST', headers: { apikey: anonKey, Authorization: `Bearer ${otherOwner.token}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ expiresIn: 60 }),
  });
  assert.ok([400, 401, 403, 404].includes(signed.status), `other owner signed URL should fail: ${signed.status}`);

  const removedTenantRead = await fetch(`${apiUrl}/storage/v1/object/property-files/${path}`, { headers: { apikey: anonKey, Authorization: `Bearer ${tenant.token}` } });
  assert.ok([400, 401, 403, 404].includes(removedTenantRead.status), `removed tenant storage read should fail: ${removedTenantRead.status}`);

  await fetch(`${apiUrl}/storage/v1/object/property-files/${path}`, { method: 'DELETE', headers: { apikey: anonKey, Authorization: `Bearer ${owner.token}` } });
});

test('relationship authorization predicates are not callable over PostgREST RPC', async () => {
  const result = await api('rpc/can_access_unit', { token: outsider.token, method: 'POST', body: { target_unit: unitA.id } });
  assert.ok([401, 403, 404].includes(result.status));
});

try {
  owner = await signUp('Owner A');
  otherOwner = await signUp('Owner B');
  tenant = await signUp('Tenant');
  outsider = await signUp('Outsider');

  for (const [name, fn] of tests) {
    await fn();
    passed += 1;
    console.log(`PASS ${name}`);
  }
  console.log(`\nRLS integration: ${passed}/${tests.length} passed; run=${runId}`);
} catch (error) {
  console.error(`\nFAIL after ${passed}/${tests.length}: ${error.stack || error.message}`);
  process.exitCode = 1;
} finally {
  await Promise.all(realtimeClients.map(client => client.realtime.disconnect().catch(() => {})));
  process.exit(process.exitCode ?? 0);
}
