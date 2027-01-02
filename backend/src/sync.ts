import { Hono } from 'hono';
import { normalizeRole, canPerform, resolveRetailerIdForUser } from './security';
import { computeGstLine, computeRoundOff, formatInvoiceNumber, getIndianFinancialYearCode } from './gst-invoice';
import { executeVanSale } from './van-sale-engine';
import { buildAttachRetailerToActiveRoute } from './retailer-route-link';

type Bindings = {
  DB: D1Database;
  JWT_SECRET: string;
};

type Variables = {
  user: {
    sub: string;
    sid: string;
    company_id: string;
    role: string;
    name: string;
  };
};

async function sha256Hex(data: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(data));
  return Array.from(new Uint8Array(digest)).map(b => b.toString(16).padStart(2, '0')).join('');
}

export function normalizeIndianPhone(raw: string): string {
  if (!raw) return '';
  let digits = raw.replace(/\D/g, '');
  if (digits.startsWith('910') && digits.length === 13) {
    digits = digits.substring(3);
  } else if (digits.startsWith('91') && digits.length === 12) {
    digits = digits.substring(2);
  } else if (digits.startsWith('0') && digits.length === 11) {
    digits = digits.substring(1);
  }
  return digits;
}

export function syncRouter(authMiddleware: any) {
  const router = new Hono<{ Bindings: Bindings; Variables: Variables }>();

  router.use('*', authMiddleware);

  // --------------------------------------------------------------------------
  // POST /sync/push — Chronological Batch Processing of Outbox Mutations
  // --------------------------------------------------------------------------
  router.post('/sync/push', async (c) => {
    const user = c.get('user');
    const userRole = normalizeRole(user.role);
    const tenantId = user.company_id;

    let body: any;
    try {
      body = await c.req.json();
    } catch {
      return c.json({ success: false, error: 'INVALID_JSON', message: 'Request body must be valid JSON' }, 400);
    }

    const { clientBatchId, organizationId, userId, mutations } = body || {};

    // 1. Strict Multi-Tenant Isolation
    const isTenantMatch = !organizationId || organizationId === tenantId;
    if (!isTenantMatch) {
      return c.json({
        success: false,
        error: 'TENANT_MISMATCH',
        message: `Cross-tenant violation: requested organizationId '${organizationId}' does not match authenticated tenant '${tenantId}'`
      }, 403);
    }

    const isUserMatch = !userId || userId === user.sub;
    if (!isUserMatch) {
      return c.json({
        success: false,
        error: 'USER_MISMATCH',
        message: `User identity violation: requested userId '${userId}' does not match token subject '${user.sub}'`
      }, 403);
    }

    if (!Array.isArray(mutations) || mutations.length === 0) {
      return c.json({ success: false, error: 'EMPTY_BATCH', message: 'mutations array is required and must not be empty' }, 400);
    }

    // 2. Fetch current maximum server sequence order for this tenant
    const maxSeqRow = await c.env.DB.prepare(
      'SELECT MAX(server_sequence_order) as maxSeq FROM server_outbox_audit WHERE organization_id = ?'
    ).bind(tenantId).first<{ maxSeq: number | null }>();

    let currentSeq = maxSeqRow?.maxSeq ?? 0;
    const results: any[] = [];
    const provisionalToRealRetailerId = new Map<string, string>();

    // 3. Process each mutation in strict order
    for (const m of mutations) {
      const {
        mutationId,
        sequenceOrder,
        idempotencyKey,
        mutationType,
        provisionalBusinessId,
        payload
      } = m || {};

      if (!idempotencyKey || !mutationType) {
        return c.json({ success: false, error: 'INVALID_MUTATION', message: 'idempotencyKey and mutationType are required' }, 400);
      }

      // Canonical payload hash
      const payloadString = JSON.stringify(payload ?? {});
      const payloadHash = await sha256Hex(payloadString);

      // Check idempotency table
      const existingAudit = await c.env.DB.prepare(
        'SELECT * FROM server_outbox_audit WHERE organization_id = ? AND idempotency_key = ?'
      ).bind(tenantId, idempotencyKey).first<any>();

      if (existingAudit) {
        if (existingAudit.payload_hash !== payloadHash) {
          // Idempotency payload mismatch -> Fail closed with 409 Conflict
          return c.json({
            success: false,
            error: 'IDEMPOTENCY_PAYLOAD_MISMATCH',
            mutationId,
            message: `Idempotency key ${idempotencyKey} was previously registered with a different payload snapshot.`
          }, 409);
        }

        // Exact match -> return cached result
        results.push({
          mutationId,
          status: 'COMMITTED',
          provisionalBusinessId: existingAudit.provisional_business_id,
          serverBusinessId: existingAudit.server_business_id,
          serverSequence: existingAudit.server_sequence_order,
          cached: true
        });
        if (existingAudit.provisional_business_id && existingAudit.server_business_id) {
          provisionalToRealRetailerId.set(existingAudit.provisional_business_id, existingAudit.server_business_id);
        }
        continue;
      }

      // 4. Role-Based Access Control (RBAC) Server Enforcement
      if (mutationType === 'CREATE_RETAILER') {
        const reqClass = (payload?.classType || payload?.classification || 'NEW').trim();
        const reqCreditLimit = Number(payload?.defaultCreditLimitPaise || 0);

        if (userRole === 'SALES' || userRole === 'ROUTE_MANAGER') {
          if (reqClass !== 'NEW' || reqCreditLimit > 0) {
            return c.json({
              success: false,
              error: 'FORBIDDEN_ROLE_ACTION',
              message: `${userRole} can only create shops with class NEW and credit limit 0 paise`
            }, 403);
          }
        } else if (userRole !== 'OWNER' && userRole !== 'ADMIN') {
          return c.json({
            success: false,
            error: 'FORBIDDEN_ROLE_ACTION',
            message: `Role '${userRole}' is not authorized to create retailers`
          }, 403);
        }

        const serverId = `ret_${Date.now()}_${Math.random().toString(36).substring(2, 7)}`;
        const nowMs = Date.now();
        const shopName = payload?.shopName || payload?.name || 'Unnamed Shop';
        const rawContact = payload?.phone || payload?.contactNumber || '';
        const contactNumber = normalizeIndianPhone(rawContact) || rawContact;
        const address = payload?.address || '';
        const beatId = String(payload?.route || payload?.beatId || '').trim();
        const preferredRouteId = String(payload?.routeId || payload?.route_id || payload?.plannedRouteId || '').trim() || null;
        const lat = payload?.latitude ?? null;
        const lng = payload?.longitude ?? null;
        const gstin = payload?.gstin ?? null;
        const ownerName = payload?.ownerName ?? null;

        // Backend Duplicate Phone Detection (Tenant-scoped, handles both canonical 10-digit and legacy formats)
        if (contactNumber && contactNumber.length === 10) {
          const candidates = await c.env.DB.prepare(
            `SELECT id, name, contact_number FROM retailers 
             WHERE company_id = ? 
               AND (contact_number = ? OR contact_number LIKE ?)`
          ).bind(tenantId, contactNumber, `%${contactNumber}`).all<any>();

          const duplicate = candidates.results?.find(r => normalizeIndianPhone(r.contact_number) === contactNumber);
          if (duplicate) {
            return c.json({
              success: false,
              error: 'DUPLICATE_RETAILER_PHONE',
              mutationId,
              existingRetailerId: duplicate.id,
              existingRetailerName: duplicate.name,
              message: `Retailer with phone number '${contactNumber}' already exists in your organization: '${duplicate.name}' (${duplicate.id})`
            }, 409);
          }
        }

        const routeLink = await buildAttachRetailerToActiveRoute({
          db: c.env.DB,
          companyId: tenantId,
          userId: user.sub,
          userRole,
          retailerId: serverId,
          retailerName: shopName,
          address,
          contactNumber,
          latitude: lat,
          longitude: lng,
          preferredRouteId,
        });

        currentSeq++;

        // Atomic insertion of retailer + route stop (or Owner flag) + audit log
        try {
          await c.env.DB.batch([
            c.env.DB.prepare(
              `INSERT INTO retailers (id, company_id, name, beat_id, address, contact_number, latitude, longitude, credit_limit_paise, outstanding_amount_paise, is_active, payment_terms_days, classification, gstin, owner_name)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 0, 1, 0, ?, ?, ?)`
            ).bind(serverId, tenantId, shopName, beatId, address, contactNumber, lat, lng, reqCreditLimit, reqClass, gstin, ownerName),

            ...routeLink.stmts,

            c.env.DB.prepare(
              `INSERT INTO server_outbox_audit (id, organization_id, user_id, idempotency_key, mutation_type, payload_hash, payload_json, provisional_business_id, server_business_id, client_sequence_order, server_sequence_order, processed_at_epoch_ms)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
            ).bind(
              `audit_${nowMs}_${Math.random().toString(36).substring(2, 9)}_${currentSeq}`,
              tenantId,
              user.sub,
              idempotencyKey,
              mutationType,
              payloadHash,
              payloadString,
              provisionalBusinessId || null,
              serverId,
              sequenceOrder || 0,
              currentSeq,
              nowMs
            )
          ]);
        } catch (e: any) {
          const msg = `${e?.message || ''} ${e?.cause?.message || ''} ${e?.cause || ''} ${String(e)}`;
          if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
            return c.json({
              success: false,
              error: 'DUPLICATE_RETAILER_PHONE',
              mutationId,
              message: `A retailer with mobile number '${contactNumber}' already exists in your organization`
            }, 409);
          }
          if (msg.includes('UNIQUE constraint failed') && (msg.includes('idempotency_key') || msg.includes('server_outbox_audit'))) {
            const concurrentAudit = await c.env.DB.prepare(
              'SELECT * FROM server_outbox_audit WHERE organization_id = ? AND idempotency_key = ?'
            ).bind(tenantId, idempotencyKey).first<any>();
            if (concurrentAudit) {
              results.push({
                mutationId,
                status: 'COMMITTED',
                provisionalBusinessId: concurrentAudit.provisional_business_id,
                serverBusinessId: concurrentAudit.server_business_id,
                serverSequence: concurrentAudit.server_sequence_order,
                cached: true
              });
              if (concurrentAudit.provisional_business_id && concurrentAudit.server_business_id) {
                provisionalToRealRetailerId.set(concurrentAudit.provisional_business_id, concurrentAudit.server_business_id);
              }
              continue;
            }
          }
          throw e;
        }

        if (provisionalBusinessId) {
          provisionalToRealRetailerId.set(provisionalBusinessId, serverId);
        }

        results.push({
          mutationId,
          status: 'COMMITTED',
          provisionalBusinessId,
          serverBusinessId: serverId,
          serverSequence: currentSeq,
          routeAttached: routeLink.attached,
          assignedRouteId: routeLink.routeId,
          routeWarning: routeLink.warning,
        });

      } else if (mutationType === 'CREATE_ORDER') {
        if (!canPerform(userRole, 'order:create')) {
          return c.json({
            success: false,
            error: 'FORBIDDEN_ROLE_ACTION',
            message: `Role '${userRole}' is not authorized to create orders`
          }, 403);
        }

        let retailerId = payload?.retailerId || payload?.retailer?.id;
        if (provisionalToRealRetailerId.has(retailerId)) {
          retailerId = provisionalToRealRetailerId.get(retailerId);
        }

        if (userRole === 'RETAILER') {
          const ownRetailerId = await resolveRetailerIdForUser(c.env.DB, tenantId, user.sub);
          if (!ownRetailerId || retailerId !== ownRetailerId) {
            return c.json({
              success: false,
              error: 'FORBIDDEN_ROLE_ACTION',
              message: 'Retailer users can only create orders for their own linked shop'
            }, 403);
          }
        }

        // Verify retailer belongs to current tenant
        let retailer = await c.env.DB.prepare(
          'SELECT id, name, classification, credit_limit_paise, outstanding_amount_paise FROM retailers WHERE id = ? AND company_id = ?'
        ).bind(retailerId, tenantId).first<any>();

        if (!retailer && payload?.retailer && userRole !== 'RETAILER') {
          const rawPh = payload.retailer.phone || '';
          const phone = normalizeIndianPhone(rawPh) || rawPh;
          if (phone) {
            retailer = await c.env.DB.prepare(
              'SELECT id, name, classification, credit_limit_paise, outstanding_amount_paise FROM retailers WHERE company_id = ? AND (contact_number = ? OR contact_number LIKE ?)'
            ).bind(tenantId, phone, `%${phone}`).first<any>();
            if (retailer) {
              retailerId = retailer.id;
            }
          }

          if (!retailer && payload.retailer.name && canPerform(userRole, 'retailer:create')) {
            try {
              await c.env.DB.prepare(
                `INSERT INTO retailers (id, company_id, name, beat_id, address, contact_number, credit_limit_paise, outstanding_amount_paise, is_active, payment_terms_days, classification, owner_name)
                 VALUES (?, ?, ?, 'DEFAULT_BEAT', ?, ?, 0, 0, 1, 0, 'NEW', ?)
                 ON CONFLICT(id) DO NOTHING`
              ).bind(retailerId, tenantId, payload.retailer.name, payload.retailer.address || '', phone, payload.retailer.ownerName || null).run();

              retailer = await c.env.DB.prepare(
                'SELECT id, name, classification, credit_limit_paise, outstanding_amount_paise FROM retailers WHERE id = ? AND company_id = ?'
              ).bind(retailerId, tenantId).first<any>();
            } catch (_) {}
          }
        }

        if (!retailer) {
          return c.json({
            success: false,
            error: 'RETAILER_NOT_FOUND',
            message: `Retailer '${retailerId}' does not exist in organization '${tenantId}'`
          }, 400);
        }

        const items = payload?.items || [];
        if (!Array.isArray(items) || items.length === 0) {
          return c.json({ success: false, error: 'EMPTY_ORDER', message: 'Order must contain at least 1 item' }, 400);
        }

        // Server-Side Price & Tax Recalculation + Overselling Stock Check
        let serverTaxablePaise = 0;
        let serverGstPaise = 0;
        let serverTotalAmountPaise = 0;
        const verifiedLines: any[] = [];
        const stockReservationStatements: D1PreparedStatement[] = [];

        for (const item of items) {
          let prod = await c.env.DB.prepare(
            'SELECT id, name, price_paise, stock_quantity, reserved_quantity FROM products WHERE id = ? AND company_id = ?'
          ).bind(item.productId, tenantId).first<any>();

          if (!prod && item.productName && canPerform(userRole, 'catalog:write')) {
            const piecePr = Number(item.piecePricePaiseAtTime || item.unitPricePaiseAtTime || 850);
            const mrpPr = Math.round(Number(item.mrpRupeesAtTime || 10) * 100);
            await c.env.DB.prepare(
              `INSERT INTO products (id, company_id, name, hindi_name, category, price_paise, mrp_paise, unit, stock_quantity, reserved_quantity, is_active)
               VALUES (?, ?, ?, ?, 'Snacks', ?, ?, 'piece', 5000, 0, 1)
               ON CONFLICT(id) DO NOTHING`
            ).bind(item.productId, tenantId, item.productName, item.productName, piecePr, mrpPr).run();

            prod = await c.env.DB.prepare(
              'SELECT id, name, price_paise, stock_quantity, reserved_quantity FROM products WHERE id = ? AND company_id = ?'
            ).bind(item.productId, tenantId).first<any>();
          }

          if (!prod) {
            return c.json({
              success: false,
              error: 'PRODUCT_NOT_FOUND',
              message: `Product '${item.productId}' not found in catalog`
            }, 400);
          }

          const qty = item.orderedQuantity !== undefined ? Number(item.orderedQuantity) : (item.quantity !== undefined ? Number(item.quantity) : 1);
          if (!Number.isInteger(qty) || qty <= 0) {
            return c.json({
              success: false,
              error: 'INVALID_ORDER_QUANTITY',
              message: `Order item quantity must be a positive integer, got '${item.orderedQuantity ?? item.quantity}'`
            }, 400);
          }

          const unitName = (item.orderedUnit || item.unit || 'piece').toLowerCase().trim();
          const unitDef = await c.env.DB.prepare(
            'SELECT multiplier_to_base, price_paise, can_sell FROM product_units WHERE organization_id = ? AND product_id = ? AND unit_name = ?'
          ).bind(tenantId, prod.id, unitName).first<{ multiplier_to_base: number; price_paise: number; can_sell: number }>();

          let effectiveMultiplier: number;
          let unitPricePaise = prod.price_paise;

          if (unitDef) {
            if (unitDef.can_sell === 0) {
              return c.json({
                success: false,
                error: 'UNIT_NOT_SALEABLE',
                message: `Unit '${unitName}' for product '${prod.name}' is not allowed for sale`
              }, 400);
            }
            effectiveMultiplier = unitDef.multiplier_to_base;
            if (unitDef.price_paise > 0) {
              unitPricePaise = unitDef.price_paise;
            }
            // Strict verification against client tampering
            if (item.multiplierToBaseAtTime !== undefined && Number(item.multiplierToBaseAtTime) !== effectiveMultiplier) {
              return c.json({
                success: false,
                error: 'INVALID_UNIT_MULTIPLIER',
                message: `Unit multiplier mismatch: client claims ${item.multiplierToBaseAtTime} for '${unitName}', but server master defines ${effectiveMultiplier}`
              }, 400);
            }
          } else {
            if (unitName === 'box' || unitName === 'crate' || unitName === 'peti') {
              const legacyMult = item.multiplierToBaseAtTime || item.boxQty || item.packQty;
              if (!legacyMult || Number(legacyMult) <= 1) {
                return c.json({
                  success: false,
                  error: 'INVALID_UNIT_MULTIPLIER',
                  message: `Unit '${unitName}' requires server packaging definition and cannot have multiplier <= 1`
                }, 400);
              }
              effectiveMultiplier = Number(legacyMult);
              if (item.unitPricePaiseAtTime) {
                unitPricePaise = Number(item.unitPricePaiseAtTime);
              }
            } else if (unitName === 'strip') {
              effectiveMultiplier = Number(item.multiplierToBaseAtTime || item.stripQty || 10);
              if (item.unitPricePaiseAtTime) {
                unitPricePaise = Number(item.unitPricePaiseAtTime);
              }
            } else {
              effectiveMultiplier = 1;
            }
          }

          const availablePieces = prod.stock_quantity - prod.reserved_quantity;
          const totalPiecesRequired = qty * effectiveMultiplier;

          // Overselling Protection Invariant
          if (totalPiecesRequired > availablePieces) {
            return c.json({
              success: false,
              error: 'INSUFFICIENT_STOCK',
              message: `Overselling protection: product '${prod.name}' has only ${availablePieces} available pieces, requested ${totalPiecesRequired}`
            }, 400);
          }

          // Data-driven price from master or verified line unit price; use explicit GST rate (no silent 5% default)
          const lineTotalPaise = qty * unitPricePaise;
          const gstRate = item.gstRate !== undefined && item.gstRate !== null ? Number(item.gstRate) : null;
          const taxablePaise = gstRate === null
            ? lineTotalPaise
            : Math.round((lineTotalPaise * 10000) / (10000 + Math.round(gstRate * 100)));
          const gstAmountPaise = lineTotalPaise - taxablePaise;

          serverTaxablePaise += taxablePaise;
          serverGstPaise += gstAmountPaise;
          serverTotalAmountPaise += lineTotalPaise;

          verifiedLines.push({
            productId: prod.id,
            orderedQuantity: qty,
            unitPricePaise,
            lineTotalPaise,
            totalPiecesRequired
          });

          // Atomic stock reservation
          stockReservationStatements.push(
            c.env.DB.prepare(
              'UPDATE products SET reserved_quantity = reserved_quantity + ? WHERE id = ? AND company_id = ?'
            ).bind(totalPiecesRequired, prod.id, tenantId)
          );
        }

        const orderId = `ord_${Date.now()}_${Math.random().toString(36).substring(2, 7)}`;
        const nowMs = Date.now();
        currentSeq++;

        // If order carries udhaar/credit portion, record double-entry debit in retailer_ledgers atomically
        const udhaarPaise = Math.max(0, Math.min(serverTotalAmountPaise, Math.floor(Number(payload?.udhaarPaise ?? 0))));
        const udhaarStatements: D1PreparedStatement[] = [];
        if (udhaarPaise > 0) {
          const prevLed = await c.env.DB.prepare(
            `SELECT running_balance_paise FROM retailer_ledgers WHERE company_id = ? AND retailer_id = ? ORDER BY created_at DESC LIMIT 1`
          ).bind(tenantId, retailerId).first<{ running_balance_paise: number }>();
          const newRunning = Number(prevLed?.running_balance_paise ?? 0) + udhaarPaise;
          udhaarStatements.push(
            c.env.DB.prepare(
              `INSERT INTO retailer_ledgers (id, company_id, retailer_id, entry_type, amount_paise, running_balance_paise, reference_id, notes, created_by, created_at)
               VALUES (?, ?, ?, 'INVOICE_DEBIT', ?, ?, ?, ?, ?, ?)`
            ).bind(
              `led_ord_${nowMs}_${Math.random().toString(36).substring(2, 6)}`,
              tenantId,
              retailerId,
              udhaarPaise,
              newRunning,
              orderId,
              `Offline van bill (${payload?.paymentMode ?? 'UDHAAR'})`,
              user.sub,
              nowMs
            ),
            c.env.DB.prepare(
              `UPDATE retailers SET outstanding_amount_paise = outstanding_amount_paise + ? WHERE id = ? AND company_id = ?`
            ).bind(udhaarPaise, retailerId, tenantId)
          );
        }

        // Batch execution: Order + Order Items + Stock Reservations + Udhaar Ledger + Outbox Audit
        const batchStatements: D1PreparedStatement[] = [
          c.env.DB.prepare(
            `INSERT INTO orders (id, company_id, retailer_id, employee_id, status, total_amount_paise, created_at, updated_at, idempotency_key)
             VALUES (?, ?, ?, ?, 'CONFIRMED', ?, ?, ?, ?)`
          ).bind(orderId, tenantId, retailerId, user.sub, serverTotalAmountPaise, Math.floor(nowMs / 1000), Math.floor(nowMs / 1000), idempotencyKey),

          ...verifiedLines.map(l =>
            c.env.DB.prepare(
              `INSERT INTO order_items (id, order_id, product_id, quantity, free_quantity, price_paise_at_time, is_picked)
               VALUES (?, ?, ?, ?, 0, ?, 0)`
            ).bind(`item_${nowMs}_${Math.random().toString(36).substring(2, 6)}`, orderId, l.productId, l.orderedQuantity, l.unitPricePaise)
          ),

          ...stockReservationStatements,
          ...udhaarStatements,

          c.env.DB.prepare(
            `INSERT INTO server_outbox_audit (id, organization_id, user_id, idempotency_key, mutation_type, payload_hash, payload_json, provisional_business_id, server_business_id, client_sequence_order, server_sequence_order, processed_at_epoch_ms)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
          ).bind(
            `audit_${nowMs}_${Math.random().toString(36).substring(2, 9)}_${currentSeq}`,
            tenantId,
            user.sub,
            idempotencyKey,
            mutationType,
            payloadHash,
            payloadString,
            provisionalBusinessId || null,
            orderId,
            sequenceOrder || 0,
            currentSeq,
            nowMs
          )
        ];

        try {
          await c.env.DB.batch(batchStatements);
        } catch (e: any) {
          const msg = `${e?.message || ''} ${e?.cause?.message || ''} ${e?.cause || ''} ${String(e)}`;
          if (msg.includes('INSUFFICIENT_STOCK') || msg.includes('cannot exceed stock_quantity') || msg.includes('trg_products_prevent_overselling')) {
            return c.json({
              success: false,
              error: 'INSUFFICIENT_STOCK',
              message: 'Overselling protection: insufficient available stock to satisfy order reservation across all lines'
            }, 400);
          }
          if (msg.includes('UNIQUE constraint failed') && (msg.includes('idempotency_key') || msg.includes('server_outbox_audit') || msg.includes('orders'))) {
            const concurrentAudit = await c.env.DB.prepare(
              'SELECT * FROM server_outbox_audit WHERE organization_id = ? AND idempotency_key = ?'
            ).bind(tenantId, idempotencyKey).first<any>();
            if (concurrentAudit) {
              results.push({
                mutationId,
                status: 'COMMITTED',
                provisionalBusinessId: concurrentAudit.provisional_business_id,
                serverBusinessId: concurrentAudit.server_business_id,
                serverSequence: concurrentAudit.server_sequence_order,
                cached: true
              });
              continue;
            }
          }
          throw e;
        }

        results.push({
          mutationId,
          status: 'COMMITTED',
          provisionalBusinessId,
          serverBusinessId: orderId,
          serverSequence: currentSeq,
          serverCalculatedTotals: {
            totalAmountPaise: serverTotalAmountPaise,
            taxableAmountPaise: serverTaxablePaise,
            gstAmountPaise: serverGstPaise
          }
        });

      } else if (mutationType === 'RECEIVE_GRN') {
        if (userRole !== 'WAREHOUSE' && userRole !== 'OWNER' && userRole !== 'ADMIN') {
          return c.json({
            success: false,
            error: 'FORBIDDEN_ROLE_ACTION',
            message: `Role '${userRole}' is not authorized to receive GRN inventory`
          }, 403);
        }

        const items = payload?.items || [];
        const nowMs = Date.now();
        const grnId = `grn_${nowMs}_${Math.random().toString(36).substring(2, 6)}`;
        currentSeq++;

        const grnStatements: D1PreparedStatement[] = [];

        for (const it of items) {
          const pieces = Number(it.piecesReceived || it.looseQuantity || it.quantity || 0);
          if (pieces <= 0) continue;

          const prod = await c.env.DB.prepare(
            'SELECT stock_quantity FROM products WHERE id = ? AND company_id = ?'
          ).bind(it.productId, tenantId).first<{ stock_quantity: number }>();

          const stockBefore = prod?.stock_quantity ?? 0;
          const stockAfter = stockBefore + pieces;

          grnStatements.push(
            c.env.DB.prepare(
              'UPDATE products SET stock_quantity = stock_quantity + ? WHERE id = ? AND company_id = ?'
            ).bind(pieces, it.productId, tenantId)
          );

          grnStatements.push(
            c.env.DB.prepare(
              `INSERT INTO stock_movements (id, company_id, product_id, batch_id, movement_type, quantity, stock_before, stock_after, reason, notes, created_by, created_at)
               VALUES (?, ?, ?, ?, 'INWARD_GRN', ?, ?, ?, 'INWARD_GRN', ?, ?, ?)`
            ).bind(
              `mov_${nowMs}_${Math.random().toString(36).substring(2, 6)}`,
              tenantId,
              it.productId,
              it.batchNumber || null,
              pieces,
              stockBefore,
              stockAfter,
              it.remarks || 'Sync Inward GRN',
              user.sub,
              Math.floor(nowMs / 1000)
            )
          );
        }

        grnStatements.push(
          c.env.DB.prepare(
            `INSERT INTO server_outbox_audit (id, organization_id, user_id, idempotency_key, mutation_type, payload_hash, payload_json, provisional_business_id, server_business_id, client_sequence_order, server_sequence_order, processed_at_epoch_ms)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
          ).bind(
            `audit_${nowMs}_${Math.random().toString(36).substring(2, 9)}_${currentSeq}`,
            tenantId,
            user.sub,
            idempotencyKey,
            mutationType,
            payloadHash,
            payloadString,
            provisionalBusinessId || null,
            grnId,
            sequenceOrder || 0,
            currentSeq,
            nowMs
          )
        );

        if (grnStatements.length > 0) {
          await c.env.DB.batch(grnStatements);
        }

        results.push({
          mutationId,
          status: 'COMMITTED',
          provisionalBusinessId,
          serverBusinessId: grnId,
          serverSequence: currentSeq
        });

      } else if (mutationType === 'UPDATE_CLASS_SETTINGS') {
        if (userRole !== 'OWNER' && userRole !== 'ADMIN') {
          return c.json({
            success: false,
            error: 'FORBIDDEN_ROLE_ACTION',
            message: 'Only Distributor Owner can modify retailer class settings'
          }, 403);
        }

        const className = payload?.className;
        const defaultCreditLimitPaise = Number(payload?.defaultCreditLimitPaise || 0);
        const creditDays = Number(payload?.creditDays || 0);
        const visitFrequencyDays = Number(payload?.visitFrequencyDays || 7);
        const nowMs = Date.now();
        currentSeq++;

        await c.env.DB.batch([
          c.env.DB.prepare(
            `INSERT INTO retailer_class_settings (organization_id, class_name, default_credit_limit_paise, credit_days, visit_frequency_days, updated_at_epoch_ms)
             VALUES (?, ?, ?, ?, ?, ?)
             ON CONFLICT(organization_id, class_name) DO UPDATE SET
               default_credit_limit_paise = excluded.default_credit_limit_paise,
               credit_days = excluded.credit_days,
               visit_frequency_days = excluded.visit_frequency_days,
               updated_at_epoch_ms = excluded.updated_at_epoch_ms`
          ).bind(tenantId, className, defaultCreditLimitPaise, creditDays, visitFrequencyDays, nowMs),

          c.env.DB.prepare(
            `INSERT INTO server_outbox_audit (id, organization_id, user_id, idempotency_key, mutation_type, payload_hash, payload_json, provisional_business_id, server_business_id, client_sequence_order, server_sequence_order, processed_at_epoch_ms)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
          ).bind(
            `audit_${nowMs}_${Math.random().toString(36).substring(2, 9)}_${currentSeq}`,
            tenantId,
            user.sub,
            idempotencyKey,
            mutationType,
            payloadHash,
            payloadString,
            provisionalBusinessId || null,
            className,
            sequenceOrder || 0,
            currentSeq,
            nowMs
          )
        ]);

        results.push({
          mutationId,
          status: 'COMMITTED',
          serverBusinessId: className,
          serverSequence: currentSeq
        });

      } else if (mutationType === 'CREATE_PRODUCT') {
        if (userRole !== 'OWNER') {
          return c.json({
            success: false,
            error: 'FORBIDDEN_ROLE_ACTION',
            message: 'Only Owner can create new products'
          }, 403);
        }

        const prodId = payload?.id || `prod_${Date.now()}`;
        const name = payload?.name?.trim();
        if (!name) {
          return c.json({ success: false, error: 'BAD_REQUEST', message: 'Product name is required' }, 400);
        }
        const hindiName = payload?.hindiName || name;
        const category = payload?.category || 'General';
        const pricePaise = Number(payload?.piecePricePaise || payload?.pricePaise || 0);
        const mrpPaise = Number(payload?.mrpPaise || (Number(payload?.mrpRupees || 0) * 100));
        const units = payload?.units || [];
        const nowMs = Date.now();
        currentSeq++;

        const initialStockPieces = Number(payload?.initialStockPieces || 0);
        const sku = payload?.sku || null;

        const existingProd = await c.env.DB.prepare('SELECT company_id FROM products WHERE id = ?').bind(prodId).first<{ company_id: string }>();
        if (existingProd && existingProd.company_id !== tenantId) {
          return c.json({
            success: false,
            error: 'TENANT_ISOLATION_VIOLATION',
            message: 'Product ID belongs to another organization'
          }, 403);
        }

        const productStmts: D1PreparedStatement[] = [
          c.env.DB.prepare(
            `INSERT INTO products (id, company_id, name, hindi_name, category, price_paise, mrp_paise, unit, stock_quantity, reserved_quantity, sku, is_active)
             VALUES (?, ?, ?, ?, ?, ?, ?, 'piece', ?, 0, ?, 1)
             ON CONFLICT(id) DO UPDATE SET
               name = excluded.name,
               hindi_name = excluded.hindi_name,
               category = excluded.category,
               price_paise = excluded.price_paise,
               mrp_paise = excluded.mrp_paise
             WHERE products.company_id = excluded.company_id`
          ).bind(prodId, tenantId, name, hindiName, category, pricePaise, mrpPaise, initialStockPieces, sku),

          ...units.map((u: any) =>
            c.env.DB.prepare(
              `INSERT INTO product_units (id, organization_id, product_id, unit_name, multiplier_to_base, is_base_unit, allow_loose_sale, can_buy, can_sell, price_paise, mrp_paise, created_at)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
               ON CONFLICT(organization_id, product_id, unit_name) DO UPDATE SET
                 multiplier_to_base = excluded.multiplier_to_base,
                 price_paise = excluded.price_paise,
                 mrp_paise = excluded.mrp_paise`
            ).bind(
              `punit_${nowMs}_${Math.random().toString(36).substring(2, 6)}`,
              tenantId,
              prodId,
              (u.unitName || 'piece').toLowerCase().trim(),
              Number(u.multiplierToBase || 1),
              Number(u.multiplierToBase) === 1 ? 1 : 0,
              u.allowLooseSale !== false ? 1 : 0,
              u.canBuy !== false ? 1 : 0,
              u.canSell !== false ? 1 : 0,
              Number(u.wholesalePricePaise || pricePaise),
              Number(u.mrpPaise || mrpPaise),
              nowMs
            )
          ),

          c.env.DB.prepare(
            `INSERT INTO server_outbox_audit (id, organization_id, user_id, idempotency_key, mutation_type, payload_hash, payload_json, provisional_business_id, server_business_id, client_sequence_order, server_sequence_order, processed_at_epoch_ms)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
          ).bind(
            `audit_${nowMs}_${Math.random().toString(36).substring(2, 9)}_${currentSeq}`,
            tenantId,
            user.sub,
            idempotencyKey,
            mutationType,
            payloadHash,
            payloadString,
            provisionalBusinessId || null,
            prodId,
            sequenceOrder || 0,
            currentSeq,
            nowMs
          )
        ];

        await c.env.DB.batch(productStmts);

        results.push({
          mutationId,
          status: 'COMMITTED',
          provisionalBusinessId,
          serverBusinessId: prodId,
          serverSequence: currentSeq
        });

      } else if (mutationType === 'UPDATE_PRODUCT_UNITS') {
        if (userRole !== 'OWNER') {
          return c.json({
            success: false,
            error: 'FORBIDDEN_ROLE_ACTION',
            message: 'Only Owner can update product units'
          }, 403);
        }

        const prodId = payload?.productId;
        const units = payload?.units || [];
        const nowMs = Date.now();
        currentSeq++;

        const unitStmts: D1PreparedStatement[] = [
          c.env.DB.prepare('DELETE FROM product_units WHERE organization_id = ? AND product_id = ?').bind(tenantId, prodId),
          ...units.map((u: any) =>
            c.env.DB.prepare(
              `INSERT INTO product_units (id, organization_id, product_id, unit_name, multiplier_to_base, is_base_unit, allow_loose_sale, can_buy, can_sell, price_paise, mrp_paise, created_at)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
            ).bind(
              `punit_${nowMs}_${Math.random().toString(36).substring(2, 6)}`,
              tenantId,
              prodId,
              (u.unitName || 'piece').toLowerCase().trim(),
              Number(u.multiplierToBase || 1),
              Number(u.multiplierToBase) === 1 ? 1 : 0,
              u.allowLooseSale !== false ? 1 : 0,
              u.canBuy !== false ? 1 : 0,
              u.canSell !== false ? 1 : 0,
              Number(u.wholesalePricePaise || 0),
              Number(u.mrpPaise || 0),
              nowMs
            )
          ),
          c.env.DB.prepare(
            `INSERT INTO server_outbox_audit (id, organization_id, user_id, idempotency_key, mutation_type, payload_hash, payload_json, provisional_business_id, server_business_id, client_sequence_order, server_sequence_order, processed_at_epoch_ms)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
          ).bind(
            `audit_${nowMs}_${Math.random().toString(36).substring(2, 9)}_${currentSeq}`,
            tenantId,
            user.sub,
            idempotencyKey,
            mutationType,
            payloadHash,
            payloadString,
            provisionalBusinessId || null,
            prodId,
            sequenceOrder || 0,
            currentSeq,
            nowMs
          )
        ];

        await c.env.DB.batch(unitStmts);

        results.push({
          mutationId,
          status: 'COMMITTED',
          provisionalBusinessId,
          serverBusinessId: prodId,
          serverSequence: currentSeq
        });

      } else if (mutationType === 'STOCK_INWARD') {
        if (userRole !== 'WAREHOUSE' && userRole !== 'OWNER' && userRole !== 'ADMIN') {
          return c.json({
            success: false,
            error: 'FORBIDDEN_ROLE_ACTION',
            message: `Role '${userRole}' is not authorized to inward stock`
          }, 403);
        }

        const prodId = payload?.productId;
        const pieces = Number(
          payload?.piecesReceived ||
          payload?.looseQuantity ||
          (payload?.cartonsReceived
            ? (Number(payload.cartonsReceived) * Number(payload.piecesPerCarton || 20) + Number(payload.loosePiecesReceived || 0))
            : (payload?.quantity || (Number(payload?.receivedCartons || 0) * Number(payload?.basePiecesPerCartonSnapshot || 20) + Number(payload?.receivedLoosePieces || 0))))
        );
        const nowMs = Date.now();
        const inwardId = `inw_${nowMs}_${Math.random().toString(36).substring(2, 6)}`;
        currentSeq++;

        let prod = await c.env.DB.prepare(
          'SELECT stock_quantity FROM products WHERE id = ? AND company_id = ?'
        ).bind(prodId, tenantId).first<{ stock_quantity: number }>();

        if (!prod && prodId) {
          await c.env.DB.prepare(
            `INSERT INTO products (id, company_id, name, hindi_name, category, price_paise, mrp_paise, unit, stock_quantity, reserved_quantity, is_active)
             VALUES (?, ?, ?, ?, 'Snacks', 850, 1000, 'piece', 5000, 0, 1)
             ON CONFLICT(id) DO NOTHING`
          ).bind(prodId, tenantId, prodId, prodId).run();

          prod = await c.env.DB.prepare(
            'SELECT stock_quantity FROM products WHERE id = ? AND company_id = ?'
          ).bind(prodId, tenantId).first<{ stock_quantity: number }>();
        }

        const stockBefore = prod?.stock_quantity ?? 0;
        const stockAfter = stockBefore + pieces;

        await c.env.DB.batch([
          c.env.DB.prepare(
            'UPDATE products SET stock_quantity = stock_quantity + ? WHERE id = ? AND company_id = ?'
          ).bind(pieces, prodId, tenantId),
          c.env.DB.prepare(
            `INSERT INTO stock_movements (id, company_id, product_id, batch_id, movement_type, quantity, stock_before, stock_after, reason, notes, created_by, created_at)
             VALUES (?, ?, ?, ?, 'INWARD_GRN', ?, ?, ?, 'STOCK_INWARD', ?, ?, ?)`
          ).bind(
            `mov_${nowMs}_${Math.random().toString(36).substring(2, 6)}`,
            tenantId,
            prodId,
            payload?.batchNumber || null,
            pieces,
            stockBefore,
            stockAfter,
            payload?.notes || 'Outbox Inward',
            user.sub,
            Math.floor(nowMs / 1000)
          ),
          c.env.DB.prepare(
            `INSERT INTO server_outbox_audit (id, organization_id, user_id, idempotency_key, mutation_type, payload_hash, payload_json, provisional_business_id, server_business_id, client_sequence_order, server_sequence_order, processed_at_epoch_ms)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
          ).bind(
            `audit_${nowMs}_${Math.random().toString(36).substring(2, 9)}_${currentSeq}`,
            tenantId,
            user.sub,
            idempotencyKey,
            mutationType,
            payloadHash,
            payloadString,
            provisionalBusinessId || null,
            inwardId,
            sequenceOrder || 0,
            currentSeq,
            nowMs
          )
        ]);

        results.push({
          mutationId,
          status: 'COMMITTED',
          provisionalBusinessId,
          serverBusinessId: inwardId,
          serverSequence: currentSeq
        });

      } else if (mutationType === 'STOCK_ADJUSTMENT') {
        if (userRole !== 'OWNER' && userRole !== 'ADMIN') {
          return c.json({
            success: false,
            error: 'FORBIDDEN_ROLE_ACTION',
            message: 'Only Owner or Admin can perform stock adjustments or reversals'
          }, 403);
        }

        const prodId = payload?.productId;
        const delta = Number(
          payload?.quantityDelta ||
          (payload?.cartonDelta
            ? -(Number(payload.cartonDelta) * Number(payload.boxQty || 20))
            : (payload?.delta || 0))
        );
        const reason = payload?.reason || 'STOCK_ADJUSTMENT';
        const nowMs = Date.now();
        const adjId = `adj_${nowMs}_${Math.random().toString(36).substring(2, 6)}`;
        currentSeq++;

        const prod = await c.env.DB.prepare(
          'SELECT stock_quantity, reserved_quantity FROM products WHERE id = ? AND company_id = ?'
        ).bind(prodId, tenantId).first<{ stock_quantity: number; reserved_quantity: number }>();

        const stockBefore = prod?.stock_quantity ?? 0;
        const stockAfter = stockBefore + delta;
        if (stockAfter < (prod?.reserved_quantity ?? 0)) {
          return c.json({
            success: false,
            error: 'INSUFFICIENT_STOCK',
            message: 'Cannot adjust stock below current unpicked reservations'
          }, 400);
        }

        await c.env.DB.batch([
          c.env.DB.prepare(
            'UPDATE products SET stock_quantity = stock_quantity + ? WHERE id = ? AND company_id = ?'
          ).bind(delta, prodId, tenantId),
          c.env.DB.prepare(
            `INSERT INTO stock_movements (id, company_id, product_id, movement_type, quantity, stock_before, stock_after, reason, notes, created_by, created_at)
             VALUES (?, ?, ?, 'ADJUSTMENT', ?, ?, ?, ?, ?, ?, ?)`
          ).bind(
            `mov_${nowMs}_${Math.random().toString(36).substring(2, 6)}`,
            tenantId,
            prodId,
            delta,
            stockBefore,
            stockAfter,
            reason,
            payload?.notes || reason,
            user.sub,
            Math.floor(nowMs / 1000)
          ),
          c.env.DB.prepare(
            `INSERT INTO server_outbox_audit (id, organization_id, user_id, idempotency_key, mutation_type, payload_hash, payload_json, provisional_business_id, server_business_id, client_sequence_order, server_sequence_order, processed_at_epoch_ms)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
          ).bind(
            `audit_${nowMs}_${Math.random().toString(36).substring(2, 9)}_${currentSeq}`,
            tenantId,
            user.sub,
            idempotencyKey,
            mutationType,
            payloadHash,
            payloadString,
            provisionalBusinessId || null,
            adjId,
            sequenceOrder || 0,
            currentSeq,
            nowMs
          )
        ]);

        results.push({
          mutationId,
          status: 'COMMITTED',
          provisionalBusinessId,
          serverBusinessId: adjId,
          serverSequence: currentSeq
        });

      } else if (mutationType === 'APPROVE_RETAILER') {
        if (userRole !== 'OWNER' && userRole !== 'ADMIN') {
          return c.json({
            success: false,
            error: 'FORBIDDEN_ROLE_ACTION',
            message: 'Only Owner or Admin can approve retailers'
          }, 403);
        }

        const retailerId = payload?.retailerId;
        const hasCreditLimit = payload?.creditLimitPaise !== undefined && payload?.creditLimitPaise !== null;
        if (userRole !== 'OWNER' && hasCreditLimit) {
          return c.json({
            success: false,
            error: 'FORBIDDEN_ROLE_ACTION',
            message: 'Only Owner can set or change a retailer credit limit'
          }, 403);
        }
        const creditLimitPaise = hasCreditLimit ? Number(payload.creditLimitPaise) : null;
        const classification = payload?.classification || 'CLASS_C';
        const nowMs = Date.now();
        currentSeq++;

        const updateRetailerStmt = creditLimitPaise !== null
          ? c.env.DB.prepare(
              'UPDATE retailers SET is_active = 1, credit_limit_paise = ?, classification = ? WHERE id = ? AND company_id = ?'
            ).bind(creditLimitPaise, classification, retailerId, tenantId)
          : c.env.DB.prepare(
              'UPDATE retailers SET is_active = 1, classification = ? WHERE id = ? AND company_id = ?'
            ).bind(classification, retailerId, tenantId);

        await c.env.DB.batch([
          updateRetailerStmt,
          c.env.DB.prepare(
            `INSERT INTO server_outbox_audit (id, organization_id, user_id, idempotency_key, mutation_type, payload_hash, payload_json, provisional_business_id, server_business_id, client_sequence_order, server_sequence_order, processed_at_epoch_ms)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
          ).bind(
            `audit_${nowMs}_${Math.random().toString(36).substring(2, 9)}_${currentSeq}`,
            tenantId,
            user.sub,
            idempotencyKey,
            mutationType,
            payloadHash,
            payloadString,
            provisionalBusinessId || null,
            retailerId,
            sequenceOrder || 0,
            currentSeq,
            nowMs
          )
        ]);

        results.push({
          mutationId,
          status: 'COMMITTED',
          provisionalBusinessId,
          serverBusinessId: retailerId,
          serverSequence: currentSeq
        });

      } else if (mutationType === 'VAN_SALE') {
        const tripId = String(payload?.tripId ?? '').trim();
        const retailerIdRaw = String(payload?.retailerId ?? '').trim();
        const retailerId = provisionalToRealRetailerId.get(retailerIdRaw) ?? retailerIdRaw;
        const deviceSeries = String(payload?.deviceSeries ?? '').trim().toUpperCase();
        const seqNo = Math.floor(Number(payload?.invoiceSeq ?? payload?.sequenceNo ?? 0));
        const clientInvoiceNumber = payload?.invoiceNumber ? String(payload.invoiceNumber).trim().toUpperCase() : '';
        const invoiceDateMs = Number(payload?.invoiceDateMs ?? Date.now());
        const paymentMode = String(payload?.paymentMode ?? 'CASH').trim().toUpperCase();
        const linesInput = Array.isArray(payload?.lines)
          ? payload.lines
          : (Array.isArray(payload?.items) ? payload.items : []);

        const recordRejectedVanSale = async (errCode: string, errMsg: string, invNo: string | null) => {
          const ts = Date.now();
          await c.env.DB.prepare(
            `INSERT INTO van_rejected_bills (id, company_id, trip_id, user_id, idempotency_key, invoice_number, retailer_id, error_code, error_message, payload_json, status, created_at, updated_at)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'OPEN', ?, ?)
             ON CONFLICT(company_id, idempotency_key) DO UPDATE SET error_code = excluded.error_code, error_message = excluded.error_message, updated_at = excluded.updated_at`
          ).bind(
            `vrb_${crypto.randomUUID().slice(0, 12)}`,
            tenantId,
            tripId || null,
            user.sub,
            idempotencyKey,
            invNo,
            retailerId || null,
            errCode,
            errMsg,
            payloadString,
            ts,
            ts
          ).run();
        };

        if (!tripId) {
          const msg = 'tripId is required for VAN_SALE';
          await recordRejectedVanSale('BAD_REQUEST', msg, clientInvoiceNumber || null);
          results.push({ mutationId, status: 'REJECTED', provisionalBusinessId, errorCode: 'BAD_REQUEST', errorMessage: msg });
          continue;
        }

        const nextSeq = currentSeq + 1;
        const nowMs = Date.now();
        const invoiceId = `INV_${crypto.randomUUID().slice(0, 12)}`;
        const auditStmt = c.env.DB.prepare(
          `INSERT INTO server_outbox_audit (id, organization_id, user_id, idempotency_key, mutation_type, payload_hash, payload_json, provisional_business_id, server_business_id, client_sequence_order, server_sequence_order, processed_at_epoch_ms)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
        ).bind(`audit_${nowMs}_${Math.random().toString(36).substring(2, 9)}_${nextSeq}`, tenantId, user.sub, idempotencyKey, mutationType, payloadHash, payloadString, provisionalBusinessId || null, invoiceId, sequenceOrder || 0, nextSeq, nowMs);

        const saleRes = await executeVanSale({
          db: c.env.DB,
          companyId: tenantId,
          userId: user.sub,
          userRole: normalizeRole(user.role),
          buyerId: retailerId,
          tripId,
          deviceSeries,
          sequenceNo: seqNo,
          clientInvoiceNumber,
          invoiceDateMs,
          paymentMode,
          paidPaise: payload?.paidPaise !== undefined ? Math.floor(Number(payload.paidPaise)) : undefined,
          udhaarPaise: payload?.udhaarPaise !== undefined ? Math.floor(Number(payload.udhaarPaise)) : undefined,
          pricesIncludeGst: payload?.pricesIncludeGst !== undefined ? Boolean(payload.pricesIncludeGst) : undefined,
          buyerGstin: payload?.buyerGstin ?? null,
          buyerStateCode: payload?.buyerStateCode ? String(payload.buyerStateCode).trim() : null,
          lines: linesInput,
          invoiceId,
          extraBatchStmts: [auditStmt],
        });

        if (!saleRes.ok) {
          if (saleRes.recordRejection) {
            await recordRejectedVanSale(saleRes.errorCode, saleRes.errorMessage, saleRes.invoiceNumber ?? null);
          }
          results.push({
            mutationId,
            status: 'REJECTED',
            provisionalBusinessId,
            errorCode: saleRes.errorCode,
            errorMessage: saleRes.errorMessage,
          });
          continue;
        }

        currentSeq = nextSeq;
        results.push({
          mutationId,
          status: 'COMMITTED',
          provisionalBusinessId,
          serverBusinessId: saleRes.invoiceId,
          serverSequence: currentSeq,
          creditLimitExceeded: saleRes.creditLimitExceeded,
          creditLimitFlagReason: saleRes.creditLimitFlagReason,
        });

      } else if (mutationType === 'VAN_RECEIPT') {
        const retailerId = String(payload?.retailerId ?? '').trim();
        const amountPaise = Math.floor(Number(payload?.amountPaise ?? 0));
        const tripId = payload?.tripId ? String(payload.tripId).trim() : null;
        const paymentMode = String(payload?.paymentMode ?? 'CASH').trim().toUpperCase();
        if (!retailerId || amountPaise <= 0) {
          results.push({ mutationId, status: 'REJECTED', provisionalBusinessId, errorCode: 'BAD_REQUEST', errorMessage: 'retailerId and positive amountPaise required' });
          continue;
        }
        if (tripId) {
          const tripRow = await c.env.DB.prepare(
            `SELECT id, driver_user_id FROM delivery_trips WHERE id = ? AND company_id = ?`
          ).bind(tripId, tenantId).first<{ id: string; driver_user_id: string }>();
          const callerRole = normalizeRole(user.role);
          if (tripRow && !['OWNER', 'ADMIN'].includes(callerRole) && tripRow.driver_user_id !== user.sub) {
            results.push({ mutationId, status: 'REJECTED', provisionalBusinessId, errorCode: 'FORBIDDEN_TRIP_OWNER', errorMessage: `Salesman cannot post receipt on another user's trip '${tripId}'` });
            continue;
          }
        }
        const nowMs = Date.now();
        currentSeq++;
        const prevLed = await c.env.DB.prepare(
          `SELECT running_balance_paise FROM retailer_ledgers WHERE company_id = ? AND retailer_id = ? ORDER BY created_at DESC LIMIT 1`
        ).bind(tenantId, retailerId).first<{ running_balance_paise: number }>();
        const newRunning = Number(prevLed?.running_balance_paise ?? 0) - amountPaise;
        const receiptId = `rcpt_${nowMs}_${Math.random().toString(36).substring(2, 6)}`;
        await c.env.DB.batch([
          c.env.DB.prepare(
            `INSERT INTO retailer_ledgers (id, company_id, retailer_id, trip_id, payment_mode, entry_type, amount_paise, running_balance_paise, reference_id, notes, created_by, created_at)
             VALUES (?, ?, ?, ?, ?, 'PAYMENT_CREDIT', ?, ?, ?, ?, ?, ?)`
          ).bind(receiptId, tenantId, retailerId, tripId, paymentMode, amountPaise, newRunning, paymentMode, payload?.notes ?? 'Offline van receipt', user.sub, nowMs),
          c.env.DB.prepare(
            `UPDATE retailers SET outstanding_amount_paise = MAX(0, outstanding_amount_paise - ?) WHERE id = ? AND company_id = ?`
          ).bind(amountPaise, retailerId, tenantId),
          c.env.DB.prepare(
            `INSERT INTO server_outbox_audit (id, organization_id, user_id, idempotency_key, mutation_type, payload_hash, payload_json, provisional_business_id, server_business_id, client_sequence_order, server_sequence_order, processed_at_epoch_ms)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
          ).bind(`audit_${nowMs}_${Math.random().toString(36).substring(2, 9)}_${currentSeq}`, tenantId, user.sub, idempotencyKey, mutationType, payloadHash, payloadString, provisionalBusinessId || null, receiptId, sequenceOrder || 0, currentSeq, nowMs),
        ]);
        results.push({ mutationId, status: 'COMMITTED', provisionalBusinessId, serverBusinessId: receiptId, serverSequence: currentSeq });

      } else if (mutationType === 'SKIP_SHOP') {
        const retailerId = String(payload?.retailerId ?? '').trim();
        const reason = String(payload?.reason ?? '').trim();
        if (!retailerId || !reason) {
          results.push({ mutationId, status: 'REJECTED', provisionalBusinessId, errorCode: 'BAD_REQUEST', errorMessage: 'retailerId and reason required for SKIP_SHOP' });
          continue;
        }
        const nowMs = Date.now();
        currentSeq++;
        const skipId = `skip_${nowMs}_${Math.random().toString(36).substring(2, 6)}`;
        await c.env.DB.batch([
          c.env.DB.prepare(
            `INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp)
             VALUES (?, ?, ?, 'SHOP_SKIPPED', ?, ?, ?)`
          ).bind(skipId, tenantId, user.sub, retailerId, reason, nowMs),
          c.env.DB.prepare(
            `INSERT INTO server_outbox_audit (id, organization_id, user_id, idempotency_key, mutation_type, payload_hash, payload_json, provisional_business_id, server_business_id, client_sequence_order, server_sequence_order, processed_at_epoch_ms)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
          ).bind(`audit_${nowMs}_${Math.random().toString(36).substring(2, 9)}_${currentSeq}`, tenantId, user.sub, idempotencyKey, mutationType, payloadHash, payloadString, provisionalBusinessId || null, skipId, sequenceOrder || 0, currentSeq, nowMs),
        ]);
        results.push({ mutationId, status: 'COMMITTED', provisionalBusinessId, serverBusinessId: skipId, serverSequence: currentSeq });

      } else if (mutationType === 'VAN_LOAD') {
        const tripId = String(payload?.tripId ?? `trip_van_${Date.now()}`).trim();
        const productId = String(payload?.productId ?? '').trim();
        const qty = Math.floor(Number(payload?.quantity ?? 0));
        if (!productId || qty <= 0) {
          results.push({ mutationId, status: 'REJECTED', provisionalBusinessId, errorCode: 'BAD_REQUEST', errorMessage: 'productId and positive quantity required for VAN_LOAD' });
          continue;
        }
        const p = await c.env.DB.prepare('SELECT stock_quantity, reserved_quantity FROM products WHERE id = ? AND company_id = ?').bind(productId, tenantId).first<any>();
        const avail = p ? Number(p.stock_quantity) - Number(p.reserved_quantity ?? 0) : 0;
        if (!p || avail < qty) {
          results.push({ mutationId, status: 'REJECTED', provisionalBusinessId, errorCode: 'INSUFFICIENT_STOCK', errorMessage: `Available ${avail}, requested ${qty}` });
          continue;
        }
        const nowMs = Date.now();
        currentSeq++;
        const allocId = `vsa_${nowMs}_${Math.random().toString(36).substring(2, 6)}`;
        const existingTrip = await c.env.DB.prepare('SELECT id FROM delivery_trips WHERE id = ? AND company_id = ?').bind(tripId, tenantId).first();
        const stmts: D1PreparedStatement[] = [];
        if (!existingTrip) {
          stmts.push(
            c.env.DB.prepare(
              `INSERT INTO delivery_trips (id, company_id, trip_number, driver_user_id, status, created_by, created_at, updated_at)
               VALUES (?, ?, ?, ?, 'PLANNED', ?, ?, ?)`
            ).bind(tripId, tenantId, `VAN-${tripId.slice(-6).toUpperCase()}`, user.sub, user.sub, nowMs, nowMs)
          );
        }
        stmts.push(
          c.env.DB.prepare(`UPDATE products SET stock_quantity = stock_quantity - ? WHERE id = ? AND company_id = ? AND stock_quantity >= ?`).bind(qty, productId, tenantId, qty),
          c.env.DB.prepare(
            `INSERT INTO van_stock_allocations (id, company_id, trip_id, product_id, allocated_qty, delivered_qty, returned_qty, damaged_qty, status, created_at, updated_at)
             VALUES (?, ?, ?, ?, ?, 0, 0, 0, 'ALLOCATED', ?, ?)`
          ).bind(allocId, tenantId, tripId, productId, qty, nowMs, nowMs),
          c.env.DB.prepare(
            `INSERT INTO server_outbox_audit (id, organization_id, user_id, idempotency_key, mutation_type, payload_hash, payload_json, provisional_business_id, server_business_id, client_sequence_order, server_sequence_order, processed_at_epoch_ms)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
          ).bind(`audit_${nowMs}_${Math.random().toString(36).substring(2, 9)}_${currentSeq}`, tenantId, user.sub, idempotencyKey, mutationType, payloadHash, payloadString, provisionalBusinessId || null, allocId, sequenceOrder || 0, currentSeq, nowMs)
        );
        await c.env.DB.batch(stmts);
        results.push({ mutationId, status: 'COMMITTED', provisionalBusinessId, serverBusinessId: allocId, serverSequence: currentSeq });

      } else {
        // Mutation type without a real domain handler: MUST NEVER BE ACCEPTED SILENTLY
        results.push({
          mutationId,
          status: 'REJECTED',
          provisionalBusinessId,
          errorCode: 'UNSUPPORTED_MUTATION_TYPE',
          errorMessage: `Mutation type '${mutationType}' is not supported for server processing.`
        });
      }
    }

    return c.json({
      success: true,
      clientBatchId: clientBatchId || 'batch_ack',
      processedCount: results.length,
      serverProcessedEpochMs: Date.now(),
      results
    }, 200);
  });

  // --------------------------------------------------------------------------
  // POST /sync/pull — Delta Pull of Updated Catalog, Orders & Class Settings
  // --------------------------------------------------------------------------
  router.post('/sync/pull', async (c) => {
    const user = c.get('user');
    const tenantId = user.company_id;
    const userRole = normalizeRole(user.role);

    let body: any = {};
    try {
      body = await c.req.json();
    } catch {
      // Body is optional; default to blank
    }

    const { organizationId, limit, offset } = body || {};

    const isPullTenantMatch = !organizationId || organizationId === tenantId;
    if (!isPullTenantMatch) {
      return c.json({
        success: false,
        error: 'TENANT_MISMATCH',
        message: `Cross-tenant violation: requested organizationId '${organizationId}' does not match authenticated tenant '${tenantId}'`
      }, 403);
    }

    const maxAudit = await c.env.DB.prepare(
      'SELECT MAX(server_sequence_order) as maxSeq FROM server_outbox_audit WHERE organization_id = ?'
    ).bind(tenantId).first<{ maxSeq: number | null }>();

    const latestServerSequence = maxAudit?.maxSeq ?? 0;
    const fetchLimit = Math.min(Math.max(Math.floor(Number(limit) || 250), 1), 500);
    const fetchOffset = Math.max(Math.floor(Number(offset) || 0), 0);
    const queryLimit = fetchLimit + 1; // fetch one extra row to compute accurate hasMore
    const canReadCatalog = canPerform(userRole, 'catalog:read');
    const canReadRetailers = canPerform(userRole, 'retailer:read');
    const ownRetailerId = userRole === 'RETAILER' ? await resolveRetailerIdForUser(c.env.DB, tenantId, user.sub) : null;

    // Delta fetch (role-scoped, stable ORDER BY + OFFSET pagination)
    const productsRaw = canReadCatalog
      ? await c.env.DB.prepare('SELECT id, name, category, price_paise, stock_quantity, reserved_quantity, unit FROM products WHERE company_id = ? ORDER BY id ASC LIMIT ? OFFSET ?').bind(tenantId, queryLimit, fetchOffset).all()
      : { results: [] };
    const productsRows = productsRaw.results || [];
    const productsMore = productsRows.length > fetchLimit;
    const products = productsMore ? productsRows.slice(0, fetchLimit) : productsRows;

    const classSettings = await c.env.DB.prepare(
      'SELECT class_name as className, default_credit_limit_paise as defaultCreditLimitPaise, credit_days as creditDays, visit_frequency_days as visitFrequencyDays, updated_at_epoch_ms as updatedAt FROM retailer_class_settings WHERE organization_id = ?'
    ).bind(tenantId).all();

    const ordersRaw = userRole === 'RETAILER'
      ? (ownRetailerId
          ? await c.env.DB.prepare('SELECT id as serverOrderId, status as newStage, total_amount_paise FROM orders WHERE company_id = ? AND retailer_id = ? ORDER BY updated_at DESC, id ASC LIMIT ? OFFSET ?').bind(tenantId, ownRetailerId, queryLimit, fetchOffset).all()
          : { results: [] })
      : (userRole === 'DELIVERY'
          ? await c.env.DB.prepare('SELECT id as serverOrderId, status as newStage, total_amount_paise FROM orders WHERE company_id = ? AND delivery_employee_id = ? ORDER BY updated_at DESC, id ASC LIMIT ? OFFSET ?').bind(tenantId, user.sub, queryLimit, fetchOffset).all()
          : await c.env.DB.prepare('SELECT id as serverOrderId, status as newStage, total_amount_paise FROM orders WHERE company_id = ? ORDER BY updated_at DESC, id ASC LIMIT ? OFFSET ?').bind(tenantId, queryLimit, fetchOffset).all());
    const ordersRows = ordersRaw.results || [];
    const ordersMore = ordersRows.length > fetchLimit;
    const orderStatusUpdates = ordersMore ? ordersRows.slice(0, fetchLimit) : ordersRows;

    const retailersRaw = canReadRetailers
      ? await c.env.DB.prepare('SELECT id, name, contact_number as phone, address, credit_limit_paise as creditLimitPaise, outstanding_amount_paise as outstandingPaise, classification, is_active as isActive, latitude, longitude FROM retailers WHERE company_id = ? AND is_active = 1 ORDER BY id ASC LIMIT ? OFFSET ?').bind(tenantId, queryLimit, fetchOffset).all()
      : (ownRetailerId
          ? await c.env.DB.prepare('SELECT id, name, contact_number as phone, address, credit_limit_paise as creditLimitPaise, outstanding_amount_paise as outstandingPaise, classification, is_active as isActive, latitude, longitude FROM retailers WHERE company_id = ? AND id = ? AND is_active = 1 ORDER BY id ASC LIMIT ? OFFSET ?').bind(tenantId, ownRetailerId, queryLimit, fetchOffset).all()
          : { results: [] });
    const retailersRows = retailersRaw.results || [];
    const retailersMore = retailersRows.length > fetchLimit;
    const retailers = retailersMore ? retailersRows.slice(0, fetchLimit) : retailersRows;

    const productUnits = canReadCatalog
      ? await c.env.DB.prepare('SELECT product_id as productId, unit_name as unitName, multiplier_to_base as multiplierToBase, price_paise as pricePaise, can_sell as canSell, can_buy as canBuy FROM product_units WHERE organization_id = ?').bind(tenantId).all()
      : { results: [] };

    const hasMore = productsMore || retailersMore || ordersMore;

    return c.json({
      success: true,
      latestServerSequence,
      hasMore,
      nextOffset: hasMore ? fetchOffset + fetchLimit : null,
      delta: {
        products,
        productUnits: productUnits.results || [],
        retailers,
        classSettings: classSettings.results || [],
        orderStatusUpdates
      }
    }, 200);
  });

  return router;
}
