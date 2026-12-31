import 'dart:io';

/// Environment configuration loaded from process env vars with optional `.env` file fallback.
class ServerEnv {
  const ServerEnv({
    required this.port,
    required this.host,
    required this.serverDir,
    required this.dataDir,
    required this.assetsDir,
    required this.adminPassword,
    required this.jwtSecret,
    required this.jwtExpiresHours,
    required this.appEnv,
    required this.corsOrigins,
    required this.dbHost,
    required this.dbPort,
    required this.dbName,
    required this.dbUser,
    required this.dbPassword,
    required this.dbSsl,
    required this.dbMaxConnections,
    required this.dbTimeoutMs,
    required this.dbAllowPublicKeyRetrieval,
  });

  final int port;
  final String host;
  final Directory serverDir;
  final Directory dataDir;
  final Directory assetsDir;
  final String adminPassword;
  final String jwtSecret;
  final int jwtExpiresHours;
  final String appEnv;
  final List<String> corsOrigins;

  bool get isProduction => appEnv.toLowerCase() == 'production';

  // MySQL connection settings.
  final String dbHost;
  final int dbPort;
  final String dbName;
  final String dbUser;
  final String dbPassword;
  final bool dbSsl;
  final int dbMaxConnections;
  final int dbTimeoutMs;
  final bool dbAllowPublicKeyRetrieval;

  static ServerEnv load() {
    final serverDir = _resolveServerDir();
    final dotEnv = _readDotEnv(
      File('${serverDir.path}${Platform.pathSeparator}.env'),
    );

    String getVar(String key, [String fallback = '']) {
      final fromEnv = Platform.environment[key];
      if (fromEnv != null && fromEnv.trim().isNotEmpty) return fromEnv.trim();
      final fromFile = dotEnv[key];
      if (fromFile != null && fromFile.trim().isNotEmpty) return fromFile.trim();
      return fallback;
    }

    String getVarAny(List<String> keys, [String fallback = '']) {
      for (final key in keys) {
        final v = getVar(key);
        if (v.isNotEmpty) return v;
      }
      return fallback;
    }

    final rawDataDir = getVar('DATA_DIR');
    final dataDir = rawDataDir.isEmpty
        ? serverDir
        : _resolvePath(rawDataDir, serverDir);

    final rawAssetsDir = getVar('ASSETS_DIR');
    final assetsDir = rawAssetsDir.isEmpty
        ? Directory('${serverDir.parent.path}${Platform.pathSeparator}assets')
        : _resolvePath(rawAssetsDir, serverDir);

    final maxConn = int.tryParse(getVar('DB_MAX_CONNECTIONS', '10')) ?? 10;
    final timeoutMs = int.tryParse(getVar('DB_TIMEOUT_MS', '5000')) ?? 5000;
    final jwtHours = int.tryParse(getVar('JWT_EXPIRES_HOURS', '24')) ?? 24;
    final rawAppEnv = getVar('APP_ENV');
    final appEnv = rawAppEnv.isNotEmpty
        ? rawAppEnv
        : getVar('NODE_ENV', 'development');
    final rawCors = getVar('CORS_ORIGINS');
    final corsOrigins = rawCors.isEmpty
        ? const <String>[]
        : rawCors
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList(growable: false);

    return ServerEnv(
      port: int.tryParse(getVar('PORT', '8080')) ?? 8080,
      host: getVar('HOST', '0.0.0.0'),
      serverDir: serverDir,
      dataDir: dataDir,
      assetsDir: assetsDir,
      adminPassword: getVar('ADMIN_PASSWORD'),
      jwtSecret: getVar('JWT_SECRET'),
      jwtExpiresHours: jwtHours < 1 ? 1 : jwtHours,
      appEnv: appEnv,
      corsOrigins: corsOrigins,
      dbHost: getVarAny(const ['DB_HOST', 'MYSQLHOST'], '127.0.0.1'),
      dbPort: int.tryParse(getVarAny(const ['DB_PORT', 'MYSQLPORT'], '3306')) ?? 3306,
      dbName: getVarAny(const ['DB_NAME', 'MYSQLDATABASE'], 'ecommerce_db'),
      dbUser: getVarAny(const ['DB_USER', 'MYSQLUSER'], 'root'),
      dbPassword: getVarAny(const ['DB_PASSWORD', 'MYSQLPASSWORD']),
      dbSsl: getVar('DB_SSL', 'false').toLowerCase() == 'true',
      dbMaxConnections: maxConn < 1 ? 1 : maxConn,
      dbTimeoutMs: timeoutMs < 1000 ? 1000 : timeoutMs,
      dbAllowPublicKeyRetrieval:
          getVar('DB_ALLOW_PUBLIC_KEY_RETRIEVAL', 'false').toLowerCase() ==
              'true',
    );
  }

  /// Resolves `server/` cleanly whether run as `dart run bin/server.dart` from
  /// `server/`, `dart run server/bin/server.dart` from repo root, or compiled exe.
  static Directory _resolveServerDir() {
    final cwd = Directory.current;
    if (File('${cwd.path}${Platform.pathSeparator}store_config.json').existsSync()) {
      return cwd;
    }
    final nestedServer = Directory('${cwd.path}${Platform.pathSeparator}server');
    if (File('${nestedServer.path}${Platform.pathSeparator}store_config.json')
        .existsSync()) {
      return nestedServer;
    }
    final scriptParent = File.fromUri(Platform.script).parent;
    if (File('${scriptParent.path}${Platform.pathSeparator}store_config.json')
        .existsSync()) {
      return scriptParent;
    }
    if (File('${scriptParent.parent.path}${Platform.pathSeparator}store_config.json')
        .existsSync()) {
      return scriptParent.parent;
    }
    return scriptParent;
  }

  static Directory _resolvePath(String rawPath, Directory base) {
    final dir = Directory(rawPath);
    if (dir.isAbsolute) return dir;
    return Directory('${base.path}${Platform.pathSeparator}$rawPath');
  }

  static Map<String, String> _readDotEnv(File file) {
    final values = <String, String>{};
    if (!file.existsSync()) return values;
    for (final rawLine in file.readAsLinesSync()) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final eq = line.indexOf('=');
      if (eq <= 0) continue;
      final key = line.substring(0, eq).trim();
      var value = line.substring(eq + 1).trim();
      if ((value.startsWith('"') && value.endsWith('"')) ||
          (value.startsWith("'") && value.endsWith("'"))) {
        if (value.length >= 2) {
          value = value.substring(1, value.length - 1);
        }
      }
      values[key] = value;
    }
    return values;
  }
}
