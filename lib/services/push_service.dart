import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';
import 'device_id_service.dart';
import 'notification_service.dart';
import 'web_bridge.dart';

/// Cross-platform background push registration service:
/// - Android native: FCM token sync via MethodChannel.
/// - Web & iOS 16.4+ Home Screen PWA: RFC 8291/8292 VAPID Web Push subscription.
class PushService {
  PushService._();

  static const MethodChannel _channel = MethodChannel('com.ekipchat/push');
  static final ValueNotifier<String> statusNotifier = ValueNotifier<String>('');
  static bool _handlerAttached = false;
  static bool _syncedSuccessfully = false;
  static Timer? _retryTimer;
  static String? _cachedToken;
  static String? _cachedWebEndpoint;

  static bool get isAndroidNative =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool get isSupported => kIsWeb || isAndroidNative;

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

  /// Validates a Web Push subscription object returned by PushManager.
  static bool isValidWebPushSubscription({
    required String endpoint,
    required String p256dh,
    required String auth,
  }) {
    final cleanEp = endpoint.trim();
    final cleanP256dh = p256dh.trim();
    final cleanAuth = auth.trim();
    if (cleanEp.length < 20 || cleanEp.length > 2048) return false;
    final uri = Uri.tryParse(cleanEp);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return false;
    if (cleanP256dh.length < 40 || cleanP256dh.length > 256) return false;
    if (cleanAuth.length < 16 || cleanAuth.length > 128) return false;
    return true;
  }

  static void _scheduleRetryIfNeeded() {
    if (_syncedSuccessfully || !isAndroidNative) return;
    _retryTimer?.cancel();
    _retryTimer = Timer(const Duration(seconds: 6), () {
      if (!_syncedSuccessfully) {
        unawaited(syncTokenForCurrentUser());
      }
    });
  }

  /// Syncs Android FCM or Web/PWA VAPID push subscription with Supabase for the active user.
  static Future<void> syncTokenForCurrentUser() async {
    if (!isSupported || !AppConfig.isConfigured) return;
    if (Supabase.instance.client.auth.currentUser == null) return;

    if (kIsWeb) {
      await _syncWebPushForCurrentUser();
      return;
    }

    if (!isAndroidNative) return;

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

  static Future<void> _syncWebPushForCurrentUser() async {
    if (!NotificationService.enabled) {
      statusNotifier.value = 'Bildirimler kapalı';
      return;
    }
    if (isWebIosSafari() && !isWebStandalonePwa()) {
      statusNotifier.value =
          'iOS arka plan bildirimi için Ana Ekrana Ekle gerekli';
      return;
    }
    if (getWebPushSupport() != 'supported') {
      statusNotifier.value = 'Bu tarayıcı arka plan Web Push desteklemiyor';
      return;
    }

    final perm = NotificationService.webPermissionStatus;
    if (perm == 'denied') {
      statusNotifier.value = 'Tarayıcı bildirim izni engellendi';
      return;
    }
    if (perm != 'granted') {
      statusNotifier.value = 'Arka plan bildirimi için bildirim iznini açın';
      return;
    }

    final client = Supabase.instance.client;
    try {
      final rawKey = await client.rpc<dynamic>('get_web_push_public_key');
      final publicKey = (rawKey is String ? rawKey : '').trim();
      if (publicKey.isEmpty) {
        statusNotifier.value = 'Web Push sunucu anahtarı hazır değil';
        return;
      }

      final rawSub = await subscribeWebPush(publicKey);
      if (rawSub == null || rawSub.isEmpty) {
        statusNotifier.value = 'Web Push aboneliği oluşturulamadı';
        return;
      }

      final decoded = jsonDecode(rawSub);
      if (decoded is! Map) {
        statusNotifier.value = 'Web Push abonelik verisi geçersiz';
        return;
      }

      final endpoint = (decoded['endpoint'] as String? ?? '').trim();
      final p256dh = (decoded['p256dh'] as String? ?? '').trim();
      final auth = (decoded['auth'] as String? ?? '').trim();
      final userAgent = (decoded['userAgent'] as String? ?? '').trim();
      if (!isValidWebPushSubscription(
        endpoint: endpoint,
        p256dh: p256dh,
        auth: auth,
      )) {
        statusNotifier.value = 'Web Push anahtarları doğrulanamadı';
        return;
      }

      final deviceId = await DeviceIdService.getDeviceId();
      await client.rpc<void>(
        'register_web_push_subscription',
        params: {
          'p_endpoint': endpoint,
          'p_p256dh': p256dh,
          'p_auth': auth,
          'p_device_id': deviceId,
          'p_user_agent': userAgent,
        },
      );

      _cachedWebEndpoint = endpoint;
      _syncedSuccessfully = true;
      statusNotifier.value = 'Arka plan Web Push aktif';
    } catch (_) {
      statusNotifier.value = 'Web Push kaydı başarısız (tekrar deneyin)';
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

  /// Unregisters the active device's push token/subscription for the signing-out user.
  static Future<void> clearTokenOnSignOut() async {
    _retryTimer?.cancel();
    _retryTimer = null;
    _syncedSuccessfully = false;
    statusNotifier.value = '';

    if (!isSupported || !AppConfig.isConfigured) {
      _cachedToken = null;
      _cachedWebEndpoint = null;
      return;
    }

    if (kIsWeb) {
      final endpoint = (await unsubscribeWebPush()) ?? _cachedWebEndpoint;
      _cachedWebEndpoint = null;
      if (endpoint != null &&
          endpoint.trim().length >= 20 &&
          Supabase.instance.client.auth.currentUser != null) {
        try {
          await Supabase.instance.client.rpc<void>(
            'unregister_web_push_subscription',
            params: {'p_endpoint': endpoint.trim()},
          );
        } catch (_) {}
      }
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
