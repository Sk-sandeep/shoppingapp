import 'dart:convert';

import 'package:shelf/shelf.dart';

/// Structured HTTP error converted cleanly into JSON responses by middleware/handlers.
class ApiException implements Exception {
  const ApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => 'ApiException($statusCode): $message';
}

Response jsonResponse(Object data, {int status = 200}) {
  return Response(
    status,
    body: jsonEncode(data),
    headers: const {'content-type': 'application/json; charset=utf-8'},
  );
}

Future<Map<String, dynamic>> readJsonObject(Request req) async {
  final raw = await req.readAsString();
  if (raw.trim().isEmpty) return <String, dynamic>{};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw const ApiException(400, 'Request body must be a JSON object.');
    }
    return decoded;
  } on FormatException catch (e) {
    throw ApiException(400, 'Invalid JSON body: ${e.message}');
  }
}

void deepMerge(Map<String, dynamic> target, Map<String, dynamic> patch) {
  patch.forEach((key, value) {
    if (value is Map<String, dynamic> && target[key] is Map<String, dynamic>) {
      deepMerge(target[key] as Map<String, dynamic>, value);
    } else {
      target[key] = value;
    }
  });
}
