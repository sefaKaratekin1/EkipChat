import 'package:ekip_chat/l10n/app_strings.dart';
import 'package:ekip_chat/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppStrings TR/EN localization', () {
    test('translates support, moderation, and shared UI labels', () {
      const tr = AppStrings(AppLanguage.tr);
      const en = AppStrings(AppLanguage.en);

      expect(tr.tabSupport, 'Destek');
      expect(en.tabSupport, 'Support');
      expect(tr.supportAndModerationSection, 'Destek ve Moderasyon');
      expect(en.supportAndModerationSection, 'Support & Moderation');
      expect(tr.supportTicketsTitle, 'Destek & Ticket Sistemi');
      expect(en.supportTicketsTitle, 'Support & Tickets');
      expect(tr.modTicketPanelTitle, 'Mod Ticket Paneli');
      expect(en.modTicketPanelTitle, 'Mod Ticket Panel');
      expect(
        tr.localizePushStatus('Arka plan bildirimi için bildirim iznini açın'),
        'Arka plan bildirimi için bildirim iznini açın',
      );
      expect(
        en.localizePushStatus('Arka plan bildirimi için bildirim iznini açın'),
        'Enable notification permission for background alerts',
      );
      expect(
        en.localizePushStatus('Anlık arka plan bildirimi aktif (FCM)'),
        'Instant background notifications active (FCM)',
      );
    });
  });

  group('Model localized labels', () {
    test('preserves Turkish defaults and translates to English', () {
      expect(PostVisibility.public.label, 'Herkese Açık');
      expect(PostVisibility.public.localizedLabel(false), 'Public');
      expect(PostVisibility.followers.localizedLabel(false), 'Followers');
      expect(
        PostVisibility.closeFriends.localizedLabel(false),
        'Close Friends',
      );

      expect(TicketCategory.webAccount.label, 'Web Hesap Oluşturma');
      expect(
        TicketCategory.webAccount.localizedLabel(false),
        'Web Account Request',
      );
      expect(
        TicketCategory.passwordReset.localizedPrefixBadge(false),
        '[Password Reset]',
      );

      final ticket = SupportTicket(
        id: 't1',
        ticketNumber: 1,
        ticketCode: 'TKT-0001',
        category: TicketCategory.connection,
        status: 'answered',
        subject: 'Help',
        description: 'Details',
        contactName: 'User',
        createdAt: DateTime.utc(2026, 12, 25),
        updatedAt: DateTime.utc(2026, 12, 25),
        messages: [
          SupportTicketMessage(
            id: 'm1',
            senderName: 'sefa',
            isModReply: true,
            body: 'Fixed',
            createdAt: DateTime.utc(2026, 12, 25),
          ),
        ],
      );

      expect(ticket.statusLabel, 'Yanıtlandı');
      expect(ticket.localizedStatusLabel(false), 'Answered');
      expect(
        ticket.modAnsweredBannerText,
        'Ticketiniz sefa tarafından yanıtlandı',
      );
      expect(
        ticket.localizedModAnsweredBanner(false),
        'Your ticket was answered by sefa',
      );
    });
  });
}
