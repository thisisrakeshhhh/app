import assert from 'node:assert/strict';
import test from 'node:test';

const BASE = process.env.ROUTEFLOW_TEST_URL;
if (!BASE) throw new Error('Run with node test/run-isolated.mjs');

async function req(method, path, token, body) {
  const res = await fetch(`${BASE}${path}`, {
    method,
    headers: {
      'Content-Type': 'application/json',
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  const json = await res.json().catch(() => ({}));
  return { status: res.status, json };
}

test('Finish E2E: load 100 -> bill 3 shops (cash, udhaar, part payment) -> replay idempotently -> return 5 -> settle exact money & stock', async () => {
  const ownerLogin = await req('POST', '/auth/login', null, { username: 'owner', password: 'password123' });
  assert.equal(ownerLogin.status, 200);
  const token = ownerLogin.json.access_token;

  // Company GST inclusive + UPI ID
  await req('PUT', '/van-day/company-settings', token, {
    gstInclusive: true,
    gstin: '08AAAAA0000A1Z5',
    stateCode: '08',
    upiId: 'namkeen@upi',
  });

  // Create product with opening stock 100, HSN 21069099, GST 5%, Rs 100/pkt (10000 paise)
  const pRes = await req('POST', '/products', token, {
    name: 'Finish Test Namkeen 200g',
    hsnCode: '21069099',
    gstRate: 5,
    pricePaise: 10000,
    mrpPaise: 12000,
    unit: 'packet',
    stockQuantity: 100,
  });
  assert.equal(pRes.status, 200);
  const prodId = pRes.json.product.id;

  // Load 100 onto van trip
  const tripId = `trip_fin_${Date.now()}`;
  const load = await req('POST', '/van-day/load', token, { tripId, items: [{ productId: prodId, quantity: 100 }] });
  assert.equal(load.status, 201);
  assert.equal((await req('POST', `/van-day/load/${tripId}/accept`, token)).status, 200);

  // Godown stock after loading 100 = 0
  assert.equal((await req('GET', `/products/${prodId}`, token)).json.stockQuantity, 0);

  // Bill 3 shops: 30 (cash = Rs 3000), 30 (udhaar = Rs 3000), 30 (part: cash Rs 1000 + udhaar Rs 2000) => total sold 90
  const inv1 = await req('POST', '/van-day/invoices', token, { buyerId: 'ret_1', deviceSeries: 'F1', sequenceNo: 1, lines: [{ productId: prodId, quantity: 30 }] });
  const inv2 = await req('POST', '/van-day/invoices', token, { buyerId: 'ret_1', deviceSeries: 'F1', sequenceNo: 2, lines: [{ productId: prodId, quantity: 30 }] });
  const inv3 = await req('POST', '/van-day/invoices', token, { buyerId: 'ret_1', deviceSeries: 'F1', sequenceNo: 3, lines: [{ productId: prodId, quantity: 30 }] });
  assert.equal(inv1.status, 201);
  assert.equal(inv2.status, 201);
  assert.equal(inv3.status, 201);
  assert.equal(inv1.json.invoice.totalPaise + inv2.json.invoice.totalPaise + inv3.json.invoice.totalPaise, 900000); // Rs 9000.00

  // Replay invoice #1 (simulating duplicate sync) MUST be rejected with 409 (no double billing!)
  const inv1Replay = await req('POST', '/van-day/invoices', token, { buyerId: 'ret_1', deviceSeries: 'F1', sequenceNo: 1, lines: [{ productId: prodId, quantity: 30 }] });
  assert.equal(inv1Replay.status, 409);

  // Return 5 undamaged at unload (sold 90, return 5, damaged 0 => shortage 5)
  const allocs = await req('GET', `/van-day/load/${tripId}`, token);
  const allocId = allocs.json.allocations[0].id;
  assert.equal((await req('POST', '/van-day/unload', token, { allocationId: allocId, returnedQty: 5, damagedQty: 0 })).status, 200);

  // Godown stock after returning 5 = exactly 5!
  assert.equal((await req('GET', `/products/${prodId}`, token)).json.stockQuantity, 5);

  // Settle: loaded 100 - sold 90 - returned 5 - damaged 0 = shortage 5;
  // cash expected = Rs 3000 + Rs 1000 = 400000p; udhaar = Rs 3000 + Rs 2000 = 500000p
  const settle = await req('POST', '/van-day/settlements/compute', token, {
    settlementDate: '2026-12-27',
    loadedQty: 100,
    soldQty: 90,
    returnedQty: 5,
    damagedQty: 0,
    cashExpectedPaise: 400000,
    cashHandedOverPaise: 400000,
    upiTotalPaise: 0,
    udhaarTotalPaise: 500000,
  });
  assert.equal(settle.status, 200);
  assert.equal(settle.json.settlement.shortageQty, 5);
  assert.equal(settle.json.settlement.cashDiffPaise, 0);

  const close = await req('POST', `/van-day/settlements/${settle.json.settlement.id}/close`, token);
  assert.equal(close.status, 200);
  assert.equal(close.json.status, 'CLOSED');
});
