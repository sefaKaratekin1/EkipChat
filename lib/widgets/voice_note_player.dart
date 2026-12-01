import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import '../services/chat_service.dart';

class VoiceNotePlayer extends StatefulWidget {
  final DecryptedPayload payload;
  final ChatService chatService;
  final bool isOutgoing;

  const VoiceNotePlayer({
    super.key,
    required this.payload,
    required this.chatService,
    required this.isOutgoing,
  });

  @override
  State<VoiceNotePlayer> createState() => _VoiceNotePlayerState();
}

class _VoiceNotePlayerState extends State<VoiceNotePlayer> {
  final AudioPlayer _player = AudioPlayer();
  bool _loading = false;
  bool _playing = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String? _localFilePath;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration?>? _durSub;

  @override
  void initState() {
    super.initState();
    final ms = widget.payload.durationMs;
    if (ms != null && ms > 0) {
      _duration = Duration(milliseconds: ms);
    }
    _stateSub = _player.playerStateStream.listen((state) {
      if (!mounted) return;
      final completed = state.processingState == ProcessingState.completed;
      if (completed) {
        _player.seek(Duration.zero);
        _player.pause();
      }
      setState(() {
        _playing = state.playing && !completed;
      });
    });
    _posSub = _player.positionStream.listen((pos) {
      if (mounted) setState(() => _position = pos);
    });
    _durSub = _player.durationStream.listen((dur) {
      if (mounted && dur != null) setState(() => _duration = dur);
    });
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  Future<void> _togglePlay() async {
    if (_loading) return;
    if (_playing) {
      await _player.pause();
      return;
    }

    if (_localFilePath == null) {
      setState(() => _loading = true);
      try {
        final bytes =
            await widget.chatService.downloadAndDecryptMedia(widget.payload);
        final dir = await getTemporaryDirectory();
        final ext = (widget.payload.fileName ?? 'voice.m4a').split('.').last;
        final safeName = widget.payload.storagePath?.hashCode ?? DateTime.now().millisecondsSinceEpoch;
        final file = File('${dir.path}/voice_$safeName.$ext');
        await file.writeAsBytes(bytes, flush: true);
        _localFilePath = file.path;
        await _player.setFilePath(file.path);
      } finally {
        if (mounted) setState(() => _loading = false);
      }
    }

    await _player.play();
  }

  String _formatDuration(Duration d) {
    final totalSec = d.inSeconds;
    final mins = (totalSec ~/ 60).toString().padLeft(2, '0');
    final secs = (totalSec % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final fg = widget.isOutgoing
        ? CupertinoColors.white
        : CupertinoColors.label.resolveFrom(context);
    final accent = widget.isOutgoing
        ? CupertinoColors.white
        : CupertinoColors.systemBlue;
    final totalMs = _duration.inMilliseconds > 0 ? _duration.inMilliseconds : 1;
    final progress = (_position.inMilliseconds / totalMs).clamp(0.0, 1.0);

    return SizedBox(
      width: 210,
      child: Row(
        children: [
          CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size(38, 38),
            onPressed: _togglePlay,
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: widget.isOutgoing ? 0.24 : 0.14),
                shape: BoxShape.circle,
              ),
              child: _loading
                  ? CupertinoActivityIndicator(color: fg)
                  : Icon(
                      _playing
                          ? CupertinoIcons.pause_fill
                          : CupertinoIcons.play_fill,
                      color: accent,
                      size: 18,
                    ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CupertinoSlider(
                  value: progress,
                  activeColor: accent,
                  thumbColor: accent,
                  onChanged: _localFilePath == null
                      ? null
                      : (v) {
                          _player.seek(
                            Duration(milliseconds: (v * totalMs).round()),
                          );
                        },
                ),
                Text(
                  _playing || _position > Duration.zero
                      ? _formatDuration(_position)
                      : _formatDuration(_duration),
                  style: TextStyle(
                    fontSize: 11,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: fg.withValues(alpha: 0.78),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
