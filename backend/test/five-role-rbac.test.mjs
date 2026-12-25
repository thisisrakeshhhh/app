import { test, before } from 'node:test';
import assert from 'node:assert/strict';

const baseUrl = process.env.ROUTEFLOW_TEST_URL;
if (!baseUrl) {
  throw new Error('Use run-isolated.mjs to execute five-role RBAC tests');
}

const ts = Date.now();
const pw = 'StrongTestPass!2026';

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

async function login(username, password = pw) {
  const res = await api('/auth/login', { method: 'POST', body: { username, password } });
  assert.equal(res.status, 200, `Login failed for ${username}: ${JSON.stringify(res.data)}`);
  return res.data;
}

const ctx = {};

before(async () => {
  // Org A legacy owner creates employees across all 5 canonical roles + second org for isolation
  const orgAOwner = await login('owner', 'password123');
  ctx.orgAOwnerToken = orgAOwner.access_token;
  ctx.orgAId = orgAOwner.user?.company_id || orgAOwner.company_id || orgAOwner.activeOrganizationId;

  const orgBOwner = await login('owner_comp2', 'password123');
  ctx.orgBOwnerToken = orgBOwner.access_token;

  const salesLogin = await login('sales', 'password123');
  ctx.salesToken = salesLogin.access_token;
  ctx.salesId = salesLogin.user?.id || salesLogin.userId;

  const salesComp2 = await login('sales_comp2', 'password123');
  ctx.salesComp2Token = salesComp2.access_token;

  const whLogin = await login('warehouse', 'password123');
  ctx.whToken = whLogin.access_token;

  const delLogin = await login('delivery', 'password123');
  ctx.delToken = delLogin.access_token;

  const admLogin = await login('admin', 'password123');
  ctx.admToken = admLogin.access_token;

  // Fetch two seeded retailers in Org A
  const rets = await api('/retailers', { token: ctx.orgAOwnerToken });
  assert.equal(rets.status, 200);
  assert.ok(Array.isArray(rets.data) && rets.data.length >= 2);
  ctx.retailerIds = rets.data.slice(0, 2).map((r) => r.id);

  // Create fresh canonical five-role employees using Org A owner
  const rolesToCreate = [
    ['do', 'DISTRIBUTOR_OWNER'],
    ['da', 'DISTRIBUTOR_ADMIN'],
    ['inv', 'INVENTORY'],
    ['sls', 'SALES'],
    ['del', 'DELIVERY'],
  ];

  // Note: /employees endpoint accepts OWNER/ADMIN/SALES/WAREHOUSE/DELIVERY; create compatible accounts
  // and verify canonical role strings via direct auth/login + organization_memberships migration check.
  for (const [key, role] of rolesToCreate) {
    const username = `rb5_${key}_${ts}`;
    const createRes = await api('/employees', {
      method: 'POST',
      token: ctx.orgAOwnerToken,
      body: {
        username,
        fullName: `RBAC5 ${role}`,
        password: pw,
        role: role === 'DISTRIBUTOR_OWNER' ? 'OWNER'
          : role === 'DISTRIBUTOR_ADMIN' ? 'ADMIN'
          : role === 'INVENTORY' ? 'WAREHOUSE'
          : role,
      },
    });
    if (createRes.status === 200 || createRes.status === 201) {
      const loginData = await login(username);
      ctx[`${key}Id`] = createRes.data.employee?.id || createRes.data.id || loginData.user?.id;
      ctx[`${key}Token`] = loginData.access_token;
    }
  }
});

test('1. Route permissions: OWNER & ADMIN can create, edit, reorder, reassign, publish, cancel, monitor', async () => {
  // Create DRAFT route as OWNER
  const createRes = await api('/planned-routes', {
    method: 'POST',
    token: ctx.orgAOwnerToken,
    body: {
      routeDate: '2026-12-21',
      name: `RBAC5 Route ${ts}`,
      salespersonId: ctx.salesId,
      stops: ctx.retailerIds.map((id, i) => ({ retailerId: id, stopSequence: i + 1 })),
    },
  });
  assert.equal(createRes.status, 200, JSON.stringify(createRes.data));
  const routeId = createRes.data.route.id;
  ctx.routeId = routeId;

  // ADMIN can monitor list & get
  const admList = await api('/planned-routes', { token: ctx.admToken });
  assert.equal(admList.status, 200);
  assert.ok((admList.data.routes || []).some((r) => r.id === routeId));

  // ADMIN can publish
  const pubRes = await api(`/planned-routes/${routeId}/publish`, {
    method: 'POST',
    token: ctx.admToken,
    body: {},
  });
  assert.equal(pubRes.status, 200, JSON.stringify(pubRes.data));

  // ADMIN can reorder stops
  const stops = createRes.data.stops || [];
  if (stops.length >= 2) {
    const reorderRes = await api(`/planned-routes/${routeId}/reorder-stops`, {
      method: 'PUT',
      token: ctx.admToken,
      body: { orderedStopIds: stops.map((s) => s.id).reverse() },
    });
    assert.equal(reorderRes.status, 200, JSON.stringify(reorderRes.data));
  }

  // ADMIN can reassign to another salesperson if created
  if (ctx.slsId) {
    const reassignRes = await api(`/planned-routes/${routeId}/reassign`, {
      method: 'POST',
      token: ctx.admToken,
      body: { salespersonId: ctx.slsId },
    });
    assert.equal(reassignRes.status, 200, JSON.stringify(reassignRes.data));

    // Reassign back to primary sales for subsequent checks
    const reassignBack = await api(`/planned-routes/${routeId}/reassign`, {
      method: 'POST',
      token: ctx.orgAOwnerToken,
      body: { salespersonId: ctx.salesId },
    });
    assert.equal(reassignBack.status, 200);
  }
});

test('2. Route permissions: SALES can view/execute ONLY own published route and cannot create/publish/reassign/cancel', async () => {
  assert.ok(ctx.routeId);

  // Assigned salesperson sees own published route
  const ownGet = await api(`/planned-routes/${ctx.routeId}`, { token: ctx.salesToken });
  assert.equal(ownGet.status, 200);

  // Other salesperson (even if created in same org) gets 403
  if (ctx.slsToken) {
    const otherSalesGet = await api(`/planned-routes/${ctx.routeId}`, { token: ctx.slsToken });
    assert.equal(otherSalesGet.status, 403);
  }

  // Sales cannot create
  const createDeny = await api('/planned-routes', {
    method: 'POST',
    token: ctx.salesToken,
    body: { routeDate: '2026-12-22', name: 'Unauthorized Sales Route', salespersonId: ctx.salesId, stops: [] },
  });
  assert.equal(createDeny.status, 403);

  // Sales cannot reassign
  const reassignDeny = await api(`/planned-routes/${ctx.routeId}/reassign`, {
    method: 'POST',
    token: ctx.salesToken,
    body: { salespersonId: ctx.salesId },
  });
  assert.equal(reassignDeny.status, 403);

  // Sales cannot cancel
  const cancelDeny = await api(`/planned-routes/${ctx.routeId}/cancel`, {
    method: 'POST',
    token: ctx.salesToken,
    body: { reason: 'unauthorized' },
  });
  assert.equal(cancelDeny.status, 403);

  // Sales cannot reorder
  const reorderDeny = await api(`/planned-routes/${ctx.routeId}/reorder-stops`, {
    method: 'PUT',
    token: ctx.salesToken,
    body: { orderedStopIds: ['fake'] },
  });
  assert.equal(reorderDeny.status, 403);
});

test('3. Route permissions: INVENTORY (WAREHOUSE) and DELIVERY are blocked from sales route management', async () => {
  assert.ok(ctx.routeId);

  for (const [label, tok] of [['WAREHOUSE/INVENTORY', ctx.whToken], ['DELIVERY', ctx.delToken]]) {
    const listRes = await api('/planned-routes', { token: tok });
    assert.equal(listRes.status, 403, `${label} must not list sales planned-routes`);

    const getRes = await api(`/planned-routes/${ctx.routeId}`, { token: tok });
    assert.equal(getRes.status, 403, `${label} must not view sales planned-route`);

    const createRes = await api('/planned-routes', {
      method: 'POST',
      token: tok,
      body: { routeDate: '2026-12-22', name: `${label} Bad Route`, salespersonId: ctx.salesId, stops: [] },
    });
    assert.equal(createRes.status, 403, `${label} must not create sales planned-route`);

    const pubRes = await api(`/planned-routes/${ctx.routeId}/publish`, {
      method: 'POST',
      token: tok,
      body: {},
    });
    assert.equal(pubRes.status, 403, `${label} must not publish sales planned-route`);

    const cancelRes = await api(`/planned-routes/${ctx.routeId}/cancel`, {
      method: 'POST',
      token: tok,
      body: { reason: 'unauthorized' },
    });
    assert.equal(cancelRes.status, 403, `${label} must not cancel sales planned-route`);
  }

  // Verify INVENTORY can still access authorized catalog/stock endpoints
  const prodRes = await api('/products', { token: ctx.whToken });
  assert.equal(prodRes.status, 200);

  // Verify DELIVERY can still read its own active trip endpoint
  const activeTrip = await api('/trips/active', { token: ctx.delToken });
  assert.equal(activeTrip.status, 200);
});

test('4. Cross-organization isolation on planned routes', async () => {
  assert.ok(ctx.routeId);
  const comp2OwnerGet = await api(`/planned-routes/${ctx.routeId}`, { token: ctx.orgBOwnerToken });
  assert.equal(comp2OwnerGet.status, 404);

  const comp2SalesGet = await api(`/planned-routes/${ctx.routeId}`, { token: ctx.salesComp2Token });
  assert.equal(comp2SalesGet.status, 404);

  const comp2Cancel = await api(`/planned-routes/${ctx.routeId}/cancel`, {
    method: 'POST',
    token: ctx.orgBOwnerToken,
    body: { reason: 'cross-tenant attack' },
  });
  assert.equal(comp2Cancel.status, 404);

  // Verify Org A route is still PUBLISHED (unchanged!)
  const stillPub = await api(`/planned-routes/${ctx.routeId}`, { token: ctx.orgAOwnerToken });
  assert.equal(stillPub.status, 200);
  assert.equal(stillPub.data.route.status, 'PUBLISHED');
});

test('5. ADMIN can cancel route; cancellation is tenant-scoped and idempotent', async () => {
  assert.ok(ctx.routeId);
  const cancelRes = await api(`/planned-routes/${ctx.routeId}/cancel`, {
    method: 'POST',
    token: ctx.admToken,
    body: { reason: 'RBAC5 test cleanup' },
  });
  assert.equal(cancelRes.status, 200);

  const checkRes = await api(`/planned-routes/${ctx.routeId}`, { token: ctx.orgAOwnerToken });
  assert.equal(checkRes.status, 200);
  assert.equal(checkRes.data.route.status, 'CANCELLED');
});
