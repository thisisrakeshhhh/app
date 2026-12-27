// ============================================================================
// Single shared server function for BOTH online (POST /van-day/invoices) and
// offline (POST /sync VAN_SALE) van billing.
// Enforces identically:
//   - Trip ownership check (salesman can only bill on his own trip)
//   - Exact invoice number (never renumbered)
//   - Product HSN & GST rate validation (no silent defaults)
//   - Van stock check & atomic deduction (delivered_qty += qty; rejects oversell)
//   - Immutable gst_invoices + gst_invoice_lines insert
//   - Cash / UPI / Part / Udhaar split
//   - Atomic retailer_ledgers debit + retailers.outstanding_amount_paise update
//   - Credit-limit exceed flagging (never drops a bill already given to a shop)
// ============================================================================

import { computeGstLine, computeRoundOff, formatInvoiceNumber, getIndianFinancialYearCode } from './gst-invoice';

export interface VanSaleLineInput {
  productId?: string;
  quantity?: number;
  orderedQuantity?: number;
  freeQuantity?: number;
  unitPricePaise?: number;
  unitName?: string;
  orderedUnit?: string;
}

export interface ExecuteVanSaleParams {
  db: D1Database;
  companyId: string;
  userId: string;
  userRole: string; // already normalized ('OWNER' | 'ADMIN' | 'SALES' | 'DELIVERY' | ...)
  buyerId: string;
  tripId: string | null;
  orderId?: string | null;
  deviceSeries: string;
  sequenceNo: number;
  clientInvoiceNumber?: string;
  invoiceDateMs?: number;
  paymentMode?: string;
  paidPaise?: number;
  udhaarPaise?: number;
  pricesIncludeGst?: boolean;
  buyerGstin?: string | null;
  buyerStateCode?: string | null;
  lines: VanSaleLineInput[];
  invoiceId?: string;
  extraBatchStmts?: D1PreparedStatement[];
}

export type ExecuteVanSaleResult =
  | {
      ok: true;
      invoiceId: string;
      invoiceNumber: string;
      financialYear: string;
      deviceSeries: string;
      sequenceNo: number;
      tripId: string | null;
      paymentMode: string;
      taxablePaise: number;
      cgstPaise: number;
      sgstPaise: number;
      igstPaise: number;
      cessPaise: number;
      roundOffPaise: number;
      totalPaise: number;
      paidPaise: number;
      udhaarPaise: number;
      creditLimitExceeded: boolean;
      creditLimitFlagReason: string | null;
      lines: any[];
    }
  | {
      ok: false;
      httpStatus: 400 | 403 | 404 | 409;
      errorCode: string;
      errorMessage: string;
      invoiceNumber?: string | null;
      recordRejection?: boolean;
    };

export async function executeVanSale(params: ExecuteVanSaleParams): Promise<ExecuteVanSaleResult> {
  const {
    db,
    companyId,
    userId,
    userRole,
    buyerId,
    tripId,
    orderId = null,
    deviceSeries: rawSeries,
    sequenceNo: rawSeq,
    clientInvoiceNumber: rawClientNo = '',
    invoiceDateMs = Date.now(),
    paymentMode: rawMode = 'CASH',
    lines: linesInput,
    extraBatchStmts = [],
  } = params;

  const deviceSeries = String(rawSeries ?? '').trim().toUpperCase();
  const seqNo = Math.floor(Number(rawSeq ?? 0));
  const clientInvoiceNumber = String(rawClientNo ?? '').trim().toUpperCase();
  const paymentMode = String(rawMode ?? 'CASH').trim().toUpperCase();

  if (!buyerId || !deviceSeries || seqNo <= 0 || !Array.isArray(linesInput) || linesInput.length === 0) {
    return {
      ok: false,
      httpStatus: 400,
      errorCode: 'BAD_REQUEST',
      errorMessage: 'buyerId, deviceSeries, positive sequenceNo, and non-empty lines[] are required',
      invoiceNumber: clientInvoiceNumber || null,
      recordRejection: true,
    };
  }

  // Trip ownership & existence check when billing against a van trip
  if (tripId) {
    const tripRow = await db.prepare(
      `SELECT id, driver_user_id FROM delivery_trips WHERE id = ? AND company_id = ?`
    ).bind(tripId, companyId).first<{ id: string; driver_user_id: string }>();
    if (!tripRow) {
      return {
        ok: false,
        httpStatus: 404,
        errorCode: 'TRIP_NOT_FOUND',
        errorMessage: `Trip not found: ${tripId}`,
        invoiceNumber: clientInvoiceNumber || null,
        recordRejection: true,
      };
    }
    if (!['OWNER', 'ADMIN'].includes(userRole) && tripRow.driver_user_id !== userId) {
      return {
        ok: false,
        httpStatus: 403,
        errorCode: 'FORBIDDEN_TRIP_OWNER',
        errorMessage: `Forbidden: salesman cannot bill on another user's trip '${tripId}'`,
        invoiceNumber: clientInvoiceNumber || null,
        recordRejection: true,
      };
    }
  }

  const fy = getIndianFinancialYearCode(invoiceDateMs);
  let invoiceNumber: string;
  try {
    invoiceNumber = formatInvoiceNumber(deviceSeries, fy, seqNo);
  } catch (e: any) {
    return {
      ok: false,
      httpStatus: 400,
      errorCode: 'INVALID_INVOICE_NUMBER',
      errorMessage: e?.message || 'Invalid invoice number format',
      invoiceNumber: clientInvoiceNumber || null,
      recordRejection: true,
    };
  }

  // Never silently renumber: if client printed a bill number offline, it MUST match
  if (clientInvoiceNumber && clientInvoiceNumber !== invoiceNumber) {
    return {
      ok: false,
      httpStatus: 400,
      errorCode: 'INVOICE_NUMBER_MISMATCH',
      errorMessage: `Offline printed bill number '${clientInvoiceNumber}' does not match '${invoiceNumber}'`,
      invoiceNumber: clientInvoiceNumber,
      recordRejection: true,
    };
  }

  const company = await db.prepare(
    `SELECT name, legal_name, gstin, state_code, business_address, gst_inclusive
     FROM companies WHERE id = ?`
  ).bind(companyId).first<any>();
  const buyer = await db.prepare(
    `SELECT id, name, address, credit_limit_paise, outstanding_amount_paise
     FROM retailers WHERE id = ? AND company_id = ?`
  ).bind(buyerId, companyId).first<any>();
  if (!company || !buyer) {
    return {
      ok: false,
      httpStatus: 404,
      errorCode: 'NOT_FOUND',
      errorMessage: !company ? 'Company not found' : `Retailer not found: ${buyerId}`,
      invoiceNumber,
      recordRejection: true,
    };
  }

  const pricesIncludeGst = params.pricesIncludeGst !== undefined
    ? Boolean(params.pricesIncludeGst)
    : Boolean(company.gst_inclusive ?? 1);
  const buyerStateCode = params.buyerStateCode ? String(params.buyerStateCode).trim() : company.state_code;
  const isInterState = Boolean(company.state_code && buyerStateCode && company.state_code !== buyerStateCode);

  const invoiceId = params.invoiceId || `INV_${crypto.randomUUID().slice(0, 12)}`;
  const nowMs = Date.now();
  let totalTaxable = 0;
  let totalCgst = 0;
  let totalSgst = 0;
  let totalIgst = 0;
  let totalCess = 0;
  let rawTotal = 0;

  const qtyByProduct = new Map<string, number>();
  const lineStmts: D1PreparedStatement[] = [];
  const computedLines: any[] = [];

  for (const item of linesInput) {
    const productId = String(item.productId ?? '').trim();
    const qty = Math.floor(Number(item.quantity ?? item.orderedQuantity ?? 0));
    const freeQty = Math.floor(Number(item.freeQuantity ?? 0));
    if (!productId || qty <= 0) {
      return {
        ok: false,
        httpStatus: 400,
        errorCode: 'BAD_REQUEST',
        errorMessage: 'Each VAN_SALE line requires productId and positive quantity',
        invoiceNumber,
        recordRejection: false,
      };
    }

    const product = await db.prepare(
      `SELECT id, name, price_paise, unit, hsn_code, gst_rate_bps, cess_rate_bps
       FROM products WHERE id = ? AND company_id = ?`
    ).bind(productId, companyId).first<any>();
    if (!product) {
      return {
        ok: false,
        httpStatus: 404,
        errorCode: 'PRODUCT_NOT_FOUND',
        errorMessage: `Product not found: ${productId}`,
        invoiceNumber,
        recordRejection: false,
      };
    }

    const unitPricePaise = Math.floor(Number(item.unitPricePaise ?? product.price_paise));
    let calc;
    try {
      calc = computeGstLine({
        hsnCode: product.hsn_code,
        unitPricePaise,
        quantity: qty,
        gstRateBps: product.gst_rate_bps,
        cessRateBps: product.cess_rate_bps ?? 0,
        pricesIncludeGst,
        isInterState,
      });
    } catch (e: any) {
      return {
        ok: false,
        httpStatus: 400,
        errorCode: 'TAX_VALIDATION_FAILED',
        errorMessage: `Product '${product.name}': ${e?.message}`,
        invoiceNumber,
        recordRejection: false,
      };
    }

    totalTaxable += calc.taxablePaise;
    totalCgst += calc.cgstPaise;
    totalSgst += calc.sgstPaise;
    totalIgst += calc.igstPaise;
    totalCess += calc.cessPaise;
    rawTotal += calc.totalLinePaise;
    qtyByProduct.set(productId, (qtyByProduct.get(productId) ?? 0) + qty);

    const lineObj = {
      id: `INVL_${crypto.randomUUID().slice(0, 10)}`,
      productId: product.id,
      productName: product.name,
      hsnCode: product.hsn_code,
      gstRateBps: product.gst_rate_bps,
      cessRateBps: product.cess_rate_bps ?? 0,
      quantity: qty,
      freeQuantity: freeQty,
      unitName: String(item.unitName ?? item.orderedUnit ?? product.unit ?? 'packet'),
      ratePaise: unitPricePaise,
      ...calc,
    };
    computedLines.push(lineObj);

    lineStmts.push(
      db.prepare(
        `INSERT INTO gst_invoice_lines (id, invoice_id, company_id, product_id, product_name, hsn_code, gst_rate_bps, cess_rate_bps, quantity, free_quantity, unit_name, rate_paise, taxable_paise, cgst_paise, sgst_paise, igst_paise, cess_paise, total_paise)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
      ).bind(
        lineObj.id,
        invoiceId,
        companyId,
        lineObj.productId,
        lineObj.productName,
        lineObj.hsnCode,
        lineObj.gstRateBps,
        lineObj.cessRateBps,
        lineObj.quantity,
        lineObj.freeQuantity,
        lineObj.unitName,
        lineObj.ratePaise,
        lineObj.taxablePaise,
        lineObj.cgstPaise,
        lineObj.sgstPaise,
        lineObj.igstPaise,
        lineObj.cessPaise,
        lineObj.totalLinePaise
      )
    );
  }

  // Check & deduct from trip's van_stock_allocations ONLY (never godown/reserved stock)
  const vanDeductStmts: D1PreparedStatement[] = [];
  if (tripId) {
    for (const [productId, requiredQty] of qtyByProduct.entries()) {
      const { results: allocs } = await db.prepare(
        `SELECT id, allocated_qty, delivered_qty, returned_qty, damaged_qty
         FROM van_stock_allocations
         WHERE company_id = ? AND trip_id = ? AND product_id = ? AND status != 'RECONCILED'
         ORDER BY created_at ASC`
      ).bind(companyId, tripId, productId).all<any>();

      const availableVan = (allocs || []).reduce(
        (sum: number, a: any) =>
          sum + Math.max(0, Number(a.allocated_qty) - Number(a.delivered_qty) - Number(a.returned_qty) - Number(a.damaged_qty)),
        0
      );
      if (availableVan < requiredQty) {
        return {
          ok: false,
          httpStatus: 409,
          errorCode: 'INSUFFICIENT_VAN_STOCK',
          errorMessage: `Insufficient van stock on trip '${tripId}' for '${productId}': available ${availableVan}, requested ${requiredQty}`,
          invoiceNumber,
          recordRejection: true,
        };
      }

      let remainingToDeduct = requiredQty;
      for (const a of (allocs || [])) {
        if (remainingToDeduct <= 0) break;
        const rowAvail = Math.max(
          0,
          Number(a.allocated_qty) - Number(a.delivered_qty) - Number(a.returned_qty) - Number(a.damaged_qty)
        );
        if (rowAvail <= 0) continue;
        const take = Math.min(rowAvail, remainingToDeduct);
        vanDeductStmts.push(
          db.prepare(
            `UPDATE van_stock_allocations
             SET delivered_qty = delivered_qty + ?, updated_at = ?
             WHERE id = ? AND company_id = ? AND status != 'RECONCILED'
               AND (allocated_qty - delivered_qty - returned_qty - damaged_qty) >= ?`
          ).bind(take, nowMs, a.id, companyId, take)
        );
        remainingToDeduct -= take;
      }
    }
  }

  const { roundOffPaise, totalPaise } = computeRoundOff(rawTotal);

  // Payment split (udhaar portion posts atomically to retailer_ledgers + retailers.outstanding_amount_paise)
  let udhaarPaise = 0;
  let paidPaise = totalPaise;
  if (paymentMode === 'UDHAAR') {
    udhaarPaise = totalPaise;
    paidPaise = 0;
  } else if (paymentMode === 'PART') {
    udhaarPaise = Math.max(0, Math.min(totalPaise, Math.floor(Number(params.udhaarPaise ?? 0))));
    paidPaise = totalPaise - udhaarPaise;
  }

  // Credit limit check: NEVER drop a bill already given to a shop — flag it for the Owner!
  const creditLimitPaise = Number(buyer.credit_limit_paise ?? 0);
  const currentOutstandingPaise = Number(buyer.outstanding_amount_paise ?? 0);
  const projectedOutstandingPaise = currentOutstandingPaise + udhaarPaise;
  const creditLimitExceeded = udhaarPaise > 0 && creditLimitPaise > 0 && projectedOutstandingPaise > creditLimitPaise ? 1 : 0;
  const creditLimitFlagReason = creditLimitExceeded
    ? `Credit limit exceeded for ${buyer.name}: outstanding ₹${(projectedOutstandingPaise / 100).toFixed(2)} > limit ₹${(creditLimitPaise / 100).toFixed(2)}`
    : null;

  const ledgerStmts: D1PreparedStatement[] = [];
  if (udhaarPaise > 0) {
    const prevLed = await db.prepare(
      `SELECT running_balance_paise FROM retailer_ledgers WHERE company_id = ? AND retailer_id = ? ORDER BY created_at DESC LIMIT 1`
    ).bind(companyId, buyerId).first<{ running_balance_paise: number }>();
    const newRunning = Number(prevLed?.running_balance_paise ?? 0) + udhaarPaise;
    ledgerStmts.push(
      db.prepare(
        `INSERT INTO retailer_ledgers (id, company_id, retailer_id, entry_type, amount_paise, running_balance_paise, reference_id, notes, created_by, created_at)
         VALUES (?, ?, ?, 'INVOICE_DEBIT', ?, ?, ?, ?, ?, ?)`
      ).bind(
        `led_vs_${nowMs}_${Math.random().toString(36).substring(2, 6)}`,
        companyId,
        buyerId,
        udhaarPaise,
        newRunning,
        invoiceId,
        `Van sale ${invoiceNumber} (${paymentMode})`,
        userId,
        nowMs
      ),
      db.prepare(
        `UPDATE retailers SET outstanding_amount_paise = outstanding_amount_paise + ? WHERE id = ? AND company_id = ?`
      ).bind(udhaarPaise, buyerId, companyId)
    );
  }
  if (creditLimitExceeded) {
    ledgerStmts.push(
      db.prepare(
        `INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp)
         VALUES (?, ?, ?, 'CREDIT_LIMIT_EXCEEDED', ?, ?, ?)`
      ).bind(
        `aud_cl_${nowMs}_${Math.random().toString(36).substring(2, 6)}`,
        companyId,
        userId,
        invoiceId,
        creditLimitFlagReason,
        nowMs
      )
    );
  }

  try {
    await db.batch([
      db.prepare(
        `INSERT INTO gst_invoices (id, company_id, invoice_number, financial_year, device_series, sequence_no, order_id, trip_id, payment_mode, paid_paise, udhaar_paise, credit_limit_exceeded, credit_limit_flag_reason, doc_type, invoice_date, seller_name, seller_gstin, seller_state_code, seller_address, buyer_id, buyer_name, buyer_gstin, buyer_state_code, buyer_address, is_inter_state, prices_include_gst, taxable_paise, cgst_paise, sgst_paise, igst_paise, cess_paise, round_off_paise, total_paise, status, created_by, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'INVOICE', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'ISSUED', ?, ?)`
      ).bind(
        invoiceId,
        companyId,
        invoiceNumber,
        fy,
        deviceSeries,
        seqNo,
        orderId,
        tripId,
        paymentMode,
        paidPaise,
        udhaarPaise,
        creditLimitExceeded,
        creditLimitFlagReason,
        invoiceDateMs,
        company.legal_name || company.name,
        company.gstin ?? null,
        company.state_code ?? null,
        company.business_address ?? null,
        buyer.id,
        buyer.name,
        params.buyerGstin ?? null,
        buyerStateCode ?? null,
        buyer.address ?? null,
        isInterState ? 1 : 0,
        pricesIncludeGst ? 1 : 0,
        totalTaxable,
        totalCgst,
        totalSgst,
        totalIgst,
        totalCess,
        roundOffPaise,
        totalPaise,
        userId,
        nowMs
      ),
      ...lineStmts,
      ...vanDeductStmts,
      ...ledgerStmts,
      ...extraBatchStmts,
    ]);
  } catch (err: any) {
    const msg = String(err?.message || '');
    if (msg.includes('UNIQUE') && msg.includes('invoice_number')) {
      return {
        ok: false,
        httpStatus: 409,
        errorCode: 'DUPLICATE_INVOICE_NUMBER',
        errorMessage: `Duplicate invoice number '${invoiceNumber}' for FY ${fy}. Never renumbered.`,
        invoiceNumber,
        recordRejection: true,
      };
    }
    throw err;
  }

  return {
    ok: true,
    invoiceId,
    invoiceNumber,
    financialYear: fy,
    deviceSeries,
    sequenceNo: seqNo,
    tripId,
    paymentMode,
    taxablePaise: totalTaxable,
    cgstPaise: totalCgst,
    sgstPaise: totalSgst,
    igstPaise: totalIgst,
    cessPaise: totalCess,
    roundOffPaise,
    totalPaise,
    paidPaise,
    udhaarPaise,
    creditLimitExceeded: Boolean(creditLimitExceeded),
    creditLimitFlagReason,
    lines: computedLines,
  };
}
