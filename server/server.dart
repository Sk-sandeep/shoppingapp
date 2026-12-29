import 'dart:convert';
import 'dart:io';

/// Lightweight pure-Dart backend server for Hollin.
///
/// Serves:
///   - Admin dashboard UI:  GET /  or  GET /admin
///   - Full storefront API: GET/PUT/PATCH /api/config
///   - Sync version check:  GET /api/version
///   - Products CRUD:       GET/POST /api/products, PUT/DELETE /api/products/:id
///   - Categories CRUD:     GET/POST /api/categories, PUT/DELETE /api/categories/:id
///   - Orders API:          GET/POST /api/orders
///   - Reset to defaults:   POST /api/reset
///   - Static assets:       GET /assets/images/*
///
/// Run: dart run server/server.dart
Future<void> main(List<String> args) async {
  final port = int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080;
  final serverDir = File.fromUri(Platform.script).parent;
  final projectRoot = serverDir.parent;

  final configFile = File('${serverDir.path}${Platform.pathSeparator}store_config.json');
  final ordersFile = File('${serverDir.path}${Platform.pathSeparator}orders.json');
  final adminFile = File('${serverDir.path}${Platform.pathSeparator}admin.html');

  if (!configFile.existsSync()) {
    stderr.writeln('Missing ${configFile.path}.');
    exit(1);
  }

  // Keep an immutable snapshot of initial config for /api/reset.
  final defaultConfigJson = configFile.readAsStringSync();
  Map<String, dynamic> config =
      jsonDecode(defaultConfigJson) as Map<String, dynamic>;

  List<Map<String, dynamic>> orders = [];
  if (ordersFile.existsSync()) {
    try {
      final decoded = jsonDecode(ordersFile.readAsStringSync()) as List<dynamic>;
      orders = decoded.cast<Map<String, dynamic>>();
    } catch (_) {
      orders = [];
    }
  }

  Future<void> saveConfig({bool bumpVersion = true}) async {
    if (bumpVersion) {
      final current = (config['version'] as num?)?.toInt() ?? 1;
      config['version'] = current + 1;
      config['updatedAt'] = DateTime.now().toUtc().toIso8601String();
    }
    const encoder = JsonEncoder.withIndent('  ');
    await configFile.writeAsString(encoder.convert(config));
  }

  Future<void> saveOrders() async {
    const encoder = JsonEncoder.withIndent('  ');
    await ordersFile.writeAsString(encoder.convert(orders));
  }

  final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
  stdout.writeln('');
  stdout.writeln('Hollin Backend Server running:');
  stdout.writeln('  Admin Panel : http://localhost:$port/admin');
  stdout.writeln('  Config API  : http://localhost:$port/api/config');
  stdout.writeln('  Orders API  : http://localhost:$port/api/orders');
  stdout.writeln('  (Android Emulator uses http://10.0.2.2:$port)');
  stdout.writeln('');

  await for (final req in server) {
    _addCors(req.response);

    if (req.method == 'OPTIONS') {
      req.response.statusCode = HttpStatus.noContent;
      await req.response.close();
      continue;
    }

    final path = req.uri.path;

    try {
      // Admin dashboard HTML.
      if ((path == '/' || path == '/admin' || path == '/admin/') &&
          req.method == 'GET') {
        req.response.headers.contentType = ContentType.html;
        req.response.write(await adminFile.readAsString());
        await req.response.close();
        continue;
      }

      // Serve local project images so the admin panel can preview them too.
      if (path.startsWith('/assets/images/') && req.method == 'GET') {
        final safeName = path.replaceFirst('/assets/images/', '');
        if (safeName.contains('..') || safeName.contains('/') || safeName.contains('\\')) {
          _sendJson(req.response, {'error': 'Invalid path'}, status: HttpStatus.badRequest);
          continue;
        }
        final imgFile = File(
          '${projectRoot.path}${Platform.pathSeparator}assets${Platform.pathSeparator}images${Platform.pathSeparator}$safeName',
        );
        if (!imgFile.existsSync()) {
          _sendJson(req.response, {'error': 'Image not found'}, status: HttpStatus.notFound);
          continue;
        }
        final ext = safeName.toLowerCase();
        req.response.headers.contentType = ext.endsWith('.png')
            ? ContentType('image', 'png')
            : ext.endsWith('.webp')
                ? ContentType('image', 'webp')
                : ContentType('image', 'jpeg');
        await req.response.addStream(imgFile.openRead());
        await req.response.close();
        continue;
      }

      // Lightweight version endpoint for live polling.
      if (path == '/api/version' && req.method == 'GET') {
        _sendJson(req.response, {
          'version': (config['version'] as num?)?.toInt() ?? 1,
          'updatedAt': config['updatedAt'],
        });
        continue;
      }

      // Health check.
      if (path == '/api/health' && req.method == 'GET') {
        _sendJson(req.response, {'ok': true, 'version': config['version']});
        continue;
      }

      // Full config GET / PUT / PATCH.
      if (path == '/api/config') {
        if (req.method == 'GET') {
          _sendJson(req.response, config);
          continue;
        }
        final body = await _readJsonBody(req);
        if (req.method == 'PUT') {
          config = body;
          await saveConfig(bumpVersion: true);
          _sendJson(req.response, config);
          continue;
        }
        if (req.method == 'PATCH') {
          _deepMerge(config, body);
          await saveConfig(bumpVersion: true);
          _sendJson(req.response, config);
          continue;
        }
      }

      // Reset to initial studio config.
      if (path == '/api/reset' && req.method == 'POST') {
        config = jsonDecode(defaultConfigJson) as Map<String, dynamic>;
        await saveConfig(bumpVersion: true);
        _sendJson(req.response, config);
        continue;
      }

      // Products CRUD.
      if (path == '/api/products') {
        final products = (config['products'] as List<dynamic>).cast<Map<String, dynamic>>();
        if (req.method == 'GET') {
          _sendJson(req.response, products);
          continue;
        }
        if (req.method == 'POST') {
          final body = await _readJsonBody(req);
          body['id'] = (body['id'] as String?)?.trim().isNotEmpty == true
              ? body['id']
              : 'prod-${DateTime.now().millisecondsSinceEpoch}';
          products.add(body);
          config['products'] = products;
          await saveConfig(bumpVersion: true);
          _sendJson(req.response, body, status: HttpStatus.created);
          continue;
        }
      }

      if (path.startsWith('/api/products/')) {
        final id = Uri.decodeComponent(path.replaceFirst('/api/products/', ''));
        final products = (config['products'] as List<dynamic>).cast<Map<String, dynamic>>();
        final idx = products.indexWhere((p) => p['id'] == id);
        if (req.method == 'PUT' || req.method == 'PATCH') {
          if (idx < 0) {
            _sendJson(req.response, {'error': 'Product not found'}, status: HttpStatus.notFound);
            continue;
          }
          final body = await _readJsonBody(req);
          if (req.method == 'PUT') {
            body['id'] = id;
            products[idx] = body;
          } else {
            _deepMerge(products[idx], body);
          }
          config['products'] = products;
          await saveConfig(bumpVersion: true);
          _sendJson(req.response, products[idx]);
          continue;
        }
        if (req.method == 'DELETE') {
          if (idx < 0) {
            _sendJson(req.response, {'error': 'Product not found'}, status: HttpStatus.notFound);
            continue;
          }
          final removed = products.removeAt(idx);
          config['products'] = products;
          await saveConfig(bumpVersion: true);
          _sendJson(req.response, {'deleted': removed['id']});
          continue;
        }
      }

      // Categories CRUD.
      if (path == '/api/categories') {
        final categories = (config['categories'] as List<dynamic>).cast<Map<String, dynamic>>();
        if (req.method == 'GET') {
          _sendJson(req.response, categories);
          continue;
        }
        if (req.method == 'POST') {
          final body = await _readJsonBody(req);
          body['id'] = (body['id'] as String?)?.trim().isNotEmpty == true
              ? body['id']
              : 'cat-${DateTime.now().millisecondsSinceEpoch}';
          categories.add(body);
          config['categories'] = categories;
          await saveConfig(bumpVersion: true);
          _sendJson(req.response, body, status: HttpStatus.created);
          continue;
        }
      }

      if (path.startsWith('/api/categories/')) {
        final id = Uri.decodeComponent(path.replaceFirst('/api/categories/', ''));
        final categories = (config['categories'] as List<dynamic>).cast<Map<String, dynamic>>();
        final idx = categories.indexWhere((c) => c['id'] == id);
        if (req.method == 'PUT' || req.method == 'PATCH') {
          if (idx < 0) {
            _sendJson(req.response, {'error': 'Category not found'}, status: HttpStatus.notFound);
            continue;
          }
          final body = await _readJsonBody(req);
          if (req.method == 'PUT') {
            body['id'] = id;
            categories[idx] = body;
          } else {
            _deepMerge(categories[idx], body);
          }
          config['categories'] = categories;
          await saveConfig(bumpVersion: true);
          _sendJson(req.response, categories[idx]);
          continue;
        }
        if (req.method == 'DELETE') {
          if (idx < 0) {
            _sendJson(req.response, {'error': 'Category not found'}, status: HttpStatus.notFound);
            continue;
          }
          final removed = categories.removeAt(idx);
          config['categories'] = categories;
          await saveConfig(bumpVersion: true);
          _sendJson(req.response, {'deleted': removed['id']});
          continue;
        }
      }

      // Orders API.
      if (path == '/api/orders') {
        if (req.method == 'GET') {
          _sendJson(req.response, orders);
          continue;
        }
        if (req.method == 'POST') {
          final body = await _readJsonBody(req);
          final order = <String, dynamic>{
            'id': 'ORD-${1001 + orders.length}',
            'createdAt': DateTime.now().toUtc().toIso8601String(),
            'status': 'Confirmed',
            ...body,
          };
          orders.insert(0, order);
          await saveOrders();
          _sendJson(req.response, order, status: HttpStatus.created);
          continue;
        }
      }

      _sendJson(req.response, {'error': 'Not found', 'path': path}, status: HttpStatus.notFound);
    } catch (err) {
      _sendJson(
        req.response,
        {'error': err.toString()},
        status: HttpStatus.internalServerError,
      );
    }
  }
}

void _addCors(HttpResponse res) {
  res.headers.set('Access-Control-Allow-Origin', '*');
  res.headers.set('Access-Control-Allow-Methods', 'GET, POST, PUT, PATCH, DELETE, OPTIONS');
  res.headers.set('Access-Control-Allow-Headers', 'Content-Type, Authorization');
}

void _sendJson(HttpResponse res, Object data, {int status = HttpStatus.ok}) {
  res.statusCode = status;
  res.headers.contentType = ContentType.json;
  res.write(jsonEncode(data));
  res.close();
}

Future<Map<String, dynamic>> _readJsonBody(HttpRequest req) async {
  final raw = await utf8.decoder.bind(req).join();
  if (raw.trim().isEmpty) return <String, dynamic>{};
  return jsonDecode(raw) as Map<String, dynamic>;
}

void _deepMerge(Map<String, dynamic> target, Map<String, dynamic> patch) {
  patch.forEach((key, value) {
    if (value is Map<String, dynamic> && target[key] is Map<String, dynamic>) {
      _deepMerge(target[key] as Map<String, dynamic>, value);
    } else {
      target[key] = value;
    }
  });
}
