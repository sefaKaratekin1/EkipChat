import 'package:ekip_chat/models/models.dart';
import 'package:ekip_chat/services/call_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Moderation & message payload/model fields', () {
    test('DecryptedPayload serializes and deserializes fields cleanly', () {
      const mediaPayload = DecryptedPayload(
        text: 'Fotoğraf',
        storagePath: 'conv/123.enc',
        mimeType: 'image/jpeg',
      );
      final encoded = mediaPayload.toJson();
      expect(encoded['storage_path'], equals('conv/123.enc'));
      expect(encoded['mime_type'], equals('image/jpeg'));

      final decoded = DecryptedPayload.fromJson(encoded);
      expect(decoded.text, equals('Fotoğraf'));
      expect(decoded.storagePath, equals('conv/123.enc'));
    });

    test('ChatMessage parses deleted_by_admin and supports copyWith', () {
      final msg = ChatMessage.fromMap({
        'id': 'm1',
        'conversation_id': 'c1',
        'sender_id': 'u1',
        'is_deleted': true,
        'deleted_by_admin': true,
        'created_at': '2026-12-14T19:00:00Z',
      });
      expect(msg.isDeleted, isTrue);
      expect(msg.deletedByAdmin, isTrue);

      final copied = msg.copyWith(deletedByAdmin: false);
      expect(copied.deletedByAdmin, isFalse);
      expect(copied.isDeleted, isTrue);
    });

    test('ConversationItem preserves profanityFilterEnabled and clearLastMessage', () {
      final baseMsg = ChatMessage.fromMap({
        'id': 'm1',
        'conversation_id': 'c1',
        'sender_id': 'u1',
        'created_at': '2026-12-14T19:00:00Z',
      });
      final conv = ConversationItem(
        id: 'c1',
        isGroup: true,
        title: 'Test Grup',
        description: '',
        avatarColor: '#007AFF',
        profanityFilterEnabled: false,
        currentEpoch: 1,
        createdBy: 'u1',
        createdAt: DateTime.utc(2026, 12, 14),
        updatedAt: DateTime.utc(2026, 12, 14),
        lastMessage: baseMsg,
      );

      final locked = conv.copyWith(profanityFilterEnabled: true);
      expect(locked.profanityFilterEnabled, isTrue);
      expect(locked.lastMessage?.id, equals('m1'));

      final cleared = locked.copyWith(clearLastMessage: true);
      expect(cleared.lastMessage, isNull);
    });
  });

  group('CallPhase enum & HD video bitrate SDP boosting', () {
    test('includes ended phase for remote hangup state', () {
      expect(CallPhase.values, contains(CallPhase.ended));
    });

    test('boostVideoSdpBitrate raises video bandwidth for 1-to-1 and group without touching audio or RTX', () {
      const sampleSdp = 'v=0\r\n'
          'm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n'
          'c=IN IP4 0.0.0.0\r\n'
          'a=fmtp:111 minptime=10;useinbandfec=1\r\n'
          'm=video 9 UDP/TLS/RTP/SAVPF 96 97\r\n'
          'c=IN IP4 0.0.0.0\r\n'
          'a=fmtp:96 level-asymmetry-allowed=1\r\n'
          'a=fmtp:97 apt=96\r\n';

      final boostedDirect =
          CallService.boostVideoSdpBitrate(sampleSdp, isGroup: false);
      expect(boostedDirect, contains('m=audio 9 UDP/TLS/RTP/SAVPF 111\r\nc=IN IP4 0.0.0.0\r\na=fmtp:111 minptime=10;useinbandfec=1\r\n'));
      expect(boostedDirect, contains('c=IN IP4 0.0.0.0\r\nb=AS:2500\r\n'));
      expect(boostedDirect, contains('a=fmtp:96 level-asymmetry-allowed=1;x-google-start-bitrate=1200;x-google-min-bitrate=450;x-google-max-bitrate=2500'));
      expect(boostedDirect, contains('a=fmtp:97 apt=96\r\n'));

      final boostedGroup =
          CallService.boostVideoSdpBitrate(sampleSdp, isGroup: true);
      expect(boostedGroup, contains('b=AS:1000\r\n'));
      expect(boostedGroup, contains('x-google-start-bitrate=600;x-google-min-bitrate=200;x-google-max-bitrate=1000'));
    });
  });
}
