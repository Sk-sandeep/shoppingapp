import 'package:mysql_client_plus/exception.dart';
import 'package:mysql_client_plus/mysql_client_plus.dart';

import '../db/database_service.dart';
import '../utils/json_response.dart';

/// MySQL repository for authenticated user carts (`carts` + `cart_items`).
///
/// Enforces:
/// - Ownership scoped strictly to the authenticated `userId`
/// - No duplicate `(cart_id, variant_id)` rows (increments existing row)
/// - Authoritative stock validation against `product_variants.stock_qty`
/// - Backend-calculated subtotal, shipping fee, and total using DECIMAL prices
class CartRepository {
  const CartRepository(this._db);

  final DatabaseService _db;

  int _int(Map<String, dynamic> row, String key, [int fallback = 0]) {
    final v = row[key];
    return v == null ? fallback : (int.tryParse(v.toString()) ?? fallback);
  }

  double _double(Map<String, dynamic> row, String key, [double fallback = 0]) {
    final v = row[key];
    return v == null ? fallback : (double.tryParse(v.toString()) ?? fallback);
  }

  String _str(Map<String, dynamic> row, String key, [String fallback = '']) {
    final v = row[key];
    return v == null ? fallback : v.toString();
  }

  bool _bool(Map<String, dynamic> row, String key) {
    final v = row[key]?.toString().toLowerCase();
    return v == '1' || v == 'true';
  }

  double _round2(double value) => (value * 100).roundToDouble() / 100.0;

  /// Finds the user's active cart or creates one.
  Future<int> getOrCreateActiveCartId(int userId) async {
    return _db.transactional<int>((conn) => _getOrCreateActiveCartIdTx(conn, userId));
  }

  /// Locks the user row briefly to prevent concurrent creation of duplicate
  /// active carts for the same user.
  Future<int> _getOrCreateActiveCartIdTx(
    MySQLConnection conn,
    int userId,
  ) async {
    await conn.execute(
      'SELECT id FROM users WHERE id = :userId FOR UPDATE',
      {'userId': userId},
    );
    final existing = await conn.execute(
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
    if (existing.rows.isNotEmpty) {
      return _int(existing.rows.first.assoc(), 'id');
    }

    final inserted = await conn.execute(
      '''
      INSERT INTO carts (user_id, status)
      VALUES (:userId, 'active')
      ''',
      {'userId': userId},
    );
    return inserted.lastInsertID.toInt();
  }

  /// Returns hydrated cart items and backend-calculated totals for [userId].
  Future<Map<String, dynamic>> getCart(
    int userId, {
    double freeShippingThreshold = 250.0,
    double shippingFee = 12.0,
  }) async {
    final res = await _db.execute(
      '''
      SELECT
        ci.id AS cart_item_id,
        ci.quantity,
        v.id AS variant_id,
        v.sku,
        v.size,
        v.colour,
        v.colour_hex,
        v.stock_qty,
        COALESCE(v.price_override, p.base_price) AS unit_price,
        p.id AS product_db_id,
        p.slug AS product_slug,
        p.name AS product_name,
        p.base_price,
        p.description,
        p.material,
        p.card_color,
        p.is_dark_card,
        p.in_new_in,
        p.in_best_sellers,
        p.is_featured,
        c.slug AS category_slug,
        c.name AS category_name,
        COALESCE(
          (
            SELECT pi.image_url
            FROM product_images pi
            WHERE pi.product_id = p.id
            ORDER BY pi.is_primary DESC, pi.sort_order ASC, pi.id ASC
            LIMIT 1
          ),
          'assets/images/field_watch.jpg'
        ) AS image_url
      FROM carts ct
      JOIN cart_items ci ON ci.cart_id = ct.id
      JOIN product_variants v ON v.id = ci.variant_id
      JOIN products p ON p.id = v.product_id
      JOIN categories c ON c.id = p.category_id
      WHERE ct.user_id = :userId
        AND ct.status = 'active'
        AND p.is_active = TRUE
        AND v.is_active = TRUE
      ORDER BY ci.created_at DESC, ci.id DESC
      ''',
      {'userId': userId},
    );

    final items = <Map<String, dynamic>>[];
    var itemCount = 0;
    var subtotal = 0.0;

    for (final row in res.rows) {
      final m = row.assoc();
      final qty = _int(m, 'quantity');
      final unitPrice = _round2(_double(m, 'unit_price'));
      final lineTotal = _round2(unitPrice * qty);
      final stockQty = _int(m, 'stock_qty');

      itemCount += qty;
      subtotal += lineTotal;

      items.add({
        'cartItemId': _int(m, 'cart_item_id'),
        'variantId': _int(m, 'variant_id'),
        'sku': _str(m, 'sku'),
        'size': _str(m, 'size'),
        'colour': _str(m, 'colour'),
        'colourHex': m['colour_hex']?.toString(),
        'quantity': qty,
        'unitPrice': unitPrice,
        'lineTotal': lineTotal,
        'stockQty': stockQty,
        'inStock': stockQty > 0,
        'product': {
          'dbId': _int(m, 'product_db_id'),
          'id': _str(m, 'product_slug'),
          'slug': _str(m, 'product_slug'),
          'name': _str(m, 'product_name'),
          'price': _round2(_double(m, 'base_price')),
          'categoryId': _str(m, 'category_slug'),
          'categoryName': _str(m, 'category_name'),
          'imagePath': _str(m, 'image_url'),
          'cardColor': _str(m, 'card_color', '#ECEDEF'),
          'isDarkCard': _bool(m, 'is_dark_card'),
          'description': _str(m, 'description'),
          'material': _str(m, 'material', 'Curated studio edition'),
          'inNewIn': _bool(m, 'in_new_in'),
          'inBestSellers': _bool(m, 'in_best_sellers'),
          'isFeatured': _bool(m, 'is_featured'),
          'sizes': [_str(m, 'size')],
          'colours': [_str(m, 'colour')],
          'totalStock': stockQty,
          'inStock': stockQty > 0,
        },
      });
    }

    subtotal = _round2(subtotal);
    final computedShipping = (subtotal <= 0 || subtotal >= freeShippingThreshold)
        ? 0.0
        : _round2(shippingFee);
    final total = _round2(subtotal + computedShipping);

    return {
      'items': items,
      'itemCount': itemCount,
      'subtotal': subtotal,
      'shippingFee': computedShipping,
      'freeShippingThreshold': _round2(freeShippingThreshold),
      'total': total,
    };
  }

  /// Adds a product variant to the authenticated user's cart.
  /// If the variant already exists in the cart, increments its quantity cleanly
  /// while validating against live `product_variants.stock_qty`.
  Future<Map<String, dynamic>> addItem({
    required int userId,
    int? variantId,
    String? productIdOrSlug,
    String? size,
    String? colour,
    int quantity = 1,
    double freeShippingThreshold = 250.0,
    double shippingFee = 12.0,
  }) async {
    if (quantity < 1 || quantity > 99) {
      throw const ApiException(400, 'Quantity must be between 1 and 99.');
    }

    final variant = await _resolveVariant(
      variantId: variantId,
      productIdOrSlug: productIdOrSlug,
      size: size,
      colour: colour,
    );
    final resolvedVariantId = _int(variant, 'id');

    try {
      await _db.transactional<void>((conn) async {
        final cartId = await _getOrCreateActiveCartIdTx(conn, userId);

        final vRes = await conn.execute(
          '''
          SELECT v.stock_qty, v.is_active AS variant_active, p.is_active AS product_active
          FROM product_variants v
          JOIN products p ON p.id = v.product_id
          WHERE v.id = :variantId
          LIMIT 1
          FOR UPDATE
          ''',
          {'variantId': resolvedVariantId},
        );
        if (vRes.rows.isEmpty) {
          throw const ApiException(404, 'Product variant not found.');
        }
        final vRow = vRes.rows.first.assoc();
        if (!_bool(vRow, 'variant_active') || !_bool(vRow, 'product_active')) {
          throw const ApiException(404, 'Product variant not found.');
        }
        final stockQty = _int(vRow, 'stock_qty');
        if (stockQty <= 0) {
          throw const ApiException(409, 'This item is currently out of stock.');
        }

        final existing = await conn.execute(
          '''
          SELECT id, quantity
          FROM cart_items
          WHERE cart_id = :cartId AND variant_id = :variantId
          LIMIT 1
          FOR UPDATE
          ''',
          {'cartId': cartId, 'variantId': resolvedVariantId},
        );

        if (existing.rows.isNotEmpty) {
          final row = existing.rows.first.assoc();
          final itemId = _int(row, 'id');
          final nextQty = _int(row, 'quantity') + quantity;
          if (nextQty > stockQty) {
            throw ApiException(
              409,
              'Only $stockQty left in stock for this variant.',
            );
          }
          await conn.execute(
            '''
            UPDATE cart_items
            SET quantity = :qty
            WHERE id = :id AND cart_id = :cartId
            ''',
            {'qty': nextQty, 'id': itemId, 'cartId': cartId},
          );
        } else {
          if (quantity > stockQty) {
            throw ApiException(
              409,
              'Only $stockQty left in stock for this variant.',
            );
          }
          await conn.execute(
            '''
            INSERT INTO cart_items (cart_id, variant_id, quantity)
            VALUES (:cartId, :variantId, :qty)
            ON DUPLICATE KEY UPDATE quantity = quantity + VALUES(quantity)
            ''',
            {'cartId': cartId, 'variantId': resolvedVariantId, 'qty': quantity},
          );
        }
      });
    } on ApiException {
      rethrow;
    } on MySQLServerException catch (e) {
      if (e.errorCode == 1213 || e.errorCode == 1205 || e.errorCode == 1062) {
        throw const ApiException(
          409,
          'Cart update conflicted with another request. Please try again.',
        );
      }
      throw const ApiException(500, 'Could not update cart.');
    } on MySQLClientException {
      throw const ApiException(503, 'Database connection unavailable.');
    }

    return getCart(
      userId,
      freeShippingThreshold: freeShippingThreshold,
      shippingFee: shippingFee,
    );
  }

  /// Updates quantity of a cart item owned by [userId].
  /// Setting `quantity <= 0` removes the item. Rejects over-stock quantities with `409`.
  Future<Map<String, dynamic>> updateItemQuantity({
    required int userId,
    required int cartItemId,
    required int quantity,
    double freeShippingThreshold = 250.0,
    double shippingFee = 12.0,
  }) async {
    final res = await _db.execute(
      '''
      SELECT ci.id, v.stock_qty
      FROM cart_items ci
      JOIN carts c ON c.id = ci.cart_id
      JOIN product_variants v ON v.id = ci.variant_id
      WHERE ci.id = :itemId AND c.user_id = :userId AND c.status = 'active'
      LIMIT 1
      ''',
      {'itemId': cartItemId, 'userId': userId},
    );

    if (res.rows.isEmpty) {
      throw const ApiException(404, 'Cart item not found.');
    }

    if (quantity <= 0) {
      return removeItem(
        userId: userId,
        cartItemId: cartItemId,
        freeShippingThreshold: freeShippingThreshold,
        shippingFee: shippingFee,
      );
    }

    final stockQty = _int(res.rows.first.assoc(), 'stock_qty');
    if (quantity > stockQty) {
      throw ApiException(
        409,
        stockQty <= 0
            ? 'This item is currently out of stock.'
            : 'Only $stockQty left in stock for this variant.',
      );
    }

    await _db.execute(
      '''
      UPDATE cart_items ci
      JOIN carts c ON c.id = ci.cart_id
      SET ci.quantity = :qty
      WHERE ci.id = :itemId AND c.user_id = :userId AND c.status = 'active'
      ''',
      {'qty': quantity, 'itemId': cartItemId, 'userId': userId},
    );

    return getCart(
      userId,
      freeShippingThreshold: freeShippingThreshold,
      shippingFee: shippingFee,
    );
  }

  /// Removes a cart item strictly owned by [userId].
  Future<Map<String, dynamic>> removeItem({
    required int userId,
    required int cartItemId,
    double freeShippingThreshold = 250.0,
    double shippingFee = 12.0,
  }) async {
    final ownership = await _db.execute(
      '''
      SELECT ci.id
      FROM cart_items ci
      JOIN carts c ON c.id = ci.cart_id
      WHERE ci.id = :itemId AND c.user_id = :userId AND c.status = 'active'
      LIMIT 1
      ''',
      {'itemId': cartItemId, 'userId': userId},
    );

    if (ownership.rows.isEmpty) {
      throw const ApiException(404, 'Cart item not found.');
    }

    await _db.execute(
      '''
      DELETE ci
      FROM cart_items ci
      JOIN carts c ON c.id = ci.cart_id
      WHERE ci.id = :itemId AND c.user_id = :userId AND c.status = 'active'
      ''',
      {'itemId': cartItemId, 'userId': userId},
    );

    return getCart(
      userId,
      freeShippingThreshold: freeShippingThreshold,
      shippingFee: shippingFee,
    );
  }

  Future<Map<String, dynamic>> _resolveVariant({
    int? variantId,
    String? productIdOrSlug,
    String? size,
    String? colour,
  }) async {
    if (variantId != null) {
      final res = await _db.execute(
        '''
        SELECT v.id, v.stock_qty
        FROM product_variants v
        JOIN products p ON p.id = v.product_id
        WHERE v.id = :variantId AND v.is_active = TRUE AND p.is_active = TRUE
        LIMIT 1
        ''',
        {'variantId': variantId},
      );
      if (res.rows.isEmpty) {
        throw const ApiException(404, 'Product variant not found.');
      }
      return res.rows.first.assoc();
    }

    final prod = productIdOrSlug?.trim() ?? '';
    if (prod.isEmpty) {
      throw const ApiException(
        400,
        'Provide either "variantId" or "productId".',
      );
    }

    final numericId = int.tryParse(prod);
    final where = <String>[
      'v.is_active = TRUE',
      'p.is_active = TRUE',
      numericId != null ? '(p.id = :prodId OR p.slug = :prodSlug)' : 'p.slug = :prodSlug',
    ];
    final params = <String, dynamic>{
      'prodSlug': prod,
      if (numericId != null) 'prodId': numericId,
    };

    if (size != null && size.trim().isNotEmpty) {
      where.add('LOWER(v.size) = LOWER(:size)');
      params['size'] = size.trim();
    }
    if (colour != null && colour.trim().isNotEmpty) {
      where.add('LOWER(v.colour) = LOWER(:colour)');
      params['colour'] = colour.trim();
    }

    final res = await _db.execute(
      '''
      SELECT v.id, v.stock_qty
      FROM product_variants v
      JOIN products p ON p.id = v.product_id
      WHERE ${where.join(' AND ')}
      ORDER BY v.stock_qty DESC, v.id ASC
      LIMIT 1
      ''',
      params,
    );

    if (res.rows.isEmpty) {
      throw const ApiException(404, 'Matching product variant not found.');
    }
    return res.rows.first.assoc();
  }
}
