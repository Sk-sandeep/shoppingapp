import 'dart:async';

import 'package:mysql_client_plus/exception.dart';
import 'package:mysql_client_plus/mysql_client_plus.dart';

import '../config/env.dart';
import '../utils/json_response.dart';

/// Safe, non-sensitive result returned by [DatabaseService.checkHealth].
class DatabaseHealthResult {
  const DatabaseHealthResult({
    required this.ok,
    required this.status,
    this.latencyMs,
    this.message,
  });

  final bool ok;
  final String status;
  final int? latencyMs;
  final String? message;

  Map<String, dynamic> toJson() => {
        'ok': ok,
        'database': status,
        if (latencyMs != null) 'latencyMs': latencyMs,
        if (message != null) 'message': message,
      };
}

/// Reusable MySQL connection-pool service for the Dart Shelf backend.
///
/// Uses `mysql_client_plus` (`MySQLConnectionPool`), which natively supports
/// MySQL 8 `caching_sha2_password` authentication and named parameterized queries.
class DatabaseService {
  DatabaseService({
    required this.pool,
    required this.timeoutMs,
  });

  factory DatabaseService.fromEnv(ServerEnv env) {
    final pool = MySQLConnectionPool(
      host: env.dbHost,
      port: env.dbPort,
      userName: env.dbUser,
      password: env.dbPassword,
      databaseName: env.dbName,
      maxConnections: env.dbMaxConnections,
      secure: env.dbSsl,
      allowPublicKeyRetrieval: env.dbAllowPublicKeyRetrieval,
      collation: 'utf8mb4_unicode_ci',
      timeoutMs: env.dbTimeoutMs,
    );
    return DatabaseService(
      pool: pool,
      timeoutMs: env.dbTimeoutMs,
    );
  }

  final MySQLConnectionPool pool;
  final int timeoutMs;
  bool _closed = false;

  /// Executes a parameterized SQL statement (`:name` placeholders).
  /// Never interpolate untrusted input directly into [sql].
  Future<IResultSet> execute(
    String sql, [
    Map<String, dynamic>? params,
  ]) async {
    _ensureOpen();
    try {
      return await pool
          .execute(sql, params)
          .timeout(Duration(milliseconds: timeoutMs));
    } on TimeoutException {
      throw const ApiException(503, 'Database request timed out.');
    } on MySQLClientException {
      throw const ApiException(503, 'Database operation failed.');
    } on MySQLServerException {
      throw const ApiException(500, 'Database query error.');
    }
  }

  /// Acquires a pooled connection for a multi-statement operation.
  Future<T> withConnection<T>(
    FutureOr<T> Function(MySQLConnection conn) action,
  ) async {
    _ensureOpen();
    try {
      return await pool
          .withConnection(action)
          .timeout(Duration(milliseconds: timeoutMs));
    } on TimeoutException {
      throw const ApiException(503, 'Database request timed out.');
    } on MySQLClientException {
      throw const ApiException(503, 'Database connection unavailable.');
    }
  }

  /// Runs [action] inside an atomic MySQL transaction.
  Future<T> transactional<T>(
    FutureOr<T> Function(MySQLConnection conn) action,
  ) async {
    _ensureOpen();
    try {
      return await pool
          .transactional(action)
          .timeout(Duration(milliseconds: timeoutMs * 2));
    } on TimeoutException {
      throw const ApiException(503, 'Database transaction timed out.');
    } on MySQLClientException {
      throw const ApiException(503, 'Database connection unavailable.');
    }
  }

  /// Non-destructive health probe (`SELECT :ping AS ok`) with sanitized output.
  /// Never exposes host, port, credentials, schema names, or driver stack traces.
  Future<DatabaseHealthResult> checkHealth() async {
    if (_closed) {
      return const DatabaseHealthResult(
        ok: false,
        status: 'unavailable',
        message: 'Database pool is closed.',
      );
    }

    final sw = Stopwatch()..start();
    try {
      final result = await pool
          .execute('SELECT :ping AS ok', {'ping': 1})
          .timeout(Duration(milliseconds: timeoutMs));
      sw.stop();

      if (result.rows.isEmpty) {
        return const DatabaseHealthResult(
          ok: false,
          status: 'unavailable',
          message: 'Database health check returned no result.',
        );
      }

      return DatabaseHealthResult(
        ok: true,
        status: 'connected',
        latencyMs: sw.elapsedMilliseconds,
      );
    } on TimeoutException {
      sw.stop();
      return const DatabaseHealthResult(
        ok: false,
        status: 'unavailable',
        message: 'Database health check timed out.',
      );
    } catch (_) {
      sw.stop();
      return const DatabaseHealthResult(
        ok: false,
        status: 'unavailable',
        message: 'Database connection failed.',
      );
    }
  }

  /// Cleanly closes all pooled MySQL connections on server shutdown.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await pool.close();
  }

  void _ensureOpen() {
    if (_closed) {
      throw const ApiException(503, 'Database connection pool is closed.');
    }
  }
}
