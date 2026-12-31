import 'dart:convert';
import 'dart:io';

import 'package:mysql_client_plus/mysql_client_plus.dart';

import '../db/database_service.dart';
import '../utils/json_response.dart';

/// Append-only MySQL repository for `activity_logs` audit records.
class ActivityLogRepository {
  const ActivityLogRepository(this._db);

  final DatabaseService _db;

  /// Redacts sensitive credential/payment keys recursively before persisting audit metadata.
  static Map<String, dynamic>? sanitizeMetadata(Map<String, dynamic>? input) {
    if (input == null) return null;
    const blocked = [
      'password',
      'token',
      'secret',
      'cvv',
      'pin',
      'card_number',
      'cardnumber',
      'api_key',
      'apikey',
      'cookie',
      'otp',
      'authorization',
    ];
    Object? clean(Object? val) {
      if (val is Map) {
        final out = <String, dynamic>{};
        val.forEach((k, v) {
          final ks = k.toString().toLowerCase();
          if (blocked.any((b) => ks.contains(b))) {
            out[k.toString()] = '[REDACTED]';
          } else {
            out[k.toString()] = clean(v);
          }
        });
        return out;
      }
      if (val is List) {
        return val.map(clean).toList();
      }
      return val;
    }

    return clean(input) as Map<String, dynamic>;
  }

  /// Records an admin/system audit log entry without failing the main request
  /// if logging hits a transient error (logs to `stderr` instead).
  Future<void> recordSafe({
    int? actorUserId,
    String? actorEmail,
    required String action,
    required String entityType,
    String? entityId,
    required String summary,
    Map<String, dynamic>? metadata,
    String? ipAddress,
    String? userAgent,
  }) async {
    try {
      final safeMeta = sanitizeMetadata(metadata);
      await _db.execute(
        '''
        INSERT INTO activity_logs (
          actor_user_id, actor_email, action, entity_type, entity_id,
          summary, metadata_json, ip_address, user_agent
        )
        VALUES (
          :actorUserId, :actorEmail, :action, :entityType, :entityId,
          :summary, :metadataJson, :ipAddress, :userAgent
        )
        ''',
        {
          'actorUserId': actorUserId,
          'actorEmail': _clip(actorEmail, 191),
          'action': _clip(action, 80) ?? 'unknown',
          'entityType': _clip(entityType, 60) ?? 'system',
          'entityId': _clip(entityId, 64),
          'summary': _clip(summary, 255) ?? action,
          'metadataJson': safeMeta == null ? null : jsonEncode(safeMeta),
          'ipAddress': _clip(ipAddress, 64),
          'userAgent': _clip(userAgent, 255),
        },
      );
    } catch (e) {
      stderr.writeln('ActivityLog warning ($action): $e');
    }
  }

  Future<({List<Map<String, dynamic>> items, int total})> listLogs({
    required PaginationParams pagination,
    String? action,
    String? entityType,
  }) async {
    final where = <String>[];
    final params = <String, dynamic>{};

    if (action != null && action.trim().isNotEmpty) {
      where.add('action = :action');
      params['action'] = action.trim();
    }
    if (entityType != null && entityType.trim().isNotEmpty) {
      where.add('entity_type = :entityType');
      params['entityType'] = entityType.trim();
    }

    final whereClause = where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}';
    final countRes = await _db.execute(
      'SELECT COUNT(*) AS total FROM activity_logs $whereClause',
      params.isEmpty ? null : params,
    );
    final total = int.tryParse(
          countRes.rows.first.colByName('total')?.toString() ?? '0',
        ) ??
        0;

    final listParams = <String, dynamic>{
      ...params,
      'limit': pagination.pageSize,
      'offset': pagination.offset,
    };
    final res = await _db.execute(
      '''
      SELECT id, actor_user_id, actor_email, action, entity_type, entity_id,
             summary, metadata_json, ip_address, user_agent, created_at, updated_at
      FROM activity_logs
      $whereClause
      ORDER BY created_at DESC, id DESC
      LIMIT :limit OFFSET :offset
      ''',
      listParams,
    );

    final items = res.rows.map(_rowToJson).toList();
    return (items: items, total: total);
  }

  Map<String, dynamic> _rowToJson(ResultSetRow row) {
    final m = row.assoc();
    Object? meta;
    final rawMeta = m['metadata_json'];
    if (rawMeta != null) {
      if (rawMeta is Map || rawMeta is List) {
        meta = rawMeta;
      } else if (rawMeta.toString().isNotEmpty) {
        try {
          meta = jsonDecode(rawMeta.toString());
        } catch (_) {
          meta = rawMeta.toString();
        }
      }
    }
    return {
      'id': int.tryParse(m['id']?.toString() ?? '') ?? 0,
      'actorUserId': m['actor_user_id'] == null
          ? null
          : int.tryParse(m['actor_user_id'].toString()),
      'actorEmail': m['actor_email']?.toString(),
      'action': m['action']?.toString() ?? '',
      'entityType': m['entity_type']?.toString() ?? '',
      'entityId': m['entity_id']?.toString(),
      'summary': m['summary']?.toString() ?? '',
      'metadata': meta,
      'ipAddress': m['ip_address']?.toString(),
      'userAgent': m['user_agent']?.toString(),
      'createdAt': m['created_at']?.toString(),
      'updatedAt': m['updated_at']?.toString(),
    };
  }

  String? _clip(String? value, int maxLen) {
    if (value == null) return null;
    final t = value.trim();
    if (t.isEmpty) return null;
    return t.length <= maxLen ? t : t.substring(0, maxLen);
  }
}
