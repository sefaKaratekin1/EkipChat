import 'dart:async';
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
  static final ValueNotifier<String> statusNotifier = ValueNotifier<String>('');
  static bool _handlerAttached = false;
  static bool _syncedSuccessfully = false;
  static Timer? _retryTimer;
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

  static void _scheduleRetryIfNeeded() {
    if (_syncedSuccessfully || !isSupported) return;
    _retryTimer?.cancel();
    _retryTimer = Timer(const Duration(seconds: 6), () {
      if (!_syncedSuccessfully) {
        unawaited(syncTokenForCurrentUser());
      }
    });
  }

  /// Syncs the device's Android FCM token with Supabase for the active user.
  static Future<void> syncTokenForCurrentUser() async {
    if (!isSupported || !AppConfig.isConfigured) return;
    if (Supabase.instance.client.auth.currentUser == null) return;

    if (!_handlerAttached) {
      _handlerAttached = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onTokenRefresh' && call.arguments is String) {
          await _registerToken(
            call.arguments as String,
            notificationsAllowed: true,
          );
        }
      });
    }

    try {
      var firebaseConfigured = false;
      var notificationsAllowed = true;

      try {
        final diag = await _channel.invokeMapMethod<String, dynamic>(
          'getPushDiagnostics',
        );
        if (diag != null) {
          firebaseConfigured = diag['firebaseConfigured'] == true;
          notificationsAllowed = diag['notificationsAllowed'] != false;
        }
      } catch (_) {
        firebaseConfigured =
            await _channel.invokeMethod<bool>('isPushConfigured') ?? false;
      }

      if (!firebaseConfigured) {
        statusNotifier.value = 'Firebase yapılandırılmadı';
        return;
      }

      if (!notificationsAllowed) {
        statusNotifier.value = 'Android bildirim izni kapalı';
      }

      final token = await _channel.invokeMethod<String>('getFcmToken');
      if (!isValidToken(token)) {
        statusNotifier.value = 'FCM token alınamadı (Play Services / internet)';
        _scheduleRetryIfNeeded();
        return;
      }

      await _registerToken(
        token,
        notificationsAllowed: notificationsAllowed,
      );
    } catch (_) {
      statusNotifier.value = 'Push servisi başlatılamadı (tekrar denenecek)';
      _scheduleRetryIfNeeded();
    }
  }

  static Future<void> _registerToken(
    String? rawToken, {
    required bool notificationsAllowed,
  }) async {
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
      _syncedSuccessfully = true;
      _retryTimer?.cancel();
      _retryTimer = null;
      statusNotifier.value = notificationsAllowed
          ? 'Anlık arka plan bildirimi aktif (FCM)'
          : 'Token kayıtlı — Android bildirim izni kapalı';
    } catch (_) {
      _syncedSuccessfully = false;
      statusNotifier.value = 'Push kaydı başarısız (tekrar denenecek)';
      _scheduleRetryIfNeeded();
    }
  }

  /// Unregisters the Android push token for the signing-out user.
  static Future<void> clearTokenOnSignOut() async {
    _retryTimer?.cancel();
    _retryTimer = null;
    _syncedSuccessfully = false;
    statusNotifier.value = '';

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
