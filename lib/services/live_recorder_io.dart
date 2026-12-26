import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_compress_next/video_compress_next.dart';

class RecordedLiveReplay {
  final Uint8List bytes;
  final Uint8List? thumbnailBytes;
  final int durationMs;
  final String mimeType;

  const RecordedLiveReplay({
    required this.bytes,
    this.thumbnailBytes,
    required this.durationMs,
    this.mimeType = 'video/mp4',
  });
}

/// Mobile implementation (Android/iOS) using flutter_webrtc's native MediaRecorder.
class LiveStreamRecorder {
  static const int _maxReplayBytes = 25 * 1024 * 1024;

  MediaRecorder? _recorder;
  String? _filePath;
  DateTime? _startedAt;
  bool _isRecording = false;

  bool get isRecording => _isRecording;

  Future<void> start(MediaStream stream) async {
    if (_isRecording) return;
    final dir = await getTemporaryDirectory();
    final path =
        '${dir.path}/ekip_live_rec_${DateTime.now().millisecondsSinceEpoch}.mp4';
    final recorder = MediaRecorder();
    final videoTracks = stream.getVideoTracks();
    await recorder.start(
      path,
      videoTrack: videoTracks.isNotEmpty ? videoTracks.first : null,
      audioChannel: RecorderAudioChannel.INPUT,
    );
    _recorder = recorder;
    _filePath = path;
    _startedAt = DateTime.now();
    _isRecording = true;
  }

  Future<RecordedLiveReplay?> stop() async {
    final recorder = _recorder;
    final path = _filePath;
    if (!_isRecording || recorder == null || path == null) return null;
    _isRecording = false;
    _recorder = null;
    _filePath = null;

    final startedAt = _startedAt;
    _startedAt = null;
    final elapsedMs = startedAt != null
        ? DateTime.now().difference(startedAt).inMilliseconds.clamp(500, 1800000)
        : 1000;

    try {
      await recorder.stop();
      final recFile = File(path);
      if (!await recFile.exists()) return null;

      String outputPath = path;
      Uint8List bytes = await recFile.readAsBytes();
      if (bytes.isEmpty) return null;

      if (bytes.length > _maxReplayBytes) {
        try {
          final task = VideoCompressor.compress(
            path,
            options: const CompressOptions(
              maxShortSide: 720,
              includeAudio: true,
              codec: VideoCodec.h264,
            ),
          );
          final compressed = await task.result;
          if (compressed.path.isNotEmpty) {
            final compFile = File(compressed.path);
            if (await compFile.exists()) {
              final compBytes = await compFile.readAsBytes();
              if (compBytes.isNotEmpty) {
                outputPath = compressed.path;
                bytes = compBytes;
              }
            }
          }
        } catch (_) {}
      }

      Uint8List? thumb;
      try {
        thumb = await VideoCompressor.getThumbnail(
          outputPath,
          position: Duration(milliseconds: elapsedMs > 1200 ? 600 : 0),
          maxSide: 640,
        );
      } catch (_) {}

      return RecordedLiveReplay(
        bytes: bytes,
        thumbnailBytes: thumb,
        durationMs: elapsedMs,
        mimeType: 'video/mp4',
      );
    } catch (_) {
      return null;
    } finally {
      try {
        final f = File(path);
        if (await f.exists()) {
          await f.delete();
        }
      } catch (_) {}
    }
  }
}
