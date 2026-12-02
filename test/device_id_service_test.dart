import 'package:ekip_chat/services/device_id_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DeviceIdService hashing', () {
    test('produces deterministic SHA-256 hash independent of case/whitespace', () {
      final h1 = DeviceIdService.hashNativeId('android', ' ABC123DEF456 ');
      final h2 = DeviceIdService.hashNativeId('android', 'abc123def456');
      final h3 = DeviceIdService.hashNativeId('ios', 'abc123def456');

      expect(h1, equals(h2));
      expect(h1.length, 64);
      expect(h1, isNot(equals(h3)));
    });
  });
}
