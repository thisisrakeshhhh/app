import { test, before } from 'node:test';
import assert from 'node:assert/strict';

const baseUrl = process.env.ROUTEFLOW_TEST_URL;
if (!baseUrl) {
  throw new Error('Use run-isolated.mjs to execute delete-retailer tests');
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
  ctx.salesToken = (await login('sales')).access_token;
  ctx.whToken = (await login('warehouse')).access_token;
  ctx.delToken = (await login('delivery')).access_token;
  ctx.owner2Token = (await login('owner_comp2')).access_token;

  // Create a clean test shop (0 dues, 0 open orders)
  const createRes = await api('/retailers', {
    method: 'POST',
    token: ctx.ownerToken,
    body: {
      name: 'Soft Delete Clean Shop',
      contactNumber: '9876500111',
      address: 'Test Lane 1',
      beatId: 'BEAT-DEL-TEST',
    },
  });
  assert.equal(createRes.status, 200);
  ctx.cleanShopId = createRes.data.retailer?.id || createRes.data.id;
  assert.ok(ctx.cleanShopId);

  // Pick a retailer already assigned to sales (has dues in seed) and remember its beat
  const salesRetailersRes = await api('/retailers', { token: ctx.salesToken });
  assert.equal(salesRetailersRes.status, 200);
  assert.ok(salesRetailersRes.data.length > 0, 'Sales must have at least one assigned retailer in seed');
  ctx.duesShopId = salesRetailersRes.data[0].id;
  const salesBeatId = salesRetailersRes.data[0].beatId;

  // Create a 0-dues shop on sales's beat with an open SUBMITTED order
  const openShopRes = await api('/retailers', {
    method: 'POST',
    token: ctx.ownerToken,
    body: {
      name: 'Open Order Shop',
      contactNumber: '9876500222',
      address: 'Test Lane 2',
      beatId: salesBeatId,
      creditLimitPaise: 500000,
    },
  });
  assert.equal(openShopRes.status, 200);
  ctx.openOrderShopId = openShopRes.data.retailer?.id || openShopRes.data.id;
  assert.ok(ctx.openOrderShopId);

  // Pick a real product and place a SUBMITTED order on openOrderShopId
  const prodsRes = await api('/products', { token: ctx.ownerToken });
  assert.equal(prodsRes.status, 200);
  const prod = prodsRes.data[0];
  assert.ok(prod);

  const ordRes = await api('/orders', {
    method: 'POST',
    token: ctx.salesToken,
    body: {
      order: {
        id: `ord_del_guard_${Date.now()}`,
        retailerId: ctx.openOrderShopId,
        totalAmountPaise: prod.pricePaise,
        createdAt: Date.now(),
        updatedAt: Date.now(),
      },
      items: [
        {
          id: `oi_del_guard_${Date.now()}`,
          productId: prod.id,
          quantity: 1,
          freeQuantity: 0,
          pricePaiseAtTime: prod.pricePaise,
        },
      ],
      idempotencyKey: `idemp_del_guard_${Date.now()}`,
    },
  });
  assert.equal(ordRes.status, 200, `Order creation failed: ${JSON.stringify(ordRes.data)}`);
});

test('1. Non-Owner/Admin roles get 403 on DELETE /retailers/:id', async () => {
  for (const tok of [ctx.salesToken, ctx.whToken, ctx.delToken]) {
    const res = await api(`/retailers/${ctx.cleanShopId}`, { method: 'DELETE', token: tok });
    assert.equal(res.status, 403);
  }
});

test('2. Cross-company Owner gets 404 on DELETE /retailers/:id', async () => {
  const res = await api(`/retailers/${ctx.cleanShopId}`, { method: 'DELETE', token: ctx.owner2Token });
  assert.equal(res.status, 404);
});

test('3a. Shop with outstanding dues is refused (409 RETAILER_HAS_DUES)', async () => {
  const res = await api(`/retailers/${ctx.duesShopId}`, { method: 'DELETE', token: ctx.adminToken });
  assert.equal(res.status, 409);
  assert.equal(res.data.code, 'RETAILER_HAS_DUES');
  assert.match(res.data.error, /outstanding dues/i);
});

test('3b. Shop with open orders is refused (409 RETAILER_HAS_OPEN_ORDERS)', async () => {
  const res = await api(`/retailers/${ctx.openOrderShopId}`, { method: 'DELETE', token: ctx.adminToken });
  assert.equal(res.status, 409);
  assert.equal(res.data.code, 'RETAILER_HAS_OPEN_ORDERS');
  assert.match(res.data.error, /open order/i);
});

test('4. Clean shop soft-deletes (is_active=0), hides from GET /retailers, and is idempotent', async () => {
  const delRes = await api(`/retailers/${ctx.cleanShopId}`, { method: 'DELETE', token: ctx.ownerToken });
  assert.equal(delRes.status, 200);
  assert.equal(delRes.data.success, true);
  assert.equal(delRes.data.isActive, false);

  const listRes = await api('/retailers', { token: ctx.ownerToken });
  assert.equal(listRes.status, 200);
  assert.ok(!listRes.data.some((r) => r.id === ctx.cleanShopId), 'Deactivated shop must not appear in GET /retailers');

  const secondDel = await api(`/retailers/${ctx.cleanShopId}`, { method: 'DELETE', token: ctx.ownerToken });
  assert.equal(secondDel.status, 200);
  assert.equal(secondDel.data.alreadyInactive, true);
});
