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
  final String? savedPath;
  final String? fileName;

  const RecordedLiveReplay({
    required this.bytes,
    this.thumbnailBytes,
    required this.durationMs,
    this.mimeType = 'video/mp4',
    this.savedPath,
    this.fileName,
  });
}

String _buildRecordingFileName(String ext) {
  final now = DateTime.now();
  String p(int n) => n.toString().padLeft(2, '0');
  return 'EkipChat_Live_${now.year}${p(now.month)}${p(now.day)}_${p(now.hour)}${p(now.minute)}${p(now.second)}.$ext';
}

/// Mobile implementation (Android/iOS) using flutter_webrtc's native MediaRecorder.
/// Saves recordings persistently on the broadcaster's device (never auto-shared).
class LiveStreamRecorder {
  MediaRecorder? _recorder;
  String? _filePath;
  String? _fileName;
  DateTime? _startedAt;
  bool _isRecording = false;

  bool get isRecording => _isRecording;

  Future<Directory> _resolveRecordingDirectory() async {
    try {
      final dl = await getDownloadsDirectory();
      if (dl != null) {
        final target = Directory('${dl.path}/EkipChat');
        await target.create(recursive: true);
        return target;
      }
    } catch (_) {}

    try {
      final ext = await getExternalStorageDirectory();
      if (ext != null) {
        final target = Directory('${ext.path}/EkipChat_Kayitlar');
        await target.create(recursive: true);
        return target;
      }
    } catch (_) {}

    final docs = await getApplicationDocumentsDirectory();
    final target = Directory('${docs.path}/EkipChat_Kayitlar');
    await target.create(recursive: true);
    return target;
  }

  Future<void> start(MediaStream stream) async {
    if (_isRecording) return;
    final dir = await _resolveRecordingDirectory();
    final name = _buildRecordingFileName('mp4');
    final path = '${dir.path}/$name';
    final recorder = MediaRecorder();
    final videoTracks = stream.getVideoTracks();
    await recorder.start(
      path,
      videoTrack: videoTracks.isNotEmpty ? videoTracks.first : null,
      audioChannel: RecorderAudioChannel.INPUT,
    );
    _recorder = recorder;
    _filePath = path;
    _fileName = name;
    _startedAt = DateTime.now();
    _isRecording = true;
  }

  Future<RecordedLiveReplay?> stop() async {
    final recorder = _recorder;
    final path = _filePath;
    final name = _fileName;
    if (!_isRecording || recorder == null || path == null) return null;
    _isRecording = false;
    _recorder = null;
    _filePath = null;
    _fileName = null;

    final startedAt = _startedAt;
    _startedAt = null;
    final elapsedMs = startedAt != null
        ? DateTime.now().difference(startedAt).inMilliseconds.clamp(500, 1800000)
        : 1000;

    try {
      await recorder.stop();
      final recFile = File(path);
      if (!await recFile.exists()) return null;

      final bytes = await recFile.readAsBytes();
      if (bytes.isEmpty) return null;

      Uint8List? thumb;
      try {
        thumb = await VideoCompressor.getThumbnail(
          path,
          position: Duration(milliseconds: elapsedMs > 1200 ? 600 : 0),
          maxSide: 640,
        );
      } catch (_) {}

      return RecordedLiveReplay(
        bytes: bytes,
        thumbnailBytes: thumb,
        durationMs: elapsedMs,
        mimeType: 'video/mp4',
        savedPath: path,
        fileName: name,
      );
    } catch (_) {
      return null;
    }
  }
}
