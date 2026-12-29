import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/catalog.dart';

/// Cross-platform client connecting the Flutter app to the live backend server.
///
/// Override default URL at build/run time with:
///   flutter run -d chrome --dart-define=API_URL=http://localhost:8080
/// or change it live from the Profile tab inside the app.
class BackendService {
  BackendService({String? initialBaseUrl})
      : baseUrl = _normalize(
          initialBaseUrl ??
              const String.fromEnvironment(
                'API_URL',
                defaultValue: 'http://localhost:8080',
              ),
        );

  String baseUrl;

  static String _normalize(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return 'http://localhost:8080';
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  void setBaseUrl(String nextUrl) {
    baseUrl = _normalize(nextUrl);
  }

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  Future<int?> fetchVersion() async {
    try {
      final res = await http
          .get(_uri('/api/version'))
          .timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      return (data['version'] as num?)?.toInt();
    } catch (_) {
      return null;
    }
  }

  Future<StorefrontConfig?> fetchConfig() async {
    try {
      final res = await http
          .get(_uri('/api/config'))
          .timeout(const Duration(seconds: 4));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      return StorefrontConfig.fromJson(data);
    } catch (_) {
      return null;
    }
  }

  Future<bool> submitOrder({
    required List<CartEntry> items,
    required int total,
  }) async {
    try {
      final payload = {
        'total': total,
        'items': items
            .map(
              (e) => {
                'id': e.product.id,
                'name': e.product.name,
                'size': e.size,
                'quantity': e.quantity,
                'price': e.product.price,
              },
            )
            .toList(),
      };
      final res = await http
          .post(
            _uri('/api/orders'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 4));
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    }
  }
}
