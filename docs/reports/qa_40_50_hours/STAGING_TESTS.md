# Staging Tests (`https://routeflow-api-staging.thisisrakesh21.workers.dev`)

- **Worker Version:** `5fe70a6e-70bd-400b-8d0c-6460d0443e11` (deployed `2026-12-20T13:47Z`)
- **D1 Migrations Applied:** `0028`, `0029`, `0030`, `0031`, `0032` ✅

| Endpoint | Method | Unauthenticated Status | Expected | Result |
|---|---|---|---|---|
| `/roles` | GET | 401 | 401 | PASS |
| `/roles` | POST | 401 | 401 | PASS |
| `/planned-routes` | GET | 401 | 401 | PASS |
| `/trips/test/assign` | POST | 401 | 401 | PASS |
| `/retailers` | GET | 401 | 401 | PASS |
| `/retailers` | POST | 401 | 401 | PASS |
| `/products` | GET | 401 | 401 | PASS |
| `/orders` | POST | 401 | 401 | PASS |

*Authenticated staging write tests (`BUG-08` live duplicate-phone `409`, `/roles` CRUD, E2E business cycle) remain **BLOCKED** pending `D:\app\backend\.env.qa`.*
