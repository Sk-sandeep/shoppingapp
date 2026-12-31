import 'dart:async';
import 'dart:convert';

import 'package:mysql_client_plus/exception.dart';
import 'package:mysql_client_plus/mysql_client_plus.dart';

import '../db/database_service.dart';
import '../utils/json_response.dart';

/// Admin MySQL repository for managing products, categories, product images,
/// and product variants (SKUs, pricing overrides/discounts, stock, active flags).
///
/// All SQL queries are strictly parameterized (`:name` placeholders).
class AdminRepository {
  const AdminRepository(this._db);

  final DatabaseService _db;

  static final RegExp _hexColorPattern = RegExp(r'^#[0-9A-Fa-f]{6}$');
  static final RegExp _nonSlugChars = RegExp(r'[^a-z0-9]+');
  static final RegExp _edgeHyphens = RegExp(r'^-+|-+$');

  // ---------------------------------------------------------------------------
  // Value parsing & validation helpers
  // ---------------------------------------------------------------------------

  String? _str(Map<String, dynamic> row, String key) {
    final v = row[key];
    return v == null ? null : v.toString();
  }

  int _int(Map<String, dynamic> row, String key, [int fallback = 0]) {
    final v = row[key];
    if (v == null) return fallback;
    return int.tryParse(v.toString()) ?? fallback;
  }

  double _num(Map<String, dynamic> row, String key, [double fallback = 0]) {
    final v = row[key];
    if (v == null) return fallback;
    return double.tryParse(v.toString()) ?? fallback;
  }

  double _round2(double v) => (v * 100).roundToDouble() / 100.0;

  bool _bool(Map<String, dynamic> row, String key) {
    final v = row[key]?.toString().toLowerCase();
    return v == '1' || v == 'true';
  }

  String _slugify(String input, {int maxLength = 100}) {
    final normalized = input
        .trim()
        .toLowerCase()
        .replaceAll(_nonSlugChars, '-')
        .replaceAll(_edgeHyphens, '');
    if (normalized.isEmpty) {
      throw const ApiException(400, 'Could not generate a valid slug.');
    }
    return normalized.length > maxLength
        ? normalized.substring(0, maxLength).replaceAll(_edgeHyphens, '')
        : normalized;
  }

  String _requireString(
    Map<String, dynamic> body,
    String key, {
    required int maxLength,
    String? label,
  }) {
    final raw = body[key];
    if (raw == null || raw.toString().trim().isEmpty) {
      throw ApiException(400, '${label ?? key} is required.');
    }
    final value = raw.toString().trim();
    if (value.length > maxLength) {
      throw ApiException(
        400,
        '${label ?? key} must be at most $maxLength characters.',
      );
    }
    return value;
  }

  String? _optionalString(
    Map<String, dynamic> body,
    String key, {
    required int maxLength,
    String? label,
  }) {
    final raw = body[key];
    if (raw == null) return null;
    final value = raw.toString().trim();
    if (value.isEmpty) return null;
    if (value.length > maxLength) {
      throw ApiException(
        400,
        '${label ?? key} must be at most $maxLength characters.',
      );
    }
    return value;
  }

  String _parseHexColor(
    Object? raw, {
    required String field,
    String fallback = '#ECEDEF',
  }) {
    if (raw == null) return fallback;
    final value = raw.toString().trim();
    if (value.isEmpty) return fallback;
    if (!_hexColorPattern.hasMatch(value)) {
      throw ApiException(
        400,
        '$field must be a 6-digit hex colour like #ECEDEF.',
      );
    }
    return value.toUpperCase();
  }

  String? _parseNullableHexColor(Object? raw, {required String field}) {
    if (raw == null) return null;
    final value = raw.toString().trim();
    if (value.isEmpty) return null;
    if (!_hexColorPattern.hasMatch(value)) {
      throw ApiException(
        400,
        '$field must be a 6-digit hex colour like #1B1C1E.',
      );
    }
    return value.toUpperCase();
  }

  bool _parseBool(Object? raw, {required String field, bool fallback = false}) {
    if (raw == null) return fallback;
    if (raw is bool) return raw;
    if (raw is num) {
      if (raw == 1) return true;
      if (raw == 0) return false;
    }
    final normalized = raw.toString().trim().toLowerCase();
    if (normalized == 'true' || normalized == '1') return true;
    if (normalized == 'false' || normalized == '0') return false;
    throw ApiException(400, '$field must be a boolean.');
  }

  static const int _maxUnsignedInt = 4294967295;
  static const double _maxDecimal10_2 = 99999999.99;

  String _validateImageUrl(String value, {required String label}) {
    final lower = value.toLowerCase();
    final isAllowed = lower.startsWith('https://') ||
        lower.startsWith('http://') ||
        lower.startsWith('assets/') ||
        lower.startsWith('/assets/');
    if (!isAllowed || value.contains(RegExp(r'[\r\n]'))) {
      throw ApiException(
        400,
        '$label must start with https://, http://, assets/, or /assets/.',
      );
    }
    return value;
  }

  int _parseNonNegativeInt(Object? raw, {required String field}) {
    if (raw == null) {
      throw ApiException(400, '$field is required.');
    }
    final int? parsed;
    if (raw is int) {
      parsed = raw;
    } else if (raw is num) {
      if (raw != raw.roundToDouble()) {
        throw ApiException(400, '$field must be an integer.');
      }
      parsed = raw.toInt();
    } else {
      parsed = int.tryParse(raw.toString().trim());
    }
    if (parsed == null || parsed < 0) {
      throw ApiException(400, '$field must be a non-negative integer.');
    }
    if (parsed > _maxUnsignedInt) {
      throw ApiException(400, '$field must be at most $_maxUnsignedInt.');
    }
    return parsed;
  }

  int _parseInt(Object? raw, {required String field, int fallback = 0}) {
    if (raw == null) return fallback;
    if (raw is int) return raw;
    if (raw is num) {
      if (raw != raw.roundToDouble()) {
        throw ApiException(400, '$field must be an integer.');
      }
      return raw.toInt();
    }
    final parsed = int.tryParse(raw.toString().trim());
    if (parsed == null) {
      throw ApiException(400, '$field must be an integer.');
    }
    return parsed;
  }

  double _parseNonNegativeDecimal(Object? raw, {required String field}) {
    if (raw == null) {
      throw ApiException(400, '$field is required.');
    }
    final double? parsed =
        raw is num ? raw.toDouble() : double.tryParse(raw.toString().trim());
    if (parsed == null || parsed.isNaN || parsed.isInfinite || parsed < 0) {
      throw ApiException(400, '$field must be a non-negative number.');
    }
    final rounded = _round2(parsed);
    if (rounded > _maxDecimal10_2) {
      throw ApiException(400, '$field must be at most $_maxDecimal10_2.');
    }
    return rounded;
  }

  double? _parseNullableNonNegativeDecimal(
    Object? raw, {
    required String field,
  }) {
    if (raw == null) return null;
    if (raw is String && raw.trim().isEmpty) return null;
    return _parseNonNegativeDecimal(raw, field: field);
  }

  Never _mapMySqlError(MySQLServerException e, {String? conflictMessage}) {
    if (e.errorCode == 1062) {
      throw ApiException(
        409,
        conflictMessage ?? 'A record with that unique value already exists.',
      );
    }
    if (e.errorCode == 1451 || e.errorCode == 1452) {
      throw const ApiException(
        409,
        'Operation conflicts with related records.',
      );
    }
    throw const ApiException(500, 'Database query error.');
  }

  // ---------------------------------------------------------------------------
  // Internal lookup helpers
  // ---------------------------------------------------------------------------

  Future<int> _resolveCategoryId(Object? rawCategory) async {
    if (rawCategory == null || rawCategory.toString().trim().isEmpty) {
      throw const ApiException(400, 'categoryId is required.');
    }
    final trimmed = rawCategory.toString().trim();
    final numericId = int.tryParse(trimmed);
    final res = await _db.execute(
      '''
      SELECT id
      FROM categories
      WHERE ${numericId != null ? '(id = :numericId OR slug = :slug)' : 'slug = :slug'}
      LIMIT 1
      ''',
      numericId != null
          ? {'numericId': numericId, 'slug': trimmed}
          : {'slug': trimmed},
    );
    if (res.rows.isEmpty) {
      throw ApiException(404, 'Category "$trimmed" not found.');
    }
    return _int(res.rows.first.assoc(), 'id');
  }

  Future<int> _resolveProductId(String idOrSlug) async {
    final trimmed = idOrSlug.trim();
    if (trimmed.isEmpty) {
      throw const ApiException(400, 'Product identifier is required.');
    }
    final numericId = int.tryParse(trimmed);
    final res = await _db.execute(
      '''
      SELECT id
      FROM products
      WHERE ${numericId != null ? '(id = :numericId OR slug = :slug)' : 'slug = :slug'}
      LIMIT 1
      ''',
      numericId != null
          ? {'numericId': numericId, 'slug': trimmed}
          : {'slug': trimmed},
    );
    if (res.rows.isEmpty) {
      throw ApiException(404, 'Product "$trimmed" not found.');
    }
    return _int(res.rows.first.assoc(), 'id');
  }

  Future<Map<String, dynamic>> _getProductById(int productId) async {
    final res = await _db.execute(
      '''
      SELECT
        p.id,
        p.category_id,
        p.slug,
        p.sku,
        p.name,
        p.brand,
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
        p.is_active,
        p.is_archived,
        p.created_at,
        p.updated_at,
        c.slug AS category_slug,
        c.name AS category_name,
        c.is_active AS category_is_active
      FROM products p
      JOIN categories c ON c.id = p.category_id
      WHERE p.id = :id
      LIMIT 1
      ''',
      {'id': productId},
    );
    if (res.rows.isEmpty) {
      throw ApiException(404, 'Product "$productId" not found.');
    }
    final hydrated = await _hydrateProducts(res.rows);
    return hydrated.first;
  }

  Future<Map<String, dynamic>> _getCategoryById(int categoryId) async {
    final res = await _db.execute(
      '''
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
        c.is_active,
        c.is_archived,
        c.created_at,
        c.updated_at,
        pc.name AS parent_name,
        (SELECT COUNT(*) FROM categories sub WHERE sub.parent_id = c.id) AS subcategory_count,
        COUNT(p.id) AS total_product_count,
        COALESCE(SUM(CASE WHEN p.is_active = TRUE AND p.is_archived = FALSE THEN 1 ELSE 0 END), 0) AS active_product_count
      FROM categories c
      LEFT JOIN categories pc ON pc.id = c.parent_id
      LEFT JOIN products p ON p.category_id = c.id
      WHERE c.id = :id
      GROUP BY
        c.id, c.parent_id, c.slug, c.name, c.description, c.image_url,
        c.card_color, c.is_dark_card, c.sort_order, c.is_active, c.is_archived,
        c.created_at, c.updated_at, pc.name
      LIMIT 1
      ''',
      {'id': categoryId},
    );
    if (res.rows.isEmpty) {
      throw ApiException(404, 'Category "$categoryId" not found.');
    }
    return _mapCategoryRow(res.rows.first.assoc());
  }

  Future<List<Map<String, dynamic>>> _getImagesForProduct(int productId) async {
    final res = await _db.execute(
      '''
      SELECT id, product_id, image_url, alt_text, is_primary, sort_order, created_at
      FROM product_images
      WHERE product_id = :productId
      ORDER BY is_primary DESC, sort_order ASC, id ASC
      ''',
      {'productId': productId},
    );
    return res.rows.map((r) => _mapImageRow(r.assoc())).toList();
  }

  Future<Map<String, dynamic>> _getVariantById(int variantId) async {
    final res = await _db.execute(
      '''
      SELECT
        v.id,
        v.product_id,
        v.sku,
        v.size,
        v.colour,
        v.colour_hex,
        v.price_override,
        v.stock_qty,
        v.is_active,
        v.created_at,
        v.updated_at,
        p.base_price
      FROM product_variants v
      JOIN products p ON p.id = v.product_id
      WHERE v.id = :id
      LIMIT 1
      ''',
      {'id': variantId},
    );
    if (res.rows.isEmpty) {
      throw ApiException(404, 'Variant "$variantId" not found.');
    }
    final m = res.rows.first.assoc();
    return _mapVariantRow(m, _num(m, 'base_price'));
  }

  Map<String, dynamic> _mapCategoryRow(Map<String, dynamic> m) {
    final activeCount = _int(m, 'active_product_count');
    final totalCount = _int(m, 'total_product_count');
    final parentId = m['parent_id'] == null ? null : _int(m, 'parent_id');
    return <String, dynamic>{
      'dbId': _int(m, 'id'),
      'parentId': parentId,
      'parentName': _str(m, 'parent_name'),
      'id': _str(m, 'slug') ?? _str(m, 'id') ?? '',
      'slug': _str(m, 'slug') ?? '',
      'name': _str(m, 'name') ?? '',
      'description': _str(m, 'description') ?? '',
      'imageUrl': _str(m, 'image_url'),
      'cardColor': _str(m, 'card_color') ?? '#ECEDEF',
      'isDarkCard': _bool(m, 'is_dark_card'),
      'sortOrder': _int(m, 'sort_order'),
      'isActive': _bool(m, 'is_active'),
      'isArchived': _bool(m, 'is_archived'),
      'subcategoryCount': _int(m, 'subcategory_count'),
      'productCount': totalCount,
      'activeProductCount': activeCount,
      'count': activeCount,
      'createdAt': _str(m, 'created_at'),
      'updatedAt': _str(m, 'updated_at'),
    };
  }

  Map<String, dynamic> _mapImageRow(Map<String, dynamic> m) {
    return <String, dynamic>{
      'id': _int(m, 'id'),
      'productId': _int(m, 'product_id'),
      'imageUrl': _str(m, 'image_url') ?? '',
      'altText': _str(m, 'alt_text') ?? '',
      'isPrimary': _bool(m, 'is_primary'),
      'sortOrder': _int(m, 'sort_order'),
      'createdAt': _str(m, 'created_at'),
    };
  }

  Map<String, dynamic> _mapVariantRow(
    Map<String, dynamic> m,
    double basePrice,
  ) {
    final overrideRaw = m['price_override'];
    final double? priceOverride = overrideRaw == null
        ? null
        : _round2(double.tryParse(overrideRaw.toString()) ?? basePrice);
    final stockQty = _int(m, 'stock_qty');
    final isActive = _bool(m, 'is_active');
    return <String, dynamic>{
      'id': _int(m, 'id'),
      'productId': _int(m, 'product_id'),
      'sku': _str(m, 'sku') ?? '',
      'size': _str(m, 'size') ?? '',
      'colour': _str(m, 'colour') ?? '',
      'colourHex': _str(m, 'colour_hex'),
      'priceOverride': priceOverride,
      'price': priceOverride ?? _round2(basePrice),
      'stockQty': stockQty,
      'isActive': isActive,
      'inStock': isActive && stockQty > 0,
      'createdAt': _str(m, 'created_at'),
      'updatedAt': _str(m, 'updated_at'),
    };
  }

  Future<List<Map<String, dynamic>>> _hydrateProducts(
    Iterable<ResultSetRow> productRows,
  ) async {
    final baseList = productRows.map((r) => r.assoc()).toList();
    if (baseList.isEmpty) return <Map<String, dynamic>>[];

    final idParams = <String, dynamic>{};
    final placeholders = <String>[];
    for (var i = 0; i < baseList.length; i++) {
      final key = 'pid$i';
      placeholders.add(':$key');
      idParams[key] = _int(baseList[i], 'id');
    }
    final inClause = placeholders.join(', ');

    final imagesRes = await _db.execute(
      '''
      SELECT id, product_id, image_url, alt_text, is_primary, sort_order, created_at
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
      imagesByProduct.putIfAbsent(pid, () => []).add(_mapImageRow(m));
    }

    final variantsRes = await _db.execute(
      '''
      SELECT id, product_id, sku, size, colour, colour_hex, price_override,
             stock_qty, is_active, created_at, updated_at
      FROM product_variants
      WHERE product_id IN ($inClause)
      ORDER BY id ASC
      ''',
      idParams,
    );
    final variantsRawByProduct = <int, List<Map<String, dynamic>>>{};
    for (final row in variantsRes.rows) {
      final m = row.assoc();
      final pid = _int(m, 'product_id');
      variantsRawByProduct.putIfAbsent(pid, () => []).add(m);
    }

    return baseList.map((m) {
      final pid = _int(m, 'id');
      final basePrice = _round2(_num(m, 'base_price'));
      final images = imagesByProduct[pid] ?? const <Map<String, dynamic>>[];
      final rawVariants =
          variantsRawByProduct[pid] ?? const <Map<String, dynamic>>[];
      final variants =
          rawVariants.map((v) => _mapVariantRow(v, basePrice)).toList();

      var totalStock = 0;
      for (final v in variants) {
        if (v['isActive'] == true) {
          totalStock += v['stockQty'] as int;
        }
      }

      final primaryImage = images.isNotEmpty
          ? (images.first['imageUrl'] as String)
          : 'assets/images/field_watch.jpg';

      final compareAtRaw = m['compare_at_price'];
      final double? originalPrice = compareAtRaw == null
          ? null
          : _round2(double.tryParse(compareAtRaw.toString()) ?? basePrice);
      final Map<String, dynamic> attributes = _decodeAttributes(m['attributes_json']);
      final productSku = _str(m, 'sku');
      final displaySku = (productSku != null && productSku.isNotEmpty)
          ? productSku
          : (variants.isNotEmpty ? (variants.first['sku'] as String? ?? '') : '');
      final isArchived = _bool(m, 'is_archived');

      return <String, dynamic>{
        'dbId': pid,
        'id': _str(m, 'slug') ?? '$pid',
        'slug': _str(m, 'slug') ?? '$pid',
        'sku': productSku ?? '',
        'displaySku': displaySku,
        'name': _str(m, 'name') ?? '',
        'brand': _str(m, 'brand') ?? 'Hollin',
        'description': _str(m, 'description') ?? '',
        'material': _str(m, 'material'),
        'attributes': attributes,
        'basePrice': basePrice,
        'price': basePrice,
        'originalPrice': originalPrice,
        'compareAtPrice': originalPrice,
        'categoryDbId': _int(m, 'category_id'),
        'categoryId': _str(m, 'category_slug') ?? '',
        'categorySlug': _str(m, 'category_slug') ?? '',
        'categoryName': _str(m, 'category_name') ?? '',
        'categoryIsActive': _bool(m, 'category_is_active'),
        'imagePath': primaryImage,
        'images': images,
        'cardColor': _str(m, 'card_color') ?? '#ECEDEF',
        'isDarkCard': _bool(m, 'is_dark_card'),
        'inNewIn': _bool(m, 'in_new_in'),
        'inBestSellers': _bool(m, 'in_best_sellers'),
        'isFeatured': _bool(m, 'is_featured'),
        'isActive': _bool(m, 'is_active'),
        'isArchived': isArchived,
        'variants': variants,
        'totalStock': totalStock,
        'inStock': totalStock > 0,
        'createdAt': _str(m, 'created_at'),
        'updatedAt': _str(m, 'updated_at'),
      };
    }).toList();
  }

  // ---------------------------------------------------------------------------
  // Products (1-4)
  // ---------------------------------------------------------------------------

  /// Lists all products (active and inactive) hydrated with category info,
  /// images, all variants (including inactive), `totalStock`, and `basePrice`.
  Map<String, dynamic> _decodeAttributes(Object? raw) {
    if (raw == null) return const <String, dynamic>{};
    if (raw is Map) return Map<String, dynamic>.from(raw);
    final str = raw.toString().trim();
    if (str.isEmpty) return const <String, dynamic>{};
    try {
      final decoded = jsonDecode(str);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return const <String, dynamic>{};
  }

  String? _encodeAttributes(Object? raw) {
    if (raw == null) return null;
    if (raw is! Map) {
      throw const ApiException(400, 'attributes must be a JSON object.');
    }
    final sanitized = <String, dynamic>{};
    raw.forEach((k, v) {
      final key = k.toString().trim();
      if (key.isEmpty || key.length > 60) return;
      if (v == null) return;
      if (v is String) {
        final t = v.trim();
        if (t.isNotEmpty) {
          sanitized[key] = t.length > 2000 ? t.substring(0, 2000) : t;
        }
      } else if (v is num || v is bool || v is List || v is Map) {
        sanitized[key] = v;
      }
    });
    if (sanitized.isEmpty) return null;
    final encoded = jsonEncode(sanitized);
    if (encoded.length > 16000) {
      throw const ApiException(400, 'attributes payload is too large.');
    }
    return encoded;
  }

  Future<List<Map<String, dynamic>>> listAllProducts() async {
    final res = await _db.execute('''
      SELECT
        p.id,
        p.category_id,
        p.slug,
        p.sku,
        p.name,
        p.brand,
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
        p.is_active,
        p.is_archived,
        p.created_at,
        p.updated_at,
        c.slug AS category_slug,
        c.name AS category_name,
        c.is_active AS category_is_active
      FROM products p
      JOIN categories c ON c.id = p.category_id
      ORDER BY p.is_archived ASC, p.is_active DESC, p.id DESC
    ''');
    return _hydrateProducts(res.rows);
  }

  /// Creates a new product and returns the hydrated product record.
  Future<Map<String, dynamic>> createProduct(Map<String, dynamic> body) async {
    final name = _requireString(body, 'name', maxLength: 150, label: 'Name');
    final categoryId = await _resolveCategoryId(body['categoryId']);
    final basePrice =
        _parseNonNegativeDecimal(body['basePrice'], field: 'basePrice');
    final description = _requireString(
      body,
      'description',
      maxLength: 5000,
      label: 'Description',
    );

    final rawSlug = body['slug']?.toString().trim();
    final slug = _slugify(
      (rawSlug != null && rawSlug.isNotEmpty) ? rawSlug : name,
      maxLength: 100,
    );

    final material = _optionalString(
      body,
      'material',
      maxLength: 160,
      label: 'Material',
    );
    final brand = _optionalString(
          body,
          'brand',
          maxLength: 100,
          label: 'Brand',
        ) ??
        'Hollin';
    final sku = _optionalString(body, 'sku', maxLength: 64, label: 'SKU');
    final originalPriceRaw = body.containsKey('originalPrice')
        ? body['originalPrice']
        : body['compareAtPrice'];
    final compareAtPrice = _parseNullableNonNegativeDecimal(
      originalPriceRaw,
      field: 'originalPrice',
    );
    final attributesJson = body.containsKey('attributes')
        ? _encodeAttributes(body['attributes'])
        : null;
    final cardColor = _parseHexColor(body['cardColor'], field: 'cardColor');
    final isDarkCard = _parseBool(body['isDarkCard'], field: 'isDarkCard');
    final inNewIn = _parseBool(body['inNewIn'], field: 'inNewIn');
    final inBestSellers =
        _parseBool(body['inBestSellers'], field: 'inBestSellers');
    final isFeatured = _parseBool(body['isFeatured'], field: 'isFeatured');
    final isActive =
        _parseBool(body['isActive'], field: 'isActive', fallback: true);

    final existingSlug = await _db.execute(
      'SELECT id FROM products WHERE slug = :slug LIMIT 1',
      {'slug': slug},
    );
    if (existingSlug.rows.isNotEmpty) {
      throw ApiException(409, 'A product with slug "$slug" already exists.');
    }

    late final int insertedId;
    try {
      insertedId = await _db.withConnection<int>((conn) async {
        final res = await conn.execute(
          '''
          INSERT INTO products (
            category_id, slug, sku, name, brand, description, material,
            attributes_json, base_price, compare_at_price,
            card_color, is_dark_card, in_new_in, in_best_sellers,
            is_featured, is_active, is_archived
          ) VALUES (
            :categoryId, :slug, :sku, :name, :brand, :description, :material,
            :attributesJson, :basePrice, :compareAtPrice,
            :cardColor, :isDarkCard, :inNewIn, :inBestSellers,
            :isFeatured, :isActive, FALSE
          )
          ''',
          {
            'categoryId': categoryId,
            'slug': slug,
            'sku': sku,
            'name': name,
            'brand': brand,
            'description': description,
            'material': material,
            'attributesJson': attributesJson,
            'basePrice': basePrice,
            'compareAtPrice': compareAtPrice,
            'cardColor': cardColor,
            'isDarkCard': isDarkCard ? 1 : 0,
            'inNewIn': inNewIn ? 1 : 0,
            'inBestSellers': inBestSellers ? 1 : 0,
            'isFeatured': isFeatured ? 1 : 0,
            'isActive': isActive ? 1 : 0,
          },
        );
        return res.lastInsertID.toInt();
      });
    } on MySQLServerException catch (e) {
      _mapMySqlError(
        e,
        conflictMessage: 'A product with slug "$slug" already exists.',
      );
    }

    return _getProductById(insertedId);
  }

  /// Updates any provided fields on a product and returns the hydrated record.
  Future<Map<String, dynamic>> updateProduct(
    String idOrSlug,
    Map<String, dynamic> body,
  ) async {
    final productId = await _resolveProductId(idOrSlug);
    final sets = <String>[];
    final params = <String, dynamic>{'id': productId};

    String? newSlug;
    if (body.containsKey('name')) {
      sets.add('name = :name');
      params['name'] =
          _requireString(body, 'name', maxLength: 150, label: 'Name');
    }
    if (body.containsKey('slug')) {
      final rawSlug = body['slug']?.toString().trim() ?? '';
      if (rawSlug.isEmpty) {
        throw const ApiException(400, 'slug cannot be empty.');
      }
      newSlug = _slugify(rawSlug, maxLength: 100);
      final existing = await _db.execute(
        'SELECT id FROM products WHERE slug = :slug AND id <> :id LIMIT 1',
        {'slug': newSlug, 'id': productId},
      );
      if (existing.rows.isNotEmpty) {
        throw ApiException(
          409,
          'A product with slug "$newSlug" already exists.',
        );
      }
      sets.add('slug = :slug');
      params['slug'] = newSlug;
    }
    if (body.containsKey('categoryId')) {
      sets.add('category_id = :categoryId');
      params['categoryId'] = await _resolveCategoryId(body['categoryId']);
    }
    if (body.containsKey('basePrice')) {
      sets.add('base_price = :basePrice');
      params['basePrice'] =
          _parseNonNegativeDecimal(body['basePrice'], field: 'basePrice');
    }
    if (body.containsKey('description')) {
      sets.add('description = :description');
      params['description'] = _requireString(
        body,
        'description',
        maxLength: 5000,
        label: 'Description',
      );
    }
    if (body.containsKey('material')) {
      sets.add('material = :material');
      params['material'] = _optionalString(
        body,
        'material',
        maxLength: 160,
        label: 'Material',
      );
    }
    if (body.containsKey('brand')) {
      sets.add('brand = :brand');
      params['brand'] = _optionalString(
            body,
            'brand',
            maxLength: 100,
            label: 'Brand',
          ) ??
          'Hollin';
    }
    if (body.containsKey('sku')) {
      sets.add('sku = :sku');
      params['sku'] = _optionalString(body, 'sku', maxLength: 64, label: 'SKU');
    }
    if (body.containsKey('originalPrice') || body.containsKey('compareAtPrice')) {
      final raw = body.containsKey('originalPrice')
          ? body['originalPrice']
          : body['compareAtPrice'];
      sets.add('compare_at_price = :compareAtPrice');
      params['compareAtPrice'] = _parseNullableNonNegativeDecimal(
        raw,
        field: 'originalPrice',
      );
    }
    if (body.containsKey('attributes')) {
      sets.add('attributes_json = :attributesJson');
      params['attributesJson'] = _encodeAttributes(body['attributes']);
    }
    if (body.containsKey('cardColor')) {
      sets.add('card_color = :cardColor');
      params['cardColor'] =
          _parseHexColor(body['cardColor'], field: 'cardColor');
    }
    if (body.containsKey('isDarkCard')) {
      sets.add('is_dark_card = :isDarkCard');
      params['isDarkCard'] =
          _parseBool(body['isDarkCard'], field: 'isDarkCard') ? 1 : 0;
    }
    if (body.containsKey('inNewIn')) {
      sets.add('in_new_in = :inNewIn');
      params['inNewIn'] =
          _parseBool(body['inNewIn'], field: 'inNewIn') ? 1 : 0;
    }
    if (body.containsKey('inBestSellers')) {
      sets.add('in_best_sellers = :inBestSellers');
      params['inBestSellers'] =
          _parseBool(body['inBestSellers'], field: 'inBestSellers') ? 1 : 0;
    }
    if (body.containsKey('isFeatured')) {
      sets.add('is_featured = :isFeatured');
      params['isFeatured'] =
          _parseBool(body['isFeatured'], field: 'isFeatured') ? 1 : 0;
    }
    if (body.containsKey('isActive')) {
      sets.add('is_active = :isActive');
      params['isActive'] =
          _parseBool(body['isActive'], field: 'isActive') ? 1 : 0;
    }

    if (sets.isNotEmpty) {
      try {
        await _db.withConnection<void>((conn) async {
          await conn.execute(
            'UPDATE products SET ${sets.join(', ')} WHERE id = :id',
            params,
          );
        });
      } on MySQLServerException catch (e) {
        _mapMySqlError(
          e,
          conflictMessage: newSlug == null
              ? 'Product update conflicted with existing data.'
              : 'A product with slug "$newSlug" already exists.',
        );
      }
    }

    return _getProductById(productId);
  }

  /// Activates or deactivates a product (clears archive flag when activating).
  Future<Map<String, dynamic>> setProductActive(
    String idOrSlug,
    bool isActive,
  ) async {
    final productId = await _resolveProductId(idOrSlug);
    await _db.execute(
      isActive
          ? 'UPDATE products SET is_active = TRUE, is_archived = FALSE WHERE id = :id'
          : 'UPDATE products SET is_active = FALSE WHERE id = :id',
      {'id': productId},
    );
    return _getProductById(productId);
  }

  /// Archives (`is_archived = TRUE, is_active = FALSE`) or restores a product.
  Future<Map<String, dynamic>> setProductArchived(
    String idOrSlug,
    bool archived,
  ) async {
    final productId = await _resolveProductId(idOrSlug);
    await _db.execute(
      archived
          ? 'UPDATE products SET is_archived = TRUE, is_active = FALSE WHERE id = :id'
          : 'UPDATE products SET is_archived = FALSE, is_active = TRUE WHERE id = :id',
      {'id': productId},
    );
    return _getProductById(productId);
  }

  /// Atomically duplicates a product with its images and variants (created inactive).
  Future<Map<String, dynamic>> duplicateProduct(String idOrSlug) async {
    final sourceId = await _resolveProductId(idOrSlug);
    final suffix = DateTime.now().millisecondsSinceEpoch.toString().substring(7);
    final newId = await _db.transactional<int>((conn) async {
      final prodRes = await conn.execute(
        '''
        SELECT category_id, slug, sku, name, brand, description, material,
               attributes_json, base_price, compare_at_price, card_color,
               is_dark_card, in_new_in, in_best_sellers
        FROM products WHERE id = :id LIMIT 1
        ''',
        {'id': sourceId},
      );
      if (prodRes.rows.isEmpty) {
        throw ApiException(404, 'Product "$idOrSlug" not found.');
      }
      final m = prodRes.rows.first.assoc();
      final baseSlug = (_str(m, 'slug') ?? 'product');
      final rawSlug = '$baseSlug-copy-$suffix';
      final newSlug = rawSlug.length > 100 ? rawSlug.substring(0, 100) : rawSlug;
      final baseName = (_str(m, 'name') ?? 'Product');
      final newName = '$baseName (Copy)';
      final srcSku = _str(m, 'sku');
      final newSku = (srcSku != null && srcSku.isNotEmpty)
          ? '${srcSku.length > 54 ? srcSku.substring(0, 54) : srcSku}-C$suffix'
          : null;

      final attrsRaw = m['attributes_json'];
      final attrsJson = attrsRaw == null
          ? null
          : (attrsRaw is String ? attrsRaw : jsonEncode(attrsRaw));
      final ins = await conn.execute(
        '''
        INSERT INTO products (
          category_id, slug, sku, name, brand, description, material,
          attributes_json, base_price, compare_at_price, card_color,
          is_dark_card, in_new_in, in_best_sellers, is_featured, is_active, is_archived
        ) VALUES (
          :categoryId, :slug, :sku, :name, :brand, :description, :material,
          :attributesJson, :basePrice, :compareAtPrice, :cardColor,
          :isDarkCard, :inNewIn, :inBestSellers, FALSE, FALSE, FALSE
        )
        ''',
        {
          'categoryId': _int(m, 'category_id'),
          'slug': newSlug,
          'sku': newSku,
          'name': newName.length > 150 ? newName.substring(0, 150) : newName,
          'brand': _str(m, 'brand') ?? 'Hollin',
          'description': _str(m, 'description') ?? '',
          'material': _str(m, 'material'),
          'attributesJson': attrsJson,
          'basePrice': _str(m, 'base_price') ?? '0.00',
          'compareAtPrice': _str(m, 'compare_at_price'),
          'cardColor': _str(m, 'card_color') ?? '#ECEDEF',
          'isDarkCard': _bool(m, 'is_dark_card') ? 1 : 0,
          'inNewIn': _bool(m, 'in_new_in') ? 1 : 0,
          'inBestSellers': _bool(m, 'in_best_sellers') ? 1 : 0,
        },
      );
      final targetId = ins.lastInsertID.toInt();

      final imgs = await conn.execute(
        'SELECT image_url, alt_text, is_primary, sort_order FROM product_images WHERE product_id = :id ORDER BY sort_order ASC, id ASC',
        {'id': sourceId},
      );
      for (final row in imgs.rows) {
        final im = row.assoc();
        await conn.execute(
          '''
          INSERT INTO product_images (product_id, image_url, alt_text, is_primary, sort_order)
          VALUES (:pid, :url, :alt, :isPrimary, :sortOrder)
          ''',
          {
            'pid': targetId,
            'url': _str(im, 'image_url') ?? '',
            'alt': _str(im, 'alt_text'),
            'isPrimary': _bool(im, 'is_primary') ? 1 : 0,
            'sortOrder': _int(im, 'sort_order'),
          },
        );
      }

      final vars = await conn.execute(
        'SELECT sku, size, colour, colour_hex, price_override, stock_qty, is_active FROM product_variants WHERE product_id = :id ORDER BY id ASC',
        {'id': sourceId},
      );
      var idx = 1;
      for (final row in vars.rows) {
        final vm = row.assoc();
        final vSku = _str(vm, 'sku') ?? 'SKU';
        final copySku =
            '${vSku.length > 50 ? vSku.substring(0, 50) : vSku}-C$suffix-$idx';
        idx++;
        await conn.execute(
          '''
          INSERT INTO product_variants (product_id, sku, size, colour, colour_hex, price_override, stock_qty, is_active)
          VALUES (:pid, :sku, :size, :colour, :hex, :override, :stock, :active)
          ''',
          {
            'pid': targetId,
            'sku': copySku.length > 64 ? copySku.substring(0, 64) : copySku,
            'size': _str(vm, 'size') ?? 'One size',
            'colour': _str(vm, 'colour') ?? 'Standard',
            'hex': _str(vm, 'colour_hex'),
            'override': _str(vm, 'price_override'),
            'stock': _int(vm, 'stock_qty'),
            'active': _bool(vm, 'is_active') ? 1 : 0,
          },
        );
      }
      return targetId;
    });
    return _getProductById(newId);
  }

  /// Reorders images for a product inside a single transaction.
  Future<List<Map<String, dynamic>>> reorderProductImages(
    String idOrSlug,
    List<int> orderedImageIds,
  ) async {
    final productId = await _resolveProductId(idOrSlug);
    if (orderedImageIds.isEmpty) {
      throw const ApiException(400, 'imageIds must be a non-empty array.');
    }
    await _db.transactional<void>((conn) async {
      for (var i = 0; i < orderedImageIds.length; i++) {
        await conn.execute(
          '''
          UPDATE product_images
          SET sort_order = :sortOrder
          WHERE id = :imageId AND product_id = :productId
          ''',
          {
            'sortOrder': i + 1,
            'imageId': orderedImageIds[i],
            'productId': productId,
          },
        );
      }
    });
    return _getImagesForProduct(productId);
  }

  /// Bulk updates selling price (`base_price`) for multiple products.
  Future<int> bulkUpdatePrices({
    required List<int> productIds,
    required String mode,
    required double value,
  }) async {
    if (productIds.isEmpty) {
      throw const ApiException(400, 'Select at least one product.');
    }
    if (!value.isFinite || value < 0 || value > 99999999.99) {
      throw const ApiException(400, 'Price value must be between 0 and 99999999.99.');
    }
    final normalizedMode = mode.trim().toLowerCase();
    if (!const {'set', 'percent_increase', 'percent_decrease', 'fixed_increase', 'fixed_decrease'}
        .contains(normalizedMode)) {
      throw const ApiException(400, 'Invalid bulk price mode.');
    }

    return _db.transactional<int>((conn) async {
      var updated = 0;
      for (final pid in productIds.toSet()) {
        final curRes = await conn.execute(
          'SELECT base_price FROM products WHERE id = :id LIMIT 1 FOR UPDATE',
          {'id': pid},
        );
        if (curRes.rows.isEmpty) continue;
        final cur = _num(curRes.rows.first.assoc(), 'base_price');
        double next = cur;
        switch (normalizedMode) {
          case 'set':
            next = value;
            break;
          case 'percent_increase':
            next = cur * (1 + value / 100.0);
            break;
          case 'percent_decrease':
            next = cur * (1 - value / 100.0);
            break;
          case 'fixed_increase':
            next = cur + value;
            break;
          case 'fixed_decrease':
            next = cur - value;
            break;
        }
        if (next < 0) next = 0;
        if (next > 99999999.99) next = 99999999.99;
        await conn.execute(
          'UPDATE products SET base_price = :price WHERE id = :id',
          {'price': _round2(next).toStringAsFixed(2), 'id': pid},
        );
        updated++;
      }
      return updated;
    });
  }

  /// Bulk updates status (`active`, `inactive`, `archived`, `restore`) for multiple products.
  Future<int> bulkUpdateStatus({
    required List<int> productIds,
    required String status,
  }) async {
    if (productIds.isEmpty) {
      throw const ApiException(400, 'Select at least one product.');
    }
    final normalized = status.trim().toLowerCase();
    String sql;
    switch (normalized) {
      case 'active':
      case 'restore':
        sql = 'UPDATE products SET is_active = TRUE, is_archived = FALSE WHERE id = :id';
        break;
      case 'inactive':
        sql = 'UPDATE products SET is_active = FALSE WHERE id = :id';
        break;
      case 'archived':
        sql = 'UPDATE products SET is_archived = TRUE, is_active = FALSE WHERE id = :id';
        break;
      default:
        throw const ApiException(400, 'Status must be active, inactive, archived, or restore.');
    }
    return _db.transactional<int>((conn) async {
      var updated = 0;
      for (final pid in productIds.toSet()) {
        final res = await conn.execute(sql, {'id': pid});
        updated += res.affectedRows.toInt();
      }
      return updated;
    });
  }

  /// Exports all products as an RFC-4180 CSV string.
  Future<String> exportProductsCsv() async {
    final products = await listAllProducts();
    String esc(Object? v) {
      final s = (v ?? '').toString();
      if (s.contains(',') || s.contains('"') || s.contains('\n') || s.contains('\r')) {
        return '"${s.replaceAll('"', '""')}"';
      }
      return s;
    }

    final sb = StringBuffer();
    sb.writeln('slug,name,sku,categorySlug,brand,originalPrice,sellingPrice,material,stock,status,description,imageUrl');
    for (final p in products) {
      final status = p['isArchived'] == true
          ? 'archived'
          : (p['isActive'] == true ? 'active' : 'inactive');
      sb.writeln([
        esc(p['slug']),
        esc(p['name']),
        esc(p['displaySku'] ?? p['sku']),
        esc(p['categorySlug']),
        esc(p['brand'] ?? 'Hollin'),
        esc(p['originalPrice'] ?? ''),
        esc(p['basePrice']),
        esc(p['material'] ?? ''),
        esc(p['totalStock'] ?? 0),
        esc(status),
        esc(p['description'] ?? ''),
        esc(p['imagePath'] ?? ''),
      ].join(','));
    }
    return sb.toString();
  }

  /// Safely imports/upserts products from CSV without deleting existing data or images.
  Future<Map<String, dynamic>> importProductsCsv(String csvContent) async {
    final rows = _parseCsv(csvContent);
    if (rows.length < 2) {
      throw const ApiException(400, 'CSV must contain a header row and at least one product row.');
    }
    final headers = rows.first.map((h) => h.trim().toLowerCase()).toList();
    int colIndex(List<String> names) {
      for (final n in names) {
        final idx = headers.indexOf(n);
        if (idx >= 0) return idx;
      }
      return -1;
    }

    final iSlug = colIndex(['slug']);
    final iName = colIndex(['name', 'productname', 'product_name']);
    final iSku = colIndex(['sku']);
    final iCat = colIndex(['categoryslug', 'category_slug', 'category', 'categoryid']);
    final iBrand = colIndex(['brand']);
    final iOrig = colIndex(['originalprice', 'original_price', 'compareatprice', 'mrp']);
    final iSell = colIndex(['sellingprice', 'selling_price', 'baseprice', 'base_price', 'price']);
    final iMat = colIndex(['material']);
    final iStatus = colIndex(['status']);
    final iDesc = colIndex(['description']);
    final iImg = colIndex(['imageurl', 'image_url', 'imagepath']);

    if (iName < 0 || iCat < 0 || iSell < 0) {
      throw const ApiException(
        400,
        'CSV requires at least columns: name, categorySlug, sellingPrice.',
      );
    }

    var created = 0;
    var updated = 0;
    final errors = <String>[];

    for (var r = 1; r < rows.length; r++) {
      final cells = rows[r];
      if (cells.every((c) => c.trim().isEmpty)) continue;
      String cell(int i) => (i >= 0 && i < cells.length) ? cells[i].trim() : '';

      try {
        final name = cell(iName);
        final cat = cell(iCat);
        final sellRaw = cell(iSell);
        if (name.isEmpty || cat.isEmpty || sellRaw.isEmpty) {
          errors.add('Row ${r + 1}: missing required name, categorySlug, or sellingPrice.');
          continue;
        }
        final sellPrice = double.tryParse(sellRaw);
        if (sellPrice == null || !sellPrice.isFinite || sellPrice < 0) {
          errors.add('Row ${r + 1}: invalid sellingPrice "$sellRaw".');
          continue;
        }
        final slugRaw = cell(iSlug);
        final slug = _slugify(slugRaw.isNotEmpty ? slugRaw : name, maxLength: 100);
        final statusStr = cell(iStatus).toLowerCase();
        final isActive = statusStr.isEmpty || statusStr == 'active';
        final isArchived = statusStr == 'archived';
        final origRaw = cell(iOrig);
        final origPrice = origRaw.isEmpty ? null : double.tryParse(origRaw);
        final payload = <String, dynamic>{
          'slug': slug,
          'name': name,
          'categoryId': cat,
          'basePrice': sellPrice,
          if (iSku >= 0 && cell(iSku).isNotEmpty) 'sku': cell(iSku),
          if (iBrand >= 0 && cell(iBrand).isNotEmpty) 'brand': cell(iBrand),
          if (origPrice != null && origPrice.isFinite && origPrice >= 0) 'originalPrice': origPrice,
          if (iMat >= 0) 'material': cell(iMat),
          'description': cell(iDesc).isNotEmpty ? cell(iDesc) : name,
          'isActive': isArchived ? false : isActive,
        };

        final existing = await _db.execute(
          'SELECT id FROM products WHERE slug = :slug LIMIT 1',
          {'slug': slug},
        );
        Map<String, dynamic> saved;
        if (existing.rows.isNotEmpty) {
          saved = await updateProduct(slug, payload);
          updated++;
        } else {
          saved = await createProduct(payload);
          created++;
        }
        if (isArchived) {
          await setProductArchived(slug, true);
        }
        final imgUrl = cell(iImg);
        if (imgUrl.isNotEmpty) {
          final pid = saved['dbId'] as int;
          final hasImg = await _db.execute(
            'SELECT 1 FROM product_images WHERE product_id = :pid AND image_url = :url LIMIT 1',
            {'pid': pid, 'url': imgUrl},
          );
          if (hasImg.rows.isEmpty) {
            await addProductImage('$pid', {
              'imageUrl': imgUrl,
              'altText': name,
              'isPrimary': (saved['images'] as List).isEmpty,
            });
          }
        }
      } catch (e) {
        errors.add('Row ${r + 1}: ${e is ApiException ? e.message : e.toString()}');
      }
    }

    return {
      'created': created,
      'updated': updated,
      'errors': errors,
    };
  }

  List<List<String>> _parseCsv(String input) {
    final rows = <List<String>>[];
    var row = <String>[];
    final field = StringBuffer();
    var inQuotes = false;

    for (var i = 0; i < input.length; i++) {
      final ch = input[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < input.length && input[i + 1] == '"') {
            field.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          field.write(ch);
        }
      } else {
        if (ch == '"') {
          inQuotes = true;
        } else if (ch == ',') {
          row.add(field.toString());
          field.clear();
        } else if (ch == '\r') {
          continue;
        } else if (ch == '\n') {
          row.add(field.toString());
          field.clear();
          rows.add(row);
          row = <String>[];
        } else {
          field.write(ch);
        }
      }
    }
    if (field.isNotEmpty || row.isNotEmpty) {
      row.add(field.toString());
      rows.add(row);
    }
    return rows;
  }

  // ---------------------------------------------------------------------------
  // Categories (5-8)
  // ---------------------------------------------------------------------------

  /// Lists all categories (active and inactive) with dynamic product counts.
  Future<List<Map<String, dynamic>>> listAllCategories() async {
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
        c.is_active,
        c.is_archived,
        c.created_at,
        c.updated_at,
        pc.name AS parent_name,
        (SELECT COUNT(*) FROM categories sub WHERE sub.parent_id = c.id) AS subcategory_count,
        COUNT(p.id) AS total_product_count,
        COALESCE(SUM(CASE WHEN p.is_active = TRUE AND p.is_archived = FALSE THEN 1 ELSE 0 END), 0) AS active_product_count
      FROM categories c
      LEFT JOIN categories pc ON pc.id = c.parent_id
      LEFT JOIN products p ON p.category_id = c.id
      GROUP BY
        c.id, c.parent_id, c.slug, c.name, c.description, c.image_url,
        c.card_color, c.is_dark_card, c.sort_order, c.is_active, c.is_archived,
        c.created_at, c.updated_at, pc.name
      ORDER BY c.is_archived ASC, c.sort_order ASC, c.name ASC
    ''');
    return res.rows.map((r) => _mapCategoryRow(r.assoc())).toList();
  }

  /// Creates a new category. Duplicate slug throws 409.
  Future<Map<String, dynamic>> createCategory(Map<String, dynamic> body) async {
    final name = _requireString(body, 'name', maxLength: 80, label: 'Name');
    final rawSlug = body['slug']?.toString().trim();
    final slug = _slugify(
      (rawSlug != null && rawSlug.isNotEmpty) ? rawSlug : name,
      maxLength: 64,
    );
    final description = _optionalString(
      body,
      'description',
      maxLength: 2000,
      label: 'Description',
    );
    final rawImageUrl = _optionalString(
      body,
      'imageUrl',
      maxLength: 500,
      label: 'Image URL',
    );
    final imageUrl = rawImageUrl == null
        ? null
        : _validateImageUrl(rawImageUrl, label: 'Image URL');
    final cardColor = _parseHexColor(body['cardColor'], field: 'cardColor');
    final isDarkCard = _parseBool(body['isDarkCard'], field: 'isDarkCard');
    final sortOrder = _parseInt(body['sortOrder'], field: 'sortOrder');
    final isActive =
        _parseBool(body['isActive'], field: 'isActive', fallback: true);
    int? parentId;
    if (body.containsKey('parentId') &&
        body['parentId'] != null &&
        body['parentId'].toString().trim().isNotEmpty) {
      parentId = await _resolveCategoryId(body['parentId']);
    }

    final existing = await _db.execute(
      'SELECT id FROM categories WHERE slug = :slug LIMIT 1',
      {'slug': slug},
    );
    if (existing.rows.isNotEmpty) {
      throw ApiException(409, 'A category with slug "$slug" already exists.');
    }

    late final int insertedId;
    try {
      insertedId = await _db.withConnection<int>((conn) async {
        final res = await conn.execute(
          '''
          INSERT INTO categories (
            parent_id, slug, name, description, image_url, card_color,
            is_dark_card, sort_order, is_active, is_archived
          ) VALUES (
            :parentId, :slug, :name, :description, :imageUrl, :cardColor,
            :isDarkCard, :sortOrder, :isActive, FALSE
          )
          ''',
          {
            'parentId': parentId,
            'slug': slug,
            'name': name,
            'description': description,
            'imageUrl': imageUrl,
            'cardColor': cardColor,
            'isDarkCard': isDarkCard ? 1 : 0,
            'sortOrder': sortOrder,
            'isActive': isActive ? 1 : 0,
          },
        );
        return res.lastInsertID.toInt();
      });
    } on MySQLServerException catch (e) {
      _mapMySqlError(
        e,
        conflictMessage: 'A category with slug "$slug" already exists.',
      );
    }

    return _getCategoryById(insertedId);
  }

  /// Updates provided fields on a category. Duplicate slug throws 409.
  Future<Map<String, dynamic>> updateCategory(
    String idOrSlug,
    Map<String, dynamic> body,
  ) async {
    final categoryId = await _resolveCategoryId(idOrSlug);
    final sets = <String>[];
    final params = <String, dynamic>{'id': categoryId};

    String? newSlug;
    if (body.containsKey('name')) {
      sets.add('name = :name');
      params['name'] =
          _requireString(body, 'name', maxLength: 80, label: 'Name');
    }
    if (body.containsKey('slug')) {
      final rawSlug = body['slug']?.toString().trim() ?? '';
      if (rawSlug.isEmpty) {
        throw const ApiException(400, 'slug cannot be empty.');
      }
      newSlug = _slugify(rawSlug, maxLength: 64);
      final existing = await _db.execute(
        'SELECT id FROM categories WHERE slug = :slug AND id <> :id LIMIT 1',
        {'slug': newSlug, 'id': categoryId},
      );
      if (existing.rows.isNotEmpty) {
        throw ApiException(
          409,
          'A category with slug "$newSlug" already exists.',
        );
      }
      sets.add('slug = :slug');
      params['slug'] = newSlug;
    }
    if (body.containsKey('description')) {
      sets.add('description = :description');
      params['description'] = _optionalString(
        body,
        'description',
        maxLength: 2000,
        label: 'Description',
      );
    }
    if (body.containsKey('imageUrl')) {
      sets.add('image_url = :imageUrl');
      final rawImageUrl = _optionalString(
        body,
        'imageUrl',
        maxLength: 500,
        label: 'Image URL',
      );
      params['imageUrl'] = rawImageUrl == null
          ? null
          : _validateImageUrl(rawImageUrl, label: 'Image URL');
    }
    if (body.containsKey('cardColor')) {
      sets.add('card_color = :cardColor');
      params['cardColor'] =
          _parseHexColor(body['cardColor'], field: 'cardColor');
    }
    if (body.containsKey('isDarkCard')) {
      sets.add('is_dark_card = :isDarkCard');
      params['isDarkCard'] =
          _parseBool(body['isDarkCard'], field: 'isDarkCard') ? 1 : 0;
    }
    if (body.containsKey('sortOrder')) {
      sets.add('sort_order = :sortOrder');
      params['sortOrder'] = _parseInt(body['sortOrder'], field: 'sortOrder');
    }
    if (body.containsKey('isActive')) {
      sets.add('is_active = :isActive');
      params['isActive'] =
          _parseBool(body['isActive'], field: 'isActive') ? 1 : 0;
    }
    if (body.containsKey('parentId')) {
      final rawParent = body['parentId'];
      if (rawParent == null || rawParent.toString().trim().isEmpty) {
        sets.add('parent_id = NULL');
      } else {
        final nextParentId = await _resolveCategoryId(rawParent);
        if (nextParentId == categoryId) {
          throw const ApiException(400, 'A category cannot be its own parent.');
        }
        // Prevent circular parent -> child chains.
        var cursor = nextParentId;
        var hops = 0;
        while (hops < 20) {
          final pRes = await _db.execute(
            'SELECT parent_id FROM categories WHERE id = :id LIMIT 1',
            {'id': cursor},
          );
          if (pRes.rows.isEmpty) break;
          final rawAnc = pRes.rows.first.assoc()['parent_id'];
          if (rawAnc == null) break;
          final ancId = int.parse(rawAnc.toString());
          if (ancId == categoryId) {
            throw const ApiException(400, 'Circular category hierarchy is not allowed.');
          }
          cursor = ancId;
          hops++;
        }
        sets.add('parent_id = :parentId');
        params['parentId'] = nextParentId;
      }
    }

    if (sets.isNotEmpty) {
      try {
        await _db.withConnection<void>((conn) async {
          await conn.execute(
            'UPDATE categories SET ${sets.join(', ')} WHERE id = :id',
            params,
          );
        });
      } on MySQLServerException catch (e) {
        _mapMySqlError(
          e,
          conflictMessage: newSlug == null
              ? 'Category update conflicted with existing data.'
              : 'A category with slug "$newSlug" already exists.',
        );
      }
    }

    return _getCategoryById(categoryId);
  }

  /// Activates or deactivates a category.
  Future<Map<String, dynamic>> setCategoryActive(
    String idOrSlug,
    bool isActive,
  ) async {
    final categoryId = await _resolveCategoryId(idOrSlug);
    await _db.execute(
      isActive
          ? 'UPDATE categories SET is_active = TRUE, is_archived = FALSE WHERE id = :id'
          : 'UPDATE categories SET is_active = FALSE WHERE id = :id',
      {'id': categoryId},
    );
    return _getCategoryById(categoryId);
  }

  /// Archives (`is_archived = TRUE, is_active = FALSE`) or restores a category.
  Future<Map<String, dynamic>> setCategoryArchived(
    String idOrSlug,
    bool archived,
  ) async {
    final categoryId = await _resolveCategoryId(idOrSlug);
    await _db.execute(
      archived
          ? 'UPDATE categories SET is_archived = TRUE, is_active = FALSE WHERE id = :id'
          : 'UPDATE categories SET is_archived = FALSE, is_active = TRUE WHERE id = :id',
      {'id': categoryId},
    );
    return _getCategoryById(categoryId);
  }

  /// Reorders categories atomically inside a transaction.
  Future<List<Map<String, dynamic>>> reorderCategories(List<int> orderedIds) async {
    if (orderedIds.isEmpty) {
      throw const ApiException(400, 'categoryIds must be a non-empty array.');
    }
    await _db.transactional<void>((conn) async {
      for (var i = 0; i < orderedIds.length; i++) {
        await conn.execute(
          'UPDATE categories SET sort_order = :ord WHERE id = :id',
          {'ord': i + 1, 'id': orderedIds[i]},
        );
      }
    });
    return listAllCategories();
  }

  /// Safely deletes a category ONLY if it has zero products and zero subcategories.
  Future<void> deleteCategory(String idOrSlug) async {
    final categoryId = await _resolveCategoryId(idOrSlug);
    await _db.transactional<void>((conn) async {
      final prodRes = await conn.execute(
        'SELECT COUNT(*) AS c FROM products WHERE category_id = :id',
        {'id': categoryId},
      );
      final prodCount = _int(prodRes.rows.first.assoc(), 'c');
      if (prodCount > 0) {
        throw ApiException(
          409,
          'Cannot delete category: $prodCount product(s) still belong to it. Move or archive them first.',
        );
      }
      final subRes = await conn.execute(
        'SELECT COUNT(*) AS c FROM categories WHERE parent_id = :id',
        {'id': categoryId},
      );
      final subCount = _int(subRes.rows.first.assoc(), 'c');
      if (subCount > 0) {
        throw ApiException(
          409,
          'Cannot delete category: $subCount subcategory(ies) still reference it.',
        );
      }
      await conn.execute('DELETE FROM categories WHERE id = :id', {'id': categoryId});
    });
  }

  // ---------------------------------------------------------------------------
  // Product images (9-11)
  // ---------------------------------------------------------------------------

  /// Adds an image to a product. If `isPrimary` is true, clears any previous
  /// primary flag inside a transaction. Returns the updated image list.
  Future<Map<String, dynamic>> addProductImage(
    String productIdOrSlug,
    Map<String, dynamic> body,
  ) async {
    final productId = await _resolveProductId(productIdOrSlug);
    final imageUrl = _validateImageUrl(
      _requireString(
        body,
        'imageUrl',
        maxLength: 500,
        label: 'Image URL',
      ),
      label: 'Image URL',
    );
    final altText = _optionalString(
      body,
      'altText',
      maxLength: 180,
      label: 'Alt text',
    );
    final isPrimary = _parseBool(body['isPrimary'], field: 'isPrimary');
    final sortOrder = _parseInt(body['sortOrder'], field: 'sortOrder');

    final imageId = await _db.transactional<int>((conn) async {
      if (isPrimary) {
        await conn.execute(
          'UPDATE product_images SET is_primary = FALSE WHERE product_id = :productId',
          {'productId': productId},
        );
      }
      final res = await conn.execute(
        '''
        INSERT INTO product_images (product_id, image_url, alt_text, is_primary, sort_order)
        VALUES (:productId, :imageUrl, :altText, :isPrimary, :sortOrder)
        ''',
        {
          'productId': productId,
          'imageUrl': imageUrl,
          'altText': altText,
          'isPrimary': isPrimary ? 1 : 0,
          'sortOrder': sortOrder,
        },
      );
      return res.lastInsertID.toInt();
    });

    final images = await _getImagesForProduct(productId);
    final created = images.firstWhere(
      (img) => img['id'] == imageId,
      orElse: () => <String, dynamic>{'id': imageId},
    );
    return <String, dynamic>{
      'productId': productId,
      'image': created,
      'images': images,
    };
  }

  /// Updates an existing product image (`imageUrl`, `altText`, `isPrimary`,
  /// `sortOrder`). If `isPrimary` is set to true, clears previous primary images
  /// for the same product inside a transaction.
  Future<Map<String, dynamic>> updateProductImage(
    int imageId,
    Map<String, dynamic> body,
  ) async {
    final existingRes = await _db.execute(
      'SELECT id, product_id FROM product_images WHERE id = :id LIMIT 1',
      {'id': imageId},
    );
    if (existingRes.rows.isEmpty) {
      throw ApiException(404, 'Product image "$imageId" not found.');
    }
    final productId = _int(existingRes.rows.first.assoc(), 'product_id');

    final sets = <String>[];
    final params = <String, dynamic>{'id': imageId};
    var promotingToPrimary = false;

    if (body.containsKey('imageUrl')) {
      sets.add('image_url = :imageUrl');
      params['imageUrl'] = _validateImageUrl(
        _requireString(
          body,
          'imageUrl',
          maxLength: 500,
          label: 'Image URL',
        ),
        label: 'Image URL',
      );
    }
    if (body.containsKey('altText')) {
      sets.add('alt_text = :altText');
      params['altText'] = _optionalString(
        body,
        'altText',
        maxLength: 180,
        label: 'Alt text',
      );
    }
    if (body.containsKey('isPrimary')) {
      final isPrimary = _parseBool(body['isPrimary'], field: 'isPrimary');
      promotingToPrimary = isPrimary;
      sets.add('is_primary = :isPrimary');
      params['isPrimary'] = isPrimary ? 1 : 0;
    }
    if (body.containsKey('sortOrder')) {
      sets.add('sort_order = :sortOrder');
      params['sortOrder'] = _parseInt(body['sortOrder'], field: 'sortOrder');
    }

    if (sets.isNotEmpty) {
      await _db.transactional<void>((conn) async {
        if (promotingToPrimary) {
          await conn.execute(
            '''
            UPDATE product_images
            SET is_primary = FALSE
            WHERE product_id = :productId AND id <> :id
            ''',
            {'productId': productId, 'id': imageId},
          );
        }
        await conn.execute(
          'UPDATE product_images SET ${sets.join(', ')} WHERE id = :id',
          params,
        );
      });
    }

    final images = await _getImagesForProduct(productId);
    final updated = images.firstWhere(
      (img) => img['id'] == imageId,
      orElse: () => <String, dynamic>{'id': imageId},
    );
    return <String, dynamic>{
      'productId': productId,
      'image': updated,
      'images': images,
    };
  }

  /// Deletes a product image by ID (404 if not found).
  Future<void> deleteProductImage(int imageId) async {
    final res = await _db.execute(
      'SELECT id FROM product_images WHERE id = :id LIMIT 1',
      {'id': imageId},
    );
    if (res.rows.isEmpty) {
      throw ApiException(404, 'Product image "$imageId" not found.');
    }
    await _db.execute(
      'DELETE FROM product_images WHERE id = :id',
      {'id': imageId},
    );
  }

  // ---------------------------------------------------------------------------
  // Product variants (12-14)
  // ---------------------------------------------------------------------------

  /// Creates a new sellable variant for a product. Duplicate SKU or
  /// `(product_id, size, colour)` throws 409.
  Future<Map<String, dynamic>> createVariant(
    String productIdOrSlug,
    Map<String, dynamic> body,
  ) async {
    final productId = await _resolveProductId(productIdOrSlug);
    final size = _requireString(body, 'size', maxLength: 30, label: 'Size');
    final colour =
        _requireString(body, 'colour', maxLength: 40, label: 'Colour');
    final sku = _requireString(body, 'sku', maxLength: 64, label: 'SKU');
    final stockQty = _parseNonNegativeInt(body['stockQty'], field: 'stockQty');
    final colourHex =
        _parseNullableHexColor(body['colourHex'], field: 'colourHex');
    final priceOverride = _parseNullableNonNegativeDecimal(
      body['priceOverride'],
      field: 'priceOverride',
    );
    final isActive =
        _parseBool(body['isActive'], field: 'isActive', fallback: true);

    final dupSku = await _db.execute(
      'SELECT id FROM product_variants WHERE sku = :sku LIMIT 1',
      {'sku': sku},
    );
    if (dupSku.rows.isNotEmpty) {
      throw ApiException(409, 'A variant with SKU "$sku" already exists.');
    }

    final dupCombo = await _db.execute(
      '''
      SELECT id
      FROM product_variants
      WHERE product_id = :productId AND size = :size AND colour = :colour
      LIMIT 1
      ''',
      {'productId': productId, 'size': size, 'colour': colour},
    );
    if (dupCombo.rows.isNotEmpty) {
      throw ApiException(
        409,
        'A variant with size "$size" and colour "$colour" already exists for this product.',
      );
    }

    late final int insertedId;
    try {
      insertedId = await _db.withConnection<int>((conn) async {
        final res = await conn.execute(
          '''
          INSERT INTO product_variants (
            product_id, sku, size, colour, colour_hex, price_override,
            stock_qty, is_active
          ) VALUES (
            :productId, :sku, :size, :colour, :colourHex, :priceOverride,
            :stockQty, :isActive
          )
          ''',
          {
            'productId': productId,
            'sku': sku,
            'size': size,
            'colour': colour,
            'colourHex': colourHex,
            'priceOverride': priceOverride,
            'stockQty': stockQty,
            'isActive': isActive ? 1 : 0,
          },
        );
        return res.lastInsertID.toInt();
      });
    } on MySQLServerException catch (e) {
      _mapMySqlError(
        e,
        conflictMessage:
            'A variant with SKU "$sku" or size/colour ($size / $colour) already exists.',
      );
    }

    return _getVariantById(insertedId);
  }

  /// Updates a variant by ID. Explicitly passing `'priceOverride': null` clears
  /// the variant discount override. Duplicate SKU or `(product_id, size, colour)`
  /// throws 409.
  Future<Map<String, dynamic>> updateVariant(
    int variantId,
    Map<String, dynamic> body,
  ) async {
    final existingRes = await _db.execute(
      '''
      SELECT id, product_id, size, colour
      FROM product_variants
      WHERE id = :id
      LIMIT 1
      ''',
      {'id': variantId},
    );
    if (existingRes.rows.isEmpty) {
      throw ApiException(404, 'Variant "$variantId" not found.');
    }
    final existing = existingRes.rows.first.assoc();
    final productId = _int(existing, 'product_id');
    final nextSize = body.containsKey('size')
        ? _requireString(body, 'size', maxLength: 30, label: 'Size')
        : (_str(existing, 'size') ?? '');
    final nextColour = body.containsKey('colour')
        ? _requireString(body, 'colour', maxLength: 40, label: 'Colour')
        : (_str(existing, 'colour') ?? '');

    final sets = <String>[];
    final params = <String, dynamic>{'id': variantId};

    if (body.containsKey('size')) {
      sets.add('size = :size');
      params['size'] = nextSize;
    }
    if (body.containsKey('colour')) {
      sets.add('colour = :colour');
      params['colour'] = nextColour;
    }
    if (body.containsKey('size') || body.containsKey('colour')) {
      final dupCombo = await _db.execute(
        '''
        SELECT id
        FROM product_variants
        WHERE product_id = :productId
          AND size = :size
          AND colour = :colour
          AND id <> :id
        LIMIT 1
        ''',
        {
          'productId': productId,
          'size': nextSize,
          'colour': nextColour,
          'id': variantId,
        },
      );
      if (dupCombo.rows.isNotEmpty) {
        throw ApiException(
          409,
          'A variant with size "$nextSize" and colour "$nextColour" already exists for this product.',
        );
      }
    }
    if (body.containsKey('colourHex')) {
      sets.add('colour_hex = :colourHex');
      params['colourHex'] =
          _parseNullableHexColor(body['colourHex'], field: 'colourHex');
    }
    if (body.containsKey('sku')) {
      final sku = _requireString(body, 'sku', maxLength: 64, label: 'SKU');
      final dupSku = await _db.execute(
        'SELECT id FROM product_variants WHERE sku = :sku AND id <> :id LIMIT 1',
        {'sku': sku, 'id': variantId},
      );
      if (dupSku.rows.isNotEmpty) {
        throw ApiException(409, 'A variant with SKU "$sku" already exists.');
      }
      sets.add('sku = :sku');
      params['sku'] = sku;
    }
    if (body.containsKey('priceOverride')) {
      sets.add('price_override = :priceOverride');
      params['priceOverride'] = _parseNullableNonNegativeDecimal(
        body['priceOverride'],
        field: 'priceOverride',
      );
    }
    if (body.containsKey('stockQty')) {
      sets.add('stock_qty = :stockQty');
      params['stockQty'] =
          _parseNonNegativeInt(body['stockQty'], field: 'stockQty');
    }
    if (body.containsKey('isActive')) {
      sets.add('is_active = :isActive');
      params['isActive'] =
          _parseBool(body['isActive'], field: 'isActive') ? 1 : 0;
    }

    if (sets.isNotEmpty) {
      try {
        await _db.withConnection<void>((conn) async {
          await conn.execute(
            'UPDATE product_variants SET ${sets.join(', ')} WHERE id = :id',
            params,
          );
        });
      } on MySQLServerException catch (e) {
        _mapMySqlError(
          e,
          conflictMessage:
              'Variant update conflicted with an existing SKU or size/colour combination.',
        );
      }
    }

    return _getVariantById(variantId);
  }

  /// Soft-deactivates (`is_active = FALSE`) a variant if it is referenced by
  /// any order or cart item; otherwise deletes it safely.
  Future<void> deleteVariant(int variantId) async {
    await _db.transactional<void>((conn) async {
      final existsRes = await conn.execute(
        'SELECT id FROM product_variants WHERE id = :id LIMIT 1 FOR UPDATE',
        {'id': variantId},
      );
      if (existsRes.rows.isEmpty) {
        throw ApiException(404, 'Variant "$variantId" not found.');
      }

      final orderRef = await conn.execute(
        'SELECT 1 FROM order_items WHERE variant_id = :id LIMIT 1',
        {'id': variantId},
      );
      final cartRef = await conn.execute(
        'SELECT 1 FROM cart_items WHERE variant_id = :id LIMIT 1',
        {'id': variantId},
      );

      if (orderRef.rows.isNotEmpty || cartRef.rows.isNotEmpty) {
        await conn.execute(
          'UPDATE product_variants SET is_active = FALSE WHERE id = :id',
          {'id': variantId},
        );
      } else {
        await conn.execute(
          'DELETE FROM product_variants WHERE id = :id',
          {'id': variantId},
        );
      }
    });
  }
}
