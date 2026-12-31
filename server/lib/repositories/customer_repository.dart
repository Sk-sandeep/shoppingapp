import '../db/database_service.dart';
import '../utils/json_response.dart';

/// Read/write MySQL repository for admin Customer Management.
///
/// Security guarantees:
///   - NEVER selects or exposes `password_hash`, JWTs, or raw card numbers.
///   - Scopes mutations strictly to `role = 'customer'` accounts.
///   - Uses 100% parameterized SQL queries (`:name` placeholders).
class CustomerRepository {
  const CustomerRepository(this._db);

  final DatabaseService _db;

  static const double highValueThreshold = 1000.0;

  int _int(Map<String, dynamic> m, String key, [int fallback = 0]) =>
      m[key] == null ? fallback : (int.tryParse(m[key].toString()) ?? fallback);

  double _num(Map<String, dynamic> m, String key, [double fallback = 0]) =>
      m[key] == null ? fallback : (double.tryParse(m[key].toString()) ?? fallback);

  String _str(Map<String, dynamic> m, String key, [String fallback = '']) =>
      m[key] == null ? fallback : m[key].toString();

  double _round2(double v) => (v * 100).roundToDouble() / 100.0;

  Future<({List<Map<String, dynamic>> items, int total, Map<String, dynamic> summary})>
      listCustomers({
    required PaginationParams pagination,
    String? search,
    String? status,
    String? segment,
    String? startDate,
    String? endDate,
    String sortBy = 'created_at',
    String sortDir = 'desc',
  }) async {
    final where = <String>["u.role = 'customer'"];
    final params = <String, dynamic>{};

    final st = status?.trim().toLowerCase();
    if (st == 'active') {
      where.add('u.is_active = TRUE');
    } else if (st == 'suspended' || st == 'inactive') {
      where.add('u.is_active = FALSE');
    }

    if (startDate != null && startDate.trim().isNotEmpty) {
      if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(startDate.trim())) {
        throw const ApiException(400, '"startDate" must use YYYY-MM-DD format.');
      }
      where.add('u.created_at >= :startDate');
      params['startDate'] = '${startDate.trim()} 00:00:00';
    }
    if (endDate != null && endDate.trim().isNotEmpty) {
      if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(endDate.trim())) {
        throw const ApiException(400, '"endDate" must use YYYY-MM-DD format.');
      }
      where.add('u.created_at < DATE_ADD(:endDate, INTERVAL 1 DAY)');
      params['endDate'] = '${endDate.trim()} 00:00:00';
    }

    final q = search?.trim();
    if (q != null && q.isNotEmpty) {
      final escaped = q
          .replaceAll(r'\', r'\\')
          .replaceAll('%', r'\%')
          .replaceAll('_', r'\_');
      where.add(
        "(u.full_name LIKE :q ESCAPE '\\\\' OR u.email LIKE :q ESCAPE '\\\\' OR COALESCE(u.phone, '') LIKE :q ESCAPE '\\\\' OR CAST(u.id AS CHAR) = :qExact)",
      );
      params['q'] = '%$escaped%';
      params['qExact'] = q;
    }

    final having = <String>[];
    final seg = segment?.trim().toLowerCase();
    if (seg == 'repeat') {
      having.add('total_orders >= 2');
    } else if (seg == 'high_value') {
      having.add('total_spending >= :hvThreshold');
      params['hvThreshold'] = highValueThreshold;
    }

    const sortColumns = <String, String>{
      'id': 'u.id',
      'name': 'u.full_name',
      'email': 'u.email',
      'created_at': 'u.created_at',
      'total_orders': 'total_orders',
      'total_spending': 'total_spending',
    };
    final orderCol = sortColumns[sortBy] ?? 'u.created_at';
    final orderDir = sortDir.toLowerCase() == 'asc' ? 'ASC' : 'DESC';

    final whereClause = where.join(' AND ');
    final havingClause = having.isEmpty ? '' : 'HAVING ${having.join(' AND ')}';

    final countRes = await _db.execute(
      '''
      SELECT COUNT(*) AS total FROM (
        SELECT u.id,
          COUNT(DISTINCT o.id) AS total_orders,
          COALESCE(SUM(CASE WHEN o.status NOT IN ('cancelled', 'refunded') THEN o.total_amount ELSE 0 END), 0) AS total_spending
        FROM users u
        LEFT JOIN orders o ON o.user_id = u.id
        WHERE $whereClause
        GROUP BY u.id
        $havingClause
      ) sub
      ''',
      params.isEmpty ? null : params,
    );
    final total = _int(countRes.rows.first.assoc(), 'total');

    final listRes = await _db.execute(
      '''
      SELECT
        u.id, u.full_name, u.email, u.phone, u.member_tier,
        u.is_active, u.last_login_at, u.created_at, u.updated_at,
        COUNT(DISTINCT o.id) AS total_orders,
        COALESCE(SUM(CASE WHEN o.status NOT IN ('cancelled', 'refunded') THEN o.total_amount ELSE 0 END), 0) AS total_spending
      FROM users u
      LEFT JOIN orders o ON o.user_id = u.id
      WHERE $whereClause
      GROUP BY u.id, u.full_name, u.email, u.phone, u.member_tier,
               u.is_active, u.last_login_at, u.created_at, u.updated_at
      $havingClause
      ORDER BY $orderCol $orderDir, u.id DESC
      LIMIT :limit OFFSET :offset
      ''',
      {
        ...params,
        'limit': pagination.pageSize,
        'offset': pagination.offset,
      },
    );

    final items = listRes.rows.map((row) {
      final m = row.assoc();
      final totalOrders = _int(m, 'total_orders');
      final totalSpent = _round2(_num(m, 'total_spending'));
      return <String, dynamic>{
        'id': _int(m, 'id'),
        'fullName': _str(m, 'full_name'),
        'email': _str(m, 'email'),
        'phone': m['phone']?.toString(),
        'memberTier': _str(m, 'member_tier', 'Hollin Studio Member'),
        'isActive': _str(m, 'is_active') == '1',
        'status': _str(m, 'is_active') == '1' ? 'active' : 'suspended',
        'lastLoginAt': m['last_login_at']?.toString(),
        'createdAt': _str(m, 'created_at'),
        'totalOrders': totalOrders,
        'totalSpending': totalSpent,
        'isRepeatCustomer': totalOrders >= 2,
        'isHighValueCustomer': totalSpent >= highValueThreshold,
      };
    }).toList();

    final summaryRes = await _db.execute(
      '''
      SELECT
        COUNT(*) AS total_customers,
        SUM(CASE WHEN is_active = TRUE THEN 1 ELSE 0 END) AS active_count,
        SUM(CASE WHEN is_active = FALSE THEN 1 ELSE 0 END) AS suspended_count,
        SUM(CASE WHEN ord_cnt >= 2 THEN 1 ELSE 0 END) AS repeat_count,
        SUM(CASE WHEN spent >= :hv THEN 1 ELSE 0 END) AS high_value_count
      FROM (
        SELECT u.id, u.is_active,
          COUNT(DISTINCT o.id) AS ord_cnt,
          COALESCE(SUM(CASE WHEN o.status NOT IN ('cancelled', 'refunded') THEN o.total_amount ELSE 0 END), 0) AS spent
        FROM users u
        LEFT JOIN orders o ON o.user_id = u.id
        WHERE u.role = 'customer'
        GROUP BY u.id, u.is_active
      ) s
      ''',
      {'hv': highValueThreshold},
    );
    final sm = summaryRes.rows.first.assoc();

    return (
      items: items,
      total: total,
      summary: {
        'totalCustomers': _int(sm, 'total_customers'),
        'activeCount': _int(sm, 'active_count'),
        'suspendedCount': _int(sm, 'suspended_count'),
        'repeatCount': _int(sm, 'repeat_count'),
        'highValueCount': _int(sm, 'high_value_count'),
        'highValueThreshold': highValueThreshold,
      },
    );
  }

  Future<Map<String, dynamic>> getCustomerDetail(int userId) async {
    final userRes = await _db.execute(
      '''
      SELECT id, full_name, email, phone, member_tier, is_active,
             last_login_at, admin_notes, created_at, updated_at
      FROM users
      WHERE id = :id AND role = 'customer'
      LIMIT 1
      ''',
      {'id': userId},
    );
    if (userRes.rows.isEmpty) {
      throw const ApiException(404, 'Customer not found.');
    }
    final u = userRes.rows.first.assoc();

    final addrRes = await _db.execute(
      '''
      SELECT id, label, recipient_name, phone, line1, line2, city, state, postal_code, country, is_default
      FROM addresses
      WHERE user_id = :id
      ORDER BY is_default DESC, id DESC
      ''',
      {'id': userId},
    );
    final addresses = addrRes.rows.map((r) {
      final m = r.assoc();
      return {
        'id': _int(m, 'id'),
        'label': _str(m, 'label'),
        'recipientName': _str(m, 'recipient_name'),
        'phone': _str(m, 'phone'),
        'line1': _str(m, 'line1'),
        'line2': m['line2']?.toString(),
        'city': _str(m, 'city'),
        'state': _str(m, 'state'),
        'postalCode': _str(m, 'postal_code'),
        'country': _str(m, 'country'),
        'isDefault': _str(m, 'is_default') == '1',
      };
    }).toList();

    final ordRes = await _db.execute(
      '''
      SELECT o.id, o.order_number, o.status, o.total_amount, o.created_at,
             COALESCE((SELECT SUM(oi.quantity) FROM order_items oi WHERE oi.order_id = o.id), 0) AS item_count
      FROM orders o
      WHERE o.user_id = :id
      ORDER BY o.created_at DESC, o.id DESC
      ''',
      {'id': userId},
    );
    var totalSpent = 0.0;
    final orders = ordRes.rows.map((r) {
      final m = r.assoc();
      final status = _str(m, 'status');
      final amount = _round2(_num(m, 'total_amount'));
      if (status != 'cancelled' && status != 'refunded') totalSpent += amount;
      return {
        'id': _int(m, 'id'),
        'orderNumber': _str(m, 'order_number'),
        'status': status,
        'itemCount': _int(m, 'item_count'),
        'totalAmount': amount,
        'createdAt': _str(m, 'created_at'),
      };
    }).toList();

    // Only safe, non-sensitive payment metadata (never raw card numbers/CVV/tokens).
    final payRes = await _db.execute(
      '''
      SELECT p.id, p.order_id, o.order_number, p.provider, p.method,
             p.amount, p.status, p.card_brand, p.card_last4, p.paid_at, p.created_at
      FROM payments p
      JOIN orders o ON o.id = p.order_id
      WHERE o.user_id = :id
      ORDER BY p.created_at DESC, p.id DESC
      ''',
      {'id': userId},
    );
    final payments = payRes.rows.map((r) {
      final m = r.assoc();
      return {
        'id': _int(m, 'id'),
        'orderId': _int(m, 'order_id'),
        'orderNumber': _str(m, 'order_number'),
        'provider': _str(m, 'provider'),
        'method': _str(m, 'method'),
        'amount': _round2(_num(m, 'amount')),
        'status': _str(m, 'status'),
        'cardBrand': m['card_brand']?.toString(),
        'cardLast4': m['card_last4']?.toString(),
        'paidAt': m['paid_at']?.toString(),
        'createdAt': _str(m, 'created_at'),
      };
    }).toList();

    final retRes = await _db.execute(
      '''
      SELECT r.id, r.return_number, r.order_id, o.order_number, r.quantity,
             r.reason, r.status, r.requested_amount, r.created_at
      FROM returns r
      JOIN orders o ON o.id = r.order_id
      WHERE r.user_id = :id OR o.user_id = :id
      ORDER BY r.created_at DESC, r.id DESC
      ''',
      {'id': userId},
    );
    final returns = retRes.rows.map((r) {
      final m = r.assoc();
      return {
        'id': _int(m, 'id'),
        'returnNumber': _str(m, 'return_number'),
        'orderId': _int(m, 'order_id'),
        'orderNumber': _str(m, 'order_number'),
        'quantity': _int(m, 'quantity'),
        'reason': _str(m, 'reason'),
        'status': _str(m, 'status'),
        'requestedAmount': _round2(_num(m, 'requested_amount')),
        'createdAt': _str(m, 'created_at'),
      };
    }).toList();

    final wishRes = await _db.execute(
      'SELECT COUNT(*) AS c FROM wishlist WHERE user_id = :id',
      {'id': userId},
    );
    final wishlistCount = _int(wishRes.rows.first.assoc(), 'c');

    return {
      'id': _int(u, 'id'),
      'fullName': _str(u, 'full_name'),
      'email': _str(u, 'email'),
      'phone': u['phone']?.toString(),
      'memberTier': _str(u, 'member_tier', 'Hollin Studio Member'),
      'isActive': _str(u, 'is_active') == '1',
      'status': _str(u, 'is_active') == '1' ? 'active' : 'suspended',
      'lastLoginAt': u['last_login_at']?.toString(),
      'adminNotes': u['admin_notes']?.toString() ?? '',
      'createdAt': _str(u, 'created_at'),
      'updatedAt': _str(u, 'updated_at'),
      'wishlistCount': wishlistCount,
      'totalOrders': orders.length,
      'totalSpending': _round2(totalSpent),
      'isRepeatCustomer': orders.length >= 2,
      'isHighValueCustomer': totalSpent >= highValueThreshold,
      'addresses': addresses,
      'orders': orders,
      'payments': payments,
      'returns': returns,
    };
  }

  Future<Map<String, dynamic>> setCustomerActive({
    required int userId,
    required bool isActive,
  }) async {
    final res = await _db.execute(
      'SELECT id, role FROM users WHERE id = :id LIMIT 1',
      {'id': userId},
    );
    if (res.rows.isEmpty) {
      throw const ApiException(404, 'Customer not found.');
    }
    if (_str(res.rows.first.assoc(), 'role') != 'customer') {
      throw const ApiException(403, 'Cannot modify administrator accounts from Customer Management.');
    }
    await _db.execute(
      "UPDATE users SET is_active = :active WHERE id = :id AND role = 'customer'",
      {'active': isActive ? 1 : 0, 'id': userId},
    );
    return getCustomerDetail(userId);
  }

  Future<Map<String, dynamic>> updateCustomerNotes({
    required int userId,
    required String adminNotes,
  }) async {
    final trimmed = adminNotes.trim();
    if (trimmed.length > 5000) {
      throw const ApiException(400, 'Customer notes must be at most 5000 characters.');
    }
    final res = await _db.execute(
      "SELECT id FROM users WHERE id = :id AND role = 'customer' LIMIT 1",
      {'id': userId},
    );
    if (res.rows.isEmpty) {
      throw const ApiException(404, 'Customer not found.');
    }
    await _db.execute(
      "UPDATE users SET admin_notes = :notes WHERE id = :id AND role = 'customer'",
      {'notes': trimmed.isEmpty ? null : trimmed, 'id': userId},
    );
    return getCustomerDetail(userId);
  }

  /// Exports permitted customer fields only (no password hashes, tokens, or payment details).
  Future<String> exportCustomersCsv({
    String? search,
    String? status,
    String? segment,
    String? startDate,
    String? endDate,
  }) async {
    final res = await listCustomers(
      pagination: const PaginationParams(page: 1, pageSize: 10000),
      search: search,
      status: status,
      segment: segment,
      startDate: startDate,
      endDate: endDate,
    );
    String esc(Object? v) {
      final s = (v ?? '').toString();
      if (s.contains(',') || s.contains('"') || s.contains('\n') || s.contains('\r')) {
        return '"${s.replaceAll('"', '""')}"';
      }
      return s;
    }

    final sb = StringBuffer();
    sb.writeln('customerId,fullName,email,phone,registeredAt,totalOrders,totalSpending,repeatCustomer,highValueCustomer,status');
    for (final c in res.items) {
      sb.writeln([
        esc(c['id']),
        esc(c['fullName']),
        esc(c['email']),
        esc(c['phone'] ?? ''),
        esc(c['createdAt']),
        esc(c['totalOrders']),
        esc(c['totalSpending']),
        esc(c['isRepeatCustomer']),
        esc(c['isHighValueCustomer']),
        esc(c['status']),
      ].join(','));
    }
    return sb.toString();
  }
}
