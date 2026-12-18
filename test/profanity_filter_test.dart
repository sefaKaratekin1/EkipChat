import 'package:ekip_chat/services/profanity_filter_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ProfanityFilterService', () {
    test('masks Turkish and English profanities and obfuscations with #', () {
      final r1 = ProfanityFilterService.filterText('naber aq nasılsın amk');
      expect(r1.containsProfanity, isTrue);
      expect(r1.cleanedText, 'naber ## nasılsın ###');

      final r2 = ProfanityFilterService.filterText('a.m.k ve a.q ve o.ç');
      expect(r2.containsProfanity, isTrue);
      expect(r2.cleanedText.contains('a.m.k'), isFalse);
      expect(r2.cleanedText.contains('a.q'), isFalse);
      expect(r2.cleanedText.contains('o.ç'), isFalse);

      final r3 = ProfanityFilterService.filterText('Siktir git orospu piç');
      expect(r3.containsProfanity, isTrue);
      expect(r3.cleanedText, '###### git ###### ###');

      final r4 = ProfanityFilterService.filterText('what the fuck is this shit');
      expect(r4.containsProfanity, isTrue);
      expect(r4.cleanedText, 'what the #### is this ####');
    });

    test('does not false-positive innocent Turkish words', () {
      const clean =
          'Klasik fizik ve müzik dersine bisiklet ile gittik, amin çocuk götürmek boksör sokak dakika';
      final res = ProfanityFilterService.filterText(clean);
      expect(res.containsProfanity, isFalse);
      expect(res.cleanedText, clean);
    });

    test('blocks self-harm, death wishes, and profanity for feed posts & comments', () {
      for (final bad in [
        'öldür kendini',
        'kendini öldür artık',
        'acından geber',
        'intihar et',
        'kill yourself',
        'naber amk',
        'o.ç',
      ]) {
        final r = ProfanityFilterService.checkBlockedContent(bad);
        expect(r.isBlocked, isTrue, reason: 'Expected blocked: $bad');
      }

      for (final good in [
        'Bugün okulda fizik sınavı çok iyi geçti!',
        'Olabilir kanka, akşam konuşuruz.',
        'DBFL ve TOBB selamlar',
      ]) {
        final r = ProfanityFilterService.checkBlockedContent(good);
        expect(r.isBlocked, isFalse, reason: 'Expected allowed: $good');
      }
    });
  });
}
