import 'package:mysql_client_plus/exception.dart';
import 'package:mysql_client_plus/mysql_client_plus.dart';

import '../db/database_service.dart';
import '../utils/json_response.dart';

/// Represents a row from `ecommerce_db.users`.
/// Always use [toPublicJson] before returning to any client so `passwordHash` is never exposed.
class UserRecord {
  const UserRecord({
    required this.id,
    required this.fullName,
    required this.email,
    required this.phone,
    required this.passwordHash,
    required this.role,
    required this.memberTier,
    required this.isActive,
    required this.createdAt,
    required this.updatedAt,
  });

  final int id;
  final String fullName;
  final String email;
  final String? phone;
  final String passwordHash;
  final String role;
  final String memberTier;
  final bool isActive;
  final String? createdAt;
  final String? updatedAt;

  factory UserRecord.fromRow(ResultSetRow row) {
    final map = row.assoc();
    String? strOrNull(String key) {
      final v = map[key];
      return v == null ? null : v.toString();
    }

    return UserRecord(
      id: int.parse(strOrNull('id') ?? '0'),
      fullName: strOrNull('full_name') ?? '',
      email: strOrNull('email') ?? '',
      phone: strOrNull('phone'),
      passwordHash: strOrNull('password_hash') ?? '',
      role: strOrNull('role') ?? 'customer',
      memberTier: strOrNull('member_tier') ?? 'Hollin Studio Member',
      isActive: (strOrNull('is_active') ?? '1') == '1',
      createdAt: strOrNull('created_at'),
      updatedAt: strOrNull('updated_at'),
    );
  }

  Map<String, dynamic> toPublicJson() => {
        'id': id,
        'fullName': fullName,
        'email': email,
        'phone': phone,
        'role': role,
        'memberTier': memberTier,
        'isActive': isActive,
        if (createdAt != null) 'createdAt': createdAt,
        if (updatedAt != null) 'updatedAt': updatedAt,
      };
}

/// MySQL repository for `users` using 100% parameterized queries.
class UserRepository {
  const UserRepository(this._db);

  final DatabaseService _db;

  Future<UserRecord?> findByEmail(String email) async {
    final res = await _db.execute(
      '''
      SELECT id, full_name, email, phone, password_hash, role, member_tier, is_active, created_at, updated_at
      FROM users
      WHERE email = :email
      LIMIT 1
      ''',
      {'email': email},
    );
    if (res.rows.isEmpty) return null;
    return UserRecord.fromRow(res.rows.first);
  }

  Future<UserRecord?> findById(int id) async {
    final res = await _db.execute(
      '''
      SELECT id, full_name, email, phone, password_hash, role, member_tier, is_active, created_at, updated_at
      FROM users
      WHERE id = :id
      LIMIT 1
      ''',
      {'id': id},
    );
    if (res.rows.isEmpty) return null;
    return UserRecord.fromRow(res.rows.first);
  }

  /// Registers a new customer account (`role` is ALWAYS forced server-side to `'customer'`).
  Future<UserRecord> createCustomer({
    required String fullName,
    required String email,
    required String? phone,
    required String passwordHash,
  }) async {
    final existing = await findByEmail(email);
    if (existing != null) {
      throw const ApiException(
        409,
        'An account with this email already exists.',
      );
    }

    try {
      final insertedId = await _db.withConnection<int>((conn) async {
        final result = await conn.execute(
          '''
          INSERT INTO users (full_name, email, phone, password_hash, role, member_tier, is_active)
          VALUES (:fullName, :email, :phone, :passwordHash, 'customer', 'Hollin Studio Member', TRUE)
          ''',
          {
            'fullName': fullName,
            'email': email,
            'phone': phone,
            'passwordHash': passwordHash,
          },
        );
        return result.lastInsertID.toInt();
      });
      final created = await findById(insertedId);
      if (created == null) {
        throw const ApiException(500, 'Failed to load created user profile.');
      }
      return created;
    } on ApiException {
      rethrow;
    } on MySQLServerException catch (e) {
      // Handle concurrent duplicate-email inserts (MySQL error 1062).
      if (e.errorCode == 1062) {
        throw const ApiException(
          409,
          'An account with this email already exists.',
        );
      }
      throw const ApiException(500, 'Failed to create user account.');
    } on MySQLClientException {
      throw const ApiException(503, 'Database connection unavailable.');
    }
  }

  /// Updates only user-editable profile fields (`full_name` and `phone`).
  Future<UserRecord> updateProfile({
    required int userId,
    required String fullName,
    required String? phone,
  }) async {
    await _db.execute(
      '''
      UPDATE users
      SET full_name = :fullName,
          phone = :phone
      WHERE id = :id
      ''',
      {
        'id': userId,
        'fullName': fullName,
        'phone': phone,
      },
    );
    final updated = await findById(userId);
    if (updated == null) {
      throw const ApiException(404, 'User account not found.');
    }
    return updated;
  }

  /// Records last successful login timestamp (best-effort).
  Future<void> recordLastLogin(int userId) async {
    await _db.execute(
      'UPDATE users SET last_login_at = CURRENT_TIMESTAMP WHERE id = :id',
      {'id': userId},
    );
  }

  /// Admin-only listing (never includes `password_hash`).
  Future<List<Map<String, dynamic>>> listAllUsers() async {
    final res = await _db.execute(
      '''
      SELECT id, full_name, email, phone, '' AS password_hash, role, member_tier, is_active, created_at, updated_at
      FROM users
      ORDER BY created_at DESC, id DESC
      ''',
    );
    return res.rows.map((row) => UserRecord.fromRow(row).toPublicJson()).toList();
  }
}
