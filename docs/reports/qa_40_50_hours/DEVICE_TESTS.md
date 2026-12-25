# Device Tests — Vivo 1935 (`4bc99b28`)

- **Model:** `vivo 1935` | Android 10 (API 29) | `1080x2340` @ `480 dpi`
- **Package:** `com.routidrow.distributor.debug` (in-place `adb install -r`, data preserved)
- **Prior Verified Physical Device Screenshots (from `full_device_testing_2026-12-20` & `full_qa_10_12h`):**
  - Login empty submit validation (`02_auth_empty_submit.png`) — PASS
  - Shops double-plus fix (`11_retest_shops_clean.png`) — FIXED — RETESTED
  - Godown Stock 15px overflow fix (`10_retest_godown_fixed.png`) — FIXED — RETESTED
  - AppBar spacing & `Returns (2)` chip portrait (`07_bug07_orders_portrait.png`) — FIXED — RETESTED
  - Add New Shop form UI & keyboard (`08_add_retailer_form.png`) — PASS
  - Landscape rotation smoke (`06_retest_orders_chip.png`) — PASS
- **Session 1 Physical Writes:** BLOCKED pending `D:\app\backend\.env.qa` (see `BLOCKERS.md`).
