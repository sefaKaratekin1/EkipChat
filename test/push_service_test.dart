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

  group('PushService Web Push subscription validation', () {
    test('accepts valid HTTPS Web Push subscription and rejects invalid inputs', () {
      expect(
        PushService.isValidWebPushSubscription(
          endpoint: 'https://web.push.apple.com/QABCD1234567890abcdef',
          p256dh: 'BOr7f5k1X_demoP256dhPublicKeyBase64UrlEncodedValue1234567890',
          auth: 'demoAuthSecretBase64Url',
        ),
        isTrue,
      );

      expect(
        PushService.isValidWebPushSubscription(
          endpoint: 'http://web.push.apple.com/insecure-http-endpoint',
          p256dh: 'BOr7f5k1X_demoP256dhPublicKeyBase64UrlEncodedValue1234567890',
          auth: 'demoAuthSecretBase64Url',
        ),
        isFalse,
      );

      expect(
        PushService.isValidWebPushSubscription(
          endpoint: 'https://fcm.googleapis.com/fcm/send/validEndpointTokenHere',
          p256dh: 'too-short',
          auth: 'demoAuthSecretBase64Url',
        ),
        isFalse,
      );

      expect(
        PushService.isValidWebPushSubscription(
          endpoint: 'https://fcm.googleapis.com/fcm/send/validEndpointTokenHere',
          p256dh: 'BOr7f5k1X_demoP256dhPublicKeyBase64UrlEncodedValue1234567890',
          auth: 'short',
        ),
        isFalse,
      );
    });
  });
}
