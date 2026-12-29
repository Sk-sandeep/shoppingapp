import '../db/database_service.dart';
import '../utils/json_response.dart';
import 'product_repository.dart';

/// MySQL repository for authenticated user wishlists (`wishlist`).
/// Composite PK `(user_id, product_id)` prevents duplicate entries natively.
class WishlistRepository {
  const WishlistRepository(this._db, this._products);

  final DatabaseService _db;
  final ProductRepository _products;

  Future<Map<String, dynamic>> listWishlist(int userId) async {
    final res = await _db.execute(
      '''
      SELECT p.slug
      FROM wishlist w
      JOIN products p ON p.id = w.product_id
      WHERE w.user_id = :userId AND p.is_active = TRUE
      ORDER BY w.created_at DESC
      ''',
      {'userId': userId},
    );

    final items = <Map<String, dynamic>>[];
    for (final row in res.rows) {
      final slug = row.assoc()['slug']?.toString();
      if (slug == null || slug.isEmpty) continue;
      final hydrated = await _products.findProductByIdOrSlug(slug);
      if (hydrated != null) items.add(hydrated);
    }

    return {'items': items, 'count': items.length};
  }

  Future<Map<String, dynamic>> addProduct({
    required int userId,
    required String productIdOrSlug,
  }) async {
    final product = await _products.findProductByIdOrSlug(productIdOrSlug);
    if (product == null) {
      throw ApiException(404, 'Product "$productIdOrSlug" not found.');
    }
    final productDbId = product['dbId'] as int;

    // INSERT IGNORE prevents duplicate `(user_id, product_id)` records cleanly.
    await _db.execute(
      '''
      INSERT IGNORE INTO wishlist (user_id, product_id)
      VALUES (:userId, :productId)
      ''',
      {'userId': userId, 'productId': productDbId},
    );

    return listWishlist(userId);
  }

  Future<Map<String, dynamic>> removeProduct({
    required int userId,
    required String productIdOrSlug,
  }) async {
    final trimmed = productIdOrSlug.trim();
    final numericId = int.tryParse(trimmed);
    final res = await _db.execute(
      '''
      SELECT id
      FROM products
      WHERE ${numericId != null ? '(id = :numId OR slug = :slug)' : 'slug = :slug'}
      LIMIT 1
      ''',
      numericId != null
          ? {'numId': numericId, 'slug': trimmed}
          : {'slug': trimmed},
    );
    if (res.rows.isNotEmpty) {
      final productDbId = int.parse(res.rows.first.assoc()['id'].toString());
      await _db.execute(
        '''
        DELETE FROM wishlist
        WHERE user_id = :userId AND product_id = :productId
        ''',
        {'userId': userId, 'productId': productDbId},
      );
    }
    return listWishlist(userId);
  }
}
