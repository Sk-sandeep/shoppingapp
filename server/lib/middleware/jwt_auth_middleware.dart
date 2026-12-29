import 'package:shelf/shelf.dart';

import '../auth/jwt_service.dart';
import '../utils/json_response.dart';

const String authClaimsContextKey = 'authClaims';

/// Extracts Bearer token from `Authorization` header (returns null if absent).
String? extractBearerToken(Request req) {
  final header = req.headers['authorization'] ?? '';
  if (!header.toLowerCase().startsWith('bearer ')) return null;
  final token = header.substring(7).trim();
  return token.isEmpty ? null : token;
}

/// Requires a valid, non-expired JWT token on the request.
Middleware requireJwtAuth(JwtService jwtService) {
  return (Handler inner) {
    return (Request req) async {
      final token = extractBearerToken(req);
      if (token == null) {
        return jsonResponse(
          {'error': 'Authentication required. Provide a Bearer token.'},
          status: 401,
        );
      }
      try {
        final claims = jwtService.verifyToken(token);
        final updated = req.change(context: {authClaimsContextKey: claims});
        return await inner(updated);
      } on ApiException catch (e) {
        return jsonResponse({'error': e.message}, status: e.statusCode);
      }
    };
  };
}

/// Enforces that the authenticated JWT user holds the required [role].
Middleware requireRole(String role) {
  return (Handler inner) {
    return (Request req) async {
      final claims = getAuthClaims(req);
      if (claims == null) {
        return jsonResponse({'error': 'Authentication required.'}, status: 401);
      }
      if (claims.role != role) {
        return jsonResponse(
          {'error': 'Forbidden: $role role required.'},
          status: 403,
        );
      }
      return inner(req);
    };
  };
}

AuthClaims? getAuthClaims(Request req) {
  final value = req.context[authClaimsContextKey];
  return value is AuthClaims ? value : null;
}
