# Routidrow (FMCG Distribution & Field Operations)

Multi-tenant wholesale distribution & field logistics platform built for Indian FMCG distributors (10–12 staff across 6 roles), with offline-first local storage, server-authoritative money/GST/stock math, real-time GPS route tracking, and a modern **`Plus Jakarta Sans`** warm-cream UI.

- **Branch:** `feature/van-day`
- **Latest Code Commit:** `98a1e8e` (RBAC hardened at `4ff02da`)
- **Android Package:** `com.routidrow.distributor` (debug side-by-side: `.debug`)
- **Environments:** Separate **staging** and **production** Cloudflare Workers + D1 databases
- **Docs:** [Play Store Listing & Privacy Policy](docs/PLAY_STORE_LISTING.md) · [Cloudflare Architecture Prompt](docs/CLOUDFLARE_PROJECT_PROMPT.md) · [General AI Handoff Prompt](docs/PROMPT_FOR_AI.md)

---

## 1. Tech Stack & Architecture

| Layer | Folder | Stack |
| --- | --- | --- |
| **Mobile App** | `flutter/` | Flutter (Dart `^3.12.2`), Drift/SQLite offline DB, Google Maps, Geolocator, `flutter_secure_storage`, `share_plus`, bundled **`Plus Jakarta Sans`** (weights 400–800) + Devanagari/Gujarati fallbacks |
| **Backend API** | `backend/` | Cloudflare Workers + Hono + TypeScript + Cloudflare D1 (SQLite) |
| **Web Console** | `web/` | Next.js / React / TypeScript |
| **Documentation** | `docs/` | Build report (`ROUTIDROW_FULL_BUILD_REPORT.md`), production runbook, bilingual Hindi/English user guide, progress tracker, AI handoff prompt (`PROMPT_FOR_AI.md`) |

**Core design rule:** The server is the single source of truth for money, GST, credit limits, stock, and permissions. All money is stored and computed in **integer paise** (`100 paise = ₹1`).

---

## 2. Roles & Capabilities (6 Roles)

| Role | Code | What They Do |
| --- | --- | --- |
| **Distributor Owner** | `OWNER` | Full business control, shops (add/soft-delete), routes, planned route map, live team dispatch, order approvals, credit limits, staff management, CSV exports |
| **Distributor Admin** | `ADMIN` | Operations desk, shops (add/soft-delete), routes, planned route map, live team dispatch, order approvals |
| **Route Manager** | `ROUTE_MANAGER` | Create, edit, reorder, assign & publish routes; add shops & set GPS pins; Route Map (cannot delete shops, edit credit limits, or manage staff) |
| **Sales** | `SALES` | Route-scoped assigned shops (`My Visits` / `Route Map`), visit check-in, order booking in **Box / Strip / Piece**, live 60s GPS heartbeat |
| **Inventory / Warehouse** | `WAREHOUSE` | Godown Stock catalog (free-entry SKU form with variants, MRP chips, custom categories, expiry radar, analytics), GRN intake, pick & pack, van loading, live 60s GPS heartbeat |
| **Delivery** | `DELIVERY` | Assigned delivery stops, cash collection & handover, trip status, live 60s GPS heartbeat |

---

## 3. What Is Built & Verified

### Shops, Routes & Real-Time Maps
- **Shops:** Add/edit/search, duplicate phone check, **soft-delete (`DELETE /retailers/:id`)** restricted to `OWNER`/`ADMIN`, own tenant only, refuses deletion if dues > 0 (`409 RETAILER_HAS_DUES`) or open orders exist (`409 RETAILER_HAS_OPEN_ORDERS`).
- **Tenant Isolation & Pagination:** Fixed `/sync/pull` 250-row cap (`ORDER BY`, `offset`, `limit` max `500`, `hasMore`/`nextOffset`). Verified fetching 678 shops across 3 pages; logout clears synced shops so switching companies never leaks data.
- **Planned Route Map (`PlannedRoutesMapView`):** Real saved routes (`GET /planned-routes`) with numbered pins, stop-order polyline, route & date filters, and `Shops without GPS → Set location` list for `OWNER`, `ADMIN`, and `ROUTE_MANAGER`.
- **One-time GPS Prompt (`bbad601`):** `DeviceLocationHelper.promptOnceIfNeeded` never asks when Location is already ON; when OFF, shows a single rationale dialog once per session for field roles (`SALES`, `DELIVERY`, `WAREHOUSE`).
- **Live Team Tracking:** `LiveLocationService` (60s GPS heartbeats) → `LiveTeamDispatchCard` (30s polling on Owner/Admin Home).

### Inventory & Sales (Indian FMCG / Small Distributor Workflows)
- **Free-entry Inventory SKU form (`effb464`, `246881b`):** Zero fake defaults for new items; neutral hints; **Flavour / Variant** field; 1-tap quick Pack MRP chips (`₹5`, `₹10`, `₹20`, `₹30`, `₹50`, `₹100`); 12 FMCG categories + **`Other / Custom`**; `0%–28%` GST `Wrap` layout (zero overflow).
- **Godown Stock UI (`71e1951`, `1c9d072`):** Warm alabaster (`#FAF8F5`) + soft coral (`#F25C66`) + deep slate (`#3F4652`) + sage green (`#1E7E4E`) design with **`Plus Jakarta Sans`** bundled offline. Includes Catalog, Expiry Radar, Analytics, Truck Fleet, and GRN intake sheet.
- **Sales Multi-Unit Ordering (`effb464`):** `Box/Strip/Pcs` button opens a zero-default (`0 / 0 / 0`) sheet with bilingual labels (`Box / Peti`, `Strip / Ladi`, `Piece / Packet`), live MRP, GST %, total pieces, and grand total.
- **CSV Product Import & Exports:** Hardened `POST /products/import-csv` with duplicate/HSN/GST/MRP checks; Stage 8 CSV exports (`Products`, `Shops`, `Orders`, `Payments`) in `AdminReportsView` via `share_plus`.

### Security & Play Store Readiness
- `applicationId`: `com.routidrow.distributor`, `compileSdk = 36`, `targetSdk = 35`, `minSdk = 24`.
- `allowBackup="false"`, **`usesCleartextTraffic="false"`** (`bbad601`).
- Minimal permissions: `INTERNET`, `ACCESS_NETWORK_STATE`, `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`.
- Maps API key loaded from gitignored `flutter/android/maps.properties` (`MAPS_API_KEY=...`).
- Release signing config loaded from gitignored `flutter/android/key.properties`.
- Debug role switcher guarded behind `kDebugMode` everywhere; Phase 1 (`PHASE1_SHOPS_ROUTES_ONLY`) hides order/billing/khata/staff/van-sale screens.
- Backend RBAC enforced with `normalizeRole(...)` across routes; **`OWNER`-only** locks on `retailer:credit_override`, `PUT /credit-policy`, `PUT /products/:id`, `PUT /employees/:id/reset-password`, and `POST /employees/invite` (`4ff02da`); Flutter hides `Add / Edit / Delete SKU` for non-`OWNER` staff.
- Rate limiting, tenant checks, server-authoritative pricing (`pricePaiseAtTime`), and idempotency keys on `POST /orders`.

---

## 4. Test Results (Latest)

| Check | Result |
| --- | --- |
| Backend `npm run typecheck` | **PASS** (0 errors) |
| Backend `npm test` (isolated D1) | **`129/129 PASS`** |
| Live staging 2-cycle QA E2E (`ROUTIDROW QA`) | **`27/33 PASS`** (6 expected guards: `pack` needs `pick-item` first, `dispatch` requires warehouse/owner/admin, `deliver` supports `CASH`/`CREDIT` only — `UPI` not enabled yet) |
| Targeted Flutter tests (`phase1_shops_routes_only`, `phase3_server_actions`, `delete_retailer`) | **`15/15 PASS`** |
| Vivo 1935 physical device (5-round real-tap pass) | **PASS** — `0` fatal crashes, `0` Flutter errors, `0` overflows in `adb logcat` |

---

## 5. Local Development Commands

```powershell
# Quick read-only health check (staging + production Workers)
node D:\app\backend\scripts\check_status.mjs

# Backend (Cloudflare Worker + D1)
cd D:\app\backend
npm run typecheck
npm test

# Flutter
cd D:\app\flutter
flutter pub get
flutter analyze
flutter test

# Debug build (installs side-by-side as com.routidrow.distributor.debug)
flutter build apk --debug --dart-define=ROUTEFLOW_API_URL=https://routeflow-api-staging.thisisrakesh21.workers.dev

# Production signed Phase 1 APK / AAB (requires gitignored maps.properties + key.properties)
flutter build apk --release --dart-define=ROUTEFLOW_API_URL=<PROD_URL> --dart-define=PHASE1_SHOPS_ROUTES_ONLY=true
flutter build appbundle --release --dart-define=ROUTEFLOW_API_URL=<PROD_URL> --dart-define=PHASE1_SHOPS_ROUTES_ONLY=true
```

---

## 6. Known Gaps / Before Google Play Store Upload

1. **Create `flutter/android/maps.properties`** (`MAPS_API_KEY=<restricted_key>`) and rebuild signed `.apk` (direct client install) and `.aab` (Google Play Console).
2. **Delivery `UPI` payment mode:** `POST /orders/:id/deliver` currently supports `CASH` and `CREDIT` only (`UPI` returns `400`).
3. **Minor UI polish spotted on device:** duplicate `+` on GRN sheet button (`+ + Add to Intake Cart`); brief `No Shops Assigned` flash on Sales `NEXT STOP` while road geometry calculates.
4. **Play Console items (owner-only):** developer account, Privacy Policy URL, Data Safety form (location for route/shop GPS), store screenshots, icon, and content rating.
5. **Phase 2 items not yet complete:** live SMS OTP secrets, Bluetooth thermal printer ESC/POS (needs printer model + paper width).

---

## 7. Never Commit or Share
`.jks` keystores, `key.properties`, `keystore.properties`, `maps.properties`, `.env*`, or `backend/backups/`.
