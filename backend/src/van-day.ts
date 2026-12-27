import { Hono } from 'hono';
import { computeGstLine, computeRoundOff, formatInvoiceNumber, getIndianFinancialYearCode } from './gst-invoice';
import { normalizeRole } from './security';

/**
 * Van-Sales Day API module (Tasks 2, 3, 4, 6, 7):
 * - Company GST/UPI billing settings
 * - Immutable GST invoices & cancel
 * - Van stock load / accept / unload (non-negative & no double-counting)
 * - Udhaar ledger statement, ageing (0-7, 8-15, 16-30, 30+ days), opening balance import
 * - Daily evening settlement & Owner close (locked by SQLite trigger once CLOSED)
 */
export function createVanDayRouter(authMiddleware: any) {
  const router = new Hono<any>();
  router.use('*', authMiddleware);

  // --------------------------------------------------------------------------
  // 1. Company GST & UPI billing settings
  // --------------------------------------------------------------------------
  router.get('/company-settings', async (c) => {
    const user = c.get('user');
    const row = await c.env.DB.prepare(
      `SELECT id, name, legal_name AS legalName, gstin, state_code AS stateCode,
              upi_id AS upiId, business_address AS businessAddress,
              gst_inclusive AS gstInclusive
       FROM companies WHERE id = ?`
    ).bind(user.company_id).first() as any;
    if (!row) return c.json({ error: 'Company not found' }, 404);
    return c.json({ ...row, gstInclusive: Boolean(row.gstInclusive ?? 1) });
  });

  router.put('/company-settings', async (c) => {
    const user = c.get('user');
    if (!['OWNER', 'ADMIN'].includes(normalizeRole(user.role))) {
      return c.json({ error: 'Permission denied: owner or admin required' }, 403);
    }
    const body = await c.req.json();
    const gstInclusive = body.gstInclusive === false ? 0 : 1;
    const gstin = body.gstin ? String(body.gstin).trim().toUpperCase() : null;
    const stateCode = body.stateCode ? String(body.stateCode).trim() : null;
    const upiId = body.upiId ? String(body.upiId).trim() : null;
    const legalName = body.legalName ? String(body.legalName).trim() : null;
    const businessAddress = body.businessAddress ? String(body.businessAddress).trim() : null;

    await c.env.DB.prepare(
      `UPDATE companies
       SET gst_inclusive = ?, gstin = ?, state_code = ?, upi_id = ?, legal_name = ?, business_address = ?
       WHERE id = ?`
    ).bind(gstInclusive, gstin, stateCode, upiId, legalName, businessAddress, user.company_id).run();

    return c.json({
      success: true,
      settings: { gstInclusive: Boolean(gstInclusive), gstin, stateCode, upiId, legalName, businessAddress },
    });
  });

  // --------------------------------------------------------------------------
  // 1b. Server-assigned device bill series (no hard-coded 'A1')
  // --------------------------------------------------------------------------
  router.post('/device-series', async (c) => {
    const user = c.get('user');
    const body = await c.req.json().catch(() => ({}));
    const deviceId = String(body.deviceId ?? '').trim();
    if (!deviceId || deviceId.length > 128) {
      return c.json({ error: 'Valid deviceId (1..128 chars) is required' }, 400);
    }
    const existing = await c.env.DB.prepare(
      `SELECT series_code AS seriesCode, device_id AS deviceId, created_at AS createdAt
       FROM device_bill_series WHERE company_id = ? AND device_id = ?`
    ).bind(user.company_id, deviceId).first() as any;
    if (existing) {
      return c.json({ success: true, ...existing, reused: true });
    }
    const cntRow = await c.env.DB.prepare(
      `SELECT COUNT(*) AS cnt FROM device_bill_series WHERE company_id = ?`
    ).bind(user.company_id).first() as any;
    let nextNum = Number(cntRow?.cnt ?? 0) + 1;
    let seriesCode = `V${nextNum}`;
    const now = Date.now();
    // Retry briefly if concurrent assignment grabbed the same sequence number
    for (let attempt = 0; attempt < 5; attempt++) {
      try {
        await c.env.DB.prepare(
          `INSERT INTO device_bill_series (id, company_id, device_id, series_code, assigned_by, created_at)
           VALUES (?, ?, ?, ?, ?, ?)`
        ).bind(`dbs_${crypto.randomUUID().slice(0, 10)}`, user.company_id, deviceId, seriesCode, user.sub, now).run();
        return c.json({ success: true, deviceId, seriesCode, createdAt: now, reused: false }, 201);
      } catch (e: any) {
        const msg = String(e?.message || '');
        if (msg.includes('device_id')) {
          const raceWinner = await c.env.DB.prepare(
            `SELECT series_code AS seriesCode, device_id AS deviceId, created_at AS createdAt
             FROM device_bill_series WHERE company_id = ? AND device_id = ?`
          ).bind(user.company_id, deviceId).first() as any;
          if (raceWinner) return c.json({ success: true, ...raceWinner, reused: true });
        }
        nextNum++;
        seriesCode = `V${nextNum}`;
      }
    }
    return c.json({ error: 'Could not allocate unique device bill series' }, 409);
  });

  // --------------------------------------------------------------------------
  // 2. Immutable GST Invoices (using product's own HSN & GST bps — NO defaults)
  // --------------------------------------------------------------------------
  router.post('/invoices', async (c) => {
    const user = c.get('user');
    const role = normalizeRole(user.role);
    if (!['OWNER', 'ADMIN', 'SALES', 'DELIVERY'].includes(role)) {
      return c.json({ error: 'Permission denied' }, 403);
    }
    const body = await c.req.json();
    const buyerId = String(body.buyerId ?? body.retailerId ?? '').trim();
    const deviceSeries = String(body.deviceSeries ?? 'A1').trim().toUpperCase();
    const seqNo = Math.floor(Number(body.sequenceNo ?? 0));
    const linesInput = Array.isArray(body.lines) ? body.lines : [];
    const invoiceDateMs = Number(body.invoiceDateMs ?? Date.now());
    const fy = getIndianFinancialYearCode(invoiceDateMs);

    if (!buyerId || linesInput.length === 0 || seqNo <= 0) {
      return c.json({ error: 'buyerId, positive sequenceNo, and non-empty lines[] are required' }, 400);
    }

    let invoiceNumber: string;
    try {
      invoiceNumber = formatInvoiceNumber(deviceSeries, fy, seqNo);
    } catch (e: any) {
      return c.json({ error: e.message }, 400);
    }

    const company = await c.env.DB.prepare(
      `SELECT name, legal_name, gstin, state_code, business_address, gst_inclusive
       FROM companies WHERE id = ?`
    ).bind(user.company_id).first() as any;
    const buyer = await c.env.DB.prepare(
      `SELECT id, name, address FROM retailers WHERE id = ? AND company_id = ?`
    ).bind(buyerId, user.company_id).first() as any;
    if (!company || !buyer) return c.json({ error: 'Company or buyer not found' }, 404);

    const pricesIncludeGst = body.pricesIncludeGst !== undefined
      ? Boolean(body.pricesIncludeGst)
      : Boolean(company.gst_inclusive ?? 1);
    const buyerStateCode = body.buyerStateCode ? String(body.buyerStateCode).trim() : company.state_code;
    const isInterState = Boolean(company.state_code && buyerStateCode && company.state_code !== buyerStateCode);

    const invoiceId = body.id || `INV_${crypto.randomUUID().slice(0, 12)}`;
    const now = Date.now();
    let totalTaxable = 0;
    let totalCgst = 0;
    let totalSgst = 0;
    let totalIgst = 0;
    let totalCess = 0;
    let rawTotal = 0;

    const lineStmts: any[] = [];
    const computedLines: any[] = [];

    for (const item of linesInput) {
      const productId = String(item.productId ?? '').trim();
      const qty = Math.floor(Number(item.quantity ?? 0));
      const freeQty = Math.floor(Number(item.freeQuantity ?? 0));
      const product = await c.env.DB.prepare(
        `SELECT id, name, price_paise, unit, hsn_code, gst_rate_bps, cess_rate_bps
         FROM products WHERE id = ? AND company_id = ?`
      ).bind(productId, user.company_id).first() as any;
      if (!product) return c.json({ error: `Product not found: ${productId}` }, 404);

      let calc;
      try {
        calc = computeGstLine({
          hsnCode: product.hsn_code,
          unitPricePaise: Math.floor(Number(item.unitPricePaise ?? product.price_paise)),
          quantity: qty,
          gstRateBps: product.gst_rate_bps,
          cessRateBps: product.cess_rate_bps ?? 0,
          pricesIncludeGst,
          isInterState,
        });
      } catch (e: any) {
        return c.json({ error: `Product "${product.name}": ${e.message}` }, 400);
      }

      totalTaxable += calc.taxablePaise;
      totalCgst += calc.cgstPaise;
      totalSgst += calc.sgstPaise;
      totalIgst += calc.igstPaise;
      totalCess += calc.cessPaise;
      rawTotal += calc.totalLinePaise;

      const lineObj = {
        id: `INVL_${crypto.randomUUID().slice(0, 10)}`,
        productId: product.id,
        productName: product.name,
        hsnCode: product.hsn_code,
        gstRateBps: product.gst_rate_bps,
        cessRateBps: product.cess_rate_bps ?? 0,
        quantity: qty,
        freeQuantity: freeQty,
        unitName: String(item.unitName ?? product.unit ?? 'packet'),
        ratePaise: Math.floor(Number(item.unitPricePaise ?? product.price_paise)),
        ...calc,
      };
      computedLines.push(lineObj);
      lineStmts.push(
        c.env.DB.prepare(
          `INSERT INTO gst_invoice_lines (id, invoice_id, company_id, product_id, product_name, hsn_code, gst_rate_bps, cess_rate_bps, quantity, free_quantity, unit_name, rate_paise, taxable_paise, cgst_paise, sgst_paise, igst_paise, cess_paise, total_paise)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
        ).bind(
          lineObj.id, invoiceId, user.company_id, lineObj.productId, lineObj.productName,
          lineObj.hsnCode, lineObj.gstRateBps, lineObj.cessRateBps, lineObj.quantity, lineObj.freeQuantity,
          lineObj.unitName, lineObj.ratePaise, lineObj.taxablePaise, lineObj.cgstPaise, lineObj.sgstPaise,
          lineObj.igstPaise, lineObj.cessPaise, lineObj.totalLinePaise
        )
      );
    }

    const { roundOffPaise, totalPaise } = computeRoundOff(rawTotal);
    const paymentMode = String(body.paymentMode ?? 'CASH').trim().toUpperCase();
    const tripId = body.tripId ? String(body.tripId).trim() : null;
    let udhaarPaise = 0;
    let paidPaise = totalPaise;
    if (paymentMode === 'UDHAAR') {
      udhaarPaise = totalPaise;
      paidPaise = 0;
    } else if (paymentMode === 'PART') {
      udhaarPaise = Math.max(0, Math.min(totalPaise, Math.floor(Number(body.udhaarPaise ?? 0))));
      paidPaise = totalPaise - udhaarPaise;
    }

    try {
      await c.env.DB.batch([
        c.env.DB.prepare(
          `INSERT INTO gst_invoices (id, company_id, invoice_number, financial_year, device_series, sequence_no, order_id, trip_id, payment_mode, paid_paise, udhaar_paise, doc_type, invoice_date, seller_name, seller_gstin, seller_state_code, seller_address, buyer_id, buyer_name, buyer_gstin, buyer_state_code, buyer_address, is_inter_state, prices_include_gst, taxable_paise, cgst_paise, sgst_paise, igst_paise, cess_paise, round_off_paise, total_paise, status, created_by, created_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'INVOICE', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'ISSUED', ?, ?)`
        ).bind(
          invoiceId, user.company_id, invoiceNumber, fy, deviceSeries, seqNo, body.orderId ?? null, tripId, paymentMode, paidPaise, udhaarPaise, invoiceDateMs,
          company.legal_name || company.name, company.gstin ?? null, company.state_code ?? null, company.business_address ?? null,
          buyer.id, buyer.name, body.buyerGstin ?? null, buyerStateCode ?? null, buyer.address ?? null,
          isInterState ? 1 : 0, pricesIncludeGst ? 1 : 0,
          totalTaxable, totalCgst, totalSgst, totalIgst, totalCess, roundOffPaise, totalPaise,
          user.sub, now
        ),
        ...lineStmts,
      ]);
    } catch (err: any) {
      if (String(err?.message || '').includes('UNIQUE')) {
        return c.json({ error: `Duplicate invoice number: ${invoiceNumber} for FY ${fy}` }, 409);
      }
      throw err;
    }

    return c.json({
      success: true,
      invoice: {
        id: invoiceId, invoiceNumber, financialYear: fy, status: 'ISSUED',
        taxablePaise: totalTaxable, cgstPaise: totalCgst, sgstPaise: totalSgst,
        igstPaise: totalIgst, cessPaise: totalCess, roundOffPaise, totalPaise,
        lines: computedLines,
      },
    }, 201);
  });

  router.get('/invoices', async (c) => {
    const user = c.get('user');
    const { results } = await c.env.DB.prepare(
      `SELECT * FROM gst_invoices WHERE company_id = ? ORDER BY created_at DESC`
    ).bind(user.company_id).all();
    return c.json({ invoices: results || [] });
  });

  router.get('/invoices/:id', async (c) => {
    const user = c.get('user');
    const id = c.req.param('id');
    const inv = await c.env.DB.prepare('SELECT * FROM gst_invoices WHERE id = ? AND company_id = ?')
      .bind(id, user.company_id).first();
    if (!inv) return c.json({ error: 'Invoice not found' }, 404);
    const { results: lines } = await c.env.DB.prepare('SELECT * FROM gst_invoice_lines WHERE invoice_id = ? AND company_id = ?')
      .bind(id, user.company_id).all();
    return c.json({ invoice: inv, lines: lines || [] });
  });

  router.post('/invoices/:id/cancel', async (c) => {
    const user = c.get('user');
    if (!['OWNER', 'ADMIN'].includes(normalizeRole(user.role))) {
      return c.json({ error: 'Permission denied: owner or admin required' }, 403);
    }
    const id = c.req.param('id');
    const body = await c.req.json();
    const reason = String(body.reason ?? '').trim();
    if (!reason) return c.json({ error: 'Cancel reason is required' }, 400);

    try {
      const res = await c.env.DB.prepare(
        `UPDATE gst_invoices SET status = 'CANCELLED', cancel_reason = ? WHERE id = ? AND company_id = ? AND status = 'ISSUED'`
      ).bind(reason, id, user.company_id).run();
      if ((res.meta?.changes ?? 0) === 0) {
        return c.json({ error: 'Invoice not found or already cancelled' }, 409);
      }
      return c.json({ success: true, id, status: 'CANCELLED', reason });
    } catch (e: any) {
      return c.json({ error: String(e?.message || e) }, 400);
    }
  });

  // --------------------------------------------------------------------------
  // 3. Van Stock Load / Accept / Unload (reuses van_stock_allocations)
  // --------------------------------------------------------------------------
  router.post('/load', async (c) => {
    const user = c.get('user');
    if (!['OWNER', 'ADMIN', 'WAREHOUSE'].includes(normalizeRole(user.role))) {
      return c.json({ error: 'Permission denied: warehouse, admin, or owner required' }, 403);
    }
    const body = await c.req.json();
    const tripId = String(body.tripId ?? `trip_van_${crypto.randomUUID().slice(0, 10)}`).trim();
    const driverUserId = String(body.driverUserId ?? user.sub).trim();
    const items = Array.isArray(body.items) ? body.items : [];
    if (!tripId || items.length === 0) {
      return c.json({ error: 'tripId and non-empty items[] are required' }, 400);
    }

    const now = Date.now();
    const stmts: any[] = [];
    // Ensure a valid delivery_trips row exists for FK integrity when loading a new van-sales day trip
    const existingTrip = await c.env.DB.prepare('SELECT id FROM delivery_trips WHERE id = ? AND company_id = ?')
      .bind(tripId, user.company_id).first();
    if (!existingTrip) {
      stmts.push(
        c.env.DB.prepare(
          `INSERT INTO delivery_trips (id, company_id, trip_number, driver_user_id, vehicle_number, route_area, status, created_by, created_at, updated_at)
           VALUES (?, ?, ?, ?, ?, ?, 'PLANNED', ?, ?, ?)`
        ).bind(tripId, user.company_id, `VAN-${tripId.slice(-6).toUpperCase()}`, driverUserId, body.vehicleNumber ?? null, body.routeArea ?? null, user.sub, now, now)
      );
    }
    for (const it of items) {
      const productId = String(it.productId ?? '').trim();
      const qty = Math.floor(Number(it.quantity ?? 0));
      if (!productId || qty <= 0) {
        return c.json({ error: 'Each item requires productId and positive integer quantity' }, 400);
      }
      const p = await c.env.DB.prepare(
        `SELECT id, stock_quantity, reserved_quantity FROM products WHERE id = ? AND company_id = ?`
      ).bind(productId, user.company_id).first() as any;
      if (!p) return c.json({ error: `Product not found: ${productId}` }, 404);
      const avail = Number(p.stock_quantity) - Number(p.reserved_quantity ?? 0);
      if (avail < qty) {
        return c.json({ error: `Insufficient godown stock for ${productId}: available ${avail}, requested ${qty}` }, 409);
      }
      const allocId = `vsa_${crypto.randomUUID().slice(0, 12)}`;
      stmts.push(
        c.env.DB.prepare(`UPDATE products SET stock_quantity = stock_quantity - ? WHERE id = ? AND company_id = ? AND stock_quantity >= ?`)
          .bind(qty, productId, user.company_id, qty),
        c.env.DB.prepare(
          `INSERT INTO van_stock_allocations (id, company_id, trip_id, product_id, batch_id, allocated_qty, delivered_qty, returned_qty, damaged_qty, status, created_at, updated_at)
           VALUES (?, ?, ?, ?, ?, ?, 0, 0, 0, 'ALLOCATED', ?, ?)`
        ).bind(allocId, user.company_id, tripId, productId, it.batchId ?? null, qty, now, now)
      );
    }
    await c.env.DB.batch(stmts);
    return c.json({ success: true, tripId, loadedItems: items.length }, 201);
  });

  // --------------------------------------------------------------------------
  // Active trip lookup & trip-ownership guard
  // --------------------------------------------------------------------------
  router.get('/trips/active', async (c) => {
    const user = c.get('user');
    const role = normalizeRole(user.role);
    const sql = ['OWNER', 'ADMIN', 'WAREHOUSE'].includes(role)
      ? `SELECT id, trip_number AS tripNumber, driver_user_id AS driverUserId, vehicle_number AS vehicleNumber, route_area AS routeArea, status, created_at AS createdAt
         FROM delivery_trips WHERE company_id = ? AND status IN ('PLANNED', 'IN_TRANSIT', 'DISPATCHED') ORDER BY created_at DESC`
      : `SELECT id, trip_number AS tripNumber, driver_user_id AS driverUserId, vehicle_number AS vehicleNumber, route_area AS routeArea, status, created_at AS createdAt
         FROM delivery_trips WHERE company_id = ? AND driver_user_id = ? AND status IN ('PLANNED', 'IN_TRANSIT', 'DISPATCHED') ORDER BY created_at DESC`;
    const stmt = ['OWNER', 'ADMIN', 'WAREHOUSE'].includes(role)
      ? c.env.DB.prepare(sql).bind(user.company_id)
      : c.env.DB.prepare(sql).bind(user.company_id, user.sub);
    const { results } = await stmt.all();
    return c.json({ trips: results || [] });
  });

  // --------------------------------------------------------------------------
  // Rejected offline van bills (audit trail + resolution)
  // --------------------------------------------------------------------------
  router.get('/rejected-bills', async (c) => {
    const user = c.get('user');
    const tripId = c.req.query('tripId')?.trim();
    const status = c.req.query('status')?.trim().toUpperCase();
    const role = normalizeRole(user.role);
    const clauses: string[] = ['company_id = ?'];
    const params: any[] = [user.company_id];
    if (tripId) { clauses.push('trip_id = ?'); params.push(tripId); }
    if (status) { clauses.push('status = ?'); params.push(status); }
    if (!['OWNER', 'ADMIN', 'WAREHOUSE'].includes(role)) {
      clauses.push('user_id = ?');
      params.push(user.sub);
    }
    const { results } = await c.env.DB.prepare(
      `SELECT * FROM van_rejected_bills WHERE ${clauses.join(' AND ')} ORDER BY created_at DESC`
    ).bind(...params).all();
    return c.json({ rejectedBills: results || [] });
  });

  router.post('/rejected-bills/:id/resolve', async (c) => {
    const user = c.get('user');
    const id = c.req.param('id');
    const body = await c.req.json().catch(() => ({}));
    const action = String(body.action ?? '').trim().toUpperCase();
    const note = String(body.note ?? '').trim();
    if (!['CORRECT', 'CANCEL'].includes(action) || !note) {
      return c.json({ error: 'action (CORRECT or CANCEL) and non-empty note are required' }, 400);
    }
    const existing = await c.env.DB.prepare(
      `SELECT * FROM van_rejected_bills WHERE id = ? AND company_id = ?`
    ).bind(id, user.company_id).first() as any;
    if (!existing) return c.json({ error: 'Rejected bill record not found' }, 404);
    const role = normalizeRole(user.role);
    if (!['OWNER', 'ADMIN'].includes(role) && existing.user_id !== user.sub) {
      return c.json({ error: 'Permission denied' }, 403);
    }
    if (existing.status !== 'OPEN') {
      return c.json({ error: `Rejected bill already resolved as ${existing.status}` }, 409);
    }
    const newStatus = action === 'CORRECT' ? 'CORRECTED' : 'CANCELLED';
    const now = Date.now();
    await c.env.DB.prepare(
      `UPDATE van_rejected_bills SET status = ?, resolution_note = ?, resolved_by = ?, resolved_at = ?, updated_at = ?
       WHERE id = ? AND company_id = ? AND status = 'OPEN'`
    ).bind(newStatus, note, user.sub, now, now, id, user.company_id).run();
    return c.json({ success: true, id, status: newStatus, resolutionNote: note, resolvedBy: user.sub, resolvedAt: now });
  });

  router.get('/load/:tripId', async (c) => {
    const user = c.get('user');
    const role = normalizeRole(user.role);
    const tripId = c.req.param('tripId');
    const trip = await c.env.DB.prepare('SELECT id, driver_user_id FROM delivery_trips WHERE id = ? AND company_id = ?')
      .bind(tripId, user.company_id).first() as any;
    if (trip && !['OWNER', 'ADMIN', 'WAREHOUSE'].includes(role) && trip.driver_user_id !== user.sub) {
      return c.json({ error: 'Permission denied: salesman can only view his own trip' }, 403);
    }
    const { results } = await c.env.DB.prepare(
      `SELECT v.*, p.name AS product_name, p.hsn_code, p.gst_rate_bps
       FROM van_stock_allocations v
       LEFT JOIN products p ON p.id = v.product_id AND p.company_id = v.company_id
       WHERE v.company_id = ? AND v.trip_id = ?`
    ).bind(user.company_id, tripId).all();
    return c.json({
      tripId,
      allocations: (results || []).map((r: any) => {
        const shortage = Number(r.allocated_qty) - Number(r.delivered_qty) - Number(r.returned_qty) - Number(r.damaged_qty);
        return {
          ...r,
          available_qty: Math.max(0, shortage),
          shortage_qty: shortage,
        };
      }),
    });
  });

  router.post('/load/:tripId/accept', async (c) => {
    const user = c.get('user');
    const role = normalizeRole(user.role);
    const tripId = c.req.param('tripId');
    const trip = await c.env.DB.prepare('SELECT id, driver_user_id FROM delivery_trips WHERE id = ? AND company_id = ?')
      .bind(tripId, user.company_id).first() as any;
    if (!trip) return c.json({ error: 'Trip not found' }, 404);
    if (!['OWNER', 'ADMIN', 'WAREHOUSE'].includes(role) && trip.driver_user_id !== user.sub) {
      return c.json({ error: 'Permission denied: salesman can only accept his own trip' }, 403);
    }
    const now = Date.now();
    const res = await c.env.DB.prepare(
      `UPDATE van_stock_allocations SET status = 'IN_TRANSIT', updated_at = ?
       WHERE company_id = ? AND trip_id = ? AND status = 'ALLOCATED'`
    ).bind(now, user.company_id, tripId).run();
    return c.json({ success: true, tripId, acceptedRows: res.meta?.changes ?? 0 });
  });

  router.post('/unload', async (c) => {
    const user = c.get('user');
    const role = normalizeRole(user.role);
    const body = await c.req.json();
    const allocationId = String(body.allocationId ?? '').trim();
    const returnedQty = Math.floor(Number(body.returnedQty ?? 0));
    const damagedQty = Math.floor(Number(body.damagedQty ?? 0));
    if (!allocationId || returnedQty < 0 || damagedQty < 0) {
      return c.json({ error: 'allocationId and non-negative returnedQty/damagedQty are required' }, 400);
    }
    const row = await c.env.DB.prepare(
      `SELECT * FROM van_stock_allocations WHERE id = ? AND company_id = ?`
    ).bind(allocationId, user.company_id).first() as any;
    if (!row) return c.json({ error: 'Allocation not found' }, 404);
    const trip = await c.env.DB.prepare('SELECT id, driver_user_id FROM delivery_trips WHERE id = ? AND company_id = ?')
      .bind(row.trip_id, user.company_id).first() as any;
    if (trip && !['OWNER', 'ADMIN', 'WAREHOUSE'].includes(role) && trip.driver_user_id !== user.sub) {
      return c.json({ error: 'Permission denied: salesman can only unload his own trip' }, 403);
    }
    if (row.status === 'RECONCILED') {
      return c.json({ error: 'Allocation already reconciled (prevents double unload)' }, 409);
    }
    const totalOut = Number(row.delivered_qty) + Number(row.returned_qty) + Number(row.damaged_qty) + returnedQty + damagedQty;
    if (totalOut > Number(row.allocated_qty)) {
      return c.json({ error: `Unload exceeds allocated stock (${totalOut} > ${row.allocated_qty})` }, 409);
    }
    const now = Date.now();
    const stmts: any[] = [
      c.env.DB.prepare(
        `UPDATE van_stock_allocations
         SET returned_qty = returned_qty + ?, damaged_qty = damaged_qty + ?, status = 'RECONCILED', updated_at = ?
         WHERE id = ? AND company_id = ? AND status != 'RECONCILED'`
      ).bind(returnedQty, damagedQty, now, allocationId, user.company_id),
    ];
    // Only saleable returned stock goes back to godown (damaged stock never re-enters saleable inventory)
    if (returnedQty > 0) {
      stmts.push(
        c.env.DB.prepare(`UPDATE products SET stock_quantity = stock_quantity + ? WHERE id = ? AND company_id = ?`)
          .bind(returnedQty, row.product_id, user.company_id)
      );
    }
    await c.env.DB.batch(stmts);
    return c.json({ success: true, allocationId, returnedQty, damagedQty, status: 'RECONCILED' });
  });

  // --------------------------------------------------------------------------
  // 4. Udhaar Ledger Statement, Ageing (0-7, 8-15, 16-30, 30+ days) & Opening Balance
  // --------------------------------------------------------------------------
  router.get('/ledger/:retailerId/statement', async (c) => {
    const user = c.get('user');
    const retailerId = c.req.param('retailerId');
    const { results } = await c.env.DB.prepare(
      `SELECT id, entry_type, amount_paise, reference_id, notes, created_at
       FROM retailer_ledgers
       WHERE company_id = ? AND retailer_id = ?
       ORDER BY created_at ASC`
    ).bind(user.company_id, retailerId).all();
    const entries = results || [];
    let balancePaise = 0;
    const now = Date.now();
    const ageing = { d0_7: 0, d8_15: 0, d16_30: 0, d30_plus: 0 };

    for (const e of entries as any[]) {
      const amt = Math.abs(Number(e.amount_paise ?? 0));
      const et = String(e.entry_type ?? '').toUpperCase();
      const isCredit = et === 'PAYMENT_CREDIT' || et === 'RETURN_CREDIT';
      if (!isCredit) {
        balancePaise += amt;
        const days = Math.floor((now - Number(e.created_at ?? now)) / 86400000);
        if (days <= 7) ageing.d0_7 += amt;
        else if (days <= 15) ageing.d8_15 += amt;
        else if (days <= 30) ageing.d16_30 += amt;
        else ageing.d30_plus += amt;
      } else {
        balancePaise -= amt;
      }
    }
    return c.json({ retailerId, balancePaise, ageing, entries });
  });

  router.post('/ledger/opening-balance', async (c) => {
    const user = c.get('user');
    if (!['OWNER', 'ADMIN'].includes(normalizeRole(user.role))) {
      return c.json({ error: 'Permission denied: owner or admin required' }, 403);
    }
    const body = await c.req.json();
    const retailerId = String(body.retailerId ?? '').trim();
    const amountPaise = Math.floor(Number(body.amountPaise ?? 0));
    if (!retailerId || amountPaise <= 0) {
      return c.json({ error: 'retailerId and positive integer amountPaise are required' }, 400);
    }
    const prev = await c.env.DB.prepare(
      `SELECT running_balance_paise FROM retailer_ledgers WHERE company_id = ? AND retailer_id = ? ORDER BY created_at DESC LIMIT 1`
    ).bind(user.company_id, retailerId).first() as any;
    const prevBal = Number(prev?.running_balance_paise ?? 0);
    const runningBalancePaise = prevBal + amountPaise;
    const id = `led_open_${crypto.randomUUID().slice(0, 10)}`;
    const now = Date.now();
    await c.env.DB.prepare(
      `INSERT INTO retailer_ledgers (id, company_id, retailer_id, entry_type, amount_paise, running_balance_paise, reference_id, notes, created_by, created_at)
       VALUES (?, ?, ?, 'ADJUSTMENT', ?, ?, 'OPENING_BALANCE', ?, ?, ?)`
    ).bind(id, user.company_id, retailerId, amountPaise, runningBalancePaise, String(body.notes ?? 'Opening balance import'), user.sub, now).run();
    return c.json({ success: true, id, retailerId, amountPaise, runningBalancePaise }, 201);
  });

  // --------------------------------------------------------------------------
  // 5. Daily Evening Settlement — SERVER-CALCULATED ONLY (ignores client totals!)
  //    User sends ONLY cashHandedOverPaise + tripId.
  //    Only OWNER or ADMIN may close a day; blocked while pending/rejected bills exist.
  // --------------------------------------------------------------------------
  router.post('/settlements/compute', async (c) => {
    const user = c.get('user');
    const role = normalizeRole(user.role);
    const body = await c.req.json().catch(() => ({}));
    const requestedTripId = String(body.tripId ?? '').trim();
    const cashHandedOverPaise = Math.max(0, Math.floor(Number(body.cashHandedOverPaise ?? 0)));
    const settlementDate = String(body.settlementDate ?? new Date(Date.now() + 19800000).toISOString().slice(0, 10));

    let trip: any = null;
    if (requestedTripId) {
      trip = await c.env.DB.prepare(
        `SELECT id, driver_user_id FROM delivery_trips WHERE id = ? AND company_id = ?`
      ).bind(requestedTripId, user.company_id).first();
      if (!trip) return c.json({ error: `Trip not found: ${requestedTripId}` }, 404);
      if (!['OWNER', 'ADMIN'].includes(role) && trip.driver_user_id !== user.sub) {
        return c.json({ error: 'Permission denied: salesman can only settle his own trip' }, 403);
      }
    } else {
      trip = await c.env.DB.prepare(
        `SELECT id, driver_user_id FROM delivery_trips WHERE company_id = ? AND driver_user_id = ? ORDER BY created_at DESC LIMIT 1`
      ).bind(user.company_id, user.sub).first();
    }

    const tripId = trip?.id ?? null;
    const salespersonId = trip?.driver_user_id ?? user.sub;

    // Server calculates ALL quantities strictly from van_stock_allocations (client values IGNORED)
    const allocAgg = tripId
      ? await c.env.DB.prepare(
          `SELECT
             COALESCE(SUM(allocated_qty), 0) AS loaded_qty,
             COALESCE(SUM(delivered_qty), 0) AS sold_qty,
             COALESCE(SUM(returned_qty), 0) AS returned_qty,
             COALESCE(SUM(damaged_qty), 0) AS damaged_qty
           FROM van_stock_allocations WHERE company_id = ? AND trip_id = ?`
        ).bind(user.company_id, tripId).first() as any
      : { loaded_qty: 0, sold_qty: 0, returned_qty: 0, damaged_qty: 0 };

    const loadedQty = Number(allocAgg?.loaded_qty ?? 0);
    const soldQty = Number(allocAgg?.sold_qty ?? 0);
    const returnedQty = Number(allocAgg?.returned_qty ?? 0);
    const damagedQty = Number(allocAgg?.damaged_qty ?? 0);
    const shortageQty = loadedQty - soldQty - returnedQty - damagedQty;

    // Server calculates cash/UPI/udhaar strictly from issued GST invoices + trip receipts (each rupee counted once!)
    const invAgg = tripId
      ? await c.env.DB.prepare(
          `SELECT
             COALESCE(SUM(CASE WHEN payment_mode = 'CASH' THEN paid_paise WHEN payment_mode = 'PART' THEN paid_paise ELSE 0 END), 0) AS cash_invoice_paise,
             COALESCE(SUM(CASE WHEN payment_mode = 'UPI' THEN paid_paise ELSE 0 END), 0) AS upi_invoice_paise,
             COALESCE(SUM(udhaar_paise), 0) AS udhaar_total_paise,
             COALESCE(SUM(credit_limit_exceeded), 0) AS credit_flagged_count
           FROM gst_invoices WHERE company_id = ? AND trip_id = ? AND status = 'ISSUED'`
        ).bind(user.company_id, tripId).first() as any
      : { cash_invoice_paise: 0, upi_invoice_paise: 0, udhaar_total_paise: 0, credit_flagged_count: 0 };

    const rcptAgg = tripId
      ? await c.env.DB.prepare(
          `SELECT
             COALESCE(SUM(CASE WHEN UPPER(COALESCE(payment_mode, reference_id, 'CASH')) = 'CASH' THEN ABS(amount_paise) ELSE 0 END), 0) AS cash_receipts_paise,
             COALESCE(SUM(CASE WHEN UPPER(COALESCE(payment_mode, reference_id, '')) = 'UPI' THEN ABS(amount_paise) ELSE 0 END), 0) AS upi_receipts_paise
           FROM retailer_ledgers
           WHERE company_id = ? AND trip_id = ? AND entry_type = 'PAYMENT_CREDIT'`
        ).bind(user.company_id, tripId).first() as any
      : { cash_receipts_paise: 0, upi_receipts_paise: 0 };

    const cashInvoicePaise = Number(invAgg?.cash_invoice_paise ?? 0);
    const cashReceiptsPaise = Number(rcptAgg?.cash_receipts_paise ?? 0);
    const upiInvoicePaise = Number(invAgg?.upi_invoice_paise ?? 0);
    const upiReceiptsPaise = Number(rcptAgg?.upi_receipts_paise ?? 0);

    const cashExpectedPaise = cashInvoicePaise + cashReceiptsPaise;
    const upiTotalPaise = upiInvoicePaise + upiReceiptsPaise;
    const udhaarTotalPaise = Number(invAgg?.udhaar_total_paise ?? 0);
    const creditFlaggedCount = Number(invAgg?.credit_flagged_count ?? 0);
    const cashDiffPaise = cashHandedOverPaise - cashExpectedPaise;

    const rejRow = tripId
      ? await c.env.DB.prepare(
          `SELECT COUNT(*) AS cnt FROM van_rejected_bills WHERE company_id = ? AND trip_id = ? AND status = 'OPEN'`
        ).bind(user.company_id, tripId).first() as any
      : { cnt: 0 };
    const openRejectedBillsCount = Number(rejRow?.cnt ?? 0);

    const existing = await c.env.DB.prepare(
      `SELECT id, status FROM van_settlements WHERE company_id = ? AND salesperson_id = ? AND settlement_date = ?`
    ).bind(user.company_id, salespersonId, settlementDate).first() as any;

    if (existing && existing.status === 'CLOSED') {
      return c.json({ error: 'Settlement for this day is CLOSED and cannot be modified' }, 409);
    }

    const now = Date.now();
    const id = existing?.id || `set_${crypto.randomUUID().slice(0, 12)}`;
    if (existing) {
      await c.env.DB.prepare(
        `UPDATE van_settlements SET trip_id=?, loaded_qty=?, sold_qty=?, returned_qty=?, damaged_qty=?, shortage_qty=?, cash_expected_paise=?, cash_handed_over_paise=?, cash_diff_paise=?, upi_total_paise=?, udhaar_total_paise=?, updated_at=? WHERE id=? AND company_id=?`
      ).bind(tripId, loadedQty, soldQty, returnedQty, damagedQty, shortageQty, cashExpectedPaise, cashHandedOverPaise, cashDiffPaise, upiTotalPaise, udhaarTotalPaise, now, id, user.company_id).run();
    } else {
      await c.env.DB.prepare(
        `INSERT INTO van_settlements (id, company_id, salesperson_id, trip_id, settlement_date, loaded_qty, sold_qty, returned_qty, damaged_qty, shortage_qty, cash_expected_paise, cash_handed_over_paise, cash_diff_paise, upi_total_paise, udhaar_total_paise, status, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'OPEN', ?, ?)`
      ).bind(id, user.company_id, salespersonId, tripId, settlementDate, loadedQty, soldQty, returnedQty, damagedQty, shortageQty, cashExpectedPaise, cashHandedOverPaise, cashDiffPaise, upiTotalPaise, udhaarTotalPaise, now, now).run();
    }

    return c.json({
      success: true,
      settlement: {
        id, tripId, salespersonId, settlementDate,
        loadedQty, soldQty, returnedQty, damagedQty, shortageQty,
        cashExpectedPaise, cashHandedOverPaise, cashDiffPaise,
        upiTotalPaise, udhaarTotalPaise,
        creditFlaggedCount,
        openRejectedBillsCount,
        status: 'OPEN',
      },
    });
  });

  router.post('/settlements/:id/close', async (c) => {
    const user = c.get('user');
    const role = normalizeRole(user.role);
    if (!['OWNER', 'ADMIN'].includes(role)) {
      return c.json({ error: 'Permission denied: only OWNER or ADMIN can close a day' }, 403);
    }
    const id = c.req.param('id');
    const body = await c.req.json().catch(() => ({}));
    const pendingBillCount = Math.max(0, Math.floor(Number(body.pendingBillCount ?? 0)));
    const rejectedBillCount = Math.max(0, Math.floor(Number(body.rejectedBillCount ?? 0)));

    const settlement = await c.env.DB.prepare(
      `SELECT id, trip_id, status FROM van_settlements WHERE id = ? AND company_id = ?`
    ).bind(id, user.company_id).first() as any;
    if (!settlement) return c.json({ error: 'Settlement not found' }, 404);
    if (settlement.status === 'CLOSED') {
      return c.json({ error: 'Settlement already CLOSED' }, 409);
    }

    // Block day close while ANY pending or rejected bill exists for this trip
    if (pendingBillCount > 0 || rejectedBillCount > 0) {
      return c.json({
        error: `Cannot close day: phone reports ${pendingBillCount} pending and ${rejectedBillCount} rejected bill(s). Sync or resolve them first.`,
        code: 'PENDING_OR_REJECTED_BILLS',
      }, 409);
    }
    if (settlement.trip_id) {
      const openRej = await c.env.DB.prepare(
        `SELECT COUNT(*) AS cnt FROM van_rejected_bills WHERE company_id = ? AND trip_id = ? AND status = 'OPEN'`
      ).bind(user.company_id, settlement.trip_id).first() as any;
      const openCount = Number(openRej?.cnt ?? 0);
      if (openCount > 0) {
        return c.json({
          error: `Cannot close day: ${openCount} unresolved rejected bill(s) exist for trip ${settlement.trip_id}. Correct or cancel them first.`,
          code: 'UNRESOLVED_REJECTED_BILLS',
          openRejectedBillsCount: openCount,
        }, 409);
      }
    }

    const now = Date.now();
    try {
      const res = await c.env.DB.prepare(
        `UPDATE van_settlements SET status = 'CLOSED', closed_by = ?, closed_at = ?, updated_at = ?
         WHERE id = ? AND company_id = ? AND status = 'OPEN'`
      ).bind(user.sub, now, now, id, user.company_id).run();
      if ((res.meta?.changes ?? 0) === 0) {
        return c.json({ error: 'Settlement not found or already CLOSED' }, 409);
      }
      return c.json({ success: true, id, status: 'CLOSED', closedBy: user.sub, closedAt: now });
    } catch (e: any) {
      return c.json({ error: String(e?.message || e) }, 409);
    }
  });

  return router;
}
