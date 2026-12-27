# Routidrow — Client Readiness Audit

**Date:** 2026-12-27  
**Branch / HEAD:** `feature/van-day` (local only — **NO push**, **NO production deploy**)  
**Staging Worker:** `https://routeflow-api-staging.thisisrakesh21.workers.dev` (Version `47c4d612-0acb-4522-8ded-c34cef7d03c8`)  
**Release APK:** `flutter/build/app/outputs/flutter-apk/app-release.apk` (`70.7 MB`, installed in-place on Vivo 1935 `4bc99b28`)  
**Test Org:** `ROUTIDROW QA` (`comp_6d60e9859b61`) — **`comp_brd_jodhpur` untouched**

## Overall Verdict: **NOT READY FOR CLIENT DELIVERY**

Per audit policy, this app **cannot** be called client-ready while any blocker remains `FAIL` or `NOT TESTED`.

---

## 1. Status of Blockers (Blockers First)

| # | Area | Status | Evidence & Exact Impact |
|---|---|---|---|
| **B1** | **Database — Clean Migrations (`0001..0038`)** | **FIXED / PASS (`d3b40fa`)** | Removed sample `comp_1`/`prod_1`/`prod_2` `INSERT` from `0027_product_packaging_units.sql` (owner-approved exception). **All 38 migrations (`0001..0038`) applied cleanly to a fresh empty local D1 → `80` tables, zero errors.** |
| **B2** | **Auto-Attach Shop to Route & No Silent `BEAT-04`** | **FIXED / PASS (`235e9af`)** | Added `backend/src/retailer-route-link.ts`, wired into both online `POST /retailers` and offline `POST /sync/push` `CREATE_RETAILER`. Removed silent `'BEAT-04'` defaults from `backend/src/index.ts` and `governance.ts`. If a salesman has no active route, returns `routeWarning` and logs `SHOP_UNASSIGNED_NO_ROUTE` for Owner review. Verified by `retailer-route-autolink.test.mjs` (**1/1 PASS**) + live staging Owner → Sales A → Sales B flow (`a30fb8f9-ce15-4c58-b1e4-f17e336c10f5`, stop count `2`, `salesA_sees=False`, `salesB_sees=True`). |
| **B3** | **Cold-Start `SalesDashboard` Demo Telemetry & Truncation** | **PARTIALLY FIXED / FAIL (`final_01_cold_start.png`)** | Verified on rebuilt APK (`1c6954a`, `adb install -r` → `Success`): **`TODAY'S ASSIGNED BEAT`** no longer truncates, **`Distance: 0.0 km`** (no fake `14.2 km`), **`Shift Time: 0h 0m`** (no fake `2h 45m`). **Still FAIL:** seeded demo shops (`#1 1st Katla Bazaar`, `#2 2nd Clock Tower`) and inconsistent counts (`Visits 2/10` vs `All Routes (1/10 done)`, `My Assigned Beats (0)` with badge `10`, `Admin Allocated • 2 of 2 Beats Max`) still appear from `api_service.dart` before server sync. |
| **B4** | **Production APK Signing** | **NOT TESTED** | `flutter/android/key.properties` does not exist. The `70.7 MB` release APK is signed with the **debug keystore**. |
| **B5** | **True Offline Radio-Off Test on Vivo** | **NOT TESTED** | PC internet is still tethered to the Vivo's hotspot (`192.168.43.107` / gateway `192.168.43.173`). Did not disable phone data per owner rule. |
| **B6** | **Bluetooth Thermal Printer (58mm/80mm)** | **NOT TESTED** | No physical ESC/POS printer paired with the Vivo. |
| **B7** | **Live Vivo UI Flow: Owner Route → Sales A Offline Add/Bill/Force-Close/Sync → Unload → Settle → Close → Reassign B** | **NOT TESTED (UI)** | Verified on staging API (`task-5104`: `a30fb8f9-ce15-4c58-b1e4-9cfd713aec0e`, `salesA_sees=False`, `salesB_sees=True`) and automated parity test (`retailer-route-autolink.test.mjs`, `van-sale-parity.test.mjs`), but full tap-only multi-account switch sequence on the Vivo was not completed in this run. |
| **B8** | **9 Pre-Existing Flutter Test Failures** | **FAIL (OPEN)** | Full `flutter test` returned **`437 passed / 9 failed`** (not weakened; exact root causes captured for 4 files via `task-5136`: `spatial_domain_and_owner_role_test.dart` expects `'OWNER'` vs `'DISTRIBUTOR OWNER'`; `hardcore_four_role_crud_test.dart` expects `null` for `SALES_MANAGER` vs `CanonicalRole.admin`; `auth_ui_test.dart` found 0 `'sales_rep'` text after tapping debug chip; `screen_localization_and_accessibility_test.dart` hit `Bad state: Network access strictly forbidden in offline tests`). |

---

## 2. Security Audit

| Check | Status | Details |
|---|---|---|
| **Route Authentication** | **PASS** | `73 / 75` routes in `backend/src/index.ts`, `van-day.ts`, and `sync.ts` require `authMiddleware`. Only `POST /auth/login` and `POST /auth/refresh` are public. |
| **Cross-Company Isolation** | **PASS (automated)** | Covered by `phase1-tenant-security.test.mjs`, `integration.test.mjs`, `planned-routes.test.mjs`, and `sync_e2e_real_wire_test.dart` (Tenant 2 token rejected on Tenant 1). |
| **Cross-Salesman & Role Authorization** | **PASS** | Staging RBAC audit across 6 QA roles: **10/10 `HTTP 403`**. Automated `five-role-rbac.test.mjs`, `security-rbac-retailer.test.mjs`, and `van-sale-parity.test.mjs` PASS. |
| **Expired / Tampered / Reused Tokens** | **PASS (automated)** | Verified in `integration.test.mjs` (old access token rejected after logout; refresh token reuse rejected; tampered/disabled rejected). |
| **Bad Input & Overselling Protection** | **PASS** | Missing HSN/GST rejected (`NO silent default`); online & offline oversell both rejected (`409` / `REJECTED INSUFFICIENT_VAN_STOCK`); duplicate bill numbers rejected (`409` / never renumbered). |
| **Release APK `.env` Leak Check** | **PASS** | `0` `.env` files bundled in `app-release.apk`. |
| **Hardcoded Secrets Scan (`backend/`, `flutter/`)** | **WARNING** | Found 4 items:<br>1. `backend/src/index.ts:194` — `isStagingSecurePassword` shortcut (active **only** when `ENVIRONMENT === 'development'`, **not** staging/prod, but should be removed before prod).<br>2. `flutter/lib/screens/login_view.dart:310..401` — dev password literal `'RouteFlow@2026!'` inside `kDebugMode` quick-fill chips.<br>3. `flutter/lib/screens/views/admin_subviews.dart:764` — `hintText: 'e.g. RouteFlow@2026!'`.<br>4. `flutter/android/app/src/main/AndroidManifest.xml:41` — Google Maps SDK key (**must** be restricted by package name + release SHA-1 in GCP Console).<br>5. Older `images/` screenshots remain in Git history (now untracked + gitignored; use `git filter-repo` if permanent removal is required). |

---

## 3. Database & Financial Reconciliation

- **Clean empty DB migration (`0001..0038`):** **FAIL** at `0027_product_packaging_units.sql` (`SQLITE_CONSTRAINT_FOREIGNKEY`). See Blocker **B1**.
- **Staging D1 reconciliation (`ROUTIDROW QA` / `comp_6d60e9859b61`):**
  - `gst_invoices` (`status='ISSUED'`): `9` invoices, `total_billed = ₹2,400.00` (`240000` paise), `total_paid = ₹1,400.00`, `total_udhaar = ₹500.00`, `diff = ₹500.00` (**exact sum** of pre-fix `V1/2627/000004` ₹300 + `V1/2627/000005` ₹200). **All post-fix invoices have ₹0.00 diff.**
  - `van_rejected_bills`: `0 OPEN`, `4 CANCELLED` (audit records preserved).
  - `van_settlements`:
    - `set_63de1570-0d6` (`trip_qa_van_v3_706751`, `CLOSED`): `loaded=40, sold=8, returned=32, damaged=0, shortage=0, cashExpected=₹600.00, cashHandedOver=₹500.00, cashDiff=-₹100.00`.
    - `set_5de53bca-aeb` (`trip_qa_pre1_160017`, `OPEN`): `loaded=20, sold=2, returned=0, damaged=0, shortage=18, cashExpected=₹200.00, cashHandedOver=₹0.00, cashDiff=-₹200.00`.
- **QA trip stock audit (`van_sold` vs `invoiced_qty`):**
  - `trip_qa_van_fresh_894901`: **OK** (`5/5`, `0/0`)
  - `trip_qa_van_v2_444287`: **OK** (`0/0`, `0/0`)
  - `trip_qa_van_v3_706751`: **OK** (`8/8`, `0/0`, `RECONCILED`)
  - `trip_qa_stage0_489801` / `P_870e3b3f`: **MISMATCH** (`van_sold=1`, `invoiced=4` — pre-fix online bills `000006` + `000008`, untouched).

---

## 4. Role Screen & Button Audit Table (Vivo 1935 + Server/DB/Restart)

| Role | Screen / Tab | Button / Action | Vivo UI | Server & DB | After Restart | Status |
|---|---|---|---|---|---|---|
| **ALL** | Login | Sign In (staging QA credentials) | Yes | JWT issued | Session persisted | **PASS** |
| **SALES** | `Van Day` → `Load / लोड` | `Accept Load` | `Accepted 2 allocation(s).` | `IN_TRANSIT` | Persisted | **PASS** |
| **SALES** | `Van Day` → `Load / लोड` | `Refresh` / `Return` pre-fill | Pre-fills remaining qty (`8`, not `10`) | Matches `van_stock_allocations` | Persisted | **PASS** |
| **SALES** | `Van Day` → `Load / लोड` | `Unload` button tap (final submit on `pre1`) | Disabled while loading in `audit_01` | Automated tests PASS | — | **NOT TESTED** |
| **SALES** | `Van Day` → `Bill / बिल` | `Save Invoice / सेव` (online `CASH`/`UDHAAR`) | `V1/2627/000006`, `000008`, `000010` | `gst_invoices` + `van_sold` + `udhaar` exact | Persisted | **PASS** |
| **SALES** | `Van Day` → `Bill / बिल` | `Save Offline` → `Sync Now` (seq fix `dcf18ba`) | `V1/2627/000009` queued & synced (`Pending: 0`) | Single GST invoice in D1 | Persisted | **PASS** |
| **SALES** | `Van Day` → `Bill / बिल` | Double-tap Save guard | `_savingBill` mutex | No duplicate invoice | — | **PASS (code+test)** |
| **SALES** | `Van Day` → `Bill / बिल` | Oversell reject + `Cancel (Keep Record)` | `INSUFFICIENT_VAN_STOCK` → `Bill cancelled` | `van_rejected_bills` `CANCELLED` | Persisted | **PASS** |
| **SALES** | `Van Day` → `Bill / बिल` | True radio-off billing | PC tethered to phone hotspot | — | — | **NOT TESTED** |
| **SALES** | `Van Day` → `Udhaar / उधार` | Receipt / ledger statement | Automated E2E PASS | `retailer_ledgers` verified | — | **NOT TESTED (UI)** |
| **SALES** | `Van Day` → `Settle / हिसाब` | `Compute from Server` (per-trip `0038`) | `OPEN`, `shortage: 18`, `Cash Diff: -₹200` | `set_5de53bca-aeb` in D1 | Persisted | **PASS** |
| **SALES** | `SalesDashboard` (Home) | Map + Route summary card | `TODAY'S ASSIGNE...`, `2/10` vs `1/10`, demo names | Cold-start mismatch | **FAIL** (`audit_02`) | **FAIL** |
| **SALES** | `AddShopSheet` | Name/Mobile/Route only, duplicate warn | Code clean (`0` analyze issues) | Automated tests PASS | — | **NOT TESTED (UI)** |
| **SALES** | `ShopProfileScreen` | Call / Directions / WhatsApp / Repeat Order | Existing UI audited | — | — | **NOT TESTED (UI)** |
| **OWNER / ADMIN** | `Van Day` → `Settle / हिसाब` | `Approve & Close` (UI tap) | Automated E2E PASS (`CLOSED`) | `set_63de1570-0d6` `CLOSED` | — | **NOT TESTED (UI)** |
| **OWNER / ADMIN** | `CreateEditRouteScreen` | Route CRUD, Map/List, Schedule, Assign | Prior QA sessions | Staging API live | — | **NOT TESTED (this run)** |
| **OWNER / ADMIN** | `RoleManagerView` / `AdminSubviews` | Employee/Role CRUD, Approvals | Automated RBAC PASS | `10/10` 403 verified | — | **NOT TESTED (this run)** |
| **INVENTORY** | `WarehousePickPackView` / `GRN` | Pick/pack, GRN, handover | Automated `warehouse.test.mjs` PASS | Staging API live | — | **NOT TESTED (this run)** |
| **DELIVERY** | `DeliverySubviews` | Deliver, POD/OTP, cash handover | Automated `daily-cycle.test.mjs` PASS | Staging API live | — | **NOT TESTED (this run)** |

**Stability, Crashes & Hindi/Layout Check (Vivo 1935):**
- **Logcat:** **0** Routidrow crashes (`FATAL EXCEPTION`, `FlutterError`, `Unhandled Exception`). Only 2 unrelated `com.google.android.gms` GCM LevelDb warnings.
- **Hindi labels:** Clean Devanagari rendering on `Van Day • वैन दिन`, `Load / लोड`, `Bill / बिल`, `Udhaar / उधार`, `Settle / हिसाब`, `Save Invoice / सेव`, `जमा नकद`.
- **Cut-off labels found:** `TODAY'S ASSIGNE...` on `SalesDashboard` (`audit_02_after_restart.png`).

---

## 5. Automated Test Results (All Suites Run 2026-12-27)

- **Backend `npm run typecheck`:** **PASS (`exit 0`)**
- **Backend `npm test` (13 suites):** **112 / 112 PASS (`fail 0`, `65.5s`)**
- **Backend Van-Sale Parity & GST (`run-isolated.mjs`):**
  - `van-sale-parity.test.mjs`: **1 / 1 PASS**
  - `van-day-e2e.test.mjs`: **1 / 1 PASS**
  - `gst-and-invoice.test.mjs`: **3 / 3 PASS**
- **Flutter Core Billing/Offline/Schedule/Role Suite:** **20 / 20 PASS (`17s`)**
- **Flutter Full Suite (`flutter test -r compact`):** **`437 passed / 9 failed`** (`01:15`):
  1. `test/auth_ui_test.dart` — `3. LoginView debug chip populates username and user submits credentials`
  2. `test/clean_map_all_roles_test.dart` — `5. Delivery Trips Overview: Renders clean delivery corridors without stop pins in overview`
  3. `test/hardcore_four_role_crud_test.dart` — `6.1 All canonical roles map or fail-closed as strictly specified` (`SALES_MANAGER` aliased to `admin` in `role_routing.dart:61`)
  4. `test/owner_control_room_extended_test.dart` — `4. AdminDashboard renders Approvals Inbox, Inactive Shops Alert, and Salesperson cards`
  5. `test/sales_delivery_map_markers_test.dart` — `3. SalesDashboard renders Sales Rep location & Delivery Fleet markers on map`
  6. `test/sales_route_map_crud_test.dart` — `3. SalesDashboard displays embedded map under navbar with shops assigned beat`
  7. `test/sales_high_velocity_ux_extended_test.dart` — `4. Today screen displays Continue Route button with next pending shop`
  8. `test/spatial_domain_and_owner_role_test.dart` — `1. CanonicalRole.owner parses correctly and assigns sovereign metadata` (`'DISTRIBUTOR OWNER'` vs expected `'OWNER'`)
  9. `test/screen_localization_and_accessibility_test.dart` — `5. Critical interactive touch targets satisfy >= 48dp height minimum for one-hand operation`

---

## 6. Recommended Order to Reach Client-Ready

1. Fix clean-DB migration failure at **`0027_product_packaging_units.sql`** (Blocker **B1**).
2. Remove cold-start stale/demo data and fix `TODAY'S ASSIGNE...` truncation on `SalesDashboard` (Blocker **B2**).
3. Remove `isStagingSecurePassword` in `backend/src/index.ts:194`, remove password hint literal, restrict Google Maps key by SHA-1/package, and configure release signing (`flutter/android/key.properties`) (Blocker **B3**).
4. Complete live Vivo UI verification for: radio-off offline billing (off hotspot), Bluetooth ESC/POS printing, `Unload` final tap, `Owner Approve & Close`, `AddShopSheet`, and Inventory/Delivery screens (Blockers **B4–B6**).
5. Resolve the 9 failing Flutter tests without weakening assertions (Blocker **B8**).
