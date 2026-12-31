import 'dart:async';
import 'dart:io';

import 'package:hollin_server/auth/jwt_service.dart';
import 'package:hollin_server/auth/password_hasher.dart';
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

  // Safe, idempotent first-boot initialization for empty databases (e.g. fresh Railway MySQL).
  // Does nothing when the `users` table already exists and has an admin account.
  if (dbHealth.ok) {
    try {
      final hasUsers = await database.execute(
        '''
        SELECT 1 FROM information_schema.TABLES
        WHERE TABLE_SCHEMA = :dbName AND TABLE_NAME = 'users'
        LIMIT 1
        ''',
        {'dbName': env.dbName},
      );
      if (hasUsers.rows.isEmpty) {
        stdout.writeln('Fresh database detected — bootstrapping schema.sql...');
        final schemaFile = File(
          '${env.serverDir.path}${Platform.pathSeparator}database${Platform.pathSeparator}schema.sql',
        );
        if (schemaFile.existsSync()) {
          final rawSql = await schemaFile.readAsString();
          for (final stmt in MigrationRunner.splitSqlStatements(rawSql)) {
            final upper = stmt.trimLeft().toUpperCase();
            if (upper.startsWith('CREATE DATABASE') || upper.startsWith('USE ')) {
              continue;
            }
            await database.execute(stmt);
          }
          stdout.writeln('  [*] Core schema tables created.');
        }
        final migRes = await migrationRunner.applyPending();
        stdout.writeln(
          '  [*] Migrations applied: ${migRes.applied.length}, skipped: ${migRes.skipped.length}',
        );
        await rbacRepository.ensureStandardRoles();
        await migrationRunner.migrateExistingJsonData(serverDir: env.serverDir);
        stdout.writeln('  [*] Standard RBAC roles & catalog seeded.');
      }

      // Ensure categories & products are visible if none are currently active & unarchived
      // (migrateExistingJsonData inserts legacy JSON records with is_active = FALSE).
      final activeCatRes = await database.execute(
        'SELECT COUNT(*) AS c FROM categories WHERE is_active = 1 AND is_archived = 0',
      );
      final activeCatCount = int.tryParse(
            activeCatRes.rows.first.colByName('c')?.toString() ?? '0',
          ) ??
          0;
      if (activeCatCount == 0) {
        final updCats = await database.execute(
          'UPDATE categories SET is_active = 1, is_archived = 0 WHERE is_active = 0 OR is_archived = 1',
        );
        stdout.writeln(
          '  [*] Activated ${updCats.affectedRows} seeded categories.',
        );
      }

      final activeProdRes = await database.execute(
        'SELECT COUNT(*) AS c FROM products WHERE is_active = 1 AND is_archived = 0',
      );
      final activeProdCount = int.tryParse(
            activeProdRes.rows.first.colByName('c')?.toString() ?? '0',
          ) ??
          0;
      if (activeProdCount <= 1) {
        final totalProdRes = await database.execute(
          'SELECT COUNT(*) AS c FROM products',
        );
        final totalProdCount = int.tryParse(
              totalProdRes.rows.first.colByName('c')?.toString() ?? '0',
            ) ??
            0;
        if (totalProdCount == 0) {
          await migrationRunner.migrateExistingJsonData(
            serverDir: env.serverDir,
          );
          await database.execute(
            'UPDATE categories SET is_active = 1, is_archived = 0 WHERE is_active = 0 OR is_archived = 1',
          );
        }
        if (totalProdCount > activeProdCount || totalProdCount == 0) {
          final updProds = await database.execute(
            'UPDATE products SET is_active = 1, is_archived = 0 WHERE is_active = 0 OR is_archived = 1',
          );
          stdout.writeln(
            '  [*] Activated ${updProds.affectedRows} seeded products.',
          );
        }
      }

      // Ensure legacy seeded variants aren't stuck inactive (which makes Products & Flutter show Out of Stock
      // even though Inventory shows stock_qty > 0).
      final activeVarRes = await database.execute(
        'SELECT COUNT(*) AS c FROM product_variants WHERE is_active = 1',
      );
      final activeVarCount = int.tryParse(
            activeVarRes.rows.first.colByName('c')?.toString() ?? '0',
          ) ??
          0;
      if (activeVarCount <= 1) {
        final updVars = await database.execute(
          'UPDATE product_variants SET is_active = 1 WHERE is_active = 0',
        );
        if (updVars.affectedRows.toInt() > 0) {
          stdout.writeln(
            '  [*] Activated ${updVars.affectedRows} seeded product variants.',
          );
        }
      }

      // Ensure at least one Owner/Admin account exists when ADMIN_PASSWORD is set.
      final adminCountRes = await database.execute(
        "SELECT COUNT(*) AS c FROM users WHERE role = 'admin'",
      );
      final adminCount = int.tryParse(
            adminCountRes.rows.first.colByName('c')?.toString() ?? '0',
          ) ??
          0;
      if (adminCount == 0 && env.adminPassword.isNotEmpty) {
        final adminEmail = (Platform.environment['ADMIN_EMAIL'] ??
                'sk.sandeep2077@gmail.com')
            .trim()
            .toLowerCase();
        final hash = PasswordHasher.hash(env.adminPassword);
        await database.execute(
          '''
          INSERT INTO users (full_name, email, password_hash, role, member_tier, is_active)
          VALUES (:name, :email, :hash, 'admin', 'Store Owner', 1)
          ''',
          {'name': 'Hollin Owner', 'email': adminEmail, 'hash': hash},
        );
        await database.execute(
          '''
          UPDATE users
          SET admin_role_id = (
            SELECT id FROM admin_roles
            WHERE slug IN ('owner', 'super_admin')
            ORDER BY FIELD(slug, 'owner', 'super_admin')
            LIMIT 1
          )
          WHERE email = :email
          ''',
          {'email': adminEmail},
        );
        stdout.writeln('  [*] Initial admin account created for $adminEmail');
      }
    } catch (e) {
      stderr.writeln('Bootstrap warning: $e');
    }
  }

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
