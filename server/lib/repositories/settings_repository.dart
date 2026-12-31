import 'dart:convert';

import '../db/database_service.dart';

/// MySQL repository for `store_settings` and `banners`.
class SettingsRepository {
  const SettingsRepository(this._db);

  final DatabaseService _db;

  Future<Map<String, dynamic>> getAllSettings() async {
    final res = await _db.execute(
      '''
      SELECT setting_key, setting_group, value_json, description, version,
             updated_by, created_at, updated_at
      FROM store_settings
      ORDER BY setting_group ASC, setting_key ASC
      ''',
    );
    final result = <String, dynamic>{};
    for (final row in res.rows) {
      final m = row.assoc();
      final key = m['setting_key']?.toString() ?? '';
      if (key.isEmpty) continue;
      Object? parsedValue;
      final rawValue = m['value_json'];
      if (rawValue is Map || rawValue is List) {
        parsedValue = rawValue;
      } else {
        try {
          parsedValue = jsonDecode(rawValue?.toString() ?? 'null');
        } catch (_) {
          parsedValue = rawValue?.toString();
        }
      }
      result[key] = {
        'group': m['setting_group']?.toString() ?? 'general',
        'value': parsedValue,
        'description': m['description']?.toString(),
        'version': int.tryParse(m['version']?.toString() ?? '1') ?? 1,
        'updatedAt': m['updated_at']?.toString(),
      };
    }
    return result;
  }

  Future<int> countSettings() async {
    final res = await _db.execute('SELECT COUNT(*) AS c FROM store_settings');
    return int.tryParse(res.rows.first.colByName('c')?.toString() ?? '0') ?? 0;
  }

  Future<void> upsertSetting({
    required String key,
    required String group,
    required Object? value,
    String? description,
    int? updatedBy,
  }) async {
    await _db.execute(
      '''
      INSERT INTO store_settings (setting_key, setting_group, value_json, description, version, updated_by)
      VALUES (:key, :group, :valueJson, :description, 1, :updatedBy)
      ON DUPLICATE KEY UPDATE
        setting_group = VALUES(setting_group),
        value_json = VALUES(value_json),
        description = COALESCE(VALUES(description), description),
        version = version + 1,
        updated_by = VALUES(updated_by)
      ''',
      {
        'key': key,
        'group': group,
        'valueJson': jsonEncode(value),
        'description': description,
        'updatedBy': updatedBy,
      },
    );
  }

  Future<List<Map<String, dynamic>>> listBanners() async {
    final res = await _db.execute(
      '''
      SELECT id, slug, placement, title, subtitle, button_text, image_url,
             background_color, text_color, target_category_id,
             target_category_slug, sort_order, is_active, starts_at, ends_at,
             created_at, updated_at
      FROM banners
      ORDER BY placement ASC, sort_order ASC, id ASC
      ''',
    );
    return res.rows.map((row) {
      final m = row.assoc();
      return {
        'id': int.tryParse(m['id']?.toString() ?? '') ?? 0,
        'slug': m['slug']?.toString() ?? '',
        'placement': m['placement']?.toString() ?? 'home_hero',
        'title': m['title']?.toString() ?? '',
        'subtitle': m['subtitle']?.toString(),
        'buttonText': m['button_text']?.toString(),
        'imageUrl': m['image_url']?.toString(),
        'backgroundColor': m['background_color']?.toString() ?? '#F2380F',
        'textColor': m['text_color']?.toString() ?? '#FFFFFF',
        'targetCategoryId': m['target_category_id'] == null
            ? null
            : int.tryParse(m['target_category_id'].toString()),
        'targetCategorySlug': m['target_category_slug']?.toString(),
        'sortOrder': int.tryParse(m['sort_order']?.toString() ?? '0') ?? 0,
        'isActive': (m['is_active']?.toString() ?? '0') == '1',
        'startsAt': m['starts_at']?.toString(),
        'endsAt': m['ends_at']?.toString(),
        'createdAt': m['created_at']?.toString(),
        'updatedAt': m['updated_at']?.toString(),
      };
    }).toList();
  }
}
