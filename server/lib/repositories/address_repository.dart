import '../db/database_service.dart';
import '../utils/json_response.dart';

/// MySQL repository for authenticated customer delivery addresses (`addresses`).
class AddressRepository {
  const AddressRepository(this._db);

  final DatabaseService _db;

  int _int(Map<String, dynamic> m, String key, [int fallback = 0]) =>
      m[key] == null ? fallback : (int.tryParse(m[key].toString()) ?? fallback);

  String _str(Map<String, dynamic> m, String key, [String fallback = '']) =>
      m[key] == null ? fallback : m[key].toString();

  bool _bool(Map<String, dynamic> m, String key) {
    final v = m[key]?.toString().toLowerCase();
    return v == '1' || v == 'true';
  }

  Map<String, dynamic> _toJson(Map<String, dynamic> m) => {
        'id': _int(m, 'id'),
        'label': _str(m, 'label', 'Home'),
        'recipientName': _str(m, 'recipient_name'),
        'phone': _str(m, 'phone'),
        'line1': _str(m, 'line1'),
        'line2': m['line2']?.toString(),
        'city': _str(m, 'city'),
        'state': _str(m, 'state'),
        'postalCode': _str(m, 'postal_code'),
        'country': _str(m, 'country', 'India'),
        'isDefault': _bool(m, 'is_default'),
      };

  Future<List<Map<String, dynamic>>> listForUser(int userId) async {
    final res = await _db.execute(
      '''
      SELECT id, label, recipient_name, phone, line1, line2, city, state, postal_code, country, is_default
      FROM addresses
      WHERE user_id = :userId
      ORDER BY is_default DESC, id DESC
      ''',
      {'userId': userId},
    );
    return res.rows.map((r) => _toJson(r.assoc())).toList();
  }

  Future<Map<String, dynamic>> create({
    required int userId,
    required Map<String, dynamic> body,
  }) async {
    String reqField(String key, String label, int maxLen) {
      final value = (body[key] is String ? body[key] as String : '').trim();
      if (value.isEmpty || value.length > maxLen) {
        throw ApiException(400, '"$label" is required (max $maxLen characters).');
      }
      return value;
    }

    final label = (body['label'] is String && (body['label'] as String).trim().isNotEmpty)
        ? (body['label'] as String).trim()
        : 'Home';
    final recipientName = reqField('recipientName', 'Recipient name', 120);
    final phone = reqField('phone', 'Phone', 30);
    final line1 = reqField('line1', 'Address line 1', 200);
    final rawLine2 = body['line2'] is String ? (body['line2'] as String).trim() : '';
    final line2 = rawLine2.isEmpty ? null : rawLine2;
    final city = reqField('city', 'City', 100);
    final state = reqField('state', 'State', 100);
    final postalCode = reqField('postalCode', 'Postal code', 20);
    final country = (body['country'] is String && (body['country'] as String).trim().isNotEmpty)
        ? (body['country'] as String).trim()
        : 'India';
    final isDefault = body['isDefault'] as bool? ?? false;

    final insertedId = await _db.transactional<int>((conn) async {
      if (isDefault) {
        await conn.execute(
          'UPDATE addresses SET is_default = FALSE WHERE user_id = :userId',
          {'userId': userId},
        );
      }
      final res = await conn.execute(
        '''
        INSERT INTO addresses (
          user_id, label, recipient_name, phone, line1, line2, city, state, postal_code, country, is_default
        ) VALUES (
          :userId, :label, :recipientName, :phone, :line1, :line2, :city, :state, :postalCode, :country, :isDefault
        )
        ''',
        {
          'userId': userId,
          'label': label,
          'recipientName': recipientName,
          'phone': phone,
          'line1': line1,
          'line2': line2,
          'city': city,
          'state': state,
          'postalCode': postalCode,
          'country': country,
          'isDefault': isDefault ? 1 : 0,
        },
      );
      return res.lastInsertID.toInt();
    });

    final created = await _db.execute(
      '''
      SELECT id, label, recipient_name, phone, line1, line2, city, state, postal_code, country, is_default
      FROM addresses
      WHERE id = :id AND user_id = :userId
      LIMIT 1
      ''',
      {'id': insertedId, 'userId': userId},
    );
    return _toJson(created.rows.first.assoc());
  }

  Future<void> delete({required int userId, required int addressId}) async {
    final existing = await _db.execute(
      'SELECT id FROM addresses WHERE id = :id AND user_id = :userId LIMIT 1',
      {'id': addressId, 'userId': userId},
    );
    if (existing.rows.isEmpty) {
      throw const ApiException(404, 'Address not found.');
    }
    await _db.execute(
      'DELETE FROM addresses WHERE id = :id AND user_id = :userId',
      {'id': addressId, 'userId': userId},
    );
  }
}
