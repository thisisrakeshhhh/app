import { test, before } from 'node:test';
import assert from 'node:assert/strict';

const baseUrl = process.env.ROUTEFLOW_TEST_URL;
if (!baseUrl) {
  throw new Error('Use run-isolated.mjs to execute QA full business cycle tests');
}

const tag = `QA_${Date.now()}`;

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

const state = {};

before(async () => {
  const owner = await login('owner');
  state.ownerToken = owner.access_token;

  const admin = await login('admin');
  state.adminToken = admin.access_token;

  const sales = await login('sales');
  state.salesToken = sales.access_token;
  state.salesId = sales.user?.id || sales.userId;

  const wh = await login('warehouse');
  state.whToken = wh.access_token;

  const del = await login('delivery');
  state.delToken = del.access_token;
  state.delId = del.user?.id || del.userId;

  const ownerB = await login('owner_comp2');
  state.ownerBToken = ownerB.access_token;
});

test('1. Shop CRUD: add QA Shop, reject duplicate phone, edit & verify persisted fields', async () => {
  const phone = `98${String(Date.now()).slice(-8)}`;
  const createRes = await api('/retailers', {
    method: 'POST',
    token: state.ownerToken,
    body: {
      name: `${tag} Shop 001`,
      ownerName: `${tag} Owner`,
      contactNumber: phone,
      address: '101 QA Market Road',
      area: 'QA Sector 1',
      creditLimitPaise: 5000000, // Rs 50,000
    },
  });
  assert.ok(createRes.status === 200 || createRes.status === 201, JSON.stringify(createRes.data));
  const shopId = createRes.data.id || createRes.data.retailer?.id;
  assert.ok(shopId);
  state.shopId = shopId;
  state.shopPhone = phone;

  // Duplicate phone rejected with 409
  const dupRes = await api('/retailers', {
    method: 'POST',
    token: state.ownerToken,
    body: {
      name: `${tag} Shop Dup`,
      contactNumber: phone,
      address: 'Duplicate Road',
    },
  });
  assert.equal(dupRes.status, 409, `Expected 409 duplicate phone, got ${dupRes.status}`);

  // Admin MUST NOT change creditLimitPaise (Owner-only)
  const adminCreditRes = await api(`/retailers/${shopId}`, {
    method: 'PUT',
    token: state.adminToken,
    body: {
      name: `${tag} Shop 001 Updated`,
      contactNumber: phone,
      address: '202 QA Market Road',
      creditLimitPaise: 7500000,
    },
  });
  assert.equal(adminCreditRes.status, 403, `Expected 403 for Admin credit limit change, got ${adminCreditRes.status}`);

  // Owner edits shop and credit limit, then verify persistence
  const editRes = await api(`/retailers/${shopId}`, {
    method: 'PUT',
    token: state.ownerToken,
    body: {
      name: `${tag} Shop 001 Updated`,
      contactNumber: phone,
      address: '202 QA Market Road',
      creditLimitPaise: 7500000,
    },
  });
  assert.equal(editRes.status, 200, JSON.stringify(editRes.data));

  const listRes = await api('/retailers', { token: state.ownerToken });
  assert.equal(listRes.status, 200);
  const found = (listRes.data || []).find((r) => r.id === shopId);
  assert.ok(found, 'Updated QA Shop must exist in list');
  assert.equal(found.name, `${tag} Shop 001 Updated`);
  assert.equal(found.address, '202 QA Market Road');

  // Cross-org isolation: Org B cannot see Org A QA Shop
  const bList = await api('/retailers', { token: state.ownerBToken });
  assert.ok(!(bList.data || []).some((r) => r.id === shopId), 'Org B must NOT see Org A shop');
});

test('2. Product & Stock: add QA Product, adjust inward stock, verify balance', async () => {
  const barcode = `89099${String(Date.now()).slice(-8)}`;
  const prodRes = await api('/products', {
    method: 'POST',
    token: state.ownerToken,
    body: {
      name: `${tag} Biscuit 10Rs`,
      sku: `SKU_${tag}`,
      category: 'Biscuits',
      unit: 'BOX',
      mrpPaise: 12000,
      pricePaise: 10000,
      stockQuantity: 10,
      barcode,
    },
  });
  assert.ok(prodRes.status === 200 || prodRes.status === 201, JSON.stringify(prodRes.data));
  const prodId = prodRes.data.id || prodRes.data.product?.id;
  assert.ok(prodId);
  state.prodId = prodId;
  state.prodBarcode = barcode;

  // Add inward stock (+20 -> total 30)
  const adjRes = await api('/warehouse/stock/adjust', {
    method: 'POST',
    token: state.whToken,
    body: { productId: prodId, changeQuantity: 20, reason: 'STOCK_RECEIPT', notes: `${tag} stock inward` },
  });
  assert.equal(adjRes.status, 200, JSON.stringify(adjRes.data));

  // Verify stock never goes negative
  const negRes = await api('/warehouse/stock/adjust', {
    method: 'POST',
    token: state.whToken,
    body: { productId: prodId, changeQuantity: -9999, reason: 'DAMAGE', notes: `${tag} negative test` },
  });
  assert.ok(negRes.status === 400 || negRes.status === 409, `Expected negative stock rejection, got ${negRes.status}`);

  const checkRes = await api('/products', { token: state.ownerToken });
  const prod = (checkRes.data || []).find((p) => p.id === prodId);
  assert.ok(prod, 'QA Product must exist');
  const qty = prod.stockQuantity ?? prod.stock_quantity;
  assert.equal(qty, 30, `Expected stock 30, got ${qty}`);
});

test('3. Route Assignment -> Sales Order -> Admin Approve -> Inventory Pick/Pack -> Delivery Assign', async () => {
  assert.ok(state.shopId && state.prodId);

  // Create QA Route and assign to SALES
  const routeRes = await api('/planned-routes', {
    method: 'POST',
    token: state.adminToken,
    body: {
      routeDate: '2026-12-24',
      name: `${tag} Route 001`,
      salespersonId: state.salesId,
      stops: [{ retailerId: state.shopId, stopSequence: 1 }],
    },
  });
  assert.equal(routeRes.status, 200, JSON.stringify(routeRes.data));
  const routeId = routeRes.data.route.id;

  const pubRes = await api(`/planned-routes/${routeId}/publish`, {
    method: 'POST',
    token: state.adminToken,
    body: {},
  });
  assert.equal(pubRes.status, 200);

  // Sales sees assigned route with QA Shop
  const salesView = await api(`/planned-routes/${routeId}`, { token: state.salesToken });
  assert.equal(salesView.status, 200);
  assert.ok((salesView.data.stops || []).some((s) => s.retailer_id === state.shopId));

  // Sales creates order (qty 2, total 20000 paise)
  const now = Date.now();
  const orderId = `ORD_${tag}`;
  const ordRes = await api('/orders', {
    method: 'POST',
    token: state.salesToken,
    body: {
      order: {
        id: orderId,
        retailerId: state.shopId,
        employeeId: state.salesId,
        status: 'SUBMITTED',
        totalAmountPaise: 20000,
        createdAt: now,
        updatedAt: now,
      },
      items: [
        { id: `${orderId}_i1`, productId: state.prodId, quantity: 2, freeQuantity: 0, pricePaiseAtTime: 10000, isPicked: false },
      ],
      idempotencyKey: `idemp_${orderId}`,
    },
  });
  assert.ok(ordRes.status === 200 || ordRes.status === 201, JSON.stringify(ordRes.data));

  // Admin approves
  const appRes = await api(`/orders/${orderId}/approve`, { method: 'POST', token: state.adminToken, body: {} });
  assert.equal(appRes.status, 200, JSON.stringify(appRes.data));

  // Inventory picks & packs
  assert.equal((await api(`/warehouse/orders/${orderId}/start-picking`, { method: 'POST', token: state.whToken, body: {} })).status, 200);
  assert.equal((await api(`/warehouse/orders/${orderId}/scan-pick`, { method: 'POST', token: state.whToken, body: { barcode: state.prodBarcode } })).status, 200);
  const packRes = await api(`/warehouse/orders/${orderId}/mark-packed`, { method: 'POST', token: state.whToken, body: { cartonsCount: 1 } });
  assert.equal(packRes.status, 200, JSON.stringify(packRes.data));
  assert.equal(packRes.data.status, 'PACKED');

  // Create delivery trip & verify DELIVERY sees it
  const tripRes = await api('/trips', {
    method: 'POST',
    token: state.adminToken,
    body: { driverId: state.delId, orderIds: [orderId], routeArea: `${tag} Area` },
  });
  assert.equal(tripRes.status, 200, JSON.stringify(tripRes.data));
  const tripId = tripRes.data.id || tripRes.data.tripId;

  const activeRes = await api('/trips/active', { token: state.delToken });
  assert.equal(activeRes.status, 200);
  const activeId = activeRes.data.activeTrip?.id || activeRes.data.trip?.id || activeRes.data.id;
  assert.equal(activeId, tripId, 'DELIVERY must see newly assigned QA trip');
});

test('4. Unassigned shop (no beat and no PUBLISHED route) still returns 403 for SALES order', async () => {
  assert.ok(state.prodId);
  const unassignedPhone = `97${String(Date.now()).slice(-8)}`;
  const shopRes = await api('/retailers', {
    method: 'POST',
    token: state.ownerToken,
    body: {
      name: `${tag} Unassigned Shop`,
      ownerName: `${tag} Other Owner`,
      contactNumber: unassignedPhone,
      address: '999 Outside Area',
      creditLimitPaise: 1000000,
    },
  });
  assert.ok(shopRes.status === 200 || shopRes.status === 201, JSON.stringify(shopRes.data));
  const unassignedShopId = shopRes.data.id || shopRes.data.retailer?.id;
  assert.ok(unassignedShopId);

  const now = Date.now();
  const orderId = `ORD_UNASSIGNED_${tag}`;
  const ordRes = await api('/orders', {
    method: 'POST',
    token: state.salesToken,
    body: {
      order: {
        id: orderId,
        retailerId: unassignedShopId,
        employeeId: state.salesId,
        status: 'SUBMITTED',
        totalAmountPaise: 10000,
        createdAt: now,
        updatedAt: now,
      },
      items: [
        { id: `${orderId}_i1`, productId: state.prodId, quantity: 1, freeQuantity: 0, pricePaiseAtTime: 10000, isPicked: false },
      ],
      idempotencyKey: `idemp_${orderId}`,
    },
  });
  assert.equal(ordRes.status, 403, `Expected 403 for unassigned shop order, got ${ordRes.status}: ${JSON.stringify(ordRes.data)}`);
});
