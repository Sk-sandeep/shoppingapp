import 'dart:convert';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';

/// Structured HTTP error converted cleanly into JSON responses by middleware/handlers.
class ApiException implements Exception {
  const ApiException(
    this.statusCode,
    this.message, {
    this.code,
    this.details,
  });

  final int statusCode;
  final String message;
  final String? code;
  final Map<String, dynamic>? details;

  Map<String, dynamic> toJson() => {
        'ok': false,
        'error': message,
        if (code != null) 'code': code,
        if (details != null) 'details': details,
      };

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

/// Standardized success envelope for new admin foundation APIs.
Response apiSuccess(
  Object? data, {
  int status = 200,
  String? message,
  Map<String, dynamic>? meta,
}) {
  return jsonResponse(
    {
      'ok': true,
      if (message != null) 'message': message,
      'data': data,
      if (meta != null) 'meta': meta,
    },
    status: status,
  );
}

/// Standardized error envelope preserving the legacy `error` key.
Response apiError(
  int status,
  String message, {
  String? code,
  Map<String, dynamic>? details,
}) {
  return jsonResponse(
    {
      'ok': false,
      'error': message,
      if (code != null) 'code': code,
      if (details != null) 'details': details,
    },
    status: status,
  );
}

/// Standardized paginated list envelope for admin tables.
Response apiPaginated({
  required List<Map<String, dynamic>> items,
  required int total,
  required int page,
  required int pageSize,
  Map<String, dynamic>? extraMeta,
}) {
  final totalPages = total == 0 ? 1 : ((total + pageSize - 1) ~/ pageSize);
  return apiSuccess(
    items,
    meta: {
      'total': total,
      'page': page,
      'pageSize': pageSize,
      'totalPages': totalPages,
      'hasNext': page < totalPages,
      'hasPrev': page > 1,
      if (extraMeta != null) ...extraMeta,
    },
  );
}

/// Parsed and bounded pagination parameters (`?page=1&pageSize=25`).
class PaginationParams {
  const PaginationParams({
    required this.page,
    required this.pageSize,
  });

  final int page;
  final int pageSize;

  int get offset => (page - 1) * pageSize;
}

PaginationParams parsePagination(
  Map<String, String> queryParams, {
  int defaultPageSize = 25,
  int maxPageSize = 100,
}) {
  final rawPage = queryParams['page'];
  final rawSize = queryParams['pageSize'] ?? queryParams['limit'];
  var page = 1;
  if (rawPage != null && rawPage.trim().isNotEmpty) {
    final parsed = int.tryParse(rawPage.trim());
    if (parsed == null || parsed < 1) {
      throw const ApiException(400, '"page" must be a positive integer.');
    }
    page = parsed;
  }
  var pageSize = defaultPageSize;
  if (rawSize != null && rawSize.trim().isNotEmpty) {
    final parsed = int.tryParse(rawSize.trim());
    if (parsed == null || parsed < 1) {
      throw const ApiException(400, '"pageSize" must be a positive integer.');
    }
    pageSize = parsed > maxPageSize ? maxPageSize : parsed;
  }
  return PaginationParams(page: page, pageSize: pageSize);
}

Future<Map<String, dynamic>> readJsonObject(
  Request req, {
  int maxBytes = 256 * 1024,
}) async {
  final contentLength = req.contentLength;
  if (contentLength != null && contentLength > maxBytes) {
    throw const ApiException(413, 'Payload too large.');
  }
  final builder = BytesBuilder(copy: false);
  var total = 0;
  await for (final chunk in req.read()) {
    total += chunk.length;
    if (total > maxBytes) {
      throw const ApiException(413, 'Payload too large.');
    }
    builder.add(chunk);
  }
  final raw = utf8.decode(builder.takeBytes(), allowMalformed: false);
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

/// Constant-time string equality check using UTF-8 bytes.
bool constantTimeEquals(String a, String b) {
  final ab = utf8.encode(a);
  final bb = utf8.encode(b);
  var diff = ab.length ^ bb.length;
  final maxLen = ab.length > bb.length ? ab.length : bb.length;
  for (var i = 0; i < maxLen; i++) {
    final x = i < ab.length ? ab[i] : 0;
    final y = i < bb.length ? bb[i] : 0;
    diff |= x ^ y;
  }
  return diff == 0;
}

/// Deep-clones JSON-compatible maps and lists.
Object? deepCopyJson(Object? value) {
  if (value is Map<String, dynamic>) {
    return value.map((k, v) => MapEntry(k, deepCopyJson(v)));
  }
  if (value is List) {
    return value.map(deepCopyJson).toList();
  }
  return value;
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
