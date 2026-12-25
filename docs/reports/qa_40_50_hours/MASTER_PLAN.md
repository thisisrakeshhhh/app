# Routidrow — 40–50 Hour QA Master Plan

- **Repository:** `D:\app` | **Branch:** `feature/sales-inventory-shop` | **HEAD:** `20ff34433f90a4bc30fddfda79ae16eba657b812`
- **Device:** Vivo 1935 (Android 10, API 29, `1080x2340`), `com.routidrow.distributor.debug`
- **Staging:** `https://routeflow-api-staging.thisisrakesh21.workers.dev` (Version `5fe70a6e-70bd-400b-8d0c-6460d0443e11`, migrations `0028`–`0032` applied)
- **Isolated QA Org:** `ROUTIDROW QA` (`comp_6d60e9859b61`)

## Inventory Discovered
- **Flutter Screens:** 33 `.dart` files under `flutter/lib/screens`
- **Web Admin Views:** 4 `.tsx` views (`DeliveryView.tsx`, `OwnerAdminView.tsx`, `SalesView.tsx`, `WarehouseView.tsx`)
- **Backend Endpoints:** 161 route handlers across `backend/src/*.ts`

## Multi-Session Schedule
1. **Session 1 (Complete — Baseline, Staging Verify, Auth, Inventory, Web Audit)**
2. **Session 2 (Blocked on `.env.qa`):** Live Vivo Shop Management (20 QA shops CRUD + validation + persistence)
3. **Session 3:** Companies, Brands, Products, Packaging Conversions
4. **Session 4:** Inventory, Godowns, Batches, FEFO, Stock Movements
5. **Session 5:** Sales, Orders, Discounts, GST, Credit Limits
6. **Session 6:** Approval -> Pick/Pack -> Delivery Assignment -> Delivered (10 cycles)
7. **Session 7:** Khata, Payments, Outstanding, Returns
8. **Session 8:** Role Manager CRUD & Route Assignment verification
9. **Session 9:** Web Admin real-API integration & browser testing
10. **Session 10:** Offline airplane-mode sync, timeouts, retries
11. **Session 11:** Stability, languages (EN/HI/Hinglish/GU), final regression
