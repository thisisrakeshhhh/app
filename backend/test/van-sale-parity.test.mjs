import { test, describe, before } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';

const baseUrl = process.env.ROUTEFLOW_TEST_URL;
if (!baseUrl) throw new Error('Run with node test/run-isolated.mjs');

const RUN = Date.now().toString().slice(-6);

async function req(path, { method = 'GET', token, body } = {}) {
  const res = await fetch(`${baseUrl}${path}`, {
    method,
    headers: {
      'Content-Type': 'application/json',
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
    },
    ...(body !== undefined ? { body: JSON.stringify(body) } : {}),
  });
  const text = await res.text();
  let json = null;
  try { json = JSON.parse(text); } catch { /* non-json */ }
  return { status: res.status, json, text };
}

describe('Van Sale Parity (Online vs Offline) & Per-Trip Settlement', () => {
  let ownerToken, salesToken, retailerId, productId;
  const tripA = `trip_par_a_${RUN}`;
  const tripB = `trip_par_b_${RUN}`;

  before(async () => {
    const loginOwn = await req('/auth/login', {
      method: 'POST',
      body: { username: 'owner', password: 'password123' },
    });
    assert.equal(loginOwn.status, 200, `owner login failed: ${loginOwn.text}`);
    ownerToken = loginOwn.json.access_token;

    const emp = await req('/employees', {
      method: 'POST',
      token: ownerToken,
      body: {
        fullName: 'Parity Sales',
        username: `par_sal_${RUN}`,
        password: 'Password123!',
        role: 'SALES',
      },
    });
    assert.ok(emp.status === 200 || emp.status === 201, `create salesman failed: ${emp.text}`);
    const salesUserId = emp.json.id || emp.json.employee?.id || emp.json.user?.id;

    const login = await req('/auth/login', {
      method: 'POST',
      body: { username: `par_sal_${RUN}`, password: 'Password123!' },
    });
    assert.equal(login.status, 200, `sales login failed: ${login.text}`);
    salesToken = login.json.access_token;

    await req('/van-day/company-settings', {
      method: 'PUT',
      token: ownerToken,
      body: { gstInclusive: true, gstin: '08AAAAA0000A1Z5', stateCode: '08', legalName: 'Parity Dist' },
    });

    const prod = await req('/products', {
      method: 'POST',
      token: ownerToken,
      body: {
        name: 'Parity Namkeen 200g',
        sku: `PAR-${RUN}`,
        pricePaise: 10000,
        unit: 'packet',
        hsnCode: '21069099',
        gstRateBps: 500,
        stockQuantity: 40,
      },
    });
    assert.ok(prod.status === 200 || prod.status === 201, `create product failed: ${prod.text}`);
    productId = prod.json.id || prod.json.product?.id;

    const ret = await req('/retailers', {
      method: 'POST',
      token: ownerToken,
      body: {
        name: `Parity Shop ${RUN}`,
        phone: `99${RUN.padStart(8, '0').slice(0, 8)}`,
        beatId: 'BEAT-01',
        creditLimitPaise: 50000,
      },
    });
    assert.ok(ret.status === 200 || ret.status === 201, `create retailer failed: ${ret.text}`);
    retailerId = ret.json.id || ret.json.retailer?.id;

    const loadA = await req('/van-day/load', {
      method: 'POST',
      token: ownerToken,
      body: { tripId: tripA, driverUserId: salesUserId, items: [{ productId, quantity: 10 }] },
    });
    assert.equal(loadA.status, 201, `loadA failed: ${loadA.text}`);
    const loadB = await req('/van-day/load', {
      method: 'POST',
      token: ownerToken,
      body: { tripId: tripB, driverUserId: salesUserId, items: [{ productId, quantity: 10 }] },
    });
    assert.equal(loadB.status, 201, `loadB failed: ${loadB.text}`);

    await req(`/van-day/load/${tripA}/accept`, { method: 'POST', token: salesToken });
    await req(`/van-day/load/${tripB}/accept`, { method: 'POST', token: salesToken });
  });

  test('Online and offline van bills share identical stock, invoice, udhaar and oversell logic', async () => {
    // 1. Online bill (qty=2, UDHAAR)
    const on = await req('/van-day/invoices', {
      method: 'POST',
      token: salesToken,
      body: {
        buyerId: retailerId,
        tripId: tripA,
        deviceSeries: 'P1',
        sequenceNo: 1,
        paymentMode: 'UDHAAR',
        lines: [{ productId, quantity: 2 }],
      },
    });
    assert.equal(on.status, 201, `online bill failed: ${on.text}`);
    assert.equal(on.json.invoice.udhaarPaise, 20000);
    assert.equal(on.json.invoice.paidPaise, 0);

    let loadView = await req(`/van-day/load/${tripA}`, { token: salesToken });
    assert.equal(loadView.json.allocations[0].delivered_qty, 2, 'online bill MUST increment delivered_qty');
    assert.equal(loadView.json.allocations[0].available_qty, 8, 'remaining van stock MUST be 8');

    const stmt = await req(`/van-day/ledger/${retailerId}/statement`, { token: salesToken });
    assert.equal(stmt.json.balancePaise, 20000, 'online UDHAAR bill MUST post ledger debit');

    // 2. Offline VAN_SALE bill (qty=3, CASH)
    const off = await req('/sync/push', {
      method: 'POST',
      token: salesToken,
      body: {
        mutations: [{
          mutationId: `m_off_${RUN}`,
          idempotencyKey: `idem_off_${crypto.randomUUID()}`,
          mutationType: 'VAN_SALE',
          sequenceOrder: 1,
          payload: {
            tripId: tripA,
            retailerId,
            deviceSeries: 'P1',
            invoiceSeq: 2,
            paymentMode: 'CASH',
            lines: [{ productId, quantity: 3 }],
          },
        }],
      },
    });
    assert.equal(off.status, 200, `offline sync failed: ${off.text}`);
    assert.equal(off.json.results[0].status, 'COMMITTED', `offline VAN_SALE not committed: ${JSON.stringify(off.json)}`);

    loadView = await req(`/van-day/load/${tripA}`, { token: salesToken });
    assert.equal(loadView.json.allocations[0].delivered_qty, 5, 'van delivered_qty MUST be 2+3=5');
    assert.equal(loadView.json.allocations[0].available_qty, 5, 'remaining van stock MUST be 5');

    // 3. Online oversell (qty=6 > 5) -> 409 INSUFFICIENT_VAN_STOCK
    const onOver = await req('/van-day/invoices', {
      method: 'POST',
      token: salesToken,
      body: {
        buyerId: retailerId,
        tripId: tripA,
        deviceSeries: 'P1',
        sequenceNo: 3,
        paymentMode: 'CASH',
        lines: [{ productId, quantity: 6 }],
      },
    });
    assert.equal(onOver.status, 409, `online oversell must 409: ${onOver.text}`);
    assert.equal(onOver.json.code, 'INSUFFICIENT_VAN_STOCK');

    // 4. Offline oversell (qty=6 > 5) -> REJECTED INSUFFICIENT_VAN_STOCK
    const offOver = await req('/sync/push', {
      method: 'POST',
      token: salesToken,
      body: {
        mutations: [{
          mutationId: `m_over_${RUN}`,
          idempotencyKey: `idem_over_${crypto.randomUUID()}`,
          mutationType: 'VAN_SALE',
          sequenceOrder: 2,
          payload: {
            tripId: tripA,
            retailerId,
            deviceSeries: 'P1',
            invoiceSeq: 4,
            paymentMode: 'CASH',
            lines: [{ productId, quantity: 6 }],
          },
        }],
      },
    });
    assert.equal(offOver.status, 200);
    assert.equal(offOver.json.results[0].status, 'REJECTED');
    assert.equal(offOver.json.results[0].errorCode, 'INSUFFICIENT_VAN_STOCK');

    loadView = await req(`/van-day/load/${tripA}`, { token: salesToken });
    assert.equal(loadView.json.allocations[0].available_qty, 5);

    // 5. Settlement & Close is PER TRIP (same salesman, SAME day!)
    const settleA = await req('/van-day/settlements/compute', {
      method: 'POST',
      token: salesToken,
      body: { tripId: tripA, cashHandedOverPaise: 30000 },
    });
    assert.equal(settleA.status, 200, `settleA failed: ${settleA.text}`);
    assert.equal(settleA.json.settlement.soldQty, 5);
    assert.equal(settleA.json.settlement.cashExpectedPaise, 30000);
    assert.equal(settleA.json.settlement.udhaarTotalPaise, 20000);

    // Verify unresolved rejected bill blocks closing Trip A
    const blockedClose = await req(`/van-day/settlements/${settleA.json.settlement.id}/close`, {
      method: 'POST',
      token: ownerToken,
      body: { pendingBillCount: 0, rejectedBillCount: 0 },
    });
    assert.equal(blockedClose.status, 409, 'closeA must be blocked while oversell rejected bill is OPEN');

    // Cancel the rejected oversell bill (keeping audit record)
    const rejList = await req(`/van-day/rejected-bills?tripId=${tripA}&status=OPEN`, { token: ownerToken });
    assert.equal(rejList.json.rejectedBills.length, 1);
    const rejId = rejList.json.rejectedBills[0].id;
    const resolved = await req(`/van-day/rejected-bills/${rejId}/resolve`, {
      method: 'POST',
      token: ownerToken,
      body: { action: 'CANCEL', note: 'Parity test cancelled oversell' },
    });
    assert.equal(resolved.status, 200, `resolve failed: ${resolved.text}`);

    const closeA = await req(`/van-day/settlements/${settleA.json.settlement.id}/close`, {
      method: 'POST',
      token: ownerToken,
      body: { pendingBillCount: 0, rejectedBillCount: 0 },
    });
    assert.equal(closeA.status, 200, `closeA failed: ${closeA.text}`);
    assert.equal(closeA.json.status, 'CLOSED');

    const settleB = await req('/van-day/settlements/compute', {
      method: 'POST',
      token: salesToken,
      body: { tripId: tripB, cashHandedOverPaise: 0 },
    });
    assert.equal(settleB.status, 200, `Trip B settlement MUST NOT be blocked by closed Trip A: ${settleB.text}`);
    assert.equal(settleB.json.settlement.status, 'OPEN');

    const closeB = await req(`/van-day/settlements/${settleB.json.settlement.id}/close`, {
      method: 'POST',
      token: ownerToken,
      body: { pendingBillCount: 0, rejectedBillCount: 0 },
    });
    assert.equal(closeB.status, 200, `closeB failed: ${closeB.text}`);
    assert.equal(closeB.json.status, 'CLOSED');
  });
});
