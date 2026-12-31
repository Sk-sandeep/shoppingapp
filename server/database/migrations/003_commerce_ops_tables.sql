-- ============================================================================
-- Migration 003: Commerce operations tables
-- Adds: inventory_transactions, shipments, returns, refunds, coupons, coupon_usage
-- Safe, additive, idempotent. Preserves all existing tables and records.
-- Existing table `carts` serves as the shopping cart table (not duplicated).
-- ============================================================================

CREATE TABLE IF NOT EXISTS `inventory_transactions` (
  `id`             BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `variant_id`     BIGINT UNSIGNED NULL,
  `product_id`     BIGINT UNSIGNED NULL,
  `order_id`       BIGINT UNSIGNED NULL,
  `actor_user_id`  BIGINT UNSIGNED NULL,
  `sku_snapshot`   VARCHAR(64)     NOT NULL,
  `change_type`    ENUM('initial', 'restock', 'sale', 'cancel_restore', 'return_restore', 'adjustment', 'damage')
                   NOT NULL,
  `qty_delta`      INT             NOT NULL,
  `qty_before`     INT UNSIGNED    NOT NULL,
  `qty_after`      INT UNSIGNED    NOT NULL,
  `reason`         VARCHAR(255)    NULL,
  `reference_code` VARCHAR(64)     NULL,
  `created_at`     TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`     TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_inv_tx_variant_created` (`variant_id`, `created_at` DESC),
  KEY `idx_inv_tx_product_created` (`product_id`, `created_at` DESC),
  KEY `idx_inv_tx_order` (`order_id`),
  KEY `idx_inv_tx_type_created` (`change_type`, `created_at` DESC),
  KEY `idx_inv_tx_actor` (`actor_user_id`),
  CONSTRAINT `fk_inv_tx_variant`
    FOREIGN KEY (`variant_id`) REFERENCES `product_variants` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `fk_inv_tx_product`
    FOREIGN KEY (`product_id`) REFERENCES `products` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `fk_inv_tx_order`
    FOREIGN KEY (`order_id`) REFERENCES `orders` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `fk_inv_tx_actor`
    FOREIGN KEY (`actor_user_id`) REFERENCES `users` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `coupons` (
  `id`                   BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `code`                 VARCHAR(40)     NOT NULL,
  `name`                 VARCHAR(120)    NOT NULL,
  `description`          TEXT            NULL,
  `discount_type`        ENUM('percent', 'fixed') NOT NULL,
  `discount_value`       DECIMAL(10, 2)  NOT NULL,
  `min_order_amount`     DECIMAL(10, 2)  NOT NULL DEFAULT 0.00,
  `max_discount_amount`  DECIMAL(10, 2)  NULL,
  `usage_limit_total`    INT UNSIGNED    NULL,
  `usage_limit_per_user` INT UNSIGNED    NOT NULL DEFAULT 1,
  `used_count`           INT UNSIGNED    NOT NULL DEFAULT 0,
  `starts_at`            TIMESTAMP       NULL,
  `expires_at`           TIMESTAMP       NULL,
  `is_active`            BOOLEAN         NOT NULL DEFAULT TRUE,
  `created_by`           BIGINT UNSIGNED NULL,
  `created_at`           TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`           TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_coupons_code` (`code`),
  KEY `idx_coupons_active_window` (`is_active`, `starts_at`, `expires_at`),
  KEY `idx_coupons_created_by` (`created_by`),
  CONSTRAINT `fk_coupons_created_by`
    FOREIGN KEY (`created_by`) REFERENCES `users` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `chk_coupons_discount_value` CHECK (`discount_value` > 0),
  CONSTRAINT `chk_coupons_min_order` CHECK (`min_order_amount` >= 0),
  CONSTRAINT `chk_coupons_max_discount` CHECK (`max_discount_amount` IS NULL OR `max_discount_amount` >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `coupon_usage` (
  `id`               BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `coupon_id`        BIGINT UNSIGNED NOT NULL,
  `user_id`          BIGINT UNSIGNED NULL,
  `order_id`         BIGINT UNSIGNED NOT NULL,
  `discount_applied` DECIMAL(10, 2)  NOT NULL,
  `used_at`          TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `created_at`       TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`       TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_coupon_usage_coupon_order` (`coupon_id`, `order_id`),
  KEY `idx_coupon_usage_user` (`user_id`, `coupon_id`),
  KEY `idx_coupon_usage_order` (`order_id`),
  CONSTRAINT `fk_coupon_usage_coupon`
    FOREIGN KEY (`coupon_id`) REFERENCES `coupons` (`id`)
    ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `fk_coupon_usage_user`
    FOREIGN KEY (`user_id`) REFERENCES `users` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `fk_coupon_usage_order`
    FOREIGN KEY (`order_id`) REFERENCES `orders` (`id`)
    ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `chk_coupon_usage_discount` CHECK (`discount_applied` >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `shipments` (
  `id`                    BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `order_id`              BIGINT UNSIGNED NOT NULL,
  `carrier`               VARCHAR(80)     NOT NULL,
  `tracking_number`       VARCHAR(120)    NULL,
  `tracking_url`          VARCHAR(500)    NULL,
  `status`                ENUM('pending', 'label_created', 'in_transit', 'out_for_delivery', 'delivered', 'failed', 'returned')
                          NOT NULL DEFAULT 'pending',
  `shipping_cost`         DECIMAL(10, 2)  NOT NULL DEFAULT 0.00,
  `shipped_at`            TIMESTAMP       NULL,
  `estimated_delivery_at` TIMESTAMP       NULL,
  `delivered_at`          TIMESTAMP       NULL,
  `notes`                 TEXT            NULL,
  `created_at`            TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`            TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_shipments_tracking_number` (`tracking_number`),
  KEY `idx_shipments_order_status` (`order_id`, `status`),
  KEY `idx_shipments_status_created` (`status`, `created_at` DESC),
  CONSTRAINT `fk_shipments_order`
    FOREIGN KEY (`order_id`) REFERENCES `orders` (`id`)
    ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `chk_shipments_cost` CHECK (`shipping_cost` >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `returns` (
  `id`               BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `return_number`    VARCHAR(32)     NOT NULL,
  `order_id`         BIGINT UNSIGNED NOT NULL,
  `order_item_id`    BIGINT UNSIGNED NULL,
  `user_id`          BIGINT UNSIGNED NULL,
  `quantity`         INT UNSIGNED    NOT NULL DEFAULT 1,
  `reason`           VARCHAR(160)    NOT NULL,
  `customer_notes`   TEXT            NULL,
  `admin_notes`      TEXT            NULL,
  `status`           ENUM('requested', 'approved', 'rejected', 'received', 'refunded', 'closed')
                     NOT NULL DEFAULT 'requested',
  `requested_amount` DECIMAL(10, 2)  NOT NULL DEFAULT 0.00,
  `restock_items`    BOOLEAN         NOT NULL DEFAULT TRUE,
  `processed_by`     BIGINT UNSIGNED NULL,
  `processed_at`     TIMESTAMP       NULL,
  `created_at`       TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`       TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_returns_number` (`return_number`),
  KEY `idx_returns_order_status` (`order_id`, `status`),
  KEY `idx_returns_user` (`user_id`),
  KEY `idx_returns_order_item` (`order_item_id`),
  KEY `idx_returns_processed_by` (`processed_by`),
  CONSTRAINT `fk_returns_order`
    FOREIGN KEY (`order_id`) REFERENCES `orders` (`id`)
    ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `fk_returns_order_item`
    FOREIGN KEY (`order_item_id`) REFERENCES `order_items` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `fk_returns_user`
    FOREIGN KEY (`user_id`) REFERENCES `users` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `fk_returns_processed_by`
    FOREIGN KEY (`processed_by`) REFERENCES `users` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `chk_returns_qty` CHECK (`quantity` > 0),
  CONSTRAINT `chk_returns_amount` CHECK (`requested_amount` >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `refunds` (
  `id`            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `refund_number` VARCHAR(32)     NOT NULL,
  `order_id`      BIGINT UNSIGNED NOT NULL,
  `payment_id`    BIGINT UNSIGNED NULL,
  `return_id`     BIGINT UNSIGNED NULL,
  `amount`        DECIMAL(10, 2)  NOT NULL,
  `currency_code` CHAR(3)         NOT NULL DEFAULT 'USD',
  `method`        ENUM('original_method', 'bank_transfer', 'store_credit', 'cod_cash', 'manual')
                  NOT NULL DEFAULT 'manual',
  `status`        ENUM('pending', 'processed', 'failed', 'cancelled')
                  NOT NULL DEFAULT 'pending',
  `provider_ref`  VARCHAR(128)    NULL,
  `reason`        VARCHAR(255)    NULL,
  `processed_by`  BIGINT UNSIGNED NULL,
  `processed_at`  TIMESTAMP       NULL,
  `created_at`    TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`    TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_refunds_number` (`refund_number`),
  UNIQUE KEY `uq_refunds_provider_ref` (`provider_ref`),
  KEY `idx_refunds_order_status` (`order_id`, `status`),
  KEY `idx_refunds_payment` (`payment_id`),
  KEY `idx_refunds_return` (`return_id`),
  KEY `idx_refunds_processed_by` (`processed_by`),
  CONSTRAINT `fk_refunds_order`
    FOREIGN KEY (`order_id`) REFERENCES `orders` (`id`)
    ON DELETE RESTRICT ON UPDATE CASCADE,
  CONSTRAINT `fk_refunds_payment`
    FOREIGN KEY (`payment_id`) REFERENCES `payments` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `fk_refunds_return`
    FOREIGN KEY (`return_id`) REFERENCES `returns` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `fk_refunds_processed_by`
    FOREIGN KEY (`processed_by`) REFERENCES `users` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE,
  CONSTRAINT `chk_refunds_amount` CHECK (`amount` > 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
