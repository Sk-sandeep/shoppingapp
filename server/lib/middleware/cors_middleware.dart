import 'package:shelf/shelf.dart';

/// Adds CORS headers so Flutter Web, Android, and desktop clients can connect.
/// Supports optional [allowedOrigins] allowlist from `CORS_ORIGINS`.
/// Defaults to `*` when empty (local dev).
Middleware corsMiddleware({List<String> allowedOrigins = const []}) {
  final allowAll = allowedOrigins.isEmpty || allowedOrigins.contains('*');
  final originSet = allowedOrigins.map((o) => o.toLowerCase()).toSet();

  Map<String, String> buildHeaders(Request req) {
    final base = <String, String>{
      'Access-Control-Allow-Methods': 'GET, POST, PUT, PATCH, DELETE, OPTIONS',
      'Access-Control-Allow-Headers':
          'Content-Type, Authorization, X-Admin-Password',
      'Access-Control-Max-Age': '600',
    };
    if (allowAll) {
      base['Access-Control-Allow-Origin'] = '*';
    } else {
      final origin = req.headers['origin']?.trim();
      if (origin != null && originSet.contains(origin.toLowerCase())) {
        base['Access-Control-Allow-Origin'] = origin;
        base['Vary'] = 'Origin';
      }
    }
    return base;
  }

  return (Handler inner) {
    return (Request req) async {
      final headers = buildHeaders(req);
      if (req.method == 'OPTIONS') {
        return Response.ok('', headers: headers);
      }
      final res = await inner(req);
      return res.change(headers: headers);
    };
  };
}

/// Adds baseline HTTP security headers to all responses and a CSP for HTML.
Middleware securityHeadersMiddleware() {
  const baseHeaders = {
    'X-Content-Type-Options': 'nosniff',
    'X-Frame-Options': 'DENY',
    'Referrer-Policy': 'no-referrer',
  };
  const adminCsp =
      "default-src 'self'; img-src 'self' https: http: data:; "
      "style-src 'self' 'unsafe-inline'; script-src 'self' 'unsafe-inline'; "
      "frame-ancestors 'none'; base-uri 'self'";

  return (Handler inner) {
    return (Request req) async {
      final res = await inner(req);
      final contentType = res.headers['content-type']?.toLowerCase() ?? '';
      if (contentType.contains('text/html')) {
        return res.change(
          headers: {...baseHeaders, 'Content-Security-Policy': adminCsp},
        );
      }
      return res.change(headers: baseHeaders);
    };
  };
}
