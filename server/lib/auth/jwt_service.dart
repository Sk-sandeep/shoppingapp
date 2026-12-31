import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';

import '../utils/json_response.dart';

/// Verified claims attached to authenticated Shelf requests.
class AuthClaims {
  const AuthClaims({
    required this.userId,
    required this.email,
    required this.role,
  });

  final int userId;
  final String email;
  final String role;

  bool get isAdmin => role == 'admin';
}

/// Issues and verifies HS256 JWT tokens signed with `JWT_SECRET`.
/// Refuses to sign or verify when `JWT_SECRET` is missing/empty (no weak fallback).
class JwtService {
  const JwtService({
    required this.secret,
    required this.expiresIn,
  });

  final String secret;
  final Duration expiresIn;

  bool get isConfigured => secret.length >= 16;

  String issueToken({
    required int userId,
    required String email,
    required String role,
  }) {
    _ensureConfigured();
    final jwt = JWT(
      {
        'sub': '$userId',
        'email': email,
        'role': role,
      },
      issuer: 'hollin-server',
    );
    return jwt.sign(
      SecretKey(secret),
      algorithm: JWTAlgorithm.HS256,
      expiresIn: expiresIn,
    );
  }

  AuthClaims verifyToken(String token) {
    _ensureConfigured();
    try {
      final verified = JWT.verify(
        token,
        SecretKey(secret),
        issuer: 'hollin-server',
      );
      final alg = verified.header?['alg']?.toString();
      if (alg != 'HS256') {
        throw const ApiException(401, 'Invalid authentication token algorithm.');
      }
      final payload = verified.payload;
      if (payload is! Map<String, dynamic>) {
        throw const ApiException(401, 'Invalid authentication token.');
      }
      final sub = int.tryParse(payload['sub']?.toString() ?? '');
      final email = payload['email']?.toString() ?? '';
      final role = payload['role']?.toString() ?? '';
      if (sub == null || email.isEmpty || (role != 'customer' && role != 'admin')) {
        throw const ApiException(401, 'Invalid authentication token claims.');
      }
      return AuthClaims(userId: sub, email: email, role: role);
    } on JWTExpiredException {
      throw const ApiException(401, 'Authentication token has expired.');
    } on JWTException {
      throw const ApiException(401, 'Invalid authentication token.');
    }
  }

  void _ensureConfigured() {
    if (!isConfigured) {
      throw const ApiException(
        503,
        'JWT_SECRET is not configured properly on the server (min 16 characters).',
      );
    }
  }
}
