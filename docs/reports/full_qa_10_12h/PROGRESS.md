# Progress Log — Routidrow QA Session

- **Started:** `2026-12-20T17:30:52+05:30`
- **Last Updated:** `2026-12-20T18:28:00+05:30`
- **Staging Org Created (Isolated):** `ROUTIDROW QA` (`comp_6d60e9859b61`) via `POST /auth/register-owner`
  - Owner: `qa_owner_202612201827`
  - Distributor Admin: `qa_admin_202612201827` (`user_817ad607`)
  - Sales: `qa_sales_202612201827` (`user_06a2e97a`)
  - Inventory: `qa_inv_202612201827` (`user_e67e6679`)
  - Delivery: `qa_del_202612201827` (`user_db7f1a2e`)
  - *Zero passwords or tokens logged or saved to reports.*

## Completed
- [x] **BUG-01** (`login_view.dart`): Fixed sticky empty-field validation (`AutovalidateMode.onUserInteraction`).
- [x] **BUG-02** (`backend/src/roles.ts`): Filtered `DISTRIBUTOR_OWNER`, `DISTRIBUTOR_ADMIN`, `ROUTE_MANAGER` from `GET /roles` CRUD list.
- [x] **BUG-03** (`admin_subviews.dart`): Fixed double `+ + Add Retailer` button (`11_retest_shops_clean.png`).
- [x] **BUG-04** (`admin_subviews.dart`): Fixed 15px RenderFlex overflow in Godown Stock (`10_retest_godown_fixed.png`).
- [x] **BUG-05** (`role_shell.dart`): Fixed AppBar `ROUTIDROW` / `Live` spacing (`07_bug07_orders_portrait.png`).
- [x] **BUG-06** (`role-manager-and-route-assign.test.mjs`): Filtered `PACKED` order before `POST /trips`.
- [x] **BUG-07** (`admin_subviews.dart`): Shortened `Damaged/Returns (N)` to `Returns (N)` (`07_bug07_orders_portrait.png`).
- [x] **BUG-08** (`backend/src/index.ts`): Caught `DUPLICATE_RETAILER_PHONE` trigger -> clean HTTP `409 Conflict`.
- [x] **Isolated E2E Business Cycle (`qa-full-business-cycle.test.mjs`):** 3/3 PASS (`Shop CRUD -> Dup phone 409 -> Edit -> Product -> Stock -> Route -> Sales Order -> Approve -> Pick/Pack -> Delivery Assign`).
- [x] **Isolated Staging Org Created:** `ROUTIDROW QA` (`comp_6d60e9859b61`) + 4 staff accounts.

## Next Step to Run Live Vivo UI Transactions
- Log into the Vivo 1935 using the QA account credentials (or set a new QA org password directly on-device / via local untracked env var) and step through Shop -> Product -> Stock -> Route -> Sales Order -> Approve -> Pick/Pack -> Delivery -> Delivered.
- Fix Web Admin `OwnerAdminView.tsx` mock routes and `alert(...)` stubs (`WEB-01`).
