import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/models.dart';

/// Persists the user's unlocked PrivateKeyBundle and cached conversation epoch keys
/// inside OS-level secure storage (iOS Keychain / Android Keystore).
class SecureKeyStore {
  SecureKeyStore._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static const String _bundleKeyPrefix = 'ekipchat_bundle_v1_';
  static const String _epochKeyPrefix = 'ekipchat_epoch_v1_';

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

  static Future<void> clearAll() async {
    await _storage.deleteAll();
  }
}
