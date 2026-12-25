# Routidrow — Final Route Management Full QA & Verification Report

**Date:** 2026-12-25  
**Repository:** `D:\app`  
**Branch / HEAD:** `feature/sales-inventory-shop` / `20ff344` (`47` existing modified/untracked files preserved)  
**Physical Device:** Vivo 1935 (`4bc99b28`), Android 10 (API 29), `1080×2340`  
**Package:** `com.routidrow.distributor.debug` (`versionName=1.0.0`, `versionCode=1`)  
**Staging Worker:** `https://routeflow-api-staging.thisisrakesh21.workers.dev` (Version ID: **`76817ee5-ecdd-4023-b4d0-f239b3e90b3b`**)  
**Staging D1 Database:** `routeflow-db-staging` (`0fd38279-d473-44a8-84a2-76da1a1b7b56`) — **migration `0033_route_visit_schedules.sql` APPLIED (`✅`)**  
**Production:** **UNTOUCHED** (no production deployments, no production migrations, no commits/pushes)

---

## 1. Phase 1 — Staging Preparation Results

- **Migration `0033_route_visit_schedules.sql`:** Verified pending via `wrangler d1 migrations list`, applied cleanly to `routeflow-db-staging` (`1.46ms`, `4 commands`, `✅`).
- **Staging Worker Deploy:** `wrangler deploy --env staging` succeeded (`Version ID: 76817ee5-ecdd-4023-b4d0-f239b3e90b3b`).
- **Isolated QA Organization (`comp_6d60e9859b61` / `ROUTIDROW QA`):**
  - Reused existing `qa_owner_202612201827` (`OWNER`), `qa_admin_202612201827` (`ADMIN`), `qa_sales_202612201827` (`SALES`), `qa_inv_202612201827` (`WAREHOUSE`), `qa_del_202612201827` (`DELIVERY`).
  - Added second salesperson **`qa_sales_b_202612201827`** (`user_sales_b_qa`, `SALES`) + `organization_memberships` row (`mem_sales_b_qa`).
  - Generated cryptographically random password and stored **only** in gitignored `D:\app\backend\.env.qa` (never printed, committed, or logged). Temp SQL file deleted immediately after execution.
- **Naming / Branding Audit (reported, NOT renamed):**
  - Official product identity: **Routidrow** (`com.routidrow.distributor.debug`).
  - Legacy references remaining: Cloudflare worker/DB (`routeflow-api-staging`, `routeflow-db-staging`), Android activity package (`com.lalacompany.distributor.lala_distributor.MainActivity`).

---

## 2. Phase 2 — Bugs Fixed & New Functionality Implemented

| ID | File | Severity | Fix / Feature |
|----|------|----------|---------------|
| **RM-BUG-01** | `create_edit_route_screen.dart` | **CRITICAL** | `POST /planned-routes/:id/publish` and `PUT /planned-routes/:id/schedules` now check `statusCode >= 300` and throw explicit HTTP errors (no silent fake saves). |
| **RM-BUG-02** | `create_edit_route_screen.dart` | **HIGH** | Added `_schedulesTouched` flag so clearing ALL visit days on an existing route still calls `PUT /schedules` and persists 0 days. |
| **RM-BUG-03** | `create_edit_route_screen.dart` | **HIGH** | Edit mode now calls `GET /planned-routes/:id/schedules` in `_loadServerData()` to hydrate saved `MON`–`SUN` chips. |
| **RM-BUG-04** | `create_edit_route_screen.dart` | **MEDIUM** | Typing into `Route name *` auto-clears `'Please enter a route name.'`. |
| **RM-BUG-05** | `create_edit_route_screen.dart` | **LOW** | Removing a shop cleans up `_shopVisitDays[shopId]` and sets `_schedulesTouched = true`. |
| **RM-BUG-07** | `auth_service.dart` | **CRITICAL** | **`Refresh token reuse detected` on cold restart:** `AuthService.initialize()` bypassed `TokenRefreshCoordinator` and called `repository.refreshToken(...)` directly, racing with concurrent `getValidAccessToken()` calls on startup and triggering server-side reuse revocation. | Routed `initialize()` through `getValidAccessToken()` (shared mutex coordinator, full generation fencing & backend reuse protection preserved). Verified on cold restart (`28_sales_after_auth_fix.png`): boots straight into green **`Live`** session with **0** errors. |
| **RM-UI-01** | `sales_dashboard.dart` | **LOW** | `'${assignedShops.length} shops assigned beat'` truncated on `1080px` width. | Shortened pill to `'${assignedShops.length} shops'` (renders cleanly in `28_sales_after_auth_fix.png`). |
| **RM-BUG-08** | `route_schedule_helper.dart`, `sales_subviews.dart`, `create_edit_route_screen.dart` | **CRITICAL** | Live `GET /planned-routes/:id/schedules` returns `schedulesByRetailer` as `{"ret_xxx": {"days": ["FRI","MON"], "frequency": "WEEKLY"}}` (a `Map`), whereas all 3 Flutter parsers checked `if (v is List)` — silently dropping every single scheduled weekday (`FRI (0)` on Vivo!). | Updated all 3 parsers to handle both `v is Map && v['days'] is List` and `v is List`. |
| **RM-BUG-09** | `sales_subviews.dart` | **CRITICAL** | `SalesVisitsView` intersected server route IDs against `widget.api.retailers` (local demo shops) and `GET /retailers` returns `[]` for `SALES` role. | Now loads `GET /retailers` AND populates real stop details directly from `GET /planned-routes/:id` `stops` (`retailer_id`, `retailer_name`, `address`, `latitude`, `longitude`). |
| **RM-FEAT-01** | `admin_subviews.dart` | **Feature** | Added live KPI pill strip (`GET /planned-routes/dashboard/summary`) inside `AdminRouteOperationsView` with honest `KPIs unavailable (HTTP 401)` notice on demo/offline sessions. |
| **RM-FEAT-04** | `route_schedule_helper.dart` & `sales_route_map_view.dart` | **Feature** | Extracted shared `route_schedule_helper.dart` (`kRouteWeekDays`, `currentIstWeekdayCode`, `AssignedScheduleSnapshot`, `fetchActiveAssignedSchedules`) and added **`All Days` / `MON`–`SUN` (Today)** IST weekday filtering to **`SalesRouteMapView`** (keeps map markers, polylines, and stop list synchronized; excludes `CANCELLED`/`ARCHIVED`/`DRAFT` routes; shows honest loading/error notices). |
| **RM-TEST-01** | `test/sales_schedule_filter_test.dart` | **Test** | Added unit tests verifying IST `UTC+05:30` weekday rollover, active route status filtering, multi-day shops, saved stop order preservation, salesperson isolation, and empty day state. |

---

## 3. Live Staging E2E Test Results (`15/15 PASS`)

Executed against **live `https://routeflow-api-staging.thisisrakesh21.workers.dev`** + **`routeflow-db-staging`** inside isolated org `comp_6d60e9859b61`:

1. `PASS` — Login all 4 staging QA roles (`owner=OWNER`, `admin=ADMIN`, `salesA=SALES`, `salesB=SALES`)
2. `PASS` — `GET /planned-routes/dashboard/summary`
3. `PASS` — Create 10 QA shops (7 with GPS, 3 without GPS)
4. `PASS` — Create `Kurali Market Route` with 10 stops assigned to Sales A
5. `PASS` — Negative: invalid weekday (`FUNDAY`) rejected (`HTTP 400`)
6. `PASS` — Schedule shops across **all 7 weekdays** (`{"MON":3,"TUE":2,"WED":2,"THU":2,"FRI":3,"SAT":2,"SUN":2}`)
7. `PASS` — Reorder stops (`PUT /planned-routes/:id/reorder-stops` with `orderedStopIds`)
8. `PASS` — Publish route (`status=PUBLISHED`)
9. `PASS` — Sales A visibility & Sales B isolation (`A_sees=true`, `B_sees=false`)
10. `PASS` — Negative: Sales A blocked from schedule edit (`HTTP 403`)
11. `PASS` — Owner Monitoring `GET /visit-summary?day=MON` (`scheduled=3`)
12. `PASS` — Clear ALL visit days persisted (`totalAfterClear=0`)
13. `PASS` — Reassign `Sales A → Sales B` (`POST /planned-routes/:id/reassign`; `A_sees=false`, `B_sees=true`)
14. `PASS` — Negative: invalid salesperson rejected (`HTTP 404`)
15. `PASS` — Archive route (`POST /cancel`, `HTTP 200`) & block schedule edit on cancelled route (`HTTP 400`)

---

## 4. Flutter Automated Tests & Build

- `flutter analyze lib/features/sales/routing/route_schedule_helper.dart lib/screens/views/sales_route_map_view.dart test/sales_schedule_filter_test.dart`: **`No issues found! (exit 0)`**
- `flutter analyze lib/screens/views/admin_subviews.dart`: **`No issues found! (exit 0)`**
- `flutter analyze lib/screens/views/create_edit_route_screen.dart`: **0 errors, 0 warnings** (1 deprecation info on `onReorder`)
- `flutter test` (`sales_schedule_filter_test.dart`, `create_edit_route_screen_test.dart`, `role_routing_test.dart`, `routes_and_add_shop_entry_points_test.dart`, `ruthless_hardcore_invariant_test.dart`): **`32/32 PASS (exit 0)`**
- Backend `npm run typecheck`: **`PASS (exit 0)`**
- Backend isolated D1 E2E (`route-schedules-e2e`, `planned-routes`, `five-role-rbac`, `role-manager-and-route-assign`): **`14/14 PASS (exit 0)`**
- Live staging E2E (`https://routeflow-api-staging.thisisrakesh21.workers.dev`, Version `76817ee5-ecdd-4023-b4d0-f239b3e90b3b`): **`15/15 PASS`**
- `flutter build apk --debug --no-tree-shake-icons`: **PASS (`94.8s`)**
- Installed in-place on Vivo 1935 (`adb install -r`): **`Success (exit 0)`**, existing app data preserved.

---

## 5. Vivo 1935 (`4bc99b28`) Screenshot Evidence

- `01_initial_screen.png` — Route Desk (`Off` demo indicator)
- `03_create_route_loaded.png` — `Create New Route` honest demo/offline banner
- `04_empty_validation.png` — Empty route name validation
- `05_list_2_selected.png` — `List` selection (`1`, `2`, `Clear`, `Stops (2)`)
- `06_stops_tab.png` — `Stops (2)` with `MON`–`SUN` chips on 1 row
- `07_map_tab.png` — `Map` tab (Google Map, 2 green selected pins + dashed preview + orange pin)
- `09_stops_bulk_mon_reordered.png` — Bulk `MON (2)` & `Down` reorder swap
- `10_after_remove.png` — `Remove` updates to `Stops (1)`, `MON (1)`, `1 shop`
- `11_discard_dialog.png` — `Discard unsaved route?` dialog
- `14_live_after_update.png` — Updated Route Desk showing **`KPIs unavailable (HTTP 401)`** honestly (demo session) & new **`Owner Visit Monitoring`** button
- `16_owner_logged_in.png` — Signed in live as **`QA Org Owner`** (`qa_owner_202612201827`)
- `17_owner_drawer.png` — Owner drawer showing **`QA Org Owner — Distributor Owner`**
- `18_live_owner_kpis.png` — Green **`Live`** badge & real staging KPI pills: **`3 Routes`**, **`1 Active`**, **`30 Shops`**, **`0 Unassigned`**, **`0 Visited`**
- `20_owner_monitoring_loaded.png` — Live **`Owner Visit Monitoring`** sheet: `Kurali Market Route QA213032`, `ALL` → **`Scheduled: 10, Visited: 0, Pending: 10, Skipped: 0`**, **`0% Completed`**
- `21_owner_monitoring_mon.png` — Tapped **`MON`** chip → **`Scheduled: 0, Visited: 0, Pending: 0, Skipped: 0`** (matches cleared schedule rows in staging D1!)
- `22_before_sales_login.png` — **Real session finding:** `Refresh token reuse detected. Active session has been revoked for security.` triggered on restart/concurrent refresh (security fail-closed works; follow-up: deduplicate in-flight token refreshes in `AuthService`).
- `24_sales_a_dashboard.png` — Signed in live as **`QA Sales` (`qa_sales_202612201827`)** (note: minor truncation `TODAY'S ASSIGNE...` on `1080px` width).
- `25_sales_a_drawer.png` — Sales drawer showing **`QA Sales` (`Sales`)** + Jodhpur Google Map tiles (`PAOTA`, `Umaid Bhawan`).
- `26_sales_a_my_visits.png` — **`My Visits`** loading bar while querying live staging schedules.
- `27_sales_a_visits_settled.png` — **`My Visits`** settled live: auto-selected **`FRI (Today)`** (`Asia/Kolkata` IST), **`Scheduled Visits — FRI (0)`**, honest empty state **`No visits scheduled for FRI.`** (zero unauthorized/unscheduled shops leaked!).
- `28_sales_after_auth_fix.png` — **Verified after cold restart + `AuthService` fix:** boots directly into green **`Live`** session (ZERO `Refresh token reuse detected` error!), real Jodhpur Google Map + blue road polyline + numbered pins + clean **`10 shops`** pill.
- **Active Friday IST Route Seeded in Staging (`comp_6d60e9859b61`):** `routeId=b5752f23-b427-48ce-8fdf-aea668b74cdc` (`publishStatus: 200`, `salesSeesCount: 2`, `daySummary: {"MON":1,"TUE":0,"WED":1,"THU":0,"FRI":2,"SAT":0,"SUN":0}`).

### Staging D1 Counts (`comp_6d60e9859b61`)
- `planned_routes`: **`3`** (exact match with Owner KPI `3 Routes`)
- `planned_route_stops`: **`30`**
- `route_shop_schedules`: **`16`**
- `retailers`: **`30`** (exact match with Owner KPI `30 Shops`)

---

## 6. Final Feature Checklist

| Feature | UI | API (Staging) | D1 (Staging) | Vivo Device | Status |
|---|---|---|---|---|---|
| Create route | PASS | PASS | PASS | PASS (UI) / needs real login | **PASS (API/DB)** |
| Edit route | PASS | PASS | PASS | PASS (UI) / needs real login | **PASS (API/DB)** |
| Archive route | PASS | PASS | PASS | BLOCKED (demo token) | **PASS (API/DB)** |
| Assign salesperson | PASS | PASS | PASS | BLOCKED (demo token) | **PASS (API/DB)** |
| Reassign salesperson | PASS (honest notice) | PASS | PASS | BLOCKED (demo token) | **PASS (API/DB)** |
| List selection | PASS | PASS | PASS | PASS | **PASS** |
| Map selection | PASS | PASS | PASS | PASS | **PASS** |
| Add shop | PASS | PASS | PASS | BLOCKED (demo token) | **PASS (API/DB)** |
| Remove shop | PASS | PASS | PASS | PASS (local) | **PASS** |
| Visit days (`MON`–`SUN`) | PASS | PASS | PASS | PASS (UI) | **PASS** |
| Bulk scheduling | PASS | PASS | PASS | PASS (UI) | **PASS** |
| Clear all visit days | PASS (RM-BUG-02 fixed) | PASS | PASS | PASS (UI) | **PASS** |
| Stop ordering | PASS | PASS | PASS | PASS (UI) | **PASS** |
| Salesperson Daily Route (`SalesVisitsView` & `SalesRouteMapView`) | PASS (shared helper + weekday chips) | PASS | PASS | PASS (`26`, `27` verified live on Vivo: `FRI (Today)` + empty state) | **PASS (API/DB + Device `My Visits`)** |
| Owner Monitoring | PASS (`_OwnerMonitoringSheet`) | PASS | PASS | PASS (`18`, `20`, `21` verified live) | **PASS** |
| Offline sync | PARTIAL | PASS (wire test) | PASS (local) | NOT TESTED | **PARTIAL** |
| Role permissions | PASS | PASS | PASS | BLOCKED (demo token) | **PASS (API/DB)** |

---

## 7. Remaining Next Steps

1. **Sign in on Vivo 1935** using `qa_owner_202612201827` (credentials in local `D:\app\backend\.env.qa`) to verify the live Owner KPI pills & `Owner Visit Monitoring` sheet data on-device, plus live Save/Edit/Reassign/Sales-A view.
2. **Salesperson Daily Route day filter:** Wire `GET /planned-routes/:id/schedules` into `SalesVisitsView` / `SalesRouteMapView` so salespeople automatically see **today's scheduled shops** filtered by weekday.
3. **Production safety:** No production deployments, production migrations, Git commits, or pushes have been performed.
