import 'package:ekip_chat/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Support tickets, categories, and moderator badges', () {
    test('maps ticket category prefixes cleanly', () {
      expect(TicketCategory.webAccount.dbValue, equals('web_account'));
      expect(TicketCategory.webAccount.label, equals('Web Hesap Oluşturma'));
      expect(
        TicketCategory.webAccount.prefixBadge,
        equals('[Web Hesap Oluşturma]'),
      );
      expect(TicketCategory.connection.prefixBadge, equals('[Bağlantı]'));
      expect(TicketCategory.other.prefixBadge, equals('[Diğer]'));

      expect(
        TicketCategory.fromDb('web_account'),
        equals(TicketCategory.webAccount),
      );
      expect(
        TicketCategory.fromDb('password_reset'),
        equals(TicketCategory.passwordReset),
      );
      expect(
        TicketCategory.passwordReset.prefixBadge,
        equals('[Şifre Sıfırlama]'),
      );
      expect(
        TicketCategory.fromDb('connection'),
        equals(TicketCategory.connection),
      );
      expect(
        TicketCategory.fromDb('unknown_prefix'),
        equals(TicketCategory.other),
      );
    });

    test('parses group avatar, settings flags, and member hide timestamps', () {
      final member = ConversationMember.fromMap({
        'conversation_id': 'c-1',
        'user_id': 'u-1',
        'role': 'member',
        'last_read_at': '2026-12-15T10:00:00Z',
        'hidden_at': '2026-12-15T11:00:00Z',
        'cleared_before_at': '2026-12-15T11:00:00Z',
      });
      expect(member.hiddenAt, isNotNull);
      expect(member.clearedBeforeAt, isNotNull);
      expect(member.copyWith(clearHiddenAt: true).hiddenAt, isNull);

      final group = ConversationItem(
        id: 'c-1',
        isGroup: true,
        title: 'Ekip',
        description: 'Açıklama',
        avatarColor: '#007AFF',
        avatarUrl: 'https://example.com/group.jpg',
        allowMemberNameEdit: true,
        allowMemberDescEdit: false,
        allowMemberAvatarEdit: true,
        allowMemberAddUsers: true,
        currentEpoch: 2,
        createdBy: 'u-1',
        createdAt: DateTime.utc(2026, 12, 15),
        updatedAt: DateTime.utc(2026, 12, 15),
      );
      expect(group.displayAvatarUrl('u-2'), equals('https://example.com/group.jpg'));
      expect(group.allowMemberNameEdit, isTrue);
      expect(group.allowMemberDescEdit, isFalse);
      expect(group.allowMemberAvatarEdit, isTrue);
      expect(group.allowMemberAddUsers, isTrue);
      expect(group.copyWith(clearAvatarUrl: true).displayAvatarUrl('u-2'), isNull);
    });

    test('parses SupportTicket and SupportTicketMessage from RPC JSON', () {
      final ticket = SupportTicket.fromMap({
        'id': 't-1',
        'ticket_number': 4,
        'ticket_code': 'TKT-0004',
        'category': 'web_account',
        'status': 'answered',
        'subject': 'Web hesabı istiyorum',
        'description': 'iOS ana ekrandan gireceğim.',
        'requested_username': 'ali_can',
        'contact_name': 'Ali',
        'created_at': '2026-12-13T20:00:00Z',
        'updated_at': '2026-12-13T20:05:00Z',
        'messages': [
          {
            'id': 'm-1',
            'sender_name': 'Sefa',
            'is_mod_reply': true,
            'body': 'Davet kodunuz: EKIP-ABCD1234',
            'created_at': '2026-12-13T20:05:00Z',
          },
        ],
      });

      expect(ticket.ticketCode, equals('TKT-0004'));
      expect(ticket.category, equals(TicketCategory.webAccount));
      expect(ticket.statusLabel, equals('Yanıtlandı'));
      expect(ticket.requestedUsername, equals('ali_can'));
      expect(ticket.messages.length, equals(1));
      expect(ticket.messages.first.isModReply, isTrue);
      expect(ticket.messages.first.senderName, equals('Sefa'));
      expect(ticket.lastResponderModName, equals('Sefa'));
      expect(
        ticket.modAnsweredBannerText,
        equals('Ticketiniz Sefa tarafından yanıtlandı'),
      );

      final unanswered = SupportTicket.fromMap({
        'id': 't-2',
        'ticket_number': 5,
        'ticket_code': 'TKT-0005',
        'category': 'connection',
        'status': 'open',
        'subject': 'Bağlantı',
        'description': 'Test açıklaması',
        'contact_name': 'Mehmet',
        'created_at': '2026-12-13T20:00:00Z',
        'updated_at': '2026-12-13T20:00:00Z',
        'messages': [],
      });
      expect(unanswered.lastResponderModName, isNull);
      expect(unanswered.modAnsweredBannerText, isNull);
    });

    test('parses and preserves UserProfile.isModerator', () {
      final mod = UserProfile.fromMap({
        'id': 'u-1',
        'username': 'sefa',
        'display_name': 'Sefa',
        'is_moderator': true,
        'member_number': 1,
      });
      expect(mod.isModerator, isTrue);
      expect(mod.copyWith(displayName: 'Sefa K.').isModerator, isTrue);

      final regular = UserProfile.fromMap({
        'id': 'u-2',
        'username': 'mehmet',
      });
      expect(regular.isModerator, isFalse);
    });
  });
}
