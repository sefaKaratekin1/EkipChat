import 'dart:convert';
import 'dart:typed_data';

import 'package:video_player/video_player.dart';

import 'web_bridge.dart';

class PreparedFeedVideo {
  final Uint8List videoBytes;
  final Uint8List? thumbnailBytes;
  final int durationMs;
  final String mimeType;

  const PreparedFeedVideo({
    required this.videoBytes,
    this.thumbnailBytes,
    required this.durationMs,
    this.mimeType = 'video/mp4',
  });
}

class FeedVideoPlaybackHandle {
  final VideoPlayerController controller;
  final String? blobUrl;
  final String? tempFilePath;

  const FeedVideoPlaybackHandle({
    required this.controller,
    this.blobUrl,
    this.tempFilePath,
  });

  Future<void> dispose() async {
    try {
      await controller.dispose();
    } catch (_) {}
    if (blobUrl != null && blobUrl!.isNotEmpty) {
      revokeWebBlobUrl(blobUrl!);
    }
  }
}

/// Web path: probes duration & captures JPEG poster thumbnail via HTML5 <video>+<canvas>.
/// Rejects videos longer than [maxDurationMs] or larger than [maxBytes].
Future<PreparedFeedVideo> prepareFeedVideo({
  required Uint8List rawBytes,
  String? filePath,
  String mimeType = 'video/mp4',
  int maxDurationMs = 30000,
  int maxBytes = 25 * 1024 * 1024,
}) async {
  if (rawBytes.isEmpty) {
    throw ArgumentError('Video dosyası boş.');
  }
  if (rawBytes.length > maxBytes) {
    throw ArgumentError(
      'Web sürümünde video sıkıştırma yapılamıyor; lütfen en fazla 25 MB MP4 seçin.',
    );
  }
  final probe = await probeWebVideoBytes(rawBytes, mimeType: mimeType);
  final durationMs = (probe?['durationMs'] as num?)?.toInt() ?? 0;
  if (durationMs > maxDurationMs + 500) {
    throw ArgumentError('Video süresi en fazla 30 saniye olabilir.');
  }
  Uint8List? thumb;
  final thumbB64 = (probe?['thumbnailB64'] as String? ?? '').trim();
  if (thumbB64.isNotEmpty) {
    try {
      thumb = base64Decode(thumbB64);
    } catch (_) {}
  }
  return PreparedFeedVideo(
    videoBytes: rawBytes,
    thumbnailBytes: thumb,
    durationMs: durationMs > 0 ? durationMs : 1000,
    mimeType: mimeType,
  );
}

/// Creates a Web `VideoPlayerController` backed by a local in-memory Blob URL.
Future<FeedVideoPlaybackHandle> openFeedVideoPlayback({
  required String cacheId,
  required Uint8List clearVideoBytes,
  String mimeType = 'video/mp4',
}) async {
  final url = createWebBlobUrl(clearVideoBytes, mimeType);
  if (url == null || url.isEmpty) {
    throw StateError('Video oynatıcı adresi oluşturulamadı.');
  }
  final controller = VideoPlayerController.networkUrl(Uri.parse(url));
  await controller.initialize();
  return FeedVideoPlaybackHandle(
    controller: controller,
    blobUrl: url,
  );
}
