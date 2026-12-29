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

        // 3. Lock cart items + live variant stock & authoritative pricing.
        final itemsRes = await conn.execute(
          '''
          SELECT
            ci.quantity,
            v.id AS variant_id,
            v.sku,
            v.size,
            v.colour,
            v.stock_qty,
            v.is_active AS variant_active,
            COALESCE(v.price_override, p.base_price) AS unit_price,
            p.id AS product_id,
            p.name AS product_name,
            p.is_active AS product_active
          FROM cart_items ci
          JOIN product_variants v ON v.id = ci.variant_id
          JOIN products p ON p.id = v.product_id
          WHERE ci.cart_id = :cartId
          FOR UPDATE
          ''',
          {'cartId': cartId},
        );
        if (itemsRes.rows.isEmpty) {
          throw const ApiException(400, 'Your shopping cart is empty.');
        }

        final lineSnapshots = <Map<String, dynamic>>[];
        var subtotal = 0.0;

        for (final row in itemsRes.rows) {
          final m = row.assoc();
          final qty = _int(m, 'quantity');
          final stock = _int(m, 'stock_qty');
          final pActive = _str(m, 'product_active') == '1';
          final vActive = _str(m, 'variant_active') == '1';
          final name = _str(m, 'product_name');
          final size = _str(m, 'size');

          if (!pActive || !vActive) {
            throw ApiException(409, '"$name" ($size) is no longer available.');
          }
          if (qty <= 0 || qty > stock) {
            throw ApiException(
              409,
              stock <= 0
                  ? '"$name" ($size) is out of stock.'
                  : 'Only $stock left in stock for "$name" ($size).',
            );
          }

          final unitPrice = _round2(_double(m, 'unit_price'));
          final lineTotal = _round2(unitPrice * qty);
          subtotal += lineTotal;

          lineSnapshots.add({
            'product_id': _int(m, 'product_id'),
            'variant_id': _int(m, 'variant_id'),
            'sku_snapshot': _str(m, 'sku'),
            'product_name': name,
            'size': size,
            'colour': _str(m, 'colour'),
            'unit_price': unitPrice,
            'quantity': qty,
            'line_total': lineTotal,
          });
        }

        subtotal = _round2(subtotal);
        final computedShipping =
            subtotal >= freeShippingThreshold ? 0.0 : _round2(shippingFee);
        final totalAmount = _round2(subtotal + computedShipping);

        // 4. Insert order with temporary unique code, then update to ORD-<id>.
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

        // 5. Insert immutable order_items snapshots & decrement variant stock.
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
            UPDATE product_variants
            SET stock_qty = stock_qty - :qty
            WHERE id = :variantId
            ''',
            {'qty': item['quantity'], 'variantId': item['variant_id']},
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

        // 7. Convert & clear the active cart atomically to prevent duplicate orders.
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
    } on MySQLServerException {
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

  Future<List<Map<String, dynamic>>> listAllOrders() async {
    final res = await _db.execute(
      'SELECT * FROM orders ORDER BY created_at DESC, id DESC',
    );
    return _hydrateOrders(res.rows);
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

    final orderId = await _db.transactional<int>((conn) async {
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
        'SELECT variant_id, quantity FROM order_items WHERE order_id = :id',
        {'id': id},
      );
      for (final itemRow in itemsRes.rows) {
        final m = itemRow.assoc();
        final variantId = m['variant_id'];
        if (variantId == null) continue;
        await conn.execute(
          '''
          UPDATE product_variants
          SET stock_qty = stock_qty + :qty
          WHERE id = :variantId
          ''',
          {'qty': _int(m, 'quantity'), 'variantId': int.parse(variantId.toString())},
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

      return id;
    });

    final updated = await getOrderById(
      userId: userId,
      orderIdOrNumber: '$orderId',
    );
    if (updated == null) {
      throw const ApiException(404, 'Order not found.');
    }
    return updated;
  }

  Future<List<Map<String, dynamic>>> _hydrateOrders(
    Iterable<ResultSetRow> orderRows,
  ) async {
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

    return baseList.map((m) {
      final oid = _int(m, 'id');
      final status = _str(m, 'status');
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
        'items': itemsByOrder[oid] ?? const <Map<String, dynamic>>[],
        'payment': payByOrder[oid],
      };
    }).toList();
  }
}
