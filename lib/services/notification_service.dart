import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'web_bridge.dart';

/// Local notifications service (works free on both iOS and Android without APNs).
class NotificationService {
  NotificationService._();

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static const String _prefEnabled = 'ekipchat_notifications_enabled';
  static bool _initialized = false;
  static bool enabled = true;

  static Future<void> initialize() async {
    final prefs = await SharedPreferences.getInstance();
    enabled = prefs.getBool(_prefEnabled) ?? true;

    if (_initialized || kIsWeb) return;

    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );
    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
      macOS: darwinSettings,
    );

    await _plugin.initialize(initSettings);

    if (defaultTargetPlatform == TargetPlatform.android) {
      final androidImpl = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await androidImpl?.requestNotificationsPermission();
    }

    _initialized = true;
  }

  static Future<String> requestWebPermission() =>
      requestWebNotificationPermission();

  static String get webPermissionStatus => getWebNotificationPermission();

  static Future<void> setEnabled(bool value) async {
    enabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefEnabled, value);
  }

  static Future<void> showMessageNotification({
    required String title,
    required String body,
    required String conversationId,
  }) async {
    if (!enabled) return;
    if (kIsWeb) {
      await showWebNotification(
        title: title,
        body: body,
        tag: 'msg:$conversationId',
      );
      return;
    }
    if (!_initialized) return;

    const androidDetails = AndroidNotificationDetails(
      'ekipchat_messages',
      'Şifreli Mesajlar',
      channelDescription: 'Gelen uçtan uca şifreli mesaj bildirimleri',
      importance: Importance.high,
      priority: Priority.high,
    );
    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );

    await _plugin.show(
      conversationId.hashCode & 0x7FFFFFFF,
      title,
      body,
      const NotificationDetails(
        android: androidDetails,
        iOS: darwinDetails,
      ),
      payload: conversationId,
    );
  }

  static Future<void> showIncomingCallNotification({
    required String callerName,
    required bool isVideo,
    required String callId,
  }) async {
    if (!enabled) return;
    final callBody = isVideo ? 'Gelen görüntülü arama...' : 'Gelen sesli arama...';
    if (kIsWeb) {
      await showWebNotification(
        title: callerName,
        body: callBody,
        tag: 'call:$callId',
      );
      return;
    }
    if (!_initialized) return;

    const androidDetails = AndroidNotificationDetails(
      'ekipchat_calls',
      'Gelen Aramalar',
      channelDescription: 'Sesli ve görüntülü arama bildirimleri',
      importance: Importance.max,
      priority: Priority.max,
      fullScreenIntent: true,
    );
    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
      interruptionLevel: InterruptionLevel.timeSensitive,
    );

    await _plugin.show(
      callId.hashCode & 0x7FFFFFFF,
      callerName,
      isVideo ? 'Gelen görüntülü arama...' : 'Gelen sesli arama...',
      const NotificationDetails(
        android: androidDetails,
        iOS: darwinDetails,
      ),
      payload: 'call:$callId',
    );
  }

  static Future<void> showModTicketNotification({
    required String ticketCode,
    required String subject,
    required String categoryPrefix,
  }) async {
    if (!enabled) return;
    const title = 'İlgilenmeniz gereken bir ticket var';
    final body = '$categoryPrefix $ticketCode · $subject';
    if (kIsWeb) {
      await showWebNotification(
        title: title,
        body: body,
        tag: 'mod-ticket:$ticketCode',
      );
      return;
    }
    if (!_initialized) return;

    const androidDetails = AndroidNotificationDetails(
      'ekipchat_mod_tickets',
      'Moderatör Ticket Bildirimleri',
      channelDescription: 'Yeni gelen destek ticket bildirimleri',
      importance: Importance.high,
      priority: Priority.high,
    );
    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );

    await _plugin.show(
      ticketCode.hashCode & 0x7FFFFFFF,
      title,
      body,
      const NotificationDetails(
        android: androidDetails,
        iOS: darwinDetails,
      ),
      payload: 'mod-ticket:$ticketCode',
    );
  }

  static Future<void> showUpdateAvailableNotification({
    required String latestVersion,
  }) async {
    if (!enabled) return;
    const title = 'Yeni güncelleme geldi';
    final body =
        'EkipChat v$latestVersion yayınlandı. Güncellemek için dokunun.';
    if (kIsWeb) {
      await showWebNotification(
        title: title,
        body: body,
        tag: 'app-update:$latestVersion',
      );
      return;
    }
    if (!_initialized) return;

    const androidDetails = AndroidNotificationDetails(
      'ekipchat_updates',
      'Uygulama Güncellemeleri',
      channelDescription: 'Yeni EkipChat sürümü yayınlandığında bildirim verir',
      importance: Importance.high,
      priority: Priority.high,
    );
    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );

    await _plugin.show(
      'update:$latestVersion'.hashCode & 0x7FFFFFFF,
      title,
      body,
      const NotificationDetails(
        android: androidDetails,
        iOS: darwinDetails,
      ),
      payload: 'app_update:$latestVersion',
    );
  }

  static Future<void> showSocialNotification({
    required String title,
    required String body,
    required String tag,
  }) async {
    if (!enabled) return;
    if (kIsWeb) {
      await showWebNotification(
        title: title,
        body: body,
        tag: tag,
      );
      return;
    }
    if (!_initialized) return;

    const androidDetails = AndroidNotificationDetails(
      'ekipchat_social',
      'Akış Bildirimleri',
      channelDescription: 'Gönderi beğenileri, yorumlar ve yanıt bildirimleri',
      importance: Importance.high,
      priority: Priority.high,
    );
    const darwinDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );

    await _plugin.show(
      tag.hashCode & 0x7FFFFFFF,
      title,
      body,
      const NotificationDetails(
        android: androidDetails,
        iOS: darwinDetails,
      ),
      payload: tag,
    );
  }
}
