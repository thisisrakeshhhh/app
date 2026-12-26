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

## Next Task
- **Task 3 — Van load and unload** (wire Flutter to `/van-sales/orders`, confirm, trips, `van_stock_allocations`, returns & damage at unload, stock conservation invariant).
