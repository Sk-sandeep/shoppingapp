import 'package:mysql_client_plus/exception.dart';

import '../db/database_service.dart';
import '../utils/json_response.dart';

/// Transactional MySQL repository for variant inventory management,
/// low-stock/out-of-stock alerts, bulk adjustments, returns restocking,
/// CSV export, and immutable `inventory_transactions` movement history.
class InventoryRepository {
  const InventoryRepository(this._db);

  final DatabaseService _db;

  int _int(Map<String, dynamic> m, String key, [int fallback = 0]) =>
      m[key] == null ? fallback : (int.tryParse(m[key].toString()) ?? fallback);

  String _str(Map<String, dynamic> m, String key, [String fallback = '']) =>
      m[key] == null ? fallback : m[key].toString();

  /// Lists all variants with live stock, reserved stock, threshold, status,
  /// primary product image, and alert summary counters.
  Future<Map<String, dynamic>> listInventory({
    String? search,
    String? status,
  }) async {
    final where = <String>['p.is_archived = FALSE'];
    final params = <String, dynamic>{};

    final q = search?.trim();
    if (q != null && q.isNotEmpty) {
      final escaped = q
          .replaceAll(r'\', r'\\')
          .replaceAll('%', r'\%')
          .replaceAll('_', r'\_');
      where.add(
        "(p.name LIKE :q ESCAPE '\\\\' OR v.sku LIKE :q ESCAPE '\\\\' OR v.size LIKE :q ESCAPE '\\\\' OR v.colour LIKE :q ESCAPE '\\\\' OR c.name LIKE :q ESCAPE '\\\\')",
      );
      params['q'] = '%$escaped%';
    }

    final normalizedStatus = status?.trim().toLowerCase() ?? 'all';
    if (normalizedStatus == 'out' || normalizedStatus == 'out_of_stock') {
      where.add('v.stock_qty = 0');
    } else if (normalizedStatus == 'low' || normalizedStatus == 'low_stock') {
      where.add('v.stock_qty > 0 AND v.stock_qty <= v.low_stock_threshold');
    } else if (normalizedStatus == 'in' || normalizedStatus == 'in_stock') {
      where.add('v.stock_qty > v.low_stock_threshold');
    }

    final res = await _db.execute(
      '''
      SELECT
        v.id AS variant_id,
        v.product_id,
        v.sku,
        v.size,
        v.colour,
        v.colour_hex,
        v.stock_qty,
        v.reserved_stock,
        v.low_stock_threshold,
        v.is_active AS variant_active,
        v.updated_at,
        p.slug AS product_slug,
        p.name AS product_name,
        p.is_active AS product_active,
        c.name AS category_name,
        (
          SELECT pi.image_url
          FROM product_images pi
          WHERE pi.product_id = p.id
          ORDER BY pi.is_primary DESC, pi.sort_order ASC, pi.id ASC
          LIMIT 1
        ) AS image_url
      FROM product_variants v
      JOIN products p ON p.id = v.product_id
      JOIN categories c ON c.id = p.category_id
      WHERE ${where.join(' AND ')}
      ORDER BY
        CASE
          WHEN v.stock_qty = 0 THEN 0
          WHEN v.stock_qty <= v.low_stock_threshold THEN 1
          ELSE 2
        END ASC,
        v.stock_qty ASC,
        p.name ASC,
        v.id ASC
      ''',
      params.isEmpty ? null : params,
    );

    final items = res.rows.map((row) {
      final m = row.assoc();
      final available = _int(m, 'stock_qty');
      final reserved = _int(m, 'reserved_stock');
      final threshold = _int(m, 'low_stock_threshold', 5);
      final stockStatus = available == 0
          ? 'out_of_stock'
          : (available <= threshold ? 'low_stock' : 'in_stock');
      return <String, dynamic>{
        'variantId': _int(m, 'variant_id'),
        'productId': _int(m, 'product_id'),
        'productSlug': _str(m, 'product_slug'),
        'productName': _str(m, 'product_name'),
        'categoryName': _str(m, 'category_name'),
        'imageUrl': _str(m, 'image_url', 'assets/images/field_watch.jpg'),
        'sku': _str(m, 'sku'),
        'size': _str(m, 'size'),
        'colour': _str(m, 'colour'),
        'colourHex': m['colour_hex']?.toString(),
        'availableStock': available,
        'reservedStock': reserved,
        'lowStockThreshold': threshold,
        'status': stockStatus,
        'isActive': _str(m, 'variant_active') == '1' && _str(m, 'product_active') == '1',
        'lastUpdated': _str(m, 'updated_at'),
      };
    }).toList();

    final summaryRes = await _db.execute(
      '''
      SELECT
        COUNT(*) AS total_variants,
        COALESCE(SUM(v.stock_qty), 0) AS total_units,
        COALESCE(SUM(v.reserved_stock), 0) AS total_reserved,
        SUM(CASE WHEN v.stock_qty = 0 THEN 1 ELSE 0 END) AS out_of_stock_count,
        SUM(CASE WHEN v.stock_qty > 0 AND v.stock_qty <= v.low_stock_threshold THEN 1 ELSE 0 END) AS low_stock_count
      FROM product_variants v
      JOIN products p ON p.id = v.product_id
      WHERE p.is_archived = FALSE
      ''',
    );
    final sm = summaryRes.rows.first.assoc();

    return {
      'items': items,
      'summary': {
        'totalVariants': _int(sm, 'total_variants'),
        'totalUnits': _int(sm, 'total_units'),
        'totalReserved': _int(sm, 'total_reserved'),
        'outOfStockCount': _int(sm, 'out_of_stock_count'),
        'lowStockCount': _int(sm, 'low_stock_count'),
      },
    };
  }

  /// Adjusts stock for a single variant inside an atomic `FOR UPDATE` transaction
  /// and records an immutable audit entry in `inventory_transactions`.
  ///
  /// [mode] supports: `add`, `reduce`, `set`, `restock`.
  Future<Map<String, dynamic>> adjustStock({
    required int variantId,
    required String mode,
    required int quantity,
    required int actorUserId,
    required String reason,
    String? referenceCode,
    String? changeTypeOverride,
  }) async {
    final normalizedMode = mode.trim().toLowerCase();
    if (!const {'add', 'reduce', 'set', 'restock'}.contains(normalizedMode)) {
      throw const ApiException(
        400,
        'mode must be add, reduce, set, or restock.',
      );
    }
    if (quantity < 0 || quantity > 1000000) {
      throw const ApiException(
        400,
        'quantity must be between 0 and 1000000.',
      );
    }
    if (normalizedMode != 'set' && quantity == 0) {
      throw const ApiException(400, 'quantity must be greater than 0.');
    }
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty) {
      throw const ApiException(400, 'An adjustment reason is required.');
    }

    try {
      return await _db.transactional<Map<String, dynamic>>((conn) async {
        final curRes = await conn.execute(
          '''
          SELECT v.id, v.product_id, v.sku, v.stock_qty, v.reserved_stock, v.low_stock_threshold
          FROM product_variants v
          WHERE v.id = :id
          LIMIT 1
          FOR UPDATE
          ''',
          {'id': variantId},
        );
        if (curRes.rows.isEmpty) {
          throw ApiException(404, 'Variant #$variantId not found.');
        }
        final m = curRes.rows.first.assoc();
        final before = _int(m, 'stock_qty');
        final productId = _int(m, 'product_id');
        final sku = _str(m, 'sku');

        int after;
        String changeType;
        switch (normalizedMode) {
          case 'add':
            after = before + quantity;
            changeType = changeTypeOverride ?? 'restock';
            break;
          case 'restock':
            after = before + quantity;
            changeType = 'restock';
            break;
          case 'reduce':
            after = before - quantity;
            if (after < 0) {
              throw ApiException(
                409,
                'Cannot reduce stock below 0 (available: $before, requested: -$quantity).',
              );
            }
            changeType = changeTypeOverride ?? 'adjustment';
            break;
          case 'set':
          default:
            after = quantity;
            changeType = changeTypeOverride ?? 'adjustment';
            break;
        }
        if (after > 4294967295) {
          throw const ApiException(400, 'Resulting stock exceeds column limit.');
        }

        final delta = after - before;
        await conn.execute(
          'UPDATE product_variants SET stock_qty = :after WHERE id = :id',
          {'after': after, 'id': variantId},
        );

        await conn.execute(
          '''
          INSERT INTO inventory_transactions (
            variant_id, product_id, actor_user_id, sku_snapshot,
            change_type, qty_delta, qty_before, qty_after, reason, reference_code
          ) VALUES (
            :variantId, :productId, :actorUserId, :sku,
            :changeType, :delta, :before, :after, :reason, :ref
          )
          ''',
          {
            'variantId': variantId,
            'productId': productId,
            'actorUserId': actorUserId,
            'sku': sku,
            'changeType': changeType,
            'delta': delta,
            'before': before,
            'after': after,
            'reason': cleanReason.length > 255
                ? cleanReason.substring(0, 255)
                : cleanReason,
            'ref': referenceCode?.trim().isEmpty == true
                ? null
                : referenceCode?.trim(),
          },
        );

        return {
          'variantId': variantId,
          'sku': sku,
          'qtyBefore': before,
          'qtyAfter': after,
          'qtyDelta': delta,
          'changeType': changeType,
        };
      });
    } on ApiException {
      rethrow;
    } on MySQLServerException catch (e) {
      if (e.errorCode == 1213 || e.errorCode == 1205) {
        throw const ApiException(
          409,
          'Inventory update conflicted with another request. Please retry.',
        );
      }
      throw const ApiException(500, 'Failed to adjust inventory.');
    } on MySQLClientException {
      throw const ApiException(503, 'Database connection unavailable.');
    }
  }

  /// Atomically adjusts stock for multiple variants (all-or-nothing transaction).
  Future<Map<String, dynamic>> bulkAdjustStock({
    required List<int> variantIds,
    required String mode,
    required int quantity,
    required int actorUserId,
    required String reason,
  }) async {
    final ids = variantIds.toSet().where((id) => id > 0).toList();
    if (ids.isEmpty) {
      throw const ApiException(400, 'Select at least one variant.');
    }
    ids.sort(); // Deterministic lock order prevents deadlocks.
    final normalizedMode = mode.trim().toLowerCase();
    if (!const {'add', 'reduce', 'set', 'restock'}.contains(normalizedMode)) {
      throw const ApiException(400, 'mode must be add, reduce, set, or restock.');
    }
    if (quantity < 0 || quantity > 1000000 || (normalizedMode != 'set' && quantity == 0)) {
      throw const ApiException(400, 'Invalid quantity for bulk stock update.');
    }
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty) {
      throw const ApiException(400, 'An adjustment reason is required.');
    }

    try {
      final updated = await _db.transactional<int>((conn) async {
        var count = 0;
        for (final vid in ids) {
          final curRes = await conn.execute(
            'SELECT id, product_id, sku, stock_qty FROM product_variants WHERE id = :id LIMIT 1 FOR UPDATE',
            {'id': vid},
          );
          if (curRes.rows.isEmpty) continue;
          final m = curRes.rows.first.assoc();
          final before = _int(m, 'stock_qty');
          final productId = _int(m, 'product_id');
          final sku = _str(m, 'sku');

          int after;
          String changeType;
          if (normalizedMode == 'add' || normalizedMode == 'restock') {
            after = before + quantity;
            changeType = 'restock';
          } else if (normalizedMode == 'reduce') {
            after = before - quantity;
            if (after < 0) {
              throw ApiException(
                409,
                'Bulk reduce aborted: SKU "$sku" only has $before in stock.',
              );
            }
            changeType = 'adjustment';
          } else {
            after = quantity;
            changeType = 'adjustment';
          }
          await conn.execute(
            'UPDATE product_variants SET stock_qty = :after WHERE id = :id',
            {'after': after, 'id': vid},
          );
          await conn.execute(
            '''
            INSERT INTO inventory_transactions (
              variant_id, product_id, actor_user_id, sku_snapshot,
              change_type, qty_delta, qty_before, qty_after, reason, reference_code
            ) VALUES (
              :variantId, :productId, :actorUserId, :sku,
              :changeType, :delta, :before, :after, :reason, 'BULK-ADJ'
            )
            ''',
            {
              'variantId': vid,
              'productId': productId,
              'actorUserId': actorUserId,
              'sku': sku,
              'changeType': changeType,
              'delta': after - before,
              'before': before,
              'after': after,
              'reason': cleanReason.length > 255
                  ? cleanReason.substring(0, 255)
                  : cleanReason,
            },
          );
          count++;
        }
        return count;
      });
      return {'updated': updated};
    } on ApiException {
      rethrow;
    } on MySQLServerException catch (e) {
      if (e.errorCode == 1213 || e.errorCode == 1205) {
        throw const ApiException(409, 'Bulk update conflicted. Please retry.');
      }
      throw const ApiException(500, 'Failed to apply bulk stock update.');
    } on MySQLClientException {
      throw const ApiException(503, 'Database connection unavailable.');
    }
  }

  /// Updates low-stock threshold for a variant.
  Future<Map<String, dynamic>> updateThreshold({
    required int variantId,
    required int threshold,
  }) async {
    if (threshold < 0 || threshold > 100000) {
      throw const ApiException(400, 'threshold must be between 0 and 100000.');
    }
    final res = await _db.execute(
      'UPDATE product_variants SET low_stock_threshold = :t WHERE id = :id',
      {'t': threshold, 'id': variantId},
    );
    if (res.affectedRows.toInt() == 0) {
      final exists = await _db.execute(
        'SELECT id FROM product_variants WHERE id = :id LIMIT 1',
        {'id': variantId},
      );
      if (exists.rows.isEmpty) {
        throw ApiException(404, 'Variant #$variantId not found.');
      }
    }
    return {'variantId': variantId, 'lowStockThreshold': threshold};
  }

  /// Lists paginated stock movement history from `inventory_transactions`.
  Future<({List<Map<String, dynamic>> items, int total})> listTransactions({
    required PaginationParams pagination,
    int? variantId,
    String? changeType,
  }) async {
    final where = <String>[];
    final params = <String, dynamic>{};

    if (variantId != null && variantId > 0) {
      where.add('t.variant_id = :variantId');
      params['variantId'] = variantId;
    }
    if (changeType != null && changeType.trim().isNotEmpty) {
      where.add('t.change_type = :changeType');
      params['changeType'] = changeType.trim();
    }
    final whereClause = where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}';

    final countRes = await _db.execute(
      'SELECT COUNT(*) AS c FROM inventory_transactions t $whereClause',
      params.isEmpty ? null : params,
    );
    final total = _int(countRes.rows.first.assoc(), 'c');

    final res = await _db.execute(
      '''
      SELECT
        t.id, t.variant_id, t.product_id, t.order_id, t.actor_user_id,
        t.sku_snapshot, t.change_type, t.qty_delta, t.qty_before, t.qty_after,
        t.reason, t.reference_code, t.created_at,
        u.email AS actor_email,
        p.name AS product_name
      FROM inventory_transactions t
      LEFT JOIN users u ON u.id = t.actor_user_id
      LEFT JOIN products p ON p.id = t.product_id
      $whereClause
      ORDER BY t.created_at DESC, t.id DESC
      LIMIT :limit OFFSET :offset
      ''',
      {
        ...params,
        'limit': pagination.pageSize,
        'offset': pagination.offset,
      },
    );

    final items = res.rows.map((row) {
      final m = row.assoc();
      return <String, dynamic>{
        'id': _int(m, 'id'),
        'variantId': m['variant_id'] == null ? null : _int(m, 'variant_id'),
        'productId': m['product_id'] == null ? null : _int(m, 'product_id'),
        'orderId': m['order_id'] == null ? null : _int(m, 'order_id'),
        'actorUserId': m['actor_user_id'] == null ? null : _int(m, 'actor_user_id'),
        'actorEmail': m['actor_email']?.toString(),
        'productName': m['product_name']?.toString(),
        'sku': _str(m, 'sku_snapshot'),
        'changeType': _str(m, 'change_type'),
        'qtyDelta': _int(m, 'qty_delta'),
        'qtyBefore': _int(m, 'qty_before'),
        'qtyAfter': _int(m, 'qty_after'),
        'reason': m['reason']?.toString(),
        'referenceCode': m['reference_code']?.toString(),
        'createdAt': _str(m, 'created_at'),
      };
    }).toList();

    return (items: items, total: total);
  }

  /// Exports live inventory table as RFC-4180 CSV.
  Future<String> exportInventoryCsv() async {
    final data = await listInventory();
    final items = data['items'] as List<Map<String, dynamic>>;
    String esc(Object? v) {
      final s = (v ?? '').toString();
      if (s.contains(',') || s.contains('"') || s.contains('\n') || s.contains('\r')) {
        return '"${s.replaceAll('"', '""')}"';
      }
      return s;
    }

    final sb = StringBuffer();
    sb.writeln('variantId,productName,category,sku,size,colour,availableStock,reservedStock,lowStockThreshold,status,lastUpdated');
    for (final it in items) {
      sb.writeln([
        esc(it['variantId']),
        esc(it['productName']),
        esc(it['categoryName']),
        esc(it['sku']),
        esc(it['size']),
        esc(it['colour']),
        esc(it['availableStock']),
        esc(it['reservedStock']),
        esc(it['lowStockThreshold']),
        esc(it['status']),
        esc(it['lastUpdated']),
      ].join(','));
    }
    return sb.toString();
  }
}
