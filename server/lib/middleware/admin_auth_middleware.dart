import 'package:shelf/shelf.dart';

import '../auth/jwt_service.dart';
import '../utils/json_response.dart';
import 'jwt_auth_middleware.dart';

/// Protects admin write routes and order listing when `ADMIN_PASSWORD` is configured,
/// accepting either the legacy `X-Admin-Password` header OR a valid `admin` role JWT.
/// Auth endpoints (`/api/auth/*`) and `/api/admin/*` manage their own JWT checks.
Middleware adminAuthMiddleware(
  String adminPassword, {
  JwtService? jwtService,
}) {
  return (Handler inner) {
    return (Request req) async {
      if (adminPassword.isEmpty) return inner(req);

      final path = '/${req.url.path}';
      final method = req.method.toUpperCase();

      if (path.startsWith('/api/auth/') || path.startsWith('/api/admin/')) {
        return inner(req);
      }

      final isPublicOrderSubmit = method == 'POST' && path == '/api/orders';
      final isProtectedGet = method == 'GET' && path == '/api/orders';
      final isPublicRead =
          (method == 'GET' || method == 'HEAD' || method == 'OPTIONS') &&
              !isProtectedGet;

      if (isPublicRead || isPublicOrderSubmit) {
        return inner(req);
      }

      // Allow valid admin JWT token if provided.
      final bearer = extractBearerToken(req);
      if (bearer != null && jwtService != null && jwtService.isConfigured) {
        try {
          final claims = jwtService.verifyToken(bearer);
          if (claims.isAdmin) {
            return await inner(req.change(context: {authClaimsContextKey: claims}));
          }
          return jsonResponse(
            {'error': 'Forbidden: admin role required.'},
            status: 403,
          );
        } on ApiException {
          // Fall through to legacy X-Admin-Password check or 401.
        }
      }

      final provided = req.headers['x-admin-password']?.trim();
      if (provided != adminPassword) {
        return jsonResponse(
          {'error': 'Unauthorized: admin credentials required.'},
          status: 401,
        );
      }
      return inner(req);
    };
  };
}
