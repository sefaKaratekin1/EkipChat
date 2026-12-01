import 'package:flutter/cupertino.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_strings.dart';

enum AppThemePreference { system, light, dark }

class AppState extends ChangeNotifier {
  static const String _prefTheme = 'ekipchat_theme_pref';
  static const String _prefLang = 'ekipchat_lang_pref';

  AppThemePreference _themePreference = AppThemePreference.system;
  AppLanguage _language = AppLanguage.tr;

  AppThemePreference get themePreference => _themePreference;
  AppLanguage get language => _language;
  Locale get locale => Locale(_language == AppLanguage.tr ? 'tr' : 'en');
  AppStrings get strings => AppStrings(_language);

  Brightness? get forcedBrightness => switch (_themePreference) {
        AppThemePreference.system => null,
        AppThemePreference.light => Brightness.light,
        AppThemePreference.dark => Brightness.dark,
      };

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final themeStr = prefs.getString(_prefTheme);
    _themePreference = switch (themeStr) {
      'light' => AppThemePreference.light,
      'dark' => AppThemePreference.dark,
      _ => AppThemePreference.system,
    };

    final langStr = prefs.getString(_prefLang);
    _language = langStr == 'en' ? AppLanguage.en : AppLanguage.tr;
    notifyListeners();
  }

  Future<void> setThemePreference(AppThemePreference pref) async {
    _themePreference = pref;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefTheme, pref.name);
  }

  Future<void> setLanguage(AppLanguage lang) async {
    _language = lang;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefLang, lang.name);
  }
}
