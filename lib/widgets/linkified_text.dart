import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:url_launcher/url_launcher.dart';

enum TextSegmentKind { text, link, mention }

class TextSegment {
  final TextSegmentKind kind;
  final String text;
  final Uri? uri;

  const TextSegment({
    required this.kind,
    required this.text,
    this.uri,
  });
}

/// Renders text with clickable green hyperlinks (HTTP/HTTPS, `www.`, and common bare domains)
/// while optionally preserving `@mention` highlighting inside messages and comments.
class LinkifiedText extends StatefulWidget {
  /// High-contrast bright green tuned for legibility on `#007AFF` outgoing chat bubbles.
  static const Color outgoingLinkGreen = Color(0xFF8CFF9B);

  static final RegExp _controlCharsRegex = RegExp(r'[\x00-\x1F\x7F]');
  static final RegExp _whitespaceRegex = RegExp(r'\s');
  static final RegExp _hasHttpSchemeRegex = RegExp(
    r'^https?://',
    caseSensitive: false,
  );
  static final RegExp _urlRegex = RegExp(
    r'(?:'
    r'https?://[^\s<>"\x00-\x1F\x7F]+'
    r'|(?<![a-zA-Z0-9@./_-])www\.[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+(?::\d{1,5})?(?:/[^\s<>"\x00-\x1F\x7F]*)?'
    r'|(?<![a-zA-Z0-9@./_-])[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*\.(?:com\.tr|edu\.tr|gov\.tr|org\.tr|net\.tr|vercel\.app|github\.io|youtu\.be|com|net|org|edu|gov|io|app|dev|co|me|gg|tv|ai|xyz|info|site|online|tr)(?::\d{1,5})?(?:/[^\s<>"\x00-\x1F\x7F]*)?(?![a-zA-Z0-9_-])'
    r')',
    caseSensitive: false,
  );
  static final RegExp _mentionRegex = RegExp(
    r'(?:^|(?<=[\s(,.:;!?/\[\]{"\x27]))(@[a-zA-Z0-9_.]{3,24})',
  );
  static final RegExp _leadingMentionRegex = RegExp(
    r'^(@[a-zA-Z0-9_.-]+)(?=\s|$)',
  );

  final String text;
  final TextStyle? style;
  final Color? linkColor;
  final bool onBlueBubble;
  final bool highlightMentions;
  final bool leadingMentionOnly;
  final TextStyle? mentionStyle;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final ValueChanged<Uri>? onLinkTap;

  const LinkifiedText({
    super.key,
    required this.text,
    this.style,
    this.linkColor,
    this.onBlueBubble = false,
    this.highlightMentions = false,
    this.leadingMentionOnly = false,
    this.mentionStyle,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.onLinkTap,
  });

  /// Validates and normalizes [raw] into a launchable HTTP/HTTPS [Uri].
  /// Returns `null` for unsafe schemes, control characters, whitespace, or userinfo.
  static Uri? normalizeLaunchUri(String raw) {
    if (_controlCharsRegex.hasMatch(raw)) {
      return null;
    }
    final trimmed = raw.trim();
    if (trimmed.isEmpty || _whitespaceRegex.hasMatch(trimmed)) {
      return null;
    }
    final candidate = _hasHttpSchemeRegex.hasMatch(trimmed)
        ? trimmed
        : 'https://$trimmed';
    final uri = Uri.tryParse(candidate);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    if (uri.host.isEmpty || !uri.host.contains('.')) return null;
    if (uri.userInfo.isNotEmpty) return null;
    return uri;
  }

  static int _countChar(String input, String char) {
    var count = 0;
    for (var i = 0; i < input.length; i++) {
      if (input[i] == char) count++;
    }
    return count;
  }

  static ({String url, String trailing}) _splitTrailingPunctuation(String raw) {
    const simpleTrailing = '.,;:!?"\'»›';
    var url = raw;
    var trailing = '';

    while (url.isNotEmpty) {
      final last = url[url.length - 1];
      if (simpleTrailing.contains(last)) {
        trailing = '$last$trailing';
        url = url.substring(0, url.length - 1);
        continue;
      }
      if (last == ')' && _countChar(url, ')') > _countChar(url, '(')) {
        trailing = '$last$trailing';
        url = url.substring(0, url.length - 1);
        continue;
      }
      if (last == ']' && _countChar(url, ']') > _countChar(url, '[')) {
        trailing = '$last$trailing';
        url = url.substring(0, url.length - 1);
        continue;
      }
      if (last == '}' && _countChar(url, '}') > _countChar(url, '{')) {
        trailing = '$last$trailing';
        url = url.substring(0, url.length - 1);
        continue;
      }
      break;
    }

    return (url: url, trailing: trailing);
  }

  static void _appendTextChunk(
    List<TextSegment> out,
    String chunk, {
    required bool isAtTextStart,
    required bool highlightMentions,
    required bool leadingMentionOnly,
  }) {
    if (chunk.isEmpty) return;

    if (!highlightMentions) {
      out.add(TextSegment(kind: TextSegmentKind.text, text: chunk));
      return;
    }

    if (leadingMentionOnly) {
      if (isAtTextStart) {
        final match = _leadingMentionRegex.firstMatch(chunk);
        if (match != null) {
          final mention = match.group(1)!;
          out.add(TextSegment(kind: TextSegmentKind.mention, text: mention));
          final rest = chunk.substring(match.end);
          if (rest.isNotEmpty) {
            out.add(TextSegment(kind: TextSegmentKind.text, text: rest));
          }
          return;
        }
      }
      out.add(TextSegment(kind: TextSegmentKind.text, text: chunk));
      return;
    }

    final matches = _mentionRegex.allMatches(chunk).toList();
    if (matches.isEmpty) {
      out.add(TextSegment(kind: TextSegmentKind.text, text: chunk));
      return;
    }

    var cursor = 0;
    for (final m in matches) {
      if (m.start > cursor) {
        out.add(
          TextSegment(
            kind: TextSegmentKind.text,
            text: chunk.substring(cursor, m.start),
          ),
        );
      }
      out.add(
        TextSegment(
          kind: TextSegmentKind.mention,
          text: m.group(1)!,
        ),
      );
      cursor = m.end;
    }
    if (cursor < chunk.length) {
      out.add(
        TextSegment(
          kind: TextSegmentKind.text,
          text: chunk.substring(cursor),
        ),
      );
    }
  }

  /// Splits [text] into ordered plain-text, link, and optional mention segments.
  /// URLs are parsed before mentions so URLs containing `@` stay intact.
  static List<TextSegment> parseSegments(
    String text, {
    bool highlightMentions = false,
    bool leadingMentionOnly = false,
  }) {
    if (text.isEmpty) return const [];

    final segments = <TextSegment>[];
    var cursor = 0;

    for (final match in _urlRegex.allMatches(text)) {
      final rawMatch = match.group(0)!;
      final split = _splitTrailingPunctuation(rawMatch);
      final uri = normalizeLaunchUri(split.url);
      if (uri == null) {
        continue;
      }

      if (match.start > cursor) {
        _appendTextChunk(
          segments,
          text.substring(cursor, match.start),
          isAtTextStart: cursor == 0,
          highlightMentions: highlightMentions,
          leadingMentionOnly: leadingMentionOnly,
        );
      }

      segments.add(
        TextSegment(
          kind: TextSegmentKind.link,
          text: split.url,
          uri: uri,
        ),
      );

      if (split.trailing.isNotEmpty) {
        _appendTextChunk(
          segments,
          split.trailing,
          isAtTextStart: false,
          highlightMentions: highlightMentions,
          leadingMentionOnly: leadingMentionOnly,
        );
      }

      cursor = match.end;
    }

    if (cursor < text.length) {
      _appendTextChunk(
        segments,
        text.substring(cursor),
        isAtTextStart: cursor == 0,
        highlightMentions: highlightMentions,
        leadingMentionOnly: leadingMentionOnly,
      );
    }

    return segments;
  }

  /// Opens [uri] externally on mobile/desktop or in a new browser tab on Web.
  static Future<void> openLink(Uri uri) async {
    try {
      await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
        webOnlyWindowName: '_blank',
      );
    } catch (_) {}
  }

  @override
  State<LinkifiedText> createState() => _LinkifiedTextState();
}

class _LinkifiedTextState extends State<LinkifiedText> {
  List<TextSegment> _segments = const [];
  final List<TapGestureRecognizer> _recognizers = [];
  final Map<int, TapGestureRecognizer> _recognizerByIndex = {};

  @override
  void initState() {
    super.initState();
    _rebuildSegments();
  }

  @override
  void didUpdateWidget(covariant LinkifiedText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.highlightMentions != widget.highlightMentions ||
        oldWidget.leadingMentionOnly != widget.leadingMentionOnly ||
        oldWidget.onLinkTap != widget.onLinkTap) {
      _rebuildSegments();
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
    _recognizerByIndex.clear();
  }

  void _rebuildSegments() {
    _disposeRecognizers();
    _segments = LinkifiedText.parseSegments(
      widget.text,
      highlightMentions: widget.highlightMentions,
      leadingMentionOnly: widget.leadingMentionOnly,
    );
    for (var i = 0; i < _segments.length; i++) {
      final seg = _segments[i];
      if (seg.kind == TextSegmentKind.link && seg.uri != null) {
        final uri = seg.uri!;
        final recognizer = TapGestureRecognizer()
          ..onTap = () {
            final customHandler = widget.onLinkTap;
            if (customHandler != null) {
              customHandler(uri);
            } else {
              unawaited(LinkifiedText.openLink(uri));
            }
          };
        _recognizers.add(recognizer);
        _recognizerByIndex[i] = recognizer;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasSpecial =
        _segments.any((seg) => seg.kind != TextSegmentKind.text);
    if (!hasSpecial) {
      return Text(
        widget.text,
        style: widget.style,
        textAlign: widget.textAlign,
        maxLines: widget.maxLines,
        overflow: widget.overflow,
      );
    }

    final resolvedLinkColor = widget.linkColor ??
        (widget.onBlueBubble
            ? LinkifiedText.outgoingLinkGreen
            : CupertinoColors.systemGreen.resolveFrom(context));
    final linkStyle = (widget.style ?? const TextStyle()).copyWith(
      color: resolvedLinkColor,
      fontWeight: FontWeight.w500,
      decoration: TextDecoration.underline,
      decorationColor: resolvedLinkColor.withValues(alpha: 0.85),
    );
    final resolvedMentionStyle = widget.mentionStyle ??
        (widget.style ?? const TextStyle()).copyWith(
          color: CupertinoColors.systemBlue.resolveFrom(context),
          fontWeight: FontWeight.w600,
        );

    final spans = <InlineSpan>[];
    for (var i = 0; i < _segments.length; i++) {
      final seg = _segments[i];
      switch (seg.kind) {
        case TextSegmentKind.link:
          spans.add(
            TextSpan(
              text: seg.text,
              style: linkStyle,
              mouseCursor: SystemMouseCursors.click,
              recognizer: _recognizerByIndex[i],
            ),
          );
        case TextSegmentKind.mention:
          spans.add(
            TextSpan(
              text: seg.text,
              style: resolvedMentionStyle,
            ),
          );
        case TextSegmentKind.text:
          spans.add(TextSpan(text: seg.text));
      }
    }

    return Text.rich(
      TextSpan(style: widget.style, children: spans),
      textAlign: widget.textAlign,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
    );
  }
}
