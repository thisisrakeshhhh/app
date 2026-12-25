import { test, before } from 'node:test';
import assert from 'node:assert/strict';

const baseUrl = process.env.ROUTEFLOW_TEST_URL;
if (!baseUrl) {
  throw new Error('Use run-isolated.mjs to execute polyline precision tests');
}

const tokens = {};
let salesUserId;
let retailerIds = [];

async function login(username, password = 'password123') {
  const res = await fetch(`${baseUrl}/auth/login`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ username, password }),
  });
  assert.equal(res.status, 200, `Login failed for ${username}`);
  return res.json();
}

before(async () => {
  const owner = await login('owner');
  tokens.owner = owner.access_token;

  const sales = await login('sales');
  tokens.sales = sales.access_token;
  salesUserId = sales.user?.id || sales.userId;

  const ownerComp2 = await login('owner_comp2');
  tokens.owner_comp2 = ownerComp2.access_token;

  const salesComp2 = await login('sales_comp2');
  tokens.sales_comp2 = salesComp2.access_token;

  const retRes = await fetch(`${baseUrl}/retailers`, {
    headers: { Authorization: `Bearer ${tokens.owner}`, 'X-Test-Runner': 'true' },
  });
  assert.equal(retRes.status, 200);
  const retailers = await retRes.json();
  assert.ok(Array.isArray(retailers) && retailers.length >= 2, 'Need at least 2 seeded retailers');
  retailerIds = retailers.slice(0, 2).map((r) => r.id);
});

test('planned route stores and returns explicit polyline_precision with tenant isolation', async () => {
  const createRes = await fetch(`${baseUrl}/planned-routes`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${tokens.owner}`,
      'Content-Type': 'application/json',
      'X-Test-Runner': 'true',
    },
    body: JSON.stringify({
      routeDate: '2026-10-27',
      name: 'Precision Test Route',
      salespersonId: salesUserId,
      stops: retailerIds.map((id, idx) => ({ retailerId: id, stopSequence: idx + 1 })),
    }),
  });
  assert.equal(createRes.status, 200, await createRes.clone().text());
  const createData = await createRes.json();
  assert.ok(createData.route);
  assert.equal(createData.route.polyline_precision, 6);
  const routeId = createData.route.id;

  const getRes = await fetch(`${baseUrl}/planned-routes/${routeId}`, {
    headers: { Authorization: `Bearer ${tokens.owner}`, 'X-Test-Runner': 'true' },
  });
  assert.equal(getRes.status, 200);
  const getData = await getRes.json();
  assert.equal(getData.route.polyline_precision, 6);

  // Cross-tenant owner cannot read
  const crossTenantRes = await fetch(`${baseUrl}/planned-routes/${routeId}`, {
    headers: { Authorization: `Bearer ${tokens.owner_comp2}`, 'X-Test-Runner': 'true' },
  });
  assert.equal(crossTenantRes.status, 404);

  // Publish and verify assigned salesperson sees polyline_precision
  const pubRes = await fetch(`${baseUrl}/planned-routes/${routeId}/publish`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${tokens.owner}`,
      'Content-Type': 'application/json',
      'X-Test-Runner': 'true',
    },
    body: JSON.stringify({}),
  });
  assert.equal(pubRes.status, 200);

  const salesListRes = await fetch(`${baseUrl}/planned-routes`, {
    headers: { Authorization: `Bearer ${tokens.sales}`, 'X-Test-Runner': 'true' },
  });
  assert.equal(salesListRes.status, 200);
  const salesList = await salesListRes.json();
  const foundRoute = (salesList.routes || []).find((r) => r.id === routeId);
  assert.ok(foundRoute, 'Salesperson must see their own published route');
  assert.equal(foundRoute.polyline_precision, 6);

  // Cross-tenant salesperson cannot read
  const crossSalesRes = await fetch(`${baseUrl}/planned-routes/${routeId}`, {
    headers: { Authorization: `Bearer ${tokens.sales_comp2}`, 'X-Test-Runner': 'true' },
  });
  assert.equal(crossSalesRes.status, 404);
});
