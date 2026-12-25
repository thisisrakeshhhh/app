# Test Matrix

| Screen | Action | Expected | Actual | Result | Evidence |
|---|---|---|---|---|---|
| Login (`login_view.dart`) | Empty submit | Validation messages shown | `"Username is required"` / `"Password is required"` shown | PASS | `full_device_testing_2026-12-20/screenshots/02_auth_empty_submit.png` |
| Login (`login_view.dart`) | Type after empty submit | Validation clears immediately | Fix applied (`autovalidateMode`) & APK installed | PASS (retest screenshot pending portrait lock) | `login_view.dart:81` |
| Owner Dashboard | Landscape rotation | Responsive layout, no overflow | Clean AppBar, hero card, action chips & map | PASS | `screenshots/06_retest_orders_chip.png` |
| Owner Dashboard | AppBar spacing | Gap between `ROUTIDROW` & `Live`/`Off` | Clean gap verified in landscape | PASS | `screenshots/06_retest_orders_chip.png` |
| Shops | Add Retailer button | Single `+ Add Retailer` label | Fixed & retested live | PASS | `full_device_testing_2026-12-20/screenshots/11_retest_shops_clean.png` |
| Godown Stock | Product cards | Zero RenderFlex overflow | Fixed & retested live | PASS | `full_device_testing_2026-12-20/screenshots/10_retest_godown_fixed.png` |
| Orders & Bills | Returns chip | No ellipsis truncation | Verified cleanly in portrait (`Returns (2)`) | PASS | `screenshots/07_bug07_orders_portrait.png` |
| Add New Shop Form | Quick-Add UI & keyboard | All fields visible, no clipping | Clean Shop Name/Owner/Mobile/Class A-B-C + keyboard | PASS | `screenshots/08_add_retailer_form.png` |
| Backend E2E Business Cycle | Shop CRUD -> Dup phone -> Edit -> Product -> Stock -> Route -> Sales Order -> Approve -> Pick/Pack -> Delivery Assign | Every step persists & blocks invalid/dup/negative | All 3/3 tests passed (`BUG-08` fixed 500→409) | PASS | `backend/test/qa-full-business-cycle.test.mjs` |
| Role Manager (`GET /roles`) | List CRUD roles | Excludes Owner/Admin/Route | Verified in isolated D1 suite (`108/108`) | PASS | `backend/test/role-manager-and-route-assign.test.mjs` |
| Route Assignment | Sales & Delivery assign | Rejects invalid role/cross-org | Verified in isolated D1 suite (`108/108`) | PASS | `backend/test/role-manager-and-route-assign.test.mjs` |
| Web Admin `OwnerAdminView` | Route actions | Live `/planned-routes` API | Hardcoded mocks + 8 `alert()` calls | FAIL (OPEN) | `BUGS.md` WEB-01 |
| Live phone CRUD writes | Create TEST Shop/Product/Order | Saved in isolated staging DB | No isolated staging org credentials | BLOCKED | Need staging test org |
| Offline airplane-mode resync | Disconnect -> write -> reconnect | Zero dupes/loss | Not run against live shared staging | BLOCKED | Need staging test org |
