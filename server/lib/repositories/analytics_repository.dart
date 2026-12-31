import '../db/database_service.dart';
import 'dashboard_repository.dart';

/// Real MySQL analytics & reporting repository for Hollin Admin Panel.
class AnalyticsRepository {
  const AnalyticsRepository(this._db);

  final DatabaseService _db;

  double _d(Object? v) => double.tryParse((v ?? '0').toString()) ?? 0.0;
  int _i(Object? v) => int.tryParse((v ?? '0').toString()) ?? 0;

  double? _pctChange(double current, double previous) {
    if (previous == 0) {
      return current == 0 ? 0.0 : null;
    }
    return double.parse((((current - previous) / previous) * 100).toStringAsFixed(2));
  }

  Future<Map<String, dynamic>> getOverview({
    String? rangeKey,
    String? startDate,
    String? endDate,
  }) async {
    final range = DashboardDateRange.resolve(
      rangeKey: rangeKey,
      startDateRaw: startDate,
      endDateRaw: endDate,
    );

    final curSummary = await _fetchPeriodMetrics(range.startSql, range.endSql);
    final prevSummary = await _fetchPeriodMetrics(range.prevStartSql, range.prevEndSql);

    final dailySales = await _fetchSeries(
      range.startSql,
      range.endSql,
      "DATE_FORMAT(o.created_at, '%Y-%m-%d')",
    );
    final weeklySales = await _fetchSeries(
      range.startSql,
      range.endSql,
      "CONCAT(YEAR(o.created_at), '-W', LPAD(WEEK(o.created_at, 1), 2, '0'))",
    );
    final monthlySales = await _fetchMonthlySeries(range.startSql, range.endSql);
    final yearlyRevenue = await _fetchYearlySeries();

    final bestSelling = await _fetchProductSales(range.startSql, range.endSql, desc: true);
    final lowestSelling = await _fetchProductSales(range.startSql, range.endSql, desc: false);
    final categoryPerf = await _fetchCategoryPerformance(range.startSql, range.endSql);
    final customerGrowth = await _fetchCustomerGrowth(range.startSql, range.endSql);
    final paymentDist = await _fetchPaymentDistribution(range.startSql, range.endSql);
    final inventoryVal = await _fetchInventoryValuation();
    final couponPerf = await _fetchCouponPerformance(range.startSql, range.endSql);

    final curOrders = _i(curSummary['totalOrders']);
    final prevOrders = _i(prevSummary['totalOrders']);
    final curRev = _d(curSummary['netRevenue']);
    final prevRev = _d(prevSummary['netRevenue']);
    final curAov = _d(curSummary['avgOrderValue']);
    final prevAov = _d(prevSummary['avgOrderValue']);
    final curCancelRate = _d(curSummary['cancellationRate']);
    final prevCancelRate = _d(prevSummary['cancellationRate']);
    final curReturnRate = _d(curSummary['returnRate']);
    final prevReturnRate = _d(prevSummary['returnRate']);
    final curRepeatRate = _d(curSummary['repeatCustomerRate']);
    final prevRepeatRate = _d(prevSummary['repeatCustomerRate']);

    return {
      'dateRange': range.toJson(),
      'dataSufficiency': {
        'hasOrders': curOrders > 0,
        'hasComparisonData': prevOrders > 0,
        'hasCostData': inventoryVal['hasCostData'] == true,
        'hasCouponUsage': couponPerf.isNotEmpty,
        'hasPaymentData': paymentDist.isNotEmpty,
        'note': curOrders == 0
            ? 'No orders recorded in this period. Charts reflect live database totals.'
            : (prevOrders == 0
                ? 'Insufficient previous-period data for percentage comparisons.'
                : null),
      },
      'kpis': {
        'netRevenue': {
          'value': curRev,
          'previous': prevRev,
          'changePct': _pctChange(curRev, prevRev),
        },
        'grossSales': {
          'value': _d(curSummary['grossSales']),
          'previous': _d(prevSummary['grossSales']),
          'changePct': _pctChange(_d(curSummary['grossSales']), _d(prevSummary['grossSales'])),
        },
        'totalOrders': {
          'value': curOrders,
          'previous': prevOrders,
          'changePct': _pctChange(curOrders.toDouble(), prevOrders.toDouble()),
        },
        'avgOrderValue': {
          'value': curAov,
          'previous': prevAov,
          'changePct': _pctChange(curAov, prevAov),
        },
        'repeatCustomerRate': {
          'value': curRepeatRate,
          'previous': prevRepeatRate,
          'changePct': _pctChange(curRepeatRate, prevRepeatRate),
        },
        'cancellationRate': {
          'value': curCancelRate,
          'previous': prevCancelRate,
          'changePct': _pctChange(curCancelRate, prevCancelRate),
        },
        'returnRate': {
          'value': curReturnRate,
          'previous': prevReturnRate,
          'changePct': _pctChange(curReturnRate, prevReturnRate),
        },
        'totalDiscounts': {
          'value': _d(curSummary['totalDiscounts']),
          'previous': _d(prevSummary['totalDiscounts']),
          'changePct': _pctChange(_d(curSummary['totalDiscounts']), _d(prevSummary['totalDiscounts'])),
        },
      },
      'series': {
        'dailySales': dailySales,
        'weeklySales': weeklySales,
        'monthlySales': monthlySales,
        'yearlyRevenue': yearlyRevenue,
        'customerGrowth': customerGrowth,
      },
      'breakdowns': {
        'bestSellingProducts': bestSelling,
        'lowestSellingProducts': lowestSelling,
        'categoryPerformance': categoryPerf,
        'paymentMethodDistribution': paymentDist,
        'inventoryValuation': inventoryVal,
        'couponPerformance': couponPerf,
      },
    };
  }

  Future<Map<String, dynamic>> _fetchPeriodMetrics(String startSql, String endSql) async {
    final res = await _db.execute(
      '''
      SELECT
        COUNT(*) AS total_orders,
        COALESCE(SUM(CASE WHEN status <> 'cancelled' THEN total_amount ELSE 0 END), 0) AS gross_sales,
        COALESCE(SUM(CASE WHEN status = 'cancelled' THEN 1 ELSE 0 END), 0) AS cancelled_orders,
        COALESCE(SUM(CASE WHEN status = 'returned' THEN 1 ELSE 0 END), 0) AS returned_orders,
        COALESCE(SUM(CASE WHEN status <> 'cancelled' THEN discount_amount ELSE 0 END), 0) AS total_discounts,
        COUNT(DISTINCT CASE WHEN status <> 'cancelled' THEN user_id END) AS unique_buyers
      FROM orders
      WHERE created_at >= :startSql AND created_at < :endSql
      ''',
      {'startSql': startSql, 'endSql': endSql},
    );
    final row = res.rows.first.assoc();

    final refundRes = await _db.execute(
      '''
      SELECT COALESCE(SUM(amount), 0) AS refunded_amount
      FROM refunds
      WHERE status IN ('processed', 'completed', 'succeeded')
        AND created_at >= :startSql AND created_at < :endSql
      ''',
      {'startSql': startSql, 'endSql': endSql},
    );
    final refunded = _d(refundRes.rows.first.colByName('refunded_amount'));

    final repeatRes = await _db.execute(
      '''
      SELECT COUNT(*) AS repeat_buyers
      FROM (
        SELECT user_id
        FROM orders
        WHERE status <> 'cancelled'
          AND created_at >= :startSql AND created_at < :endSql
        GROUP BY user_id
        HAVING COUNT(*) >= 2
      ) t
      ''',
      {'startSql': startSql, 'endSql': endSql},
    );
    final repeatBuyers = _i(repeatRes.rows.first.colByName('repeat_buyers'));

    final returnReqRes = await _db.execute(
      '''
      SELECT COUNT(*) AS return_requests
      FROM returns
      WHERE created_at >= :startSql AND created_at < :endSql
      ''',
      {'startSql': startSql, 'endSql': endSql},
    );
    final returnRequests = _i(returnReqRes.rows.first.colByName('return_requests'));

    final totalOrders = _i(row['total_orders']);
    final cancelled = _i(row['cancelled_orders']);
    final returned = _i(row['returned_orders']);
    final validOrders = (totalOrders - cancelled).clamp(0, totalOrders);
    final grossSales = _d(row['gross_sales']);
    final netRevenue = (grossSales - refunded).clamp(0.0, double.infinity);
    final uniqueBuyers = _i(row['unique_buyers']);

    return {
      'totalOrders': totalOrders,
      'validOrders': validOrders,
      'grossSales': double.parse(grossSales.toStringAsFixed(2)),
      'refundedAmount': double.parse(refunded.toStringAsFixed(2)),
      'netRevenue': double.parse(netRevenue.toStringAsFixed(2)),
      'totalDiscounts': double.parse(_d(row['total_discounts']).toStringAsFixed(2)),
      'avgOrderValue': validOrders > 0 ? double.parse((grossSales / validOrders).toStringAsFixed(2)) : 0.0,
      'cancellationRate': totalOrders > 0 ? double.parse(((cancelled / totalOrders) * 100).toStringAsFixed(2)) : 0.0,
      'returnRate': validOrders > 0 ? double.parse((((returned > returnRequests ? returned : returnRequests) / validOrders) * 100).toStringAsFixed(2)) : 0.0,
      'repeatCustomerRate': uniqueBuyers > 0 ? double.parse(((repeatBuyers / uniqueBuyers) * 100).toStringAsFixed(2)) : 0.0,
    };
  }

  Future<List<Map<String, dynamic>>> _fetchSeries(
    String startSql,
    String endSql,
    String bucketExpr,
  ) async {
    final res = await _db.execute(
      '''
      SELECT
        $bucketExpr AS bucket,
        COUNT(*) AS orders,
        COALESCE(SUM(CASE WHEN o.status <> 'cancelled' THEN o.total_amount ELSE 0 END), 0) AS revenue
      FROM orders o
      WHERE o.created_at >= :startSql AND o.created_at < :endSql
      GROUP BY bucket
      ORDER BY bucket ASC
      ''',
      {'startSql': startSql, 'endSql': endSql},
    );
    return [
      for (final row in res.rows)
        {
          'label': row.colByName('bucket')?.toString() ?? '',
          'orders': _i(row.colByName('orders')),
          'revenue': double.parse(_d(row.colByName('revenue')).toStringAsFixed(2)),
        },
    ];
  }

  Future<List<Map<String, dynamic>>> _fetchMonthlySeries(String startSql, String endSql) async {
    return _fetchSeries(startSql, endSql, "DATE_FORMAT(o.created_at, '%Y-%m')");
  }

  Future<List<Map<String, dynamic>>> _fetchYearlySeries() async {
    final res = await _db.execute(
      '''
      SELECT
        YEAR(created_at) AS yr,
        COUNT(*) AS orders,
        COALESCE(SUM(CASE WHEN status <> 'cancelled' THEN total_amount ELSE 0 END), 0) AS revenue
      FROM orders
      GROUP BY YEAR(created_at)
      ORDER BY yr ASC
      ''',
    );
    return [
      for (final row in res.rows)
        {
          'label': row.colByName('yr')?.toString() ?? '',
          'orders': _i(row.colByName('orders')),
          'revenue': double.parse(_d(row.colByName('revenue')).toStringAsFixed(2)),
        },
    ];
  }

  Future<List<Map<String, dynamic>>> _fetchProductSales(
    String startSql,
    String endSql, {
    required bool desc,
  }) async {
    final orderDir = desc ? 'DESC' : 'ASC';
    final res = await _db.execute(
      '''
      SELECT
        p.id,
        p.name,
        p.slug,
        COALESCE(SUM(CASE WHEN o.id IS NOT NULL AND o.status <> 'cancelled' THEN oi.quantity ELSE 0 END), 0) AS units_sold,
        COALESCE(SUM(CASE WHEN o.id IS NOT NULL AND o.status <> 'cancelled' THEN oi.line_total ELSE 0 END), 0) AS revenue
      FROM products p
      LEFT JOIN product_variants pv ON pv.product_id = p.id
      LEFT JOIN order_items oi ON oi.variant_id = pv.id
      LEFT JOIN orders o
        ON o.id = oi.order_id
       AND o.created_at >= :startSql
       AND o.created_at < :endSql
      WHERE p.is_active = 1
      GROUP BY p.id, p.name, p.slug
      ORDER BY units_sold $orderDir, revenue $orderDir, p.name ASC
      LIMIT 8
      ''',
      {'startSql': startSql, 'endSql': endSql},
    );
    return [
      for (final row in res.rows)
        {
          'productId': _i(row.colByName('id')),
          'name': row.colByName('name')?.toString() ?? '',
          'slug': row.colByName('slug')?.toString() ?? '',
          'unitsSold': _i(row.colByName('units_sold')),
          'revenue': double.parse(_d(row.colByName('revenue')).toStringAsFixed(2)),
        },
    ];
  }

  Future<List<Map<String, dynamic>>> _fetchCategoryPerformance(
    String startSql,
    String endSql,
  ) async {
    final res = await _db.execute(
      '''
      SELECT
        c.id,
        c.name,
        c.slug,
        COUNT(DISTINCT p.id) AS product_count,
        COALESCE(SUM(CASE WHEN o.id IS NOT NULL AND o.status <> 'cancelled' THEN oi.quantity ELSE 0 END), 0) AS units_sold,
        COALESCE(SUM(CASE WHEN o.id IS NOT NULL AND o.status <> 'cancelled' THEN oi.line_total ELSE 0 END), 0) AS revenue
      FROM categories c
      LEFT JOIN products p ON p.category_id = c.id
      LEFT JOIN product_variants pv ON pv.product_id = p.id
      LEFT JOIN order_items oi ON oi.variant_id = pv.id
      LEFT JOIN orders o
        ON o.id = oi.order_id
       AND o.created_at >= :startSql
       AND o.created_at < :endSql
      GROUP BY c.id, c.name, c.slug
      ORDER BY revenue DESC, c.name ASC
      ''',
      {'startSql': startSql, 'endSql': endSql},
    );
    return [
      for (final row in res.rows)
        {
          'categoryId': _i(row.colByName('id')),
          'name': row.colByName('name')?.toString() ?? '',
          'slug': row.colByName('slug')?.toString() ?? '',
          'productCount': _i(row.colByName('product_count')),
          'unitsSold': _i(row.colByName('units_sold')),
          'revenue': double.parse(_d(row.colByName('revenue')).toStringAsFixed(2)),
        },
    ];
  }

  Future<List<Map<String, dynamic>>> _fetchCustomerGrowth(
    String startSql,
    String endSql,
  ) async {
    final res = await _db.execute(
      '''
      SELECT
        DATE_FORMAT(created_at, '%Y-%m-%d') AS day_label,
        COUNT(*) AS new_customers
      FROM users
      WHERE role = 'customer'
        AND created_at >= :startSql AND created_at < :endSql
      GROUP BY day_label
      ORDER BY day_label ASC
      ''',
      {'startSql': startSql, 'endSql': endSql},
    );
    return [
      for (final row in res.rows)
        {
          'label': row.colByName('day_label')?.toString() ?? '',
          'newCustomers': _i(row.colByName('new_customers')),
        },
    ];
  }

  Future<List<Map<String, dynamic>>> _fetchPaymentDistribution(
    String startSql,
    String endSql,
  ) async {
    final res = await _db.execute(
      '''
      SELECT
        method,
        COUNT(*) AS tx_count,
        COALESCE(SUM(amount), 0) AS total_amount
      FROM payments
      WHERE created_at >= :startSql AND created_at < :endSql
      GROUP BY method
      ORDER BY total_amount DESC
      ''',
      {'startSql': startSql, 'endSql': endSql},
    );
    return [
      for (final row in res.rows)
        {
          'method': row.colByName('method')?.toString() ?? 'unknown',
          'count': _i(row.colByName('tx_count')),
          'amount': double.parse(_d(row.colByName('total_amount')).toStringAsFixed(2)),
        },
    ];
  }

  Future<Map<String, dynamic>> _fetchInventoryValuation() async {
    final res = await _db.execute(
      '''
      SELECT
        COUNT(*) AS total_variants,
        COALESCE(SUM(pv.stock_qty), 0) AS total_units,
        COALESCE(SUM(pv.stock_qty * COALESCE(pv.price_override, p.base_price)), 0) AS retail_value,
        SUM(CASE WHEN COALESCE(pv.cost_price, p.cost_price) IS NOT NULL THEN 1 ELSE 0 END) AS variants_with_cost,
        COALESCE(SUM(
          CASE WHEN COALESCE(pv.cost_price, p.cost_price) IS NOT NULL
            THEN pv.stock_qty * COALESCE(pv.cost_price, p.cost_price)
            ELSE 0
          END
        ), 0) AS cost_value
      FROM product_variants pv
      JOIN products p ON p.id = pv.product_id
      WHERE pv.is_active = 1 AND p.is_active = 1
      ''',
    );
    final row = res.rows.first.assoc();
    final withCost = _i(row['variants_with_cost']);
    final totalVariants = _i(row['total_variants']);
    final retailValue = _d(row['retail_value']);
    final costValue = _d(row['cost_value']);
    return {
      'totalVariants': totalVariants,
      'totalUnits': _i(row['total_units']),
      'retailValue': double.parse(retailValue.toStringAsFixed(2)),
      'variantsWithCost': withCost,
      'hasCostData': withCost > 0,
      'costValue': withCost > 0 ? double.parse(costValue.toStringAsFixed(2)) : null,
      'estimatedMargin': withCost > 0 && retailValue > 0
          ? double.parse((((retailValue - costValue) / retailValue) * 100).toStringAsFixed(2))
          : null,
    };
  }

  Future<List<Map<String, dynamic>>> _fetchCouponPerformance(
    String startSql,
    String endSql,
  ) async {
    final res = await _db.execute(
      '''
      SELECT
        c.id,
        c.code,
        c.discount_type,
        c.discount_value,
        c.used_count,
        COUNT(cu.id) AS period_redemptions,
        COALESCE(SUM(cu.discount_applied), 0) AS total_discount_given
      FROM coupons c
      LEFT JOIN coupon_usage cu
        ON cu.coupon_id = c.id
       AND cu.created_at >= :startSql
       AND cu.created_at < :endSql
      GROUP BY c.id, c.code, c.discount_type, c.discount_value, c.used_count
      ORDER BY period_redemptions DESC, c.used_count DESC, c.code ASC
      LIMIT 20
      ''',
      {'startSql': startSql, 'endSql': endSql},
    );
    return [
      for (final row in res.rows)
        {
          'couponId': _i(row.colByName('id')),
          'code': row.colByName('code')?.toString() ?? '',
          'discountType': row.colByName('discount_type')?.toString() ?? '',
          'discountValue': _d(row.colByName('discount_value')),
          'totalUsed': _i(row.colByName('used_count')),
          'periodRedemptions': _i(row.colByName('period_redemptions')),
          'discountGiven': double.parse(_d(row.colByName('total_discount_given')).toStringAsFixed(2)),
        },
    ];
  }

  /// Generates a clean CSV report string for the requested analytics window.
  String buildCsvReport(Map<String, dynamic> data) {
    String esc(Object? v) {
      final s = (v ?? '').toString().replaceAll('"', '""');
      return '"$s"';
    }

    final sb = StringBuffer();
    final dr = data['dateRange'] as Map<String, dynamic>? ?? const {};
    final kpis = data['kpis'] as Map<String, dynamic>? ?? const {};
    final breakdowns = data['breakdowns'] as Map<String, dynamic>? ?? const {};

    sb.writeln('Hollin Analytics Report');
    sb.writeln('Period,${esc(dr['label'])},${esc(dr['startDate'])},${esc(dr['endDate'])}');
    sb.writeln('');
    sb.writeln('KPI,Current,Previous,Change %');
    for (final entry in kpis.entries) {
      final m = entry.value as Map<String, dynamic>? ?? const {};
      sb.writeln('${esc(entry.key)},${esc(m['value'])},${esc(m['previous'])},${esc(m['changePct'] ?? 'N/A')}');
    }

    sb.writeln('');
    sb.writeln('Category Performance');
    sb.writeln('Category,Products,Units Sold,Revenue');
    for (final c in (breakdowns['categoryPerformance'] as List? ?? const [])) {
      if (c is Map) {
        sb.writeln('${esc(c['name'])},${esc(c['productCount'])},${esc(c['unitsSold'])},${esc(c['revenue'])}');
      }
    }

    sb.writeln('');
    sb.writeln('Best-Selling Products');
    sb.writeln('Product,SKU Slug,Units Sold,Revenue');
    for (final p in (breakdowns['bestSellingProducts'] as List? ?? const [])) {
      if (p is Map) {
        sb.writeln('${esc(p['name'])},${esc(p['slug'])},${esc(p['unitsSold'])},${esc(p['revenue'])}');
      }
    }

    sb.writeln('');
    sb.writeln('Payment Method Distribution');
    sb.writeln('Method,Transactions,Total Amount');
    for (final pm in (breakdowns['paymentMethodDistribution'] as List? ?? const [])) {
      if (pm is Map) {
        sb.writeln('${esc(pm['method'])},${esc(pm['count'])},${esc(pm['amount'])}');
      }
    }

    sb.writeln('');
    sb.writeln('Coupon Performance');
    sb.writeln('Code,Type,Total Used,Period Redemptions,Discount Given');
    for (final cp in (breakdowns['couponPerformance'] as List? ?? const [])) {
      if (cp is Map) {
        sb.writeln('${esc(cp['code'])},${esc(cp['discountType'])},${esc(cp['totalUsed'])},${esc(cp['periodRedemptions'])},${esc(cp['discountGiven'])}');
      }
    }

    return sb.toString();
  }
}
