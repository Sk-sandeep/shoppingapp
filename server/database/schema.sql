-- ============================================================================
-- Hollin E-Commerce Database Schema (MySQL 8.0+)
-- Database : ecommerce_db
-- Domain   : Dresses & Watches
-- Charset  : utf8mb4 / InnoDB
-- ============================================================================

CREATE DATABASE IF NOT EXISTS `ecommerce_db`
  CHARACTER SET utf8mb4
  COLLATE utf8mb4_unicode_ci;

USE `ecommerce_db`;

-- Ensure strict validation for CHECK constraints & invalid values
SET sql_mode = 'STRICT_TRANS_TABLES,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

-- ----------------------------------------------------------------------------
-- 1. users
-- Customers and admins. Passwords must ALWAYS be stored hashed (Argon2/bcrypt).
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `users` (
  `id`            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `full_name`     VARCHAR(120)    NOT NULL,
  `email`         VARCHAR(191)    NOT NULL,
  `phone`         VARCHAR(30)     NULL,
  `password_hash` VARCHAR(255)    NOT NULL,
  `role`          ENUM('customer', 'admin') NOT NULL DEFAULT 'customer',
  `member_tier`   VARCHAR(80)     NOT NULL DEFAULT 'Hollin Studio Member',
  `is_active`     BOOLEAN         NOT NULL DEFAULT TRUE,
  `created_at`    TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`    TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_users_email` (`email`),
  KEY `idx_users_role_active` (`role`, `is_active`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ----------------------------------------------------------------------------
-- 2. categories
-- Departments displayed in the app Menu tab (e.g. Dresses, Watches).
-- Item counts are computed dynamically via COUNT(*) from active products.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `categories` (
  `id`           BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `slug`         VARCHAR(64)     NOT NULL,
  `name`         VARCHAR(80)     NOT NULL,
  `description`  TEXT            NULL,
  `image_url`    VARCHAR(500)    NULL,
  `card_color`   CHAR(7)         NOT NULL DEFAULT '#ECEDEF',
  `is_dark_card` BOOLEAN         NOT NULL DEFAULT FALSE,
  `sort_order`   INT             NOT NULL DEFAULT 0,
  `is_active`    BOOLEAN         NOT NULL DEFAULT TRUE,
  `created_at`   TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`   TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_categories_slug` (`slug`),
  KEY `idx_categories_active_sort` (`is_active`, `sort_order`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ----------------------------------------------------------------------------
-- 3. products
-- Base product catalog (dresses & watches). Variant-specific size/colour/SKU
-- and inventory live in `product_variants`.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `products` (
  `id`              BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `category_id`     BIGINT UNSIGNED NOT NULL,
  `slug`            VARCHAR(100)    NOT NULL,
  `name`            VARCHAR(150)    NOT NULL,
  `description`     TEXT            NOT NULL,
  `material`        VARCHAR(160)    NULL,
  `base_price`      DECIMAL(10, 2)  NOT NULL,
  `card_color`      CHAR(7)         NOT NULL DEFAULT '#ECEDEF',
  `is_dark_card`    BOOLEAN         NOT NULL DEFAULT FALSE,
  `in_new_in`       BOOLEAN         NOT NULL DEFAULT FALSE,
  `in_best_sellers` BOOLEAN         NOT NULL DEFAULT FALSE,
  `is_featured`     BOOLEAN         NOT NULL DEFAULT FALSE,
  `is_active`       BOOLEAN         NOT NULL DEFAULT TRUE,
  `created_at`      TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`      TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_products_slug` (`slug`),
  KEY `idx_products_category_active` (`category_id`, `is_active`),
  KEY `idx_products_new_in` (`is_active`, `in_new_in`),
  KEY `idx_products_best_sellers` (`is_active`, `in_best_sellers`),
  KEY `idx_products_featured` (`is_active`, `is_featured`),
  KEY `idx_products_price` (`base_price`),
  CONSTRAINT `fk_products_category`
    FOREIGN KEY (`category_id`) REFERENCES `categories` (`id`)
    ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `chk_products_base_price` CHECK (`base_price` >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ----------------------------------------------------------------------------
-- 4. product_images
-- Supports one or more studio photos per product (asset path or HTTPS URL).
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `product_images` (
  `id`         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `product_id` BIGINT UNSIGNED NOT NULL,
  `image_url`  VARCHAR(500)    NOT NULL,
  `alt_text`   VARCHAR(180)    NULL,
  `is_primary` BOOLEAN         NOT NULL DEFAULT FALSE,
  `sort_order` INT             NOT NULL DEFAULT 0,
  `created_at` TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_product_images_product_sort` (`product_id`, `is_primary`, `sort_order`),
  CONSTRAINT `fk_product_images_product`
    FOREIGN KEY (`product_id`) REFERENCES `products` (`id`)
    ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ----------------------------------------------------------------------------
-- 5. product_variants
-- Tracks sellable SKUs by size, colour, optional price override, and stock.
--   Dresses example : size = 'M',    colour = 'Emerald'
--   Watches example : size = '38mm', colour = 'Vermilion'
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `product_variants` (
  `id`             BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `product_id`     BIGINT UNSIGNED NOT NULL,
  `sku`            VARCHAR(64)     NOT NULL,
  `size`           VARCHAR(30)     NOT NULL,
  `colour`         VARCHAR(40)     NOT NULL,
  `colour_hex`     CHAR(7)         NULL,
  `price_override` DECIMAL(10, 2)  NULL,
  `stock_qty`      INT UNSIGNED    NOT NULL DEFAULT 0,
  `is_active`      BOOLEAN         NOT NULL DEFAULT TRUE,
  `created_at`     TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`     TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_product_variants_sku` (`sku`),
  UNIQUE KEY `uq_product_variants_combo` (`product_id`, `size`, `colour`),
  KEY `idx_product_variants_product_active` (`product_id`, `is_active`),
  KEY `idx_product_variants_stock` (`stock_qty`),
  CONSTRAINT `fk_product_variants_product`
    FOREIGN KEY (`product_id`) REFERENCES `products` (`id`)
    ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT `chk_variants_price_override` CHECK (`price_override` IS NULL OR `price_override` >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ----------------------------------------------------------------------------
-- 6. carts
-- One active cart per user (or guest session token before login).
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `carts` (
  `id`            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `user_id`       BIGINT UNSIGNED NULL,
  `session_token` VARCHAR(128)    NULL,
  `status`        ENUM('active', 'converted', 'abandoned') NOT NULL DEFAULT 'active',
  `created_at`    TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`    TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_carts_session_token` (`session_token`),
  KEY `idx_carts_user_status` (`user_id`, `status`),
  CONSTRAINT `fk_carts_user`
    FOREIGN KEY (`user_id`) REFERENCES `users` (`id`)
    ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ----------------------------------------------------------------------------
-- 7. cart_items
-- Line items inside a cart, linked to a specific sellable variant.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `cart_items` (
  `id`         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `cart_id`    BIGINT UNSIGNED NOT NULL,
  `variant_id` BIGINT UNSIGNED NOT NULL,
  `quantity`   INT UNSIGNED    NOT NULL DEFAULT 1,
  `created_at` TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at` TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_cart_items_cart_variant` (`cart_id`, `variant_id`),
  KEY `idx_cart_items_variant` (`variant_id`),
  CONSTRAINT `fk_cart_items_cart`
    FOREIGN KEY (`cart_id`) REFERENCES `carts` (`id`)
    ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT `fk_cart_items_variant`
    FOREIGN KEY (`variant_id`) REFERENCES `product_variants` (`id`)
    ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT `chk_cart_items_qty` CHECK (`quantity` > 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ----------------------------------------------------------------------------
-- 8. wishlist
-- Saved / hearted products shown in the app's Saved tab.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `wishlist` (
  `user_id`    BIGINT UNSIGNED NOT NULL,
  `product_id` BIGINT UNSIGNED NOT NULL,
  `created_at` TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`user_id`, `product_id`),
  KEY `idx_wishlist_product` (`product_id`),
  CONSTRAINT `fk_wishlist_user`
    FOREIGN KEY (`user_id`) REFERENCES `users` (`id`)
    ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT `fk_wishlist_product`
    FOREIGN KEY (`product_id`) REFERENCES `products` (`id`)
    ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ----------------------------------------------------------------------------
-- 9. addresses
-- Saved shipping / billing addresses per customer.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `addresses` (
  `id`             BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `user_id`        BIGINT UNSIGNED NOT NULL,
  `label`          VARCHAR(40)     NOT NULL DEFAULT 'Home',
  `recipient_name` VARCHAR(120)    NOT NULL,
  `phone`          VARCHAR(30)     NOT NULL,
  `line1`          VARCHAR(200)    NOT NULL,
  `line2`          VARCHAR(200)    NULL,
  `city`           VARCHAR(100)    NOT NULL,
  `state`          VARCHAR(100)    NOT NULL,
  `postal_code`    VARCHAR(20)     NOT NULL,
  `country`        VARCHAR(80)     NOT NULL DEFAULT 'India',
  `is_default`     BOOLEAN         NOT NULL DEFAULT FALSE,
  `created_at`     TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`     TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_addresses_user_default` (`user_id`, `is_default`),
  CONSTRAINT `fk_addresses_user`
    FOREIGN KEY (`user_id`) REFERENCES `users` (`id`)
    ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ----------------------------------------------------------------------------
-- 10. orders
-- Historical customer orders. Stores immutable shipping snapshot so editing
-- or deleting a saved address later never alters past order records.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `orders` (
  `id`               BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `order_number`     VARCHAR(32)     NOT NULL,
  `user_id`          BIGINT UNSIGNED NULL,
  `address_id`       BIGINT UNSIGNED NULL,
  `currency_code`    CHAR(3)         NOT NULL DEFAULT 'USD',
  `subtotal`         DECIMAL(10, 2)  NOT NULL,
  `shipping_fee`     DECIMAL(10, 2)  NOT NULL DEFAULT 0.00,
  `discount_amount`  DECIMAL(10, 2)  NOT NULL DEFAULT 0.00,
  `total_amount`     DECIMAL(10, 2)  NOT NULL,
  `status`           ENUM('pending', 'confirmed', 'packed', 'shipped', 'delivered', 'cancelled', 'refunded')
                     NOT NULL DEFAULT 'pending',
  `shipping_name`    VARCHAR(120)    NOT NULL,
  `shipping_phone`   VARCHAR(30)     NOT NULL,
  `shipping_line1`   VARCHAR(200)    NOT NULL,
  `shipping_line2`   VARCHAR(200)    NULL,
  `shipping_city`    VARCHAR(100)    NOT NULL,
  `shipping_state`   VARCHAR(100)    NOT NULL,
  `shipping_postal`  VARCHAR(20)     NOT NULL,
  `shipping_country` VARCHAR(80)     NOT NULL DEFAULT 'India',
  `notes`            TEXT            NULL,
  `created_at`       TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`       TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_orders_number` (`order_number`),
  KEY `idx_orders_user_created` (`user_id`, `created_at` DESC),
  KEY `idx_orders_status_created` (`status`, `created_at` DESC),
  CONSTRAINT `fk_orders_user`
    FOREIGN KEY (`user_id`) REFERENCES `users` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `fk_orders_address`
    FOREIGN KEY (`address_id`) REFERENCES `addresses` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `chk_orders_amounts` CHECK (
    `subtotal` >= 0 AND `shipping_fee` >= 0 AND `discount_amount` >= 0 AND `total_amount` >= 0
  )
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ----------------------------------------------------------------------------
-- 11. order_items
-- Immutable line-item snapshot at purchase time. SET NULL preserves history
-- even if a product or variant is later discontinued/deleted.
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `order_items` (
  `id`           BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `order_id`     BIGINT UNSIGNED NOT NULL,
  `product_id`   BIGINT UNSIGNED NULL,
  `variant_id`   BIGINT UNSIGNED NULL,
  `sku_snapshot` VARCHAR(64)     NOT NULL,
  `product_name` VARCHAR(150)    NOT NULL,
  `size`         VARCHAR(30)     NOT NULL,
  `colour`       VARCHAR(40)     NOT NULL,
  `unit_price`   DECIMAL(10, 2)  NOT NULL,
  `quantity`     INT UNSIGNED    NOT NULL,
  `line_total`   DECIMAL(10, 2)  NOT NULL,
  `created_at`   TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_order_items_order` (`order_id`),
  KEY `idx_order_items_product` (`product_id`),
  KEY `idx_order_items_variant` (`variant_id`),
  CONSTRAINT `fk_order_items_order`
    FOREIGN KEY (`order_id`) REFERENCES `orders` (`id`)
    ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT `fk_order_items_product`
    FOREIGN KEY (`product_id`) REFERENCES `products` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `fk_order_items_variant`
    FOREIGN KEY (`variant_id`) REFERENCES `product_variants` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `chk_order_items_qty` CHECK (`quantity` > 0),
  CONSTRAINT `chk_order_items_prices` CHECK (`unit_price` >= 0 AND `line_total` >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ----------------------------------------------------------------------------
-- 12. payments
-- Payment attempts & gateway references (NEVER store raw card numbers or CVVs).
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `payments` (
  `id`              BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `order_id`        BIGINT UNSIGNED NOT NULL,
  `provider`        VARCHAR(50)     NOT NULL DEFAULT 'manual',
  `method`          ENUM('card', 'upi', 'netbanking', 'wallet', 'cod') NOT NULL DEFAULT 'cod',
  `transaction_ref` VARCHAR(128)    NULL,
  `amount`          DECIMAL(10, 2)  NOT NULL,
  `currency_code`   CHAR(3)         NOT NULL DEFAULT 'USD',
  `status`          ENUM('pending', 'authorized', 'paid', 'failed', 'refunded')
                    NOT NULL DEFAULT 'pending',
  `card_last4`      CHAR(4)         NULL,
  `card_brand`      VARCHAR(24)     NULL,
  `paid_at`         TIMESTAMP       NULL,
  `created_at`      TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`      TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_payments_tx_ref` (`transaction_ref`),
  KEY `idx_payments_order_status` (`order_id`, `status`),
  CONSTRAINT `fk_payments_order`
    FOREIGN KEY (`order_id`) REFERENCES `orders` (`id`)
    ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `chk_payments_amount` CHECK (`amount` >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- ----------------------------------------------------------------------------
-- 13. reviews
-- Customer ratings & reviews (one review per user per product).
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS `reviews` (
  `id`                   BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `product_id`           BIGINT UNSIGNED NOT NULL,
  `user_id`              BIGINT UNSIGNED NOT NULL,
  `order_item_id`        BIGINT UNSIGNED NULL,
  `rating`               TINYINT UNSIGNED NOT NULL,
  `title`                VARCHAR(120)    NULL,
  `comment`              TEXT            NULL,
  `is_verified_purchase` BOOLEAN         NOT NULL DEFAULT FALSE,
  `created_at`           TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`           TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_reviews_product_user` (`product_id`, `user_id`),
  KEY `idx_reviews_product_rating` (`product_id`, `rating`),
  KEY `idx_reviews_user` (`user_id`),
  CONSTRAINT `fk_reviews_product`
    FOREIGN KEY (`product_id`) REFERENCES `products` (`id`)
    ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT `fk_reviews_user`
    FOREIGN KEY (`user_id`) REFERENCES `users` (`id`)
    ON DELETE CASCADE ON UPDATE CASCADE,
  CONSTRAINT `fk_reviews_order_item`
    FOREIGN KEY (`order_item_id`) REFERENCES `order_items` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `chk_reviews_rating` CHECK (`rating` BETWEEN 1 AND 5)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
