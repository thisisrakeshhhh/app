# Bugs Register

| ID | Severity | Module | Status | Root Cause | Fix |
|---|---|---|---|---|---|
| BUG-01 | Low | Auth (`login_view.dart`) | FIXED (code + APK installed) | `Form` lacked `autovalidateMode` so `"is required"` stayed stuck while typing | Added `autovalidateMode: AutovalidateMode.onUserInteraction` |
| BUG-02 | Medium | Role Manager (`backend/src/roles.ts`) | FIXED & VERIFIED (`108/108`) | `GET /roles` exposed Owner/Admin/Route in CRUD list | Added `HIDDEN_FROM_CRUD_LIST` filter |
| BUG-03 | Medium | Shops (`admin_subviews.dart`) | FIXED & VERIFIED (`11_retest_shops_clean.png`) | `Icons.add` + `'+ Add Retailer'` doubled plus icon | Changed label to `'Add Retailer'` |
| BUG-04 | High | Godown Stock (`admin_subviews.dart`) | FIXED & VERIFIED (`10_retest_godown_fixed.png`) | `Row` overflowed right by 15px on every card | Replaced with `Wrap(spacing: 12, runSpacing: 4, ...)` |
| BUG-05 | Low | AppBar (`role_shell.dart`) | FIXED (code + APK installed) | `ROUTIDROW` wordmark lacked right padding next to `Live`/`Off` badge | Added `EdgeInsets.only(right: 10)` and `fontSize: 13.5` |
| BUG-06 | Medium | Tests (`role-manager-and-route-assign.test.mjs`) | FIXED & VERIFIED (`108/108`) | Picked `existingOrders[0]` (`OUT_FOR_DELIVERY`) | Filtered `existingOrders.find((o) => o.status === 'PACKED')` |
| BUG-07 | Low | Orders (`admin_subviews.dart`) | FIXED (code + APK installed) | `'Damaged/Returns (0)'` truncated with `...` | Shortened to `'Returns (N)'` |
| WEB-01 | High | Web Admin (`OwnerAdminView.tsx`) | OPEN | 8 `alert(...)` placeholders + hardcoded mock routes | Not modified (requires live API wiring) |
| WEB-02 | Medium | Web Admin (`DeliveryView.tsx`) | OPEN | 3 `alert(...)` calls including Demo OTP `1234` | Not modified |
| WEB-03 | Medium | Web Admin (`SalesView.tsx`, `WarehouseView.tsx`) | OPEN | 8 + 1 `alert(...)` calls instead of toast/inline states | Not modified |
| BUG-08 | High | Backend (`POST /retailers` in `index.ts`) | FIXED & VERIFIED (`qa-full-business-cycle.test.mjs` 3/3) | Duplicate phone trigger (`DUPLICATE_RETAILER_PHONE`) returned HTTP `500` instead of `409 Conflict` | Caught trigger error & returned clean HTTP `409` JSON message |
