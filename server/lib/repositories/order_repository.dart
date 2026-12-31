import 'dart:async';

import 'package:mysql_client_plus/exception.dart';
import 'package:mysql_client_plus/mysql_client_plus.dart';

import '../db/database_service.dart';
import '../utils/json_response.dart';

/// Transactional MySQL repository for orders, immutable order_items snapshots,
/// Cash-on-Delivery payments, stock deduction, and order cancellation.
class OrderRepository {
  const OrderRepository(this._db);

  final DatabaseService _db;

  int _int(Map<String, dynamic> m, String key, [int fallback = 0]) =>
      m[key] == null ? fallback : (int.tryParse(m[key].toString()) ?? fallback);

  double _double(Map<String, dynamic> m, String key, [double fallback = 0]) =>
      m[key] == null ? fallback : (double.tryParse(m[key].toString()) ?? fallback);

  String _str(Map<String, dynamic> m, String key, [String fallback = '']) =>
      m[key] == null ? fallback : m[key].toString();

  double _round2(double v) => (v * 100).roundToDouble() / 100.0;

  /// Places an order atomically from [userId]'s active cart using Cash on Delivery.
  ///
  /// Transaction guarantees:
  /// - Locks the active cart (`FOR UPDATE`) and marks it `'converted'` to stop duplicate orders
  /// - Locks each variant (`FOR UPDATE`), verifies `stock_qty >= quantity`, deducts stock
  /// - Calculates authoritative `subtotal`, `shipping_fee`, and `total_amount` server-side
  /// - Saves immutable shipping address snapshot and purchase-time `order_items` prices
  /// - Records a `payments` row with `method = 'cod'` and `status = 'pending'`
  Future<Map<String, dynamic>> placeOrderFromCart({
    required int userId,
    required int addressId,
    String currencyCode = 'USD',
    double freeShippingThreshold = 250.0,
    double shippingFee = 12.0,
    String? notes,
  }) async {
    late int createdOrderId;
    try {
      createdOrderId = await _db.transactional<int>((conn) async {
        // 1. Verify address ownership & snapshot delivery details.
        final addrRes = await conn.execute(
          '''
          SELECT id, recipient_name, phone, line1, line2, city, state, postal_code, country
          FROM addresses
          WHERE id = :addrId AND user_id = :userId
          LIMIT 1
          ''',
          {'addrId': addressId, 'userId': userId},
        );
        if (addrRes.rows.isEmpty) {
          throw const ApiException(404, 'Delivery address not found.');
        }
        final addr = addrRes.rows.first.assoc();

        // 2. Lock user's active cart so concurrent double-taps cannot place duplicate orders.
        final cartRes = await conn.execute(
          '''
          SELECT id
          FROM carts
          WHERE user_id = :userId AND status = 'active'
          ORDER BY id DESC
          LIMIT 1
          FOR UPDATE
          ''',
          {'userId': userId},
        );
        if (cartRes.rows.isEmpty) {
          throw const ApiException(400, 'Your shopping cart is empty.');
        }
        final cartId = _int(cartRes.rows.first.assoc(), 'id');

        // 3. Lock cart items in deterministic variant_id order (single-table
        //    FOR UPDATE avoids mysql_client_plus 0.2.0's JOIN+FOR UPDATE ERR
        //    packet decoder crash on concurrent InnoDB deadlock 1213).
        final cartItemsRes = await conn.execute(
          '''
          SELECT variant_id, quantity
          FROM cart_items
          WHERE cart_id = :cartId
          ORDER BY variant_id ASC
          FOR UPDATE
          ''',
          {'cartId': cartId},
        );
        if (cartItemsRes.rows.isEmpty) {
          throw const ApiException(400, 'Your shopping cart is empty.');
        }

        final requestedByVariant = <int, int>{};
        for (final row in cartItemsRes.rows) {
          final m = row.assoc();
          requestedByVariant[_int(m, 'variant_id')] = _int(m, 'quantity');
        }

        // 4. Atomically decrement stock on each variant in ascending ID order.
        //    Running conditional UPDATE before snapshot SELECT acquires the
        //    exclusive row lock cleanly and guarantees stock never goes below 0.
        for (final entry in requestedByVariant.entries) {
          final variantId = entry.key;
          final qty = entry.value;
          if (qty <= 0) {
            throw const ApiException(409, 'Cart contains an invalid quantity.');
          }
          final updRes = await conn.execute(
            '''
            UPDATE product_variants
            SET stock_qty = stock_qty - :qty
            WHERE id = :variantId
              AND stock_qty >= :qty
              AND is_active = TRUE
            ''',
            {'qty': qty, 'variantId': variantId},
          );
          if (updRes.affectedRows.toInt() == 0) {
            final infoRes = await conn.execute(
              '''
              SELECT v.stock_qty, v.size, v.is_active AS variant_active,
                     p.name AS product_name, p.is_active AS product_active
              FROM product_variants v
              JOIN products p ON p.id = v.product_id
              WHERE v.id = :variantId
              LIMIT 1
              ''',
              {'variantId': variantId},
            );
            if (infoRes.rows.isEmpty) {
              throw const ApiException(409, 'Item is no longer available.');
            }
            final info = infoRes.rows.first.assoc();
            final name = _str(info, 'product_name');
            final size = _str(info, 'size');
            final pActive = _str(info, 'product_active') == '1';
            final vActive = _str(info, 'variant_active') == '1';
            final stock = _int(info, 'stock_qty');
            if (!pActive || !vActive) {
              throw ApiException(409, '"$name" ($size) is no longer available.');
            }
            throw ApiException(
              409,
              stock <= 0
                  ? '"$name" ($size) is out of stock.'
                  : 'Only $stock left in stock for "$name" ($size).',
            );
          }
        }

        // 5. Read authoritative product & variant snapshots (plain SELECT).
        final idParams = <String, dynamic>{};
        final placeholders = <String>[];
        var idx = 0;
        for (final variantId in requestedByVariant.keys) {
          final key = 'vid$idx';
          placeholders.add(':$key');
          idParams[key] = variantId;
          idx++;
        }
        final itemsRes = await conn.execute(
          '''
          SELECT
            v.id AS variant_id,
            v.sku,
            v.size,
            v.colour,
            v.stock_qty AS stock_after,
            v.is_active AS variant_active,
            COALESCE(v.price_override, p.base_price) AS unit_price,
            p.id AS product_id,
            p.name AS product_name,
            p.is_active AS product_active
          FROM product_variants v
          JOIN products p ON p.id = v.product_id
          WHERE v.id IN (${placeholders.join(', ')})
          ORDER BY v.id ASC
          ''',
          idParams,
        );

        final lineSnapshots = <Map<String, dynamic>>[];
        var subtotal = 0.0;

        for (final row in itemsRes.rows) {
          final m = row.assoc();
          final variantId = _int(m, 'variant_id');
          final qty = requestedByVariant[variantId] ?? 0;
          final pActive = _str(m, 'product_active') == '1';
          final vActive = _str(m, 'variant_active') == '1';
          final name = _str(m, 'product_name');
          final size = _str(m, 'size');

          if (!pActive || !vActive) {
            throw ApiException(409, '"$name" ($size) is no longer available.');
          }

          final unitPrice = _round2(_double(m, 'unit_price'));
          final lineTotal = _round2(unitPrice * qty);
          subtotal += lineTotal;

          final stockAfter = _int(m, 'stock_after');
          lineSnapshots.add({
            'product_id': _int(m, 'product_id'),
            'variant_id': variantId,
            'sku_snapshot': _str(m, 'sku'),
            'product_name': name,
            'size': size,
            'colour': _str(m, 'colour'),
            'unit_price': unitPrice,
            'quantity': qty,
            'line_total': lineTotal,
            'stock_after': stockAfter,
            'stock_before': stockAfter + qty,
          });
        }

        subtotal = _round2(subtotal);
        final computedShipping =
            subtotal >= freeShippingThreshold ? 0.0 : _round2(shippingFee);
        final totalAmount = _round2(subtotal + computedShipping);

        // 6. Insert order with temporary unique code, then update to ORD-<id>.
        final tempCode = 'TMP-${userId}-${DateTime.now().microsecondsSinceEpoch}';
        final orderInsert = await conn.execute(
          '''
          INSERT INTO orders (
            order_number, user_id, address_id, currency_code,
            subtotal, shipping_fee, discount_amount, total_amount, status,
            shipping_name, shipping_phone, shipping_line1, shipping_line2,
            shipping_city, shipping_state, shipping_postal, shipping_country, notes
          ) VALUES (
            :orderNumber, :userId, :addressId, :currencyCode,
            :subtotal, :shippingFee, 0.00, :totalAmount, 'confirmed',
            :shippingName, :shippingPhone, :shippingLine1, :shippingLine2,
            :shippingCity, :shippingState, :shippingPostal, :shippingCountry, :notes
          )
          ''',
          {
            'orderNumber': tempCode,
            'userId': userId,
            'addressId': addressId,
            'currencyCode': currencyCode,
            'subtotal': subtotal,
            'shippingFee': computedShipping,
            'totalAmount': totalAmount,
            'shippingName': _str(addr, 'recipient_name'),
            'shippingPhone': _str(addr, 'phone'),
            'shippingLine1': _str(addr, 'line1'),
            'shippingLine2': addr['line2']?.toString(),
            'shippingCity': _str(addr, 'city'),
            'shippingState': _str(addr, 'state'),
            'shippingPostal': _str(addr, 'postal_code'),
            'shippingCountry': _str(addr, 'country', 'India'),
            'notes': notes?.trim().isEmpty == true ? null : notes?.trim(),
          },
        );
        final orderId = orderInsert.lastInsertID.toInt();
        final orderNumber = 'ORD-${1000 + orderId}';
        await conn.execute(
          'UPDATE orders SET order_number = :num WHERE id = :id',
          {'num': orderNumber, 'id': orderId},
        );

        // 7. Insert immutable order_items snapshots (stock already decremented).
        for (final item in lineSnapshots) {
          await conn.execute(
            '''
            INSERT INTO order_items (
              order_id, product_id, variant_id, sku_snapshot,
              product_name, size, colour, unit_price, quantity, line_total
            ) VALUES (
              :orderId, :productId, :variantId, :sku,
              :productName, :size, :colour, :unitPrice, :qty, :lineTotal
            )
            ''',
            {
              'orderId': orderId,
              'productId': item['product_id'],
              'variantId': item['variant_id'],
              'sku': item['sku_snapshot'],
              'productName': item['product_name'],
              'size': item['size'],
              'colour': item['colour'],
              'unitPrice': item['unit_price'],
              'qty': item['quantity'],
              'lineTotal': item['line_total'],
            },
          );
          await conn.execute(
            '''
            INSERT INTO inventory_transactions (
              variant_id, product_id, order_id, actor_user_id, sku_snapshot,
              change_type, qty_delta, qty_before, qty_after, reason, reference_code
            ) VALUES (
              :variantId, :productId, :orderId, :actorUserId, :sku,
              'sale', :delta, :before, :after, 'Order placed', :ref
            )
            ''',
            {
              'variantId': item['variant_id'],
              'productId': item['product_id'],
              'orderId': orderId,
              'actorUserId': userId,
              'sku': item['sku_snapshot'],
              'delta': -(item['quantity'] as int),
              'before': item['stock_before'],
              'after': item['stock_after'],
              'ref': orderNumber,
            },
          );
        }

        // 6. Create Cash-on-Delivery payment record (no paid gateway).
        await conn.execute(
          '''
          INSERT INTO payments (
            order_id, provider, method, amount, currency_code, status
          ) VALUES (
            :orderId, 'cash_on_delivery', 'cod', :amount, :currencyCode, 'pending'
          )
          ''',
          {
            'orderId': orderId,
            'amount': totalAmount,
            'currencyCode': currencyCode,
          },
        );

        // 7. Record initial order status history entry.
        await conn.execute(
          '''
          INSERT INTO order_status_history (order_id, from_status, to_status, note, actor_user_id)
          VALUES (:orderId, NULL, 'confirmed', 'Order placed (Cash on Delivery)', :actorId)
          ''',
          {'orderId': orderId, 'actorId': userId},
        );

        // 8. Convert & clear the active cart atomically to prevent duplicate orders.
        await conn.execute(
          'DELETE FROM cart_items WHERE cart_id = :cartId',
          {'cartId': cartId},
        );
        await conn.execute(
          "UPDATE carts SET status = 'converted' WHERE id = :cartId",
          {'cartId': cartId},
        );

        return orderId;
      });
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw const ApiException(503, 'Checkout timed out. Please try again.');
    } on MySQLServerException catch (e) {
      if (e.errorCode == 1213 || e.errorCode == 1205) {
        throw const ApiException(
          409,
          'Order conflicted with a concurrent checkout. Please try again.',
        );
      }
      if (e.errorCode == 3819) {
        throw const ApiException(
          409,
          'Insufficient stock to complete this order.',
        );
      }
      throw const ApiException(500, 'Could not complete order transaction.');
    } on MySQLClientException {
      throw const ApiException(503, 'Database connection unavailable.');
    }

    final created = await getOrderById(userId: userId, orderIdOrNumber: '$createdOrderId');
    if (created == null) {
      throw const ApiException(500, 'Order created but failed to load details.');
    }
    return created;
  }

  Future<List<Map<String, dynamic>>> listOrdersForUser(int userId) async {
    final res = await _db.execute(
      '''
      SELECT *
      FROM orders
      WHERE user_id = :userId
      ORDER BY created_at DESC, id DESC
      ''',
      {'userId': userId},
    );
    return _hydrateOrders(res.rows);
  }

  Future<List<Map<String, dynamic>>> listAllOrders({
    String? search,
    String? status,
    String? startDate,
    String? endDate,
  }) async {
    final where = <String>[];
    final params = <String, dynamic>{};

    final st = status?.trim().toLowerCase();
    if (st != null && st.isNotEmpty && st != 'all') {
      where.add('o.status = :status');
      params['status'] = st;
    }
    if (startDate != null && startDate.trim().isNotEmpty) {
      if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(startDate.trim())) {
        throw const ApiException(400, '"startDate" must be YYYY-MM-DD.');
      }
      where.add('o.created_at >= :startDate');
      params['startDate'] = '${startDate.trim()} 00:00:00';
    }
    if (endDate != null && endDate.trim().isNotEmpty) {
      if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(endDate.trim())) {
        throw const ApiException(400, '"endDate" must be YYYY-MM-DD.');
      }
      where.add('o.created_at < DATE_ADD(:endDate, INTERVAL 1 DAY)');
      params['endDate'] = '${endDate.trim()} 00:00:00';
    }
    final q = search?.trim();
    if (q != null && q.isNotEmpty) {
      final escaped = q
          .replaceAll(r'\', r'\\')
          .replaceAll('%', r'\%')
          .replaceAll('_', r'\_');
      where.add(
        "(o.order_number LIKE :q ESCAPE '\\\\' OR o.shipping_name LIKE :q ESCAPE '\\\\' OR o.shipping_phone LIKE :q ESCAPE '\\\\' OR COALESCE(u.email, '') LIKE :q ESCAPE '\\\\' OR EXISTS (SELECT 1 FROM shipments s WHERE s.order_id = o.id AND COALESCE(s.tracking_number, '') LIKE :q ESCAPE '\\\\'))",
      );
      params['q'] = '%$escaped%';
    }
    final whereClause = where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}';
    final res = await _db.execute(
      '''
      SELECT o.*
      FROM orders o
      LEFT JOIN users u ON u.id = o.user_id
      $whereClause
      ORDER BY o.created_at DESC, o.id DESC
      ''',
      params.isEmpty ? null : params,
    );
    return _hydrateOrders(res.rows, includeAdminFields: true);
  }

  Future<Map<String, dynamic>?> getOrderForAdmin(String orderIdOrNumber) async {
    final trimmed = orderIdOrNumber.trim();
    final numericId = int.tryParse(trimmed);
    final res = await _db.execute(
      '''
      SELECT *
      FROM orders
      WHERE ${numericId != null ? '(id = :numId OR order_number = :numStr)' : 'order_number = :numStr'}
      LIMIT 1
      ''',
      {
        'numStr': trimmed,
        if (numericId != null) 'numId': numericId,
      },
    );
    if (res.rows.isEmpty) return null;
    final list = await _hydrateOrders(res.rows, includeAdminFields: true);
    return list.first;
  }

  Future<Map<String, dynamic>?> getOrderById({
    required int userId,
    required String orderIdOrNumber,
  }) async {
    final trimmed = orderIdOrNumber.trim();
    final numericId = int.tryParse(trimmed);
    final res = await _db.execute(
      '''
      SELECT *
      FROM orders
      WHERE user_id = :userId
        AND ${numericId != null ? '(id = :numId OR order_number = :numStr)' : 'order_number = :numStr'}
      LIMIT 1
      ''',
      {
        'userId': userId,
        'numStr': trimmed,
        if (numericId != null) 'numId': numericId,
      },
    );
    if (res.rows.isEmpty) return null;
    final list = await _hydrateOrders(res.rows);
    return list.first;
  }

  /// Cancels an eligible order (`pending` or `confirmed`) inside a transaction
  /// and restores `product_variants.stock_qty` for each line item.
  Future<Map<String, dynamic>> cancelOrder({
    required int userId,
    required String orderIdOrNumber,
  }) async {
    final trimmed = orderIdOrNumber.trim();
    final numericId = int.tryParse(trimmed);

    late final int orderId;
    try {
      orderId = await _db.transactional<int>((conn) async {
        final orderRes = await conn.execute(
          '''
          SELECT id, status
          FROM orders
          WHERE user_id = :userId
            AND ${numericId != null ? '(id = :numId OR order_number = :numStr)' : 'order_number = :numStr'}
          LIMIT 1
          FOR UPDATE
          ''',
          {
            'userId': userId,
            'numStr': trimmed,
            if (numericId != null) 'numId': numericId,
          },
        );
        if (orderRes.rows.isEmpty) {
          throw const ApiException(404, 'Order not found.');
        }

        final row = orderRes.rows.first.assoc();
        final id = _int(row, 'id');
        final status = _str(row, 'status');
        if (status != 'pending' && status != 'confirmed') {
          throw ApiException(
            409,
            'Orders with status "$status" cannot be cancelled.',
          );
        }

        await conn.execute(
          "UPDATE orders SET status = 'cancelled' WHERE id = :id",
          {'id': id},
        );

        final itemsRes = await conn.execute(
          'SELECT variant_id, quantity FROM order_items WHERE order_id = :id ORDER BY variant_id ASC',
          {'id': id},
        );
        for (final itemRow in itemsRes.rows) {
          final m = itemRow.assoc();
          final variantId = m['variant_id'];
          if (variantId == null) continue;
          final vid = int.parse(variantId.toString());
          final qty = _int(m, 'quantity');
          final curRes = await conn.execute(
            'SELECT product_id, sku, stock_qty FROM product_variants WHERE id = :id LIMIT 1 FOR UPDATE',
            {'id': vid},
          );
          if (curRes.rows.isEmpty) continue;
          final vm = curRes.rows.first.assoc();
          final before = _int(vm, 'stock_qty');
          final after = before + qty;
          await conn.execute(
            'UPDATE product_variants SET stock_qty = :after WHERE id = :variantId',
            {'after': after, 'variantId': vid},
          );
          await conn.execute(
            '''
            INSERT INTO inventory_transactions (
              variant_id, product_id, order_id, actor_user_id, sku_snapshot,
              change_type, qty_delta, qty_before, qty_after, reason, reference_code
            ) VALUES (
              :variantId, :productId, :orderId, :actorUserId, :sku,
              'cancel_restore', :delta, :before, :after, 'Customer cancelled order', :ref
            )
            ''',
            {
              'variantId': vid,
              'productId': _int(vm, 'product_id'),
              'orderId': id,
              'actorUserId': userId,
              'sku': _str(vm, 'sku'),
              'delta': qty,
              'before': before,
              'after': after,
              'ref': 'ORD-${1000 + id}',
            },
          );
        }

        await conn.execute(
          '''
          UPDATE payments
          SET status = CASE WHEN status = 'paid' THEN 'refunded' ELSE 'failed' END
          WHERE order_id = :id
          ''',
          {'id': id},
        );
        await conn.execute(
          '''
          INSERT INTO order_status_history (order_id, from_status, to_status, note, actor_user_id)
          VALUES (:id, 'confirmed', 'cancelled', 'Cancelled by customer', :actorId)
          ''',
          {'id': id, 'actorId': userId},
        );

        return id;
      });
    } on ApiException {
      rethrow;
    } on MySQLServerException catch (e) {
      if (e.errorCode == 1213 || e.errorCode == 1205) {
        throw const ApiException(
          409,
          'Order cancellation conflicted with another update. Please try again.',
        );
      }
      throw const ApiException(500, 'Could not cancel order.');
    } on MySQLClientException {
      throw const ApiException(503, 'Database connection unavailable.');
    }

    final updated = await getOrderById(
      userId: userId,
      orderIdOrNumber: '$orderId',
    );
    if (updated == null) {
      throw const ApiException(404, 'Order not found.');
    }
    return updated;
  }

  static const Set<String> _allowedStatuses = <String>{
    'pending',
    'confirmed',
    'processing',
    'packed',
    'shipped',
    'out_for_delivery',
    'delivered',
    'cancelled',
    'returned',
    'refunded',
  };

  static const Set<String> _statusesRequiringShipment = <String>{
    'shipped',
    'out_for_delivery',
    'delivered',
  };

  static const Map<String, Set<String>> _allowedTransitions =
      <String, Set<String>>{
    'pending': {'confirmed', 'processing', 'packed', 'shipped', 'cancelled'},
    'confirmed': {'processing', 'packed', 'shipped', 'cancelled'},
    'processing': {'packed', 'shipped', 'cancelled'},
    'packed': {'shipped', 'out_for_delivery', 'cancelled'},
    'shipped': {'out_for_delivery', 'delivered', 'returned', 'cancelled'},
    'out_for_delivery': {'delivered', 'returned', 'cancelled'},
    'delivered': {'returned', 'refunded'},
    'cancelled': {'refunded'},
    'returned': {'refunded'},
    'refunded': <String>{},
  };

  /// Admin status transition for any order inside an atomic transaction.
  ///
  /// - Validates allowed statuses and prevents invalid transitions
  ///   (e.g. cannot move from `cancelled`/`refunded` back to active, cannot
  ///   cancel an already `delivered` order).
  /// - Restores `product_variants.stock_qty` when transitioning into `cancelled`
  ///   from a non-cancelled status.
  /// - Updates `payments.status` appropriately (e.g. `cod` -> `paid` when
  ///   `delivered`; `paid` -> `refunded` and unpaid -> `failed` when
  ///   `cancelled` or `refunded`).
  Future<Map<String, dynamic>> updateOrderStatus({
    required String orderIdOrNumber,
    required String nextStatus,
    int? actorUserId,
  }) async {
    final trimmedOrder = orderIdOrNumber.trim();
    if (trimmedOrder.isEmpty) {
      throw const ApiException(400, 'Order identifier is required.');
    }
    final normalizedNext = nextStatus.trim().toLowerCase();
    if (!_allowedStatuses.contains(normalizedNext)) {
      throw ApiException(
        400,
        'Invalid order status "$nextStatus". Allowed: ${_allowedStatuses.join(', ')}.',
      );
    }

    final numericId = int.tryParse(trimmedOrder);

    late final int orderId;
    try {
      orderId = await _db.transactional<int>((conn) async {
        final orderRes = await conn.execute(
          '''
          SELECT id, status
          FROM orders
          WHERE ${numericId != null ? '(id = :numId OR order_number = :numStr)' : 'order_number = :numStr'}
          LIMIT 1
          FOR UPDATE
          ''',
          {
            'numStr': trimmedOrder,
            if (numericId != null) 'numId': numericId,
          },
        );
        if (orderRes.rows.isEmpty) {
          throw const ApiException(404, 'Order not found.');
        }

        final row = orderRes.rows.first.assoc();
        final id = _int(row, 'id');
        final currentStatus = _str(row, 'status').toLowerCase();

        if (currentStatus == normalizedNext) {
          return id;
        }

        final allowed = _allowedTransitions[currentStatus] ?? const <String>{};
        if (!allowed.contains(normalizedNext)) {
          throw ApiException(
            409,
            'Cannot transition order from "$currentStatus" to "$normalizedNext".',
          );
        }

        // Strict shipping gate: never claim shipped/out_for_delivery/delivered
        // until courier name & tracking ID are recorded in `shipments`.
        if (_statusesRequiringShipment.contains(normalizedNext)) {
          final shipRes = await conn.execute(
            '''
            SELECT id, carrier, tracking_number
            FROM shipments
            WHERE order_id = :id
              AND TRIM(COALESCE(carrier, '')) <> ''
              AND TRIM(COALESCE(tracking_number, '')) <> ''
            ORDER BY id DESC
            LIMIT 1
            ''',
            {'id': id},
          );
          if (shipRes.rows.isEmpty) {
            throw ApiException(
              409,
              'Cannot mark order as "$normalizedNext" until courier company name and tracking ID are recorded in Shipping.',
            );
          }
        }

        await conn.execute(
          'UPDATE orders SET status = :status WHERE id = :id',
          {'status': normalizedNext, 'id': id},
        );
        await conn.execute(
          '''
          INSERT INTO order_status_history (order_id, from_status, to_status, note, actor_user_id)
          VALUES (:id, :fromStatus, :toStatus, :note, :actorId)
          ''',
          {
            'id': id,
            'fromStatus': currentStatus,
            'toStatus': normalizedNext,
            'note': 'Status updated by administrator',
            'actorId': actorUserId,
          },
        );

        if (normalizedNext == 'cancelled' && currentStatus != 'cancelled') {
          final itemsRes = await conn.execute(
            'SELECT variant_id, quantity FROM order_items WHERE order_id = :id ORDER BY variant_id ASC',
            {'id': id},
          );
          for (final itemRow in itemsRes.rows) {
            final m = itemRow.assoc();
            final variantId = m['variant_id'];
            if (variantId == null) continue;
            final vid = int.parse(variantId.toString());
            final qty = _int(m, 'quantity');
            final curRes = await conn.execute(
              'SELECT product_id, sku, stock_qty FROM product_variants WHERE id = :id LIMIT 1 FOR UPDATE',
              {'id': vid},
            );
            if (curRes.rows.isEmpty) continue;
            final vm = curRes.rows.first.assoc();
            final before = _int(vm, 'stock_qty');
            final after = before + qty;
            await conn.execute(
              'UPDATE product_variants SET stock_qty = :after WHERE id = :variantId',
              {'after': after, 'variantId': vid},
            );
            await conn.execute(
              '''
              INSERT INTO inventory_transactions (
                variant_id, product_id, order_id, actor_user_id, sku_snapshot,
                change_type, qty_delta, qty_before, qty_after, reason, reference_code
              ) VALUES (
                :variantId, :productId, :orderId, :actorUserId, :sku,
                'cancel_restore', :delta, :before, :after, 'Admin cancelled order', :ref
              )
              ''',
              {
                'variantId': vid,
                'productId': _int(vm, 'product_id'),
                'orderId': id,
                'actorUserId': actorUserId,
                'sku': _str(vm, 'sku'),
                'delta': qty,
                'before': before,
                'after': after,
                'ref': 'ORD-${1000 + id}',
              },
            );
          }
        }

        if (normalizedNext == 'delivered') {
          await conn.execute(
            '''
            UPDATE payments
            SET status = 'paid',
                paid_at = COALESCE(paid_at, CURRENT_TIMESTAMP)
            WHERE order_id = :id
              AND status IN ('pending', 'authorized')
            ''',
            {'id': id},
          );
        } else if (normalizedNext == 'cancelled' ||
            normalizedNext == 'refunded') {
          await conn.execute(
            '''
            UPDATE payments
            SET status = CASE WHEN status = 'paid' THEN 'refunded' ELSE 'failed' END
            WHERE order_id = :id
            ''',
            {'id': id},
          );
        }

        return id;
      });
    } on ApiException {
      rethrow;
    } on MySQLServerException catch (e) {
      if (e.errorCode == 1213 || e.errorCode == 1205) {
        throw const ApiException(
          409,
          'Order status update conflicted with another update. Please try again.',
        );
      }
      throw const ApiException(500, 'Could not update order status.');
    } on MySQLClientException {
      throw const ApiException(503, 'Database connection unavailable.');
    }

    final updatedRes = await _db.execute(
      'SELECT * FROM orders WHERE id = :id LIMIT 1',
      {'id': orderId},
    );
    if (updatedRes.rows.isEmpty) {
      throw const ApiException(404, 'Order not found.');
    }
    final hydrated = await _hydrateOrders(updatedRes.rows, includeAdminFields: true);
    return hydrated.first;
  }

  /// Updates internal admin notes on an order (never returned to customers).
  Future<Map<String, dynamic>> updateAdminNotes({
    required String orderIdOrNumber,
    required String adminNotes,
  }) async {
    final existing = await getOrderForAdmin(orderIdOrNumber);
    if (existing == null) {
      throw const ApiException(404, 'Order not found.');
    }
    final id = existing['id'] as int;
    final trimmed = adminNotes.trim();
    if (trimmed.length > 5000) {
      throw const ApiException(400, 'Admin notes must be at most 5000 characters.');
    }
    await _db.execute(
      'UPDATE orders SET admin_notes = :notes WHERE id = :id',
      {'notes': trimmed.isEmpty ? null : trimmed, 'id': id},
    );
    final updated = await getOrderForAdmin('$id');
    return updated!;
  }

  /// Records a shipment entry in `shipments` (preserves shipping history) and
  /// optionally updates order status when requested.
  Future<Map<String, dynamic>> recordShipment({
    required String orderIdOrNumber,
    required Map<String, dynamic> body,
    required int actorUserId,
  }) async {
    final existing = await getOrderForAdmin(orderIdOrNumber);
    if (existing == null) {
      throw const ApiException(404, 'Order not found.');
    }
    final orderId = existing['id'] as int;
    final carrier = body['carrier']?.toString().trim() ?? '';
    final trackingNumber = body['trackingNumber']?.toString().trim() ?? '';
    if (carrier.isEmpty || carrier.length > 80) {
      throw const ApiException(400, 'Courier company name (1-80 chars) is required.');
    }
    if (trackingNumber.isEmpty || trackingNumber.length > 120) {
      throw const ApiException(400, 'Tracking ID (1-120 chars) is required.');
    }
    final trackingUrlRaw = body['trackingUrl']?.toString().trim() ?? '';
    String? trackingUrl;
    if (trackingUrlRaw.isNotEmpty) {
      if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(trackingUrlRaw) ||
          trackingUrlRaw.length > 500) {
        throw const ApiException(400, 'Tracking URL must start with http:// or https://.');
      }
      trackingUrl = trackingUrlRaw;
    }
    final rawCost = body['shippingCost'];
    final shippingCost = rawCost == null || rawCost.toString().trim().isEmpty
        ? 0.0
        : (rawCost is num ? rawCost.toDouble() : double.tryParse(rawCost.toString()) ?? -1);
    if (!shippingCost.isFinite || shippingCost < 0 || shippingCost > 99999999.99) {
      throw const ApiException(400, 'Shipping charges must be a non-negative number.');
    }
    final shipStatus = (body['status']?.toString().trim().toLowerCase() ?? 'in_transit');
    if (!const {
      'pending',
      'label_created',
      'in_transit',
      'out_for_delivery',
      'delivered',
      'failed',
      'returned',
    }.contains(shipStatus)) {
      throw ApiException(400, 'Invalid shipment status "$shipStatus".');
    }

    String? parseDateParam(Object? raw, String field) {
      if (raw == null || raw.toString().trim().isEmpty) return null;
      final s = raw.toString().trim();
      if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s)) return '$s 00:00:00';
      final dt = DateTime.tryParse(s);
      if (dt == null) throw ApiException(400, 'Invalid date for "$field".');
      return '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:${dt.second.toString().padLeft(2, '0')}';
    }

    final estDelivery = parseDateParam(body['estimatedDeliveryAt'], 'estimatedDeliveryAt');
    final actualDelivery = parseDateParam(body['deliveredAt'], 'deliveredAt');
    final notes = body['notes']?.toString().trim();

    try {
      await _db.transactional<void>((conn) async {
        // Check if tracking_number already exists on THIS order -> update, otherwise insert new history row.
        final dupRes = await conn.execute(
          'SELECT id, order_id FROM shipments WHERE tracking_number = :tn LIMIT 1',
          {'tn': trackingNumber},
        );
        if (dupRes.rows.isNotEmpty) {
          final dup = dupRes.rows.first.assoc();
          if (_int(dup, 'order_id') != orderId) {
            throw const ApiException(409, 'Tracking ID is already assigned to another order.');
          }
          await conn.execute(
            '''
            UPDATE shipments
            SET carrier = :carrier,
                tracking_url = :trackingUrl,
                status = :status,
                shipping_cost = :cost,
                estimated_delivery_at = :est,
                delivered_at = :del,
                shipped_at = COALESCE(shipped_at, CURRENT_TIMESTAMP),
                notes = :notes
            WHERE id = :sid
            ''',
            {
              'carrier': carrier,
              'trackingUrl': trackingUrl,
              'status': shipStatus,
              'cost': _round2(shippingCost).toStringAsFixed(2),
              'est': estDelivery,
              'del': actualDelivery,
              'notes': (notes != null && notes.isNotEmpty) ? notes : null,
              'sid': _int(dup, 'id'),
            },
          );
        } else {
          await conn.execute(
            '''
            INSERT INTO shipments (
              order_id, carrier, tracking_number, tracking_url, status,
              shipping_cost, shipped_at, estimated_delivery_at, delivered_at, notes
            ) VALUES (
              :orderId, :carrier, :tn, :trackingUrl, :status,
              :cost, CURRENT_TIMESTAMP, :est, :del, :notes
            )
            ''',
            {
              'orderId': orderId,
              'carrier': carrier,
              'tn': trackingNumber,
              'trackingUrl': trackingUrl,
              'status': shipStatus,
              'cost': _round2(shippingCost).toStringAsFixed(2),
              'est': estDelivery,
              'del': actualDelivery,
              'notes': (notes != null && notes.isNotEmpty) ? notes : null,
            },
          );
        }

        await conn.execute(
          '''
          INSERT INTO order_status_history (order_id, from_status, to_status, note, actor_user_id)
          VALUES (:oid, :cur, :cur, :note, :actor)
          ''',
          {
            'oid': orderId,
            'cur': existing['status'],
            'note': 'Shipping recorded: $carrier ($trackingNumber) [$shipStatus]',
            'actor': actorUserId,
          },
        );
      });
    } on ApiException {
      rethrow;
    } on MySQLServerException catch (e) {
      if (e.errorCode == 1062) {
        throw const ApiException(409, 'Tracking ID is already in use.');
      }
      throw const ApiException(500, 'Could not record shipment.');
    }

    final updated = await getOrderForAdmin('$orderId');
    return updated!;
  }

  /// Lists all shipments across orders for the admin Shipping ledger.
  Future<List<Map<String, dynamic>>> listAllShipments() async {
    final res = await _db.execute(
      '''
      SELECT s.id, s.order_id, s.carrier, s.tracking_number, s.tracking_url,
             s.status, s.shipping_cost, s.shipped_at, s.estimated_delivery_at,
             s.delivered_at, s.notes, s.created_at, s.updated_at,
             o.order_number, o.shipping_name, o.status AS order_status
      FROM shipments s
      JOIN orders o ON o.id = s.order_id
      ORDER BY s.updated_at DESC, s.id DESC
      ''',
    );
    return res.rows.map((row) {
      final m = row.assoc();
      return {
        'id': _int(m, 'id'),
        'orderId': _int(m, 'order_id'),
        'orderNumber': _str(m, 'order_number'),
        'orderStatus': _str(m, 'order_status'),
        'customerName': _str(m, 'shipping_name'),
        'carrier': _str(m, 'carrier'),
        'trackingNumber': _str(m, 'tracking_number'),
        'trackingUrl': m['tracking_url']?.toString(),
        'status': _str(m, 'status'),
        'shippingCost': _round2(_double(m, 'shipping_cost')),
        'shippedAt': m['shipped_at']?.toString(),
        'estimatedDeliveryAt': m['estimated_delivery_at']?.toString(),
        'deliveredAt': m['delivered_at']?.toString(),
        'notes': m['notes']?.toString(),
        'createdAt': _str(m, 'created_at'),
        'updatedAt': _str(m, 'updated_at'),
      };
    }).toList();
  }

  /// Exports filtered orders as RFC-4180 CSV.
  Future<String> exportOrdersCsv({
    String? search,
    String? status,
    String? startDate,
    String? endDate,
  }) async {
    final orders = await listAllOrders(
      search: search,
      status: status,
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
    sb.writeln('orderNumber,date,customerName,phone,itemsCount,subtotal,shippingFee,discountAmount,totalAmount,paymentMethod,paymentStatus,orderStatus,carrier,trackingNumber');
    for (final o in orders) {
      final addr = o['shippingAddress'] as Map? ?? const {};
      final pay = o['payment'] as Map? ?? const {};
      final ship = o['shipment'] as Map? ?? const {};
      sb.writeln([
        esc(o['orderNumber']),
        esc(o['createdAt']),
        esc(addr['recipientName']),
        esc(addr['phone']),
        esc(o['itemCount']),
        esc(o['subtotal']),
        esc(o['shippingFee']),
        esc(o['discountAmount']),
        esc(o['totalAmount']),
        esc(pay['method']),
        esc(pay['status']),
        esc(o['status']),
        esc(ship['carrier'] ?? ''),
        esc(ship['trackingNumber'] ?? ''),
      ].join(','));
    }
    return sb.toString();
  }

  Future<List<Map<String, dynamic>>> _hydrateOrders(
    Iterable<ResultSetRow> orderRows, {
    bool includeAdminFields = false,
  }) async {
    final baseList = orderRows.map((r) => r.assoc()).toList();
    if (baseList.isEmpty) return <Map<String, dynamic>>[];

    final idParams = <String, dynamic>{};
    final placeholders = <String>[];
    for (var i = 0; i < baseList.length; i++) {
      final k = 'oid$i';
      placeholders.add(':$k');
      idParams[k] = _int(baseList[i], 'id');
    }
    final inClause = placeholders.join(', ');

    final itemsRes = await _db.execute(
      '''
      SELECT id, order_id, product_id, variant_id, sku_snapshot, product_name,
             size, colour, unit_price, quantity, line_total
      FROM order_items
      WHERE order_id IN ($inClause)
      ORDER BY id ASC
      ''',
      idParams,
    );
    final itemsByOrder = <int, List<Map<String, dynamic>>>{};
    for (final row in itemsRes.rows) {
      final m = row.assoc();
      final oid = _int(m, 'order_id');
      itemsByOrder.putIfAbsent(oid, () => []).add({
        'id': _int(m, 'id'),
        'productId': m['product_id'] == null ? null : _int(m, 'product_id'),
        'variantId': m['variant_id'] == null ? null : _int(m, 'variant_id'),
        'sku': _str(m, 'sku_snapshot'),
        'productName': _str(m, 'product_name'),
        'size': _str(m, 'size'),
        'colour': _str(m, 'colour'),
        'unitPrice': _round2(_double(m, 'unit_price')),
        'quantity': _int(m, 'quantity'),
        'lineTotal': _round2(_double(m, 'line_total')),
      });
    }

    final payRes = await _db.execute(
      '''
      SELECT id, order_id, provider, method, amount, currency_code, status, paid_at
      FROM payments
      WHERE order_id IN ($inClause)
      ORDER BY id DESC
      ''',
      idParams,
    );
    final payByOrder = <int, Map<String, dynamic>>{};
    for (final row in payRes.rows) {
      final m = row.assoc();
      final oid = _int(m, 'order_id');
      payByOrder.putIfAbsent(
        oid,
        () => {
          'id': _int(m, 'id'),
          'provider': _str(m, 'provider'),
          'method': _str(m, 'method'),
          'amount': _round2(_double(m, 'amount')),
          'currencyCode': _str(m, 'currency_code', 'USD'),
          'status': _str(m, 'status'),
          'paidAt': m['paid_at']?.toString(),
        },
      );
    }

    final shipRes = await _db.execute(
      '''
      SELECT id, order_id, carrier, tracking_number, tracking_url, status,
             shipping_cost, shipped_at, estimated_delivery_at, delivered_at,
             notes, created_at, updated_at
      FROM shipments
      WHERE order_id IN ($inClause)
      ORDER BY id DESC
      ''',
      idParams,
    );
    final shipHistByOrder = <int, List<Map<String, dynamic>>>{};
    for (final row in shipRes.rows) {
      final m = row.assoc();
      final oid = _int(m, 'order_id');
      shipHistByOrder.putIfAbsent(oid, () => []).add({
        'id': _int(m, 'id'),
        'carrier': _str(m, 'carrier'),
        'trackingNumber': _str(m, 'tracking_number'),
        'trackingUrl': m['tracking_url']?.toString(),
        'status': _str(m, 'status'),
        'shippingCost': _round2(_double(m, 'shipping_cost')),
        'shippedAt': m['shipped_at']?.toString(),
        'estimatedDeliveryAt': m['estimated_delivery_at']?.toString(),
        'deliveredAt': m['delivered_at']?.toString(),
        'notes': m['notes']?.toString(),
        'createdAt': _str(m, 'created_at'),
        'updatedAt': _str(m, 'updated_at'),
      });
    }

    final histRes = await _db.execute(
      '''
      SELECT h.id, h.order_id, h.from_status, h.to_status, h.note, h.created_at
      FROM order_status_history h
      WHERE h.order_id IN ($inClause)
      ORDER BY h.created_at ASC, h.id ASC
      ''',
      idParams,
    );
    final statusHistByOrder = <int, List<Map<String, dynamic>>>{};
    for (final row in histRes.rows) {
      final m = row.assoc();
      final oid = _int(m, 'order_id');
      statusHistByOrder.putIfAbsent(oid, () => []).add({
        'id': _int(m, 'id'),
        'fromStatus': m['from_status']?.toString(),
        'toStatus': _str(m, 'to_status'),
        'note': m['note']?.toString(),
        'createdAt': _str(m, 'created_at'),
      });
    }

    return baseList.map((m) {
      final oid = _int(m, 'id');
      final status = _str(m, 'status');
      final items = itemsByOrder[oid] ?? const <Map<String, dynamic>>[];
      var itemCount = 0;
      for (final it in items) {
        itemCount += (it['quantity'] as int? ?? 0);
      }
      final shipHistory = shipHistByOrder[oid] ?? const <Map<String, dynamic>>[];
      final latestShip = shipHistory.isNotEmpty ? shipHistory.first : null;
      return <String, dynamic>{
        'id': oid,
        'orderNumber': _str(m, 'order_number'),
        'currencyCode': _str(m, 'currency_code', 'USD'),
        'subtotal': _round2(_double(m, 'subtotal')),
        'shippingFee': _round2(_double(m, 'shipping_fee')),
        'discountAmount': _round2(_double(m, 'discount_amount')),
        'totalAmount': _round2(_double(m, 'total_amount')),
        'status': status,
        'canCancel': status == 'pending' || status == 'confirmed',
        'notes': m['notes']?.toString(),
        if (includeAdminFields) 'adminNotes': m['admin_notes']?.toString(),
        'itemCount': itemCount,
        'createdAt': _str(m, 'created_at'),
        'shippingAddress': {
          'recipientName': _str(m, 'shipping_name'),
          'phone': _str(m, 'shipping_phone'),
          'line1': _str(m, 'shipping_line1'),
          'line2': m['shipping_line2']?.toString(),
          'city': _str(m, 'shipping_city'),
          'state': _str(m, 'shipping_state'),
          'postalCode': _str(m, 'shipping_postal'),
          'country': _str(m, 'shipping_country'),
        },
        'items': items,
        'payment': payByOrder[oid],
        'shipment': latestShip,
        'shippingHistory': shipHistory,
        'statusHistory': statusHistByOrder[oid] ?? const <Map<String, dynamic>>[],
      };
    }).toList();
  }
}
