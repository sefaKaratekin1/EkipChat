import 'package:flutter/cupertino.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_strings.dart';

enum AppThemePreference { system, light, dark }

class AppState extends ChangeNotifier {
  static const String _prefTheme = 'ekipchat_theme_pref';
  static const String _prefLang = 'ekipchat_lang_pref';

  AppThemePreference _themePreference = AppThemePreference.system;
  AppLanguage _language = AppLanguage.tr;
  bool _hasExplicitLanguage = false;

  AppThemePreference get themePreference => _themePreference;
  AppLanguage get language => _language;
  bool get hasExplicitLanguage => _hasExplicitLanguage;
  Locale get locale => Locale(_language == AppLanguage.tr ? 'tr' : 'en');
  AppStrings get strings => AppStrings(_language);

  Brightness? get forcedBrightness => switch (_themePreference) {
        AppThemePreference.system => null,
        AppThemePreference.light => Brightness.light,
        AppThemePreference.dark => Brightness.dark,
      };

  static AppLanguage detectLanguageFromLocale(Locale? locale) {
    final code = (locale?.languageCode ?? '').toLowerCase();
    return code == 'tr' ? AppLanguage.tr : AppLanguage.en;
  }

  static AppLanguage detectDeviceLanguage() {
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    final primary =
        dispatcher.locales.isNotEmpty ? dispatcher.locales.first : dispatcher.locale;
    return detectLanguageFromLocale(primary);
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final themeStr = prefs.getString(_prefTheme);
    _themePreference = switch (themeStr) {
      'light' => AppThemePreference.light,
      'dark' => AppThemePreference.dark,
      _ => AppThemePreference.system,
    };

    final langStr = prefs.getString(_prefLang);
    if (langStr == 'en') {
      _language = AppLanguage.en;
      _hasExplicitLanguage = true;
    } else if (langStr == 'tr') {
      _language = AppLanguage.tr;
      _hasExplicitLanguage = true;
    } else {
      _language = detectDeviceLanguage();
      _hasExplicitLanguage = false;
    }
    notifyListeners();
  }

  void syncWithDeviceLanguageIfAuto() {
    if (_hasExplicitLanguage) return;
    final detected = detectDeviceLanguage();
    if (detected != _language) {
      _language = detected;
      notifyListeners();
    }
  }

  Future<void> setThemePreference(AppThemePreference pref) async {
    _themePreference = pref;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefTheme, pref.name);
  }

  Future<void> setLanguage(AppLanguage lang) async {
    _language = lang;
    _hasExplicitLanguage = true;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefLang, lang.name);
  }
}
