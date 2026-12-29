import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:shelf_static/shelf_static.dart';

import '../auth/jwt_service.dart';
import '../auth/password_hasher.dart';
import '../auth/validators.dart';
import '../db/database_service.dart';
import '../middleware/jwt_auth_middleware.dart';
import '../repositories/address_repository.dart';
import '../repositories/cart_repository.dart';
import '../repositories/order_repository.dart';
import '../repositories/product_repository.dart';
import '../repositories/user_repository.dart';
import '../repositories/wishlist_repository.dart';
import '../store/json_store.dart';
import '../utils/json_response.dart';

/// Builds the full Shelf handler with:
///   - MySQL-backed Auth & Profile API (`/api/auth/*`, `/api/admin/users`)
///   - MySQL-backed Catalog, Search, Filter, Images & Stock API (`/api/products*`, `/api/categories*`)
///   - Storefront config (`/api/config` hydrated with live MySQL products & categories)
Handler buildRootHandler({
  required JsonStore store,
  required DatabaseService database,
  required UserRepository userRepository,
  required ProductRepository productRepository,
  required CartRepository cartRepository,
  required WishlistRepository wishlistRepository,
  required AddressRepository addressRepository,
  required OrderRepository orderRepository,
  required JwtService jwtService,
  required File adminHtmlFile,
  required Directory assetsDir,
}) {
  final router = Router();

  Future<Response> serveAdmin(Request req) async {
    if (!adminHtmlFile.existsSync()) {
      throw const ApiException(404, 'admin.html not found.');
    }
    final html = await adminHtmlFile.readAsString();
    return Response.ok(
      html,
      headers: const {'content-type': 'text/html; charset=utf-8'},
    );
  }

  double? parseOptionalPrice(String? raw, String field) {
    if (raw == null || raw.trim().isEmpty) return null;
    final parsed = double.tryParse(raw.trim());
    if (parsed == null || parsed < 0) {
      throw ApiException(400, '"$field" must be a non-negative number.');
    }
    return parsed;
  }

  router.get('/', serveAdmin);
  router.get('/admin', serveAdmin);
  router.get('/admin/', serveAdmin);

  // Server health + safe database status flag (no sensitive details).
  router.get('/api/health', (Request req) async {
    final dbHealth = await database.checkHealth();
    return jsonResponse({
      'ok': true,
      'engine': 'shelf',
      'database': dbHealth.status,
      'auth': jwtService.isConfigured ? 'configured' : 'missing_secret',
      'version': store.version,
    });
  });

  // Dedicated database health check (returns 503 if MySQL is unreachable).
  router.get('/api/health/db', (Request req) async {
    final dbHealth = await database.checkHealth();
    return jsonResponse(
      dbHealth.toJson(),
      status: dbHealth.ok ? 200 : 503,
    );
  });

  // ==========================================================================
  // Authentication & Profile API (MySQL-backed + JWT + RBAC)
  // ==========================================================================
  router.post('/api/auth/register', (Request req) async {
    final body = await readJsonObject(req);
    final fullName = AuthValidators.requireFullName(body['fullName']);
    final email = AuthValidators.requireEmail(body['email']);
    final password = AuthValidators.requirePasswordForRegister(body['password']);
    final phone = AuthValidators.optionalPhone(body['phone']);

    final passwordHash = PasswordHasher.hash(password);
    final user = await userRepository.createCustomer(
      fullName: fullName,
      email: email,
      phone: phone,
      passwordHash: passwordHash,
    );

    final token = jwtService.issueToken(
      userId: user.id,
      email: user.email,
      role: user.role,
    );

    return jsonResponse(
      {
        'token': token,
        'expiresIn': jwtService.expiresIn.inSeconds,
        'user': user.toPublicJson(),
      },
      status: 201,
    );
  });

  router.post('/api/auth/login', (Request req) async {
    final body = await readJsonObject(req);
    final email = AuthValidators.requireEmail(body['email']);
    final password = AuthValidators.requirePasswordForLogin(body['password']);

    final user = await userRepository.findByEmail(email);
    if (user == null ||
        !user.isActive ||
        !PasswordHasher.verify(password, user.passwordHash)) {
      throw const ApiException(401, 'Invalid email or password.');
    }

    final token = jwtService.issueToken(
      userId: user.id,
      email: user.email,
      role: user.role,
    );

    return jsonResponse({
      'token': token,
      'expiresIn': jwtService.expiresIn.inSeconds,
      'user': user.toPublicJson(),
    });
  });

  final getProfileHandler = const Pipeline()
      .addMiddleware(requireJwtAuth(jwtService))
      .addHandler((Request req) async {
    final claims = getAuthClaims(req)!;
    final user = await userRepository.findById(claims.userId);
    if (user == null || !user.isActive) {
      throw const ApiException(401, 'Account not found or inactive.');
    }
    return jsonResponse({'user': user.toPublicJson()});
  });
  router.get('/api/auth/me', getProfileHandler);

  final updateProfileHandler = const Pipeline()
      .addMiddleware(requireJwtAuth(jwtService))
      .addHandler((Request req) async {
    final claims = getAuthClaims(req)!;
    final body = await readJsonObject(req);
    final fullName = AuthValidators.requireFullName(body['fullName']);
    final phone = AuthValidators.optionalPhone(body['phone']);

    final updated = await userRepository.updateProfile(
      userId: claims.userId,
      fullName: fullName,
      phone: phone,
    );
    return jsonResponse({'user': updated.toPublicJson()});
  });
  router.patch('/api/auth/me', updateProfileHandler);
  router.put('/api/auth/me', updateProfileHandler);

  final listUsersAdminHandler = const Pipeline()
      .addMiddleware(requireJwtAuth(jwtService))
      .addMiddleware(requireRole('admin'))
      .addHandler((Request req) async {
    final users = await userRepository.listAllUsers();
    return jsonResponse({'users': users});
  });
  router.get('/api/admin/users', listUsersAdminHandler);

  // Helper reading live shipping rules from store brand config.
  (double threshold, double fee) shippingRules() {
    final brand = store.getConfig()['brand'];
    if (brand is Map<String, dynamic>) {
      final threshold =
          (brand['freeShippingThreshold'] as num?)?.toDouble() ?? 250.0;
      final fee = (brand['shippingFee'] as num?)?.toDouble() ?? 12.0;
      return (threshold, fee);
    }
    return (250.0, 12.0);
  }

  // ==========================================================================
  // Authenticated Cart API (MySQL-backed, stock-validated, backend totals)
  // ==========================================================================
  final getCartHandler = const Pipeline()
      .addMiddleware(requireJwtAuth(jwtService))
      .addHandler((Request req) async {
    final claims = getAuthClaims(req)!;
    final (threshold, fee) = shippingRules();
    final cart = await cartRepository.getCart(
      claims.userId,
      freeShippingThreshold: threshold,
      shippingFee: fee,
    );
    return jsonResponse(cart);
  });
  router.get('/api/cart', getCartHandler);

  final addCartItemHandler = const Pipeline()
      .addMiddleware(requireJwtAuth(jwtService))
      .addHandler((Request req) async {
    final claims = getAuthClaims(req)!;
    final body = await readJsonObject(req);
    final (threshold, fee) = shippingRules();
    final rawVariantId = body['variantId'];
    final variantId = rawVariantId is num
        ? rawVariantId.toInt()
        : int.tryParse(rawVariantId?.toString() ?? '');
    final rawQty = body['quantity'];
    final quantity = rawQty == null
        ? 1
        : (rawQty is num ? rawQty.toInt() : int.tryParse(rawQty.toString()) ?? 0);

    final cart = await cartRepository.addItem(
      userId: claims.userId,
      variantId: variantId,
      productIdOrSlug: body['productId']?.toString(),
      size: body['size']?.toString(),
      colour: (body['colour'] ?? body['color'])?.toString(),
      quantity: quantity,
      freeShippingThreshold: threshold,
      shippingFee: fee,
    );
    return jsonResponse(cart, status: 201);
  });
  router.post('/api/cart/items', addCartItemHandler);

  final updateCartItemHandler = const Pipeline()
      .addMiddleware(requireJwtAuth(jwtService))
      .addHandler((Request req) async {
    final claims = getAuthClaims(req)!;
    final idStr = req.params['itemId'] ?? '';
    final itemId = int.tryParse(idStr);
    if (itemId == null) {
      throw const ApiException(400, 'Invalid cart item ID.');
    }
    final body = await readJsonObject(req);
    final rawQty = body['quantity'];
    if (rawQty is! num) {
      throw const ApiException(400, '"quantity" must be a number.');
    }
    final (threshold, fee) = shippingRules();
    final cart = await cartRepository.updateItemQuantity(
      userId: claims.userId,
      cartItemId: itemId,
      quantity: rawQty.toInt(),
      freeShippingThreshold: threshold,
      shippingFee: fee,
    );
    return jsonResponse(cart);
  });
  router.patch('/api/cart/items/<itemId>', updateCartItemHandler);
  router.put('/api/cart/items/<itemId>', updateCartItemHandler);

  final removeCartItemHandler = const Pipeline()
      .addMiddleware(requireJwtAuth(jwtService))
      .addHandler((Request req) async {
    final claims = getAuthClaims(req)!;
    final itemId = int.tryParse(req.params['itemId'] ?? '');
    if (itemId == null) {
      throw const ApiException(400, 'Invalid cart item ID.');
    }
    final (threshold, fee) = shippingRules();
    final cart = await cartRepository.removeItem(
      userId: claims.userId,
      cartItemId: itemId,
      freeShippingThreshold: threshold,
      shippingFee: fee,
    );
    return jsonResponse(cart);
  });
  router.delete('/api/cart/items/<itemId>', removeCartItemHandler);

  // ==========================================================================
  // Authenticated Wishlist API (MySQL-backed, duplicate-safe, user-isolated)
  // ==========================================================================
  final getWishlistHandler = const Pipeline()
      .addMiddleware(requireJwtAuth(jwtService))
      .addHandler((Request req) async {
    final claims = getAuthClaims(req)!;
    final wishlist = await wishlistRepository.listWishlist(claims.userId);
    return jsonResponse(wishlist);
  });
  router.get('/api/wishlist', getWishlistHandler);

  final addWishlistHandler = const Pipeline()
      .addMiddleware(requireJwtAuth(jwtService))
      .addHandler((Request req) async {
    final claims = getAuthClaims(req)!;
    final body = await readJsonObject(req);
    final productId = body['productId']?.toString().trim() ?? '';
    if (productId.isEmpty) {
      throw const ApiException(400, '"productId" is required.');
    }
    final wishlist = await wishlistRepository.addProduct(
      userId: claims.userId,
      productIdOrSlug: productId,
    );
    return jsonResponse(wishlist, status: 201);
  });
  router.post('/api/wishlist', addWishlistHandler);

  final removeWishlistHandler = const Pipeline()
      .addMiddleware(requireJwtAuth(jwtService))
      .addHandler((Request req) async {
    final claims = getAuthClaims(req)!;
    final productId = Uri.decodeComponent(req.params['productId'] ?? '');
    final wishlist = await wishlistRepository.removeProduct(
      userId: claims.userId,
      productIdOrSlug: productId,
    );
    return jsonResponse(wishlist);
  });
  router.delete('/api/wishlist/<productId>', removeWishlistHandler);

  // ==========================================================================
  // MySQL Product & Category APIs (dresses, watches, search, filters, stock)
  // ==========================================================================
  router.get('/api/products', (Request req) async {
    final qp = req.url.queryParameters;
    final minPrice = parseOptionalPrice(qp['minPrice'], 'minPrice');
    final maxPrice = parseOptionalPrice(qp['maxPrice'], 'maxPrice');
    if (minPrice != null && maxPrice != null && minPrice > maxPrice) {
      throw const ApiException(400, '"minPrice" cannot be greater than "maxPrice".');
    }

    final products = await productRepository.listProducts(
      ProductQuery(
        category: qp['category'],
        search: qp['q'] ?? qp['search'],
        minPrice: minPrice,
        maxPrice: maxPrice,
        size: qp['size'],
        colour: qp['colour'] ?? qp['color'],
      ),
    );
    return jsonResponse(products);
  });

  router.get('/api/products/<id>/images', (Request req, String id) async {
    final result = await productRepository.getProductImages(
      Uri.decodeComponent(id),
    );
    return jsonResponse(result);
  });

  router.get('/api/products/<id>/stock', (Request req, String id) async {
    final result = await productRepository.getProductStock(
      Uri.decodeComponent(id),
    );
    return jsonResponse(result);
  });

  router.get('/api/products/<id>', (Request req, String id) async {
    final product = await productRepository.findProductByIdOrSlug(
      Uri.decodeComponent(id),
    );
    if (product == null) {
      throw ApiException(404, 'Product "$id" not found.');
    }
    return jsonResponse(product);
  });

  router.get('/api/categories', (Request req) async {
    final categories = await productRepository.listCategories();
    return jsonResponse(categories);
  });

  router.get('/api/categories/<id>/products', (Request req, String id) async {
    final decoded = Uri.decodeComponent(id);
    final category = await productRepository.findCategory(decoded);
    if (category == null) {
      throw ApiException(404, 'Category "$decoded" not found.');
    }
    final products = await productRepository.listProducts(
      ProductQuery(category: category['slug'] as String),
    );
    return jsonResponse({
      'category': category,
      'products': products,
    });
  });

  // ==========================================================================
  // Storefront Config (brand/theme/sections + live MySQL catalog)
  // ==========================================================================
  router.get('/api/version', (Request req) {
    return jsonResponse({
      'version': store.version,
      'updatedAt': store.updatedAt,
    });
  });

  router.get('/api/config', (Request req) async {
    final baseConfig = Map<String, dynamic>.from(store.getConfig());
    final categories = await productRepository.listCategories();
    final products = await productRepository.listProducts();
    baseConfig['categories'] = categories;
    baseConfig['products'] = products;

    // Pick a valid featured product if sections.featuredProductId exists in DB.
    final sections = baseConfig['sections'];
    if (sections is Map<String, dynamic>) {
      final featuredId = sections['featuredProductId']?.toString();
      final featuredMatch = products.where((p) => p['isFeatured'] == true);
      if (products.every((p) => p['id'] != featuredId) && featuredMatch.isNotEmpty) {
        sections['featuredProductId'] = featuredMatch.first['id'];
      }
    }
    return jsonResponse(baseConfig);
  });

  router.put('/api/config', (Request req) async {
    final body = await readJsonObject(req);
    final updated = await store.replaceConfig(body);
    return jsonResponse(updated);
  });

  router.patch('/api/config', (Request req) async {
    final patch = await readJsonObject(req);
    final updated = await store.patchConfig(patch);
    return jsonResponse(updated);
  });

  router.post('/api/reset', (Request req) async {
    final reset = await store.resetConfig();
    return jsonResponse(reset);
  });

  router.post('/api/products', (Request req) async {
    final body = await readJsonObject(req);
    final created = await store.createProduct(body);
    return jsonResponse(created, status: 201);
  });

  router.put('/api/products/<id>', (Request req, String id) async {
    final body = await readJsonObject(req);
    final updated = await store.updateProduct(
      Uri.decodeComponent(id),
      body,
      partial: false,
    );
    return jsonResponse(updated);
  });

  router.patch('/api/products/<id>', (Request req, String id) async {
    final body = await readJsonObject(req);
    final updated = await store.updateProduct(
      Uri.decodeComponent(id),
      body,
      partial: true,
    );
    return jsonResponse(updated);
  });

  router.delete('/api/products/<id>', (Request req, String id) async {
    final deletedId = await store.deleteProduct(Uri.decodeComponent(id));
    return jsonResponse({'deleted': deletedId});
  });

  router.post('/api/categories', (Request req) async {
    final body = await readJsonObject(req);
    final created = await store.createCategory(body);
    return jsonResponse(created, status: 201);
  });

  router.put('/api/categories/<id>', (Request req, String id) async {
    final body = await readJsonObject(req);
    final updated = await store.updateCategory(
      Uri.decodeComponent(id),
      body,
      partial: false,
    );
    return jsonResponse(updated);
  });

  router.patch('/api/categories/<id>', (Request req, String id) async {
    final body = await readJsonObject(req);
    final updated = await store.updateCategory(
      Uri.decodeComponent(id),
      body,
      partial: true,
    );
    return jsonResponse(updated);
  });

  router.delete('/api/categories/<id>', (Request req, String id) async {
    final deletedId = await store.deleteCategory(Uri.decodeComponent(id));
    return jsonResponse({'deleted': deletedId});
  });

  // ==========================================================================
  // Authenticated Delivery Addresses API (MySQL-backed)
  // ==========================================================================
  final listAddressesHandler = const Pipeline()
      .addMiddleware(requireJwtAuth(jwtService))
      .addHandler((Request req) async {
    final claims = getAuthClaims(req)!;
    final addresses = await addressRepository.listForUser(claims.userId);
    return jsonResponse({'addresses': addresses});
  });
  router.get('/api/addresses', listAddressesHandler);

  final createAddressHandler = const Pipeline()
      .addMiddleware(requireJwtAuth(jwtService))
      .addHandler((Request req) async {
    final claims = getAuthClaims(req)!;
    final body = await readJsonObject(req);
    final created = await addressRepository.create(
      userId: claims.userId,
      body: body,
    );
    return jsonResponse({'address': created}, status: 201);
  });
  router.post('/api/addresses', createAddressHandler);

  final deleteAddressHandler = const Pipeline()
      .addMiddleware(requireJwtAuth(jwtService))
      .addHandler((Request req) async {
    final claims = getAuthClaims(req)!;
    final addrId = int.tryParse(req.params['id'] ?? '');
    if (addrId == null) {
      throw const ApiException(400, 'Invalid address ID.');
    }
    await addressRepository.delete(userId: claims.userId, addressId: addrId);
    return jsonResponse({'deleted': addrId});
  });
  router.delete('/api/addresses/<id>', deleteAddressHandler);

  // ==========================================================================
  // Authenticated Order Management API (transactional MySQL + Cash on Delivery)
  // ==========================================================================
  final listOrdersHandler = const Pipeline()
      .addMiddleware(requireJwtAuth(jwtService))
      .addHandler((Request req) async {
    final claims = getAuthClaims(req)!;
    final orders = await orderRepository.listOrdersForUser(claims.userId);
    return jsonResponse({'orders': orders});
  });
  router.get('/api/orders', listOrdersHandler);

  final getOrderHandler = const Pipeline()
      .addMiddleware(requireJwtAuth(jwtService))
      .addHandler((Request req) async {
    final claims = getAuthClaims(req)!;
    final idStr = Uri.decodeComponent(req.params['id'] ?? '');
    final order = await orderRepository.getOrderById(
      userId: claims.userId,
      orderIdOrNumber: idStr,
    );
    if (order == null) {
      throw const ApiException(404, 'Order not found.');
    }
    return jsonResponse({'order': order});
  });
  router.get('/api/orders/<id>', getOrderHandler);

  final placeOrderHandler = const Pipeline()
      .addMiddleware(requireJwtAuth(jwtService))
      .addHandler((Request req) async {
    final claims = getAuthClaims(req)!;
    final body = await readJsonObject(req);
    final rawAddrId = body['addressId'];
    final addressId = rawAddrId is num
        ? rawAddrId.toInt()
        : int.tryParse(rawAddrId?.toString() ?? '');
    if (addressId == null) {
      throw const ApiException(400, '"addressId" is required.');
    }
    final (threshold, fee) = shippingRules();
    final order = await orderRepository.placeOrderFromCart(
      userId: claims.userId,
      addressId: addressId,
      freeShippingThreshold: threshold,
      shippingFee: fee,
      notes: body['notes']?.toString(),
    );
    return jsonResponse({'order': order}, status: 201);
  });
  router.post('/api/orders', placeOrderHandler);

  final cancelOrderHandler = const Pipeline()
      .addMiddleware(requireJwtAuth(jwtService))
      .addHandler((Request req) async {
    final claims = getAuthClaims(req)!;
    final idStr = Uri.decodeComponent(req.params['id'] ?? '');
    final order = await orderRepository.cancelOrder(
      userId: claims.userId,
      orderIdOrNumber: idStr,
    );
    return jsonResponse({'order': order});
  });
  router.post('/api/orders/<id>/cancel', cancelOrderHandler);

  final adminOrdersHandler = const Pipeline()
      .addMiddleware(requireJwtAuth(jwtService))
      .addMiddleware(requireRole('admin'))
      .addHandler((Request req) async {
    final orders = await orderRepository.listAllOrders();
    return jsonResponse({'orders': orders});
  });
  router.get('/api/admin/orders', adminOrdersHandler);

  final imagesDir =
      Directory('${assetsDir.path}${Platform.pathSeparator}images');
  if (imagesDir.existsSync()) {
    final imagesHandler = createStaticHandler(
      imagesDir.path,
      serveFilesOutsidePath: false,
    );
    router.mount('/assets/images/', imagesHandler);
  }

  router.all('/<ignored|.*>', (Request req) {
    return jsonResponse(
      {'error': 'Not found', 'path': '/${req.url.path}'},
      status: 404,
    );
  });

  return (Request req) async {
    try {
      return await router.call(req);
    } on ApiException catch (e) {
      return jsonResponse({'error': e.message}, status: e.statusCode);
    } catch (_) {
      return jsonResponse({'error': 'Internal server error.'}, status: 500);
    }
  };
}
