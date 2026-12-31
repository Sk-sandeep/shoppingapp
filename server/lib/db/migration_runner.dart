import 'dart:convert';
import 'dart:io';

import 'package:pointycastle/digests/sha256.dart';

import '../utils/json_response.dart';
import 'database_service.dart';

/// Result summary for a single migration run.
class MigrationSummary {
  const MigrationSummary({
    required this.applied,
    required this.skipped,
    required this.notes,
  });

  final List<String> applied;
  final List<String> skipped;
  final List<String> notes;

  Map<String, dynamic> toJson() => {
        'applied': applied,
        'skipped': skipped,
        'notes': notes,
      };
}

/// Reusable, idempotent, non-destructive MySQL migration & JSON-data migrator.
///
/// Guarantees:
///   - Never drops tables or deletes existing rows.
///   - Tracks applied migration versions & SHA-256 checksums in `schema_migrations`.
///   - Checks `information_schema` before any additive `ALTER TABLE`.
class MigrationRunner {
  MigrationRunner({
    required this.db,
    required this.migrationsDir,
    required this.dbName,
  });

  final DatabaseService db;
  final Directory migrationsDir;
  final String dbName;

  /// Returns all applied rows from `schema_migrations` (empty if table missing).
  Future<List<Map<String, dynamic>>> listAppliedMigrations() async {
    if (!await _tableExists('schema_migrations')) {
      return const <Map<String, dynamic>>[];
    }
    final res = await db.execute(
      '''
      SELECT version, name, checksum, applied_at
      FROM schema_migrations
      ORDER BY version ASC
      ''',
    );
    return res.rows.map((row) {
      final m = row.assoc();
      return {
        'version': m['version']?.toString() ?? '',
        'name': m['name']?.toString() ?? '',
        'checksum': m['checksum']?.toString() ?? '',
        'appliedAt': m['applied_at']?.toString(),
      };
    }).toList();
  }

  /// Lists `.sql` files in `migrationsDir` sorted by filename.
  List<File> discoverMigrationFiles() {
    if (!migrationsDir.existsSync()) return const <File>[];
    final files = migrationsDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.sql'))
        .toList();
    files.sort((a, b) => _basename(a.path).compareTo(_basename(b.path)));
    return files;
  }

  /// Applies all pending `.sql` migrations plus guarded additive column migration `005`.
  Future<MigrationSummary> applyPending({bool dryRun = false}) async {
    final applied = <String>[];
    final skipped = <String>[];
    final notes = <String>[];

    final existingMap = <String, String>{};
    for (final row in await listAppliedMigrations()) {
      existingMap[row['version'].toString()] = row['checksum'].toString();
    }

    for (final file in discoverMigrationFiles()) {
      final fileName = _basename(file.path);
      final match = RegExp(r'^(\d{3})_(.+)\.sql$').firstMatch(fileName);
      if (match == null) {
        notes.add('Ignored non-versioned file: $fileName');
        continue;
      }
      final version = match.group(1)!;
      final name = match.group(2)!;
      final sql = await file.readAsString();
      final checksum = _sha256Hex(sql);

      if (existingMap.containsKey(version)) {
        if (existingMap[version] != checksum) {
          notes.add(
            'WARNING: Migration $version ($name) checksum differs from applied record.',
          );
        }
        skipped.add('$version:$name');
        continue;
      }

      if (dryRun) {
        applied.add('$version:$name (dry-run)');
        continue;
      }

      final statements = splitSqlStatements(sql);
      for (final stmt in statements) {
        await db.execute(stmt);
      }
      await db.execute(
        '''
        INSERT INTO schema_migrations (version, name, checksum)
        VALUES (:version, :name, :checksum)
        ON DUPLICATE KEY UPDATE version = version
        ''',
        {
          'version': version,
          'name': name,
          'checksum': checksum,
        },
      );
      applied.add('$version:$name');
    }

    // Version 005: idempotent additive column/FK/index extensions on existing tables.
    const extVersion = '005';
    const extName = 'existing_table_extensions';
    final extChecksum = _sha256Hex('hollin-existing-table-extensions-v1');
    if (existingMap.containsKey(extVersion)) {
      skipped.add('$extVersion:$extName');
    } else if (dryRun) {
      applied.add('$extVersion:$extName (dry-run)');
    } else {
      final extNotes = await _applyExistingTableExtensions();
      notes.addAll(extNotes);
      await db.execute(
        '''
        INSERT INTO schema_migrations (version, name, checksum)
        VALUES (:version, :name, :checksum)
        ON DUPLICATE KEY UPDATE version = version
        ''',
        {
          'version': extVersion,
          'name': extName,
          'checksum': extChecksum,
        },
      );
      applied.add('$extVersion:$extName');
    }

    // Version 006: product management columns (brand, sku, compare_at_price, attributes_json, is_archived).
    const prodExtVersion = '006';
    const prodExtName = 'product_catalog_attributes';
    final prodExtChecksum = _sha256Hex('hollin-product-catalog-attributes-v1');
    if (existingMap.containsKey(prodExtVersion)) {
      skipped.add('$prodExtVersion:$prodExtName');
    } else if (dryRun) {
      applied.add('$prodExtVersion:$prodExtName (dry-run)');
    } else {
      final pNotes = await _applyProductCatalogAttributes();
      notes.addAll(pNotes);
      await db.execute(
        '''
        INSERT INTO schema_migrations (version, name, checksum)
        VALUES (:version, :name, :checksum)
        ON DUPLICATE KEY UPDATE version = version
        ''',
        {
          'version': prodExtVersion,
          'name': prodExtName,
          'checksum': prodExtChecksum,
        },
      );
      applied.add('$prodExtVersion:$prodExtName');
    }

    // Version 007: category hierarchy/archive + variant reserved_stock/low_stock_threshold.
    const catInvVersion = '007';
    const catInvName = 'category_inventory_extensions';
    final catInvChecksum = _sha256Hex('hollin-category-inventory-extensions-v1');
    if (existingMap.containsKey(catInvVersion)) {
      skipped.add('$catInvVersion:$catInvName');
    } else if (dryRun) {
      applied.add('$catInvVersion:$catInvName (dry-run)');
    } else {
      final cNotes = await _applyCategoryInventoryExtensions();
      notes.addAll(cNotes);
      await db.execute(
        '''
        INSERT INTO schema_migrations (version, name, checksum)
        VALUES (:version, :name, :checksum)
        ON DUPLICATE KEY UPDATE version = version
        ''',
        {
          'version': catInvVersion,
          'name': catInvName,
          'checksum': catInvChecksum,
        },
      );
      applied.add('$catInvVersion:$catInvName');
    }

    // Version 008: order processing statuses, admin_notes, and order_status_history.
    const ordShipVersion = '008';
    const ordShipName = 'order_shipping_extensions';
    final ordShipChecksum = _sha256Hex('hollin-order-shipping-extensions-v1');
    if (existingMap.containsKey(ordShipVersion)) {
      skipped.add('$ordShipVersion:$ordShipName');
    } else if (dryRun) {
      applied.add('$ordShipVersion:$ordShipName (dry-run)');
    } else {
      final oNotes = await _applyOrderShippingExtensions();
      notes.addAll(oNotes);
      await db.execute(
        '''
        INSERT INTO schema_migrations (version, name, checksum)
        VALUES (:version, :name, :checksum)
        ON DUPLICATE KEY UPDATE version = version
        ''',
        {
          'version': ordShipVersion,
          'name': ordShipName,
          'checksum': ordShipChecksum,
        },
      );
      applied.add('$ordShipVersion:$ordShipName');
    }

    // Version 009: customer management fields (users.last_login_at, users.admin_notes).
    const custVersion = '009';
    const custName = 'customer_management_columns';
    final custChecksum = _sha256Hex('hollin-customer-management-columns-v1');
    if (existingMap.containsKey(custVersion)) {
      skipped.add('$custVersion:$custName');
    } else if (dryRun) {
      applied.add('$custVersion:$custName (dry-run)');
    } else {
      final cNotes = await _applyCustomerManagementColumns();
      notes.addAll(cNotes);
      await db.execute(
        '''
        INSERT INTO schema_migrations (version, name, checksum)
        VALUES (:version, :name, :checksum)
        ON DUPLICATE KEY UPDATE version = version
        ''',
        {
          'version': custVersion,
          'name': custName,
          'checksum': custChecksum,
        },
      );
      applied.add('$custVersion:$custName');
    }

    // Version 010: partially_refunded payment status + return inspection columns.
    const prrVersion = '010';
    const prrName = 'payments_returns_refunds_extensions';
    final prrChecksum = _sha256Hex('hollin-payments-returns-refunds-v1');
    if (existingMap.containsKey(prrVersion)) {
      skipped.add('$prrVersion:$prrName');
    } else if (dryRun) {
      applied.add('$prrVersion:$prrName (dry-run)');
    } else {
      final pNotes = await _applyPrrExtensions();
      notes.addAll(pNotes);
      await db.execute(
        '''
        INSERT INTO schema_migrations (version, name, checksum)
        VALUES (:version, :name, :checksum)
        ON DUPLICATE KEY UPDATE version = version
        ''',
        {
          'version': prrVersion,
          'name': prrName,
          'checksum': prrChecksum,
        },
      );
      applied.add('$prrVersion:$prrName');
    }

    // Version 011: marketing extensions (coupons, banners, reviews).
    const mktVersion = '011';
    const mktName = 'marketing_management_extensions';
    final mktChecksum = _sha256Hex('hollin-marketing-management-v1');
    if (existingMap.containsKey(mktVersion)) {
      skipped.add('$mktVersion:$mktName');
    } else if (dryRun) {
      applied.add('$mktVersion:$mktName (dry-run)');
    } else {
      final mNotes = await _applyMarketingExtensions();
      notes.addAll(mNotes);
      await db.execute(
        '''
        INSERT INTO schema_migrations (version, name, checksum)
        VALUES (:version, :name, :checksum)
        ON DUPLICATE KEY UPDATE version = version
        ''',
        {
          'version': mktVersion,
          'name': mktName,
          'checksum': mktChecksum,
        },
      );
      applied.add('$mktVersion:$mktName');
    }

    // Version 012: analytics & notifications extensions (dedupe_key + cost_price).
    const anVersion = '012';
    const anName = 'analytics_notifications_extensions';
    final anChecksum = _sha256Hex('hollin-analytics-notifications-v1');
    if (existingMap.containsKey(anVersion)) {
      skipped.add('$anVersion:$anName');
    } else if (dryRun) {
      applied.add('$anVersion:$anName (dry-run)');
    } else {
      final aNotes = await _applyAnalyticsNotificationsExtensions();
      notes.addAll(aNotes);
      await db.execute(
        '''
        INSERT INTO schema_migrations (version, name, checksum)
        VALUES (:version, :name, :checksum)
        ON DUPLICATE KEY UPDATE version = version
        ''',
        {
          'version': anVersion,
          'name': anName,
          'checksum': anChecksum,
        },
      );
      applied.add('$anVersion:$anName');
    }

    // Version 013: analytics & operational query performance indexes.
    const idxVersion = '013';
    const idxName = 'analytics_performance_indexes';
    final idxChecksum = _sha256Hex('hollin-analytics-performance-indexes-v1');
    if (existingMap.containsKey(idxVersion)) {
      skipped.add('$idxVersion:$idxName');
    } else if (dryRun) {
      applied.add('$idxVersion:$idxName (dry-run)');
    } else {
      final iNotes = await _applyAnalyticsPerformanceIndexes();
      notes.addAll(iNotes);
      await db.execute(
        '''
        INSERT INTO schema_migrations (version, name, checksum)
        VALUES (:version, :name, :checksum)
        ON DUPLICATE KEY UPDATE version = version
        ''',
        {
          'version': idxVersion,
          'name': idxName,
          'checksum': idxChecksum,
        },
      );
      applied.add('$idxVersion:$idxName');
    }

    return MigrationSummary(applied: applied, skipped: skipped, notes: notes);
  }

  Future<List<String>> _applyAnalyticsPerformanceIndexes() async {
    final notes = <String>[];
    const indexes = <(String table, String indexName, String columnsSql)>[
      ('orders', 'idx_orders_created_at', '(`created_at`)'),
      ('payments', 'idx_payments_created_at', '(`created_at`)'),
      ('payments', 'idx_payments_status_created_at', '(`status`, `created_at`)'),
      ('refunds', 'idx_refunds_status_created_at', '(`status`, `created_at`)'),
      ('returns', 'idx_returns_status_created_at', '(`status`, `created_at`)'),
      ('activity_logs', 'idx_activity_logs_created_at', '(`created_at`)'),
      ('users', 'idx_users_role_created_at', '(`role`, `created_at`)'),
      ('reviews', 'idx_reviews_is_flagged', '(`is_flagged`)'),
      ('coupon_usage', 'idx_coupon_usage_created_at', '(`created_at`)'),
      ('shipments', 'idx_shipments_updated_at', '(`updated_at`)'),
    ];

    for (final (table, indexName, columnsSql) in indexes) {
      if (!await _indexExists(table, indexName)) {
        await db.execute(
          'ALTER TABLE `$table` ADD KEY `$indexName` $columnsSql',
        );
        notes.add('Added index $table.$indexName');
      }
    }

    return notes;
  }

  Future<List<String>> _applyAnalyticsNotificationsExtensions() async {
    final notes = <String>[];

    if (!await _columnExists('notifications', 'dedupe_key')) {
      await db.execute(
        'ALTER TABLE `notifications` ADD COLUMN `dedupe_key` VARCHAR(120) NULL AFTER `entity_id`',
      );
      notes.add('Added column notifications.dedupe_key');
    }
    if (!await _indexExists('notifications', 'uq_notifications_dedupe_key')) {
      await db.execute(
        'ALTER TABLE `notifications` ADD UNIQUE KEY `uq_notifications_dedupe_key` (`dedupe_key`)',
      );
      notes.add('Added unique index notifications.uq_notifications_dedupe_key');
    }
    if (!await _columnExists('products', 'cost_price')) {
      await db.execute(
        'ALTER TABLE `products` ADD COLUMN `cost_price` DECIMAL(10,2) NULL AFTER `compare_at_price`',
      );
      notes.add('Added column products.cost_price');
    }
    if (!await _columnExists('product_variants', 'cost_price')) {
      await db.execute(
        'ALTER TABLE `product_variants` ADD COLUMN `cost_price` DECIMAL(10,2) NULL AFTER `price_override`',
      );
      notes.add('Added column product_variants.cost_price');
    }

    return notes;
  }

  Future<List<String>> _applyMarketingExtensions() async {
    final notes = <String>[];

    // 1. Expand coupons for free_shipping, product/category scoping, first_order_only, allow_stacking.
    await db.execute(
      '''
      ALTER TABLE `coupons`
      MODIFY COLUMN `discount_type`
      ENUM('percent', 'fixed', 'free_shipping') NOT NULL
      ''',
    );
    notes.add('Expanded coupons.discount_type ENUM with free_shipping');

    if (!await _columnExists('coupons', 'product_id')) {
      await db.execute(
        'ALTER TABLE `coupons` ADD COLUMN `product_id` BIGINT UNSIGNED NULL AFTER `used_count`',
      );
      notes.add('Added column coupons.product_id');
    }
    if (!await _foreignKeyExists('coupons', 'fk_coupons_product')) {
      await db.execute(
        '''
        ALTER TABLE `coupons`
        ADD CONSTRAINT `fk_coupons_product`
          FOREIGN KEY (`product_id`) REFERENCES `products` (`id`)
          ON DELETE SET NULL ON UPDATE CASCADE
        ''',
      );
      notes.add('Added FK coupons.fk_coupons_product');
    }
    if (!await _columnExists('coupons', 'category_id')) {
      await db.execute(
        'ALTER TABLE `coupons` ADD COLUMN `category_id` BIGINT UNSIGNED NULL AFTER `product_id`',
      );
      notes.add('Added column coupons.category_id');
    }
    if (!await _foreignKeyExists('coupons', 'fk_coupons_category')) {
      await db.execute(
        '''
        ALTER TABLE `coupons`
        ADD CONSTRAINT `fk_coupons_category`
          FOREIGN KEY (`category_id`) REFERENCES `categories` (`id`)
          ON DELETE SET NULL ON UPDATE CASCADE
        ''',
      );
      notes.add('Added FK coupons.fk_coupons_category');
    }
    if (!await _columnExists('coupons', 'first_order_only')) {
      await db.execute(
        'ALTER TABLE `coupons` ADD COLUMN `first_order_only` BOOLEAN NOT NULL DEFAULT FALSE AFTER `category_id`',
      );
      notes.add('Added column coupons.first_order_only');
    }
    if (!await _columnExists('coupons', 'allow_stacking')) {
      await db.execute(
        'ALTER TABLE `coupons` ADD COLUMN `allow_stacking` BOOLEAN NOT NULL DEFAULT FALSE AFTER `first_order_only`',
      );
      notes.add('Added column coupons.allow_stacking');
    }

    // 2. Extend banners for slider/flash_sale/seasonal types & product deep links.
    if (!await _columnExists('banners', 'banner_type')) {
      await db.execute(
        "ALTER TABLE `banners` ADD COLUMN `banner_type` ENUM('banner', 'slider', 'flash_sale', 'seasonal') NOT NULL DEFAULT 'banner' AFTER `placement`",
      );
      notes.add('Added column banners.banner_type');
    }
    if (!await _columnExists('banners', 'discount_label')) {
      await db.execute(
        'ALTER TABLE `banners` ADD COLUMN `discount_label` VARCHAR(60) NULL AFTER `button_text`',
      );
      notes.add('Added column banners.discount_label');
    }
    if (!await _columnExists('banners', 'target_product_slug')) {
      await db.execute(
        'ALTER TABLE `banners` ADD COLUMN `target_product_slug` VARCHAR(100) NULL AFTER `target_category_slug`',
      );
      notes.add('Added column banners.target_product_slug');
    }

    // 3. Extend reviews for replies & flagging.
    if (!await _columnExists('reviews', 'admin_reply')) {
      await db.execute(
        'ALTER TABLE `reviews` ADD COLUMN `admin_reply` TEXT NULL AFTER `status`',
      );
      notes.add('Added column reviews.admin_reply');
    }
    if (!await _columnExists('reviews', 'admin_replied_at')) {
      await db.execute(
        'ALTER TABLE `reviews` ADD COLUMN `admin_replied_at` TIMESTAMP NULL AFTER `admin_reply`',
      );
      notes.add('Added column reviews.admin_replied_at');
    }
    if (!await _columnExists('reviews', 'is_flagged')) {
      await db.execute(
        'ALTER TABLE `reviews` ADD COLUMN `is_flagged` BOOLEAN NOT NULL DEFAULT FALSE AFTER `admin_replied_at`',
      );
      notes.add('Added column reviews.is_flagged');
    }
    if (!await _columnExists('reviews', 'flag_reason')) {
      await db.execute(
        'ALTER TABLE `reviews` ADD COLUMN `flag_reason` VARCHAR(255) NULL AFTER `is_flagged`',
      );
      notes.add('Added column reviews.flag_reason');
    }

    return notes;
  }

  Future<List<String>> _applyPrrExtensions() async {
    final notes = <String>[];
    await db.execute(
      '''
      ALTER TABLE `payments`
      MODIFY COLUMN `status`
      ENUM('pending', 'authorized', 'paid', 'failed', 'partially_refunded', 'refunded')
      NOT NULL DEFAULT 'pending'
      ''',
    );
    notes.add('Expanded payments.status ENUM with partially_refunded');

    if (!await _columnExists('returns', 'request_type')) {
      await db.execute(
        "ALTER TABLE `returns` ADD COLUMN `request_type` ENUM('return', 'exchange') NOT NULL DEFAULT 'return' AFTER `return_number`",
      );
      notes.add('Added column returns.request_type');
    }
    if (!await _columnExists('returns', 'evidence_url')) {
      await db.execute(
        'ALTER TABLE `returns` ADD COLUMN `evidence_url` VARCHAR(500) NULL AFTER `customer_notes`',
      );
      notes.add('Added column returns.evidence_url');
    }
    if (!await _columnExists('returns', 'rejection_reason')) {
      await db.execute(
        'ALTER TABLE `returns` ADD COLUMN `rejection_reason` VARCHAR(255) NULL AFTER `admin_notes`',
      );
      notes.add('Added column returns.rejection_reason');
    }
    if (!await _columnExists('returns', 'condition_status')) {
      await db.execute(
        "ALTER TABLE `returns` ADD COLUMN `condition_status` ENUM('pending', 'sellable', 'damaged', 'opened') NOT NULL DEFAULT 'pending' AFTER `restock_items`",
      );
      notes.add('Added column returns.condition_status');
    }
    if (!await _columnExists('returns', 'restocked_at')) {
      await db.execute(
        'ALTER TABLE `returns` ADD COLUMN `restocked_at` TIMESTAMP NULL AFTER `condition_status`',
      );
      notes.add('Added column returns.restocked_at');
    }
    return notes;
  }

  Future<List<String>> _applyCustomerManagementColumns() async {
    final notes = <String>[];
    if (!await _columnExists('users', 'last_login_at')) {
      await db.execute(
        'ALTER TABLE `users` ADD COLUMN `last_login_at` TIMESTAMP NULL AFTER `is_active`',
      );
      notes.add('Added column users.last_login_at');
    }
    if (!await _columnExists('users', 'admin_notes')) {
      await db.execute(
        'ALTER TABLE `users` ADD COLUMN `admin_notes` TEXT NULL AFTER `last_login_at`',
      );
      notes.add('Added column users.admin_notes');
    }
    return notes;
  }

  Future<List<String>> _applyOrderShippingExtensions() async {
    final notes = <String>[];

    // Expand orders.status ENUM non-destructively (preserves all existing values).
    await db.execute(
      '''
      ALTER TABLE `orders`
      MODIFY COLUMN `status`
      ENUM('pending', 'confirmed', 'processing', 'packed', 'shipped', 'out_for_delivery', 'delivered', 'cancelled', 'returned', 'refunded')
      NOT NULL DEFAULT 'pending'
      ''',
    );
    notes.add('Expanded orders.status ENUM with processing, out_for_delivery, returned');

    if (!await _columnExists('orders', 'admin_notes')) {
      await db.execute(
        'ALTER TABLE `orders` ADD COLUMN `admin_notes` TEXT NULL AFTER `notes`',
      );
      notes.add('Added column orders.admin_notes');
    }

    await db.execute(
      '''
      CREATE TABLE IF NOT EXISTS `order_status_history` (
        `id`            BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
        `order_id`      BIGINT UNSIGNED NOT NULL,
        `from_status`   VARCHAR(32)     NULL,
        `to_status`     VARCHAR(32)     NOT NULL,
        `note`          VARCHAR(255)    NULL,
        `actor_user_id` BIGINT UNSIGNED NULL,
        `created_at`    TIMESTAMP       NOT NULL DEFAULT CURRENT_TIMESTAMP,
        PRIMARY KEY (`id`),
        KEY `idx_order_status_history_order` (`order_id`, `created_at` ASC),
        CONSTRAINT `fk_osh_order`
          FOREIGN KEY (`order_id`) REFERENCES `orders` (`id`)
          ON DELETE CASCADE ON UPDATE CASCADE,
        CONSTRAINT `fk_osh_actor`
          FOREIGN KEY (`actor_user_id`) REFERENCES `users` (`id`)
          ON DELETE SET NULL ON UPDATE CASCADE
      ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
      ''',
    );
    notes.add('Ensured table order_status_history exists');

    // Backfill one initial history entry per existing order lacking history.
    final bf = await db.execute(
      '''
      INSERT INTO `order_status_history` (`order_id`, `from_status`, `to_status`, `note`, `created_at`)
      SELECT o.`id`, NULL, o.`status`, 'Order status recorded', o.`created_at`
      FROM `orders` o
      WHERE NOT EXISTS (
        SELECT 1 FROM `order_status_history` h WHERE h.`order_id` = o.`id`
      )
      ''',
    );
    if (bf.affectedRows.toInt() > 0) {
      notes.add('Backfilled ${bf.affectedRows.toInt()} order_status_history row(s)');
    }

    return notes;
  }

  Future<List<String>> _applyCategoryInventoryExtensions() async {
    final notes = <String>[];

    if (!await _columnExists('categories', 'parent_id')) {
      await db.execute(
        'ALTER TABLE `categories` ADD COLUMN `parent_id` BIGINT UNSIGNED NULL AFTER `id`',
      );
      notes.add('Added column categories.parent_id');
    }
    if (!await _indexExists('categories', 'idx_categories_parent')) {
      await db.execute(
        'ALTER TABLE `categories` ADD KEY `idx_categories_parent` (`parent_id`)',
      );
      notes.add('Added index categories.idx_categories_parent');
    }
    if (!await _foreignKeyExists('categories', 'fk_categories_parent')) {
      await db.execute(
        '''
        ALTER TABLE `categories`
        ADD CONSTRAINT `fk_categories_parent`
          FOREIGN KEY (`parent_id`) REFERENCES `categories` (`id`)
          ON DELETE RESTRICT ON UPDATE CASCADE
        ''',
      );
      notes.add('Added FK categories.fk_categories_parent');
    }
    if (!await _columnExists('categories', 'is_archived')) {
      await db.execute(
        'ALTER TABLE `categories` ADD COLUMN `is_archived` BOOLEAN NOT NULL DEFAULT FALSE AFTER `is_active`',
      );
      notes.add('Added column categories.is_archived');
    }
    if (!await _indexExists('categories', 'idx_categories_archived')) {
      await db.execute(
        'ALTER TABLE `categories` ADD KEY `idx_categories_archived` (`is_archived`, `is_active`, `sort_order`)',
      );
      notes.add('Added index categories.idx_categories_archived');
    }

    if (!await _columnExists('product_variants', 'reserved_stock')) {
      await db.execute(
        'ALTER TABLE `product_variants` ADD COLUMN `reserved_stock` INT UNSIGNED NOT NULL DEFAULT 0 AFTER `stock_qty`',
      );
      notes.add('Added column product_variants.reserved_stock');
    }
    if (!await _columnExists('product_variants', 'low_stock_threshold')) {
      await db.execute(
        'ALTER TABLE `product_variants` ADD COLUMN `low_stock_threshold` INT UNSIGNED NOT NULL DEFAULT 5 AFTER `reserved_stock`',
      );
      notes.add('Added column product_variants.low_stock_threshold');
    }

    return notes;
  }

  Future<List<String>> _applyProductCatalogAttributes() async {
    final notes = <String>[];

    if (!await _columnExists('products', 'brand')) {
      await db.execute(
        "ALTER TABLE `products` ADD COLUMN `brand` VARCHAR(100) NOT NULL DEFAULT 'Hollin' AFTER `name`",
      );
      notes.add('Added column products.brand');
    }
    if (!await _columnExists('products', 'sku')) {
      await db.execute(
        'ALTER TABLE `products` ADD COLUMN `sku` VARCHAR(64) NULL AFTER `slug`',
      );
      notes.add('Added column products.sku');
    }
    if (!await _indexExists('products', 'idx_products_sku')) {
      await db.execute(
        'ALTER TABLE `products` ADD KEY `idx_products_sku` (`sku`)',
      );
      notes.add('Added index products.idx_products_sku');
    }
    if (!await _columnExists('products', 'compare_at_price')) {
      await db.execute(
        'ALTER TABLE `products` ADD COLUMN `compare_at_price` DECIMAL(10, 2) NULL AFTER `base_price`',
      );
      notes.add('Added column products.compare_at_price');
    }
    if (!await _columnExists('products', 'attributes_json')) {
      await db.execute(
        'ALTER TABLE `products` ADD COLUMN `attributes_json` JSON NULL AFTER `material`',
      );
      notes.add('Added column products.attributes_json');
    }
    if (!await _columnExists('products', 'is_archived')) {
      await db.execute(
        'ALTER TABLE `products` ADD COLUMN `is_archived` BOOLEAN NOT NULL DEFAULT FALSE AFTER `is_active`',
      );
      notes.add('Added column products.is_archived');
    }
    if (!await _indexExists('products', 'idx_products_archived')) {
      await db.execute(
        'ALTER TABLE `products` ADD KEY `idx_products_archived` (`is_archived`, `is_active`)',
      );
      notes.add('Added index products.idx_products_archived');
    }

    return notes;
  }

  Future<List<String>> _applyExistingTableExtensions() async {
    final notes = <String>[];

    // 1. users.admin_role_id -> admin_roles.id
    if (!await _columnExists('users', 'admin_role_id')) {
      await db.execute(
        'ALTER TABLE `users` ADD COLUMN `admin_role_id` BIGINT UNSIGNED NULL AFTER `role`',
      );
      notes.add('Added column users.admin_role_id');
    }
    if (!await _indexExists('users', 'idx_users_admin_role')) {
      await db.execute(
        'ALTER TABLE `users` ADD KEY `idx_users_admin_role` (`admin_role_id`)',
      );
      notes.add('Added index users.idx_users_admin_role');
    }
    if (!await _foreignKeyExists('users', 'fk_users_admin_role')) {
      await db.execute(
        '''
        ALTER TABLE `users`
        ADD CONSTRAINT `fk_users_admin_role`
          FOREIGN KEY (`admin_role_id`) REFERENCES `admin_roles` (`id`)
          ON DELETE SET NULL ON UPDATE CASCADE
        ''',
      );
      notes.add('Added FK users.fk_users_admin_role');
    }

    // Backfill existing admin users to `super_admin` without altering customers.
    final backfill = await db.execute(
      '''
      UPDATE `users` u
      JOIN `admin_roles` r ON r.`slug` = 'super_admin'
      SET u.`admin_role_id` = r.`id`
      WHERE u.`role` = 'admin' AND u.`admin_role_id` IS NULL
      ''',
    );
    if (backfill.affectedRows.toInt() > 0) {
      notes.add(
        'Assigned ${backfill.affectedRows.toInt()} existing admin user(s) to super_admin role',
      );
    }

    // 2. orders.coupon_id & orders.coupon_code_snapshot
    if (!await _columnExists('orders', 'coupon_id')) {
      await db.execute(
        'ALTER TABLE `orders` ADD COLUMN `coupon_id` BIGINT UNSIGNED NULL AFTER `address_id`',
      );
      notes.add('Added column orders.coupon_id');
    }
    if (!await _columnExists('orders', 'coupon_code_snapshot')) {
      await db.execute(
        'ALTER TABLE `orders` ADD COLUMN `coupon_code_snapshot` VARCHAR(40) NULL AFTER `coupon_id`',
      );
      notes.add('Added column orders.coupon_code_snapshot');
    }
    if (!await _indexExists('orders', 'idx_orders_coupon')) {
      await db.execute(
        'ALTER TABLE `orders` ADD KEY `idx_orders_coupon` (`coupon_id`)',
      );
      notes.add('Added index orders.idx_orders_coupon');
    }
    if (!await _foreignKeyExists('orders', 'fk_orders_coupon')) {
      await db.execute(
        '''
        ALTER TABLE `orders`
        ADD CONSTRAINT `fk_orders_coupon`
          FOREIGN KEY (`coupon_id`) REFERENCES `coupons` (`id`)
          ON DELETE SET NULL ON UPDATE CASCADE
        ''',
      );
      notes.add('Added FK orders.fk_orders_coupon');
    }

    // 3. reviews.status for moderation workflow (defaults to 'approved' so existing rows stay visible)
    if (!await _columnExists('reviews', 'status')) {
      await db.execute(
        '''
        ALTER TABLE `reviews`
        ADD COLUMN `status` ENUM('pending', 'approved', 'rejected')
        NOT NULL DEFAULT 'approved' AFTER `is_verified_purchase`
        ''',
      );
      notes.add('Added column reviews.status');
    }
    if (!await _indexExists('reviews', 'idx_reviews_status')) {
      await db.execute(
        'ALTER TABLE `reviews` ADD KEY `idx_reviews_status` (`status`, `created_at` DESC)',
      );
      notes.add('Added index reviews.idx_reviews_status');
    }

    return notes;
  }

  /// Safely migrates existing JSON data (`store_config.json`, `orders.json` archive,
  /// missing legacy products as inactive drafts, and initial inventory opening snapshot)
  /// WITHOUT overwriting existing MySQL records or deleting any files.
  Future<List<String>> migrateExistingJsonData({
    required Directory serverDir,
    bool dryRun = false,
  }) async {
    final notes = <String>[];
    final configFile =
        File('${serverDir.path}${Platform.pathSeparator}store_config.json');
    final ordersFile =
        File('${serverDir.path}${Platform.pathSeparator}orders.json');

    if (configFile.existsSync()) {
      final rawConfig = await configFile.readAsString();
      final cfg = jsonDecode(rawConfig) as Map<String, dynamic>;

      // 1. Seed store_settings from store_config.json (INSERT IGNORE preserves edits).
      final settingEntries = <(String key, String group, Object? value, String desc)>[
        ('brand', 'brand', cfg['brand'] ?? const <String, dynamic>{}, 'Storefront brand, currency, shipping fee defaults, and search hint.'),
        ('theme', 'theme', cfg['theme'] ?? const <String, dynamic>{}, 'Storefront color tokens and desktop frame toggle.'),
        ('sections', 'layout', cfg['sections'] ?? const <String, dynamic>{}, 'Home screen section visibility, titles, and featured product ID.'),
        (
          'meta',
          'system',
          {
            'sourceVersion': cfg['version'] ?? 1,
            'sourceUpdatedAt': cfg['updatedAt'],
            'migratedFrom': 'store_config.json',
          },
          'Config version metadata migrated from store_config.json.',
        ),
        (
          'legacy_store_config_json_backup',
          'archive',
          cfg,
          'Immutable read-only snapshot of store_config.json captured during migration.',
        ),
      ];

      for (final entry in settingEntries) {
        if (dryRun) {
          notes.add('Would seed store_settings.${entry.$1} (if absent)');
          continue;
        }
        final res = await db.execute(
          '''
          INSERT IGNORE INTO store_settings (setting_key, setting_group, value_json, description, version)
          VALUES (:key, :group, :valueJson, :description, 1)
          ''',
          {
            'key': entry.$1,
            'group': entry.$2,
            'valueJson': jsonEncode(entry.$3),
            'description': entry.$4,
          },
        );
        if (res.affectedRows.toInt() > 0) {
          notes.add('Seeded store_settings.${entry.$1}');
        }
      }

      // 2. Seed promoBanner into banners table (INSERT IGNORE preserves edits).
      final promo = cfg['promoBanner'];
      if (promo is Map<String, dynamic>) {
        final targetSlug = promo['targetCategoryId']?.toString().trim();
        if (dryRun) {
          notes.add('Would seed banners.home-hero-promo (if absent)');
        } else {
          int? targetCatId;
          if (targetSlug != null && targetSlug.isNotEmpty) {
            final catRes = await db.execute(
              'SELECT id FROM categories WHERE slug = :slug LIMIT 1',
              {'slug': targetSlug},
            );
            if (catRes.rows.isNotEmpty) {
              targetCatId = int.tryParse(catRes.rows.first.colByName('id')?.toString() ?? '');
            }
          }
          final bgHex = _safeHexOrDefault(promo['backgroundColor'], '#F2380F');
          final txtHex = _safeHexOrDefault(promo['textColor'], '#FFFFFF');
          final res = await db.execute(
            '''
            INSERT IGNORE INTO banners (
              slug, placement, title, subtitle, button_text,
              background_color, text_color, target_category_id, target_category_slug,
              sort_order, is_active
            )
            VALUES (
              'home-hero-promo', 'home_hero', :title, :subtitle, :buttonText,
              :bgColor, :txtColor, :targetCatId, :targetCatSlug,
              0, :isActive
            )
            ''',
            {
              'title': (promo['title']?.toString().trim().isNotEmpty ?? false)
                  ? promo['title'].toString().trim()
                  : 'Featured Drop',
              'subtitle': promo['subtitle']?.toString().trim(),
              'buttonText': promo['buttonText']?.toString().trim(),
              'bgColor': bgHex,
              'txtColor': txtHex,
              'targetCatId': targetCatId,
              'targetCatSlug':
                  (targetSlug != null && targetSlug.isNotEmpty) ? targetSlug : null,
              'isActive': promo['visible'] == false ? 0 : 1,
            },
          );
          if (res.affectedRows.toInt() > 0) {
            notes.add('Seeded banners.home-hero-promo');
          }
        }
      }

      // 3. Preserve any legacy JSON-only categories/products without overwriting MySQL
      //    and without polluting live customer catalog (missing products saved inactive).
      final jsonCats = cfg['categories'];
      var matchedCats = 0;
      if (jsonCats is List) {
        for (final item in jsonCats.whereType<Map<String, dynamic>>()) {
          final slug = item['id']?.toString().trim() ?? '';
          if (slug.isEmpty) continue;
          final existing = await db.execute(
            'SELECT id FROM categories WHERE slug = :slug LIMIT 1',
            {'slug': slug},
          );
          if (existing.rows.isNotEmpty) {
            matchedCats++;
            continue;
          }
          if (dryRun) {
            notes.add('Would import missing category "$slug" as inactive');
            continue;
          }
          await db.execute(
            '''
            INSERT IGNORE INTO categories (slug, name, image_url, card_color, is_dark_card, sort_order, is_active)
            VALUES (:slug, :name, :imageUrl, :cardColor, :isDarkCard, 99, FALSE)
            ''',
            {
              'slug': slug,
              'name': (item['name']?.toString().trim().isNotEmpty ?? false)
                  ? item['name'].toString().trim()
                  : slug,
              'imageUrl': item['imagePath']?.toString().trim(),
              'cardColor': _safeHexOrDefault(item['cardColor'], '#ECEDEF'),
              'isDarkCard': item['isDarkCard'] == true ? 1 : 0,
            },
          );
          notes.add('Imported missing JSON category "$slug" as inactive');
        }
      }
      notes.add('Verified $matchedCats category record(s) already in MySQL');

      final jsonProds = cfg['products'];
      var matchedProds = 0;
      if (jsonProds is List) {
        for (final item in jsonProds.whereType<Map<String, dynamic>>()) {
          final slug = item['id']?.toString().trim() ?? '';
          if (slug.isEmpty) continue;
          final existing = await db.execute(
            'SELECT id FROM products WHERE slug = :slug LIMIT 1',
            {'slug': slug},
          );
          if (existing.rows.isNotEmpty) {
            matchedProds++;
            continue;
          }
          if (dryRun) {
            notes.add('Would preserve missing JSON product "$slug" as inactive draft');
            continue;
          }
          final catSlug = item['categoryId']?.toString().trim() ?? '';
          final catRes = await db.execute(
            'SELECT id FROM categories WHERE slug = :slug LIMIT 1',
            {'slug': catSlug},
          );
          final catId = catRes.rows.isNotEmpty
              ? int.tryParse(catRes.rows.first.colByName('id')?.toString() ?? '')
              : null;
          if (catId == null) {
            notes.add(
              'Skipped JSON product "$slug": category "$catSlug" not found',
            );
            continue;
          }
          final price = (item['price'] as num?)?.toDouble() ?? 0.0;
          final safePrice = price.isFinite && price >= 0 ? price : 0.0;
          final insProd = await db.execute(
            '''
            INSERT IGNORE INTO products (
              category_id, slug, name, description, material, base_price,
              card_color, is_dark_card, in_new_in, in_best_sellers, is_featured, is_active
            )
            VALUES (
              :categoryId, :slug, :name, :description, :material, :basePrice,
              :cardColor, :isDarkCard, :inNewIn, :inBestSellers, FALSE, FALSE
            )
            ''',
            {
              'categoryId': catId,
              'slug': slug,
              'name': (item['name']?.toString().trim().isNotEmpty ?? false)
                  ? item['name'].toString().trim()
                  : slug,
              'description': item['description']?.toString() ?? '',
              'material': item['material']?.toString(),
              'basePrice': safePrice.toStringAsFixed(2),
              'cardColor': _safeHexOrDefault(item['cardColor'], '#ECEDEF'),
              'isDarkCard': item['isDarkCard'] == true ? 1 : 0,
              'inNewIn': item['inNewIn'] == true ? 1 : 0,
              'inBestSellers': item['inBestSellers'] == true ? 1 : 0,
            },
          );
          final prodId = insProd.lastInsertID.toInt();
          if (prodId > 0) {
            final imgPath = item['imagePath']?.toString().trim() ?? '';
            if (imgPath.isNotEmpty) {
              await db.execute(
                '''
                INSERT INTO product_images (product_id, image_url, alt_text, is_primary, sort_order)
                VALUES (:productId, :imageUrl, :altText, TRUE, 1)
                ''',
                {
                  'productId': prodId,
                  'imageUrl': imgPath,
                  'altText': item['name']?.toString() ?? slug,
                },
              );
            }
            final sizes = item['sizes'];
            if (sizes is List && sizes.isNotEmpty) {
              var idx = 1;
              for (final rawSize in sizes) {
                final size = rawSize.toString().trim();
                if (size.isEmpty) continue;
                final sku = _buildLegacySku(slug, size, idx++);
                await db.execute(
                  '''
                  INSERT IGNORE INTO product_variants (
                    product_id, sku, size, colour, colour_hex, stock_qty, is_active
                  )
                  VALUES (:productId, :sku, :size, 'Standard', '#111111', 0, FALSE)
                  ''',
                  {
                    'productId': prodId,
                    'sku': sku,
                    'size': size.length > 30 ? size.substring(0, 30) : size,
                  },
                );
              }
            }
            notes.add(
              'Preserved JSON-only product "$slug" in MySQL as inactive draft (0 stock)',
            );
          }
        }
      }
      notes.add('Verified $matchedProds product record(s) already in MySQL');
    } else {
      notes.add('store_config.json not found; skipped config migration');
    }

    // 4. Archive legacy orders.json safely without overwriting MySQL `orders`.
    if (ordersFile.existsSync()) {
      final rawOrders = await ordersFile.readAsString();
      final decoded = jsonDecode(rawOrders);
      if (dryRun) {
        notes.add('Would archive legacy orders.json into store_settings (if absent)');
      } else {
        final res = await db.execute(
          '''
          INSERT IGNORE INTO store_settings (setting_key, setting_group, value_json, description, version)
          VALUES (
            'legacy_orders_json_backup', 'archive', :valueJson,
            'Read-only archive of pre-MySQL orders.json (never overwrites live orders table).', 1
          )
          ''',
          {'valueJson': jsonEncode(decoded)},
        );
        if (res.affectedRows.toInt() > 0) {
          notes.add('Archived legacy orders.json into store_settings.legacy_orders_json_backup');
        }
      }
    }

    // 5. Record honest opening-balance stock snapshots for variants missing any ledger entry.
    if (dryRun) {
      notes.add('Would seed initial inventory_transactions opening balance for variants lacking history');
    } else {
      final invRes = await db.execute(
        '''
        INSERT INTO inventory_transactions (
          variant_id, product_id, sku_snapshot, change_type,
          qty_delta, qty_before, qty_after, reason, reference_code
        )
        SELECT v.id, v.product_id, v.sku, 'initial',
               v.stock_qty, 0, v.stock_qty,
               'Initial stock snapshot during migration', 'INIT-MIGRATION'
        FROM product_variants v
        WHERE NOT EXISTS (
          SELECT 1 FROM inventory_transactions t WHERE t.variant_id = v.id
        )
        ''',
      );
      if (invRes.affectedRows.toInt() > 0) {
        notes.add(
          'Recorded ${invRes.affectedRows.toInt()} opening-balance inventory_transactions row(s)',
        );
      }
    }

    return notes;
  }

  /// Safe, non-sensitive overview of database table row counts.
  Future<Map<String, int>> fetchTableRowCounts() async {
    final res = await db.execute(
      '''
      SELECT TABLE_NAME, TABLE_ROWS
      FROM information_schema.TABLES
      WHERE TABLE_SCHEMA = :dbName
        AND TABLE_TYPE = 'BASE TABLE'
      ORDER BY TABLE_NAME ASC
      ''',
      {'dbName': dbName},
    );
    final counts = <String, int>{};
    for (final row in res.rows) {
      final name = row.colByName('TABLE_NAME')?.toString() ?? '';
      if (name.isEmpty) continue;
      if (!RegExp(r'^[a-zA-Z0-9_]+$').hasMatch(name)) continue;
      final exact = await db.execute('SELECT COUNT(*) AS c FROM `$name`');
      counts[name] =
          int.tryParse(exact.rows.first.colByName('c')?.toString() ?? '0') ?? 0;
    }
    return counts;
  }

  Future<bool> _tableExists(String tableName) async {
    final res = await db.execute(
      '''
      SELECT 1 FROM information_schema.TABLES
      WHERE TABLE_SCHEMA = :dbName AND TABLE_NAME = :tableName
      LIMIT 1
      ''',
      {'dbName': dbName, 'tableName': tableName},
    );
    return res.rows.isNotEmpty;
  }

  Future<bool> _columnExists(String tableName, String columnName) async {
    final res = await db.execute(
      '''
      SELECT 1 FROM information_schema.COLUMNS
      WHERE TABLE_SCHEMA = :dbName
        AND TABLE_NAME = :tableName
        AND COLUMN_NAME = :columnName
      LIMIT 1
      ''',
      {'dbName': dbName, 'tableName': tableName, 'columnName': columnName},
    );
    return res.rows.isNotEmpty;
  }

  Future<bool> _indexExists(String tableName, String indexName) async {
    final res = await db.execute(
      '''
      SELECT 1 FROM information_schema.STATISTICS
      WHERE TABLE_SCHEMA = :dbName
        AND TABLE_NAME = :tableName
        AND INDEX_NAME = :indexName
      LIMIT 1
      ''',
      {'dbName': dbName, 'tableName': tableName, 'indexName': indexName},
    );
    return res.rows.isNotEmpty;
  }

  Future<bool> _foreignKeyExists(String tableName, String constraintName) async {
    final res = await db.execute(
      '''
      SELECT 1 FROM information_schema.TABLE_CONSTRAINTS
      WHERE CONSTRAINT_SCHEMA = :dbName
        AND TABLE_NAME = :tableName
        AND CONSTRAINT_NAME = :constraintName
        AND CONSTRAINT_TYPE = 'FOREIGN KEY'
      LIMIT 1
      ''',
      {
        'dbName': dbName,
        'tableName': tableName,
        'constraintName': constraintName,
      },
    );
    return res.rows.isNotEmpty;
  }

  /// Splits SQL text into individual executable statements while respecting
  /// single/double quotes, backticks, `--` line comments, and `/* */` blocks.
  static List<String> splitSqlStatements(String sql) {
    final statements = <String>[];
    final buf = StringBuffer();
    var inSingle = false;
    var inDouble = false;
    var inBacktick = false;
    var inLineComment = false;
    var inBlockComment = false;

    for (var i = 0; i < sql.length; i++) {
      final ch = sql[i];
      final next = i + 1 < sql.length ? sql[i + 1] : '';

      if (inLineComment) {
        if (ch == '\n') {
          inLineComment = false;
          buf.write(ch);
        }
        continue;
      }
      if (inBlockComment) {
        if (ch == '*' && next == '/') {
          inBlockComment = false;
          i++;
        }
        continue;
      }

      if (!inSingle && !inDouble && !inBacktick) {
        if (ch == '-' && next == '-') {
          inLineComment = true;
          i++;
          continue;
        }
        if (ch == '/' && next == '*') {
          inBlockComment = true;
          i++;
          continue;
        }
      }

      if (ch == '\\' && (inSingle || inDouble)) {
        buf.write(ch);
        if (i + 1 < sql.length) {
          buf.write(sql[++i]);
        }
        continue;
      }
      if (ch == "'" && !inDouble && !inBacktick) {
        inSingle = !inSingle;
      } else if (ch == '"' && !inSingle && !inBacktick) {
        inDouble = !inDouble;
      } else if (ch == '`' && !inSingle && !inDouble) {
        inBacktick = !inBacktick;
      }

      if (ch == ';' && !inSingle && !inDouble && !inBacktick) {
        final stmt = buf.toString().trim();
        buf.clear();
        if (stmt.isNotEmpty) statements.add(stmt);
      } else {
        buf.write(ch);
      }
    }

    final trailing = buf.toString().trim();
    if (trailing.isNotEmpty) statements.add(trailing);
    return statements;
  }

  static String _sha256Hex(String input) {
    final digest = SHA256Digest().process(utf8.encode(input));
    final sb = StringBuffer();
    for (final b in digest) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  static String _basename(String path) {
    final sep = Platform.pathSeparator;
    final idx = path.lastIndexOf(sep);
    return idx >= 0 ? path.substring(idx + 1) : path;
  }

  static String _safeHexOrDefault(Object? raw, String fallback) {
    final s = raw?.toString().trim() ?? '';
    return RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(s) ? s.toUpperCase() : fallback;
  }

  static String _buildLegacySku(String slug, String size, int idx) {
    final cleanSlug = slug
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9]+'), '')
        .padRight(3, 'X');
    final cleanSize = size.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), '');
    final prefix = cleanSlug.length > 16 ? cleanSlug.substring(0, 16) : cleanSlug;
    final sku = 'LEG-$prefix-${cleanSize.isEmpty ? 'OS' : cleanSize}-$idx';
    return sku.length > 64 ? sku.substring(0, 64) : sku;
  }
}

/// Convenience guard ensuring [ApiException] message stays non-sensitive.
ApiException dbMigrationError(String msg) => ApiException(500, msg);
