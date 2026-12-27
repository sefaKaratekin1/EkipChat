import 'dart:convert';

import 'package:ekip_chat/config/app_config.dart';
import 'package:ekip_chat/services/update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UpdateService version comparison', () {
    test('compares semantic versions accurately', () {
      expect(UpdateService.compareVersions('1.0.1', '1.0.0'), greaterThan(0));
      expect(UpdateService.compareVersions('1.1.0', '1.0.9'), greaterThan(0));
      expect(UpdateService.compareVersions('2.0.0', '1.9.9'), greaterThan(0));
      expect(UpdateService.compareVersions('1.0.0', '1.0.0'), equals(0));
      expect(UpdateService.compareVersions('1.0.0', '1.0.1'), lessThan(0));
    });

    test('detects newer version or newer build number', () {
      final parts = AppConfig.appVersion
          .split('.')
          .map((p) => int.tryParse(p) ?? 0)
          .toList();
      final nextPatch =
          '${parts[0]}.${parts.length > 1 ? parts[1] : 0}.${(parts.length > 2 ? parts[2] : 0) + 1}';

      final newerVer = UpdateInfo(
        latestVersion: nextPatch,
        buildNumber: AppConfig.appBuildNumber,
        isCritical: true,
        title: 'Kritik',
        message: 'Güncelleyin',
        downloadUrl: 'https://example.com',
      );
      expect(UpdateService.isNewerThanCurrent(newerVer), isTrue);

      const sameVerNewBuild = UpdateInfo(
        latestVersion: AppConfig.appVersion,
        buildNumber: AppConfig.appBuildNumber + 1,
        isCritical: false,
        title: 'Opsiyonel',
        message: 'Yeni build',
        downloadUrl: 'https://example.com',
      );
      expect(UpdateService.isNewerThanCurrent(sameVerNewBuild), isTrue);

      const sameCurrent = UpdateInfo(
        latestVersion: AppConfig.appVersion,
        buildNumber: AppConfig.appBuildNumber,
        isCritical: false,
        title: 'Aynı',
        message: 'Aynı',
        downloadUrl: 'https://example.com',
      );
      expect(UpdateService.isNewerThanCurrent(sameCurrent), isFalse);
    });
  });

  group('UpdateService & AppConfig URL security checks', () {
    test('allows only clean https URLs for download and server config', () {
      expect(
        UpdateService.isAllowedDownloadUrl(
          'https://github.com/sefaKaratekin1/EkipChat/releases/download/v1.0.7/EkipChat.apk',
        ),
        isTrue,
      );
      expect(AppConfig.isValidHttpsUrl('https://xyz.supabase.co'), isTrue);

      expect(
        UpdateService.isAllowedDownloadUrl('http://example.com/app.apk'),
        isFalse,
      );
      expect(
        UpdateService.isAllowedDownloadUrl('javascript:alert(1)'),
        isFalse,
      );
      expect(
        UpdateService.isAllowedDownloadUrl('file:///etc/passwd'),
        isFalse,
      );
      expect(
        UpdateService.isAllowedDownloadUrl('https://user:pass@evil.com/app.apk'),
        isFalse,
      );
      expect(UpdateService.isAllowedDownloadUrl(''), isFalse);
      expect(AppConfig.isValidHttpsUrl('https://evil.com/path\n'), isFalse);
    });
    test('rejects sb_secret_ and service_role JWTs, allows publishable/anon keys', () {
      expect(AppConfig.isForbiddenSecretKey('sb_secret_1234567890'), isTrue);

      final header = base64Url.encode(utf8.encode('{"alg":"HS256"}'));
      final servicePayload =
          base64Url.encode(utf8.encode('{"role":"service_role"}'));
      final anonPayload = base64Url.encode(utf8.encode('{"role":"anon"}'));

      expect(
        AppConfig.isForbiddenSecretKey('$header.$servicePayload.sig'),
        isTrue,
      );
      expect(
        AppConfig.isForbiddenSecretKey('$header.$anonPayload.sig'),
        isFalse,
      );
      expect(
        AppConfig.isForbiddenSecretKey('sb_publishable_abcdef123456'),
        isFalse,
      );
    });
  });
}
