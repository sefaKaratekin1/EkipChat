import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum LinkSegmentType { plain, link, mention, hashtag }

class LinkTextSegment {
  final LinkSegmentType type;
  final String text;
  final String? url;

  const LinkTextSegment({
    required this.type,
    required this.text,
    this.url,
  });
}

/// Tracks visited external hyperlinks locally and persists them across sessions.
class LinkHistoryService extends ChangeNotifier {
  LinkHistoryService._();

  static final LinkHistoryService instance = LinkHistoryService._();

  static const String _prefsKey = 'ekipchat_visited_links_v1';
  static const int _maxStoredLinks = 500;

  final List<String> _ordered = <String>[];
  final Set<String> _visited = <String>{};
  bool _loaded = false;

  static final RegExp _schemeRegex = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:');
  static final RegExp _httpSchemeRegex = RegExp(
    r'^https?://',
    caseSensitive: false,
  );
  static final RegExp _whitespaceOrControlRegex = RegExp(r'[\s\x00-\x1F]');

  /// Validates and parses a launchable HTTP/HTTPS URI.
  static Uri? parseLaunchUri(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (_whitespaceOrControlRegex.hasMatch(trimmed)) return null;

    final hasScheme = _schemeRegex.hasMatch(trimmed);
    String candidate;
    if (hasScheme) {
      if (!_httpSchemeRegex.hasMatch(trimmed)) return null;
      candidate = trimmed;
    } else {
      candidate = 'https://$trimmed';
    }

    final uri = Uri.tryParse(candidate);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    final host = uri.host.toLowerCase();
    if (host.isEmpty ||
        !host.contains('.') ||
        host.startsWith('.') ||
        host.endsWith('.')) {
      return null;
    }
    return uri.replace(scheme: scheme, host: host);
  }

  /// Normalizes a URL for consistent visited-link lookup and persistence.
  static String? normalizeUrl(String raw) {
    final uri = parseLaunchUri(raw);
    if (uri == null) return null;
    if (uri.path == '/' && !uri.hasQuery && !uri.hasFragment) {
      return '${uri.scheme}://${uri.authority}';
    }
    return uri.toString();
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getStringList(_prefsKey);
      if (stored == null || stored.isEmpty) return;

      var addedAny = false;
      for (final raw in stored) {
        final key = normalizeUrl(raw);
        if (key != null && _visited.add(key)) {
          _ordered.add(key);
          addedAny = true;
        }
      }
      if (_ordered.length > _maxStoredLinks) {
        final overflow = _ordered.length - _maxStoredLinks;
        for (var i = 0; i < overflow; i++) {
          _visited.remove(_ordered[i]);
        }
        _ordered.removeRange(0, overflow);
      }
      if (addedAny) {
        notifyListeners();
      }
    } catch (_) {}
  }

  bool isVisited(String rawUrl) {
    final key = normalizeUrl(rawUrl);
    if (key == null) return false;
    return _visited.contains(key);
  }

  Future<void> markVisited(String rawUrl) async {
    final key = normalizeUrl(rawUrl);
    if (key == null) return;

    // Update in-memory state and notify UI synchronously before any await
    // so link color updates immediately and Web popup blockers remain happy.
    if (_visited.contains(key)) {
      _ordered.remove(key);
      _ordered.add(key);
    } else {
      _visited.add(key);
      _ordered.add(key);
      while (_ordered.length > _maxStoredLinks) {
        final oldest = _ordered.removeAt(0);
        _visited.remove(oldest);
      }
      notifyListeners();
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefsKey, List<String>.unmodifiable(_ordered));
    } catch (_) {}
  }

  @visibleForTesting
  void resetForTest() {
    _visited.clear();
    _ordered.clear();
    _loaded = false;
    notifyListeners();
  }
}

class _UrlMatchSpan {
  final int start;
  final int end;
  final String text;
  final String url;

  const _UrlMatchSpan({
    required this.start,
    required this.end,
    required this.text,
    required this.url,
  });
}

/// Lookbehind-free parser for hyperlinks and optional @mentions (Web/Safari safe).
class LinkTextParser {
  LinkTextParser._();

  static final RegExp _urlCandidateRegex = RegExp(
    r'''(?:https?:\/\/[^\s<>"'\x00-\x1F]+|www\.[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+(?::\d{1,5})?(?:\/[^\s<>"'\x00-\x1F]*)?|(?:[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+(?:com\.tr|org\.tr|net\.tr|edu\.tr|gov\.tr|k12\.tr|gen\.tr|bel\.tr|av\.tr|com|net|org|edu|gov|io|co|app|dev|ai|me|tv|gg|tr|info|biz|xyz|site|online|store|tech|cloud|page|link|ly|be|to|de|uk|fr|ru|jp|eu|in|ca|au)(?::\d{1,5})?(?:\/[^\s<>"'\x00-\x1F]*)?)''',
    caseSensitive: false,
  );

  static final RegExp _explicitSchemeStartRegex = RegExp(
    r'^https?://',
    caseSensitive: false,
  );
  static final RegExp _alnumCharRegex = RegExp(r'[a-zA-Z0-9]');
  static final RegExp _barePrevBoundaryRegex = RegExp(r'''[\s(\[{"'«“‘]''');
  static final RegExp _bareNextRejectRegex = RegExp(r'[a-zA-Z0-9_@-]');
  static final RegExp _mentionBoundaryRegex = RegExp(r'''[\s(,.:;!?/\[\]{"']''');
  static final RegExp _mentionRegex = RegExp(r'@[a-zA-Z0-9_.]{3,24}');
  static final RegExp _leadingMentionRegex = RegExp(r'^@[a-zA-Z0-9_.-]+');
  static final RegExp _hashtagRegex =
      RegExp(r'#[a-zA-Z0-9_çğıöşüÇĞİÖŞÜâîûÂÎÛ]{1,40}');

  /// Lowercases a hashtag with Turkish İ/I folding and strips any leading '#'.
  static String normalizeHashtag(String raw) {
    var clean = raw.trim();
    if (clean.startsWith('#')) clean = clean.substring(1);
    return clean.replaceAll('İ', 'i').replaceAll('I', 'i').toLowerCase();
  }

  /// Extracts unique normalized hashtags from [text], ignoring URL fragments.
  static List<String> extractHashtags(String text, {int maxCount = 20}) {
    if (text.isEmpty || !text.contains('#')) return const <String>[];
    final segments = parse(text, highlightHashtags: true);
    final seen = <String>{};
    final out = <String>[];
    for (final seg in segments) {
      if (seg.type != LinkSegmentType.hashtag) continue;
      final tag = normalizeHashtag(seg.text);
      if (tag.isNotEmpty && seen.add(tag)) {
        out.add(tag);
        if (out.length >= maxCount) break;
      }
    }
    return out;
  }

  /// Extracts unique lowercase @mentioned usernames from [text], ignoring URLs.
  static List<String> extractMentionUsernames(String text, {int maxCount = 20}) {
    if (text.isEmpty || !text.contains('@')) return const <String>[];
    final segments = parse(text, highlightMentions: true);
    final seen = <String>{};
    final out = <String>[];
    for (final seg in segments) {
      if (seg.type != LinkSegmentType.mention) continue;
      final raw = seg.text.startsWith('@') ? seg.text.substring(1) : seg.text;
      final username = raw.trim().toLowerCase();
      if (username.length >= 3 && seen.add(username)) {
        out.add(username);
        if (out.length >= maxCount) break;
      }
    }
    return out;
  }

  static const Set<String> _trailingPunctuation = <String>{
    '.',
    ',',
    ';',
    ':',
    '!',
    '?',
    "'",
    '"',
    '»',
    '”',
    '’',
  };

  static String _trimTrailingPunctuation(String raw) {
    var candidate = raw;
    while (candidate.isNotEmpty) {
      final last = candidate[candidate.length - 1];
      if (_trailingPunctuation.contains(last)) {
        candidate = candidate.substring(0, candidate.length - 1);
        continue;
      }
      if (last == ')' &&
          _countChar(candidate, ')') > _countChar(candidate, '(')) {
        candidate = candidate.substring(0, candidate.length - 1);
        continue;
      }
      if (last == ']' &&
          _countChar(candidate, ']') > _countChar(candidate, '[')) {
        candidate = candidate.substring(0, candidate.length - 1);
        continue;
      }
      if (last == '}' &&
          _countChar(candidate, '}') > _countChar(candidate, '{')) {
        candidate = candidate.substring(0, candidate.length - 1);
        continue;
      }
      break;
    }
    return candidate;
  }

  static int _countChar(String input, String ch) {
    var count = 0;
    for (var i = 0; i < input.length; i++) {
      if (input[i] == ch) count++;
    }
    return count;
  }

  static List<LinkTextSegment> parse(
    String text, {
    bool highlightMentions = false,
    bool highlightLeadingMentionOnly = false,
    bool highlightHashtags = false,
  }) {
    if (text.isEmpty) return const <LinkTextSegment>[];

    final urlSpans = <_UrlMatchSpan>[];
    for (final m in _urlCandidateRegex.allMatches(text)) {
      final rawMatch = m.group(0);
      if (rawMatch == null || rawMatch.isEmpty) continue;

      final isExplicitScheme = _explicitSchemeStartRegex.hasMatch(rawMatch);
      if (m.start > 0) {
        final prev = text[m.start - 1];
        if (isExplicitScheme) {
          if (_alnumCharRegex.hasMatch(prev)) continue;
        } else {
          if (!_barePrevBoundaryRegex.hasMatch(prev)) continue;
        }
      }

      final candidate = _trimTrailingPunctuation(rawMatch);
      if (candidate.isEmpty) continue;

      final end = m.start + candidate.length;
      if (end < text.length &&
          !candidate.contains('/') &&
          _bareNextRejectRegex.hasMatch(text[end])) {
        continue;
      }

      final normalized = LinkHistoryService.normalizeUrl(candidate);
      if (normalized == null) continue;

      urlSpans.add(
        _UrlMatchSpan(
          start: m.start,
          end: end,
          text: candidate,
          url: normalized,
        ),
      );
    }

    if (urlSpans.isEmpty &&
        !highlightMentions &&
        !highlightLeadingMentionOnly &&
        !highlightHashtags) {
      return <LinkTextSegment>[
        LinkTextSegment(type: LinkSegmentType.plain, text: text),
      ];
    }

    final segments = <LinkTextSegment>[];
    var cursor = 0;

    void appendMentionsAndHashtags(
      String slice,
      int sliceStart, {
      required bool scanMentions,
      required bool scanHashtags,
    }) {
      if (slice.isEmpty) return;
      if (!scanMentions && !scanHashtags) {
        segments.add(
          LinkTextSegment(type: LinkSegmentType.plain, text: slice),
        );
        return;
      }

      final tokenSpans = <({int start, int end, LinkSegmentType type, String text})>[];

      if (scanMentions) {
        for (final m in _mentionRegex.allMatches(slice)) {
          final absoluteStart = sliceStart + m.start;
          if (absoluteStart > 0) {
            final prev = text[absoluteStart - 1];
            if (!_mentionBoundaryRegex.hasMatch(prev)) continue;
          }
          tokenSpans.add((
            start: m.start,
            end: m.end,
            type: LinkSegmentType.mention,
            text: m.group(0)!,
          ));
        }
      }

      if (scanHashtags) {
        for (final m in _hashtagRegex.allMatches(slice)) {
          final absoluteStart = sliceStart + m.start;
          if (absoluteStart > 0) {
            final prev = text[absoluteStart - 1];
            if (!_mentionBoundaryRegex.hasMatch(prev)) continue;
          }
          tokenSpans.add((
            start: m.start,
            end: m.end,
            type: LinkSegmentType.hashtag,
            text: m.group(0)!,
          ));
        }
      }

      if (tokenSpans.isEmpty) {
        segments.add(
          LinkTextSegment(type: LinkSegmentType.plain, text: slice),
        );
        return;
      }

      tokenSpans.sort((a, b) => a.start.compareTo(b.start));
      var localCursor = 0;
      for (final tok in tokenSpans) {
        if (tok.start < localCursor) continue;
        if (tok.start > localCursor) {
          segments.add(
            LinkTextSegment(
              type: LinkSegmentType.plain,
              text: slice.substring(localCursor, tok.start),
            ),
          );
        }
        segments.add(
          LinkTextSegment(
            type: tok.type,
            text: tok.text,
          ),
        );
        localCursor = tok.end;
      }
      if (localCursor < slice.length) {
        segments.add(
          LinkTextSegment(
            type: LinkSegmentType.plain,
            text: slice.substring(localCursor),
          ),
        );
      }
    }

    void appendPlainSlice(String slice, int sliceStart) {
      if (slice.isEmpty) return;

      if (highlightLeadingMentionOnly) {
        if (sliceStart == 0) {
          final leadMatch = _leadingMentionRegex.firstMatch(slice);
          if (leadMatch != null) {
            segments.add(
              LinkTextSegment(
                type: LinkSegmentType.mention,
                text: leadMatch.group(0)!,
              ),
            );
            final rest = slice.substring(leadMatch.end);
            if (rest.isNotEmpty) {
              appendMentionsAndHashtags(
                rest,
                sliceStart + leadMatch.end,
                scanMentions: false,
                scanHashtags: highlightHashtags,
              );
            }
            return;
          }
        }
        appendMentionsAndHashtags(
          slice,
          sliceStart,
          scanMentions: false,
          scanHashtags: highlightHashtags,
        );
        return;
      }

      appendMentionsAndHashtags(
        slice,
        sliceStart,
        scanMentions: highlightMentions,
        scanHashtags: highlightHashtags,
      );
    }

    for (final span in urlSpans) {
      if (span.start < cursor) continue;
      if (span.start > cursor) {
        appendPlainSlice(text.substring(cursor, span.start), cursor);
      }
      segments.add(
        LinkTextSegment(
          type: LinkSegmentType.link,
          text: span.text,
          url: span.url,
        ),
      );
      cursor = span.end;
    }
    if (cursor < text.length) {
      appendPlainSlice(text.substring(cursor), cursor);
    }
    return segments;
  }
}
