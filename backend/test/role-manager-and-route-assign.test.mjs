import { test, before } from 'node:test';
import assert from 'node:assert/strict';

const baseUrl = process.env.ROUTEFLOW_TEST_URL;
if (!baseUrl) {
  throw new Error('Use run-isolated.mjs to execute role manager & route assignment tests');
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
  const owner = await login('owner');
  ctx.ownerToken = owner.access_token;

  const admin = await login('admin');
  ctx.adminToken = admin.access_token;

  const sales = await login('sales');
  ctx.salesToken = sales.access_token;
  ctx.salesId = sales.user?.id || sales.userId;

  const wh = await login('warehouse');
  ctx.whToken = wh.access_token;
  ctx.whId = wh.user?.id || wh.userId;

  const del = await login('delivery');
  ctx.delToken = del.access_token;
  ctx.delId = del.user?.id || del.userId;

  const ownerB = await login('owner_comp2');
  ctx.ownerBToken = ownerB.access_token;

  const salesB = await login('sales_comp2');
  ctx.salesBId = salesB.user?.id || salesB.userId;

  const rets = await api('/retailers', { token: ctx.ownerToken });
  assert.equal(rets.status, 200);
  ctx.retailerIds = rets.data.slice(0, 2).map((r) => r.id);

  // Create a second delivery employee in Org A so we can test reassignment
  const d2User = `del2_${Date.now()}`;
  const d2Pw = 'StrongTestPass!2026';
  const d2Create = await api('/employees', {
    method: 'POST',
    token: ctx.ownerToken,
    body: { username: d2User, fullName: 'Second Driver', password: d2Pw, role: 'DELIVERY' },
  });
  if (d2Create.status === 200 || d2Create.status === 201) {
    const d2Login = await login(d2User, d2Pw);
    ctx.del2Token = d2Login.access_token;
    ctx.del2Id = d2Create.data.employee?.id || d2Create.data.id || d2Login.user?.id;
  }
});

test('Role Manager: list excludes Owner/Admin/Route, supports custom CRUD, protects system roles', async () => {
  // List roles: must exclude DISTRIBUTOR_OWNER, DISTRIBUTOR_ADMIN, and ROUTE_MANAGER
  const listRes = await api('/roles', { token: ctx.ownerToken });
  assert.equal(listRes.status, 200);
  const codes = (listRes.data.roles || []).map((r) => r.code);
  for (const c of ['SALES', 'INVENTORY', 'DELIVERY']) {
    assert.ok(codes.includes(c), `Missing assignable standard role ${c}`);
  }
  for (const hidden of ['DISTRIBUTOR_OWNER', 'DISTRIBUTOR_ADMIN', 'ROUTE_MANAGER', 'ROUTE']) {
    assert.ok(!codes.includes(hidden), `Role ${hidden} must NOT appear in Role Manager CRUD list`);
  }

  // Reject ROUTE role creation
  const badRouteRole = await api('/roles', {
    method: 'POST',
    token: ctx.ownerToken,
    body: { name: 'Route Manager', code: 'ROUTE' },
  });
  assert.equal(badRouteRole.status, 400);

  // Create custom role
  const createRes = await api('/roles', {
    method: 'POST',
    token: ctx.adminToken,
    body: { name: 'Godown Helper', code: 'GODOWN_HELPER', description: 'Assists with loading' },
  });
  assert.equal(createRes.status, 201, JSON.stringify(createRes.data));
  const customId = createRes.data.role.id;

  // Duplicate rejected
  const dupRes = await api('/roles', {
    method: 'POST',
    token: ctx.ownerToken,
    body: { name: 'Godown Helper Dup', code: 'GODOWN_HELPER' },
  });
  assert.equal(dupRes.status, 409);

  // Edit custom role
  const editRes = await api(`/roles/${customId}`, {
    method: 'PUT',
    token: ctx.ownerToken,
    body: { name: 'Loading Assistant', description: 'Updated description' },
  });
  assert.equal(editRes.status, 200);
  assert.equal(editRes.data.role.name, 'Loading Assistant');

  // Cannot delete protected DISTRIBUTOR_OWNER directly by ID
  const delOwner = await api('/roles/role_comp_1_distributor_owner', { method: 'DELETE', token: ctx.ownerToken });
  assert.ok(delOwner.status === 404 || delOwner.status === 409);

  // Cross-org cannot edit or delete Org A's role
  const crossEdit = await api(`/roles/${customId}`, {
    method: 'PUT',
    token: ctx.ownerBToken,
    body: { name: 'Hacked Role' },
  });
  assert.equal(crossEdit.status, 404);
  const crossDel = await api(`/roles/${customId}`, { method: 'DELETE', token: ctx.ownerBToken });
  assert.equal(crossDel.status, 404);

  // Unauthorized roles blocked
  for (const tok of [ctx.salesToken, ctx.whToken, ctx.delToken]) {
    const r = await api('/roles', { token: tok });
    assert.equal(r.status, 403);
    const c = await api('/roles', { method: 'POST', token: tok, body: { name: 'Bad', code: 'BAD_ROLE' } });
    assert.equal(c.status, 403);
  }

  // Delete unused custom role
  const delRes = await api(`/roles/${customId}`, { method: 'DELETE', token: ctx.ownerToken });
  assert.equal(delRes.status, 200);
});

test('Route Assignment: sales route assignment rejects invalid roles and cross-org employees', async () => {
  const created = await api('/planned-routes', {
    method: 'POST',
    token: ctx.ownerToken,
    body: {
      routeDate: '2026-12-23',
      name: `Assign Test Route ${Date.now()}`,
      salespersonId: ctx.salesId,
      stops: ctx.retailerIds.map((id, i) => ({ retailerId: id, stopSequence: i + 1 })),
    },
  });
  assert.equal(created.status, 200);
  const routeId = created.data.route.id;

  await api(`/planned-routes/${routeId}/publish`, { method: 'POST', token: ctx.ownerToken, body: {} });

  // Salesperson sees assigned route
  const salesView = await api(`/planned-routes/${routeId}`, { token: ctx.salesToken });
  assert.equal(salesView.status, 200);

  // Reject INVENTORY / WAREHOUSE on sales route
  const invAssign = await api(`/planned-routes/${routeId}/reassign`, {
    method: 'POST',
    token: ctx.ownerToken,
    body: { salespersonId: ctx.whId },
  });
  assert.equal(invAssign.status, 400);

  // Reject DELIVERY on sales route
  const delAssign = await api(`/planned-routes/${routeId}/reassign`, {
    method: 'POST',
    token: ctx.ownerToken,
    body: { salespersonId: ctx.delId },
  });
  assert.equal(delAssign.status, 400);

  // Reject cross-organization salesperson
  const crossAssign = await api(`/planned-routes/${routeId}/reassign`, {
    method: 'POST',
    token: ctx.ownerToken,
    body: { salespersonId: ctx.salesBId },
  });
  assert.equal(crossAssign.status, 404);

  // Unauthorized roles cannot reassign
  for (const tok of [ctx.salesToken, ctx.whToken, ctx.delToken]) {
    const deny = await api(`/planned-routes/${routeId}/reassign`, {
      method: 'POST',
      token: tok,
      body: { salespersonId: ctx.salesId },
    });
    assert.equal(deny.status, 403);
  }
});

test('Route Assignment: delivery trip assignment validates DELIVERY role and tenant isolation', async () => {
  // Fetch an existing PACKED order in Org A or create one with a seeded product
  const ordersRes = await api('/orders', { token: ctx.ownerToken });
  const existingOrders = Array.isArray(ordersRes.data) ? ordersRes.data : (ordersRes.data.orders || []);
  let orderId = existingOrders.find((o) => o.status === 'PACKED')?.id;

  if (!orderId) {
    const prodRes = await api('/products', { token: ctx.ownerToken });
    const prods = Array.isArray(prodRes.data) ? prodRes.data : (prodRes.data.products || prodRes.data.data || []);
    const prod = prods.find((p) => p.id === 'P1') || prods[0];
    assert.ok(prod, `Need at least one product in Org A; got ${JSON.stringify(prodRes.data)}`);
    const now = Date.now();
    const newId = `ORD_RM_${now}`;
    const pricePaise = prod.pricePaise || prod.price_paise || 10000;
    const ord = await api('/orders', {
      method: 'POST',
      token: ctx.salesToken,
      body: {
        order: {
          id: newId,
          retailerId: ctx.retailerIds[0],
          employeeId: ctx.salesId,
          status: 'SUBMITTED',
          totalAmountPaise: pricePaise,
          createdAt: now,
          updatedAt: now,
        },
        items: [
          { id: `${newId}_item`, productId: prod.id, quantity: 1, freeQuantity: 0, pricePaiseAtTime: pricePaise, isPicked: false },
        ],
        idempotencyKey: `idemp_${newId}`,
      },
    });
    assert.ok(ord.status === 200 || ord.status === 201, `Failed to create test order: ${JSON.stringify(ord.data)}`);
    orderId = ord.data.orderId || ord.data.id || newId;

    // Move order to PACKED via normal lifecycle so POST /trips accepts it
    const barcode = prod.barcode || '8901030000099';
    if (!prod.barcode) {
      await api(`/products/${prod.id}`, { method: 'PUT', token: ctx.ownerToken, body: { ...prod, barcode } });
    }
    assert.equal((await api(`/orders/${orderId}/approve`, { method: 'POST', token: ctx.ownerToken, body: {} })).status, 200);
    assert.equal((await api(`/warehouse/orders/${orderId}/start-picking`, { method: 'POST', token: ctx.whToken, body: {} })).status, 200);
    const pickRes = await api(`/warehouse/orders/${orderId}/scan-pick`, { method: 'POST', token: ctx.whToken, body: { barcode } });
    assert.equal(pickRes.status, 200, `Scan-pick failed: ${JSON.stringify(pickRes.data)}`);
    const packRes = await api(`/warehouse/orders/${orderId}/mark-packed`, { method: 'POST', token: ctx.whToken, body: { cartonsCount: 1 } });
    assert.equal(packRes.status, 200, `Pack failed: ${JSON.stringify(packRes.data)}`);
  }
  assert.ok(orderId, 'Need at least one order in Org A to create a delivery trip');

  const tripRes = await api('/trips', {
    method: 'POST',
    token: ctx.ownerToken,
    body: { driverId: ctx.delId, orderIds: [orderId], routeArea: 'Delivery Test Area' },
  });
  assert.equal(tripRes.status, 200, JSON.stringify(tripRes.data));
  const tripId = tripRes.data.id || tripRes.data.tripId;

  // Reject SALES on delivery trip
  const salesAssign = await api(`/trips/${tripId}/assign`, {
    method: 'POST',
    token: ctx.ownerToken,
    body: { driverId: ctx.salesId },
  });
  assert.equal(salesAssign.status, 400);

  // Reject INVENTORY / WAREHOUSE on delivery trip
  const whAssign = await api(`/trips/${tripId}/assign`, {
    method: 'POST',
    token: ctx.ownerToken,
    body: { driverId: ctx.whId },
  });
  assert.equal(whAssign.status, 400);

  // Reject cross-org employee
  const crossAssign = await api(`/trips/${tripId}/assign`, {
    method: 'POST',
    token: ctx.ownerToken,
    body: { driverId: ctx.salesBId },
  });
  assert.equal(crossAssign.status, 404);

  // Unauthorized roles cannot assign delivery trip
  for (const tok of [ctx.salesToken, ctx.whToken, ctx.delToken]) {
    const deny = await api(`/trips/${tripId}/assign`, {
      method: 'POST',
      token: tok,
      body: { driverId: ctx.delId },
    });
    assert.equal(deny.status, 403);
  }

  // Reassign to valid second DELIVERY employee (if created) and verify they see it
  if (ctx.del2Id && ctx.del2Token) {
    const okAssign = await api(`/trips/${tripId}/assign`, {
      method: 'POST',
      token: ctx.adminToken,
      body: { driverId: ctx.del2Id },
    });
    assert.equal(okAssign.status, 200, JSON.stringify(okAssign.data));

    const active = await api('/trips/active', { token: ctx.del2Token });
    assert.equal(active.status, 200);
    const activeId = active.data.activeTrip?.id || active.data.trip?.id || active.data.id;
    assert.equal(activeId, tripId, `Expected active trip ${tripId}, got ${JSON.stringify(active.data)}`);
  }
});
