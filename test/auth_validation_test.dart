import 'package:flutter_test/flutter_test.dart';
import 'package:khabare/services/auth_validation.dart';

void main() {
  group('Email OTP validation', () {
    test('accepts six-digit codes', () {
      expect(isValidEmailOtp('123456'), isTrue);
    });
    test('accepts eight-digit codes', () {
      expect(isValidEmailOtp('86687149'), isTrue);
    });
    test('rejects malformed and non-numeric codes', () {
      expect(isValidEmailOtp('12345'), isFalse);
      expect(isValidEmailOtp('1234567'), isFalse);
      expect(isValidEmailOtp('12A456'), isFalse);
      expect(isValidEmailOtp('123456789'), isFalse);
    });
  });
  group('Profile search query validation', () {
    test('requires at least three characters', () {
      expect(isValidProfileSearchQuery(''), isFalse);
      expect(isValidProfileSearchQuery('ab'), isFalse);
      expect(isValidProfileSearchQuery('abc'), isTrue);
      expect(isValidProfileSearchQuery('  123  '), isTrue);
    });
  });
}
