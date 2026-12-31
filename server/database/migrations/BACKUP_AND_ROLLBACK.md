# Hollin MySQL Migrations — Backup, Restore & Rollback Guide

All migrations in `server/database/migrations/` are **additive and non-destructive**. They never drop existing tables or delete existing rows.

> **Table mapping note:** The existing shopping cart table is named `carts` (referenced by `cart_items.cart_id`). It is reused directly rather than duplicating a second `cart` table.

---

## 1. Migration Order

| Version | File | Description |
| --- | --- | --- |
| `001` | `001_schema_migrations.sql` | Creates `schema_migrations` version tracking table |
| `002` | `002_rbac_tables.sql` | Creates `admin_roles`, `permissions`, `role_permissions` and seeds 5 system roles + 32 permissions |
| `003` | `003_commerce_ops_tables.sql` | Creates `inventory_transactions`, `coupons`, `coupon_usage`, `shipments`, `returns`, `refunds` |
| `004` | `004_cms_system_tables.sql` | Creates `notifications`, `banners`, `store_settings`, `activity_logs` |
| `005` | *(code-guarded in `MigrationRunner`)* | Safely adds `users.admin_role_id`, `orders.coupon_id`, `orders.coupon_code_snapshot`, and `reviews.status` (only if missing), and assigns existing `role = 'admin'` users to `super_admin` |

### Running via Dart CLI (Recommended)

From `d:\create\visual\server`:

```powershell
# Inspect current migration status
dart run bin/migrate.dart --status

# Preview actions without changing the database
dart run bin/migrate.dart --dry-run

# Apply pending migrations + additive column extensions
dart run bin/migrate.dart --apply

# Safely migrate store_config.json / orders.json archive / legacy inactive product / initial stock snapshot
dart run bin/migrate.dart --apply --migrate-json
```

---

## 2. Backup Before Migrating (PowerShell)

Always take a timestamped backup before applying migrations in staging or production:

```powershell
$ts = Get-Date -Format "yyyyMMdd_HHmmss"
$backup = "d:\create\visual\server\database\backup_ecommerce_db_$ts.sql"
& "C:\Program Files\MySQL\MySQL Server 8.0\bin\mysqldump.exe" `
  -h 127.0.0.1 -P 3306 -u root -p `
  --single-transaction --routines --triggers --events `
  ecommerce_db > $backup
```

*(Never commit `.sql` backup dumps containing real user data to Git.)*

---

## 3. Restore From Backup

```powershell
Get-Content "d:\create\visual\server\database\backup_ecommerce_db_YYYYMMDD_HHMMSS.sql" | `
  & "C:\Program Files\MySQL\MySQL Server 8.0\bin\mysql.exe" `
  -h 127.0.0.1 -P 3306 -u root -p ecommerce_db
```

---

## 4. Manual Rollback SQL (Only If Needed)

> **Warning:** Run rollback SQL **only** after taking a backup and confirming you want to remove newly added admin tables/columns.

### Roll back `011` (marketing management extensions)
```sql
ALTER TABLE `reviews` DROP COLUMN `flag_reason`;
ALTER TABLE `reviews` DROP COLUMN `is_flagged`;
ALTER TABLE `reviews` DROP COLUMN `admin_replied_at`;
ALTER TABLE `reviews` DROP COLUMN `admin_reply`;
ALTER TABLE `banners` DROP COLUMN `target_product_slug`;
ALTER TABLE `banners` DROP COLUMN `discount_label`;
ALTER TABLE `banners` DROP COLUMN `banner_type`;
ALTER TABLE `coupons` DROP COLUMN `allow_stacking`;
ALTER TABLE `coupons` DROP COLUMN `first_order_only`;
ALTER TABLE `coupons` DROP FOREIGN KEY `fk_coupons_category`;
ALTER TABLE `coupons` DROP COLUMN `category_id`;
ALTER TABLE `coupons` DROP FOREIGN KEY `fk_coupons_product`;
ALTER TABLE `coupons` DROP COLUMN `product_id`;
DELETE FROM `schema_migrations` WHERE `version` = '011';
```

### Roll back `010` (payments & returns extensions)
```sql
ALTER TABLE `returns` DROP COLUMN `restocked_at`;
ALTER TABLE `returns` DROP COLUMN `condition_status`;
ALTER TABLE `returns` DROP COLUMN `rejection_reason`;
ALTER TABLE `returns` DROP COLUMN `evidence_url`;
ALTER TABLE `returns` DROP COLUMN `request_type`;
DELETE FROM `schema_migrations` WHERE `version` = '010';
```

### Roll back `009` (customer management columns)
```sql
ALTER TABLE `users` DROP COLUMN `admin_notes`;
ALTER TABLE `users` DROP COLUMN `last_login_at`;
DELETE FROM `schema_migrations` WHERE `version` = '009';
```

### Roll back `008` (order shipping extensions)
```sql
DROP TABLE IF EXISTS `order_status_history`;
ALTER TABLE `orders` DROP COLUMN `admin_notes`;
-- Note: Only shrink orders.status ENUM after ensuring no rows use processing/out_for_delivery/returned.
DELETE FROM `schema_migrations` WHERE `version` = '008';
```

### Roll back `007` (category hierarchy & inventory columns)
```sql
ALTER TABLE `product_variants` DROP COLUMN `low_stock_threshold`;
ALTER TABLE `product_variants` DROP COLUMN `reserved_stock`;
ALTER TABLE `categories` DROP INDEX `idx_categories_archived`;
ALTER TABLE `categories` DROP COLUMN `is_archived`;
ALTER TABLE `categories` DROP FOREIGN KEY `fk_categories_parent`;
ALTER TABLE `categories` DROP INDEX `idx_categories_parent`;
ALTER TABLE `categories` DROP COLUMN `parent_id`;
DELETE FROM `schema_migrations` WHERE `version` = '007';
```

### Roll back `006` (product catalog attributes)
```sql
ALTER TABLE `products` DROP INDEX `idx_products_archived`;
ALTER TABLE `products` DROP COLUMN `is_archived`;
ALTER TABLE `products` DROP COLUMN `attributes_json`;
ALTER TABLE `products` DROP COLUMN `compare_at_price`;
ALTER TABLE `products` DROP INDEX `idx_products_sku`;
ALTER TABLE `products` DROP COLUMN `sku`;
ALTER TABLE `products` DROP COLUMN `brand`;
DELETE FROM `schema_migrations` WHERE `version` = '006';
```

### Roll back `005` (additive columns)
```sql
ALTER TABLE `reviews` DROP INDEX `idx_reviews_status`;
ALTER TABLE `reviews` DROP COLUMN `status`;

ALTER TABLE `orders` DROP FOREIGN KEY `fk_orders_coupon`;
ALTER TABLE `orders` DROP INDEX `idx_orders_coupon`;
ALTER TABLE `orders` DROP COLUMN `coupon_code_snapshot`;
ALTER TABLE `orders` DROP COLUMN `coupon_id`;

ALTER TABLE `users` DROP FOREIGN KEY `fk_users_admin_role`;
ALTER TABLE `users` DROP INDEX `idx_users_admin_role`;
ALTER TABLE `users` DROP COLUMN `admin_role_id`;

DELETE FROM `schema_migrations` WHERE `version` = '005';
```

### Roll back `004`
```sql
DROP TABLE IF EXISTS `activity_logs`;
DROP TABLE IF EXISTS `store_settings`;
DROP TABLE IF EXISTS `banners`;
DROP TABLE IF EXISTS `notifications`;
DELETE FROM `schema_migrations` WHERE `version` = '004';
```

### Roll back `003`
```sql
DROP TABLE IF EXISTS `refunds`;
DROP TABLE IF EXISTS `returns`;
DROP TABLE IF EXISTS `shipments`;
DROP TABLE IF EXISTS `coupon_usage`;
DROP TABLE IF EXISTS `coupons`;
DROP TABLE IF EXISTS `inventory_transactions`;
DELETE FROM `schema_migrations` WHERE `version` = '003';
```

### Roll back `002`
```sql
DROP TABLE IF EXISTS `role_permissions`;
DROP TABLE IF EXISTS `permissions`;
DROP TABLE IF EXISTS `admin_roles`;
DELETE FROM `schema_migrations` WHERE `version` = '002';
```

### Roll back `001`
```sql
DROP TABLE IF EXISTS `schema_migrations`;
```

*(Never drop the original 13 tables: `users`, `categories`, `products`, `product_images`, `product_variants`, `carts`, `cart_items`, `wishlist`, `addresses`, `orders`, `order_items`, `payments`, `reviews`.)*


### Rollback `012:analytics_notifications_extensions`
```sql
ALTER TABLE `notifications`
  DROP INDEX `uq_notifications_dedupe_key`,
  DROP COLUMN `dedupe_key`;

ALTER TABLE `products` DROP COLUMN `cost_price`;
ALTER TABLE `product_variants` DROP COLUMN `cost_price`;

DELETE FROM `schema_migrations` WHERE `version` = '012';
```

### Rollback `013:analytics_performance_indexes`
```sql
ALTER TABLE `orders` DROP INDEX `idx_orders_created_at`;
ALTER TABLE `payments` DROP INDEX `idx_payments_created_at`;
ALTER TABLE `payments` DROP INDEX `idx_payments_status_created_at`;
ALTER TABLE `refunds` DROP INDEX `idx_refunds_status_created_at`;
ALTER TABLE `returns` DROP INDEX `idx_returns_status_created_at`;
ALTER TABLE `activity_logs` DROP INDEX `idx_activity_logs_created_at`;
ALTER TABLE `users` DROP INDEX `idx_users_role_created_at`;
ALTER TABLE `reviews` DROP INDEX `idx_reviews_is_flagged`;
ALTER TABLE `coupon_usage` DROP INDEX `idx_coupon_usage_created_at`;
ALTER TABLE `shipments` DROP INDEX `idx_shipments_updated_at`;

DELETE FROM `schema_migrations` WHERE `version` = '013';
```
