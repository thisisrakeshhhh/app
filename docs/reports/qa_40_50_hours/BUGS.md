# Bugs Register (Consolidated)

| ID | Severity | Module | Status | Summary |
|---|---|---|---|---|
| BUG-01 | Low | Auth (`login_view.dart`) | FIXED — RETESTED (code/APK) | Sticky `"is required"` validation fixed via `AutovalidateMode.onUserInteraction` |
| BUG-02 | Medium | Role Manager (`backend/src/roles.ts`) | FIXED — DEPLOYED TO STAGING | `GET /roles` excludes `DISTRIBUTOR_OWNER`, `DISTRIBUTOR_ADMIN`, `ROUTE_MANAGER` |
| BUG-03 | Medium | Shops (`admin_subviews.dart`) | FIXED — RETESTED | Double `+  + Add Retailer` fixed to `+ Add Retailer` |
| BUG-04 | High | Godown Stock (`admin_subviews.dart`) | FIXED — RETESTED | 15px RenderFlex overflow fixed (`Row` -> `Wrap`) |
| BUG-05 | Low | AppBar (`role_shell.dart`) | FIXED — RETESTED | Added `right: 10` padding between `ROUTIDROW` & `Live`/`Off` badge |
| BUG-06 | Medium | Tests (`role-manager-and-route-assign.test.mjs`) | FIXED — RETESTED | Filters `PACKED` order before `POST /trips` |
| BUG-07 | Low | Orders (`admin_subviews.dart`) | FIXED — RETESTED | Shortened `Damaged/Returns (N)` to `Returns (N)` |
| BUG-08 | High | Backend (`POST /retailers` in `index.ts`) | FIXED — DEPLOYED TO STAGING | Caught `DUPLICATE_RETAILER_PHONE` trigger -> HTTP `409 Conflict` |
| WEB-01 | High | Web Admin (`OwnerAdminView.tsx`) | PARTIALLY FIXED | Approve/Reject/Handover await real server handlers; `handleCreateScheme`, `handleSaveRepReassign`, and Optimize Sequence now honestly state local-only / unconnected status instead of faking server persistence |
| WEB-02 | Critical | Web Admin (`DeliveryView.tsx:102`) | FIXED & VERIFIED (`WEB_BUILD=0`) | Removed hardcoded `'1234'` universal OTP bypass, stopped exposing `Demo OTP:`, wired `POST /cash-handovers` (`action: 'ACCEPT'` on acknowledge), and awaits real server delivery response |
| WEB-03 | Medium | Web Admin (`SalesView.tsx`, `WarehouseView.tsx`) | PARTIALLY FIXED | Order, Shop, Inward GRN, and Pack handlers now `await` real server responses and surface errors honestly; non-critical `alert()` UI dialogs remain |
| REL-01 | High | Release APK (`app-release.apk`) | FIXED (`RELEASE_APK_EXIT=0`) | Fresh `69.7 MB` `app-release.apk` built `2026-12-21` (not installed on Vivo) |
| FLUT-01 | Low | Flutter (`test/delivery_safety_test.dart:68`) | FIXED & VERIFIED | Updated stale assertion expecting `SALES_MANAGER` → `null` to `CanonicalRole.admin` (matches 5-role distributor RBAC alias compatibility; `ACCOUNTANT` & `RETAILER` still fail closed) |
