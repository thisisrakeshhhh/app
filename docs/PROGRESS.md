# Routidrow Full Completion Progress

- **Repo:** `D:\app` | **Branch:** `feature/van-day` | **Baseline commit:** `d71f615`
- **Staging Worker:** `https://routeflow-api-staging.thisisrakesh21.workers.dev`
- **QA Org:** `ROUTIDROW QA` (`comp_6d60e9859b61`) — all test writes here only
- **Client Org:** `comp_brd_jodhpur` — **READ-ONLY** (never write/delete)
- **Production:** Frozen until written owner OK.

Status legend: `TODO` | `DOING` | `PASS` | `FAIL` | `BLOCKED` | `NOT TESTED`

---

## Stage Summary

| Stage | Name | Status | Commit | Evidence / Notes |
|---|---|---|---|---|
| 0 | Audit (Flutter, Backend, Web) | PASS | `d71f615` | 3 parallel read-only audits complete; findings cataloged below. |
| 1 | Finish shops, routes & 10 failing tests | DOING | `f9a63be` | Fixed empty `Call Shop` stub, drawer route leak, Sales delete dialogs, `beat_road_geometry_service.dart` offline crash, and 4 failing Flutter tests (`spatial_domain_and_owner_role_test`, `clean_map_all_roles_test` #3, `sales_high_velocity_ux_extended_test`, `screen_localization_and_accessibility_test`). |
| 2 | Data, sync, privacy & 2k scale | PASS (backend) | `2b0a9a4` | Fixed `/sync/pull` 250-row cap (`ORDER BY`, `offset`, `hasMore`, `nextOffset`). Added `sync-pull-pagination.test.mjs` (`3/3 PASS`). Offline Vivo test remains NOT TESTED (needs phone without PC tethering). |
| 3 | Products CSV, units, stock ledger | DOING | `2b0a9a4` | Removed dead `gstRate \|\| 5.0` in `sync.ts:762`. CSV import (`POST /products/import-csv`) already strictly validates HSN & GST rate. |
| 4 | Order to money full cycle | TODO | — | Wire local-only approvals, picking, dispatch, OTP, collections to real server APIs. |
| 5 | Van sale and day close | TODO | — | End-to-end trip load → bill → collect → unload → settle → close + offline series. |
| 6 | GST invoice PDF & credit notes | TODO | — | Intra/inter-state, rounding, gapless numbering, WhatsApp share, CA review list. |
| 7 | Printing (Bluetooth ESC/POS) | BLOCKED | — | Waiting on exact printer model and paper width (58mm/80mm) from owner. |
| 8 | Reports CSV & staff management | TODO | — | Wire staff role/route/status changes to server; reports & CSV export match ledger. |
| 9 | Design theme & Hindi/English | TODO | — | Bahi-khata palette (`#FAF5E9`, `#1F1A17`, `#8B1E2D`, `#1E6B45`, `#A3261B`, `#E8A01D`). |
| 10 | Security & reliability | DOING | `2b0a9a4` | Added explicit RBAC to `van-day.ts` (6 endpoints) + fixed raw `user.role` checks in `batch.ts`, `governance.ts`, `operating.ts`, `trips.ts`. Still TODO: web hardcoded creds, backup restore test, secrets scan report. |
| 11 | Release & resale | BLOCKED | — | Needs release keystore (`routidrow-release.jks`) and owner OK for prod deploy. |

---

## Stage 0 Audit — Key Findings to Fix

### High-Risk Security / Permission Findings
1. **Flutter drawer leak (`flutter/lib/screens/role_shell.dart:1214,1221,1229,1360-1375`):** Exposes `Add / Manage Routes` (`AdminRouteOperationsView`) to `SALES`, `WAREHOUSE`, and `DELIVERY`.
2. **Flutter demo role switcher (`flutter/lib/screens/role_shell.dart:557`):** App bar logo tap opens `_showRoleSwitchSheet` (`switchRoleForDemo`) for all roles. Also `login_view.dart:376` and `role_blocked_view.dart:110-137`.
3. **Backend `van-day.ts` missing role checks:**
   - `GET /van-day/company-settings` (`van-day.ts:21`)
   - `POST /van-day/device-series` (`van-day.ts:61`)
   - `GET /van-day/invoices` (`van-day.ts:166`) — also missing `LIMIT`
   - `GET /van-day/invoices/:id` (`van-day.ts:174`)
   - `GET /van-day/ledger/:retailerId/statement` (`van-day.ts:428`)
   - `POST /van-day/settlements/compute` (`van-day.ts:490`)
4. **Backend raw `user.role` checks missing `normalizeRole(...)`:**
   - `batch.ts:168, 236`
   - `governance.ts:234, 277, 312, 342`
   - `operating.ts:688`
   - `trips.ts:389, 588, 631`
   - `index.ts:4358`
5. **Web hardcoded credentials (`web/src/app/login/page.tsx`, `web/src/app/dashboard/page.tsx`):** Hardcoded `'RouteFlow@2026!'` and unconditional `'X-Automated-Test': 'true'` header in `web/src/lib/api.ts`.

### Critical Data / Sync / Tax Findings
6. **`/sync/pull` 250-row cap & broken pagination (`backend/src/sync.ts:1358,1375,1410`):** `fetchLimit` capped at 250, `lastServerSequence` unused in SQL `WHERE`, `hasMore: false` hardcoded.
7. **Dead silent default GST rate (`backend/src/sync.ts:762`):** `CREATE_PRODUCT` has `const gstRate = Number(payload?.gstRate || 5.0);`.

### Fake / Empty / Local-Only Flutter Buttons
8. **Empty stub:** `admin_dashboard.dart:678` — Inactive Shops `Call Shop` has `onPressed: () {}`.
9. **Sales local-only / misleading delete dialogs:** Verify `sales_dashboard.dart:2871`, `sales_route_map_view.dart:1080`, `sales_subviews.dart:2114` (confirm removal from `d71f615` / clean up dead dialog).
10. **Local-only mutations in `flutter/lib/services/api_service.dart`:** `approveNewShop`, `approveOrderByOwner`, `addDeliveryTruck`, `assignStaffRole`, `assignSalespersonRoutes`, `toggleStaffStatus`, `registerScheme`, `updateRetailerCreditLimit`, `settleDriverCashHandover`, `recordVanSettlement`, `markDeliveryComplete`, `confirmAndStartDeliveryTrip`, `reportDeliveryIncident`, `removeShopFromTodayBeat`, `deleteRetailer`, `startShopVisit`, `endShopVisit`, `updateProduct`, `restockProduct`, `removeProduct`, `transferStockToCar`, `receiveTruckInward`.
11. **Demo OTP fallback:** `delivery_dashboard.dart:636` (`Complete Delivery (Skip OTP)`), `delivery_subviews.dart:90,781-857`, `logistics_view.dart:88-141`.

### Web Folder Fake / Local-Only Handlers
12. Warehouse `+ Add SKU`, `Load Van Transfer`; Sales `Punch In/Check Out`, `Collect Payment`, `File Return Claim`; Owner `Reassign Rep`, `Optimize Sequence`, `Add/Toggle Scheme`.
13. `DeliveryView` OTP validates against hardcoded `'1234'` client-side while `serverDispatchAndDeliver` fetches `debugOtp`.
14. `RouteFlowWebMap.tsx` uses hardcoded beat polylines & demo GPS pins.

---

## Stage 1 Checklist (DOING)
- [ ] Verify & clean up any remaining dead delete/fake buttons (`admin_dashboard.dart:678`, `role_shell.dart` drawer leak & demo role switcher, `sales_subviews.dart` dead `_showDeleteShopDialog`).
- [ ] Run full `flutter test` and capture exact list of 10 failing tests.
- [ ] Fix all 10 failing Flutter tests without deleting, skipping, or weakening assertions (document app bug vs old test for each).
- [ ] Vivo: Admin & Route Manager Route Map, RM cannot delete, live GPS Set Location (BLOCKED if `location_mode = 0`).
- [ ] Stage 1 verification: `npm test`, `npm run typecheck`, `flutter analyze`, `flutter test`.
- [ ] Commit & push Stage 1.

## Blocked on Owner
- **Live GPS on Vivo:** Android Location Services is OFF (`location_mode = 0`).
- **Printer (Stage 7):** Need Bluetooth printer model and paper width (58mm / 80mm).
- **Production Keystore & Deploy (Stage 11):** Need release keystore (`routidrow-release.jks` + `key.properties`) and written OK before any production deploy.
- **GST CA Review (Stage 6):** Rounding, credit notes, HSN summary rules.
