import { Hono, type MiddlewareHandler } from 'hono';
import { normalizeRole, canonicalDistributorRole } from './security';

type Actor = { sub: string; company_id: string; role: string; sid: string; name: string };
type RoleEnv = { Bindings: { DB: D1Database }; Variables: { user: Actor } };

const STANDARD_ROLES: Array<{ code: string; name: string; description: string }> = [
  { code: 'DISTRIBUTOR_OWNER', name: 'Distributor Owner', description: 'Full organization ownership and control' },
  { code: 'DISTRIBUTOR_ADMIN', name: 'Distributor Admin', description: 'Daily operations, routes, and order management' },
  { code: 'SALES', name: 'Sales', description: 'Field sales routes, shop visits, and order booking' },
  { code: 'INVENTORY', name: 'Inventory', description: 'Godown stock, batches, picking, and packing' },
  { code: 'DELIVERY', name: 'Delivery', description: 'Assigned delivery trips, stops, and handovers' },
];

/** Roles excluded from the assignable Role Manager CRUD list (platform authorization remains intact). */
const HIDDEN_FROM_CRUD_LIST = new Set(['DISTRIBUTOR_OWNER', 'DISTRIBUTOR_ADMIN', 'ROUTE_MANAGER', 'ROUTE']);

function isOwnerOrAdmin(role: string): boolean {
  const n = normalizeRole(role);
  return n === 'OWNER' || n === 'ADMIN';
}

function sanitizeRoleCode(raw: string): string {
  return (raw || '')
    .trim()
    .toUpperCase()
    .replace(/[^A-Z0-9_]+/g, '_')
    .replace(/^_+|_+$/g, '');
}

async function ensureStandardRoles(db: D1Database, companyId: string): Promise<void> {
  const now = Date.now();
  const stmts = STANDARD_ROLES.map((r) =>
    db.prepare(
      `INSERT OR IGNORE INTO organization_roles
        (id, company_id, code, name, description, is_system, is_active, created_at, updated_at)
       VALUES (?, ?, ?, ?, ?, 1, 1, ?, ?)`
    ).bind(`role_${companyId}_${r.code.toLowerCase()}`, companyId, r.code, r.name, r.description, now, now)
  );
  await db.batch(stmts);
}

export function rolesRouter(authMiddleware: MiddlewareHandler<RoleEnv>) {
  const router = new Hono<RoleEnv>();
  router.use('*', authMiddleware);

  // GET /roles — List organization roles with assigned employee list and counts
  router.get('/', async (c) => {
    const user = c.get('user');
    if (!isOwnerOrAdmin(user.role)) {
      return c.json({ error: 'Permission denied: Distributor Owner or Admin required' }, 403);
    }

    await ensureStandardRoles(c.env.DB, user.company_id);

    const { results: roles } = await c.env.DB.prepare(
      `SELECT id, company_id, code, name, description, is_system, is_active, created_at, updated_at
       FROM organization_roles
       WHERE company_id = ?
       ORDER BY is_system DESC, created_at ASC`
    ).bind(user.company_id).all<any>();

    const { results: members } = await c.env.DB.prepare(
      `SELECT u.id, u.full_name as fullName, u.username, om.role
       FROM organization_memberships om
       JOIN users u ON u.id = om.user_id
       WHERE om.organization_id = ? AND om.is_active = 1
       ORDER BY u.full_name ASC`
    ).bind(user.company_id).all<{ id: string; fullName: string; username: string; role: string }>();

    const enriched = (roles || [])
      .filter((r) => !HIDDEN_FROM_CRUD_LIST.has(r.code))
      .map((r) => {
      const assigned = (members || []).filter((m) => {
        if (r.is_system === 1) {
          return canonicalDistributorRole(m.role) === r.code;
        }
        return (m.role || '').trim().toUpperCase() === r.code;
      });
      return {
        id: r.id,
        companyId: r.company_id,
        code: r.code,
        name: r.name,
        description: r.description || '',
        isSystem: r.is_system === 1,
        isProtected: r.code === 'DISTRIBUTOR_OWNER' || r.is_system === 1,
        isActive: r.is_active === 1,
        assignedCount: assigned.length,
        assignedEmployees: assigned,
        createdAt: r.created_at,
        updatedAt: r.updated_at,
      };
    });

    return c.json({ success: true, roles: enriched });
  });

  // POST /roles — Create a new role in the active organization
  router.post('/', async (c) => {
    const user = c.get('user');
    if (!isOwnerOrAdmin(user.role)) {
      return c.json({ error: 'Permission denied: Distributor Owner or Admin required' }, 403);
    }

    await ensureStandardRoles(c.env.DB, user.company_id);

    const body = await c.req.json().catch(() => ({} as any));
    const name = typeof body.name === 'string' ? body.name.trim() : '';
    const code = sanitizeRoleCode(typeof body.code === 'string' && body.code.trim() ? body.code : name);
    const description = typeof body.description === 'string' ? body.description.trim() : '';

    if (!name || name.length < 2) {
      return c.json({ error: 'Role name is required (at least 2 characters)' }, 400);
    }
    if (!code || code.length < 2 || code.length > 40) {
      return c.json({ error: 'Role code must be 2–40 alphanumeric/underscore characters' }, 400);
    }
    if (code === 'ROUTE' || code === 'ROUTE_MANAGER') {
      return c.json({ error: 'Do not create a separate ROUTE role; routes are assigned to Sales and Delivery roles.' }, 400);
    }

    const existing = await c.env.DB.prepare(
      'SELECT id FROM organization_roles WHERE company_id = ? AND code = ?'
    ).bind(user.company_id, code).first();
    if (existing) {
      return c.json({ error: `Role "${code}" already exists in this organization` }, 409);
    }

    const id = `role_${crypto.randomUUID()}`;
    const now = Date.now();
    await c.env.DB.batch([
      c.env.DB.prepare(
        `INSERT INTO organization_roles
          (id, company_id, code, name, description, is_system, is_active, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, 0, 1, ?, ?)`
      ).bind(id, user.company_id, code, name, description || null, now, now),
      c.env.DB.prepare(
        `INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp)
         VALUES (?, ?, ?, 'ROLE_CREATED', ?, ?, ?)`
      ).bind(crypto.randomUUID(), user.company_id, user.sub, id, `Created role ${code} (${name})`, now),
    ]);

    return c.json({
      success: true,
      role: {
        id,
        companyId: user.company_id,
        code,
        name,
        description,
        isSystem: false,
        isProtected: false,
        isActive: true,
        assignedCount: 0,
        assignedEmployees: [],
        createdAt: now,
        updatedAt: now,
      },
    }, 201);
  });

  // PUT /roles/:id — Edit an existing role's name/description (organization-scoped)
  router.put('/:id', async (c) => {
    const user = c.get('user');
    if (!isOwnerOrAdmin(user.role)) {
      return c.json({ error: 'Permission denied: Distributor Owner or Admin required' }, 403);
    }

    const roleId = c.req.param('id');
    const existing = await c.env.DB.prepare(
      'SELECT * FROM organization_roles WHERE id = ? AND company_id = ?'
    ).bind(roleId, user.company_id).first<any>();
    if (!existing) {
      return c.json({ error: 'Role not found' }, 404);
    }

    const body = await c.req.json().catch(() => ({} as any));
    const name = typeof body.name === 'string' ? body.name.trim() : existing.name;
    const description = typeof body.description === 'string' ? body.description.trim() : (existing.description || '');
    if (!name || name.length < 2) {
      return c.json({ error: 'Role name must be at least 2 characters' }, 400);
    }

    if (existing.code === 'DISTRIBUTOR_OWNER' && body.isActive === false) {
      return c.json({ error: 'Cannot deactivate the primary Distributor Owner role' }, 400);
    }

    const isActive = existing.code === 'DISTRIBUTOR_OWNER'
      ? 1
      : (typeof body.isActive === 'boolean' ? (body.isActive ? 1 : 0) : existing.is_active);
    const now = Date.now();

    await c.env.DB.batch([
      c.env.DB.prepare(
        `UPDATE organization_roles
         SET name = ?, description = ?, is_active = ?, updated_at = ?
         WHERE id = ? AND company_id = ?`
      ).bind(name, description || null, isActive, now, roleId, user.company_id),
      c.env.DB.prepare(
        `INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp)
         VALUES (?, ?, ?, 'ROLE_UPDATED', ?, ?, ?)`
      ).bind(crypto.randomUUID(), user.company_id, user.sub, roleId, `Updated role ${existing.code} (${name})`, now),
    ]);

    return c.json({
      success: true,
      role: {
        id: existing.id,
        companyId: existing.company_id,
        code: existing.code,
        name,
        description,
        isSystem: existing.is_system === 1,
        isProtected: existing.code === 'DISTRIBUTOR_OWNER' || existing.is_system === 1,
        isActive: isActive === 1,
        updatedAt: now,
      },
    });
  });

  // DELETE /roles/:id — Delete an unused custom role (protects system roles & roles with employees)
  router.delete('/:id', async (c) => {
    const user = c.get('user');
    if (!isOwnerOrAdmin(user.role)) {
      return c.json({ error: 'Permission denied: Distributor Owner or Admin required' }, 403);
    }

    const roleId = c.req.param('id');
    const existing = await c.env.DB.prepare(
      'SELECT * FROM organization_roles WHERE id = ? AND company_id = ?'
    ).bind(roleId, user.company_id).first<any>();
    if (!existing) {
      return c.json({ error: 'Role not found' }, 404);
    }

    if (existing.code === 'DISTRIBUTOR_OWNER') {
      return c.json({ error: 'Cannot delete the protected Distributor Owner role' }, 409);
    }
    if (existing.is_system === 1) {
      return c.json({ error: `Cannot delete standard distributor role "${existing.name}"` }, 409);
    }

    const assignedRow = await c.env.DB.prepare(
      `SELECT COUNT(*) as cnt
       FROM organization_memberships
       WHERE organization_id = ? AND UPPER(role) = ? AND is_active = 1`
    ).bind(user.company_id, existing.code).first<{ cnt: number }>();

    if ((assignedRow?.cnt ?? 0) > 0) {
      return c.json({
        error: `Cannot delete role "${existing.name}" because ${assignedRow!.cnt} employee(s) are assigned to it`,
        assignedCount: assignedRow!.cnt,
      }, 409);
    }

    const now = Date.now();
    await c.env.DB.batch([
      c.env.DB.prepare('DELETE FROM organization_roles WHERE id = ? AND company_id = ?')
        .bind(roleId, user.company_id),
      c.env.DB.prepare(
        `INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp)
         VALUES (?, ?, ?, 'ROLE_DELETED', ?, ?, ?)`
      ).bind(crypto.randomUUID(), user.company_id, user.sub, roleId, `Deleted unused role ${existing.code}`, now),
    ]);

    return c.json({ success: true, deletedId: roleId });
  });

  return router;
}
