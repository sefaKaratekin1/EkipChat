import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'web_bridge.dart';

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
    this.mimeType = 'video/webm',
    this.savedPath,
    this.fileName,
  });
}

String _buildWebRecordingFileName(String mimeType) {
  final now = DateTime.now();
  String p(int n) => n.toString().padLeft(2, '0');
  final ext = mimeType.contains('mp4') ? 'mp4' : 'webm';
  return 'EkipChat_Live_${now.year}${p(now.month)}${p(now.day)}_${p(now.hour)}${p(now.minute)}${p(now.second)}.$ext';
}

/// Web implementation using flutter_webrtc's MediaRecorder.startWeb().
class LiveStreamRecorder {
  MediaRecorder? _recorder;
  DateTime? _startedAt;
  String _mimeType = 'video/webm';
  bool _isRecording = false;

  bool get isRecording => _isRecording;

  Future<void> start(MediaStream stream) async {
    if (_isRecording) return;
    final hasVideo = stream.getVideoTracks().isNotEmpty;
    final recorder = MediaRecorder();
    final preferredMime = hasVideo ? 'video/webm' : 'audio/webm';
    try {
      recorder.startWeb(stream, mimeType: preferredMime);
      _mimeType = preferredMime;
    } catch (_) {
      const fallbackMime = 'video/mp4';
      recorder.startWeb(stream, mimeType: fallbackMime);
      _mimeType = fallbackMime;
    }
    _recorder = recorder;
    _startedAt = DateTime.now();
    _isRecording = true;
  }

  Future<RecordedLiveReplay?> stop() async {
    final recorder = _recorder;
    if (!_isRecording || recorder == null) return null;
    _isRecording = false;
    _recorder = null;

    final startedAt = _startedAt;
    _startedAt = null;
    final elapsedMs = startedAt != null
        ? DateTime.now().difference(startedAt).inMilliseconds.clamp(500, 1800000)
        : 1000;

    dynamic res;
    try {
      res = await recorder.stop();
    } catch (_) {
      return null;
    }

    if (res is String && res.isNotEmpty) {
      try {
        final bytes = await fetchWebBlobBytes(res);
        revokeWebBlobUrl(res);
        if (bytes == null || bytes.isEmpty) return null;

        int durMs = elapsedMs;
        Uint8List? thumb;
        try {
          final probe = await probeWebVideoBytes(bytes, mimeType: _mimeType);
          final probedDur = (probe?['durationMs'] as num?)?.toInt() ?? 0;
          if (probedDur > 0) {
            durMs = probedDur.clamp(500, 1800000);
          }
          final b64 = (probe?['thumbnailB64'] as String? ?? '').trim();
          if (b64.isNotEmpty) {
            thumb = base64Decode(b64);
          }
        } catch (_) {}

        final fileName = _buildWebRecordingFileName(_mimeType);
        await downloadWebBytes(
          bytes: bytes,
          fileName: fileName,
          mimeType: _mimeType,
        );

        return RecordedLiveReplay(
          bytes: bytes,
          thumbnailBytes: thumb,
          durationMs: durMs,
          mimeType: _mimeType,
          savedPath: 'İndirilenler / Downloads/$fileName',
          fileName: fileName,
        );
      } catch (_) {
        revokeWebBlobUrl(res);
      }
    }
    return null;
  }
}
