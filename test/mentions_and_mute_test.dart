import 'package:ekip_chat/models/models.dart';
import 'package:ekip_chat/services/chat_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  ConversationMember makeMember(String uid, String username) {
    return ConversationMember(
      conversationId: 'conv-1',
      userId: uid,
      role: 'member',
      lastReadAt: DateTime.utc(2026, 12, 15),
      profile: UserProfile(
        id: uid,
        username: username,
        displayName: username,
        bio: '',
        avatarColor: '#007AFF',
        identityDhPub: 'dh',
        identitySignPub: 'sign',
        lastSeenAt: DateTime.utc(2026, 12, 15),
      ),
    );
  }

  group('Group mute and @mention tagging', () {
    test('extracts individual @username and @herkes mentions accurately', () {
      final members = [
        makeMember('u-1', 'sefa'),
        makeMember('u-2', 'osman'),
        makeMember('u-3', 'afsin'),
      ];

      expect(
        ChatService.extractMentionedUserIds(
          'Selam @osman bir bakar mısın?',
          members,
          excludeUserId: 'u-1',
        ),
        equals(['u-2']),
      );

      expect(
        ChatService.extractMentionedUserIds(
          '@Osman, @afsin ve @sefa toplantıya!',
          members,
          excludeUserId: 'u-1',
        ),
        unorderedEquals(['u-2', 'u-3']),
      );

      expect(
        ChatService.extractMentionedUserIds(
          'Arkadaşlar @herkes baksın lütfen',
          members,
          excludeUserId: 'u-1',
        ),
        unorderedEquals(['u-2', 'u-3']),
      );

      expect(
        ChatService.extractMentionedUserIds(
          'mail@osman.com veya @bilinmeyen eşleşmemeli',
          members,
          excludeUserId: 'u-1',
        ),
        isEmpty,
      );
    });

    test('computes ConversationMember.isMuted and ConversationItem.amIMuted', () {
      final mutedMember = ConversationMember.fromMap({
        'conversation_id': 'c-1',
        'user_id': 'u-1',
        'role': 'member',
        'last_read_at': '2026-12-15T10:00:00Z',
        'muted_until': DateTime.now()
            .toUtc()
            .add(const Duration(hours: 2))
            .toIso8601String(),
      });
      final expiredMember = ConversationMember.fromMap({
        'conversation_id': 'c-1',
        'user_id': 'u-2',
        'role': 'member',
        'last_read_at': '2026-12-15T10:00:00Z',
        'muted_until': DateTime.now()
            .toUtc()
            .subtract(const Duration(minutes: 5))
            .toIso8601String(),
      });

      expect(mutedMember.isMuted, isTrue);
      expect(expiredMember.isMuted, isFalse);

      final conv = ConversationItem(
        id: 'c-1',
        isGroup: true,
        title: 'Ekip',
        description: '',
        avatarColor: '#007AFF',
        currentEpoch: 1,
        createdBy: 'u-1',
        createdAt: DateTime.utc(2026, 12, 15),
        updatedAt: DateTime.utc(2026, 12, 15),
        members: [mutedMember, expiredMember],
        unreadCount: 4,
        unreadMentionCount: 1,
      );

      expect(conv.amIMuted('u-1'), isTrue);
      expect(conv.amIMuted('u-2'), isFalse);
      expect(conv.unreadMentionCount, equals(1));
    });
  });
}
