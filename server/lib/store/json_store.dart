import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../utils/json_response.dart';

/// Temporary JSON-backed store used in Phase 1 while migrating to Shelf.
/// Replaced by MySQL repositories in Phases 2–3 without changing route contracts.
///
/// Uses serialized, atomic temp-file writes to prevent concurrent corruption.
class JsonStore {
  JsonStore({
    required this.configFile,
    required this.ordersFile,
    required String defaultConfigJson,
    required Map<String, dynamic> initialConfig,
    required List<Map<String, dynamic>> initialOrders,
  })  : _defaultConfigJson = defaultConfigJson,
        _config = initialConfig,
        _orders = initialOrders;

  final File configFile;
  final File ordersFile;
  final String _defaultConfigJson;

  Map<String, dynamic> _config;
  final List<Map<String, dynamic>> _orders;
  Future<void> _writeQueue = Future<void>.value();

  static const JsonEncoder _pretty = JsonEncoder.withIndent('  ');

  static Future<JsonStore> open({
    required Directory serverDir,
    required Directory dataDir,
  }) async {
    if (!dataDir.existsSync()) {
      dataDir.createSync(recursive: true);
    }

    final seedFile =
        File('${serverDir.path}${Platform.pathSeparator}store_config.json');
    final configFile =
        File('${dataDir.path}${Platform.pathSeparator}store_config.json');
    final ordersFile =
        File('${dataDir.path}${Platform.pathSeparator}orders.json');

    if (!configFile.existsSync() && seedFile.existsSync()) {
      await seedFile.copy(configFile.path);
    }
    if (!configFile.existsSync()) {
      throw StateError('Missing store_config.json at ${configFile.path}');
    }

    final seedRaw = seedFile.existsSync()
        ? await seedFile.readAsString()
        : await configFile.readAsString();
    final currentRaw = await configFile.readAsString();
    final initialConfig = jsonDecode(currentRaw) as Map<String, dynamic>;

    final initialOrders = <Map<String, dynamic>>[];
    if (ordersFile.existsSync()) {
      try {
        final decoded = jsonDecode(await ordersFile.readAsString());
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map<String, dynamic>) {
              initialOrders.add(item);
            }
          }
        }
      } catch (_) {
        // Ignore malformed orders file during startup and keep empty list.
      }
    }

    return JsonStore(
      configFile: configFile,
      ordersFile: ordersFile,
      defaultConfigJson: seedRaw,
      initialConfig: initialConfig,
      initialOrders: initialOrders,
    );
  }

  int get version => (_config['version'] as num?)?.toInt() ?? 1;
  String? get updatedAt => _config['updatedAt'] as String?;

  Map<String, dynamic> getConfig() => _config;

  List<Map<String, dynamic>> getProducts() {
    final raw = _config['products'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList();
    }
    return <Map<String, dynamic>>[];
  }

  List<Map<String, dynamic>> getCategories() {
    final raw = _config['categories'];
    if (raw is List) {
      return raw.whereType<Map<String, dynamic>>().toList();
    }
    return <Map<String, dynamic>>[];
  }

  List<Map<String, dynamic>> getOrders() => List.unmodifiable(_orders);

  Future<Map<String, dynamic>> replaceConfig(Map<String, dynamic> next) async {
    _validateConfig(next);
    _config = Map<String, dynamic>.from(next);
    await _saveConfig(bumpVersion: true);
    return _config;
  }

  Future<Map<String, dynamic>> patchConfig(Map<String, dynamic> patch) async {
    final candidate = deepCopyJson(_config) as Map<String, dynamic>;
    deepMerge(candidate, patch);
    _validateConfig(candidate);
    _config = candidate;
    await _saveConfig(bumpVersion: true);
    return _config;
  }

  Future<Map<String, dynamic>> resetConfig() async {
    _config = jsonDecode(_defaultConfigJson) as Map<String, dynamic>;
    await _saveConfig(bumpVersion: true);
    return _config;
  }

  Future<Map<String, dynamic>> createProduct(Map<String, dynamic> body) async {
    final products = getProducts();
    final product = Map<String, dynamic>.from(body);
    final rawId = (product['id'] as String?)?.trim() ?? '';
    product['id'] =
        rawId.isNotEmpty ? rawId : 'prod-${DateTime.now().millisecondsSinceEpoch}';
    if (product['name'] == null || product['name'].toString().trim().isEmpty) {
      throw const ApiException(400, 'Product "name" is required.');
    }
    if (product['price'] is! num || (product['price'] as num) < 0) {
      throw const ApiException(400, 'Product "price" must be a non-negative number.');
    }
    products.add(product);
    _config['products'] = products;
    await _saveConfig(bumpVersion: true);
    return product;
  }

  Future<Map<String, dynamic>> updateProduct(
    String id,
    Map<String, dynamic> body, {
    required bool partial,
  }) async {
    final products = getProducts();
    final idx = products.indexWhere((p) => p['id'] == id);
    if (idx < 0) {
      throw ApiException(404, 'Product "$id" not found.');
    }
    if (partial) {
      deepMerge(products[idx], body);
      products[idx]['id'] = id;
    } else {
      final updated = Map<String, dynamic>.from(body)..['id'] = id;
      products[idx] = updated;
    }
    _config['products'] = products;
    await _saveConfig(bumpVersion: true);
    return products[idx];
  }

  Future<String> deleteProduct(String id) async {
    final products = getProducts();
    final idx = products.indexWhere((p) => p['id'] == id);
    if (idx < 0) {
      throw ApiException(404, 'Product "$id" not found.');
    }
    final removed = products.removeAt(idx);
    _config['products'] = products;
    await _saveConfig(bumpVersion: true);
    return removed['id'] as String;
  }

  Future<Map<String, dynamic>> createCategory(Map<String, dynamic> body) async {
    final categories = getCategories();
    final category = Map<String, dynamic>.from(body);
    final rawId = (category['id'] as String?)?.trim() ?? '';
    category['id'] =
        rawId.isNotEmpty ? rawId : 'cat-${DateTime.now().millisecondsSinceEpoch}';
    if (category['name'] == null || category['name'].toString().trim().isEmpty) {
      throw const ApiException(400, 'Category "name" is required.');
    }
    categories.add(category);
    _config['categories'] = categories;
    await _saveConfig(bumpVersion: true);
    return category;
  }

  Future<Map<String, dynamic>> updateCategory(
    String id,
    Map<String, dynamic> body, {
    required bool partial,
  }) async {
    final categories = getCategories();
    final idx = categories.indexWhere((c) => c['id'] == id);
    if (idx < 0) {
      throw ApiException(404, 'Category "$id" not found.');
    }
    if (partial) {
      deepMerge(categories[idx], body);
      categories[idx]['id'] = id;
    } else {
      final updated = Map<String, dynamic>.from(body)..['id'] = id;
      categories[idx] = updated;
    }
    _config['categories'] = categories;
    await _saveConfig(bumpVersion: true);
    return categories[idx];
  }

  Future<String> deleteCategory(String id) async {
    final categories = getCategories();
    final idx = categories.indexWhere((c) => c['id'] == id);
    if (idx < 0) {
      throw ApiException(404, 'Category "$id" not found.');
    }
    final removed = categories.removeAt(idx);
    _config['categories'] = categories;
    await _saveConfig(bumpVersion: true);
    return removed['id'] as String;
  }

  Future<Map<String, dynamic>> createOrder(Map<String, dynamic> body) async {
    final items = body['items'];
    if (items is! List || items.isEmpty) {
      throw const ApiException(400, 'Order must contain a non-empty "items" list.');
    }
    final order = <String, dynamic>{
      'id': 'ORD-${1001 + _orders.length}',
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'status': 'Confirmed',
      ...body,
    };
    _orders.insert(0, order);
    await _saveOrders();
    return order;
  }

  void _validateConfig(Map<String, dynamic> cfg) {
    final brand = cfg['brand'];
    if (brand is! Map<String, dynamic>) {
      throw const ApiException(400, 'Config must include a "brand" object.');
    }
    for (final field in const ['shippingFee', 'freeShippingThreshold']) {
      if (brand.containsKey(field) && brand[field] != null) {
        final raw = brand[field];
        if (raw is! num || !raw.isFinite || raw < 0) {
          throw ApiException(
            400,
            'brand.$field must be a finite non-negative number.',
          );
        }
      }
    }
    if (cfg['theme'] is! Map<String, dynamic>) {
      throw const ApiException(400, 'Config must include a "theme" object.');
    }
    if (cfg['products'] is! List) {
      throw const ApiException(400, 'Config must include a "products" array.');
    }
    if (cfg['categories'] is! List) {
      throw const ApiException(400, 'Config must include a "categories" array.');
    }
  }

  Future<void> _saveConfig({required bool bumpVersion}) {
    if (bumpVersion) {
      _config['version'] = version + 1;
      _config['updatedAt'] = DateTime.now().toUtc().toIso8601String();
    }
    final encoded = _pretty.convert(_config);
    return _enqueueWrite(configFile, encoded);
  }

  Future<void> _saveOrders() {
    final encoded = _pretty.convert(_orders);
    return _enqueueWrite(ordersFile, encoded);
  }

  Future<void> _enqueueWrite(File target, String content) {
    final next = _writeQueue.then((_) async {
      final temp = File('${target.path}.tmp');
      await temp.writeAsString(content, flush: true);
      await temp.rename(target.path);
    });
    // Prevent a single transient write failure from poisoning subsequent writes.
    _writeQueue = next.catchError((_) {});
    return next;
  }
}
