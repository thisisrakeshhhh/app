// ============================================================================
// Server-side helper: attach a newly created retailer as a stop on a
// salesman's active PUBLISHED planned_route — ONCE (idempotent).
// Used by BOTH online POST /retailers and offline POST /sync/push CREATE_RETAILER.
// If a SALES user has no active assigned route, flags the shop for Owner review
// via audit_logs ('SHOP_UNASSIGNED_NO_ROUTE') and returns a warning message.
// ============================================================================

export interface AttachRetailerRouteParams {
  db: D1Database;
  companyId: string;
  userId: string;
  userRole: string;
  retailerId: string;
  retailerName: string;
  address?: string | null;
  contactNumber?: string | null;
  latitude?: number | null;
  longitude?: number | null;
  preferredRouteId?: string | null;
}

export interface AttachRetailerRouteResult {
  attached: boolean;
  routeId: string | null;
  routeName: string | null;
  warning: string | null;
  stmts: D1PreparedStatement[];
}

export async function buildAttachRetailerToActiveRoute(
  params: AttachRetailerRouteParams
): Promise<AttachRetailerRouteResult> {
  const {
    db,
    companyId,
    userId,
    userRole,
    retailerId,
    retailerName,
    address = '',
    contactNumber = '',
    latitude = null,
    longitude = null,
    preferredRouteId = null,
  } = params;

  const isSales = userRole === 'SALES';
  const now = Date.now();

  let route: { id: string; name: string } | null = null;
  if (preferredRouteId) {
    route = isSales
      ? await db.prepare(
          `SELECT id, name FROM planned_routes
           WHERE id = ? AND company_id = ? AND salesperson_id = ? AND status = 'PUBLISHED'
           LIMIT 1`
        ).bind(preferredRouteId, companyId, userId).first<{ id: string; name: string }>()
      : await db.prepare(
          `SELECT id, name FROM planned_routes
           WHERE id = ? AND company_id = ? AND status IN ('DRAFT', 'PUBLISHED')
           LIMIT 1`
        ).bind(preferredRouteId, companyId).first<{ id: string; name: string }>();
  }

  if (!route && isSales) {
    route = await db.prepare(
      `SELECT id, name FROM planned_routes
       WHERE company_id = ? AND salesperson_id = ? AND status = 'PUBLISHED'
       ORDER BY updated_at DESC LIMIT 1`
    ).bind(companyId, userId).first<{ id: string; name: string }>();
  }

  if (!route) {
    if (!isSales) {
      return { attached: false, routeId: null, routeName: null, warning: null, stmts: [] };
    }
    const warning = 'No active assigned route found; shop saved and flagged for Owner to assign a route.';
    return {
      attached: false,
      routeId: null,
      routeName: null,
      warning,
      stmts: [
        db.prepare(
          `INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp)
           VALUES (?, ?, ?, 'SHOP_UNASSIGNED_NO_ROUTE', ?, ?, ?)`
        ).bind(
          `aud_noroute_${now}_${Math.random().toString(36).slice(2, 7)}`,
          companyId,
          userId,
          retailerId,
          `Salesperson added shop "${retailerName}" with no active assigned route. Owner action required.`,
          now
        ),
      ],
    };
  }

  // Idempotency: if already a stop on this route, do nothing (add ONCE)
  const existingStop = await db.prepare(
    `SELECT id FROM planned_route_stops WHERE route_id = ? AND retailer_id = ? AND company_id = ? LIMIT 1`
  ).bind(route.id, retailerId, companyId).first<{ id: string }>();
  if (existingStop) {
    return { attached: true, routeId: route.id, routeName: route.name, warning: null, stmts: [] };
  }

  const maxRow = await db.prepare(
    `SELECT COALESCE(MAX(stop_sequence), 0) AS max_seq FROM planned_route_stops WHERE route_id = ? AND company_id = ?`
  ).bind(route.id, companyId).first<{ max_seq: number }>();
  const nextSeq = Number(maxRow?.max_seq ?? 0) + 1;
  const stopId = `prs_${now}_${Math.random().toString(36).slice(2, 7)}`;

  return {
    attached: true,
    routeId: route.id,
    routeName: route.name,
    warning: null,
    stmts: [
      db.prepare(
        `INSERT OR IGNORE INTO planned_route_stops
         (id, route_id, company_id, retailer_id, retailer_name, stop_sequence, address, contact_number, latitude, longitude, status, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'PENDING', ?, ?)`
      ).bind(
        stopId,
        route.id,
        companyId,
        retailerId,
        retailerName,
        nextSeq,
        address || '',
        contactNumber || '',
        typeof latitude === 'number' && Number.isFinite(latitude) ? latitude : 0,
        typeof longitude === 'number' && Number.isFinite(longitude) ? longitude : 0,
        now,
        now
      ),
      db.prepare(
        `UPDATE planned_routes
         SET total_stops = (SELECT COUNT(*) FROM planned_route_stops WHERE route_id = ? AND company_id = ?),
             updated_at = ?
         WHERE id = ? AND company_id = ?`
      ).bind(route.id, companyId, now, route.id, companyId),
    ],
  };
}
