import 'package:shelf/shelf.dart';

import '../auth/jwt_service.dart';
import '../utils/json_response.dart';
import 'jwt_auth_middleware.dart';

/// Protects legacy admin write routes (`/api/products*`, `/api/categories*`,
/// `/api/config`, `/api/reset`) with RBAC:
///   - Valid `admin` role JWT -> allowed (even when `ADMIN_PASSWORD` is empty)
///   - Valid non-admin JWT (e.g. `customer`) -> `403 Forbidden`
///   - Optional legacy `X-Admin-Password` header when `ADMIN_PASSWORD` is set
///   - Missing/invalid credentials -> `401 Unauthorized`
///
/// Auth endpoints (`/api/auth/*`), `/api/admin/*`, and customer-authenticated
/// endpoints (`/api/cart*`, `/api/wishlist*`, `/api/addresses*`, `/api/orders*`)
/// enforce their own JWT/RBAC middleware inside the router.
Middleware adminAuthMiddleware(
  String adminPassword, {
  JwtService? jwtService,
}) {
  return (Handler inner) {
    return (Request req) async {
      final path = '/${req.url.path}';
      final method = req.method.toUpperCase();

      if (method == 'GET' || method == 'HEAD' || method == 'OPTIONS') {
        return inner(req);
      }

      final isLegacyAdminWrite = (path == '/api/config' &&
              (method == 'PUT' || method == 'PATCH')) ||
          (path == '/api/reset' && method == 'POST') ||
          ((path == '/api/products' || path.startsWith('/api/products/')) &&
              (method == 'POST' ||
                  method == 'PUT' ||
                  method == 'PATCH' ||
                  method == 'DELETE')) ||
          ((path == '/api/categories' || path.startsWith('/api/categories/')) &&
              (method == 'POST' ||
                  method == 'PUT' ||
                  method == 'PATCH' ||
                  method == 'DELETE'));

      if (!isLegacyAdminWrite) {
        return inner(req);
      }

      // Check Bearer JWT first (strict RBAC: customer -> 403, admin -> allow).
      final bearer = extractBearerToken(req);
      if (bearer != null && jwtService != null && jwtService.isConfigured) {
        try {
          final claims = jwtService.verifyToken(bearer);
          if (claims.isAdmin) {
            return await inner(
              req.change(context: {authClaimsContextKey: claims}),
            );
          }
          return jsonResponse(
            {'error': 'Forbidden: admin role required.'},
            status: 403,
          );
        } on ApiException {
          return jsonResponse(
            {'error': 'Unauthorized: invalid or expired token.'},
            status: 401,
          );
        }
      }

      // Allow legacy X-Admin-Password header only when explicitly configured.
      if (adminPassword.isNotEmpty) {
        final provided = req.headers['x-admin-password']?.trim() ?? '';
        if (provided.isNotEmpty && constantTimeEquals(provided, adminPassword)) {
          return inner(req);
        }
      }

      return jsonResponse(
        {'error': 'Unauthorized: admin credentials required.'},
        status: 401,
      );
    };
  };
}
