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

test('Van-Day E2E: CSV import, HSN/GST billing guard, immutable invoice, van load/unload, ledger ageing & settlement close', async () => {
  const ownerLogin = await req('POST', '/auth/login', null, { username: 'owner', password: 'password123' });
  assert.equal(ownerLogin.status, 200, `Owner login failed: ${ownerLogin.status}`);
  const token = ownerLogin.json.access_token;

  // 1. Company billing settings (default GST inclusive)
  const setRes = await req('PUT', '/van-day/company-settings', token, {
    gstInclusive: true,
    gstin: '08AAAAA0000A1Z5',
    stateCode: '08',
    upiId: 'testdist@upi',
    legalName: 'Test Namkeen Distributors',
  });
  assert.equal(setRes.status, 200);

  // 2. CSV import preview (1 valid row + 1 invalid row missing HSN/GST)
  const csv = [
    'name,hindi_name,hsn_code,gst_rate,cess_rate,mrp,selling_price,unit,box_unit,box_multiplier,opening_stock',
    'Masala Sev 200g,मसाला सेव,21069099,5,0,50,40,packet,box,20,100',
    'Bad Product No HSN,, ,5,0,20,15,packet,,,10',
  ].join('\n');
  const prev = await req('POST', '/products/import-csv', token, { csv, preview: true });
  assert.equal(prev.status, 200);
  assert.equal(prev.json.validCount, 1);
  assert.equal(prev.json.errorCount, 1);

  const imp = await req('POST', '/products/import-csv', token, { csv, preview: false });
  assert.equal(imp.status, 200);
  assert.equal(imp.json.importedCount, 1);
  const prodId = imp.json.importedIds[0];

  // 3. Product without HSN/GST cannot be invoiced
  const badProd = await req('POST', '/products', token, {
    name: 'No Tax Product',
    pricePaise: 1000,
    unit: 'packet',
    stockQuantity: 10,
  });
  assert.equal(badProd.status, 200);
  const badProdId = badProd.json.product.id;
  const badInv = await req('POST', '/van-day/invoices', token, {
    buyerId: 'ret_1',
    deviceSeries: 'A1',
    sequenceNo: 1,
    lines: [{ productId: badProdId, quantity: 1 }],
  });
  assert.equal(badInv.status, 400);
  assert.match(String(badInv.json.error || ''), /MISSING_HSN|MISSING_GST_RATE/);

  // 4. Issue valid immutable GST invoice (5% inclusive intra-state, <= 16 chars)
  const inv = await req('POST', '/van-day/invoices', token, {
    buyerId: 'ret_1',
    deviceSeries: 'A1',
    sequenceNo: 1,
    lines: [{ productId: prodId, quantity: 10, unitName: 'packet' }],
  });
  assert.equal(inv.status, 201, JSON.stringify(inv.json));
  assert.ok(inv.json.invoice.invoiceNumber.length <= 16);
  assert.equal(inv.json.invoice.taxablePaise, 38095); // 40000 * 10000 / 10500 = 38095
  assert.equal(inv.json.invoice.cgstPaise + inv.json.invoice.sgstPaise, 1905);
  assert.equal(inv.json.invoice.totalPaise, 40000);

  // Duplicate invoice number rejected (409)
  const dupInv = await req('POST', '/van-day/invoices', token, {
    buyerId: 'ret_1',
    deviceSeries: 'A1',
    sequenceNo: 1,
    lines: [{ productId: prodId, quantity: 1 }],
  });
  assert.equal(dupInv.status, 409);

  // Cancel invoice succeeds once; second cancel rejected
  const c1 = await req('POST', `/van-day/invoices/${inv.json.invoice.id}/cancel`, token, { reason: 'QA cancel test' });
  assert.equal(c1.status, 200);
  const c2 = await req('POST', `/van-day/invoices/${inv.json.invoice.id}/cancel`, token, { reason: 'Again' });
  assert.equal(c2.status, 409);

  // 5. Van Load 100 -> Accept -> Unload return 5, damaged 2 -> Double unload rejected
  const tripId = `trip_vd_${Date.now()}`;
  const load = await req('POST', '/van-day/load', token, {
    tripId,
    items: [{ productId: prodId, quantity: 100 }],
  });
  assert.equal(load.status, 201, JSON.stringify(load.json));

  const accept = await req('POST', `/van-day/load/${tripId}/accept`, token);
  assert.equal(accept.status, 200);
  assert.equal(accept.json.acceptedRows, 1);

  const allocs = await req('GET', `/van-day/load/${tripId}`, token);
  const allocId = allocs.json.allocations[0].id;

  const unload = await req('POST', '/van-day/unload', token, {
    allocationId: allocId,
    returnedQty: 5,
    damagedQty: 2,
  });
  assert.equal(unload.status, 200);

  // Double unload MUST fail (409)
  const unload2 = await req('POST', '/van-day/unload', token, {
    allocationId: allocId,
    returnedQty: 1,
    damagedQty: 0,
  });
  assert.equal(unload2.status, 409);

  // Check product stock: started 100 - loaded 100 + returned 5 (damaged 2 NOT restocked) = 5
  const prodAfter = await req('GET', `/products/${prodId}`, token);
  assert.equal(prodAfter.json.stockQuantity, 5);

  // 6. Udhaar ledger opening balance & ageing statement
  const openLed = await req('POST', '/van-day/ledger/opening-balance', token, {
    retailerId: 'ret_1',
    amountPaise: 50000,
    notes: 'Opening balance QA',
  });
  assert.equal(openLed.status, 201);
  const stmt = await req('GET', '/van-day/ledger/ret_1/statement', token);
  assert.equal(stmt.status, 200);
  assert.ok(stmt.json.balancePaise >= 50000);
  assert.ok(stmt.json.ageing.d0_7 >= 50000);

  // 7. Evening settlement compute -> close -> locked against further edits
  //    Server ignores client-supplied quantities & totals and computes from DB records!
  const setComp = await req('POST', '/van-day/settlements/compute', token, {
    tripId,
    settlementDate: '2026-12-26',
    loadedQty: 100,
    soldQty: 90,
    returnedQty: 5,
    damagedQty: 2,
    cashExpectedPaise: 30000,
    cashHandedOverPaise: 29500,
    upiTotalPaise: 10000,
    udhaarTotalPaise: 5000,
  });
  assert.equal(setComp.status, 200);
  // Real server math: loaded 100 - sold 0 - returned 5 - damaged 2 = 93 (client soldQty=90 ignored)
  assert.equal(setComp.json.settlement.shortageQty, 93);
  assert.equal(setComp.json.settlement.cashExpectedPaise, 0);
  assert.equal(setComp.json.settlement.cashDiffPaise, 29500);

  const closed = await req('POST', `/van-day/settlements/${setComp.json.settlement.id}/close`, token);
  assert.equal(closed.status, 200);
  assert.equal(closed.json.status, 'CLOSED');

  const editClosed = await req('POST', '/van-day/settlements/compute', token, {
    tripId,
    settlementDate: '2026-12-26',
  });
  assert.equal(editClosed.status, 409);
});
