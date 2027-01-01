# Prompt for Claude / ChatGPT — Explain & Continue Routidrow

Copy and paste the block below into Claude or ChatGPT to give it full, accurate context about what you built (no passwords, keys, or private client data included).

```text
I am building "Routidrow", a multi-tenant wholesale FMCG distribution & field operations platform for Indian distributors (10–12 staff across 6 roles).

REPO & STATE
- Repo: D:\app (branch: feature/van-day, latest commit: 1c9d072)
- Android package: com.routidrow.distributor (debug side-by-side: .debug)
- Separate Staging and Production environments on Cloudflare Workers + D1

ARCHITECTURE
1. Mobile App (flutter/): Flutter (Dart ^3.12.2), Drift/SQLite offline DB, Google Maps, Geolocator, flutter_secure_storage, share_plus. Offline-bundled Plus Jakarta Sans (400–800) with Devanagari/Gujarati fallbacks.
2. Backend API (backend/): Cloudflare Workers + Hono + TypeScript + Cloudflare D1 (SQLite). All money stored in integer paise; server is the source of truth for prices, GST, credit limits, stock, and RBAC.
3. Web Console (web/): Next.js / React / TypeScript.
4. Docs (docs/): ROUTIDROW_FULL_BUILD_REPORT.md, PRODUCTION_RUNBOOK.md, USER_GUIDE_HI_EN.md, PROGRESS.md.

THE 6 ROLES
1. OWNER — full control: shops (add/soft-delete), routes, route map, live team dispatch, order approvals, credit limits, staff management, CSV exports.
2. ADMIN — operations desk, shops (add/soft-delete), routes, route map, live team dispatch, order approvals.
3. ROUTE_MANAGER — create/edit/reorder/assign/publish routes, add shops & GPS pins, Route Map (blocked from deleting shops, credit limits, staff).
4. SALES — assigned route shops, visit check-in, order booking in Box / Strip / Piece, automatic 60s GPS heartbeat.
5. WAREHOUSE (Inventory) — Godown Stock (free-entry SKU form, Expiry Radar, Analytics, Truck Fleet, GRN intake), pick & pack, van loading, 60s GPS heartbeat.
6. DELIVERY — assigned delivery stops, cash collection & handover, 60s GPS heartbeat.

WHAT IS ALREADY BUILT & VERIFIED
- Shops & Soft-Delete: DELETE /retailers/:id (OWNER/ADMIN only, own tenant only, refuses 409 if dues > 0 or open orders exist, sets is_active = 0). Logout clears synced shops so switching companies never leaks data.
- Sync Pagination: /sync/pull supports offset/limit up to 500 with stable ORDER BY (tested across 678 shops in 3 pages).
- Maps & GPS: PlannedRoutesMapView with numbered pins, stop-order polyline, route/date filters, missing-GPS "Set location" list. DeviceLocationHelper.promptOnceIfNeeded asks at most once per session only when Location is OFF (silent when ON). LiveLocationService (60s GPS heartbeat) -> LiveTeamDispatchCard (30s polling).
- Indian FMCG Inventory & Sales: Free-entry Add SKU form (zero fake defaults, Flavour/Variant, 1-tap MRP chips ₹5/₹10/₹20/₹30/₹50/₹100, 12 categories + Other/Custom, 0%-28% GST Wrap layout). Sales Box/Strip/Pcs zero-default ordering sheet (Box/Peti, Strip/Ladi, Piece/Packet).
- UI Theme: Global warm alabaster (#FAF8F5), soft coral (#F25C66), deep slate (#3F4652), sage green (#1E7E4E), hairline borders (#EAE5DE), Plus Jakarta Sans.
- CSV Import/Export: Hardened POST /products/import-csv + CSV exports (Products, Shops, Orders, Payments) via share_plus.
- Security & Play Store config: compileSdk 36, targetSdk 35, minSdk 24, allowBackup=false, usesCleartextTraffic=false, Maps key in gitignored maps.properties, signing in gitignored key.properties, debug role switcher gated behind kDebugMode, server-authoritative pricing (pricePaiseAtTime) and idempotency keys on POST /orders.

TEST RESULTS
- Backend typecheck: 0 errors
- Backend npm test (isolated D1): 129/129 PASS
- Live staging 2-cycle QA E2E API test: 27/33 PASS (6 expected guards: pack needs pick-item first, dispatch requires warehouse/owner/admin, deliver supports CASH/CREDIT only)
- Targeted Flutter tests: 15/15 PASS
- Physical Vivo 1935 (5-round real-tap pass): 0 fatal crashes, 0 Flutter errors, 0 overflows

KNOWN REMAINING ITEMS BEFORE FULL LAUNCH
1. Add gitignored flutter/android/maps.properties (MAPS_API_KEY) and rebuild signed production Phase 1 APK (for direct install) and AAB (for Google Play Console).
2. Enable UPI payment mode on POST /orders/:id/deliver (currently CASH and CREDIT only).
3. Minor UI polish: duplicate "+" on GRN button ("+ + Add to Intake Cart") and brief "No Shops Assigned" flash while road route calculates.
4. Play Console store listing, Privacy Policy URL, Data Safety form.
5. Phase 2 later: live SMS OTP credentials, Bluetooth thermal printer ESC/POS (pending printer model & paper width).

Please help me [describe what you want next — e.g., review architecture, explain this project clearly to a client/investor, plan Play Store launch, or implement one of the remaining items].
```
