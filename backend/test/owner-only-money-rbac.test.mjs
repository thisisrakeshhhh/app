import { test, before } from 'node:test';
import assert from 'node:assert/strict';

const baseUrl = process.env.ROUTEFLOW_TEST_URL;
if (!baseUrl) {
  throw new Error('Use run-isolated.mjs to execute owner-only-money-rbac tests');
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

const ctx = {};

before(async () => {
  ctx.ownerToken = (await login('owner')).access_token;
  ctx.adminToken = (await login('admin')).access_token;

  const prodRes = await api('/products', {
    method: 'POST',
    token: ctx.ownerToken,
    body: { name: 'RBAC Guard Test Item', pricePaise: 5000, mrpPaise: 6000, hsnCode: '2106', gstRate: 12 },
  });
  assert.equal(prodRes.status, 200, JSON.stringify(prodRes.data));
  ctx.productId = prodRes.data.id || prodRes.data.product?.id;

  const retRes = await api('/retailers', {
    method: 'POST',
    token: ctx.ownerToken,
    body: { name: 'RBAC Approve Shop', contactNumber: '9000012345', address: 'Test Lane', creditLimitPaise: 250000 },
  });
  assert.equal(retRes.status, 200, JSON.stringify(retRes.data));
  ctx.retailerId = retRes.data.id || retRes.data.retailer?.id;
});

test('1. Admin gets 403 on POST /products', async () => {
  const res = await api('/products', {
    method: 'POST',
    token: ctx.adminToken,
    body: { name: 'Admin Blocked SKU', pricePaise: 1000, mrpPaise: 1200 },
  });
  assert.equal(res.status, 403, JSON.stringify(res.data));
});

test('2. Admin gets 403 on POST /products/import-csv', async () => {
  const res = await api('/products/import-csv', {
    method: 'POST',
    token: ctx.adminToken,
    body: { csv: 'name,mrp,selling_price,gst_percent,hsn\nX,10,8,5,2106', preview: true },
  });
  assert.equal(res.status, 403, JSON.stringify(res.data));
});

test('3. Admin gets 403 on POST /products/:id/units', async () => {
  const res = await api(`/products/${ctx.productId}/units`, {
    method: 'POST',
    token: ctx.adminToken,
    body: { unitName: 'box', multiplierToBase: 12, pricePaise: 55000 },
  });
  assert.equal(res.status, 403, JSON.stringify(res.data));
});

test('4. Admin gets 403 on DELETE /products/:id', async () => {
  const res = await api(`/products/${ctx.productId}`, {
    method: 'DELETE',
    token: ctx.adminToken,
  });
  assert.equal(res.status, 403, JSON.stringify(res.data));
});

test('5. Admin gets 403 on sync CREATE_PRODUCT', async () => {
  const res = await api('/sync/push', {
    method: 'POST',
    token: ctx.adminToken,
    body: {
      mutations: [{
        mutationId: 'm_adm_cp_1',
        idempotencyKey: 'idem_adm_cp_1',
        mutationType: 'CREATE_PRODUCT',
        payload: { id: 'p_adm_blocked', name: 'Blocked Sync SKU', pricePaise: 1000 },
      }],
    },
  });
  assert.equal(res.status, 403, JSON.stringify(res.data));
});

test('6. Admin gets 403 on sync UPDATE_PRODUCT_UNITS', async () => {
  const res = await api('/sync/push', {
    method: 'POST',
    token: ctx.adminToken,
    body: {
      mutations: [{
        mutationId: 'm_adm_upu_1',
        idempotencyKey: 'idem_adm_upu_1',
        mutationType: 'UPDATE_PRODUCT_UNITS',
        payload: { productId: ctx.productId, units: [{ unitName: 'box', multiplierToBase: 10, pricePaise: 999 }] },
      }],
    },
  });
  assert.equal(res.status, 403, JSON.stringify(res.data));
});

test('7. Admin gets 403 on sync APPROVE_RETAILER with creditLimitPaise', async () => {
  const res = await api('/sync/push', {
    method: 'POST',
    token: ctx.adminToken,
    body: {
      mutations: [{
        mutationId: 'm_adm_ar_cl_1',
        idempotencyKey: 'idem_adm_ar_cl_1',
        mutationType: 'APPROVE_RETAILER',
        payload: { retailerId: ctx.retailerId, creditLimitPaise: 9999999, classification: 'CLASS_A' },
      }],
    },
  });
  assert.equal(res.status, 403, JSON.stringify(res.data));
});

test('8. Admin can APPROVE_RETAILER without creditLimitPaise and existing limit stays unchanged', async () => {
  const res = await api('/sync/push', {
    method: 'POST',
    token: ctx.adminToken,
    body: {
      mutations: [{
        mutationId: 'm_adm_ar_ok_1',
        idempotencyKey: 'idem_adm_ar_ok_1',
        mutationType: 'APPROVE_RETAILER',
        payload: { retailerId: ctx.retailerId, classification: 'CLASS_B' },
      }],
    },
  });
  assert.equal(res.status, 200, JSON.stringify(res.data));
  const listRes = await api('/retailers', { token: ctx.ownerToken });
  const list = Array.isArray(listRes.data) ? listRes.data : (listRes.data?.retailers || []);
  const shop = list.find((r) => r.id === ctx.retailerId);
  assert.equal(shop?.creditLimitPaise, 250000, 'Existing credit limit must remain unchanged');
});
