import 'dart:math';

import 'package:mysql_client_plus/exception.dart';

import '../db/database_service.dart';
import '../utils/json_response.dart';

/// MySQL repository for Coupons, Promotional Banners/Sliders/Flash Sales, and Reviews.
///
/// Security: 100% parameterized SQL queries, server-side coupon validation,
/// no unauthorized stacking, and transactional redemption limits.
class MarketingRepository {
  const MarketingRepository(this._db);

  final DatabaseService _db;

  int _int(Map<String, dynamic> m, String key, [int fallback = 0]) =>
      m[key] == null ? fallback : (int.tryParse(m[key].toString()) ?? fallback);

  double _num(Map<String, dynamic> m, String key, [double fallback = 0]) =>
      m[key] == null ? fallback : (double.tryParse(m[key].toString()) ?? fallback);

  String _str(Map<String, dynamic> m, String key, [String fallback = '']) =>
      m[key] == null ? fallback : m[key].toString();

  bool _bool(Map<String, dynamic> m, String key) {
    final v = m[key]?.toString().toLowerCase();
    return v == '1' || v == 'true';
  }

  double _round2(double v) => (v * 100).roundToDouble() / 100.0;

  String? _parseSqlDate(Object? raw, String field) {
    if (raw == null || raw.toString().trim().isEmpty) return null;
    final s = raw.toString().trim();
    if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s)) return '$s 00:00:00';
    final dt = DateTime.tryParse(s);
    if (dt == null) throw ApiException(400, 'Invalid date for "$field".');
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final mi = dt.minute.toString().padLeft(2, '0');
    final sec = dt.second.toString().padLeft(2, '0');
    return '$y-$m-$d $h:$mi:$sec';
  }

  String _validateSafeUrl(String url, String field) {
    final u = url.trim();
    final ok = RegExp(r'^https?://', caseSensitive: false).hasMatch(u) ||
        (RegExp(r'^/?assets/[a-zA-Z0-9_./-]+$').hasMatch(u) && !u.contains('..'));
    if (!ok || u.length > 500) {
      throw ApiException(400, '$field must be an http(s) URL or safe assets/ path.');
    }
    return u;
  }

  String generateCouponCode({String prefix = 'HOL'}) {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rnd = Random.secure();
    final buf = StringBuffer(prefix.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), ''));
    if (buf.isNotEmpty) buf.write('-');
    for (var i = 0; i < 6; i++) {
      buf.write(chars[rnd.nextInt(chars.length)]);
    }
    return buf.toString();
  }

  // ---------------------------------------------------------------------------
  // Coupons
  // ---------------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> listCoupons() async {
    final res = await _db.execute(
      '''
      SELECT c.*,
             p.name AS product_name,
             cat.name AS category_name,
             COALESCE((SELECT COUNT(*) FROM coupon_usage cu WHERE cu.coupon_id = c.id), 0) AS redemption_count,
             COALESCE((SELECT SUM(cu.discount_applied) FROM coupon_usage cu WHERE cu.coupon_id = c.id), 0) AS total_discount_given
      FROM coupons c
      LEFT JOIN products p ON p.id = c.product_id
      LEFT JOIN categories cat ON cat.id = c.category_id
      ORDER BY c.is_active DESC, c.created_at DESC, c.id DESC
      ''',
    );
    return res.rows.map((r) => _mapCoupon(r.assoc())).toList();
  }

  Map<String, dynamic> _mapCoupon(Map<String, dynamic> m) => {
        'id': _int(m, 'id'),
        'code': _str(m, 'code'),
        'name': _str(m, 'name'),
        'description': m['description']?.toString(),
        'discountType': _str(m, 'discount_type'),
        'discountValue': _round2(_num(m, 'discount_value')),
        'minOrderAmount': _round2(_num(m, 'min_order_amount')),
        'maxDiscountAmount': m['max_discount_amount'] == null
            ? null
            : _round2(_num(m, 'max_discount_amount')),
        'usageLimitTotal': m['usage_limit_total'] == null
            ? null
            : _int(m, 'usage_limit_total'),
        'usageLimitPerUser': _int(m, 'usage_limit_per_user', 1),
        'usedCount': _int(m, 'used_count'),
        'redemptionCount': _int(m, 'redemption_count'),
        'totalDiscountGiven': _round2(_num(m, 'total_discount_given')),
        'productId': m['product_id'] == null ? null : _int(m, 'product_id'),
        'productName': m['product_name']?.toString(),
        'categoryId': m['category_id'] == null ? null : _int(m, 'category_id'),
        'categoryName': m['category_name']?.toString(),
        'firstOrderOnly': _bool(m, 'first_order_only'),
        'allowStacking': _bool(m, 'allow_stacking'),
        'startsAt': m['starts_at']?.toString(),
        'expiresAt': m['expires_at']?.toString(),
        'isActive': _bool(m, 'is_active'),
        'createdAt': _str(m, 'created_at'),
        'updatedAt': _str(m, 'updated_at'),
      };

  Future<Map<String, dynamic>> createCoupon({
    required Map<String, dynamic> body,
    required int actorUserId,
  }) async {
    final rawCode = body['code']?.toString().trim().toUpperCase() ?? '';
    final code = rawCode.isEmpty ? generateCouponCode() : rawCode;
    if (!RegExp(r'^[A-Z0-9_-]{3,40}$').hasMatch(code)) {
      throw const ApiException(400, 'Coupon code must be 3-40 uppercase alphanumeric characters.');
    }
    final name = body['name']?.toString().trim() ?? '';
    if (name.isEmpty || name.length > 120) {
      throw const ApiException(400, 'Coupon name (1-120 chars) is required.');
    }
    final type = body['discountType']?.toString().trim().toLowerCase() ?? 'percent';
    if (!const {'percent', 'fixed', 'free_shipping'}.contains(type)) {
      throw ApiException(400, 'Invalid discountType "$type".');
    }
    // Keep existing CHECK (discount_value > 0) satisfied for free_shipping coupons.
    final rawVal = double.tryParse(body['discountValue']?.toString() ?? '');
    double discountValue;
    if (type == 'free_shipping') {
      discountValue = 0.01;
    } else {
      if (rawVal == null || !rawVal.isFinite || rawVal <= 0) {
        throw const ApiException(400, 'discountValue must be greater than 0.');
      }
      if (type == 'percent' && rawVal > 100) {
        throw const ApiException(400, 'Percentage discount cannot exceed 100%.');
      }
      discountValue = _round2(rawVal);
    }

    final minOrder = double.tryParse(body['minOrderAmount']?.toString() ?? '0') ?? 0.0;
    if (!minOrder.isFinite || minOrder < 0) {
      throw const ApiException(400, 'minOrderAmount must be non-negative.');
    }
    final maxDiscRaw = body['maxDiscountAmount']?.toString().trim() ?? '';
    final maxDisc = maxDiscRaw.isEmpty ? null : double.tryParse(maxDiscRaw);
    if (maxDisc != null && (!maxDisc.isFinite || maxDisc < 0)) {
      throw const ApiException(400, 'maxDiscountAmount must be non-negative.');
    }
    final totalLimitRaw = body['usageLimitTotal']?.toString().trim() ?? '';
    final totalLimit = totalLimitRaw.isEmpty ? null : int.tryParse(totalLimitRaw);
    if (totalLimit != null && totalLimit < 1) {
      throw const ApiException(400, 'usageLimitTotal must be at least 1.');
    }
    final perUser = int.tryParse(body['usageLimitPerUser']?.toString() ?? '1') ?? 1;
    if (perUser < 1) {
      throw const ApiException(400, 'usageLimitPerUser must be at least 1.');
    }
    final startsAt = _parseSqlDate(body['startsAt'], 'startsAt');
    final expiresAt = _parseSqlDate(body['expiresAt'], 'expiresAt');
    if (startsAt != null && expiresAt != null && startsAt.compareTo(expiresAt) > 0) {
      throw const ApiException(400, 'startsAt cannot be after expiresAt.');
    }
    final productId = int.tryParse(body['productId']?.toString() ?? '');
    final categoryId = int.tryParse(body['categoryId']?.toString() ?? '');

    try {
      final ins = await _db.withConnection<int>((conn) async {
        final r = await conn.execute(
          '''
          INSERT INTO coupons (
            code, name, description, discount_type, discount_value,
            min_order_amount, max_discount_amount, usage_limit_total,
            usage_limit_per_user, product_id, category_id,
            first_order_only, allow_stacking, starts_at, expires_at,
            is_active, created_by
          ) VALUES (
            :code, :name, :desc, :type, :val,
            :minOrder, :maxDisc, :totalLimit,
            :perUser, :pid, :cid,
            :firstOnly, :stack, :starts, :expires,
            :active, :actor
          )
          ''',
          {
            'code': code,
            'name': name,
            'desc': body['description']?.toString().trim().isEmpty == true
                ? null
                : body['description']?.toString().trim(),
            'type': type,
            'val': discountValue.toStringAsFixed(2),
            'minOrder': _round2(minOrder).toStringAsFixed(2),
            'maxDisc': maxDisc == null ? null : _round2(maxDisc).toStringAsFixed(2),
            'totalLimit': totalLimit,
            'perUser': perUser,
            'pid': productId != null && productId > 0 ? productId : null,
            'cid': categoryId != null && categoryId > 0 ? categoryId : null,
            'firstOnly': body['firstOrderOnly'] == true ? 1 : 0,
            'stack': body['allowStacking'] == true ? 1 : 0,
            'starts': startsAt,
            'expires': expiresAt,
            'active': body['isActive'] == false ? 0 : 1,
            'actor': actorUserId,
          },
        );
        return r.lastInsertID.toInt();
      });
      final all = await listCoupons();
      return all.firstWhere((c) => c['id'] == ins);
    } on MySQLServerException catch (e) {
      if (e.errorCode == 1062) {
        throw ApiException(409, 'Coupon code "$code" already exists.');
      }
      throw const ApiException(500, 'Could not create coupon.');
    }
  }

  Future<Map<String, dynamic>> updateCoupon({
    required int couponId,
    required Map<String, dynamic> body,
  }) async {
    final existingRes = await _db.execute(
      'SELECT id, starts_at, expires_at FROM coupons WHERE id = :id LIMIT 1',
      {'id': couponId},
    );
    if (existingRes.rows.isEmpty) {
      throw const ApiException(404, 'Coupon not found.');
    }
    final existing = existingRes.rows.first.assoc();

    final sets = <String>[];
    final params = <String, dynamic>{'id': couponId};
    String? effectiveStarts = _parseSqlDate(existing['starts_at'], 'startsAt');
    String? effectiveExpires = _parseSqlDate(existing['expires_at'], 'expiresAt');

    if (body.containsKey('name')) {
      final name = body['name']?.toString().trim() ?? '';
      if (name.isEmpty || name.length > 120) {
        throw const ApiException(400, 'Coupon name must be 1-120 chars.');
      }
      sets.add('name = :name');
      params['name'] = name;
    }
    if (body.containsKey('isActive')) {
      sets.add('is_active = :active');
      params['active'] = body['isActive'] == true ? 1 : 0;
    }
    if (body.containsKey('startsAt')) {
      effectiveStarts = _parseSqlDate(body['startsAt'], 'startsAt');
      sets.add('starts_at = :starts');
      params['starts'] = effectiveStarts;
    }
    if (body.containsKey('expiresAt')) {
      effectiveExpires = _parseSqlDate(body['expiresAt'], 'expiresAt');
      sets.add('expires_at = :expires');
      params['expires'] = effectiveExpires;
    }
    if (effectiveStarts != null &&
        effectiveExpires != null &&
        effectiveStarts.compareTo(effectiveExpires) > 0) {
      throw const ApiException(400, 'startsAt cannot be after expiresAt.');
    }
    if (body.containsKey('minOrderAmount')) {
      final v = double.tryParse(body['minOrderAmount']?.toString() ?? '0');
      if (v == null || !v.isFinite || v < 0) {
        throw const ApiException(400, 'minOrderAmount must be a finite non-negative number.');
      }
      sets.add('min_order_amount = :minOrder');
      params['minOrder'] = _round2(v).toStringAsFixed(2);
    }
    if (body.containsKey('maxDiscountAmount')) {
      final raw = body['maxDiscountAmount']?.toString().trim() ?? '';
      if (raw.isEmpty) {
        sets.add('max_discount_amount = NULL');
      } else {
        final v = double.tryParse(raw);
        if (v == null || !v.isFinite || v < 0) {
          throw const ApiException(400, 'maxDiscountAmount must be a finite non-negative number.');
        }
        sets.add('max_discount_amount = :maxDisc');
        params['maxDisc'] = _round2(v).toStringAsFixed(2);
      }
    }
    if (body.containsKey('usageLimitTotal')) {
      final raw = body['usageLimitTotal']?.toString().trim() ?? '';
      if (raw.isEmpty) {
        sets.add('usage_limit_total = NULL');
      } else {
        final v = int.tryParse(raw) ?? 0;
        if (v < 1) throw const ApiException(400, 'usageLimitTotal must be >= 1.');
        sets.add('usage_limit_total = :lim');
        params['lim'] = v;
      }
    }
    if (body.containsKey('firstOrderOnly')) {
      sets.add('first_order_only = :fo');
      params['fo'] = body['firstOrderOnly'] == true ? 1 : 0;
    }

    if (sets.isNotEmpty) {
      await _db.execute(
        'UPDATE coupons SET ${sets.join(', ')} WHERE id = :id',
        params,
      );
    }
    final all = await listCoupons();
    final match = all.where((c) => c['id'] == couponId);
    if (match.isEmpty) throw const ApiException(404, 'Coupon not found.');
    return match.first;
  }

  /// Authoritative server-side coupon validator preventing expired usage,
  /// unauthorized stacking, and redemptions beyond limits.
  Future<Map<String, dynamic>> validateCouponForOrder({
    required String code,
    required int userId,
    required double subtotal,
    double shippingFee = 0.0,
    List<int> productIds = const <int>[],
    List<int> categoryIds = const <int>[],
  }) async {
    final normCode = code.trim().toUpperCase();
    if (normCode.isEmpty) {
      throw const ApiException(400, 'Coupon code is required.');
    }
    final res = await _db.execute(
      'SELECT * FROM coupons WHERE code = :code LIMIT 1',
      {'code': normCode},
    );
    if (res.rows.isEmpty) {
      throw ApiException(404, 'Coupon "$normCode" not found.');
    }
    final c = res.rows.first.assoc();
    if (!_bool(c, 'is_active')) {
      throw ApiException(409, 'Coupon "$normCode" is disabled.');
    }
    final now = DateTime.now();
    if (c['starts_at'] != null) {
      final st = DateTime.tryParse(c['starts_at'].toString());
      if (st != null && now.isBefore(st)) {
        throw ApiException(409, 'Coupon "$normCode" is not active yet.');
      }
    }
    if (c['expires_at'] != null) {
      final ex = DateTime.tryParse(c['expires_at'].toString());
      if (ex != null && now.isAfter(ex)) {
        throw ApiException(409, 'Coupon "$normCode" has expired.');
      }
    }

    final minOrder = _num(c, 'min_order_amount');
    if (subtotal < minOrder) {
      throw ApiException(
        409,
        'Minimum order amount of ${minOrder.toStringAsFixed(2)} required for "$normCode".',
      );
    }
    final couponId = _int(c, 'id');
    final totalLimit = c['usage_limit_total'] == null ? null : _int(c, 'usage_limit_total');
    final usedCount = _int(c, 'used_count');
    if (totalLimit != null && usedCount >= totalLimit) {
      throw ApiException(409, 'Coupon "$normCode" has reached its usage limit.');
    }
    final perUserLimit = _int(c, 'usage_limit_per_user', 1);
    final userUsageRes = await _db.execute(
      'SELECT COUNT(*) AS cnt FROM coupon_usage WHERE coupon_id = :cid AND user_id = :uid',
      {'cid': couponId, 'uid': userId},
    );
    final userUsed = _int(userUsageRes.rows.first.assoc(), 'cnt');
    if (userUsed >= perUserLimit) {
      throw ApiException(
        409,
        'You have already reached the redemption limit for "$normCode".',
      );
    }
    if (_bool(c, 'first_order_only')) {
      final ordRes = await _db.execute(
        "SELECT COUNT(*) AS cnt FROM orders WHERE user_id = :uid AND status <> 'cancelled'",
        {'uid': userId},
      );
      if (_int(ordRes.rows.first.assoc(), 'cnt') > 0) {
        throw ApiException(409, 'Coupon "$normCode" is valid on first orders only.');
      }
    }
    if (c['product_id'] != null) {
      final reqPid = _int(c, 'product_id');
      if (productIds.isEmpty || !productIds.contains(reqPid)) {
        throw ApiException(409, 'Coupon "$normCode" does not apply to items in your cart.');
      }
    }
    if (c['category_id'] != null) {
      final reqCid = _int(c, 'category_id');
      if (categoryIds.isEmpty || !categoryIds.contains(reqCid)) {
        throw ApiException(409, 'Coupon "$normCode" does not apply to this category.');
      }
    }

    final type = _str(c, 'discount_type');
    final val = _num(c, 'discount_value');
    final maxDisc = c['max_discount_amount'] == null ? null : _num(c, 'max_discount_amount');
    double discountAmount = 0.0;
    var freeShipping = false;
    if (type == 'free_shipping') {
      freeShipping = true;
      discountAmount = _round2(shippingFee);
    } else if (type == 'percent') {
      discountAmount = _round2(subtotal * (val / 100.0));
      if (maxDisc != null && discountAmount > maxDisc) discountAmount = _round2(maxDisc);
    } else {
      discountAmount = _round2(val);
    }
    if (!freeShipping && discountAmount > subtotal) {
      discountAmount = _round2(subtotal);
    }

    return {
      'couponId': couponId,
      'code': normCode,
      'discountType': type,
      'discountAmount': discountAmount,
      'freeShipping': freeShipping,
      'allowStacking': _bool(c, 'allow_stacking'),
    };
  }

  // ---------------------------------------------------------------------------
  // Promotional Banners / Sliders / Flash Sales / Scheduled Promotions
  // ---------------------------------------------------------------------------

  Future<List<Map<String, dynamic>>> listBanners({bool activeOnly = false}) async {
    final where = activeOnly
        ? '''
          WHERE b.is_active = TRUE
            AND (b.starts_at IS NULL OR b.starts_at <= NOW())
            AND (b.ends_at IS NULL OR b.ends_at >= NOW())
          '''
        : '';
    final res = await _db.execute(
      '''
      SELECT b.*, c.name AS target_category_name
      FROM banners b
      LEFT JOIN categories c ON c.id = b.target_category_id
      $where
      ORDER BY b.sort_order ASC, b.id ASC
      ''',
    );
    return res.rows.map((r) {
      final m = r.assoc();
      return {
        'id': _int(m, 'id'),
        'slug': _str(m, 'slug'),
        'placement': _str(m, 'placement', 'home_hero'),
        'bannerType': _str(m, 'banner_type', 'banner'),
        'title': _str(m, 'title'),
        'subtitle': m['subtitle']?.toString(),
        'buttonText': m['button_text']?.toString(),
        'discountLabel': m['discount_label']?.toString(),
        'imageUrl': m['image_url']?.toString(),
        'backgroundColor': _str(m, 'background_color', '#F2380F'),
        'textColor': _str(m, 'text_color', '#FFFFFF'),
        'targetCategorySlug': m['target_category_slug']?.toString(),
        'targetCategoryName': m['target_category_name']?.toString(),
        'targetProductSlug': m['target_product_slug']?.toString(),
        'sortOrder': _int(m, 'sort_order'),
        'isActive': _bool(m, 'is_active'),
        'startsAt': m['starts_at']?.toString(),
        'endsAt': m['ends_at']?.toString(),
      };
    }).toList();
  }

  Future<Map<String, dynamic>> createBanner(Map<String, dynamic> body) async {
    final title = body['title']?.toString().trim() ?? '';
    if (title.isEmpty || title.length > 120) {
      throw const ApiException(400, 'Banner title (1-120 chars) is required.');
    }
    final type = body['bannerType']?.toString().trim().toLowerCase() ?? 'banner';
    if (!const {'banner', 'slider', 'flash_sale', 'seasonal'}.contains(type)) {
      throw ApiException(400, 'Invalid bannerType "$type".');
    }
    final rawImg = body['imageUrl']?.toString().trim() ?? '';
    final imgUrl = rawImg.isEmpty ? null : _validateSafeUrl(rawImg, 'imageUrl');
    final slug = 'promo-${DateTime.now().millisecondsSinceEpoch}';
    final bg = RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(body['backgroundColor']?.toString() ?? '')
        ? body['backgroundColor'].toString().toUpperCase()
        : '#30502F';
    final fg = RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(body['textColor']?.toString() ?? '')
        ? body['textColor'].toString().toUpperCase()
        : '#FFFFFF';

    final ins = await _db.withConnection<int>((conn) async {
      final r = await conn.execute(
        '''
        INSERT INTO banners (
          slug, placement, banner_type, title, subtitle, button_text,
          discount_label, image_url, background_color, text_color,
          target_category_slug, target_product_slug, sort_order,
          is_active, starts_at, ends_at
        ) VALUES (
          :slug, :placement, :type, :title, :sub, :btn,
          :discLabel, :img, :bg, :fg,
          :catSlug, :prodSlug, :ord,
          :active, :starts, :ends
        )
        ''',
        {
          'slug': slug,
          'placement': body['placement']?.toString().trim().isNotEmpty == true
              ? body['placement'].toString().trim()
              : 'home_hero',
          'type': type,
          'title': title,
          'sub': body['subtitle']?.toString().trim(),
          'btn': body['buttonText']?.toString().trim(),
          'discLabel': body['discountLabel']?.toString().trim(),
          'img': imgUrl,
          'bg': bg,
          'fg': fg,
          'catSlug': body['targetCategorySlug']?.toString().trim().isEmpty == true
              ? null
              : body['targetCategorySlug']?.toString().trim(),
          'prodSlug': body['targetProductSlug']?.toString().trim().isEmpty == true
              ? null
              : body['targetProductSlug']?.toString().trim(),
          'ord': int.tryParse(body['sortOrder']?.toString() ?? '0') ?? 0,
          'active': body['isActive'] == false ? 0 : 1,
          'starts': _parseSqlDate(body['startsAt'], 'startsAt'),
          'ends': _parseSqlDate(body['endsAt'], 'endsAt'),
        },
      );
      return r.lastInsertID.toInt();
    });

    final all = await listBanners();
    return all.firstWhere((b) => b['id'] == ins);
  }

  Future<void> reorderBanners(List<int> orderedIds) async {
    await _db.transactional<void>((conn) async {
      for (var i = 0; i < orderedIds.length; i++) {
        await conn.execute(
          'UPDATE banners SET sort_order = :ord WHERE id = :id',
          {'ord': i + 1, 'id': orderedIds[i]},
        );
      }
    });
  }

  Future<void> deleteBanner(int id) async {
    await _db.execute('DELETE FROM banners WHERE id = :id', {'id': id});
  }

  // ---------------------------------------------------------------------------
  // Product Reviews & Ratings Moderation
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>> listReviews({
    int? rating,
    String? status,
    bool? flaggedOnly,
  }) async {
    final where = <String>[];
    final params = <String, dynamic>{};
    if (rating != null && rating >= 1 && rating <= 5) {
      where.add('r.rating = :rating');
      params['rating'] = rating;
    }
    final st = status?.trim().toLowerCase();
    if (st != null && st.isNotEmpty && st != 'all') {
      where.add('r.status = :status');
      params['status'] = st;
    }
    if (flaggedOnly == true) {
      where.add('r.is_flagged = TRUE');
    }
    final whereClause = where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}';

    final res = await _db.execute(
      '''
      SELECT r.id, r.product_id, r.user_id, r.rating, r.title, r.comment,
             r.is_verified_purchase, r.status, r.admin_reply, r.admin_replied_at,
             r.is_flagged, r.flag_reason, r.created_at,
             p.name AS product_name, p.slug AS product_slug,
             u.full_name AS customer_name, u.email AS customer_email
      FROM reviews r
      JOIN products p ON p.id = r.product_id
      JOIN users u ON u.id = r.user_id
      $whereClause
      ORDER BY r.created_at DESC, r.id DESC
      ''',
      params.isEmpty ? null : params,
    );

    final items = res.rows.map((row) {
      final m = row.assoc();
      return {
        'id': _int(m, 'id'),
        'productId': _int(m, 'product_id'),
        'productName': _str(m, 'product_name'),
        'productSlug': _str(m, 'product_slug'),
        'customerName': _str(m, 'customer_name'),
        'customerEmail': _str(m, 'customer_email'),
        'rating': _int(m, 'rating'),
        'title': m['title']?.toString(),
        'comment': m['comment']?.toString(),
        'isVerifiedPurchase': _bool(m, 'is_verified_purchase'),
        'status': _str(m, 'status', 'approved'),
        'adminReply': m['admin_reply']?.toString(),
        'adminRepliedAt': m['admin_replied_at']?.toString(),
        'isFlagged': _bool(m, 'is_flagged'),
        'flagReason': m['flag_reason']?.toString(),
        'createdAt': _str(m, 'created_at'),
      };
    }).toList();

    final avgRes = await _db.execute(
      '''
      SELECT
        p.id AS product_id, p.name AS product_name,
        COUNT(r.id) AS review_count,
        ROUND(AVG(r.rating), 2) AS avg_rating
      FROM reviews r
      JOIN products p ON p.id = r.product_id
      WHERE r.status = 'approved'
      GROUP BY p.id, p.name
      ORDER BY avg_rating DESC
      ''',
    );
    final averages = avgRes.rows.map((row) {
      final m = row.assoc();
      return {
        'productId': _int(m, 'product_id'),
        'productName': _str(m, 'product_name'),
        'reviewCount': _int(m, 'review_count'),
        'avgRating': _round2(_num(m, 'avg_rating')),
      };
    }).toList();

    return {'reviews': items, 'productAverages': averages};
  }

  Future<Map<String, dynamic>> moderateReview({
    required int reviewId,
    required Map<String, dynamic> body,
  }) async {
    final sets = <String>[];
    final params = <String, dynamic>{'id': reviewId};

    if (body.containsKey('status')) {
      final st = body['status']?.toString().trim().toLowerCase() ?? '';
      if (!const {'pending', 'approved', 'rejected'}.contains(st)) {
        throw ApiException(400, 'Invalid review status "$st".');
      }
      sets.add('status = :status');
      params['status'] = st;
    }
    if (body.containsKey('adminReply')) {
      final reply = body['adminReply']?.toString().trim() ?? '';
      if (reply.isEmpty) {
        sets.add('admin_reply = NULL, admin_replied_at = NULL');
      } else {
        sets.add('admin_reply = :reply, admin_replied_at = CURRENT_TIMESTAMP');
        params['reply'] = reply.length > 2000 ? reply.substring(0, 2000) : reply;
      }
    }
    if (body.containsKey('isFlagged')) {
      final flagged = body['isFlagged'] == true;
      sets.add('is_flagged = :flagged');
      params['flagged'] = flagged ? 1 : 0;
      if (flagged && body.containsKey('flagReason')) {
        sets.add('flag_reason = :flagReason');
        params['flagReason'] = body['flagReason']?.toString().trim();
      } else if (!flagged) {
        sets.add('flag_reason = NULL');
      }
    }
    if (sets.isNotEmpty) {
      final res = await _db.execute(
        'UPDATE reviews SET ${sets.join(', ')} WHERE id = :id',
        params,
      );
      if (res.affectedRows.toInt() == 0) {
        final exists = await _db.execute('SELECT id FROM reviews WHERE id = :id LIMIT 1', {'id': reviewId});
        if (exists.rows.isEmpty) throw const ApiException(404, 'Review not found.');
      }
    }
    final all = await listReviews();
    return (all['reviews'] as List<Map<String, dynamic>>).firstWhere((r) => r['id'] == reviewId);
  }
}
