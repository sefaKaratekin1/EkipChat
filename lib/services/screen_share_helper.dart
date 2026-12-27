import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Cross-platform display/screen capture helper supporting:
/// - Web (getDisplayMedia)
/// - Android 14/15+ (MediaProjection consent first, then foreground service)
/// - iOS (ReplayKit in-app display capture via flutter_webrtc)
class ScreenShareHelper {
  ScreenShareHelper._();

  static const MethodChannel _channel =
      MethodChannel('com.ekipchat/screen_capture');

  static bool get isAndroidNative =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static bool get isIosNative =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// Requests screen capture permission and returns the captured [MediaStream].
  static Future<MediaStream> captureDisplayMedia({
    bool withAudio = false,
  }) async {
    if (isAndroidNative) {
      final granted = await Helper.requestCapturePermission();
      if (!granted) {
        throw StateError('Ekran paylaşımı izni verilmedi.');
      }
      try {
        await _channel.invokeMethod<bool>('startScreenCaptureService');
      } catch (_) {
        // Proceed even if service call reports an error; getDisplayMedia will surface OS denial.
      }
      try {
        return await navigator.mediaDevices.getDisplayMedia(
          <String, dynamic>{
            'video': true,
            'audio': false,
          },
        );
      } catch (_) {
        await stopAndroidForegroundService();
        rethrow;
      }
    }

    if (isIosNative) {
      return navigator.mediaDevices.getDisplayMedia(
        <String, dynamic>{
          'video': true,
          'audio': false,
        },
      );
    }

    // Web / Desktop browsers
    try {
      return await navigator.mediaDevices.getDisplayMedia(
        <String, dynamic>{
          'video': true,
          'audio': withAudio,
        },
      );
    } catch (_) {
      return navigator.mediaDevices.getDisplayMedia(
        <String, dynamic>{
          'video': true,
          'audio': false,
        },
      );
    }
  }

  /// Stops the Android MediaProjection foreground service if running.
  static Future<void> stopAndroidForegroundService() async {
    if (!isAndroidNative) return;
    try {
      await _channel.invokeMethod<bool>('stopScreenCaptureService');
    } catch (_) {}
  }
}
