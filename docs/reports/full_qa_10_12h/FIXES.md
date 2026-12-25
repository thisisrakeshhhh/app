# Fixes Summary

1. **BUG-01** — `flutter/lib/screens/login_view.dart:81` — added `autovalidateMode: AutovalidateMode.onUserInteraction`.
2. **BUG-05** — `flutter/lib/screens/role_shell.dart:765` — wrapped AppBar title in `Padding(padding: EdgeInsets.only(right: 10))`, tightened `van_logo.png` (`26x26`) and `ROUTIDROW` (`fontSize: 13.5`, `letterSpacing: -0.5`).
3. **BUG-07** — `flutter/lib/screens/views/admin_subviews.dart:120` — changed `'Damaged/Returns (${_damageClaims.length})'` to `'Returns (${_damageClaims.length})'`.
4. **Previously verified fixes (retained):** BUG-02 (`backend/src/roles.ts`), BUG-03 (`admin_subviews.dart:591`), BUG-04 (`admin_subviews.dart:1275`), BUG-06 (`role-manager-and-route-assign.test.mjs:204`).
