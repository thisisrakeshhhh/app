# Fixes Applied (Cumulative)

- `BUG-01`: `flutter/lib/screens/login_view.dart:81` — `AutovalidateMode.onUserInteraction`
- `BUG-02`: `backend/src/roles.ts` — `HIDDEN_FROM_CRUD_LIST` filter in `GET /roles` (**deployed to staging**)
- `BUG-03`: `flutter/lib/screens/views/admin_subviews.dart:591` — single `'Add Retailer'` label
- `BUG-04`: `flutter/lib/screens/views/admin_subviews.dart:1275` — `Row` -> `Wrap`
- `BUG-05`: `flutter/lib/screens/role_shell.dart:765` — `right: 10` padding + `fontSize: 13.5`
- `BUG-06`: `backend/test/role-manager-and-route-assign.test.mjs:204` — pick `PACKED` order
- `BUG-07`: `flutter/lib/screens/views/admin_subviews.dart:120` — `'Returns (N)'`
- `BUG-08`: `backend/src/index.ts` — catch `DUPLICATE_RETAILER_PHONE` -> HTTP `409` (**deployed to staging**)
