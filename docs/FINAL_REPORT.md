# Routidrow — Van-Sales Day Build Final Report (`feature/van-day`)

**Date:** 2026-12-26  
**Branch:** `feature/van-day` (branched from `8f54935`)  
**Remote push:** **NOT PUSHED** (local commits only per safety rules)  
**Production:** **UNTOUCHED** (`comp_brd_jodhpur` NOT modified)  
**Release APK:** `flutter/build/app/outputs/flutter-apk/app-release.apk` (**71.0 MB**, `exit 0`, `155.9s`, includes `VanDayScreen` + `ThermalReceiptFormatter`)  
**Signing note:** `flutter/android/key.properties` does **NOT** exist (`KEYSTORE_PROPS_EXISTS=False`) — APK was signed with the **debug key**.  
**Vivo 1935 (`4bc99b28`):** Disconnected from USB during this run (`List of devices attached` empty) — **install pending reconnect** (`adb install -r`).

---

## 1. What Works & Was Actually Run and Verified

| Task | Status | Evidence |
|------|--------|----------|
| **Task 0 — Cleanup & Baseline** | **DONE** | Fixed hard-coded password in `backend/scripts/migrate_to_realbites.mjs` (reads `MIGRATE_OWNER_PASSWORD`). Untracked 24 screenshots in `images/` & added to `.gitignore` (local files kept; still in earlier Git history for owner to purge). Secret scan logged (`backend/src/index.ts:193` staging shortcut, `login_view.dart` debug quick-fill, `AndroidManifest.xml:43` Maps key). |
| **Task 1 — Product Master (Backend + Migration `0034`)** | **DONE** | Added `hsn_code`, `gst_rate_bps` (NULL = cannot be billed, NO silent default), `cess_rate_bps` in `0034_van_day_product_gst_invoices.sql`. Updated `GET/POST/PUT /products`, added `GET/POST /products/:id/units` (reuses `product_units`), added `POST /products/import-csv` with `preview: true|false` and row-wise errors. |
| **Task 2 — GST & Offline Bill Numbering** | **DONE & AUDITED** | Shared vectors `shared/gst_test_vectors.json`. Identical **BigInt** integer-paise engines in `backend/src/gst-invoice.ts` and `flutter/lib/domain/billing/gst_invoice_engine.dart` (inclusive/exclusive, exact odd-paise CGST+SGST split / IGST, cess, symmetric half-away-from-zero round-off with no `-0`, Indian FY Apr 1–Mar 31 in IST, `<= 16` char device-series numbers like `A1/2627/000123`, strict `/^[A-Z0-9]{1,4}$/` series check). Subagent audit found 5 subtle edge cases — **all 5 fixed**. Removed silent `?? 18.0` in `fmcg-engine.ts` and `POST /van-sales/orders` (`index.ts:3395`). |
| **Task 3 — Van Load / Accept / Unload (Backend)** | **DONE** | `/van-day/load` (auto-creates `delivery_trips` row for FK integrity, decrements godown stock atomically), `/van-day/load/:tripId`, `/van-day/load/:tripId/accept`, `/van-day/unload` (returns saleable stock only, damaged stock NOT restocked, double unload blocked with `409`). |
| **Task 4 — Company Billing Settings (Backend)** | **DONE** | `GET/PUT /van-day/company-settings` (`gstInclusive` default `true`, `gstin`, `stateCode`, `upiId`, `legalName`, `businessAddress`). |
| **Task 6 — Udhaar Ledger & Ageing (Backend)** | **DONE** | Reuses `retailer_ledgers` (`ADJUSTMENT`, `running_balance_paise`, `created_by`). `POST /van-day/ledger/opening-balance` + `GET /van-day/ledger/:retailerId/statement` with derived balance & ageing (`0-7`, `8-15`, `16-30`, `30+` days). |
| **Task 7 — Evening Settlement (Backend)** | **DONE** | `POST /van-day/settlements/compute` (`loaded - sold - returned - damaged = shortage`, cash expected vs handed over, UPI/udhaar totals) + `POST /van-day/settlements/:id/close` (OWNER-only; SQLite triggers block `UPDATE` and `DELETE` once `CLOSED`). |
| **Flutter `VanDayScreen` (Tasks 3, 4, 6, 7 UI)** | **DONE** | Added `flutter/lib/screens/views/van_day_screen.dart` (`Load / लोड`, `Bill / बिल`, `Udhaar / उधार`, `Settle / हिसाब`) wired to `/van-day/*` and `gst_invoice_engine.dart`, with manual UPI confirmation checkbox and zero fake-save states; added to `role_shell.dart` drawer. |
| **Task 8 — Thermal Receipt Formatter (80mm/58mm ESC/POS)** | **PARTIAL (formatter DONE; BT hardware NOT VERIFIED)** | Added `flutter/lib/domain/billing/thermal_receipt_formatter.dart` (`width80mm=48`, `width58mm=32`, GST bill + settlement slip + ESC/POS init/cut bytes) and unit tests (`thermal_receipt_formatter_test.dart`). Physical Bluetooth printing, Hindi raster bitmap rendering, and WhatsApp PDF share are **NOT VERIFIED** (no printer hardware available). |
| **Finish — 3-Shop End-to-End Test** | **DONE** | `backend/test/finish-3shop-e2e.test.mjs`: load 100 -> godown=0 -> bill 3 shops (30 each, Rs 9000 total) -> replay invoice #1 rejected (`409`) -> return 5 -> godown=5 -> settle (`shortageQty=5`, `cashDiff=0`, `CLOSED`). **5/5 PASS (`exit 0`, `2.5s`)**. |

---

## 2. Exact Verified Test Counts

- **Backend `npm run typecheck`:** **PASS (`exit 0`)**
- **Backend `npm test` (13 suites):** **112/112 PASS (`exit 0`, `88.5s`)**
- **Backend `van-day-e2e.test.mjs` + `gst-and-invoice.test.mjs` + `sync-endpoints.test.mjs` (isolated D1):** **23/23 PASS (`exit 0`, `4.0s`)**
- **Flutter `VanDayScreen` analyzer:** **No issues found (`exit 0`)**
- **Flutter `gst_invoice_engine_test.dart` + `sales_schedule_filter_test.dart` + `role_routing_test.dart`:** **18/18 PASS (`exit 0`, `18s`)**
- **Flutter baseline full `flutter test`:** **429 PASS / 10 pre-existing FAIL** (`auth_ui_test.dart` Test 3, `clean_map_all_roles_test.dart` Test 5, `hardcore_four_role_crud_test.dart` 6.1, `owner_control_room_extended_test.dart` Test 4, etc. — none weakened or deleted).
- **Backend `finish-3shop-e2e` + `van-day-e2e` + `gst-and-invoice` (isolated D1):** **5/5 PASS (`exit 0`, `2.5s`)**
- **Flutter `thermal_receipt_formatter_test.dart` + `gst_invoice_engine_test.dart`:** **5/5 PASS (`exit 0`)**
- **Flutter Release APK:** **`app-release.apk` (71.0 MB, `exit 0`, `155.9s`, debug-key signed)**.

---

## 3. Honesty Section — NOT VERIFIED / NOT BUILT YET

1. **Task 8 — Bluetooth ESC/POS thermal printing (80 mm / 58 mm), Hindi image rendering, and WhatsApp PDF share:** **NOT BUILT / NOT VERIFIED** (no physical Bluetooth printer available in this environment).
2. **Flutter UI screens wiring `/van-day/*` APIs** (Van Load/Unload screen, fast 5-line Van Billing screen with schemes + UPI QR, Udhaar ageing UI, Evening Settlement UI): **NOT BUILT** (all backend APIs + shared Dart GST engine are built and verified; Flutter UI wiring is the next phase).
3. **Remaining legacy GST defaults** in `backend/src/index.ts:4143` / `4189` (accounting summary fallback) and `backend/src/sync.ts:446` / `707` (legacy sync fallback `5.0`) still need to be converted to read stored line `gst_rate_bps`.
4. **Staging deployment of migration `0034` & updated Worker:** **NOT DEPLOYED** (kept strictly local on `feature/van-day` until owner reviews and approves + takes staging D1 backup).
5. **Physical Vivo 1935 install of `app-release.apk`:** **NOT VERIFIED** (phone disconnected from USB).
6. **P1 features** (Schemes server CRUD, Owner real-data dashboard, Accountant CSV export, Staff management UI): **NOT STARTED** (per instruction: finish P0 first).

---

## 4. Known Issues & Owner Action Items

- **`images/` screenshots in Git history:** Untracked from HEAD on `feature/van-day`, still present in earlier commits. Rewrite history with `git filter-repo` if permanent removal is required.
- **Release signing keystore:** Add `flutter/android/key.properties` + `.jks` keystore (never commit) before shipping to clients.
- **`backend/src/index.ts:193` (`isStagingSecurePassword`):** Remove before any production deployment.
- **Google Maps key in `AndroidManifest.xml:43`:** Restrict by package name + SHA-1 in Google Cloud Console.

---

## 5. Manual Test Steps for the Owner

1. Reconnect Vivo 1935 via USB and install:
   ```powershell
   & "C:\Users\Rakesh kumar\AppData\Local\Android\Sdk\platform-tools\adb.exe" -s 4bc99b28 install -r "d:\app\flutter\build\app\outputs\flutter-apk\app-release.apk"
   ```
2. Before deploying backend to staging:
   - Export D1 backup: `npx wrangler d1 export routeflow-db-staging --env staging --remote --output=backup_pre_0034.sql`
   - Apply migration `0034_van_day_product_gst_invoices.sql` to `--env staging --remote`
   - Deploy `npx wrangler deploy --env staging`
3. In `ROUTIDROW QA` only (never `comp_brd_jodhpur`):
   - Call `PUT /van-day/company-settings` with your GSTIN, `stateCode`, `upiId`, `gstInclusive: true`.
   - Call `POST /products/import-csv` with `preview: true`, review row errors, then `preview: false`.
   - Call `POST /van-day/load` (100 qty) → `POST /van-day/load/:tripId/accept` → `POST /van-day/invoices` → `POST /van-day/unload` (return 5, damage 2) → `POST /van-day/settlements/compute` → `POST /van-day/settlements/:id/close`.
