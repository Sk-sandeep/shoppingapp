import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/auth_user.dart';
import '../models/catalog.dart';
import '../models/order_models.dart';

/// User-facing exception surfaced from backend API calls.
class BackendApiException implements Exception {
  const BackendApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => message;
}

/// Cross-platform client connecting the Flutter app to the Dart Shelf + MySQL backend.
///
/// Override default URL at build/run time with:
///   flutter run -d chrome --dart-define=API_URL=http://localhost:8080
/// or change it live from the Profile tab inside the app.
class BackendService {
  BackendService({String? initialBaseUrl})
      : baseUrl = _normalize(
          initialBaseUrl ??
              const String.fromEnvironment(
                'API_URL',
                defaultValue: 'http://localhost:8080',
              ),
        );

  String baseUrl;

  static String _normalize(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return 'http://localhost:8080';
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  void setBaseUrl(String nextUrl) {
    baseUrl = _normalize(nextUrl);
  }

  Uri _uri(String path, [Map<String, String>? queryParameters]) {
    final base = Uri.parse('$baseUrl$path');
    if (queryParameters == null || queryParameters.isEmpty) return base;
    return base.replace(queryParameters: queryParameters);
  }

  Map<String, String> _headers({String? token}) => {
        'Content-Type': 'application/json',
        if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      };

  Map<String, dynamic> _decodeObject(String body) {
    if (body.trim().isEmpty) return <String, dynamic>{};
    final decoded = jsonDecode(body);
    return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
  }

  List<dynamic> _decodeList(String body) {
    if (body.trim().isEmpty) return const [];
    final decoded = jsonDecode(body);
    return decoded is List ? decoded : const [];
  }

  String _extractError(http.Response res, String fallback) {
    try {
      final data = _decodeObject(res.body);
      final msg = data['error']?.toString().trim();
      if (msg != null && msg.isNotEmpty) return msg;
    } catch (_) {
      // Ignore parse failures on error responses.
    }
    return fallback;
  }

  // ==========================================================================
  // Storefront Config & Live Version Polling
  // ==========================================================================
  Future<int?> fetchVersion() async {
    try {
      final res = await http
          .get(_uri('/api/version'))
          .timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) return null;
      final data = _decodeObject(res.body);
      return (data['version'] as num?)?.toInt();
    } catch (_) {
      return null;
    }
  }

  Future<StorefrontConfig> fetchConfig() async {
    final res = await http
        .get(_uri('/api/config'))
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Failed to load store catalog.'),
      );
    }
    return StorefrontConfig.fromJson(_decodeObject(res.body));
  }

  // ==========================================================================
  // MySQL-backed Catalog, Search, Filters, Images & Stock
  // ==========================================================================
  Future<List<StoreCategory>> fetchCategories() async {
    final res = await http
        .get(_uri('/api/categories'))
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Failed to load categories.'),
      );
    }
    return _decodeList(res.body)
        .whereType<Map<String, dynamic>>()
        .map(StoreCategory.fromJson)
        .toList();
  }

  Future<List<Product>> fetchProducts({
    String? category,
    String? search,
    double? minPrice,
    double? maxPrice,
    String? size,
    String? colour,
  }) async {
    final qp = <String, String>{};
    if (category != null && category.trim().isNotEmpty) {
      qp['category'] = category.trim();
    }
    if (search != null && search.trim().isNotEmpty) {
      qp['q'] = search.trim();
    }
    if (minPrice != null) qp['minPrice'] = minPrice.toString();
    if (maxPrice != null) qp['maxPrice'] = maxPrice.toString();
    if (size != null && size.trim().isNotEmpty) qp['size'] = size.trim();
    if (colour != null && colour.trim().isNotEmpty) qp['colour'] = colour.trim();

    final res = await http
        .get(_uri('/api/products', qp))
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Failed to load products.'),
      );
    }
    return _decodeList(res.body)
        .whereType<Map<String, dynamic>>()
        .map(Product.fromJson)
        .toList();
  }

  Future<List<Product>> fetchProductsByCategory(String categoryIdOrSlug) async {
    final encoded = Uri.encodeComponent(categoryIdOrSlug);
    final res = await http
        .get(_uri('/api/categories/$encoded/products'))
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Failed to load category products.'),
      );
    }
    final data = _decodeObject(res.body);
    return (data['products'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(Product.fromJson)
        .toList();
  }

  Future<Product> fetchProductById(String idOrSlug) async {
    final encoded = Uri.encodeComponent(idOrSlug);
    final res = await http
        .get(_uri('/api/products/$encoded'))
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Product not found.'),
      );
    }
    return Product.fromJson(_decodeObject(res.body));
  }

  Future<List<ProductImage>> fetchProductImages(String idOrSlug) async {
    final encoded = Uri.encodeComponent(idOrSlug);
    final res = await http
        .get(_uri('/api/products/$encoded/images'))
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Failed to load product images.'),
      );
    }
    final data = _decodeObject(res.body);
    return (data['images'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(ProductImage.fromJson)
        .toList();
  }

  Future<ProductStock> fetchProductStock(String idOrSlug) async {
    final encoded = Uri.encodeComponent(idOrSlug);
    final res = await http
        .get(_uri('/api/products/$encoded/stock'))
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Failed to load stock availability.'),
      );
    }
    return ProductStock.fromJson(_decodeObject(res.body));
  }

  // ==========================================================================
  // Authenticated Cart & Wishlist (MySQL-backed, backend-calculated totals)
  // ==========================================================================
  Future<CartSummary> fetchCart({required String token}) async {
    final res = await http
        .get(_uri('/api/cart'), headers: _headers(token: token))
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Could not load cart.'),
      );
    }
    return CartSummary.fromJson(_decodeObject(res.body));
  }

  Future<CartSummary> addCartItem({
    required String token,
    int? variantId,
    String? productId,
    String? size,
    String? colour,
    int quantity = 1,
  }) async {
    final res = await http
        .post(
          _uri('/api/cart/items'),
          headers: _headers(token: token),
          body: jsonEncode({
            'variantId': ?variantId,
            'productId': ?productId,
            'size': ?size,
            'colour': ?colour,
            'quantity': quantity,
          }),
        )
        .timeout(const Duration(seconds: 6));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Could not add item to cart.'),
      );
    }
    return CartSummary.fromJson(_decodeObject(res.body));
  }

  Future<CartSummary> updateCartItemQuantity({
    required String token,
    required int cartItemId,
    required int quantity,
  }) async {
    final res = await http
        .patch(
          _uri('/api/cart/items/$cartItemId'),
          headers: _headers(token: token),
          body: jsonEncode({'quantity': quantity}),
        )
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Could not update cart quantity.'),
      );
    }
    return CartSummary.fromJson(_decodeObject(res.body));
  }

  Future<CartSummary> removeCartItem({
    required String token,
    required int cartItemId,
  }) async {
    final res = await http
        .delete(
          _uri('/api/cart/items/$cartItemId'),
          headers: _headers(token: token),
        )
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Could not remove item from cart.'),
      );
    }
    return CartSummary.fromJson(_decodeObject(res.body));
  }

  Future<List<Product>> fetchWishlist({required String token}) async {
    final res = await http
        .get(_uri('/api/wishlist'), headers: _headers(token: token))
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Could not load wishlist.'),
      );
    }
    final data = _decodeObject(res.body);
    return (data['items'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(Product.fromJson)
        .toList();
  }

  Future<List<Product>> addToWishlist({
    required String token,
    required String productId,
  }) async {
    final res = await http
        .post(
          _uri('/api/wishlist'),
          headers: _headers(token: token),
          body: jsonEncode({'productId': productId}),
        )
        .timeout(const Duration(seconds: 6));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Could not save product.'),
      );
    }
    final data = _decodeObject(res.body);
    return (data['items'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(Product.fromJson)
        .toList();
  }

  Future<List<Product>> removeFromWishlist({
    required String token,
    required String productId,
  }) async {
    final encoded = Uri.encodeComponent(productId);
    final res = await http
        .delete(
          _uri('/api/wishlist/$encoded'),
          headers: _headers(token: token),
        )
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Could not remove saved product.'),
      );
    }
    final data = _decodeObject(res.body);
    return (data['items'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(Product.fromJson)
        .toList();
  }

  // ==========================================================================
  // Authentication & Profile
  // ==========================================================================
  Future<AuthSession> register({
    required String fullName,
    required String email,
    required String password,
    String? phone,
  }) async {
    final res = await http
        .post(
          _uri('/api/auth/register'),
          headers: _headers(),
          body: jsonEncode({
            'fullName': fullName,
            'email': email,
            'password': password,
            if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
          }),
        )
        .timeout(const Duration(seconds: 8));

    if (res.statusCode != 201) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Could not create account.'),
      );
    }
    final data = _decodeObject(res.body);
    return AuthSession(
      token: data['token'] as String? ?? '',
      expiresInSeconds: (data['expiresIn'] as num?)?.toInt() ?? 0,
      user: AuthUser.fromJson(data['user'] as Map<String, dynamic>? ?? {}),
    );
  }

  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    final res = await http
        .post(
          _uri('/api/auth/login'),
          headers: _headers(),
          body: jsonEncode({
            'email': email,
            'password': password,
          }),
        )
        .timeout(const Duration(seconds: 8));

    if (res.statusCode != 200) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Invalid email or password.'),
      );
    }
    final data = _decodeObject(res.body);
    return AuthSession(
      token: data['token'] as String? ?? '',
      expiresInSeconds: (data['expiresIn'] as num?)?.toInt() ?? 0,
      user: AuthUser.fromJson(data['user'] as Map<String, dynamic>? ?? {}),
    );
  }

  Future<AuthUser> fetchProfile({required String token}) async {
    final res = await http
        .get(
          _uri('/api/auth/me'),
          headers: _headers(token: token),
        )
        .timeout(const Duration(seconds: 6));

    if (res.statusCode != 200) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Session expired. Please sign in again.'),
      );
    }
    final data = _decodeObject(res.body);
    return AuthUser.fromJson(data['user'] as Map<String, dynamic>? ?? {});
  }

  Future<AuthUser> updateProfile({
    required String token,
    required String fullName,
    String? phone,
  }) async {
    final res = await http
        .patch(
          _uri('/api/auth/me'),
          headers: _headers(token: token),
          body: jsonEncode({
            'fullName': fullName,
            'phone': phone?.trim().isEmpty == true ? null : phone?.trim(),
          }),
        )
        .timeout(const Duration(seconds: 6));

    if (res.statusCode != 200) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Could not update profile.'),
      );
    }
    final data = _decodeObject(res.body);
    return AuthUser.fromJson(data['user'] as Map<String, dynamic>? ?? {});
  }

  // ==========================================================================
  // Authenticated Delivery Addresses & Orders (MySQL transactions + COD)
  // ==========================================================================
  Future<List<DeliveryAddress>> fetchAddresses({required String token}) async {
    final res = await http
        .get(_uri('/api/addresses'), headers: _headers(token: token))
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Could not load addresses.'),
      );
    }
    final data = _decodeObject(res.body);
    return (data['addresses'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(DeliveryAddress.fromJson)
        .toList();
  }

  Future<DeliveryAddress> createAddress({
    required String token,
    required String label,
    required String recipientName,
    required String phone,
    required String line1,
    String? line2,
    required String city,
    required String state,
    required String postalCode,
    String country = 'India',
    bool isDefault = false,
  }) async {
    final res = await http
        .post(
          _uri('/api/addresses'),
          headers: _headers(token: token),
          body: jsonEncode({
            'label': label,
            'recipientName': recipientName,
            'phone': phone,
            'line1': line1,
            'line2': ?line2,
            'city': city,
            'state': state,
            'postalCode': postalCode,
            'country': country,
            'isDefault': isDefault,
          }),
        )
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 201) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Could not save delivery address.'),
      );
    }
    final data = _decodeObject(res.body);
    return DeliveryAddress.fromJson(
      data['address'] as Map<String, dynamic>? ?? {},
    );
  }

  Future<List<OrderRecord>> fetchOrders({required String token}) async {
    final res = await http
        .get(_uri('/api/orders'), headers: _headers(token: token))
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Could not load orders.'),
      );
    }
    final data = _decodeObject(res.body);
    return (data['orders'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(OrderRecord.fromJson)
        .toList();
  }

  Future<OrderRecord> placeOrder({
    required String token,
    required int addressId,
    String? notes,
  }) async {
    final res = await http
        .post(
          _uri('/api/orders'),
          headers: _headers(token: token),
          body: jsonEncode({
            'addressId': addressId,
            'notes': ?notes,
          }),
        )
        .timeout(const Duration(seconds: 8));
    if (res.statusCode != 201) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Could not place order.'),
      );
    }
    final data = _decodeObject(res.body);
    return OrderRecord.fromJson(data['order'] as Map<String, dynamic>? ?? {});
  }

  Future<OrderRecord> cancelOrder({
    required String token,
    required int orderId,
  }) async {
    final res = await http
        .post(
          _uri('/api/orders/$orderId/cancel'),
          headers: _headers(token: token),
        )
        .timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw BackendApiException(
        res.statusCode,
        _extractError(res, 'Could not cancel order.'),
      );
    }
    final data = _decodeObject(res.body);
    return OrderRecord.fromJson(data['order'] as Map<String, dynamic>? ?? {});
  }

  Future<bool> submitOrder({
    required List<CartEntry> items,
    required double total,
    String? token,
  }) async {
    try {
      final payload = {
        'total': total,
        'items': items
            .map(
              (e) => {
                'id': e.product.id,
                'name': e.product.name,
                'size': e.size,
                if (e.colour != null) 'colour': e.colour,
                'quantity': e.quantity,
                'price': e.effectivePrice,
              },
            )
            .toList(),
      };
      final res = await http
          .post(
            _uri('/api/orders'),
            headers: _headers(token: token),
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 4));
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }
}
