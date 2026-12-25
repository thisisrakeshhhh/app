# Master Test Matrix

| ID | Module | Action | Expected | Actual | Environment | Status | Evidence |
|---|---|---|---|---|---|---|---|
| TC-001 | Staging | Unauth `GET /roles` | 401 | 401 | Staging (`5fe70a6e`) | PASS | Session 1 curl |
| TC-002 | Staging | Unauth `POST /roles` | 401 | 401 | Staging (`5fe70a6e`) | PASS | Session 1 curl |
| TC-003 | Staging | Unauth `GET /planned-routes` | 401 | 401 | Staging (`5fe70a6e`) | PASS | Session 1 curl |
| TC-004 | Staging | Unauth `POST /trips/test/assign` | 401 | 401 | Staging (`5fe70a6e`) | PASS | Session 1 curl |
| TC-005 | Staging | Unauth `GET/POST /retailers` | 401 | 401 | Staging (`5fe70a6e`) | PASS | Session 1 curl |
| TC-006 | Staging | Unauth `GET /products`, `POST /orders` | 401 | 401 | Staging (`5fe70a6e`) | PASS | Session 1 curl |
| TC-007 | Backend | Full 11-suite isolated D1 test pass | 108/108 | 108/108 (prior run) | Local Miniflare D1 | PASS | `npm test` |
| TC-008 | Backend | QA E2E cycle (`qa-full-business-cycle.test.mjs`) | 3/3 | 3/3 (prior run) | Local Miniflare D1 | PASS | `QA_CYCLE_EXIT=0` |
| TC-009 | Flutter | Login empty submit validation | Shown & clears on type | Fixed & installed | Vivo 1935 | FIXED — RETESTED | `02_auth_empty_submit.png` |
| TC-010 | Flutter | Shops `+ Add Retailer` button | Single plus | Verified live | Vivo 1935 | FIXED — RETESTED | `11_retest_shops_clean.png` |
| TC-011 | Flutter | Godown Stock cards | Zero overflow | Verified live | Vivo 1935 | FIXED — RETESTED | `10_retest_godown_fixed.png` |
| TC-012 | Flutter | Orders `Returns (2)` chip & AppBar spacing | No truncation/overlap | Verified portrait | Vivo 1935 | FIXED — RETESTED | `07_bug07_orders_portrait.png` |
| TC-013 | Flutter | Add New Shop form & keyboard | Clean UI, no clip | Verified portrait | Vivo 1935 | PASS | `08_add_retailer_form.png` |
| TC-014 | Web Admin | View `alert()` audit | 0 placeholders | 27 `alert()` calls | Code audit | FAIL | `WEB_ADMIN_TESTS.md` |
| TC-015 | Vivo E2E | Create 20 QA shops / products / orders / offline sync | Saved in staging | Awaiting `.env.qa` | Vivo 1935 + Staging | BLOCKED | `BLOCKERS.md` B-01 |
