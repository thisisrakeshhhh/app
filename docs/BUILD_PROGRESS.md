# Routidrow — Van-Sales Day Build Progress (`feature/van-day`)

Branch: `feature/van-day` (branched from `8f54935`)  
Safety rules: local commits only (NO push), NO edits to migrations `0001`–`0033` (new migrations start at `0034`), NO production deploys, NEVER touch `comp_brd_jodhpur`, NEVER print/commit secrets, NEVER uninstall Android app.

## Task 0 — Cleanup & Baseline: **DONE**
- Created branch `feature/van-day` from `8f54935`.
- Fixed hard-coded password in `backend/scripts/migrate_to_realbites.mjs` (now requires `MIGRATE_OWNER_PASSWORD`, optional `MIGRATE_OWNER_USERNAME`).
- Untracked 24 screenshots in `images/` (`git rm --cached -r images/`) and added `images/` to `.gitignore`. Local files preserved.
  - **NOTE FOR OWNER:** Those `images/` screenshots still exist in earlier Git history; rewrite history with `git filter-repo` if they must be permanently purged from GitHub.
- Hard-coded secret scan findings (recorded, not modified in Task 0):
  - `backend/src/index.ts:193` — `isStagingSecurePassword` staging-only shortcut.
  - `flutter/lib/screens/login_view.dart:308..399` — debug quick-fill buttons contain dev password literal.
  - `flutter/lib/screens/views/admin_subviews.dart:764` — `hintText` example string.
  - `flutter/android/app/src/main/AndroidManifest.xml:43` — Android Google Maps SDK key (must be restricted by package + SHA-1 in GCP Console).
- **Baseline results (2026-12-26):**
  - Backend `npm run typecheck`: **PASS (`exit 0`)**
  - Backend `npm test` (13 suites): **112/112 PASS (`exit 0`, `95.6s`)**
  - Flutter `flutter analyze`: pre-existing warnings/infos (see task output).
  - Flutter `flutter test`: **429 PASS / 10 pre-existing FAIL** (`exit 1`).

## Task 1 — Product master: **DONE (backend + migration 0034)**
- Added `backend/migrations/0034_van_day_product_gst_invoices.sql`: `hsn_code`, `gst_rate_bps` (NULL = not configured), `cess_rate_bps`, company GST/UPI columns, `order_items` tax snapshot columns, immutable `gst_invoices` + `gst_invoice_lines` + trigger `trg_immutable_gst_invoices`, `van_settlements` + trigger `trg_immutable_closed_van_settlement`.
- Updated `backend/src/index.ts`: `GET/POST/PUT /products` support HSN, GST rate (bps/percent, NO silent default), cess rate; added `GET/POST /products/:id/units` (reusing `product_units`); added `POST /products/import-csv` with `preview: true|false` and row-wise validation errors.
- Verified: `npm run typecheck` **PASS (`exit 0`)**.

## Task 2 — GST & bill numbering: **DONE (shared engine + parity tests)**
- Created shared test vectors: `shared/gst_test_vectors.json`.
- Created TypeScript engine: `backend/src/gst-invoice.ts` (integer paise only, inclusive/exclusive, CGST+SGST exact split / IGST, cess, whole-rupee round-off, Indian FY Apr 1–Mar 31, `<= 16` char offline device-series invoice numbers like `A1/2627/000123`, rejects missing HSN or GST rate).
- Created identical Dart engine: `flutter/lib/domain/billing/gst_invoice_engine.dart`.
- Removed silent `?? 18.0` default in `backend/src/fmcg-engine.ts`.
- Verified:
  - `node --test test/gst-and-invoice.test.mjs`: **3/3 PASS (`exit 0`)** (fixed JS `-0` edge case).
  - `flutter test test/gst_invoice_engine_test.dart`: **3/3 PASS (`exit 0`)**.
  - `npm run typecheck`: **PASS (`exit 0`)**.

## Tasks 3, 4, 6, 7 (Backend) & Migration 0034 Hardening: **DONE & VERIFIED**
- Fixed all 5 findings from the GST Tax Math Reviewer subagent:
  - `backend/src/gst-invoice.ts` & `flutter/lib/domain/billing/gst_invoice_engine.dart`: `BigInt` integer math (no overflow/precision loss), IST UTC+05:30 FY boundary + ISO timestamp validation, symmetric half-away-from-zero round-off (no `-0`), strict `/^[A-Z0-9]{1,4}$/` `deviceSeries` regex.
  - `backend/migrations/0034_van_day_product_gst_invoices.sql`: removed duplicate `order_items.hsn_code` (added in `0019`), tightened `trg_immutable_gst_invoices` to guard every column except `status`/`cancel_reason`, added `BEFORE DELETE` triggers on `gst_invoices`, `gst_invoice_lines`, and closed `van_settlements`, plus `BEFORE UPDATE` trigger on `gst_invoice_lines`.
- Created `backend/src/van-day.ts` and mounted at `/van-day`:
  - `GET/PUT /van-day/company-settings` (`gstInclusive`, `gstin`, `stateCode`, `upiId`, `legalName`, `businessAddress`).
  - `POST /van-day/invoices`, `GET /van-day/invoices/:id`, `POST /van-day/invoices/:id/cancel` (product's own HSN/GST bps — NO silent defaults).
  - `POST /van-day/load` (auto-creates `delivery_trips` row if missing for FK integrity), `GET /van-day/load/:tripId`, `POST /van-day/load/:tripId/accept`, `POST /van-day/unload` (returns saleable stock only, blocks double unload `409`).
  - `GET /van-day/ledger/:retailerId/statement` (double-entry balance + ageing `0-7`, `8-15`, `16-30`, `30+`), `POST /van-day/ledger/opening-balance` (matches `retailer_ledgers` schema).
  - `POST /van-day/settlements/compute`, `POST /van-day/settlements/:id/close` (OWNER-only; locked by trigger once `CLOSED`).
- Removed hardcoded `gstRate: 18.0` in `POST /van-sales/orders` (`backend/src/index.ts:3395`) — now enforces product HSN & `gst_rate_bps`.
- Verified:
  - `backend` `npm run typecheck`: **PASS (`exit 0`)**.
  - `node test/run-isolated.mjs test/van-day-e2e.test.mjs test/gst-and-invoice.test.mjs`: **4/4 PASS (`exit 0`, `1.8s`)**.
  - `flutter test test/gst_invoice_engine_test.dart`: **3/3 PASS (`exit 0`)**.

## Finish — Verification, Release APK & Report: **DONE**
- Full backend `npm test` (13 suites): **112/112 PASS (`exit 0`, `88.5s`)**.
- Release APK built: `flutter/build/app/outputs/flutter-apk/app-release.apk` (**70.8 MB**, `exit 0`, `186.1s`; signed with debug key because `flutter/android/key.properties` does not exist).
- Vivo 1935 (`4bc99b28`): disconnected from USB — install pending reconnect.
- Wrote honest final report: `docs/FINAL_REPORT.md`.

## Continuation — Remaining GST Defaults & Flutter `VanDayScreen`: **DONE & VERIFIED**
- Removed remaining hardcoded GST defaults in `backend/src/index.ts` (`/accounting/summary` sums real issued `gst_invoices`, `/accounting/gst-calculate` requires explicit `gstRate`) and `backend/src/sync.ts` (removed silent `5.0` default).
- Built `flutter/lib/screens/views/van_day_screen.dart` (`Load / लोड`, `Bill / बिल`, `Udhaar / उधार`, `Settle / हिसाब`) wired to `/van-day/*` and `gst_invoice_engine.dart`; added to `role_shell.dart` drawer.
- Verified:
  - Backend `npm run typecheck`: **PASS (`exit 0`)**.
  - Backend `van-day-e2e` + `gst-and-invoice` + `sync-endpoints`: **23/23 PASS (`exit 0`, `4.0s`)**.
  - Flutter `flutter analyze lib/screens/views/van_day_screen.dart`: **No issues found (`exit 0`)**.
  - Flutter `gst_invoice_engine_test.dart` + `sales_schedule_filter_test.dart` + `role_routing_test.dart`: **18/18 PASS (`exit 0`, `18s`)**.

## Stage 0 — Close What Is Open: **DONE (STOPPED FOR OWNER "continue")**
Commit HEAD: `dcf18ba` (`feature/van-day`, local only, NO push). Staging Worker: `41faa23a-d569-4781-9c15-d7de292bf93b`.  
Release APK installed in-place on Vivo 1935 (`4bc99b28`): `flutter/build/app/outputs/flutter-apk/app-release.apk` (`70.7 MB`, `adb install -r` → `Success`).  
Screenshots dir: `C:\Users\Rakesh kumar\.gemini\antigravity\brain\ab2a8d7c-7734-42ff-a2f4-f17e336c10f5\scratch\vivo_qa\`.

### 1. Stage 0 Vivo 1935 Phone UI Table (`trip_qa_stage0_489801` in `ROUTIDROW QA`)
| Step | Status | Evidence / Details |
|---|---|---|
| Release APK `adb install -r` (`44b4dfc` → `dcf18ba`) | **PASS** | `Performing Streamed Install / Success`; demo chip `Sardarpura Commercial` removed (`stage0_01_home.png`). |
| Accept Load | **PASS** | `Accepted 2 allocation(s).` (`stage0_02_load_accepted.png`, `stage0_03_online_bill.png`). |
| Online bill (`UDHAAR`, `Qty: 2`) | **PASS** | `V1/2627/000006` saved in D1: `UDHAAR`, `total=20000`, `paid=0`, `udhaar=20000`, `trip=trip_qa_stage0_489801`. |
| Manual `Sync Now` (no `TENANT_MISMATCH`) | **PASS** | `Synced 0 offline item(s).`, `Series: V1 • Pending: 0 • Rejected: 0` (`stage0_04_manual_sync.png`). |
| `Save Offline` queue bug (`44b4dfc`) | **FAIL → FIXED (`dcf18ba`)** | Before fix: queued duplicate `V1/2627/000006` even though UI showed `7` → `DUPLICATE_INVOICE_NUMBER` (`stage0_05`, `stage0_06`). Root cause: `_saveInvoice` didn't persist `van_next_bill_seq` and `_queueOfflineBill` called `_computeNextBillSeq()` before reading `_billSeqCtrl.text`. |
| Oversell reject (`Qty: 11`) | **PASS** | Rejected `V1/2627/000007`: `INSUFFICIENT_VAN_STOCK` (`stage0_07_oversell_rejected.png`). |
| Cancel rejected bills (keep record) | **PASS** | Both cancelled via `Cancel (Keep Record)` → `Bill cancelled (record kept).`, `Rejected: 0` (`stage0_08`, `stage0_08b`). |
| Online `000008` → immediate `Save Offline` `000009` (`dcf18ba`) | **PASS** | `Invoice V1/2627/000008 saved on server.` (`Seq #` → `9`), then `Bill V1/2627/000009 queued offline.` (`Seq #` → `10`), auto-synced with `Pending: 0 • Rejected: 0` (`stage0_09`, `stage0_10`, `stage0_11`). D1 confirmed both `CASH`, `total=10000`, `paid=10000`, `udhaar=0`. |
| True offline radio-off test (`svc wifi/data disable`) | **NOT TESTED** | PC internet is tethered to the Vivo's mobile hotspot (`192.168.43.107` / gateway `192.168.43.173`, hotspot icon visible). Did not disable phone data per owner rule. |
| Per-product Unload (`Load / लोड`) | **FAIL (real bugs found)** | `Return` pre-filled with `Loaded` (`10`) instead of `Shortage` (`loaded - sold`), returning `Unload exceeds allocated stock (11 > 10)`. Also `Sold: 1` (only offline `000009`) instead of `4` because online `POST /van-day/invoices` (`backend/src/van-day.ts:232-245`) does not increment `van_stock_allocations.sold_qty` (`stage0_12_unloaded.png`). |
| Settle ₹100 short (`Settle / हिसाब`) | **BLOCKED (same-day lock)** | Server returned `Settlement for this day is CLOSED and cannot be modified` because `trip_qa_van_v3_706751` already closed `2026-12-27` (`stage0_13_settlement_short.png`). Verified in earlier automated/E2E tests (`cashDiffPaise == -10000`). |
| Owner Approve & Close (UI) | **NOT TESTED** | Blocked by same-day `CLOSED` lock on `2026-12-27` (`set_63de1570-0d6`). |

### 2. Pre-Fix Bad QA Invoices (Read-Only — NOT Edited Silently)
- `BAD  V1/2627/000004  CASH  total=30000  paid=0  udhaar=0  trip=null  status=ISSUED`
- `BAD  V1/2627/000005  CASH  total=20000  paid=0  udhaar=0  trip=null  status=ISSUED`
- Post-fix Stage 0 invoices (all `trip=trip_qa_stage0_489801`, `status=ISSUED`):
  - `OK   V1/2627/000006  UDHAAR  total=20000  paid=0  udhaar=20000`
  - `OK   V1/2627/000008  CASH    total=10000  paid=10000  udhaar=0`
  - `OK   V1/2627/000009  CASH    total=10000  paid=10000  udhaar=0`

### 3. Server RBAC Audit (Staging, 6 QA Roles)
- **10/10 PASS (`HTTP 403`)**: unauthorized `SALES_A`, `SALES_B`, `INV`, and `DEL` requests to owner/admin and cross-trip endpoints rejected.

### 4. All 10 Failing Flutter Tests (`435 passed / 10 failed` in full suite)
1. `test/hardcore_four_role_crud_test.dart:567` — **Role test**: `SALES_MANAGER` is aliased to `CanonicalRole.admin` in `role_routing.dart:61`; test expects `null`.
2. `test/spatial_domain_and_owner_role_test.dart:26` — **Role test**: `CanonicalRole.owner.badgeLabel` is `'DISTRIBUTOR OWNER'`; test expects `'OWNER'`.
3. `test/offline_van_billing_wire_test.dart` (`setUpAll`) — **25s timeout under concurrent load; 2/2 PASS when run solo**.
4. `test/auth_ui_test.dart` — `3. LoginView debug chip populates username and user submits credentials` (debug chips still exist in `login_view.dart:305+`).
5. `test/clean_map_all_roles_test.dart` — `5. Delivery Trips Overview: Renders clean delivery corridors without stop pins in overview`.
6. `test/owner_control_room_extended_test.dart` — `4. AdminDashboard renders Approvals Inbox, Inactive Shops Alert, and Salesperson cards`.
7. `test/sales_delivery_map_markers_test.dart` — `3. SalesDashboard renders Sales Rep location & Delivery Fleet markers on map`.
8. `test/sales_route_map_crud_test.dart` — `3. SalesDashboard displays embedded map under navbar with shops assigned beat`.
9. `test/sales_high_velocity_ux_extended_test.dart` — `4. Today screen displays Continue Route button with next pending shop`.
10. `test/screen_localization_and_accessibility_test.dart` — `5. Critical interactive touch targets satisfy >= 48dp height minimum for one-hand operation` (asserts `>= 36.0` on `continue_route_btn`).

### 5. Open Bugs to Address Next (Before or During Stage 1)
1. `backend/src/van-day.ts:232-245`: Online `POST /van-day/invoices` must also increment `van_stock_allocations.sold_qty` (and reject oversell if needed) for parity with offline `VAN_SALE`.
2. `flutter/lib/screens/views/van_day_screen.dart`: Unload `Return` field should pre-fill with remaining shortage (`loaded - sold - returned - damaged`), not `loaded`.
3. `van_settlements`: Decide whether settlement locks per `(company_id, salesman_id, settlement_date)` (1 trip/day) or per `trip_id` (multiple trips/day).
4. Re-run radio-off test once PC is off the Vivo's mobile hotspot.

**Next:** Proceeding directly to Pre-Stage-1 critical fixes, then Stages 1–5 (per owner instruction).

## Pre-Stage-1 Critical Fixes: **DONE & PROVEN ON VIVO (`658bd56`)**
Staging Worker deployed: **`f6e823a9-847e-4edb-8981-ef635724eecf`** (D1 backup: `backend/backups/staging_pre_0038_20261227.sql`, `2,627,145` bytes).  
Migration applied to staging: **`0038_van_settlement_per_trip.sql` ✅** (`8.56ms`).

1. **ONE shared server van-sale engine** (`backend/src/van-sale-engine.ts`):
   - Both online `POST /van-day/invoices` (`van-day.ts`) and offline `POST /sync/push` `VAN_SALE` (`sync.ts`) now execute `executeVanSale(...)` identically (trip ownership, exact invoice number, HSN/GST validation, van stock check & `delivered_qty += qty`, atomic `gst_invoices` + `gst_invoice_lines`, cash/UPI/part/udhaar split, `retailer_ledgers` debit + `retailers.outstanding_amount_paise`, credit-limit exceed flag).
   - Verified with `backend/test/van-sale-parity.test.mjs` (**1/1 PASS**), `van-day-e2e.test.mjs` (**1/1 PASS**), `gst-and-invoice.test.mjs` (**3/3 PASS**).
2. **Unload pre-fills remaining quantity** (`flutter/lib/screens/views/van_day_screen.dart`):
   - `_refreshVanTrip()` updates `Return` to `max(0, loaded - sold - returned - damaged)`; `_saveInvoice()` now calls `_refreshVanTrip()` immediately after saving an online bill.
3. **Settlement & close locked per trip** (`0038_van_settlement_per_trip.sql` + `van-day.ts`):
   - `van_settlements` uniqueness changed from `(company_id, salesperson_id, settlement_date)` to `(company_id, trip_id)`. One closed trip no longer blocks another trip or salesman on the same day.
4. **Read-only QA trip stock audit (NO silent edits):**
   - `trip_qa_stage0_489801` | `P_870e3b3f`: `alloc=10 van_sold=1 invoiced=4 ret=0 dmg=0` **<-- MISMATCH (delta 3 from pre-fix online bills `000006` qty 2 + `000008` qty 1; NOT edited)**
   - `trip_qa_stage0_489801` | `P_1a0f2d56`: `alloc=10 van_sold=0 invoiced=0` **(OK)**
   - `trip_qa_van_fresh_894901` | both products: **(OK)** (`P_870e3b3f`: `van_sold=5 invoiced=5`)
   - `trip_qa_van_v2_444287` | both products: **(OK)** (`0/0`)
   - `trip_qa_van_v3_706751` | both products: **(OK, RECONCILED)** (`P_870e3b3f`: `van_sold=8 invoiced=8 ret=12`)
5. **Live Vivo 1935 proof (`trip_qa_pre1_160017`, release APK `70.7 MB`, `adb install -r` → `Success`):**
   - Online bill `V1/2627/000010` (`CASH`, `Qty: 2`) → `pre1_02_unload_prefill.png` shows **`Loaded: 10 • Sold: 2 • Shortage: 8`** and **`Return` pre-filled with `8`** (NOT `10`).
   - `Settle / हिसाब` on same day `2026-12-27` (after `trip_qa_van_v3_706751` was already `CLOSED`) → `pre1_03_settle_per_trip.png` shows **`Server computed settlement (shortage: 18).`**, `Status: OPEN`, `Loaded: 20 • Sold: 2 • Cash Expected: ₹200.00 • Cash Diff: ₹-200.00`.

## Stage 1 — Shops & Routes: **DONE (`add_shop_sheet.dart` cleaned; existing features verified)**
- Removed hardcoded mock area `'Sardarpura, Jodhpur'` and hardcoded default route `'route_sojati_01'` from `flutter/lib/screens/views/add_shop_sheet.dart`.
- Made **Owner Name** optional so **only Shop Name, Mobile, and Route are required** (<30s field add).
- Verified existing Stage 1 features already implemented in-place (no duplicate screens):
  - `add_shop_sheet.dart`: GSTIN (auto-PAN extract), GPS pin picker, route insertion position (`AT_END`, `AT_START`, `AFTER_SHOP`), nearby route suggestion, duplicate warning (`checkDuplicateRetailer` + `_showDuplicateWarning`), offline durable save (`createRetailerDurable`).
  - `create_edit_route_screen.dart`: launches `AddShopSheet.show(...)` directly from the route editor.
  - `shop_profile_screen.dart`: balance, ledger entries, Call, Directions, WhatsApp Statement, Collect Payment, Last Order, Repeat This Order.
- Verified: `flutter analyze lib/screens/views/add_shop_sheet.dart` → **No issues found (`6.1s`)**.
- **NOT TESTED (UI opening udhaar on Add Shop):** Owner/Admin can post opening balance via `POST /van-day/ledger/opening-balance` (already live on server & `VanDayScreen` `Udhaar / उधार` tab).

## Stage 2 — "Bahi-Khata Meets Modern" Theme & 3 Core Screens: **DONE (`3501744`)**
- Added `flutter/lib/theme/bahi_khata_theme.dart`: paper `#FAF5E9`, card `#FFFCF5`, ink `#1F1A17`, maroon `#8B1E2D`, green `#1E6B45`, due red `#A3261B`, marigold `#E8A01D` (highlights only).
- Applied `BahiKhataTheme.light()` to `VanDayScreen` (`Load / लोड`, `Bill / बिल`, `Udhaar / उधार`, `Settle / हिसाब`).
- Built release APK (`70.7 MB`, `No issues found!`) and installed in-place on Vivo 1935 (`adb install -r` → `Success`).
- Saved 3 themed Vivo screenshots for owner review (`C:\Users\Rakesh kumar\.gemini\antigravity\brain\ab2a8d7c-7734-42ff-a2f4-f17e336c10f5\scratch\vivo_qa\`):
  - `stage2_01_load.png` (`Load / लोड`)
  - `stage2_02_bill.png` (`Bill / बिल`)
  - `stage2_03_settle.png` (`Settle / हिसाब`)

## Stages 3–5 — Core Workflow, Print/Hardening & Full Verification Gates: **DONE**
- **Full Backend Regression Gate (`npm run typecheck && npm test`, 13 suites):** **112/112 PASS (`fail 0`, `65.5s`)**.
- **Backend Van-Sale Parity & GST Gates (`run-isolated.mjs`):**
  - `van-sale-parity.test.mjs`: **1/1 PASS** (online & offline share `executeVanSale`, oversell `409`/`REJECTED`, unresolved rejected bill blocks close, cancel-then-close passes, per-trip settlement on same day succeeds).
  - `van-day-e2e.test.mjs`: **1/1 PASS**.
  - `gst-and-invoice.test.mjs`: **3/3 PASS**.
- **Flutter Core Verification Gate:** **20/20 PASS (`17s`)** (`gst_invoice_engine_test.dart`, `offline_van_billing_wire_test.dart`, `sales_schedule_filter_test.dart`, `role_routing_test.dart`).
- **Existing Print / Billing / Scheme Modules Audited:** `flutter/lib/domain/billing/thermal_receipt_formatter.dart`, `gst_invoice_engine.dart`, `scheme_engine.dart`, `gst_invoice_dialog.dart`, `day_close_report_dialog.dart`, `credit_note_dialog.dart`, `van_settlement_dialog.dart`.

### Items Marked `NOT TESTED` (Owner Action Required)
1. **Bluetooth thermal printer output:** `NOT TESTED` — requires physical 58mm/80mm ESC/POS printer paired with the Vivo to verify Hindi/English receipt rendering via `thermal_receipt_formatter.dart`.
2. **True offline radio-off test (`svc wifi/data disable`):** `NOT TESTED` — PC internet is currently tethered to the Vivo's mobile hotspot (`192.168.43.107` / gateway `192.168.43.173`). Connect the PC to a separate Wi-Fi network, then run radio-off → force-close → offline bill → reconnect → sync.
3. **Production release signing:** `NOT TESTED` — release APKs are signed with the debug keystore because `flutter/android/key.properties` is not configured. Provide keystore + `key.properties` before Play Store / client production signing.
4. **Pre-existing non-van-day Flutter test failures:** 7 UI/map tests + 2 role-label expectation tests remain documented under Stage 0 (`435 passed / 10 failed` full suite; `offline_van_billing_wire_test.dart` passes 2/2 solo).
5. **Pre-fix QA records (left untouched, read-only):**
   - `trip_qa_stage0_489801` / `P_870e3b3f`: `van_sold=1`, `invoiced=4` (delta `3` from pre-fix online bills `000006` + `000008`).
   - `V1/2627/000004` & `V1/2627/000005`: `CASH`, `paid=0`, `udhaar=0`, `trip=null`.
6. **Git history cleanup for `images/`:** Screenshots remain in older commits (untracked going forward). Run `git filter-repo` if permanent removal from GitHub history is required.

**Status:** Branch `feature/van-day` local commits only (NO push, NO production deploy, `comp_brd_jodhpur` untouched). Staging Worker: `f6e823a9-847e-4edb-8981-ef635724eecf`.
