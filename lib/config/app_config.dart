import 'package:shared_preferences/shared_preferences.dart';

/// Runtime configuration for Supabase and optional free TURN servers.
/// Values can be baked in at build time via `--dart-define` (used by GitHub Actions)
/// or configured directly by the user on the Setup screen if omitted.
class AppConfig {
  AppConfig._();

  static const String appVersion = '1.0.3';
  static const int appBuildNumber = 3;

  static const String _envSupabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const String _envSupabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  static const String _envTurnUrl = String.fromEnvironment('TURN_URL');
  static const String _envTurnUsername = String.fromEnvironment('TURN_USERNAME');
  static const String _envTurnCredential = String.fromEnvironment('TURN_CREDENTIAL');

  static const String _prefSupabaseUrl = 'ekipchat_supabase_url';
  static const String _prefSupabaseAnonKey = 'ekipchat_supabase_anon_key';
  static const String _prefTurnUrl = 'ekipchat_turn_url';
  static const String _prefTurnUsername = 'ekipchat_turn_username';
  static const String _prefTurnCredential = 'ekipchat_turn_credential';

  static String supabaseUrl = _envSupabaseUrl;
  static String supabaseAnonKey = _envSupabaseAnonKey;
  static String turnUrl = _envTurnUrl;
  static String turnUsername = _envTurnUsername;
  static String turnCredential = _envTurnCredential;

  static bool get isConfigured =>
      supabaseUrl.trim().isNotEmpty && supabaseAnonKey.trim().isNotEmpty;

  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    if (_envSupabaseUrl.isEmpty) {
      supabaseUrl = prefs.getString(_prefSupabaseUrl) ?? '';
    }
    if (_envSupabaseAnonKey.isEmpty) {
      supabaseAnonKey = prefs.getString(_prefSupabaseAnonKey) ?? '';
    }
    if (_envTurnUrl.isEmpty) {
      turnUrl = prefs.getString(_prefTurnUrl) ?? '';
    }
    if (_envTurnUsername.isEmpty) {
      turnUsername = prefs.getString(_prefTurnUsername) ?? '';
    }
    if (_envTurnCredential.isEmpty) {
      turnCredential = prefs.getString(_prefTurnCredential) ?? '';
    }
  }

  static Future<void> saveBackendConfig({
    required String url,
    required String anonKey,
    String turnServerUrl = '',
    String turnUser = '',
    String turnPass = '',
  }) async {
    final prefs = await SharedPreferences.getInstance();
    supabaseUrl = url.trim();
    supabaseAnonKey = anonKey.trim();
    turnUrl = turnServerUrl.trim();
    turnUsername = turnUser.trim();
    turnCredential = turnPass.trim();

    await prefs.setString(_prefSupabaseUrl, supabaseUrl);
    await prefs.setString(_prefSupabaseAnonKey, supabaseAnonKey);
    await prefs.setString(_prefTurnUrl, turnUrl);
    await prefs.setString(_prefTurnUsername, turnUsername);
    await prefs.setString(_prefTurnCredential, turnCredential);
  }

  static List<Map<String, dynamic>> get iceServers {
    final servers = <Map<String, dynamic>>[
      {'urls': 'stun:stun.l.google.com:19302'},
      {'urls': 'stun:stun1.l.google.com:19302'},
      {'urls': 'stun:stun2.l.google.com:19302'},
    ];
    if (turnUrl.isNotEmpty) {
      final entry = <String, dynamic>{'urls': turnUrl};
      if (turnUsername.isNotEmpty) entry['username'] = turnUsername;
      if (turnCredential.isNotEmpty) entry['credential'] = turnCredential;
      servers.add(entry);
    }
    return servers;
  }
}
