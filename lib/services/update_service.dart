import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/app_config.dart';
import '../l10n/app_strings.dart';
import 'notification_service.dart';

class UpdateInfo {
  final String latestVersion;
  final int buildNumber;
  final bool isCritical;
  final String title;
  final String message;
  final String downloadUrl;

  const UpdateInfo({
    required this.latestVersion,
    required this.buildNumber,
    required this.isCritical,
    required this.title,
    required this.message,
    required this.downloadUrl,
  });

  factory UpdateInfo.fromMap(Map<String, dynamic> map) {
    return UpdateInfo(
      latestVersion: (map['latest_version'] as String? ?? '1.0.0').trim(),
      buildNumber: (map['build_number'] as num?)?.toInt() ?? 1,
      isCritical: map['is_critical'] as bool? ?? false,
      title: (map['title'] as String?)?.trim().isNotEmpty == true
          ? (map['title'] as String).trim()
          : 'Yeni Güncelleme Mevcut',
      message: (map['message'] as String?)?.trim().isNotEmpty == true
          ? (map['message'] as String).trim()
          : 'Daha iyi performans ve yeni özellikler için lütfen uygulamayı güncelleyin.',
      downloadUrl: (map['download_url'] as String? ?? '').trim(),
    );
  }

  String get versionTag => '$latestVersion+$buildNumber';
}

class UpdateService {
  UpdateService._();

  static const String _prefSkippedVersion = 'ekipchat_skipped_update_version';
  static const String _prefNotifiedVersion = 'ekipchat_notified_update_version';
  static String? _lastPromptedTag;
  static bool _dialogShowing = false;
  static RealtimeChannel? _releaseChannel;

  /// Compares two semantic version strings (e.g. "1.0.2" vs "1.0.0").
  /// Returns > 0 if [a] > [b], < 0 if [a] < [b], 0 if equal.
  static int compareVersions(String a, String b) {
    final partsA =
        a.split('+').first.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    final partsB =
        b.split('+').first.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    final maxLen = partsA.length > partsB.length ? partsA.length : partsB.length;
    for (var i = 0; i < maxLen; i++) {
      final va = i < partsA.length ? partsA[i] : 0;
      final vb = i < partsB.length ? partsB[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }

  /// Only allow safe HTTPS download URLs without embedded credentials/control chars.
  static bool isAllowedDownloadUrl(String rawUrl) =>
      AppConfig.isValidHttpsUrl(rawUrl);

  static bool isNewerThanCurrent(UpdateInfo info) {
    final cmp = compareVersions(info.latestVersion, AppConfig.appVersion);
    if (cmp > 0) return true;
    if (cmp == 0 && info.buildNumber > AppConfig.appBuildNumber) return true;
    return false;
  }

  static Future<UpdateInfo?> fetchAvailableUpdate() async {
    if (kIsWeb || !AppConfig.isConfigured) return null;
    try {
      final platform = defaultTargetPlatform == TargetPlatform.iOS
          ? 'ios'
          : (defaultTargetPlatform == TargetPlatform.android ? 'android' : 'all');

      final rows = await Supabase.instance.client
          .from('app_releases')
          .select()
          .inFilter('platform', ['all', platform])
          .order('created_at', ascending: false)
          .limit(10);

      if (rows.isEmpty) return null;

      final candidates = rows
          .map((r) => UpdateInfo.fromMap(r))
          .where((u) => isAllowedDownloadUrl(u.downloadUrl) && isNewerThanCurrent(u))
          .toList();

      if (candidates.isEmpty) return null;

      candidates.sort((a, b) {
        final c = compareVersions(b.latestVersion, a.latestVersion);
        if (c != 0) return c;
        return b.buildNumber.compareTo(a.buildNumber);
      });

      final newest = candidates.first;
      final anyCritical = candidates.any((u) => u.isCritical);

      final effective = UpdateInfo(
        latestVersion: newest.latestVersion,
        buildNumber: newest.buildNumber,
        isCritical: anyCritical || newest.isCritical,
        title: newest.title,
        message: newest.message,
        downloadUrl: newest.downloadUrl,
      );

      final prefs = await SharedPreferences.getInstance();
      final lastNotified = prefs.getString(_prefNotifiedVersion);
      if (lastNotified != effective.versionTag) {
        await prefs.setString(_prefNotifiedVersion, effective.versionTag);
        unawaited(
          NotificationService.showUpdateAvailableNotification(
            latestVersion: effective.latestVersion,
          ),
        );
      }

      if (!effective.isCritical) {
        final skipped = prefs.getString(_prefSkippedVersion);
        if (skipped == effective.versionTag) {
          return null;
        }
      }

      return effective;
    } catch (_) {
      return null;
    }
  }

  static Future<void> checkAndPrompt(
    BuildContext context, {
    bool force = false,
  }) async {
    if (_dialogShowing) return;

    final info = await fetchAvailableUpdate();
    if (info == null || !context.mounted) return;
    if (!force && !info.isCritical && _lastPromptedTag == info.versionTag) {
      return;
    }
    _lastPromptedTag = info.versionTag;

    await showUpdateDialog(context, info);
  }

  /// Watches `app_releases` via Supabase Realtime so already-open apps notify immediately
  /// with "Yeni güncelleme geldi" as soon as a release is published.
  static void startRealtimeWatch(GlobalKey<NavigatorState> navigatorKey) {
    if (kIsWeb || !AppConfig.isConfigured || _releaseChannel != null) return;
    try {
      final client = Supabase.instance.client;
      _releaseChannel = client
          .channel('public:app_releases_watch')
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'app_releases',
            callback: (_) {
              final ctx = navigatorKey.currentContext;
              if (ctx != null && ctx.mounted) {
                unawaited(checkAndPrompt(ctx, force: true));
              }
            },
          )
          .subscribe();
    } catch (_) {}
  }

  static void stopRealtimeWatch() {
    final ch = _releaseChannel;
    _releaseChannel = null;
    if (ch != null) {
      unawaited(Supabase.instance.client.removeChannel(ch));
    }
  }

  static Future<void> showUpdateDialog(
    BuildContext context,
    UpdateInfo info,
  ) async {
    if (_dialogShowing) return;
    _dialogShowing = true;
    try {
      await showCupertinoDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => PopScope(
          canPop: !info.isCritical,
          child: CupertinoAlertDialog(
            title: Text(info.title),
            content: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                children: [
                  Text(info.message),
                  const SizedBox(height: 8),
                  Text(
                    '${AppStrings.of(ctx).isTr ? 'Sürüm' : 'Version'}: v${info.latestVersion} (${info.buildNumber})',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              if (!info.isCritical)
                CupertinoDialogAction(
                  onPressed: () async {
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setString(_prefSkippedVersion, info.versionTag);
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  },
                  child: Text(
                    AppStrings.of(ctx).isTr
                        ? 'Güncellemeyi Atla'
                        : 'Skip Update',
                  ),
                ),
              CupertinoDialogAction(
                isDefaultAction: true,
                onPressed: () async {
                  if (isAllowedDownloadUrl(info.downloadUrl)) {
                    final uri = Uri.parse(info.downloadUrl.trim());
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                  if (!info.isCritical && ctx.mounted) {
                    Navigator.of(ctx).pop();
                  }
                },
                child: Text(
                  AppStrings.of(ctx).isTr
                      ? 'Güncellemeyi İndir'
                      : 'Download Update',
                ),
              ),
            ],
          ),
        ),
      );
    } finally {
      _dialogShowing = false;
    }
  }
}
