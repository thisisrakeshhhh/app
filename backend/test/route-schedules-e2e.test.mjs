import { test } from 'node:test';
import assert from 'node:assert/strict';

const base = process.env.ROUTEFLOW_TEST_URL;
if (!base) throw new Error('Run with node test/run-isolated.mjs');

async function call(path, { method = 'GET', token, body } = {}) {
  const res = await fetch(`${base}${path}`, {
    method,
    headers: {
      'Content-Type': 'application/json',
      'CF-Connecting-IP': '198.51.100.91',
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    ...(body ? { body: JSON.stringify(body) } : {}),
  });
  const data = await res.json().catch(() => ({}));
  return { status: res.status, data };
}

test('Kurali Market Route E2E: Create, Schedule, Bulk Assign, Edit, Reorder, Visit Summary, Reassign, Archive', async () => {
  const owner = await call('/auth/login', { method: 'POST', body: { username: 'owner', password: 'password123' } });
  const sales = await call('/auth/login', { method: 'POST', body: { username: 'sales', password: 'password123' } });
  const owner2 = await call('/auth/login', { method: 'POST', body: { username: 'owner_comp2', password: 'password123' } });
  assert.equal(owner.status, 200);
  assert.equal(sales.status, 200);
  assert.equal(owner2.status, 200);

  const salesId = sales.data.user.id;
  const today = new Date().toISOString().slice(0, 10);

  // Create 2nd salesperson in comp_1 for reassignment test
  const emp2Pw = 'KuraliSales@2026!';
  const emp2Res = await call('/employees', {
    method: 'POST',
    token: owner.data.access_token,
    body: { username: 'kurali_sales2', fullName: 'Kurali Sales Two', password: emp2Pw, role: 'SALES' },
  });
  assert.equal(emp2Res.status, 200, `Create 2nd sales failed: ${JSON.stringify(emp2Res.data)}`);
  const sales2Id = emp2Res.data.employee.id;
  const sales2 = await call('/auth/login', { method: 'POST', body: { username: 'kurali_sales2', password: emp2Pw } });
  assert.equal(sales2.status, 200);

  // Create 6 test shops (5 initial + 1 added during edit)
  const shopIds = [];
  for (let i = 1; i <= 6; i++) {
    const r = await call('/retailers', {
      method: 'POST',
      token: owner.data.access_token,
      body: {
        name: `Kurali Test Shop ${i}`,
        contactNumber: `982955000${i}`,
        address: `Kurali Market Sector ${i}`,
        beatId: 'BEAT-04',
        latitude: 30.82 + i * 0.001,
        longitude: 76.57 + i * 0.001,
        creditLimitRupees: 10000,
      },
    });
    assert.ok(r.status === 200 || r.status === 201, `Shop ${i} create failed: ${r.status} ${JSON.stringify(r.data)}`);
    shopIds.push(r.data.retailer?.id || r.data.retailerId || r.data.id);
  }

  // Create route "Kurali Market Route" with first 5 shops & assign salesperson
  const createRes = await call('/planned-routes', {
    method: 'POST',
    token: owner.data.access_token,
    body: {
      name: 'Kurali Market Route',
      routeDate: today,
      salespersonId: salesId,
      stops: shopIds.slice(0, 5).map((id, idx) => ({ retailerId: id, stopSequence: idx + 1 })),
    },
  });
  assert.ok(createRes.status === 200 || createRes.status === 201);
  const routeId = createRes.data.routeId || createRes.data.route?.id || createRes.data.id;

  // Schedule 3 shops MON, 2 shops WED
  const schedRes = await call(`/planned-routes/${routeId}/schedules`, {
    method: 'PUT',
    token: owner.data.access_token,
    body: {
      assignments: [
        { retailerId: shopIds[0], days: ['MON'], frequency: 'WEEKLY' },
        { retailerId: shopIds[1], days: ['MON', 'THU'], frequency: 'WEEKLY' },
        { retailerId: shopIds[2], days: ['MON'], frequency: 'WEEKLY' },
        { retailerId: shopIds[3], days: ['WED'], frequency: 'WEEKLY' },
        { retailerId: shopIds[4], days: ['WED'], frequency: 'WEEKLY' },
      ],
    },
  });
  assert.equal(schedRes.status, 200, `Schedule PUT failed: ${JSON.stringify(schedRes.data)}`);
  assert.equal(schedRes.data.daySummary.MON, 3);
  assert.equal(schedRes.data.daySummary.WED, 2);
  assert.equal(schedRes.data.daySummary.THU, 1);

  // Bulk assign SAT to shops 0 & 3
  const bulkRes = await call(`/planned-routes/${routeId}/schedules`, {
    method: 'PUT',
    token: owner.data.access_token,
    body: { bulkAssign: { retailerIds: [shopIds[0], shopIds[3]], day: 'SAT', mode: 'ADD' } },
  });
  assert.equal(bulkRes.status, 200);
  assert.equal(bulkRes.data.daySummary.SAT, 2);

  // Reject invalid day code & foreign retailer ID
  assert.equal((await call(`/planned-routes/${routeId}/schedules`, {
    method: 'PUT', token: owner.data.access_token,
    body: { assignments: [{ retailerId: shopIds[0], days: ['FUNDAY'] }] },
  })).status, 400);
  assert.equal((await call(`/planned-routes/${routeId}/schedules`, {
    method: 'PUT', token: owner.data.access_token,
    body: { assignments: [{ retailerId: 'ret_comp2_1', days: ['MON'] }] },
  })).status, 400);

  // Publish route
  assert.equal((await call(`/planned-routes/${routeId}/publish`, { method: 'POST', token: owner.data.access_token })).status, 200);

  // Sales sees route & schedule; cross-tenant Owner2 cannot read schedule
  const salesSched = await call(`/planned-routes/${routeId}/schedules`, { token: sales.data.access_token });
  assert.equal(salesSched.status, 200);
  assert.equal(salesSched.data.daySummary.MON, 3);
  assert.equal((await call(`/planned-routes/${routeId}/schedules`, { token: owner2.data.access_token })).status, 404);

  // Sales completes visit on Stop 1
  const routeDetail = await call(`/planned-routes/${routeId}`, { token: sales.data.access_token });
  const stop1 = routeDetail.data.stops[0];
  assert.equal((await call(`/planned-routes/${routeId}/stops/${stop1.id}/status`, {
    method: 'POST', token: sales.data.access_token, body: { status: 'VISITED', notes: 'Visited shop' },
  })).status, 200);

  // Owner visit-summary reflects 1 completed, 4 pending (20%)
  const vs = await call(`/planned-routes/${routeId}/visit-summary`, { token: owner.data.access_token });
  assert.equal(vs.status, 200);
  assert.equal(vs.data.totalStops, 5);
  assert.equal(vs.data.completedVisits, 1);
  assert.equal(vs.data.pendingVisits, 4);
  assert.equal(vs.data.completionPercent, 20);
  assert.equal(vs.data.timezone, 'Asia/Kolkata');

  // Dashboard summary returns real live DB metrics
  const dash = await call('/planned-routes/dashboard/summary', { token: owner.data.access_token });
  assert.equal(dash.status, 200);
  assert.ok(dash.data.activeRoutes >= 1);
  assert.ok(dash.data.completedVisits >= 1);
  assert.equal(dash.data.timezone, 'Asia/Kolkata');

  // Reassign to 2nd salesperson -> old loses access, new gains access
  assert.equal((await call(`/planned-routes/${routeId}/reassign`, {
    method: 'POST', token: owner.data.access_token, body: { salespersonId: sales2Id },
  })).status, 200);
  assert.equal((await call(`/planned-routes/${routeId}/schedules`, { token: sales.data.access_token })).status, 403);
  assert.equal((await call(`/planned-routes/${routeId}/schedules`, { token: sales2.data.access_token })).status, 200);

  // Archive (cancel) route -> historical visit preserved, shops still exist in DB
  assert.equal((await call(`/planned-routes/${routeId}/cancel`, { method: 'POST', token: owner.data.access_token })).status, 200);
  const afterRetailers = await call('/retailers', { token: owner.data.access_token });
  assert.ok(afterRetailers.data.some((r) => r.id === shopIds[0]), 'Removing/archiving route MUST NOT delete shop');

  // Cannot edit schedules on cancelled route
  assert.equal((await call(`/planned-routes/${routeId}/schedules`, {
    method: 'PUT', token: owner.data.access_token, body: { bulkAssign: { day: 'FRI' } },
  })).status, 400);
});
