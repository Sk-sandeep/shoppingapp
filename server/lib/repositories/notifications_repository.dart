import 'dart:convert';

import '../db/database_service.dart';

/// Database-backed Notification Center repository with dedupe keys & preferences.
class NotificationsRepository {
  const NotificationsRepository(this._db);

  final DatabaseService _db;

  static const String prefsSettingKey = 'notification_preferences';

  static const Map<String, bool> defaultPreferences = {
    'new_order': true,
    'low_stock': true,
    'out_of_stock': true,
    'new_customer': true,
    'payment_failed': true,
    'return_request': true,
    'new_review': true,
    'expiring_coupon': true,
  };

  Future<Map<String, bool>> getPreferences() async {
    final res = await _db.execute(
      'SELECT value_json FROM store_settings WHERE setting_key = :key LIMIT 1',
      {'key': prefsSettingKey},
    );
    final prefs = Map<String, bool>.from(defaultPreferences);
    if (res.rows.isNotEmpty) {
      try {
        final rawVal = res.rows.first.colByName('value_json');
        final Object? raw = rawVal is Map
            ? rawVal
            : jsonDecode(rawVal?.toString() ?? '{}');
        if (raw is Map) {
          for (final entry in defaultPreferences.entries) {
            if (raw.containsKey(entry.key)) {
              prefs[entry.key] = raw[entry.key] == true;
            }
          }
        }
      } catch (_) {}
    }
    return prefs;
  }

  Future<Map<String, bool>> updatePreferences(
    Map<String, dynamic> body, {
    int? updatedBy,
  }) async {
    final current = await getPreferences();
    for (final key in defaultPreferences.keys) {
      if (body.containsKey(key) && body[key] is bool) {
        current[key] = body[key] as bool;
      }
    }
    await _db.execute(
      '''
      INSERT INTO store_settings (setting_key, setting_group, value_json, description, version, updated_by)
      VALUES (:key, 'notifications', :val, 'Admin notification alert preferences', 1, :updatedBy)
      ON DUPLICATE KEY UPDATE
        value_json = VALUES(value_json),
        version = version + 1,
        updated_by = VALUES(updated_by)
      ''',
      {
        'key': prefsSettingKey,
        'val': jsonEncode(current),
        'updatedBy': updatedBy,
      },
    );
    return current;
  }

  Future<int> _insertIfAbsent({
    required String dedupeKey,
    required String category,
    required String severity,
    required String title,
    required String message,
    String? linkRoute,
    String? entityType,
    String? entityId,
  }) async {
    final res = await _db.execute(
      '''
      INSERT IGNORE INTO notifications (
        audience, category, severity, title, message,
        link_route, entity_type, entity_id, dedupe_key
      ) VALUES (
        'admin', :category, :severity, :title, :message,
        :linkRoute, :entityType, :entityId, :dedupeKey
      )
      ''',
      {
        'category': category,
        'severity': severity,
        'title': title,
        'message': message,
        'linkRoute': linkRoute,
        'entityType': entityType,
        'entityId': entityId,
        'dedupeKey': dedupeKey,
      },
    );
    return res.affectedRows.toInt();
  }

  /// Idempotent scan of real database records to emit operational admin alerts
  /// without creating duplicates (enforced by unique `dedupe_key`).
  Future<int> syncOperationalAlerts() async {
    final prefs = await getPreferences();
    var created = 0;

    if (prefs['new_order'] == true) {
      final orders = await _db.execute(
        '''
        SELECT id, order_number, total_amount, status
        FROM orders
        WHERE created_at >= DATE_SUB(NOW(), INTERVAL 7 DAY)
          AND status IN ('pending', 'confirmed')
        ORDER BY id DESC LIMIT 20
        ''',
      );
      for (final r in orders.rows) {
        final id = r.colByName('id')?.toString() ?? '';
        final numStr = r.colByName('order_number')?.toString() ?? id;
        final total = r.colByName('total_amount')?.toString() ?? '0';
        created += await _insertIfAbsent(
          dedupeKey: 'order:new:$id',
          category: 'new_order',
          severity: 'info',
          title: 'New order $numStr',
          message: 'Order $numStr placed for ₹$total (${r.colByName('status')}).',
          linkRoute: 'orders',
          entityType: 'order',
          entityId: id,
        );
      }
    }

    if (prefs['out_of_stock'] == true) {
      final oos = await _db.execute(
        '''
        SELECT pv.id, pv.sku, pv.size, pv.colour, p.name AS product_name
        FROM product_variants pv
        JOIN products p ON p.id = pv.product_id
        WHERE pv.is_active = 1 AND p.is_active = 1 AND pv.stock_qty <= 0
        LIMIT 25
        ''',
      );
      for (final r in oos.rows) {
        final id = r.colByName('id')?.toString() ?? '';
        created += await _insertIfAbsent(
          dedupeKey: 'stock:oos:$id',
          category: 'out_of_stock',
          severity: 'error',
          title: 'Out of stock: ${r.colByName('product_name')}',
          message: 'SKU ${r.colByName('sku')} (${r.colByName('size')}/${r.colByName('colour')}) has 0 units available.',
          linkRoute: 'inventory',
          entityType: 'variant',
          entityId: id,
        );
      }
    }

    if (prefs['low_stock'] == true) {
      final low = await _db.execute(
        '''
        SELECT pv.id, pv.sku, pv.stock_qty, pv.low_stock_threshold, p.name AS product_name
        FROM product_variants pv
        JOIN products p ON p.id = pv.product_id
        WHERE pv.is_active = 1 AND p.is_active = 1
          AND pv.stock_qty > 0 AND pv.stock_qty <= pv.low_stock_threshold
        LIMIT 25
        ''',
      );
      for (final r in low.rows) {
        final id = r.colByName('id')?.toString() ?? '';
        final qty = r.colByName('stock_qty')?.toString() ?? '0';
        created += await _insertIfAbsent(
          dedupeKey: 'stock:low:$id:$qty',
          category: 'low_stock',
          severity: 'warning',
          title: 'Low stock: ${r.colByName('product_name')}',
          message: 'SKU ${r.colByName('sku')} has $qty unit(s) left (threshold ${r.colByName('low_stock_threshold')}).',
          linkRoute: 'inventory',
          entityType: 'variant',
          entityId: id,
        );
      }
    }

    if (prefs['new_customer'] == true) {
      final custs = await _db.execute(
        '''
        SELECT id, full_name, email
        FROM users
        WHERE role = 'customer' AND created_at >= DATE_SUB(NOW(), INTERVAL 7 DAY)
        ORDER BY id DESC LIMIT 20
        ''',
      );
      for (final r in custs.rows) {
        final id = r.colByName('id')?.toString() ?? '';
        created += await _insertIfAbsent(
          dedupeKey: 'customer:new:$id',
          category: 'new_customer',
          severity: 'success',
          title: 'New customer registered',
          message: '${r.colByName('full_name')} (${r.colByName('email')}) joined.',
          linkRoute: 'customers',
          entityType: 'user',
          entityId: id,
        );
      }
    }

    if (prefs['payment_failed'] == true) {
      final pays = await _db.execute(
        '''
        SELECT id, order_id, amount, method
        FROM payments
        WHERE status = 'failed' AND created_at >= DATE_SUB(NOW(), INTERVAL 30 DAY)
        ORDER BY id DESC LIMIT 20
        ''',
      );
      for (final r in pays.rows) {
        final id = r.colByName('id')?.toString() ?? '';
        created += await _insertIfAbsent(
          dedupeKey: 'payment:failed:$id',
          category: 'payment_failed',
          severity: 'error',
          title: 'Payment failed (#${r.colByName('order_id')})',
          message: '${r.colByName('method')} payment of ₹${r.colByName('amount')} failed.',
          linkRoute: 'payments',
          entityType: 'payment',
          entityId: id,
        );
      }
    }

    if (prefs['return_request'] == true) {
      final rets = await _db.execute(
        '''
        SELECT id, return_number, order_id, reason
        FROM returns
        WHERE status IN ('requested', 'pending')
        ORDER BY id DESC LIMIT 20
        ''',
      );
      for (final r in rets.rows) {
        final id = r.colByName('id')?.toString() ?? '';
        created += await _insertIfAbsent(
          dedupeKey: 'return:req:$id',
          category: 'return_request',
          severity: 'warning',
          title: 'Return request ${r.colByName('return_number')}',
          message: 'Order #${r.colByName('order_id')}: ${r.colByName('reason')}',
          linkRoute: 'returns',
          entityType: 'return',
          entityId: id,
        );
      }
    }

    if (prefs['new_review'] == true) {
      final revs = await _db.execute(
        '''
        SELECT r.id, r.rating, p.name AS product_name
        FROM reviews r
        JOIN products p ON p.id = r.product_id
        WHERE r.status = 'pending'
        ORDER BY r.id DESC LIMIT 20
        ''',
      );
      for (final r in revs.rows) {
        final id = r.colByName('id')?.toString() ?? '';
        created += await _insertIfAbsent(
          dedupeKey: 'review:pending:$id',
          category: 'new_review',
          severity: 'info',
          title: 'New review awaiting moderation',
          message: '${r.colByName('rating')}-star review submitted for ${r.colByName('product_name')}.',
          linkRoute: 'reviews',
          entityType: 'review',
          entityId: id,
        );
      }
    }

    if (prefs['expiring_coupon'] == true) {
      final cps = await _db.execute(
        '''
        SELECT id, code, expires_at
        FROM coupons
        WHERE is_active = 1
          AND expires_at IS NOT NULL
          AND expires_at >= NOW()
          AND expires_at <= DATE_ADD(NOW(), INTERVAL 7 DAY)
        LIMIT 20
        ''',
      );
      for (final r in cps.rows) {
        final id = r.colByName('id')?.toString() ?? '';
        final endDate = (r.colByName('expires_at')?.toString() ?? '').split(' ').first;
        created += await _insertIfAbsent(
          dedupeKey: 'coupon:expiring:$id:$endDate',
          category: 'expiring_coupon',
          severity: 'warning',
          title: 'Coupon expiring soon: ${r.colByName('code')}',
          message: 'Coupon ${r.colByName('code')} expires on $endDate.',
          linkRoute: 'coupons',
          entityType: 'coupon',
          entityId: id,
        );
      }
    }

    return created;
  }

  Future<Map<String, dynamic>> listNotifications({
    int limit = 50,
    bool unreadOnly = false,
    String? category,
    bool sync = false,
  }) async {
    if (sync) {
      await syncOperationalAlerts();
    }

    final where = <String>["audience = 'admin'"];
    final params = <String, dynamic>{'lim': limit.clamp(1, 200)};
    if (unreadOnly) {
      where.add('is_read = 0');
    }
    if (category != null && category.trim().isNotEmpty && category != 'all') {
      where.add('category = :cat');
      params['cat'] = category.trim();
    }

    final res = await _db.execute(
      '''
      SELECT id, category, severity, title, message, link_route,
             entity_type, entity_id, is_read, read_at, created_at
      FROM notifications
      WHERE ${where.join(' AND ')}
      ORDER BY is_read ASC, created_at DESC, id DESC
      LIMIT :lim
      ''',
      params,
    );

    final countRes = await _db.execute(
      "SELECT COUNT(*) AS unread_count FROM notifications WHERE audience = 'admin' AND is_read = 0",
    );
    final unreadCount = int.tryParse(countRes.rows.first.colByName('unread_count')?.toString() ?? '0') ?? 0;

    return {
      'unreadCount': unreadCount,
      'notifications': [
        for (final row in res.rows)
          {
            'id': int.tryParse(row.colByName('id')?.toString() ?? '0') ?? 0,
            'category': row.colByName('category')?.toString() ?? 'system',
            'severity': row.colByName('severity')?.toString() ?? 'info',
            'title': row.colByName('title')?.toString() ?? '',
            'message': row.colByName('message')?.toString() ?? '',
            'linkRoute': row.colByName('link_route')?.toString(),
            'entityType': row.colByName('entity_type')?.toString(),
            'entityId': row.colByName('entity_id')?.toString(),
            'isRead': row.colByName('is_read')?.toString() == '1',
            'readAt': row.colByName('read_at')?.toString(),
            'createdAt': row.colByName('created_at')?.toString(),
          },
      ],
    };
  }

  Future<int> getUnreadCount() async {
    final res = await _db.execute(
      "SELECT COUNT(*) AS unread_count FROM notifications WHERE audience = 'admin' AND is_read = 0",
    );
    return int.tryParse(res.rows.first.colByName('unread_count')?.toString() ?? '0') ?? 0;
  }

  Future<void> markRead(int id) async {
    await _db.execute(
      '''
      UPDATE notifications
      SET is_read = 1, read_at = NOW()
      WHERE id = :id AND audience = 'admin'
      ''',
      {'id': id},
    );
  }

  Future<int> markAllRead() async {
    final res = await _db.execute(
      '''
      UPDATE notifications
      SET is_read = 1, read_at = NOW()
      WHERE audience = 'admin' AND is_read = 0
      ''',
    );
    return res.affectedRows.toInt();
  }
}
