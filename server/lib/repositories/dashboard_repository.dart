import 'package:mysql_client_plus/exception.dart';

import '../db/database_service.dart';
import '../utils/json_response.dart';

/// Resolved date window and equivalent previous comparison period.
class DashboardDateRange {
  const DashboardDateRange({
    required this.key,
    required this.label,
    required this.start,
    required this.endExclusive,
    required this.prevStart,
    required this.prevEndExclusive,
    required this.startDateStr,
    required this.endDateStr,
  });

  final String key;
  final String label;
  final DateTime start;
  final DateTime endExclusive;
  final DateTime prevStart;
  final DateTime prevEndExclusive;
  final String startDateStr;
  final String endDateStr;

  static String _fmtDate(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y-$m-$day';
  }

  static String _fmtSql(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    final h = d.hour.toString().padLeft(2, '0');
    final min = d.minute.toString().padLeft(2, '0');
    final s = d.second.toString().padLeft(2, '0');
    return '$y-$m-$day $h:$min:$s';
  }

  String get startSql => _fmtSql(start);
  String get endSql => _fmtSql(endExclusive);
  String get prevStartSql => _fmtSql(prevStart);
  String get prevEndSql => _fmtSql(prevEndExclusive);

  Map<String, dynamic> toJson() => {
        'range': key,
        'label': label,
        'startDate': startDateStr,
        'endDate': endDateStr,
        'prevStartDate': _fmtDate(prevStart),
        'prevEndDate': _fmtDate(prevEndExclusive.subtract(const Duration(days: 1))),
      };

  static DateTime _parseDateOnly(String raw, String field) {
    final trimmed = raw.trim();
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(trimmed)) {
      throw ApiException(400, '"$field" must use YYYY-MM-DD format.');
    }
    final parsed = DateTime.tryParse(trimmed);
    if (parsed == null) {
      throw ApiException(400, '"$field" is not a valid calendar date.');
    }
    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  static DashboardDateRange resolve({
    String? rangeKey,
    String? startDateRaw,
    String? endDateRaw,
    DateTime? nowOverride,
  }) {
    final now = nowOverride ?? DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final tomorrowStart = todayStart.add(const Duration(days: 1));
    final key = (rangeKey ?? '30d').trim().toLowerCase();

    DateTime? parsedStartInput;
    DateTime? parsedEndInput;
    if (startDateRaw != null && startDateRaw.trim().isNotEmpty) {
      parsedStartInput = _parseDateOnly(startDateRaw, 'startDate');
    }
    if (endDateRaw != null && endDateRaw.trim().isNotEmpty) {
      parsedEndInput = _parseDateOnly(endDateRaw, 'endDate');
    }
    if (parsedStartInput != null &&
        parsedEndInput != null &&
        parsedStartInput.isAfter(parsedEndInput)) {
      throw const ApiException(
        400,
        '"startDate" cannot be after "endDate".',
      );
    }

    DateTime start;
    DateTime endExclusive;
    DateTime prevStart;
    DateTime prevEndExclusive;
    String label;

    switch (key) {
      case 'today':
        start = todayStart;
        endExclusive = tomorrowStart;
        prevStart = todayStart.subtract(const Duration(days: 1));
        prevEndExclusive = todayStart;
        label = 'Today';
        break;
      case 'yesterday':
        start = todayStart.subtract(const Duration(days: 1));
        endExclusive = todayStart;
        prevStart = todayStart.subtract(const Duration(days: 2));
        prevEndExclusive = start;
        label = 'Yesterday';
        break;
      case '7d':
        start = todayStart.subtract(const Duration(days: 6));
        endExclusive = tomorrowStart;
        prevStart = start.subtract(const Duration(days: 7));
        prevEndExclusive = start;
        label = 'Last 7 days';
        break;
      case '30d':
        start = todayStart.subtract(const Duration(days: 29));
        endExclusive = tomorrowStart;
        prevStart = start.subtract(const Duration(days: 30));
        prevEndExclusive = start;
        label = 'Last 30 days';
        break;
      case 'month':
        start = DateTime(now.year, now.month, 1);
        endExclusive = tomorrowStart;
        final daysSoFar = endExclusive.difference(start).inDays;
        prevStart = DateTime(now.year, now.month - 1, 1);
        prevEndExclusive = prevStart.add(Duration(days: daysSoFar));
        label = 'This month';
        break;
      case 'year':
        start = DateTime(now.year, 1, 1);
        endExclusive = tomorrowStart;
        prevStart = DateTime(now.year - 1, 1, 1);
        prevEndExclusive = DateTime(now.year - 1, now.month, now.day)
            .add(const Duration(days: 1));
        label = 'This year';
        break;
      case 'custom':
        if (parsedStartInput == null || parsedEndInput == null) {
          throw const ApiException(
            400,
            'Custom date range requires both "startDate" and "endDate".',
          );
        }
        start = parsedStartInput;
        final endInclusive = parsedEndInput;
        endExclusive = endInclusive.add(const Duration(days: 1));
        final spanDays = endExclusive.difference(start).inDays;
        if (spanDays > 731) {
          throw const ApiException(
            400,
            'Custom date range cannot exceed 2 years.',
          );
        }
        prevStart = start.subtract(Duration(days: spanDays));
        prevEndExclusive = start;
        label = '${_fmtDate(start)} to ${_fmtDate(endInclusive)}';
        break;
      default:
        throw ApiException(
          400,
          'Unsupported range "$rangeKey". Use today, yesterday, 7d, 30d, month, year, or custom.',
        );
    }

    return DashboardDateRange(
      key: key,
      label: label,
      start: start,
      endExclusive: endExclusive,
      prevStart: prevStart,
      prevEndExclusive: prevEndExclusive,
      startDateStr: _fmtDate(start),
      endDateStr: _fmtDate(endExclusive.subtract(const Duration(days: 1))),
    );
  }
}

/// Read-only MySQL analytics repository powering `/api/admin/dashboard`.
///
/// Guarantees:
///   - 100% parameterized SQL queries (`:name` placeholders).
///   - Excludes `cancelled` and fully `refunded` orders from gross sales.
///   - Subtracts partial `processed` refunds attached to active orders without double-counting.
///   - Returns real database rows only (no hardcoded or dummy statistics).
class DashboardRepository {
  const DashboardRepository(this._db);

  final DatabaseService _db;

  static const int lowStockThreshold = 5;

  double _num(Map<String, dynamic> m, String key, [double fallback = 0]) =>
      m[key] == null ? fallback : (double.tryParse(m[key].toString()) ?? fallback);

  int _int(Map<String, dynamic> m, String key, [int fallback = 0]) =>
      m[key] == null ? fallback : (int.tryParse(m[key].toString()) ?? fallback);

  String _str(Map<String, dynamic> m, String key, [String fallback = '']) =>
      m[key] == null ? fallback : m[key].toString();

  double _round2(double v) => (v * 100).roundToDouble() / 100.0;

  double? _percentChange(num current, num previous) {
    if (previous == 0) {
      return current == 0 ? 0.0 : null; // null lets UI show "New" instead of misleading 100%.
    }
    return _round2(((current - previous) / previous) * 100.0);
  }

  Future<Map<String, dynamic>> buildDashboard({
    required DashboardDateRange range,
    required String currencySymbol,
  }) async {
    try {
      final periodParams = {
        'start': range.startSql,
        'end': range.endSql,
      };
      final prevParams = {
        'start': range.prevStartSql,
        'end': range.prevEndSql,
      };

      // 1. Period order & revenue aggregates (current + previous).
      final curOrderAgg = await _fetchOrderMetrics(periodParams);
      final prevOrderAgg = await _fetchOrderMetrics(prevParams);

      // 2. Customer counts (new in period vs prev, plus total all-time).
      final curNewCust = await _countNewCustomers(periodParams);
      final prevNewCust = await _countNewCustomers(prevParams);
      final totalCustomersRes = await _db.execute(
        "SELECT COUNT(*) AS c FROM users WHERE role = 'customer'",
      );
      final totalCustomers = _int(totalCustomersRes.rows.first.assoc(), 'c');

      // 3. Product & inventory snapshot (current live state).
      final prodRes = await _db.execute(
        '''
        SELECT
          COUNT(*) AS total_products,
          SUM(CASE WHEN is_active = TRUE THEN 1 ELSE 0 END) AS active_products
        FROM products
        ''',
      );
      final prodRow = prodRes.rows.first.assoc();
      final totalProducts = _int(prodRow, 'total_products');
      final activeProducts = _int(prodRow, 'active_products');

      final invRes = await _db.execute(
        '''
        SELECT
          SUM(CASE WHEN v.stock_qty > 0 AND v.stock_qty <= :lowThresh THEN 1 ELSE 0 END) AS low_stock_variants,
          SUM(CASE WHEN v.stock_qty = 0 THEN 1 ELSE 0 END) AS out_of_stock_variants,
          COUNT(DISTINCT CASE WHEN v.stock_qty > 0 AND v.stock_qty <= :lowThresh THEN v.product_id END) AS low_stock_products,
          COUNT(DISTINCT CASE WHEN v.stock_qty = 0 THEN v.product_id END) AS out_of_stock_products
        FROM product_variants v
        JOIN products p ON p.id = v.product_id
        WHERE p.is_active = TRUE AND v.is_active = TRUE
        ''',
        {'lowThresh': lowStockThreshold},
      );
      final invRow = invRes.rows.first.assoc();

      // 4. Pending return requests (current queue + period count).
      final pendingReturnsRes = await _db.execute(
        "SELECT COUNT(*) AS c FROM returns WHERE status = 'requested'",
      );
      final pendingReturns = _int(pendingReturnsRes.rows.first.assoc(), 'c');

      // 5. All-time order status distribution for selected period.
      final statusDistRes = await _db.execute(
        '''
        SELECT status, COUNT(*) AS cnt, COALESCE(SUM(total_amount), 0) AS total
        FROM orders
        WHERE created_at >= :start AND created_at < :end
        GROUP BY status
        ORDER BY cnt DESC
        ''',
        periodParams,
      );
      final statusDistribution = statusDistRes.rows.map((row) {
        final m = row.assoc();
        return {
          'status': _str(m, 'status'),
          'count': _int(m, 'cnt'),
          'total': _round2(_num(m, 'total')),
        };
      }).toList();

      // 6. Daily sales & revenue series (excludes cancelled/refunded orders, subtracts partial processed refunds).
      final dailySalesRes = await _db.execute(
        '''
        SELECT
          DATE(o.created_at) AS bucket,
          COUNT(DISTINCT o.id) AS orders_count,
          COALESCE(SUM(CASE WHEN o.status NOT IN ('cancelled', 'refunded') THEN o.total_amount ELSE 0 END), 0) AS gross_sales
        FROM orders o
        WHERE o.created_at >= :start AND o.created_at < :end
        GROUP BY DATE(o.created_at)
        ORDER BY bucket ASC
        ''',
        periodParams,
      );
      final dailyRefundsRes = await _db.execute(
        '''
        SELECT DATE(r.processed_at) AS bucket, COALESCE(SUM(r.amount), 0) AS refund_total
        FROM refunds r
        JOIN orders o ON o.id = r.order_id
        WHERE r.status = 'processed'
          AND o.status NOT IN ('cancelled', 'refunded')
          AND r.processed_at >= :start AND r.processed_at < :end
        GROUP BY DATE(r.processed_at)
        ''',
        periodParams,
      );
      final dailyRefundMap = <String, double>{};
      for (final row in dailyRefundsRes.rows) {
        final m = row.assoc();
        dailyRefundMap[_str(m, 'bucket')] = _num(m, 'refund_total');
      }
      final dailySales = dailySalesRes.rows.map((row) {
        final m = row.assoc();
        final bucket = _str(m, 'bucket');
        final gross = _num(m, 'gross_sales');
        final refAmt = dailyRefundMap[bucket] ?? 0.0;
        return {
          'date': bucket,
          'orders': _int(m, 'orders_count'),
          'grossSales': _round2(gross),
          'refunds': _round2(refAmt),
          'netRevenue': _round2(gross - refAmt),
        };
      }).toList();

      // 7. Monthly sales series (last 12 months ending at range.endExclusive for trend context).
      final yearStart = DateTime(range.endExclusive.year, range.endExclusive.month - 11, 1);
      final monthlyParams = {
        'start': DashboardDateRange._fmtSql(yearStart),
        'end': range.endSql,
      };
      final monthlyRes = await _db.execute(
        '''
        SELECT
          DATE_FORMAT(o.created_at, '%Y-%m') AS month_key,
          COUNT(DISTINCT o.id) AS orders_count,
          COALESCE(SUM(CASE WHEN o.status NOT IN ('cancelled', 'refunded') THEN o.total_amount ELSE 0 END), 0) AS gross_sales
        FROM orders o
        WHERE o.created_at >= :start AND o.created_at < :end
        GROUP BY DATE_FORMAT(o.created_at, '%Y-%m')
        ORDER BY month_key ASC
        ''',
        monthlyParams,
      );
      final monthlyRefundsRes = await _db.execute(
        '''
        SELECT DATE_FORMAT(r.processed_at, '%Y-%m') AS month_key, COALESCE(SUM(r.amount), 0) AS refund_total
        FROM refunds r
        JOIN orders o ON o.id = r.order_id
        WHERE r.status = 'processed'
          AND o.status NOT IN ('cancelled', 'refunded')
          AND r.processed_at >= :start AND r.processed_at < :end
        GROUP BY DATE_FORMAT(r.processed_at, '%Y-%m')
        ''',
        monthlyParams,
      );
      final monthlyRefundMap = <String, double>{};
      for (final row in monthlyRefundsRes.rows) {
        final m = row.assoc();
        monthlyRefundMap[_str(m, 'month_key')] = _num(m, 'refund_total');
      }
      final monthlySales = monthlyRes.rows.map((row) {
        final m = row.assoc();
        final mk = _str(m, 'month_key');
        final gross = _num(m, 'gross_sales');
        final refAmt = monthlyRefundMap[mk] ?? 0.0;
        return {
          'month': mk,
          'orders': _int(m, 'orders_count'),
          'grossSales': _round2(gross),
          'refunds': _round2(refAmt),
          'netRevenue': _round2(gross - refAmt),
        };
      }).toList();

      // 8. Category-wise sales (excludes cancelled & refunded orders).
      final catSalesRes = await _db.execute(
        '''
        SELECT
          COALESCE(c.slug, 'uncategorized') AS category_slug,
          COALESCE(c.name, 'Uncategorized') AS category_name,
          COALESCE(SUM(oi.quantity), 0) AS units_sold,
          COALESCE(SUM(oi.line_total), 0) AS revenue
        FROM order_items oi
        JOIN orders o ON o.id = oi.order_id
        LEFT JOIN products p ON p.id = oi.product_id
        LEFT JOIN categories c ON c.id = p.category_id
        WHERE o.created_at >= :start AND o.created_at < :end
          AND o.status NOT IN ('cancelled', 'refunded')
        GROUP BY c.id, c.slug, c.name
        ORDER BY revenue DESC, units_sold DESC
        ''',
        periodParams,
      );
      final categorySales = catSalesRes.rows.map((row) {
        final m = row.assoc();
        return {
          'slug': _str(m, 'category_slug'),
          'name': _str(m, 'category_name'),
          'unitsSold': _int(m, 'units_sold'),
          'revenue': _round2(_num(m, 'revenue')),
        };
      }).toList();

      // 9. Customer growth series (new customer registrations per day in range).
      final custGrowthRes = await _db.execute(
        '''
        SELECT DATE(created_at) AS bucket, COUNT(*) AS new_customers
        FROM users
        WHERE role = 'customer'
          AND created_at >= :start AND created_at < :end
        GROUP BY DATE(created_at)
        ORDER BY bucket ASC
        ''',
        periodParams,
      );
      final customerGrowth = custGrowthRes.rows.map((row) {
        final m = row.assoc();
        return {
          'date': _str(m, 'bucket'),
          'count': _int(m, 'new_customers'),
        };
      }).toList();

      // 10. Best-selling products (overall in selected range, excludes cancelled/refunded).
      final bestSellersRes = await _db.execute(
        '''
        SELECT
          COALESCE(p.id, 0) AS product_id,
          COALESCE(p.slug, oi.sku_snapshot) AS slug,
          oi.product_name,
          COALESCE(c.slug, 'other') AS category_slug,
          COALESCE(c.name, 'Other') AS category_name,
          SUM(oi.quantity) AS units_sold,
          SUM(oi.line_total) AS revenue
        FROM order_items oi
        JOIN orders o ON o.id = oi.order_id
        LEFT JOIN products p ON p.id = oi.product_id
        LEFT JOIN categories c ON c.id = p.category_id
        WHERE o.created_at >= :start AND o.created_at < :end
          AND o.status NOT IN ('cancelled', 'refunded')
        GROUP BY p.id, p.slug, oi.product_name, c.slug, c.name, oi.sku_snapshot
        ORDER BY units_sold DESC, revenue DESC
        LIMIT 8
        ''',
        periodParams,
      );
      final bestSellingProducts = bestSellersRes.rows.map((row) {
        final m = row.assoc();
        return {
          'productId': _int(m, 'product_id'),
          'slug': _str(m, 'slug'),
          'name': _str(m, 'product_name'),
          'categorySlug': _str(m, 'category_slug'),
          'categoryName': _str(m, 'category_name'),
          'unitsSold': _int(m, 'units_sold'),
          'revenue': _round2(_num(m, 'revenue')),
        };
      }).toList();

      // 11. Top-selling dresses & watches (explicit split for Hollin domain).
      final topDresses = await _fetchTopByCategory('dresses', periodParams);
      final topWatches = await _fetchTopByCategory('watches', periodParams);

      // 12. Recent orders (latest 8 across all time).
      final recentOrdersRes = await _db.execute(
        '''
        SELECT
          o.id, o.order_number, o.status, o.total_amount, o.currency_code,
          o.shipping_name, o.created_at,
          u.email AS customer_email,
          p.method AS payment_method,
          p.status AS payment_status
        FROM orders o
        LEFT JOIN users u ON u.id = o.user_id
        LEFT JOIN payments p ON p.order_id = o.id
        ORDER BY o.created_at DESC, o.id DESC
        LIMIT 8
        ''',
      );
      final recentOrders = recentOrdersRes.rows.map((row) {
        final m = row.assoc();
        return {
          'id': _int(m, 'id'),
          'orderNumber': _str(m, 'order_number'),
          'status': _str(m, 'status'),
          'totalAmount': _round2(_num(m, 'total_amount')),
          'customerName': _str(m, 'shipping_name'),
          'customerEmail': _str(m, 'customer_email'),
          'paymentMethod': _str(m, 'payment_method', 'cod'),
          'paymentStatus': _str(m, 'payment_status', 'pending'),
          'createdAt': _str(m, 'created_at'),
        };
      }).toList();

      // 13. Recently registered customers (latest 6).
      final recentCustRes = await _db.execute(
        '''
        SELECT
          u.id, u.full_name, u.email, u.is_active, u.created_at,
          COUNT(DISTINCT o.id) AS orders_count,
          COALESCE(SUM(CASE WHEN o.status NOT IN ('cancelled', 'refunded') THEN o.total_amount ELSE 0 END), 0) AS total_spent
        FROM users u
        LEFT JOIN orders o ON o.user_id = u.id
        WHERE u.role = 'customer'
        GROUP BY u.id, u.full_name, u.email, u.is_active, u.created_at
        ORDER BY u.created_at DESC, u.id DESC
        LIMIT 6
        ''',
      );
      final recentCustomers = recentCustRes.rows.map((row) {
        final m = row.assoc();
        return {
          'id': _int(m, 'id'),
          'fullName': _str(m, 'full_name'),
          'email': _str(m, 'email'),
          'isActive': _str(m, 'is_active') == '1',
          'ordersCount': _int(m, 'orders_count'),
          'totalSpent': _round2(_num(m, 'total_spent')),
          'createdAt': _str(m, 'created_at'),
        };
      }).toList();

      // 14. Low-stock & out-of-stock variant alerts (top 10 most urgent active variants).
      final alertsRes = await _db.execute(
        '''
        SELECT
          v.id AS variant_id, v.product_id, v.sku, v.size, v.colour, v.stock_qty,
          p.slug AS product_slug, p.name AS product_name,
          c.name AS category_name
        FROM product_variants v
        JOIN products p ON p.id = v.product_id
        JOIN categories c ON c.id = p.category_id
        WHERE p.is_active = TRUE AND v.is_active = TRUE AND v.stock_qty <= :lowThresh
        ORDER BY v.stock_qty ASC, v.updated_at DESC
        LIMIT 10
        ''',
        {'lowThresh': lowStockThreshold},
      );
      final lowStockAlerts = alertsRes.rows.map((row) {
        final m = row.assoc();
        return {
          'variantId': _int(m, 'variant_id'),
          'productId': _int(m, 'product_id'),
          'productSlug': _str(m, 'product_slug'),
          'productName': _str(m, 'product_name'),
          'categoryName': _str(m, 'category_name'),
          'sku': _str(m, 'sku'),
          'size': _str(m, 'size'),
          'colour': _str(m, 'colour'),
          'stockQty': _int(m, 'stock_qty'),
        };
      }).toList();

      return {
        'currencySymbol': currencySymbol,
        'dateRange': range.toJson(),
        'lowStockThreshold': lowStockThreshold,
        'summary': {
          'totalRevenue': {
            'value': curOrderAgg.netRevenue,
            'previous': prevOrderAgg.netRevenue,
            'changePct': _percentChange(curOrderAgg.netRevenue, prevOrderAgg.netRevenue),
            'grossSales': curOrderAgg.grossSales,
            'refundsDeducted': curOrderAgg.partialRefunds,
            'allRefundsProcessed': curOrderAgg.allRefunds,
          },
          'totalOrders': {
            'value': curOrderAgg.totalOrders,
            'previous': prevOrderAgg.totalOrders,
            'changePct': _percentChange(curOrderAgg.totalOrders, prevOrderAgg.totalOrders),
          },
          'totalCustomers': {
            'value': totalCustomers,
            'newInPeriod': curNewCust,
            'previousNew': prevNewCust,
            'changePct': _percentChange(curNewCust, prevNewCust),
          },
          'totalProducts': {
            'value': activeProducts,
            'totalAll': totalProducts,
            'inactive': totalProducts - activeProducts,
          },
          'pendingOrders': {
            'value': curOrderAgg.pendingOrders,
            'previous': prevOrderAgg.pendingOrders,
            'changePct': _percentChange(curOrderAgg.pendingOrders, prevOrderAgg.pendingOrders),
          },
          'completedOrders': {
            'value': curOrderAgg.completedOrders,
            'previous': prevOrderAgg.completedOrders,
            'changePct': _percentChange(curOrderAgg.completedOrders, prevOrderAgg.completedOrders),
          },
          'cancelledOrders': {
            'value': curOrderAgg.cancelledOrders,
            'previous': prevOrderAgg.cancelledOrders,
            'changePct': _percentChange(curOrderAgg.cancelledOrders, prevOrderAgg.cancelledOrders),
          },
          'lowStockProducts': {
            'value': _int(invRow, 'low_stock_products'),
            'variants': _int(invRow, 'low_stock_variants'),
          },
          'outOfStockProducts': {
            'value': _int(invRow, 'out_of_stock_products'),
            'variants': _int(invRow, 'out_of_stock_variants'),
          },
          'pendingReturns': {
            'value': pendingReturns,
          },
        },
        'charts': {
          'revenueOverview': dailySales,
          'dailySales': dailySales,
          'monthlySales': monthlySales,
          'orderStatusDistribution': statusDistribution,
          'categorySales': categorySales,
          'customerGrowth': customerGrowth,
          'bestSellingProducts': bestSellingProducts,
        },
        'tables': {
          'recentOrders': recentOrders,
          'recentCustomers': recentCustomers,
          'lowStockAlerts': lowStockAlerts,
          'topDresses': topDresses,
          'topWatches': topWatches,
        },
      };
    } on ApiException {
      rethrow;
    } on MySQLServerException {
      throw const ApiException(500, 'Failed to load dashboard metrics.');
    } on MySQLClientException {
      throw const ApiException(503, 'Database connection unavailable.');
    }
  }

  Future<
      ({
        int totalOrders,
        int pendingOrders,
        int completedOrders,
        int cancelledOrders,
        double grossSales,
        double partialRefunds,
        double allRefunds,
        double netRevenue,
      })> _fetchOrderMetrics(Map<String, dynamic> params) async {
    final res = await _db.execute(
      '''
      SELECT
        COUNT(*) AS total_orders,
        SUM(CASE WHEN status = 'pending' THEN 1 ELSE 0 END) AS pending_orders,
        SUM(CASE WHEN status = 'delivered' THEN 1 ELSE 0 END) AS completed_orders,
        SUM(CASE WHEN status = 'cancelled' THEN 1 ELSE 0 END) AS cancelled_orders,
        COALESCE(SUM(CASE WHEN status NOT IN ('cancelled', 'refunded') THEN total_amount ELSE 0 END), 0) AS gross_sales
      FROM orders
      WHERE created_at >= :start AND created_at < :end
      ''',
      params,
    );
    final m = res.rows.first.assoc();
    final grossSales = _num(m, 'gross_sales');

    final partialRefundRes = await _db.execute(
      '''
      SELECT COALESCE(SUM(r.amount), 0) AS total
      FROM refunds r
      JOIN orders o ON o.id = r.order_id
      WHERE r.status = 'processed'
        AND o.status NOT IN ('cancelled', 'refunded')
        AND r.processed_at >= :start AND r.processed_at < :end
      ''',
      params,
    );
    final partialRefunds = _num(partialRefundRes.rows.first.assoc(), 'total');

    final allRefundRes = await _db.execute(
      '''
      SELECT COALESCE(SUM(amount), 0) AS total
      FROM refunds
      WHERE status = 'processed'
        AND processed_at >= :start AND processed_at < :end
      ''',
      params,
    );
    final allRefunds = _num(allRefundRes.rows.first.assoc(), 'total');

    return (
      totalOrders: _int(m, 'total_orders'),
      pendingOrders: _int(m, 'pending_orders'),
      completedOrders: _int(m, 'completed_orders'),
      cancelledOrders: _int(m, 'cancelled_orders'),
      grossSales: _round2(grossSales),
      partialRefunds: _round2(partialRefunds),
      allRefunds: _round2(allRefunds),
      netRevenue: _round2(grossSales - partialRefunds),
    );
  }

  Future<int> _countNewCustomers(Map<String, dynamic> params) async {
    final res = await _db.execute(
      '''
      SELECT COUNT(*) AS c
      FROM users
      WHERE role = 'customer'
        AND created_at >= :start AND created_at < :end
      ''',
      params,
    );
    return _int(res.rows.first.assoc(), 'c');
  }

  Future<List<Map<String, dynamic>>> _fetchTopByCategory(
    String categorySlug,
    Map<String, dynamic> periodParams,
  ) async {
    final res = await _db.execute(
      '''
      SELECT
        COALESCE(p.id, 0) AS product_id,
        COALESCE(p.slug, oi.sku_snapshot) AS slug,
        oi.product_name,
        SUM(oi.quantity) AS units_sold,
        SUM(oi.line_total) AS revenue
      FROM order_items oi
      JOIN orders o ON o.id = oi.order_id
      JOIN products p ON p.id = oi.product_id
      JOIN categories c ON c.id = p.category_id
      WHERE c.slug = :catSlug
        AND o.created_at >= :start AND o.created_at < :end
        AND o.status NOT IN ('cancelled', 'refunded')
      GROUP BY p.id, p.slug, oi.product_name, oi.sku_snapshot
      ORDER BY units_sold DESC, revenue DESC
      LIMIT 5
      ''',
      {...periodParams, 'catSlug': categorySlug},
    );
    return res.rows.map((row) {
      final m = row.assoc();
      return {
        'productId': _int(m, 'product_id'),
        'slug': _str(m, 'slug'),
        'name': _str(m, 'product_name'),
        'unitsSold': _int(m, 'units_sold'),
        'revenue': _round2(_num(m, 'revenue')),
      };
    }).toList();
  }
}
