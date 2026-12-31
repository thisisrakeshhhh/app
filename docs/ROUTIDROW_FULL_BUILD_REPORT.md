# Routidrow — Complete Build & Verification Report

- **Repository:** `D:\app` (`https://github.com/thisisrakeshhhh/app.git`)
- **Branch:** `feature/van-day`
- **Latest Code Commit:** `2b561f7`
- **Target Device Tested:** Physical **Vivo 1935** (`4bc99b28`, package `com.routidrow.distributor`)
- **Production API:** `https://routeflow-api-production.thisisrakesh21.workers.dev` (Version `ac8041b7-d7ad-4ca5-8abf-97c9ddc9f921`)
- **Staging API:** `https://routeflow-api-staging.thisisrakesh21.workers.dev` (Version `7e175794-cffb-4924-8590-1276000a7792`)

---

## 1. Architecture Overview

| Layer | Tech Stack | Location |
| --- | --- | --- |
| **Mobile App** | Flutter (Dart 3.12, Drift/SQLite offline DB, Google Maps, Geolocator, `share_plus`) | `flutter/` |
| **Backend API** | Cloudflare Workers + Hono + TypeScript + Cloudflare D1 (SQLite) | `backend/` |
| **Web Console** | Next.js / React / TypeScript | `web/` |
| **Docs & Runbooks** | Markdown Runbook, Bilingual User Guide, Progress Tracker | `docs/` |

---

## 2. All 6 Roles & Live Device Screenshots (Vivo 1935)

Every role below was tested live back-to-back on the physical **Vivo 1935** with **`ZERO FATAL / FLUTTER ERRORS`** in a freshly cleared `adb logcat`.

| # | Role | Purpose | Live Screenshot |
| --- | --- | --- | --- |
| 1 | **Distributor Owner (`OWNER`)** | Full business control, shops (add/soft-delete), routes, route map, live team dispatch, approvals, credit limits, CSV exports, staff management | ![Owner Home](showcase/screenshots/rt_owner.png) |
| 2 | **Distributor Admin (`ADMIN`)** | Operations desk, shops (add/soft-delete), routes, route map, live team dispatch, order approvals | ![Admin Home](showcase/screenshots/rt_admin.png) |
| 3 | **Sales (`SALES`)** | Route-scoped assigned shops (`My Shops`), embedded live Google Map, visit check-in, order booking, van day, automatic 60s GPS heartbeat | ![Sales Home](showcase/screenshots/rt_sales.png) |
| 4 | **Inventory (`WAREHOUSE`)** | Godown stock overview, manual restock (server-first), picking/packing queue, van loading, automatic 60s GPS heartbeat | ![Inventory Home](showcase/screenshots/rt_inventory.png) |
| 5 | **Delivery (`DELIVERY`)** | Assigned delivery stops, cash collection, deposit/handover (server-first), automatic 60s GPS heartbeat | ![Delivery Home](showcase/screenshots/rt_delivery.png) |
| 6 | **Route Manager (`ROUTE_MANAGER`)** | Create/edit/reorder/publish routes, add shops & set GPS pins, real `Route Map` — **cannot** delete shops, change credit limits, or manage staff | ![Route Manager Home](showcase/screenshots/rt_rm.png) |

---

## 3. Everything Built & Fixed

### A. Shops, Routes & Real-Time Maps
- **Owner & Admin Fleet Map:** Shows depot + **all** active shops with GPS pins even when no route is selected.
- **Planned Routes Map (`PlannedRoutesMapView`):** Real saved routes (`GET /planned-routes` & `/:id`) with **40px numbered pins**, stop-order polyline, route & date filters, and **Shops without GPS → Set location** banner. Wired for `OWNER`, `ADMIN`, and `ROUTE_MANAGER`.
- **SalesDashboard Live Map Fix (`736b5c1`):** Replaced the blank white box with a live Google Map centered on Jodhpur even when GPS pins are missing, plus a frosted floating status pill showing the honest shop count.
- **Soft-Delete Shop (`DELETE /retailers/:id`):** Owner/Admin only (`403` for all other roles, `404` cross-tenant). Refuses deletion if dues > 0 (`409 RETAILER_HAS_DUES`) or open orders exist (`409 RETAILER_HAS_OPEN_ORDERS`). Sets `is_active = 0` (never hard-deletes), hides immediately from `GET /retailers` and `POST /sync/pull`, and survives force-close/restart.
- **Removed Local-Only Sales Delete Buttons:** Eliminated misleading `Delete / Remove Shop` buttons & dead `_showDeleteShopDialog` methods from `sales_dashboard.dart`, `sales_route_map_view.dart`, and `sales_subviews.dart`.
- **Verified Live Pagination (`2b0a9a4`, `5900cff`):** Fixed `/sync/pull` 250-row cap with stable `ORDER BY`, `offset`, `limit` up to `500`, accurate `hasMore` & `nextOffset`. Live-verified fetching all **678** unique BRD shops across 3 pages (`250 + 250 + 178`).

| Owner Route Map (40px Numbered Pins) | Route Manager Map (Real Empty State) | Owner Shops (678 Live) |
| --- | --- | --- |
| ![Owner Route Map](showcase/screenshots/qa_owner_routemap_40px.png) | ![RM Route Map](showcase/screenshots/qa_brd_rm_routemap.png) | ![Owner Shops 678](showcase/screenshots/qa_brd_shops.png) |

| Soft-Delete Confirm Dialog | After Soft-Delete (`is_active = 0`) | Sales My Shops (58, No Delete) |
| --- | --- | --- |
| ![Delete Confirm](showcase/screenshots/qa_delete_dialog.png) | ![After Delete](showcase/screenshots/qa_after_delete.png) | ![Sales My Shops](showcase/screenshots/qa_sales_shops.png) |

| Route Manager Shops (No Delete) | Live Team Dispatch Card | Sales Live Map Fix |
| --- | --- | --- |
| ![RM Shops](showcase/screenshots/qa_brd_rm_shops.png) | ![Live Team Dispatch](showcase/screenshots/qa_owner_dispatch.png) | ![Sales Live Map](showcase/screenshots/qa_736b5c1_sales.png) |

### B. Live Staff Location Tracking (`SALES`, `DELIVERY`, `WAREHOUSE` → `OWNER` / `ADMIN`)
- **Backend (`78c5d6f`):** Extended `POST /shifts/start`, `GET /shifts/current`, `POST /shifts/locations`, and `GET /team/status` to include **`WAREHOUSE`** alongside **`SALES`** and **`DELIVERY`**.
- **Flutter (`bc4d244`):**
  - `LiveLocationService` (`flutter/lib/services/live_location_service.dart`): starts automatically on login for `SALES`, `DELIVERY`, and `WAREHOUSE`, sends real GPS heartbeats every 60s, stops on logout/dispose, fails silently when offline or when Location Services is OFF.
  - `LiveTeamDispatchCard` (`flutter/lib/widgets/live_team_dispatch_card.dart`): polls `GET /team/status` every 30s (plus manual refresh) and displays `LIVE` / `ON SHIFT` / `OFFLINE` badges and GPS coordinates. Fixed `BRD Inventory` name truncation (`fbd4534`).

### C. Products CSV, GST, Van-Day & Server-First Actions (Phases 2–4 & Stage 8)
- **CSV Product Import (`665fb67`):** Hardened `POST /products/import-csv` with duplicate `name`/`sku`/`barcode` detection (in-CSV & DB), real `sku`/`pack_size` parsing, strict HSN (4–8 digits), GST (0–28%), MRP >= selling price, non-negative opening stock, English + Hindi names, and base + box `product_units`.
- **No Silent GST Defaults (`2b0a9a4`):** Removed dead `gstRate || 5.0` fallback in `sync.ts`. Shared GST vectors pass in integer paise.
- **Server-First Flutter Helpers (`53d44fd`, `e4a91ba`, `873e28c`, `064f439`, `4c2f12e`):**
  - `updateRetailerCreditLimitOnServer` → wired in `OwnerFinancialCommandView` (`Save Limit`)
  - `approveOrderOnServer` → wired in `AdminOrdersView` (`APPROVE PICK`)
  - `deactivateStaffOnServer` → wired in `AdminEmployeesView` (`ACTIVE/INACTIVE`)
  - `resetStaffPasswordOnServer` → wired in `AdminEmployeesView` (**Reset Password** dialog, `obscureText: true`, min 8 chars)
  - `submitCashHandoverOnServer` → wired in `DeliveryHandoverView`
  - `adjustStockOnServer` → wired in `WarehouseStockView` (manual restock)
  - `acknowledgeCashHandoverOnServer` → ready for Owner cash verification UI
- **Stage 8 CSV Exports (`2b561f7`):** Added **Export CSV Reports** card in `AdminReportsView` (`Products CSV`, `Shops CSV`, `Orders CSV`, `Payments CSV`) calling `GET /export/:entity` and sharing via `share_plus`.

### D. Security, RBAC & Cleanup
- **Backend RBAC (`2b0a9a4`):** Added explicit role checks to 6 unprotected routes in `van-day.ts` (`company-settings`, `device-series`, `invoices`, `invoices/:id`, `trips/active`, `ledger/:retailerId/statement`, `settlements/compute`) and fixed raw `user.role` checks missing `normalizeRole(...)` in `batch.ts`, `governance.ts`, `operating.ts`, and `trips.ts`.
- **Release Role-Switch Guards (`f9a63be`, `3a92e65`, `6615abb`):** Guarded **all** `switchRoleForDemo` call sites behind `kDebugMode` (`role_shell.dart:776`, `sales_more_view.dart`, `role_blocked_view.dart`, `login_view.dart`). Verified `DEMO_ROLE_SWITCHER_OPENED_ON_LOGO_TAP=False` on Vivo.
- **Drawer Route Leak Fixed (`f9a63be`):** Removed `Add / Manage Routes` from `SALES`, `WAREHOUSE`, and `DELIVERY`.
- **Phase 1 Staff Gating (`6615abb`):** Hid Staff/Team tabs, drawer entries, and `onNavigateTab(5)` cards in `PHASE1_SHOPS_ROUTES_ONLY` builds.
- **Empty Stub Fixed (`f9a63be`):** Wired `Call Shop` in `admin_dashboard.dart` to copy phone number cleanly via `Clipboard` with SnackBar feedback.
- **Web Hardening (`5900cff`, `e684447`):** Removed hardcoded `'RouteFlow@2026!'` pre-fill, quick-fill buttons, silent role-switch re-auth, and `'X-Automated-Test': 'true'` header from `web/`.
- **Password Masking (`9b59a5d`):** Enabled `obscureText: true` and removed hardcoded password hint from `AdminEmployeesView` Add Staff sheet.
- **Secrets Scan:** `0` tracked `.env`, `.jks`, `key.properties`, `keystore.properties`, or `backups/` files.
- **Disk Cleanup:** Removed 53 untracked old screenshots, temporary `.sqlite` dumps, and 2 superseded APKs (`161.7 MB` freed).

### E. Minimalist Airbnb Theme (`736b5c1`, `fbd4534`)
- Pure `#FFFFFF` canvas, soft `#F7F7F7` secondary surfaces, hairline `#EBEBEB` borders, editorial typography with Devanagari fallback, `StadiumBorder` pill chips, dark focus-ring inputs, coral-indicator tabs, `16px` cards, `20px` dialogs, `24px` bottom sheets with drag handles, `48dp` rounded buttons, and floating snackbars.

---

## 4. Verified Test Results

| Suite | Result |
| --- | --- |
| **Backend `npm run typecheck`** | **PASS (`0` errors)** |
| **Backend `npm test` (all isolated D1 suites)** | **`129/129 PASS`** (`0 fail`, `0 skipped`) |
| — Core integration / RBAC / routes / warehouse / sync / tenant security | `113/113 PASS` |
| — `delete-retailer.test.mjs` | `5/5 PASS` |
| — `sync-pull-pagination.test.mjs` | `3/3 PASS` |
| — `product-csv-import.test.mjs` | `3/3 PASS` |
| — `gst-and-invoice.test.mjs` | `3/3 PASS` |
| — `van-day-e2e.test.mjs` & `van-sale-parity.test.mjs` | `2/2 PASS` |
| **Flutter `phase1_shops_routes_only_test.dart`** | **`6/6 PASS`** |
| **Flutter `phase3_server_actions_test.dart`** | **`6/6 PASS`** |
| **Flutter `delete_retailer_test.dart`** | **`3/3 PASS`** |
| **Flutter Offline Fix (`sales_high_velocity_ux_extended`, `screen_localization_and_accessibility`, `owner_control_room_extended`)** | **`PASS`** |
| **Vivo 1935 Real-Device 6-Role Run (`adb logcat`)** | **`6/6 PASS`, `0` crashes / `0` Flutter errors** |

---

## 5. Built Release Artifacts (`D:\handover\`)

| File | Size | Purpose |
| --- | --- | --- |
| **`routidrow-production-phase1-signed.apk`** | `70.4 MB` | **Production Phase 1** (v2-signed, `PHASE1_SHOPS_ROUTES_ONLY=true`) — direct / Google Drive install |
| **`routidrow-production-phase1-signed.aab`** | `66.9 MB` | **Production Phase 1** (signed) — Google Play Store upload |
| **`routidrow-staging-clean.apk`** | `70.6 MB` | **Staging (`2b561f7`)** — full Phases 1–4 + Stage 8 CSV exports + refined Airbnb theme |

- **Production D1 (`routeflow-db-production`):** Clean — `1` org (`comp_brd_jodhpur`), `6` users, `0` shops, `0` routes, `No migrations to apply`.
- **Production Secrets:** `JWT_SECRET` set. Backup saved at `backend/backups/prod_backup_20261230_204546.sql` (gitignored).

---

## 6. Documentation Included in Repo
- [PRODUCTION_RUNBOOK.md](PRODUCTION_RUNBOOK.md) — backup, restore, deploy, rollback, Play Store AAB, multi-device setup
- [USER_GUIDE_HI_EN.md](USER_GUIDE_HI_EN.md) — Hindi + English guide for all 6 roles
- [PROGRESS.md](PROGRESS.md) — stage-by-stage checklist & commits

---

## 7. Remaining Owner Actions (External / Hardware Only)
1. **Google Cloud Console:** Restrict the Maps API key (`AndroidManifest.xml:41`) to package `com.routidrow.distributor` + release SHA-1 `44:E7:93:A0:4F:5F:D5:78:DE:94:6E:1B:51:55:78:2B:9E:15:3A:4A`.
2. **Offline Keystore Backup:** Keep a safe copy of `routeflow-release.jks` and `keystore.properties` outside the repo.
3. **Stage 7 (Bluetooth Printing):** Share exact printer model and paper width (`58mm` or `80mm`).
4. **Phase 2 Live SMS OTP:** Set `SMS_GATEWAY_URL` and `SMS_GATEWAY_TOKEN` secrets on `routeflow-api-production`.
5. **Live GPS Verification:** Turn Android Location Services ON on a field phone to confirm the green **`LIVE`** pill lights up on `Live Team Dispatch`.
