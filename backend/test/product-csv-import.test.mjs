import { test, before } from 'node:test';
import assert from 'node:assert/strict';

const baseUrl = process.env.ROUTEFLOW_TEST_URL;
if (!baseUrl) {
  throw new Error('Use run-isolated.mjs to execute product-csv-import tests');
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
  ctx.salesToken = (await login('sales')).access_token;
  ctx.whToken = (await login('warehouse')).access_token;
  ctx.delToken = (await login('delivery')).access_token;
});

test('1. Non-Owner/Admin roles get 403 on POST /products/import-csv', async () => {
  const body = { csv: 'name,hsn,gst_rate,selling_price\nTest,2106,12,10', preview: true };
  for (const [role, tok] of [['SALES', ctx.salesToken], ['WAREHOUSE', ctx.whToken], ['DELIVERY', ctx.delToken]]) {
    const res = await api('/products/import-csv', { method: 'POST', token: tok, body });
    assert.equal(res.status, 403, `${role} must be blocked from CSV product import`);
  }
});

test('2. Preview validates HSN, GST, MRP, opening_stock, and in-CSV duplicates', async () => {
  const csv = [
    'name,hindi_name,sku,hsn,gst_rate,cess_rate,mrp,selling_price,unit,box_unit,box_multiplier,barcode,opening_stock',
    'Aloo Bhujia 200g,आलू भुजिया,AB-200,21069099,12,0,50,42,packet,box,20,8901234560001,100',
    'Bad No HSN,,NO-HSN,,12,0,20,18,packet,,,,10',
    'Bad No GST,,NO-GST,2106,,0,20,18,packet,,,,10',
    'Bad MRP,,BAD-MRP,2106,12,0,15,20,packet,,,,10',
    'Bad Stock,,BAD-STK,2106,12,0,20,18,packet,,,,-5',
    'Dup SKU Row,,AB-200,2106,12,0,50,42,packet,,,,10',
    'Aloo Bhujia 200g,,AB-201,2106,12,0,50,42,packet,,,,10',
  ].join('\n');

  const res = await api('/products/import-csv', {
    method: 'POST',
    token: ctx.ownerToken,
    body: { csv, preview: true },
  });
  assert.equal(res.status, 200);
  assert.equal(res.data.preview, true);
  assert.equal(res.data.validCount, 1);
  assert.equal(res.data.errorCount, 6);
  assert.equal(res.data.validRows[0].sku, 'AB-200');
  assert.equal(res.data.validRows[0].hindiName, 'आलू भुजिया');
  assert.equal(res.data.validRows[0].gstRateBps, 1200);
  assert.equal(res.data.validRows[0].pricePaise, 4200);
  assert.equal(res.data.validRows[0].mrpPaise, 5000);
  assert.equal(res.data.validRows[0].boxMultiplier, 20);
});

test('3. Import persists product + units, and re-import blocks duplicates', async () => {
  const csv = [
    'name,hindi_name,sku,hsn,gst_rate,cess_rate,mrp,selling_price,unit,box_unit,box_multiplier,barcode,opening_stock',
    'Navratan Mix 400g,नवरत्न मिक्स,NM-400,21069099,12,0,100,85,packet,box,12,8901234560002,50',
  ].join('\n');

  const first = await api('/products/import-csv', {
    method: 'POST',
    token: ctx.ownerToken,
    body: { csv, preview: false },
  });
  assert.equal(first.status, 200);
  assert.equal(first.data.importedCount, 1);

  const pid = first.data.importedIds[0];
  const prod = await api(`/products/${pid}`, { token: ctx.ownerToken });
  assert.equal(prod.status, 200);
  assert.equal(prod.data.sku, 'NM-400');

  const units = await api(`/products/${pid}/units`, { token: ctx.ownerToken });
  assert.equal(units.status, 200);
  const unitList = Array.isArray(units.data) ? units.data : (units.data.units || []);
  assert.ok(unitList.some((u) => u.unit_name === 'packet' || u.unitName === 'packet'));
  assert.ok(unitList.some((u) => u.unit_name === 'box' || u.unitName === 'box'));

  // Re-import must fail with duplicate error (zero duplicates created)
  const second = await api('/products/import-csv', {
    method: 'POST',
    token: ctx.ownerToken,
    body: { csv, preview: false },
  });
  assert.equal(second.status, 400);
  assert.equal(second.data.importedCount, 0);
  assert.equal(second.data.errorCount, 1);
});
