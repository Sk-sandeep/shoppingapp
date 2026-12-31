import 'package:shelf/shelf.dart';

import '../repositories/rbac_repository.dart';
import '../utils/json_response.dart';
import 'jwt_auth_middleware.dart';

const String adminAccessContextKey = 'adminAccess';

/// Requires an authenticated `admin` JWT whose live MySQL role grants [permission].
Middleware requirePermission(RbacRepository rbac, String permission) {
  return (Handler inner) {
    return (Request req) async {
      final claims = getAuthClaims(req);
      if (claims == null) {
        return apiError(401, 'Authentication required.', code: 'UNAUTHORIZED');
      }
      if (!claims.isAdmin) {
        return apiError(
          403,
          'Forbidden: admin role required.',
          code: 'FORBIDDEN_ROLE',
        );
      }

      try {
        final access = await rbac.resolveUserAccess(claims.userId);
        if (!access.hasPermission(permission)) {
          return apiError(
            403,
            'Forbidden: missing permission "$permission".',
            code: 'FORBIDDEN_PERMISSION',
          );
        }
        return await inner(
          req.change(context: {adminAccessContextKey: access}),
        );
      } on ApiException catch (e) {
        return apiError(e.statusCode, e.message, code: e.code);
      }
    };
  };
}

AdminAccessProfile? getAdminAccess(Request req) {
  final value = req.context[adminAccessContextKey];
  return value is AdminAccessProfile ? value : null;
}
