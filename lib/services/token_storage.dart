import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Persists the JWT auth token securely using platform-native encrypted storage
/// (Android Keystore, iOS Keychain, Web Crypto). Falls back safely in-memory
/// inside widget tests or unsupported environments.
class TokenStorage {
  TokenStorage({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const String _jwtKey = 'hollin_auth_jwt';
  final FlutterSecureStorage _storage;
  String? _memoryFallback;

  Future<void> saveToken(String token) async {
    _memoryFallback = token;
    try {
      await _storage.write(key: _jwtKey, value: token);
    } catch (_) {
      // Keep in-memory fallback when platform plugin is unavailable (e.g. tests).
    }
  }

  Future<String?> readToken() async {
    try {
      final stored = await _storage.read(key: _jwtKey);
      if (stored != null && stored.isNotEmpty) {
        _memoryFallback = stored;
        return stored;
      }
    } catch (_) {
      // Fallback below.
    }
    return _memoryFallback;
  }

  Future<void> clearToken() async {
    _memoryFallback = null;
    try {
      await _storage.delete(key: _jwtKey);
    } catch (_) {
      // Ignore plugin unavailability.
    }
  }
}
