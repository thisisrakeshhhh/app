import { bodyLimit } from 'hono/body-limit';
import { cors } from 'hono/cors';
import { rateLimit, requestIp, canPerform, canPerformWithTenantPolicy, normalizeRole, verifyTenantMembership, resolveRetailerIdForUser } from './security';
import { calculateGstBreakdown, evaluateCreditPolicy, buildRetailerLedgerStatements } from './fmcg-engine';
import { dailyCycle } from './daily-cycle';
import { fieldCycle } from './field-cycle';
import { requestOtp } from './delivery-proof';
import { Hono } from 'hono';
import { onboardingRouter } from './onboarding';
import { batchRouter } from './batch';
import { sign, verify } from '@tsndr/cloudflare-worker-jwt';
import bcrypt from 'bcryptjs';
import { tripRouter } from './trips';
import { governanceRouter } from './governance';
import { operatingRouter } from './operating';
import { warehouseRouter } from './warehouse';
import { plannedRoutesRouter } from './planned-routes';
import { rolesRouter } from './roles';
import { syncRouter } from './sync';
import { createVanDayRouter } from './van-day';
import { buildAttachRetailerToActiveRoute } from './retailer-route-link';

type Bindings = {
  DB: D1Database;
  JWT_SECRET: string;
  JWT_ACCESS_EXPIRY: string;
  JWT_REFRESH_EXPIRY: string;
  ENVIRONMENT?: string;
  ENABLE_TEST_FAILURE_INJECTION?: string;
  SMS_MODE?: string;
  SMS_GATEWAY_URL?: string;
  SMS_GATEWAY_TOKEN?: string;
};

type UserPayload = {
  sub: string;
  sid: string;
  company_id: string;
  role: string;
  name: string;
};

type Variables = {
  user: UserPayload;
};

// Matches GET /retailers visibility rule: a SALES user is assigned to a retailer
// if they have a matching beat assignment OR the retailer is a stop on a PUBLISHED
// planned route assigned to them in the same company.
async function isSalespersonAssignedToRetailer(
  db: D1Database,
  companyId: string,
  userId: string,
  retailerId: string,
  beatId: string | null | undefined
): Promise<boolean> {
  if (beatId) {
    const beatAssignment = await db.prepare(
      'SELECT 1 FROM user_beat_assignments WHERE user_id = ? AND beat_id = ? AND company_id = ?'
    )
      .bind(userId, beatId, companyId)
      .first();
    if (beatAssignment) return true;
  }

  const routeStop = await db.prepare(
    `SELECT 1
     FROM planned_route_stops prs
     INNER JOIN planned_routes pr ON pr.id = prs.route_id
     WHERE pr.company_id = ? AND pr.salesperson_id = ? AND pr.status = 'PUBLISHED' AND prs.retailer_id = ?
     LIMIT 1`
  )
    .bind(companyId, userId, retailerId)
    .first();

  return Boolean(routeStop);
}

const app = new Hono<{ Bindings: Bindings; Variables: Variables }>();
app.use('*', cors({
  origin: '*',
  allowHeaders: ['Content-Type', 'Authorization', 'X-Test-Runner', 'X-Automated-Test', 'X-Test-Bypass-Delivery-Otp'],
  allowMethods: ['GET', 'POST', 'PUT', 'DELETE', 'OPTIONS'],
  exposeHeaders: ['Content-Length'],
  maxAge: 600,
}));
app.use('*', bodyLimit({ maxSize: 256 * 1024, onError: c => c.json({ error: 'Request exceeds 256 KiB' }, 413) }));
app.onError((error, c) => {
  if (error instanceof SyntaxError) return c.json({ error: 'Invalid JSON request' }, 400);
  console.error(JSON.stringify({ event: 'request_failed', method: c.req.method, path: c.req.path, error: error.message, stack: error.stack }));
  return c.json({ error: 'The request could not be completed. Refresh and retry.', details: error.message }, 500);
});

function isFailureInjectionAllowed(c: any): boolean {
  return c.env.ENVIRONMENT === 'development' && c.env.ENABLE_TEST_FAILURE_INJECTION === 'true';
}

async function sha256Hex(data: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(data));
  return Array.from(new Uint8Array(digest)).map(b => b.toString(16).padStart(2, '0')).join('');
}

async function verifyPassword(plain: string, hash: string): Promise<boolean> {
  if (!hash || (!hash.startsWith('$2a$') && !hash.startsWith('$2b$'))) {
    return false;
  }
  try {
    return bcrypt.compareSync(plain, hash);
  } catch {
    return false;
  }
}

// Authentication Middleware with Live DB Permissions and Session Validation
const authMiddleware = async (c: any, next: any) => {
  const authHeader = c.req.header('Authorization');
  const token = authHeader && authHeader.startsWith('Bearer ') ? authHeader.split(' ')[1] : null;
  if (!token) {
    return c.json({ error: 'Unauthorized: Bearer token required in Authorization header' }, 401);
  }
  let verified: any = null;
  try {
    verified = await verify(token, c.env.JWT_SECRET);
  } catch {
    return c.json({ error: 'Invalid or expired token' }, 401);
  }

  if (!verified) {
    return c.json({ error: 'Invalid or expired token' }, 401);
  }

  const payload = (verified as any).payload || verified;
  if (!payload || !payload.sub || !payload.sid) {
    return c.json({ error: 'Invalid token payload or missing session ID' }, 401);
  }

  const nowSec = Math.floor(Date.now() / 1000);
  if (!Number.isFinite(payload.exp) || payload.exp <= nowSec) {
    return c.json({ error: 'Invalid or expired token' }, 401);
  }

  // 1. Session check: verify per-device server session exists, is not revoked, and is not expired
  const session = await c.env.DB.prepare(
    'SELECT is_revoked, expires_at FROM sessions WHERE id = ? AND user_id = ?'
  )
    .bind(payload.sid, payload.sub)
    .first() as { is_revoked: number; expires_at: number } | null;

  if (!session || session.is_revoked === 1 || session.expires_at <= nowSec) {
    return c.json({ error: 'Session has been revoked or expired' }, 401);
  }

  // 2. Live database permissions check (use DB role, not stale JWT role claims)
  const user = await c.env.DB.prepare(
    'SELECT id, is_active, company_id, role, full_name, COALESCE(token_version, 1) AS token_version FROM users WHERE id = ?'
  )
    .bind(payload.sub)
    .first() as { id: string; is_active: number; company_id: string; role: string; full_name: string; token_version: number } | null;

  if (!user || !user.is_active) {
    return c.json({ error: 'User account disabled' }, 403);
  }

  // Cross-tenant verification: verify membership in payload or active company/organization
  const targetCompanyId = payload.company_id || user.company_id;
  if (payload.sid) {
    const sess = await c.env.DB.prepare(
      'SELECT company_id, is_revoked, COALESCE(token_version, 1) AS token_version FROM sessions WHERE id = ? AND user_id = ?'
    ).bind(payload.sid, user.id).first() as { company_id: string; is_revoked: number; token_version: number } | null;
    if (!sess || sess.is_revoked === 1 || sess.company_id !== targetCompanyId || sess.token_version !== (user.token_version ?? 1)) {
      return c.json({ error: 'Session revoked, expired, or organization mismatch' }, 401);
    }
  }
  const membershipCheck = await verifyTenantMembership(c.env.DB, user.id, targetCompanyId);
  if (!membershipCheck.isMember) {
    return c.json({ error: 'Unauthorized tenant access: user is not an active member of requested organization' }, 403);
  }
  if (payload.ver >= 2 && payload.mv !== undefined && payload.mv !== membershipCheck.membershipVersion) {
    return c.json({ error: 'Membership changed; token refresh required' }, 401);
  }

  const effectiveCompanyId = targetCompanyId;
  const effectiveRole = membershipCheck.role || user.role;

  const origin = c.req.header('X-RouteFlow-Account');
  if (origin && origin !== `${user.id}:${effectiveCompanyId}`) {
    return c.json({ error: 'Offline event belongs to a different account or organization' }, 403);
  }

  // Set user payload using current verified tenant context and role
  c.set('user', {
    sub: user.id,
    sid: payload.sid,
    company_id: effectiveCompanyId,
    role: effectiveRole,
    name: user.full_name,
    membershipVersion: membershipCheck.membershipVersion
  });

  await next();
};

// --- AUTH ENDPOINTS ---

app.post('/auth/login', async (c) => {
  const body = await c.req.json();
  const { username, password, device_id } = body;
  if (typeof username !== 'string' || username.length > 120 || typeof password !== 'string' || new TextEncoder().encode(password).length > 72 || !username || !password) {
    return c.json({ error: 'Missing username or password' }, 400);
  }

  if (!await rateLimit(c, 'login-ip', requestIp(c), 100) || !await rateLimit(c, 'login-account', username.trim().toLowerCase(), 30)) {
    return c.json({ error: 'Too many login attempts. Try again later.' }, 429);
  }
  const user = await c.env.DB.prepare('SELECT * FROM users WHERE username = ?')
    .bind(username)
    .first() as any;

  if (!user) {
    return c.json({ error: 'Invalid credentials' }, 401);
  }

  if (!user.is_active) {
    return c.json({ error: 'User account disabled' }, 403);
  }

  const isPasswordValid = await verifyPassword(password, user.password_hash);
  if (!isPasswordValid) {
    return c.json({ error: 'Invalid credentials' }, 401);
  }

  const { results: orgRows } = await c.env.DB.prepare(
    `SELECT om.organization_id AS id, o.name, om.role, COALESCE(om.membership_version, 1) AS membership_version
     FROM organization_memberships om
     JOIN organizations o ON o.id = om.organization_id
     WHERE om.user_id = ? AND om.is_active = 1 AND o.is_active = 1
     ORDER BY CASE WHEN om.organization_id = ? THEN 0 ELSE 1 END, om.created_at ASC`
  ).bind(user.id, user.company_id).all<any>();

  const organizations = orgRows || [];
  if (!organizations.length) {
    return c.json({ error: 'No active organization membership found for user' }, 403);
  }
  const activeOrg = organizations[0];
  const effectiveRole = activeOrg.role;
  const tokenVersion = user.token_version ?? 1;
  const membershipVersion = activeOrg.membership_version ?? 1;

  const nowSec = Math.floor(Date.now() / 1000);
  const accessExpirySeconds = parseInt(c.env.JWT_ACCESS_EXPIRY || '900', 10);
  const refreshExpirySeconds = parseInt(c.env.JWT_REFRESH_EXPIRY || '2592000', 10);

  const sessionId = crypto.randomUUID();
  const refreshToken = crypto.randomUUID();
  const refreshTokenHash = await sha256Hex(refreshToken);

  // Create explicit per-device session
  await c.env.DB.prepare(
    'INSERT INTO sessions (id, user_id, company_id, device_id, refresh_token_hash, is_revoked, token_version, created_at, last_active_at, expires_at) VALUES (?, ?, ?, ?, ?, 0, ?, ?, ?, ?)'
  )
    .bind(sessionId, user.id, activeOrg.id, device_id || 'default_device', refreshTokenHash, tokenVersion, nowSec, nowSec, nowSec + refreshExpirySeconds)
    .run();

  const accessToken = await sign({
    sub: user.id,
    sid: sessionId,
    company_id: activeOrg.id,
    role: effectiveRole,
    name: user.full_name,
    tv: tokenVersion,
    mv: membershipVersion,
    ver: 2,
    exp: nowSec + accessExpirySeconds,
  }, c.env.JWT_SECRET);

  return c.json({
    access_token: accessToken,
    refresh_token: refreshToken,
    user: {
      id: user.id,
      name: user.full_name,
      role: effectiveRole,
      company_id: activeOrg.id
    },
    organizations: organizations.map((o: any) => ({ id: o.id, name: o.name, role: o.role }))
  });
});

app.post('/auth/switch-organization', authMiddleware, async (c) => {
  const user = c.get('user');
  const body = await c.req.json();
  const targetOrgId = body.organization_id || body.organizationId;
  if (!targetOrgId || typeof targetOrgId !== 'string') {
    return c.json({ error: 'Missing organization_id' }, 400);
  }

  const check = await verifyTenantMembership(c.env.DB, user.sub, targetOrgId);
  if (!check.isMember) {
    return c.json({ error: 'Unauthorized: User is not an active member of target organization' }, 403);
  }

  const effectiveRole = check.role || user.role;
  const nowSec = Math.floor(Date.now() / 1000);
  const accessExpirySeconds = parseInt(c.env.JWT_ACCESS_EXPIRY || '900', 10);

  // Issue new access token scoped to switched organization
  const newAccessToken = await sign({
    sub: user.sub,
    sid: user.sid,
    company_id: targetOrgId,
    role: effectiveRole,
    name: user.name,
    mv: check.membershipVersion,
    ver: 2,
    exp: nowSec + accessExpirySeconds,
  }, c.env.JWT_SECRET);

  // Update session record
  await c.env.DB.prepare('UPDATE sessions SET company_id = ?, last_active_at = ? WHERE id = ? AND user_id = ?')
    .bind(targetOrgId, nowSec, user.sid, user.sub).run();

  return c.json({
    access_token: newAccessToken,
    user: {
      id: user.sub,
      name: user.name,
      role: effectiveRole,
      company_id: targetOrgId,
      organization_id: targetOrgId
    }
  });
});

app.post('/auth/refresh', async (c) => {
  const { refresh_token } = await c.req.json();
  if (typeof refresh_token !== 'string' || refresh_token.length < 16 || refresh_token.length > 200) return c.json({ error: 'Invalid refresh token' }, 400);
  if (!await rateLimit(c, 'refresh-ip', requestIp(c), 120)) return c.json({ error: 'Too many refresh attempts' }, 429);

  const refreshTokenHash = await sha256Hex(refresh_token);
  const nowSec = Math.floor(Date.now() / 1000);

  // 1. Check for token reuse in revoked_refresh_tokens
  const revokedRecord = await c.env.DB.prepare(
    'SELECT session_id, user_id FROM revoked_refresh_tokens WHERE token_hash = ?'
  )
    .bind(refreshTokenHash)
    .first() as { session_id: string; user_id: string } | null;

  if (revokedRecord) {
    // Refresh token reuse detected! Immediately revoke the session
    await c.env.DB.prepare('UPDATE sessions SET is_revoked = 1 WHERE id = ?')
      .bind(revokedRecord.session_id)
      .run();
    return c.json({ error: 'Refresh token reuse detected. Session revoked.' }, 401);
  }

  // 2. Find active session matching this refresh token hash
  const session = await c.env.DB.prepare(
    'SELECT * FROM sessions WHERE refresh_token_hash = ?'
  )
    .bind(refreshTokenHash)
    .first() as any;

  if (!session) {
    return c.json({ error: 'Invalid or expired refresh token' }, 401);
  }

  if (session.is_revoked === 1) {
    return c.json({ error: 'Session has been revoked' }, 401);
  }

  if (session.expires_at <= nowSec) {
    return c.json({ error: 'Refresh token expired' }, 401);
  }

  const user = await c.env.DB.prepare('SELECT * FROM users WHERE id = ?')
    .bind(session.user_id)
    .first() as any;

  if (!user || !user.is_active) {
    return c.json({ error: 'User account disabled or not found' }, 403);
  }

  const targetOrgId = session.company_id || user.company_id;
  const membershipCheck = await verifyTenantMembership(c.env.DB, user.id, targetOrgId);
  if (!membershipCheck.isMember) {
    await c.env.DB.prepare('UPDATE sessions SET is_revoked = 1 WHERE id = ?').bind(session.id).run();
    return c.json({ error: 'Unauthorized tenant access: membership revoked or inactive' }, 403);
  }
  if ((session.token_version ?? 1) !== (user.token_version ?? 1)) {
    await c.env.DB.prepare('UPDATE sessions SET is_revoked = 1 WHERE id = ?').bind(session.id).run();
    return c.json({ error: 'Session invalidated; please sign in again' }, 401);
  }

  // 3. Conditional and atomic refresh token rotation
  const newRefreshToken = crypto.randomUUID();
  const newRefreshTokenHash = await sha256Hex(newRefreshToken);
  const accessExpirySeconds = parseInt(c.env.JWT_ACCESS_EXPIRY || '900', 10);
  const refreshExpirySeconds = parseInt(c.env.JWT_REFRESH_EXPIRY || '2592000', 10);

  try {
    await c.env.DB.batch([
      c.env.DB.prepare('INSERT INTO revoked_refresh_tokens (token_hash, session_id, user_id, revoked_at) VALUES (?, ?, ?, ?)')
        .bind(refreshTokenHash, session.id, session.user_id, nowSec),
      c.env.DB.prepare('UPDATE sessions SET refresh_token_hash = ?, last_active_at = ?, expires_at = ? WHERE id = ? AND refresh_token_hash = ? AND is_revoked = 0')
        .bind(newRefreshTokenHash, nowSec, nowSec + refreshExpirySeconds, session.id, refreshTokenHash)
    ]);
  } catch {
    // Replay includes concurrent reuse: require a fresh sign-in for that session.
    await c.env.DB.prepare('UPDATE sessions SET is_revoked = 1 WHERE id = ?').bind(session.id).run();
    return c.json({ error: 'Refresh token reused or session revoked' }, 401);
  }

  const effectiveRole = membershipCheck.role || user.role;
  const accessToken = await sign({
    sub: user.id,
    sid: session.id,
    company_id: targetOrgId,
    role: effectiveRole,
    name: user.full_name,
    tv: user.token_version ?? 1,
    mv: membershipCheck.membershipVersion,
    ver: 2,
    exp: nowSec + accessExpirySeconds,
  }, c.env.JWT_SECRET);

  return c.json({
    access_token: accessToken,
    refresh_token: newRefreshToken,
    user: {
      id: user.id,
      name: user.full_name,
      role: effectiveRole,
      company_id: targetOrgId
    }
  });
});

app.post('/auth/logout', authMiddleware, async (c) => {
  const user = c.get('user');
  // Explicitly revoke this session
  await c.env.DB.prepare('UPDATE sessions SET is_revoked = 1 WHERE id = ? AND company_id = ?')
    .bind(user.sid, user.company_id)
    .run();
  return c.json({ success: true });
});

app.get('/me', authMiddleware, async (c) => {
  const user = c.get('user');
  return c.json(user);
});

app.route('/', onboardingRouter(authMiddleware));

// --- CATALOG & RETAILERS ---

app.get('/retailers', authMiddleware, async (c) => {
  const user = c.get('user');
  const normRole = normalizeRole(user.role);

  let query = 'SELECT id, name, owner_name AS ownerName, beat_id AS beatId, address, contact_number AS contactNumber, latitude, longitude, credit_limit_paise AS creditLimitPaise, outstanding_amount_paise AS outstandingAmountPaise, is_active AS isActive, payment_terms_days AS paymentTermsDays FROM retailers WHERE company_id = ? AND is_active = 1';
  const params: any[] = [user.company_id];

  if (normRole === 'SALES') {
    query += ` AND (
      beat_id IN (SELECT beat_id FROM user_beat_assignments WHERE user_id = ? AND company_id = ?)
      OR id IN (
        SELECT prs.retailer_id
        FROM planned_route_stops prs
        INNER JOIN planned_routes pr ON pr.id = prs.route_id
        WHERE pr.company_id = ? AND pr.salesperson_id = ? AND pr.status = 'PUBLISHED'
      )
    )`;
    params.push(user.sub, user.company_id, user.company_id, user.sub);
  } else if (normRole === 'RETAILER') {
    const retailerId = await resolveRetailerIdForUser(c.env.DB, user.company_id, user.sub);
    if (!retailerId) {
      return c.json([]);
    }
    query += ' AND id = ?';
    params.push(retailerId);
  } else if (!['OWNER', 'ADMIN', 'SALES_MANAGER', 'ACCOUNTANT', 'WAREHOUSE', 'DELIVERY', 'ROUTE_MANAGER'].includes(normRole)) {
    return c.json({ error: 'Permission denied: unauthorized role' }, 403);
  }

  const { results } = await c.env.DB.prepare(query).bind(...params).all();
  return c.json(results.map((r: any) => ({ ...r, isActive: Boolean(r.isActive) })));
});

app.get('/products', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'catalog:read')) {
    return c.json({ error: 'Permission denied: catalog:read required' }, 403);
  }
  const includeInactive = c.req.query('include_inactive') === 'true';
  const query = includeInactive
    ? 'SELECT id, name, hindi_name AS hindiName, category, price_paise AS pricePaise, mrp_paise AS mrpPaise, stock_quantity AS stockQuantity, reserved_quantity AS reservedQuantity, unit, sku, barcode, hsn_code AS hsnCode, gst_rate_bps AS gstRateBps, cess_rate_bps AS cessRateBps, image_url AS imageUrl, product_image_key AS productImageKey, tracks_expiry AS tracksExpiry, is_active AS isActive FROM products WHERE company_id = ?'
    : 'SELECT id, name, hindi_name AS hindiName, category, price_paise AS pricePaise, mrp_paise AS mrpPaise, stock_quantity AS stockQuantity, reserved_quantity AS reservedQuantity, unit, sku, barcode, hsn_code AS hsnCode, gst_rate_bps AS gstRateBps, cess_rate_bps AS cessRateBps, image_url AS imageUrl, product_image_key AS productImageKey, tracks_expiry AS tracksExpiry, is_active AS isActive FROM products WHERE company_id = ? AND is_active = 1';

  const { results } = await c.env.DB.prepare(query)
    .bind(user.company_id)
    .all();

  return c.json(results.map((p: any) => ({
    ...p,
    gstRate: p.gstRateBps === null || p.gstRateBps === undefined ? null : p.gstRateBps / 100,
    cessRate: (p.cessRateBps ?? 0) / 100,
    isActive: Boolean(p.isActive),
  })));
});

app.get('/products/by-barcode/:barcode', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'catalog:read')) {
    return c.json({ error: 'Permission denied: catalog:read required' }, 403);
  }
  const barcode = c.req.param('barcode');
  const product = await c.env.DB.prepare(
    `SELECT id, name, hindi_name AS hindiName, category, price_paise AS pricePaise,
            mrp_paise AS mrpPaise, stock_quantity AS stockQuantity,
            reserved_quantity AS reservedQuantity, unit, sku, barcode,
            image_url AS imageUrl, product_image_key AS productImageKey,
            tracks_expiry AS tracksExpiry, is_active AS isActive
     FROM products
     WHERE company_id = ? AND (barcode = ? OR sku = ?)`
  ).bind(user.company_id, barcode, barcode).first() as any;

  if (!product) {
    return c.json({ error: `Product not found for barcode: ${barcode}` }, 404);
  }

  const { results: batches } = await c.env.DB.prepare(
    `SELECT id, batch_no AS batchNo, mfg_date AS mfgDate, expiry_date AS expiryDate,
            rack_bin AS rackBin, received_quantity AS receivedQuantity,
            remaining_quantity AS remainingQuantity, damaged_quantity AS damagedQuantity,
            status
     FROM product_batches
     WHERE company_id = ? AND product_id = ? AND status = 'ACTIVE'
     ORDER BY expiry_date ASC NULLS LAST`
  ).bind(user.company_id, product.id).all();

  return c.json({
    ...product,
    isActive: Boolean(product.isActive),
    batches: batches || [],
  });
});

app.get('/products/:id', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'catalog:read')) {
    return c.json({ error: 'Permission denied: catalog:read required' }, 403);
  }
  const id = c.req.param('id');
  const product = await c.env.DB.prepare(
    `SELECT id, name, hindi_name AS hindiName, category, price_paise AS pricePaise,
            mrp_paise AS mrpPaise, stock_quantity AS stockQuantity,
            reserved_quantity AS reservedQuantity, unit, sku, barcode,
            hsn_code AS hsnCode, gst_rate_bps AS gstRateBps, cess_rate_bps AS cessRateBps,
            image_url AS imageUrl, product_image_key AS productImageKey,
            tracks_expiry AS tracksExpiry, is_active AS isActive
     FROM products
     WHERE company_id = ? AND id = ?`
  ).bind(user.company_id, id).first() as any;

  if (!product) {
    return c.json({ error: `Product not found: ${id}` }, 404);
  }

  const { results: batches } = await c.env.DB.prepare(
    `SELECT id, batch_no AS batchNo, mfg_date AS mfgDate, expiry_date AS expiryDate,
            rack_bin AS rackBin, received_quantity AS receivedQuantity,
            remaining_quantity AS remainingQuantity, damaged_quantity AS damagedQuantity,
            status
     FROM product_batches
     WHERE company_id = ? AND product_id = ? AND status = 'ACTIVE'
     ORDER BY expiry_date ASC NULLS LAST`
  ).bind(user.company_id, product.id).all();

  const { results: units } = await c.env.DB.prepare(
    `SELECT id, unit_name AS unitName, multiplier_to_base AS multiplierToBase,
            is_base_unit AS isBaseUnit, allow_loose_sale AS allowLooseSale,
            can_buy AS canBuy, can_sell AS canSell,
            price_paise AS pricePaise, mrp_paise AS mrpPaise
     FROM product_units
     WHERE organization_id = ? AND product_id = ?
     ORDER BY multiplier_to_base ASC`
  ).bind(user.company_id, product.id).all();

  return c.json({
    ...product,
    gstRate: product.gstRateBps === null || product.gstRateBps === undefined ? null : product.gstRateBps / 100,
    cessRate: (product.cessRateBps ?? 0) / 100,
    isActive: Boolean(product.isActive),
    batches: batches || [],
    units: units || [],
  });
});

app.get('/products/:id/units', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'catalog:read')) {
    return c.json({ error: 'Permission denied: catalog:read required' }, 403);
  }
  const id = c.req.param('id');
  const { results } = await c.env.DB.prepare(
    `SELECT id, unit_name AS unitName, multiplier_to_base AS multiplierToBase,
            is_base_unit AS isBaseUnit, allow_loose_sale AS allowLooseSale,
            can_buy AS canBuy, can_sell AS canSell,
            price_paise AS pricePaise, mrp_paise AS mrpPaise
     FROM product_units
     WHERE organization_id = ? AND product_id = ?
     ORDER BY multiplier_to_base ASC`
  ).bind(user.company_id, id).all();
  return c.json({ productId: id, units: results || [] });
});

app.post('/products/:id/units', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['OWNER', 'ADMIN'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied: owner or admin role required' }, 403);
  }
  const productId = c.req.param('id');
  const body = await c.req.json();
  const unitName = String(body.unitName ?? body.unit_name ?? '').trim().toLowerCase();
  const multiplierToBase = Math.floor(Number(body.multiplierToBase ?? body.multiplier_to_base ?? 0));
  const pricePaise = Math.floor(Number(body.pricePaise ?? body.price_paise ?? 0));
  const mrpPaise = body.mrpPaise ?? body.mrp_paise ?? null;
  const isBaseUnit = (body.isBaseUnit ?? body.is_base_unit) ? 1 : 0;
  const allowLooseSale = (body.allowLooseSale ?? body.allow_loose_sale ?? true) ? 1 : 0;

  if (!unitName || multiplierToBase <= 0 || pricePaise <= 0) {
    return c.json({ error: 'unitName, positive integer multiplierToBase, and positive pricePaise are required' }, 400);
  }
  const exists = await c.env.DB.prepare('SELECT id FROM products WHERE id = ? AND company_id = ?')
    .bind(productId, user.company_id).first();
  if (!exists) return c.json({ error: 'Product not found' }, 404);

  const unitId = `unit_${crypto.randomUUID().slice(0, 10)}`;
  const now = Date.now();
  await c.env.DB.prepare(
    `INSERT INTO product_units (id, organization_id, product_id, unit_name, multiplier_to_base, is_base_unit, allow_loose_sale, can_buy, can_sell, price_paise, mrp_paise, created_at)
     VALUES (?, ?, ?, ?, ?, ?, ?, 1, 1, ?, ?, ?)
     ON CONFLICT(organization_id, product_id, unit_name) DO UPDATE SET
       multiplier_to_base = excluded.multiplier_to_base,
       is_base_unit = excluded.is_base_unit,
       allow_loose_sale = excluded.allow_loose_sale,
       price_paise = excluded.price_paise,
       mrp_paise = excluded.mrp_paise`
  ).bind(unitId, user.company_id, productId, unitName, multiplierToBase, isBaseUnit, allowLooseSale, pricePaise, mrpPaise, now).run();

  return c.json({ success: true, unit: { id: unitId, productId, unitName, multiplierToBase, isBaseUnit: Boolean(isBaseUnit), pricePaise, mrpPaise } });
});

app.post('/products/:id/image', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['WAREHOUSE', 'OWNER', 'ADMIN'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied: warehouse, owner, or admin role required' }, 403);
  }
  const id = c.req.param('id');
  const body = await c.req.json();
  const imageUrl = body.imageUrl || body.image_url;
  const imageKey = body.imageKey || body.image_key || null;

  if (!imageUrl && !imageKey) {
    return c.json({ error: 'imageUrl or imageKey is required' }, 400);
  }

  const existing = await c.env.DB.prepare('SELECT id FROM products WHERE id = ? AND company_id = ?')
    .bind(id, user.company_id).first();
  if (!existing) return c.json({ error: 'Product not found' }, 404);

  const now = Date.now();
  await c.env.DB.batch([
    c.env.DB.prepare(
      'UPDATE products SET image_url = COALESCE(?, image_url), product_image_key = COALESCE(?, product_image_key) WHERE id = ? AND company_id = ?'
    ).bind(imageUrl ?? null, imageKey ?? null, id, user.company_id),
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(crypto.randomUUID(), user.company_id, user.sub, 'PRODUCT_IMAGE_UPDATED', id, JSON.stringify({ imageUrl, imageKey }), now)
  ]);

  return c.json({ success: true, id, imageUrl, imageKey });
});


app.get('/delivery-executives', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['WAREHOUSE', 'OWNER', 'ADMIN'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied: warehouse, owner, or admin role required' }, 403);
  }

  const { results } = await c.env.DB.prepare(
    'SELECT id, full_name AS fullName, username, is_active FROM users WHERE company_id = ? AND role = ? AND is_active = 1'
  )
    .bind(user.company_id, 'DELIVERY_EXECUTIVE')
    .all();

  const formatted = results.map((r: any) => ({
    id: r.id,
    fullName: r.fullName,
    username: r.username,
    isActive: Boolean(r.is_active)
  }));

  return c.json(formatted);
});

// --- ORDER LIFECYCLE ---

app.post('/orders', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'order:create')) {
    return c.json({ error: 'Permission denied: current role cannot submit orders' }, 403);
  }

  const rawBodyText = await c.req.text();
  let body: any;
  try {
    body = JSON.parse(rawBodyText);
  } catch {
    return c.json({ error: 'Invalid JSON body' }, 400);
  }

  const order = body.order;
  const items = body.items || [];
  const idempotencyKey = body.idempotencyKey || body.idempotency_key || (typeof order?.id === 'string' && order.id ? `idemp_${order.id}` : null);

  if (!order || typeof order.id !== 'string' || !order.id || typeof order.retailerId !== 'string' || !Array.isArray(items) || !items.length || items.length > 100) {
    return c.json({ error: 'Invalid order structure or empty items' }, 400);
  }
  if (typeof idempotencyKey !== 'string' || idempotencyKey.length < 6 || idempotencyKey.length > 200) {
    return c.json({ error: 'Stable idempotencyKey required' }, 400);
  }
  if (items.some((item: any) => !item || typeof item.productId !== 'string') || new Set(items.map((item: any) => item.productId)).size !== items.length) {
    return c.json({ error: 'Each product must appear once in an order' }, 400);
  }

  // Validate bounded integers
  if (!Number.isInteger(order.totalAmountPaise) || order.totalAmountPaise <= 0 || order.totalAmountPaise > 1000000000) {
    return c.json({ error: 'Invalid total amount: must be positive integer bounded to 1,000,000,000 paise' }, 400);
  }

  const normRole = normalizeRole(user.role);
  if (normRole === 'RETAILER') {
    const authRetId = await resolveRetailerIdForUser(c.env.DB, user.company_id, user.sub);
    if (!authRetId) {
      return c.json({ error: 'Retailer profile not found for authenticated account' }, 403);
    }
    if (order.retailerId && order.retailerId !== authRetId) {
      return c.json({ error: 'Forbidden: cannot create orders on behalf of another retailer' }, 403);
    }
    order.retailerId = authRetId;
  }

  // Validate retailer and tenant isolation
  const retailer = await c.env.DB.prepare('SELECT * FROM retailers WHERE id = ? AND company_id = ?')
    .bind(order.retailerId, user.company_id)
    .first() as any;

  if (!retailer) {
    return c.json({ error: 'Retailer not found in this company' }, 400);
  }

  // Salesperson beat or published planned-route assignment enforcement
  if (normRole === 'SALES') {
    const assigned = await isSalespersonAssignedToRetailer(
      c.env.DB,
      user.company_id,
      user.sub,
      order.retailerId,
      retailer.beat_id
    );

    if (!assigned) {
      return c.json({ error: `Permission denied: salesperson not assigned to retailer beat ${retailer.beat_id || '(none)'} or published route` }, 403);
    }
  }

  // Idempotency check: bound to (company_id, actor_id, operation, request_hash)
  let requestHash = '';
  if (idempotencyKey) {
    requestHash = await sha256Hex(rawBodyText);
    const existingRecord = await c.env.DB.prepare(
      'SELECT company_id, actor_id, operation, request_hash, response_body, response_status FROM idempotency_records WHERE key = ?'
    )
      .bind(idempotencyKey)
      .first() as { company_id: string; actor_id: string; operation: string; request_hash: string; response_body: string; response_status: number } | null;

    if (existingRecord) {
      if (
        existingRecord.company_id !== user.company_id ||
        existingRecord.actor_id !== user.sub ||
        existingRecord.operation !== 'CREATE_ORDER' ||
        existingRecord.request_hash !== requestHash
      ) {
        return c.json({ error: 'Idempotency conflict: key reused with differing actor, operation, or payload' }, 409);
      }
      return c.json(JSON.parse(existingRecord.response_body), existingRecord.response_status as any);
    }
  }

  const override = body.creditOverridePaise ?? 0;
  const overrideReason = body.creditOverrideReason?.trim() || null;
  if (!Number.isSafeInteger(override) || override < 0 || override > 1000000000 || (override > 0 && (!canPerform(user.role, 'retailer:credit_override') || !overrideReason))) {
    return c.json({ error: 'Credit override requires authorized role, bounded amount and reason' }, 403);
  }

  // Evaluate organization credit policy
  const creditEval = await evaluateCreditPolicy({
    db: c.env.DB,
    companyId: user.company_id,
    retailerId: order.retailerId,
    newOrderAmountPaise: order.totalAmountPaise,
    overridePaise: override,
    overrideReason,
    userId: user.sub,
    userRole: user.role
  });

  if (!creditEval.allowed) {
    return c.json({ error: creditEval.error || 'Order blocked under organization credit policy' }, 400);
  }

  // Fetch active company promotions to calculate free items on server
  const { results: promoRules } = await c.env.DB.prepare(
    'SELECT product_id, min_quantity, free_quantity FROM promotions WHERE company_id = ? AND is_active = 1'
  )
    .bind(user.company_id)
    .all();

  const promoMap = new Map<string, { minQty: number; freeQty: number }>();
  (promoRules as any[]).forEach(r => {
    promoMap.set(r.product_id, { minQty: r.min_quantity, freeQty: r.free_quantity });
  });

  // Validate items, bounded quantities, prices, and compute promotional free units
  let computedTotalPaise = 0;
  const processedItems: Array<{ id: string; productId: string; quantity: number; freeQuantity: number; pricePaiseAtTime: number }> = [];

  for (const item of items) {
    const quantity = item.quantity;
    if (!Number.isInteger(quantity) || quantity <= 0 || quantity > 100000) {
      return c.json({ error: `Invalid item quantity ${quantity} for product ${item.productId}` }, 400);
    }

    const product = await c.env.DB.prepare('SELECT * FROM products WHERE id = ? AND company_id = ?')
      .bind(item.productId, user.company_id)
      .first() as any;

    if (!product) {
      return c.json({ error: `Product ${item.productId} not found in this company` }, 400);
    }

    if (!Number.isInteger(item.pricePaiseAtTime) || item.pricePaiseAtTime < 0 || item.pricePaiseAtTime > 1000000000) {
      return c.json({ error: `Invalid item price for product ${product.name}` }, 400);
    }

    if (item.pricePaiseAtTime !== product.price_paise) {
      return c.json({
        error: `Price mismatch for product ${product.name}. Expected: ${product.price_paise}, Provided: ${item.pricePaiseAtTime}`
      }, 400);
    }

    // Calculate free units strictly via server promotion rules
    let calculatedFreeQuantity = 0;
    const rule = promoMap.get(item.productId);
    if (rule && rule.minQty > 0 && quantity >= rule.minQty) {
      calculatedFreeQuantity = Math.floor(quantity / rule.minQty) * rule.freeQty;
    }

    computedTotalPaise += (quantity * product.price_paise);
    processedItems.push({
      id: item.id || crypto.randomUUID(),
      productId: item.productId,
      quantity,
      freeQuantity: calculatedFreeQuantity,
      pricePaiseAtTime: item.pricePaiseAtTime
    });
  }

  if (computedTotalPaise !== order.totalAmountPaise) {
    return c.json({
      error: `Order total calculation mismatch. Computed: ${computedTotalPaise}, Provided: ${order.totalAmountPaise}`
    }, 400);
  }

  try {
    const now = Date.now();
    const statements = [
      c.env.DB.prepare(
        'INSERT INTO orders (id, company_id, retailer_id, employee_id, status, total_amount_paise, created_at, updated_at, idempotency_key, credit_override_paise, credit_override_reason, credit_override_by) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)'
      ).bind(order.id, user.company_id, order.retailerId, user.sub, 'SUBMITTED', order.totalAmountPaise, now, now, idempotencyKey || null, override, overrideReason, override > 0 ? user.sub : null),
      c.env.DB.prepare(
        'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
      ).bind(crypto.randomUUID(), user.company_id, user.sub, 'ORDER_SUBMITTED', order.id, `Total: ${order.totalAmountPaise} paise; credit override: ${override}; reason: ${overrideReason || "none"}`, now)
    ];

    processedItems.forEach(item => {
      statements.push(
        c.env.DB.prepare(
          'INSERT INTO order_items (id, order_id, product_id, quantity, free_quantity, price_paise_at_time, is_picked) VALUES (?, ?, ?, ?, ?, ?, 0)'
        ).bind(item.id, order.id, item.productId, item.quantity, item.freeQuantity, item.pricePaiseAtTime)
      );
    });

    if (idempotencyKey) {
      const respJson = JSON.stringify({ success: true, orderId: order.id });
      statements.push(
        c.env.DB.prepare(
          'INSERT INTO idempotency_records (key, company_id, actor_id, operation, request_hash, response_body, response_status, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)'
        ).bind(idempotencyKey, user.company_id, user.sub, 'CREATE_ORDER', requestHash, respJson, 200, now)
      );
    }

    try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
    return c.json({ success: true, orderId: order.id });
  } catch (e: any) {
    console.error(JSON.stringify({ event: 'order_creation_rejected', error: e?.message || String(e) }));
    const existing = await c.env.DB.prepare('SELECT * FROM idempotency_records WHERE key = ?')
      .bind(idempotencyKey).first<any>();
    if (existing) {
      if (existing.company_id !== user.company_id || existing.actor_id !== user.sub || existing.operation !== 'CREATE_ORDER' || existing.request_hash !== requestHash) {
        return c.json({ error: 'Idempotency conflict: key reused with differing actor, operation, or payload' }, 409);
      }
      return c.json(JSON.parse(existing.response_body), existing.response_status);
    }
    return c.json({ error: 'Order conflicts with current stock, credit, or identifiers. Refresh and review.' }, 409);
  }
});

app.get('/orders', authMiddleware, async (c) => {
  const user = c.get('user');
  const normRole = normalizeRole(user.role);
  let query = 'SELECT id, retailer_id AS retailerId, employee_id AS employeeId, status, total_amount_paise AS totalAmountPaise, delivered_amount_paise AS deliveredAmountPaise, delivery_failure_reason AS deliveryFailureReason, delivery_notes AS deliveryNotes, rescheduled_date AS rescheduledDate, created_at AS createdAt, updated_at AS updatedAt, delivery_employee_id AS deliveryEmployeeId, rejection_reason AS rejectionReason, payment_method AS paymentMethod FROM orders WHERE company_id = ?';
  const params: any[] = [user.company_id];

  if (normRole === 'SALES') {
    query += ' AND employee_id = ?';
    params.push(user.sub);
  } else if (normRole === 'DELIVERY') {
    query += ' AND delivery_employee_id = ? AND status IN (?, ?, ?, ?)';
    params.push(user.sub, 'OUT_FOR_DELIVERY', 'DELIVERED', 'PARTIALLY_DELIVERED', 'DELIVERY_FAILED');
  } else if (normRole === 'WAREHOUSE') {
    query += ' AND status IN (?, ?, ?, ?)';
    params.push('APPROVED', 'PICKING', 'PACKED', 'OUT_FOR_DELIVERY');
  } else if (normRole === 'RETAILER') {
    const retailerId = await resolveRetailerIdForUser(c.env.DB, user.company_id, user.sub);
    if (!retailerId) {
      return c.json([]);
    }
    query += ' AND retailer_id = ?';
    params.push(retailerId);
  } else if (['OWNER', 'ADMIN', 'SALES_MANAGER', 'ACCOUNTANT'].includes(normRole)) {
    // Management roles see all company orders
  } else {
    return c.json({ error: 'Permission denied: unauthorized role' }, 403);
  }

  query += ' ORDER BY created_at DESC';
  const { results } = await c.env.DB.prepare(query).bind(...params).all();
  return c.json(results);
});

// Bulk order-item fetch — replaces N individual /orders/:id calls at startup.
// Accepts a JSON body: { "orderIds": ["id1", "id2", ...] } (max 50).
// Returns { items: [ { orderId, productId, ... }, ... ] }
app.post('/orders/items-bulk', authMiddleware, async (c) => {
  const user = c.get('user');
  const body = await c.req.json().catch(() => ({}));
  const ids: string[] = Array.isArray(body?.orderIds) ? body.orderIds : [];

  if (ids.length === 0) return c.json({ items: [] });
  if (ids.length > 50) return c.json({ error: 'Maximum 50 order IDs per bulk request' }, 400);
  if (ids.some((id: any) => typeof id !== 'string' || id.length > 100)) {
    return c.json({ error: 'Invalid order ID in list' }, 400);
  }

  // Verify all requested orders belong to this company (role-scoped)
  const placeholders = ids.map(() => '?').join(', ');
  let ownershipQuery = `SELECT id FROM orders WHERE company_id = ? AND id IN (${placeholders})`;
  const ownershipParams: any[] = [user.company_id, ...ids];

  const normRole = normalizeRole(user.role);
  if (normRole === 'SALES') {
    ownershipQuery += ' AND employee_id = ?';
    ownershipParams.push(user.sub);
  } else if (normRole === 'DELIVERY') {
    ownershipQuery += ' AND delivery_employee_id = ? AND status IN (?, ?, ?, ?)';
    ownershipParams.push(user.sub, 'OUT_FOR_DELIVERY', 'DELIVERED', 'PARTIALLY_DELIVERED', 'DELIVERY_FAILED');
  } else if (normRole === 'WAREHOUSE') {
    ownershipQuery += ' AND status IN (?, ?, ?, ?)';
    ownershipParams.push('APPROVED', 'PICKING', 'PACKED', 'OUT_FOR_DELIVERY');
  } else if (normRole === 'RETAILER') {
    const retailerId = await resolveRetailerIdForUser(c.env.DB, user.company_id, user.sub);
    if (!retailerId) {
      return c.json({ items: [] });
    }
    ownershipQuery += ' AND retailer_id = ?';
    ownershipParams.push(retailerId);
  } else if (!['OWNER', 'ADMIN', 'SALES_MANAGER', 'ACCOUNTANT'].includes(normRole)) {
    return c.json({ error: 'Permission denied: unauthorized role' }, 403);
  }

  const { results: ownedOrders } = await c.env.DB.prepare(ownershipQuery).bind(...ownershipParams).all();
  const ownedIds = (ownedOrders as any[]).map(r => r.id);

  if (ownedIds.length === 0) return c.json({ items: [] });

  const itemPlaceholders = ownedIds.map(() => '?').join(', ');
  const { results: items } = await c.env.DB.prepare(
    `SELECT id, order_id AS orderId, product_id AS productId, quantity, free_quantity AS freeQuantity,
            price_paise_at_time AS pricePaiseAtTime, is_picked AS isPicked,
            delivered_quantity AS deliveredQuantity, delivered_free_quantity AS deliveredFreeQuantity,
            undelivered_quantity AS undeliveredQuantity, undelivered_free_quantity AS undeliveredFreeQuantity,
            undelivered_reason AS undeliveredReason
     FROM order_items WHERE order_id IN (${itemPlaceholders})`
  ).bind(...ownedIds).all();

  return c.json({ items: (items as any[]).map(i => ({ ...i, isPicked: Boolean(i.isPicked) })) });
});

app.get('/orders/pending', authMiddleware, async (c) => {
  const user = c.get('user');
  const normRole = normalizeRole(user.role);
  if (!['OWNER', 'ADMIN', 'SALES_MANAGER'].includes(normRole)) {
    return c.json({ error: 'Permission denied: owner, admin, or sales manager role required' }, 403);
  }

  const { results } = await c.env.DB.prepare(
    'SELECT id, retailer_id AS retailerId, employee_id AS employeeId, status, total_amount_paise AS totalAmountPaise, created_at AS createdAt, updated_at AS updatedAt, delivery_employee_id AS deliveryEmployeeId, rejection_reason AS rejectionReason FROM orders WHERE company_id = ? AND status = ? ORDER BY created_at DESC'
  )
    .bind(user.company_id, 'SUBMITTED')
    .all();

  return c.json(results);
});

app.get('/orders/:id', authMiddleware, async (c) => {
  const user = c.get('user');
  const orderId = c.req.param('id');

  const order = await c.env.DB.prepare(
    'SELECT id, retailer_id AS retailerId, employee_id AS employeeId, status, total_amount_paise AS totalAmountPaise, delivered_amount_paise AS deliveredAmountPaise, delivery_failure_reason AS deliveryFailureReason, delivery_notes AS deliveryNotes, rescheduled_date AS rescheduledDate, created_at AS createdAt, updated_at AS updatedAt, delivery_employee_id AS deliveryEmployeeId, rejection_reason AS rejectionReason, payment_method AS paymentMethod, recipient_name AS recipientName FROM orders WHERE id = ? AND company_id = ?'
  )
    .bind(orderId, user.company_id)
    .first() as any;

  if (!order) return c.json({ error: 'Order not found' }, 404);

  const normRole = normalizeRole(user.role);
  // Salesperson role check: can only see their own orders
  if (normRole === 'SALES' && order.employeeId !== user.sub) {
    return c.json({ error: 'Permission denied' }, 403);
  }

  // Delivery executive role check: can only view orders assigned to them and in delivery status
  if (normRole === 'DELIVERY') {
    if (order.deliveryEmployeeId !== user.sub) {
      return c.json({ error: 'Permission denied: order not assigned to you' }, 403);
    }
    if (!['OUT_FOR_DELIVERY', 'DELIVERED', 'PARTIALLY_DELIVERED', 'DELIVERY_FAILED'].includes(order.status)) {
      return c.json({ error: 'Permission denied: order not yet dispatched for delivery' }, 403);
    }
  }

  // Warehouse manager role check: cannot view unapproved submitted orders
  if (normRole === 'WAREHOUSE' && !['APPROVED', 'PICKING', 'PACKED', 'OUT_FOR_DELIVERY'].includes(order.status)) {
    return c.json({ error: 'Permission denied: order not ready for warehouse fulfillment' }, 403);
  }

  // Retailer role check: can only view their own orders
  if (normRole === 'RETAILER') {
    const retailerId = await resolveRetailerIdForUser(c.env.DB, user.company_id, user.sub);
    if (!retailerId || order.retailerId !== retailerId) {
      return c.json({ error: 'Order not found' }, 404);
    }
  }

  // Fail-closed for unknown roles
  if (!['OWNER', 'ADMIN', 'SALES_MANAGER', 'ACCOUNTANT', 'WAREHOUSE', 'SALES', 'DELIVERY', 'RETAILER'].includes(normRole)) {
    return c.json({ error: 'Permission denied: unauthorized role' }, 403);
  }

  const { results: rawItems } = await c.env.DB.prepare(
    'SELECT id, order_id AS orderId, product_id AS productId, quantity, free_quantity AS freeQuantity, price_paise_at_time AS pricePaiseAtTime, is_picked AS isPicked, delivered_quantity AS deliveredQuantity, delivered_free_quantity AS deliveredFreeQuantity, undelivered_quantity AS undeliveredQuantity, undelivered_free_quantity AS undeliveredFreeQuantity, undelivered_reason AS undeliveredReason FROM order_items WHERE order_id = ?'
  )
    .bind(orderId)
    .all();

  const items = rawItems.map((item: any) => ({
    ...item,
    isPicked: Boolean(item.isPicked)
  }));

  return c.json({ order, items });
});

app.post('/orders/:id/approve', authMiddleware, async (c) => {
  const user = c.get('user');
  const permCheck = await canPerformWithTenantPolicy(c.env.DB, user.company_id, user.role, 'order:approve');
  if (!permCheck.allowed) {
    return c.json({ error: permCheck.reason || 'Permission denied: owner or admin role required to approve orders' }, 403);
  }

  const orderId = c.req.param('id');
  const order = await c.env.DB.prepare('SELECT * FROM orders WHERE id = ? AND company_id = ?')
    .bind(orderId, user.company_id)
    .first() as any;

  if (!order) return c.json({ error: 'Order not found' }, 404);

  if (order.is_van_sale === 1) {
    return c.json({ error: 'Cannot approve van sales order via standard warehouse approval queue. Van sales orders must be settled from vehicle allocated stock.' }, 400);
  }

  if (order.status === 'APPROVED') {
    return c.json({ success: true, idempotent: true });
  }

  if (order.status !== 'SUBMITTED') {
    return c.json({ error: `Cannot approve order with status ${order.status}` }, 400);
  }

  // Credit policy validation prior to order approval and inventory reservation
  const creditEval = await evaluateCreditPolicy({
    db: c.env.DB,
    companyId: user.company_id,
    retailerId: order.retailer_id,
    newOrderAmountPaise: order.total_amount_paise,
    overridePaise: order.credit_override_paise || 0,
    overrideReason: order.credit_override_reason || undefined,
    userId: user.sub,
    userRole: user.role
  });

  if (!creditEval.allowed) {
    return c.json({ error: creditEval.error || 'Cannot approve order: retailer breaches credit policy' }, 400);
  }

  const { results: items } = await c.env.DB.prepare('SELECT * FROM order_items WHERE order_id = ?')
    .bind(orderId)
    .all();

  // Stock check: available = stock_quantity - reserved_quantity
  const requiredMap = new Map<string, number>();
  for (const item of items as any[]) {
    const req = (item.quantity || 0) + (item.free_quantity || 0);
    requiredMap.set(item.product_id, (requiredMap.get(item.product_id) || 0) + req);
  }

  for (const [productId, required] of requiredMap.entries()) {
    const product = await c.env.DB.prepare('SELECT name, stock_quantity, reserved_quantity, is_active FROM products WHERE id = ? AND company_id = ?')
      .bind(productId, user.company_id)
      .first() as any;

    if (!product) {
      return c.json({ error: `Product ${productId} not found` }, 400);
    }
    if (product.is_active === 0) {
      return c.json({ error: `Cannot approve order containing deactivated product: ${product.name}` }, 400);
    }

    const available = product.stock_quantity - product.reserved_quantity;
    if (available < required) {
      return c.json({
        error: `Insufficient stock for product ${product.name}. Available: ${available}, Required: ${required}`
      }, 400);
    }
  }

  const now = Date.now();
  const statements = [
    // 1. Guarded atomic transition (Trigger aborts entire batch if OLD.status != 'SUBMITTED')
    c.env.DB.prepare('UPDATE orders SET status = ?, updated_at = ? WHERE id = ?')
      .bind('APPROVED', now, orderId),
    // 2. Audit log
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(crypto.randomUUID(), user.company_id, user.sub, 'ORDER_APPROVED', orderId, 'Stock reserved', now)
  ];

  // Failure-injection testing support (only enabled in local development test environment)
  if (isFailureInjectionAllowed(c) && c.req.header('X-Test-Fail-Inventory') === 'true') {
    statements.push(
      c.env.DB.prepare('UPDATE products SET reserved_quantity = 999999999 WHERE id = ? AND company_id = ?')
        .bind(items[0]?.product_id || 'P1', user.company_id)
    );
  } else {
    for (const [productId, required] of requiredMap.entries()) {
      statements.push(
        c.env.DB.prepare('UPDATE products SET reserved_quantity = reserved_quantity + ? WHERE id = ? AND company_id = ? AND (stock_quantity - reserved_quantity) >= ?')
          .bind(required, productId, user.company_id, required)
      );
    }
  }

  try {
    try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
    return c.json({ success: true });
  } catch (e: any) {
    const current = await c.env.DB.prepare('SELECT status FROM orders WHERE id = ?')
      .bind(orderId)
      .first() as any;
    if (current && current.status === 'APPROVED') {
      return c.json({ success: true, idempotent: true });
    }
    return c.json({ error: e.message || 'Approval failed' }, 400);
  }
});

app.post('/orders/:id/reject', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'order:reject')) {
    return c.json({ error: 'Permission denied: owner or admin role required to reject orders' }, 403);
  }

  const orderId = c.req.param('id');
  const body = await c.req.json();
  const reason = body?.reason;
  if (!reason || !reason.trim()) {
    return c.json({ error: 'Rejection reason is required' }, 400);
  }

  const order = await c.env.DB.prepare('SELECT * FROM orders WHERE id = ? AND company_id = ?')
    .bind(orderId, user.company_id)
    .first() as any;

  if (!order) return c.json({ error: 'Order not found' }, 404);

  if (order.status === 'REJECTED') {
    return c.json({ success: true, idempotent: true });
  }

  if (order.status !== 'SUBMITTED' && order.status !== 'APPROVED') {
    return c.json({ error: `Cannot reject order with status ${order.status}` }, 400);
  }

  const now = Date.now();
  const wasApproved = order.status === 'APPROVED';

  const statements = [
    // Guarded atomic transition (Trigger aborts if OLD.status not in ('SUBMITTED', 'APPROVED'))
    c.env.DB.prepare('UPDATE orders SET status = ?, rejection_reason = ?, updated_at = ? WHERE id = ?')
      .bind('REJECTED', reason, now, orderId),
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(crypto.randomUUID(), user.company_id, user.sub, 'ORDER_REJECTED', orderId, `Reason: ${reason}`, now)
  ];

  try {
    try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
    return c.json({ success: true });
  } catch (e: any) {
    const current = await c.env.DB.prepare('SELECT status FROM orders WHERE id = ?')
      .bind(orderId)
      .first() as any;
    if (current && current.status === 'REJECTED') {
      return c.json({ success: true, idempotent: true });
    }
    return c.json({ error: e.message || 'Rejection failed' }, 400);
  }
});

app.post('/orders/:id/start-picking', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['WAREHOUSE', 'OWNER'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied: warehouse role required' }, 403);
  }

  const orderId = c.req.param('id');
  const order = await c.env.DB.prepare('SELECT * FROM orders WHERE id = ? AND company_id = ?')
    .bind(orderId, user.company_id)
    .first() as any;

  if (!order) return c.json({ error: 'Order not found' }, 404);

  // Idempotent if already in PICKING
  if (order.status === 'PICKING') {
    return c.json({ success: true, idempotent: true, status: 'PICKING' });
  }

  if (order.status !== 'APPROVED') {
    return c.json({ error: `Cannot start picking for order with status ${order.status}` }, 400);
  }

  const now = Date.now();
  await c.env.DB.batch([
    c.env.DB.prepare('UPDATE orders SET status = ?, updated_at = ? WHERE id = ? AND status = ?')
      .bind('PICKING', now, orderId, 'APPROVED'),
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(crypto.randomUUID(), user.company_id, user.sub, 'ORDER_PICKING_STARTED', orderId, 'Picking started by warehouse', now)
  ]);

  return c.json({ success: true, status: 'PICKING' });
});

app.post('/orders/:id/pick-item', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['WAREHOUSE', 'OWNER'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied: warehouse role required' }, 403);
  }

  const orderId = c.req.param('id');
  const body = await c.req.json();
  const productId = body.productId || body.product_id;
  const isPicked = body.isPicked !== undefined ? body.isPicked : (body.is_picked !== undefined ? body.is_picked : true);

  if (!productId) {
    return c.json({ error: 'productId is required' }, 400);
  }

  const order = await c.env.DB.prepare('SELECT * FROM orders WHERE id = ? AND company_id = ?')
    .bind(orderId, user.company_id)
    .first() as any;

  if (!order) return c.json({ error: 'Order not found' }, 404);

  if (order.status !== 'APPROVED' && order.status !== 'PICKING') {
    return c.json({ error: `Cannot pick items for order with status ${order.status}` }, 400);
  }

  const statements = [
    c.env.DB.prepare('UPDATE order_items SET is_picked = ? WHERE order_id = ? AND product_id = ?')
      .bind(isPicked ? 1 : 0, orderId, productId)
  ];

  if (order.status === 'APPROVED') {
    statements.push(
      c.env.DB.prepare('UPDATE orders SET status = ?, updated_at = ? WHERE id = ?')
        .bind('PICKING', Date.now(), orderId)
    );
  }

  try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
  return c.json({ success: true });
});

app.post('/orders/:id/pack', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['WAREHOUSE', 'OWNER', 'ADMIN'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied: warehouse, owner, or admin role required' }, 403);
  }

  const orderId = c.req.param('id');
  const order = await c.env.DB.prepare('SELECT * FROM orders WHERE id = ? AND company_id = ?')
    .bind(orderId, user.company_id)
    .first() as any;

  if (!order) return c.json({ error: 'Order not found' }, 404);

  if (order.status === 'PACKED') {
    return c.json({ success: true, idempotent: true });
  }

  if (order.status !== 'PICKING' && order.status !== 'APPROVED') {
    return c.json({ error: `Cannot pack order with status ${order.status}` }, 400);
  }

  // Validate that all items are picked
  const unpicked = await c.env.DB.prepare('SELECT count(*) AS count FROM order_items WHERE order_id = ? AND is_picked = 0')
    .bind(orderId)
    .first() as any;

  if (unpicked && unpicked.count > 0) {
    return c.json({ error: `Cannot pack order: ${unpicked.count} item(s) have not been picked yet` }, 400);
  }

  const now = Date.now();
  const statements = [
    c.env.DB.prepare('UPDATE orders SET status = ?, updated_at = ? WHERE id = ?')
      .bind('PACKED', now, orderId),
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(crypto.randomUUID(), user.company_id, user.sub, 'ORDER_PACKED', orderId, 'All items picked and packed', now)
  ];

  try {
    try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
    return c.json({ success: true });
  } catch (e: any) {
    const current = await c.env.DB.prepare('SELECT status FROM orders WHERE id = ?')
      .bind(orderId).first() as any;
    if (current && current.status === 'PACKED') {
      return c.json({ success: true, idempotent: true });
    }
    return c.json({ error: e.message || 'Pack failed' }, 400);
  }
});

app.post('/orders/:id/dispatch', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['WAREHOUSE', 'OWNER', 'ADMIN'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied: warehouse, owner, or admin role required' }, 403);
  }

  const orderId = c.req.param('id');
  const body = await c.req.json();
  const deliveryEmployeeId = body.deliveryEmployeeId || body.delivery_employee_id;

  if (!deliveryEmployeeId) {
    return c.json({ error: 'Assigned delivery employee ID is required for dispatch' }, 400);
  }

  const order = await c.env.DB.prepare('SELECT * FROM orders WHERE id = ? AND company_id = ?')
    .bind(orderId, user.company_id)
    .first() as any;

  if (!order) return c.json({ error: 'Order not found' }, 404);

  if (order.status === 'OUT_FOR_DELIVERY') {
    return c.json({ success: true, idempotent: true });
  }

  if (order.status !== 'PACKED') {
    return c.json({ error: `Order must be PACKED before dispatch. Current status: ${order.status}` }, 400);
  }

  // Validate delivery employee belongs to this company and has delivery role
  const deliveryEmployee = await c.env.DB.prepare("SELECT * FROM users WHERE id = ? AND company_id = ? AND role IN ('DELIVERY', 'DELIVERY_EXECUTIVE') AND is_active = 1")
    .bind(deliveryEmployeeId, user.company_id)
    .first() as any;

  if (!deliveryEmployee) {
    return c.json({ error: 'Designated delivery executive is invalid, inactive, or not in company' }, 400);
  }

  const { results: items } = await c.env.DB.prepare('SELECT * FROM order_items WHERE order_id = ?')
    .bind(orderId)
    .all();

  const now = Date.now();
  const statements = [
    // 1. Guarded atomic transition (Trigger aborts if OLD.status != 'PACKED')
    c.env.DB.prepare('UPDATE orders SET status = ?, delivery_employee_id = ?, updated_at = ? WHERE id = ?')
      .bind('OUT_FOR_DELIVERY', deliveryEmployeeId, now, orderId),
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(crypto.randomUUID(), user.company_id, user.sub, 'ORDER_DISPATCHED', orderId, `Assigned to: ${deliveryEmployee.full_name}`, now)
  ];

  for (const item of items as any[]) {
    const totalDeduct = (item.quantity || 0) + (item.free_quantity || 0);
    statements.push(
      c.env.DB.prepare(
        'UPDATE products SET stock_quantity = stock_quantity - ?, reserved_quantity = max(0, reserved_quantity - ?) WHERE id = ? AND company_id = ?'
      ).bind(totalDeduct, totalDeduct, item.product_id, user.company_id)
    );
  }

  try {
    try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
    return c.json({ success: true, otpGenerated: false });
  } catch (e: any) {
    const current = await c.env.DB.prepare('SELECT status FROM orders WHERE id = ?')
      .bind(orderId).first() as any;
    if (current && current.status === 'OUT_FOR_DELIVERY') {
      return c.json({ success: true, idempotent: true });
    }
    return c.json({ error: e.message || 'Dispatch failed' }, 400);
  }
});

app.post('/orders/:id/request-otp', authMiddleware, requestOtp);

app.post('/orders/:id/deliver', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['DELIVERY', 'OWNER'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied: delivery role required' }, 403);
  }

  const orderId = c.req.param('id');
  const body = await c.req.json();
  const paymentMethod = body.paymentMethod || body.payment_method || 'CASH';
  const recipientName = (body.recipientName || body.recipient_name || '').trim();
  const otp = (body.otp || '').trim();
  const proofPhotoUrl = body.proofPhotoUrl || body.proof_photo_url || null;
  const signatureUrl = body.signatureUrl || body.signature_url || null;
  const itemInputs = body.items || null;

  // Allowed payment methods restricted to CASH and CREDIT in this milestone
  const ALLOWED_PAYMENT_METHODS = ['CASH', 'CREDIT'];
  if (!ALLOWED_PAYMENT_METHODS.includes(paymentMethod)) {
    return c.json({
      error: `Invalid payment method '${paymentMethod}'. Only CASH and CREDIT are supported for delivery fulfillment in this milestone.`
    }, 400);
  }

  const order = await c.env.DB.prepare('SELECT * FROM orders WHERE id = ? AND company_id = ?')
    .bind(orderId, user.company_id)
    .first() as any;

  if (!order) return c.json({ error: 'Order not found' }, 404);

  // Delivery employee authorization check: only assigned driver or Owner can complete delivery
  if (normalizeRole(user.role) === 'DELIVERY' && order.delivery_employee_id !== user.sub) {
    return c.json({ error: 'Unauthorized: you are not the assigned delivery executive for this order' }, 403);
  }

  if (order.status === 'DELIVERED' || order.status === 'PARTIALLY_DELIVERED') {
    return c.json({ success: true, idempotent: true, status: order.status });
  }

  if (order.status !== 'OUT_FOR_DELIVERY') {
    return c.json({ error: `Cannot complete delivery for order with status ${order.status}` }, 400);
  }

  // Check if server-backed OTP record exists for this order
  const otpRecord = await c.env.DB.prepare('SELECT * FROM delivery_otps WHERE order_id = ? AND company_id = ?')
    .bind(orderId, user.company_id)
    .first() as any;

  const now = Date.now();
  const isTestBypass = isFailureInjectionAllowed(c) && c.req.header('X-Test-Bypass-Delivery-Otp') === 'true';

  let verifiedRecipient = recipientName;
  if (!isTestBypass) {
    if (!recipientName) {
      return c.json({ error: 'Recipient name is required to confirm delivery' }, 400);
    }
    if (!otp || !/^\d{6}$/.test(otp)) {
      return c.json({ error: 'A valid 6-digit delivery OTP is required' }, 400);
    }
    if (!otpRecord) {
      return c.json({ error: 'No active delivery OTP found for this order. Request an OTP first.' }, 400);
    }
    if (!['SENT', ...(((c.env.ENVIRONMENT === 'development' || c.env.ENVIRONMENT === 'staging') && c.env.SMS_MODE === 'simulated') ? ['SIMULATED'] : [])].includes(otpRecord.send_status)) {
      return c.json({ error: 'Recipient messaging has not been acknowledged' }, 400);
    }
    if (otpRecord.is_used === 1) {
      return c.json({ error: 'Delivery OTP has already been used' }, 400);
    }
    if (now > otpRecord.expires_at) {
      return c.json({ error: 'Delivery OTP has expired. Please request a new OTP.' }, 400);
    }
    if (otpRecord.attempt_count >= otpRecord.max_attempts) {
      return c.json({ error: 'Maximum OTP verification attempts exceeded. Please request a new OTP.' }, 400);
    }
    if (otpRecord.otp_code !== otp) {
      await c.env.DB.prepare('UPDATE delivery_otps SET attempt_count = attempt_count + 1 WHERE order_id = ?')
        .bind(orderId)
        .run();
      const remaining = otpRecord.max_attempts - otpRecord.attempt_count - 1;
      return c.json({ error: `Invalid delivery OTP. ${remaining} attempt(s) remaining.` }, 400);
    }
    verifiedRecipient = recipientName;
  } else {
    verifiedRecipient = recipientName || 'Authorized Receiver (Test)';
  }

  // Fetch actual order items
  const { results: rawOrderItems } = await c.env.DB.prepare(
    'SELECT * FROM order_items WHERE order_id = ?'
  ).bind(orderId).all();

  const VALID_REASONS = ['SHOP_CLOSED', 'REFUSED', 'DAMAGED', 'SHORTAGE', 'OTHER'];
  let isPartial = false;
  let deliveredAmountPaise = 0;
  const processedItems: Array<{
    id: string;
    productId: string;
    deliveredQuantity: number;
    deliveredFreeQuantity: number;
    undeliveredQuantity: number;
    undeliveredFreeQuantity: number;
    undeliveredReason: string | null;
  }> = [];

  if (Array.isArray(itemInputs) && itemInputs.length > 0) {
    const inputMap = new Map<string, any>();
    for (const inp of itemInputs) {
      inputMap.set(inp.productId || inp.product_id, inp);
    }

    let totalDeliveredUnits = 0;

    for (const rawItem of rawOrderItems as any[]) {
      const inp = inputMap.get(rawItem.product_id);
      if (!inp) {
        return c.json({ error: `Missing item breakdown for product ${rawItem.product_id}` }, 400);
      }

      const delQty = Number(inp.deliveredQuantity ?? inp.delivered_quantity ?? rawItem.quantity);
      const delFreeQty = Number(inp.deliveredFreeQuantity ?? inp.delivered_free_quantity ?? rawItem.free_quantity);
      const undelQty = Number(inp.undeliveredQuantity ?? inp.undelivered_quantity ?? 0);
      const undelFreeQty = Number(inp.undeliveredFreeQuantity ?? inp.undelivered_free_quantity ?? 0);
      const reason = (inp.undeliveredReason || inp.undelivered_reason || '').trim();

      if (delQty < 0 || delFreeQty < 0 || undelQty < 0 || undelFreeQty < 0) {
        return c.json({ error: `Negative quantities are not allowed for product ${rawItem.product_id}` }, 400);
      }

      if (delQty + undelQty !== rawItem.quantity) {
        return c.json({ error: `Delivered + undelivered quantity must equal ordered quantity (${rawItem.quantity}) for product ${rawItem.product_id}` }, 400);
      }

      if (delFreeQty + undelFreeQty !== rawItem.free_quantity) {
        return c.json({ error: `Delivered + undelivered free quantity must equal ordered free quantity (${rawItem.free_quantity}) for product ${rawItem.product_id}` }, 400);
      }

      if (undelQty > 0 || undelFreeQty > 0) {
        isPartial = true;
        if (!reason || !VALID_REASONS.includes(reason)) {
          return c.json({ error: `A valid undelivered reason (SHOP_CLOSED, REFUSED, DAMAGED, SHORTAGE, OTHER) is required for product ${rawItem.product_id}` }, 400);
        }
      }

      totalDeliveredUnits += (delQty + delFreeQty);
      deliveredAmountPaise += (delQty * rawItem.price_paise_at_time);

      processedItems.push({
        id: rawItem.id,
        productId: rawItem.product_id,
        deliveredQuantity: delQty,
        deliveredFreeQuantity: delFreeQty,
        undeliveredQuantity: undelQty,
        undeliveredFreeQuantity: undelFreeQty,
        undeliveredReason: (undelQty > 0 || undelFreeQty > 0) ? reason : null
      });
    }

    if (totalDeliveredUnits === 0) {
      return c.json({ error: 'No items were delivered. If delivery failed entirely, please record a failed delivery.' }, 400);
    }
  } else {
    // Full delivery default
    deliveredAmountPaise = order.total_amount_paise;
    for (const rawItem of rawOrderItems as any[]) {
      processedItems.push({
        id: rawItem.id,
        productId: rawItem.product_id,
        deliveredQuantity: rawItem.quantity,
        deliveredFreeQuantity: rawItem.free_quantity,
        undeliveredQuantity: 0,
        undeliveredFreeQuantity: 0,
        undeliveredReason: null
      });
    }
  }

  const finalStatus = isPartial ? 'PARTIALLY_DELIVERED' : 'DELIVERED';
  const invoiceId = `inv_${crypto.randomUUID()}`;
  const ledgerId = `led_${crypto.randomUUID()}`;

  const statements = [
    // 1. Guarded atomic transition
    c.env.DB.prepare(
      'UPDATE orders SET status = ?, payment_method = ?, recipient_name = ?, proof_photo_url = ?, signature_url = ?, delivered_amount_paise = ?, updated_at = ? WHERE id = ?'
    ).bind(finalStatus, paymentMethod, verifiedRecipient, proofPhotoUrl, signatureUrl, deliveredAmountPaise, now, orderId),

    // 2. Audit log
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(
      crypto.randomUUID(),
      user.company_id,
      user.sub,
      finalStatus === 'PARTIALLY_DELIVERED' ? 'ORDER_PARTIALLY_DELIVERED' : 'ORDER_DELIVERED',
      orderId,
      `Status: ${finalStatus}, Payment: ${paymentMethod}, Delivered: ${deliveredAmountPaise}, Recipient: ${verifiedRecipient}`,
      now
    )
  ];

  // Mark OTP as used if record exists
  if (otpRecord) {
    statements.push(
      c.env.DB.prepare('UPDATE delivery_otps SET is_used = 1, recipient_name = ? WHERE order_id = ?')
        .bind(verifiedRecipient, orderId)
    );
  }

  // Clear any existing undelivered_goods records for this order (e.g. from previous attempt)
  statements.push(
    c.env.DB.prepare("DELETE FROM undelivered_goods WHERE order_id = ? AND company_id = ? AND status IN ('HELD_BY_DRIVER', 'RESCHEDULED')")
      .bind(orderId, user.company_id)
  );

  // Update order_items & create undelivered goods records if any
  for (const item of processedItems) {
    statements.push(
      c.env.DB.prepare(
        'UPDATE order_items SET delivered_quantity = ?, delivered_free_quantity = ?, undelivered_quantity = ?, undelivered_free_quantity = ?, undelivered_reason = ? WHERE id = ?'
      ).bind(item.deliveredQuantity, item.deliveredFreeQuantity, item.undeliveredQuantity, item.undeliveredFreeQuantity, item.undeliveredReason, item.id)
    );

    if (item.undeliveredQuantity > 0 || item.undeliveredFreeQuantity > 0) {
      statements.push(
        c.env.DB.prepare(
          `INSERT INTO undelivered_goods (
            id, company_id, order_id, driver_id, product_id,
            undelivered_paid_quantity, undelivered_free_quantity,
            reason, status, created_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'HELD_BY_DRIVER', ?)`
        ).bind(
          `undel_${crypto.randomUUID()}`,
          user.company_id,
          orderId,
          order.delivery_employee_id || user.sub,
          item.productId,
          item.undeliveredQuantity,
          item.undeliveredFreeQuantity,
          item.undeliveredReason,
          now
        )
      );
    }
  }

  // 3. Retailer balance update (CREDIT): increment by deliveredAmountPaise only
  if (paymentMethod === 'CREDIT') {
    statements.push(
      c.env.DB.prepare('UPDATE retailers SET outstanding_amount_paise = outstanding_amount_paise + ? WHERE id = ? AND company_id = ?')
        .bind(deliveredAmountPaise, order.retailer_id, user.company_id)
    );
  }

  // 4. Durable Invoice
  if (isFailureInjectionAllowed(c) && c.req.header('X-Test-Fail-Invoice') === 'true') {
    statements.push(c.env.DB.prepare('INSERT INTO invoices (id) VALUES (NULL)'));
  } else {
    statements.push(
      c.env.DB.prepare(
        'INSERT INTO invoices (id, order_id, company_id, retailer_id, total_amount_paise, status, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)'
      ).bind(invoiceId, orderId, user.company_id, order.retailer_id, deliveredAmountPaise, paymentMethod === 'CREDIT' ? 'ISSUED' : 'PAID', now)
    );
  }

  // 5. Durable Payment Ledger entry with atomic balance_after_paise from database row
  statements.push(
    c.env.DB.prepare(
      `INSERT INTO payment_ledger (
        id, order_id, invoice_id, company_id, retailer_id,
        entry_type, amount_paise, balance_after_paise, payment_method, collected_by, created_at
      )
      SELECT ?, ?, ?, ?, ?, ?, ?, outstanding_amount_paise, ?, ?, ?
      FROM retailers WHERE id = ? AND company_id = ?`
    ).bind(
      ledgerId,
      orderId,
      invoiceId,
      user.company_id,
      order.retailer_id,
      paymentMethod === 'CREDIT' ? 'CREDIT_INCREASE' : 'CASH_PAYMENT',
      deliveredAmountPaise,
      paymentMethod,
      user.sub,
      now,
      order.retailer_id,
      user.company_id
    )
  );

  // 6. Durable Retailer Double-Entry Khata entry (if table present)
  try {
    const hasRetailerLedgers = await c.env.DB.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='retailer_ledgers'").first();
    if (hasRetailerLedgers) {
      statements.push(
        c.env.DB.prepare(
          `INSERT INTO retailer_ledgers (
            id, company_id, retailer_id, entry_type, reference_id,
            amount_paise, running_balance_paise, notes, created_by, created_at
          )
          SELECT ?, ?, ?, ?, ?, ?, outstanding_amount_paise, ?, ?, ?
          FROM retailers WHERE id = ? AND company_id = ?`
        ).bind(
          `rl_${crypto.randomUUID()}`,
          user.company_id,
          order.retailer_id,
          paymentMethod === 'CREDIT' ? 'INVOICE_DEBIT' : 'PAYMENT_CREDIT',
          orderId,
          deliveredAmountPaise,
          `Delivery confirmed: ${finalStatus} (${paymentMethod})`,
          user.sub,
          now,
          order.retailer_id,
          user.company_id
        )
      );
    }
  } catch {
    // Table existence fallback
  }

  try {
    try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
    return c.json({ success: true, status: finalStatus, invoiceId, deliveredAmountPaise });
  } catch (e: any) {
    const current = await c.env.DB.prepare('SELECT status FROM orders WHERE id = ?')
      .bind(orderId).first() as any;
    if (current && (current.status === 'DELIVERED' || current.status === 'PARTIALLY_DELIVERED')) {
      return c.json({ success: true, idempotent: true, status: current.status });
    }
    return c.json({ error: e.message || 'Delivery failed' }, 400);
  }
});

app.post('/orders/:id/delivery-failed', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['DELIVERY', 'OWNER'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied: delivery role required' }, 403);
  }

  const orderId = c.req.param('id');
  const body = await c.req.json();
  const reason = (body.reason || '').trim();
  const rescheduledDate = (body.rescheduledDate || body.rescheduled_date || null)?.trim() || null;
  const notes = (body.notes || '').trim() || null;

  const VALID_REASONS = ['SHOP_CLOSED', 'REFUSED', 'DAMAGED', 'SHORTAGE', 'OTHER'];
  if (!reason || !VALID_REASONS.includes(reason)) {
    return c.json({
      error: `Invalid failure reason '${reason}'. Must be one of: ${VALID_REASONS.join(', ')}`
    }, 400);
  }

  const order = await c.env.DB.prepare('SELECT * FROM orders WHERE id = ? AND company_id = ?')
    .bind(orderId, user.company_id)
    .first() as any;

  if (!order) return c.json({ error: 'Order not found' }, 404);

  if (normalizeRole(user.role) === 'DELIVERY' && order.delivery_employee_id !== user.sub) {
    return c.json({ error: 'Unauthorized: you are not the assigned delivery executive for this order' }, 403);
  }

  if (order.status === 'DELIVERY_FAILED') {
    return c.json({ success: true, idempotent: true, status: 'DELIVERY_FAILED' });
  }

  if (order.status !== 'OUT_FOR_DELIVERY') {
    return c.json({ error: `Cannot fail delivery for order with status ${order.status}` }, 400);
  }

  const { results: rawOrderItems } = await c.env.DB.prepare(
    'SELECT * FROM order_items WHERE order_id = ?'
  ).bind(orderId).all();

  const now = Date.now();
  const statements = [
    // 1. Order status update
    c.env.DB.prepare(
      'UPDATE orders SET status = ?, delivery_failure_reason = ?, delivery_notes = ?, rescheduled_date = ?, delivered_amount_paise = 0, updated_at = ? WHERE id = ?'
    ).bind('DELIVERY_FAILED', reason, notes, rescheduledDate, now, orderId),

    // 2. Audit log
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(
      crypto.randomUUID(),
      user.company_id,
      user.sub,
      'ORDER_DELIVERY_FAILED',
      orderId,
      `Reason: ${reason}, Rescheduled: ${rescheduledDate || 'None'}, Notes: ${notes || 'None'}`,
      now
    )
  ];

  // 3. Mark items undelivered and create undelivered_goods records
  for (const rawItem of rawOrderItems as any[]) {
    statements.push(
      c.env.DB.prepare(
        'UPDATE order_items SET delivered_quantity = 0, delivered_free_quantity = 0, undelivered_quantity = ?, undelivered_free_quantity = ?, undelivered_reason = ? WHERE id = ?'
      ).bind(rawItem.quantity, rawItem.free_quantity, reason, rawItem.id)
    );

    statements.push(
      c.env.DB.prepare(
        `INSERT INTO undelivered_goods (
          id, company_id, order_id, driver_id, product_id,
          undelivered_paid_quantity, undelivered_free_quantity,
          reason, status, rescheduled_for, notes, created_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'HELD_BY_DRIVER', ?, ?, ?)`
      ).bind(
        `undel_${crypto.randomUUID()}`,
        user.company_id,
        orderId,
        order.delivery_employee_id || user.sub,
        rawItem.product_id,
        rawItem.quantity,
        rawItem.free_quantity,
        reason,
        rescheduledDate,
        notes,
        now
      )
    );
  }

  try {
    try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
    return c.json({ success: true, status: 'DELIVERY_FAILED', reason, rescheduledDate });
  } catch (e: any) {
    const current = await c.env.DB.prepare('SELECT status FROM orders WHERE id = ?')
      .bind(orderId).first() as any;
    if (current && current.status === 'DELIVERY_FAILED') {
      return c.json({ success: true, idempotent: true, status: 'DELIVERY_FAILED' });
    }
    return c.json({ error: e.message || 'Failed to update delivery failure' }, 400);
  }
});

app.post('/orders/:id/retry-delivery', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['OWNER', 'WAREHOUSE'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied: owner or warehouse manager role required' }, 403);
  }

  const orderId = c.req.param('id');
  const body = await c.req.json();
  const deliveryEmployeeId = (body.deliveryEmployeeId || body.delivery_employee_id || '').trim();
  const rescheduledDate = (body.rescheduledDate || body.rescheduled_date || null)?.trim() || null;
  const notes = (body.notes || '').trim() || null;

  if (!deliveryEmployeeId) {
    return c.json({ error: 'Delivery executive ID is required for retry delivery' }, 400);
  }

  const order = await c.env.DB.prepare('SELECT * FROM orders WHERE id = ? AND company_id = ?')
    .bind(orderId, user.company_id)
    .first() as any;

  if (!order) return c.json({ error: 'Order not found' }, 404);

  if (order.status !== 'DELIVERY_FAILED') {
    return c.json({ error: `Cannot schedule retry for order with status ${order.status}. Order must be in DELIVERY_FAILED status.` }, 400);
  }

  // Validate delivery employee
  const driver = await c.env.DB.prepare('SELECT * FROM users WHERE id = ? AND company_id = ? AND role = ? AND is_active = 1')
    .bind(deliveryEmployeeId, user.company_id, 'DELIVERY_EXECUTIVE')
    .first() as any;

  if (!driver) {
    return c.json({ error: 'Assigned driver is not an active delivery executive' }, 400);
  }

  // Security & inventory integrity: Retry cannot reuse goods already returned to warehouse
  const returnedGoods = await c.env.DB.prepare(
    "SELECT 1 FROM undelivered_goods WHERE order_id = ? AND company_id = ? AND status = 'RETURNED_TO_WAREHOUSE'"
  ).bind(orderId, user.company_id).first();

  if (returnedGoods) {
    return c.json({
      error: 'Cannot retry delivery: Undelivered goods have already been returned to warehouse stock. Order cannot be redispatched from driver custody.'
    }, 409);
  }

  // Revalidate & reserve credit before any subsequent credit delivery
  const retailer = await c.env.DB.prepare('SELECT * FROM retailers WHERE id = ? AND company_id = ?')
    .bind(order.retailer_id, user.company_id)
    .first() as any;

  if (!retailer) return c.json({ error: 'Retailer not found' }, 404);

  const activeReservations = await c.env.DB.prepare(
    'SELECT COALESCE(SUM(amount_paise), 0) AS total_res FROM credit_reservations WHERE retailer_id = ? AND company_id = ? AND order_id != ?'
  ).bind(order.retailer_id, user.company_id, orderId).first() as any;

  const currentExposure = retailer.outstanding_amount_paise + (activeReservations?.total_res || 0);
  const maxAllowedCredit = retailer.credit_limit_paise + (order.credit_override_paise || 0);

  if (currentExposure + order.total_amount_paise > maxAllowedCredit) {
    return c.json({
      error: `Credit limit exceeded for retry delivery: current exposure ${currentExposure} paise + order ${order.total_amount_paise} paise exceeds limit ${maxAllowedCredit} paise.`
    }, 400);
  }

  const now = Date.now();
  const statements = [
    // 1. Order status update: DELIVERY_FAILED -> OUT_FOR_DELIVERY
    c.env.DB.prepare(
      `UPDATE orders
       SET status = 'OUT_FOR_DELIVERY', delivery_employee_id = ?, rescheduled_date = ?,
           delivery_failure_reason = NULL, delivery_notes = ?, updated_at = ?
       WHERE id = ? AND company_id = ?`
    ).bind(deliveryEmployeeId, rescheduledDate, notes, now, orderId, user.company_id),

    // 2. Re-reserve credit exposure
    c.env.DB.prepare(
      `INSERT OR REPLACE INTO credit_reservations (order_id, company_id, retailer_id, amount_paise)
       VALUES (?, ?, ?, ?)`
    ).bind(orderId, user.company_id, order.retailer_id, order.total_amount_paise),

    // 3. Update driver-held stock to assigned driver (transfer or retain custody)
    c.env.DB.prepare(
      `UPDATE undelivered_goods
       SET driver_id = ?, status = 'HELD_BY_DRIVER', rescheduled_for = ?
       WHERE order_id = ? AND company_id = ? AND status IN ('HELD_BY_DRIVER', 'RESCHEDULED')`
    ).bind(deliveryEmployeeId, rescheduledDate, orderId, user.company_id),

    // 4. Audit log
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(
      crypto.randomUUID(),
      user.company_id,
      user.sub,
      'ORDER_RETRY_SCHEDULED',
      orderId,
      `Assigned Driver: ${driver.full_name} (${deliveryEmployeeId}), Rescheduled: ${rescheduledDate || 'Immediate'}`,
      now
    )
  ];

  try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
  return c.json({
    success: true,
    status: 'OUT_FOR_DELIVERY',
    deliveryEmployeeId,
    rescheduledDate,
    message: 'Delivery retry successfully scheduled and assigned'
  });
});

// ============================================================================
// WAREHOUSE & OWNER: UNDELIVERED GOODS & DELIVERY EXCEPTIONS
// ============================================================================

app.get('/warehouse/undelivered-goods', authMiddleware, async (c) => {
  const user = c.get('user');
  const normRole = normalizeRole(user.role);
  if (!['OWNER', 'ADMIN', 'WAREHOUSE', 'DELIVERY'].includes(normRole)) {
    return c.json({ error: 'Permission denied' }, 403);
  }
  const statusFilter = c.req.query('status');
  const driverFilter = c.req.query('driverId');

  let query = `
    SELECT u.id, u.company_id AS companyId, u.order_id AS orderId, u.driver_id AS driverId,
           u.product_id AS productId, u.undelivered_paid_quantity AS undeliveredPaidQuantity,
           u.undelivered_free_quantity AS undeliveredFreeQuantity, u.reason, u.status,
           u.saleable_quantity AS saleableQuantity, u.damaged_quantity AS damagedQuantity,
           u.shortage_quantity AS shortageQuantity, u.acknowledged_by AS acknowledgedBy,
           u.acknowledged_at AS acknowledgedAt, u.rescheduled_for AS rescheduledFor,
           u.notes, u.created_at AS createdAt,
           p.name AS productName, p.unit AS productUnit,
           d.full_name AS driverName,
           r.name AS retailerName, r.address AS retailerAddress
    FROM undelivered_goods u
    JOIN products p ON u.product_id = p.id
    JOIN users d ON u.driver_id = d.id
    JOIN orders o ON u.order_id = o.id
    JOIN retailers r ON o.retailer_id = r.id
    WHERE u.company_id = ?
  `;
  const params: any[] = [user.company_id];

  if (normRole === 'DELIVERY') {
    query += ' AND u.driver_id = ?';
    params.push(user.sub);
  } else if (driverFilter) {
    query += ' AND u.driver_id = ?';
    params.push(driverFilter);
  }

  if (statusFilter) {
    query += ' AND u.status = ?';
    params.push(statusFilter);
  }

  query += ' ORDER BY u.created_at DESC';
  const { results } = await c.env.DB.prepare(query).bind(...params).all();
  return c.json(results);
});

app.post('/warehouse/undelivered-goods/:id/acknowledge', authMiddleware, async (c) => {
  const user = c.get('user');
  const normRole = normalizeRole(user.role);
  if (normRole !== 'WAREHOUSE' && normRole !== 'OWNER') {
    return c.json({ error: 'Permission denied: warehouse manager or owner required' }, 403);
  }

  const id = c.req.param('id');
  const body = await c.req.json();
  const status = body.status || 'RETURNED_TO_WAREHOUSE';
  const saleableQuantity = Number(body.saleableQuantity ?? body.saleable_quantity ?? 0);
  const damagedQuantity = Number(body.damagedQuantity ?? body.damaged_quantity ?? 0);
  const shortageQuantity = Number(body.shortageQuantity ?? body.shortage_quantity ?? 0);
  const notes = (body.notes || '').trim() || null;
  const rescheduledFor = (body.rescheduledFor || body.rescheduled_for || null)?.trim() || null;

  if (!['RETURNED_TO_WAREHOUSE', 'RESCHEDULED'].includes(status)) {
    return c.json({ error: `Invalid status '${status}'. Must be RETURNED_TO_WAREHOUSE or RESCHEDULED.` }, 400);
  }

  if (saleableQuantity < 0 || damagedQuantity < 0 || shortageQuantity < 0) {
    return c.json({ error: 'Quantities cannot be negative.' }, 400);
  }

  const record = await c.env.DB.prepare('SELECT * FROM undelivered_goods WHERE id = ? AND company_id = ?')
    .bind(id, user.company_id)
    .first() as any;

  if (!record) return c.json({ error: 'Undelivered goods record not found' }, 404);

  if (record.status !== 'HELD_BY_DRIVER') {
    return c.json({ error: `Goods record already acknowledged with status ${record.status}` }, 400);
  }

  const totalExpected = record.undelivered_paid_quantity + record.undelivered_free_quantity;
  if (saleableQuantity + damagedQuantity + shortageQuantity !== totalExpected) {
    return c.json({
      error: `Sum of saleable (${saleableQuantity}), damaged (${damagedQuantity}), and shortage (${shortageQuantity}) must equal total undelivered units (${totalExpected}).`
    }, 400);
  }

  const now = Date.now();
  const statements = [
    // 1. Update undelivered_goods
    c.env.DB.prepare(
      `UPDATE undelivered_goods
       SET status = ?, saleable_quantity = ?, damaged_quantity = ?, shortage_quantity = ?,
           acknowledged_by = ?, acknowledged_at = ?, notes = ?, rescheduled_for = ?
       WHERE id = ?`
    ).bind(status, saleableQuantity, damagedQuantity, shortageQuantity, user.sub, now, notes, rescheduledFor, id),

    // 2. Audit log
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(
      crypto.randomUUID(),
      user.company_id,
      user.sub,
      'UNDELIVERED_GOODS_ACKNOWLEDGED',
      id,
      `Status: ${status}, Saleable: ${saleableQuantity}, Damaged: ${damagedQuantity}, Shortage: ${shortageQuantity}`,
      now
    )
  ];

  // 3. Restock saleable inventory in warehouse
  if (saleableQuantity > 0) {
    const currentProd = await c.env.DB.prepare('SELECT stock_quantity FROM products WHERE id = ? AND company_id = ?')
      .bind(record.product_id, user.company_id).first() as any;
    const newStock = (currentProd?.stock_quantity ?? 0) + saleableQuantity;
    statements.push(
      c.env.DB.prepare('UPDATE products SET stock_quantity = ? WHERE id = ? AND company_id = ?')
        .bind(newStock, record.product_id, user.company_id)
    );
    statements.push(
      c.env.DB.prepare(
        `INSERT INTO stock_adjustments (id, company_id, product_id, user_id, change_quantity, reason, stock_after, notes, idempotency_key, created_at)
         VALUES (?, ?, ?, ?, ?, 'RETURN_RESTOCK', ?, ?, ?, ?)`
      ).bind(
        `adj_${crypto.randomUUID()}`,
        user.company_id,
        record.product_id,
        user.sub,
        saleableQuantity,
        newStock,
        `Delivery return restock for order ${record.order_id}`,
        null,
        now
      )
    );
  }

  // 4. Log damaged inventory
  if (damagedQuantity > 0) {
    const currentProd = await c.env.DB.prepare('SELECT stock_quantity FROM products WHERE id = ? AND company_id = ?')
      .bind(record.product_id, user.company_id).first() as any;
    statements.push(
      c.env.DB.prepare(
        `INSERT INTO stock_adjustments (id, company_id, product_id, user_id, change_quantity, reason, stock_after, notes, idempotency_key, created_at)
         VALUES (?, ?, ?, ?, 0, 'DAMAGE', ?, ?, ?, ?)`
      ).bind(
        `adj_${crypto.randomUUID()}`,
        user.company_id,
        record.product_id,
        user.sub,
        currentProd?.stock_quantity ?? 0,
        `Damaged delivery return for order ${record.order_id}`,
        null,
        now
      )
    );
  }

  try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
  return c.json({ success: true, status, saleableQuantity, damagedQuantity, shortageQuantity });
});

app.get('/owner/delivery-exceptions', authMiddleware, async (c) => {
  const user = c.get('user');
  if (normalizeRole(user.role) !== 'OWNER') {
    return c.json({ error: 'Permission denied: owner role required' }, 403);
  }

  const { results } = await c.env.DB.prepare(`
    SELECT o.id, o.retailer_id AS retailerId, o.employee_id AS employeeId,
           o.delivery_employee_id AS deliveryEmployeeId, o.status,
           o.total_amount_paise AS totalAmountPaise,
           o.delivered_amount_paise AS deliveredAmountPaise,
           o.delivery_failure_reason AS deliveryFailureReason,
           o.delivery_notes AS deliveryNotes,
           o.rescheduled_date AS rescheduledDate,
           o.created_at AS createdAt, o.updated_at AS updatedAt,
           r.name AS retailerName, r.address AS retailerAddress,
           d.full_name AS driverName
    FROM orders o
    JOIN retailers r ON o.retailer_id = r.id
    LEFT JOIN users d ON o.delivery_employee_id = d.id
    WHERE o.company_id = ? AND o.status IN ('PARTIALLY_DELIVERED', 'DELIVERY_FAILED')
    ORDER BY o.updated_at DESC
  `).bind(user.company_id).all();

  return c.json(results);
});

app.get('/owner/driver-held-stock', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['OWNER', 'WAREHOUSE'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied: owner or warehouse manager required' }, 403);
  }

  const { results } = await c.env.DB.prepare(`
    SELECT u.driver_id AS driverId, d.full_name AS driverName,
           u.product_id AS productId, p.name AS productName, p.unit AS productUnit,
           SUM(u.undelivered_paid_quantity) AS totalPaidQuantity,
           SUM(u.undelivered_free_quantity) AS totalFreeQuantity,
           COUNT(DISTINCT u.order_id) AS orderCount
    FROM undelivered_goods u
    JOIN users d ON u.driver_id = d.id
    JOIN products p ON u.product_id = p.id
    WHERE u.company_id = ? AND u.status = 'HELD_BY_DRIVER'
    GROUP BY u.driver_id, d.full_name, u.product_id, p.name, p.unit
    ORDER BY d.full_name, p.name
  `).bind(user.company_id).all();

  return c.json(results);
});

// ============================================================================
// SLICE B: OWNER MASTER DATA MANAGEMENT (Products, Retailers, Employees, Stock)
// ============================================================================

app.post('/products', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['OWNER', 'ADMIN'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied: owner or admin role required' }, 403);
  }

  const body = await c.req.json();
  const name = body.name?.trim();
  const category = body.category?.trim() || 'General';
  const pricePaise = body.pricePaise ?? body.price_paise;
  const mrpPaise = body.mrpPaise ?? body.mrp_paise ?? pricePaise;
  const stockQuantity = body.stockQuantity ?? body.stock_quantity ?? 0;
  const unit = body.unit?.trim() || 'Unit';
  const sku = body.sku?.trim() || null;
  const imageUrl = body.imageUrl || body.image_url || null;

  if (!name || typeof pricePaise !== 'number' || pricePaise <= 0 || !unit) {
    return c.json({ error: 'Valid product name, positive pricePaise, and unit are required' }, 400);
  }

  const id = body.id || `P_${crypto.randomUUID().slice(0, 8)}`;
  const hindiName = body.hindiName?.trim() || body.hindi_name?.trim() || null;
  const barcode = body.barcode?.trim() || null;
  const hsnCode = (body.hsnCode ?? body.hsn_code)?.toString().trim() || null;
  // NO silent default GST rate: NULL means not configured (cannot be billed).
  const rawGstBps = body.gstRateBps ?? body.gst_rate_bps;
  const rawGstPct = body.gstRate ?? body.gst_rate;
  let gstRateBps: number | null = null;
  if (rawGstBps !== undefined && rawGstBps !== null && rawGstBps !== '') {
    gstRateBps = Math.round(Number(rawGstBps));
  } else if (rawGstPct !== undefined && rawGstPct !== null && rawGstPct !== '') {
    gstRateBps = Math.round(Number(rawGstPct) * 100);
  }
  if (gstRateBps !== null && (!Number.isInteger(gstRateBps) || gstRateBps < 0 || gstRateBps > 2800)) {
    return c.json({ error: 'Invalid gstRate: must be between 0% and 28%' }, 400);
  }
  const rawCessBps = body.cessRateBps ?? body.cess_rate_bps;
  const rawCessPct = body.cessRate ?? body.cess_rate;
  let cessRateBps = 0;
  if (rawCessBps !== undefined && rawCessBps !== null && rawCessBps !== '') {
    cessRateBps = Math.round(Number(rawCessBps));
  } else if (rawCessPct !== undefined && rawCessPct !== null && rawCessPct !== '') {
    cessRateBps = Math.round(Number(rawCessPct) * 100);
  }
  if (!Number.isInteger(cessRateBps) || cessRateBps < 0 || cessRateBps > 5000) {
    return c.json({ error: 'Invalid cessRate: must be between 0% and 50%' }, 400);
  }
  const productImageKey = body.productImageKey?.trim() || body.product_image_key?.trim() || null;
  const tracksExpiry = (body.tracksExpiry || body.tracks_expiry) ? 1 : 0;
  const now = Date.now();

  const statements = [
    c.env.DB.prepare(
      `INSERT INTO products (id, company_id, name, hindi_name, category, price_paise, mrp_paise, stock_quantity, reserved_quantity, unit, sku, barcode, hsn_code, gst_rate_bps, cess_rate_bps, image_url, product_image_key, tracks_expiry, is_active)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1)`
    ).bind(id, user.company_id, name, hindiName, category, pricePaise, mrpPaise, stockQuantity, unit, sku, barcode, hsnCode, gstRateBps, cessRateBps, imageUrl, productImageKey, tracksExpiry),
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(crypto.randomUUID(), user.company_id, user.sub, 'PRODUCT_CREATED', id, `Product: ${name}, Price: ${pricePaise}, Stock: ${stockQuantity}, HSN: ${hsnCode ?? 'NONE'}, GSTbps: ${gstRateBps ?? 'NONE'}`, now)
  ];

  try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
  return c.json({
    success: true,
    product: {
      id, name, hindiName, category, pricePaise, mrpPaise, stockQuantity, reservedQuantity: 0,
      unit, sku, barcode, hsnCode, gstRateBps, gstRate: gstRateBps === null ? null : gstRateBps / 100,
      cessRateBps, cessRate: cessRateBps / 100, imageUrl, productImageKey, tracksExpiry, isActive: true
    }
  });
});

// CSV Import with preview & row-wise validation errors (supports English/Hindi, HSN, GST, cess, unit conversion, opening stock)
app.post('/products/import-csv', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['OWNER', 'ADMIN'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied: owner or admin role required' }, 403);
  }
  const body = await c.req.json();
  const csvText = String(body.csv ?? '').trim();
  const preview = body.preview !== false; // default to preview mode
  if (!csvText) {
    return c.json({ error: 'csv text is required' }, 400);
  }
  const lines = csvText.split(/\r?\n/).map((l) => l.trim()).filter((l) => l.length > 0);
  if (lines.length < 2) {
    return c.json({ error: 'CSV must include a header row and at least one data row' }, 400);
  }
  const headers = lines[0].split(',').map((h) => h.trim().toLowerCase());
  const idx = (k: string) => headers.indexOf(k);
  const validRows: any[] = [];
  const errors: Array<{ row: number; error: string }> = [];

  // Load existing company SKUs, barcodes, and names to prevent duplicate imports
  const existingProds = await c.env.DB.prepare(
    `SELECT LOWER(name) AS lname, LOWER(COALESCE(sku, '')) AS lsku, LOWER(COALESCE(barcode, '')) AS lbar
     FROM products WHERE company_id = ? AND is_active = 1`
  ).bind(user.company_id).all();
  const existingNames = new Set<string>();
  const existingSkus = new Set<string>();
  const existingBarcodes = new Set<string>();
  for (const row of (existingProds.results || []) as any[]) {
    if (row.lname) existingNames.add(String(row.lname).trim());
    if (row.lsku) existingSkus.add(String(row.lsku).trim());
    if (row.lbar) existingBarcodes.add(String(row.lbar).trim());
  }
  const seenNames = new Set<string>();
  const seenSkus = new Set<string>();
  const seenBarcodes = new Set<string>();

  for (let i = 1; i < lines.length; i++) {
    const cols = lines[i].split(',').map((s) => s.trim());
    const get = (k: string) => (idx(k) >= 0 && idx(k) < cols.length ? cols[idx(k)] : '');
    const name = get('name');
    const hindiName = get('hindi_name') || get('hindiname') || null;
    const sku = get('sku') || null;
    const hsnCode = get('hsn') || get('hsn_code') || '';
    const gstRaw = get('gst_rate') || get('gstrate') || '';
    const cessRaw = get('cess_rate') || get('cessrate') || '0';
    const mrpRaw = get('mrp') || '';
    const priceRaw = get('selling_price') || get('price') || '';
    const unit = get('unit') || get('pack_size') || 'packet';
    const boxUnit = get('box_unit') || '';
    const boxMultRaw = get('box_multiplier') || '';
    const barcode = get('barcode') || null;
    const openingStockRaw = get('opening_stock') || '0';
    const rowNo = i + 1;

    if (!name) {
      errors.push({ row: rowNo, error: 'Missing product name' });
      continue;
    }
    const lname = name.toLowerCase();
    const lsku = sku ? sku.toLowerCase() : '';
    const lbar = barcode ? barcode.toLowerCase() : '';
    if (existingNames.has(lname) || seenNames.has(lname)) {
      errors.push({ row: rowNo, error: `Duplicate product name: "${name}"` });
      continue;
    }
    if (lsku && (existingSkus.has(lsku) || seenSkus.has(lsku))) {
      errors.push({ row: rowNo, error: `Duplicate SKU: "${sku}"` });
      continue;
    }
    if (lbar && (existingBarcodes.has(lbar) || seenBarcodes.has(lbar))) {
      errors.push({ row: rowNo, error: `Duplicate barcode: "${barcode}"` });
      continue;
    }
    const priceNum = Number(priceRaw);
    if (!Number.isFinite(priceNum) || priceNum <= 0) {
      errors.push({ row: rowNo, error: `Invalid selling_price: "${priceRaw}"` });
      continue;
    }
    const mrpNum = mrpRaw === '' ? priceNum : Number(mrpRaw);
    if (!Number.isFinite(mrpNum) || mrpNum < priceNum) {
      errors.push({ row: rowNo, error: `Invalid mrp: "${mrpRaw}" (must be >= selling_price)` });
      continue;
    }
    if (!hsnCode || !/^\d{4,8}$/.test(hsnCode)) {
      errors.push({ row: rowNo, error: `Invalid or missing HSN code: "${hsnCode}" (4-8 digits required)` });
      continue;
    }
    if (gstRaw === '' || !Number.isFinite(Number(gstRaw))) {
      errors.push({ row: rowNo, error: `Missing or invalid gst_rate: "${gstRaw}"` });
      continue;
    }
    const gstRateBps = Math.round(Number(gstRaw) * 100);
    if (gstRateBps < 0 || gstRateBps > 2800) {
      errors.push({ row: rowNo, error: `gst_rate out of range (0-28): "${gstRaw}"` });
      continue;
    }
    const cessRateBps = Math.round((Number(cessRaw) || 0) * 100);
    if (cessRateBps < 0 || cessRateBps > 5000) {
      errors.push({ row: rowNo, error: `cess_rate out of range (0-50): "${cessRaw}"` });
      continue;
    }
    const openingStock = Math.floor(Number(openingStockRaw));
    if (!Number.isFinite(openingStock) || openingStock < 0) {
      errors.push({ row: rowNo, error: `Invalid opening_stock: "${openingStockRaw}"` });
      continue;
    }
    const boxMult = boxMultRaw ? Math.floor(Number(boxMultRaw)) : 0;
    if (boxUnit && boxMult <= 1) {
      errors.push({ row: rowNo, error: `Invalid box_multiplier for "${boxUnit}": must be integer > 1` });
      continue;
    }

    seenNames.add(lname);
    if (lsku) seenSkus.add(lsku);
    if (lbar) seenBarcodes.add(lbar);

    validRows.push({
      row: rowNo,
      name,
      hindiName,
      sku,
      category: get('category') || 'General',
      hsnCode,
      gstRateBps,
      cessRateBps,
      pricePaise: Math.round(priceNum * 100),
      mrpPaise: Math.round(mrpNum * 100),
      unit,
      boxUnit: boxUnit || null,
      boxMultiplier: boxMult,
      barcode,
      openingStock,
    });
  }

  if (preview) {
    return c.json({ success: true, preview: true, validCount: validRows.length, errorCount: errors.length, validRows, errors });
  }
  if (validRows.length === 0) {
    return c.json({ success: false, preview: false, importedCount: 0, errorCount: errors.length, errors }, 400);
  }

  const now = Date.now();
  const stmts: any[] = [];
  const importedIds: string[] = [];
  for (const r of validRows) {
    const id = `P_${crypto.randomUUID().slice(0, 8)}`;
    importedIds.push(id);
    stmts.push(
      c.env.DB.prepare(
        `INSERT INTO products (id, company_id, name, hindi_name, category, price_paise, mrp_paise, stock_quantity, reserved_quantity, unit, sku, barcode, hsn_code, gst_rate_bps, cess_rate_bps, tracks_expiry, is_active)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?, ?, ?, ?, ?, 0, 1)`
      ).bind(id, user.company_id, r.name, r.hindiName, r.category, r.pricePaise, r.mrpPaise, r.openingStock, r.unit, r.sku || id, r.barcode, r.hsnCode, r.gstRateBps, r.cessRateBps)
    );
    stmts.push(
      c.env.DB.prepare(
        `INSERT INTO product_units (id, organization_id, product_id, unit_name, multiplier_to_base, is_base_unit, allow_loose_sale, can_buy, can_sell, price_paise, mrp_paise, created_at)
         VALUES (?, ?, ?, ?, 1, 1, 1, 1, 1, ?, ?, ?)`
      ).bind(`unit_${crypto.randomUUID().slice(0, 10)}`, user.company_id, id, r.unit.toLowerCase(), r.pricePaise, r.mrpPaise, now)
    );
    if (r.boxUnit && r.boxMultiplier > 1) {
      stmts.push(
        c.env.DB.prepare(
          `INSERT INTO product_units (id, organization_id, product_id, unit_name, multiplier_to_base, is_base_unit, allow_loose_sale, can_buy, can_sell, price_paise, mrp_paise, created_at)
           VALUES (?, ?, ?, ?, ?, 0, 1, 1, 1, ?, ?, ?)`
        ).bind(`unit_${crypto.randomUUID().slice(0, 10)}`, user.company_id, id, r.boxUnit.toLowerCase(), r.boxMultiplier, r.pricePaise * r.boxMultiplier, r.mrpPaise * r.boxMultiplier, now)
      );
    }
  }
  await c.env.DB.batch(stmts);
  return c.json({ success: true, preview: false, importedCount: importedIds.length, errorCount: errors.length, importedIds, errors });
});

app.delete('/products/:id', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['OWNER', 'ADMIN'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied: owner or admin role required' }, 403);
  }

  const id = c.req.param('id');
  const existing = await c.env.DB.prepare('SELECT * FROM products WHERE id = ? AND company_id = ?')
    .bind(id, user.company_id).first() as any;

  if (!existing) return c.json({ error: 'Product not found' }, 404);

  const now = Date.now();
  try {
    const statements = [
      c.env.DB.prepare('DELETE FROM product_batches WHERE product_id = ? AND company_id = ?').bind(id, user.company_id),
      c.env.DB.prepare('DELETE FROM stock_movements WHERE product_id = ? AND company_id = ?').bind(id, user.company_id),
      c.env.DB.prepare('DELETE FROM stock_adjustments WHERE product_id = ? AND company_id = ?').bind(id, user.company_id),
      c.env.DB.prepare('DELETE FROM grn_items WHERE product_id = ? AND grn_id IN (SELECT id FROM goods_receipt_notes WHERE company_id = ?)').bind(id, user.company_id),
      c.env.DB.prepare('DELETE FROM return_items WHERE product_id = ? AND return_id IN (SELECT id FROM return_requests WHERE company_id = ?)').bind(id, user.company_id),
      c.env.DB.prepare('DELETE FROM order_items WHERE product_id = ? AND order_id IN (SELECT id FROM orders WHERE company_id = ?)').bind(id, user.company_id),
      c.env.DB.prepare('DELETE FROM products WHERE id = ? AND company_id = ?').bind(id, user.company_id),
      c.env.DB.prepare(
        'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
      ).bind(crypto.randomUUID(), user.company_id, user.sub, 'PRODUCT_DELETED', id, `Deleted product: ${existing.name}`, now)
    ];
    try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
    return c.json({ success: true, message: `Product ${id} deleted successfully` });
  } catch (err: any) {
    // If foreign key constraint or any error prevents hard delete, perform soft delete
    await c.env.DB.prepare('UPDATE products SET is_active = 0 WHERE id = ? AND company_id = ?')
      .bind(id, user.company_id).run();
    return c.json({ success: true, message: `Product ${id} deactivated: ${err.message}` });
  }
});

app.put('/products/:id', authMiddleware, async (c) => {
  const user = c.get('user');
  if (normalizeRole(user.role) !== 'OWNER') {
    return c.json({ error: 'Permission denied: owner role required' }, 403);
  }

  const id = c.req.param('id');
  const body = await c.req.json();
  const existing = await c.env.DB.prepare('SELECT * FROM products WHERE id = ? AND company_id = ?')
    .bind(id, user.company_id).first() as any;

  if (!existing) return c.json({ error: 'Product not found' }, 404);

  const name = body.name !== undefined ? body.name.trim() : existing.name;
  const hindiName = body.hindiName !== undefined ? body.hindiName.trim() : (body.hindi_name !== undefined ? body.hindi_name.trim() : existing.hindi_name);
  const category = body.category !== undefined ? body.category.trim() : existing.category;
  const pricePaise = body.pricePaise ?? body.price_paise ?? existing.price_paise;
  const mrpPaise = body.mrpPaise ?? body.mrp_paise ?? existing.mrp_paise;
  const unit = body.unit !== undefined ? body.unit.trim() : existing.unit;
  const sku = body.sku !== undefined ? body.sku?.trim() : existing.sku;
  const hsnCode = body.hsnCode !== undefined ? body.hsnCode?.toString().trim() || null : (body.hsn_code !== undefined ? body.hsn_code?.toString().trim() || null : existing.hsn_code);
  let gstRateBps: number | null = existing.gst_rate_bps ?? null;
  if (body.gstRateBps !== undefined || body.gst_rate_bps !== undefined) {
    const v = body.gstRateBps ?? body.gst_rate_bps;
    gstRateBps = v === null || v === '' ? null : Math.round(Number(v));
  } else if (body.gstRate !== undefined || body.gst_rate !== undefined) {
    const v = body.gstRate ?? body.gst_rate;
    gstRateBps = v === null || v === '' ? null : Math.round(Number(v) * 100);
  }
  let cessRateBps: number = existing.cess_rate_bps ?? 0;
  if (body.cessRateBps !== undefined || body.cess_rate_bps !== undefined) {
    cessRateBps = Math.round(Number(body.cessRateBps ?? body.cess_rate_bps ?? 0));
  } else if (body.cessRate !== undefined || body.cess_rate !== undefined) {
    cessRateBps = Math.round(Number(body.cessRate ?? body.cess_rate ?? 0) * 100);
  }
  const isActive = body.isActive !== undefined ? (body.isActive ? 1 : 0) : existing.is_active;
  const imageUrl = body.imageUrl ?? body.image_url ?? existing.image_url;

  const now = Date.now();
  const statements = [
    c.env.DB.prepare(
      `UPDATE products SET name = ?, hindi_name = ?, category = ?, price_paise = ?, mrp_paise = ?, unit = ?, sku = ?, hsn_code = ?, gst_rate_bps = ?, cess_rate_bps = ?, is_active = ?, image_url = ?
       WHERE id = ? AND company_id = ?`
    ).bind(name, hindiName, category, pricePaise, mrpPaise, unit, sku, hsnCode, gstRateBps, cessRateBps, isActive, imageUrl, id, user.company_id),
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(crypto.randomUUID(), user.company_id, user.sub, 'PRODUCT_UPDATED', id, `Updated product details. Active: ${isActive}`, now)
  ];

  try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
  return c.json({ success: true });
});

app.post('/inventory/adjust', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['OWNER', 'WAREHOUSE'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied: owner or warehouse role required' }, 403);
  }

  const body = await c.req.json();
  const productId = body.productId || body.product_id;
  const changeQuantity = body.changeQuantity ?? body.change_quantity;
  const reason = body.reason?.trim();
  const notes = body.notes?.trim() || null;
  const idempotencyKey = body.idempotencyKey || body.idempotency_key || null;

  if (!productId || typeof changeQuantity !== 'number' || changeQuantity === 0 || !reason) {
    return c.json({ error: 'productId, non-zero changeQuantity, and valid reason are required' }, 400);
  }

  const VALID_REASONS = ['STOCK_RECEIPT', 'DAMAGE', 'AUDIT_CORRECTION', 'RETURN_RESTOCK'];
  if (!VALID_REASONS.includes(reason)) {
    return c.json({ error: `Invalid reason. Allowed: ${VALID_REASONS.join(', ')}` }, 400);
  }

  // Idempotency check: retrying a stock receipt must not add the same stock twice
  if (idempotencyKey) {
    const existingAdj = await c.env.DB.prepare(
      'SELECT id, stock_after FROM stock_adjustments WHERE company_id = ? AND idempotency_key = ?'
    ).bind(user.company_id, idempotencyKey).first() as any;

    if (existingAdj) {
      return c.json({
        success: true,
        adjustmentId: existingAdj.id,
        newStockQuantity: existingAdj.stock_after,
        idempotent: true
      });
    }
  }

  // ATOMIC stock update: prevent lost updates from concurrent modifications
  const updatedProduct = await c.env.DB.prepare(
    `UPDATE products
     SET stock_quantity = stock_quantity + ?
     WHERE id = ? AND company_id = ?
       AND (stock_quantity + ?) >= 0
       AND (stock_quantity + ?) >= reserved_quantity
     RETURNING stock_quantity, reserved_quantity`
  ).bind(changeQuantity, productId, user.company_id, changeQuantity, changeQuantity)
   .first() as { stock_quantity: number; reserved_quantity: number } | null;

  if (!updatedProduct) {
    // Determine exact cause for meaningful failure response
    const existing = await c.env.DB.prepare('SELECT stock_quantity, reserved_quantity FROM products WHERE id = ? AND company_id = ?')
      .bind(productId, user.company_id)
      .first() as { stock_quantity: number; reserved_quantity: number } | null;

    if (!existing) {
      return c.json({ error: 'Product not found' }, 404);
    }
    if (existing.stock_quantity + changeQuantity < 0) {
      return c.json({
        error: `Adjustment exceeds available physical stock. Current: ${existing.stock_quantity}, Change: ${changeQuantity}`
      }, 400);
    }
    if (existing.stock_quantity + changeQuantity < existing.reserved_quantity) {
      return c.json({
        error: `Cannot adjust stock below current reserved quantity (${existing.reserved_quantity})`
      }, 400);
    }
    return c.json({ error: 'Stock adjustment failed due to concurrent modification conflict. Please retry.' }, 409);
  }

  const newStock = updatedProduct.stock_quantity;
  const now = Date.now();
  const adjId = `adj_${crypto.randomUUID()}`;

  const statements = [
    c.env.DB.prepare(
      `INSERT INTO stock_adjustments (id, company_id, product_id, user_id, change_quantity, reason, stock_after, notes, idempotency_key, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
    ).bind(adjId, user.company_id, productId, user.sub, changeQuantity, reason, newStock, notes, idempotencyKey, now),
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(crypto.randomUUID(), user.company_id, user.sub, 'STOCK_ADJUSTMENT', productId, `Change: ${changeQuantity}, Reason: ${reason}, NewStock: ${newStock}`, now)
  ];

  try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
  return c.json({ success: true, adjustmentId: adjId, newStockQuantity: newStock });
});

app.post('/retailers', authMiddleware, async (c) => {
  const user = c.get('user');
  const normRole = normalizeRole(user.role);
  if (!['OWNER', 'ADMIN', 'SALES', 'ROUTE_MANAGER'].includes(normRole)) {
    return c.json({ error: 'Permission denied: owner, admin, route manager, or salesperson role required' }, 403);
  }

  const body = await c.req.json();
  const name = body.name?.trim();
  let beatId = String(body.beatId ?? body.beat_id ?? '').trim();
  const preferredRouteId = String(body.routeId ?? body.route_id ?? '').trim() || null;
  if (!beatId && normRole === 'SALES') {
    const assigned = await c.env.DB.prepare('SELECT beat_id FROM user_beat_assignments WHERE user_id = ? AND company_id = ?')
      .bind(user.sub, user.company_id).first() as any;
    beatId = String(assigned?.beat_id ?? '').trim();
  }

  const address = body.address?.trim() || '';
  const contactNumber = String(body.contactNumber ?? body.contact_number ?? '').trim();
  const normalizedPhone = contactNumber.replace(/\D/g, '').replace(/^91(?=\d{10}$)/, '').replace(/^0(?=\d{10}$)/, '');
  const ownerName = body.ownerName ? String(body.ownerName).trim() : (body.owner_name ? String(body.owner_name).trim() : null);
  const allowSimilarName = Boolean(body.allowSimilarName ?? body.similarNameOverride ?? false);

  // Server-side duplicate mobile block (same company, 10-digit normalized Indian phone)
  if (normalizedPhone.length === 10 && !/^0+$/.test(normalizedPhone)) {
    const candidates = await c.env.DB.prepare(
      `SELECT id, name, owner_name, contact_number, address, beat_id
       FROM retailers
       WHERE company_id = ? AND (contact_number = ? OR contact_number LIKE ?)`
    ).bind(user.company_id, normalizedPhone, `%${normalizedPhone}`).all<any>();
    const dupPhone = (candidates.results || []).find((r: any) => {
      const p = String(r.contact_number ?? '').replace(/\D/g, '').replace(/^91(?=\d{10}$)/, '').replace(/^0(?=\d{10}$)/, '');
      return p === normalizedPhone;
    });
    if (dupPhone) {
      return c.json({
        error: 'DUPLICATE_RETAILER_PHONE',
        message: `A shop with mobile '${normalizedPhone}' already exists: '${dupPhone.name}'.`,
        existingRetailer: dupPhone,
      }, 409);
    }
  }

  // Server-side similar-name check on the same route/beat (allow "Add anyway" with audit log)
  let similarMatch: any = null;
  const normName = (s: string) => s.toLowerCase().replace(/[\s\-_.,'"`]+/g, '').replace(/kiranna|kiraana|kirana|kiran/g, 'kirana').replace(/store|stor/g, 'store');
  if (beatId) {
    const routeShops = await c.env.DB.prepare(
      `SELECT id, name, owner_name, contact_number, address, beat_id
       FROM retailers
       WHERE company_id = ? AND beat_id = ? AND is_active = 1`
    ).bind(user.company_id, beatId).all<any>();
    const targetNorm = normName(name);
    if (targetNorm.length >= 4) {
      similarMatch = (routeShops.results || []).find((r: any) => normName(String(r.name ?? '')) === targetNorm) || null;
      if (similarMatch && !allowSimilarName) {
        return c.json({
          error: 'SIMILAR_RETAILER_NAME',
          message: `A shop with a similar name already exists on route '${beatId}': '${similarMatch.name}'.`,
          existingRetailer: similarMatch,
          canOverride: true,
        }, 409);
      }
    }
  }
  const rawCredit = body.creditLimitPaise ?? body.credit_limit_paise;
  if (normRole === 'SALES' || normRole === 'ROUTE_MANAGER') {
    if (rawCredit !== undefined && Number(rawCredit) > 0) {
      return c.json({ error: `Forbidden: ${normRole} cannot set non-zero credit limit` }, 403);
    }
  }
  const creditLimitPaise = (normRole === 'SALES' || normRole === 'ROUTE_MANAGER') ? 0 : Number(rawCredit || 0);
  const paymentTermsDays = body.paymentTermsDays ?? body.payment_terms_days ?? 7;
  const latitude = typeof body.latitude === 'number' ? body.latitude : (body.latitude ? parseFloat(body.latitude) : null);
  const longitude = typeof body.longitude === 'number' ? body.longitude : (body.longitude ? parseFloat(body.longitude) : null);

  if (!name) {
    return c.json({ error: 'Retailer or wholesale shop name is required' }, 400);
  }

  const id = body.id || `ret_${crypto.randomUUID().slice(0, 8)}`;
  const now = Date.now();

  const routeLink = await buildAttachRetailerToActiveRoute({
    db: c.env.DB,
    companyId: user.company_id,
    userId: user.sub,
    userRole: normRole,
    retailerId: id,
    retailerName: name,
    address,
    contactNumber,
    latitude,
    longitude,
    preferredRouteId,
  });

  const statements = [
    c.env.DB.prepare(
      `INSERT INTO retailers (id, company_id, name, beat_id, address, contact_number, owner_name, latitude, longitude, credit_limit_paise, outstanding_amount_paise, is_active, payment_terms_days)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, 1, ?)`
    ).bind(id, user.company_id, name, beatId, address, contactNumber, ownerName, latitude, longitude, creditLimitPaise, paymentTermsDays),
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(crypto.randomUUID(), user.company_id, user.sub, 'RETAILER_CREATED', id, `Retailer: ${name}, Beat: ${beatId}, Route: ${routeLink.routeId ?? 'NONE'}, Limit: ${creditLimitPaise}, Lat: ${latitude}, Lng: ${longitude}`, now),
    ...(similarMatch && allowSimilarName
      ? [
          c.env.DB.prepare(
            'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
          ).bind(
            crypto.randomUUID(),
            user.company_id,
            user.sub,
            'RETAILER_SIMILAR_NAME_OVERRIDE',
            id,
            `Added "${name}" anyway despite similar existing shop "${similarMatch.name}" (${similarMatch.id}) on beat "${beatId}".`,
            now
          ),
        ]
      : []),
    ...routeLink.stmts,
  ];

  try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
  return c.json({
    success: true,
    routeAttached: routeLink.attached,
    assignedRouteId: routeLink.routeId,
    assignedRouteName: routeLink.routeName,
    routeWarning: routeLink.warning,
    retailer: { id, name, beatId, address, contactNumber, creditLimitPaise, outstandingAmountPaise: 0, isActive: true, paymentTermsDays, latitude, longitude }
  });
});

app.put('/retailers/:id', authMiddleware, async (c) => {
  const user = c.get('user');
  const normRole = normalizeRole(user.role);
  if (!['OWNER', 'ADMIN', 'FIELD_SALES_REP', 'SALES', 'ROUTE_MANAGER'].includes(normRole)) {
    return c.json({ error: 'Permission denied: owner, admin, route manager or sales role required' }, 403);
  }

  const id = c.req.param('id');
  const body = await c.req.json();
  const existing = await c.env.DB.prepare('SELECT * FROM retailers WHERE id = ? AND company_id = ?')
    .bind(id, user.company_id).first() as any;

  if (!existing) return c.json({ error: 'Retailer not found' }, 404);

  // ROUTE_MANAGER may ONLY update GPS location (latitude / longitude) — never credit, money, name, phone, or status
  if (normRole === 'ROUTE_MANAGER') {
    const allowedKeys = new Set(['latitude', 'longitude']);
    const disallowed = Object.keys(body).filter(k => !allowedKeys.has(k));
    if (disallowed.length > 0) {
      return c.json({
        error: `Forbidden: ROUTE_MANAGER may only update shop location (latitude, longitude). Disallowed: ${disallowed.join(', ')}`,
      }, 403);
    }
    const lat = typeof body.latitude === 'number' ? body.latitude : (body.latitude !== undefined ? parseFloat(body.latitude) : existing.latitude);
    const lng = typeof body.longitude === 'number' ? body.longitude : (body.longitude !== undefined ? parseFloat(body.longitude) : existing.longitude);
    if (typeof lat !== 'number' || typeof lng !== 'number' || !Number.isFinite(lat) || !Number.isFinite(lng) || lat < -90 || lat > 90 || lng < -180 || lng > 180) {
      return c.json({ error: 'Valid latitude (-90..90) and longitude (-180..180) are required' }, 400);
    }
    await c.env.DB.prepare(
      `UPDATE retailers SET latitude = ?, longitude = ? WHERE id = ? AND company_id = ?`
    ).bind(lat, lng, id, user.company_id).run();
    await c.env.DB.prepare(
      `INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, 'RETAILER_LOCATION_UPDATED', ?, ?, ?)`
    ).bind(crypto.randomUUID(), user.company_id, user.sub, id, `Location updated by ROUTE_MANAGER: Lat=${lat}, Lng=${lng}`, Date.now()).run();
    return c.json({
      success: true,
      retailer: {
        id: existing.id,
        name: existing.name,
        beatId: existing.beat_id,
        address: existing.address,
        contactNumber: existing.contact_number,
        latitude: lat,
        longitude: lng,
        creditLimitPaise: existing.credit_limit_paise,
        outstandingAmountPaise: existing.outstanding_amount_paise,
        isActive: Boolean(existing.is_active),
        paymentTermsDays: existing.payment_terms_days,
      },
    });
  }

  const canOverrideCredit = canPerform(normRole, 'retailer:credit_override');
  if (!canOverrideCredit && (body.creditLimitPaise !== undefined || body.credit_limit_paise !== undefined || body.paymentTermsDays !== undefined || body.payment_terms_days !== undefined || body.isActive !== undefined)) {
    return c.json({ error: 'Forbidden: credit limit, payment terms, or active status override requires retailer:credit_override permission' }, 403);
  }

  const name = body.name !== undefined ? body.name.trim() : existing.name;
  const beatId = body.beatId || body.beat_id || existing.beat_id;
  if (body.beatId || body.beat_id) {
    const foreignBeat = await c.env.DB.prepare('SELECT company_id FROM beats WHERE id = ?').bind(beatId).first<{ company_id: string }>();
    if (foreignBeat && foreignBeat.company_id !== user.company_id) {
      return c.json({ error: 'Forbidden: beat belongs to another organization' }, 403);
    }
  }
  const address = body.address !== undefined ? body.address.trim() : existing.address;
  const contactNumber = body.contactNumber || body.contact_number || existing.contact_number;
  const creditLimitPaise = body.creditLimitPaise ?? body.credit_limit_paise ?? existing.credit_limit_paise;
  const paymentTermsDays = body.paymentTermsDays ?? body.payment_terms_days ?? existing.payment_terms_days;
  const isActive = body.isActive !== undefined ? (body.isActive ? 1 : 0) : existing.is_active;
  const latitude = body.latitude !== undefined ? body.latitude : existing.latitude;
  const longitude = body.longitude !== undefined ? body.longitude : existing.longitude;

  const now = Date.now();
  const statements = [
    c.env.DB.prepare(
      `UPDATE retailers SET name = ?, beat_id = ?, address = ?, contact_number = ?, credit_limit_paise = ?, payment_terms_days = ?, is_active = ?, latitude = ?, longitude = ?
       WHERE id = ? AND company_id = ?`
    ).bind(name, beatId, address, contactNumber, creditLimitPaise, paymentTermsDays, isActive, latitude, longitude, id, user.company_id),
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(crypto.randomUUID(), user.company_id, user.sub, 'RETAILER_UPDATED', id, `Updated retailer ${name}. Active: ${isActive}`, now)
  ];

  try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
  return c.json({ success: true });
});

app.delete('/retailers/:id', authMiddleware, async (c) => {
  const user = c.get('user');
  const normRole = normalizeRole(user.role);
  if (!['OWNER', 'ADMIN'].includes(normRole)) {
    return c.json({ error: 'Permission denied: only Owner or Admin can delete a shop' }, 403);
  }

  const id = c.req.param('id');
  const existing = await c.env.DB.prepare(
    'SELECT id, name, is_active, outstanding_amount_paise FROM retailers WHERE id = ? AND company_id = ?'
  ).bind(id, user.company_id).first() as {
    id: string;
    name: string;
    is_active: number;
    outstanding_amount_paise: number;
  } | null;

  if (!existing) {
    return c.json({ error: 'Retailer not found' }, 404);
  }

  if (Number(existing.is_active) === 0) {
    return c.json({ success: true, alreadyInactive: true, id: existing.id });
  }

  const duesPaise = Number(existing.outstanding_amount_paise || 0);
  if (duesPaise > 0) {
    return c.json({
      error: `Cannot delete "${existing.name}": outstanding dues of ₹${(duesPaise / 100).toFixed(2)} must be cleared first.`,
      code: 'RETAILER_HAS_DUES',
      outstandingAmountPaise: duesPaise,
    }, 409);
  }

  const openOrdersRow = await c.env.DB.prepare(
    `SELECT COUNT(*) AS cnt FROM orders
     WHERE company_id = ? AND retailer_id = ?
       AND status NOT IN ('DELIVERED', 'REJECTED', 'CANCELLED', 'CLOSED')`
  ).bind(user.company_id, id).first() as { cnt: number } | null;

  const openOrders = Number(openOrdersRow?.cnt || 0);
  if (openOrders > 0) {
    return c.json({
      error: `Cannot delete "${existing.name}": ${openOrders} open order(s) must be completed or cancelled first.`,
      code: 'RETAILER_HAS_OPEN_ORDERS',
      openOrdersCount: openOrders,
    }, 409);
  }

  // Also report how many planned routes reference this shop (rows are kept intact for history)
  const routeRefsRow = await c.env.DB.prepare(
    `SELECT COUNT(DISTINCT pr.id) AS cnt
     FROM planned_route_stops prs
     INNER JOIN planned_routes pr ON pr.id = prs.route_id
     WHERE pr.company_id = ? AND prs.retailer_id = ? AND pr.status != 'CANCELLED'`
  ).bind(user.company_id, id).first() as { cnt: number } | null;
  const affectedRoutes = Number(routeRefsRow?.cnt || 0);

  const now = Date.now();
  await c.env.DB.batch([
    c.env.DB.prepare('UPDATE retailers SET is_active = 0 WHERE id = ? AND company_id = ?')
      .bind(id, user.company_id),
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(
      crypto.randomUUID(),
      user.company_id,
      user.sub,
      'RETAILER_DEACTIVATED',
      id,
      `Soft-deleted retailer "${existing.name}" (is_active=0). Referenced by ${affectedRoutes} active route(s).`,
      now
    ),
  ]);

  return c.json({
    success: true,
    id: existing.id,
    isActive: false,
    affectedRoutes,
  });
});

app.get('/employees', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['OWNER', 'ADMIN', 'ROUTE_MANAGER'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied: owner, admin, or route manager role required' }, 403);
  }

  const { results } = await c.env.DB.prepare(
    `SELECT u.id, u.username, u.full_name AS fullName,
            COALESCE(om.role, u.role) AS role,
            (CASE WHEN u.is_active = 1 AND COALESCE(om.is_active, u.is_active) = 1 THEN 1 ELSE 0 END) AS isActive,
            (SELECT GROUP_CONCAT(beat_id) FROM user_beat_assignments WHERE user_id = u.id AND company_id = ?) AS assignedBeats
     FROM users u
     LEFT JOIN organization_memberships om ON om.user_id = u.id AND om.organization_id = ?
     WHERE (om.organization_id = ? OR u.company_id = ?)
     ORDER BY u.full_name ASC`
  ).bind(user.company_id, user.company_id, user.company_id, user.company_id).all();

  const formatted = results.map((r: any) => ({
    id: r.id,
    username: r.username,
    fullName: r.fullName,
    role: r.role,
    isActive: Boolean(r.isActive),
    assignedBeats: r.assignedBeats ? r.assignedBeats.split(',') : []
  }));

  return c.json(formatted);
});

app.post('/employees', authMiddleware, async (c) => {
  const user = c.get('user');
  if (normalizeRole(user.role) !== 'OWNER') {
    return c.json({ error: 'Permission denied: owner role required' }, 403);
  }

  const body = await c.req.json();
  const username = body.username?.trim().toLowerCase();
  const password = body.password;
  const fullName = body.fullName?.trim() || body.full_name?.trim();
  const role = body.role;
  const beatId = body.beatId || body.beat_id;

  if (!username || !password || !fullName || !role) {
    return c.json({ error: 'username, password, fullName, and role are required' }, 400);
  }

  const VALID_ROLES = [
    'OWNER', 'ADMIN', 'SALES_MANAGER', 'ACCOUNTANT',
    'WAREHOUSE', 'WAREHOUSE_MANAGER',
    'SALES', 'SALESPERSON',
    'DELIVERY', 'DELIVERY_EXECUTIVE',
    'RETAILER'
  ];
  if (!VALID_ROLES.includes(role)) {
    return c.json({ error: `Invalid role. Allowed: ${VALID_ROLES.join(', ')}` }, 400);
  }

  const normRole = normalizeRole(role);
  if (beatId) {
    const beat = await c.env.DB.prepare('SELECT company_id FROM beats WHERE id = ?').bind(beatId).first<{ company_id: string }>();
    if (beat && beat.company_id !== user.company_id) {
      return c.json({ error: 'Forbidden: beat belongs to another organization' }, 403);
    }
  }

  const passwordHash = bcrypt.hashSync(password, 10);
  const id = body.id || `user_${crypto.randomUUID().slice(0, 8)}`;
  const now = Date.now();

  const statements = [
    c.env.DB.prepare(
      `INSERT INTO users (id, company_id, username, password_hash, full_name, role, is_active, created_at)
       VALUES (?, ?, ?, ?, ?, ?, 1, ?)`
    ).bind(id, user.company_id, username, passwordHash, fullName, normRole, now),
    c.env.DB.prepare(
      `INSERT INTO organization_memberships (id, organization_id, user_id, role, is_active, membership_version, created_at)
       VALUES (?, ?, ?, ?, 1, 1, ?)`
    ).bind(`mem_${id}`, user.company_id, id, normRole, now),
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(crypto.randomUUID(), user.company_id, user.sub, 'EMPLOYEE_CREATED', id, `Created employee: ${fullName} (${normRole})`, now)
  ];

  if (normRole === 'SALES' && beatId) {
    statements.push(
      c.env.DB.prepare(
        `INSERT OR REPLACE INTO user_beat_assignments (user_id, beat_id, company_id, created_at)
         VALUES (?, ?, ?, ?)`
      ).bind(id, beatId, user.company_id, now)
    );
  }

  try {
    try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
    return c.json({ success: true, employee: { id, username, fullName, role, isActive: true, assignedBeats: beatId ? [beatId] : [] } });
  } catch (e: any) {
    if (e.message && e.message.includes('UNIQUE constraint')) {
      return c.json({ error: 'Username already exists' }, 409);
    }
    return c.json({ error: e.message || 'Failed to create employee' }, 500);
  }
});

app.put('/employees/:id/deactivate', authMiddleware, async (c) => {
  const user = c.get('user');
  if (normalizeRole(user.role) !== 'OWNER') {
    return c.json({ error: 'Permission denied: owner role required' }, 403);
  }

  const targetUserId = c.req.param('id');
  if (targetUserId === user.sub) {
    return c.json({ error: 'Cannot deactivate your own owner account' }, 400);
  }

  const now = Date.now();
  const statements = [
    // Deactivate ONLY the organization-specific membership; never globally disable a multi-org user.
    c.env.DB.prepare('UPDATE organization_memberships SET is_active = 0, membership_version = COALESCE(membership_version, 1) + 1 WHERE organization_id = ? AND user_id = ?')
      .bind(user.company_id, targetUserId),
    // Instantly revoke all active sessions for this employee in this organization
    c.env.DB.prepare('UPDATE sessions SET is_revoked = 1 WHERE user_id = ? AND company_id = ?')
      .bind(targetUserId, user.company_id),
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(crypto.randomUUID(), user.company_id, user.sub, 'EMPLOYEE_DEACTIVATED', targetUserId, 'Organization membership deactivated and sessions revoked', now)
  ];

  try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
  return c.json({ success: true });
});

app.put('/employees/:id/reset-password', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['OWNER', 'ADMIN'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied: owner or admin role required' }, 403);
  }

  const targetUserId = c.req.param('id');
  const body = await c.req.json().catch(() => ({}));
  const newPassword = body.password || body.newPassword;

  if (!newPassword || typeof newPassword !== 'string' || newPassword.length < 6) {
    return c.json({ error: 'New password must be at least 6 characters' }, 400);
  }

  // Ensure target user belongs to the same tenant company
  const targetUser = await c.env.DB.prepare('SELECT id, full_name, username, role FROM users WHERE id = ? AND company_id = ?')
    .bind(targetUserId, user.company_id).first<any>();
  if (!targetUser) {
    return c.json({ error: 'Employee not found in your organization' }, 404);
  }
  if (normalizeRole(user.role) !== 'OWNER' && normalizeRole(targetUser.role) === 'OWNER') {
    return c.json({ error: 'Forbidden: Admin cannot reset an Owner password' }, 403);
  }

  const passwordHash = bcrypt.hashSync(newPassword, 10);
  const now = Date.now();

  const statements = [
    c.env.DB.prepare('UPDATE users SET password_hash = ? WHERE id = ? AND company_id = ?')
      .bind(passwordHash, targetUserId, user.company_id),
    // Instantly revoke all active sessions for this employee
    c.env.DB.prepare('UPDATE sessions SET is_revoked = 1 WHERE user_id = ? AND company_id = ?')
      .bind(targetUserId, user.company_id),
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(crypto.randomUUID(), user.company_id, user.sub, 'EMPLOYEE_PASSWORD_RESET', targetUserId, `Password reset by ${user.role} and active sessions revoked`, now)
  ];

  try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
  return c.json({ success: true, message: 'Password reset and sessions revoked successfully' });
});

// ============================================================================
// SLICE C: SHOP VISITS & FIELD STOCK AUDITS
// ============================================================================

app.get('/beats', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'retailer:read')) {
    return c.json({ error: 'Permission denied' }, 403);
  }
  const { results } = await c.env.DB.prepare(
    `SELECT b.id, b.name, b.description, b.working_days AS workingDays, b.is_active AS isActive,
            (SELECT COUNT(*) FROM retailers r WHERE r.beat_id = b.id AND r.company_id = b.company_id AND r.is_active = 1) AS retailerCount,
            (SELECT GROUP_CONCAT(u.full_name) FROM user_beat_assignments uba JOIN users u ON uba.user_id = u.id WHERE uba.beat_id = b.id AND uba.company_id = b.company_id) AS assignedSalespeople
     FROM beats b
     WHERE b.company_id = ?
     ORDER BY b.name ASC`
  ).bind(user.company_id).all();

  const formatted = results.map((r: any) => ({
    id: r.id,
    name: r.name,
    description: r.description,
    workingDays: r.workingDays ? r.workingDays.split(',') : [],
    isActive: Boolean(r.isActive),
    retailerCount: r.retailerCount || 0,
    assignedSalespeople: r.assignedSalespeople ? r.assignedSalespeople.split(',') : []
  }));

  return c.json(formatted);
});

app.post('/beats', authMiddleware, async (c) => {
  const user = c.get('user');
  if (normalizeRole(user.role) !== 'OWNER') {
    return c.json({ error: 'Permission denied: owner role required' }, 403);
  }

  const body = await c.req.json();
  const id = body.id?.trim() || `BEAT-${crypto.randomUUID().slice(0, 6).toUpperCase()}`;
  const name = body.name?.trim();
  const description = body.description?.trim() || null;
  const workingDays = Array.isArray(body.workingDays) ? body.workingDays.join(',') : (body.workingDays || 'MON,TUE,WED,THU,FRI,SAT');
  const now = Date.now();

  if (!name) {
    return c.json({ error: 'Beat name is required' }, 400);
  }

  const existingBeat = await c.env.DB.prepare('SELECT company_id FROM beats WHERE id = ?').bind(id).first<{ company_id: string }>();
  if (existingBeat && existingBeat.company_id !== user.company_id) {
    return c.json({ error: 'Forbidden: beat ID belongs to another organization' }, 403);
  }

  await c.env.DB.prepare(
    `INSERT INTO beats (id, company_id, name, description, working_days, is_active, created_at)
     VALUES (?, ?, ?, ?, ?, 1, ?)
     ON CONFLICT(id) DO UPDATE SET name = excluded.name, description = excluded.description, working_days = excluded.working_days
     WHERE beats.company_id = excluded.company_id`
  ).bind(id, user.company_id, name, description, workingDays, now).run();

  return c.json({ success: true, beat: { id, name, description, workingDays: workingDays.split(','), isActive: true } });
});

app.post('/beats/:id/assign', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['OWNER', 'ADMIN'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied: owner or admin role required' }, 403);
  }

  const beatId = c.req.param('id');
  const body = await c.req.json();
  const userId = body.userId || body.user_id;

  if (!userId) {
    return c.json({ error: 'userId is required' }, 400);
  }

  const beat = await c.env.DB.prepare('SELECT id FROM beats WHERE id = ? AND company_id = ?')
    .bind(beatId, user.company_id).first();
  if (!beat) {
    return c.json({ error: 'Beat not found in organization' }, 404);
  }

  const targetUser = await c.env.DB.prepare('SELECT id, role FROM users WHERE id = ? AND company_id = ? AND is_active = 1')
    .bind(userId, user.company_id)
    .first<{ id: string; role: string }>();

  if (!targetUser || normalizeRole(targetUser.role) !== 'SALES') {
    return c.json({ error: 'Invalid or inactive salesperson in this company' }, 400);
  }

  await c.env.DB.prepare(
    'INSERT OR REPLACE INTO user_beat_assignments (user_id, beat_id, company_id, created_at) VALUES (?, ?, ?, ?)'
  ).bind(userId, beatId, user.company_id, Date.now()).run();

  return c.json({ success: true });
});

// ============================================================================
// FIELD SHIFTS & TEAM LOCATION TRACKING
// ============================================================================

app.get('/team/status', authMiddleware, async (c) => {
  const user = c.get('user');
  const normRole = normalizeRole(user.role);
  if (!['OWNER', 'ADMIN', 'SALES_MANAGER'].includes(normRole)) {
    return c.json({ error: 'Permission denied: owner, admin, or sales manager role required' }, 403);
  }

  const { results: employees } = await c.env.DB.prepare(
    `SELECT u.id, u.full_name AS fullName, u.role, u.is_active AS isActive,
            (SELECT GROUP_CONCAT(beat_id) FROM user_beat_assignments WHERE user_id = u.id AND company_id = u.company_id) AS assignedBeats
     FROM users u
     WHERE u.company_id = ? AND u.role IN ('SALESPERSON', 'SALES', 'DELIVERY_EXECUTIVE', 'DELIVERY', 'WAREHOUSE', 'INVENTORY', 'WAREHOUSE_MANAGER') AND u.is_active = 1
     ORDER BY u.full_name ASC`
  ).bind(user.company_id).all();

  const now = Date.now();
  const teamStatusList = [];

  for (const emp of employees as any[]) {
    const shift = await c.env.DB.prepare(
      'SELECT id, status, start_time AS startTime, end_time AS endTime FROM shifts WHERE user_id = ? AND company_id = ? ORDER BY start_time DESC LIMIT 1'
    ).bind(emp.id, user.company_id).first() as any;

    const lastLoc = await c.env.DB.prepare(
      'SELECT latitude, longitude, accuracy, timestamp FROM shift_locations WHERE user_id = ? AND company_id = ? ORDER BY timestamp DESC LIMIT 1'
    ).bind(emp.id, user.company_id).first() as any;

    let completedStops = 0;
    let totalStops = 0;

    if (emp.role === 'SALESPERSON' || emp.role === 'SALES') {
      const beatList = emp.assignedBeats ? emp.assignedBeats.split(',') : [];
      if (beatList.length > 0) {
        const total = await c.env.DB.prepare(
          `SELECT COUNT(*) AS count FROM retailers WHERE company_id = ? AND is_active = 1 AND beat_id IN (${beatList.map(() => '?').join(',')})`
        ).bind(user.company_id, ...beatList).first() as any;
        totalStops = total?.count || 0;
      }

      const completed = await c.env.DB.prepare(
        'SELECT COUNT(DISTINCT retailer_id) AS count FROM visits WHERE employee_id = ? AND company_id = ? AND check_in_time >= ?'
      ).bind(emp.id, user.company_id, now - 86400000).first() as any;
      completedStops = completed?.count || 0;
    } else {
      const assigned = await c.env.DB.prepare(
        "SELECT COUNT(*) AS total, SUM(CASE WHEN status = 'DELIVERED' THEN 1 ELSE 0 END) AS done FROM orders WHERE delivery_employee_id = ? AND company_id = ? AND status IN ('OUT_FOR_DELIVERY', 'DELIVERED')"
      ).bind(emp.id, user.company_id).first() as any;
      totalStops = assigned?.total || 0;
      completedStops = assigned?.done || 0;
    }

    const isStale = lastLoc ? (now - lastLoc.timestamp > 120000) : true;

    teamStatusList.push({
      id: emp.id,
      fullName: emp.fullName,
      role: emp.role,
      shiftStatus: shift?.status || 'OFF_SHIFT',
      shiftStartTime: shift?.startTime || null,
      shiftEndTime: shift?.endTime || null,
      lastLocation: lastLoc ? {
        latitude: lastLoc.latitude,
        longitude: lastLoc.longitude,
        accuracy: lastLoc.accuracy,
        timestamp: lastLoc.timestamp,
        isStale
      } : null,
      assignedBeats: emp.assignedBeats ? emp.assignedBeats.split(',') : [],
      completedStops,
      totalStops,
      lastSyncTime: lastLoc?.timestamp || shift?.startTime || null
    });
  }

  return c.json(teamStatusList);
});

// ============================================================================
// OWNER DAILY FIELD ACTIVITY REVIEW
// ============================================================================

app.get('/owner/visits/daily', authMiddleware, async (c) => {
  const user = c.get('user');
  const normRole = normalizeRole(user.role);
  if (!['OWNER', 'ADMIN', 'SALES_MANAGER'].includes(normRole)) {
    return c.json({ error: 'Permission denied: owner, admin, or sales manager role required' }, 403);
  }

  const dateParam = c.req.query('date');
  const targetDate = dateParam ? new Date(dateParam) : new Date();
  const startOfDay = new Date(targetDate.getFullYear(), targetDate.getMonth(), targetDate.getDate()).getTime();
  const endOfDay = startOfDay + 86400000;

  const { results: visits } = await c.env.DB.prepare(
    `SELECT v.id, v.retailer_id AS retailerId, r.name AS retailerName, r.beat_id AS beatId,
            v.employee_id AS employeeId, u.full_name AS employeeName,
            v.check_in_time AS checkInTime, v.check_out_time AS checkOutTime,
            v.duration_seconds AS durationSeconds, v.status, v.no_order_reason AS noOrderReason,
            v.notes, v.latitude, v.longitude, v.accuracy,
            r.latitude AS retailerLat, r.longitude AS retailerLng,
            (SELECT COUNT(*) FROM orders o WHERE o.retailer_id = v.retailer_id AND o.created_at BETWEEN v.check_in_time AND coalesce(v.check_out_time, v.check_in_time + 3600000)) AS ordersCount,
            (SELECT COUNT(*) FROM stock_checks sc WHERE sc.retailer_id = v.retailer_id AND sc.created_at BETWEEN v.check_in_time AND coalesce(v.check_out_time, v.check_in_time + 3600000)) AS stockChecksCount
     FROM visits v
     JOIN retailers r ON v.retailer_id = r.id
     JOIN users u ON v.employee_id = u.id
     WHERE v.company_id = ? AND v.check_in_time BETWEEN ? AND ?
     ORDER BY v.check_in_time DESC`
  ).bind(user.company_id, startOfDay, endOfDay).all();

  const formatted = visits.map((v: any) => {
    let locationDiscrepancy = false;
    if (v.latitude && v.longitude && v.retailerLat && v.retailerLng) {
      const dLat = (v.latitude - v.retailerLat) * 111000;
      const dLng = (v.longitude - v.retailerLng) * 111000 * Math.cos(v.retailerLat * Math.PI / 180);
      const distM = Math.sqrt(dLat * dLat + dLng * dLng);
      if (distM > 500) {
        locationDiscrepancy = true;
      }
    }
    return {
      ...v,
      locationDiscrepancy
    };
  });

  return c.json(formatted);
});

// ============================================================================
// FMCG ENTERPRISE: VAN SALES, KHATA LEDGERS & CREDIT POLICIES
// ============================================================================

app.post('/van-sales/orders', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'van_sales:create')) {
    return c.json({ error: 'Permission denied: current role cannot execute van sales' }, 403);
  }

  const rawBodyText = await c.req.text();
  let body: any;
  try {
    body = JSON.parse(rawBodyText);
  } catch {
    return c.json({ error: 'Invalid JSON body' }, 400);
  }

  const { order, items, paymentMethod = 'CASH', notes, isProvisional = false } = body;
  if (!order || !order.retailerId || !Array.isArray(items) || !items.length) {
    return c.json({ error: 'Invalid van sale request: retailerId and items required' }, 400);
  }

  const idempotencyKey = (
    c.req.header('Idempotency-Key') ||
    body.idempotencyKey ||
    body.idempotency_key ||
    order.idempotencyKey ||
    order.idempotency_key ||
    (typeof order.id === 'string' && order.id ? `idemp_${order.id}` : null)
  )?.trim();

  if (!idempotencyKey || typeof idempotencyKey !== 'string' || idempotencyKey.length < 6) {
    return c.json({ error: 'Valid idempotencyKey (minimum 6 characters) is required for van sales orders' }, 400);
  }

  const requestHash = await sha256Hex(rawBodyText);
  const existingRecord = await c.env.DB.prepare(
    'SELECT company_id, actor_id, operation, request_hash, response_body, response_status FROM idempotency_records WHERE key = ?'
  )
    .bind(idempotencyKey)
    .first<{ company_id: string; actor_id: string; operation: string; request_hash: string; response_body: string; response_status: number } | null>();

  if (existingRecord) {
    if (
      existingRecord.company_id !== user.company_id ||
      existingRecord.actor_id !== user.sub ||
      existingRecord.operation !== 'VAN_SALE_ORDER' ||
      existingRecord.request_hash !== requestHash
    ) {
      return c.json({ error: 'Idempotency conflict: key reused with differing actor, operation, or payload' }, 409);
    }
    return c.json(JSON.parse(existingRecord.response_body), existingRecord.response_status as any);
  }

  const tripId = order.tripId || body.tripId;
  if (!tripId) {
    return c.json({ error: 'Trip ID required for van sale stock allocation' }, 400);
  }

  // 1. Verify trip belongs to active organization
  const trip = await c.env.DB.prepare(
    'SELECT * FROM delivery_trips WHERE id = ? AND company_id = ?'
  ).bind(tripId, user.company_id).first<{ id: string; status: string; driver_user_id: string; salesperson_user_id?: string }>();

  if (!trip) {
    return c.json({ error: 'Delivery trip not found in this company' }, 404);
  }

  if (trip.status === 'COMPLETED' || trip.status === 'CANCELLED') {
    return c.json({ error: `Cannot execute van sales on ${trip.status.toLowerCase()} trip` }, 400);
  }

  // 2. Verify retailer belongs to company
  const retailer = await c.env.DB.prepare(
    'SELECT id, name, credit_limit_paise, outstanding_amount_paise, beat_id FROM retailers WHERE id = ? AND company_id = ?'
  ).bind(order.retailerId, user.company_id).first<{ id: string; name: string; credit_limit_paise: number; outstanding_amount_paise: number; beat_id: string }>();

  if (!retailer) {
    return c.json({ error: 'Retailer not found in this company' }, 404);
  }

  // Caller custody check: caller must be driver, trip salesperson, beat assigned, or owner/admin
  const normRole = normalizeRole(user.role);
  const isPrivileged = ['OWNER', 'ADMIN'].includes(normRole);
  const isDriver = trip.driver_user_id === user.sub;
  const isTripSales = trip.salesperson_user_id === user.sub;
  let isBeatAssigned = false;
  if (!isPrivileged && !isDriver && !isTripSales) {
    isBeatAssigned = await isSalespersonAssignedToRetailer(
      c.env.DB,
      user.company_id,
      user.sub,
      order.retailerId,
      retailer.beat_id
    );
  }

  if (!isPrivileged && !isDriver && !isTripSales && !isBeatAssigned) {
    return c.json({ error: 'Permission denied: caller is not authorized for this vehicle trip or beat' }, 403);
  }

  // 3. Re-validate prices, tax, discounts, and vehicle stock on the server
  const orderId = order.id || `van_ord_${Date.now()}_${Math.random().toString(36).substring(2, 6)}`;
  const now = Date.now();
  let computedTotalPaise = 0;
  const processedItems: any[] = [];
  const stockStatements: any[] = [];
  const seenProducts = new Set<string>();

  if (!isProvisional) {
    const hasDeductionsTable = await c.env.DB.prepare(
      "SELECT 1 FROM sqlite_master WHERE type='table' AND name='van_stock_deductions'"
    ).first().catch(() => null);
    const hasDeductionsGuard = await c.env.DB.prepare(
      "SELECT 1 FROM sqlite_master WHERE type='trigger' AND name='trg_van_stock_deduction_guard'"
    ).first().catch(() => null);
    const tableInfo = await c.env.DB.prepare(
      "PRAGMA table_info(van_stock_deductions)"
    ).all<{ name: string }>().catch(() => ({ results: [] }));
    const hasProductId = (tableInfo?.results || []).some(col => col.name === 'product_id');

    if (!hasDeductionsTable || !hasDeductionsGuard || !hasProductId) {
      return c.json({
        error: 'Operational failure: required zero-row deduction guard schema (migrations 0021 & 0022) is missing from database. Van sales rejected to prevent silent stock corruption.',
        code: 'SCHEMA_MIGRATION_REQUIRED'
      }, 503);
    }
  }

  for (const item of items) {
    if (!item || !item.productId || typeof item.productId !== 'string') {
      return c.json({ error: 'Invalid product item format' }, 400);
    }
    if (seenProducts.has(item.productId)) {
      return c.json({ error: `Duplicate product ${item.productId} in request items` }, 400);
    }
    seenProducts.add(item.productId);

    const qty = Number(item.quantity);
    if (!Number.isSafeInteger(qty) || qty <= 0 || qty > 100000) {
      return c.json({ error: `Invalid item quantity for product ${item.productId}` }, 400);
    }

    const product = await c.env.DB.prepare(
      'SELECT id, name, price_paise, is_active, hsn_code, gst_rate_bps, cess_rate_bps FROM products WHERE id = ? AND company_id = ?'
    ).bind(item.productId, user.company_id).first<any>();

    if (!product || product.is_active === 0) {
      return c.json({ error: `Product ${item.productId} not found or inactive` }, 400);
    }
    if (!product.hsn_code || product.gst_rate_bps === null || product.gst_rate_bps === undefined) {
      return c.json({ error: `Product "${product.name}" cannot be billed without HSN code and GST rate` }, 400);
    }

    // Server-enforced pricing: do not trust unvalidated client prices; use product's own GST rate (no default!)
    const pricePaise = product.price_paise;
    const gst = calculateGstBreakdown({
      pricePaise,
      quantity: qty,
      gstRate: Number(product.gst_rate_bps) / 100,
      cessRate: Number(product.cess_rate_bps ?? 0) / 100,
    });

    // Validate van stock allocations exist and satisfy quantity across FEFO batches
    const { results: allocations } = await c.env.DB.prepare(
      `SELECT vsa.id, vsa.allocated_qty, vsa.delivered_qty, vsa.batch_id, pb.expiry_date
       FROM van_stock_allocations vsa
       LEFT JOIN product_batches pb ON vsa.batch_id = pb.id
       WHERE vsa.trip_id = ? AND vsa.product_id = ? AND vsa.company_id = ? AND vsa.status IN ('ALLOCATED', 'IN_TRANSIT')
       ORDER BY CASE WHEN pb.expiry_date IS NOT NULL THEN pb.expiry_date ELSE 9999999999999 END ASC, vsa.created_at ASC`
    ).bind(tripId, item.productId, user.company_id).all<{ id: string; allocated_qty: number; delivered_qty: number; batch_id: string | null; expiry_date: number | null }>();

    if (!allocations || allocations.length === 0) {
      return c.json({
        error: `Product ${product.name} has no stock allocated to vehicle trip ${tripId}`
      }, 400);
    }

    const availableInVan = allocations.reduce((sum, a) => sum + Math.max(0, a.allocated_qty - a.delivered_qty), 0);
    if (availableInVan < qty) {
      return c.json({
        error: `Insufficient van stock for ${product.name}. Available: ${availableInVan}, Requested: ${qty}`
      }, 400);
    }

    // Only deduct stock if finalizing (not provisional)
    if (!isProvisional) {
      let remainingToDeduct = qty;
      for (const alloc of allocations) {
        if (remainingToDeduct <= 0) break;
        const availableInRow = alloc.allocated_qty - alloc.delivered_qty;
        if (availableInRow <= 0) continue;
        const deductFromRow = Math.min(remainingToDeduct, availableInRow);
        stockStatements.push(
          c.env.DB.prepare(
            `INSERT INTO van_stock_deductions (
              id, company_id, trip_id, allocation_id, order_id, product_id, quantity, created_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)`
          ).bind(
            `vsd_${crypto.randomUUID()}`, user.company_id, tripId, alloc.id, orderId, item.productId, deductFromRow, now
          )
        );
        remainingToDeduct -= deductFromRow;
      }
      if (remainingToDeduct > 0) {
        return c.json({
          error: `Allocation error: could not satisfy required quantity ${qty} for ${product.name}`
        }, 400);
      }
    }

    computedTotalPaise += (pricePaise * qty);
    processedItems.push({
      id: item.id || crypto.randomUUID(),
      productId: item.productId,
      quantity: qty,
      pricePaiseAtTime: pricePaise,
      gst
    });
  }

  // 4. Server-side credit policy evaluation
  let creditOverridePaise = 0;
  let overrideReason: string | null = null;
  if (paymentMethod === 'CREDIT') {
    const override = body.creditOverridePaise ?? 0;
    overrideReason = body.creditOverrideReason?.trim() || null;
    if (!Number.isSafeInteger(override) || override < 0 || override > 1000000000 || (override > 0 && (!canPerform(user.role, 'retailer:credit_override') || !overrideReason))) {
      return c.json({ error: 'Credit override requires authorized role, bounded amount and reason' }, 403);
    }
    creditOverridePaise = override;

    const creditEval = await evaluateCreditPolicy({
      db: c.env.DB,
      companyId: user.company_id,
      retailerId: order.retailerId,
      newOrderAmountPaise: computedTotalPaise,
      overridePaise: override,
      overrideReason: overrideReason || undefined,
      userId: user.sub,
      userRole: user.role
    });

    if (!creditEval.allowed) {
      return c.json({ error: creditEval.error || 'Van sale blocked by credit policy' }, 400);
    }
  }

  const status = isProvisional ? 'SUBMITTED' : 'DELIVERED';
  const invoiceId = `inv_${crypto.randomUUID()}`;

  const statements: any[] = [
    c.env.DB.prepare(
      `INSERT INTO orders (
        id, company_id, retailer_id, employee_id, status, total_amount_paise,
        delivered_amount_paise, payment_method, trip_id, van_trip_id, is_van_sale, is_provisional,
        credit_override_paise, credit_override_reason, credit_override_by, notes, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
    ).bind(
      orderId, user.company_id, order.retailerId, user.sub, status, computedTotalPaise,
      status === 'DELIVERED' ? computedTotalPaise : 0, paymentMethod, tripId, tripId, 1, isProvisional ? 1 : 0,
      creditOverridePaise, overrideReason, creditOverridePaise > 0 ? user.sub : null,
      notes || (isProvisional ? 'Provisional Van Order' : 'Direct Van Sale Spot-Bill'), now, now
    ),
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(
      crypto.randomUUID(), user.company_id, user.sub, isProvisional ? 'VAN_PROVISIONAL_ORDER_CREATED' : 'VAN_SALE_EXECUTED', orderId,
      `Trip: ${tripId}, Retailer: ${retailer.name}, Amount: ${computedTotalPaise} paise, Status: ${status}, Payment: ${paymentMethod}, Provisional: ${isProvisional}`, now
    )
  ];

  if (creditOverridePaise > 0) {
    statements.push(
      c.env.DB.prepare(
        `INSERT INTO credit_overrides (id, company_id, retailer_id, order_id, override_amount_paise, exposure_at_time_paise, credit_limit_paise, authorized_by, reason, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
      ).bind(
        `co_${crypto.randomUUID()}`, user.company_id, order.retailerId, orderId, creditOverridePaise,
        retailer.outstanding_amount_paise, retailer.credit_limit_paise, user.sub, overrideReason || 'Authorized credit override', now
      )
    );
  }

  for (const item of processedItems) {
    statements.push(
      c.env.DB.prepare(
        `INSERT INTO order_items (
          id, order_id, product_id, quantity, free_quantity, price_paise_at_time, is_picked, delivered_quantity
        ) VALUES (?, ?, ?, ?, 0, ?, 1, ?)`
      ).bind(item.id, orderId, item.productId, item.quantity, item.pricePaiseAtTime, status === 'DELIVERED' ? item.quantity : 0)
    );
  }

  // Stock updates on allocated van (only if finalized)
  if (!isProvisional) {
    statements.push(...stockStatements);

    if (paymentMethod === 'CREDIT') {
      statements.push(
        c.env.DB.prepare(
          'UPDATE retailers SET outstanding_amount_paise = outstanding_amount_paise + ? WHERE id = ? AND company_id = ?'
        ).bind(computedTotalPaise, order.retailerId, user.company_id)
      );
    }

    statements.push(
      c.env.DB.prepare(
        'INSERT INTO invoices (id, order_id, company_id, retailer_id, total_amount_paise, status, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)'
      ).bind(invoiceId, orderId, user.company_id, order.retailerId, computedTotalPaise, paymentMethod === 'CREDIT' ? 'ISSUED' : 'PAID', now)
    );

    try {
      const hasRetailerLedgers = await c.env.DB.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='retailer_ledgers'").first();
      if (hasRetailerLedgers) {
        statements.push(
          c.env.DB.prepare(
            `INSERT INTO retailer_ledgers (
              id, company_id, retailer_id, entry_type, reference_id, amount_paise, running_balance_paise, notes, created_by, created_at
            )
            SELECT ?, ?, ?, ?, ?, ?, outstanding_amount_paise, ?, ?, ?
            FROM retailers WHERE id = ? AND company_id = ?`
          ).bind(
            `rl_${crypto.randomUUID()}`, user.company_id, order.retailerId,
            paymentMethod === 'CREDIT' ? 'INVOICE_DEBIT' : 'PAYMENT_CREDIT', orderId,
            computedTotalPaise, `Van Sale Spot-Bill (${paymentMethod})`, user.sub, now,
            order.retailerId, user.company_id
          )
        );
      }
    } catch {
      // Table existence fallback
    }
  }

  // Idempotency record storage
  const responsePayload = {
    success: true,
    orderId,
    status,
    totalAmountPaise: computedTotalPaise,
    isProvisional
  };

  statements.push(
    c.env.DB.prepare(
      'INSERT INTO idempotency_records (key, company_id, actor_id, operation, request_hash, response_body, response_status, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)'
    ).bind(idempotencyKey, user.company_id, user.sub, 'VAN_SALE_ORDER', requestHash, JSON.stringify(responsePayload), 200, now)
  );

  try {
    try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
    return c.json(responsePayload);
  } catch (e: any) {
    console.error(JSON.stringify({ event: 'van_sale_execution_failed', error: e?.message || String(e) }));
    const existing = await c.env.DB.prepare('SELECT * FROM idempotency_records WHERE key = ?')
      .bind(idempotencyKey).first<any>();
    if (existing) {
      if (existing.company_id !== user.company_id || existing.actor_id !== user.sub || existing.operation !== 'VAN_SALE_ORDER' || existing.request_hash !== requestHash) {
        return c.json({ error: 'Idempotency conflict: key reused with differing actor, operation, or payload' }, 409);
      }
      return c.json(JSON.parse(existing.response_body), existing.response_status);
    }
    const errMsg = e?.message || String(e);
    if (errMsg.includes('Retailer not found')) {
      return c.json({
        error: 'Retailer not found or does not belong to active organization.',
        code: 'RETAILER_NOT_FOUND'
      }, 404);
    }
    if (errMsg.includes('Credit exposure exceeds limit')) {
      return c.json({
        error: 'Van sale rejected by database credit guard: retailer credit exposure limit exceeded.',
        code: 'CREDIT_LIMIT_BREACH'
      }, 409);
    }
    if (errMsg.includes('Van stock delivered quantity cannot exceed') || errMsg.includes('Cannot deliver from inactive or reconciled') || errMsg.includes('VAN_STOCK_EXHAUSTED') || errMsg.includes('VAN_ALLOCATION_NOT_FOUND') || errMsg.includes('VAN_ALLOCATION_INACTIVE') || errMsg.includes('Insufficient van stock on allocation row') || errMsg.includes('Van stock allocation not found') || errMsg.includes('Van stock allocation is not active')) {
      return c.json({
        error: 'Van sale rejected by vehicle stock allocation guard: insufficient or inactive allocated stock.',
        code: 'VAN_STOCK_BREACH'
      }, 409);
    }
    if (errMsg.includes('UNIQUE constraint failed')) {
      return c.json({
        error: 'Van sale rejected: duplicate transaction detected or allocation already consumed.',
        code: 'DUPLICATE_DEDUCTION_CONFLICT'
      }, 409);
    }
    if (errMsg.includes('Total deduction quantity exceeds order item quantity')) {
      return c.json({
        error: 'Van sale rejected: stock deduction quantity exceeds order item quantity.',
        code: 'ORDER_ITEM_QUANTITY_BREACH'
      }, 409);
    }
    return c.json({ error: 'Van sale execution failed: verify vehicle stock allocation and credit limits.', code: 'VAN_SALE_FAILED' }, 409);
  }
});

app.post('/van-sales/orders/:id/confirm', authMiddleware, async (c) => {
  const user = c.get('user');
  const normRole = normalizeRole(user.role);
  if (!canPerform(user.role, 'van_sales:confirm') && !canPerform(user.role, 'van_sales:create') && !['OWNER', 'ADMIN'].includes(normRole)) {
    return c.json({ error: 'Permission denied: role not authorized to confirm van sales' }, 403);
  }

  // 1. Verify active tenant membership
  const tenantCheck = await verifyTenantMembership(c.env.DB, user.sub, user.company_id);
  if (!tenantCheck.isMember) {
    return c.json({ error: 'Access denied: inactive or invalid organization membership' }, 403);
  }

  const orderId = c.req.param('id');
  const rawBodyText = await c.req.text().catch(() => '{}');
  let body: any = {};
  try {
    body = JSON.parse(rawBodyText || '{}');
  } catch {
    body = {};
  }

  // 2. Fetch order and check tenant & van sale status
  const order = await c.env.DB.prepare(
    'SELECT * FROM orders WHERE id = ? AND company_id = ?'
  ).bind(orderId, user.company_id).first<any>();

  if (!order) {
    return c.json({ error: 'Order not found in this organization' }, 404);
  }

  if (order.is_van_sale !== 1) {
    return c.json({ error: 'Cannot confirm order: not a van sales order' }, 400);
  }

  // Idempotency: if already delivered/confirmed, return success immediately
  if (order.status === 'DELIVERED') {
    return c.json({
      success: true,
      idempotent: true,
      orderId,
      status: 'DELIVERED',
      totalAmountPaise: order.total_amount_paise,
      isProvisional: false,
      message: 'Van sale order is already confirmed and delivered'
    });
  }

  if (order.status !== 'SUBMITTED') {
    return c.json({
      error: `Cannot confirm van sales order with status '${order.status}'. Order must be in SUBMITTED status.`
    }, 400);
  }

  // 3. Mandatory / verified idempotency key
  const idempotencyKey = (
    c.req.header('Idempotency-Key') ||
    body.idempotencyKey ||
    body.idempotency_key ||
    `confirm_${orderId}`
  )?.trim();

  const requestHash = await sha256Hex(rawBodyText || orderId);
  const existingRecord = await c.env.DB.prepare(
    'SELECT company_id, actor_id, operation, request_hash, response_body, response_status FROM idempotency_records WHERE key = ?'
  ).bind(idempotencyKey).first<any>();

  if (existingRecord) {
    if (
      existingRecord.company_id !== user.company_id ||
      existingRecord.actor_id !== user.sub ||
      existingRecord.operation !== 'VAN_SALE_CONFIRM' ||
      existingRecord.request_hash !== requestHash
    ) {
      return c.json({ error: 'Idempotency conflict: key reused with differing actor, operation, or payload' }, 409);
    }
    return c.json(JSON.parse(existingRecord.response_body), existingRecord.response_status);
  }

  // 4. Validate trip & caller custody
  const tripId = order.trip_id || order.van_trip_id;
  if (!tripId) {
    return c.json({ error: 'Provisional van sale lacks vehicle trip reference' }, 400);
  }

  const trip = await c.env.DB.prepare(
    'SELECT id, status, driver_user_id, salesperson_user_id FROM delivery_trips WHERE id = ? AND company_id = ?'
  ).bind(tripId, user.company_id).first<any>();

  if (!trip) {
    return c.json({ error: 'Associated vehicle delivery trip not found in this company' }, 404);
  }

  if (trip.status === 'COMPLETED' || trip.status === 'CANCELLED') {
    return c.json({ error: `Cannot confirm van sales on ${trip.status.toLowerCase()} trip` }, 400);
  }

  const isPrivileged = ['OWNER', 'ADMIN'].includes(normRole);
  const isDriver = trip.driver_user_id === user.sub;
  const isTripSales = trip.salesperson_user_id === user.sub;
  let isBeatAssigned = false;
  if (!isPrivileged && !isDriver && !isTripSales) {
    const retailer = await c.env.DB.prepare(
      'SELECT beat_id FROM retailers WHERE id = ? AND company_id = ?'
    ).bind(order.retailer_id, user.company_id).first<{ beat_id: string }>();
    if (retailer) {
      isBeatAssigned = await isSalespersonAssignedToRetailer(
        c.env.DB,
        user.company_id,
        user.sub,
        order.retailer_id,
        retailer.beat_id
      );
    }
  }

  if (!isPrivileged && !isDriver && !isTripSales && !isBeatAssigned) {
    return c.json({ error: 'Permission denied: caller is not authorized for this vehicle trip or beat' }, 403);
  }

  // 5. Fetch items, revalidate catalog & check vehicle stock
  const { results: items } = await c.env.DB.prepare(
    'SELECT * FROM order_items WHERE order_id = ?'
  ).bind(orderId).all<any>();

  if (!items || items.length === 0) {
    return c.json({ error: 'No order items found for this van sale' }, 400);
  }

  const stockStatements: any[] = [];
  const now = Date.now();
  const hasDeductionsTable = await c.env.DB.prepare(
    "SELECT 1 FROM sqlite_master WHERE type='table' AND name='van_stock_deductions'"
  ).first().catch(() => null);
  const hasDeductionsGuard = await c.env.DB.prepare(
    "SELECT 1 FROM sqlite_master WHERE type='trigger' AND name='trg_van_stock_deduction_guard'"
  ).first().catch(() => null);
  const tableInfo = await c.env.DB.prepare(
    "PRAGMA table_info(van_stock_deductions)"
  ).all<{ name: string }>().catch(() => ({ results: [] }));
  const hasProductId = (tableInfo?.results || []).some(col => col.name === 'product_id');

  if (!hasDeductionsTable || !hasDeductionsGuard || !hasProductId) {
    return c.json({
      error: 'Operational failure: required zero-row deduction guard schema (migrations 0021 & 0022) is missing from database. Van sales confirmation rejected to prevent silent stock corruption.',
      code: 'SCHEMA_MIGRATION_REQUIRED'
    }, 503);
  }

  for (const item of items) {
    const qty = Number(item.quantity);
    if (!Number.isSafeInteger(qty) || qty <= 0) {
      return c.json({ error: `Invalid item quantity for product ${item.product_id}` }, 400);
    }

    const product = await c.env.DB.prepare(
      'SELECT id, name, is_active FROM products WHERE id = ? AND company_id = ?'
    ).bind(item.product_id, user.company_id).first<any>();

    if (!product || product.is_active === 0) {
      return c.json({ error: `Product ${item.product_id} is inactive or not found` }, 400);
    }

    // Query active allocations ordered by FEFO expiry date
    const { results: allocations } = await c.env.DB.prepare(
      `SELECT vsa.id, vsa.allocated_qty, vsa.delivered_qty, vsa.batch_id, pb.expiry_date
       FROM van_stock_allocations vsa
       LEFT JOIN product_batches pb ON vsa.batch_id = pb.id
       WHERE vsa.trip_id = ? AND vsa.product_id = ? AND vsa.company_id = ? AND vsa.status IN ('ALLOCATED', 'IN_TRANSIT')
       ORDER BY CASE WHEN pb.expiry_date IS NOT NULL THEN pb.expiry_date ELSE 9999999999999 END ASC, vsa.created_at ASC`
    ).bind(tripId, item.product_id, user.company_id).all<{ id: string; allocated_qty: number; delivered_qty: number; batch_id: string | null; expiry_date: number | null }>();

    const availableInVan = (allocations || []).reduce((sum, a) => sum + Math.max(0, a.allocated_qty - a.delivered_qty), 0);
    if (availableInVan < qty) {
      // Record auditable trip stock discrepancy (Task 4)
      await c.env.DB.prepare(
        'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
      ).bind(
        crypto.randomUUID(),
        user.company_id,
        user.sub,
        'VAN_STOCK_DISCREPANCY',
        orderId,
        `Stock validation failure on trip ${tripId}: Product ${product.name} (${item.product_id}) requires ${qty}, but van available is only ${availableInVan}. Sale preserved in SUBMITTED state.`,
        now
      ).run().catch(() => {});

      return c.json({
        error: `Van stock discrepancy for product ${product.name}: required ${qty}, available ${availableInVan}. Sale preserved offline in SUBMITTED state for supervisor reconciliation.`,
        code: 'VAN_STOCK_DEFICIT',
        orderId,
        productId: item.product_id,
        requiredQuantity: qty,
        availableQuantity: availableInVan,
        tripId
      }, 409);
    }

    let remainingToDeduct = qty;
    for (const alloc of allocations) {
      if (remainingToDeduct <= 0) break;
      const availableInRow = alloc.allocated_qty - alloc.delivered_qty;
      if (availableInRow <= 0) continue;
      const deductFromRow = Math.min(remainingToDeduct, availableInRow);
      stockStatements.push(
        c.env.DB.prepare(
          `INSERT INTO van_stock_deductions (
            id, company_id, trip_id, allocation_id, order_id, product_id, quantity, created_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)`
        ).bind(
          `vsd_${crypto.randomUUID()}`, user.company_id, tripId, alloc.id, orderId, item.product_id, deductFromRow, now
        )
      );
      remainingToDeduct -= deductFromRow;
    }
  }

  // 6. Credit policy revalidation (for credit sales)
  if (order.payment_method === 'CREDIT') {
    // When order was created in SUBMITTED, trigger reserve_order_credit reserved order.total_amount_paise.
    // To prevent double-counting during confirmation, evaluate credit with newOrderAmountPaise = 0
    const creditEval = await evaluateCreditPolicy({
      db: c.env.DB,
      companyId: user.company_id,
      retailerId: order.retailer_id,
      newOrderAmountPaise: 0,
      overridePaise: order.credit_override_paise || 0,
      overrideReason: order.credit_override_reason || undefined,
      userId: user.sub,
      userRole: user.role
    });

    if (!creditEval.allowed) {
      return c.json({
        error: creditEval.error || 'Van sale confirmation blocked by credit policy',
        code: 'CREDIT_POLICY_BREACH',
        orderId
      }, 400);
    }
  }

  // 7. Compose atomic batch
  const invoiceId = `inv_${crypto.randomUUID()}`;
  const statements: any[] = [
    // 1. Transition order: SUBMITTED -> DELIVERED (trigger trg_order_status_transition_guard protects valid transition)
    c.env.DB.prepare(
      `UPDATE orders
       SET status = 'DELIVERED', delivered_amount_paise = total_amount_paise, is_provisional = 0, updated_at = ?
       WHERE id = ? AND company_id = ?`
    ).bind(now, orderId, user.company_id),

    // 2. Consume vehicle stock allocations
    ...stockStatements,

    // 3. Mark delivered quantities on order items
    c.env.DB.prepare(
      'UPDATE order_items SET delivered_quantity = quantity WHERE order_id = ?'
    ).bind(orderId),

    // 4. Issue invoice
    c.env.DB.prepare(
      `INSERT INTO invoices (id, order_id, company_id, retailer_id, total_amount_paise, status, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?)`
    ).bind(invoiceId, orderId, user.company_id, order.retailer_id, order.total_amount_paise, order.payment_method === 'CREDIT' ? 'ISSUED' : 'PAID', now),

    // 5. Audit log
    c.env.DB.prepare(
      'INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp) VALUES (?, ?, ?, ?, ?, ?, ?)'
    ).bind(
      crypto.randomUUID(),
      user.company_id,
      user.sub,
      'VAN_SALE_CONFIRMED',
      orderId,
      `Provisional van sale confirmed. Trip: ${tripId}, Retailer: ${order.retailer_id}, Amount: ${order.total_amount_paise} paise, Invoice: ${invoiceId}`,
      now
    )
  ];

  // 6. Financial ledger postings for credit sales
  if (order.payment_method === 'CREDIT') {
    statements.push(
      c.env.DB.prepare(
        'UPDATE retailers SET outstanding_amount_paise = outstanding_amount_paise + ? WHERE id = ? AND company_id = ?'
      ).bind(order.total_amount_paise, order.retailer_id, user.company_id)
    );

    try {
      const hasRetailerLedgers = await c.env.DB.prepare("SELECT 1 FROM sqlite_master WHERE type='table' AND name='retailer_ledgers'").first();
      if (hasRetailerLedgers) {
        statements.push(
          c.env.DB.prepare(
            `INSERT INTO retailer_ledgers (
              id, company_id, retailer_id, entry_type, reference_id, amount_paise, running_balance_paise, notes, created_by, created_at
            )
            SELECT ?, ?, ?, 'INVOICE_DEBIT', ?, ?, outstanding_amount_paise, ?, ?, ?
            FROM retailers WHERE id = ? AND company_id = ?`
          ).bind(
            `rl_${crypto.randomUUID()}`, user.company_id, order.retailer_id,
            orderId, order.total_amount_paise, `Confirmed Van Sale (${order.payment_method})`,
            user.sub, now, order.retailer_id, user.company_id
          )
        );
      }
    } catch {
      // Fallback
    }
  }

  // 7. Store idempotency record
  const responsePayload = {
    success: true,
    orderId,
    status: 'DELIVERED',
    totalAmountPaise: order.total_amount_paise,
    invoiceId,
    isProvisional: false,
    message: 'Provisional van sale successfully confirmed and settled'
  };

  statements.push(
    c.env.DB.prepare(
      'INSERT INTO idempotency_records (key, company_id, actor_id, operation, request_hash, response_body, response_status, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)'
    ).bind(idempotencyKey, user.company_id, user.sub, 'VAN_SALE_CONFIRM', requestHash, JSON.stringify(responsePayload), 200, now)
  );

  // 8. Execute batch atomically
  try {
    try {
    await c.env.DB.batch(statements);
  } catch (err: any) {
    const msg = String(err?.message || err);
    if (msg.includes('DUPLICATE_RETAILER_PHONE')) {
      return c.json({ error: 'A retailer with this contact number already exists in this organization' }, 409);
    }
    throw err;
  }
    return c.json(responsePayload);
  } catch (e: any) {
    const errMsg = e?.message || String(e);
    console.error(JSON.stringify({ event: 'van_sale_confirm_failed', orderId, error: errMsg }));

    const currentOrder = await c.env.DB.prepare('SELECT status FROM orders WHERE id = ? AND company_id = ?')
      .bind(orderId, user.company_id).first<any>();
    if (currentOrder && currentOrder.status === 'DELIVERED') {
      const existing = await c.env.DB.prepare(
        'SELECT response_body, response_status FROM idempotency_records WHERE key = ?'
      ).bind(idempotencyKey).first<any>();
      if (existing) {
        return c.json(JSON.parse(existing.response_body), existing.response_status);
      }
      return c.json({
        success: true,
        idempotent: true,
        orderId,
        status: 'DELIVERED',
        totalAmountPaise: order.total_amount_paise
      });
    }

    if (errMsg.includes('not in OUT_FOR_DELIVERY state') || errMsg.includes('not in valid precursor state')) {
      return c.json({
        error: 'Order status transition rejected by database guard: provisional van-sales confirmation requires forward migration 0020 to be applied.',
        code: 'TRIGGER_GUARD_ABORT',
        orderId
      }, 409);
    }

    if (errMsg.includes('delivered quantity cannot exceed') || errMsg.includes('CHECK constraint failed') || errMsg.includes('VAN_STOCK_EXHAUSTED') || errMsg.includes('VAN_ALLOCATION_NOT_FOUND') || errMsg.includes('VAN_ALLOCATION_INACTIVE') || errMsg.includes('Insufficient van stock on allocation row') || errMsg.includes('Van stock allocation not found') || errMsg.includes('Van stock allocation is not active')) {
      return c.json({
        error: 'Van stock allocation check failed: stock was concurrently consumed or exceeded vehicle allocation.',
        code: 'STOCK_ALLOCATION_ABORT',
        orderId
      }, 409);
    }

    if (errMsg.includes('UNIQUE constraint failed')) {
      return c.json({
        error: 'Confirmation rejected: duplicate deduction or invoice conflict detected.',
        code: 'DUPLICATE_CONFIRM_CONFLICT',
        orderId
      }, 409);
    }

    if (errMsg.includes('Total deduction quantity exceeds order item quantity')) {
      return c.json({
        error: 'Confirmation rejected: stock deduction quantity exceeds order item quantity.',
        code: 'ORDER_ITEM_QUANTITY_BREACH',
        orderId
      }, 409);
    }

    return c.json({
      error: 'Provisional van sale confirmation failed. Please retry or contact supervisor.',
      code: 'CONFIRMATION_FAILED',
      orderId
    }, 409);
  }
});

app.get('/retailers/:id/ledger', authMiddleware, async (c) => {
  const user = c.get('user');
  const retailerId = c.req.param('id');
  const normRole = normalizeRole(user.role);
  let isOwnRetailer = false;
  if (normRole === 'RETAILER') {
    const authRetId = await resolveRetailerIdForUser(c.env.DB, user.company_id, user.sub);
    isOwnRetailer = (authRetId === retailerId);
  }
  if (!canPerform(user.role, 'retailer:read') && !isOwnRetailer) {
    return c.json({ error: 'Permission denied' }, 403);
  }

  const retailer = await c.env.DB.prepare(
    'SELECT id, name, credit_limit_paise AS creditLimitPaise, outstanding_amount_paise AS outstandingAmountPaise FROM retailers WHERE id = ? AND company_id = ?'
  ).bind(retailerId, user.company_id).first();

  if (!retailer) return c.json({ error: 'Retailer not found' }, 404);

  let ledgerEntries: any[] = [];
  try {
    const { results } = await c.env.DB.prepare(
      `SELECT id, entry_type AS entryType, reference_id AS referenceId, amount_paise AS amountPaise,
              running_balance_paise AS runningBalancePaise, notes, created_at AS createdAt
       FROM retailer_ledgers
       WHERE retailer_id = ? AND company_id = ?
       ORDER BY created_at DESC LIMIT 100`
    ).bind(retailerId, user.company_id).all();
    ledgerEntries = results || [];
  } catch {
    // Fallback to payment_ledger
    const { results } = await c.env.DB.prepare(
      `SELECT id, entry_type AS entryType, order_id AS referenceId, amount_paise AS amountPaise,
              balance_after_paise AS runningBalancePaise, payment_method AS notes, created_at AS createdAt
       FROM payment_ledger
       WHERE retailer_id = ? AND company_id = ?
       ORDER BY created_at DESC LIMIT 100`
    ).bind(retailerId, user.company_id).all();
    ledgerEntries = results || [];
  }

  return c.json({
    retailer,
    ledger: ledgerEntries
  });
});

app.get('/credit-policy', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'retailer:read')) {
    return c.json({ error: 'Permission denied' }, 403);
  }
  try {
    const policy = await c.env.DB.prepare(
      'SELECT id, company_id, policy_mode, max_overdue_days, max_overdue_invoices, allow_sales_override, require_override_reason FROM credit_policies WHERE company_id = ?'
    ).bind(user.company_id).first();
    return c.json({ policy: policy || { policy_mode: 'HARD_STOP', max_overdue_days: 30, max_overdue_invoices: 2 } });
  } catch {
    return c.json({ policy: { policy_mode: 'HARD_STOP', max_overdue_days: 30, max_overdue_invoices: 2 } });
  }
});

app.put('/credit-policy', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'retailer:credit_override') && user.role !== 'OWNER' && user.role !== 'ADMIN') {
    return c.json({ error: 'Permission denied: owner or admin role required to update credit policy' }, 403);
  }

  const body = await c.req.json();
  const policyMode = body.policyMode || body.policy_mode || 'HARD_STOP';
  const maxOverdueDays = Number(body.maxOverdueDays ?? body.max_overdue_days ?? 30);
  const maxOverdueInvoices = Number(body.maxOverdueInvoices ?? body.max_overdue_invoices ?? 2);

  if (!['HARD_STOP', 'WARNING_ONLY', 'APPROVAL_REQUIRED'].includes(policyMode)) {
    return c.json({ error: 'Invalid policy_mode. Must be HARD_STOP, WARNING_ONLY, or APPROVAL_REQUIRED' }, 400);
  }

  const now = Date.now();
  try {
    await c.env.DB.prepare(
      `INSERT INTO credit_policies (id, company_id, policy_mode, max_overdue_days, max_overdue_invoices, allow_sales_override, require_override_reason, created_at, updated_at)
       VALUES (?, ?, ?, ?, ?, 0, 1, ?, ?)
       ON CONFLICT(company_id) DO UPDATE SET policy_mode = excluded.policy_mode, max_overdue_days = excluded.max_overdue_days, max_overdue_invoices = excluded.max_overdue_invoices, updated_at = excluded.updated_at`
    ).bind(`cp_${user.company_id}`, user.company_id, policyMode, maxOverdueDays, maxOverdueInvoices, now, now).run();
    return c.json({ success: true, policy: { policy_mode: policyMode, max_overdue_days: maxOverdueDays, max_overdue_invoices: maxOverdueInvoices } });
  } catch (e: any) {
    return c.json({ error: e.message || 'Failed to update credit policy' }, 500);
  }
});

// ============================================================================
// ACCOUNTANT & GST ENDPOINTS
// ============================================================================

app.get('/accounting/summary', authMiddleware, async (c) => {
  const user = c.get('user');
  const normRole = normalizeRole(user.role);
  if (!['OWNER', 'ADMIN', 'ACCOUNTANT'].includes(normRole)) {
    return c.json({ error: 'Permission denied: owner, admin, or accountant role required' }, 403);
  }

  const salesRow = await c.env.DB.prepare(
    "SELECT COALESCE(SUM(total_amount_paise), 0) AS total_booked_paise, COALESCE(SUM(CASE WHEN status IN ('DELIVERED', 'PARTIALLY_DELIVERED') THEN delivered_amount_paise ELSE 0 END), 0) AS total_delivered_paise, COUNT(*) AS order_count FROM orders WHERE company_id = ?"
  ).bind(user.company_id).first<any>();

  const deliveredPaise = Number(salesRow?.total_delivered_paise || 0);
  // Aggregate actual tax recorded on issued GST invoices (never apply a fake flat 18% rate!)
  const invTaxRow = await c.env.DB.prepare(
    `SELECT COALESCE(SUM(taxable_paise), 0) AS taxable_paise,
            COALESCE(SUM(cgst_paise), 0) AS cgst_paise,
            COALESCE(SUM(sgst_paise), 0) AS sgst_paise,
            COALESCE(SUM(igst_paise), 0) AS igst_paise,
            COALESCE(SUM(cess_paise), 0) AS cess_paise
     FROM gst_invoices WHERE company_id = ? AND status = 'ISSUED'`
  ).bind(user.company_id).first<any>();
  const taxablePaise = Number(invTaxRow?.taxable_paise || 0);
  const cgstPaise = Number(invTaxRow?.cgst_paise || 0);
  const sgstPaise = Number(invTaxRow?.sgst_paise || 0);
  const igstPaise = Number(invTaxRow?.igst_paise || 0);
  const cessPaise = Number(invTaxRow?.cess_paise || 0);
  const totalTaxPaise = cgstPaise + sgstPaise + igstPaise + cessPaise;

  const udhaarRow = await c.env.DB.prepare(
    "SELECT COALESCE(SUM(outstanding_amount_paise), 0) AS total_outstanding_paise, COUNT(*) AS active_retailers FROM retailers WHERE company_id = ? AND is_active = 1"
  ).bind(user.company_id).first<any>();

  const cashRow = await c.env.DB.prepare(
    "SELECT COALESCE(SUM(CASE WHEN entry_type='CASH_PAYMENT' THEN amount_paise WHEN entry_type='CASH_REVERSAL' THEN -amount_paise ELSE 0 END), 0) AS net_cash_paise FROM payment_ledger WHERE company_id = ?"
  ).bind(user.company_id).first<any>();

  return c.json({
    companyId: user.company_id,
    bookedSalesPaise: Number(salesRow?.total_booked_paise || 0),
    deliveredSalesPaise: deliveredPaise,
    orderCount: Number(salesRow?.order_count || 0),
    gst: {
      source: 'ISSUED_GST_INVOICES',
      taxableAmountPaise: taxablePaise,
      cgstPaise,
      sgstPaise,
      igstPaise,
      cessPaise,
      totalTaxPaise
    },
    outstandingReceivablesPaise: Number(udhaarRow?.total_outstanding_paise || 0),
    activeRetailers: Number(udhaarRow?.active_retailers || 0),
    netCashCollectedPaise: Number(cashRow?.net_cash_paise || 0)
  });
});

app.post('/accounting/gst-calculate', authMiddleware, async (c) => {
  const user = c.get('user');
  if (!['OWNER', 'ADMIN', 'ACCOUNTANT', 'SALES', 'SALES_MANAGER'].includes(normalizeRole(user.role))) {
    return c.json({ error: 'Permission denied' }, 403);
  }
  const body = await c.req.json().catch(() => ({}));
  const items: any[] = Array.isArray(body?.items) ? body.items : [];
  const isInterState = Boolean(body?.isInterState);

  let totalTaxable = 0;
  let totalCgst = 0;
  let totalSgst = 0;
  let totalIgst = 0;
  let grandTotal = 0;

  for (const it of items) {
    if (it.gstRate === undefined || it.gstRate === null || it.gstRate === '' || !Number.isFinite(Number(it.gstRate))) {
      return c.json({ error: `MISSING_GST_RATE: explicit gstRate is required for product ${it.productId ?? it.name ?? ''}` }, 400);
    }
  }

  const lines = items.map((it: any) => {
    const pricePaise = Number(it.pricePaise || 0);
    const qty = Number(it.quantity || 1);
    const rate = Number(it.gstRate);
    const lineGst = calculateGstBreakdown({
      pricePaise,
      quantity: qty,
      gstRate: rate,
      isInterState
    });

    totalTaxable += lineGst.taxableAmountPaise;
    totalCgst += lineGst.cgstAmountPaise;
    totalSgst += lineGst.sgstAmountPaise;
    totalIgst += lineGst.igstAmountPaise;
    grandTotal += lineGst.totalLinePaise;

    return {
      productId: it.productId,
      name: it.name,
      quantity: qty,
      unitType: it.unitType || 'PIECE',
      gstRate: rate,
      taxableAmountPaise: lineGst.taxableAmountPaise,
      cgstPaise: lineGst.cgstAmountPaise,
      sgstPaise: lineGst.sgstAmountPaise,
      igstPaise: lineGst.igstAmountPaise,
      totalLinePaise: lineGst.totalLinePaise
    };
  });

  return c.json({
    isInterState,
    totalTaxableAmountPaise: totalTaxable,
    totalCgstPaise: totalCgst,
    totalSgstPaise: totalSgst,
    totalIgstPaise: totalIgst,
    totalTaxPaise: totalCgst + totalSgst + totalIgst,
    grandTotalPaise: grandTotal,
    lines
  });
});

// ============================================================================
// SLICE D: REAL COLLECTIONS & PAYMENT LEDGER
// ============================================================================

app.route('/', dailyCycle(authMiddleware));
app.route('/', fieldCycle(authMiddleware));
app.route('/batches', batchRouter(authMiddleware));
app.route('/trips', tripRouter(authMiddleware));
app.route('/', governanceRouter(authMiddleware));
app.route('/', operatingRouter(authMiddleware));
app.route('/warehouse', warehouseRouter(authMiddleware));
app.route('/planned-routes', plannedRoutesRouter(authMiddleware));
app.route('/roles', rolesRouter(authMiddleware));
app.route('/van-day', createVanDayRouter(authMiddleware));
app.route('/', syncRouter(authMiddleware));

export default app;

