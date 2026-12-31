-- ============================================================================
-- Migration 004: CMS, settings, notifications, and audit logging tables
-- Adds: notifications, banners, store_settings, activity_logs
-- Safe, additive, idempotent. Preserves all existing tables and records.
-- ============================================================================

CREATE TABLE IF NOT EXISTS `notifications` (
  `id`                BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `recipient_user_id` BIGINT UNSIGNED NULL,
  `audience`          ENUM('admin', 'customer') NOT NULL DEFAULT 'admin',
  `category`          VARCHAR(40)     NOT NULL DEFAULT 'system',
  `severity`          ENUM('info', 'success', 'warning', 'error') NOT NULL DEFAULT 'info',
  `title`             VARCHAR(160)    NOT NULL,
  `message`           TEXT            NOT NULL,
  `link_route`        VARCHAR(120)    NULL,
  `entity_type`       VARCHAR(50)     NULL,
  `entity_id`         VARCHAR(64)     NULL,
  `is_read`           BOOLEAN         NOT NULL DEFAULT FALSE,
  `read_at`           TIMESTAMP       NULL,
  `created_at`        TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`        TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_notifications_recipient_read` (`recipient_user_id`, `is_read`, `created_at` DESC),
  KEY `idx_notifications_audience_read` (`audience`, `is_read`, `created_at` DESC),
  KEY `idx_notifications_entity` (`entity_type`, `entity_id`),
  CONSTRAINT `fk_notifications_recipient`
    FOREIGN KEY (`recipient_user_id`) REFERENCES `users` (`id`)
    ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `banners` (
  `id`                   BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `slug`                 VARCHAR(80)     NOT NULL,
  `placement`            VARCHAR(40)     NOT NULL DEFAULT 'home_hero',
  `title`                VARCHAR(120)    NOT NULL,
  `subtitle`             VARCHAR(200)    NULL,
  `button_text`          VARCHAR(60)     NULL,
  `image_url`            VARCHAR(500)    NULL,
  `background_color`     CHAR(7)         NOT NULL DEFAULT '#F2380F',
  `text_color`           CHAR(7)         NOT NULL DEFAULT '#FFFFFF',
  `target_category_id`   BIGINT UNSIGNED NULL,
  `target_category_slug` VARCHAR(64)     NULL,
  `sort_order`           INT             NOT NULL DEFAULT 0,
  `is_active`            BOOLEAN         NOT NULL DEFAULT TRUE,
  `starts_at`            TIMESTAMP       NULL,
  `ends_at`              TIMESTAMP       NULL,
  `created_at`           TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`           TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_banners_slug` (`slug`),
  KEY `idx_banners_placement_active` (`placement`, `is_active`, `sort_order`),
  KEY `idx_banners_target_category` (`target_category_id`),
  CONSTRAINT `fk_banners_category`
    FOREIGN KEY (`target_category_id`) REFERENCES `categories` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `store_settings` (
  `id`            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `setting_key`   VARCHAR(100)    NOT NULL,
  `setting_group` VARCHAR(50)     NOT NULL DEFAULT 'general',
  `value_json`    JSON            NOT NULL,
  `description`   VARCHAR(255)    NULL,
  `version`       INT UNSIGNED    NOT NULL DEFAULT 1,
  `updated_by`    BIGINT UNSIGNED NULL,
  `created_at`    TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`    TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_store_settings_key` (`setting_key`),
  KEY `idx_store_settings_group` (`setting_group`),
  KEY `idx_store_settings_updated_by` (`updated_by`),
  CONSTRAINT `fk_store_settings_updated_by`
    FOREIGN KEY (`updated_by`) REFERENCES `users` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS `activity_logs` (
  `id`            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `actor_user_id` BIGINT UNSIGNED NULL,
  `actor_email`   VARCHAR(191)    NULL,
  `action`        VARCHAR(80)     NOT NULL,
  `entity_type`   VARCHAR(60)     NOT NULL,
  `entity_id`     VARCHAR(64)     NULL,
  `summary`       VARCHAR(255)    NOT NULL,
  `metadata_json` JSON            NULL,
  `ip_address`    VARCHAR(64)     NULL,
  `user_agent`    VARCHAR(255)    NULL,
  `created_at`    TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `updated_at`    TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  KEY `idx_activity_logs_actor_created` (`actor_user_id`, `created_at` DESC),
  KEY `idx_activity_logs_entity_created` (`entity_type`, `entity_id`, `created_at` DESC),
  KEY `idx_activity_logs_action_created` (`action`, `created_at` DESC),
  CONSTRAINT `fk_activity_logs_actor`
    FOREIGN KEY (`actor_user_id`) REFERENCES `users` (`id`)
    ON DELETE SET NULL ON UPDATE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
