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

/** Exact BigInt half-up division for non-negative numerator & positive denominator. */
function divRoundHalfUp(num: bigint, den: bigint): bigint {
  if (den <= 0n) throw new Error('Division by non-positive denominator');
  return (num + den / 2n) / den;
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

  const gross = BigInt(input.unitPricePaise) * BigInt(input.quantity);
  const gstBps = BigInt(input.gstRateBps);
  const cessBps = BigInt(cessRateBps);
  let taxableBig: bigint;
  let gstTaxBig: bigint;
  let cessBig: bigint;
  let totalLineBig: bigint;

  if (input.pricesIncludeGst) {
    const denom = 10000n + gstBps + cessBps;
    taxableBig = divRoundHalfUp(gross * 10000n, denom);
    const totalTax = gross - taxableBig;
    if (cessBps === 0n) {
      gstTaxBig = totalTax;
      cessBig = 0n;
    } else {
      cessBig = divRoundHalfUp(totalTax * cessBps, gstBps + cessBps);
      gstTaxBig = totalTax - cessBig;
    }
    totalLineBig = gross;
  } else {
    taxableBig = gross;
    gstTaxBig = divRoundHalfUp(taxableBig * gstBps, 10000n);
    cessBig = divRoundHalfUp(taxableBig * cessBps, 10000n);
    totalLineBig = taxableBig + gstTaxBig + cessBig;
  }

  const taxablePaise = Number(taxableBig);
  const gstTaxPaise = Number(gstTaxBig);
  const cessPaise = Number(cessBig);
  const totalLinePaise = Number(totalLineBig);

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

/** Rounds total paise to nearest whole rupee (100 paise), symmetric half-away-from-zero. */
export function computeRoundOff(rawTotalPaise: number): { roundOffPaise: number; totalPaise: number } {
  if (!Number.isSafeInteger(rawTotalPaise)) {
    throw new Error('INVALID_TOTAL: rawTotalPaise must be a safe integer');
  }
  const absRem = Math.abs(rawTotalPaise) % 100;
  let roundOffPaise = 0;
  if (absRem > 0) {
    const delta = absRem >= 50 ? 100 - absRem : -absRem;
    roundOffPaise = rawTotalPaise >= 0 ? delta : -delta;
  }
  return { roundOffPaise: roundOffPaise === 0 ? 0 : roundOffPaise, totalPaise: rawTotalPaise + roundOffPaise };
}

/** Returns Indian financial year code (April 1 – March 31 in IST), e.g., 2026-12-26 -> "2627". */
export function getIndianFinancialYearCode(isoDateOrMs: string | number): string {
  let d: Date;
  if (typeof isoDateOrMs === 'string') {
    const raw = isoDateOrMs.trim();
    if (/^\d{4}-\d{2}-\d{2}$/.test(raw)) {
      d = new Date(raw + 'T00:00:00+05:30');
    } else {
      d = new Date(raw);
      if (!Number.isNaN(d.getTime())) {
        d = new Date(d.getTime() + 19800000); // shift UTC timestamp to IST
      }
    }
  } else {
    d = new Date(isoDateOrMs + 19800000);
  }
  if (Number.isNaN(d.getTime())) {
    throw new Error(`INVALID_DATE: "${isoDateOrMs}" is not a valid date`);
  }
  const year = d.getUTCFullYear();
  const month = d.getUTCMonth() + 1;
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
  const series = deviceSeries.trim().toUpperCase();
  if (!/^[A-Z0-9]{1,4}$/.test(series)) {
    throw new Error('INVALID_SERIES: deviceSeries must be 1..4 alphanumeric chars without punctuation');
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
