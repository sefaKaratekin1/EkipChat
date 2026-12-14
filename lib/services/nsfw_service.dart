import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nsfw_detect/nsfw_detect.dart';

/// Result of an on-device NSFW image classification scan.
class NsfwScanOutcome {
  final bool isNsfw;
  final bool failed;
  final String? error;

  const NsfwScanOutcome({
    required this.isNsfw,
    this.failed = false,
    this.error,
  });
}

/// On-device lightweight NSFW image detector (TFLite on Android, CoreML on iOS,
/// NSFWJS/ONNX-WASM on Web). Keeps APK binary size minimal by loading the
/// compact model dynamically and caching it locally.
class NsfwService {
  NsfwService._();

  static Future<void>? _warmUpFuture;

  /// Preloads the lightweight on-device model safely in the background.
  static Future<void> warmUp() {
    _warmUpFuture ??= _doWarmUp();
    return _warmUpFuture!;
  }

  static Future<void> _doWarmUp() async {
    try {
      await NsfwDetector.instance.init();
    } catch (_) {
      _warmUpFuture = null;
    }
  }

  /// Scans raw image bytes on-device before encryption & upload.
  static Future<NsfwScanOutcome> scanImageBytes(Uint8List bytes) async {
    try {
      await warmUp();
      final result = await NsfwDetector.instance.scanBytes(bytes);
      return NsfwScanOutcome(isNsfw: result.isNsfw);
    } catch (e) {
      return NsfwScanOutcome(
        isNsfw: false,
        failed: true,
        error: e.toString(),
      );
    }
  }
}
