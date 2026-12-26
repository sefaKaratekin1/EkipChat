import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'web_bridge.dart';

class RecordedLiveReplay {
  final Uint8List bytes;
  final Uint8List? thumbnailBytes;
  final int durationMs;
  final String mimeType;

  const RecordedLiveReplay({
    required this.bytes,
    this.thumbnailBytes,
    required this.durationMs,
    this.mimeType = 'video/webm',
  });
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

        return RecordedLiveReplay(
          bytes: bytes,
          thumbnailBytes: thumb,
          durationMs: durMs,
          mimeType: _mimeType,
        );
      } catch (_) {
        revokeWebBlobUrl(res);
      }
    }
    return null;
  }
}
