import { Hono } from 'hono';
import { canPerform, normalizeRole } from './security';

export function haversineDistanceMeters(lat1: number, lon1: number, lat2: number, lon2: number): number {
  const R = 6371000; // Earth radius in meters
  const dLat = (lat2 - lat1) * Math.PI / 180;
  const dLon = (lon2 - lon1) * Math.PI / 180;
  const a = Math.sin(dLat / 2) * Math.sin(dLat / 2) +
            Math.cos(lat1 * Math.PI / 180) * Math.cos(lat2 * Math.PI / 180) *
            Math.sin(dLon / 2) * Math.sin(dLon / 2);
  const c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
  return R * c;
}

function encodeSignedNumber(num: number): string {
  let sgn_num = num < 0 ? ~(num << 1) : (num << 1);
  let encodeString = '';
  while (sgn_num >= 0x20) {
    encodeString += String.fromCharCode((0x20 | (sgn_num & 0x1f)) + 63);
    sgn_num >>= 5;
  }
  encodeString += String.fromCharCode(sgn_num + 63);
  return encodeString;
}

export function encodePolyline6(points: Array<[number, number]>): string {
  return encodePolyline(points, 6);
}

export function decodePolyline6(str: string): Array<[number, number]> {
  return decodePolyline(str, 6);
}

/**
 * Encodes an array of [lat, lng] points into a Google/OSRM polyline string at the
 * specified decimal precision (5 or 6). Precision is explicit -- never inferred
 * from coordinate magnitude or string appearance.
 */
export function encodePolyline(points: Array<[number, number]>, precision: 5 | 6 = 6): string {
  const factor = precision === 5 ? 1e5 : 1e6;
  let result = '';
  let lastLat = 0;
  let lastLon = 0;

  for (const [lat, lon] of points) {
    const late = Math.round(lat * factor);
    const lone = Math.round(lon * factor);

    const dLat = late - lastLat;
    const dLon = lone - lastLon;

    lastLat = late;
    lastLon = lone;

    result += encodeSignedNumber(dLat) + encodeSignedNumber(dLon);
  }
  return result;
}

/**
 * Decodes a Google/OSRM polyline string at the specified decimal precision (5 or 6).
 * Precision is explicit -- never inferred from coordinate magnitude or string appearance.
 */
export function decodePolyline(str: string, precision: 5 | 6 = 6): Array<[number, number]> {
  let index = 0, lat = 0, lng = 0;
  const coordinates: Array<[number, number]> = [];
  const factor = precision === 5 ? 1e5 : 1e6;

  while (index < str.length) {
    let b, shift = 0, result = 0;
    do {
      b = str.charCodeAt(index++) - 63;
      result |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20);
    const dlat = ((result & 1) ? ~(result >> 1) : (result >> 1));
    lat += dlat;

    shift = 0;
    result = 0;
    do {
      b = str.charCodeAt(index++) - 63;
      result |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20);
    const dlng = ((result & 1) ? ~(result >> 1) : (result >> 1));
    lng += dlng;

    coordinates.push([lat / factor, lng / factor]);
  }
  return coordinates;
}

/**
 * Returns the declared polyline precision for a stored route geometry.
 * Returns null when precision is unknown (legacy records never had metadata).
 * Never guesses from coordinate magnitude or string appearance.
 */
export function getRoutePolylinePrecision(route: any): number | null {
  if (route && route.polyline_precision !== undefined && route.polyline_precision !== null) {
    return route.polyline_precision;
  }
  return null;
}

export async function calculateRoadRoute(
  coords: Array<{ latitude: number; longitude: number }>,
  osrmBaseUrl: string = 'https://router.project-osrm.org'
): Promise<{
  distanceMeters: number;
  durationSeconds: number;
  geometry: string | null;
  isFallback: boolean;
  provider: string;
  polyline_precision: number;
}> {
  if (!coords || coords.length < 2) {
    return {
      distanceMeters: 0,
      durationSeconds: 0,
      geometry: null,
      isFallback: false,
      provider: 'NONE',
      polyline_precision: 6
    };
  }

  // Format lon,lat coordinates semicolon-separated (OSRM expects longitude first, latitude second)
  const coordsParam = coords.map(c => `${c.longitude.toFixed(6)},${c.latitude.toFixed(6)}`).join(';');
  const url = `${osrmBaseUrl.replace(/\/$/, '')}/route/v1/driving/${coordsParam}?overview=full&geometries=polyline6&steps=false`;

  try {
    const controller = new AbortController();
    const timeoutId = setTimeout(() => controller.abort(), 5000);

    const res = await fetch(url, {
      signal: controller.signal,
      headers: { 'Accept': 'application/json' }
    });
    clearTimeout(timeoutId);

    if (res.ok) {
      const data: any = await res.json();
      if (data.code === 'Ok' && data.routes && data.routes.length > 0) {
        const route = data.routes[0];
        return {
          distanceMeters: Math.round(route.distance),
          durationSeconds: Math.round(route.duration),
          geometry: route.geometry,
          isFallback: false,
          provider: 'OSRM',
          polyline_precision: 6
        };
      }
    }
  } catch {
    // Network error, timeout, or OSRM outage
  }

  // Fallback straight-line calculation
  let totalDistance = 0;
  const polyPoints: Array<[number, number]> = [];
  for (let i = 0; i < coords.length; i++) {
    polyPoints.push([coords[i].latitude, coords[i].longitude]);
    if (i > 0) {
      totalDistance += haversineDistanceMeters(
        coords[i - 1].latitude, coords[i - 1].longitude,
        coords[i].latitude, coords[i].longitude
      );
    }
  }

  // Estimated driving speed 25 km/h in city traffic (6.94 m/s)
  const estimatedSeconds = Math.round(totalDistance / (25 * 1000 / 3600));

  return {
    distanceMeters: Math.round(totalDistance),
    durationSeconds: estimatedSeconds,
    geometry: encodePolyline6(polyPoints),
    isFallback: true,
    provider: 'HAVERSINE_FALLBACK',
    polyline_precision: 6
  };
}

export function plannedRoutesRouter(authMiddleware: any) {
  const router = new Hono<{ Bindings: any; Variables: { user: any } }>();
  router.use('*', authMiddleware);

  // 1. Calculate road route between manual coordinates via OSRM gateway
  router.post('/calculate-road', async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'route:plan') && !canPerform(user.role, 'route:create') && !canPerform(user.role, 'route:execute')) {
    return c.json({ error: 'Permission denied: route planning or execution permission required' }, 403);
  }

  const body = await c.req.json().catch(() => ({}));
  const coordinates = body.coordinates;

  if (!Array.isArray(coordinates)) {
    return c.json({ error: 'coordinates array is required' }, 400);
  }

  for (let i = 0; i < coordinates.length; i++) {
    const pt = coordinates[i];
    if (typeof pt.latitude !== 'number' || typeof pt.longitude !== 'number' ||
        isNaN(pt.latitude) || isNaN(pt.longitude) ||
        pt.latitude < -90 || pt.latitude > 90 ||
        pt.longitude < -180 || pt.longitude > 180) {
      return c.json({ error: `Invalid coordinate at index ${i}: latitude must be [-90, 90] and longitude [-180, 180]` }, 400);
    }
  }

  const osrmBaseUrl = c.env.OSRM_BASE_URL || 'https://router.project-osrm.org';
  const result = await calculateRoadRoute(coordinates, osrmBaseUrl);

  return c.json({
    success: true,
    ...result
  });
});

// 1b. Route Manager Dashboard Summary (registered BEFORE /:id to avoid param collision)
router.get('/dashboard/summary', async (c) => {
  const user = c.get('user');
  const isPlanner = canPerform(user.role, 'route:monitor') || canPerform(user.role, 'route:plan');
  if (!isPlanner) {
    return c.json({ error: 'Permission denied: route:monitor or route:plan required' }, 403);
  }

  const routeCounts = await c.env.DB.prepare(`
    SELECT
      COUNT(*) AS total_routes,
      SUM(CASE WHEN status = 'PUBLISHED' THEN 1 ELSE 0 END) AS active_routes,
      SUM(CASE WHEN status = 'DRAFT' THEN 1 ELSE 0 END) AS draft_routes,
      SUM(CASE WHEN status = 'CANCELLED' THEN 1 ELSE 0 END) AS cancelled_routes,
      COUNT(DISTINCT CASE WHEN status IN ('DRAFT', 'PUBLISHED') THEN salesperson_id END) AS assigned_salespeople
    FROM planned_routes
    WHERE company_id = ?
  `).bind(user.company_id).first() as any;

  const shopCounts = await c.env.DB.prepare(`
    SELECT
      COUNT(DISTINCT r.id) AS total_shops,
      COUNT(DISTINCT CASE WHEN prs.retailer_id IS NOT NULL THEN r.id END) AS assigned_shops
    FROM retailers r
    LEFT JOIN planned_route_stops prs
      ON prs.company_id = r.company_id AND prs.retailer_id = r.id
    LEFT JOIN planned_routes pr
      ON pr.id = prs.route_id AND pr.company_id = r.company_id AND pr.status IN ('DRAFT', 'PUBLISHED')
    WHERE r.company_id = ? AND r.is_active = 1
  `).bind(user.company_id).first() as any;

  const visitCounts = await c.env.DB.prepare(`
    SELECT
      COUNT(*) AS scheduled_visits,
      SUM(CASE WHEN prs.status = 'VISITED' THEN 1 ELSE 0 END) AS completed_visits,
      SUM(CASE WHEN prs.status = 'PENDING' THEN 1 ELSE 0 END) AS pending_visits,
      SUM(CASE WHEN prs.status = 'SKIPPED' THEN 1 ELSE 0 END) AS skipped_visits
    FROM planned_route_stops prs
    JOIN planned_routes pr ON pr.id = prs.route_id AND pr.company_id = prs.company_id
    WHERE prs.company_id = ? AND pr.status = 'PUBLISHED'
  `).bind(user.company_id).first() as any;

  const totalShops = Number(shopCounts?.total_shops || 0);
  const assignedShops = Number(shopCounts?.assigned_shops || 0);

  return c.json({
    success: true,
    timezone: 'Asia/Kolkata',
    totalRoutes: Number(routeCounts?.total_routes || 0),
    activeRoutes: Number(routeCounts?.active_routes || 0),
    draftRoutes: Number(routeCounts?.draft_routes || 0),
    cancelledRoutes: Number(routeCounts?.cancelled_routes || 0),
    totalShops,
    totalAssignedShops: assignedShops,
    unassignedShops: Math.max(0, totalShops - assignedShops),
    assignedSalespeople: Number(routeCounts?.assigned_salespeople || 0),
    scheduledVisits: Number(visitCounts?.scheduled_visits || 0),
    completedVisits: Number(visitCounts?.completed_visits || 0),
    pendingVisits: Number(visitCounts?.pending_visits || 0),
    skippedVisits: Number(visitCounts?.skipped_visits || 0),
  });
});

// 2. List planned routes (Tenant scoped, RBAC scoped)
router.get('/', async (c) => {
  const user = c.get('user');
  const dateFilter = c.req.query('date');
  const salespersonFilter = c.req.query('salesperson_id');
  const statusFilter = c.req.query('status');

  const isPlanner = canPerform(user.role, 'route:monitor') || canPerform(user.role, 'route:plan');
  const isSales = canPerform(user.role, 'route:execute') && canPerform(user.role, 'route:read');

  if (!isPlanner && !isSales) {
    return c.json({ error: 'Permission denied: unauthorized role for planned routes' }, 403);
  }

  let query = 'SELECT * FROM planned_routes WHERE company_id = ?';
  const params: any[] = [user.company_id];

  if (!isPlanner) {
    // Salesperson can ONLY see their own PUBLISHED routes
    query += ' AND salesperson_id = ? AND status = ?';
    params.push(user.sub, 'PUBLISHED');
  } else {
    // Owner / Admin can filter
    if (salespersonFilter) {
      query += ' AND salesperson_id = ?';
      params.push(salespersonFilter);
    }
    if (statusFilter) {
      query += ' AND status = ?';
      params.push(statusFilter);
    }
  }

  if (dateFilter) {
    query += ' AND route_date = ?';
    params.push(dateFilter);
  }

  query += ' ORDER BY route_date DESC, created_at DESC';

  const { results: routes } = await c.env.DB.prepare(query).bind(...params).all();
  return c.json({ success: true, routes: routes || [] });
});

// 3. Get single planned route with stops
router.get('/:id', async (c) => {
  const user = c.get('user');
  const routeId = c.req.param('id');

  const route = await c.env.DB.prepare('SELECT * FROM planned_routes WHERE id = ? AND company_id = ?')
    .bind(routeId, user.company_id)
    .first() as any;

  if (!route) {
    return c.json({ error: 'Planned route not found' }, 404);
  }

  const isPlanner = canPerform(user.role, 'route:monitor') || canPerform(user.role, 'route:plan');
  if (!isPlanner) {
    if (!canPerform(user.role, 'route:execute') || !canPerform(user.role, 'route:read')) {
      return c.json({ error: 'Permission denied: sales route access required' }, 403);
    }
    // Salesperson can ONLY view their own published routes
    if (route.salesperson_id !== user.sub || route.status !== 'PUBLISHED') {
      return c.json({ error: 'Permission denied: cannot access another user or draft route' }, 403);
    }
  }

  const { results: stops } = await c.env.DB.prepare(
    'SELECT * FROM planned_route_stops WHERE route_id = ? AND company_id = ? ORDER BY stop_sequence ASC'
  ).bind(routeId, user.company_id).all();

  return c.json({
    success: true,
    route,
    stops: stops || []
  });
});

// 4. Create new planned route (DRAFT)
router.post('/', async (c) => {
  try {
    const user = c.get('user');
    if (!canPerform(user.role, 'route:create')) {
      return c.json({ error: 'Permission denied: route:create required to create routes' }, 403);
    }

  const body = await c.req.json().catch(() => ({}));
  const { routeDate, name, salespersonId, stops } = body;

  if (!routeDate || typeof routeDate !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(routeDate)) {
    return c.json({ error: 'routeDate is required in YYYY-MM-DD format' }, 400);
  }

  if (!name || typeof name !== 'string' || !name.trim()) {
    return c.json({ error: 'name is required' }, 400);
  }

  if (!salespersonId || typeof salespersonId !== 'string') {
    return c.json({ error: 'salespersonId is required' }, 400);
  }

  // Validate salesperson exists, belongs to organization (via membership or primary company), is active, and has SALES role
  const salesperson = await c.env.DB.prepare(
    `SELECT u.id, u.full_name, COALESCE(om.role, u.role) AS role, u.is_active, COALESCE(om.is_active, u.is_active) AS membership_active
     FROM users u
     LEFT JOIN organization_memberships om ON om.user_id = u.id AND om.organization_id = ?
     WHERE u.id = ? AND (om.organization_id = ? OR u.company_id = ?)`
  ).bind(user.company_id, salespersonId, user.company_id, user.company_id).first() as any;

  if (!salesperson) {
    return c.json({ error: 'Salesperson not found in organization' }, 404);
  }
  if (salesperson.is_active === 0 || salesperson.membership_active === 0) {
    return c.json({ error: 'Cannot assign route to deactivated salesperson' }, 400);
  }
  if (normalizeRole(salesperson.role) !== 'SALES') {
    return c.json({ error: `User is not a salesperson (role: ${salesperson.role})` }, 400);
  }

  const stopList = Array.isArray(stops) ? stops : [];
  const retailerIds = new Set<string>();
  const sequences = new Set<number>();

  for (let i = 0; i < stopList.length; i++) {
    const s = stopList[i];
    if (!s.retailerId) {
      return c.json({ error: `Stop at index ${i} is missing retailerId` }, 400);
    }
    if (retailerIds.has(s.retailerId)) {
      return c.json({ error: `Duplicate stop for retailer ${s.retailerId} is not permitted on the same route` }, 400);
    }
    retailerIds.add(s.retailerId);

    const seq = s.stopSequence !== undefined ? Number(s.stopSequence) : i + 1;
    if (isNaN(seq) || seq < 1) {
      return c.json({ error: `Stop sequence must be a positive integer` }, 400);
    }
    if (sequences.has(seq)) {
      return c.json({ error: `Duplicate stop sequence ${seq} on the same route` }, 400);
    }
    sequences.add(seq);
  }

  // Fetch all retailers in one batch and validate
  const stopDetails: any[] = [];
  const coords: Array<{ latitude: number; longitude: number }> = [];

  for (let i = 0; i < stopList.length; i++) {
    const s = stopList[i];
    const seq = s.stopSequence !== undefined ? Number(s.stopSequence) : i + 1;
    const ret = await c.env.DB.prepare(
      'SELECT id, name, address, contact_number, latitude, longitude, is_active FROM retailers WHERE id = ? AND company_id = ?'
    ).bind(s.retailerId, user.company_id).first() as any;

    if (!ret) {
      return c.json({ error: `Retailer ${s.retailerId} not found` }, 404);
    }
    if (ret.is_active === 0) {
      return c.json({ error: `Cannot include deactivated retailer ${ret.name} in route` }, 400);
    }

    const lat = ret.latitude || 0;
    const lng = ret.longitude || 0;

    stopDetails.push({
      id: crypto.randomUUID(),
      retailerId: ret.id,
      retailerName: ret.name,
      stopSequence: seq,
      address: ret.address || '',
      contactNumber: ret.contact_number || '',
      latitude: lat,
      longitude: lng,
      notes: s.notes || null
    });

    if (lat !== 0 || lng !== 0) {
      coords.push({ latitude: lat, longitude: lng });
    }
  }

  // Sort stops by sequence
  stopDetails.sort((a, b) => a.stopSequence - b.stopSequence);

  // Calculate road metrics via OSRM
  const osrmBaseUrl = c.env.OSRM_BASE_URL || 'https://router.project-osrm.org';
  const routing = await calculateRoadRoute(coords, osrmBaseUrl);

  const routeId = crypto.randomUUID();
  const now = Date.now();

  const statements = [
    c.env.DB.prepare(`
      INSERT INTO planned_routes (
        id, company_id, route_date, name, salesperson_id, salesperson_name,
        status, total_stops, road_distance_meters, road_duration_seconds,
        route_geometry, routing_provider, polyline_precision, routing_calculated_at, version,
        created_by, created_at, updated_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    `).bind(
      routeId, user.company_id, routeDate, name.trim(), salesperson.id, salesperson.full_name,
      'DRAFT', stopDetails.length, routing.distanceMeters, routing.durationSeconds,
      routing.geometry, routing.provider, routing.polyline_precision, now, 1,
      user.sub, now, now
    )
  ];

  for (const stop of stopDetails) {
    statements.push(
      c.env.DB.prepare(`
        INSERT INTO planned_route_stops (
          id, route_id, company_id, retailer_id, retailer_name, stop_sequence,
          address, contact_number, latitude, longitude, status, notes, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      `).bind(
        stop.id, routeId, user.company_id, stop.retailerId, stop.retailerName, stop.stopSequence,
        stop.address, stop.contactNumber, stop.latitude, stop.longitude, 'PENDING', stop.notes, now, now
      )
    );
  }

  statements.push(
    c.env.DB.prepare(`
      INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp)
      VALUES (?, ?, ?, ?, ?, ?, ?)
    `).bind(
      crypto.randomUUID(), user.company_id, user.sub, 'ROUTE_CREATED', routeId,
      `Draft route "${name.trim()}" created with ${stopDetails.length} stops for ${salesperson.full_name}`, now
    )
  );

  await c.env.DB.batch(statements);

  const createdRoute = await c.env.DB.prepare('SELECT * FROM planned_routes WHERE id = ?').bind(routeId).first();
  const { results: createdStops } = await c.env.DB.prepare(
    'SELECT * FROM planned_route_stops WHERE route_id = ? ORDER BY stop_sequence ASC'
  ).bind(routeId).all();

  return c.json({
    success: true,
    route: createdRoute,
    stops: createdStops || []
  });
  } catch (err: any) {
    console.error('POST /planned-routes caught error:', err);
    return c.json({ error: err.message, stack: err.stack }, 500);
  }
});

// 5. Update planned route (DRAFT only)
router.put('/:id', async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'route:edit')) {
    return c.json({ error: 'Permission denied: route:edit required to edit routes' }, 403);
  }

  const routeId = c.req.param('id');
  const existing = await c.env.DB.prepare('SELECT * FROM planned_routes WHERE id = ? AND company_id = ?')
    .bind(routeId, user.company_id)
    .first() as any;

  if (!existing) {
    return c.json({ error: 'Route not found' }, 404);
  }
  if (existing.status !== 'DRAFT') {
    return c.json({ error: `Cannot modify route with status ${existing.status}. Only DRAFT routes can be edited.` }, 400);
  }

  const body = await c.req.json().catch(() => ({}));
  const routeDate = body.routeDate || existing.route_date;
  const name = body.name ? body.name.trim() : existing.name;
  const salespersonId = body.salespersonId || existing.salesperson_id;
  const stopList = Array.isArray(body.stops) ? body.stops : null;

  // Validate salesperson
  const salesperson = await c.env.DB.prepare(
    'SELECT id, full_name, role, is_active FROM users WHERE id = ? AND company_id = ?'
  ).bind(salespersonId, user.company_id).first() as any;

  if (!salesperson) return c.json({ error: 'Salesperson not found' }, 404);
  if (salesperson.is_active === 0) return c.json({ error: 'Cannot assign route to deactivated salesperson' }, 400);
  if (normalizeRole(salesperson.role) !== 'SALES') return c.json({ error: 'User is not a salesperson' }, 400);

  const now = Date.now();
  const statements: any[] = [];

  if (stopList !== null) {
    // Validate new stops
    const retailerIds = new Set<string>();
    const sequences = new Set<number>();
    const stopDetails: any[] = [];
    const coords: Array<{ latitude: number; longitude: number }> = [];

    for (let i = 0; i < stopList.length; i++) {
      const s = stopList[i];
      if (!s.retailerId) return c.json({ error: `Stop at index ${i} is missing retailerId` }, 400);
      if (retailerIds.has(s.retailerId)) return c.json({ error: `Duplicate stop for retailer ${s.retailerId}` }, 400);
      retailerIds.add(s.retailerId);

      const seq = s.stopSequence !== undefined ? Number(s.stopSequence) : i + 1;
      if (isNaN(seq) || seq < 1) return c.json({ error: `Invalid stop sequence` }, 400);
      if (sequences.has(seq)) return c.json({ error: `Duplicate stop sequence ${seq}` }, 400);
      sequences.add(seq);

      const ret = await c.env.DB.prepare(
        'SELECT id, name, address, contact_number, latitude, longitude, is_active FROM retailers WHERE id = ? AND company_id = ?'
      ).bind(s.retailerId, user.company_id).first() as any;

      if (!ret) return c.json({ error: `Retailer ${s.retailerId} not found` }, 404);
      if (ret.is_active === 0) return c.json({ error: `Cannot include deactivated retailer ${ret.name}` }, 400);

      const lat = ret.latitude || 0;
      const lng = ret.longitude || 0;

      stopDetails.push({
        id: crypto.randomUUID(),
        retailerId: ret.id,
        retailerName: ret.name,
        stopSequence: seq,
        address: ret.address || '',
        contactNumber: ret.contact_number || '',
        latitude: lat,
        longitude: lng,
        notes: s.notes || null
      });

      if (lat !== 0 || lng !== 0) coords.push({ latitude: lat, longitude: lng });
    }

    stopDetails.sort((a, b) => a.stopSequence - b.stopSequence);

    const osrmBaseUrl = c.env.OSRM_BASE_URL || 'https://router.project-osrm.org';
    const routing = await calculateRoadRoute(coords, osrmBaseUrl);

    // Delete existing stops and re-insert
    statements.push(
      c.env.DB.prepare('DELETE FROM planned_route_stops WHERE route_id = ?').bind(routeId)
    );

    for (const stop of stopDetails) {
      statements.push(
        c.env.DB.prepare(`
          INSERT INTO planned_route_stops (
            id, route_id, company_id, retailer_id, retailer_name, stop_sequence,
            address, contact_number, latitude, longitude, status, notes, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        `).bind(
          stop.id, routeId, user.company_id, stop.retailerId, stop.retailerName, stop.stopSequence,
          stop.address, stop.contactNumber, stop.latitude, stop.longitude, 'PENDING', stop.notes, now, now
        )
      );
    }

    statements.push(
      c.env.DB.prepare(`
        UPDATE planned_routes SET
          route_date = ?, name = ?, salesperson_id = ?, salesperson_name = ?,
          total_stops = ?, road_distance_meters = ?, road_duration_seconds = ?,
          route_geometry = ?, routing_provider = ?, polyline_precision = ?, routing_calculated_at = ?,
          version = version + 1, updated_at = ?
        WHERE id = ? AND company_id = ?
      `).bind(
        routeDate, name, salesperson.id, salesperson.full_name,
        stopDetails.length, routing.distanceMeters, routing.durationSeconds,
        routing.geometry, routing.provider, routing.polyline_precision, now, now, routeId, user.company_id
      )
    );
  } else {
    // Just update metadata
    statements.push(
      c.env.DB.prepare(`
        UPDATE planned_routes SET
          route_date = ?, name = ?, salesperson_id = ?, salesperson_name = ?,
          version = version + 1, updated_at = ?
        WHERE id = ? AND company_id = ?
      `).bind(routeDate, name, salesperson.id, salesperson.full_name, now, routeId, user.company_id)
    );
  }

  await c.env.DB.batch(statements);

  const updatedRoute = await c.env.DB.prepare('SELECT * FROM planned_routes WHERE id = ?').bind(routeId).first();
  const { results: updatedStops } = await c.env.DB.prepare(
    'SELECT * FROM planned_route_stops WHERE route_id = ? ORDER BY stop_sequence ASC'
  ).bind(routeId).all();

  return c.json({
    success: true,
    route: updatedRoute,
    stops: updatedStops || []
  });
});

// 5b. Operational Route Reassignment (Owner & Admin: Reassign route to another field rep)
router.post('/:id/reassign', async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'route:reassign') && !canPerform(user.role, 'route:assign')) {
    return c.json({ error: 'Permission denied: route:assign or route:reassign required' }, 403);
  }

  const routeId = c.req.param('id');
  const existing = await c.env.DB.prepare('SELECT * FROM planned_routes WHERE id = ? AND company_id = ?')
    .bind(routeId, user.company_id)
    .first() as any;

  if (!existing) {
    return c.json({ error: 'Route not found' }, 404);
  }

  if (existing.status === 'COMPLETED' || existing.status === 'CANCELLED') {
    return c.json({ error: `Cannot reassign route with status ${existing.status}` }, 400);
  }

  const body = await c.req.json().catch(() => ({}));
  const targetSalespersonId = body.salespersonId;

  if (!targetSalespersonId || typeof targetSalespersonId !== 'string') {
    return c.json({ error: 'salespersonId is required' }, 400);
  }

  const newSalesperson = await c.env.DB.prepare(
    `SELECT u.id, u.full_name, COALESCE(om.role, u.role) AS role, u.is_active, COALESCE(om.is_active, u.is_active) AS membership_active
     FROM users u
     LEFT JOIN organization_memberships om ON om.user_id = u.id AND om.organization_id = ?
     WHERE u.id = ? AND (om.organization_id = ? OR u.company_id = ?)`
  ).bind(user.company_id, targetSalespersonId, user.company_id, user.company_id).first() as any;

  if (!newSalesperson) return c.json({ error: 'Target salesperson not found in company' }, 404);
  if (newSalesperson.is_active === 0 || newSalesperson.membership_active === 0) return c.json({ error: 'Cannot assign route to deactivated salesperson' }, 400);
  if (normalizeRole(newSalesperson.role) !== 'SALES') return c.json({ error: `User is not a salesperson (role: ${newSalesperson.role})` }, 400);

  const now = Date.now();
  const statements = [
    c.env.DB.prepare(`
      UPDATE planned_routes SET
        salesperson_id = ?, salesperson_name = ?, version = version + 1, updated_at = ?
      WHERE id = ? AND company_id = ?
    `).bind(newSalesperson.id, newSalesperson.full_name, now, routeId, user.company_id),
    c.env.DB.prepare(`
      INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp)
      VALUES (?, ?, ?, ?, ?, ?, ?)
    `).bind(
      crypto.randomUUID(), user.company_id, user.sub, 'ROUTE_REASSIGNED', routeId,
      `Route "${existing.name}" reassigned from ${existing.salesperson_name} to ${newSalesperson.full_name} by ${user.role}`, now
    )
  ];

  await c.env.DB.batch(statements);

  const updatedRoute = await c.env.DB.prepare('SELECT * FROM planned_routes WHERE id = ?').bind(routeId).first();
  return c.json({
    success: true,
    message: `Route successfully reassigned to ${newSalesperson.full_name}`,
    route: updatedRoute
  });
});

// 5c. Operational Stop Reordering (Owner & Admin: Reorder stops for road optimization)
router.put('/:id/reorder-stops', async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'route:reorder')) {
    return c.json({ error: 'Permission denied: route:reorder required to reorder stops' }, 403);
  }

  const routeId = c.req.param('id');
  const existing = await c.env.DB.prepare('SELECT * FROM planned_routes WHERE id = ? AND company_id = ?')
    .bind(routeId, user.company_id)
    .first() as any;

  if (!existing) {
    return c.json({ error: 'Route not found' }, 404);
  }

  if (existing.status === 'COMPLETED' || existing.status === 'CANCELLED') {
    return c.json({ error: `Cannot reorder stops on ${existing.status} route` }, 400);
  }

  const body = await c.req.json().catch(() => ({}));
  const orderedStopIds = body.orderedStopIds; // Array of stop IDs in desired sequence
  if (!Array.isArray(orderedStopIds) || orderedStopIds.length < 1) {
    return c.json({ error: 'orderedStopIds array is required' }, 400);
  }

  const now = Date.now();
  const statements: any[] = [];
  // Two-pass atomic resequence with positive offset to satisfy both
  // CHECK(stop_sequence >= 1) and UNIQUE(route_id, stop_sequence) inside SQLite/D1 batch
  const tempOffset = 1000000;
  for (let i = 0; i < orderedStopIds.length; i++) {
    const stopId = orderedStopIds[i];
    statements.push(
      c.env.DB.prepare(`
        UPDATE planned_route_stops SET
          stop_sequence = ?, updated_at = ?
        WHERE id = ? AND route_id = ? AND company_id = ?
      `).bind(tempOffset + i + 1, now, stopId, routeId, user.company_id)
    );
  }
  for (let i = 0; i < orderedStopIds.length; i++) {
    const stopId = orderedStopIds[i];
    statements.push(
      c.env.DB.prepare(`
        UPDATE planned_route_stops SET
          stop_sequence = ?, updated_at = ?
        WHERE id = ? AND route_id = ? AND company_id = ?
      `).bind(i + 1, now, stopId, routeId, user.company_id)
    );
  }

  statements.push(
    c.env.DB.prepare(`
      UPDATE planned_routes SET
        version = version + 1, updated_at = ?
      WHERE id = ? AND company_id = ?
    `).bind(now, routeId, user.company_id)
  );

  statements.push(
    c.env.DB.prepare(`
      INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp)
      VALUES (?, ?, ?, ?, ?, ?, ?)
    `).bind(
      crypto.randomUUID(), user.company_id, user.sub, 'ROUTE_REORDERED', routeId,
      `Route "${existing.name}" stops resequenced by ${user.role}`, now
    )
  );

  await c.env.DB.batch(statements);

  const updatedStops = await c.env.DB.prepare(
    'SELECT * FROM planned_route_stops WHERE route_id = ? ORDER BY stop_sequence ASC'
  ).bind(routeId).all();

  return c.json({
    success: true,
    message: 'Stops successfully reordered',
    stops: updatedStops.results || []
  });
});

// 6. Publish route (Atomic validation, strictly does NOT touch stock or orders)
router.post('/:id/publish', async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'route:publish')) {
    return c.json({ error: 'Permission denied: owner or admin role required to publish routes' }, 403);
  }

  const routeId = c.req.param('id');
  const route = await c.env.DB.prepare('SELECT * FROM planned_routes WHERE id = ? AND company_id = ?')
    .bind(routeId, user.company_id)
    .first() as any;

  if (!route) {
    return c.json({ error: 'Planned route not found' }, 404);
  }

  if (route.status === 'PUBLISHED') {
    return c.json({ success: true, idempotent: true, route });
  }

  if (route.status !== 'DRAFT') {
    return c.json({ error: `Cannot publish route with status ${route.status}` }, 400);
  }

  // Ensure route has at least 1 stop
  if (route.total_stops < 1) {
    return c.json({ error: 'Cannot publish a route with zero stops' }, 400);
  }

  // Ensure salesperson is still active
  const salesperson = await c.env.DB.prepare('SELECT id, is_active FROM users WHERE id = ? AND company_id = ?')
    .bind(route.salesperson_id, user.company_id).first() as any;
  if (!salesperson || salesperson.is_active === 0) {
    return c.json({ error: 'Cannot publish route: assigned salesperson is inactive or not found' }, 400);
  }

  // Ensure all retailers are still active
  const { results: stops } = await c.env.DB.prepare('SELECT retailer_id, stop_sequence FROM planned_route_stops WHERE route_id = ?')
    .bind(routeId).all();

  for (const s of (stops as any[])) {
    const ret = await c.env.DB.prepare('SELECT id, name, is_active FROM retailers WHERE id = ? AND company_id = ?')
      .bind(s.retailer_id, user.company_id).first() as any;
    if (!ret || ret.is_active === 0) {
      return c.json({ error: `Cannot publish route: retailer ${ret?.name || s.retailer_id} is inactive` }, 400);
    }
  }

  const now = Date.now();
  const statements = [
    c.env.DB.prepare(`
      UPDATE planned_routes SET
        status = 'PUBLISHED', published_at = ?, published_by = ?, updated_at = ?
      WHERE id = ? AND status = 'DRAFT'
    `).bind(now, user.sub, now, routeId),
    c.env.DB.prepare(`
      INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp)
      VALUES (?, ?, ?, ?, ?, ?, ?)
    `).bind(
      crypto.randomUUID(), user.company_id, user.sub, 'ROUTE_PUBLISHED', routeId,
      `Route "${route.name}" published for ${route.salesperson_name} with ${route.total_stops} stops`, now
    )
  ];

  await c.env.DB.batch(statements);

  const publishedRoute = await c.env.DB.prepare('SELECT * FROM planned_routes WHERE id = ?').bind(routeId).first();
  return c.json({
    success: true,
    route: publishedRoute
  });
});

// 7. Cancel route
router.post('/:id/cancel', async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'route:cancel')) {
    return c.json({ error: 'Permission denied: route:cancel required to cancel routes' }, 403);
  }

  const routeId = c.req.param('id');
  const route = await c.env.DB.prepare('SELECT * FROM planned_routes WHERE id = ? AND company_id = ?')
    .bind(routeId, user.company_id)
    .first() as any;

  if (!route) {
    return c.json({ error: 'Planned route not found' }, 404);
  }

  if (route.status === 'CANCELLED') {
    return c.json({ success: true, idempotent: true });
  }

  const body = await c.req.json().catch(() => ({}));
  const reason = body.reason?.trim() || 'Cancelled by manager';
  const now = Date.now();

  const statements = [
    c.env.DB.prepare(`
      UPDATE planned_routes SET
        status = 'CANCELLED', cancelled_at = ?, cancelled_by = ?,
        cancellation_reason = ?, updated_at = ?
      WHERE id = ? AND company_id = ?
    `).bind(now, user.sub, reason, now, routeId, user.company_id),
    c.env.DB.prepare(`
      INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp)
      VALUES (?, ?, ?, ?, ?, ?, ?)
    `).bind(
      crypto.randomUUID(), user.company_id, user.sub, 'ROUTE_CANCELLED', routeId,
      `Route "${route.name}" cancelled: ${reason}`, now
    )
  ];

  await c.env.DB.batch(statements);

  return c.json({ success: true });
});

// 7b. Recalculate road geometry for a route (Owner/Admin: refresh when routing provider becomes available)
router.post('/:id/recalculate-geometry', async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'route:edit')) {
    return c.json({ error: 'Permission denied: route:edit required to recalculate route geometry' }, 403);
  }

  const routeId = c.req.param('id');
  const route = await c.env.DB.prepare('SELECT * FROM planned_routes WHERE id = ? AND company_id = ?')
    .bind(routeId, user.company_id)
    .first() as any;

  if (!route) {
    return c.json({ error: 'Planned route not found' }, 404);
  }

  // Fetch stops in sequence with coordinates
  const { results: stops } = await c.env.DB.prepare(
    'SELECT retailer_id, retailer_name, latitude, longitude, stop_sequence FROM planned_route_stops WHERE route_id = ? AND company_id = ? ORDER BY stop_sequence ASC'
  ).bind(routeId, user.company_id).all() as { results: any[] };

  const stopList = (stops || []).filter((s: any) => s.latitude !== 0 || s.longitude !== 0);

  if (stopList.length < 2) {
    return c.json({
      error: 'Need at least 2 stops with valid coordinates to recalculate road geometry',
      routeId
    }, 400);
  }

  const coords = stopList.map((s) => ({ latitude: s.latitude, longitude: s.longitude }));
  const osrmBaseUrl = c.env.OSRM_BASE_URL || 'https://router.project-osrm.org';
  const routing = await calculateRoadRoute(coords, osrmBaseUrl);

  const now = Date.now();
  await c.env.DB.batch([
    c.env.DB.prepare(`
      UPDATE planned_routes SET
        route_geometry = ?, routing_provider = ?, polyline_precision = ?,
        routing_calculated_at = ?, road_distance_meters = ?, road_duration_seconds = ?,
        version = version + 1, updated_at = ?
      WHERE id = ? AND company_id = ?
    `).bind(
      routing.geometry, routing.provider, routing.polyline_precision, now,
      routing.distanceMeters, routing.durationSeconds, now, routeId, user.company_id
    ),
    c.env.DB.prepare(`
      INSERT INTO audit_logs (id, company_id, user_id, action, entity_id, details, timestamp)
      VALUES (?, ?, ?, ?, ?, ?, ?)
    `).bind(
      crypto.randomUUID(), user.company_id, user.sub, 'ROUTE_GEOMETRY_RECALCULATED', routeId,
      `Route geometry recalculated for "${route.name}" via ${routing.provider} (fallback: ${routing.isFallback})`, now
    )
  ]);

  const updatedRoute = await c.env.DB.prepare('SELECT * FROM planned_routes WHERE id = ?').bind(routeId).first();
  return c.json({
    success: true,
    route: updatedRoute,
    recalculated: true,
    provider: routing.provider,
    isFallback: routing.isFallback,
    polyline_precision: routing.polyline_precision,
    distanceMeters: routing.distanceMeters,
    durationSeconds: routing.durationSeconds
  });
});

// 8. Update individual stop status (Salesperson field action)
router.post('/:routeId/stops/:stopId/status', async (c) => {
  const user = c.get('user');
  const routeId = c.req.param('routeId');
  const stopId = c.req.param('stopId');

  const route = await c.env.DB.prepare('SELECT * FROM planned_routes WHERE id = ? AND company_id = ?')
    .bind(routeId, user.company_id)
    .first() as any;

  if (!route) {
    return c.json({ error: 'Route not found' }, 404);
  }

  const isPlanner = canPerform(user.role, 'route:plan');
  if (!isPlanner) {
    // Salesperson can only update stops on their assigned published routes
    if (route.salesperson_id !== user.sub || route.status !== 'PUBLISHED') {
      return c.json({ error: 'Permission denied: stop can only be updated by the assigned salesperson on a published route' }, 403);
    }
  }

  const stop = await c.env.DB.prepare('SELECT * FROM planned_route_stops WHERE id = ? AND route_id = ? AND company_id = ?')
    .bind(stopId, routeId, user.company_id)
    .first() as any;

  if (!stop) {
    return c.json({ error: 'Stop not found on this route' }, 404);
  }

  const body = await c.req.json().catch(() => ({}));
  const status = body.status;
  const notes = body.notes !== undefined ? String(body.notes) : stop.notes;

  if (status !== 'VISITED' && status !== 'SKIPPED' && status !== 'PENDING') {
    return c.json({ error: 'Status must be VISITED, SKIPPED, or PENDING' }, 400);
  }

  const now = Date.now();
  const clientVisitedAt = typeof body.visitedAt === 'number' && body.visitedAt > 0 ? body.visitedAt : null;
  const clientTimestamp = typeof body.clientTimestamp === 'number' && body.clientTimestamp > 0 ? body.clientTimestamp : now;

  // Stale event & transition guard:
  // For field salespersons, a VISITED stop is finalized and cannot be regressed to PENDING or SKIPPED,
  // regardless of client device timestamps (protects against clock skew and delayed outbox events).
  // Authorized planners (e.g. Owner/Admin with 'route:plan') may correct stop statuses if needed.
  if (!isPlanner && stop.status === 'VISITED' && status !== 'VISITED') {
    return c.json({
      success: true,
      idempotent: true,
      ignoredStale: true,
      message: 'Stop status regression rejected; stop is already finalized as VISITED',
      stop
    });
  }

  // Idempotent duplicate: if status, visited_at, and notes match, return immediately
  if (stop.status === status && (status !== 'VISITED' || stop.visited_at === (clientVisitedAt || stop.visited_at)) && stop.notes === notes) {
    return c.json({
      success: true,
      idempotent: true,
      stop
    });
  }

  const visitedAt = status === 'VISITED' ? (stop.visited_at || clientVisitedAt || now) : null;

  await c.env.DB.prepare(`
    UPDATE planned_route_stops SET
      status = ?, visited_at = ?, notes = ?, updated_at = ?
    WHERE id = ? AND route_id = ? AND company_id = ?
  `).bind(status, visitedAt, notes, now, stopId, routeId, user.company_id).run();

  const updatedStop = await c.env.DB.prepare('SELECT * FROM planned_route_stops WHERE id = ? AND company_id = ?')
    .bind(stopId, user.company_id)
    .first();

  return c.json({
    success: true,
    stop: updatedStop
  });
});

const VALID_VISIT_DAYS = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'] as const;
const VALID_FREQUENCIES = ['DAILY', 'WEEKLY', 'BIWEEKLY', 'MONTHLY'] as const;

// 11. Get weekly shop visit schedules for a route (+ day-wise summary)
router.get('/:id/schedules', async (c) => {
  const user = c.get('user');
  const routeId = c.req.param('id');
  const isPlanner = canPerform(user.role, 'route:monitor') || canPerform(user.role, 'route:plan');
  const isSales = canPerform(user.role, 'route:execute') && canPerform(user.role, 'route:read');
  if (!isPlanner && !isSales) {
    return c.json({ error: 'Permission denied' }, 403);
  }

  const route = await c.env.DB.prepare('SELECT id, company_id, salesperson_id, status FROM planned_routes WHERE id = ? AND company_id = ?')
    .bind(routeId, user.company_id)
    .first() as any;
  if (!route) return c.json({ error: 'Route not found' }, 404);
  if (!isPlanner && (route.salesperson_id !== user.sub || route.status !== 'PUBLISHED')) {
    return c.json({ error: 'Permission denied: cannot view schedules for this route' }, 403);
  }

  const { results } = await c.env.DB.prepare(`
    SELECT retailer_id, day_of_week, frequency, is_active, updated_at
    FROM route_shop_schedules
    WHERE company_id = ? AND route_id = ? AND is_active = 1
    ORDER BY retailer_id, day_of_week
  `).bind(user.company_id, routeId).all() as { results: any[] };

  const daySummary: Record<string, number> = {
    MON: 0, TUE: 0, WED: 0, THU: 0, FRI: 0, SAT: 0, SUN: 0,
  };
  const schedulesByRetailer: Record<string, { days: string[]; frequency: string }> = {};

  for (const row of results || []) {
    if (daySummary[row.day_of_week] !== undefined) daySummary[row.day_of_week]++;
    if (!schedulesByRetailer[row.retailer_id]) {
      schedulesByRetailer[row.retailer_id] = { days: [], frequency: row.frequency || 'WEEKLY' };
    }
    schedulesByRetailer[row.retailer_id].days.push(row.day_of_week);
  }

  return c.json({
    success: true,
    routeId,
    timezone: 'Asia/Kolkata',
    daySummary,
    schedulesByRetailer,
    schedules: results || [],
  });
});

// 12. Save / bulk-assign weekly shop visit schedules for a route (atomic D1 batch)
router.put('/:id/schedules', async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'route:edit')) {
    return c.json({ error: 'Permission denied: route:edit required' }, 403);
  }

  const routeId = c.req.param('id');
  const route = await c.env.DB.prepare('SELECT id, status FROM planned_routes WHERE id = ? AND company_id = ?')
    .bind(routeId, user.company_id)
    .first() as any;
  if (!route) return c.json({ error: 'Route not found' }, 404);
  if (route.status === 'CANCELLED') {
    return c.json({ error: 'Cannot edit schedules on a cancelled route' }, 400);
  }

  const { results: routeStops } = await c.env.DB.prepare(
    'SELECT retailer_id FROM planned_route_stops WHERE company_id = ? AND route_id = ?'
  ).bind(user.company_id, routeId).all() as { results: Array<{ retailer_id: string }> };
  const validRetailerIds = new Set((routeStops || []).map((s: any) => s.retailer_id));

  const body = await c.req.json().catch(() => ({}));
  const now = Date.now();
  const statements: D1PreparedStatement[] = [];

  if (body.bulkAssign && typeof body.bulkAssign === 'object') {
    const day = String(body.bulkAssign.day || '').toUpperCase();
    const freq = String(body.bulkAssign.frequency || 'WEEKLY').toUpperCase();
    const mode = String(body.bulkAssign.mode || 'ADD').toUpperCase();
    const targetIds: string[] = Array.isArray(body.bulkAssign.retailerIds) && body.bulkAssign.retailerIds.length > 0
      ? body.bulkAssign.retailerIds.map(String)
      : [...validRetailerIds];

    if (!VALID_VISIT_DAYS.includes(day as any)) {
      return c.json({ error: `Invalid day_of_week: ${day}` }, 400);
    }
    if (!VALID_FREQUENCIES.includes(freq as any)) {
      return c.json({ error: `Invalid frequency: ${freq}` }, 400);
    }

    for (const retailerId of targetIds) {
      if (!validRetailerIds.has(retailerId)) {
        return c.json({ error: `Retailer ${retailerId} does not belong to route ${routeId}` }, 400);
      }
      if (mode === 'REPLACE') {
        statements.push(
          c.env.DB.prepare('DELETE FROM route_shop_schedules WHERE company_id = ? AND route_id = ? AND retailer_id = ?')
            .bind(user.company_id, routeId, retailerId)
        );
      }
      statements.push(
        c.env.DB.prepare(`
          INSERT OR REPLACE INTO route_shop_schedules
            (id, company_id, route_id, retailer_id, day_of_week, frequency, is_active, created_by, created_at, updated_at)
          VALUES (?, ?, ?, ?, ?, ?, 1, ?, ?, ?)
        `).bind(`sched_${routeId}_${retailerId}_${day}`, user.company_id, routeId, retailerId, day, freq, user.sub, now, now)
      );
    }
  } else if (Array.isArray(body.assignments)) {
    for (const item of body.assignments) {
      const retailerId = String(item?.retailerId || '');
      if (!validRetailerIds.has(retailerId)) {
        return c.json({ error: `Retailer ${retailerId} does not belong to route ${routeId}` }, 400);
      }
      const freq = String(item?.frequency || 'WEEKLY').toUpperCase();
      if (!VALID_FREQUENCIES.includes(freq as any)) {
        return c.json({ error: `Invalid frequency: ${freq}` }, 400);
      }
      const days: string[] = [...new Set((Array.isArray(item?.days) ? item.days : []).map((d: any) => String(d).toUpperCase()))] as string[];
      for (const d of days) {
        if (!VALID_VISIT_DAYS.includes(d as any)) {
          return c.json({ error: `Invalid day_of_week: ${d}` }, 400);
        }
      }

      statements.push(
        c.env.DB.prepare('DELETE FROM route_shop_schedules WHERE company_id = ? AND route_id = ? AND retailer_id = ?')
          .bind(user.company_id, routeId, retailerId)
      );
      for (const d of days) {
        statements.push(
          c.env.DB.prepare(`
            INSERT INTO route_shop_schedules
              (id, company_id, route_id, retailer_id, day_of_week, frequency, is_active, created_by, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, 1, ?, ?, ?)
          `).bind(`sched_${routeId}_${retailerId}_${d}`, user.company_id, routeId, retailerId, d, freq, user.sub, now, now)
        );
      }
    }
  } else {
    return c.json({ error: 'Provide assignments array or bulkAssign object' }, 400);
  }

  if (statements.length > 0) {
    await c.env.DB.batch(statements);
  }

  const { results: updated } = await c.env.DB.prepare(
    'SELECT retailer_id, day_of_week, frequency FROM route_shop_schedules WHERE company_id = ? AND route_id = ? AND is_active = 1'
  ).bind(user.company_id, routeId).all() as { results: any[] };

  const daySummary: Record<string, number> = {
    MON: 0, TUE: 0, WED: 0, THU: 0, FRI: 0, SAT: 0, SUN: 0,
  };
  for (const row of updated || []) {
    if (daySummary[row.day_of_week] !== undefined) daySummary[row.day_of_week]++;
  }

  return c.json({
    success: true,
    routeId,
    timezone: 'Asia/Kolkata',
    daySummary,
    totalScheduleEntries: (updated || []).length,
  });
});

// 13. Owner / Admin / Route Manager Visit Monitoring Summary for a Route
router.get('/:id/visit-summary', async (c) => {
  const user = c.get('user');
  if (!canPerform(user.role, 'route:monitor') && !canPerform(user.role, 'route:plan')) {
    return c.json({ error: 'Permission denied: route:monitor or route:plan required' }, 403);
  }

  const routeId = c.req.param('id');
  const dayFilter = (c.req.query('day') || '').toUpperCase();
  const route = await c.env.DB.prepare('SELECT id, name, route_date, salesperson_id, salesperson_name, status FROM planned_routes WHERE id = ? AND company_id = ?')
    .bind(routeId, user.company_id)
    .first() as any;
  if (!route) return c.json({ error: 'Route not found' }, 404);

  const { results: stops } = await c.env.DB.prepare(`
    SELECT s.id, s.retailer_id, s.retailer_name, s.stop_sequence, s.status, s.visited_at, s.notes
    FROM planned_route_stops s
    WHERE s.company_id = ? AND s.route_id = ?
    ORDER BY s.stop_sequence ASC
  `).bind(user.company_id, routeId).all() as { results: any[] };

  const { results: scheds } = await c.env.DB.prepare(
    'SELECT retailer_id, day_of_week FROM route_shop_schedules WHERE company_id = ? AND route_id = ? AND is_active = 1'
  ).bind(user.company_id, routeId).all() as { results: any[] };

  const daysByRetailer: Record<string, string[]> = {};
  for (const sc of scheds || []) {
    if (!daysByRetailer[sc.retailer_id]) daysByRetailer[sc.retailer_id] = [];
    daysByRetailer[sc.retailer_id].push(sc.day_of_week);
  }

  const filtered = (stops || [])
    .map((st: any) => ({ ...st, visitDays: daysByRetailer[st.retailer_id] || [] }))
    .filter((st: any) => !dayFilter || st.visitDays.includes(dayFilter));

  const totalStops = filtered.length;
  const completedVisits = filtered.filter((s: any) => s.status === 'VISITED').length;
  const skippedVisits = filtered.filter((s: any) => s.status === 'SKIPPED').length;
  const pendingVisits = filtered.filter((s: any) => s.status === 'PENDING').length;
  const completionPercent = totalStops > 0 ? Math.round((completedVisits / totalStops) * 100) : 0;

  return c.json({
    success: true,
    timezone: 'Asia/Kolkata',
    route,
    dayFilter: dayFilter || null,
    totalStops,
    completedVisits,
    pendingVisits,
    skippedVisits,
    completionPercent,
    stops: filtered,
  });
});

  return router;
}
