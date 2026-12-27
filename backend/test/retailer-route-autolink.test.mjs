import { test, describe, before } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';

const BASE = process.env.ROUTEFLOW_TEST_URL;
if (!BASE) throw new Error('Run with node test/run-isolated.mjs');

const RUN = Date.now().toString().slice(-6);

async function req(method, path, token, body) {
  const res = await fetch(`${BASE}${path}`, {
    method,
    headers: {
      'Content-Type': 'application/json',
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    ...(body !== undefined ? { body: JSON.stringify(body) } : {}),
  });
  const text = await res.text();
  let json = null;
  try { json = JSON.parse(text); } catch {}
  return { status: res.status, json, text };
}

describe('Retailer auto-attach to active route, no BEAT-04 default & reassignment', () => {
  let ownerToken, salesAToken, salesBToken, salesAId, salesBId, seedShopId, routeId;

  before(async () => {
    const o = await req('POST', '/auth/login', null, { username: 'owner', password: 'password123' });
    assert.equal(o.status, 200);
    ownerToken = o.json.access_token;

    const eA = await req('POST', '/employees', ownerToken, {
      fullName: 'AutoLink Sales A',
      username: `al_a_${RUN}`,
      password: 'Password123!',
      role: 'SALES',
    });
    assert.equal(eA.status, 200);
    salesAId = eA.json.employee.id;

    const eB = await req('POST', '/employees', ownerToken, {
      fullName: 'AutoLink Sales B',
      username: `al_b_${RUN}`,
      password: 'Password123!',
      role: 'SALES',
    });
    assert.equal(eB.status, 200);
    salesBId = eB.json.employee.id;

    salesAToken = (await req('POST', '/auth/login', null, { username: `al_a_${RUN}`, password: 'Password123!' })).json.access_token;
    salesBToken = (await req('POST', '/auth/login', null, { username: `al_b_${RUN}`, password: 'Password123!' })).json.access_token;

    // Owner creates a shop with no beatId -> MUST NOT silently get BEAT-04!
    const s = await req('POST', '/retailers', ownerToken, {
      name: `Owner Route Shop ${RUN}`,
      contactNumber: `98${RUN.padStart(8, '0').slice(0, 8)}`,
      latitude: 26.2389,
      longitude: 73.0243,
    });
    assert.equal(s.status, 200, s.text);
    assert.equal(s.json.retailer.beatId, '', 'Owner shop without beatId must NOT default to BEAT-04');
    seedShopId = s.json.retailer.id;
  });

  test('Salesman without route gets warning & no BEAT-04; with route gets auto-attached online & offline; reassign transfers visibility', async () => {
    // 1. Sales A has NO assigned route yet -> shop saved, beatId='', routeAttached=false, warning returned
    const noRouteShop = await req('POST', '/retailers', salesAToken, {
      name: `NoRoute Shop ${RUN}`,
      contactNumber: `97${RUN.padStart(8, '0').slice(0, 8)}`,
    });
    assert.equal(noRouteShop.status, 200, noRouteShop.text);
    assert.equal(noRouteShop.json.retailer.beatId, '', 'Must NOT silently assign BEAT-04');
    assert.equal(noRouteShop.json.routeAttached, false);
    assert.ok(String(noRouteShop.json.routeWarning || '').includes('No active assigned route'));

    // 2. Owner creates planned route with seedShop, assigns Sales A, publishes
    const rt = await req('POST', '/planned-routes', ownerToken, {
      name: `AutoLink Route ${RUN}`,
      routeDate: new Date(Date.now() + 19800000).toISOString().slice(0, 10),
      salespersonId: salesAId,
      stops: [{ retailerId: seedShopId, latitude: 26.2389, longitude: 73.0243 }],
    });
    assert.ok(rt.status === 200 || rt.status === 201, rt.text);
    routeId = rt.json.route?.id || rt.json.id;

    const pub = await req('POST', `/planned-routes/${routeId}/publish`, ownerToken, {});
    assert.equal(pub.status, 200, pub.text);

    // 3. Sales A adds a shop ONLINE -> auto-attached as stop #2 on his active route
    const onShop = await req('POST', '/retailers', salesAToken, {
      name: `SalesA Online Shop ${RUN}`,
      contactNumber: `96${RUN.padStart(8, '0').slice(0, 8)}`,
      latitude: 26.24,
      longitude: 73.03,
    });
    assert.equal(onShop.status, 200, onShop.text);
    assert.equal(onShop.json.routeAttached, true);
    assert.equal(onShop.json.assignedRouteId, routeId);

    // 4. Sales A adds a shop OFFLINE (POST /sync/push CREATE_RETAILER) -> auto-attached as stop #3
    const offRes = await req('POST', '/sync/push', salesAToken, {
      mutations: [{
        mutationId: `m_ret_${RUN}`,
        idempotencyKey: `idem_ret_${crypto.randomUUID()}`,
        mutationType: 'CREATE_RETAILER',
        sequenceOrder: 1,
        payload: {
          name: `SalesA Offline Shop ${RUN}`,
          phone: `95${RUN.padStart(8, '0').slice(0, 8)}`,
          classType: 'NEW',
          defaultCreditLimitPaise: 0,
          latitude: 26.25,
          longitude: 73.04,
        },
      }],
    });
    assert.equal(offRes.status, 200, offRes.text);
    assert.equal(offRes.json.results[0].status, 'COMMITTED', offRes.text);
    assert.equal(offRes.json.results[0].routeAttached, true);
    assert.equal(offRes.json.results[0].assignedRouteId, routeId);

    // Verify route now has EXACTLY 3 unique stops
    const detailA = await req('GET', `/planned-routes/${routeId}`, ownerToken);
    assert.equal(detailA.status, 200, detailA.text);
    assert.equal(detailA.json.stops.length, 3, 'Route must have seed + online + offline = 3 unique stops');

    // 5. Reassign route from Sales A -> Sales B: B sees route, A does NOT
    const reassign = await req('POST', `/planned-routes/${routeId}/reassign`, ownerToken, {
      salespersonId: salesBId,
      reason: 'AutoLink reassignment verification',
    });
    assert.equal(reassign.status, 200, reassign.text);

    const routesA = await req('GET', '/planned-routes', salesAToken);
    const routesB = await req('GET', '/planned-routes', salesBToken);
    const idsA = (routesA.json.routes || []).map(r => r.id);
    const idsB = (routesB.json.routes || []).map(r => r.id);
    assert.ok(!idsA.includes(routeId), 'Sales A must NOT see reassigned route');
    assert.ok(idsB.includes(routeId), 'Sales B MUST see reassigned route');
  });
});
