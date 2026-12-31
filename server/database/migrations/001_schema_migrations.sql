-- ============================================================================
-- Migration 001: Schema migration tracking table
-- Safe, additive, idempotent. Never drops tables or deletes data.
-- ============================================================================

CREATE TABLE IF NOT EXISTS `schema_migrations` (
  `id`         BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `version`    VARCHAR(32)     NOT NULL,
  `name`       VARCHAR(160)    NOT NULL,
  `checksum`   CHAR(64)        NOT NULL,
  `applied_at` TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (`id`),
  UNIQUE KEY `uq_schema_migrations_version` (`version`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
