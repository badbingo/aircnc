#!/usr/bin/env node
// Live local Storage/PostgREST checks for marketplace marketing photos.
// Creates random synthetic users and rows, then deletes only those rows through
// a rolled-back psql fixture? No: Storage objects cannot roll back. Instead all
// DB fixture rows and objects are explicitly cleaned in finally by run id.
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { execFileSync } from 'node:child_process';

const apiUrl = process.env.SUPABASE_URL || 'http://127.0.0.1:54321';
const anonKey = process.env.SUPABASE_ANON_KEY;
if (!anonKey) {
  console.error('SUPABASE_ANON_KEY is required.');
  process.exit(2);
}
const container = process.env.LOCAL_PSQL_CONTAINER || 'supabase_db_aircnc';
const runId = `${Date.now()}${Math.random().toString(36).slice(2, 8)}`;
const email = `market-storage-${runId}@example.invalid`;
const password = `Not-a-real-password-${runId}!`;
const ids = { property: null, unit: null, listing: null, photo: null, objectName: null, userId: null };
let token;
let passed = 0;

async function auth(path, body, accessToken) {
  const response = await fetch(`${apiUrl}/auth/v1${path}`, {
    method: body ? 'POST' : 'GET',
    headers: { apikey: anonKey, 'content-type': 'application/json', ...(accessToken ? { authorization: `Bearer ${accessToken}` } : {}) },
    ...(body ? { body: JSON.stringify(body) } : {}),
  });
  const json = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(`auth ${response.status}: ${json.msg || json.message || response.statusText}`);
  return json;
}

async function rest(path, { method = 'GET', body, accessToken = token, headers = {} } = {}) {
  const response = await fetch(`${apiUrl}/rest/v1/${path}`, {
    method,
    headers: {
      apikey: anonKey, 'content-type': 'application/json',
      ...(accessToken ? { authorization: `Bearer ${accessToken}` } : {}), ...headers,
    },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
  const text = await response.text();
  let data = null;
  if (text) { try { data = JSON.parse(text); } catch { data = text; } }
  return { status: response.status, data };
}

async function rpc(name, body, accessToken = token) {
  return rest(`rpc/${name}`, { method: 'POST', body, accessToken });
}

function ok(result, label) {
  assert.ok(result.status >= 200 && result.status < 300, `${label}: ${result.status} ${JSON.stringify(result.data)}`);
  return Array.isArray(result.data) && result.data.length === 1 && typeof result.data[0] === 'object' && result.data[0] !== null
    ? result.data[0] : result.data;
}

function sql(query) {
  return execFileSync('docker', ['exec', '-i', container, 'psql', '-U', 'postgres', '-d', 'postgres', '-v', 'ON_ERROR_STOP=1', '-tAc', query], { encoding: 'utf8' });
}

async function storage(method, path, { accessToken = token, body, contentType = 'image/png' } = {}) {
  const response = await fetch(`${apiUrl}/storage/v1${path}`, {
    method,
    headers: {
      apikey: anonKey, authorization: `Bearer ${accessToken || anonKey}`,
      ...(body ? { 'content-type': contentType } : {}),
    },
    ...(body ? { body } : {}),
  });
  return { status: response.status, body: await response.arrayBuffer() };
}

function expectVisible(result, label) {
  assert.equal(result.status, 200, `${label}: expected authorized private-object read, got ${result.status}: ${new TextDecoder().decode(result.body).slice(0, 300)}`);
}
function expectHidden(result, label) {
  assert.ok([400, 401, 403, 404].includes(result.status), `${label}: expected denied, got ${result.status}`);
}

try {
  const signup = await auth('/signup', { email, password, data: { display_name: 'Market Storage Test' } });
  assert.ok(signup.access_token, 'synthetic signup has a session');
  token = signup.access_token;
  ids.userId = signup.user.id;

  const property = ok(await rest('properties?select=id', { method: 'POST', body: { name: `Storage test ${runId}` }, headers: { prefer: 'return=representation' } }), 'create property');
  ids.property = property.id;
  const unit = ok(await rest('units?select=id', { method: 'POST', body: { property_id: property.id, name: 'Storage unit' }, headers: { prefer: 'return=representation' } }), 'create unit');
  ids.unit = unit.id;
  const listing = ok(await rpc('create_listing', { p_unit_id: unit.id }), 'create listing');
  ids.listing = listing.id;

  const values = {
    title: 'Synthetic Storage Listing', description: 'Transactional storage test only',
    rent_amount: 1000, rent_currency: 'USD', rental_type: 'entire_unit', property_type: 'condo',
    bedrooms: 1, bathrooms: 1, square_feet: 500, available_from: '2027-01-01', highlights: [], pets_allowed: false,
  };
  ok(await rpc('save_listing', { p_listing_id: listing.id, p_values: values, p_expected_revision: listing.revision }), 'complete listing');
  // A marketing photo row is created through the owner-only selection RPC. The
  // referenced unit photo is synthetic metadata; no private object is needed.
  const unitPhotoId = randomUUID();
  sql(`insert into public.unit_photos (id, property_id, unit_id, storage_path, caption, shared_with_tenants, sort_order)
       values ('${unitPhotoId}', '${ids.property}', '${ids.unit}', '${ids.unit}/${unitPhotoId}.png', 'storage fixture', false, 0);`);
  const selection = ok(await rpc('set_listing_photos', {
    p_listing_id: listing.id, p_unit_photo_ids: [unitPhotoId], p_cover_unit_photo_id: unitPhotoId,
  }), 'select listing photo');
  const rows = Array.isArray(selection) ? selection : selection?.photos ?? (selection?.photo_id ? [selection] : []);
  ids.photo = rows[0]?.photo_id ?? rows[0]?.id;
  assert.ok(ids.photo, `listing photo id returned: ${JSON.stringify(selection)}`);
  const objectId = randomUUID();
  ids.objectName = `${ids.listing}/${objectId}.png`;
  const png = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3]);

  const uploaded = await storage('POST', `/object/market-photos/${ids.objectName}`, { body: png });
  assert.ok(uploaded.status >= 200 && uploaded.status < 300, `owner upload: ${uploaded.status}`);
  passed++;

  const other = await auth('/signup', {
    email: `market-storage-outsider-${runId}@example.invalid`, password,
  });
  const outsiderUpload = await storage('POST', `/object/market-photos/${ids.listing}/${randomUUID()}.png`, {
    accessToken: other.access_token, body: png,
  });
  expectHidden(outsiderUpload, 'outsider cannot upload into owner listing');
  passed++;

  // Before registration/publishing, neither anonymous nor another user can read.
  expectHidden(await storage('GET', `/object/authenticated/market-photos/${ids.objectName}`, { accessToken: other.access_token }), 'unregistered object is private');
  ok(await rpc('register_listing_photo_public_path', {
    p_listing_photo_id: ids.photo, p_public_storage_path: ids.objectName,
  }), 'register public path');
  expectHidden(await storage('GET', `/object/authenticated/market-photos/${ids.objectName}`, { accessToken: other.access_token }), 'draft listing photo not public');
  passed++;

  ok(await rpc('transition_listing', { p_listing_id: ids.listing, p_to_status: 'published' }), 'publish listing');
  expectVisible(await storage('GET', `/object/authenticated/market-photos/${ids.objectName}`, { accessToken: other.access_token }), 'published photo readable by unrelated authenticated user');
  expectVisible(await storage('GET', `/object/authenticated/market-photos/${ids.objectName}`, { accessToken: null }), 'published photo readable anonymously');
  passed++;

  ok(await rpc('transition_listing', { p_listing_id: ids.listing, p_to_status: 'paused' }), 'pause listing');
  expectHidden(await storage('GET', `/object/authenticated/market-photos/${ids.objectName}`, { accessToken: other.access_token }), 'paused photo immediately unavailable');
  passed++;

  ok(await rpc('transition_listing', { p_listing_id: ids.listing, p_to_status: 'published' }), 'republish listing');
  expectVisible(await storage('GET', `/object/authenticated/market-photos/${ids.objectName}`, { accessToken: null }), 'republished photo available anonymously');
  ok(await rpc('transition_listing', { p_listing_id: ids.listing, p_to_status: 'closed' }), 'close listing');
  expectHidden(await storage('GET', `/object/authenticated/market-photos/${ids.objectName}`, { accessToken: null }), 'closed photo immediately unavailable anonymously');
  passed++;

  const publicListing = await rpc('get_marketplace_listing', { p_listing_id: ids.listing }, null);
  assert.ok([400, 401, 403, 404].includes(publicListing.status)
    || publicListing.data === null
    || (Array.isArray(publicListing.data) && publicListing.data.length === 0)
    || (typeof publicListing.data === 'object' && !Array.isArray(publicListing.data) && publicListing.data.listing == null),
  `closed listing absent from public RPC: ${publicListing.status} ${JSON.stringify(publicListing.data)?.slice(0, 300)}`);
  passed++;

  console.log(`PASS marketplace live Storage/JWT checks: ${passed} groups`);
} finally {
  // Storage API deletion uses the owner JWT while the listing is still manageable
  // (closed remains manageable). Then SQL removes only this run's synthetic rows.
  if (token && ids.listing) {
    // Delete every object created by this run through the authorized Storage
    // API. Never bypass storage.protect_delete() with direct table deletes.
    const prefix = `${ids.listing}/`;
    const listed = await storage('POST', '/object/list/market-photos', {
      body: JSON.stringify({ prefix, limit: 100, offset: 0 }), contentType: 'application/json',
    }).catch(() => null);
    if (listed?.status === 200) {
      const objects = JSON.parse(new TextDecoder().decode(listed.body) || '[]');
      for (const object of objects) {
        await storage('DELETE', `/object/market-photos/${prefix}${object.name}`).catch(() => {});
      }
    }
  }
  if (ids.listing) {
    try {
      // Immutable event ledgers intentionally have no client/owner delete
      // policy. Test fixtures therefore remain as restricted synthetic rows;
      // report their IDs for explicit review rather than bypassing triggers.
      const retained = sql(`select l.id || '|' || l.unit_id || '|' || l.property_id
        from public.listings l where l.id='${ids.listing}';`).trim();
      if (retained) console.warn(`RETAINED_SYNTHETIC_FIXTURE ${retained} user=${ids.userId}`);
      else sql(`begin;
        delete from public.unit_photos where unit_id='${ids.unit}';
        delete from public.units where id='${ids.unit}';
        delete from public.properties where id='${ids.property}';
      commit;`);
    } catch (error) {
      console.error('Fixture cleanup note:', error.message);
    }
  }
}
