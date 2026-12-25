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

## Next Task
- **Task 1 — Product master** (English + Hindi name, HSN, GST rate, cess, MRP, selling price, `product_units` conversions, barcode, opening stock, CSV import with preview & row-wise errors, block billing when HSN or GST rate is missing — no silent default rate).
