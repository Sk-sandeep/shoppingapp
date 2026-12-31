import 'dart:async';
import 'dart:io';

import 'package:hollin_server/auth/jwt_service.dart';
import 'package:hollin_server/config/env.dart';
import 'package:hollin_server/db/database_service.dart';
import 'package:hollin_server/db/migration_runner.dart';
import 'package:hollin_server/middleware/admin_auth_middleware.dart';
import 'package:hollin_server/middleware/cors_middleware.dart';
import 'package:hollin_server/repositories/activity_log_repository.dart';
import 'package:hollin_server/repositories/address_repository.dart';
import 'package:hollin_server/repositories/admin_repository.dart';
import 'package:hollin_server/repositories/analytics_repository.dart';
import 'package:hollin_server/repositories/cart_repository.dart';
import 'package:hollin_server/repositories/customer_repository.dart';
import 'package:hollin_server/repositories/dashboard_repository.dart';
import 'package:hollin_server/repositories/inventory_repository.dart';
import 'package:hollin_server/repositories/marketing_repository.dart';
import 'package:hollin_server/repositories/notifications_repository.dart';
import 'package:hollin_server/repositories/order_repository.dart';
import 'package:hollin_server/repositories/payments_returns_repository.dart';
import 'package:hollin_server/repositories/product_repository.dart';
import 'package:hollin_server/repositories/rbac_repository.dart';
import 'package:hollin_server/repositories/settings_repository.dart';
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
  if (env.isProduction && env.jwtSecret.length < 32) {
    stderr.writeln(
      'FATAL: JWT_SECRET must be at least 32 characters when APP_ENV/NODE_ENV is production.',
    );
    exit(1);
  }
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
  final paymentsReturnsRepository = PaymentsReturnsRepository(database);
  final adminRepository = AdminRepository(database);
  final customerRepository = CustomerRepository(database);
  final dashboardRepository = DashboardRepository(database);
  final analyticsRepository = AnalyticsRepository(database);
  final inventoryRepository = InventoryRepository(database);
  final marketingRepository = MarketingRepository(database);
  final notificationsRepository = NotificationsRepository(database);
  final rbacRepository = RbacRepository(database);
  final activityLogRepository = ActivityLogRepository(database);
  final settingsRepository = SettingsRepository(database);
  final migrationRunner = MigrationRunner(
    db: database,
    migrationsDir: Directory(
      '${env.serverDir.path}${Platform.pathSeparator}database${Platform.pathSeparator}migrations',
    ),
    dbName: env.dbName,
  );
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
    paymentsReturnsRepository: paymentsReturnsRepository,
    adminRepository: adminRepository,
    customerRepository: customerRepository,
    dashboardRepository: dashboardRepository,
    analyticsRepository: analyticsRepository,
    inventoryRepository: inventoryRepository,
    marketingRepository: marketingRepository,
    notificationsRepository: notificationsRepository,
    rbacRepository: rbacRepository,
    activityLogRepository: activityLogRepository,
    settingsRepository: settingsRepository,
    migrationRunner: migrationRunner,
    jwtService: jwtService,
    adminHtmlFile: adminHtmlFile,
    assetsDir: env.assetsDir,
    dataDir: env.dataDir,
  );

  final handler = const Pipeline()
      .addMiddleware(logRequests())
      .addMiddleware(securityHeadersMiddleware())
      .addMiddleware(corsMiddleware(allowedOrigins: env.corsOrigins))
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

  var shuttingDown = false;
  StreamSubscription<ProcessSignal>? sigintSub;
  StreamSubscription<ProcessSignal>? sigtermSub;

  Future<void> shutdown(String signalName) async {
    if (shuttingDown) return;
    shuttingDown = true;
    await sigintSub?.cancel();
    await sigtermSub?.cancel();
    stdout.writeln('\nReceived $signalName; shutting down gracefully...');
    await server.close(force: true);
    await database.close();
    exit(0);
  }

  sigintSub = ProcessSignal.sigint.watch().listen((_) => shutdown('SIGINT'));
  if (!Platform.isWindows) {
    try {
      sigtermSub = ProcessSignal.sigterm.watch().listen((_) => shutdown('SIGTERM'));
    } catch (_) {
      // SIGTERM watching unsupported on this platform.
    }
  }
}
