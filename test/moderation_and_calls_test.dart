import 'package:ekip_chat/models/models.dart';
import 'package:ekip_chat/services/call_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('NSFW & moderation payload/model fields', () {
    test('DecryptedPayload serializes and deserializes isNsfw flag', () {
      const nsfwPayload = DecryptedPayload(
        text: '',
        storagePath: 'conv/123.enc',
        isNsfw: true,
      );
      final encoded = nsfwPayload.toJson();
      expect(encoded['is_nsfw'], isTrue);

      final decoded = DecryptedPayload.fromJson(encoded);
      expect(decoded.isNsfw, isTrue);

      const safePayload = DecryptedPayload(text: 'Merhaba');
      expect(safePayload.toJson().containsKey('is_nsfw'), isFalse);
      expect(DecryptedPayload.fromJson(safePayload.toJson()).isNsfw, isFalse);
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

    test('ConversationItem preserves nsfwFilterEnabled and clearLastMessage', () {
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
        nsfwFilterEnabled: false,
        currentEpoch: 1,
        createdBy: 'u1',
        createdAt: DateTime.utc(2026, 12, 14),
        updatedAt: DateTime.utc(2026, 12, 14),
        lastMessage: baseMsg,
      );

      final locked = conv.copyWith(nsfwFilterEnabled: true);
      expect(locked.nsfwFilterEnabled, isTrue);
      expect(locked.lastMessage?.id, equals('m1'));

      final cleared = locked.copyWith(clearLastMessage: true);
      expect(cleared.lastMessage, isNull);
    });
  });

  group('CallPhase enum', () {
    test('includes ended phase for remote hangup state', () {
      expect(CallPhase.values, contains(CallPhase.ended));
    });
  });
}
