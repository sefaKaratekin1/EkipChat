class ProfanityFilterResult {
  final String cleanedText;
  final bool containsProfanity;
  final int matchCount;

  const ProfanityFilterResult({
    required this.cleanedText,
    required this.containsProfanity,
    required this.matchCount,
  });
}

class BlockedContentCheckResult {
  final bool isBlocked;
  final bool hasSelfHarm;
  final bool hasProfanity;
  final String? reason;

  const BlockedContentCheckResult({
    required this.isBlocked,
    required this.hasSelfHarm,
    required this.hasProfanity,
    this.reason,
  });
}

/// Client-side Turkish + English profanity detector and `#` masker.
/// Runs before E2EE encryption on send/edit and defensively on render
/// when the group admin has enabled the profanity filter.
class ProfanityFilterService {
  ProfanityFilterService._();

  static String _normalizeTurkishLower(String input) {
    final buf = StringBuffer();
    for (final rune in input.runes) {
      final ch = String.fromCharCode(rune);
      switch (ch) {
        case 'İ':
          buf.write('i');
          break;
        case 'I':
          buf.write('ı');
          break;
        default:
          buf.write(ch.toLowerCase());
      }
    }
    return buf.toString();
  }

  static String _foldForDetection(String lower) {
    // Normalize leetspeak substitutions & Turkish diacritics while keeping 1:1 length
    // so match indices map directly back to the original string.
    const map = {
      'ç': 'c',
      'ğ': 'g',
      'ı': 'i',
      'ö': 'o',
      'ş': 's',
      'ü': 'u',
      'â': 'a',
      'î': 'i',
      'û': 'u',
      '@': 'a',
      '4': 'a',
      '0': 'o',
      '1': 'i',
      '!': 'i',
      '3': 'e',
      r'$': 's',
      '5': 's',
    };
    final buf = StringBuffer();
    for (final rune in lower.runes) {
      final ch = String.fromCharCode(rune);
      buf.write(map[ch] ?? ch);
    }
    return buf.toString();
  }

  // Matches spaced/obfuscated short slurs like "a.q", "a m k", "o.c", "s.g"
  static final RegExp _spacedPattern = RegExp(
    r'(?<![a-z0-9])'
    r'(?:'
    r'a[\s._*\-]+q'
    r'|a[\s._*\-]+m[\s._*\-]+[kq]'
    r'|m[\s._*\-]+[kq]'
    r'|o[\s._*\-]+c'
    r'|s[\s._*\-]+g'
    r')'
    r'(?![a-z0-9])',
    caseSensitive: false,
  );

  // Word-boundary-aware profanity roots (folded ASCII) avoiding false positives
  // like "fizik", "klasik", "bisiklet", "amin", "cocuk", "goturmek", "boksor".
  static final RegExp _wordPattern = RegExp(
    r'(?<![a-z0-9])'
    r'(?:'
    r'aq+'
    r'|amk+[a-z]*'
    r'|amq+[a-z]*'
    r'|mk'
    r'|mq'
    r'|sg'
    r'|oc(?:u|um|un|lar|ler)?'
    r'|amina(?:koy[a-z]*)?'
    r'|amini[a-z]*'
    r'|aminakoy[a-z]*'
    r'|amc[il1]k[a-z]*'
    r'|amcig[a-z]*'
    r'|orospu[a-z]*'
    r'|oruspu[a-z]*'
    r'|orosbu[a-z]*'
    r'|pic(?:lik|ler|i|in|e|tir|im)?'
    r'|siktir[a-z]*'
    r'|siker[a-z]*'
    r'|sikey[a-z]*'
    r'|sikis[a-z]*'
    r'|sikic[a-z]*'
    r'|sikim[a-z]*'
    r'|sikik[a-z]*'
    r'|siktig[a-z]*'
    r'|sik(?:in|er|me|ti|se|yim|cem|eym)?'
    r'|yarr?ak[a-z]*'
    r'|yarr?ag[a-z]*'
    r'|dalyarr?ak[a-z]*'
    r'|got(?:u|un|unu|une|um|ume|veren|os|ler|e|ten|tu)?'
    r'|pezeven[kg][a-z]*'
    r'|kahpe[a-z]*'
    r'|kaltak[a-z]*'
    r'|fahise[a-z]*'
    r'|yavsak[a-z]*'
    r'|yavsag[a-z]*'
    r'|ibne[a-z]*'
    r'|pust[a-z]*'
    r'|serefsiz[a-z]*'
    r'|haysiyetsiz[a-z]*'
    r'|namussuz[a-z]*'
    r'|gavat[a-z]*'
    r'|kavat[a-z]*'
    r'|sic(?:ayim|arim|tim|mis|t[ai])[a-z]*'
    r'|bok(?:tan|u|un|unu|lu|lar|a|uyla)?'
    r'|fuck[a-z]*'
    r'|motherfuck[a-z]*'
    r'|shit[a-z]*'
    r'|bitch[a-z]*'
    r'|asshole[a-z]*'
    r'|dickhead[a-z]*'
    r'|cunt[a-z]*'
    r'|bastard[a-z]*'
    r'|whore[a-z]*'
    r'|slut[a-z]*'
    r'|kys'
    r')'
    r'(?![a-z0-9])',
    caseSensitive: false,
  );

  // Turkish + English self-harm encouragement, death-wish, and severe bullying phrases
  // matched against folded ASCII lowercase text.
  static final RegExp _selfHarmOrHarassmentPattern = RegExp(
    r'(?<![a-z0-9])'
    r'(?:'
    r'oldur[\s._*\-]+kendin[a-z]*'
    r'|kendin[a-z]*[\s._*\-]+oldur[a-z]*'
    r'|kendin[a-z]*[\s._*\-]+(?:as|kes|yak|vur|bog)[a-z]*'
    r'|kendin[a-z]*[\s._*\-]+(?:balkondan|camdan|catidan|kopruden)[\s._*\-]+at[a-z]*'
    r'|(?:balkondan|camdan|catidan|kopruden)[\s._*\-]+atla[a-z]*'
    r'|canin[a-z]*[\s._*\-]+kiy[a-z]*'
    r'|intihar[\s._*\-]+(?:et|etsene|edsen|edin|edeyim|yap)[a-z]*'
    r'|acindan[\s._*\-]+geber[a-z]*'
    r'|geber(?:sen|sin|ip|e|in|irsin|ir|se|s[ei]n|mek|mekten|git|[\s._*\-]+artik)?'
    r'|ol[\s._*\-]+(?:de|ve)[\s._*\-]+kurtul[a-z]*'
    r'|olsen[\s._*\-]+keske'
    r'|keske[\s._*\-]+olsen'
    r'|keske[\s._*\-]+gebersen'
    r'|olmen[\s._*\-]+(?:lazim|gerek|sart)[a-z]*'
    r'|yasamay[a-z]*[\s._*\-]+hak[\s._*\-]+etmi[a-z]*'
    r'|yasama[\s._*\-]+artik'
    r'|dunyadan[\s._*\-]+(?:silin|defol|yok[\s._*\-]+ol)[a-z]*'
    r'|allah[\s._*\-]+belan[a-z]*[\s._*\-]+versin'
    r'|kan[\s._*\-]+kus[a-z]*'
    r'|kanser[\s._*\-]+ol[a-z]*'
    r'|soyunu[\s._*\-]+sopunu'
    r'|baban[a-z]*[\s._*\-]+olsun'
    r'|anan[a-z]*[\s._*\-]+olsun'
    r'|kill[\s._*\-]+yourself'
    r'|go[\s._*\-]+die'
    r'|hope[\s._*\-]+you[\s._*\-]+die'
    r'|commit[\s._*\-]+suicide'
    r')'
    r'(?![a-z0-9])',
    caseSensitive: false,
  );

  /// Strictly checks text for Feed posts and comments (blocks profanity and
  /// self-harm / death-wish / severe bullying phrases).
  static BlockedContentCheckResult checkBlockedContent(String input) {
    if (input.trim().isEmpty) {
      return const BlockedContentCheckResult(
        isBlocked: false,
        hasSelfHarm: false,
        hasProfanity: false,
      );
    }

    final lower = _normalizeTurkishLower(input);
    final folded = _foldForDetection(lower);

    final hasSelfHarm = _selfHarmOrHarassmentPattern.hasMatch(folded);
    final hasProfanity =
        _spacedPattern.hasMatch(folded) || _wordPattern.hasMatch(folded);

    if (hasSelfHarm) {
      return const BlockedContentCheckResult(
        isBlocked: true,
        hasSelfHarm: true,
        hasProfanity: true,
        reason:
            'Kendine zarar verme, ölüm dileği veya ağır zorbalık içeren ifadeler paylaşılamaz.',
      );
    }
    if (hasProfanity) {
      return const BlockedContentCheckResult(
        isBlocked: true,
        hasSelfHarm: false,
        hasProfanity: true,
        reason: 'Küfür veya uygunsuz ifadeler içeren metin paylaşılamaz.',
      );
    }
    return const BlockedContentCheckResult(
      isBlocked: false,
      hasSelfHarm: false,
      hasProfanity: false,
    );
  }

  static ProfanityFilterResult filterText(String input) {
    if (input.trim().isEmpty) {
      return ProfanityFilterResult(
        cleanedText: input,
        containsProfanity: false,
        matchCount: 0,
      );
    }

    final lower = _normalizeTurkishLower(input);
    final folded = _foldForDetection(lower);
    final spans = <({int start, int end})>[];

    for (final m in _spacedPattern.allMatches(folded)) {
      spans.add((start: m.start, end: m.end));
    }
    for (final m in _wordPattern.allMatches(folded)) {
      spans.add((start: m.start, end: m.end));
    }
    for (final m in _selfHarmOrHarassmentPattern.allMatches(folded)) {
      spans.add((start: m.start, end: m.end));
    }

    if (spans.isEmpty) {
      return ProfanityFilterResult(
        cleanedText: input,
        containsProfanity: false,
        matchCount: 0,
      );
    }

    // Merge overlapping spans
    spans.sort((a, b) => a.start.compareTo(b.start));
    final merged = <({int start, int end})>[];
    for (final s in spans) {
      if (merged.isEmpty || s.start > merged.last.end) {
        merged.add(s);
      } else if (s.end > merged.last.end) {
        merged[merged.length - 1] = (start: merged.last.start, end: s.end);
      }
    }

    final out = StringBuffer();
    var cursor = 0;
    for (final span in merged) {
      if (span.start > cursor && span.start <= input.length) {
        out.write(input.substring(cursor, span.start));
      }
      final safeEnd = span.end.clamp(span.start, input.length);
      final rawSlice = input.substring(span.start, safeEnd);
      for (var i = 0; i < rawSlice.length; i++) {
        out.write(rawSlice[i].trim().isEmpty ? rawSlice[i] : '#');
      }
      cursor = safeEnd;
    }
    if (cursor < input.length) {
      out.write(input.substring(cursor));
    }

    return ProfanityFilterResult(
      cleanedText: out.toString(),
      containsProfanity: true,
      matchCount: merged.length,
    );
  }
}
