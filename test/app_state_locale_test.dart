import 'package:ekip_chat/data/schools_data.dart';
import 'package:ekip_chat/l10n/app_strings.dart';
import 'package:ekip_chat/services/app_state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppState device language detection', () {
    test('detects Turkish for tr locales and English otherwise', () {
      expect(
        AppState.detectLanguageFromLocale(const Locale('tr')),
        AppLanguage.tr,
      );
      expect(
        AppState.detectLanguageFromLocale(const Locale('tr', 'TR')),
        AppLanguage.tr,
      );
      expect(
        AppState.detectLanguageFromLocale(const Locale('en', 'US')),
        AppLanguage.en,
      );
      expect(
        AppState.detectLanguageFromLocale(const Locale('de')),
        AppLanguage.en,
      );
      expect(
        AppState.detectLanguageFromLocale(null),
        AppLanguage.en,
      );
    });

    test('load honors explicit saved preference and falls back to device locale',
        () async {
      SharedPreferences.setMockInitialValues(const <String, Object>{
        'ekipchat_lang_pref': 'en',
      });
      final stateEn = AppState();
      await stateEn.load();
      expect(stateEn.language, AppLanguage.en);

      SharedPreferences.setMockInitialValues(const <String, Object>{
        'ekipchat_lang_pref': 'tr',
      });
      final stateTr = AppState();
      await stateTr.load();
      expect(stateTr.language, AppLanguage.tr);

      SharedPreferences.setMockInitialValues(const <String, Object>{});
      final stateAuto = AppState();
      await stateAuto.load();
      expect(stateAuto.language, AppState.detectDeviceLanguage());
    });
  });

  group('SchoolsData demo school', () {
    test('resolves demo code to DEMO without exposing it in public list', () {
      expect(SchoolsData.shortLabel('demo'), 'DEMO');
      expect(SchoolsData.fullLabel('demo'), 'DEMO');
      expect(SchoolsData.filter().any((s) => s.code == 'demo'), isFalse);
    });
  });
}
