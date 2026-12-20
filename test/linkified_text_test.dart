import 'package:ekip_chat/widgets/linkified_text.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LinkifiedText.normalizeLaunchUri', () {
    test('accepts https, http, www, and bare domains', () {
      expect(
        LinkifiedText.normalizeLaunchUri('https://ekipchat.vercel.app')?.toString(),
        'https://ekipchat.vercel.app',
      );
      expect(
        LinkifiedText.normalizeLaunchUri('http://example.com/test')?.toString(),
        'http://example.com/test',
      );
      expect(
        LinkifiedText.normalizeLaunchUri('www.google.com')?.toString(),
        'https://www.google.com',
      );
      expect(
        LinkifiedText.normalizeLaunchUri('github.com/sefaKaratekin1/EkipChat')
            ?.toString(),
        'https://github.com/sefaKaratekin1/EkipChat',
      );
    });

    test('rejects unsafe schemes, control chars, whitespace, and userinfo', () {
      expect(LinkifiedText.normalizeLaunchUri('javascript:alert(1)'), isNull);
      expect(LinkifiedText.normalizeLaunchUri('data:text/html,hi'), isNull);
      expect(LinkifiedText.normalizeLaunchUri('file:///etc/passwd'), isNull);
      expect(LinkifiedText.normalizeLaunchUri('https://user:pass@example.com'), isNull);
      expect(LinkifiedText.normalizeLaunchUri('https://example.com\nfoo'), isNull);
      expect(LinkifiedText.normalizeLaunchUri('https://exa mple.com'), isNull);
      expect(LinkifiedText.normalizeLaunchUri('localhost'), isNull);
    });
  });

  group('LinkifiedText.parseSegments', () {
    test('parses full URLs, www links, and bare domains with trailing punctuation', () {
      final segments = LinkifiedText.parseSegments(
        'Bak: https://example.com/path., www.google.com! ve github.com/sefaKaratekin1/EkipChat)',
      );

      final links =
          segments.where((s) => s.kind == TextSegmentKind.link).toList();
      expect(links.length, 3);
      expect(links[0].text, 'https://example.com/path');
      expect(links[0].uri?.toString(), 'https://example.com/path');
      expect(links[1].text, 'www.google.com');
      expect(links[1].uri?.toString(), 'https://www.google.com');
      expect(links[2].text, 'github.com/sefaKaratekin1/EkipChat');
      expect(
        links[2].uri?.toString(),
        'https://github.com/sefaKaratekin1/EkipChat',
      );

      final joined = segments.map((s) => s.text).join();
      expect(
        joined,
        'Bak: https://example.com/path., www.google.com! ve github.com/sefaKaratekin1/EkipChat)',
      );
    });

    test('preserves balanced parentheses inside URLs', () {
      final segments = LinkifiedText.parseSegments(
        '(https://en.wikipedia.org/wiki/Foo_(bar))',
      );
      final links =
          segments.where((s) => s.kind == TextSegmentKind.link).toList();
      expect(links.length, 1);
      expect(links.first.text, 'https://en.wikipedia.org/wiki/Foo_(bar)');
      expect(segments.first.text, '(');
      expect(segments.last.text, ')');
    });

    test('keeps URLs containing @ intact when mention highlighting is enabled', () {
      final segments = LinkifiedText.parseSegments(
        '@sefa şuna bak https://youtube.com/@sefa ve @ali',
        highlightMentions: true,
      );
      final mentions =
          segments.where((s) => s.kind == TextSegmentKind.mention).toList();
      final links =
          segments.where((s) => s.kind == TextSegmentKind.link).toList();

      expect(mentions.map((m) => m.text).toList(), ['@sefa', '@ali']);
      expect(links.map((l) => l.text).toList(), ['https://youtube.com/@sefa']);
    });

    test('supports leadingMentionOnly for feed comments', () {
      final segments = LinkifiedText.parseSegments(
        '@sefa link burada https://example.com @diger',
        highlightMentions: true,
        leadingMentionOnly: true,
      );
      final mentions =
          segments.where((s) => s.kind == TextSegmentKind.mention).toList();
      final links =
          segments.where((s) => s.kind == TextSegmentKind.link).toList();

      expect(mentions.map((m) => m.text).toList(), ['@sefa']);
      expect(links.map((l) => l.text).toList(), ['https://example.com']);
    });

    test('does not match version numbers, plain words, or email domains', () {
      final segments = LinkifiedText.parseSegments(
        'Sürüm 1.0.36 selam.nasilsin destek@example.com',
      );
      expect(
        segments.where((s) => s.kind == TextSegmentKind.link),
        isEmpty,
      );
    });
  });

  group('LinkifiedText widget', () {
    testWidgets('renders green clickable links and invokes onLinkTap',
        (tester) async {
      Uri? tappedDefault;
      Uri? tappedOutgoing;

      await tester.pumpWidget(
        CupertinoApp(
          theme: const CupertinoThemeData(brightness: Brightness.light),
          home: CupertinoPageScaffold(
            child: Column(
              children: [
                LinkifiedText(
                  key: const Key('incoming_link'),
                  text: 'Site: https://ekipchat.vercel.app',
                  onLinkTap: (uri) => tappedDefault = uri,
                ),
                LinkifiedText(
                  key: const Key('outgoing_link'),
                  text: 'Repo: github.com/sefaKaratekin1/EkipChat',
                  onBlueBubble: true,
                  onLinkTap: (uri) => tappedOutgoing = uri,
                ),
              ],
            ),
          ),
        ),
      );

      final incomingRich = tester.widget<RichText>(
        find.descendant(
          of: find.byKey(const Key('incoming_link')),
          matching: find.byType(RichText),
        ),
      );
      final incomingRoot = incomingRich.text as TextSpan;
      final incomingLinkSpan = incomingRoot.children!
          .whereType<TextSpan>()
          .firstWhere((s) => s.text == 'https://ekipchat.vercel.app');
      expect(incomingLinkSpan.style?.color, CupertinoColors.systemGreen.color);
      (incomingLinkSpan.recognizer as TapGestureRecognizer).onTap!();
      expect(tappedDefault?.toString(), 'https://ekipchat.vercel.app');

      final outgoingRich = tester.widget<RichText>(
        find.descendant(
          of: find.byKey(const Key('outgoing_link')),
          matching: find.byType(RichText),
        ),
      );
      final outgoingRoot = outgoingRich.text as TextSpan;
      final outgoingLinkSpan = outgoingRoot.children!
          .whereType<TextSpan>()
          .firstWhere((s) => s.text == 'github.com/sefaKaratekin1/EkipChat');
      expect(outgoingLinkSpan.style?.color, LinkifiedText.outgoingLinkGreen);
      (outgoingLinkSpan.recognizer as TapGestureRecognizer).onTap!();
      expect(
        tappedOutgoing?.toString(),
        'https://github.com/sefaKaratekin1/EkipChat',
      );
    });
  });
}
