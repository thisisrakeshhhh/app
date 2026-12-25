# Blockers

1. **B-01 (High) — Missing `D:\app\backend\.env.qa` & unrecoverable password on `comp_6d60e9859b61`:**
   - Needed to execute live authenticated write transactions (`Shop`, `Product`, `Stock`, `Route`, `Order`, `Delivery`, `Offline sync`) on the physical Vivo 1935 against `ROUTIDROW QA`.
   - Fix needed from user: Create `D:\app\backend\.env.qa` containing `QA_TEST_PASSWORD=<12+ chars>` and approve creating one fresh `ROUTIDROW QA` org (because `PUT /employees/:id/reset-password` requires an existing Owner JWT).
2. **B-02 (High) — Web Admin `alert()` placeholders (27 total):**
   - `OwnerAdminView.tsx` (8), `SalesView.tsx` (10), `WarehouseView.tsx` (6), `DeliveryView.tsx` (3) rely on browser `alert(...)` dialogs and have `0` direct `apiFetch`/`fetch()` calls (relies on parent props / mock fallbacks).
3. **B-03 (Medium) — Release APK not yet rebuilt with 2026-12-20 fixes:**
   - Existing `app-release.apk` (`69.6 MB`) is dated `2026-12-02` and lacks all recent fixes.
