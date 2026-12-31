import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:shelf_static/shelf_static.dart';

import '../auth/jwt_service.dart';
import '../auth/password_hasher.dart';
import '../auth/validators.dart';
import '../db/database_service.dart';
import '../db/migration_runner.dart';
import '../middleware/jwt_auth_middleware.dart';
import '../middleware/rbac_middleware.dart';
import '../repositories/activity_log_repository.dart';
import '../repositories/address_repository.dart';
import '../repositories/admin_repository.dart';
import '../repositories/analytics_repository.dart';
import '../repositories/cart_repository.dart';
import '../repositories/customer_repository.dart';
import '../repositories/dashboard_repository.dart';
import '../repositories/inventory_repository.dart';
import '../repositories/marketing_repository.dart';
import '../repositories/notifications_repository.dart';
import '../repositories/order_repository.dart';
import '../repositories/payments_returns_repository.dart';
import '../repositories/product_repository.dart';
import '../repositories/rbac_repository.dart';
import '../repositories/settings_repository.dart';
import '../repositories/user_repository.dart';
import '../repositories/wishlist_repository.dart';
import '../store/json_store.dart';
import '../utils/analytics_pdf.dart';
import '../utils/invoice_pdf.dart';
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
  required PaymentsReturnsRepository paymentsReturnsRepository,
  required AdminRepository adminRepository,
  required CustomerRepository customerRepository,
  required DashboardRepository dashboardRepository,
  required AnalyticsRepository analyticsRepository,
  required InventoryRepository inventoryRepository,
  required MarketingRepository marketingRepository,
  required NotificationsRepository notificationsRepository,
  required RbacRepository rbacRepository,
  required ActivityLogRepository activityLogRepository,
  required SettingsRepository settingsRepository,
  required MigrationRunner migrationRunner,
  required JwtService jwtService,
  required File adminHtmlFile,
  required Directory assetsDir,
  Directory? dataDir,
}) {
  final effectiveDataDir = dataDir ?? store.configFile.parent;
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
    if (parsed == null || !parsed.isFinite || parsed < 0) {
      throw ApiException(400, '"$field" must be a finite non-negative number.');
    }
    return parsed;
  }

  // Lightweight in-memory sliding-window rate limiter for auth endpoints.
  final authIpHits = <String, List<DateTime>>{};
  final authKeyHits = <String, List<DateTime>>{};

  String clientIp(Request req) {
    final connInfo = req.context['shelf.io.connection_info'];
    if (connInfo is HttpConnectionInfo) {
      return connInfo.remoteAddress.address;
    }
    return 'unknown';
  }

  void enforceAuthRateLimit(Request req, {required String email}) {
    final now = DateTime.now();
    final cutoff = now.subtract(const Duration(minutes: 1));
    final ip = clientIp(req);
    final key = '$ip|${email.toLowerCase()}';

    final ipList = (authIpHits[ip] ??= <DateTime>[])
      ..removeWhere((t) => t.isBefore(cutoff));
    if (ipList.length >= 120) {
      throw const ApiException(
        429,
        'Too many authentication requests. Please try again later.',
      );
    }

    final keyList = (authKeyHits[key] ??= <DateTime>[])
      ..removeWhere((t) => t.isBefore(cutoff));
    if (keyList.length >= 10) {
      throw const ApiException(
        429,
        'Too many attempts for this account. Please try again in a minute.',
      );
    }

    ipList.add(now);
    keyList.add(now);

    if (authKeyHits.length > 5000) {
      authKeyHits.removeWhere((_, v) => v.every((t) => t.isBefore(cutoff)));
    }
    if (authIpHits.length > 2000) {
      authIpHits.removeWhere((_, v) => v.every((t) => t.isBefore(cutoff)));
    }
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
    enforceAuthRateLimit(req, email: email);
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
    enforceAuthRateLimit(req, email: email);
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
    await userRepository.recordLastLogin(user.id);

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
      .addMiddleware(requirePermission(rbacRepository, 'customers.read'))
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
    final activeBanners = await marketingRepository.listBanners(activeOnly: true);
    baseConfig['categories'] = categories;
    baseConfig['products'] = products;
    baseConfig['banners'] = activeBanners;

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

  Future<void> writeConfigBackup(String reason) async {
    try {
      final dir = Directory('${effectiveDataDir.path}${Platform.pathSeparator}backups');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final ts = DateTime.now().toUtc().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
      final file = File('${dir.path}${Platform.pathSeparator}store_config.$ts.$reason.json');
      await file.writeAsString(const JsonEncoder.withIndent('  ').convert(store.getConfig()));
    } catch (e) {
      stderr.writeln('Config backup warning ($reason): $e');
    }
  }

  router.put('/api/config', (Request req) async {
    final claims = getAuthClaims(req);
    if (claims == null || !claims.isAdmin) {
      throw const ApiException(401, 'Administrator authentication required.');
    }
    final access = await rbacRepository.resolveUserAccess(claims.userId);
    if (!access.isSuperAdmin && access.roleSlug != 'owner') {
      throw const ApiException(403, 'Owner-only access: only Owner/Super Admin can overwrite full config.');
    }
    final body = await readJsonObject(req, maxBytes: 1024 * 1024);
    if (body['brand'] is! Map || body['theme'] is! Map) {
      throw const ApiException(400, 'Invalid config JSON: "brand" and "theme" objects are required.');
    }
    await writeConfigBackup('pre-replace');
    final updated = await store.replaceConfig(body);
    await activityLogRepository.recordSafe(
      actorUserId: claims.userId,
      actorEmail: claims.email,
      action: 'config.replace',
      entityType: 'store_config',
      summary: 'Replaced full store_config.json (backup saved)',
      metadata: {'keys': body.keys.toList()},
      ipAddress: clientIp(req),
      userAgent: req.headers['user-agent'],
    );
    return jsonResponse(updated);
  });

  router.patch('/api/config', (Request req) async {
    final claims = getAuthClaims(req);
    if (claims == null || !claims.isAdmin) {
      throw const ApiException(401, 'Administrator authentication required.');
    }
    final access = await rbacRepository.resolveUserAccess(claims.userId);
    if (!access.isSuperAdmin && access.roleSlug != 'owner') {
      throw const ApiException(403, 'Owner-only access: only Owner/Super Admin can patch store config.');
    }
    final patch = await readJsonObject(req, maxBytes: 1024 * 1024);
    await writeConfigBackup('pre-patch');
    final updated = await store.patchConfig(patch);
    await activityLogRepository.recordSafe(
      actorUserId: claims.userId,
      actorEmail: claims.email,
      action: 'config.patch',
      entityType: 'store_config',
      summary: 'Patched store_config.json (backup saved)',
      metadata: {'keys': patch.keys.toList()},
      ipAddress: clientIp(req),
      userAgent: req.headers['user-agent'],
    );
    return jsonResponse(updated);
  });

  router.post('/api/reset', (Request req) async {
    final claims = getAuthClaims(req);
    if (claims == null || !claims.isAdmin) {
      throw const ApiException(401, 'Administrator authentication required.');
    }
    final access = await rbacRepository.resolveUserAccess(claims.userId);
    if (!access.isSuperAdmin && access.roleSlug != 'owner') {
      throw const ApiException(403, 'Owner-only access: only Owner/Super Admin can reset config.');
    }
    await writeConfigBackup('pre-reset');
    final reset = await store.resetConfig();
    await activityLogRepository.recordSafe(
      actorUserId: claims.userId,
      actorEmail: claims.email,
      action: 'config.reset',
      entityType: 'store_config',
      summary: 'Reset store_config.json to defaults (backup saved)',
      ipAddress: clientIp(req),
      userAgent: req.headers['user-agent'],
    );
    return jsonResponse(reset);
  });

  Response legacyCatalogGone(String resource) => jsonResponse(
        {
          'error':
              'Legacy $resource write endpoint is deprecated. Use /api/admin/$resource instead.',
        },
        status: 410,
      );

  router.post('/api/products', (Request req) => legacyCatalogGone('products'));
  router.put(
    '/api/products/<id>',
    (Request req, String id) => legacyCatalogGone('products'),
  );
  router.patch(
    '/api/products/<id>',
    (Request req, String id) => legacyCatalogGone('products'),
  );
  router.delete(
    '/api/products/<id>',
    (Request req, String id) => legacyCatalogGone('products'),
  );

  router.post(
    '/api/categories',
    (Request req) => legacyCatalogGone('categories'),
  );
  router.put(
    '/api/categories/<id>',
    (Request req, String id) => legacyCatalogGone('categories'),
  );
  router.patch(
    '/api/categories/<id>',
    (Request req, String id) => legacyCatalogGone('categories'),
  );
  router.delete(
    '/api/categories/<id>',
    (Request req, String id) => legacyCatalogGone('categories'),
  );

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
      .addMiddleware(requirePermission(rbacRepository, 'orders.read'))
      .addHandler((Request req) async {
    final qp = req.url.queryParameters;
    final orders = await orderRepository.listAllOrders(
      search: qp['q'],
      status: qp['status'],
      startDate: qp['startDate'],
      endDate: qp['endDate'],
    );
    return jsonResponse({'orders': orders});
  });
  router.get('/api/admin/orders', adminOrdersHandler);

  // Literal routes BEFORE parameterized /api/admin/orders/<id> routes.
  router.get(
    '/api/admin/orders/export.csv',
    const Pipeline()
        .addMiddleware(requireJwtAuth(jwtService))
        .addMiddleware(requireRole('admin'))
        .addMiddleware(requirePermission(rbacRepository, 'orders.read'))
        .addHandler((Request req) async {
      final qp = req.url.queryParameters;
      final csv = await orderRepository.exportOrdersCsv(
        search: qp['q'],
        status: qp['status'],
        startDate: qp['startDate'],
        endDate: qp['endDate'],
      );
      return Response.ok(
        csv,
        headers: const {
          'content-type': 'text/csv; charset=utf-8',
          'content-disposition': 'attachment; filename="hollin-orders.csv"',
        },
      );
    }),
  );

  router.get(
    '/api/admin/shipments',
    const Pipeline()
        .addMiddleware(requireJwtAuth(jwtService))
        .addMiddleware(requireRole('admin'))
        .addMiddleware(requirePermission(rbacRepository, 'shipping.read'))
        .addHandler((Request req) async {
      final shipments = await orderRepository.listAllShipments();
      return apiSuccess({'shipments': shipments});
    }),
  );

  // ==========================================================================
  // Admin RBAC Management APIs (JWT + admin role + live permission check)
  // ==========================================================================
  Handler adminOnly(Handler inner, {String? permission}) {
    final pipeline = const Pipeline()
        .addMiddleware(requireJwtAuth(jwtService))
        .addMiddleware(requireRole('admin'));
    if (permission != null) {
      return pipeline
          .addMiddleware(requirePermission(rbacRepository, permission))
          .addHandler(inner);
    }
    return pipeline.addHandler(inner);
  }

  Future<void> logAdminAction(
    Request req, {
    required String action,
    required String entityType,
    String? entityId,
    required String summary,
    Map<String, dynamic>? metadata,
  }) {
    final claims = getAuthClaims(req);
    return activityLogRepository.recordSafe(
      actorUserId: claims?.userId,
      actorEmail: claims?.email,
      action: action,
      entityType: entityType,
      entityId: entityId,
      summary: summary,
      metadata: metadata,
      ipAddress: clientIp(req),
      userAgent: req.headers['user-agent'],
    );
  }

  int parseIntParam(String? raw, String label) {
    final parsed = int.tryParse(raw ?? '');
    if (parsed == null || parsed <= 0) {
      throw ApiException(400, 'Invalid $label.');
    }
    return parsed;
  }

  // --- Admin Foundation Endpoints (Dashboard, RBAC, Logs, System, Settings, Banners) ---
  router.get(
    '/api/admin/dashboard',
    adminOnly(
      (Request req) async {
        final qp = req.url.queryParameters;
        final range = DashboardDateRange.resolve(
          rangeKey: qp['range'],
          startDateRaw: qp['startDate'],
          endDateRaw: qp['endDate'],
        );
        final brand = store.getConfig()['brand'];
        final rawSym = (brand is Map<String, dynamic>)
            ? brand['currencySymbol']?.toString().trim()
            : null;
        final currencySymbol =
            (rawSym != null && rawSym.isNotEmpty) ? rawSym : '₹';
        final data = await dashboardRepository.buildDashboard(
          range: range,
          currencySymbol: currencySymbol,
        );
        return apiSuccess(data);
      },
      permission: 'dashboard.read',
    ),
  );

  // ==========================================================================
  // Public Authenticated Coupon Validation API (server-side discount truth)
  // ==========================================================================
  router.post(
    '/api/coupons/validate',
    const Pipeline()
        .addMiddleware(requireJwtAuth(jwtService))
        .addHandler((Request req) async {
      final claims = getAuthClaims(req)!;
      final body = await readJsonObject(req);
      // Prevent unauthorized discount stacking (reject arrays/multiple codes).
      final codes = body['codes'];
      if (codes is List && codes.length > 1) {
        throw const ApiException(
          409,
          'Coupon stacking is not permitted. Apply only one coupon per order.',
        );
      }
      final code = body['code']?.toString() ?? '';
      final (threshold, fee) = shippingRules();
      final cart = await cartRepository.getCart(
        claims.userId,
        freeShippingThreshold: threshold,
        shippingFee: fee,
      );
      final subtotal = (cart['subtotal'] as num?)?.toDouble() ?? 0.0;
      final shipFee = (cart['shippingFee'] as num?)?.toDouble() ?? 0.0;
      final cartItems = (cart['items'] is List)
          ? (cart['items'] as List).whereType<Map<String, dynamic>>().toList()
          : const <Map<String, dynamic>>[];

      List<int> parseIdList(Object? raw, String field) {
        if (raw is! List) {
          throw ApiException(400, '"$field" must be an array of integer IDs.');
        }
        final ids = <int>[];
        for (final entry in raw) {
          final parsed = int.tryParse(entry.toString());
          if (parsed == null || parsed <= 0) {
            throw ApiException(400, '"$field" must contain positive integer IDs.');
          }
          ids.add(parsed);
        }
        return ids;
      }

      List<int> productIds;
      if (body.containsKey('productIds') && body['productIds'] != null) {
        productIds = parseIdList(body['productIds'], 'productIds');
      } else {
        productIds = <int>{
          for (final item in cartItems)
            if (item['product'] is Map && item['product']['dbId'] != null)
              if ((int.tryParse(item['product']['dbId'].toString()) ?? 0) > 0)
                int.parse(item['product']['dbId'].toString()),
        }.toList();
      }

      List<int> categoryIds;
      if (body.containsKey('categoryIds') && body['categoryIds'] != null) {
        categoryIds = parseIdList(body['categoryIds'], 'categoryIds');
      } else {
        final slugs = <String>{
          for (final item in cartItems)
            if (item['product'] is Map && item['product']['categoryId'] != null)
              item['product']['categoryId'].toString().trim(),
        }..removeWhere((s) => s.isEmpty);
        if (slugs.isEmpty) {
          categoryIds = const <int>[];
        } else {
          final slugParams = <String, dynamic>{};
          final placeholders = <String>[];
          var i = 0;
          for (final s in slugs) {
            final k = 'cs$i';
            placeholders.add(':$k');
            slugParams[k] = s;
            i++;
          }
          final catRes = await database.execute(
            'SELECT id FROM categories WHERE slug IN (${placeholders.join(', ')})',
            slugParams,
          );
          categoryIds = [
            for (final row in catRes.rows)
              if ((int.tryParse(row.colByName('id')?.toString() ?? '') ?? 0) > 0)
                int.parse(row.colByName('id').toString()),
          ];
        }
      }

      final result = await marketingRepository.validateCouponForOrder(
        code: code,
        userId: claims.userId,
        subtotal: subtotal,
        shippingFee: shipFee,
        productIds: productIds,
        categoryIds: categoryIds,
      );
      return apiSuccess(result);
    }),
  );

  Future<void> bumpStoreVersion() =>
      store.patchConfig(const <String, dynamic>{});

  // --- Admin Analytics & Reporting ---
  router.get(
    '/api/admin/analytics/overview',
    adminOnly(
      (Request req) async {
        final qp = req.url.queryParameters;
        final data = await analyticsRepository.getOverview(
          rangeKey: qp['range'],
          startDate: qp['startDate'],
          endDate: qp['endDate'],
        );
        return apiSuccess(data);
      },
      permission: 'dashboard.read',
    ),
  );

  router.get(
    '/api/admin/analytics/export.csv',
    adminOnly(
      (Request req) async {
        final qp = req.url.queryParameters;
        final data = await analyticsRepository.getOverview(
          rangeKey: qp['range'],
          startDate: qp['startDate'],
          endDate: qp['endDate'],
        );
        final csv = analyticsRepository.buildCsvReport(data);
        final dr = data['dateRange'] as Map<String, dynamic>? ?? const {};
        final fileName = 'hollin-analytics-${dr['startDate'] ?? 'report'}-to-${dr['endDate'] ?? 'now'}.csv';
        return Response.ok(
          csv,
          headers: {
            'content-type': 'text/csv; charset=utf-8',
            'content-disposition': 'attachment; filename="$fileName"',
          },
        );
      },
      permission: 'dashboard.read',
    ),
  );

  router.get(
    '/api/admin/analytics/export.pdf',
    adminOnly(
      (Request req) async {
        final qp = req.url.queryParameters;
        final data = await analyticsRepository.getOverview(
          rangeKey: qp['range'],
          startDate: qp['startDate'],
          endDate: qp['endDate'],
        );
        final pdfBytes = buildAnalyticsPdf(report: data);
        final dr = data['dateRange'] as Map<String, dynamic>? ?? const {};
        final fileName = 'hollin-analytics-${dr['startDate'] ?? 'report'}-to-${dr['endDate'] ?? 'now'}.pdf';
        return Response.ok(
          pdfBytes,
          headers: {
            'content-type': 'application/pdf',
            'content-disposition': 'attachment; filename="$fileName"',
          },
        );
      },
      permission: 'dashboard.read',
    ),
  );

  // --- Admin Notifications Center ---
  router.get(
    '/api/admin/notifications',
    adminOnly(
      (Request req) async {
        final qp = req.url.queryParameters;
        final limit = int.tryParse(qp['limit'] ?? '') ?? 50;
        final unreadOnly = qp['unreadOnly'] == 'true';
        final sync = qp['sync'] == 'true';
        final data = await notificationsRepository.listNotifications(
          limit: limit,
          unreadOnly: unreadOnly,
          category: qp['category'],
          sync: sync,
        );
        return apiSuccess(data);
      },
      permission: 'dashboard.read',
    ),
  );

  router.get(
    '/api/admin/notifications/unread-count',
    adminOnly(
      (Request req) async {
        final sync = req.url.queryParameters['sync'] == 'true';
        if (sync) {
          await notificationsRepository.syncOperationalAlerts();
        }
        final count = await notificationsRepository.getUnreadCount();
        return apiSuccess({'unreadCount': count});
      },
      permission: 'dashboard.read',
    ),
  );

  router.post(
    '/api/admin/notifications/read-all',
    adminOnly(
      (Request req) async {
        final updated = await notificationsRepository.markAllRead();
        return apiSuccess({'markedRead': updated});
      },
      permission: 'dashboard.read',
    ),
  );

  router.patch(
    '/api/admin/notifications/<id>/read',
    adminOnly(
      (Request req) async {
        final id = parseIntParam(req.params['id'], 'notification ID');
        await notificationsRepository.markRead(id);
        final count = await notificationsRepository.getUnreadCount();
        return apiSuccess({'id': id, 'isRead': true, 'unreadCount': count});
      },
      permission: 'dashboard.read',
    ),
  );

  router.get(
    '/api/admin/notifications/preferences',
    adminOnly(
      (Request req) async {
        final prefs = await notificationsRepository.getPreferences();
        return apiSuccess({'preferences': prefs});
      },
      permission: 'dashboard.read',
    ),
  );

  router.put(
    '/api/admin/notifications/preferences',
    adminOnly(
      (Request req) async {
        final claims = getAuthClaims(req)!;
        final body = await readJsonObject(req);
        final prefs = await notificationsRepository.updatePreferences(
          body,
          updatedBy: claims.userId,
        );
        return apiSuccess({'preferences': prefs});
      },
      permission: 'dashboard.read',
    ),
  );

  // --- Admin Marketing: Coupons, Banners & Reviews ---
  router.get(
    '/api/admin/coupons',
    adminOnly(
      (Request req) async {
        final coupons = await marketingRepository.listCoupons();
        return apiSuccess({'coupons': coupons});
      },
      permission: 'coupons.read',
    ),
  );

  router.get(
    '/api/admin/coupons/generate-code',
    adminOnly(
      (Request req) async {
        final prefix = req.url.queryParameters['prefix'] ?? 'HOL';
        return apiSuccess({'code': marketingRepository.generateCouponCode(prefix: prefix)});
      },
      permission: 'coupons.write',
    ),
  );

  router.post(
    '/api/admin/coupons',
    adminOnly(
      (Request req) async {
        final claims = getAuthClaims(req)!;
        final body = await readJsonObject(req);
        final coupon = await marketingRepository.createCoupon(
          body: body,
          actorUserId: claims.userId,
        );
        await logAdminAction(
          req,
          action: 'coupon.create',
          entityType: 'coupon',
          entityId: coupon['id']?.toString(),
          summary: 'Created coupon ${coupon['code']}',
        );
        return apiSuccess({'coupon': coupon}, status: 201);
      },
      permission: 'coupons.write',
    ),
  );

  router.patch(
    '/api/admin/coupons/<id>',
    adminOnly(
      (Request req) async {
        final id = parseIntParam(req.params['id'], 'coupon ID');
        final body = await readJsonObject(req);
        final coupon = await marketingRepository.updateCoupon(
          couponId: id,
          body: body,
        );
        await logAdminAction(
          req,
          action: 'coupon.update',
          entityType: 'coupon',
          entityId: '$id',
          summary: 'Updated coupon ${coupon['code']}',
        );
        return apiSuccess({'coupon': coupon});
      },
      permission: 'coupons.write',
    ),
  );

  router.post(
    '/api/admin/banners/reorder',
    adminOnly(
      (Request req) async {
        final body = await readJsonObject(req);
        final rawIds = body['bannerIds'];
        if (rawIds is! List) {
          throw const ApiException(400, '"bannerIds" must be an array.');
        }
        final ids = rawIds
            .map((e) => int.tryParse(e.toString()) ?? 0)
            .where((id) => id > 0)
            .toList();
        await marketingRepository.reorderBanners(ids);
        await bumpStoreVersion();
        return apiSuccess({'reordered': ids.length});
      },
      permission: 'banners.write',
    ),
  );

  router.post(
    '/api/admin/banners',
    adminOnly(
      (Request req) async {
        final body = await readJsonObject(req);
        final banner = await marketingRepository.createBanner(body);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'banner.create',
          entityType: 'banner',
          entityId: banner['id']?.toString(),
          summary: 'Created promo banner "${banner['title']}"',
        );
        return apiSuccess({'banner': banner}, status: 201);
      },
      permission: 'banners.write',
    ),
  );

  router.delete(
    '/api/admin/banners/<id>',
    adminOnly(
      (Request req) async {
        final id = parseIntParam(req.params['id'], 'banner ID');
        await marketingRepository.deleteBanner(id);
        await bumpStoreVersion();
        return apiSuccess({'deleted': id});
      },
      permission: 'banners.write',
    ),
  );

  router.get(
    '/api/admin/reviews',
    adminOnly(
      (Request req) async {
        final qp = req.url.queryParameters;
        final rating = int.tryParse(qp['rating'] ?? '');
        final flagged = qp['flagged'] == 'true';
        final data = await marketingRepository.listReviews(
          rating: rating,
          status: qp['status'],
          flaggedOnly: flagged ? true : null,
        );
        return apiSuccess(data);
      },
      permission: 'reviews.read',
    ),
  );

  router.patch(
    '/api/admin/reviews/<id>',
    adminOnly(
      (Request req) async {
        final id = parseIntParam(req.params['id'], 'review ID');
        final body = await readJsonObject(req);
        final review = await marketingRepository.moderateReview(
          reviewId: id,
          body: body,
        );
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'review.moderate',
          entityType: 'review',
          entityId: '$id',
          summary: 'Moderated review #$id -> ${review['status']}',
        );
        return apiSuccess({'review': review});
      },
      permission: 'reviews.write',
    ),
  );

  // --- Admin Payments, Returns & Refunds ---
  router.get(
    '/api/admin/payments',
    adminOnly(
      (Request req) async {
        final qp = req.url.queryParameters;
        final data = await paymentsReturnsRepository.listPayments(
          search: qp['q'],
          method: qp['method'],
          status: qp['status'],
        );
        return apiSuccess(data);
      },
      permission: 'payments.read',
    ),
  );

  router.patch(
    '/api/admin/payments/<id>/status',
    adminOnly(
      (Request req) async {
        final id = parseIntParam(req.params['id'], 'payment ID');
        final body = await readJsonObject(req);
        final status = body['status']?.toString() ?? '';
        final res = await paymentsReturnsRepository.updatePaymentStatus(
          paymentId: id,
          status: status,
        );
        await logAdminAction(
          req,
          action: 'payment.status_update',
          entityType: 'payment',
          entityId: '$id',
          summary: 'Updated payment #$id to "$status"',
        );
        return apiSuccess(res);
      },
      permission: 'payments.write',
    ),
  );

  router.get(
    '/api/admin/returns',
    adminOnly(
      (Request req) async {
        final returns = await paymentsReturnsRepository.listReturns(
          status: req.url.queryParameters['status'],
        );
        return apiSuccess({'returns': returns});
      },
      permission: 'returns.read',
    ),
  );

  router.post(
    '/api/admin/returns',
    adminOnly(
      (Request req) async {
        final body = await readJsonObject(req);
        final orderId = int.tryParse(body['orderId']?.toString() ?? '');
        if (orderId == null || orderId <= 0) {
          throw const ApiException(400, '"orderId" is required.');
        }
        final amt = double.tryParse(body['requestedAmount']?.toString() ?? '0') ?? 0;
        final created = await paymentsReturnsRepository.createReturnRequest(
          orderId: orderId,
          orderItemId: int.tryParse(body['orderItemId']?.toString() ?? ''),
          requestType: body['requestType']?.toString() ?? 'return',
          quantity: int.tryParse(body['quantity']?.toString() ?? '1') ?? 1,
          reason: body['reason']?.toString() ?? '',
          requestedAmount: amt,
          customerNotes: body['customerNotes']?.toString(),
          evidenceUrl: body['evidenceUrl']?.toString(),
          restockItems: body['restockItems'] != false,
        );
        return apiSuccess({'returnRequest': created}, status: 201);
      },
      permission: 'returns.write',
    ),
  );

  router.patch(
    '/api/admin/returns/<id>',
    adminOnly(
      (Request req) async {
        final claims = getAuthClaims(req)!;
        final id = parseIntParam(req.params['id'], 'return ID');
        final body = await readJsonObject(req);
        final updated = await paymentsReturnsRepository.updateReturn(
          returnId: id,
          body: body,
          actorUserId: claims.userId,
        );
        await logAdminAction(
          req,
          action: 'return.update',
          entityType: 'return',
          entityId: '$id',
          summary: 'Updated return ${updated['returnNumber']} -> ${updated['status']}',
        );
        return apiSuccess({'returnRequest': updated});
      },
      permission: 'returns.write',
    ),
  );

  router.get(
    '/api/admin/refunds',
    adminOnly(
      (Request req) async {
        final refunds = await paymentsReturnsRepository.listRefunds();
        return apiSuccess({'refunds': refunds});
      },
      permission: 'returns.read',
    ),
  );

  router.post(
    '/api/admin/refunds',
    adminOnly(
      (Request req) async {
        final claims = getAuthClaims(req)!;
        final body = await readJsonObject(req);
        final orderId = int.tryParse(body['orderId']?.toString() ?? '');
        if (orderId == null || orderId <= 0) {
          throw const ApiException(400, '"orderId" is required.');
        }
        final amount = double.tryParse(body['amount']?.toString() ?? '');
        if (amount == null) {
          throw const ApiException(400, '"amount" must be a valid number.');
        }
        final refund = await paymentsReturnsRepository.createRefund(
          orderId: orderId,
          returnId: int.tryParse(body['returnId']?.toString() ?? ''),
          amount: amount,
          method: body['method']?.toString() ?? 'cod_cash',
          status: body['status']?.toString() ?? 'processed',
          reason: body['reason']?.toString() ?? '',
          providerRef: body['providerRef']?.toString(),
          actorUserId: claims.userId,
        );
        await logAdminAction(
          req,
          action: 'refund.create',
          entityType: 'refund',
          entityId: refund['id']?.toString(),
          summary: 'Issued refund ${refund['refundNumber']} (${refund['amount']}) on order #$orderId',
        );
        return apiSuccess({'refund': refund}, status: 201);
      },
      permission: 'returns.write',
    ),
  );

  router.get(
    '/api/admin/customers/export.csv',
    adminOnly(
      (Request req) async {
        final qp = req.url.queryParameters;
        final csv = await customerRepository.exportCustomersCsv(
          search: qp['q'],
          status: qp['status'],
          segment: qp['segment'],
          startDate: qp['startDate'],
          endDate: qp['endDate'],
        );
        return Response.ok(
          csv,
          headers: const {
            'content-type': 'text/csv; charset=utf-8',
            'content-disposition': 'attachment; filename="hollin-customers.csv"',
          },
        );
      },
      permission: 'customers.read',
    ),
  );

  router.get(
    '/api/admin/customers',
    adminOnly(
      (Request req) async {
        final qp = req.url.queryParameters;
        final pagination = parsePagination(qp, defaultPageSize: 15);
        final res = await customerRepository.listCustomers(
          pagination: pagination,
          search: qp['q'],
          status: qp['status'],
          segment: qp['segment'],
          startDate: qp['startDate'],
          endDate: qp['endDate'],
          sortBy: qp['sortBy'] ?? 'created_at',
          sortDir: qp['sortDir'] ?? 'desc',
        );
        return apiPaginated(
          items: res.items,
          total: res.total,
          page: pagination.page,
          pageSize: pagination.pageSize,
          extraMeta: {'summary': res.summary},
        );
      },
      permission: 'customers.read',
    ),
  );

  router.get(
    '/api/admin/customers/<id>',
    adminOnly(
      (Request req) async {
        final id = parseIntParam(req.params['id'], 'customer ID');
        final customer = await customerRepository.getCustomerDetail(id);
        return apiSuccess({'customer': customer});
      },
      permission: 'customers.read',
    ),
  );

  router.patch(
    '/api/admin/customers/<id>/status',
    adminOnly(
      (Request req) async {
        final id = parseIntParam(req.params['id'], 'customer ID');
        final body = await readJsonObject(req);
        final rawActive = body['isActive'];
        if (rawActive is! bool) {
          throw const ApiException(400, '"isActive" must be a boolean.');
        }
        final customer = await customerRepository.setCustomerActive(
          userId: id,
          isActive: rawActive,
        );
        await logAdminAction(
          req,
          action: rawActive ? 'customer.reactivate' : 'customer.suspend',
          entityType: 'user',
          entityId: '$id',
          summary:
              '${rawActive ? "Reactivated" : "Suspended"} customer #${customer['id']} (${customer['email']})',
        );
        return apiSuccess({'customer': customer});
      },
      permission: 'customers.write',
    ),
  );

  router.patch(
    '/api/admin/customers/<id>/notes',
    adminOnly(
      (Request req) async {
        final id = parseIntParam(req.params['id'], 'customer ID');
        final body = await readJsonObject(req);
        final notes = body['adminNotes']?.toString() ?? '';
        final customer = await customerRepository.updateCustomerNotes(
          userId: id,
          adminNotes: notes,
        );
        await logAdminAction(
          req,
          action: 'customer.notes_update',
          entityType: 'user',
          entityId: '$id',
          summary: 'Updated internal notes for customer #${customer['id']}',
        );
        return apiSuccess({'customer': customer});
      },
      permission: 'customers.write',
    ),
  );

  router.get(
    '/api/admin/auth/permissions',
    adminOnly((Request req) async {
      final claims = getAuthClaims(req)!;
      final access = await rbacRepository.resolveUserAccess(claims.userId);
      return apiSuccess(access.toJson());
    }),
  );

  router.get(
    '/api/admin/rbac/roles',
    adminOnly(
      (Request req) async {
        await rbacRepository.ensureStandardRoles();
        final roles = await rbacRepository.listRolesWithPermissions();
        final permissions = await rbacRepository.listAllPermissions();
        return apiSuccess({'roles': roles, 'permissions': permissions});
      },
      permission: 'roles.read',
    ),
  );

  router.post(
    '/api/admin/rbac/roles',
    adminOnly(
      (Request req) async {
        final body = await readJsonObject(req);
        final perms = (body['permissions'] is List)
            ? (body['permissions'] as List).map((e) => e.toString()).toList()
            : const <String>[];
        final role = await rbacRepository.createRole(
          slug: body['slug']?.toString() ?? '',
          name: body['name']?.toString() ?? '',
          description: body['description']?.toString(),
          permissionCodes: perms,
        );
        await logAdminAction(
          req,
          action: 'role.create',
          entityType: 'admin_role',
          entityId: role['id']?.toString(),
          summary: 'Created role "${role['name']}"',
          metadata: {'after': {'slug': role['slug'], 'permissions': perms}},
        );
        return apiSuccess({'role': role}, status: 201);
      },
      permission: 'roles.write',
    ),
  );

  router.put(
    '/api/admin/rbac/roles/<id>/permissions',
    adminOnly(
      (Request req) async {
        final roleId = parseIntParam(req.params['id'], 'role ID');
        final body = await readJsonObject(req);
        final rawPerms = body['permissions'];
        if (rawPerms is! List) {
          throw const ApiException(400, '"permissions" must be an array of permission codes.');
        }
        final perms = rawPerms.map((e) => e.toString()).toList();
        await rbacRepository.updateRolePermissions(roleId: roleId, permissionCodes: perms);
        await logAdminAction(
          req,
          action: 'role.permissions.update',
          entityType: 'admin_role',
          entityId: '$roleId',
          summary: 'Updated permissions for role #$roleId',
          metadata: {'after': {'permissions': perms}},
        );
        return apiSuccess({'roleId': roleId, 'permissions': perms});
      },
      permission: 'roles.write',
    ),
  );

  router.get(
    '/api/admin/rbac/admins',
    adminOnly(
      (Request req) async {
        final admins = await rbacRepository.listAdminUsers();
        return apiSuccess({'admins': admins});
      },
      permission: 'roles.read',
    ),
  );

  router.patch(
    '/api/admin/rbac/admins/<id>/role',
    adminOnly(
      (Request req) async {
        final targetId = parseIntParam(req.params['id'], 'admin user ID');
        final body = await readJsonObject(req);
        final roleId = int.tryParse(body['roleId']?.toString() ?? '') ?? 0;
        if (roleId <= 0) throw const ApiException(400, 'Valid "roleId" is required.');
        await rbacRepository.assignAdminRole(targetUserId: targetId, newRoleId: roleId);
        await logAdminAction(
          req,
          action: 'admin.role.assign',
          entityType: 'user',
          entityId: '$targetId',
          summary: 'Assigned admin role #$roleId to user #$targetId',
          metadata: {'after': {'adminRoleId': roleId}},
        );
        return apiSuccess({'userId': targetId, 'adminRoleId': roleId});
      },
      permission: 'roles.write',
    ),
  );

  router.get(
    '/api/admin/activity-logs',
    adminOnly(
      (Request req) async {
        final qp = req.url.queryParameters;
        final pagination = parsePagination(qp);
        final result = await activityLogRepository.listLogs(
          pagination: pagination,
          action: qp['action'],
          entityType: qp['entityType'],
        );
        return apiPaginated(
          items: result.items,
          total: result.total,
          page: pagination.page,
          pageSize: pagination.pageSize,
        );
      },
      permission: 'logs.read',
    ),
  );

  router.get(
    '/api/admin/settings',
    adminOnly(
      (Request req) async {
        final settings = await settingsRepository.getAllSettings();
        return apiSuccess({'settings': settings});
      },
      permission: 'settings.read',
    ),
  );

  router.put(
    '/api/admin/settings',
    adminOnly(
      (Request req) async {
        final claims = getAuthClaims(req)!;
        final body = await readJsonObject(req);
        final before = await settingsRepository.getAllSettings();
        final allowedKeys = <String, String>{
          'store_name': 'general',
          'store_logo_url': 'general',
          'contact_email': 'general',
          'contact_phone': 'general',
          'business_address': 'general',
          'currency': 'general',
          'tax_rate_percent': 'tax',
          'tax_inclusive': 'tax',
          'shipping_flat_fee': 'shipping',
          'free_shipping_threshold': 'shipping',
          'return_policy': 'policies',
          'privacy_policy': 'policies',
          'terms_and_conditions': 'policies',
          'maintenance_mode': 'system',
        };
        final updatedKeys = <String>[];
        for (final entry in allowedKeys.entries) {
          if (body.containsKey(entry.key)) {
            await settingsRepository.upsertSetting(
              key: entry.key,
              group: entry.value,
              value: body[entry.key],
              updatedBy: claims.userId,
            );
            updatedKeys.add(entry.key);
          }
        }
        await logAdminAction(
          req,
          action: 'settings.update',
          entityType: 'store_settings',
          summary: 'Updated store settings: ${updatedKeys.join(', ')}',
          metadata: {
            'before': {for (final k in updatedKeys) k: before[k]?['value']},
            'after': {for (final k in updatedKeys) k: body[k]},
          },
        );
        final after = await settingsRepository.getAllSettings();
        return apiSuccess({'settings': after, 'updatedKeys': updatedKeys});
      },
      permission: 'settings.write',
    ),
  );

  router.get(
    '/api/admin/config/backups',
    adminOnly(
      (Request req) async {
        final claims = getAuthClaims(req)!;
        final access = await rbacRepository.resolveUserAccess(claims.userId);
        if (!access.isSuperAdmin && access.roleSlug != 'owner') {
          throw const ApiException(403, 'Owner-only access.');
        }
        final dir = Directory('${effectiveDataDir.path}${Platform.pathSeparator}backups');
        if (!dir.existsSync()) return apiSuccess({'backups': const <Map<String, dynamic>>[]});
        final files = dir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.json'))
            .map((f) {
              final st = f.statSync();
              return {
                'name': f.uri.pathSegments.last,
                'sizeBytes': st.size,
                'modifiedAt': st.modified.toIso8601String(),
              };
            })
            .toList()
          ..sort((a, b) => (b['modifiedAt'] as String).compareTo(a['modifiedAt'] as String));
        return apiSuccess({'backups': files.take(20).toList()});
      },
      permission: 'system.read',
    ),
  );

  router.get(
    '/api/admin/banners',
    adminOnly(
      (Request req) async {
        final banners = await settingsRepository.listBanners();
        return apiSuccess({'banners': banners});
      },
      permission: 'banners.read',
    ),
  );

  router.get(
    '/api/admin/system/status',
    adminOnly(
      (Request req) async {
        final health = await database.checkHealth();
        final applied = await migrationRunner.listAppliedMigrations();
        final tableCounts = await migrationRunner.fetchTableRowCounts();
        final settingsCount = await settingsRepository.countSettings();
        return apiSuccess({
          'database': health.toJson(),
          'migrations': applied,
          'tableCount': tableCounts.length,
          'tables': tableCounts,
          'settingsCount': settingsCount,
          'storeConfigVersion': store.version,
        });
      },
      permission: 'system.read',
    ),
  );

  // --- Admin Products (literal routes registered before <id> routes) ---
  router.get(
    '/api/admin/products',
    adminOnly(
      (Request req) async {
        final products = await adminRepository.listAllProducts();
        return jsonResponse({'products': products});
      },
      permission: 'products.read',
    ),
  );

  router.get(
    '/api/admin/products/export.csv',
    adminOnly(
      (Request req) async {
        final csv = await adminRepository.exportProductsCsv();
        return Response.ok(
          csv,
          headers: const {
            'content-type': 'text/csv; charset=utf-8',
            'content-disposition': 'attachment; filename="hollin-products.csv"',
          },
        );
      },
      permission: 'products.read',
    ),
  );

  router.post(
    '/api/admin/products/import-csv',
    adminOnly(
      (Request req) async {
        final body = await readJsonObject(req, maxBytes: 2 * 1024 * 1024);
        final csv = body['csv']?.toString() ?? '';
        if (csv.trim().isEmpty) {
          throw const ApiException(400, '"csv" content is required.');
        }
        final result = await adminRepository.importProductsCsv(csv);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'product.import_csv',
          entityType: 'product',
          summary:
              'CSV import: ${result['created']} created, ${result['updated']} updated',
        );
        return apiSuccess(result);
      },
      permission: 'products.write',
    ),
  );

  router.post(
    '/api/admin/products/bulk/price',
    adminOnly(
      (Request req) async {
        final body = await readJsonObject(req);
        final rawIds = body['productIds'];
        if (rawIds is! List) {
          throw const ApiException(400, '"productIds" must be an array.');
        }
        final ids = rawIds
            .map((e) => int.tryParse(e.toString()) ?? 0)
            .where((id) => id > 0)
            .toList();
        final mode = body['mode']?.toString() ?? 'set';
        final rawVal = body['value'];
        final value = rawVal is num
            ? rawVal.toDouble()
            : double.tryParse(rawVal?.toString() ?? '');
        if (value == null) {
          throw const ApiException(400, '"value" must be a valid number.');
        }
        final updated = await adminRepository.bulkUpdatePrices(
          productIds: ids,
          mode: mode,
          value: value,
        );
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'product.bulk_price',
          entityType: 'product',
          summary: 'Bulk price ($mode: $value) on $updated product(s)',
          metadata: {'productIds': ids, 'mode': mode, 'value': value},
        );
        return apiSuccess({'updated': updated});
      },
      permission: 'products.write',
    ),
  );

  router.post(
    '/api/admin/products/bulk/status',
    adminOnly(
      (Request req) async {
        final body = await readJsonObject(req);
        final rawIds = body['productIds'];
        if (rawIds is! List) {
          throw const ApiException(400, '"productIds" must be an array.');
        }
        final ids = rawIds
            .map((e) => int.tryParse(e.toString()) ?? 0)
            .where((id) => id > 0)
            .toList();
        final status = body['status']?.toString() ?? '';
        final updated = await adminRepository.bulkUpdateStatus(
          productIds: ids,
          status: status,
        );
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'product.bulk_status',
          entityType: 'product',
          summary: 'Bulk status "$status" on $updated product(s)',
          metadata: {'productIds': ids, 'status': status},
        );
        return apiSuccess({'updated': updated});
      },
      permission: 'products.write',
    ),
  );

  router.post(
    '/api/admin/products',
    adminOnly(
      (Request req) async {
        final body = await readJsonObject(req);
        final product = await adminRepository.createProduct(body);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'product.create',
          entityType: 'product',
          entityId: product['dbId']?.toString() ?? product['id']?.toString(),
          summary: 'Created product "${product['name']}"',
        );
        return jsonResponse({'product': product}, status: 201);
      },
      permission: 'products.write',
    ),
  );

  router.post(
    '/api/admin/products/<id>/duplicate',
    adminOnly(
      (Request req) async {
        final id = Uri.decodeComponent(req.params['id'] ?? '');
        final product = await adminRepository.duplicateProduct(id);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'product.duplicate',
          entityType: 'product',
          entityId: product['dbId']?.toString(),
          summary: 'Duplicated product #$id -> "${product['name']}"',
        );
        return jsonResponse({'product': product}, status: 201);
      },
      permission: 'products.write',
    ),
  );

  router.post(
    '/api/admin/products/<id>/archive',
    adminOnly(
      (Request req) async {
        final id = Uri.decodeComponent(req.params['id'] ?? '');
        final product = await adminRepository.setProductArchived(id, true);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'product.archive',
          entityType: 'product',
          entityId: product['dbId']?.toString() ?? id,
          summary: 'Archived product "${product['name']}"',
        );
        return jsonResponse({'product': product});
      },
      permission: 'products.write',
    ),
  );

  router.post(
    '/api/admin/products/<id>/restore',
    adminOnly(
      (Request req) async {
        final id = Uri.decodeComponent(req.params['id'] ?? '');
        final product = await adminRepository.setProductArchived(id, false);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'product.restore',
          entityType: 'product',
          entityId: product['dbId']?.toString() ?? id,
          summary: 'Restored product "${product['name']}"',
        );
        return jsonResponse({'product': product});
      },
      permission: 'products.write',
    ),
  );

  router.post(
    '/api/admin/products/<id>/images/reorder',
    adminOnly(
      (Request req) async {
        final id = Uri.decodeComponent(req.params['id'] ?? '');
        final body = await readJsonObject(req);
        final rawIds = body['imageIds'];
        if (rawIds is! List) {
          throw const ApiException(400, '"imageIds" must be an array.');
        }
        final ordered = rawIds
            .map((e) => int.tryParse(e.toString()) ?? 0)
            .where((x) => x > 0)
            .toList();
        final images = await adminRepository.reorderProductImages(id, ordered);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'image.reorder',
          entityType: 'product',
          entityId: id,
          summary: 'Reordered ${images.length} images for product #$id',
        );
        return jsonResponse({'images': images});
      },
      permission: 'products.write',
    ),
  );

  final adminUpdateProductHandler = adminOnly(
    (Request req) async {
      final id = Uri.decodeComponent(req.params['id'] ?? '');
      final body = await readJsonObject(req);
      final product = await adminRepository.updateProduct(id, body);
      await bumpStoreVersion();
      await logAdminAction(
        req,
        action: 'product.update',
        entityType: 'product',
        entityId: product['dbId']?.toString() ?? id,
        summary: 'Updated product "${product['name']}"',
      );
      return jsonResponse({'product': product});
    },
    permission: 'products.write',
  );
  router.put('/api/admin/products/<id>', adminUpdateProductHandler);
  router.patch('/api/admin/products/<id>', adminUpdateProductHandler);

  router.post(
    '/api/admin/products/<id>/deactivate',
    adminOnly(
      (Request req) async {
        final id = Uri.decodeComponent(req.params['id'] ?? '');
        final product = await adminRepository.setProductActive(id, false);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'product.deactivate',
          entityType: 'product',
          entityId: product['dbId']?.toString() ?? id,
          summary: 'Deactivated product "${product['name']}"',
        );
        return jsonResponse({'product': product});
      },
      permission: 'products.write',
    ),
  );

  router.post(
    '/api/admin/products/<id>/activate',
    adminOnly(
      (Request req) async {
        final id = Uri.decodeComponent(req.params['id'] ?? '');
        final product = await adminRepository.setProductActive(id, true);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'product.activate',
          entityType: 'product',
          entityId: product['dbId']?.toString() ?? id,
          summary: 'Activated product "${product['name']}"',
        );
        return jsonResponse({'product': product});
      },
      permission: 'products.write',
    ),
  );

  // --- Admin Categories (literal routes before <id>) ---
  router.get(
    '/api/admin/categories',
    adminOnly(
      (Request req) async {
        final categories = await adminRepository.listAllCategories();
        return jsonResponse({'categories': categories});
      },
      permission: 'categories.read',
    ),
  );

  router.post(
    '/api/admin/categories/reorder',
    adminOnly(
      (Request req) async {
        final body = await readJsonObject(req);
        final rawIds = body['categoryIds'];
        if (rawIds is! List) {
          throw const ApiException(400, '"categoryIds" must be an array.');
        }
        final ids = rawIds
            .map((e) => int.tryParse(e.toString()) ?? 0)
            .where((id) => id > 0)
            .toList();
        final categories = await adminRepository.reorderCategories(ids);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'category.reorder',
          entityType: 'category',
          summary: 'Reordered ${ids.length} categories',
        );
        return jsonResponse({'categories': categories});
      },
      permission: 'categories.write',
    ),
  );

  router.post(
    '/api/admin/categories/upload-image',
    adminOnly(
      (Request req) async {
        final body = await readJsonObject(req, maxBytes: 3 * 1024 * 1024);
        final dataUrl = body['dataUrl']?.toString().trim() ?? '';
        final match = RegExp(
          r'^data:image/(png|jpeg|jpg|webp);base64,([A-Za-z0-9+/=\s]+)$',
          caseSensitive: false,
        ).firstMatch(dataUrl);
        if (match == null) {
          throw const ApiException(
            400,
            'Image must be a base64 PNG, JPEG, or WEBP data URL.',
          );
        }
        final extRaw = match.group(1)!.toLowerCase();
        final ext = extRaw == 'jpeg' ? 'jpg' : extRaw;
        final b64 = match.group(2)!.replaceAll(RegExp(r'\s+'), '');
        final bytes = base64Decode(b64);
        if (bytes.isEmpty || bytes.length > 2 * 1024 * 1024) {
          throw const ApiException(400, 'Image file must be 2 MB or smaller.');
        }
        // Basic magic-byte validation matching extension.
        final isPng = bytes.length >= 4 &&
            bytes[0] == 0x89 &&
            bytes[1] == 0x50 &&
            bytes[2] == 0x4E &&
            bytes[3] == 0x47;
        final isJpg = bytes.length >= 3 &&
            bytes[0] == 0xFF &&
            bytes[1] == 0xD8 &&
            bytes[2] == 0xFF;
        final isWebp = bytes.length >= 12 &&
            bytes[0] == 0x52 &&
            bytes[1] == 0x49 &&
            bytes[2] == 0x46 &&
            bytes[3] == 0x46 &&
            bytes[8] == 0x57 &&
            bytes[9] == 0x45 &&
            bytes[10] == 0x42 &&
            bytes[11] == 0x50;
        if ((ext == 'png' && !isPng) ||
            (ext == 'jpg' && !isJpg) ||
            (ext == 'webp' && !isWebp)) {
          throw const ApiException(
            400,
            'Uploaded file content does not match declared image type.',
          );
        }
        final uploadsDir = Directory(
          '${assetsDir.path}${Platform.pathSeparator}images${Platform.pathSeparator}uploads',
        );
        if (!uploadsDir.existsSync()) {
          uploadsDir.createSync(recursive: true);
        }
        final filename = 'cat_${DateTime.now().millisecondsSinceEpoch}.$ext';
        final outFile = File(
          '${uploadsDir.path}${Platform.pathSeparator}$filename',
        );
        await outFile.writeAsBytes(bytes, flush: true);
        return apiSuccess({'imageUrl': '/assets/images/uploads/$filename'}, status: 201);
      },
      permission: 'categories.write',
    ),
  );

  router.post(
    '/api/admin/categories',
    adminOnly(
      (Request req) async {
        final body = await readJsonObject(req);
        final category = await adminRepository.createCategory(body);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'category.create',
          entityType: 'category',
          entityId: category['dbId']?.toString() ?? category['id']?.toString(),
          summary: 'Created category "${category['name']}"',
        );
        return jsonResponse({'category': category}, status: 201);
      },
      permission: 'categories.write',
    ),
  );

  final adminUpdateCategoryHandler = adminOnly(
    (Request req) async {
      final id = Uri.decodeComponent(req.params['id'] ?? '');
      final body = await readJsonObject(req);
      final category = await adminRepository.updateCategory(id, body);
      await bumpStoreVersion();
      await logAdminAction(
        req,
        action: 'category.update',
        entityType: 'category',
        entityId: category['dbId']?.toString() ?? id,
        summary: 'Updated category "${category['name']}"',
      );
      return jsonResponse({'category': category});
    },
    permission: 'categories.write',
  );
  router.put('/api/admin/categories/<id>', adminUpdateCategoryHandler);
  router.patch('/api/admin/categories/<id>', adminUpdateCategoryHandler);

  router.post(
    '/api/admin/categories/<id>/deactivate',
    adminOnly(
      (Request req) async {
        final id = Uri.decodeComponent(req.params['id'] ?? '');
        final category = await adminRepository.setCategoryActive(id, false);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'category.deactivate',
          entityType: 'category',
          entityId: category['dbId']?.toString() ?? id,
          summary: 'Deactivated category "${category['name']}"',
        );
        return jsonResponse({'category': category});
      },
      permission: 'categories.write',
    ),
  );

  router.post(
    '/api/admin/categories/<id>/activate',
    adminOnly(
      (Request req) async {
        final id = Uri.decodeComponent(req.params['id'] ?? '');
        final category = await adminRepository.setCategoryActive(id, true);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'category.activate',
          entityType: 'category',
          entityId: category['dbId']?.toString() ?? id,
          summary: 'Activated category "${category['name']}"',
        );
        return jsonResponse({'category': category});
      },
      permission: 'categories.write',
    ),
  );

  router.post(
    '/api/admin/categories/<id>/archive',
    adminOnly(
      (Request req) async {
        final id = Uri.decodeComponent(req.params['id'] ?? '');
        final category = await adminRepository.setCategoryArchived(id, true);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'category.archive',
          entityType: 'category',
          entityId: category['dbId']?.toString() ?? id,
          summary: 'Archived category "${category['name']}"',
        );
        return jsonResponse({'category': category});
      },
      permission: 'categories.write',
    ),
  );

  router.post(
    '/api/admin/categories/<id>/restore',
    adminOnly(
      (Request req) async {
        final id = Uri.decodeComponent(req.params['id'] ?? '');
        final category = await adminRepository.setCategoryArchived(id, false);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'category.restore',
          entityType: 'category',
          entityId: category['dbId']?.toString() ?? id,
          summary: 'Restored category "${category['name']}"',
        );
        return jsonResponse({'category': category});
      },
      permission: 'categories.write',
    ),
  );

  router.delete(
    '/api/admin/categories/<id>',
    adminOnly(
      (Request req) async {
        final id = Uri.decodeComponent(req.params['id'] ?? '');
        await adminRepository.deleteCategory(id);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'category.delete',
          entityType: 'category',
          entityId: id,
          summary: 'Deleted empty category #$id',
        );
        return apiSuccess({'deleted': id});
      },
      permission: 'categories.write',
    ),
  );

  // --- Admin Inventory Management (transactional stock + ledger) ---
  router.get(
    '/api/admin/inventory',
    adminOnly(
      (Request req) async {
        final qp = req.url.queryParameters;
        final data = await inventoryRepository.listInventory(
          search: qp['q'],
          status: qp['status'],
        );
        return apiSuccess(data);
      },
      permission: 'inventory.read',
    ),
  );

  router.get(
    '/api/admin/inventory/export.csv',
    adminOnly(
      (Request req) async {
        final csv = await inventoryRepository.exportInventoryCsv();
        return Response.ok(
          csv,
          headers: const {
            'content-type': 'text/csv; charset=utf-8',
            'content-disposition': 'attachment; filename="hollin-inventory.csv"',
          },
        );
      },
      permission: 'inventory.read',
    ),
  );

  router.get(
    '/api/admin/inventory/transactions',
    adminOnly(
      (Request req) async {
        final qp = req.url.queryParameters;
        final pagination = parsePagination(qp, defaultPageSize: 30);
        final variantId = int.tryParse(qp['variantId'] ?? '');
        final result = await inventoryRepository.listTransactions(
          pagination: pagination,
          variantId: variantId,
          changeType: qp['changeType'],
        );
        return apiPaginated(
          items: result.items,
          total: result.total,
          page: pagination.page,
          pageSize: pagination.pageSize,
        );
      },
      permission: 'inventory.read',
    ),
  );

  router.post(
    '/api/admin/inventory/bulk',
    adminOnly(
      (Request req) async {
        final claims = getAuthClaims(req)!;
        final body = await readJsonObject(req);
        final rawIds = body['variantIds'];
        if (rawIds is! List) {
          throw const ApiException(400, '"variantIds" must be an array.');
        }
        final ids = rawIds
            .map((e) => int.tryParse(e.toString()) ?? 0)
            .where((id) => id > 0)
            .toList();
        final mode = body['mode']?.toString() ?? 'add';
        final qty = int.tryParse(body['quantity']?.toString() ?? '');
        if (qty == null) {
          throw const ApiException(400, '"quantity" must be an integer.');
        }
        final reason = body['reason']?.toString() ?? '';
        final result = await inventoryRepository.bulkAdjustStock(
          variantIds: ids,
          mode: mode,
          quantity: qty,
          actorUserId: claims.userId,
          reason: reason,
        );
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'inventory.bulk_adjust',
          entityType: 'inventory',
          summary: 'Bulk stock ($mode $qty) on ${result['updated']} variant(s)',
        );
        return apiSuccess(result);
      },
      permission: 'inventory.write',
    ),
  );

  router.post(
    '/api/admin/inventory/<variantId>/adjust',
    adminOnly(
      (Request req) async {
        final claims = getAuthClaims(req)!;
        final variantId = parseIntParam(req.params['variantId'], 'variant ID');
        final body = await readJsonObject(req);
        final mode = body['mode']?.toString() ?? 'add';
        final qty = int.tryParse(body['quantity']?.toString() ?? '');
        if (qty == null) {
          throw const ApiException(400, '"quantity" must be an integer.');
        }
        final reason = body['reason']?.toString() ?? '';
        final result = await inventoryRepository.adjustStock(
          variantId: variantId,
          mode: mode,
          quantity: qty,
          actorUserId: claims.userId,
          reason: reason,
          referenceCode: body['referenceCode']?.toString(),
          changeTypeOverride: body['changeType']?.toString(),
        );
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'inventory.adjust',
          entityType: 'product_variant',
          entityId: '$variantId',
          summary: 'Stock $mode $qty on ${result['sku']} (${result['qtyBefore']} -> ${result['qtyAfter']})',
        );
        return apiSuccess(result);
      },
      permission: 'inventory.write',
    ),
  );

  router.patch(
    '/api/admin/inventory/<variantId>/threshold',
    adminOnly(
      (Request req) async {
        final variantId = parseIntParam(req.params['variantId'], 'variant ID');
        final body = await readJsonObject(req);
        final threshold = int.tryParse(body['threshold']?.toString() ?? '');
        if (threshold == null) {
          throw const ApiException(400, '"threshold" must be an integer.');
        }
        final result = await inventoryRepository.updateThreshold(
          variantId: variantId,
          threshold: threshold,
        );
        return apiSuccess(result);
      },
      permission: 'inventory.write',
    ),
  );

  // --- Admin Product Images ---
  router.post(
    '/api/admin/products/<id>/images',
    adminOnly(
      (Request req) async {
        final id = Uri.decodeComponent(req.params['id'] ?? '');
        final body = await readJsonObject(req);
        final result = await adminRepository.addProductImage(id, body);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'image.create',
          entityType: 'product_image',
          entityId: (result['image'] as Map?)?['id']?.toString(),
          summary: 'Added image to product #$id',
        );
        return jsonResponse(result, status: 201);
      },
      permission: 'products.write',
    ),
  );

  router.patch(
    '/api/admin/images/<imageId>',
    adminOnly(
      (Request req) async {
        final imageId = parseIntParam(req.params['imageId'], 'image ID');
        final body = await readJsonObject(req);
        final result = await adminRepository.updateProductImage(imageId, body);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'image.update',
          entityType: 'product_image',
          entityId: '$imageId',
          summary: 'Updated product image #$imageId',
        );
        return jsonResponse(result);
      },
      permission: 'products.write',
    ),
  );

  router.delete(
    '/api/admin/images/<imageId>',
    adminOnly(
      (Request req) async {
        final imageId = parseIntParam(req.params['imageId'], 'image ID');
        await adminRepository.deleteProductImage(imageId);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'image.delete',
          entityType: 'product_image',
          entityId: '$imageId',
          summary: 'Deleted product image #$imageId',
        );
        return jsonResponse({'deleted': imageId});
      },
      permission: 'products.write',
    ),
  );

  // --- Admin Product Variants ---
  router.post(
    '/api/admin/products/<id>/variants',
    adminOnly(
      (Request req) async {
        final id = Uri.decodeComponent(req.params['id'] ?? '');
        final body = await readJsonObject(req);
        final variant = await adminRepository.createVariant(id, body);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'variant.create',
          entityType: 'product_variant',
          entityId: variant['id']?.toString(),
          summary: 'Created variant ${variant['sku']} for product #$id',
        );
        return jsonResponse({'variant': variant}, status: 201);
      },
      permission: 'products.write',
    ),
  );

  router.patch(
    '/api/admin/variants/<variantId>',
    adminOnly(
      (Request req) async {
        final variantId = parseIntParam(req.params['variantId'], 'variant ID');
        final body = await readJsonObject(req);
        final variant = await adminRepository.updateVariant(variantId, body);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'variant.update',
          entityType: 'product_variant',
          entityId: '$variantId',
          summary: 'Updated variant ${variant['sku'] ?? '#$variantId'}',
        );
        return jsonResponse({'variant': variant});
      },
      permission: 'products.write',
    ),
  );

  router.delete(
    '/api/admin/variants/<variantId>',
    adminOnly(
      (Request req) async {
        final variantId = parseIntParam(req.params['variantId'], 'variant ID');
        await adminRepository.deleteVariant(variantId);
        await bumpStoreVersion();
        await logAdminAction(
          req,
          action: 'variant.delete',
          entityType: 'product_variant',
          entityId: '$variantId',
          summary: 'Deleted variant #$variantId',
        );
        return jsonResponse({'deleted': variantId});
      },
      permission: 'products.write',
    ),
  );

  // --- Admin Order Status Management ---
  final adminUpdateOrderStatusHandler = adminOnly(
    (Request req) async {
      final id = Uri.decodeComponent(req.params['id'] ?? '');
      final body = await readJsonObject(req);
      final nextStatus = body['status']?.toString().trim() ?? '';
      if (nextStatus.isEmpty) {
        throw const ApiException(400, '"status" is required.');
      }
      final order = await orderRepository.updateOrderStatus(
        orderIdOrNumber: id,
        nextStatus: nextStatus,
        actorUserId: getAuthClaims(req)?.userId,
      );
      await logAdminAction(
        req,
        action: 'order.status_update',
        entityType: 'order',
        entityId: order['id']?.toString() ?? id,
        summary: 'Updated order ${order['orderNumber'] ?? id} to "$nextStatus"',
        metadata: {'status': nextStatus},
      );
      return jsonResponse({'order': order});
    },
    permission: 'orders.write',
  );
  router.patch(
    '/api/admin/orders/<id>/status',
    adminUpdateOrderStatusHandler,
  );
  router.put(
    '/api/admin/orders/<id>/status',
    adminUpdateOrderStatusHandler,
  );

  router.get(
    '/api/admin/orders/<id>/invoice.pdf',
    adminOnly(
      (Request req) async {
        final id = Uri.decodeComponent(req.params['id'] ?? '');
        final order = await orderRepository.getOrderForAdmin(id);
        if (order == null) {
          throw const ApiException(404, 'Order not found.');
        }
        final brand = store.getConfig()['brand'];
        final brandName = (brand is Map<String, dynamic> &&
                (brand['name']?.toString().trim().isNotEmpty ?? false))
            ? brand['name'].toString().trim()
            : 'Hollin';
        final currency = (brand is Map<String, dynamic> &&
                (brand['currencySymbol']?.toString().trim().isNotEmpty ?? false))
            ? brand['currencySymbol'].toString().trim()
            : 'INR ';
        final pdfBytes = buildInvoicePdf(
          order: order,
          brandName: brandName,
          currencyLabel: currency,
        );
        final num = order['orderNumber'] ?? 'order-$id';
        return Response.ok(
          pdfBytes,
          headers: {
            'content-type': 'application/pdf',
            'content-disposition': 'attachment; filename="$num-invoice.pdf"',
          },
        );
      },
      permission: 'orders.read',
    ),
  );

  router.patch(
    '/api/admin/orders/<id>/notes',
    adminOnly(
      (Request req) async {
        final id = Uri.decodeComponent(req.params['id'] ?? '');
        final body = await readJsonObject(req);
        final notes = body['adminNotes']?.toString() ?? '';
        final order = await orderRepository.updateAdminNotes(
          orderIdOrNumber: id,
          adminNotes: notes,
        );
        await logAdminAction(
          req,
          action: 'order.notes_update',
          entityType: 'order',
          entityId: order['id']?.toString() ?? id,
          summary: 'Updated internal notes on ${order['orderNumber'] ?? id}',
        );
        return jsonResponse({'order': order});
      },
      permission: 'orders.write',
    ),
  );

  router.post(
    '/api/admin/orders/<id>/shipment',
    adminOnly(
      (Request req) async {
        final claims = getAuthClaims(req)!;
        final id = Uri.decodeComponent(req.params['id'] ?? '');
        final body = await readJsonObject(req);
        final order = await orderRepository.recordShipment(
          orderIdOrNumber: id,
          body: body,
          actorUserId: claims.userId,
        );
        await logAdminAction(
          req,
          action: 'shipping.record',
          entityType: 'order',
          entityId: order['id']?.toString() ?? id,
          summary:
              'Recorded shipment on ${order['orderNumber'] ?? id}: ${body['carrier']} (${body['trackingNumber']})',
        );
        return jsonResponse({'order': order});
      },
      permission: 'shipping.write',
    ),
  );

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
      return apiError(
        e.statusCode,
        e.message,
        code: e.code,
        details: e.details,
      );
    } catch (e, st) {
      stderr.writeln('Unhandled error on ${req.method} /${req.url.path}: $e\n$st');
      return apiError(
        500,
        'Internal server error.',
        code: 'INTERNAL_ERROR',
      );
    }
  };
}
