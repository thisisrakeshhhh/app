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
