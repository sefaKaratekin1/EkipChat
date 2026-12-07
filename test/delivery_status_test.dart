import 'package:ekip_chat/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ConversationItem.deliveryStatusFor', () {
    final msgTime = DateTime.utc(2026, 12, 7, 12, 0, 0);

    ChatMessage makeMsg() => ChatMessage(
          id: 'm1',
          conversationId: 'c1',
          senderId: 'me',
          epoch: 1,
          messageType: 'text',
          ciphertext: 'ct',
          nonce: 'n',
          msgSalt: 's',
          signature: 'sig',
          replyToId: null,
          editedAt: null,
          isDeleted: false,
          createdAt: msgTime,
        );

    ConversationItem makeConv(List<ConversationMember> members) =>
        ConversationItem(
          id: 'c1',
          isGroup: members.length > 2,
          title: members.length > 2 ? 'Grup' : null,
          description: '',
          avatarColor: '#007AFF',
          currentEpoch: 1,
          createdBy: 'me',
          createdAt: msgTime.subtract(const Duration(hours: 1)),
          updatedAt: msgTime,
          members: members,
        );

    test('1-to-1 DM transitions: sent -> delivered -> read', () {
      final msg = makeMsg();

      final sentConv = makeConv([
        ConversationMember(
          conversationId: 'c1',
          userId: 'me',
          role: 'admin',
          lastReadAt: msgTime,
          lastDeliveredAt: msgTime,
        ),
        ConversationMember(
          conversationId: 'c1',
          userId: 'peer',
          role: 'admin',
          lastReadAt: msgTime.subtract(const Duration(minutes: 5)),
          lastDeliveredAt: msgTime.subtract(const Duration(minutes: 2)),
        ),
      ]);
      expect(sentConv.deliveryStatusFor(msg, 'me'), MessageDeliveryStatus.sent);

      final deliveredConv = makeConv([
        sentConv.members[0],
        sentConv.members[1].copyWith(
          lastDeliveredAt: msgTime.add(const Duration(seconds: 1)),
        ),
      ]);
      expect(
        deliveredConv.deliveryStatusFor(msg, 'me'),
        MessageDeliveryStatus.delivered,
      );

      final readConv = makeConv([
        sentConv.members[0],
        sentConv.members[1].copyWith(
          lastReadAt: msgTime.add(const Duration(seconds: 2)),
          lastDeliveredAt: msgTime.add(const Duration(seconds: 2)),
        ),
      ]);
      expect(readConv.deliveryStatusFor(msg, 'me'), MessageDeliveryStatus.read);
    });

    test('Group chat requires all others to read for read status', () {
      final msg = makeMsg();
      final me = ConversationMember(
        conversationId: 'c1',
        userId: 'me',
        role: 'admin',
        lastReadAt: msgTime,
        lastDeliveredAt: msgTime,
      );
      final u2Read = ConversationMember(
        conversationId: 'c1',
        userId: 'u2',
        role: 'member',
        lastReadAt: msgTime.add(const Duration(seconds: 5)),
        lastDeliveredAt: msgTime.add(const Duration(seconds: 5)),
      );
      final u3Unread = ConversationMember(
        conversationId: 'c1',
        userId: 'u3',
        role: 'member',
        lastReadAt: msgTime.subtract(const Duration(minutes: 10)),
        lastDeliveredAt: msgTime.subtract(const Duration(minutes: 10)),
      );

      final partialRead = makeConv([me, u2Read, u3Unread]);
      expect(
        partialRead.deliveryStatusFor(msg, 'me'),
        MessageDeliveryStatus.delivered,
      );

      final allRead = makeConv([
        me,
        u2Read,
        u3Unread.copyWith(lastReadAt: msgTime.add(const Duration(seconds: 10))),
      ]);
      expect(allRead.deliveryStatusFor(msg, 'me'), MessageDeliveryStatus.read);
    });
  });
}
