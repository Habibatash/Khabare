import 'package:flutter_test/flutter_test.dart';
import 'package:khabare/services/contact_discovery.dart';

void main() {
  group('Contact phone normalization', () {
    test('keeps international country codes', () {
      expect(
        ContactDiscoveryService.normalizePhone('+93 70 125 6800'),
        '93701256800',
      );
      expect(
        ContactDiscoveryService.normalizePhone('0093 70 125 6800'),
        '93701256800',
      );
    });

    test('normalizes Afghan national numbers to the default +93 prefix', () {
      expect(
        ContactDiscoveryService.normalizePhone('070 125 6800'),
        '93701256800',
      );
      expect(
        ContactDiscoveryService.normalizePhone('701 256 800'),
        '93701256800',
      );
    });

    test('rejects too-short and too-long phone numbers', () {
      expect(ContactDiscoveryService.normalizePhone('123'), isEmpty);
      expect(ContactDiscoveryService.normalizePhone('12345678901234567'), isEmpty);
    });
  });
}
