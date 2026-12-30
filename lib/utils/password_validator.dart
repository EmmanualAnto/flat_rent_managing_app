import 'dart:convert';

/// Shared client-side password validation matching PostgreSQL
/// `app.assert_password()` (minimum 8 characters, at least one letter and one
/// number, non-blank, and at most 72 UTF-8 bytes to respect bcrypt's limit).
///
/// Only applied when creating, changing, or resetting passwords — never on
/// login, so existing legacy passwords remain usable until rotated.
class PasswordValidator {
  static const int minChars = 8;
  static const int maxBytes = 72;
  static const String helperText =
      'Min 8 characters, including a letter and a number (max 72 bytes)';

  static final RegExp _hasLetter = RegExp(r'[A-Za-z]');
  static final RegExp _hasDigit = RegExp(r'[0-9]');

  /// Returns a customer-friendly validation error, or `null` when valid.
  static String? validate(String? value, {bool required = true}) {
    if (value == null || value.isEmpty) {
      return required ? 'Password is required.' : null;
    }
    if (value.trim().isEmpty) {
      return 'Password cannot be blank.';
    }
    if (value.length < minChars) {
      return 'Password must be at least $minChars characters.';
    }
    if (utf8.encode(value).length > maxBytes) {
      return 'Password must be $maxBytes bytes or fewer.';
    }
    if (!_hasLetter.hasMatch(value) || !_hasDigit.hasMatch(value)) {
      return 'Password must include at least one letter and one number.';
    }
    return null;
  }
}
