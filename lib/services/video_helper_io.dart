import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:video_compress_next/video_compress_next.dart';
import 'package:video_player/video_player.dart';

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
    final p = tempFilePath;
    if (p != null && p.isNotEmpty) {
      try {
        final f = File(p);
        if (await f.exists()) {
          await f.delete();
        }
      } catch (_) {}
    }
  }
}

int _durationToMs(Object? raw) {
  if (raw is Duration) return raw.inMilliseconds;
  if (raw is num) return raw.round();
  return 0;
}

/// Mobile path (Android/iOS): checks <= 30s, hardware-compresses to 720p H.264 MP4
/// (Media3 on Android, AVFoundation on iOS), and extracts a lightweight JPEG thumbnail.
Future<PreparedFeedVideo> prepareFeedVideo({
  required Uint8List rawBytes,
  String? filePath,
  String mimeType = 'video/mp4',
  int maxDurationMs = 30000,
  int maxBytes = 25 * 1024 * 1024,
}) async {
  File? ownTempInput;
  String? workingPath = filePath;
  try {
    if (workingPath == null || workingPath.isEmpty) {
      final dir = await getTemporaryDirectory();
      ownTempInput = File(
        '${dir.path}/ekip_vid_in_${DateTime.now().millisecondsSinceEpoch}.mp4',
      );
      await ownTempInput.writeAsBytes(rawBytes, flush: true);
      workingPath = ownTempInput.path;
    }

    final meta = await VideoCompressor.getMediaInfo(workingPath);
    final rawDurMs = _durationToMs(meta.duration);
    if (rawDurMs > maxDurationMs + 500) {
      throw ArgumentError('Video süresi en fazla 30 saniye olabilir.');
    }

    String outputPath = workingPath;
    final finalDurationMs = rawDurMs;
    try {
      final task = VideoCompressor.compress(
        workingPath,
        options: const CompressOptions(
          maxShortSide: 720,
          frameRate: 30,
          includeAudio: true,
          codec: VideoCodec.h264,
        ),
      );
      final compressed = await task.result;
      if (compressed.path.isNotEmpty) {
        outputPath = compressed.path;
      }
    } catch (_) {
      // Fallback to original bytes only if within size limit.
    }

    final outFile = File(outputPath);
    final outBytes = await outFile.readAsBytes();
    if (outBytes.isEmpty) {
      throw StateError('Video işlenemedi.');
    }
    if (outBytes.length > maxBytes) {
      throw ArgumentError(
        'Video sıkıştırıldıktan sonra bile 25 MB sınırını aşıyor.',
      );
    }

    Uint8List? thumb;
    try {
      thumb = await VideoCompressor.getThumbnail(
        outputPath,
        position: Duration(milliseconds: finalDurationMs > 800 ? 400 : 0),
        maxSide: 640,
      );
    } catch (_) {}

    return PreparedFeedVideo(
      videoBytes: outBytes,
      thumbnailBytes: thumb,
      durationMs: finalDurationMs > 0 ? finalDurationMs : 1000,
      mimeType: 'video/mp4',
    );
  } finally {
    if (ownTempInput != null) {
      try {
        if (await ownTempInput.exists()) {
          await ownTempInput.delete();
        }
      } catch (_) {}
    }
  }
}

/// Writes decrypted MP4 bytes to a private temporary file and initializes `VideoPlayerController.file`.
Future<FeedVideoPlaybackHandle> openFeedVideoPlayback({
  required String cacheId,
  required Uint8List clearVideoBytes,
  String mimeType = 'video/mp4',
}) async {
  final dir = await getTemporaryDirectory();
  final safeId = cacheId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  final file = File(
    '${dir.path}/ekip_vid_${safeId}_${DateTime.now().millisecondsSinceEpoch}.mp4',
  );
  await file.writeAsBytes(clearVideoBytes, flush: true);
  final controller = VideoPlayerController.file(file);
  await controller.initialize();
  return FeedVideoPlaybackHandle(
    controller: controller,
    tempFilePath: file.path,
  );
}
