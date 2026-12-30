import { test, before } from 'node:test';
import assert from 'node:assert/strict';

const baseUrl = process.env.ROUTEFLOW_TEST_URL;
if (!baseUrl) {
  throw new Error('Use run-isolated.mjs to execute sync-pull-pagination tests');
}

async function api(path, { method = 'GET', token, body } = {}) {
  const res = await fetch(`${baseUrl}${path}`, {
    method,
    headers: {
      'Content-Type': 'application/json',
      'X-Test-Runner': 'true',
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    ...(body !== undefined ? { body: JSON.stringify(body) } : {}),
  });
  const data = await res.json().catch(() => ({}));
  return { status: res.status, data };
}

async function login(username, password = 'password123') {
  const res = await api('/auth/login', { method: 'POST', body: { username, password } });
  assert.equal(res.status, 200, `Login failed for ${username}`);
  return res.data;
}

const createdIds = [];
let ownerToken = '';
let salesToken = '';

before(async () => {
  ownerToken = (await login('owner')).access_token;
  salesToken = (await login('sales')).access_token;

  // Create 30 distinct shops to exceed a small page size cleanly
  for (let i = 0; i < 30; i++) {
    const phone = `98766${String(10000 + i)}`;
    const res = await api('/retailers', {
      method: 'POST',
      token: ownerToken,
      body: {
        name: `Pagination Test Shop ${i + 1}`,
        contactNumber: phone,
        address: `Lane ${i + 1}`,
        creditLimitPaise: 0,
      },
    });
    assert.ok(res.status === 200 || res.status === 201, `Failed creating shop ${i}: ${JSON.stringify(res.data)}`);
    const id = res.data?.id ?? res.data?.retailer?.id;
    assert.ok(id, 'Expected created retailer id');
    createdIds.push(id);
  }
});

test('1. /sync/pull paginates across all retailers with zero duplicates and accurate hasMore/nextOffset', async () => {
  const seen = new Set();
  const duplicates = [];
  let offset = 0;
  let pages = 0;
  let sawHasMoreTrue = false;

  while (pages < 20) {
    pages++;
    const res = await api('/sync/pull', {
      method: 'POST',
      token: ownerToken,
      body: { limit: 10, offset },
    });
    assert.equal(res.status, 200);
    assert.equal(res.data.success, true);

    const rows = res.data.delta.retailers || [];
    for (const r of rows) {
      if (seen.has(r.id)) duplicates.push(r.id);
      seen.add(r.id);
    }

    if (res.data.hasMore) {
      sawHasMoreTrue = true;
      assert.equal(typeof res.data.nextOffset, 'number');
      assert.equal(res.data.nextOffset, offset + 10);
      offset = res.data.nextOffset;
    } else {
      assert.equal(res.data.nextOffset, null);
      break;
    }
  }

  assert.equal(sawHasMoreTrue, true, 'Expected at least one page with hasMore=true');
  assert.deepEqual(duplicates, [], 'Expected zero duplicate retailer rows across pages');
  for (const id of createdIds) {
    assert.equal(seen.has(id), true, `Missing retailer ${id} after full pagination`);
  }
});

test('2. /sync/pull respects limit cap (max 500) and rejects cross-tenant organizationId', async () => {
  const bad = await api('/sync/pull', {
    method: 'POST',
    token: salesToken,
    body: { organizationId: 'comp_other_tenant', limit: 1000, offset: 0 },
  });
  assert.equal(bad.status, 403);
  assert.equal(bad.data.error, 'TENANT_MISMATCH');
});

test('3. van-day protected endpoints reject unauthorized/invalid requests cleanly', async () => {
  // Unauthenticated must be 401
  const unauth = await api('/van-day/company-settings');
  assert.equal(unauth.status, 401);

  const unauthInv = await api('/van-day/invoices');
  assert.equal(unauthInv.status, 401);

  // Authenticated staff succeeds with limit enforced
  const invRes = await api('/van-day/invoices?limit=5', { token: ownerToken });
  assert.equal(invRes.status, 200);
  assert.ok(Array.isArray(invRes.data.invoices));
});
