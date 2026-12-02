import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/models.dart';

/// Persists the user's unlocked PrivateKeyBundle, cached conversation epoch keys,
/// and the persistent device registration token inside OS-level secure storage
/// (iOS Keychain / Android Keystore).
class SecureKeyStore {
  SecureKeyStore._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static const String _bundleKeyPrefix = 'ekipchat_bundle_v1_';
  static const String _epochKeyPrefix = 'ekipchat_epoch_v1_';
  static const String _deviceTokenKey = 'ekipchat_device_token_v1';

  static Future<void> saveIdentityBundle(
    String userId,
    PrivateKeyBundle bundle,
  ) async {
    await _storage.write(
      key: '$_bundleKeyPrefix$userId',
      value: jsonEncode(bundle.toJson()),
    );
  }

  static Future<PrivateKeyBundle?> loadIdentityBundle(String userId) async {
    final raw = await _storage.read(key: '$_bundleKeyPrefix$userId');
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return PrivateKeyBundle.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveEpochKey({
    required String userId,
    required String conversationId,
    required int epoch,
    required Uint8List epochKey,
  }) async {
    await _storage.write(
      key: '$_epochKeyPrefix${userId}_${conversationId}_$epoch',
      value: base64Encode(epochKey),
    );
  }

  static Future<Uint8List?> loadEpochKey({
    required String userId,
    required String conversationId,
    required int epoch,
  }) async {
    final raw = await _storage.read(
      key: '$_epochKeyPrefix${userId}_${conversationId}_$epoch',
    );
    if (raw == null || raw.isEmpty) return null;
    try {
      return base64Decode(raw);
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveDeviceToken(String token) async {
    await _storage.write(key: _deviceTokenKey, value: token);
  }

  static Future<String?> loadDeviceToken() async {
    final raw = await _storage.read(key: _deviceTokenKey);
    if (raw == null || raw.trim().isEmpty) return null;
    return raw.trim();
  }

  /// Clears user session keys on sign-out while preserving the persistent device token.
  static Future<void> clearAll() async {
    final all = await _storage.readAll();
    for (final key in all.keys) {
      if (key.startsWith(_bundleKeyPrefix) || key.startsWith(_epochKeyPrefix)) {
        await _storage.delete(key: key);
      }
    }
  }
}
