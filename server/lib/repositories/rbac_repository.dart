import 'package:mysql_client_plus/exception.dart';

import '../db/database_service.dart';
import '../utils/json_response.dart';

/// Resolved RBAC access profile for an authenticated administrator request.
class AdminAccessProfile {
  const AdminAccessProfile({
    required this.userId,
    required this.roleSlug,
    required this.roleName,
    required this.permissions,
    required this.isSuperAdmin,
  });

  final int userId;
  final String roleSlug;
  final String roleName;
  final Set<String> permissions;
  final bool isSuperAdmin;

  bool hasPermission(String code) =>
      isSuperAdmin || permissions.contains(code);

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'roleSlug': roleSlug,
        'roleName': roleName,
        'isSuperAdmin': isSuperAdmin,
        'permissions': permissions.toList()..sort(),
      };
}

/// MySQL repository for `admin_roles`, `permissions`, and `role_permissions`.
///
/// Uses 100% parameterized queries. Gracefully supports legacy admin users
/// whose `users.role = 'admin'` and `users.admin_role_id` is still NULL by
/// treating them as `super_admin` until explicitly reassigned.
class RbacRepository {
  const RbacRepository(this._db);

  final DatabaseService _db;

  Future<AdminAccessProfile> resolveUserAccess(int userId) async {
    try {
      final userRes = await _db.execute(
        '''
        SELECT u.id, u.role, u.is_active, u.admin_role_id,
               r.slug AS role_slug, r.name AS role_name, r.is_active AS role_active
        FROM users u
        LEFT JOIN admin_roles r ON r.id = u.admin_role_id
        WHERE u.id = :userId
        LIMIT 1
        ''',
        {'userId': userId},
      );
      if (userRes.rows.isEmpty) {
        throw const ApiException(401, 'Account not found.');
      }
      final u = userRes.rows.first.assoc();
      final isActive = (u['is_active']?.toString() ?? '0') == '1';
      if (!isActive) {
        throw const ApiException(403, 'Account is deactivated.');
      }
      final baseRole = u['role']?.toString() ?? 'customer';
      if (baseRole != 'admin') {
        throw const ApiException(403, 'Forbidden: admin role required.');
      }

      final adminRoleIdRaw = u['admin_role_id'];
      if (adminRoleIdRaw == null) {
        // Legacy admin without explicit admin_role_id retains full access.
        final allPerms = await _fetchAllPermissionCodes();
        return AdminAccessProfile(
          userId: userId,
          roleSlug: 'super_admin',
          roleName: 'Super Administrator',
          permissions: allPerms,
          isSuperAdmin: true,
        );
      }

      final roleActive = (u['role_active']?.toString() ?? '0') == '1';
      if (!roleActive) {
        throw const ApiException(403, 'Assigned admin role is inactive.');
      }

      final roleId = int.parse(adminRoleIdRaw.toString());
      final roleSlug = u['role_slug']?.toString() ?? 'admin';
      final roleName = u['role_name']?.toString() ?? roleSlug;
      final isSuperAdmin = roleSlug == 'super_admin';

      final permRes = await _db.execute(
        '''
        SELECT p.code
        FROM role_permissions rp
        JOIN permissions p ON p.id = rp.permission_id
        WHERE rp.role_id = :roleId
        ORDER BY p.code ASC
        ''',
        {'roleId': roleId},
      );
      final perms = <String>{};
      for (final row in permRes.rows) {
        final code = row.colByName('code')?.toString();
        if (code != null && code.isNotEmpty) perms.add(code);
      }

      return AdminAccessProfile(
        userId: userId,
        roleSlug: roleSlug,
        roleName: roleName,
        permissions: perms,
        isSuperAdmin: isSuperAdmin,
      );
    } on ApiException {
      rethrow;
    } on MySQLServerException {
      throw const ApiException(500, 'Failed to resolve admin permissions.');
    } on MySQLClientException {
      throw const ApiException(503, 'Database connection unavailable.');
    }
  }

  Future<Set<String>> _fetchAllPermissionCodes() async {
    final res = await _db.execute('SELECT code FROM permissions ORDER BY code');
    final set = <String>{};
    for (final row in res.rows) {
      final code = row.colByName('code')?.toString();
      if (code != null && code.isNotEmpty) set.add(code);
    }
    return set;
  }

  Future<List<Map<String, dynamic>>> listRolesWithPermissions() async {
    final rolesRes = await _db.execute(
      '''
      SELECT r.id, r.slug, r.name, r.description, r.is_system, r.is_active,
             r.created_at, r.updated_at,
             COUNT(DISTINCT u.id) AS user_count
      FROM admin_roles r
      LEFT JOIN users u ON u.admin_role_id = r.id AND u.role = 'admin'
      GROUP BY r.id, r.slug, r.name, r.description, r.is_system, r.is_active,
               r.created_at, r.updated_at
      ORDER BY r.is_system DESC, r.id ASC
      ''',
    );
    final rpRes = await _db.execute(
      '''
      SELECT rp.role_id, p.code
      FROM role_permissions rp
      JOIN permissions p ON p.id = rp.permission_id
      ORDER BY rp.role_id ASC, p.code ASC
      ''',
    );
    final permsByRole = <int, List<String>>{};
    for (final row in rpRes.rows) {
      final m = row.assoc();
      final roleId = int.tryParse(m['role_id']?.toString() ?? '') ?? 0;
      final code = m['code']?.toString() ?? '';
      if (roleId > 0 && code.isNotEmpty) {
        (permsByRole[roleId] ??= <String>[]).add(code);
      }
    }
    return rolesRes.rows.map((row) {
      final m = row.assoc();
      final id = int.tryParse(m['id']?.toString() ?? '') ?? 0;
      return <String, dynamic>{
        'id': id,
        'slug': m['slug']?.toString() ?? '',
        'name': m['name']?.toString() ?? '',
        'description': m['description']?.toString(),
        'isSystem': (m['is_system']?.toString() ?? '0') == '1',
        'isActive': (m['is_active']?.toString() ?? '0') == '1',
        'userCount': int.tryParse(m['user_count']?.toString() ?? '0') ?? 0,
        'permissions': permsByRole[id] ?? const <String>[],
        'createdAt': m['created_at']?.toString(),
        'updatedAt': m['updated_at']?.toString(),
      };
    }).toList();
  }

  Future<List<Map<String, dynamic>>> listAllPermissions() async {
    final res = await _db.execute(
      '''
      SELECT id, code, module, name, description, created_at, updated_at
      FROM permissions
      ORDER BY module ASC, code ASC
      ''',
    );
    return res.rows.map((row) {
      final m = row.assoc();
      return <String, dynamic>{
        'id': int.tryParse(m['id']?.toString() ?? '') ?? 0,
        'code': m['code']?.toString() ?? '',
        'module': m['module']?.toString() ?? '',
        'name': m['name']?.toString() ?? '',
        'description': m['description']?.toString(),
        'createdAt': m['created_at']?.toString(),
        'updatedAt': m['updated_at']?.toString(),
      };
    }).toList();
  }
}
