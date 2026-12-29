import '../utils/json_response.dart';

/// Strict input validation helpers for authentication and profile endpoints.
class AuthValidators {
  const AuthValidators._();

  static final RegExp _emailRegex = RegExp(
    r'^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$',
  );
  static final RegExp _phoneRegex = RegExp(r'^[0-9+\-\s()]{7,30}$');
  static final RegExp _hasLetter = RegExp(r'[A-Za-z]');
  static final RegExp _hasDigit = RegExp(r'[0-9]');

  static String requireEmail(Object? raw) {
    final value = (raw is String ? raw : '').trim().toLowerCase();
    if (value.isEmpty || value.length > 191 || !_emailRegex.hasMatch(value)) {
      throw const ApiException(400, 'Please provide a valid email address.');
    }
    return value;
  }

  static String requirePasswordForRegister(Object? raw) {
    final value = raw is String ? raw : '';
    if (value.length < 8 || value.length > 128) {
      throw const ApiException(
        400,
        'Password must be between 8 and 128 characters.',
      );
    }
    if (!_hasLetter.hasMatch(value) || !_hasDigit.hasMatch(value)) {
      throw const ApiException(
        400,
        'Password must contain at least one letter and one number.',
      );
    }
    return value;
  }

  static String requirePasswordForLogin(Object? raw) {
    final value = raw is String ? raw : '';
    if (value.isEmpty || value.length > 128) {
      throw const ApiException(400, 'Password is required.');
    }
    return value;
  }

  static String requireFullName(Object? raw) {
    final value = (raw is String ? raw : '').trim();
    if (value.length < 2 || value.length > 120) {
      throw const ApiException(
        400,
        'Full name must be between 2 and 120 characters.',
      );
    }
    return value;
  }

  static String? optionalPhone(Object? raw) {
    if (raw == null) return null;
    if (raw is! String) {
      throw const ApiException(400, 'Phone number must be text.');
    }
    final value = raw.trim();
    if (value.isEmpty) return null;
    if (!_phoneRegex.hasMatch(value)) {
      throw const ApiException(400, 'Please provide a valid phone number.');
    }
    return value;
  }
}
