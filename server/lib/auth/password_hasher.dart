import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// Pure-Dart salted PBKDF2-HMAC-SHA256 password hasher (zero native C deps).
///
/// Format stored in `users.password_hash`:
///   `$pbkdf2-sha256$<iterations>$<saltBase64>$<hashBase64>`
class PasswordHasher {
  const PasswordHasher._();

  static const String _prefix = r'$pbkdf2-sha256';
  static const int _defaultIterations = 120000;
  static const int _saltLength = 16;
  static const int _keyLength = 32;

  static final Random _secureRandom = Random.secure();

  static String hash(String password) {
    final salt = Uint8List.fromList(
      List<int>.generate(_saltLength, (_) => _secureRandom.nextInt(256)),
    );
    final derived = _derive(password, salt, _defaultIterations, _keyLength);
    return '$_prefix\$$_defaultIterations\$${base64Encode(salt)}\$${base64Encode(derived)}';
  }

  /// Constant-time verification against a stored PBKDF2 hash.
  /// Returns `false` safely for empty, malformed, or placeholder hashes.
  static bool verify(String password, String storedHash) {
    final parts = storedHash.split(r'$');
    // ['', 'pbkdf2-sha256', '<iterations>', '<saltB64>', '<hashB64>']
    if (parts.length != 5 || '\$${parts[1]}' != _prefix) {
      return false;
    }

    final iterations = int.tryParse(parts[2]);
    if (iterations == null || iterations < 10000) return false;

    try {
      final salt = base64Decode(parts[3]);
      final expected = base64Decode(parts[4]);
      if (salt.isEmpty || expected.isEmpty) return false;

      final actual = _derive(password, salt, iterations, expected.length);
      return _constantTimeEquals(actual, expected);
    } on FormatException {
      return false;
    }
  }

  static Uint8List _derive(
    String password,
    Uint8List salt,
    int iterations,
    int keyLength,
  ) {
    final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
      ..init(Pbkdf2Parameters(salt, iterations, keyLength));
    return derivator.process(Uint8List.fromList(utf8.encode(password)));
  }

  static bool _constantTimeEquals(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
