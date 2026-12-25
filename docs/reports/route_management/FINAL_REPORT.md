# Routidrow — Route Management Implementation & Verification Report

**Date:** `2026-12-25`  
**Scope:** Route creation, Map/List shop selection, weekly visit scheduling, bulk day assignment, stop sequence reordering, salesperson assignment, visit monitoring summary, and dashboard metrics.  
**Safety:** Zero commits, zero pushes, zero production deploys, zero destructive Git commands. Existing applied migrations (`0001`–`0032`) were NOT altered (new schema added strictly in `0033_route_visit_schedules.sql`).

---

## 1. Naming & Existing Architecture Found
- **Official Product Identity:** **Routidrow** (`com.routidrow.distributor.debug` / `RoutidrowApp`).
- **Legacy References (untouched as instructed):** `RouteFlow` remains inside historical backend worker names (`routeflow-api-staging`, `routeflow-db-staging`) and older test descriptions.
- **Reused Infrastructure:**
  - `planned_routes`, `planned_route_stops`, `beats`, `user_beat_assignments`, `organization_memberships`.
  - Existing `/planned-routes` routes (`POST /`, `GET /`, `GET /:id`, `PUT /:id`, `POST /:id/reassign`, `PUT /:id/reorder-stops`, `POST /:id/publish`, `POST /:id/cancel`, `POST /:id/recalculate-geometry`, `POST /:routeId/stops/:stopId/status`).
  - Flutter `CreateEditRouteScreen`, `AddShopSheet`, `AdminRouteOperationsView`, `role_shell.dart`.

---

## 2. New Functionality Implemented

### A. Database Migration (`0033_route_visit_schedules.sql`)
- Added `D:\app\backend\migrations\0033_route_visit_schedules.sql` (not yet applied to staging/production).
- Table: `route_shop_schedules` (`id`, `company_id`, `route_id`, `retailer_id`, `day_of_week` `MON`–`SUN`, `frequency` `DAILY|WEEKLY|BIWEEKLY|MONTHLY`, `is_active`, `created_by`, `created_at`, `updated_at`).
- Enforces `UNIQUE(company_id, route_id, retailer_id, day_of_week)` + foreign keys to `companies`, `planned_routes ON DELETE CASCADE`, and `retailers`.

### B. Backend Endpoints (`D:\app\backend\src\planned-routes.ts`)
- **`GET /planned-routes/dashboard/summary`** *(registered before `/:id`)*: real DB counts for `totalRoutes`, `activeRoutes`, `draftRoutes`, `cancelledRoutes`, `totalShops`, `totalAssignedShops`, `unassignedShops`, `assignedSalespeople`, `scheduledVisits`, `completedVisits`, `pendingVisits`, `skippedVisits`, `timezone: 'Asia/Kolkata'`.
- **`GET /planned-routes/:id/schedules`**: tenant-scoped schedules per retailer + `daySummary` (`MON`–`SUN`). Sales can only read their own `PUBLISHED` route.
- **`PUT /planned-routes/:id/schedules`**: atomic D1 batch supporting both per-shop `assignments` and `bulkAssign` (`ADD` / `REPLACE`). Rejects invalid days, invalid frequencies, foreign retailer IDs, and edits on `CANCELLED` routes.
- **`GET /planned-routes/:id/visit-summary`**: owner/admin/route_manager monitoring endpoint with `?day=MON` filter, `completedVisits`, `pendingVisits`, `skippedVisits`, and `completionPercent`.

### C. Flutter UI (`D:\app\flutter\lib\screens\views\create_edit_route_screen.dart`)
- Modernized layout: clean header card, pill-style **`List` | `Map` | `Stops (N)`** tab switcher (overflow-safe `FittedBox`), card-style List rows with `No GPS` & `Route:` badges, `+ New Shop` button via `AddShopSheet` (auto-adds as next stop without losing route state), full-width Stops cards.
- **Weekly Visit Days:** `MON`–`SUN` toggle chips per stop card inside **Stops (N)**.
- **Bulk Assign Day:** horizontal `MON`–`SUN` chips with live stop counts at the top of **Stops (N)**.
- Persists schedules automatically to `PUT /planned-routes/:id/schedules` after creating/saving the route.
- Landscape-safe scrollable layout (fixed `BOTTOM OVERFLOWED BY 19 PIXELS` caught on Vivo 1935) and honest `401` message when in demo/offline session.

---

## 3. Earlier Bugs Fixed in Same Campaign
- `backend/src/index.ts:441`: Added `'ROUTE_MANAGER'` to `GET /retailers` (previously returned `403`).
- `backend/src/index.ts:2563`: Opened read-only `GET /employees` to `OWNER`, `ADMIN`, and `ROUTE_MANAGER` (scoped via `organization_memberships` + `users.company_id`).
- `backend/src/planned-routes.ts:325`: Aligned `POST /planned-routes` salesperson check to `organization_memberships`.
- `backend/migrations/0032_route_manager_role.sql`: Added idempotent backfill for `ROUTE_MANAGER` memberships.
- `backend/test/run-isolated-server.mjs`: Added pure-JS `splitSqlStatements` fallback when `python` is absent (`sync_e2e_real_wire_test.dart` now passes 6/6).

---

## 4. Verification Results

| Layer | Command / Suite | Result |
|---|---|---|
| Backend TypeScript | `npm run typecheck` (`tsc --noEmit`) | **PASS (`exit 0`)** |
| Backend Route & E2E Suites | `route-schedules-e2e` (Kurali Market Route), `planned-routes`, `five-role-rbac`, `role-manager-and-route-assign` | **PASS (14/14, `35.7s`)** |
| Flutter Route & Role Suites | `create_edit_route_screen_test.dart`, `role_routing_test.dart` | **PASS (13/13, `9s`)** |
| Live Staging D1 | `comp_brd_jodhpur` data integrity | **PASS (15 routes, 676 shops, 457 unique phones, 0 duplicates, 0 fake GPS)** |
| Vivo 1935 Device | Prior build (`Create New Route`, List/Map/Stops, reorder, validation, discard dialog, `+ New Shop`) | **PASS (verified prior to `0033` schedule UI addition)** |

---

## 5. Feature Checklist

| Requirement | Status |
|---|---|
| Named route creation + validation | **PASS** |
| Map Mode + List Mode shared state | **PASS** |
| Create new shop inside route (`+ New Shop`) | **PASS** |
| Weekly shop visit days (`MON`–`SUN`) + bulk assign | **PASS** (backend + Flutter + E2E) |
| Shop visit sequence (drag-and-drop + Up/Down) | **PASS** |
| Salesperson assignment & reassignment (org-scoped) | **PASS** |
| Route archive/cancel preserves shops & history | **PASS** |
| Owner visit monitoring & dashboard summary API | **PASS** |
| Real-device verification of new `MON`–`SUN` chips | **BLOCKED** (not yet rebuilt/installed after adding chips) |
| Live staging deployment of `0033` + backend changes | **BLOCKED** (awaiting explicit user approval) |

---

## 6. Deployment Requirements (When Approved)
1. Apply migration `0033_route_visit_schedules.sql` to `routeflow-db-staging` via `wrangler d1 migrations apply DB --remote --config wrangler.staging.toml`.
2. Deploy backend (`npx wrangler deploy --config wrangler.staging.toml`).
3. Create real login accounts (`brd_owner`, `brd_admin`, `brd_sales`, `brd_rm`) for `comp_brd_jodhpur` to eliminate `HTTP 401` demo-session errors on the Vivo phone.
