import 'package:shelf/shelf.dart';

/// Adds permissive CORS headers so Flutter Web, Android, and desktop clients can connect.
Middleware corsMiddleware() {
  const corsHeaders = {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET, POST, PUT, PATCH, DELETE, OPTIONS',
    'Access-Control-Allow-Headers':
        'Content-Type, Authorization, X-Admin-Password',
  };

  return (Handler inner) {
    return (Request req) async {
      if (req.method == 'OPTIONS') {
        return Response.ok('', headers: corsHeaders);
      }
      final res = await inner(req);
      return res.change(headers: corsHeaders);
    };
  };
}
