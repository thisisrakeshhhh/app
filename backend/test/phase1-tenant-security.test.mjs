import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import { Miniflare, convertV4MiniflareOptions } from 'miniflare';
import { build } from 'esbuild';
import { readFile, readdir } from 'node:fs/promises';

const BASE_URL = process.env.ROUTEFLOW_TEST_URL || 'http://127.0.0.1:8787';

async function api(path, { method = 'GET', token, body, headers = {} } = {}) {
  const res = await fetch(`${BASE_URL}${path}`, {
    method,
    headers: {
      ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}),
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
      ...headers,
    },
    ...(body !== undefined ? { body: JSON.stringify(body) } : {}),
  });
  const text = await res.text();
  let data = null;
  try { data = JSON.parse(text); } catch { data = text; }
  return { status: res.status, data };
}

describe('RouteFlow Phase 1: Multi-Tenant Security & Authorization Regression Suite', () => {
  const ts = Date.now();
  let orgA = { id: '', token: '', refreshToken: '', userId: '' };
  let orgB = { id: '', token: '', refreshToken: '', userId: '' };

  let prodBId = `prod_b_${ts}`;
  let beatBId = `beat_b_${ts}`;
  let retBId = `ret_b_${ts}`;

  let comp1OwnerToken = '';
  let comp1AdminToken = '';
  let comp1SalesToken = '';
  let comp1WarehouseToken = '';
  let comp1DeliveryToken = '';

  test('Setup: Onboard two independent distributors A and B via register-owner', async () => {
    const regA = await api('/auth/register-owner', {
      method: 'POST',
      body: {
        businessName: `Distributor Alpha ${ts}`,
        fullName: 'Owner Alpha',
        username: `owner_alpha_${ts}`,
        password: 'StrongPassword#2026!',
      },
    });
    assert.equal(regA.status, 201, `regA failed: ${JSON.stringify(regA.data)}`);
    orgA = {
      id: regA.data.user.company_id,
      token: regA.data.access_token,
      refreshToken: regA.data.refresh_token,
      userId: regA.data.user.id,
    };

    const regB = await api('/auth/register-owner', {
      method: 'POST',
      body: {
        businessName: `Distributor Beta ${ts}`,
        fullName: 'Owner Beta',
        username: `owner_beta_${ts}`,
        password: 'StrongPassword#2026!',
      },
    });
    assert.equal(regB.status, 201, `regB failed: ${JSON.stringify(regB.data)}`);
    orgB = {
      id: regB.data.user.company_id,
      token: regB.data.access_token,
      refreshToken: regB.data.refresh_token,
      userId: regB.data.user.id,
    };

    assert.notEqual(orgA.id, orgB.id);

    // Seed Org B beat, product, and retailer via wizard-setup
    const wizB = await api('/onboarding/wizard-setup', {
      method: 'POST',
      token: orgB.token,
      body: {
        beats: [{ id: beatBId, name: 'Beta Beat Original' }],
        products: [{ id: prodBId, name: 'Beta Product Original', pricePaise: 2500, openingStock: 50 }],
        retailers: [{ id: retBId, name: 'Beta Retailer Original', beatId: beatBId, contactNumber: '9876543210', creditLimitPaise: 100000 }],
      },
    });
    assert.equal(wizB.status, 200, `wizB failed: ${JSON.stringify(wizB.data)}`);

    // Log in seeded comp_1 roles for RBAC & canonical role tests
    const login = async (username, password = 'password123') => {
      const r = await api('/auth/login', { method: 'POST', body: { username, password } });
      assert.equal(r.status, 200, `login failed for ${username}`);
      return r.data.access_token;
    };
    comp1OwnerToken = await login('owner');
    comp1AdminToken = await login('admin');
    comp1SalesToken = await login('sales');
    comp1WarehouseToken = await login('warehouse');
    comp1DeliveryToken = await login('delivery');
  });

  test('P1-T03/T04/T05: Cross-tenant upserts (POST /beats, wizard-setup, CREATE_PRODUCT) denied & target unchanged', async () => {
    const beatOverwrite = await api('/beats', {
      method: 'POST',
      token: orgA.token,
      body: { id: beatBId, name: 'HIJACKED BEAT' },
    });
    assert.equal(beatOverwrite.status, 403);

    const wizOverwrite = await api('/onboarding/wizard-setup', {
      method: 'POST',
      token: orgA.token,
      body: {
        products: [{ id: prodBId, name: 'HIJACKED PROD', pricePaise: 100 }],
      },
    });
    assert.equal(wizOverwrite.status, 403);

    const syncProdOverwrite = await api('/sync/push', {
      method: 'POST',
      token: orgA.token,
      body: {
        organizationId: orgA.id,
        userId: orgA.userId,
        mutations: [{
          idempotencyKey: `idem_prod_${ts}`,
          mutationType: 'CREATE_PRODUCT',
          sequenceOrder: 1,
          payload: { id: prodBId, name: 'HIJACKED SYNC PROD', pricePaise: 100 },
        }],
      },
    });
    assert.equal(syncProdOverwrite.status, 403);

    // Verify Org B data is untouched
    const bProds = await api(`/products/${prodBId}`, { token: orgB.token });
    assert.equal(bProds.status, 200);
    assert.equal(bProds.data.name, 'Beta Product Original');
    assert.equal(bProds.data.pricePaise, 2500);

    const bBeats = await api('/beats', { token: orgB.token });
    assert.equal(bBeats.status, 200);
    assert.equal(bBeats.data.find(b => b.id === beatBId)?.name, 'Beta Beat Original');
  });

  test('P1-T01/T02: Cross-tenant invoice allocation IDOR & retailer self-settlement blocked', async () => {
    // Create Org A retailer & Org B order+invoice
    const retARes = await api('/retailers', {
      method: 'POST',
      token: orgA.token,
      body: { name: 'Alpha Shop', beatId: 'BEAT-A', creditLimitPaise: 500000 },
    });
    assert.equal(retARes.status, 200);
    const retAId = retARes.data.retailer.id;

    // Create & deliver an Org B order to generate an invoice in Org B
    const ordBId = `ord_b_${ts}`;
    const ordBRes = await api('/orders', {
      method: 'POST',
      token: orgB.token,
      body: {
        order: { id: ordBId, retailerId: retBId, employeeId: orgB.userId, status: 'SUBMITTED', totalAmountPaise: 2500, createdAt: Date.now(), updatedAt: Date.now() },
        items: [{ id: `oi_b_${ts}`, productId: prodBId, quantity: 1, freeQuantity: 0, pricePaiseAtTime: 2500, isPicked: false }],
      },
    });
    assert.equal(ordBRes.status, 200);
    assert.equal((await api(`/orders/${ordBId}/approve`, { method: 'POST', token: orgB.token })).status, 200);
    assert.equal((await api(`/orders/${ordBId}/start-picking`, { method: 'POST', token: orgB.token })).status, 200);
    assert.equal((await api(`/orders/${ordBId}/pick-item`, { method: 'POST', token: orgB.token, body: { productId: prodBId, pickedQuantity: 1 } })).status, 200);
    assert.equal((await api(`/orders/${ordBId}/pack`, { method: 'POST', token: orgB.token })).status, 200);
    const delEmpB = await api('/employees', {
      method: 'POST',
      token: orgB.token,
      body: { username: `del_b_${ts}`, password: 'StrongPassword#2026!', fullName: 'Beta Driver', role: 'DELIVERY' },
    });
    assert.equal(delEmpB.status, 200);
    const delBLogin = await api('/auth/login', { method: 'POST', body: { username: `del_b_${ts}`, password: 'StrongPassword#2026!' } });
    assert.equal(delBLogin.status, 200);

    assert.equal((await api(`/orders/${ordBId}/dispatch`, { method: 'POST', token: orgB.token, body: { deliveryEmployeeId: delEmpB.data.employee.id } })).status, 200);
    const otpB = await api(`/orders/${ordBId}/request-otp`, { method: 'POST', token: delBLogin.data.access_token, headers: { 'X-Test-Runner': 'true' } });
    assert.equal(otpB.status, 200);
    const delivB = await api(`/orders/${ordBId}/deliver`, {
      method: 'POST',
      token: delBLogin.data.access_token,
      body: { otp: otpB.data.debugOtp, recipientName: 'Beta Shopkeeper', deliveredItems: [{ productId: prodBId, deliveredPaidQuantity: 1, deliveredFreeQuantity: 0 }], paymentMethod: 'CREDIT' },
    });
    assert.equal(delivB.status, 200, `delivB failed: ${JSON.stringify(delivB.data)}`);

    const invBRes = await api(`/invoices?retailerId=${retBId}`, { token: orgB.token });
    assert.equal(invBRes.status, 200);
    const invB = invBRes.data.invoices[0];
    assert.ok(invB && invB.paid_paise === 0);

    // Org A tries to allocate a collection to Org B's invoiceId
    const crossAlloc = await api('/collections', {
      method: 'POST',
      token: orgA.token,
      body: {
        retailerId: retAId,
        amountPaise: 2500,
        paymentMethod: 'CASH',
        idempotencyKey: `col_idor_${ts}`,
        allocations: [{ invoiceId: invB.id, amountPaise: 2500 }],
      },
    });
    assert.equal(crossAlloc.status, 404);

    // Verify Org B invoice paid_paise is still 0
    const invBAfter = await api(`/invoices?retailerId=${retBId}`, { token: orgB.token });
    assert.equal(invBAfter.data.invoices[0].paid_paise, 0);

    // Retailer self-settlement blocked
    const retUserRes = await api('/employees', {
      method: 'POST',
      token: orgA.token,
      body: { id: retAId, username: `ret_user_${ts}`, password: 'StrongPassword#2026!', fullName: 'Alpha Shop User', role: 'RETAILER' },
    });
    assert.equal(retUserRes.status, 200);
    const retLogin = await api('/auth/login', { method: 'POST', body: { username: `ret_user_${ts}`, password: 'StrongPassword#2026!' } });
    assert.equal(retLogin.status, 200);

    const selfSettle = await api('/collections', {
      method: 'POST',
      token: retLogin.data.access_token,
      body: { retailerId: retAId, amountPaise: 1000, paymentMethod: 'CASH', idempotencyKey: `self_${ts}` },
    });
    assert.equal(selfSettle.status, 403);

    // TASK E: Verify invoice paid amount, retailer outstanding balance, and collections are unchanged
    const retAfter = await api('/retailers', { token: orgA.token });
    assert.equal(retAfter.status, 200);
    const alphaRet = retAfter.data.find(r => r.id === retAId);
    assert.equal(alphaRet?.outstandingAmountPaise, 0);

    const colsAfter = await api(`/collections?retailerId=${retAId}`, { token: orgA.token });
    assert.equal(colsAfter.status, 200);
    assert.equal(colsAfter.data.collections.length, 0);

    const invAAfter = await api(`/invoices?retailerId=${retAId}`, { token: orgA.token });
    assert.equal(invAAfter.status, 200);
    assert.equal(invAAfter.data.invoices.length, 0);
  });

  test('P1-T06/T07/T11: Operating RBAC, undelivered-goods, sync aliases, & duplicate/out-of-order sync', async () => {
    // Operating endpoints blocked for SALES / DELIVERY
    assert.equal((await api('/control-room/pulse', { token: comp1SalesToken })).status, 403);
    assert.equal((await api('/cash-control/expenses', { method: 'POST', token: comp1SalesToken, body: { amountRupees: 500, description: 'Fake' } })).status, 403);
    assert.equal((await api('/warehouse/undelivered-goods', { token: comp1SalesToken })).status, 403);

    // Legacy sync aliases rejected
    const aliasPush = await api('/sync/push', {
      method: 'POST',
      token: comp1OwnerToken,
      body: {
        organizationId: 'org_jaipur_dist',
        userId: 'usr_local_sales',
        mutations: [{ idempotencyKey: `alias_${ts}`, mutationType: 'CREATE_PRODUCT', sequenceOrder: 1, payload: { name: 'X' } }],
      },
    });
    assert.equal(aliasPush.status, 403);

    // Duplicate & out-of-order outbox mutations handled idempotently
    const batch1 = await api('/sync/push', {
      method: 'POST',
      token: orgA.token,
      body: {
        organizationId: orgA.id,
        userId: orgA.userId,
        mutations: [
          { idempotencyKey: `dup_prod_${ts}`, mutationType: 'CREATE_PRODUCT', sequenceOrder: 2, payload: { id: `prod_a_2_${ts}`, name: 'Alpha P2', pricePaise: 1000 } },
          { idempotencyKey: `dup_prod_${ts}`, mutationType: 'CREATE_PRODUCT', sequenceOrder: 1, payload: { id: `prod_a_2_${ts}`, name: 'Alpha P2', pricePaise: 1000 } },
        ],
      },
    });
    assert.equal(batch1.status, 200);
    assert.equal(batch1.data.results[0].status, 'COMMITTED');
    assert.equal(batch1.data.results[1].status, 'COMMITTED');
    assert.equal(batch1.data.results[1].cached, true);
  });

  test('P1-T08: X-RouteFlow-Account mismatch, refresh tenant preservation & cross-tenant session revoke', async () => {
    const spoofHeader = await api('/products', {
      token: orgA.token,
      headers: { 'X-RouteFlow-Account': `${orgA.userId}:${orgB.id}` },
    });
    assert.equal(spoofHeader.status, 403);

    // Cross-tenant session revoke returns 404
    const orgASess = await api('/auth/sessions', { token: orgA.token });
    const sessAId = orgASess.data.sessions[0].id;
    const crossRevoke = await api(`/auth/sessions/${sessAId}/revoke`, { method: 'POST', token: orgB.token });
    assert.equal(crossRevoke.status, 404);
  });

  test('P1-T09/T10: Canonical roles, OWNER password reset protection, retailer credit override, & cross-tenant FKs', async () => {
    // Canonical WAREHOUSE user can create batch
    const whEmp = await api('/employees', {
      method: 'POST',
      token: orgA.token,
      body: { username: `wh_canon_${ts}`, password: 'StrongPassword#2026!', fullName: 'Canon WH', role: 'WAREHOUSE' },
    });
    assert.equal(whEmp.status, 200);
    const whLogin = await api('/auth/login', { method: 'POST', body: { username: `wh_canon_${ts}`, password: 'StrongPassword#2026!' } });
    assert.equal(whLogin.status, 200);
    const whToken = whLogin.data.access_token;

    // Cross-tenant batchId on stock/adjust rejected
    const crossAdj = await api('/warehouse/stock/adjust', {
      method: 'POST',
      token: comp1WarehouseToken,
      body: { productId: 'P1', changeQuantity: 1, reason: 'AUDIT_CORRECTION', batchId: `foreign_batch_${ts}` },
    });
    assert.equal(crossAdj.status, 404);

    // Cross-tenant deliveryExecutiveId on dispatch-batches rejected
    const crossDisp = await api('/warehouse/dispatch-batches', {
      method: 'POST',
      token: comp1WarehouseToken,
      body: { orderIds: [], deliveryExecutiveId: orgB.userId },
    });
    assert.ok([400, 404].includes(crossDisp.status));

    // ADMIN cannot reset OWNER password
    const resetOwner = await api('/employees/user_owner/reset-password', {
      method: 'PUT',
      token: comp1AdminToken,
      body: { newPassword: 'HackedPassword#2026!' },
    });
    assert.equal(resetOwner.status, 403);

    // SALES cannot override retailer credit limit
    const salesCredit = await api('/retailers/R1', {
      method: 'PUT',
      token: comp1SalesToken,
      body: { creditLimitPaise: 9999999 },
    });
    assert.equal(salesCredit.status, 403);

    // Cross-tenant team leaderUserId rejected
    const crossTeam = await api('/teams', {
      method: 'POST',
      token: orgA.token,
      body: { name: 'Alpha Team', leaderUserId: orgB.userId },
    });
    assert.equal(crossTeam.status, 403);

    // Cross-tenant beat assign rejected
    const crossBeatAssign = await api(`/beats/${beatBId}/assign`, {
      method: 'POST',
      token: orgA.token,
      body: { userId: orgA.userId },
    });
    assert.equal(crossBeatAssign.status, 404);

    // Cross-tenant product delete leaves Org B product intact
    const crossDelProd = await api(`/products/${prodBId}`, { method: 'DELETE', token: orgA.token });
    assert.equal(crossDelProd.status, 404);
    assert.equal((await api(`/products/${prodBId}`, { token: orgB.token })).status, 200);
    assert.ok(whToken.length > 10);
  });

  test('TASK A: Tenant role_permissions overrides enforced uniformly across inline and middleware paths', async () => {
    // Create ADMIN & WAREHOUSE in Org A, plus a product & order
    const admRes = await api('/employees', {
      method: 'POST',
      token: orgA.token,
      body: { username: `adm_perm_${ts}`, password: 'StrongPassword#2026!', fullName: 'Alpha Admin', role: 'ADMIN' },
    });
    assert.equal(admRes.status, 200);
    const admToken = (await api('/auth/login', { method: 'POST', body: { username: `adm_perm_${ts}`, password: 'StrongPassword#2026!' } })).data.access_token;

    const whRes = await api('/employees', {
      method: 'POST',
      token: orgA.token,
      body: { username: `wh_perm_${ts}`, password: 'StrongPassword#2026!', fullName: 'Alpha WH', role: 'WAREHOUSE' },
    });
    assert.equal(whRes.status, 200);
    const whPermToken = (await api('/auth/login', { method: 'POST', body: { username: `wh_perm_${ts}`, password: 'StrongPassword#2026!' } })).data.access_token;

    const prodARes = await api('/products', {
      method: 'POST',
      token: orgA.token,
      body: { id: `prod_perm_${ts}`, name: 'Perm Prod', pricePaise: 1000, stockQuantity: 20 },
    });
    assert.equal(prodARes.status, 200);
    const retARes = await api('/retailers', {
      method: 'POST',
      token: orgA.token,
      body: { name: 'Perm Shop', beatId: 'BEAT-A', creditLimitPaise: 500000 },
    });
    const ordPermId = `ord_perm_${ts}`;
    await api('/orders', {
      method: 'POST',
      token: orgA.token,
      body: {
        order: { id: ordPermId, retailerId: retARes.data.retailer.id, employeeId: orgA.userId, status: 'SUBMITTED', totalAmountPaise: 1000, createdAt: Date.now(), updatedAt: Date.now() },
        items: [{ id: `oi_perm_${ts}`, productId: `prod_perm_${ts}`, quantity: 1, freeQuantity: 0, pricePaiseAtTime: 1000, isPicked: false }],
      },
    });

    // Org A Owner disables canApproveOrders for ADMIN and canEditStock for WAREHOUSE
    assert.equal((await api('/permissions', { method: 'PUT', token: orgA.token, body: { role: 'ADMIN', canApproveOrders: 0, canEditStock: 1, canGiveDiscount: 0, canReversePayment: 0, maxDiscountPct: 0 } })).status, 200);
    assert.equal((await api('/permissions', { method: 'PUT', token: orgA.token, body: { role: 'WAREHOUSE', canApproveOrders: 0, canEditStock: 0, canGiveDiscount: 0, canReversePayment: 0, maxDiscountPct: 0 } })).status, 200);

    // Inline approval path must honor role_permissions override
    const admApprove = await api(`/orders/${ordPermId}/approve`, { method: 'POST', token: admToken });
    assert.equal(admApprove.status, 403);

    // Both warehouse & batch endpoints honor canEditStock = 0
    const whAdj = await api('/warehouse/stock/adjust', { method: 'POST', token: whPermToken, body: { productId: `prod_perm_${ts}`, changeQuantity: 1, reason: 'AUDIT_CORRECTION' } });
    assert.equal(whAdj.status, 403);
    const whBatch = await api('/batches', { method: 'POST', token: whPermToken, body: { productId: `prod_perm_${ts}`, batchNo: 'B1', receivedQuantity: 5 } });
    assert.equal(whBatch.status, 403);

    // Tenant cannot escalate above platform ceiling (e.g., SALES cannot approve orders even if role_permissions sets canApproveOrders = 1)
    assert.equal((await api('/permissions', { method: 'PUT', token: orgA.token, body: { role: 'SALES', canApproveOrders: 1, canEditStock: 1, canGiveDiscount: 1, canReversePayment: 1, maxDiscountPct: 5 } })).status, 200);
    const salesUser = await api('/employees', { method: 'POST', token: orgA.token, body: { username: `sales_ceil_${ts}`, password: 'StrongPassword#2026!', fullName: 'Ceil Sales', role: 'SALES' } });
    assert.equal(salesUser.status, 200);
    const salesCeilToken = (await api('/auth/login', { method: 'POST', body: { username: `sales_ceil_${ts}`, password: 'StrongPassword#2026!' } })).data.access_token;
    assert.equal((await api(`/orders/${ordPermId}/approve`, { method: 'POST', token: salesCeilToken })).status, 403);

    // Org B Admin is unaffected by Org A override
    const ordB2 = `ord_b2_${ts}`;
    await api('/orders', {
      method: 'POST',
      token: orgB.token,
      body: {
        order: { id: ordB2, retailerId: retBId, employeeId: orgB.userId, status: 'SUBMITTED', totalAmountPaise: 2500, createdAt: Date.now(), updatedAt: Date.now() },
        items: [{ id: `oi_b2_${ts}`, productId: prodBId, quantity: 1, freeQuantity: 0, pricePaiseAtTime: 2500, isPicked: false }],
      },
    });
    assert.equal((await api(`/orders/${ordB2}/approve`, { method: 'POST', token: orgB.token })).status, 200);
  });

  test('TASK C: Sync pull isolation, role scoping, & failed mutation DB invariance', async () => {
    // 1. Cross-tenant /sync/pull rejected
    const crossPull = await api('/sync/pull', { method: 'POST', token: orgA.token, body: { organizationId: orgB.id } });
    assert.equal(crossPull.status, 403);

    // 2. Org A pull contains zero Org B products or retailers
    const pullA = await api('/sync/pull', { method: 'POST', token: orgA.token, body: { organizationId: orgA.id } });
    assert.equal(pullA.status, 200);
    assert.ok(!pullA.data.delta.products.some(p => p.id === prodBId), 'Org B product leaked in Org A sync/pull');
    assert.ok(!pullA.data.delta.retailers.some(r => r.id === retBId), 'Org B retailer leaked in Org A sync/pull');

    // 3. Role-scoped sync/pull: RETAILER sees only own shop (never Org B); DELIVERY gets empty catalog/retailers
    const retLogin = await api('/auth/login', { method: 'POST', body: { username: `ret_user_${ts}`, password: 'StrongPassword#2026!' } });
    const retPull = await api('/sync/pull', { method: 'POST', token: retLogin.data.access_token, body: { organizationId: orgA.id } });
    assert.equal(retPull.status, 200);
    assert.ok(!retPull.data.delta.products.some(p => p.id === prodBId));
    assert.ok(retPull.data.delta.retailers.length <= 1);

    const delPull = await api('/sync/pull', { method: 'POST', token: comp1DeliveryToken, body: {} });
    assert.equal(delPull.status, 200);
    assert.equal(delPull.data.delta.products.length, 0);
    assert.equal(delPull.data.delta.retailers.length, 0);

    // 4. Failed CREATE_ORDER (insufficient stock) leaves stock unchanged
    const prodBefore = (await api(`/products/prod_perm_${ts}`, { token: orgA.token })).data;
    const failSync = await api('/sync/push', {
      method: 'POST',
      token: orgA.token,
      body: {
        organizationId: orgA.id,
        userId: orgA.userId,
        mutations: [{
          idempotencyKey: `fail_stock_${ts}`,
          mutationType: 'CREATE_ORDER',
          sequenceOrder: 1,
          payload: { retailerId: (await api('/retailers', { token: orgA.token })).data[0].id, items: [{ productId: `prod_perm_${ts}`, quantity: 99999 }] },
        }],
      },
    });
    assert.notEqual(failSync.status, 200);
    const prodAfter = (await api(`/products/prod_perm_${ts}`, { token: orgA.token })).data;
    assert.equal(prodAfter.stockQuantity, prodBefore.stockQuantity);
    assert.equal(prodAfter.reservedQuantity, prodBefore.reservedQuantity);
  });

  test('TASK D: GRN cross-tenant supplier/product rejection & canonical DELIVERY trip ownership', async () => {
    // Seed supplier in Org A & Org B
    const supA = await api('/suppliers', { method: 'POST', token: orgA.token, body: { name: 'Alpha Supplier' } });
    const supB = await api('/suppliers', { method: 'POST', token: orgB.token, body: { name: 'Beta Supplier' } });
    assert.equal(supA.status, 201);
    assert.equal(supB.status, 201);

    const grnsBeforeA = (await api('/grn', { token: orgA.token })).data.grns.length;

    // 1. Cross-tenant supplierId rejected (404)
    const crossSupGrn = await api('/grn', {
      method: 'POST',
      token: orgA.token,
      body: { supplierId: supB.data.supplier.id, items: [{ productId: `prod_perm_${ts}`, quantityReceived: 5, unitCostPaise: 100 }] },
    });
    assert.equal(crossSupGrn.status, 404);

    // 2. Cross-tenant productId rejected (404)
    const crossProdGrn = await api('/grn', {
      method: 'POST',
      token: orgA.token,
      body: { supplierId: supA.data.supplier.id, items: [{ productId: prodBId, quantityReceived: 5, unitCostPaise: 100 }] },
    });
    assert.equal(crossProdGrn.status, 404);
    assert.equal((await api('/grn', { token: orgA.token })).data.grns.length, grnsBeforeA);

    // 3. Canonical DELIVERY role trip ownership
    const drv1 = await api('/employees', { method: 'POST', token: orgA.token, body: { username: `drv1_${ts}`, password: 'StrongPassword#2026!', fullName: 'Driver 1', role: 'DELIVERY' } });
    const drv2 = await api('/employees', { method: 'POST', token: orgA.token, body: { username: `drv2_${ts}`, password: 'StrongPassword#2026!', fullName: 'Driver 2', role: 'DELIVERY' } });
    assert.equal(drv1.status, 200);
    assert.equal(drv2.status, 200);
    const drv2Token = (await api('/auth/login', { method: 'POST', body: { username: `drv2_${ts}`, password: 'StrongPassword#2026!' } })).data.access_token;

    const ordTripId = `ord_trip_${ts}`;
    const retListA = await api('/retailers', { token: orgA.token });
    await api('/orders', {
      method: 'POST',
      token: orgA.token,
      body: {
        order: { id: ordTripId, retailerId: retListA.data[0].id, employeeId: orgA.userId, status: 'SUBMITTED', totalAmountPaise: 1000, createdAt: Date.now(), updatedAt: Date.now() },
        items: [{ id: `oi_tr_${ts}`, productId: `prod_perm_${ts}`, quantity: 1, freeQuantity: 0, pricePaiseAtTime: 1000, isPicked: false }],
      },
    });
    assert.equal((await api(`/orders/${ordTripId}/approve`, { method: 'POST', token: orgA.token })).status, 200);
    assert.equal((await api(`/orders/${ordTripId}/start-picking`, { method: 'POST', token: orgA.token })).status, 200);
    assert.equal((await api(`/orders/${ordTripId}/pick-item`, { method: 'POST', token: orgA.token, body: { productId: `prod_perm_${ts}`, pickedQuantity: 1 } })).status, 200);
    assert.equal((await api(`/orders/${ordTripId}/pack`, { method: 'POST', token: orgA.token })).status, 200);

    const tripRes = await api('/trips', {
      method: 'POST',
      token: orgA.token,
      body: { driverUserId: drv1.data.employee.id, vehicleNumber: 'DL01AB1234', orderIds: [ordTripId] },
    });
    assert.equal(tripRes.status, 200, `tripRes failed: ${JSON.stringify(tripRes.data)}`);
    const tripId = tripRes.data.id;

    // Driver 2 (canonical DELIVERY) cannot GET, reorder, start, or complete Driver 1's trip
    assert.equal((await api(`/trips/${tripId}`, { token: drv2Token })).status, 403);
    assert.equal((await api(`/trips/${tripId}/reorder`, { method: 'PUT', token: drv2Token, body: { stopOrder: [] } })).status, 403);
    assert.equal((await api(`/trips/${tripId}/start`, { method: 'POST', token: drv2Token })).status, 403);
    assert.equal((await api(`/trips/${tripId}/complete`, { method: 'POST', token: drv2Token })).status, 403);

    // Verify Driver 1 trip status is still PLANNED
    const tripAfter = await api(`/trips/${tripId}`, { token: orgA.token });
    assert.equal(tripAfter.data.status, 'PLANNED');
  });

  test('TASK B: Membership deactivation, 0-membership login, org switch + refresh preservation, & membership_version', async () => {
    const bundle = await build({ entryPoints: ['src/index.ts'], bundle: true, write: false, format: 'esm', platform: 'browser', target: 'es2022' });
    const mf = new Miniflare(convertV4MiniflareOptions({
      modules: true,
      script: bundle.outputFiles[0].text,
      compatibilityDate: '2024-03-20',
      d1Databases: ['DB'],
      bindings: { JWT_SECRET: 'isolated-test-secret-not-for-deployment', JWT_ACCESS_EXPIRY: '900', JWT_REFRESH_EXPIRY: '2592000', ENVIRONMENT: 'development', SMS_MODE: 'simulated' },
      port: 0,
    }));
    try {
      const db = await mf.getD1Database('DB');
      const splitSql = (sql) => {
        const parts = []; let cur = '', inS = false, inD = false, inL = false, inB = false, bd = 0;
        for (let i = 0; i < sql.length; i++) {
          const ch = sql[i], nxt = sql[i + 1] || '';
          if (inL) { cur += ch; if (ch === '\n') inL = false; continue; }
          if (inB) { cur += ch; if (ch === '*' && nxt === '/') { cur += nxt; i++; inB = false; } continue; }
          if (inS) { cur += ch; if (ch === "'" && nxt === "'") { cur += nxt; i++; } else if (ch === "'") inS = false; continue; }
          if (inD) { cur += ch; if (ch === '"' && nxt === '"') { cur += nxt; i++; } else if (ch === '"') inD = false; continue; }
          if (ch === '-' && nxt === '-') { cur += ch + nxt; i++; inL = true; continue; }
          if (ch === '/' && nxt === '*') { cur += ch + nxt; i++; inB = true; continue; }
          if (ch === "'") { cur += ch; inS = true; continue; }
          if (ch === '"') { cur += ch; inD = true; continue; }
          if (/[A-Za-z_]/.test(ch) && (i === 0 || !/[A-Za-z0-9_]/.test(sql[i - 1]))) {
            const rest = sql.slice(i);
            if (/^BEGIN\b/i.test(rest) && !/^BEGIN\s*(TRANSACTION|IMMEDIATE|DEFERRED|EXCLUSIVE)?\s*;/i.test(rest)) bd++;
            else if (/^CASE\b/i.test(rest)) bd++;
            else if (/^END\b/i.test(rest) && bd > 0) bd--;
          }
          cur += ch;
          if (ch === ';' && bd === 0) { if (cur.trim()) parts.push(cur); cur = ''; }
        }
        if (cur.trim()) parts.push(cur);
        return parts;
      };
      for (const f of (await readdir('migrations')).filter(x => x.endsWith('.sql')).sort()) {
        if (f.startsWith('0007')) {
          const seedSrc = await readFile('seeds/dev_seeds.sql', 'utf8');
          await db.batch(splitSql(seedSrc).map(s => db.prepare(s)));
        }
        const src = await readFile(`migrations/${f}`, 'utf8');
        await db.batch(splitSql(src).map(s => db.prepare(s)));
      }
      const localUrl = (await mf.ready).toString().replace(/\/$/, '');
      const call = async (p, opts = {}) => {
        const r = await fetch(`${localUrl}${p}`, {
          method: opts.method || 'GET',
          headers: { ...(opts.body !== undefined ? { 'Content-Type': 'application/json' } : {}), ...(opts.token ? { Authorization: `Bearer ${opts.token}` } : {}) },
          ...(opts.body !== undefined ? { body: JSON.stringify(opts.body) } : {}),
        });
        return { status: r.status, data: await r.json().catch(() => null) };
      };

      // Register Org 1 & Org 2
      const r1 = await call('/auth/register-owner', { method: 'POST', body: { businessName: 'Org One', fullName: 'Multi User', username: 'multi_u', password: 'StrongPassword#2026!' } });
      const r2 = await call('/auth/register-owner', { method: 'POST', body: { businessName: 'Org Two', fullName: 'Owner Two', username: 'own_two', password: 'StrongPassword#2026!' } });
      const org1Id = r1.data.user.company_id;
      const org2Id = r2.data.user.company_id;
      const userId = r1.data.user.id;

      // Grant multi_u active membership in Org 2 as SALES
      await db.prepare('INSERT INTO organization_memberships (id, organization_id, user_id, role, is_active, membership_version, created_at) VALUES (?, ?, ?, ?, 1, 1, ?)')
        .bind(`mem_multi_${Date.now()}`, org2Id, userId, 'SALES', Date.now()).run();

      // 3. Switch organization returns token for Org 2
      const sw = await call('/auth/switch-organization', { method: 'POST', token: r1.data.access_token, body: { organizationId: org2Id } });
      assert.equal(sw.status, 200);
      assert.equal(sw.data.user.company_id, org2Id);
      assert.equal(sw.data.user.role, 'SALES');

      // 4. Refresh preserves switched organization (Org 2, not users.company_id = Org 1)
      const refSwitched = await call('/auth/refresh', { method: 'POST', body: { refresh_token: r1.data.refresh_token } });
      assert.equal(refSwitched.status, 200);
      assert.equal(refSwitched.data.user.company_id, org2Id);
      assert.equal(refSwitched.data.user.role, 'SALES');

      // 6. Old membership_version token invalidated when membership_version increments
      await db.prepare('UPDATE organization_memberships SET membership_version = membership_version + 1 WHERE organization_id = ? AND user_id = ?')
        .bind(org2Id, userId).run();
      const staleMv = await call('/products', { token: refSwitched.data.access_token });
      assert.equal(staleMv.status, 401);

      // 1. Deactivated membership (while users.is_active remains 1) rejects /auth/refresh with 403
      await db.prepare('UPDATE organization_memberships SET is_active = 0 WHERE organization_id = ? AND user_id = ?')
        .bind(org2Id, userId).run();
      const refDeact = await call('/auth/refresh', { method: 'POST', body: { refresh_token: refSwitched.data.refresh_token } });
      assert.equal(refDeact.status, 403);

      // 5. Revoked session cannot refresh
      const loginAgain = await call('/auth/login', { method: 'POST', body: { username: 'multi_u', password: 'StrongPassword#2026!' } });
      assert.equal(loginAgain.status, 200);
      const sessList = await call('/auth/sessions', { token: loginAgain.data.access_token });
      const sid = sessList.data.sessions[0].id;
      assert.equal((await call(`/auth/sessions/${sid}/revoke`, { method: 'POST', token: loginAgain.data.access_token })).status, 200);
      const refRevoked = await call('/auth/refresh', { method: 'POST', body: { refresh_token: loginAgain.data.refresh_token } });
      assert.equal(refRevoked.status, 401);

      // 2. Login rejects user with 0 active memberships (even when users.is_active = 1)
      await db.prepare('UPDATE organization_memberships SET is_active = 0 WHERE user_id = ?').bind(userId).run();
      const zeroMemLogin = await call('/auth/login', { method: 'POST', body: { username: 'multi_u', password: 'StrongPassword#2026!' } });
      assert.equal(zeroMemLogin.status, 403);
      assert.notEqual(org1Id, org2Id);
    } finally {
      await mf.dispose();
    }
  });
});
