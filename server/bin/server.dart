import 'dart:async';
import 'dart:io';

import 'package:hollin_server/auth/jwt_service.dart';
import 'package:hollin_server/config/env.dart';
import 'package:hollin_server/db/database_service.dart';
import 'package:hollin_server/middleware/admin_auth_middleware.dart';
import 'package:hollin_server/middleware/cors_middleware.dart';
import 'package:hollin_server/repositories/address_repository.dart';
import 'package:hollin_server/repositories/cart_repository.dart';
import 'package:hollin_server/repositories/order_repository.dart';
import 'package:hollin_server/repositories/product_repository.dart';
import 'package:hollin_server/repositories/user_repository.dart';
import 'package:hollin_server/repositories/wishlist_repository.dart';
import 'package:hollin_server/routes/api_router.dart';
import 'package:hollin_server/store/json_store.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

/// Shelf backend entry point for Hollin.
///
/// Run from `server/`:
///   dart run bin/server.dart
Future<void> main() async {
  final env = ServerEnv.load();
  final store = await JsonStore.open(
    serverDir: env.serverDir,
    dataDir: env.dataDir,
  );
  final database = DatabaseService.fromEnv(env);
  final userRepository = UserRepository(database);
  final productRepository = ProductRepository(database);
  final cartRepository = CartRepository(database);
  final wishlistRepository = WishlistRepository(database, productRepository);
  final addressRepository = AddressRepository(database);
  final orderRepository = OrderRepository(database);
  final jwtService = JwtService(
    secret: env.jwtSecret,
    expiresIn: Duration(hours: env.jwtExpiresHours),
  );
  final dbHealth = await database.checkHealth();

  final adminHtmlFile =
      File('${env.serverDir.path}${Platform.pathSeparator}admin.html');

  final rootHandler = buildRootHandler(
    store: store,
    database: database,
    userRepository: userRepository,
    productRepository: productRepository,
    cartRepository: cartRepository,
    wishlistRepository: wishlistRepository,
    addressRepository: addressRepository,
    orderRepository: orderRepository,
    jwtService: jwtService,
    adminHtmlFile: adminHtmlFile,
    assetsDir: env.assetsDir,
  );

  final handler = const Pipeline()
      .addMiddleware(logRequests())
      .addMiddleware(corsMiddleware())
      .addMiddleware(
        adminAuthMiddleware(env.adminPassword, jwtService: jwtService),
      )
      .addHandler(rootHandler);

  final server = await shelf_io.serve(handler, env.host, env.port);
  stdout.writeln('');
  stdout.writeln('Hollin Shelf Backend running:');
  stdout.writeln('  Engine      : Dart Shelf');
  stdout.writeln('  Listen      : http://${env.host}:${server.port}');
  stdout.writeln('  Admin Panel : http://localhost:${server.port}/admin');
  stdout.writeln('  Health API  : http://localhost:${server.port}/api/health');
  stdout.writeln('  DB Health   : http://localhost:${server.port}/api/health/db');
  stdout.writeln('  Auth API    : /api/auth/register, /login, /me');
  stdout.writeln(
    '  MySQL Pool  : ${dbHealth.ok ? "Connected (${dbHealth.latencyMs}ms)" : "Unavailable — check server/.env"}',
  );
  stdout.writeln(
    '  JWT Auth    : ${jwtService.isConfigured ? "Configured (${env.jwtExpiresHours}h expiry)" : "NOT SET — set JWT_SECRET in server/.env"}',
  );
  stdout.writeln('  Data Dir    : ${env.dataDir.path}');
  stdout.writeln(
    '  Admin Auth  : ${env.adminPassword.isEmpty ? "Disabled (set ADMIN_PASSWORD in prod)" : "Enabled"}',
  );
  stdout.writeln('');

  StreamSubscription<ProcessSignal>? sigintSub;
  sigintSub = ProcessSignal.sigint.watch().listen((_) async {
    await sigintSub?.cancel();
    stdout.writeln('\nShutting down gracefully...');
    await server.close(force: true);
    await database.close();
    exit(0);
  });
}
