import 'package:mysql_client_plus/exception.dart';

import '../db/database_service.dart';
import '../utils/json_response.dart';

/// Transactional MySQL repository for Payments, Returns/Exchanges, and Refunds.
///
/// Guarantees:
///   - NEVER stores raw card numbers, CVVs, or UPI PINs.
///   - Prevents duplicate/over-refunds atomically via `SELECT ... FOR UPDATE`.
///   - Restores sellable stock ONCE when eligible returned goods are received.
///   - Writes immutable `inventory_transactions` entries for restocked returns.
class PaymentsReturnsRepository {
  const PaymentsReturnsRepository(this._db);

  final DatabaseService _db;

  int _int(Map<String, dynamic> m, String key, [int fallback = 0]) =>
      m[key] == null ? fallback : (int.tryParse(m[key].toString()) ?? fallback);

  double _num(Map<String, dynamic> m, String key, [double fallback = 0]) =>
      m[key] == null ? fallback : (double.tryParse(m[key].toString()) ?? fallback);

  String _str(Map<String, dynamic> m, String key, [String fallback = '']) =>
      m[key] == null ? fallback : m[key].toString();

  double _round2(double v) => (v * 100).roundToDouble() / 100.0;

  // ---------------------------------------------------------------------------
  // Payments
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> listPayments({
    String? search,
    String? method,
    String? status,
  }) async {
    final where = <String>[];
    final params = <String, dynamic>{};

    final mFilter = method?.trim().toLowerCase();
    if (mFilter != null && mFilter.isNotEmpty && mFilter != 'all') {
      where.add('p.method = :method');
      params['method'] = mFilter;
    }
    final sFilter = status?.trim().toLowerCase();
    if (sFilter != null && sFilter.isNotEmpty && sFilter != 'all') {
      where.add('p.status = :status');
      params['status'] = sFilter;
    }
    final q = search?.trim();
    if (q != null && q.isNotEmpty) {
      final esc = q.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_');
      where.add(
        "(COALESCE(p.transaction_ref, '') LIKE :q ESCAPE '\\\\' OR o.order_number LIKE :q ESCAPE '\\\\' OR o.shipping_name LIKE :q ESCAPE '\\\\')",
      );
      params['q'] = '%$esc%';
    }

    final whereClause = where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}';
    final res = await _db.execute(
      '''
      SELECT p.id, p.order_id, o.order_number, o.shipping_name, p.provider,
             p.method, p.transaction_ref, p.amount, p.currency_code,
             p.status, p.card_brand, p.card_last4, p.paid_at, p.created_at,
             COALESCE((
               SELECT SUM(r.amount) FROM refunds r
               WHERE r.payment_id = p.id AND r.status IN ('pending', 'processed')
             ), 0) AS refunded_amount
      FROM payments p
      JOIN orders o ON o.id = p.order_id
      $whereClause
      ORDER BY p.created_at DESC, p.id DESC
      ''',
      params.isEmpty ? null : params,
    );

    final items = res.rows.map((row) {
      final m = row.assoc();
      final amount = _round2(_num(m, 'amount'));
      final refunded = _round2(_num(m, 'refunded_amount'));
      return {
        'id': _int(m, 'id'),
        'transactionId': m['transaction_ref']?.toString() ?? 'TXN-${_int(m, 'id')}',
        'orderId': _int(m, 'order_id'),
        'orderNumber': _str(m, 'order_number'),
        'customerName': _str(m, 'shipping_name'),
        'provider': _str(m, 'provider'),
        'method': _str(m, 'method'),
        'amount': amount,
        'refundedAmount': refunded,
        'refundableRemaining': _round2((amount - refunded).clamp(0, amount)),
        'currencyCode': _str(m, 'currency_code', 'INR'),
        'status': _str(m, 'status'),
        'cardBrand': m['card_brand']?.toString(),
        'cardLast4': m['card_last4']?.toString(),
        'paidAt': m['paid_at']?.toString(),
        'createdAt': _str(m, 'created_at'),
      };
    }).toList();

    return {
      'items': items,
      'gatewayStatus': {
        'cod': 'active',
        'online': 'not_configured',
      },
    };
  }

  Future<Map<String, dynamic>> updatePaymentStatus({
    required int paymentId,
    required String status,
  }) async {
    final norm = status.trim().toLowerCase();
    if (!const {'pending', 'paid', 'failed', 'partially_refunded', 'refunded'}
        .contains(norm)) {
      throw ApiException(400, 'Invalid payment status "$status".');
    }
    final res = await _db.execute(
      '''
      UPDATE payments
      SET status = :status,
          paid_at = CASE WHEN :status = 'paid' THEN COALESCE(paid_at, CURRENT_TIMESTAMP) ELSE paid_at END
      WHERE id = :id
      ''',
      {'status': norm, 'id': paymentId},
    );
    if (res.affectedRows.toInt() == 0) {
      final exists = await _db.execute('SELECT id FROM payments WHERE id = :id LIMIT 1', {'id': paymentId});
      if (exists.rows.isEmpty) throw const ApiException(404, 'Payment not found.');
    }
    return {'id': paymentId, 'status': norm};
  }

  // ---------------------------------------------------------------------------
  // Returns & Exchanges
  // ---------------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> listReturns({String? status}) async {
    final where = <String>[];
    final params = <String, dynamic>{};
    final st = status?.trim().toLowerCase();
    if (st != null && st.isNotEmpty && st != 'all') {
      where.add('r.status = :status');
      params['status'] = st;
    }
    final whereClause = where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}';
    final res = await _db.execute(
      '''
      SELECT r.id, r.return_number, r.request_type, r.order_id, o.order_number,
             o.shipping_name, r.order_item_id, r.quantity, r.reason,
             r.customer_notes, r.evidence_url, r.admin_notes, r.rejection_reason,
             r.status, r.requested_amount, r.restock_items, r.condition_status,
             r.restocked_at, r.processed_at, r.created_at,
             oi.product_name, oi.sku_snapshot, oi.size, oi.colour, oi.variant_id
      FROM returns r
      JOIN orders o ON o.id = r.order_id
      LEFT JOIN order_items oi ON oi.id = r.order_item_id
      $whereClause
      ORDER BY r.created_at DESC, r.id DESC
      ''',
      params.isEmpty ? null : params,
    );
    return res.rows.map((row) {
      final m = row.assoc();
      return {
        'id': _int(m, 'id'),
        'returnNumber': _str(m, 'return_number'),
        'requestType': _str(m, 'request_type', 'return'),
        'orderId': _int(m, 'order_id'),
        'orderNumber': _str(m, 'order_number'),
        'customerName': _str(m, 'shipping_name'),
        'orderItemId': m['order_item_id'] == null ? null : _int(m, 'order_item_id'),
        'variantId': m['variant_id'] == null ? null : _int(m, 'variant_id'),
        'productName': m['product_name']?.toString(),
        'sku': m['sku_snapshot']?.toString(),
        'variant': m['size'] != null ? '${m['size']} / ${m['colour'] ?? ''}' : null,
        'quantity': _int(m, 'quantity', 1),
        'reason': _str(m, 'reason'),
        'customerNotes': m['customer_notes']?.toString(),
        'evidenceUrl': m['evidence_url']?.toString(),
        'adminNotes': m['admin_notes']?.toString(),
        'rejectionReason': m['rejection_reason']?.toString(),
        'status': _str(m, 'status'),
        'requestedAmount': _round2(_num(m, 'requested_amount')),
        'restockItems': _str(m, 'restock_items') == '1',
        'conditionStatus': _str(m, 'condition_status', 'pending'),
        'restockedAt': m['restocked_at']?.toString(),
        'processedAt': m['processed_at']?.toString(),
        'createdAt': _str(m, 'created_at'),
      };
    }).toList();
  }

  Future<Map<String, dynamic>> createReturnRequest({
    required int orderId,
    int? orderItemId,
    String requestType = 'return',
    required int quantity,
    required String reason,
    required double requestedAmount,
    String? customerNotes,
    String? evidenceUrl,
    bool restockItems = true,
  }) async {
    final normType = requestType.trim().toLowerCase();
    if (normType != 'return' && normType != 'exchange') {
      throw const ApiException(400, 'requestType must be "return" or "exchange".');
    }
    if (quantity <= 0) {
      throw const ApiException(400, 'quantity must be at least 1.');
    }
    if (reason.trim().isEmpty) {
      throw const ApiException(400, 'Return reason is required.');
    }
    if (!requestedAmount.isFinite || requestedAmount < 0) {
      throw const ApiException(400, 'requestedAmount must be non-negative.');
    }
    if (evidenceUrl != null && evidenceUrl.trim().isNotEmpty) {
      final u = evidenceUrl.trim();
      final safe = RegExp(r'^https?://', caseSensitive: false).hasMatch(u) ||
          (RegExp(r'^/?assets/[a-zA-Z0-9_./-]+$').hasMatch(u) && !u.contains('..'));
      if (!safe) {
        throw const ApiException(400, 'Invalid evidenceUrl.');
      }
    }

    final ordRes = await _db.execute(
      'SELECT id, user_id, total_amount FROM orders WHERE id = :id LIMIT 1',
      {'id': orderId},
    );
    if (ordRes.rows.isEmpty) throw const ApiException(404, 'Order not found.');
    final om = ordRes.rows.first.assoc();
    final total = _num(om, 'total_amount');
    if (requestedAmount > total) {
      throw ApiException(400, 'requestedAmount cannot exceed order total ($total).');
    }
    final retNum = 'RET-${DateTime.now().millisecondsSinceEpoch.toString().substring(6)}';

    final insertedId = await _db.withConnection<int>((conn) async {
      final res = await conn.execute(
        '''
        INSERT INTO returns (
          return_number, request_type, order_id, order_item_id, user_id,
          quantity, reason, customer_notes, evidence_url, status,
          requested_amount, restock_items, condition_status
        ) VALUES (
          :num, :type, :oid, :oiid, :uid,
          :qty, :reason, :notes, :ev, 'requested',
          :amt, :restock, 'pending'
        )
        ''',
        {
          'num': retNum,
          'type': normType,
          'oid': orderId,
          'oiid': orderItemId,
          'uid': om['user_id'],
          'qty': quantity,
          'reason': reason.trim(),
          'notes': customerNotes?.trim().isEmpty == true ? null : customerNotes?.trim(),
          'ev': evidenceUrl?.trim().isEmpty == true ? null : evidenceUrl?.trim(),
          'amt': _round2(requestedAmount).toStringAsFixed(2),
          'restock': restockItems ? 1 : 0,
        },
      );
      return res.lastInsertID.toInt();
    });

    final all = await listReturns();
    return all.firstWhere((r) => r['id'] == insertedId);
  }

  /// Approves, rejects, or marks a return/exchange received with condition inspection.
  /// Automatically restores sellable stock ONCE inside a transaction when eligible.
  Future<Map<String, dynamic>> updateReturn({
    required int returnId,
    required Map<String, dynamic> body,
    required int actorUserId,
  }) async {
    final nextStatus = body['status']?.toString().trim().toLowerCase() ?? '';
    if (!const {'approved', 'rejected', 'received', 'refunded', 'closed'}
        .contains(nextStatus)) {
      throw ApiException(400, 'Invalid return status "$nextStatus".');
    }
    final rejectionReason = body['rejectionReason']?.toString().trim() ?? '';
    if (nextStatus == 'rejected' && rejectionReason.isEmpty) {
      throw const ApiException(400, 'Rejection reason is required when rejecting a return.');
    }
    final condition = (body['conditionStatus']?.toString().trim().toLowerCase() ?? '');
    if (condition.isNotEmpty &&
        !const {'pending', 'sellable', 'damaged', 'opened'}.contains(condition)) {
      throw ApiException(400, 'Invalid conditionStatus "$condition".');
    }
    final adminNotes = body['adminNotes']?.toString().trim();

    try {
      await _db.transactional<void>((conn) async {
        // Single-table FOR UPDATE avoids mysql_client_plus 0.2.0 JOIN+FOR UPDATE deadlock crash.
        final retRes = await conn.execute(
          '''
          SELECT *
          FROM returns
          WHERE id = :id
          LIMIT 1
          FOR UPDATE
          ''',
          {'id': returnId},
        );
        if (retRes.rows.isEmpty) throw const ApiException(404, 'Return request not found.');
        final m = retRes.rows.first.assoc();
        int? orderItemVariantId;
        if (m['order_item_id'] != null) {
          final oiRes = await conn.execute(
            '''
            SELECT variant_id, product_id, sku_snapshot
            FROM order_items
            WHERE id = :oiid
            LIMIT 1
            ''',
            {'oiid': _int(m, 'order_item_id')},
          );
          if (oiRes.rows.isNotEmpty) {
            final oim = oiRes.rows.first.assoc();
            if (oim['variant_id'] != null) {
              orderItemVariantId = _int(oim, 'variant_id');
            }
          }
        }
        final effectiveCond = condition.isNotEmpty ? condition : _str(m, 'condition_status', 'pending');
        final restockFlag = _str(m, 'restock_items') == '1';
        final alreadyRestocked = m['restocked_at'] != null;

        await conn.execute(
          '''
          UPDATE returns
          SET status = :status,
              condition_status = :cond,
              rejection_reason = :rej,
              admin_notes = COALESCE(:notes, admin_notes),
              processed_by = :actor,
              processed_at = CURRENT_TIMESTAMP
          WHERE id = :id
          ''',
          {
            'status': nextStatus,
            'cond': effectiveCond,
            'rej': nextStatus == 'rejected' ? rejectionReason : m['rejection_reason'],
            'notes': (adminNotes != null && adminNotes.isNotEmpty) ? adminNotes : null,
            'actor': actorUserId,
            'id': returnId,
          },
        );

        // Restore sellable stock ONCE when received and inspected as sellable.
        if (nextStatus == 'received' &&
            effectiveCond == 'sellable' &&
            restockFlag &&
            !alreadyRestocked &&
            orderItemVariantId != null) {
          final vid = orderItemVariantId;
          final qty = _int(m, 'quantity', 1);
          final vRes = await conn.execute(
            'SELECT product_id, sku, stock_qty FROM product_variants WHERE id = :vid LIMIT 1 FOR UPDATE',
            {'vid': vid},
          );
          if (vRes.rows.isNotEmpty) {
            final vm = vRes.rows.first.assoc();
            final before = _int(vm, 'stock_qty');
            final after = before + qty;
            await conn.execute(
              'UPDATE product_variants SET stock_qty = :after WHERE id = :vid',
              {'after': after, 'vid': vid},
            );
            await conn.execute(
              '''
              INSERT INTO inventory_transactions (
                variant_id, product_id, order_id, actor_user_id, sku_snapshot,
                change_type, qty_delta, qty_before, qty_after, reason, reference_code
              ) VALUES (
                :vid, :pid, :oid, :actor, :sku,
                'return_restore', :delta, :before, :after, 'Return received (sellable)', :ref
              )
              ''',
              {
                'vid': vid,
                'pid': _int(vm, 'product_id'),
                'oid': _int(m, 'order_id'),
                'actor': actorUserId,
                'sku': _str(vm, 'sku'),
                'delta': qty,
                'before': before,
                'after': after,
                'ref': _str(m, 'return_number'),
              },
            );
            await conn.execute(
              'UPDATE returns SET restocked_at = CURRENT_TIMESTAMP WHERE id = :id',
              {'id': returnId},
            );
          }
        }
      });
    } on ApiException {
      rethrow;
    } on MySQLServerException {
      throw const ApiException(500, 'Could not update return request.');
    }

    final all = await listReturns();
    return all.firstWhere((r) => r['id'] == returnId);
  }

  // ---------------------------------------------------------------------------
  // Refunds (duplicate-safe, full & partial)
  // ---------------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> listRefunds() async {
    final res = await _db.execute(
      '''
      SELECT r.id, r.refund_number, r.order_id, o.order_number, o.shipping_name,
             r.payment_id, r.return_id, r.amount, r.currency_code, r.method,
             r.status, r.provider_ref, r.reason, r.processed_at, r.created_at,
             u.email AS processed_by_email
      FROM refunds r
      JOIN orders o ON o.id = r.order_id
      LEFT JOIN users u ON u.id = r.processed_by
      ORDER BY r.created_at DESC, r.id DESC
      ''',
    );
    return res.rows.map((row) {
      final m = row.assoc();
      return {
        'id': _int(m, 'id'),
        'refundNumber': _str(m, 'refund_number'),
        'orderId': _int(m, 'order_id'),
        'orderNumber': _str(m, 'order_number'),
        'customerName': _str(m, 'shipping_name'),
        'paymentId': m['payment_id'] == null ? null : _int(m, 'payment_id'),
        'returnId': m['return_id'] == null ? null : _int(m, 'return_id'),
        'amount': _round2(_num(m, 'amount')),
        'currencyCode': _str(m, 'currency_code', 'INR'),
        'method': _str(m, 'method'),
        'status': _str(m, 'status'),
        'providerRef': m['provider_ref']?.toString(),
        'reason': m['reason']?.toString(),
        'processedByEmail': m['processed_by_email']?.toString(),
        'processedAt': m['processed_at']?.toString(),
        'createdAt': _str(m, 'created_at'),
      };
    }).toList();
  }

  /// Creates a full or partial refund atomically, preventing duplicate/over-refunds.
  Future<Map<String, dynamic>> createRefund({
    required int orderId,
    int? returnId,
    required double amount,
    required String method,
    required String status,
    required String reason,
    String? providerRef,
    required int actorUserId,
  }) async {
    if (!amount.isFinite || amount <= 0 || amount > 99999999.99) {
      throw const ApiException(400, 'Refund amount must be a positive number.');
    }
    final normMethod = method.trim().toLowerCase();
    if (!const {'original_method', 'bank_transfer', 'store_credit', 'cod_cash', 'manual'}
        .contains(normMethod)) {
      throw ApiException(400, 'Invalid refund method "$method".');
    }
    final normStatus = status.trim().toLowerCase();
    if (!const {'pending', 'processed'}.contains(normStatus)) {
      throw const ApiException(400, 'Initial refund status must be pending or processed.');
    }
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty) {
      throw const ApiException(400, 'Refund reason is required.');
    }
    final cleanRef = providerRef?.trim();

    late final int refundId;
    try {
      refundId = await _db.transactional<int>((conn) async {
        final ordRes = await conn.execute(
          'SELECT id, total_amount, currency_code, status FROM orders WHERE id = :id LIMIT 1 FOR UPDATE',
          {'id': orderId},
        );
        if (ordRes.rows.isEmpty) throw const ApiException(404, 'Order not found.');
        final om = ordRes.rows.first.assoc();
        final orderTotal = _round2(_num(om, 'total_amount'));
        final currency = _str(om, 'currency_code', 'INR');

        // Lock active payment (if any).
        final payRes = await conn.execute(
          'SELECT id, amount FROM payments WHERE order_id = :id ORDER BY id DESC LIMIT 1 FOR UPDATE',
          {'id': orderId},
        );
        final paymentId = payRes.rows.isEmpty ? null : _int(payRes.rows.first.assoc(), 'id');
        final maxRefundable = payRes.rows.isEmpty
            ? orderTotal
            : _round2(_num(payRes.rows.first.assoc(), 'amount'));

        // Sum existing pending + processed refunds to block duplicates / over-refunds.
        final sumRes = await conn.execute(
          '''
          SELECT COALESCE(SUM(amount), 0) AS refunded
          FROM refunds
          WHERE order_id = :id AND status IN ('pending', 'processed')
          ''',
          {'id': orderId},
        );
        final alreadyRefunded = _round2(_num(sumRes.rows.first.assoc(), 'refunded'));
        final remaining = _round2(maxRefundable - alreadyRefunded);
        if (amount > remaining + 0.001) {
          throw ApiException(
            409,
            'Refund exceeds remaining refundable balance (remaining: $remaining, already refunded: $alreadyRefunded).',
          );
        }

        final refundNumber = 'RF-${DateTime.now().millisecondsSinceEpoch.toString().substring(6)}';
        final ins = await conn.execute(
          '''
          INSERT INTO refunds (
            refund_number, order_id, payment_id, return_id, amount,
            currency_code, method, status, provider_ref, reason,
            processed_by, processed_at
          ) VALUES (
            :num, :oid, :pid, :rid, :amt,
            :cur, :method, :status, :ref, :reason,
            :actor, :processedAt
          )
          ''',
          {
            'num': refundNumber,
            'oid': orderId,
            'pid': paymentId,
            'rid': returnId,
            'amt': _round2(amount).toStringAsFixed(2),
            'cur': currency,
            'method': normMethod,
            'status': normStatus,
            'ref': (cleanRef != null && cleanRef.isNotEmpty) ? cleanRef : null,
            'reason': cleanReason.length > 255 ? cleanReason.substring(0, 255) : cleanReason,
            'actor': actorUserId,
            'processedAt': normStatus == 'processed' ? DateTime.now().toIso8601String().replaceFirst('T', ' ').split('.').first : null,
          },
        );

        final newTotalRefunded = _round2(alreadyRefunded + amount);
        if (paymentId != null && normStatus == 'processed') {
          final payStatus = newTotalRefunded >= maxRefundable - 0.001
              ? 'refunded'
              : 'partially_refunded';
          await conn.execute(
            'UPDATE payments SET status = :st WHERE id = :pid',
            {'st': payStatus, 'pid': paymentId},
          );
        }
        if (newTotalRefunded >= orderTotal - 0.001 && normStatus == 'processed') {
          await conn.execute(
            "UPDATE orders SET status = 'refunded' WHERE id = :oid",
            {'oid': orderId},
          );
        }
        if (returnId != null && normStatus == 'processed') {
          await conn.execute(
            "UPDATE returns SET status = 'refunded', processed_by = :actor, processed_at = CURRENT_TIMESTAMP WHERE id = :rid",
            {'actor': actorUserId, 'rid': returnId},
          );
        }

        return ins.lastInsertID.toInt();
      });
    } on ApiException {
      rethrow;
    } on MySQLServerException catch (e) {
      if (e.errorCode == 1062) {
        throw const ApiException(409, 'Duplicate refund transaction reference.');
      }
      throw const ApiException(500, 'Could not create refund.');
    }

    final all = await listRefunds();
    return all.firstWhere((r) => r['id'] == refundId);
  }
}
