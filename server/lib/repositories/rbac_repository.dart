import 'package:mysql_client_plus/exception.dart';
import 'package:mysql_client_plus/mysql_client_plus.dart';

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
      final isSuperAdmin = roleSlug == 'super_admin' || roleSlug == 'owner';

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

  /// Ensures the 6 requested business roles exist cleanly without touching existing rows,
  /// and seeds practical `role_permissions` ONLY for standard roles that currently have 0 rows.
  Future<void> ensureStandardRoles() async {
    const roles = [
      ('owner', 'Owner', 'Full unrestricted access including Raw JSON, security, and role management.'),
      ('administrator', 'Administrator', 'Full operational access across catalog, orders, customers, and marketing.'),
      ('store_manager', 'Store Manager', 'Manages products, categories, promos, orders, and reviews.'),
      ('inventory_manager', 'Inventory Manager', 'Manages stock levels, variants, restocks, and low-stock alerts.'),
      ('order_manager', 'Order Manager', 'Processes orders, shipping, returns, and refunds.'),
      ('customer_support', 'Customer Support', 'Views orders, handles customer profiles, reviews, and return inquiries.'),
    ];
    for (final (slug, name, desc) in roles) {
      await _db.execute(
        '''
        INSERT IGNORE INTO admin_roles (slug, name, description, is_system, is_active)
        VALUES (:slug, :name, :desc, 1, 1)
        ''',
        {'slug': slug, 'name': name, 'desc': desc},
      );
    }

    const defaultRolePermissions = <String, List<String>?>{
      // null means grant all permissions from `permissions`.
      'owner': null,
      'administrator': null,
      'store_manager': [
        'dashboard.read',
        'analytics.read',
        'products.read',
        'products.write',
        'categories.read',
        'categories.write',
        'orders.read',
        'orders.write',
        'reviews.read',
        'reviews.write',
        'coupons.read',
        'coupons.write',
        'banners.read',
        'banners.write',
        'customers.read',
        'notifications.read',
        'notifications.write',
      ],
      'inventory_manager': [
        'dashboard.read',
        'products.read',
        'categories.read',
        'inventory.read',
        'inventory.write',
      ],
      'order_manager': [
        'dashboard.read',
        'orders.read',
        'orders.write',
        'shipping.read',
        'shipping.write',
        'payments.read',
        'payments.write',
        'returns.read',
        'returns.write',
        'customers.read',
      ],
      'customer_support': [
        'dashboard.read',
        'orders.read',
        'customers.read',
        'reviews.read',
        'reviews.write',
        'returns.read',
      ],
    };

    for (final entry in defaultRolePermissions.entries) {
      final roleRes = await _db.execute(
        'SELECT id FROM admin_roles WHERE slug = :slug LIMIT 1',
        {'slug': entry.key},
      );
      if (roleRes.rows.isEmpty) continue;
      final roleId = int.tryParse(roleRes.rows.first.colByName('id')?.toString() ?? '') ?? 0;
      if (roleId <= 0) continue;

      final countRes = await _db.execute(
        'SELECT COUNT(*) AS cnt FROM role_permissions WHERE role_id = :roleId',
        {'roleId': roleId},
      );
      final existingCount = int.tryParse(countRes.rows.first.colByName('cnt')?.toString() ?? '0') ?? 0;
      if (existingCount > 0) continue;

      final codes = entry.value;
      if (codes == null) {
        await _db.execute(
          '''
          INSERT IGNORE INTO role_permissions (role_id, permission_id)
          SELECT :roleId, p.id FROM permissions p
          ''',
          {'roleId': roleId},
        );
      } else if (codes.isNotEmpty) {
        final params = <String, dynamic>{'roleId': roleId};
        final placeholders = <String>[];
        for (var i = 0; i < codes.length; i++) {
          final key = 'p$i';
          placeholders.add(':$key');
          params[key] = codes[i];
        }
        await _db.execute(
          '''
          INSERT IGNORE INTO role_permissions (role_id, permission_id)
          SELECT :roleId, p.id
          FROM permissions p
          WHERE p.code IN (${placeholders.join(', ')})
          ''',
          params,
        );
      }
    }
  }

  Future<Map<String, dynamic>> createRole({
    required String slug,
    required String name,
    String? description,
    List<String> permissionCodes = const [],
  }) async {
    final cleanSlug = slug.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]+'), '_');
    if (cleanSlug.length < 2 || name.trim().length < 2) {
      throw const ApiException(400, 'Role name and slug are required.');
    }
    try {
      final roleId = await _db.transactional<int>((conn) async {
        final ins = await conn.execute(
          '''
          INSERT INTO admin_roles (slug, name, description, is_system, is_active)
          VALUES (:slug, :name, :desc, 0, 1)
          ''',
          {'slug': cleanSlug, 'name': name.trim(), 'desc': description?.trim()},
        );
        final createdId = ins.lastInsertID.toInt();
        if (permissionCodes.isNotEmpty) {
          await _replaceRolePermissionsTx(conn, createdId, permissionCodes);
        }
        return createdId;
      });
      final all = await listRolesWithPermissions();
      return all.firstWhere((r) => r['id'] == roleId);
    } on ApiException {
      rethrow;
    } on MySQLServerException catch (e) {
      if (e.errorCode == 1062) {
        throw const ApiException(409, 'A role with that slug already exists.');
      }
      throw const ApiException(500, 'Failed to create role.');
    }
  }

  Future<void> _replaceRolePermissionsTx(
    MySQLConnection conn,
    int roleId,
    List<String> permissionCodes,
  ) async {
    await conn.execute(
      'DELETE FROM role_permissions WHERE role_id = :roleId',
      {'roleId': roleId},
    );
    final cleanCodes = permissionCodes.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
    for (final code in cleanCodes) {
      final pRes = await conn.execute(
        'SELECT id FROM permissions WHERE code = :code LIMIT 1',
        {'code': code},
      );
      if (pRes.rows.isEmpty) continue;
      final permId = int.parse(pRes.rows.first.colByName('id').toString());
      await conn.execute(
        'INSERT IGNORE INTO role_permissions (role_id, permission_id) VALUES (:roleId, :permId)',
        {'roleId': roleId, 'permId': permId},
      );
    }
  }

  Future<void> updateRolePermissions({
    required int roleId,
    required List<String> permissionCodes,
  }) async {
    try {
      await _db.transactional<void>((conn) async {
        final roleRes = await conn.execute(
          'SELECT id, slug FROM admin_roles WHERE id = :id LIMIT 1 FOR UPDATE',
          {'id': roleId},
        );
        if (roleRes.rows.isEmpty) {
          throw const ApiException(404, 'Role not found.');
        }
        final slug = roleRes.rows.first.colByName('slug')?.toString() ?? '';
        if (slug == 'owner' || slug == 'super_admin') {
          throw const ApiException(409, 'Owner / Super Administrator always retains full permissions.');
        }
        await _replaceRolePermissionsTx(conn, roleId, permissionCodes);
      });
    } on ApiException {
      rethrow;
    } on MySQLServerException {
      throw const ApiException(500, 'Failed to update role permissions.');
    }
  }

  Future<List<Map<String, dynamic>>> listAdminUsers() async {
    final res = await _db.execute(
      '''
      SELECT u.id, u.full_name, u.email, u.is_active, u.admin_role_id,
             COALESCE(r.slug, 'super_admin') AS role_slug,
             COALESCE(r.name, 'Super Administrator') AS role_name,
             u.last_login_at, u.created_at
      FROM users u
      LEFT JOIN admin_roles r ON r.id = u.admin_role_id
      WHERE u.role = 'admin'
      ORDER BY u.id ASC
      ''',
    );
    return [
      for (final row in res.rows)
        {
          'id': int.tryParse(row.colByName('id')?.toString() ?? '0') ?? 0,
          'fullName': row.colByName('full_name')?.toString() ?? '',
          'email': row.colByName('email')?.toString() ?? '',
          'isActive': row.colByName('is_active')?.toString() == '1',
          'adminRoleId': row.colByName('admin_role_id') == null
              ? null
              : int.tryParse(row.colByName('admin_role_id').toString()),
          'roleSlug': row.colByName('role_slug')?.toString() ?? 'super_admin',
          'roleName': row.colByName('role_name')?.toString() ?? 'Super Administrator',
          'lastLoginAt': row.colByName('last_login_at')?.toString(),
          'createdAt': row.colByName('created_at')?.toString(),
        },
    ];
  }

  /// Assigns an admin role to an admin user while strictly protecting the last owner account.
  Future<void> assignAdminRole({
    required int targetUserId,
    required int newRoleId,
  }) async {
    try {
      await _db.transactional<void>((conn) async {
        // Single-table FOR UPDATE avoids mysql_client_plus 0.2.0 JOIN+FOR UPDATE deadlock crash.
        final targetRes = await conn.execute(
          '''
          SELECT id, role, is_active, admin_role_id
          FROM users
          WHERE id = :uid AND role = 'admin'
          LIMIT 1
          FOR UPDATE
          ''',
          {'uid': targetUserId},
        );
        if (targetRes.rows.isEmpty) {
          throw const ApiException(404, 'Admin user not found.');
        }
        final targetRow = targetRes.rows.first.assoc();
        final currentRoleIdRaw = targetRow['admin_role_id'];
        var currentSlug = 'super_admin';
        if (currentRoleIdRaw != null) {
          final curRoleId = int.tryParse(currentRoleIdRaw.toString()) ?? 0;
          final curRoleRes = await conn.execute(
            'SELECT slug FROM admin_roles WHERE id = :id LIMIT 1',
            {'id': curRoleId},
          );
          if (curRoleRes.rows.isNotEmpty) {
            currentSlug = curRoleRes.rows.first.colByName('slug')?.toString() ?? '';
          } else {
            currentSlug = '';
          }
        }

        final newRoleRes = await conn.execute(
          'SELECT id, slug FROM admin_roles WHERE id = :id AND is_active = 1 LIMIT 1',
          {'id': newRoleId},
        );
        if (newRoleRes.rows.isEmpty) {
          throw const ApiException(404, 'Target role not found or inactive.');
        }
        final newSlug = newRoleRes.rows.first.colByName('slug')?.toString() ?? '';

        final wasOwner = currentSlug == 'owner' || currentSlug == 'super_admin';
        final staysOwner = newSlug == 'owner' || newSlug == 'super_admin';
        if (wasOwner && !staysOwner) {
          final ownerRolesRes = await conn.execute(
            "SELECT id FROM admin_roles WHERE slug IN ('owner', 'super_admin')",
          );
          final ownerRoleIds = <int>{};
          for (final row in ownerRolesRes.rows) {
            final rid = int.tryParse(row.colByName('id')?.toString() ?? '');
            if (rid != null) ownerRoleIds.add(rid);
          }

          final activeAdminsRes = await conn.execute(
            '''
            SELECT id, admin_role_id
            FROM users
            WHERE role = 'admin' AND is_active = 1
            FOR UPDATE
            ''',
          );
          var ownerCount = 0;
          for (final row in activeAdminsRes.rows) {
            final ridRaw = row.colByName('admin_role_id');
            if (ridRaw == null) {
              ownerCount++;
            } else {
              final rid = int.tryParse(ridRaw.toString());
              if (rid != null && ownerRoleIds.contains(rid)) {
                ownerCount++;
              }
            }
          }
          if (ownerCount <= 1) {
            throw const ApiException(409, 'Cannot demote the last active Owner / Super Administrator account.');
          }
        }

        await conn.execute(
          'UPDATE users SET admin_role_id = :roleId WHERE id = :uid',
          {'roleId': newRoleId, 'uid': targetUserId},
        );
      });
    } on ApiException {
      rethrow;
    } on MySQLServerException {
      throw const ApiException(500, 'Failed to assign admin role.');
    }
  }
}
