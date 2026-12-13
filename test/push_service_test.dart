import 'package:ekip_chat/services/push_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PushService token validation', () {
    test('accepts realistic FCM tokens and trims outer whitespace', () {
      const token = 'dQw4w9WgXcQ:APA91bHun4MxP5egoKMwt2KZFBaFUH-1RYqx_demoToken12345';
      expect(PushService.isValidToken(token), isTrue);
      expect(PushService.isValidToken('  $token\n'), isTrue);
    });

    test('rejects null, empty, too short, too long, or whitespace tokens', () {
      expect(PushService.isValidToken(null), isFalse);
      expect(PushService.isValidToken(''), isFalse);
      expect(PushService.isValidToken('   '), isFalse);
      expect(PushService.isValidToken('short-token'), isFalse);
      expect(PushService.isValidToken('a' * 513), isFalse);
      expect(
        PushService.isValidToken('dQw4w9WgXcQ:APA91b invalid whitespace token 123'),
        isFalse,
      );
      expect(
        PushService.isValidToken('dQw4w9WgXcQ:APA91bLine\nBreakToken1234567890'),
        isFalse,
      );
    });
  });
}
