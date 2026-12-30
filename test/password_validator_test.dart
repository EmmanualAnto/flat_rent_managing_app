import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flat_rent_manager/utils/error_mapper.dart';
import 'package:flat_rent_manager/utils/password_validator.dart';

void main() {
  group('PasswordValidator parity with app.assert_password()', () {
    test('rejects null, empty, blank, short, >72 UTF-8 bytes, and missing letter/digit', () {
      expect(PasswordValidator.validate(null), isNotNull);
      expect(PasswordValidator.validate(''), isNotNull);
      expect(PasswordValidator.validate('        '), isNotNull);
      expect(PasswordValidator.validate('Ab12345'), contains('at least 8'));
      expect(PasswordValidator.validate('abcdefgh'), contains('letter and one number'));
      expect(PasswordValidator.validate('12345678'), contains('letter and one number'));
      expect(PasswordValidator.validate('A1${'x' * 71}'), contains('72 bytes'));
      expect(PasswordValidator.validate('A1${'é' * 36}'), contains('72 bytes'));
    });

    test('accepts valid passwords up to 72 UTF-8 bytes and optional empty resets', () {
      expect(PasswordValidator.validate('ValidPass1'), isNull);
      expect(PasswordValidator.validate('A1${'x' * 70}'), isNull);
      expect(PasswordValidator.validate('', required: false), isNull);
      expect(PasswordValidator.validate(null, required: false), isNull);
    });
  });

  group('ErrorMapper auth hardening messages', () {
    test('maps server-side password & admin errors to friendly text', () {
      expect(
        ErrorMapper.friendly(
          const PostgrestException(
            message: 'Current password is required',
            code: '22023',
          ),
        ),
        'Enter your current password.',
      );
      expect(
        ErrorMapper.friendly(
          const PostgrestException(
            message: 'Password must be 72 bytes or fewer',
            code: '22023',
          ),
        ),
        'Password must be 72 bytes or fewer.',
      );
      expect(
        ErrorMapper.friendly(
          const PostgrestException(
            message: 'Cannot demote or disable the last active admin',
            code: '22023',
          ),
        ),
        'At least one active administrator account must remain.',
      );
    });
  });
}
