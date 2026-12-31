# Hollin Deployment Guide (Railway + MySQL 8 + Flutter Release APK)

This guide covers deploying the Hollin Dart Shelf backend, MySQL 8 database, `/admin` web panel, persistent volume storage, backups, and Flutter Android release builds.

---

## 1. Architecture Overview

| Component | Technology | Repo Path / Entry Point |
| --- | --- | --- |
| Backend API | Dart Shelf (AOT binary) | `server/bin/server.dart` -> `/app/server/bin/hollin_server` |
| Migration CLI | Dart CLI (AOT binary) | `server/bin/migrate.dart` -> `/app/server/bin/migrate` |
| Admin Panel | Single-page HTML | `server/admin.html` (served at `/`, `/admin`, `/admin/`) |
| Database | MySQL 8 (`mysql_client_plus`) | `server/database/schema.sql`, `seed.sql`, `migrations/001`–`004` + runner `005`–`012` |
| Storefront Config & Backups | JSON file + MySQL `store_settings` | `server/store_config.json` (seed) -> `$DATA_DIR/store_config.json` |
| Uploaded Images | Static files via Shelf | `$ASSETS_DIR/images/uploads` (served at `/assets/images/uploads/...`) |
| Mobile App | Flutter (Android / multi-platform) | `lib/` (`--dart-define=API_URL=https://...`) |

---

## 2. Railway Deployment + Private MySQL Networking

The repo includes [Dockerfile](file:///d:/create/visual/Dockerfile) and [railway.json](file:///d:/create/visual/railway.json) configured for Docker builds from the **repository root** (do not set Railway's Root Directory to `server/`, because the Dockerfile copies both `server/` and `assets/images/`).

### Step A: Create Project & MySQL Service
1. Create a Railway project and connect the Hollin repository.
2. Add a **MySQL** database service (`MySQL`) to the same Railway project.
3. Railway automatically places both services on the **private network** (prefer `MYSQLHOST` / `*.railway.internal` rather than the public TCP proxy to avoid egress fees and public exposure).

### Step B: Configure Environment Variables
`server/lib/config/env.dart` reads `DB_*` variables—it does **not** automatically fall back to Railway's `MYSQLHOST` / `MYSQLPORT` / `MYSQLUSER` / `MYSQLPASSWORD` / `MYSQLDATABASE`. Map them explicitly using Railway reference variables in the backend service's **Variables** tab:

```env
APP_ENV=production
HOST=0.0.0.0
# PORT is injected automatically by Railway

# Persistent volume paths (see Section 5)
DATA_DIR=/data
ASSETS_DIR=/data/assets

# Generate a unique 32+ char secret (e.g. `openssl rand -base64 48`)
JWT_SECRET=<strong-random-secret-at-least-32-chars>
JWT_EXPIRES_HOURS=24

# Optional legacy X-Admin-Password header (leave empty to enforce JWT RBAC only)
ADMIN_PASSWORD=

# Comma-separated browser origins allowed by CORS (no trailing slashes)
CORS_ORIGINS=https://<your-railway-domain>.up.railway.app

# Map Railway private MySQL variables -> Hollin DB_* variables
DB_HOST=${{MySQL.MYSQLHOST}}
DB_PORT=${{MySQL.MYSQLPORT}}
DB_USER=${{MySQL.MYSQLUSER}}
DB_PASSWORD=${{MySQL.MYSQLPASSWORD}}
DB_NAME=${{MySQL.MYSQLDATABASE}}
DB_SSL=false
DB_MAX_CONNECTIONS=10
DB_TIMEOUT_MS=5000
# Only enable if connecting without TLS to MySQL 8 caching_sha2_password on a private network
DB_ALLOW_PUBLIC_KEY_RETRIEVAL=false
```

> **Note on `DB_SSL`:**
> - Private Railway networking (`*.railway.internal`) stays inside Railway's private network. If your MySQL provider requires TLS (or you connect over a public host), set `DB_SSL=true` and `DB_ALLOW_PUBLIC_KEY_RETRIEVAL=false`.
> - If a non-TLS private MySQL 8 server rejects login with a `caching_sha2_password` public-key error, set `DB_ALLOW_PUBLIC_KEY_RETRIEVAL=true` **only** on a trusted private network.

### Step C: Health Checks
- `railway.json` uses `/api/health` (`200 OK` once Shelf is listening; returns `{ ok, engine, database, auth, version }`).
- Use `/api/health/db` (`200` when MySQL responds, `503` when unreachable) for external uptime checks or post-deploy verification:
  ```bash
  curl -i https://<your-railway-domain>.up.railway.app/api/health
  curl -i https://<your-railway-domain>.up.railway.app/api/health/db
  ```

---

## 3. Running Database Migrations (`001`–`012`) Safely

All migrations are **additive and non-destructive** (tracked with SHA-256 checksums in `schema_migrations`).

- **SQL files (`server/database/migrations/`):**
  - `001_schema_migrations.sql` — migration tracking table
  - `002_rbac_tables.sql` — `admin_roles`, `permissions`, `role_permissions` + 5 system roles
  - `003_commerce_ops_tables.sql` — `inventory_transactions`, `coupons`, `coupon_usage`, `shipments`, `returns`, `refunds`
  - `004_cms_system_tables.sql` — `notifications`, `banners`, `store_settings`, `activity_logs`
- **Code-guarded additive extensions (`server/lib/db/migration_runner.dart`):**
  - `005` — `existing_table_extensions` (`users.admin_role_id`, `orders.coupon_id`, `orders.coupon_code_snapshot`, `reviews.status`)
  - `006` — `product_catalog_attributes` (`brand`, `sku`, `compare_at_price`, `attributes_json`, `is_archived`)
  - `007` — `category_inventory_extensions` (`categories.parent_id`, `is_archived`; `product_variants.reserved_stock`, `low_stock_threshold`)
  - `008` — `order_shipping_extensions` (extended statuses, `admin_notes`, `order_status_history`)
  - `009` — `customer_management_columns` (`users.last_login_at`, `users.admin_notes`)
  - `010` — `payments_returns_refunds_extensions` (`partially_refunded`, return inspection columns)
  - `011` — `marketing_management_extensions` (coupons, banners, reviews columns)
  - `012` — `analytics_notifications_extensions` (`notifications.dedupe_key`, `cost_price`)

### First-Time Empty Database Initialization
The base 13 tables (`users`, `categories`, `products`, `product_images`, `product_variants`, `carts`, `cart_items`, `wishlist`, `addresses`, `orders`, `order_items`, `payments`, `reviews`) come from `server/database/schema.sql`. Load `schema.sql` (and optionally `seed.sql`) **before** running `migrate --apply` on a brand-new database:

```bash
# Using the MySQL public proxy URL from Railway (one-time bootstrap)
mysql -h "$MYSQL_HOST" -P "$MYSQL_PORT" -u "$MYSQL_USER" -p "$MYSQL_DB" < server/database/schema.sql
# Optional: sample catalog seed (review before running on production!)
mysql -h "$MYSQL_HOST" -P "$MYSQL_PORT" -u "$MYSQL_USER" -p "$MYSQL_DB" < server/database/seed.sql
```

### Safe Migration Workflow (Every Release)
1. **Back up first** (see Section 6).
2. **Inspect & dry-run** using the AOT binary inside the Railway container (`railway shell` or Railway service console):
   ```bash
   /app/server/bin/migrate --status
   /app/server/bin/migrate --dry-run
   ```
   *(Locally from `server/`, run `dart run bin/migrate.dart --status` / `--dry-run` / `--apply`.)*
3. **Apply migrations:**
   ```bash
   /app/server/bin/migrate --apply
   ```
   Add `--migrate-json` only if importing legacy `store_config.json` / `orders.json` archives once.
4. **Verify status:**
   ```bash
   /app/server/bin/migrate --status
   ```
   Confirm versions `001` through `012` appear in `schema_migrations`.

*(Once the base schema is initialized, you can optionally add `"preDeployCommand": "/app/server/bin/migrate --apply"` under `deploy` in `railway.json` to auto-apply future additive migrations. It is intentionally omitted by default so a brand-new empty DB does not fail before `schema.sql` is loaded.)*

For rollback SQL per version, see [BACKUP_AND_ROLLBACK.md](file:///d:/create/visual/server/database/migrations/BACKUP_AND_ROLLBACK.md).

---

## 4. Admin Panel Hosting (`/admin`)

The Shelf backend serves `server/admin.html` directly over HTTPS on the same origin as the API:
- `https://<your-railway-domain>.up.railway.app/admin`
- `https://<your-railway-domain>.up.railway.app/admin/`
- `https://<your-railway-domain>.up.railway.app/`

Baseline security headers (`X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`, and CSP for HTML responses) are applied automatically by `securityHeadersMiddleware()` in `server/lib/middleware/cors_middleware.dart`.

**Admin Authentication:**
- Sign in with an `admin` role account (`role = 'admin'`, assigned to `super_admin` / `owner` in `admin_roles`).
- Leave `ADMIN_PASSWORD` empty unless you specifically need the legacy `X-Admin-Password` header for automation.
- Make sure at least one `owner` / `super_admin` admin account exists in `users` with a strong password rotated for production.

---

## 5. Persistent Volume Setup (Images & `store_config.json` Backups)

Container filesystems on Railway are ephemeral. Without a volume, uploaded product/category images, storefront config edits, and config backups are lost on every redeploy.

1. In the Railway backend service, go to **Volumes -> Add Volume**.
2. Set the **Mount Path** to `/data`.
3. Set these service environment variables:
   ```env
   DATA_DIR=/data
   ASSETS_DIR=/data/assets
   ```
4. On container startup, the `Dockerfile` entrypoint automatically:
   - Creates `/data`, `/data/backups`, and `/data/assets/images/uploads`.
   - Non-destructively copies bundled seed images from `/app/seed-assets/images/` into `/data/assets/images/` so `/assets/images/` is always mounted at boot (`api_router.dart` only mounts `/assets/images/` if the directory exists on startup).
   - Symlinks `/app/server/data/backups -> /data/backups` so `writeConfigBackup()` and `GET /api/admin/config/backups` (which currently reference `adminHtmlFile.parent.path/data/backups`) persist on the volume.
   - `JsonStore.open()` seeds `/data/store_config.json` from `/app/server/store_config.json` on first boot.

> **Important:**
> - **Do not** run multiple replicas sharing a single Railway volume without moving uploads to object storage (S3/R2) and migrating `store_config.json` fully into `store_settings`.
> - If running as a non-root user in the future, configure `RAILWAY_RUN_UID` / volume ownership accordingly so the server can write to `/data`.

---

## 6. MySQL Backup & Restoration

### Automated / Manual Backup (`mysqldump`)
Always run backups before migrations or schema changes, and store dumps off-host in encrypted storage (never commit `.sql` dumps to Git).

**Linux / macOS / CI:**
```bash
TS=$(date -u +%Y%m%d_%H%M%S)
mysqldump \
  -h "$MYSQL_HOST" -P "$MYSQL_PORT" -u "$MYSQL_USER" -p \
  --single-transaction --routines --triggers --events --set-gtid-purged=OFF \
  "$MYSQL_DB" | gzip > "backup_ecommerce_db_${TS}.sql.gz"
```

**Windows (PowerShell):**
```powershell
$ts = Get-Date -Format "yyyyMMdd_HHmmss"
$backup = "d:\create\visual\server\database\backup_ecommerce_db_$ts.sql"
& "C:\Program Files\MySQL\MySQL Server 8.0\bin\mysqldump.exe" `
  -h 127.0.0.1 -P 3306 -u root -p `
  --single-transaction --routines --triggers --events `
  ecommerce_db > $backup
```

### Restore From Backup

**Linux / macOS:**
```bash
gunzip -c backup_ecommerce_db_YYYYMMDD_HHMMSS.sql.gz | \
  mysql -h "$MYSQL_HOST" -P "$MYSQL_PORT" -u "$MYSQL_USER" -p "$MYSQL_DB"
```

**Windows (PowerShell):**
```powershell
Get-Content "d:\create\visual\server\database\backup_ecommerce_db_YYYYMMDD_HHMMSS.sql" | `
  & "C:\Program Files\MySQL\MySQL Server 8.0\bin\mysql.exe" `
  -h 127.0.0.1 -P 3306 -u root -p ecommerce_db
```

### Verification Drill
Periodically restore the latest backup into a temporary staging database and verify row counts with:
```bash
/app/server/bin/migrate --status
```

Also back up the `/data` volume (especially `/data/assets/images/uploads` and `/data/store_config.json`) on a regular schedule.

---

## 7. HTTPS API URL & Flutter Release APK Build

> **Important compile-time flag name:**
> [backend_service.dart](file:///d:/create/visual/lib/services/backend_service.dart#L29-L32) reads `String.fromEnvironment('API_URL')` (NOT `API_BASE_URL`).

```powershell
# Build release APK pointing at the production HTTPS Railway URL
flutter build apk --release --dart-define=API_URL=https://<your-railway-domain>.up.railway.app

# Optional: build App Bundle (Play Store)
flutter build appbundle --release --dart-define=API_URL=https://<your-railway-domain>.up.railway.app
```

*(Note: verify `android/app/build.gradle*` release signing config and ensure `android:usesCleartextTraffic` is disabled / HTTPS-only before publishing. Never commit `.jks`, `.keystore`, or `key.properties` files.)*

---

## 8. Production Security Checklist

- [ ] **Rotate historically committed `.env` secrets:** `server/.env` was previously committed in Git commit `14059c8` (it is currently untracked and ignored by `.gitignore`, but remains in Git history). Rotate **every** credential that ever appeared in it (`DB_PASSWORD`, `JWT_SECRET`, `ADMIN_PASSWORD`, and any database user accounts). Optionally purge `server/.env` from Git history with `git filter-repo` if the repo is shared/public.
- [ ] **Strong `JWT_SECRET`:** Set `APP_ENV=production` and a freshly generated random `JWT_SECRET` of **>= 32 characters** (enforced at boot in `server/bin/server.dart`).
- [ ] **Database least privilege:** Create a dedicated MySQL application user with privileges scoped to `ecommerce_db` (avoid `root` in production where possible). Enable `DB_SSL=true` on any non-private connection.
- [ ] **CORS allowlist:** Set `CORS_ORIGINS` to exact production `https://` origins (empty defaults to `*`).
- [ ] **HTTPS enforcement:** Use Railway's automatic HTTPS domain (or custom domain with TLS) and build Flutter release APKs with `--dart-define=API_URL=https://...`.
- [ ] **Admin accounts:** Disable/remove default or test admin accounts, verify RBAC roles, and set strong unique passwords. Leave `ADMIN_PASSWORD` empty unless explicitly required.
- [ ] **Backups & secrets hygiene:** Confirm `.gitignore` excludes `.env`, `*.sql` backups, `*.jks`/`*.keystore`/`key.properties`, and uploaded runtime files. Verify `/data` volume + MySQL backups can be restored cleanly.
- [ ] **Docker image hygiene:** Never run `COPY server/ .` in `Dockerfile` (current Dockerfile copies only explicit source/seed files so `.env` and `orders.json` stay out of the image). Consider adding a `.dockerignore` later as defense in depth.
- [ ] **Graceful shutdown note:** `server/bin/server.dart` currently traps `SIGINT` only, not `SIGTERM` (which Docker/Railway send on stop/redeploy). Add a `SIGTERM` handler in a follow-up code change for zero-dropped-request shutdowns.
