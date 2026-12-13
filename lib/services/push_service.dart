import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';
import 'device_id_service.dart';

/// Native Android FCM push token synchronization service.
/// iOS push is intentionally omitted (no paid Apple Developer account).
class PushService {
  PushService._();

  static const MethodChannel _channel = MethodChannel('com.ekipchat/push');
  static bool _handlerAttached = false;
  static String? _cachedToken;

  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  /// Validates an FCM registration token before sending it to the server.
  static bool isValidToken(String? token) {
    if (token == null) return false;
    final clean = token.trim();
    if (clean.length < 20 || clean.length > 512) return false;
    for (var i = 0; i < clean.length; i++) {
      final code = clean.codeUnitAt(i);
      if (code < 0x21 || code > 0x7E) return false;
    }
    return true;
  }

  /// Syncs the device's Android FCM token with Supabase for the active user.
  static Future<void> syncTokenForCurrentUser() async {
    if (!isSupported || !AppConfig.isConfigured) return;
    if (Supabase.instance.client.auth.currentUser == null) return;

    if (!_handlerAttached) {
      _handlerAttached = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onTokenRefresh' && call.arguments is String) {
          await _registerToken(call.arguments as String);
        }
      });
    }

    try {
      final configured =
          await _channel.invokeMethod<bool>('isPushConfigured') ?? false;
      if (!configured) return;

      final token = await _channel.invokeMethod<String>('getFcmToken');
      await _registerToken(token);
    } catch (_) {
      // Never block app startup if Firebase/Play Services is unavailable.
    }
  }

  static Future<void> _registerToken(String? rawToken) async {
    if (!isValidToken(rawToken)) return;
    final client = Supabase.instance.client;
    if (client.auth.currentUser == null) return;

    final clean = rawToken!.trim();
    _cachedToken = clean;

    try {
      final deviceId = await DeviceIdService.getDeviceId();
      await client.rpc(
        'register_push_token',
        params: {
          'p_token': clean,
          'p_platform': 'android',
          'p_device_id': deviceId,
        },
      );
    } catch (_) {
      // Migration 011 may not be applied yet or device may be offline.
    }
  }

  /// Unregisters the Android push token for the signing-out user.
  static Future<void> clearTokenOnSignOut() async {
    if (!isSupported || !AppConfig.isConfigured) {
      _cachedToken = null;
      return;
    }

    var token = _cachedToken;
    if (token == null) {
      try {
        token = await _channel.invokeMethod<String>('getFcmToken');
      } catch (_) {}
    }

    if (isValidToken(token)) {
      try {
        await Supabase.instance.client.rpc(
          'unregister_push_token',
          params: {'p_token': token!.trim()},
        );
      } catch (_) {}
    }
    _cachedToken = null;
  }
}
