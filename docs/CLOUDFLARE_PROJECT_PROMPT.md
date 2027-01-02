# Routidrow — Cloudflare Architecture Prompt (Copy & Paste)

Use this prompt to explain the **Routidrow** Cloudflare backend (`Workers + Hono + D1`) to Claude, ChatGPT, or Cloudflare support/AI tools. **No passwords, tokens, keys, or client contact data are included.**

```text
I am building "Routidrow", a multi-tenant wholesale FMCG distribution & field operations platform for Indian distributors.

CLOUDFLARE STACK
- Runtime: Cloudflare Workers (Hono + TypeScript)
- Database: Cloudflare D1 (SQLite) — separate databases for Staging and Production
- Backend path: backend/
- Mobile client: Flutter (flutter/) consuming the Worker API via --dart-define=ROUTEFLOW_API_URL=...
- Web console: Next.js / React / TypeScript (web/)

ENVIRONMENTS
1. Staging Worker: routeflow-api-staging (https://routeflow-api-staging.thisisrakesh21.workers.dev)
   - D1 Database: routeflow-db-staging
   - ENVIRONMENT=staging, ENABLE_TEST_FAILURE_INJECTION=true, SMS_MODE=simulated
2. Production Worker: routeflow-api-production (https://routeflow-api-production.thisisrakesh21.workers.dev)
   - D1 Database: routeflow-db-production
   - ENVIRONMENT=production, ENABLE_TEST_FAILURE_INJECTION=false, SMS_MODE=live
   - Secret configured: JWT_SECRET (set via Wrangler secrets, never committed)

MULTI-TENANCY & RBAC (6 ROLES)
Every table is scoped by company_id. All money is stored in integer paise (100 paise = ₹1).
- OWNER: full control, credit limits/policy, product prices/CRUD, staff invite/deactivate/password reset, delete shops, routes, approvals.
- ADMIN: operations desk, routes, approvals, add/soft-delete shops, approve shops without changing credit limits (blocked 403 from credit limits, credit policy, product create/import/edit/delete/unit prices, staff invite, password reset).
- ROUTE_MANAGER: routes and shop GPS pins only (blocked from deleting shops, credit limits, money, staff).
- SALES: assigned route shops, visit check-in, order creation (server-authoritative pricePaiseAtTime + idempotencyKey), 60s GPS heartbeat.
- WAREHOUSE: godown stock, GRN, pick/pack, dispatch, 60s GPS heartbeat (blocked from catalog creation/editing).
- DELIVERY: assigned deliveries, cash collection & handover, 60s GPS heartbeat.

KEY API ROUTES
- Auth: POST /auth/login, POST /auth/refresh, POST /auth/logout
- Shops: GET/POST /retailers, PUT/DELETE /retailers/:id (soft-delete is_active=0; refuses 409 if dues > 0 or open orders exist)
- Routes & Maps: GET/POST /planned-routes, GET/PUT /planned-routes/:id, POST /planned-routes/:id/publish, GET /beats
- Sync: POST /sync/pull (paginated offset/limit up to 500 with ORDER BY + hasMore/nextOffset), POST /sync/push
- Products & Stock: GET/POST/PUT/DELETE /products, POST /products/import-csv, POST /inventory/adjust
- Orders & Delivery: POST /orders, GET /orders, POST /orders/:id/approve, start-picking, pick-item, pack, dispatch, deliver (CASH/CREDIT)
- Staff & Governance: POST /employees/invite (OWNER only), PUT /employees/:id/reset-password (OWNER only), PUT /credit-policy (OWNER only), POST /cash-handovers
- Live Location: POST /shifts/start, GET /shifts/current, POST /shifts/locations, GET /team/status
- Exports: GET /export/:entity (products, shops, orders, payments)

VERIFIED STATE
- Backend typecheck (tsc --noEmit): 0 errors
- Backend automated tests (isolated D1 via wrangler/miniflare): 129/129 PASS
- Live staging RBAC smoke test: Admin gets 403 on creditLimitPaise, credit-policy, reset-password, invite, POST /products, /products/import-csv, /products/:id/units, DELETE /products/:id, and sync CREATE_PRODUCT/UPDATE_PRODUCT_UNITS/APPROVE_RETAILER(creditLimitPaise); Sales gets 403 on POST /products; Owner gets 200. (Owner-only hardening is deployed on STAGING; production deploy requires explicit written OK.)
- Production D1 (comp_brd_jodhpur): 678 active shops, 15 beats/areas, 3 planned routes (karwar, bisalpur, palasni), 58 stops, 6 staff accounts verified 6/6 HTTP 200
- Android client: signed Phase 1 APK (70.9 MB) & Play Store AAB (67.3 MB) built with Plus Jakarta Sans, offline Drift DB, Google Maps, usesCleartextTraffic=false

SECURITY & OPERATIONS
- Backups stored locally in gitignored backend/backups/ before any D1 write/import.
- Secrets, .env*, keystores, key.properties, and maps.properties are strictly gitignored.
- Read-only status script: node backend/scripts/check_status.mjs

Please help me [describe what you want to do next — e.g., optimize D1 queries/indexes, add scheduled R2 D1 backups, review Wrangler config, enable UPI delivery payments, or scale multi-tenant onboarding].
```
