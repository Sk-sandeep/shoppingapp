-- ============================================================================
-- Migration 002: Admin RBAC tables (admin_roles, permissions, role_permissions)
-- Preserves existing `users` table and records.
-- Note: `users.admin_role_id` column is added idempotently by MigrationRunner.
-- ============================================================================

CREATE TABLE IF NOT EXISTS `admin_roles` (
  `id`          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `slug`        VARCHAR(50)     NOT NULL,
  `name`        VARCHAR(80)     NOT NULL,
  `description` VARCHAR(255)    NULL,
  `is_system`   BOOLEAN         NOT NULL DEFAULT FALSE,
  `is_active`   BOOLEAN         NOT NULL DEFAULT TRUE,
  `created_at`  TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`  TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_admin_roles_slug` (`slug`),
  KEY `idx_admin_roles_active` (`is_active`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `permissions` (
  `id`          BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `code`        VARCHAR(80)     NOT NULL,
  `module`      VARCHAR(50)     NOT NULL,
  `name`        VARCHAR(120)    NOT NULL,
  `description` VARCHAR(255)    NULL,
  `created_at`  TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`  TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_permissions_code` (`code`),
  KEY `idx_permissions_module` (`module`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `role_permissions` (
  `role_id`       BIGINT UNSIGNED NOT NULL,
  `permission_id` BIGINT UNSIGNED NOT NULL,
  `created_at`    TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`role_id`, `permission_id`),
  KEY `idx_role_permissions_permission` (`permission_id`),
  CONSTRAINT `fk_role_permissions_role`
    FOREIGN KEY (`role_id`) REFERENCES `admin_roles` (`id`)
    ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT `fk_role_permissions_permission`
    FOREIGN KEY (`permission_id`) REFERENCES `permissions` (`id`)
    ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Seed system admin roles idempotently.
INSERT INTO `admin_roles` (`slug`, `name`, `description`, `is_system`, `is_active`)
VALUES
  ('super_admin',    'Super Administrator', 'Full unrestricted access to all admin modules and system settings.', TRUE, TRUE),
  ('store_manager',  'Store Manager',       'Manages catalog, inventory, orders, customers, promotions, and reviews.', TRUE, TRUE),
  ('order_manager',  'Order Manager',       'Manages orders, shipments, payments, returns, and refunds.', TRUE, TRUE),
  ('content_editor', 'Content Editor',      'Manages banners, storefront theme, promo sections, and reviews.', TRUE, TRUE),
  ('support_agent',  'Support Agent',       'Read-only access to orders, customers, payments, returns, and reviews.', TRUE, TRUE)
ON DUPLICATE KEY UPDATE
  `name` = VALUES(`name`),
  `description` = VALUES(`description`),
  `is_system` = VALUES(`is_system`);

-- Seed granular module permissions idempotently.
INSERT INTO `permissions` (`code`, `module`, `name`, `description`)
VALUES
  ('dashboard.read',      'dashboard',     'View dashboard',             'View KPI summary cards and operational overview.'),
  ('analytics.read',      'analytics',     'View analytics',             'View sales reports and product analytics.'),
  ('products.read',       'products',      'View products',              'List and inspect products, images, and variants.'),
  ('products.write',      'products',      'Manage products',            'Create, edit, activate, and deactivate products, images, and variants.'),
  ('categories.read',     'categories',    'View categories',            'List and inspect storefront categories.'),
  ('categories.write',    'categories',    'Manage categories',          'Create, edit, activate, and deactivate categories.'),
  ('inventory.read',      'inventory',     'View inventory',             'View variant stock levels and inventory transaction history.'),
  ('inventory.write',     'inventory',     'Adjust inventory',           'Record manual restocks and stock adjustments.'),
  ('orders.read',         'orders',        'View orders',                'List and inspect customer orders and snapshots.'),
  ('orders.write',        'orders',        'Manage orders',              'Update order fulfillment statuses.'),
  ('customers.read',      'customers',     'View customers',             'View customer profiles, addresses, and order history.'),
  ('customers.write',     'customers',     'Manage customers',           'Activate/deactivate customer accounts.'),
  ('payments.read',       'payments',      'View payments',              'View payment records and reconciliation statuses.'),
  ('payments.write',      'payments',      'Manage payments',            'Update payment reconciliation statuses.'),
  ('shipping.read',       'shipping',      'View shipments',             'View shipment tracking and delivery records.'),
  ('shipping.write',      'shipping',      'Manage shipments',           'Create and update shipments and tracking numbers.'),
  ('returns.read',        'returns',       'View returns & refunds',     'View return requests and refund records.'),
  ('returns.write',       'returns',       'Manage returns & refunds',   'Approve/reject returns and process refunds.'),
  ('coupons.read',        'coupons',       'View coupons',               'View discount coupons and usage history.'),
  ('coupons.write',       'coupons',       'Manage coupons',             'Create, edit, and deactivate discount coupons.'),
  ('reviews.read',        'reviews',       'View reviews',               'View customer product reviews and ratings.'),
  ('reviews.write',       'reviews',       'Moderate reviews',           'Approve, reject, or delete product reviews.'),
  ('banners.read',        'banners',       'View banners',               'View storefront promotional banners.'),
  ('banners.write',       'banners',       'Manage banners',             'Create, edit, and toggle storefront banners.'),
  ('settings.read',       'settings',      'View store settings',        'Read theme, brand, and storefront settings.'),
  ('settings.write',      'settings',      'Manage store settings',      'Update theme, brand, shipping defaults, and raw config.'),
  ('notifications.read',  'notifications', 'View notifications',         'View operational alerts and notifications.'),
  ('notifications.write', 'notifications', 'Manage notifications',       'Mark notifications read or manage alerts.'),
  ('roles.read',          'roles',         'View roles & permissions',   'View admin roles and permission matrix.'),
  ('roles.write',         'roles',         'Manage roles & permissions', 'Create/update admin roles and assign roles to users.'),
  ('logs.read',           'logs',          'View activity logs',         'Inspect immutable admin audit logs.'),
  ('system.read',         'system',        'View system status',         'View DB health, migrations, and table counts.')
ON DUPLICATE KEY UPDATE
  `module` = VALUES(`module`),
  `name` = VALUES(`name`),
  `description` = VALUES(`description`);

-- Grant super_admin every permission.
INSERT IGNORE INTO `role_permissions` (`role_id`, `permission_id`)
SELECT r.`id`, p.`id`
FROM `admin_roles` r
CROSS JOIN `permissions` p
WHERE r.`slug` = 'super_admin';

-- Grant store_manager operational catalog/order/marketing permissions.
INSERT IGNORE INTO `role_permissions` (`role_id`, `permission_id`)
SELECT r.`id`, p.`id`
FROM `admin_roles` r
JOIN `permissions` p ON p.`code` IN (
  'dashboard.read', 'analytics.read',
  'products.read', 'products.write',
  'categories.read', 'categories.write',
  'inventory.read', 'inventory.write',
  'orders.read', 'orders.write',
  'customers.read', 'payments.read',
  'shipping.read', 'shipping.write',
  'returns.read', 'returns.write',
  'coupons.read', 'coupons.write',
  'reviews.read', 'reviews.write',
  'banners.read', 'banners.write',
  'notifications.read', 'notifications.write',
  'settings.read'
)
WHERE r.`slug` = 'store_manager';

-- Grant order_manager fulfillment permissions.
INSERT IGNORE INTO `role_permissions` (`role_id`, `permission_id`)
SELECT r.`id`, p.`id`
FROM `admin_roles` r
JOIN `permissions` p ON p.`code` IN (
  'dashboard.read', 'orders.read', 'orders.write',
  'customers.read', 'payments.read', 'payments.write',
  'shipping.read', 'shipping.write',
  'returns.read', 'returns.write',
  'inventory.read', 'notifications.read'
)
WHERE r.`slug` = 'order_manager';

-- Grant content_editor storefront permissions.
INSERT IGNORE INTO `role_permissions` (`role_id`, `permission_id`)
SELECT r.`id`, p.`id`
FROM `admin_roles` r
JOIN `permissions` p ON p.`code` IN (
  'dashboard.read', 'products.read', 'categories.read',
  'banners.read', 'banners.write',
  'reviews.read', 'reviews.write',
  'settings.read', 'settings.write'
)
WHERE r.`slug` = 'content_editor';

-- Grant support_agent read-only support permissions.
INSERT IGNORE INTO `role_permissions` (`role_id`, `permission_id`)
SELECT r.`id`, p.`id`
FROM `admin_roles` r
JOIN `permissions` p ON p.`code` IN (
  'dashboard.read', 'orders.read', 'customers.read',
  'payments.read', 'shipping.read', 'returns.read',
  'reviews.read', 'notifications.read'
)
WHERE r.`slug` = 'support_agent';
