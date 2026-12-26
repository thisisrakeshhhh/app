/**
 * Single authoritative integer-paise Indian GST & offline-safe invoice numbering engine.
 * Mirrored identically in Flutter: flutter/lib/domain/billing/gst_invoice_engine.dart
 * Verified against shared/gst_test_vectors.json.
 */

export interface GstLineInput {
  hsnCode: string | null | undefined;
  unitPricePaise: number;
  quantity: number;
  gstRateBps: number | null | undefined; // basis points: 500 = 5%, 1800 = 18%; NULL/undefined = REJECTED
  cessRateBps?: number;
  pricesIncludeGst: boolean;
  isInterState: boolean;
}

export interface GstLineResult {
  taxablePaise: number;
  cgstPaise: number;
  sgstPaise: number;
  igstPaise: number;
  cessPaise: number;
  totalTaxPaise: number;
  totalLinePaise: number;
}

/** Integer half-up division for non-negative BigInt numerator & positive denominator. */
function divRoundHalfUp(num: number, den: number): number {
  const n = Math.round(num);
  const d = Math.round(den);
  if (d <= 0) throw new Error('Division by non-positive denominator');
  return Math.floor((n + Math.floor(d / 2)) / d);
}

/**
 * Computes GST breakdown for one invoice line using integer paise only.
 * Throws explicitly if HSN or GST rate is missing (NO silent default rate).
 */
export function computeGstLine(input: GstLineInput): GstLineResult {
  const hsn = (input.hsnCode ?? '').trim();
  if (!hsn) {
    throw new Error('MISSING_HSN: Product HSN code is required for billing');
  }
  if (input.gstRateBps === null || input.gstRateBps === undefined || !Number.isInteger(input.gstRateBps)) {
    throw new Error('MISSING_GST_RATE: Product GST rate is required for billing (no silent default)');
  }
  if (input.gstRateBps < 0 || input.gstRateBps > 2800) {
    throw new Error(`INVALID_GST_RATE: gstRateBps ${input.gstRateBps} out of range 0..2800`);
  }
  const cessRateBps = input.cessRateBps ?? 0;
  if (!Number.isInteger(cessRateBps) || cessRateBps < 0 || cessRateBps > 5000) {
    throw new Error(`INVALID_CESS_RATE: cessRateBps ${cessRateBps} out of range 0..5000`);
  }
  if (!Number.isInteger(input.unitPricePaise) || input.unitPricePaise < 0) {
    throw new Error('INVALID_PRICE: unitPricePaise must be a non-negative integer');
  }
  if (!Number.isInteger(input.quantity) || input.quantity <= 0) {
    throw new Error('INVALID_QTY: quantity must be a positive integer');
  }

  const gross = input.unitPricePaise * input.quantity;
  let taxablePaise: number;
  let gstTaxPaise: number;
  let cessPaise: number;
  let totalLinePaise: number;

  if (input.pricesIncludeGst) {
    const denom = 10000 + input.gstRateBps + cessRateBps;
    taxablePaise = divRoundHalfUp(gross * 10000, denom);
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

  let cgstPaise = 0;
  let sgstPaise = 0;
  let igstPaise = 0;
  if (input.isInterState) {
    igstPaise = gstTaxPaise;
  } else {
    // Exact integer split so cgst + sgst ALWAYS equals gstTaxPaise
    cgstPaise = Math.floor(gstTaxPaise / 2);
    sgstPaise = gstTaxPaise - cgstPaise;
  }

  const totalTaxPaise = cgstPaise + sgstPaise + igstPaise + cessPaise;
  return {
    taxablePaise,
    cgstPaise,
    sgstPaise,
    igstPaise,
    cessPaise,
    totalTaxPaise,
    totalLinePaise,
  };
}

/** Rounds total paise to nearest whole rupee (100 paise), half-up. */
export function computeRoundOff(rawTotalPaise: number): { roundOffPaise: number; totalPaise: number } {
  const remainder = ((rawTotalPaise % 100) + 100) % 100;
  const roundOffPaise = remainder === 0 ? 0 : (remainder >= 50 ? 100 - remainder : -remainder);
  return { roundOffPaise, totalPaise: rawTotalPaise + roundOffPaise };
}

/** Returns Indian financial year code (April 1 – March 31), e.g., 2026-12-26 -> "2627". */
export function getIndianFinancialYearCode(isoDateOrMs: string | number): string {
  const d = typeof isoDateOrMs === 'string'
    ? new Date(isoDateOrMs + 'T00:00:00Z')
    : new Date(isoDateOrMs + 19800000); // shift to IST
  const year = d.getUTCFullYear();
  const month = d.getUTCMonth() + 1; // 1..12
  const startYear = month >= 4 ? year : year - 1;
  const yy1 = String(startYear % 100).padStart(2, '0');
  const yy2 = String((startYear + 1) % 100).padStart(2, '0');
  return `${yy1}${yy2}`;
}

/**
 * Formats an offline-safe, GST-compliant invoice number (max 16 chars).
 * Example: formatInvoiceNumber('A1', '2627', 123) => 'A1/2627/000123' (14 chars).
 */
export function formatInvoiceNumber(deviceSeries: string, financialYear: string, sequence: number): string {
  const series = deviceSeries.trim().toUpperCase().replace(/[^A-Z0-9]/g, '');
  if (!series || series.length > 4) {
    throw new Error('INVALID_SERIES: deviceSeries must be 1..4 alphanumeric chars');
  }
  if (!/^\d{4}$/.test(financialYear)) {
    throw new Error('INVALID_FY: financialYear must be 4 digits (e.g., 2627)');
  }
  if (!Number.isInteger(sequence) || sequence <= 0) {
    throw new Error('INVALID_SEQ: sequence must be a positive integer');
  }
  const num = `${series}/${financialYear}/${String(sequence).padStart(6, '0')}`;
  if (num.length > 16) {
    throw new Error(`INVOICE_NUMBER_TOO_LONG: "${num}" exceeds 16 characters`);
  }
  return num;
}
