/// Authenticated user profile returned by `/api/auth/*` endpoints.
/// Never contains `passwordHash`.
class AuthUser {
  const AuthUser({
    required this.id,
    required this.fullName,
    required this.email,
    required this.role,
    required this.memberTier,
    this.phone,
  });

  final int id;
  final String fullName;
  final String email;
  final String? phone;
  final String role;
  final String memberTier;

  bool get isAdmin => role == 'admin';

  factory AuthUser.fromJson(Map<String, dynamic> j) => AuthUser(
        id: (j['id'] as num?)?.toInt() ?? 0,
        fullName: j['fullName'] as String? ?? '',
        email: j['email'] as String? ?? '',
        phone: j['phone'] as String?,
        role: j['role'] as String? ?? 'customer',
        memberTier: j['memberTier'] as String? ?? 'Hollin Studio Member',
      );
}

class AuthSession {
  const AuthSession({
    required this.token,
    required this.expiresInSeconds,
    required this.user,
  });

  final String token;
  final int expiresInSeconds;
  final AuthUser user;
}
