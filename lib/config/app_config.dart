import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Runtime configuration for Supabase and optional free TURN servers.
/// Values can be baked in at build time via `--dart-define` (used by GitHub Actions)
/// or configured directly by the user on the Setup screen if omitted.
class AppConfig {
  AppConfig._();

  static const String appVersion = '1.0.40';
  static const int appBuildNumber = 40;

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

  static bool get hasBuildTimeConfig =>
      _envSupabaseUrl.trim().isNotEmpty &&
      _envSupabaseAnonKey.trim().isNotEmpty;

  static bool get isConfigured =>
      supabaseUrl.trim().isNotEmpty && supabaseAnonKey.trim().isNotEmpty;

  /// Validates that [rawUrl] uses HTTPS, has a non-empty host, and carries no userinfo.
  static bool isValidHttpsUrl(String rawUrl) {
    if (RegExp(r'[\x00-\x1F\x7F]').hasMatch(rawUrl)) {
      return false;
    }
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty || RegExp(r'\s').hasMatch(trimmed)) {
      return false;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return false;
    return uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty;
  }

  /// Returns true if [key] is a Supabase admin/secret key (`service_role` or `sb_secret_`),
  /// which must NEVER be embedded in or entered into a client app.
  static bool isForbiddenSecretKey(String key) {
    final trimmed = key.trim();
    if (trimmed.startsWith('sb_secret_')) return true;
    final parts = trimmed.split('.');
    if (parts.length == 3) {
      try {
        final payloadJson =
            utf8.decode(base64Url.decode(base64Url.normalize(parts[1])));
        final map = jsonDecode(payloadJson);
        if (map is Map && map['role'] == 'service_role') {
          return true;
        }
      } catch (_) {}
    }
    return false;
  }

  static Future<void> load() async {
    final envUrl = _envSupabaseUrl.trim();
    if (envUrl.isNotEmpty) {
      supabaseUrl = isValidHttpsUrl(envUrl) ? envUrl : '';
    }
    final envKey = _envSupabaseAnonKey.trim();
    if (envKey.isNotEmpty) {
      supabaseAnonKey = isForbiddenSecretKey(envKey) ? '' : envKey;
    }
    final envTurnUrl = _envTurnUrl.trim();
    if (envTurnUrl.isNotEmpty) {
      turnUrl = envTurnUrl;
    }
    final envTurnUsername = _envTurnUsername.trim();
    if (envTurnUsername.isNotEmpty) {
      turnUsername = envTurnUsername;
    }
    final envTurnCredential = _envTurnCredential.trim();
    if (envTurnCredential.isNotEmpty) {
      turnCredential = envTurnCredential;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      if (envUrl.isEmpty) {
        final storedUrl = prefs.getString(_prefSupabaseUrl) ?? '';
        supabaseUrl = isValidHttpsUrl(storedUrl) ? storedUrl.trim() : '';
      }
      if (envKey.isEmpty) {
        final storedKey = prefs.getString(_prefSupabaseAnonKey) ?? '';
        supabaseAnonKey =
            isForbiddenSecretKey(storedKey) ? '' : storedKey.trim();
      }
      if (envTurnUrl.isEmpty) {
        turnUrl = (prefs.getString(_prefTurnUrl) ?? '').trim();
      }
      if (envTurnUsername.isEmpty) {
        turnUsername = (prefs.getString(_prefTurnUsername) ?? '').trim();
      }
      if (envTurnCredential.isEmpty) {
        turnCredential = (prefs.getString(_prefTurnCredential) ?? '').trim();
      }
    } catch (_) {
      // Restricted browser storage modes must not abort startup before runApp().
    }
  }

  static Future<void> saveBackendConfig({
    required String url,
    required String anonKey,
    String turnServerUrl = '',
    String turnUser = '',
    String turnPass = '',
  }) async {
    final cleanUrl = url.trim();
    final cleanKey = anonKey.trim();
    if (!isValidHttpsUrl(cleanUrl)) {
      throw ArgumentError('Supabase URL must use a valid https:// host.');
    }
    if (isForbiddenSecretKey(cleanKey)) {
      throw ArgumentError('Admin/secret Supabase keys cannot be stored on client.');
    }
    final prefs = await SharedPreferences.getInstance();
    supabaseUrl = cleanUrl;
    supabaseAnonKey = cleanKey;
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
