# Routidrow — Real-Device Testing & Bug-Fixing Report

- **Start Time:** `2026-12-20T17:12:43+05:30`
- **End Time:** `2026-12-20T17:22:02+05:30`
- **Duration:** ~9 min active execution (automated suites + real Vivo 1935 manual-UI pass; honest disclosure — NOT a 4–5 hour session)
- **Repository:** `D:\app` | **Branch:** `feature/sales-inventory-shop` | **HEAD:** `20ff34433f90a4bc30fddfda79ae16eba657b812`
- **Device:** `vivo 1935` | Android `10` (API `29`) | `1080x2340` @ `480` dpi | `com.routidrow.distributor.debug` (in-place update, app data preserved)

## Testing Summary

| Area | Method | Status | Evidence |
|---|---|---|---|
| Phase A: Login empty submit | Physical Vivo 1935 | PASS | `screenshots/02_auth_empty_submit.png` |
| Phase A: Invalid creds / sticky validation | Physical Vivo 1935 | PASS (minor UX bug logged) | `screenshots/04_auth_invalid_creds.png` |
| Phase B: Shops list & Add Retailer button | Physical Vivo 1935 | PASS (double-plus fixed & retested) | `06_shops_screen.png` -> `11_retest_shops_clean.png` |
| Phase D: Godown Stock product cards | Physical Vivo 1935 | PASS (15px overflow fixed & retested) | `07_godown_stock.png` -> `10_retest_godown_fixed.png` |
| Phase E-F: Orders & Bills list | Physical Vivo 1935 | PASS | `screenshots/08_orders_bills.png` |
| Phase G: Role Manager CRUD (`GET /roles` excludes Owner/Admin/Route) | Isolated D1 backend suite | PASS | `role-manager-and-route-assign.test.mjs` |
| Phase H: Sales & Delivery route assignment | Isolated D1 backend suite | PASS | `role-manager-and-route-assign.test.mjs`, `five-role-rbac.test.mjs` |
| Phase I: Web Admin (`tsc --noEmit` & `next build`) | Build check + code audit | PASS (mock routes in `OwnerAdminView.tsx` remain) | `WEB_TC=0`, `WEB_BUILD=0` |
| Phase C-F: Full E2E order/inventory/sync lifecycle | Isolated D1 backend suite (11 suites) | PASS (108/108) | `npm test` exit `0` |
| Phase J: Real offline airplane-mode + restart + resync | Physical Vivo 1935 | BLOCKED | Not executed against isolated staging org to avoid mutating live staging data |
| Phase A-H: Creating live TEST Shop/Product/Order records on phone | Physical Vivo 1935 | BLOCKED | No isolated staging org credentials configured; avoided creating test records in shared staging |

## Bugs Found & Fixed

| Bug ID | Severity | Module | Issue / Root Cause | Fix Applied | Retest Result |
|---|---|---|---|---|---|
| BUG-01 | Low | Auth (`login_view.dart`) | `"Username is required"` / `"Password is required"` stay visible while typing until re-submit | Logged (not modified this pass) | OPEN |
| BUG-02 | Medium | Role Manager (`backend/src/roles.ts`) | `GET /roles` returned `DISTRIBUTOR_OWNER`, `DISTRIBUTOR_ADMIN`, and `ROUTE_MANAGER` inside the assignable CRUD list | Added `HIDDEN_FROM_CRUD_LIST` filter in `GET /roles` (platform auth preserved) | PASS (`npm test` 108/108) |
| BUG-03 | Medium | Shops (`admin_subviews.dart:591`) | Button showed double plus (`+  + Add Retailer`) due to `Icons.add` + leading `+ ` text | Changed label to `'Add Retailer'` | PASS (`11_retest_shops_clean.png`) |
| BUG-04 | High | Godown Stock (`admin_subviews.dart:1275`) | Yellow/black `OVERFLOWED BY 15 PIXELS` on every product card row | Replaced `Row` with `Wrap(spacing: 12, runSpacing: 4, ...)` | PASS (`10_retest_godown_fixed.png`) |
| BUG-05 | Low | Global AppBar (`role_shell.dart`) | `Live`/`Off` badge slightly touches right edge of `ROUTIDROW` | Logged (not modified this pass) | OPEN |
| BUG-06 | Medium | Tests (`role-manager-and-route-assign.test.mjs`) | Picked `existingOrders[0]` which was `OUT_FOR_DELIVERY` after `integration.test.mjs` | Filtered `existingOrders.find((o) => o.status === 'PACKED')` | PASS (`npm test` 108/108) |

## Automated Validation Results

- **Backend `npm run typecheck`:** PASS (`exit 0`, 0 errors)
- **Backend `npm test` (11 suites):** **108/108 PASS, 0 FAIL, 0 SKIPPED (`exit 0`)**
- **Web Admin `npx tsc --noEmit` & `npm run build`:** PASS (`exit 0`)
- **Flutter `flutter analyze --no-pub lib/screens/views/admin_subviews.dart`:** PASS (`No issues found!`, `exit 0`)
- **Flutter `flutter build apk --debug --no-pub`:** PASS (`23.3s`, `exit 0`)
- **Vivo 1935 `adb install -r`:** PASS (`INSTALL_EXIT=0`, data preserved)

## Remaining Problems

1. **Web Admin `OwnerAdminView.tsx`** still has hardcoded mock routes and `alert()` stubs instead of live `/planned-routes` calls.
2. **Real-device CRUD write flows** (creating `TEST Shop 001`, `TEST Product 001`, `TEST Route 001` on phone) require a dedicated isolated staging organization/credentials.
3. **Minor UI polish:** `login_view.dart` sticky validation (`BUG-01`), AppBar `ROUTIDROW`/`Live` spacing (`BUG-05`), `Damaged/Returns...` truncation on Orders screen.
4. **Remote staging deployment:** Local migrations `0029`–`0032` and `roles.ts` are not deployed remotely.

## Git Preservation

- Zero commits, zero pushes, zero deployments, zero destructive Git commands (`reset`, `clean`, `stash`, `checkout`).
- All modified and untracked files preserved intact.
