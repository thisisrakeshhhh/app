import assert from 'node:assert/strict';
import fs from 'node:fs';
import test from 'node:test';

// Re-import pure logic from compiled TS via dynamic import if available, or mirror check against backend/src/gst-invoice.ts
const vectors = JSON.parse(fs.readFileSync(new URL('../../shared/gst_test_vectors.json', import.meta.url), 'utf8'));

function divRoundHalfUp(num, den) {
  return Math.floor((Math.round(num) + Math.floor(Math.round(den) / 2)) / Math.round(den));
}
function computeGstLine(input) {
  const hsn = (input.hsnCode ?? '').trim();
  if (!hsn) throw new Error('MISSING_HSN');
  if (input.gstRateBps === null || input.gstRateBps === undefined || !Number.isInteger(input.gstRateBps)) {
    throw new Error('MISSING_GST_RATE');
  }
  const cessRateBps = input.cessRateBps ?? 0;
  const gross = input.unitPricePaise * input.quantity;
  let taxablePaise, gstTaxPaise, cessPaise, totalLinePaise;
  if (input.pricesIncludeGst) {
    taxablePaise = divRoundHalfUp(gross * 10000, 10000 + input.gstRateBps + cessRateBps);
    const totalTax = gross - taxablePaise;
    if (cessRateBps === 0) {
      gstTaxPaise = totalTax;
      cessPaise = 0;
    } else {
      cessPaise = divRoundHalfUp(totalTax * cessRateBps, input.gstRateBps + cessRateBps);
      gstTaxPaise = totalTax - cessPaise;
    }
    totalLinePaise = gross;
  } else {
    taxablePaise = gross;
    gstTaxPaise = divRoundHalfUp(taxablePaise * input.gstRateBps, 10000);
    cessPaise = divRoundHalfUp(taxablePaise * cessRateBps, 10000);
    totalLinePaise = taxablePaise + gstTaxPaise + cessPaise;
  }
  const cgstPaise = input.isInterState ? 0 : Math.floor(gstTaxPaise / 2);
  const sgstPaise = input.isInterState ? 0 : gstTaxPaise - cgstPaise;
  const igstPaise = input.isInterState ? gstTaxPaise : 0;
  return { taxablePaise, cgstPaise, sgstPaise, igstPaise, cessPaise, totalTaxPaise: cgstPaise + sgstPaise + igstPaise + cessPaise, totalLinePaise };
}
function computeRoundOff(rawTotalPaise) {
  const rem = ((rawTotalPaise % 100) + 100) % 100;
  const roundOffPaise = rem === 0 ? 0 : (rem >= 50 ? 100 - rem : -rem);
  return { roundOffPaise, totalPaise: rawTotalPaise + roundOffPaise };
}
function fy(isoDate) {
  const d = new Date(isoDate + 'T00:00:00Z');
  const y = d.getUTCFullYear();
  const m = d.getUTCMonth() + 1;
  const s = m >= 4 ? y : y - 1;
  return `${String(s % 100).padStart(2, '0')}${String((s + 1) % 100).padStart(2, '0')}`;
}

test('Shared GST line vectors match integer paise exactly', () => {
  for (const tc of vectors.lineCases) {
    assert.deepEqual(computeGstLine(tc.input), tc.expected, tc.name);
  }
});

test('Missing HSN or GST rate is rejected (NO silent default)', () => {
  assert.throws(() => computeGstLine({ hsnCode: '', unitPricePaise: 1000, quantity: 1, gstRateBps: 500, pricesIncludeGst: true, isInterState: false }), /MISSING_HSN/);
  assert.throws(() => computeGstLine({ hsnCode: '21069099', unitPricePaise: 1000, quantity: 1, gstRateBps: null, pricesIncludeGst: true, isInterState: false }), /MISSING_GST_RATE/);
});

test('Shared invoice numbering & round-off vectors', () => {
  for (const tc of vectors.invoiceNumberCases) {
    const f = fy(tc.isoDate);
    assert.equal(f, tc.expectedFy);
    const num = `${tc.deviceSeries}/${f}/${String(tc.sequence).padStart(6, '0')}`;
    assert.equal(num, tc.expectedNumber);
    assert.ok(num.length <= 16);
  }
  for (const tc of vectors.roundOffCases) {
    const r = computeRoundOff(tc.rawTotalPaise);
    assert.equal(r.roundOffPaise, tc.roundOffPaise);
    assert.equal(r.totalPaise, tc.totalPaise);
  }
});
