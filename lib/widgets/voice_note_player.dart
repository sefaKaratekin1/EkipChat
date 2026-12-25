import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/chat_service.dart';

class VoiceNotePlayer extends StatefulWidget {
  final DecryptedPayload payload;
  final ChatService chatService;
  final bool isOutgoing;
  final String? title;
  final VoidCallback? onSavePressed;

  const VoiceNotePlayer({
    super.key,
    required this.payload,
    required this.chatService,
    required this.isOutgoing,
    this.title,
    this.onSavePressed,
  });

  @override
  State<VoiceNotePlayer> createState() => _VoiceNotePlayerState();
}

class _VoiceNotePlayerState extends State<VoiceNotePlayer> {
  final AudioPlayer _player = AudioPlayer();
  bool _loading = false;
  bool _playing = false;
  String? _errorText;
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

  String _resolveExtension() {
    final name = (widget.payload.fileName ?? '').trim().toLowerCase();
    if (name.contains('.')) {
      final ext = name.split('.').last;
      if (const {'mp3', 'wav', 'm4a', 'aac', 'ogg', 'flac', 'opus', 'caf'}
          .contains(ext)) {
        return ext;
      }
    }
    final mime = (widget.payload.mimeType ?? '').toLowerCase();
    if (mime.contains('mpeg') || mime.contains('mp3')) return 'mp3';
    if (mime.contains('wav')) return 'wav';
    if (mime.contains('ogg')) return 'ogg';
    if (mime.contains('flac')) return 'flac';
    return 'm4a';
  }

  Future<void> _togglePlay() async {
    if (_loading) return;
    if (_playing) {
      await _player.pause();
      return;
    }

    if (_localFilePath == null) {
      setState(() {
        _loading = true;
        _errorText = null;
      });
      try {
        final bytes =
            await widget.chatService.downloadAndDecryptMedia(widget.payload);
        final ext = _resolveExtension();
        if (kIsWeb) {
          final mime = widget.payload.mimeType?.trim().isNotEmpty == true
              ? widget.payload.mimeType!.trim()
              : 'audio/${ext == 'mp3' ? 'mpeg' : ext}';
          final dataUri = 'data:$mime;base64,${base64Encode(bytes)}';
          _localFilePath = dataUri;
          await _player.setUrl(dataUri);
        } else {
          final dir = await getTemporaryDirectory();
          final safeHash = (widget.payload.storagePath ??
                  '${DateTime.now().millisecondsSinceEpoch}')
              .hashCode
              .abs();
          final file = File('${dir.path}/audio_$safeHash.$ext');
          await file.writeAsBytes(bytes, flush: true);
          _localFilePath = file.path;
          await _player.setFilePath(file.path);
        }
      } catch (_) {
        if (mounted) {
          setState(
            () => _errorText = AppStrings.of(context).isTr
                ? 'Ses dosyası oynatılamadı'
                : 'Could not play audio',
          );
        }
        return;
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
      width: 230,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.title != null && widget.title!.isNotEmpty) ...[
            Row(
              children: [
                Icon(
                  CupertinoIcons.music_note_2,
                  size: 13,
                  color: fg.withValues(alpha: 0.85),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    widget.title!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
                ),
                if (widget.onSavePressed != null)
                  CupertinoButton(
                    padding: const EdgeInsets.only(left: 6),
                    minimumSize: const Size(24, 24),
                    onPressed: widget.onSavePressed,
                    child: Icon(
                      CupertinoIcons.arrow_down_circle,
                      size: 18,
                      color: accent,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
          ],
          Row(
            children: [
              CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(38, 38),
                onPressed: _togglePlay,
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color:
                        accent.withValues(alpha: widget.isOutgoing ? 0.24 : 0.14),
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
                      _errorText ??
                          (_playing || _position > Duration.zero
                              ? _formatDuration(_position)
                              : _formatDuration(_duration)),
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
        ],
      ),
    );
  }
}
