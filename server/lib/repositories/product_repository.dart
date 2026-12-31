import 'dart:convert';

import 'package:mysql_client_plus/mysql_client_plus.dart';

import '../db/database_service.dart';
import '../utils/json_response.dart';

/// Filter criteria for `GET /api/products`.
class ProductQuery {
  const ProductQuery({
    this.category,
    this.search,
    this.minPrice,
    this.maxPrice,
    this.size,
    this.colour,
  });

  final String? category;
  final String? search;
  final double? minPrice;
  final double? maxPrice;
  final String? size;
  final String? colour;
}

/// MySQL repository for categories, products, product images, and variant stock.
/// Uses 100% parameterized SQL queries and batch hydration (no N+1 queries).
class ProductRepository {
  const ProductRepository(this._db);

  final DatabaseService _db;

  String? _str(Map<String, dynamic> row, String key) {
    final v = row[key];
    return v == null ? null : v.toString();
  }

  double _num(Map<String, dynamic> row, String key, [double fallback = 0]) {
    final v = row[key];
    if (v == null) return fallback;
    return double.tryParse(v.toString()) ?? fallback;
  }

  int _int(Map<String, dynamic> row, String key, [int fallback = 0]) {
    final v = row[key];
    if (v == null) return fallback;
    return int.tryParse(v.toString()) ?? fallback;
  }

  bool _bool(Map<String, dynamic> row, String key) {
    final v = row[key]?.toString().toLowerCase();
    return v == '1' || v == 'true';
  }

  String _escapeLike(String input) => input
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll('_', r'\_');

  /// Returns active categories with dynamically computed active product counts.
  Future<List<Map<String, dynamic>>> listCategories() async {
    final res = await _db.execute('''
      SELECT
        c.id,
        c.parent_id,
        c.slug,
        c.name,
        c.description,
        c.image_url,
        c.card_color,
        c.is_dark_card,
        c.sort_order,
        COUNT(p.id) AS product_count
      FROM categories c
      LEFT JOIN products p
        ON p.category_id = c.id AND p.is_active = TRUE AND p.is_archived = FALSE
      WHERE c.is_active = TRUE AND c.is_archived = FALSE
      GROUP BY c.id, c.parent_id, c.slug, c.name, c.description, c.image_url, c.card_color, c.is_dark_card, c.sort_order
      ORDER BY c.sort_order ASC, c.name ASC
    ''');

    return res.rows.map((r) {
      final m = r.assoc();
      return <String, dynamic>{
        'dbId': _int(m, 'id'),
        'parentId': m['parent_id'] == null ? null : _int(m, 'parent_id'),
        'id': _str(m, 'slug') ?? _str(m, 'id') ?? '',
        'slug': _str(m, 'slug') ?? '',
        'name': _str(m, 'name') ?? '',
        'description': _str(m, 'description') ?? '',
        'count': _int(m, 'product_count'),
        'imagePath': _str(m, 'image_url') ?? 'assets/images/field_watch.jpg',
        'cardColor': _str(m, 'card_color') ?? '#ECEDEF',
        'isDarkCard': _bool(m, 'is_dark_card'),
        'sortOrder': _int(m, 'sort_order'),
      };
    }).toList();
  }

  /// Checks whether a category exists by numeric ID or slug.
  Future<Map<String, dynamic>?> findCategory(String idOrSlug) async {
    final trimmed = idOrSlug.trim();
    if (trimmed.isEmpty) return null;
    final numericId = int.tryParse(trimmed);
    final res = await _db.execute(
      '''
      SELECT c.id, c.slug, c.name, c.description, c.image_url, c.card_color, c.is_dark_card,
             COUNT(p.id) AS product_count
      FROM categories c
      LEFT JOIN products p ON p.category_id = c.id AND p.is_active = TRUE AND p.is_archived = FALSE
      WHERE c.is_active = TRUE
        AND ${numericId != null ? 'c.id = :numericId' : 'c.slug = :slug'}
      GROUP BY c.id, c.slug, c.name, c.description, c.image_url, c.card_color, c.is_dark_card
      LIMIT 1
      ''',
      numericId != null ? {'numericId': numericId} : {'slug': trimmed},
    );
    if (res.rows.isEmpty) return null;
    final m = res.rows.first.assoc();
    return <String, dynamic>{
      'dbId': _int(m, 'id'),
      'id': _str(m, 'slug') ?? '',
      'slug': _str(m, 'slug') ?? '',
      'name': _str(m, 'name') ?? '',
      'description': _str(m, 'description') ?? '',
      'count': _int(m, 'product_count'),
      'imagePath': _str(m, 'image_url') ?? 'assets/images/field_watch.jpg',
      'cardColor': _str(m, 'card_color') ?? '#ECEDEF',
      'isDarkCard': _bool(m, 'is_dark_card'),
    };
  }

  /// Returns active products filtered by category, search text, price range,
  /// size, and colour — fully hydrated with images, variants, and stock totals.
  Future<List<Map<String, dynamic>>> listProducts([
    ProductQuery query = const ProductQuery(),
  ]) async {
    final where = <String>[
      'p.is_active = TRUE',
      'p.is_archived = FALSE',
      'c.is_active = TRUE',
    ];
    final params = <String, dynamic>{};

    final cat = query.category?.trim();
    if (cat != null && cat.isNotEmpty) {
      final catId = int.tryParse(cat);
      if (catId != null) {
        where.add('(c.id = :catId OR c.slug = :catSlug)');
        params['catId'] = catId;
        params['catSlug'] = cat;
      } else {
        where.add('c.slug = :catSlug');
        params['catSlug'] = cat.toLowerCase();
      }
    }

    final search = query.search?.trim();
    if (search != null && search.isNotEmpty) {
      where.add(
        "(p.name LIKE :q ESCAPE '\\\\' OR p.description LIKE :q ESCAPE '\\\\' OR COALESCE(p.material, '') LIKE :q ESCAPE '\\\\' OR COALESCE(p.brand, '') LIKE :q ESCAPE '\\\\' OR COALESCE(p.sku, '') LIKE :q ESCAPE '\\\\' OR c.name LIKE :q ESCAPE '\\\\')",
      );
      params['q'] = '%${_escapeLike(search)}%';
    }

    if (query.minPrice != null) {
      where.add('''
        (p.base_price >= :minPrice OR EXISTS (
          SELECT 1 FROM product_variants pv_min
          WHERE pv_min.product_id = p.id
            AND pv_min.is_active = TRUE
            AND COALESCE(pv_min.price_override, p.base_price) >= :minPrice
        ))
      ''');
      params['minPrice'] = query.minPrice;
    }

    if (query.maxPrice != null) {
      where.add('''
        (p.base_price <= :maxPrice OR EXISTS (
          SELECT 1 FROM product_variants pv_max
          WHERE pv_max.product_id = p.id
            AND pv_max.is_active = TRUE
            AND COALESCE(pv_max.price_override, p.base_price) <= :maxPrice
        ))
      ''');
      params['maxPrice'] = query.maxPrice;
    }

    final size = query.size?.trim();
    if (size != null && size.isNotEmpty) {
      where.add('''
        EXISTS (
          SELECT 1 FROM product_variants pv_sz
          WHERE pv_sz.product_id = p.id
            AND pv_sz.is_active = TRUE
            AND LOWER(pv_sz.size) = LOWER(:size)
        )
      ''');
      params['size'] = size;
    }

    final colour = query.colour?.trim();
    if (colour != null && colour.isNotEmpty) {
      where.add('''
        EXISTS (
          SELECT 1 FROM product_variants pv_cl
          WHERE pv_cl.product_id = p.id
            AND pv_cl.is_active = TRUE
            AND LOWER(pv_cl.colour) LIKE LOWER(:colour) ESCAPE '\\\\'
        )
      ''');
      params['colour'] = '%${_escapeLike(colour)}%';
    }

    final res = await _db.execute(
      '''
      SELECT
        p.id,
        p.slug,
        p.name,
        p.description,
        p.material,
        p.base_price,
        p.card_color,
        p.is_dark_card,
        p.in_new_in,
        p.in_best_sellers,
        p.is_featured,
        p.created_at,
        c.id AS category_db_id,
        c.slug AS category_slug,
        c.name AS category_name
      FROM products p
      JOIN categories c ON c.id = p.category_id
      WHERE ${where.join(' AND ')}
      ORDER BY p.is_featured DESC, p.in_new_in DESC, p.id ASC
      ''',
      params,
    );

    if (res.rows.isEmpty) return <Map<String, dynamic>>[];
    return _hydrateProducts(res.rows);
  }

  /// Returns active products matching [ids] in batch (preserving input order).
  Future<List<Map<String, dynamic>>> findProductsByIds(List<int> ids) async {
    if (ids.isEmpty) return <Map<String, dynamic>>[];
    final params = <String, dynamic>{};
    final placeholders = <String>[];
    for (var i = 0; i < ids.length; i++) {
      final key = 'wpid$i';
      placeholders.add(':$key');
      params[key] = ids[i];
    }
    final res = await _db.execute(
      '''
      SELECT
        p.id,
        p.slug,
        p.name,
        p.description,
        p.material,
        p.base_price,
        p.card_color,
        p.is_dark_card,
        p.in_new_in,
        p.in_best_sellers,
        p.is_featured,
        p.created_at,
        c.id AS category_db_id,
        c.slug AS category_slug,
        c.name AS category_name
      FROM products p
      JOIN categories c ON c.id = p.category_id
      WHERE p.is_active = TRUE
        AND c.is_active = TRUE
        AND p.id IN (${placeholders.join(', ')})
      ''',
      params,
    );
    if (res.rows.isEmpty) return <Map<String, dynamic>>[];
    final hydrated = await _hydrateProducts(res.rows);
    final byId = <int, Map<String, dynamic>>{
      for (final p in hydrated) p['dbId'] as int: p,
    };
    return <Map<String, dynamic>>[
      for (final id in ids)
        if (byId.containsKey(id)) byId[id]!,
    ];
  }

  /// Returns a single active product by numeric `id` or string `slug`.
  Future<Map<String, dynamic>?> findProductByIdOrSlug(String idOrSlug) async {
    final trimmed = idOrSlug.trim();
    if (trimmed.isEmpty) return null;
    final numericId = int.tryParse(trimmed);
    final res = await _db.execute(
      '''
      SELECT
        p.id,
        p.slug,
        p.sku,
        p.brand,
        p.name,
        p.description,
        p.material,
        p.attributes_json,
        p.base_price,
        p.compare_at_price,
        p.card_color,
        p.is_dark_card,
        p.in_new_in,
        p.in_best_sellers,
        p.is_featured,
        p.created_at,
        c.id AS category_db_id,
        c.slug AS category_slug,
        c.name AS category_name
      FROM products p
      JOIN categories c ON c.id = p.category_id
      WHERE p.is_active = TRUE
        AND p.is_archived = FALSE
        AND c.is_active = TRUE
        AND ${numericId != null ? '(p.id = :numericId OR p.slug = :slug)' : 'p.slug = :slug'}
      LIMIT 1
      ''',
      numericId != null
          ? {'numericId': numericId, 'slug': trimmed}
          : {'slug': trimmed},
    );
    if (res.rows.isEmpty) return null;
    final hydrated = await _hydrateProducts(res.rows);
    return hydrated.first;
  }

  /// Returns all ordered images for a product (404 if product doesn't exist).
  Future<Map<String, dynamic>> getProductImages(String idOrSlug) async {
    final product = await findProductByIdOrSlug(idOrSlug);
    if (product == null) {
      throw ApiException(404, 'Product "$idOrSlug" not found.');
    }
    return {
      'productId': product['dbId'],
      'slug': product['slug'],
      'name': product['name'],
      'images': product['images'],
    };
  }

  /// Returns live per-variant stock and total stock for a product.
  Future<Map<String, dynamic>> getProductStock(String idOrSlug) async {
    final product = await findProductByIdOrSlug(idOrSlug);
    if (product == null) {
      throw ApiException(404, 'Product "$idOrSlug" not found.');
    }
    final variants = product['variants'] as List<Map<String, dynamic>>;
    final totalStock = product['totalStock'] as int;
    return {
      'productId': product['dbId'],
      'slug': product['slug'],
      'name': product['name'],
      'totalStock': totalStock,
      'inStock': totalStock > 0,
      'variants': variants
          .map(
            (v) => {
              'id': v['id'],
              'sku': v['sku'],
              'size': v['size'],
              'colour': v['colour'],
              'colourHex': v['colourHex'],
              'price': v['price'],
              'stockQty': v['stockQty'],
              'inStock': v['inStock'],
            },
          )
          .toList(),
    };
  }

  Future<List<Map<String, dynamic>>> _hydrateProducts(
    Iterable<ResultSetRow> productRows,
  ) async {
    final baseList = productRows.map((r) => r.assoc()).toList();
    final idParams = <String, dynamic>{};
    final placeholders = <String>[];
    for (var i = 0; i < baseList.length; i++) {
      final key = 'pid$i';
      placeholders.add(':$key');
      idParams[key] = _int(baseList[i], 'id');
    }
    final inClause = placeholders.join(', ');

    // Batch-load all product images.
    final imagesRes = await _db.execute(
      '''
      SELECT id, product_id, image_url, alt_text, is_primary, sort_order
      FROM product_images
      WHERE product_id IN ($inClause)
      ORDER BY is_primary DESC, sort_order ASC, id ASC
      ''',
      idParams,
    );
    final imagesByProduct = <int, List<Map<String, dynamic>>>{};
    for (final row in imagesRes.rows) {
      final m = row.assoc();
      final pid = _int(m, 'product_id');
      imagesByProduct.putIfAbsent(pid, () => []).add({
        'id': _int(m, 'id'),
        'imageUrl': _str(m, 'image_url') ?? '',
        'altText': _str(m, 'alt_text') ?? '',
        'isPrimary': _bool(m, 'is_primary'),
        'sortOrder': _int(m, 'sort_order'),
      });
    }

    // Batch-load all active variants & stock.
    final variantsRes = await _db.execute(
      '''
      SELECT id, product_id, sku, size, colour, colour_hex, price_override, stock_qty
      FROM product_variants
      WHERE product_id IN ($inClause) AND is_active = TRUE
      ORDER BY id ASC
      ''',
      idParams,
    );
    final variantsByProduct = <int, List<Map<String, dynamic>>>{};
    for (final row in variantsRes.rows) {
      final m = row.assoc();
      final pid = _int(m, 'product_id');
      final stockQty = _int(m, 'stock_qty');
      final override = m['price_override'];
      variantsByProduct.putIfAbsent(pid, () => []).add({
        'id': _int(m, 'id'),
        'sku': _str(m, 'sku') ?? '',
        'size': _str(m, 'size') ?? '',
        'colour': _str(m, 'colour') ?? '',
        'colourHex': _str(m, 'colour_hex'),
        'priceOverride': override == null ? null : double.tryParse(override.toString()),
        'stockQty': stockQty,
        'inStock': stockQty > 0,
      });
    }

    return baseList.map((m) {
      final pid = _int(m, 'id');
      final basePrice = _num(m, 'base_price');
      final images = imagesByProduct[pid] ?? const <Map<String, dynamic>>[];
      final rawVariants =
          variantsByProduct[pid] ?? const <Map<String, dynamic>>[];

      final variants = rawVariants.map((v) {
        final effectivePrice = (v['priceOverride'] as double?) ?? basePrice;
        return <String, dynamic>{
          'id': v['id'],
          'sku': v['sku'],
          'size': v['size'],
          'colour': v['colour'],
          'colourHex': v['colourHex'],
          'price': effectivePrice,
          'stockQty': v['stockQty'],
          'inStock': v['inStock'],
        };
      }).toList();

      final sizes = <String>{};
      final colours = <String>{};
      var totalStock = 0;
      for (final v in variants) {
        final s = v['size'] as String;
        final c = v['colour'] as String;
        if (s.isNotEmpty) sizes.add(s);
        if (c.isNotEmpty) colours.add(c);
        totalStock += v['stockQty'] as int;
      }

      final primaryImage = images.isNotEmpty
          ? (images.first['imageUrl'] as String)
          : 'assets/images/field_watch.jpg';

      final compareAtRaw = m['compare_at_price'];
      final originalPrice = compareAtRaw == null
          ? null
          : double.tryParse(compareAtRaw.toString());
      Map<String, dynamic> attributes = const <String, dynamic>{};
      final rawAttrs = m['attributes_json'];
      if (rawAttrs is Map) {
        attributes = Map<String, dynamic>.from(rawAttrs);
      } else if (rawAttrs != null && rawAttrs.toString().isNotEmpty) {
        try {
          final decoded = jsonDecode(rawAttrs.toString());
          if (decoded is Map<String, dynamic>) attributes = decoded;
        } catch (_) {}
      }
      final sku = _str(m, 'sku') ??
          (variants.isNotEmpty ? variants.first['sku'] as String? : null) ??
          '';

      return <String, dynamic>{
        'dbId': pid,
        'id': _str(m, 'slug') ?? '$pid',
        'slug': _str(m, 'slug') ?? '$pid',
        'sku': sku,
        'brand': _str(m, 'brand') ?? 'Hollin',
        'name': _str(m, 'name') ?? '',
        'price': basePrice,
        if (originalPrice != null) 'originalPrice': originalPrice,
        'categoryId': _str(m, 'category_slug') ?? '',
        'categoryName': _str(m, 'category_name') ?? '',
        'imagePath': primaryImage,
        'images': images,
        'cardColor': _str(m, 'card_color') ?? '#ECEDEF',
        'isDarkCard': _bool(m, 'is_dark_card'),
        'description': _str(m, 'description') ?? '',
        'material': _str(m, 'material') ?? 'Curated studio edition',
        'attributes': attributes,
        'inNewIn': _bool(m, 'in_new_in'),
        'inBestSellers': _bool(m, 'in_best_sellers'),
        'isFeatured': _bool(m, 'is_featured'),
        'sizes': sizes.isEmpty ? const ['One size'] : sizes.toList(),
        'colours': colours.toList(),
        'variants': variants,
        'totalStock': totalStock,
        'inStock': totalStock > 0,
      };
    }).toList();
  }
}
