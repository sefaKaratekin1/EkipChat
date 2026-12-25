import 'package:ekip_chat/services/auth_service.dart';
import 'package:ekip_chat/widgets/friendly_error_view.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('FriendlyError.from', () {
    test('keeps Turkish demo PostgrestException clean and preserves raw details',
        () {
      const pg = PostgrestException(
        message: 'Demo hesabı yalnızca moderatörlere mesaj gönderebilir.',
        code: '42501',
      );
      final friendly = FriendlyError.from(pg);
      expect(
        friendly.message,
        'Demo hesabı yalnızca moderatörlere mesaj gönderebilir.',
      );
      expect(friendly.technicalDetails, contains('PostgrestException'));
      expect(friendly.technicalDetails, contains('42501'));
    });

    test('parses serialized PostgrestException strings cleanly', () {
      const raw =
          'PostgrestException(message: Demo hesabı yalnızca moderatörlerle sohbet başlatabilir., code: 42501, details: , hint: null)';
      final friendly = FriendlyError.from(raw);
      expect(
        friendly.message,
        'Demo hesabı yalnızca moderatörlerle sohbet başlatabilir.',
      );
      expect(friendly.technicalDetails, raw);
    });

    test('humanizes AuthException same_password cleanly', () {
      const auth = AuthException(
        'New password should be different from the old password.',
        statusCode: '422',
        code: 'same_password',
      );
      final friendly = FriendlyError.from(auth);
      expect(
        friendly.message,
        'Yeni şifre mevcut şifrenizden farklı olmalıdır.',
      );
      expect(friendly.technicalDetails, isNotNull);
    });

    test('keeps AuthExceptionFriendly without redundant details', () {
      const err = AuthExceptionFriendly('Demo hesabının şifresi değiştirilemez.');
      final friendly = FriendlyError.from(err);
      expect(friendly.message, 'Demo hesabının şifresi değiştirilemez.');
      expect(friendly.technicalDetails, isNull);
    });

    test('localizes demo and auth errors into English when isTr is false', () {
      const pgDemo = PostgrestException(
        message: 'Demo hesabı yalnızca moderatörlere mesaj gönderebilir.',
        code: '42501',
      );
      expect(
        FriendlyError.from(pgDemo, isTr: false).message,
        'The demo account can only send messages to moderators.',
      );

      const authSame = AuthException(
        'New password should be different from the old password.',
        statusCode: '422',
        code: 'same_password',
      );
      expect(
        FriendlyError.from(authSame, isTr: false).message,
        'New password must be different from your current password.',
      );

      const demoPw =
          AuthExceptionFriendly('Demo hesabının şifresi değiştirilemez.');
      expect(
        FriendlyError.from(demoPw, isTr: false).message,
        'The demo account password cannot be changed.',
      );
    });
  });

  group('FriendlyErrorText widget', () {
    testWidgets('single tap toggles raw Postgres details', (tester) async {
      const raw =
          'PostgrestException(message: Demo hesabı yalnızca moderatörlere mesaj gönderebilir., code: 42501, details: , hint: null)';
      const err = FriendlyError(
        message: 'Demo hesabı yalnızca moderatörlere mesaj gönderebilir.',
        technicalDetails: raw,
      );

      await tester.pumpWidget(
        const CupertinoApp(
          locale: Locale('tr'),
          supportedLocales: [Locale('tr'), Locale('en')],
          localizationsDelegates: [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: CupertinoPageScaffold(
            child: Center(
              child: FriendlyErrorText(error: err),
            ),
          ),
        ),
      );

      expect(
        find.text('Demo hesabı yalnızca moderatörlere mesaj gönderebilir.'),
        findsOneWidget,
      );
      expect(find.text('Teknik detay için dokunun'), findsOneWidget);
      expect(find.text(raw), findsNothing);

      await tester.tap(
        find.text('Demo hesabı yalnızca moderatörlere mesaj gönderebilir.'),
      );
      await tester.pump();

      expect(find.text('Detayı gizlemek için dokunun'), findsOneWidget);
      expect(find.text(raw), findsOneWidget);

      await tester.tap(
        find.text('Demo hesabı yalnızca moderatörlere mesaj gönderebilir.'),
      );
      await tester.pump();

      expect(find.text('Teknik detay için dokunun'), findsOneWidget);
      expect(find.text(raw), findsNothing);
    });
  });
}
