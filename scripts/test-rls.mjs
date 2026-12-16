#!/usr/bin/env node
// Real local-auth integration tests. Requires `supabase start` and migrated DB.
// No service-role key is read or printed: all operations use individual user JWTs.
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { execFileSync } from 'node:child_process';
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
let skipRealtime = process.env.TEST_SKIP_REALTIME === '1';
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
  return { id: session.user.id, email, token: session.access_token, password };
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

function oneRpcRow(data) {
  return Array.isArray(data) ? data[0] : data;
}

function rpcJson(data) {
  return Array.isArray(data) && data.length === 1 && Array.isArray(data[0]) ? data[0] : data;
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
let inviteUnit;
let inviteProperty;
const invitationIds = [];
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

async function subscribeUnit(user, unitId, { changes = false, realtimeTable = 'units', realtimeFilter = null, channelName = null } = {}) {
  const client = realtimeClient(user);
  if (user) await client.realtime.setAuth(user.token);
  const channel = client.channel(channelName ?? `unit:${unitId}`, { config: { private: true } });
  const events = [];
  const filter = realtimeFilter ?? (realtimeTable === 'units' ? `id=eq.${unitId}` : `unit_id=eq.${unitId}`);
  if (changes) channel.on('postgres_changes', { event: '*', schema: 'public', table: realtimeTable, filter }, payload => events.push(payload));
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
  if (!subscription?.client || !subscription.channel) return;
  await subscription.client.removeChannel(subscription.channel).catch(() => {});
}

async function waitForEvent(events, timeoutMs = 8000, predicate = () => true) {
  const started = Date.now();
  while (!events.some(predicate) && Date.now() - started < timeoutMs) await new Promise(resolve => setTimeout(resolve, 150));
  assert.ok(events.some(predicate), 'expected the matching authorized postgres change event');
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
    token: owner.token, method: 'PATCH', body: { display_name: 'Updated Owner A', preferred_language: 'zh-Hans' }, headers: { Prefer: 'return=representation' },
  }), 'update own profile');
  assert.equal(updated[0].preferred_language, 'zh-Hans');
  const profileAudits = expectAllowed(await api(`audit_events?action=eq.profile.updated&actor_id=eq.${owner.id}&select=action,entity_id,metadata`, { token: owner.token }), 'own profile audit');
  assert.equal(profileAudits.length, 1);
  assert.equal(profileAudits[0].entity_id, owner.id);
  assert.deepEqual(profileAudits[0].metadata.changed_fields.sort(), ['display_name', 'preferred_language']);
  const auditJson = JSON.stringify(profileAudits);
  assert.ok(!auditJson.includes('Updated Owner A'));
  assert.ok(!auditJson.includes('zh-Hans'));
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

test('T3 property address, two-unit CRUD, archive and isolation persist', async () => {
  const updatedProperty = expectAllowed(await api(`properties?id=eq.${propertyA.id}&select=name,address_line1,city,state,postal_code,property_type`, {
    token: owner.token,
    method: 'PATCH',
    body: {
      name: 'Property A Updated', address_line1: '100 Main St', address_line2: 'Apt 2', city: 'Austin', state: 'TX', postal_code: '78701', property_type: 'multi_family',
    },
    headers: { Prefer: 'return=representation' },
  }), 'edit property details')[0];
  assert.equal(updatedProperty.address_line1, '100 Main St');
  assert.equal(updatedProperty.property_type, 'multi_family');

  const adu = await createUnit(owner, propertyA.id, 'ADU');
  const edited = expectAllowed(await api(`units?id=eq.${adu.id}&select=name,bedrooms,bathrooms,square_feet,status`, {
    token: owner.token,
    method: 'PATCH',
    body: { name: 'Detached ADU', bedrooms: 1, bathrooms: 1, square_feet: 620, status: 'occupied' },
    headers: { Prefer: 'return=representation' },
  }), 'edit ADU')[0];
  assert.equal(edited.name, 'Detached ADU');
  assert.equal(edited.square_feet, 620);
  assert.notEqual(edited.id, unitA.id);

  expectDenied(await api(`units?id=eq.${adu.id}&select=*`, { token: otherOwner.token }), 'other owner cannot read ADU');
  expectDenied(await api(`units?id=eq.${adu.id}`, { token: otherOwner.token, method: 'PATCH', body: { name: 'Hijacked ADU' } }), 'other owner cannot edit ADU');

  const beforeArchive = expectAllowed(await api('memberships?property_id=eq.' + propertyA.id + '&select=unit_id', { token: owner.token }), 'active landlord units before archive');
  assert.equal(beforeArchive.length, 2);
  expectAllowed(await api(`units?id=eq.${adu.id}`, { token: owner.token, method: 'PATCH', body: { archived_at: new Date().toISOString() }, headers: { Prefer: 'return=minimal' } }), 'archive ADU');
  const afterArchive = expectAllowed(await api('memberships?property_id=eq.' + propertyA.id + '&select=unit_id', { token: owner.token }), 'active landlord units after archive');
  assert.deepEqual(afterArchive.map(row => row.unit_id), [unitA.id]);
  const archivedRow = expectAllowed(await api(`units?id=eq.${adu.id}&select=id,name,archived_at`, { token: owner.token }), 'archived unit remains owned/queryable');
  assert.ok(archivedRow[0]?.archived_at);
  expectAllowed(await api(`units?id=eq.${adu.id}`, { token: owner.token, method: 'PATCH', body: { archived_at: null }, headers: { Prefer: 'return=minimal' } }), 'restore ADU');

  const freshSession = await authRequest('/token?grant_type=password', { email: owner.email, password: owner.password });
  const reloaded = expectAllowed(await api(`units?id=in.(${unitA.id},${adu.id})&select=id,name,bedrooms,square_feet&order=name`, { token: freshSession.access_token }), 're-login and reload both units');
  assert.equal(reloaded.length, 2);
  assert.ok(reloaded.some(unit => unit.id === adu.id && unit.square_feet === 620));

  const cleared = expectAllowed(await api(`properties?id=eq.${propertyA.id}&select=address_line2`, {
    token: owner.token, method: 'PATCH', body: { address_line2: null }, headers: { Prefer: 'return=representation' },
  }), 'clear optional address')[0];
  assert.equal(cleared.address_line2, null);

  expectAllowed(await api(`properties?id=eq.${propertyA.id}`, {
    token: owner.token, method: 'PATCH', body: { archived_at: new Date().toISOString() }, headers: { Prefer: 'return=minimal' },
  }), 'archive property');
  const withoutArchivedProperty = expectAllowed(await api(`memberships?property_id=eq.${propertyA.id}&select=unit_id`, { token: owner.token }), 'property hidden from active memberships');
  assert.equal(withoutArchivedProperty.length, 0);
  const archivedProperties = expectAllowed(await api(`properties?id=eq.${propertyA.id}&select=id,archived_at`, { token: owner.token }), 'owner can load archived property');
  assert.ok(archivedProperties[0]?.archived_at);
  expectAllowed(await api(`properties?id=eq.${propertyA.id}`, {
    token: owner.token, method: 'PATCH', body: { archived_at: null }, headers: { Prefer: 'return=minimal' },
  }), 'restore property with explicit null');
  const restoredMemberships = expectAllowed(await api(`memberships?property_id=eq.${propertyA.id}&select=unit_id`, { token: owner.token }), 'property restored to active memberships');
  assert.equal(restoredMemberships.length, 2);
});

test('T3 profile items default private, validate scope and audit without sensitive content', async () => {
  const itemBody = `Private boiler code ${runId} and financial account 1234`;
  const item = expectAllowed(await api('profile_items?select=*', {
    token: owner.token,
    method: 'POST',
    body: { property_id: propertyA.id, unit_id: unitA.id, category: 'instructions', title: 'Boiler instructions', body: itemBody, sort_order: 10 },
    headers: { Prefer: 'return=representation' },
  }), 'create profile item')[0];
  assert.equal(item.title, 'Boiler instructions');

  expectDenied(await api(`profile_items?id=eq.${item.id}&select=*`, { token: tenant.token }), 'active tenant cannot read default-private item');
  expectDenied(await api(`profile_items?id=eq.${item.id}&select=*`, { token: otherOwner.token }), 'other owner cannot read item');
  expectDenied(await api(`profile_items?id=eq.${item.id}`, { token: tenant.token, method: 'PATCH', body: { body: 'tenant tamper' } }), 'tenant cannot edit item');
  expectDenied(await api(`profile_items?id=eq.${item.id}`, { token: otherOwner.token, method: 'PATCH', body: { title: 'Stolen' } }), 'other owner cannot edit item');

  const mismatchProperty = await createProperty(owner, 'Scope Mismatch Property');
  const mismatchUnit = await createUnit(owner, mismatchProperty.id, 'Scope Mismatch Unit');
  const mismatch = await api('profile_items?select=id', {
    token: owner.token,
    method: 'POST',
    body: { property_id: propertyA.id, unit_id: mismatchUnit.id, category: 'other', title: 'Mismatch' },
    headers: { Prefer: 'return=representation' },
  });
  assert.ok([400, 403].includes(mismatch.status), `property/unit mismatch must fail: ${mismatch.status}`);

  const updated = expectAllowed(await api(`profile_items?id=eq.${item.id}&select=title,body`, {
    token: owner.token, method: 'PATCH', body: { title: 'Updated boiler guide', body: `${itemBody} revised` }, headers: { Prefer: 'return=representation' },
  }), 'update profile item')[0];
  assert.equal(updated.title, 'Updated boiler guide');
  expectAllowed(await api(`profile_items?id=eq.${item.id}`, { token: owner.token, method: 'PATCH', body: { archived_at: new Date().toISOString() }, headers: { Prefer: 'return=minimal' } }), 'archive profile item');

  const events = expectAllowed(await api(`audit_events?unit_id=eq.${unitA.id}&action=like.profile_item.*&select=action,metadata`, { token: owner.token }), 'profile item audit');
  assert.ok(events.some(event => event.action === 'profile_item.created'));
  assert.ok(events.some(event => event.action === 'profile_item.updated'));
  assert.ok(events.some(event => event.action === 'profile_item.archived'));
  const serialized = JSON.stringify(events);
  assert.ok(!serialized.includes(itemBody));
  assert.ok(!serialized.includes('Updated boiler guide'));
  assert.ok(!serialized.includes('Boiler instructions'));

  // Restore for attachment tests and persistent edit/reload checks.
  expectAllowed(await api(`profile_items?id=eq.${item.id}`, { token: owner.token, method: 'PATCH', body: { archived_at: null }, headers: { Prefer: 'return=minimal' } }), 'restore profile item');
  globalThis.__t3ProfileItem = item;
  globalThis.__t3MismatchUnit = mismatchUnit;
});

test('T3 private attachments enforce path, MIME/size and metadata scope; signed URL denial', async () => {
  const item = globalThis.__t3ProfileItem;
  const attachmentId = randomUUID();
  const path = `${unitA.id}/${item.id}/${attachmentId}-boiler.txt`;
  const pngBytes = Uint8Array.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, ...Buffer.from(runId)]);
  const content = new Blob([pngBytes], { type: 'image/png' });

  const tenantUpload = await fetch(`${apiUrl}/storage/v1/object/property-files/${path}`, {
    method: 'POST', headers: { apikey: anonKey, Authorization: `Bearer ${tenant.token}`, 'x-upsert': 'true' }, body: content,
  });
  assert.ok([400, 401, 403].includes(tenantUpload.status), `tenant upload denied: ${tenantUpload.status}`);

  const oversized = new Blob([new Uint8Array(10485761)], { type: 'image/png' });
  const tooLarge = await fetch(`${apiUrl}/storage/v1/object/property-files/${unitA.id}/${item.id}/${randomUUID()}-large.png`, {
    method: 'POST', headers: { apikey: anonKey, Authorization: `Bearer ${owner.token}` }, body: oversized,
  });
  assert.ok([400, 413].includes(tooLarge.status), `oversized upload rejected: ${tooLarge.status}`);

  const wrongItemPath = `${unitA.id}/${randomUUID()}/${randomUUID()}-wrong.png`;
  const wrongItemUpload = await fetch(`${apiUrl}/storage/v1/object/property-files/${wrongItemPath}`, {
    method: 'POST', headers: { apikey: anonKey, Authorization: `Bearer ${owner.token}` }, body: content,
  });
  assert.ok([400, 403].includes(wrongItemUpload.status), `unknown item path rejected: ${wrongItemUpload.status}`);

  const fakeMimeUpload = await fetch(`${apiUrl}/storage/v1/object/property-files/${unitA.id}/${item.id}/${randomUUID()}-fake.png`, {
    method: 'POST', headers: { apikey: anonKey, Authorization: `Bearer ${owner.token}`, 'Content-Type': 'text/plain' }, body: 'not an image',
  });
  assert.ok([400, 415].includes(fakeMimeUpload.status), `unsupported MIME rejected: ${fakeMimeUpload.status}`);

  const uploaded = await fetch(`${apiUrl}/storage/v1/object/property-files/${path}`, {
    method: 'POST', headers: { apikey: anonKey, Authorization: `Bearer ${owner.token}`, 'Content-Type': 'image/png', 'x-upsert': 'true' }, body: content,
  });
  assert.ok(uploaded.ok, `owner PNG upload: ${uploaded.status} ${await uploaded.text()}`);

  const wrongScopeId = randomUUID();
  const wrongPath = `${unitA.id}/${item.id}/${wrongScopeId}-wrong.png`;
  const metadataMismatch = await api('attachments?select=id', {
    token: owner.token,
    method: 'POST',
    body: {
      id: wrongScopeId, profile_item_id: item.id, property_id: propertyA.id, unit_id: globalThis.__t3MismatchUnit.id,
      storage_path: wrongPath, original_name: 'private-boiler.png', mime_type: 'image/png', size_bytes: content.size,
    },
    headers: { Prefer: 'return=representation' },
  });
  assert.ok([400, 403].includes(metadataMismatch.status), 'attachment unit mismatch rejected');

  const attachment = expectAllowed(await api('attachments?select=*', {
    token: owner.token,
    method: 'POST',
    body: {
      id: attachmentId, profile_item_id: item.id, property_id: propertyA.id, unit_id: unitA.id,
      storage_path: path, original_name: 'private-boiler.png', mime_type: 'image/png', size_bytes: content.size,
    },
    headers: { Prefer: 'return=representation' },
  }), 'create attachment metadata')[0];

  expectDenied(await api(`attachments?id=eq.${attachment.id}&select=*`, { token: tenant.token }), 'tenant cannot read attachment metadata');
  expectDenied(await api(`attachments?id=eq.${attachment.id}&select=*`, { token: otherOwner.token }), 'other owner cannot read attachment metadata');

  const signed = await fetch(`${apiUrl}/storage/v1/object/sign/property-files/${path}`, {
    method: 'POST', headers: { apikey: anonKey, Authorization: `Bearer ${otherOwner.token}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ expiresIn: 60 }),
  });
  assert.ok([400, 401, 403, 404].includes(signed.status), 'cross-owner signed URL denied');

  const ownerSigned = await fetch(`${apiUrl}/storage/v1/object/sign/property-files/${path}`, {
    method: 'POST', headers: { apikey: anonKey, Authorization: `Bearer ${owner.token}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ expiresIn: 2 }),
  });
  assert.ok(ownerSigned.ok, `owner signed URL: ${ownerSigned.status}`);
  const signedBody = await ownerSigned.json();
  const signedUrl = `${apiUrl}/storage/v1${signedBody.signedURL}`;
  const signedRead = await fetch(signedUrl);
  assert.equal(signedRead.status, 200, 'owner signed URL reads file');
  await new Promise(resolve => setTimeout(resolve, 3500));
  const expiredRead = await fetch(signedUrl);
  assert.ok([400, 401, 403].includes(expiredRead.status), `expired signed URL rejected: ${expiredRead.status}`);

  expectAllowed(await api(`attachments?id=eq.${attachment.id}`, {
    token: owner.token, method: 'PATCH', body: { original_name: 'renamed-private.png' }, headers: { Prefer: 'return=minimal' },
  }), 'update attachment metadata');
  expectAllowed(await api(`attachments?id=eq.${attachment.id}`, {
    token: owner.token, method: 'PATCH', body: { archived_at: new Date().toISOString() }, headers: { Prefer: 'return=minimal' },
  }), 'archive attachment metadata');
  const events = expectAllowed(await api(`audit_events?unit_id=eq.${unitA.id}&action=like.attachment.*&select=action,metadata`, { token: owner.token }), 'attachment audit');
  assert.ok(events.some(event => event.action === 'attachment.created'));
  assert.ok(events.some(event => event.action === 'attachment.updated'));
  assert.ok(events.some(event => event.action === 'attachment.archived'));
  assert.ok(!JSON.stringify(events).includes('private-boiler.png'));
  assert.ok(!JSON.stringify(events).includes('renamed-private.png'));

  const freshSession = await authRequest('/token?grant_type=password', { email: owner.email, password: owner.password });
  const persistedItems = expectAllowed(await api(`profile_items?unit_id=eq.${unitA.id}&select=id,title,body,archived_at`, { token: freshSession.access_token }), 'profile items persist after re-login');
  assert.ok(persistedItems.some(row => row.id === item.id && row.title === 'Updated boiler guide' && row.archived_at === null));
  const persistedAttachments = expectAllowed(await api(`attachments?id=eq.${attachment.id}&select=id,storage_path,archived_at`, { token: freshSession.access_token }), 'attachment metadata persists after re-login');
  assert.equal(persistedAttachments[0]?.storage_path, path);
  assert.ok(persistedAttachments[0]?.archived_at);
  const reloadedFile = await fetch(`${apiUrl}/storage/v1/object/property-files/${path}`, { headers: { apikey: anonKey, Authorization: `Bearer ${freshSession.access_token}` } });
  assert.equal(reloadedFile.status, 200, 'file bytes remain accessible to owner after re-login');
  globalThis.__t3Attachment = attachment;
  globalThis.__t3AttachmentPath = path;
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

test('storage rejects anonymous/public access and revokes removed-tenant access', async () => {
  const path = globalThis.__t3AttachmentPath;
  const publicRead = await fetch(`${apiUrl}/storage/v1/object/public/property-files/${path}`);
  assert.ok([400, 401, 403, 404].includes(publicRead.status), `public object URL denied: ${publicRead.status}`);

  const anonRead = await fetch(`${apiUrl}/storage/v1/object/property-files/${path}`, { headers: { apikey: anonKey, Authorization: `Bearer ${anonKey}` } });
  assert.ok([400, 401, 403, 404].includes(anonRead.status), 'anonymous authenticated-endpoint read denied');

  const otherRead = await fetch(`${apiUrl}/storage/v1/object/property-files/${path}`, { headers: { apikey: anonKey, Authorization: `Bearer ${otherOwner.token}` } });
  assert.ok([400, 401, 403, 404].includes(otherRead.status), `other owner storage read should fail: ${otherRead.status}`);
  const ownerRead = await fetch(`${apiUrl}/storage/v1/object/property-files/${path}`, { headers: { apikey: anonKey, Authorization: `Bearer ${owner.token}` } });
  assert.equal(ownerRead.status, 200);

  const signed = await fetch(`${apiUrl}/storage/v1/object/sign/property-files/${path}`, {
    method: 'POST', headers: { apikey: anonKey, Authorization: `Bearer ${otherOwner.token}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ expiresIn: 60 }),
  });
  assert.ok([400, 401, 403, 404].includes(signed.status), `other owner signed URL should fail: ${signed.status}`);

  const removedTenantRead = await fetch(`${apiUrl}/storage/v1/object/property-files/${path}`, { headers: { apikey: anonKey, Authorization: `Bearer ${tenant.token}` } });
  assert.ok([400, 401, 403, 404].includes(removedTenantRead.status), `removed tenant storage read should fail: ${removedTenantRead.status}`);
});

test('relationship authorization predicates are not callable over PostgREST RPC', async () => {
  const result = await api('rpc/can_access_unit', { token: outsider.token, method: 'POST', body: { target_unit: unitA.id } });
  assert.ok([401, 403, 404].includes(result.status));
});

async function createInvitation(user, unitId, email, extra = {}) {
  return api('rpc/create_unit_invitation', {
    token: user.token,
    method: 'POST',
    body: { p_unit_id: unitId, p_email: email, p_expires_in_seconds: 3600, ...extra },
  });
}

async function acceptInvitation(user, token) {
  return api('rpc/accept_unit_invitation', { token: user?.token, method: 'POST', body: { p_token: token } });
}

async function previewInvitation(token, user = null) {
  return api('rpc/preview_unit_invitation', { ...(user ? { token: user.token } : {}), method: 'POST', body: { p_token: token } });
}

function rpcError(result, pattern, label) {
  assert.ok(result.status >= 400, `${label}: expected RPC failure, got ${result.status}`);
  assert.match(JSON.stringify(result.data), pattern, `${label}: unexpected error ${JSON.stringify(result.data)}`);
}

test('T4 owner invitation creation, redacted preview, email match and write restrictions', async () => {
  inviteProperty = await createProperty(owner, 'Invitation Property');
  inviteUnit = await createUnit(owner, inviteProperty.id, 'Invitation Unit');
  const email = `invited-${runId}@example.com`;

  rpcError(await createInvitation(otherOwner, inviteUnit.id, email), /not authorized/, 'other owner create');
  rpcError(await createInvitation(tenant, inviteUnit.id, email), /not authorized/, 'tenant create');
  rpcError(await createInvitation(outsider, inviteUnit.id, email), /not authorized/, 'outsider create');
  rpcError(await createInvitation(owner, unitB.id, email), /not authorized/, 'cross-property create');
  rpcError(await createInvitation(owner, inviteUnit.id, 'not-an-email'), /invalid invitation email/, 'invalid email');
  rpcError(await createInvitation(owner, inviteUnit.id, email, { p_expires_in_seconds: 0 }), /invalid invitation expiry/, 'zero expiry');

  const created = expectAllowed(await createInvitation(owner, inviteUnit.id, email), 'owner create invitation');
  assert.equal(created.length, 1);
  assert.equal(created[0].status, 'pending');
  assert.equal(created[0].email, email);
  assert.ok(created[0].token);
  assert.ok(created[0].token.length >= 40);
  invitationIds.push(created[0].id);
  globalThis.__t4InvitedEmail = email;
  globalThis.__t4InviteToken = created[0].token;

  const list = expectAllowed(await api(`invitations?unit_id=eq.${inviteUnit.id}&select=id,email,status,expires_at`, { token: owner.token }), 'owner list invitations');
  assert.equal(list.length, 1);
  assert.equal(list[0].token_hash, undefined);
  expectDenied(await api(`invitations?select=token_hash`, { token: owner.token }), 'token hash column is not readable');
  expectDenied(await api(`invitations?select=*`, { token: otherOwner.token }), 'other owner invitation list');
  expectDenied(await api(`invitations?select=*`, { token: outsider.token }), 'outsider invitation list');

  const preview = expectAllowed(await previewInvitation(created[0].token), 'anonymous preview');
  assert.equal(preview[0].status, 'pending');
  assert.equal(preview[0].unit_name, 'Invitation Unit');
  assert.match(preview[0].invited_email_hint, /^i\*\*\*@example\.com$/);
  assert.equal(preview[0].tenancy_id, undefined);
  assert.equal(preview[0].token_hash, undefined);
  const missing = expectAllowed(await previewInvitation('definitely-not-a-valid-token'), 'unknown token preview');
  assert.equal(missing[0].status, 'not_found');
  rpcError(await acceptInvitation(outsider, created[0].token), /invitation_email_mismatch/, 'email mismatch');
  rpcError(await acceptInvitation(null, created[0].token), /authentication_required|permission denied/, 'anonymous accept');
  expectDenied(await api(`invitations?id=eq.${created[0].id}`, { token: owner.token, method: 'PATCH', body: { status: 'accepted' } }), 'direct invitation update denied');
  rpcError(await api(`rpc/revoke_unit_invitation`, { token: otherOwner.token, method: 'POST', body: { p_invitation_id: created[0].id } }), /not authorized/, 'other owner revoke');
  const invited = await signUp(`Invited ${runId}`);
  // signUp generates a deterministic address; replace the invitation with one
  // addressed to this actual verified account for acceptance tests below.
  globalThis.__t4InvitedUser = invited;
});

test('T4 valid acceptance is one-time, concurrent-safe and creates correct membership', async () => {
  const invited = globalThis.__t4InvitedUser;
  // The first test intentionally used a separate mailbox. Create the real
  // invitation here and leave the earlier mismatch token pending/unusable.
  const created = expectAllowed(await createInvitation(owner, inviteUnit.id, invited.email), 'create for actual account');
  const token = created[0].token;
  const [first, second] = await Promise.all([acceptInvitation(invited, token), acceptInvitation(invited, token)]);
  const successes = [first, second].filter(result => result.status >= 200 && result.status < 300);
  const failures = [first, second].filter(result => result.status >= 400);
  assert.equal(successes.length, 1, `exactly one concurrent acceptance succeeds: ${JSON.stringify([first.data, second.data])}`);
  assert.equal(failures.length, 1);
  assert.match(JSON.stringify(failures[0].data), /invitation_used/);
  const accepted = successes[0].data[0];
  assert.equal(accepted.unit_id, inviteUnit.id);
  assert.equal(accepted.property_id, inviteProperty.id);
  assert.ok(accepted.tenancy_id);
  assert.ok(accepted.membership_id);
  globalThis.__t4SharedTenancy = accepted.tenancy_id;

  const memberships = expectAllowed(await api(`memberships?unit_id=eq.${inviteUnit.id}&select=tenancy_id,role,status`, { token: invited.token }), 'accepted membership');
  assert.equal(memberships.length, 1);
  assert.equal(memberships[0].tenancy_id, accepted.tenancy_id);
  assert.equal(memberships[0].status, 'active');
  const reused = await acceptInvitation(invited, token);
  rpcError(reused, /invitation_used/, 'repeated acceptance');
  const preview = expectAllowed(await previewInvitation(token), 'accepted preview');
  assert.equal(preview[0].status, 'accepted');
});

test('T4 second co-tenant joins only explicitly shared tenancy; removed access revokes immediately', async () => {
  const secondTenant = await signUp(`Co Tenant ${runId}`);
  const tenancyId = globalThis.__t4SharedTenancy;
  const created = expectAllowed(await createInvitation(owner, inviteUnit.id, secondTenant.email, { p_tenancy_id: tenancyId, p_role: 'co_tenant' }), 'shared tenancy invitation');
  const accepted = expectAllowed(await acceptInvitation(secondTenant, created[0].token), 'second tenant accepts');
  assert.equal(accepted[0].tenancy_id, tenancyId);
  assert.equal(accepted[0].role, 'co_tenant');
  const both = expectAllowed(await api(`tenant_members?tenancy_id=eq.${tenancyId}&select=id,user_id,status,role`, { token: owner.token }), 'landlord sees both members');
  assert.equal(both.length, 2);

  const firstMember = both.find(row => row.user_id === globalThis.__t4InvitedUser.id);
  expectAllowed(await api(`tenant_members?id=eq.${firstMember.id}`, {
    token: owner.token, method: 'PATCH', body: { status: 'removed', removed_at: new Date().toISOString() }, headers: { Prefer: 'return=minimal' },
  }), 'remove first co-tenant');
  expectDenied(await api(`units?id=eq.${inviteUnit.id}&select=id`, { token: globalThis.__t4InvitedUser.token }), 'removed invitee loses unit');
  const remaining = expectAllowed(await api(`units?id=eq.${inviteUnit.id}&select=id`, { token: secondTenant.token }), 'other co-tenant remains');
  assert.equal(remaining.length, 1);
  rpcError(await api(`tenant_members?id=eq.${firstMember.id}`, {
    token: owner.token, method: 'PATCH', body: { status: 'active', removed_at: null },
  }), /removed membership cannot be reactivated/, 'cannot reactivate removed membership');
  globalThis.__t4SecondTenant = secondTenant;
  globalThis.__t4SecondMember = both.find(row => row.user_id === secondTenant.id);
});

test('T4 revoked and expired invitations cannot establish access', async () => {
  const revokedUser = await signUp(`Revoked ${runId}`);
  const revoked = expectAllowed(await createInvitation(owner, inviteUnit.id, revokedUser.email), 'revoke candidate');
  expectAllowed(await api('rpc/revoke_unit_invitation', { token: owner.token, method: 'POST', body: { p_invitation_id: revoked[0].id } }), 'owner revokes');
  rpcError(await acceptInvitation(revokedUser, revoked[0].token), /invitation_revoked/, 'revoked accept');
  assert.equal(expectAllowed(await previewInvitation(revoked[0].token), 'revoked preview')[0].status, 'revoked');
  rpcError(await api('rpc/revoke_unit_invitation', { token: owner.token, method: 'POST', body: { p_invitation_id: revoked[0].id } }), /not pending/, 'second revoke fails');

  const expiredUser = await signUp(`Expired ${runId}`);
  const expired = expectAllowed(await createInvitation(owner, inviteUnit.id, expiredUser.email, { p_expires_in_seconds: 1 }), 'expiry candidate');
  assert.ok(expired[0].expires_at);
  await new Promise(resolve => setTimeout(resolve, 1300));
  rpcError(await acceptInvitation(expiredUser, expired[0].token), /invitation_expired/, 'expired accept');
  assert.equal(expectAllowed(await previewInvitation(expired[0].token), 'expired preview')[0].status, 'expired');
  rpcError(await acceptInvitation(expiredUser, 'not-the-token'), /invitation_not_found/, 'unknown token accept');
  assert.equal(expectAllowed(await api(`memberships?unit_id=eq.${inviteUnit.id}&select=membership_id`, { token: revokedUser.token }), 'revoked no membership').length, 0);
  assert.equal(expectAllowed(await api(`memberships?unit_id=eq.${inviteUnit.id}&select=membership_id`, { token: expiredUser.token }), 'expired no membership').length, 0);
});

test('T4 new tenancy after turnover isolates old membership and audit records', async () => {
  const nextTenant = await signUp(`Next Tenant ${runId}`);
  const oldTenancy = globalThis.__t4SharedTenancy;
  expectAllowed(await api(`tenancies?id=eq.${oldTenancy}`, { token: owner.token, method: 'PATCH', body: { status: 'ended' }, headers: { Prefer: 'return=minimal' } }), 'end old tenancy');
  expectDenied(await api(`units?id=eq.${inviteUnit.id}&select=id`, { token: globalThis.__t4SecondTenant.token }), 'old co-tenant loses access');

  const created = expectAllowed(await createInvitation(owner, inviteUnit.id, nextTenant.email), 'new lease invitation');
  const accepted = expectAllowed(await acceptInvitation(nextTenant, created[0].token), 'new tenant accepts');
  assert.notEqual(accepted[0].tenancy_id, oldTenancy);
  const newRows = expectAllowed(await api(`tenant_members?tenancy_id=eq.${accepted[0].tenancy_id}&select=user_id`, { token: owner.token }), 'new tenancy has only next tenant');
  assert.deepEqual(newRows.map(row => row.user_id), [nextTenant.id]);
  expectDenied(await api(`tenancies?id=eq.${oldTenancy}&select=id`, { token: nextTenant.token }), 'new tenant cannot read old tenancy');
  const events = expectAllowed(await api(`audit_events?unit_id=eq.${inviteUnit.id}&select=action,metadata`, { token: owner.token }), 'invitation and lifecycle audit');
  for (const action of ['invitation.created', 'invitation.accepted', 'invitation.revoked', 'tenancy.ended', 'membership.revoked']) {
    assert.ok(events.some(event => event.action === action), `missing ${action}`);
  }
  const serialized = JSON.stringify(events);
  assert.ok(!serialized.includes(created[0].token));
  assert.ok(!serialized.includes(globalThis.__t4InviteToken));
});

test('T5 item grants are default-private across rental, search and attachment APIs', async () => {
  const renter = await signUp('T5 Renter');
  const secondRenter = await signUp('T5 Second Renter');
  const property = await createProperty(owner, 'T5 Privacy House');
  const unit = await createUnit(owner, property.id, 'T5 Garden Unit');
  const invitation = expectAllowed(await createInvitation(owner, unit.id, renter.email), 'T5 invitation');
  const accepted = expectAllowed(await acceptInvitation(renter, invitation[0].token), 'T5 acceptance')[0];
  const tenancyId = accepted.tenancy_id;
  globalThis.__t5 = { renter, secondRenter, property, unit, tenancyId, accepted };

  const itemRows = {};
  for (const [key, category, title, body] of [
    ['guide', 'check_in', 'Arrival guide', 'GATE CODE 1234 and arrival instructions'],
    ['warranty', 'warranty', 'Water heater warranty', 'WARRANTY SECRET BODY'],
    ['finance', 'financial', 'Owner mortgage', 'MORTGAGE PRIVATE BODY'],
    ['note', 'private_note', 'Owner only note', 'PRIVATE NOTE BODY'],
  ]) {
    itemRows[key] = expectAllowed(await api('profile_items?select=*', {
      token: owner.token, method: 'POST',
      body: { property_id: property.id, unit_id: unit.id, category, title, body },
      headers: { Prefer: 'return=representation' },
    }), `create ${key}`)[0];
  }

  const initial = oneRpcRow(expectAllowed(await api(`rpc/get_my_rental`, {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'default private rental'));
  assert.equal(initial.unit.id, unit.id);
  assert.deepEqual(initial.items, []);
  expectDenied(await api(`profile_items?unit_id=eq.${unit.id}&select=id,body`, { token: renter.token }), 'direct item select remains empty');
  const initialSearch = expectAllowed(await api('rpc/search_my_rental_items', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId, p_query: 'WARRANTY' },
  }), 'search denied results');
  assert.deepEqual(initialSearch, []);
  rpcError(await api('rpc/set_profile_item_grant', {
    token: owner.token, method: 'POST', body: { p_item_id: itemRows.finance.id, p_tenancy_id: tenancyId, p_enabled: true },
  }), /permanently private/, 'financial item cannot be shared');
  rpcError(await api('rpc/set_profile_item_grant', {
    token: owner.token, method: 'POST', body: { p_item_id: itemRows.note.id, p_tenancy_id: tenancyId, p_enabled: true },
  }), /permanently private/, 'private note cannot be shared');

  const granted = expectAllowed(await api('rpc/set_profile_item_grant', {
    token: owner.token, method: 'POST', body: { p_item_id: itemRows.guide.id, p_tenancy_id: tenancyId, p_enabled: true },
  }), 'grant arrival guide');
  assert.equal(oneRpcRow(granted).revoked_at, null);
  const rental = oneRpcRow(expectAllowed(await api('rpc/get_my_rental', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'rental after grant'));
  assert.deepEqual(rental.items.map(item => item.id), [itemRows.guide.id]);
  assert.equal(rental.items[0].body, itemRows.guide.body);
  assert.ok(!JSON.stringify(rental).includes('MORTGAGE PRIVATE BODY'));
  assert.ok(!JSON.stringify(rental).includes('PRIVATE NOTE BODY'));
  assert.ok(!JSON.stringify(rental).includes('WARRANTY SECRET BODY'));
  const direct = expectAllowed(await api(`profile_items?unit_id=eq.${unit.id}&select=id,body`, { token: renter.token }), 'direct granted item select');
  assert.deepEqual(direct.map(row => row.id), [itemRows.guide.id]);
  const search = expectAllowed(await api('rpc/search_my_rental_items', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId, p_query: 'GATE CODE' },
  }), 'search granted body');
  assert.equal(search.length, 1);
  assert.equal(search[0].id, itemRows.guide.id);

  const secondInvite = expectAllowed(await createInvitation(owner, unit.id, secondRenter.email, { p_tenancy_id: tenancyId }), 'co-tenant invitation');
  await acceptInvitation(secondRenter, secondInvite[0].token);
  const secondRental = expectAllowed(await api('rpc/get_my_rental', {
    token: secondRenter.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'co-tenant inherits tenancy-wide grant');
  assert.equal(oneRpcRow(secondRental).items.length, 1);

  const attachmentId = randomUUID();
  const path = `${unit.id}/${itemRows.guide.id}/${attachmentId}-guide.png`;
  const bytes = new TextEncoder().encode('arrival attachment bytes');
  const upload = await fetch(`${apiUrl}/storage/v1/object/property-files/${path}`, {
    method: 'POST', headers: { apikey: anonKey, Authorization: `Bearer ${owner.token}`, 'Content-Type': 'image/png' }, body: bytes,
  });
  assert.ok(upload.ok, `T5 owner attachment upload ${upload.status}`);
  const attachment = expectAllowed(await api('attachments?select=*', {
    token: owner.token, method: 'POST',
    body: {
      id: attachmentId, profile_item_id: itemRows.guide.id, property_id: property.id, unit_id: unit.id,
      storage_path: path, original_name: 'arrival.png', mime_type: 'image/png', size_bytes: bytes.length,
    },
    headers: { Prefer: 'return=representation' },
  }), 'T5 attachment metadata')[0];
  globalThis.__t5.attachment = attachment;
  globalThis.__t5.path = path;
  const readObject = user => fetch(`${apiUrl}/storage/v1/object/authenticated/property-files/${path}`, {
    headers: { apikey: anonKey, Authorization: `Bearer ${user.token}` },
  });
  assert.equal((await readObject(renter)).status, 200, 'granted tenant downloads object with JWT');
  const access = expectAllowed(await api('rpc/get_attachment_access', {
    token: renter.token, method: 'POST', body: { p_attachment_id: attachment.id },
  }), 'attachment access metadata')[0];
  assert.equal(access.storage_path, path);
  const coTenantAttachment = expectAllowed(await api(`attachments?id=eq.${attachment.id}&select=storage_path`, { token: secondRenter.token }), 'granted attachment metadata visible to co-tenant');
  assert.equal(coTenantAttachment[0]?.storage_path, path);

  expectAllowed(await api('rpc/set_profile_item_grant', {
    token: owner.token, method: 'POST', body: { p_item_id: itemRows.guide.id, p_tenancy_id: tenancyId, p_enabled: false },
  }), 'revoke guide');
  const afterRevoke = expectAllowed(await api('rpc/get_my_rental', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'rental after revoke');
  assert.deepEqual(oneRpcRow(afterRevoke).items, []);
  assert.deepEqual(expectAllowed(await api('rpc/search_my_rental_items', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId, p_query: 'GATE' },
  }), 'search after revoke'), []);
  expectDenied(await api(`attachments?id=eq.${attachment.id}&select=storage_path`, { token: renter.token }), 'attachment metadata hidden after revoke');
  const revokedRead = await readObject(renter);
  assert.ok([400, 401, 403, 404].includes(revokedRead.status), `object access revoked immediately: ${revokedRead.status}`);
  assert.deepEqual(expectAllowed(await api('rpc/get_attachment_access', {
    token: renter.token, method: 'POST', body: { p_attachment_id: attachment.id },
  }), 'attachment RPC returns no rows after revoke'), []);

  expectAllowed(await api('rpc/set_unit_profile_grants', {
    token: owner.token, method: 'POST', body: { p_unit_id: unit.id, p_tenancy_id: tenancyId, p_mode: 'recommended' },
  }), 'recommended grants');
  const recommended = oneRpcRow(expectAllowed(await api('rpc/get_my_rental', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'recommended rental'));
  assert.deepEqual(recommended.items.map(item => item.id), [itemRows.guide.id]);
  expectAllowed(await api('rpc/set_unit_profile_grants', {
    token: owner.token, method: 'POST', body: { p_unit_id: unit.id, p_tenancy_id: tenancyId, p_mode: 'all' },
  }), 'all before recommended exclusion check');
  expectAllowed(await api('rpc/set_unit_profile_grants', {
    token: owner.token, method: 'POST', body: { p_unit_id: unit.id, p_tenancy_id: tenancyId, p_mode: 'recommended' },
  }), 'recommended excludes previously shared non-recommended categories');
  assert.deepEqual(oneRpcRow(expectAllowed(await api('rpc/get_my_rental', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'recommended exclusion rental')).items.map(item => item.id), [itemRows.guide.id]);
  expectAllowed(await api('rpc/set_unit_profile_grants', {
    token: owner.token, method: 'POST', body: { p_unit_id: unit.id, p_tenancy_id: tenancyId, p_mode: 'all' },
  }), 'all safe grants');
  const allSafe = oneRpcRow(expectAllowed(await api('rpc/get_my_rental', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'all safe rental'));
  assert.deepEqual(allSafe.items.map(item => item.id).sort(), [itemRows.guide.id, itemRows.warranty.id].sort());
  expectAllowed(await api('rpc/set_unit_profile_grants', {
    token: owner.token, method: 'POST', body: { p_unit_id: unit.id, p_tenancy_id: tenancyId, p_mode: 'none' },
  }), 'none grants');
  assert.deepEqual(oneRpcRow(expectAllowed(await api('rpc/get_my_rental', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'none rental')).items, []);

  const audit = expectAllowed(await api(`audit_events?unit_id=eq.${unit.id}&select=action,entity_id,metadata`, { token: owner.token }), 'grant audit');
  assert.ok(audit.some(event => event.action === 'profile_item.granted'));
  assert.ok(audit.some(event => event.action === 'profile_item.grant_revoked'));
  assert.ok(audit.some(event => event.action === 'profile_item.access_denied'));
  const serialized = JSON.stringify(audit);
  assert.ok(!serialized.includes('GATE CODE'));
  assert.ok(!serialized.includes('MORTGAGE PRIVATE BODY'));
  assert.ok(!serialized.includes(itemRows.warranty.title), 'audit has no item title');
  assert.ok(!serialized.includes(globalThis.__t5.path), 'audit has no storage path');
  assert.ok(!serialized.includes('guide.txt') && !serialized.includes('guide.png'), 'audit has no original filename');
  assert.ok(!/token|access_token|signed.?url/i.test(serialized), 'audit metadata has no token or signed URL key');
  for (const event of audit.filter(row => row.action === 'profile_item.access_denied')) {
    assert.ok(event.metadata && typeof event.metadata === 'object');
    assert.deepEqual(Object.keys(event.metadata).sort(), ['attachment_id', 'item_id', 'reason'].filter(key => key in event.metadata).sort(), 'profile access denial metadata is minimal');
  }
  for (const event of audit.filter(row => row.action === 'profile_item.granted' || row.action === 'profile_item.grant_revoked')) {
    assert.match(event.entity_id, /^[0-9a-f-]{36}$/i, 'grant audit has grant id in entity_id');
    assert.deepEqual(Object.keys(event.metadata).sort(), ['category', 'member_id', 'tenancy_id'].filter(key => key in event.metadata).sort(), 'grant audit metadata has only category and scope');
  }

  rpcError(await api('rpc/set_profile_item_grant', {
    token: otherOwner.token, method: 'POST', body: { p_item_id: itemRows.guide.id, p_tenancy_id: tenancyId, p_enabled: true },
  }), /access denied/, 'outsider cannot set item grant');
  rpcError(await api('rpc/set_unit_profile_grants', {
    token: otherOwner.token, method: 'POST', body: { p_unit_id: unit.id, p_tenancy_id: tenancyId, p_mode: 'all' },
  }), /access denied/, 'outsider cannot bulk grant');
  rpcError(await api('rpc/set_profile_item_grant', {
    method: 'POST', body: { p_item_id: itemRows.guide.id, p_tenancy_id: tenancyId, p_enabled: true },
  }), /permission denied|not allowed|JWT/, 'anonymous cannot set item grant');
  assert.deepEqual(expectAllowed(await api('rpc/get_attachment_access', {
    token: renter.token, method: 'POST', body: { p_attachment_id: randomUUID() },
  }), 'unknown attachment does not disclose existence'), []);
  rpcError(await api('rpc/search_my_rental_items', {
    token: otherOwner.token, method: 'POST', body: { p_tenancy_id: tenancyId, p_query: 'GATE' },
  }), /active tenancy not found/, 'non-tenant cannot use rental search');
  const crossUnitObject = await fetch(`${apiUrl}/storage/v1/object/authenticated/property-files/${globalThis.__t5.path}`, {
    headers: { apikey: anonKey, Authorization: `Bearer ${otherOwner.token}` },
  });
  assert.ok([400, 401, 403, 404].includes(crossUnitObject.status), 'other landlord cannot download object by path');

  expectAllowed(await api('rpc/set_profile_item_grant', {
    token: owner.token, method: 'POST', body: { p_item_id: itemRows.guide.id, p_tenancy_id: tenancyId, p_enabled: true },
  }), 'restore guide for realtime positive control');
  const realtime = skipRealtime
    ? { status: 'SKIPPED', events: [] }
    : await subscribeUnit(renter, unit.id, { changes: true, realtimeTable: 'profile_items' });
  if (!skipRealtime) assert.equal(realtime.status, 'SUBSCRIBED', 'tenant profile item realtime subscribes');
  try {
    expectAllowed(await api(`profile_items?id=eq.${itemRows.warranty.id}`, {
      token: owner.token, method: 'PATCH', body: { body: 'UNSHARED REALTIME SECRET' }, headers: { Prefer: 'return=minimal' },
    }), 'update unshared warranty for realtime check');
    if (!skipRealtime) {
      await new Promise(resolve => setTimeout(resolve, 1800));
      assert.ok(!realtime.events.some(event => event.new?.id === itemRows.warranty.id || event.old?.id === itemRows.warranty.id), 'unshared item row never reaches tenant Realtime');
      assert.ok(!JSON.stringify(realtime.events).includes('UNSHARED REALTIME SECRET'));
      expectAllowed(await api(`profile_items?id=eq.${itemRows.guide.id}`, {
        token: owner.token, method: 'PATCH', body: { title: 'Arrival guide realtime' }, headers: { Prefer: 'return=minimal' },
      }), 'update granted guide for realtime check');
      const realtimeStarted = Date.now();
      while (!realtime.events.some(event => event.new?.id === itemRows.guide.id && event.new?.title === 'Arrival guide realtime') && Date.now() - realtimeStarted < 8000) {
        await new Promise(resolve => setTimeout(resolve, 150));
      }
      assert.ok(realtime.events.some(event => event.new?.id === itemRows.guide.id && event.new?.title === 'Arrival guide realtime'), 'granted item update reaches tenant Realtime');
    }
  } finally {
    await closeRealtime(realtime);
  }

  const archivedItem = expectAllowed(await api('profile_items?select=*', {
    token: owner.token, method: 'POST',
    body: { property_id: property.id, unit_id: unit.id, category: 'instructions', title: 'Archive visibility check', body: 'ARCHIVED SHARED BODY' },
    headers: { Prefer: 'return=representation' },
  }), 'create item for archive check')[0];
  expectAllowed(await api('rpc/set_profile_item_grant', {
    token: owner.token, method: 'POST', body: { p_item_id: archivedItem.id, p_tenancy_id: tenancyId, p_enabled: true },
  }), 'share item before archive');
  assert.ok(oneRpcRow(expectAllowed(await api('rpc/get_my_rental', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'rental before item archive')).items.some(item => item.id === archivedItem.id));
  expectAllowed(await api(`profile_items?id=eq.${archivedItem.id}`, {
    token: owner.token, method: 'PATCH', body: { archived_at: new Date().toISOString() }, headers: { Prefer: 'return=minimal' },
  }), 'archive shared item');
  assert.ok(!oneRpcRow(expectAllowed(await api('rpc/get_my_rental', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'rental after item archive')).items.some(item => item.id === archivedItem.id));
  assert.deepEqual(expectAllowed(await api('rpc/search_my_rental_items', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId, p_query: 'ARCHIVED SHARED' },
  }), 'archived item search'), []);
  assert.deepEqual(expectAllowed(await api(`profile_items?id=eq.${archivedItem.id}&select=id`, {
    token: renter.token,
  }), 'archived item direct SELECT'), []);

  expectAllowed(await api(`attachments?id=eq.${attachment.id}`, {
    token: owner.token, method: 'PATCH', body: { archived_at: new Date().toISOString() }, headers: { Prefer: 'return=minimal' },
  }), 'archive shared attachment');
  assert.deepEqual(expectAllowed(await api('rpc/get_attachment_access', {
    token: renter.token, method: 'POST', body: { p_attachment_id: attachment.id },
  }), 'archived attachment access RPC'), []);
  const archivedObject = await fetch(`${apiUrl}/storage/v1/object/authenticated/property-files/${globalThis.__t5.path}`, {
    headers: { apikey: anonKey, Authorization: `Bearer ${renter.token}` },
  });
  assert.ok([400, 401, 403, 404].includes(archivedObject.status), 'archived attachment object download denied');
});

test('T5 member-specific grants, other units and ended/new tenancies stay isolated', async () => {
  const { renter, secondRenter, property, unit, tenancyId } = globalThis.__t5;
  const otherUnit = await createUnit(owner, property.id, 'T5 Other Unit');
  const otherItem = expectAllowed(await api('profile_items?select=*', {
    token: owner.token, method: 'POST',
    body: { property_id: property.id, unit_id: otherUnit.id, category: 'instructions', title: 'Other unit guide', body: 'OTHER UNIT SECRET' },
    headers: { Prefer: 'return=representation' },
  }), 'other unit item')[0];
  const ownGuide = expectAllowed(await api(`profile_items?unit_id=eq.${unit.id}&category=eq.check_in&select=id`, { token: owner.token }), 'own guide')[0];
  const renterMember = expectAllowed(await api(`tenant_members?tenancy_id=eq.${tenancyId}&user_id=eq.${renter.id}&select=id`, { token: owner.token }), 'renter member')[0];

  rpcError(await api('rpc/set_profile_item_grant', {
    token: owner.token, method: 'POST', body: { p_item_id: otherItem.id, p_tenancy_id: tenancyId, p_enabled: true },
  }), /scope mismatch/, 'cross-unit grant rejected');
  rpcError(await api('rpc/set_profile_item_grant', {
    token: otherOwner.token, method: 'POST', body: { p_item_id: ownGuide.id, p_tenancy_id: tenancyId, p_enabled: true },
  }), /access denied/, 'other owner cannot grant');
  expectAllowed(await api('rpc/set_profile_item_grant', {
    token: owner.token, method: 'POST', body: { p_item_id: ownGuide.id, p_tenancy_id: tenancyId, p_enabled: true },
  }), 'establish tenancy-wide inheritance before member revoke conflict');
  rpcError(await api('rpc/set_profile_item_grant', {
    token: owner.token, method: 'POST',
    body: { p_item_id: ownGuide.id, p_tenancy_id: tenancyId, p_member_id: renterMember.id, p_enabled: false },
  }), /revoke tenancy-wide/, 'member override cannot silently revoke inherited access');
  assert.equal(oneRpcRow(expectAllowed(await api('rpc/get_my_rental', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'renter retains inherited access after rejected override revoke')).items.length, 1);
  expectAllowed(await api('rpc/set_profile_item_grant', {
    token: owner.token, method: 'POST',
    body: { p_item_id: ownGuide.id, p_tenancy_id: tenancyId, p_enabled: false },
  }), 'clear tenancy-wide grant before member-specific check');
  expectAllowed(await api('rpc/set_profile_item_grant', {
    token: owner.token, method: 'POST',
    body: { p_item_id: ownGuide.id, p_tenancy_id: tenancyId, p_member_id: renterMember.id, p_enabled: true },
  }), 'member-specific grant');
  assert.equal(oneRpcRow(expectAllowed(await api('rpc/get_my_rental', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'member grant renter')).items.length, 1);
  assert.equal(oneRpcRow(expectAllowed(await api('rpc/get_my_rental', {
    token: secondRenter.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'member grant not inherited by other member')).items.length, 0);
  expectDenied(await api(`profile_items?id=eq.${otherItem.id}&select=body`, { token: renter.token }), 'other unit item hidden');
  rpcError(await api('rpc/search_my_rental_items', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: randomUUID(), p_query: 'GATE' },
  }), /active tenancy not found/, 'random tenancy search denied');

  expectAllowed(await api(`tenancies?id=eq.${tenancyId}`, {
    token: owner.token, method: 'PATCH', body: { status: 'ended' }, headers: { Prefer: 'return=minimal' },
  }), 'end T5 tenancy');
  rpcError(await api('rpc/get_my_rental', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), /active tenancy not found/, 'ended rental denied');
  const endedObject = await fetch(`${apiUrl}/storage/v1/object/authenticated/property-files/${globalThis.__t5.path}`, {
    headers: { apikey: anonKey, Authorization: `Bearer ${renter.token}` },
  });
  assert.ok([400, 401, 403, 404].includes(endedObject.status), 'ended tenancy file access denied');

  const nextRenter = await signUp('T5 Next Renter');
  const invitation = expectAllowed(await createInvitation(owner, unit.id, nextRenter.email), 'new tenancy invitation');
  const accepted = expectAllowed(await acceptInvitation(nextRenter, invitation[0].token), 'new tenancy accepted')[0];
  assert.notEqual(accepted.tenancy_id, tenancyId);
  const nextRental = expectAllowed(await api('rpc/get_my_rental', {
    token: nextRenter.token, method: 'POST', body: { p_tenancy_id: accepted.tenancy_id },
  }), 'new tenancy rental');
  assert.deepEqual(oneRpcRow(nextRental).items, [], 'old grants are not inherited by replacement tenancy');
});

test('T6 messages are tenancy-scoped, idempotent, paginated and read-tracked', async () => {
  const landlord = owner;
  const renter = await signUp('T6 Message Renter');
  const coTenant = await signUp('T6 Message CoTenant');
  const outsider = await signUp('T6 Message Outsider');
  const property = await createProperty(landlord, 'T6 Message House');
  const unit = await createUnit(landlord, property.id, 'T6 Message Unit');
  const accepted = expectAllowed(await acceptInvitation(
    renter, expectAllowed(await createInvitation(landlord, unit.id, renter.email), 'T6 invite')[0].token,
  ), 'T6 acceptance')[0];
  const tenancyId = accepted.tenancy_id;
  globalThis.__t6 = { landlord, renter, coTenant, outsider, property, unit, tenancyId, accepted };

  const initialConversations = rpcJson(expectAllowed(await api('rpc/list_message_conversations', {
    token: renter.token, method: 'POST', body: {},
  }), 'empty conversations for tenant'));
  assert.equal(initialConversations.length, 1);
  assert.equal(initialConversations[0].last_message, null);
  assert.deepEqual(rpcJson(expectAllowed(await api('rpc/list_message_conversations', {
    token: outsider.token, method: 'POST', body: {},
  }), 'unrelated user conversation list')), []);
  assert.deepEqual(oneRpcRow(expectAllowed(await api('rpc/get_messages', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'empty message history')).messages, []);
  rpcError(await api('rpc/get_messages', {
    token: outsider.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), /access denied/, 'outsider cannot read messages');
  rpcError(await api('rpc/send_message', {
    token: outsider.token, method: 'POST',
    body: { p_tenancy_id: tenancyId, p_client_message_id: randomUUID(), p_body: 'OUTSIDER SECRET' },
  }), /access denied/, 'outsider cannot send');

  const clientId = randomUUID();
  const sent = oneRpcRow(expectAllowed(await api('rpc/send_message', {
    token: landlord.token, method: 'POST',
    body: { p_tenancy_id: tenancyId, p_client_message_id: clientId, p_body: 'Rent payment link is not part of MVP' },
  }), 'landlord sends message'));
  assert.equal(sent.duplicate, false);
  const replay = oneRpcRow(expectAllowed(await api('rpc/send_message', {
    token: landlord.token, method: 'POST',
    body: { p_tenancy_id: tenancyId, p_client_message_id: clientId, p_body: 'Rent payment link is not part of MVP' },
  }), 'same send retry'));
  assert.equal(replay.id, sent.id);
  assert.equal(replay.duplicate, true);
  const history = oneRpcRow(expectAllowed(await api('rpc/get_messages', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'tenant reads landlord message'));
  assert.equal(history.messages.length, 1);
  assert.equal(history.messages[0].body, 'Rent payment link is not part of MVP');
  assert.equal(history.messages[0].sender_id, landlord.id);
  assert.ok(!('storage_path' in (history.messages[0].attachment ?? {})));

  const delivered = oneRpcRow(expectAllowed(await api('rpc/mark_messages_delivered', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId, p_seq: sent.seq },
  }), 'tenant delivery watermark'));
  assert.equal(delivered.last_delivered_seq, sent.seq);
  assert.equal(delivered.last_read_seq, 0, 'delivery alone does not mark a message read');
  const landlordReceipts = oneRpcRow(expectAllowed(await api('rpc/get_messages', {
    token: landlord.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'landlord aggregate receipts'));
  const sentReceipt = landlordReceipts.messages.find(row => row.id === sent.id)?.receipt;
  assert.deepEqual(sentReceipt, { recipient_count: 1, delivered_count: 1, read_count: 0 });
  rpcError(await api('rpc/mark_messages_delivered', {
    token: outsider.token, method: 'POST', body: { p_tenancy_id: tenancyId, p_seq: sent.seq },
  }), /access denied/, 'outsider cannot set delivery watermarks');

  rpcError(await api('rpc/send_message', {
    token: landlord.token, method: 'POST',
    body: { p_tenancy_id: tenancyId, p_client_message_id: clientId, p_body: 'different' },
  }), /idempotency/, 'same client id cannot be reused for different text');

  const tenantReply = oneRpcRow(expectAllowed(await api('rpc/send_message', {
    token: renter.token, method: 'POST',
    body: { p_tenancy_id: tenancyId, p_client_message_id: randomUUID(), p_body: 'The boiler makes a small sound' },
  }), 'tenant replies'));
  const landlordHistory = oneRpcRow(expectAllowed(await api('rpc/get_messages', {
    token: landlord.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'landlord sees reply'));
  assert.equal(landlordHistory.messages.length, 2);
  const conversations = rpcJson(expectAllowed(await api('rpc/list_message_conversations', {
    token: renter.token, method: 'POST', body: {},
  }), 'tenant conversation list'));
  assert.equal(conversations.length, 1);
  assert.equal(conversations[0].unread_count, 1, 'own reply is not unread; landlord message is');
  assert.equal(conversations[0].last_message.body, 'The boiler makes a small sound');

  const read = oneRpcRow(expectAllowed(await api('rpc/mark_messages_read', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId, p_seq: tenantReply.seq },
  }), 'mark read through latest visible seq'));
  assert.equal(read.last_read_seq, tenantReply.seq);
  const readReceipts = oneRpcRow(expectAllowed(await api('rpc/get_messages', {
    token: landlord.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'landlord read receipts'));
  assert.deepEqual(readReceipts.messages.find(row => row.id === sent.id)?.receipt,
    { recipient_count: 1, delivered_count: 1, read_count: 1 });
  const afterRead = rpcJson(expectAllowed(await api('rpc/list_message_conversations', {
    token: renter.token, method: 'POST', body: {},
  }), 'conversation after read'));
  assert.equal(afterRead[0].unread_count, 0);
  expectDenied(await api('messages?select=body', { token: outsider.token }), 'messages table not directly readable by outsider');
  expectAllowed(await api('messages?select=id,body', { token: renter.token }), 'tenant direct realtime SELECT uses RLS');

  const secondInvite = expectAllowed(await createInvitation(landlord, unit.id, coTenant.email, {
    p_tenancy_id: tenancyId, p_role: 'co_tenant',
  }), 'co-tenant invitation');
  expectAllowed(await acceptInvitation(coTenant, secondInvite[0].token), 'co-tenant accepts');
  const coHistory = oneRpcRow(expectAllowed(await api('rpc/get_messages', {
    token: coTenant.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'late co-tenant history'));
  assert.deepEqual(coHistory.messages, [], 'messages before co-tenant joined are hidden');
  const coConversation = rpcJson(expectAllowed(await api('rpc/list_message_conversations', {
    token: coTenant.token, method: 'POST', body: {},
  }), 'late co-tenant conversation'));
  assert.equal(coConversation[0].last_message, null);

  const concurrentClientId = randomUUID();
  const concurrentBody = 'The access code works';
  const concurrent = await Promise.all([
    api('rpc/send_message', {
      token: landlord.token, method: 'POST',
      body: { p_tenancy_id: tenancyId, p_client_message_id: concurrentClientId, p_body: concurrentBody },
    }),
    api('rpc/send_message', {
      token: landlord.token, method: 'POST',
      body: { p_tenancy_id: tenancyId, p_client_message_id: concurrentClientId, p_body: concurrentBody },
    }),
  ]);
  const concurrentRows = concurrent.map(result => oneRpcRow(expectAllowed(result, 'concurrent idempotent send')));
  assert.equal(new Set(concurrentRows.map(row => row.id)).size, 1, 'concurrent retries create one message');
  assert.equal(concurrentRows.filter(row => row.duplicate).length, 1, 'exactly one concurrent request is duplicate');

  for (let index = 0; index < 5; index += 1) {
    expectAllowed(await api('rpc/send_message', {
      token: renter.token, method: 'POST',
      body: { p_tenancy_id: tenancyId, p_client_message_id: randomUUID(), p_body: `Pagination ${index}` },
    }), `pagination fixture ${index}`);
  }
  const newestPage = oneRpcRow(expectAllowed(await api('rpc/get_messages', {
    token: landlord.token, method: 'POST', body: { p_tenancy_id: tenancyId, p_limit: 3 },
  }), 'newest message page'));
  assert.equal(newestPage.messages.length, 3);
  assert.equal(newestPage.has_more, true);
  assert.deepEqual(newestPage.messages.map(row => row.body), ['Pagination 2', 'Pagination 3', 'Pagination 4']);
  const olderPage = oneRpcRow(expectAllowed(await api('rpc/get_messages', {
    token: landlord.token, method: 'POST',
    body: { p_tenancy_id: tenancyId, p_before_seq: newestPage.messages[0].seq, p_limit: 3 },
  }), 'older message page'));
  assert.equal(olderPage.messages.length, 3);
  assert.ok(olderPage.messages.every(row => row.seq < newestPage.messages[0].seq));
  assert.deepEqual(olderPage.messages.map(row => row.body), ['The access code works', 'Pagination 0', 'Pagination 1']);
  assert.equal(olderPage.has_more, true);
  const oldestPage = oneRpcRow(expectAllowed(await api('rpc/get_messages', {
    token: landlord.token, method: 'POST',
    body: { p_tenancy_id: tenancyId, p_before_seq: olderPage.messages[0].seq, p_limit: 100 },
  }), 'oldest message page'));
  assert.ok(oldestPage.messages.every(row => row.seq < olderPage.messages[0].seq));
  assert.equal(oldestPage.has_more, false);

  expectDenied(await api('messages', {
    token: landlord.token, method: 'POST',
    body: { tenancy_id: tenancyId, unit_id: unit.id, sender_id: landlord.id,
      client_message_id: randomUUID(), body: '', kind: 'system', event_code: 'tenancy.ended' },
  }), 'client cannot directly insert a forged system message');

  globalThis.__t6.messageIds = { sent: sent.id, reply: tenantReply.id };
});

test('T6 image messages use private sender-scoped storage and attachment authorization', async () => {
  const { landlord, renter, coTenant, outsider, tenancyId, unit } = globalThis.__t6;
  const otherProperty = await createProperty(owner, 'T6 Other Owner House');
  const otherUnit = await createUnit(owner, otherProperty.id, 'Other');
  const otherAccepted = expectAllowed(await acceptInvitation(
    outsider,
    expectAllowed(await createInvitation(owner, otherUnit.id, outsider.email), 'other tenancy invite')[0].token,
  ), 'other tenancy accepted')[0];
  const otherTenancyId = otherAccepted.tenancy_id;
  const path = `${tenancyId}/${renter.id}/${randomUUID()}-boiler.png`;
  const bytes = Uint8Array.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, ...Buffer.from(runId)]);
  const upload = (user, target = path) => fetch(`${apiUrl}/storage/v1/object/message-files/${target}`, {
    method: 'POST', headers: { apikey: anonKey, Authorization: `Bearer ${user.token}`, 'Content-Type': 'image/png' },
    body: new Blob([bytes], { type: 'image/png' }),
  });
  const landlordUpload = await upload(landlord);
  assert.ok([400, 403].includes(landlordUpload.status), 'landlord cannot write into another sender user folder');
  const outsiderUpload = await upload(outsider);
  assert.ok([400, 403].includes(outsiderUpload.status), 'outsider cannot write into tenant folder');
  const tenantUpload = await upload(renter);
  assert.ok(tenantUpload.ok, `tenant image upload: ${tenantUpload.status} ${await tenantUpload.text()}`);

  rpcError(await api('rpc/send_message', {
    token: renter.token, method: 'POST',
    body: { p_tenancy_id: otherTenancyId, p_client_message_id: randomUUID(), p_body: '',
      p_storage_path: path, p_mime_type: 'image/png', p_size_bytes: bytes.length },
  }), /access denied/, 'sender cannot attach image to a tenancy they do not belong to');

  const imageId = randomUUID();
  const sent = oneRpcRow(expectAllowed(await api('rpc/send_message', {
    token: renter.token, method: 'POST',
    body: { p_tenancy_id: tenancyId, p_client_message_id: imageId, p_body: '',
      p_storage_path: path, p_mime_type: 'image/png', p_size_bytes: bytes.length },
  }), 'tenant sends image'));
  assert.ok(sent.attachment?.id);
  assert.ok(!('storage_path' in sent.attachment));
  globalThis.__t6.image = { id: sent.attachment.id, path, messageId: sent.id };

  const access = oneRpcRow(expectAllowed(await api('rpc/get_message_attachment_access', {
    token: landlord.token, method: 'POST', body: { p_attachment_id: sent.attachment.id },
  }), 'landlord image access'));
  assert.equal(access.storage_path, path, 'authorized RPC returns path only to participant');
  assert.deepEqual(expectAllowed(await api('rpc/get_message_attachment_access', {
    token: outsider.token, method: 'POST', body: { p_attachment_id: sent.attachment.id },
  }), 'outsider attachment metadata'), []);
  const lateCoTenant = await signUp('T6 Later CoTenant');
  const lateInvite = expectAllowed(await createInvitation(landlord, unit.id, lateCoTenant.email, {
    p_tenancy_id: tenancyId, p_role: 'co_tenant',
  }), 'later co-tenant invitation');
  expectAllowed(await acceptInvitation(lateCoTenant, lateInvite[0].token), 'later co-tenant accepts');
  assert.ok(oneRpcRow(expectAllowed(await api('rpc/get_message_attachment_access', {
    token: coTenant.token, method: 'POST', body: { p_attachment_id: sent.attachment.id },
  }), 'existing co-tenant can access post-join image')));
  assert.deepEqual(expectAllowed(await api('rpc/get_message_attachment_access', {
    token: lateCoTenant.token, method: 'POST', body: { p_attachment_id: sent.attachment.id },
  }), 'later co-tenant cannot access pre-join image'), []);

  const objectUrl = `${apiUrl}/storage/v1/object/authenticated/message-files/${path}`;
  const download = user => fetch(objectUrl, { headers: { apikey: anonKey, Authorization: `Bearer ${user.token}` } });
  assert.equal((await download(renter)).status, 200, 'uploader downloads own image');
  assert.equal((await download(landlord)).status, 200, 'landlord downloads participant image with JWT');
  assert.ok([400, 401, 403, 404].includes((await download(outsider)).status), 'outsider image download denied');
  assert.equal((await download(coTenant)).status, 200, 'existing co-tenant downloads post-join image');
  assert.ok([400, 401, 403, 404].includes((await download(lateCoTenant)).status), 'later co-tenant pre-join image download denied');
  const publicObject = await fetch(`${apiUrl}/storage/v1/object/public/message-files/${path}`);
  assert.ok([400, 401, 403, 404].includes(publicObject.status), 'message image public URL denied');

  const replay = oneRpcRow(expectAllowed(await api('rpc/send_message', {
    token: renter.token, method: 'POST',
    body: { p_tenancy_id: tenancyId, p_client_message_id: imageId, p_body: '',
      p_storage_path: path, p_mime_type: 'image/png', p_size_bytes: bytes.length },
  }), 'image send retry'));
  assert.equal(replay.id, sent.id);
  assert.equal(replay.duplicate, true);

  const audit = expectAllowed(await api('audit_events?entity_id=eq.' + sent.id + '&select=action,metadata', {
    token: landlord.token,
  }), 'message audit');
  assert.equal(audit[0]?.action, 'message.sent');
  assert.deepEqual(audit[0]?.metadata, { tenancy_id: tenancyId, has_image: true });
});

test('T6 message Realtime delivers only to current authorized participants', async () => {
  const { landlord, renter, outsider, tenancyId } = globalThis.__t6;
  const options = { changes: true, realtimeTable: 'messages', realtimeFilter: `tenancy_id=eq.${tenancyId}`, channelName: `messages:${tenancyId}` };
  const ownerSub = await subscribeUnit(landlord, tenancyId, options);
  const tenantSub = await subscribeUnit(renter, tenancyId, options);
  try {
    assert.equal(ownerSub.status, 'SUBSCRIBED', `owner messages realtime: ${ownerSub.status}`);
    assert.equal(tenantSub.status, 'SUBSCRIBED', `tenant messages realtime: ${tenantSub.status}`);
    const denied = await subscribeUnit(outsider, tenancyId, options);
    assert.match(denied.status, /CHANNEL_ERROR|TIMED_OUT|CLOSED/, `outsider message realtime: ${denied.status}`);
    await closeRealtime(denied);
    await new Promise(resolve => setTimeout(resolve, 1000));
    const sent = oneRpcRow(expectAllowed(await api('rpc/send_message', {
      token: landlord.token, method: 'POST',
      body: { p_tenancy_id: tenancyId, p_client_message_id: randomUUID(), p_body: 'Realtime delivery check' },
    }), 'realtime fixture message'));
    await waitForEvent(ownerSub.events, 8000, event => event.new?.id === sent.id);
    await waitForEvent(tenantSub.events, 8000, event => event.new?.id === sent.id);
    for (const sub of [ownerSub, tenantSub]) {
      assert.ok(sub.events.some(event => event.new?.id === sent.id));
      assert.ok(sub.events.every(event => event.new?.tenancy_id === tenancyId));
    }
  } finally {
    await closeRealtime(ownerSub);
    await closeRealtime(tenantSub);
  }
});

test('T6 failed notification jobs do not remove or block messages', async () => {
  const { landlord, renter, tenancyId } = globalThis.__t6;
  const sent = oneRpcRow(expectAllowed(await api('rpc/send_message', {
    token: renter.token, method: 'POST',
    body: { p_tenancy_id: tenancyId, p_client_message_id: randomUUID(), p_body: 'Persist despite notification failure' },
  }), 'message with notification job'));
  expectDenied(await api('message_notification_jobs?select=id,recipient_id,status', { token: landlord.token }),
    'notification queue is not client readable');
  if (process.env.LOCAL_PSQL_CONTAINER) {
    execFileSync('docker', ['exec', '-i', process.env.LOCAL_PSQL_CONTAINER, 'psql', '-U', 'postgres', '-d', 'postgres', '-v', 'ON_ERROR_STOP=1', '-c',
      `update public.message_notification_jobs set status='failed', attempts=3, last_error_code='simulated_provider_timeout', next_attempt_at=now() where message_id='${sent.id}'::uuid;`],
    { stdio: 'ignore' });
    const failedJobs = execFileSync('docker', ['exec', '-i', process.env.LOCAL_PSQL_CONTAINER, 'psql', '-U', 'postgres', '-d', 'postgres', '-tAc',
      `select count(*) from public.message_notification_jobs where message_id='${sent.id}'::uuid and status='failed';`],
    { encoding: 'utf8' }).trim();
    assert.ok(Number(failedJobs) >= 1, 'at least one recipient job was marked failed');
    const jobColumns = execFileSync('docker', ['exec', '-i', process.env.LOCAL_PSQL_CONTAINER, 'psql', '-U', 'postgres', '-d', 'postgres', '-tAc',
      `select string_agg(column_name, ',') from information_schema.columns where table_schema='public' and table_name='message_notification_jobs';`],
    { encoding: 'utf8' });
    assert.ok(!/(body|storage_path|token|file_name)/.test(jobColumns), 'notification jobs contain no message body, path or token columns');
  }
  const history = oneRpcRow(expectAllowed(await api('rpc/get_messages', {
    token: landlord.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'history after simulated notification failure'));
  assert.ok(history.messages.some(row => row.id === sent.id && row.body === 'Persist despite notification failure'));
  const jobsAudit = expectAllowed(await api(`audit_events?entity_id=eq.${sent.id}&select=action,metadata`, {
    token: landlord.token,
  }), 'message audit after notification failure');
  assert.equal(JSON.stringify(jobsAudit).includes('Persist despite notification failure'), false);
});

test('T6 removal, ended tenancy and turnover cut off message history and sends', async () => {
  const { landlord, renter, coTenant, tenancyId, unit, image } = globalThis.__t6;
  const member = expectAllowed(await api(`tenant_members?tenancy_id=eq.${tenancyId}&user_id=eq.${coTenant.id}&select=id`, {
    token: landlord.token,
  }), 'co-tenant member id')[0];
  expectAllowed(await api(`tenant_members?id=eq.${member.id}`, {
    token: landlord.token, method: 'PATCH',
    body: { status: 'removed', removed_at: new Date().toISOString() }, headers: { Prefer: 'return=minimal' },
  }), 'remove co-tenant');
  rpcError(await api('rpc/get_messages', {
    token: coTenant.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), /access denied/, 'removed co-tenant loses history');
  rpcError(await api('rpc/send_message', {
    token: coTenant.token, method: 'POST',
    body: { p_tenancy_id: tenancyId, p_client_message_id: randomUUID(), p_body: 'after removal' },
  }), /access denied/, 'removed co-tenant cannot send');
  assert.deepEqual(expectAllowed(await api('rpc/get_message_attachment_access', {
    token: coTenant.token, method: 'POST', body: { p_attachment_id: image.id },
  }), 'removed member image access'), []);
  const ownerAfterRemoval = oneRpcRow(expectAllowed(await api('rpc/get_messages', {
    token: landlord.token, method: 'POST', body: { p_tenancy_id: tenancyId, p_limit: 100 },
  }), 'system removal event'));
  const removalEvent = ownerAfterRemoval.messages.find(row => row.kind === 'system' && row.event_code === 'member.removed');
  assert.ok(removalEvent, 'member.removed system event exists');
  assert.equal(removalEvent.body, '');

  expectAllowed(await api(`tenancies?id=eq.${tenancyId}`, {
    token: landlord.token, method: 'PATCH', body: { status: 'ended' }, headers: { Prefer: 'return=minimal' },
  }), 'end message tenancy');
  rpcError(await api('rpc/get_messages', {
    token: renter.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), /access denied/, 'ended resident loses history');
  const landlordHistory = oneRpcRow(expectAllowed(await api('rpc/get_messages', {
    token: landlord.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), 'landlord retains ended history'));
  assert.ok(landlordHistory.messages.some(message => message.id === image.messageId));
  const endedEvent = landlordHistory.messages.find(row => row.kind === 'system' && row.event_code === 'tenancy.ended');
  assert.ok(endedEvent, 'tenancy.ended system event exists');
  assert.equal(endedEvent.body, '');
  rpcError(await api('rpc/send_message', {
    token: landlord.token, method: 'POST',
    body: { p_tenancy_id: tenancyId, p_client_message_id: randomUUID(), p_body: 'after end' },
  }), /active tenancy/, 'landlord cannot send to ended tenancy');

  const nextRenter = await signUp('T6 Replacement Renter');
  const invitation = expectAllowed(await createInvitation(landlord, unit.id, nextRenter.email), 'turnover invite');
  const next = expectAllowed(await acceptInvitation(nextRenter, invitation[0].token), 'turnover accept')[0];
  assert.notEqual(next.tenancy_id, tenancyId);
  assert.deepEqual(oneRpcRow(expectAllowed(await api('rpc/get_messages', {
    token: nextRenter.token, method: 'POST', body: { p_tenancy_id: next.tenancy_id },
  }), 'new tenancy history')).messages ?? [], []);
  rpcError(await api('rpc/get_messages', {
    token: nextRenter.token, method: 'POST', body: { p_tenancy_id: tenancyId },
  }), /access denied/, 'replacement resident cannot read old tenancy');
  assert.deepEqual(expectAllowed(await api('rpc/get_message_attachment_access', {
    token: nextRenter.token, method: 'POST', body: { p_attachment_id: image.id },
  }), 'replacement resident old image access'), []);
});

async function uploadMaintenancePhoto(user, tenancyId, content = `maintenance-${runId}-${randomUUID()}`) {
  const path = `${tenancyId}/${user.id}/${randomUUID()}.png`;
  const bytes = Uint8Array.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, ...Buffer.from(content)]);
  const response = await fetch(`${apiUrl}/storage/v1/object/maintenance-files/${path}`, {
    method: 'POST',
    headers: { apikey: anonKey, Authorization: `Bearer ${user.token}`, 'Content-Type': 'image/png', 'x-upsert': 'false' },
    body: new Blob([bytes], { type: 'image/png' }),
  });
  assert.ok(response.ok, `maintenance photo upload: ${response.status} ${await response.text()}`);
  const readback = await fetch(`${apiUrl}/storage/v1/object/authenticated/maintenance-files/${path}`, {
    headers: { apikey: anonKey, Authorization: `Bearer ${user.token}` },
  });
  assert.equal(readback.status, 200);
  const storedBytes = Buffer.from(await readback.arrayBuffer());
  assert.equal(storedBytes.length, bytes.length, 'uploaded test byte count round-trips');
  return { storage_path: path, mime_type: 'image/png', size_bytes: storedBytes.length, kind: 'photo' };
}

async function submitMaintenance(user, tenancyId, clientRequestId, extra = {}) {
  return api('rpc/submit_maintenance_request', {
    token: user.token, method: 'POST',
    body: {
      p_tenancy_id: tenancyId,
      p_client_request_id: clientRequestId,
      p_category: 'plumbing',
      p_description: 'Kitchen sink is leaking under the cabinet',
      p_urgency: 'urgent',
      p_access_window: 'Weekdays after 5pm',
      p_attachments: [],
      ...extra,
    },
  });
}

async function addMaintenanceEvent(user, requestId, action, {
  body = '', expectedStatus = null, attachments = [], clientEventId = randomUUID(),
} = {}) {
  return api('rpc/add_maintenance_event', {
    token: user.token, method: 'POST',
    body: {
      p_request_id: requestId, p_client_event_id: clientEventId, p_action: action,
      p_body: body, p_expected_status: expectedStatus, p_attachments: attachments,
    },
  });
}

async function maintenanceDetail(user, requestId) {
  return oneRpcRow(expectAllowed(await api('rpc/get_maintenance_request', {
    token: user.token, method: 'POST', body: { p_request_id: requestId },
  }), 'maintenance detail'));
}

test('T7 isolated fixture, private upload and idempotent concurrent submission', async () => {
  const landlord = await signUp('Maintenance Landlord');
  const renter = await signUp('Maintenance Renter');
  const otherRenter = await signUp('Maintenance Outsider Renter');
  const property = await createProperty(landlord, 'T7 Maintenance House');
  const unit = await createUnit(landlord, property.id, 'T7 2B');
  const invitation = expectAllowed(await createInvitation(landlord, unit.id, renter.email), 'T7 invitation');
  const accepted = expectAllowed(await acceptInvitation(renter, invitation[0].token), 'T7 acceptance')[0];
  const otherProperty = await createProperty(otherOwner, 'T7 Other Owner House');
  const otherUnit = await createUnit(otherOwner, otherProperty.id, 'Other Unit');
  const otherInvitation = expectAllowed(await createInvitation(otherOwner, otherUnit.id, otherRenter.email), 'T7 other invitation');
  const otherAccepted = expectAllowed(await acceptInvitation(otherRenter, otherInvitation[0].token), 'T7 other acceptance')[0];
  globalThis.__t7 = {
    landlord, renter, otherRenter, property, unit, tenancyId: accepted.tenancy_id,
    otherProperty, otherUnit, otherTenancyId: otherAccepted.tenancy_id,
  };

  const firstPhoto = await uploadMaintenancePhoto(renter, accepted.tenancy_id, `first-${runId}-${randomUUID()}`);
  const secondPhoto = await uploadMaintenancePhoto(renter, accepted.tenancy_id, `second-longer-content-${runId}-${randomUUID()}`);
  const retryBytes = new Uint8Array(secondPhoto.size_bytes);
  retryBytes.set([0x89, 0x50, 0x4e, 0x47]);
  const pendingRetry = await fetch(`${apiUrl}/storage/v1/object/maintenance-files/${secondPhoto.storage_path}`, {
    method: 'POST', headers: { apikey: anonKey, Authorization: `Bearer ${renter.token}`, 'Content-Type': 'image/png', 'x-upsert': 'true' },
    body: new Blob([retryBytes], { type: 'image/png' }),
  });
  assert.ok(pendingRetry.ok, 'pending upload can be safely retried after a lost response');
  const clientRequestId = randomUUID();
  const payload = {
    p_category: 'water_leak', p_description: 'Active leak below the kitchen sink, towel is wet',
    p_urgency: 'urgent', p_access_window: 'Tomorrow 9am-12pm',
    p_attachments: [firstPhoto, secondPhoto],
  };
  const concurrent = await Promise.all([
    submitMaintenance(renter, accepted.tenancy_id, clientRequestId, payload),
    submitMaintenance(renter, accepted.tenancy_id, clientRequestId, payload),
  ]);
  const rows = concurrent.map(result => oneRpcRow(expectAllowed(result, 'concurrent maintenance submit')));
  assert.equal(new Set(rows.map(row => row.id)).size, 1, 'concurrent create returns one request');
  assert.equal(rows.filter(row => row.duplicate).length, 1, 'one concurrent create is duplicate');
  const requestId = rows[0].id;
  const replay = oneRpcRow(expectAllowed(await submitMaintenance(renter, accepted.tenancy_id, clientRequestId, payload), 'replay create'));
  assert.equal(replay.id, requestId);
  assert.equal(replay.duplicate, true);
  rpcError(await submitMaintenance(renter, accepted.tenancy_id, clientRequestId, { ...payload, p_description: 'Different description' }),
    /idempotency/, 'same create key cannot change description');

  const detail = await maintenanceDetail(renter, requestId);
  assert.equal(detail.status, 'submitted');
  assert.equal(detail.reference, rows[0].reference);
  assert.match(detail.reference, /^MR-\d{6,}$/);
  assert.equal(detail.events.length, 1);
  assert.equal(detail.events[0].event_type, 'submitted');
  assert.equal(detail.events[0].actor_id, renter.id);
  assert.equal(detail.events[0].attachments.length, 2);
  assert.ok(detail.events[0].attachments.every(row => row.storage_path === undefined), 'detail never exposes storage path');
  assert.equal(new Set(detail.events[0].attachments.map(row => row.id)).size, 2);

  const landlordList = rpcJson(expectAllowed(await api('rpc/list_maintenance_requests', {
    token: landlord.token, method: 'POST', body: {},
  }), 'landlord maintenance list'));
  assert.ok(landlordList.some(row => row.id === requestId && row.photo_count === 2));
  const renterList = rpcJson(expectAllowed(await api('rpc/list_maintenance_requests', {
    token: renter.token, method: 'POST', body: { p_unit_id: unit.id },
  }), 'renter maintenance list'));
  assert.equal(renterList.find(row => row.id === requestId)?.reference, detail.reference);
  assert.deepEqual(rpcJson(expectAllowed(await api('rpc/list_maintenance_requests', {
    token: renter.token, method: 'POST', body: { p_unit_id: otherUnit.id },
  }), 'unit-filtered list cannot cross unit')), []);
  assert.deepEqual(rpcJson(expectAllowed(await api('rpc/list_maintenance_requests', {
    token: otherRenter.token, method: 'POST', body: {},
  }), 'other tenant list')), []);
  assert.equal(await maintenanceDetail(otherRenter, requestId), null, 'other tenant cannot read detail');
  assert.equal(await maintenanceDetail(otherOwner, requestId), null, 'other owner cannot read detail');
  assert.equal(await maintenanceDetail(outsider, requestId), null, 'outsider cannot read detail');
  expectDenied(await api(`maintenance_requests?id=eq.${requestId}&select=*`, { token: renter.token }), 'request table direct read denied');
  expectDenied(await api('maintenance_events?select=*', { token: landlord.token }), 'event table direct read denied');
  expectDenied(await api('maintenance_attachments?select=*', { token: landlord.token }), 'attachment table direct read denied');
  rpcError(await api('maintenance_requests', {
    token: renter.token, method: 'POST', body: { tenancy_id: accepted.tenancy_id, unit_id: unit.id },
  }), /permission denied|not authorized|row-level security/, 'direct request insert denied');

  const publicRead = await fetch(`${apiUrl}/storage/v1/object/public/maintenance-files/${firstPhoto.storage_path}`);
  assert.ok([400, 401, 403, 404].includes(publicRead.status), 'public maintenance object denied');
  for (const user of [renter, landlord]) {
    const response = await fetch(`${apiUrl}/storage/v1/object/authenticated/maintenance-files/${firstPhoto.storage_path}`, {
      headers: { apikey: anonKey, Authorization: `Bearer ${user.token}` },
    });
    assert.equal(response.status, 200, `${user === renter ? 'renter' : 'landlord'} reads scoped photo`);
    const attachmentId = detail.events[0].attachments.find(row => row.size_bytes === firstPhoto.size_bytes
      && row.mime_type === firstPhoto.mime_type && row.kind === firstPhoto.kind).id;
    const access = expectAllowed(await api('rpc/get_maintenance_attachment_access', {
      token: user.token, method: 'POST', body: { p_attachment_id: attachmentId },
    }), 'attachment access');
    assert.equal(access[0]?.storage_path, firstPhoto.storage_path);
  }
  assert.deepEqual(expectAllowed(await api('rpc/get_maintenance_attachment_access', {
    token: otherRenter.token, method: 'POST', body: { p_attachment_id: detail.events[0].attachments[0].id },
  }), 'other tenant attachment metadata'), []);
  const otherRead = await fetch(`${apiUrl}/storage/v1/object/authenticated/maintenance-files/${firstPhoto.storage_path}`, {
    headers: { apikey: anonKey, Authorization: `Bearer ${otherRenter.token}` },
  });
  assert.ok([400, 401, 403, 404].includes(otherRead.status), 'other tenant cannot download photo');
  const stolenUpload = await fetch(`${apiUrl}/storage/v1/object/maintenance-files/${accepted.tenancy_id}/${renter.id}/${randomUUID()}.png`, {
    method: 'POST', headers: { apikey: anonKey, Authorization: `Bearer ${otherRenter.token}`, 'Content-Type': 'image/png' },
    body: new Blob([Uint8Array.from([137, 80, 78, 71])], { type: 'image/png' }),
  });
  assert.ok([400, 403].includes(stolenUpload.status), 'cannot upload into another user/tenancy path');

  const retryUpload = await fetch(`${apiUrl}/storage/v1/object/maintenance-files/${firstPhoto.storage_path}`, {
    method: 'POST', headers: { apikey: anonKey, Authorization: `Bearer ${renter.token}`, 'Content-Type': 'image/png', 'x-upsert': 'true' },
    body: new Blob([Uint8Array.from([0x89, 0x50, 0x4e, 0x47, ...Buffer.from('retry-before-attach')])], { type: 'image/png' }),
  });
  assert.ok([400, 403].includes(retryUpload.status), 'attached photo cannot be overwritten');

  globalThis.__t7.requestId = requestId;
  globalThis.__t7.photos = [firstPhoto, secondPhoto];
  globalThis.__t7.attachmentIds = detail.events[0].attachments.map(row => row.id);
});

test('T7 role, state, reason and optimistic-version guards reject invalid transitions', async () => {
  const { landlord, renter, requestId } = globalThis.__t7;
  rpcError(await addMaintenanceEvent(renter, requestId, 'acknowledge', { expectedStatus: 'submitted' }),
    /only the landlord/, 'tenant cannot acknowledge');
  rpcError(await addMaintenanceEvent(landlord, requestId, 'reopen', { body: 'not allowed', expectedStatus: 'submitted' }),
    /only the resident/, 'landlord cannot reopen');
  rpcError(await addMaintenanceEvent(landlord, requestId, 'resolve', { body: 'done', expectedStatus: 'submitted' }),
    /only in-progress/, 'cannot resolve submitted request');
  rpcError(await addMaintenanceEvent(landlord, requestId, 'close', { expectedStatus: 'submitted' }),
    /only resolved/, 'cannot close submitted request');
  rpcError(await addMaintenanceEvent(renter, requestId, 'reopen', { body: 'still leaking', expectedStatus: 'submitted' }),
    /only resolved or closed/, 'cannot reopen active request');
  rpcError(await addMaintenanceEvent(landlord, requestId, 'acknowledge', { expectedStatus: 'resolved' }),
    /status changed|only submitted/, 'stale expected status rejected');
  rpcError(await addMaintenanceEvent(landlord, requestId, 'acknowledge', { expectedStatus: null }),
    /expected status|status changed/, 'status action requires expected version');
  // Missing expected status is rejected; the correct version then succeeds.
  const acknowledged = oneRpcRow(expectAllowed(await addMaintenanceEvent(landlord, requestId, 'acknowledge', {
    expectedStatus: 'submitted',
  }), 'landlord acknowledges'));
  assert.equal(acknowledged.status, 'in_progress');
  rpcError(await addMaintenanceEvent(landlord, requestId, 'resolve', { body: '', expectedStatus: 'in_progress' }),
    /resolution note/, 'resolution note required');
  rpcError(await addMaintenanceEvent(renter, requestId, 'reopen', { body: 'short', expectedStatus: 'in_progress' }),
    /only resolved or closed/, 'reopen reason checked after state eligibility');

  const before = await maintenanceDetail(renter, requestId);
  const eventCount = before.events.length;
  const clientEventId = randomUUID();
  const commentBody = 'Tenant can provide access after 6pm';
  const [first, second] = await Promise.all([
    addMaintenanceEvent(renter, requestId, 'comment', { body: commentBody, clientEventId }),
    addMaintenanceEvent(renter, requestId, 'comment', { body: commentBody, clientEventId }),
  ]);
  const comments = [first, second].map(result => oneRpcRow(expectAllowed(result, 'concurrent comment retries')));
  assert.equal(new Set(comments.map(row => row.id)).size, 1, 'concurrent event retries create one event');
  const replay = oneRpcRow(expectAllowed(await addMaintenanceEvent(renter, requestId, 'comment', {
    body: commentBody, clientEventId,
  }), 'comment replay'));
  assert.equal(replay.id, comments[0].id);
  assert.equal(replay.duplicate, true);
  rpcError(await addMaintenanceEvent(renter, requestId, 'comment', { body: 'different', clientEventId }),
    /idempotency/, 'event key cannot be reused with different body');
  const after = await maintenanceDetail(renter, requestId);
  assert.equal(after.events.length, eventCount + 1);
  const comment = after.events.find(row => row.id === comments[0].id);
  assert.equal(comment.actor_id, renter.id);
  assert.equal(comment.body, commentBody);
  assert.equal(comment.from_status, null);
  assert.equal(comment.to_status, null);
  assert.ok(after.events.every(row => row.created_at && row.actor_id));

  expectDenied(await api(`maintenance_events?id=eq.${comment.id}`, {
    token: landlord.token, method: 'PATCH', body: { body: 'forged' }, headers: { Prefer: 'return=minimal' },
  }), 'event update denied');
  expectDenied(await api(`maintenance_events?id=eq.${comment.id}`, {
    token: landlord.token, method: 'DELETE', headers: { Prefer: 'return=minimal' },
  }), 'event delete denied');
});

test('T7 complete resolution, both reopen paths, completion media and minimal audit', async () => {
  const { landlord, renter, requestId, tenancyId } = globalThis.__t7;

  async function status(user, action, expectedStatus, body = '', attachments = []) {
    const result = oneRpcRow(expectAllowed(await addMaintenanceEvent(user, requestId, action, {
      expectedStatus, body, attachments,
    }), `${action} from ${expectedStatus}`));
    return result.status;
  }

  await status(landlord, 'resolve', 'in_progress', 'Tightened the trap and replaced the supply line');
  let detail = await maintenanceDetail(renter, requestId);
  assert.equal(detail.status, 'resolved');
  rpcError(await addMaintenanceEvent(renter, requestId, 'reopen', {
    body: 'x', expectedStatus: 'resolved',
  }), /reopen reason/, 'resolved reopen needs five-character reason');
  await status(renter, 'reopen', 'resolved', 'The leak started again after the repair');
  detail = await maintenanceDetail(renter, requestId);
  assert.equal(detail.status, 'reopened');
  assert.equal(detail.events.at(-1).event_type, 'reopen');
  assert.equal(detail.events.at(-1).from_status, 'resolved');
  assert.equal(detail.events.at(-1).to_status, 'reopened');
  await status(landlord, 'acknowledge', 'reopened');
  const completionPhoto = await uploadMaintenancePhoto(landlord, tenancyId, 'completed-repair-photo');
  completionPhoto.kind = 'completion';
  await status(landlord, 'resolve', 'in_progress', 'Replaced the faulty valve; no moisture observed', [completionPhoto]);
  await status(landlord, 'close', 'resolved');
  await status(renter, 'reopen', 'closed', 'The cabinet floor is wet again');
  await status(landlord, 'acknowledge', 'reopened');
  await status(landlord, 'resolve', 'in_progress', 'Replaced the entire drain assembly and tested for leaks');
  await status(landlord, 'close', 'resolved');

  detail = await maintenanceDetail(renter, requestId);
  assert.equal(detail.status, 'closed');
  const transitions = detail.events.filter(row => row.event_type !== 'comment' && row.event_type !== 'submitted');
  assert.deepEqual(transitions.map(row => `${row.from_status}>${row.to_status}`), [
    'submitted>in_progress', 'in_progress>resolved', 'resolved>reopened',
    'reopened>in_progress', 'in_progress>resolved', 'resolved>closed',
    'closed>reopened', 'reopened>in_progress', 'in_progress>resolved', 'resolved>closed',
  ]);
  assert.ok(detail.events.every((event, index, all) => index === 0 || new Date(event.created_at) >= new Date(all[index - 1].created_at)),
    'timeline is chronologically ordered');
  const completionEvent = detail.events.find(row => row.body.includes('Replaced the faulty valve'));
  assert.equal(completionEvent.attachments[0].kind, 'completion');
  assert.equal(completionEvent.attachments[0].mime_type, 'image/png');

  const audit = expectAllowed(await api(`audit_events?entity_id=eq.${requestId}&select=action,metadata`, {
    token: landlord.token,
  }), 'maintenance audit');
  assert.ok(audit.some(row => row.action === 'maintenance.submitted'));
  assert.ok(audit.some(row => row.action === 'maintenance.status_changed'));
  assert.ok(audit.some(row => row.action === 'maintenance.commented'));
  const serialized = JSON.stringify(audit);
  for (const sensitive of ['Active leak below', 'leak started again', 'access after 6pm', completionPhoto.storage_path]) {
    assert.equal(serialized.includes(sensitive), false, `audit excludes ${sensitive}`);
  }
  for (const row of audit) {
    assert.ok(!/token|signature|signed.?url|storage_path|description|body/i.test(JSON.stringify(row.metadata)),
      'maintenance audit metadata stays minimal');
  }

  // An already attached object cannot be claimed by a second request/event.
  rpcError(await submitMaintenance(renter, tenancyId, randomUUID(), {
    p_attachments: [globalThis.__t7.photos[0]],
  }), /already attached|not found in submitter scope/, 'reusing an attached object is rejected');
  rpcError(await submitMaintenance(renter, tenancyId, randomUUID(), { p_category: 'not_a_category' }),
    /invalid maintenance category/, 'unknown category rejected');
  rpcError(await submitMaintenance(renter, tenancyId, randomUUID(), { p_urgency: 'critical' }),
    /invalid maintenance urgency/, 'unknown urgency rejected');
  rpcError(await submitMaintenance(renter, tenancyId, randomUUID(), { p_description: '   ' }),
    /invalid maintenance description/, 'blank description rejected');
  const otherScopePhoto = await uploadMaintenancePhoto(globalThis.__t7.otherRenter, globalThis.__t7.otherTenancyId, 'cross-tenancy-photo');
  rpcError(await submitMaintenance(renter, tenancyId, randomUUID(), { p_attachments: [otherScopePhoto] }),
    /not found in submitter scope|maintenance attachment/, 'another tenancy upload cannot be attached');
  const metadataPhoto = await uploadMaintenancePhoto(renter, tenancyId, 'storage-metadata-check');
  rpcError(await submitMaintenance(renter, tenancyId, randomUUID(), {
    p_attachments: [{ ...metadataPhoto, size_bytes: metadataPhoto.size_bytes + 1 }],
  }), /metadata does not match/, 'declared attachment size must match Storage');
  globalThis.__t7.completionAttachmentId = completionEvent.attachments[0].id;
});

test('T7 ended tenancy and replacement resident do not inherit requests, comments or files', async () => {
  const {
    landlord, renter, unit, tenancyId, requestId, otherRenter, otherTenancyId,
    attachmentIds, completionAttachmentId,
  } = globalThis.__t7;
  const oldDetail = await maintenanceDetail(landlord, requestId);
  assert.equal(oldDetail.status, 'closed');
  assert.equal(oldDetail.can_write, true);

  expectAllowed(await api(`tenancies?id=eq.${tenancyId}`, {
    token: landlord.token, method: 'PATCH', body: { status: 'ended' }, headers: { Prefer: 'return=minimal' },
  }), 'end T7 tenancy');
  assert.equal(await maintenanceDetail(renter, requestId), null, 'ended resident loses old request detail');
  assert.deepEqual(rpcJson(expectAllowed(await api('rpc/list_maintenance_requests', {
    token: renter.token, method: 'POST', body: {},
  }), 'ended resident list')), []);
  assert.deepEqual(expectAllowed(await api('rpc/get_maintenance_attachment_access', {
    token: renter.token, method: 'POST', body: { p_attachment_id: attachmentIds[0] },
  }), 'ended resident photo access'), []);
  const revokedRead = await fetch(`${apiUrl}/storage/v1/object/authenticated/maintenance-files/${globalThis.__t7.photos[0].storage_path}`, {
    headers: { apikey: anonKey, Authorization: `Bearer ${renter.token}` },
  });
  assert.ok([400, 401, 403, 404].includes(revokedRead.status), 'ended resident cannot download old photo');
  rpcError(await addMaintenanceEvent(landlord, requestId, 'comment', { body: 'after end' }),
    /active maintenance tenancy/, 'landlord cannot append after tenancy end');
  const landlordRetained = await maintenanceDetail(landlord, requestId);
  assert.equal(landlordRetained.id, requestId);
  assert.equal(landlordRetained.can_write, false, landlordRetained);
  assert.equal(landlordRetained.events.length, oldDetail.events.length, 'landlord retains immutable history');
  assert.equal((await maintenanceDetail(landlord, requestId)).events.at(-1).attachments.length >= 0, true);

  const removalUnit = await createUnit(landlord, globalThis.__t7.property.id, 'T7 Removal Separate Unit');
  const removedRenter = await signUp('Maintenance Removed Renter');
  const removalInvitation = expectAllowed(await createInvitation(landlord, removalUnit.id, removedRenter.email), 'removed member invitation');
  const removalAccepted = expectAllowed(await acceptInvitation(removedRenter, removalInvitation[0].token), 'removed member acceptance')[0];
  const removalPhoto = await uploadMaintenancePhoto(removedRenter, removalAccepted.tenancy_id, 'before-individual-removal');
  const removalRequest = oneRpcRow(expectAllowed(await submitMaintenance(removedRenter, removalAccepted.tenancy_id, randomUUID(), {
    p_description: 'Request before individual removal', p_attachments: [removalPhoto],
  }), 'removed member submits before removal'));
  const removalDetail = await maintenanceDetail(removedRenter, removalRequest.id);
  const removalAttachmentId = removalDetail.events[0].attachments[0].id;
  const individualRemovalMember = expectAllowed(await api(`tenant_members?tenancy_id=eq.${removalAccepted.tenancy_id}&user_id=eq.${removedRenter.id}&select=id`, {
    token: landlord.token,
  }), 'individual removal member row')[0];
  expectAllowed(await api(`tenant_members?id=eq.${individualRemovalMember.id}`, {
    token: landlord.token, method: 'PATCH', body: { status: 'removed', removed_at: new Date().toISOString() }, headers: { Prefer: 'return=minimal' },
  }), 'remove individual resident without ending tenancy');
  assert.equal(await maintenanceDetail(removedRenter, removalRequest.id), null, 'individually removed resident loses request detail');
  assert.deepEqual(expectAllowed(await api('rpc/get_maintenance_attachment_access', {
    token: removedRenter.token, method: 'POST', body: { p_attachment_id: removalAttachmentId },
  }), 'removed resident loses own request photo access'), []);

  const replacement = await signUp('Maintenance Replacement Renter');
  const invitation = expectAllowed(await createInvitation(landlord, unit.id, replacement.email), 'T7 replacement invitation');
  const accepted = expectAllowed(await acceptInvitation(replacement, invitation[0].token), 'T7 replacement acceptance')[0];
  assert.notEqual(accepted.tenancy_id, tenancyId);
  assert.deepEqual(rpcJson(expectAllowed(await api('rpc/list_maintenance_requests', {
    token: replacement.token, method: 'POST', body: {},
  }), 'replacement starts with empty maintenance list')), []);
  assert.equal(await maintenanceDetail(replacement, requestId), null, 'replacement cannot read old request');
  assert.deepEqual(expectAllowed(await api('rpc/get_maintenance_attachment_access', {
    token: replacement.token, method: 'POST', body: { p_attachment_id: attachmentIds[0] },
  }), 'replacement old photo access'), []);
  assert.deepEqual(expectAllowed(await api('rpc/get_maintenance_attachment_access', {
    token: replacement.token, method: 'POST', body: { p_attachment_id: completionAttachmentId },
  }), 'replacement old completion photo access'), []);
  rpcError(await addMaintenanceEvent(replacement, requestId, 'comment', { body: 'cross-tenancy comment' }),
    /access denied|active maintenance/, 'replacement cannot comment on old request');

  const newRequest = oneRpcRow(expectAllowed(await submitMaintenance(replacement, accepted.tenancy_id, randomUUID(), {
    p_description: 'New tenancy separate repair',
  }), 'replacement submits new request'));
  assert.notEqual(newRequest.id, requestId);
  const replacementList = rpcJson(expectAllowed(await api('rpc/list_maintenance_requests', {
    token: replacement.token, method: 'POST', body: {},
  }), 'replacement only new request'));
  assert.deepEqual(replacementList.map(row => row.id), [newRequest.id]);
  assert.equal(await maintenanceDetail(otherRenter, requestId), null, 'unrelated tenancy remains isolated');
  const replacementDetail = await maintenanceDetail(replacement, newRequest.id);
  assert.equal(replacementDetail.events[0]?.body, 'New tenancy separate repair', JSON.stringify(replacementDetail));
  globalThis.__t7.replacement = replacement;
  globalThis.__t7.replacementTenancyId = accepted.tenancy_id;
});

test('T8 translation source resolver rechecks message and maintenance authorization', async () => {
  const t7 = globalThis.__t7;
  assert.ok(t7?.requestId, 'T8 runs after the T7 fixture');
  const oldDetail = await maintenanceDetail(t7.landlord, t7.requestId);
  const submittedEvent = oldDetail.events.find(event => event.event_type === 'submitted');
  assert.ok(submittedEvent?.body);

  const sourceBody = { p_kind: 'maintenance_event', p_resource_id: submittedEvent.id, p_field: 'body' };
  const landlordSource = expectAllowed(await api('rpc/get_translation_source', {
    token: t7.landlord.token, method: 'POST', body: sourceBody,
  }), 'landlord reads old maintenance source');
  assert.equal(landlordSource[0]?.source_text, submittedEvent.body);
  for (const user of [t7.renter, t7.replacement, t7.otherRenter, otherOwner, outsider]) {
    assert.deepEqual(expectAllowed(await api('rpc/get_translation_source', {
      token: user.token, method: 'POST', body: sourceBody,
    }), 'inaccessible maintenance source returns zero rows'), []);
  }
  const requestSourceBody = {
    p_kind: 'maintenance_request', p_resource_id: t7.requestId, p_field: 'description',
  };
  const landlordRequestSource = expectAllowed(await api('rpc/get_translation_source', {
    token: t7.landlord.token, method: 'POST', body: requestSourceBody,
  }), 'landlord reads request description source');
  assert.equal(landlordRequestSource[0]?.source_text, oldDetail.description);
  for (const user of [t7.renter, t7.replacement, t7.otherRenter, otherOwner, outsider]) {
    assert.deepEqual(expectAllowed(await api('rpc/get_translation_source', {
      token: user.token, method: 'POST', body: requestSourceBody,
    }), 'inaccessible request description returns zero rows'), []);
  }

  const replacementMessageBody = 'Replacement tenancy private translation source';
  const replacementMessage = oneRpcRow(expectAllowed(await api('rpc/send_message', {
    token: t7.replacement.token, method: 'POST',
    body: {
      p_tenancy_id: t7.replacementTenancyId, p_client_message_id: randomUUID(),
      p_body: replacementMessageBody,
    },
  }), 'replacement sends private message'));
  const messageBody = { p_kind: 'message', p_resource_id: replacementMessage.id, p_field: 'body' };
  const landlordMessage = expectAllowed(await api('rpc/get_translation_source', {
    token: t7.landlord.token, method: 'POST', body: messageBody,
  }), 'current landlord reads replacement message source');
  assert.equal(landlordMessage[0]?.source_text, replacementMessageBody);
  for (const user of [t7.renter, t7.otherRenter, otherOwner, outsider]) {
    assert.deepEqual(expectAllowed(await api('rpc/get_translation_source', {
      token: user.token, method: 'POST', body: messageBody,
    }), 'outsider message source returns zero rows'), []);
  }
  rpcError(await api('rpc/get_translation_source', {
    token: t7.landlord.token, method: 'POST',
    body: { p_kind: 'arbitrary_table', p_resource_id: replacementMessage.id, p_field: 'body' },
  }), /unsupported translation source/, 'arbitrary table resolution is not available');
  rpcError(await api('rpc/get_translation_source', {
    token: t7.landlord.token, method: 'POST',
    body: { p_kind: 'maintenance_request', p_resource_id: t7.requestId, p_field: 'body' },
  }), /unsupported translation source/, 'request description cannot be read through wrong field');
  expectDenied(await api('rpc/get_translation_source', {
    method: 'POST', body: messageBody,
  }), 'anonymous source resolution denied');
  expectDenied(await api('translation_cache?select=translated_text', { token: t7.landlord.token }), 'cache table not client-readable');
  expectDenied(await api('translation_cache?select=translated_text'), 'anonymous cache read denied');
  if (process.env.LOCAL_PSQL_CONTAINER) {
    const cacheColumns = execFileSync('docker', ['exec', '-i', process.env.LOCAL_PSQL_CONTAINER, 'psql', '-U', 'postgres', '-d', 'postgres', '-tAc',
      `select string_agg(column_name, ',') from information_schema.columns where table_schema='public' and table_name='translation_cache';`],
    { encoding: 'utf8' }).trim();
    assert.ok(cacheColumns.includes('source_hash') && cacheColumns.includes('translated_text'), 'cache hashes source and stores translation');
    assert.ok(!/(^|,)(source_text|body|description|resource_id|message_id|request_id|user_id|tenancy_id)($|,)/.test(cacheColumns),
      `cache columns must not contain source or resource identifiers: ${cacheColumns}`);
  }
  expectDenied(await api('rpc/touch_translation_cache', {
    token: t7.landlord.token, method: 'POST',
    body: { p_source_hash: 'a'.repeat(64), p_target_language: 'en', p_prompt_version: 'glm-property-v1' },
  }), 'cache touch is server-only');
});

test('T9 notification inbox, preferences, idempotency and delivery suppression', async () => {
  if (!process.env.LOCAL_PSQL_CONTAINER) {
    console.log('SKIP T9 delivery internals: LOCAL_PSQL_CONTAINER is required');
    return;
  }
  const t9owner = await signUp('Notification Landlord');
  const t9renter = await signUp('Notification Renter');
  const t9outsider = await signUp('Notification Outsider');
  const property = await createProperty(t9owner, 'T9 Notification Property');
  const unit = await createUnit(t9owner, property.id, 'T9 Notification Unit');
  const invitation = expectAllowed(await createInvitation(t9owner, unit.id, t9renter.email), 'T9 invitation');
  const accepted = oneRpcRow(expectAllowed(await acceptInvitation(t9renter, invitation[0].token), 'T9 acceptance'));
  const tenancyId = accepted.tenancy_id;
  const psql = (sql) => execFileSync('docker', ['exec', '-i', process.env.LOCAL_PSQL_CONTAINER,
    'psql', '-U', 'postgres', '-d', 'postgres', '-v', 'ON_ERROR_STOP=1', '-tAc', sql,
  ], { encoding: 'utf8' }).trim();

  const ownerInbox = async () => expectAllowed(await api('rpc/get_notification_inbox', {
    token: t9owner.token, method: 'POST', body: { p_limit: 100 },
  }), 'owner notification inbox');
  const renterInbox = async () => expectAllowed(await api('rpc/get_notification_inbox', {
    token: t9renter.token, method: 'POST', body: { p_limit: 100 },
  }), 'renter notification inbox');

  const acceptedNotice = (await ownerInbox()).find(n => n.kind === 'accepted' && n.resource_id === invitation[0].id);
  assert.ok(acceptedNotice, 'invitation acceptance creates one durable owner notification');
  assert.equal(acceptedNotice.can_open, true);
  assert.equal(acceptedNotice.resource_type, 'invitation');
  assert.equal(JSON.stringify(acceptedNotice).includes(invitation[0].token), false);
  expectDenied(await api('rpc/get_notification_inbox', { method: 'POST', body: {} }), 'anonymous inbox denied');
  expectDenied(await api('notifications?select=*', { token: t9owner.token }), 'notification table not directly readable');
  expectDenied(await api('notification_deliveries?select=*', { token: t9owner.token }), 'delivery table not readable');

  const messageBody = 'T9 private message body must not enter notifications';
  const messageClientId = randomUUID();
  const sendMessage = async () => oneRpcRow(expectAllowed(await api('rpc/send_message', {
    token: t9renter.token, method: 'POST',
    body: { p_tenancy_id: tenancyId, p_client_message_id: messageClientId, p_body: messageBody },
  }), 'T9 message'));
  const message = await sendMessage();
  let inbox = await ownerInbox();
  const messageNotice = inbox.find(n => n.kind === 'message.new' && n.resource_id === message.id);
  assert.ok(messageNotice, 'new message creates owner inbox item');
  assert.equal(messageNotice.can_open, true);
  assert.equal(JSON.stringify(inbox).includes(messageBody), false, 'inbox contains no message body');

  const unreadBefore = Number(oneRpcRow(expectAllowed(await api('rpc/get_notification_unread_count', {
    token: t9owner.token, method: 'POST', body: {},
  }), 'unread count')).unread_count);
  assert.ok(unreadBefore >= 2);
  expectAllowed(await api('rpc/mark_notification_read', {
    token: t9owner.token, method: 'POST', body: { p_notification_id: messageNotice.id },
  }), 'mark one read');
  const unreadAfter = Number(oneRpcRow(expectAllowed(await api('rpc/get_notification_unread_count', {
    token: t9owner.token, method: 'POST', body: {},
  }), 'unread after read')).unread_count);
  assert.equal(unreadAfter, unreadBefore - 1);
  expectAllowed(await api('rpc/mark_all_notifications_read', {
    token: t9owner.token, method: 'POST', body: {},
  }), 'mark all read');
  assert.equal(Number(oneRpcRow(expectAllowed(await api('rpc/get_notification_unread_count', {
    token: t9owner.token, method: 'POST', body: {},
  }), 'unread zero')).unread_count), 0);

  // Same-microtimestamp rows must use the id tiebreaker at page boundaries.
  const sameTimestamp = '2026-12-08T00:00:00.123456+00:00';
  const pageIds = Array.from({ length: 4 }, () => randomUUID()).sort().reverse();
  for (const id of pageIds) {
    psql(`insert into public.notifications (id,recipient_id,category,kind,title_key,body_key,resource_type,resource_id,created_at,event_key)
      values ('${id}','${t9owner.id}','system','page-test','notification.title.system','notification.body.system','message','${message.id}','${sameTimestamp}','page-test:${id}')`);
  }
  const page1 = expectAllowed(await api('rpc/get_notification_inbox', {
    token: t9owner.token, method: 'POST', body: { p_limit: 2, p_before: sameTimestamp },
  }), 'keyset page one at exact timestamp');
  assert.deepEqual(page1.map(n => n.id), pageIds.slice(0, 2));
  const page2 = expectAllowed(await api('rpc/get_notification_inbox', {
    token: t9owner.token, method: 'POST',
    body: { p_limit: 2, p_before: sameTimestamp, p_before_id: page1[1].id },
  }), 'keyset page two with id tiebreaker');
  assert.deepEqual(page2.map(n => n.id), pageIds.slice(2, 4));

  const opened = expectAllowed(await api('rpc/open_notification', {
    token: t9owner.token, method: 'POST', body: { p_notification_id: messageNotice.id },
  }), 'open authorized notification');
  assert.equal(opened[0]?.resource_id, message.id);
  assert.deepEqual(expectAllowed(await api('rpc/open_notification', {
    token: t9outsider.token, method: 'POST', body: { p_notification_id: messageNotice.id },
  }), 'cannot open another user notification'), []);

  const preferences = expectAllowed(await api('rpc/get_notification_preferences', {
    token: t9owner.token, method: 'POST', body: {},
  }), 'default preferences');
  assert.equal(preferences.length, 8);
  assert.ok(preferences.every(p => p.enabled === true));
  const disabled = oneRpcRow(expectAllowed(await api('rpc/set_notification_preference', {
    token: t9owner.token, method: 'POST',
    body: { p_category: 'message', p_channel: 'push', p_enabled: false },
  }), 'disable message push'));
  assert.equal(disabled.enabled, false);
  rpcError(await api('rpc/set_notification_preference', {
    token: t9owner.token, method: 'POST',
    body: { p_category: 'message', p_channel: 'sms', p_enabled: false },
  }), /invalid notification preference/, 'unknown channel rejected');

  const deviceToken = `t9${'a'.repeat(60)}`;
  expectAllowed(await api('rpc/register_push_device', {
    token: t9renter.token, method: 'POST',
    body: { p_token: deviceToken, p_platform: 'ios', p_bundle_id: 'com.example.aircnc' },
  }), 'register renter device');
  expectAllowed(await api('rpc/unregister_push_device', {
    token: t9outsider.token, method: 'POST', body: { p_token: deviceToken },
  }), 'another user unregister is a no-op');
  assert.equal(psql(`select count(*) from public.push_devices where token='${deviceToken}' and user_id='${t9renter.id}'`), '1');
  expectAllowed(await api('rpc/unregister_push_device', {
    token: t9renter.token, method: 'POST', body: { p_token: deviceToken },
  }), 'owner unregisters own device on logout');
  assert.equal(psql(`select count(*) from public.push_devices where token='${deviceToken}'`), '0');
  expectAllowed(await api('rpc/register_push_device', {
    token: t9renter.token, method: 'POST',
    body: { p_token: deviceToken, p_platform: 'ios', p_bundle_id: 'com.example.aircnc' },
  }), 're-register renter device for delivery suppression checks');

  const request = oneRpcRow(expectAllowed(await submitMaintenance(t9renter, tenancyId, randomUUID(), {
    p_description: 'T9 private maintenance description',
  }), 'T9 maintenance request'));
  inbox = await ownerInbox();
  const maintenanceNotice = inbox.find(n => n.kind === 'submitted' && n.resource_id === request.id);
  assert.ok(maintenanceNotice, 'maintenance submission creates owner notification');
  assert.match(maintenanceNotice.body_params.reference, /^MR-\d{6,}$/);
  assert.equal(JSON.stringify(inbox).includes('T9 private maintenance description'), false);
  const acknowledged = oneRpcRow(expectAllowed(await addMaintenanceEvent(t9owner, request.id, 'acknowledge', {
    expectedStatus: 'submitted',
  }), 'T9 acknowledge'));
  const renterMaintenance = (await renterInbox()).filter(n => n.resource_id === request.id && n.kind === 'acknowledge');
  assert.equal(renterMaintenance.length, 1, 'status event creates exactly one recipient notification');
  assert.equal(acknowledged.status, 'in_progress');

  const duplicateMessage = await sendMessage();
  assert.equal(duplicateMessage.id, message.id);
  assert.equal(duplicateMessage.duplicate, true);
  const duplicateCount = psql(`select count(*) from public.notifications where recipient_id='${t9owner.id}' and event_key='message:${message.id}'`);
  assert.equal(duplicateCount, '1', 'message event idempotency key is unique');
  const columns = psql(`select string_agg(column_name, ',') from information_schema.columns where table_schema='public' and table_name='notifications'`);
  assert.ok(!/(^|,)(body|description|source_text|email|token|storage_path|signed_url)(,|$)/.test(columns),
    `notification columns contain no sensitive content: ${columns}`);

  // Exercise the real service-only lease and fresh authorization checks as
  // local postgres; no service-role key is read or printed.
  const deliveryRows = psql(`select d.id || ':' || d.channel || ':' || n.kind
    from public.notification_deliveries d join public.notifications n on n.id=d.notification_id
    where n.recipient_id='${t9owner.id}' and n.event_key='message:${message.id}' order by d.channel`);
  const deliveries = deliveryRows.split('\n').filter(Boolean).map(line => {
    const [id, channel] = line.split(':'); return { id, channel };
  });
  assert.equal(deliveries.length, 2);
  for (const delivery of deliveries) {
    const detail = psql(`select allowed || '|' || coalesce(suppression_code, '') from public.get_notification_delivery(${delivery.id})`);
    if (delivery.channel === 'push') assert.equal(detail, 'false|preference_disabled');
    else assert.equal(detail, 'true|', 'confirmed owner email delivery allowed');
  }

  psql(`update public.tenancies set status='ended' where id='${tenancyId}'`);
  assert.deepEqual(expectAllowed(await api('rpc/open_notification', {
    token: t9renter.token, method: 'POST', body: { p_notification_id: renterMaintenance[0].id },
  }), 'ended tenancy cannot reopen request notification'), []);
  const endedDelivery = psql(`select d.id from public.notification_deliveries d
    join public.notifications n on n.id=d.notification_id
    where n.id='${renterMaintenance[0].id}' and d.channel='email'`);
  assert.equal(psql(`select allowed || '|' || coalesce(suppression_code, '') from public.get_notification_delivery(${endedDelivery})`),
    'false|access_revoked', 'queued email is suppressed after tenancy ends');
  const systemNotice = (await renterInbox()).find(n => n.category === 'system' && n.kind === 'tenancy.ended');
  assert.ok(systemNotice, 'tenancy end creates a categorized system notification for the resident');
  const systemPushDelivery = psql(`select d.id from public.notification_deliveries d
    join public.notifications n on n.id=d.notification_id
    where n.id='${systemNotice.id}' and d.channel='push'`);
  assert.ok(systemPushDelivery, 'system notification has its own push delivery');
  psql(`update public.tenancies set status='active' where id='${tenancyId}'`);

  const member = expectAllowed(await api(`tenant_members?tenancy_id=eq.${tenancyId}&user_id=eq.${t9renter.id}&select=id`, {
    token: t9owner.token,
  }), 'T9 member row')[0];
  expectAllowed(await api(`tenant_members?id=eq.${member.id}`, {
    token: t9owner.token, method: 'PATCH',
    body: { status: 'removed', removed_at: new Date().toISOString() }, headers: { Prefer: 'return=minimal' },
  }), 'remove T9 renter');
  assert.deepEqual(expectAllowed(await api('rpc/open_notification', {
    token: t9renter.token, method: 'POST', body: { p_notification_id: renterMaintenance[0].id },
  }), 'removed member cannot reopen old request notification'), []);
  const renterDelivery = psql(`select d.id from public.notification_deliveries d
    join public.notifications n on n.id=d.notification_id
    where n.id='${renterMaintenance[0].id}' and d.channel='email'`);
  assert.ok(renterDelivery);
  assert.equal(psql(`select allowed || '|' || coalesce(suppression_code, '') from public.get_notification_delivery(${renterDelivery})`),
    'false|access_revoked', 'queued email is suppressed after removal');
  psql(`update public.notification_deliveries set next_attempt_at=now() - interval '1 day' where id=${renterDelivery}`);
  psql(`select count(*) from public.claim_notification_deliveries(50)`);
  const claimedRenterDelivery = psql(`select attempts from public.notification_deliveries where id=${renterDelivery} and status='processing'`);
  assert.ok(claimedRenterDelivery, 'selected delivery is claimed before completion');
  assert.equal(psql(`select public.complete_notification_delivery(${renterDelivery}, 'suppressed', 'access_revoked', ${claimedRenterDelivery})`), 't');
  assert.equal(psql(`select status from public.notification_deliveries where id=${renterDelivery}`), 'suppressed');
  assert.equal(psql(`select public.complete_notification_delivery(${renterDelivery}, 'sent', null, ${claimedRenterDelivery})`), 'f',
    'stale completion cannot overwrite a terminal delivery');

  const claim = psql(`select count(*) from public.claim_notification_deliveries(5)`);
  assert.ok(Number(claim) >= 1, 'service worker can claim due deliveries');
  expectDenied(await api('rpc/claim_notification_deliveries', {
    token: t9owner.token, method: 'POST', body: { p_limit: 5 },
  }), 'authenticated user cannot claim deliveries');
  expectDenied(await api('rpc/complete_notification_delivery', {
    token: t9owner.token, method: 'POST', body: { p_delivery_id: renterDelivery, p_outcome: 'sent' },
  }), 'authenticated user cannot mark provider delivery sent');

  globalThis.__t9 = { owner: t9owner, renter: t9renter, outsider: t9outsider, unit, tenancyId, request, messageNotice };
});

try {
  owner = await signUp('Owner A');
  otherOwner = await signUp('Owner B');
  tenant = await signUp('Tenant');
  outsider = await signUp('Outsider');

  const filter = process.env.TEST_FILTER?.trim();
  const selected = (filter ? tests.filter(([name]) => name.includes(filter)) : tests)
    .filter(([name]) => !(skipRealtime && (name.startsWith('private Realtime ') || name.startsWith('T6 message Realtime '))));
  if (skipRealtime && !filter) {
    console.log('SKIP private Realtime subscription (TEST_SKIP_REALTIME=1; not counted as passed)');
  }
  for (const [name, fn] of selected) {
    await fn();
    passed += 1;
    console.log(`PASS ${name}`);
  }
  console.log(`\nRLS integration: ${passed}/${selected.length} passed${filter ? ` (filter: ${filter})` : ''}; run=${runId}`);
} catch (error) {
  console.error(`\nFAIL after ${passed}/${tests.length}: ${error.stack || error.message}`);
  process.exitCode = 1;
} finally {
  await Promise.all(realtimeClients.map(async client => {
    try { await client.realtime.disconnect(); } catch { /* best-effort cleanup */ }
  }));
  process.exit(process.exitCode ?? 0);
}
