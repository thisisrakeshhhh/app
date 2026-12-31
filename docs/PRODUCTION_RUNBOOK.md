# Routidrow — Production Operations Runbook (Phase 1)

- **Branch / Latest Release Commit:** `feature/van-day` @ `bc4d244`
- **Production Worker:** `https://routeflow-api-production.thisisrakesh21.workers.dev` (Version `ac8041b7-d7ad-4ca5-8abf-97c9ddc9f921`)
- **Production D1:** `routeflow-db-production` (`ca2e85dd-8f05-44c1-9a02-6eeba871f134`)
- **Staging Worker:** `https://routeflow-api-staging.thisisrakesh21.workers.dev` (Version `97f04afa-3b59-476c-8aef-f4dc86e6f172`)
- **Staging D1:** `routeflow-db-staging` (`0fd38279-d473-44a8-84a2-76da1a1b7b56`)
- **Signed Production Phase 1 APK:** `D:\handover\routidrow-production-phase1-signed.apk` (`70.4 MB`, v2 signed)
- **Signing Cert SHA-256:** `502bb6b0d33b9b0ab42c3c060afa9777c1ffcc729050499998890bc1c4e5cf46`

> [!CAUTION]
> **Never commit, print, or upload to Google Drive:**
> `backend/.env*`, `routeflow-release.jks`, `keystore.properties`, `flutter/android/key.properties`, or `backend/backups/*.sql`.

---

## 1. Environment Variables (Windows PowerShell)
Always keep temp/npm cache on `D:` so `C:` does not fill up:
```powershell
$env:TEMP = "D:\tmp_flutter"
$env:TMP = "D:\tmp_flutter"
$env:npm_config_cache = "D:\tmp_flutter\npm-cache"
```

---

## 2. Production D1 Backup (Run Daily & Before Any Deploy/Migration)
```powershell
Set-Location D:\app\backend
$ts = Get-Date -Format "yyyyMMdd_HHmmss"
npx wrangler d1 export routeflow-db-production `
  --config wrangler.production.toml --remote `
  --output "D:\app\backend\backups\prod_backup_$ts.sql"
```
Confirm the exported `.sql` file is non-empty (`> 10 KB`). Copy backups periodically to secure offline/encrypted storage.

### Restore a Backup (Emergency Only)
1. **First** export the current broken DB as a safety snapshot.
2. Restore to a **new** D1 test database first and verify row counts before touching production.
3. Import SQL:
   ```powershell
   npx wrangler d1 execute routeflow-db-production `
     --config wrangler.production.toml --remote `
     --file "D:\app\backend\backups\<backup_file>.sql"
   ```

---

## 3. Deploy & Rollback Procedure

### Deploy Production Worker (only after staging QA + backup)
```powershell
Set-Location D:\app\backend
npm run typecheck
npm test
npx wrangler deploy --config wrangler.production.toml
```

### Rollback Production Worker
```powershell
Set-Location D:\app\backend
npx wrangler deployments list --config wrangler.production.toml
npx wrangler rollback --config wrangler.production.toml
```

### Health Verification (Read-Only)
```powershell
try {
  Invoke-WebRequest -Uri "https://routeflow-api-production.thisisrakesh21.workers.dev/me" -UseBasicParsing
} catch {
  $_.Exception.Response.StatusCode.value__  # Expect 401
}
```

---

## 4. Building Signed Updates (APK & Play Store AAB)
Always bump `version:` in `flutter/pubspec.yaml` (`versionName+versionCode`, e.g. `1.0.1+2`) before shipping an update.

### Phase 1 Signed APK (direct / Drive distribution)
```powershell
Set-Location D:\app\flutter
D:\flutter_windows_3.44.2-stable\flutter\bin\flutter.bat build apk --release `
  --dart-define=ROUTEFLOW_API_URL=https://routeflow-api-production.thisisrakesh21.workers.dev `
  --dart-define=PHASE1_SHOPS_ROUTES_ONLY=true
```
Verify signature:
```powershell
& "C:\Users\Rakesh kumar\AppData\Local\Android\Sdk\build-tools\37.0.0\apksigner.bat" `
  verify --print-certs "build\app\outputs\flutter-apk\app-release.apk"
```

### Google Play Store App Bundle (AAB)
```powershell
D:\flutter_windows_3.44.2-stable\flutter\bin\flutter.bat build appbundle --release `
  --dart-define=ROUTEFLOW_API_URL=https://routeflow-api-production.thisisrakesh21.workers.dev `
  --dart-define=PHASE1_SHOPS_ROUTES_ONLY=true
```
Output: `flutter/build/app/outputs/bundle/release/app-release.aab`. Upload to **Internal Testing → Closed Testing → Production** in Google Play Console.

> [!IMPORTANT]
> **Keystore Backup:** Store an offline copy of `D:\app\routeflow-release.jks` and `D:\app\keystore.properties` in a password manager / encrypted drive. Losing it permanently blocks in-place app updates.

---

## 5. Multi-Device Rollout & Live Tracking Troubleshooting
1. Distribute ONLY `routidrow-production-phase1-signed.apk` (or Play Store link).
2. Assign **1 unique login per person/phone** (production passwords stored only in `backend/.env.production`).
3. On every **Sales**, **Delivery**, and **Warehouse** phone:
   - Turn **Location (GPS) ON**.
   - Grant Location permission (**Allow while using the app** / **Allow all the time**).
   - Keep **Mobile Data / Wi-Fi ON**.
   - On Vivo / Oppo / Xiaomi / Realme: set Battery usage for **Routidrow** to **Unrestricted / No restrictions** so Android does not kill the 60s GPS heartbeat.
4. Owner/Admin **`Live Team Dispatch`** polls `GET /team/status` every 30s (or tap ↻). Staff flip from `OFFLINE` → **`LIVE`** automatically once a GPS fix arrives.

---

## 6. Onboarding a New Distributor (Multi-Tenant Isolation)
Every distributor gets its own unique `company_id` (all queries strictly filter by `company_id`).
1. Create the new org + owner via `POST /auth/register-owner` (or admin script with unique random passwords).
2. Confirm the new org starts with **0 shops, 0 routes, 0 products** (zero data leakage from `comp_brd_jodhpur`).
3. Save the new distributor's credentials in a **separate** gitignored `.env.<client>` file.
4. Verify RBAC: `SALES`, `WAREHOUSE`, `DELIVERY`, and `ROUTE_MANAGER` all get `403` on `DELETE /retailers/:id` and cannot see another organization's rows.
