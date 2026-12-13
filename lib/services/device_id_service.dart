import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'secure_key_store.dart';

/// Produces a stable, privacy-preserving device identifier used to enforce
/// the 1-account-per-device registration limit.
///
/// - Android: hashes `Settings.Secure.ANDROID_ID` (persists across sign-out and reinstall).
/// - iOS: persists a Keychain-backed token derived from `identifierForVendor` / UUIDv4
///   so signing out or reinstalling keeps the device bound.
class DeviceIdService {
  DeviceIdService._();

  static const MethodChannel _channel = MethodChannel('com.ekipchat/device_id');
  static const String _prefDeviceToken = 'ekipchat_device_token_v1';
  static String? _cachedDeviceId;

  static String hashNativeId(String platform, String rawId) {
    final normalized = rawId.trim().toLowerCase();
    return sha256
        .convert(utf8.encode('ekipchat:device:v1:$platform:$normalized'))
        .toString();
  }

  static Future<String?> _getNativeId() async {
    try {
      final res = await _channel.invokeMethod<String>('getNativeDeviceId');
      if (res != null && res.trim().isNotEmpty) {
        return res.trim();
      }
    } catch (_) {}
    return null;
  }

  static Future<String> getDeviceId() async {
    if (_cachedDeviceId != null && _cachedDeviceId!.isNotEmpty) {
      return _cachedDeviceId!;
    }

    final prefs = await SharedPreferences.getInstance();
    String? storedSecure;
    try {
      storedSecure = await SecureKeyStore.loadDeviceToken();
    } catch (_) {}
    final storedPref = prefs.getString(_prefDeviceToken);

    String resolved;
    if (kIsWeb) {
      resolved = storedSecure ??
          storedPref ??
          hashNativeId('web', const Uuid().v4());
    } else if (Platform.isAndroid) {
      final androidId = await _getNativeId();
      if (androidId != null &&
          androidId.isNotEmpty &&
          androidId != '9774d56d682e549c') {
        resolved = hashNativeId('android', androidId);
      } else {
        resolved = storedSecure ??
            storedPref ??
            hashNativeId('android-fallback', const Uuid().v4());
      }
    } else if (Platform.isIOS) {
      // iOS Keychain survives app sign-out and reinstalls; prefer existing token first.
      if (storedSecure != null && storedSecure.isNotEmpty) {
        resolved = storedSecure;
      } else if (storedPref != null && storedPref.isNotEmpty) {
        resolved = storedPref;
      } else {
        final idfv = await _getNativeId();
        resolved = (idfv != null && idfv.isNotEmpty)
            ? hashNativeId('ios', idfv)
            : hashNativeId('ios-fallback', const Uuid().v4());
      }
    } else {
      resolved = storedSecure ??
          storedPref ??
          hashNativeId('other', const Uuid().v4());
    }

    _cachedDeviceId = resolved;
    try {
      if (storedSecure != resolved) {
        await SecureKeyStore.saveDeviceToken(resolved);
      }
    } catch (_) {}
    if (storedPref != resolved) {
      await prefs.setString(_prefDeviceToken, resolved);
    }

    return resolved;
  }
}
