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
      const newerVer = UpdateInfo(
        latestVersion: '1.0.4',
        buildNumber: 3,
        isCritical: true,
        title: 'Kritik',
        message: 'Güncelleyin',
        downloadUrl: 'https://example.com',
      );
      expect(UpdateService.isNewerThanCurrent(newerVer), isTrue);

      const sameVerNewBuild = UpdateInfo(
        latestVersion: '1.0.3',
        buildNumber: 4,
        isCritical: false,
        title: 'Opsiyonel',
        message: 'Yeni build',
        downloadUrl: 'https://example.com',
      );
      expect(UpdateService.isNewerThanCurrent(sameVerNewBuild), isTrue);

      const sameCurrent = UpdateInfo(
        latestVersion: '1.0.3',
        buildNumber: 3,
        isCritical: false,
        title: 'Aynı',
        message: 'Aynı',
        downloadUrl: 'https://example.com',
      );
      expect(UpdateService.isNewerThanCurrent(sameCurrent), isFalse);
    });
  });
}
