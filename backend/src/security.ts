import type { Context } from 'hono';

export async function sha256(value: string): Promise<string> {
  const bytes = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
  return Array.from(new Uint8Array(bytes), b => b.toString(16).padStart(2, '0')).join('');
}

/** Atomic D1 counters across Worker instances; no credentials or raw IP persisted. */
export async function rateLimit(c: Context<any>, scope: string, subject: string, limit: number, seconds = 900): Promise<boolean> {
  const start = Math.floor(Date.now() / 1000 / seconds) * seconds;
  const subjectHash = await sha256(`${scope}:${subject}`);
  const row = await (c.env.DB as D1Database).prepare(`INSERT INTO auth_rate_limits VALUES(?,?,?,1)
  ON CONFLICT(scope,subject_hash,window_start) DO UPDATE SET attempts=attempts+1 RETURNING attempts`).bind(scope, subjectHash, start).first<{ attempts: number }>();
  if ((row?.attempts ?? limit + 1) > limit) { c.header('Retry-After', String(seconds)); return false; }
  return true;
}

export const requestIp = (c: Context<any>) => c.req.header('CF-Connecting-IP') || 'local';

export function validPassword(value: unknown): value is string {
  return typeof value === 'string' && value.length >= 12 && new TextEncoder().encode(value).length <= 72;
}

/** Six official canonical distributor staff roles for Routidrow */
export const CANONICAL_DISTRIBUTOR_ROLES = [
  'DISTRIBUTOR_OWNER',
  'DISTRIBUTOR_ADMIN',
  'SALES',
  'INVENTORY',
  'DELIVERY',
  'ROUTE_MANAGER',
] as const;

export type CanonicalDistributorRole = typeof CANONICAL_DISTRIBUTOR_ROLES[number];

/** Maps any legacy or canonical role string to the official five-role distributor vocabulary (or RETAILER/ACCOUNTANT). */
export function canonicalDistributorRole(role: string): CanonicalDistributorRole | 'RETAILER' | 'ACCOUNTANT' | string {
  const upper = (role || '').trim().toUpperCase();
  if (upper === 'OWNER' || upper === 'DISTRIBUTOR_OWNER') return 'DISTRIBUTOR_OWNER';
  if (upper === 'ADMIN' || upper === 'DISTRIBUTOR_ADMIN' || upper === 'SALES_MANAGER') return 'DISTRIBUTOR_ADMIN';
  if (upper === 'SALES' || upper === 'SALESPERSON' || upper === 'SALES_REP' || upper === 'SALES_EXECUTIVE') return 'SALES';
  if (upper === 'INVENTORY' || upper === 'INVENTORY_MANAGER' || upper === 'WAREHOUSE' || upper === 'WAREHOUSE_MANAGER') return 'INVENTORY';
  if (upper === 'DELIVERY' || upper === 'DELIVERY_EXECUTIVE' || upper === 'DRIVER') return 'DELIVERY';
  if (upper === 'ROUTE_MANAGER' || upper === 'ROUTE') return 'ROUTE_MANAGER';
  if (upper === 'RETAILER') return 'RETAILER';
  if (upper === 'ACCOUNTANT') return 'ACCOUNTANT';
  return upper;
}

/** Human-readable display label for UI surfaces. */
export function roleDisplayName(role: string): string {
  const canon = canonicalDistributorRole(role);
  if (canon === 'DISTRIBUTOR_OWNER') return 'Distributor Owner';
  if (canon === 'DISTRIBUTOR_ADMIN') return 'Distributor Admin';
  if (canon === 'SALES') return 'Sales';
  if (canon === 'INVENTORY') return 'Inventory';
  if (canon === 'DELIVERY') return 'Delivery';
  if (canon === 'ROUTE_MANAGER') return 'Route Manager';
  if (canon === 'RETAILER') return 'Retailer';
  if (canon === 'ACCOUNTANT') return 'Accountant';
  return role || 'Unknown';
}

/** Maps canonical and legacy role strings to internal RBAC bucket keys for backwards compatibility. */
export function normalizeRole(role: string): string {
  const upper = (role || '').trim().toUpperCase();
  if (upper === 'DISTRIBUTOR_OWNER') return 'OWNER';
  if (upper === 'DISTRIBUTOR_ADMIN') return 'ADMIN';
  if (upper === 'SALESPERSON' || upper === 'SALES_REP' || upper === 'SALES_EXECUTIVE') return 'SALES';
  if (upper === 'WAREHOUSE_MANAGER' || upper === 'INVENTORY' || upper === 'INVENTORY_MANAGER') return 'WAREHOUSE';
  if (upper === 'DELIVERY_EXECUTIVE' || upper === 'DRIVER') return 'DELIVERY';
  return upper;
}

/** Granular enterprise RBAC capability checker supporting canonical and legacy role representations */
export function canPerform(role: string, action: string): boolean {
  const normalized = normalizeRole(role);
  const permissions: Record<string, string[]> = {
    OWNER: ['*'],
    ADMIN: [
      'catalog:read', 'catalog:write',
      'order:read', 'order:create', 'order:approve', 'order:reject', 'order:dispatch',
      'inventory:read', 'inventory:inward', 'inventory:adjust',
      'retailer:read', 'retailer:create', 'retailer:credit_override',
      'finance:settle', 'analytics:read',
      'van_sales:manage', 'van_sales:create', 'van_sales:confirm',
      'route:view', 'route:read', 'route:plan', 'route:create', 'route:edit',
      'route:publish', 'route:assign', 'route:reassign', 'route:cancel',
      'route:monitor', 'route:reorder'
    ],
    SALES_MANAGER: [
      'catalog:read',
      'order:read', 'order:approve', 'order:reject',
      'retailer:read',
      'analytics:read',
      'route:view', 'route:read', 'route:plan', 'route:create', 'route:edit',
      'route:publish', 'route:assign', 'route:reassign', 'route:monitor', 'route:reorder',
      'team:read'
    ],
    ACCOUNTANT: [
      'catalog:read',
      'order:read',
      'retailer:read', 'retailer:credit_override',
      'finance:read', 'finance:collect', 'finance:settle', 'finance:reverse', 'finance:handover_ack',
      'collections:review',
      'analytics:read'
    ],
    WAREHOUSE: [
      'catalog:read',
      'order:read', 'order:pick', 'order:pack', 'order:dispatch',
      'inventory:read', 'inventory:inward', 'inventory:adjust',
      'van_stock:load'
    ],
    SALES: [
      'catalog:read',
      'order:read', 'order:create',
      'inventory:read',
      'retailer:read', 'retailer:create',
      'finance:collect',
      'van_sales:create', 'van_sales:confirm',
      'route:view', 'route:read', 'route:execute'
    ],
    DELIVERY: [
      'order:read', 'order:deliver',
      'inventory:van_stock',
      'finance:collect', 'finance:handover',
      'van_sales:create', 'van_sales:confirm',
      'route:view', 'route:execute'
    ],
    ROUTE_MANAGER: [
      'retailer:read', 'retailer:create',
      'team:read',
      'route:view', 'route:read', 'route:plan', 'route:create', 'route:edit',
      'route:publish', 'route:assign', 'route:reassign', 'route:cancel',
      'route:monitor', 'route:reorder'
    ],
    RETAILER: [
      'catalog:read',
      'order:read', 'order:create',
      'retailer:read_own_khata'
    ]
  };

  const userPerms = permissions[normalized] || [];
  return userPerms.includes('*') || userPerms.includes(action);
}

function rolePermissionKeys(role: string): string[] {
  const norm = normalizeRole(role);
  if (norm === 'OWNER') return ['DISTRIBUTOR_OWNER', 'OWNER'];
  if (norm === 'ADMIN') return ['DISTRIBUTOR_ADMIN', 'ADMIN'];
  if (norm === 'WAREHOUSE') return ['INVENTORY', 'INVENTORY_MANAGER', 'WAREHOUSE', 'WAREHOUSE_MANAGER'];
  if (norm === 'SALES') return ['SALES', 'SALESPERSON', 'SALES_REP', 'SALES_EXECUTIVE'];
  if (norm === 'DELIVERY') return ['DELIVERY', 'DELIVERY_EXECUTIVE', 'DRIVER'];
  return [norm];
}

/**
 * Unified authorization evaluator enforcing both the static platform permission ceiling
 * and tenant-specific role_permissions restrictions.
 */
export async function canPerformWithTenantPolicy(
  db: D1Database,
  companyId: string,
  role: string,
  action: string
): Promise<{ allowed: boolean; reason?: string }> {
  if (!role || !canPerform(role, action)) {
    return { allowed: false, reason: `Forbidden: role '${role || 'UNKNOWN'}' lacks permission '${action}'` };
  }
  const normalized = normalizeRole(role);
  if (normalized === 'OWNER') {
    return { allowed: true };
  }
  const keys = rolePermissionKeys(role);
  const placeholders = keys.map(() => '?').join(', ');
  const override = await db.prepare(
    `SELECT can_approve_orders, can_edit_stock, can_reverse_payment
     FROM role_permissions
     WHERE company_id = ? AND role IN (${placeholders})
     ORDER BY CASE WHEN role = ? THEN 0 ELSE 1 END
     LIMIT 1`
  ).bind(companyId, ...keys, normalized).first<{ can_approve_orders: number; can_edit_stock: number; can_reverse_payment: number }>().catch(() => null);

  if (override) {
    if (action === 'order:approve' && override.can_approve_orders === 0) {
      return { allowed: false, reason: `Forbidden: tenant policy revoked '${action}' for '${normalized}'` };
    }
    if ((action === 'inventory:adjust' || action === 'inventory:inward') && override.can_edit_stock === 0) {
      return { allowed: false, reason: `Forbidden: tenant policy revoked '${action}' for '${normalized}'` };
    }
    if (action === 'finance:reverse' && override.can_reverse_payment === 0) {
      return { allowed: false, reason: `Forbidden: tenant policy revoked '${action}' for '${normalized}'` };
    }
  }
  return { allowed: true };
}

/**
 * Enforces fine-grained capability using authenticated context user,
 * applying tenant-level role_permissions restrictions (never escalating above platform ceiling).
 */
export function requirePermission(action: string) {
  return async (c: Context<any>, next: () => Promise<void>) => {
    const user = c.get('user');
    const userRole = user?.role || c.get('userRole') || c.get('role');
    if (!userRole || !canPerform(userRole, action)) {
      return c.json({ error: `Forbidden: role '${userRole || 'UNKNOWN'}' lacks permission '${action}'` }, 403);
    }
    if (user?.company_id && c.env?.DB) {
      const check = await canPerformWithTenantPolicy(c.env.DB as D1Database, user.company_id, userRole, action);
      if (!check.allowed) {
        return c.json({ error: check.reason || `Forbidden: '${action}'` }, 403);
      }
    }
    await next();
  };
}

/**
 * Validates that the requested organization is authorized for the given user
 * strictly via active organization_memberships and active organizations.
 */
export async function verifyTenantMembership(
  db: D1Database,
  userId: string,
  targetOrganizationId: string
): Promise<{ isMember: boolean; role: string | null; membershipVersion: number }> {
  const membership = await db.prepare(
    `SELECT om.role, om.is_active, COALESCE(om.membership_version, 1) AS membership_version, o.is_active AS org_is_active
     FROM organization_memberships om
     JOIN organizations o ON o.id = om.organization_id
     WHERE om.organization_id = ? AND om.user_id = ?`
  )
    .bind(targetOrganizationId, userId)
    .first<{ role: string; is_active: number; membership_version: number; org_is_active: number }>();

  if (!membership || membership.is_active !== 1 || membership.org_is_active !== 1) {
    return { isMember: false, role: null, membershipVersion: 0 };
  }

  return {
    isMember: true,
    role: membership.role,
    membershipVersion: membership.membership_version ?? 1
  };
}

/**
 * Resolves the authoritative retailer record ID associated with a user in a given company.
 * Supports direct match (user ID == retailer ID) and contact number / username mapping.
 */
export async function resolveRetailerIdForUser(
  db: D1Database,
  companyId: string,
  userId: string
): Promise<string | null> {
  // 1. Direct match: user ID matches retailer primary key ID
  const direct = await db.prepare(
    'SELECT id FROM retailers WHERE id = ? AND company_id = ?'
  ).bind(userId, companyId).first<{ id: string }>();
  if (direct) return direct.id;

  // 2. Link by contact number matching user's username or direct user ID match
  const linked = await db.prepare(
    `SELECT r.id FROM retailers r
     JOIN users u ON (u.username = r.contact_number OR u.id = r.id)
     WHERE u.id = ? AND r.company_id = ?`
  ).bind(userId, companyId).first<{ id: string }>();
  if (linked) return linked.id;

  return null;
}
