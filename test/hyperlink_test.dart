import 'package:ekip_chat/services/link_history_service.dart';
import 'package:ekip_chat/widgets/ekipchat_logo.dart';
import 'package:ekip_chat/widgets/linkified_text.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LinkHistoryService.instance.resetForTest();
  });

  group('LinkHistoryService URL validation & normalization', () {
    test('normalizes scheme case, host case, root slash, and bare domains', () {
      expect(
        LinkHistoryService.normalizeUrl('HTTPS://Example.COM/'),
        'https://example.com',
      );
      expect(
        LinkHistoryService.normalizeUrl('http://EkipChat.app/docs?a=1#top'),
        'http://ekipchat.app/docs?a=1#top',
      );
      expect(
        LinkHistoryService.normalizeUrl('www.google.com'),
        'https://www.google.com',
      );
      expect(
        LinkHistoryService.normalizeUrl('meb.gov.tr/duyuru'),
        'https://meb.gov.tr/duyuru',
      );
    });

    test('rejects unsafe schemes and malformed inputs', () {
      expect(LinkHistoryService.parseLaunchUri('javascript:alert(1)'), isNull);
      expect(
        LinkHistoryService.parseLaunchUri('data:text/html,<h1>hi</h1>'),
        isNull,
      );
      expect(LinkHistoryService.parseLaunchUri('file:///etc/passwd'), isNull);
      expect(LinkHistoryService.parseLaunchUri('tel:+905551112233'), isNull);
      expect(LinkHistoryService.parseLaunchUri('https://'), isNull);
      expect(LinkHistoryService.parseLaunchUri('https://localhost'), isNull);
      expect(LinkHistoryService.parseLaunchUri('not a url'), isNull);
      expect(LinkHistoryService.parseLaunchUri(''), isNull);
    });

    test('tracks visited links, notifies synchronously, and persists', () async {
      var notified = 0;
      void listener() => notified++;
      LinkHistoryService.instance.addListener(listener);
      addTearDown(() => LinkHistoryService.instance.removeListener(listener));

      expect(
        LinkHistoryService.instance.isVisited('https://example.com'),
        isFalse,
      );

      final future = LinkHistoryService.instance.markVisited(
        'HTTPS://EXAMPLE.COM/',
      );
      // Must update synchronously before awaiting SharedPreferences.
      expect(notified, 1);
      expect(
        LinkHistoryService.instance.isVisited('https://example.com'),
        isTrue,
      );
      await future;

      LinkHistoryService.instance.resetForTest();
      expect(
        LinkHistoryService.instance.isVisited('https://example.com'),
        isFalse,
      );

      await LinkHistoryService.instance.load();
      expect(
        LinkHistoryService.instance.isVisited('https://example.com'),
        isTrue,
      );
    });
  });

  group('LinkTextParser', () {
    test('parses https, http, www, and bare domain links cleanly', () {
      const sample =
          'Bak: https://ekipchat.app/test?a=1#b, http://example.com/, www.google.com ve meb.gov.tr!';
      final segments = LinkTextParser.parse(sample);
      final links = segments
          .where((s) => s.type == LinkSegmentType.link)
          .map((s) => s.text)
          .toList();

      expect(links, <String>[
        'https://ekipchat.app/test?a=1#b',
        'http://example.com/',
        'www.google.com',
        'meb.gov.tr',
      ]);
    });

    test('strips outer parentheses while preserving balanced ones', () {
      const sample =
          'Doküman (https://google.com) ve https://en.wikipedia.org/wiki/Flutter_(software).';
      final links = LinkTextParser.parse(sample)
          .where((s) => s.type == LinkSegmentType.link)
          .map((s) => s.text)
          .toList();

      expect(links, <String>[
        'https://google.com',
        'https://en.wikipedia.org/wiki/Flutter_(software)',
      ]);
    });

    test('ignores emails, versions, filenames, and partial TLD words', () {
      const sample =
          'Mail test@gmail.com, sürüm v1.0.36, dosya EkipChat.apk ve foo.company';
      final links = LinkTextParser.parse(sample)
          .where((s) => s.type == LinkSegmentType.link)
          .toList();

      expect(links, isEmpty);
    });

    test('keeps URL intact alongside @mentions', () {
      const sample = '@osman bak https://youtube.com/@kanal';
      final segments = LinkTextParser.parse(sample, highlightMentions: true);

      expect(segments.length, 3);
      expect(segments[0].type, LinkSegmentType.mention);
      expect(segments[0].text, '@osman');
      expect(segments[1].type, LinkSegmentType.plain);
      expect(segments[1].text, ' bak ');
      expect(segments[2].type, LinkSegmentType.link);
      expect(segments[2].text, 'https://youtube.com/@kanal');
    });

    test('supports highlightLeadingMentionOnly for feed comments', () {
      const sample = '@ali bunu dene https://google.com @veli';
      final segments = LinkTextParser.parse(
        sample,
        highlightLeadingMentionOnly: true,
      );

      final mentions = segments
          .where((s) => s.type == LinkSegmentType.mention)
          .map((s) => s.text)
          .toList();
      final links = segments
          .where((s) => s.type == LinkSegmentType.link)
          .map((s) => s.text)
          .toList();

      expect(mentions, <String>['@ali']);
      expect(links, <String>['https://google.com']);
    });

    test('parses Turkish #hashtags, ignores URL fragments, and extracts unique tags/mentions', () {
      const sample =
          '@Sefa bak #EkipChat #osmaniye_2026 #İSTANBUL https://ekipchat.app/page#bolum @osman #ekipchat';
      final segments = LinkTextParser.parse(
        sample,
        highlightMentions: true,
        highlightHashtags: true,
      );

      final hashtags = segments
          .where((s) => s.type == LinkSegmentType.hashtag)
          .map((s) => s.text)
          .toList();
      final links = segments
          .where((s) => s.type == LinkSegmentType.link)
          .map((s) => s.text)
          .toList();

      expect(hashtags, <String>[
        '#EkipChat',
        '#osmaniye_2026',
        '#İSTANBUL',
        '#ekipchat',
      ]);
      expect(links, <String>['https://ekipchat.app/page#bolum']);

      expect(
        LinkTextParser.extractHashtags(sample),
        <String>['ekipchat', 'osmaniye_2026', 'istanbul'],
      );
      expect(
        LinkTextParser.extractMentionUsernames(sample),
        <String>['sefa', 'osman'],
      );
    });
  });

  group('LinkifiedText widget', () {
    testWidgets('renders #hashtags in blue when highlightHashtags is true',
        (tester) async {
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
              child: LinkifiedText(
                text: 'Merhaba #ekipchat',
                highlightHashtags: true,
              ),
            ),
          ),
        ),
      );

      final ctx = tester.element(find.byType(LinkifiedText));
      final blue = CupertinoColors.systemBlue.resolveFrom(ctx);
      final textWidget = tester.widget<Text>(
        find.descendant(
          of: find.byType(LinkifiedText),
          matching: find.byType(Text),
        ),
      );
      final root = textWidget.textSpan! as TextSpan;
      final tagSpan = root.children!
          .whereType<TextSpan>()
          .firstWhere((s) => s.text == '#ekipchat');

      expect(tagSpan.style?.color, blue);
    });
    testWidgets('unvisited link is green and becomes purple after visited',
        (tester) async {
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
              child: LinkifiedText(
                text: 'Ziyaret et: https://ekipchat.app',
              ),
            ),
          ),
        ),
      );

      final ctx = tester.element(find.byType(LinkifiedText));
      final green = CupertinoColors.systemGreen.resolveFrom(ctx);
      final purple = CupertinoColors.systemPurple.resolveFrom(ctx);

      TextSpan findLinkSpan() {
        final textWidget = tester.widget<Text>(
          find.descendant(
            of: find.byType(LinkifiedText),
            matching: find.byType(Text),
          ),
        );
        final root = textWidget.textSpan! as TextSpan;
        return root.children!
            .whereType<TextSpan>()
            .firstWhere((s) => s.text == 'https://ekipchat.app');
      }

      expect(findLinkSpan().style?.color, green);

      await LinkHistoryService.instance.markVisited('https://ekipchat.app');
      await tester.pump();

      expect(findLinkSpan().style?.color, purple);
    });

    testWidgets('openWithWarning shows privacy dialog and cancel keeps unvisited',
        (tester) async {
      late BuildContext capturedCtx;
      await tester.pumpWidget(
        CupertinoApp(
          locale: const Locale('tr'),
          supportedLocales: const [Locale('tr'), Locale('en')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: CupertinoPageScaffold(
            child: Builder(
              builder: (ctx) {
                capturedCtx = ctx;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      LinkifiedText.openWithWarning(capturedCtx, 'https://example.com');
      await tester.pumpAndSettle();

      expect(find.byType(CupertinoAlertDialog), findsOneWidget);
      expect(
        find.text(
          'Uygulamadan ayrılıyorsunuz. EkipChat uygulama dışında gizliliğinizi taahhüt etmez.',
        ),
        findsOneWidget,
      );
      expect(find.text('https://example.com'), findsOneWidget);

      await tester.tap(find.text('İptal'));
      await tester.pumpAndSettle();

      expect(find.byType(CupertinoAlertDialog), findsNothing);
      expect(
        LinkHistoryService.instance.isVisited('https://example.com'),
        isFalse,
      );
    });

    testWidgets('EkipChatLogo renders Nested eC CustomPaint mark cleanly',
        (tester) async {
      await tester.pumpWidget(
        const CupertinoApp(
          home: CupertinoPageScaffold(
            child: Center(child: EkipChatLogo(size: 64)),
          ),
        ),
      );
      expect(find.byType(EkipChatLogo), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
    });
  });
}
