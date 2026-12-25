import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/feed_audio_controller.dart';
import '../services/music_service.dart';
import '../services/web_bridge.dart';
import 'hig_hover.dart';
import 'hig_skeleton.dart';

bool get _useCustomIosAudioSession =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

AudioPlayer? _createPickerAudioPlayer() {
  if (kIsWeb) return null;
  return AudioPlayer(
    handleAudioSessionActivation: !_useCustomIosAudioSession,
    handleInterruptions: !_useCustomIosAudioSession,
  );
}

Future<PostMusic?> showFeedMusicPicker(
  BuildContext context, {
  PostMusic? initialMusic,
}) {
  return showCupertinoModalPopup<PostMusic>(
    context: context,
    builder: (_) => _FeedMusicSearchSheet(initialMusic: initialMusic),
  );
}

String _formatClipSeconds(int ms) {
  final secs = (ms / 1000).round().clamp(0, 59);
  return '0:${secs.toString().padLeft(2, '0')}';
}

class _FeedMusicSearchSheet extends StatefulWidget {
  final PostMusic? initialMusic;

  const _FeedMusicSearchSheet({this.initialMusic});

  @override
  State<_FeedMusicSearchSheet> createState() => _FeedMusicSearchSheetState();
}

class _FeedMusicSearchSheetState extends State<_FeedMusicSearchSheet> {
  final _searchCtrl = TextEditingController();
  final AudioPlayer? _previewPlayer = _createPickerAudioPlayer();

  Timer? _debounce;
  Timer? _webPreviewTimer;
  StreamSubscription<PlayerState>? _playerSub;
  List<MusicTrack> _tracks = const [];
  bool _loading = true;
  String? _error;
  String? _previewTrackId;
  bool _previewPlaying = false;
  int _loadSeq = 0;
  int _previewSeq = 0;

  @override
  void initState() {
    super.initState();
    final previewPlayer = _previewPlayer;
    if (previewPlayer != null) {
      _playerSub = previewPlayer.playerStateStream.listen((state) {
        if (!mounted) return;
        final completed = state.processingState == ProcessingState.completed;
        if (completed) {
          unawaited(previewPlayer.pause());
        }
        setState(() {
          _previewPlaying = state.playing && !completed;
          if (completed) _previewTrackId = null;
        });
      });
    }
    _loadTracks('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _webPreviewTimer?.cancel();
    _playerSub?.cancel();
    _searchCtrl.dispose();
    if (kIsWeb) {
      stopWebAudio('picker');
    } else {
      final previewPlayer = _previewPlayer;
      if (previewPlayer != null) {
        unawaited(previewPlayer.dispose());
      }
      unawaited(FeedAudioController.releaseIosFeedAudio(deactivate: true));
    }
    super.dispose();
  }

  Future<void> _loadTracks(String query) async {
    final seq = ++_loadSeq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = query.trim().isEmpty
          ? await MusicService.fetchPopularTracks()
          : await MusicService.searchTracks(query);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _tracks = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _onQueryChanged(String val) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) {
        unawaited(_loadTracks(val));
      }
    });
  }

  Future<void> _togglePreview(MusicTrack track) async {
    if (_previewTrackId == track.trackId && _previewPlaying) {
      _previewSeq++;
      _webPreviewTimer?.cancel();
      if (kIsWeb) {
        pauseWebAudio('picker');
      } else {
        await _previewPlayer?.stop();
        unawaited(FeedAudioController.releaseIosFeedAudio(deactivate: true));
      }
      if (mounted) {
        setState(() {
          _previewPlaying = false;
          _previewTrackId = null;
        });
      }
      return;
    }

    final seq = ++_previewSeq;
    setState(() {
      _previewTrackId = track.trackId;
      _previewPlaying = true;
    });

    try {
      final url = MusicService.resolvePlaybackUrl(
        trackId: track.trackId,
        previewUrl: track.previewUrl,
      );
      if (kIsWeb) {
        _webPreviewTimer?.cancel();
        final ok = await playWebAudio(
          slot: 'picker',
          url: url,
          startMs: 0,
          endMs: 30000,
          loop: false,
        );
        if (!mounted || seq != _previewSeq) return;
        if (!ok) {
          setState(() {
            _previewPlaying = false;
            _previewTrackId = null;
          });
          return;
        }
        _webPreviewTimer = Timer.periodic(
          const Duration(milliseconds: 300),
          (timer) {
            if (!mounted || seq != _previewSeq) {
              timer.cancel();
              return;
            }
            if (!isWebAudioPlaying('picker')) {
              timer.cancel();
              setState(() {
                _previewPlaying = false;
                _previewTrackId = null;
              });
            }
          },
        );
        return;
      }

      final previewPlayer = _previewPlayer;
      if (previewPlayer == null) return;
      await previewPlayer.stop();
      if (!mounted || seq != _previewSeq) return;
      await previewPlayer.setUrl(url);
      if (!mounted || seq != _previewSeq) return;
      await previewPlayer.setVolume(1.0);
      await FeedAudioController.configureIosFeedAudio();
      if (!mounted || seq != _previewSeq) return;
      unawaited(previewPlayer.play());
    } catch (_) {
      if (mounted && seq == _previewSeq && _previewTrackId == track.trackId) {
        setState(() {
          _previewPlaying = false;
          _previewTrackId = null;
        });
      }
    }
  }

  Future<void> _openTrimmer(
    MusicTrack track, {
    int initialStartMs = 0,
    int initialDurationMs = 15000,
  }) async {
    _previewSeq++;
    _webPreviewTimer?.cancel();
    if (kIsWeb) {
      stopWebAudio('picker');
    } else {
      await _previewPlayer?.stop();
      unawaited(FeedAudioController.releaseIosFeedAudio(deactivate: true));
    }
    if (mounted) {
      setState(() {
        _previewPlaying = false;
        _previewTrackId = null;
      });
    }
    if (!mounted) return;

    final chosen = await Navigator.of(context).push<PostMusic>(
      CupertinoPageRoute(
        builder: (_) => _FeedMusicTrimmerSheet(
          track: track,
          initialStartMs: initialStartMs,
          initialDurationMs: initialDurationMs,
        ),
      ),
    );
    if (chosen != null && mounted) {
      Navigator.of(context).pop(chosen);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final initial = widget.initialMusic;
    final hasQuery = _searchCtrl.text.trim().isNotEmpty;

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(s.isTr ? 'Müzik Seç' : 'Choose Music'),
        leading: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.cancel),
        ),
      ),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: CupertinoSearchTextField(
                    controller: _searchCtrl,
                    placeholder: s.isTr
                        ? 'Şarkı veya sanatçı ara...'
                        : 'Search songs or artists...',
                    onChanged: _onQueryChanged,
                    onSubmitted: _loadTracks,
                  ),
                ),
                if (initial != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                    child: HigHoverSurface(
                      onTap: () => _openTrimmer(
                        MusicTrack(
                          trackId: initial.trackId,
                          title: initial.title,
                          artist: initial.artist,
                          artworkUrl: initial.artworkUrl,
                          previewUrl: initial.previewUrl,
                        ),
                        initialStartMs: initial.startMs,
                        initialDurationMs: initial.clipDurationMs,
                      ),
                      padding: const EdgeInsets.all(10),
                      borderRadius: BorderRadius.circular(12),
                      baseColor: CupertinoColors.systemBlue.withValues(alpha: 0.12),
                      border: Border.all(
                        color: CupertinoColors.systemBlue.withValues(alpha: 0.35),
                        width: 0.8,
                      ),
                      child: Row(
                        children: [
                          _AlbumArtThumb(url: initial.artworkUrl, size: 40),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.isTr
                                      ? 'Seçili: ${initial.title}'
                                      : 'Selected: ${initial.title}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  '${initial.artist} · ${_formatClipSeconds(initial.startMs)}–${_formatClipSeconds(initial.endMs)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: CupertinoColors.secondaryLabel
                                        .resolveFrom(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            s.isTr ? 'Kesiti Düzenle' : 'Edit Clip',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: CupertinoColors.systemBlue,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                  child: Text(
                    hasQuery
                        ? (s.isTr ? 'ARAMA SONUÇLARI' : 'SEARCH RESULTS')
                        : (s.isTr ? 'TÜRKİYE\'DE POPÜLER' : 'POPULAR IN TURKEY'),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.4,
                      color: CupertinoColors.secondaryLabel.resolveFrom(context),
                    ),
                  ),
                ),
                Expanded(
                  child: _loading
                      ? const HigPeopleSkeletonList()
                      : _error != null
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      _error!,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: CupertinoColors.systemRed,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    CupertinoButton.filled(
                                      onPressed: () => _loadTracks(_searchCtrl.text),
                                      child: Text(s.retry),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : _tracks.isEmpty
                              ? Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: Text(
                                      s.isTr
                                          ? 'Eşleşen şarkı bulunamadı.'
                                          : 'No matching songs found.',
                                      style: TextStyle(
                                        color: CupertinoColors.secondaryLabel
                                            .resolveFrom(context),
                                      ),
                                    ),
                                  ),
                                )
                              : ListView.separated(
                                  padding: const EdgeInsets.fromLTRB(12, 2, 12, 24),
                                  itemCount: _tracks.length,
                                  separatorBuilder: (_, __) => const SizedBox(height: 4),
                                  itemBuilder: (ctx, i) {
                                    final t = _tracks[i];
                                    final isThisPlaying =
                                        _previewTrackId == t.trackId && _previewPlaying;
                                    return HigHoverSurface(
                                      onTap: () => _openTrimmer(t),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 8,
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                      child: Row(
                                        children: [
                                          _AlbumArtThumb(url: t.artworkUrl, size: 48),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  t.title,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  t.artist,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 13,
                                                    color: CupertinoColors
                                                        .secondaryLabel
                                                        .resolveFrom(ctx),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          HigPointer(
                                            child: CupertinoButton(
                                              padding: const EdgeInsets.all(6),
                                              minimumSize: const Size(36, 36),
                                              onPressed: () => _togglePreview(t),
                                              child: Icon(
                                                isThisPlaying
                                                    ? CupertinoIcons.stop_circle_fill
                                                    : CupertinoIcons.play_circle_fill,
                                                size: 28,
                                                color: isThisPlaying
                                                    ? CupertinoColors.systemPink
                                                    : CupertinoColors.systemBlue,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FeedMusicTrimmerSheet extends StatefulWidget {
  final MusicTrack track;
  final int initialStartMs;
  final int initialDurationMs;

  const _FeedMusicTrimmerSheet({
    required this.track,
    this.initialStartMs = 0,
    this.initialDurationMs = 15000,
  });

  @override
  State<_FeedMusicTrimmerSheet> createState() => _FeedMusicTrimmerSheetState();
}

class _FeedMusicTrimmerSheetState extends State<_FeedMusicTrimmerSheet> {
  static const int _totalPreviewMs = 30000;
  static const int _barCount = 52;
  static const List<int> _durationOptions = [10000, 15000, 20000, 30000];

  final AudioPlayer? _player = _createPickerAudioPlayer();
  late int _startMs;
  late int _clipDurationMs;
  late List<double> _barHeights;
  double _dragStartX = 0;
  int _dragBaseStartMs = 0;

  bool _loadingAudio = true;
  bool _isPlaying = false;
  bool _seekingLoop = false;
  int _playheadMs = 0;
  String? _audioError;

  Timer? _webPosTimer;
  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<Duration>? _posSub;

  @override
  void initState() {
    super.initState();
    _clipDurationMs = widget.initialDurationMs.clamp(5000, _totalPreviewMs);
    final maxStart = (_totalPreviewMs - _clipDurationMs).clamp(0, 29000);
    _startMs = widget.initialStartMs.clamp(0, maxStart);
    _playheadMs = _startMs;
    _barHeights = _generateWaveformBars(widget.track.trackId);

    final player = _player;
    if (player != null) {
      _stateSub = player.playerStateStream.listen((state) {
        if (!mounted) return;
        final completed = state.processingState == ProcessingState.completed;
        if (completed) {
          unawaited(_restartFromStart());
          return;
        }
        setState(() => _isPlaying = state.playing);
      });

      _posSub = player.positionStream.listen((pos) {
        if (!mounted) return;
        final ms = pos.inMilliseconds;
        setState(() => _playheadMs = ms);
        if (_isPlaying && !_seekingLoop && ms >= _startMs + _clipDurationMs - 80) {
          unawaited(_restartFromStart());
        }
      });
    }

    unawaited(_initAudio());
  }

  List<double> _generateWaveformBars(String seedSource) {
    final rng = math.Random(seedSource.hashCode);
    return List<double>.generate(_barCount, (i) {
      final wave = 0.45 + 0.3 * math.sin(i * 0.45);
      final jitter = rng.nextDouble() * 0.42;
      return (wave + jitter - 0.15).clamp(0.22, 1.0);
    });
  }

  Future<void> _initAudio() async {
    setState(() {
      _loadingAudio = true;
      _audioError = null;
    });
    try {
      final url = MusicService.resolvePlaybackUrl(
        trackId: widget.track.trackId,
        previewUrl: widget.track.previewUrl,
      );
      if (kIsWeb) {
        final endMs = (_startMs + _clipDurationMs).clamp(0, _totalPreviewMs);
        final ok = await playWebAudio(
          slot: 'trimmer',
          url: url,
          startMs: _startMs,
          endMs: endMs,
          loop: true,
        );
        if (!mounted) return;
        if (!ok) {
          setState(() {
            _loadingAudio = false;
            _isPlaying = false;
            _audioError = 'Ses önizlemesi yüklenemedi.';
          });
          return;
        }
        _webPosTimer?.cancel();
        _webPosTimer = Timer.periodic(
          const Duration(milliseconds: 120),
          (_) {
            if (!mounted) return;
            final playing = isWebAudioPlaying('trimmer');
            final posMs = getWebAudioPositionMs('trimmer');
            if (playing != _isPlaying || posMs != _playheadMs) {
              setState(() {
                _isPlaying = playing;
                _playheadMs = posMs;
              });
            }
          },
        );
        setState(() {
          _loadingAudio = false;
          _isPlaying = true;
        });
        return;
      }

      final player = _player;
      if (player == null) return;
      await player.setUrl(url);
      await player.setVolume(1.0);
      await player.seek(Duration(milliseconds: _startMs));
      await FeedAudioController.configureIosFeedAudio();
      if (!mounted) return;
      setState(() {
        _loadingAudio = false;
        _isPlaying = true;
      });
      unawaited(player.play());
    } catch (_) {
      if (mounted) {
        setState(() {
          _loadingAudio = false;
          _audioError = 'Ses önizlemesi yüklenemedi.';
        });
      }
    }
  }

  Future<void> _restartFromStart() async {
    if (_seekingLoop || !mounted) return;
    _seekingLoop = true;
    try {
      if (kIsWeb) {
        final endMs = (_startMs + _clipDurationMs).clamp(0, _totalPreviewMs);
        setWebAudioLoopRange('trimmer', _startMs, endMs);
        seekWebAudio('trimmer', _startMs);
        if (!isWebAudioPlaying('trimmer') && _isPlaying) {
          unawaited(resumeWebAudio(slot: 'trimmer', startMs: _startMs));
        }
        return;
      }
      final player = _player;
      if (player == null) return;
      await player.seek(Duration(milliseconds: _startMs));
      if (!player.playing && _isPlaying) {
        unawaited(player.play());
      }
    } catch (_) {
    } finally {
      _seekingLoop = false;
    }
  }

  Future<void> _togglePlayPause() async {
    if (_loadingAudio) return;
    if (kIsWeb) {
      if (_isPlaying) {
        pauseWebAudio('trimmer');
        if (mounted) setState(() => _isPlaying = false);
      } else {
        seekWebAudio('trimmer', _startMs);
        final ok = await resumeWebAudio(slot: 'trimmer', startMs: _startMs);
        if (mounted) setState(() => _isPlaying = ok);
      }
      return;
    }
    final player = _player;
    if (player == null) return;
    if (_isPlaying) {
      await player.pause();
      unawaited(FeedAudioController.releaseIosFeedAudio(deactivate: true));
    } else {
      await player.seek(Duration(milliseconds: _startMs));
      await FeedAudioController.configureIosFeedAudio();
      if (!mounted) return;
      unawaited(player.play());
    }
  }

  void _selectDuration(int durMs) {
    HapticFeedback.selectionClick();
    final maxStart = (_totalPreviewMs - durMs).clamp(0, 29000);
    setState(() {
      _clipDurationMs = durMs;
      _startMs = _startMs.clamp(0, maxStart);
      _playheadMs = _startMs;
    });
    unawaited(_restartFromStart());
  }

  void _done() {
    final result = PostMusic.fromTrack(
      widget.track,
      startMs: _startMs,
      clipDurationMs: _clipDurationMs,
    );
    Navigator.of(context).pop(result);
  }

  @override
  void dispose() {
    _webPosTimer?.cancel();
    _stateSub?.cancel();
    _posSub?.cancel();
    if (kIsWeb) {
      stopWebAudio('trimmer');
    } else {
      final player = _player;
      if (player != null) {
        unawaited(player.dispose());
      }
      unawaited(FeedAudioController.releaseIosFeedAudio(deactivate: true));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final endMs = (_startMs + _clipDurationMs).clamp(0, _totalPreviewMs);
    final isDark = CupertinoTheme.of(context).brightness == Brightness.dark;
    final cardBg = CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context);

    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(s.isTr ? 'Bölüm Seç' : 'Select Clip'),
        leading: CupertinoButton(
          padding: EdgeInsets.zero,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.back),
        ),
        trailing: HigPointer(
          child: CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: _done,
            child: Text(
              s.done,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const SizedBox(height: 8),
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: CupertinoColors.separator.resolveFrom(context),
                        width: 0.6,
                      ),
                    ),
                    child: Row(
                      children: [
                        _AlbumArtThumb(url: widget.track.artworkUrl, size: 64),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.track.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                widget.track.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: CupertinoColors.secondaryLabel
                                      .resolveFrom(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      s.isTr ? 'SEÇİLİ KESİT' : 'SELECTED CLIP',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: CupertinoColors.secondaryLabel.resolveFrom(context),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: CupertinoColors.systemPink.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '${_formatClipSeconds(_startMs)} – ${_formatClipSeconds(endMs)} (${(_clipDurationMs / 1000).round()} ${s.isTr ? 'sn' : 's'})',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                          color: CupertinoColors.systemPink,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (ctx, constraints) {
                    final width = constraints.maxWidth;
                    final windowWidth =
                        (width * (_clipDurationMs / _totalPreviewMs)).clamp(48.0, width);
                    final leftPx = (width * (_startMs / _totalPreviewMs))
                        .clamp(0.0, width - windowWidth);
                    final maxStart = (_totalPreviewMs - _clipDurationMs).clamp(0, 29000);

                    return GestureDetector(
                      onHorizontalDragStart: (d) {
                        _dragStartX = d.localPosition.dx;
                        _dragBaseStartMs = _startMs;
                      },
                      onHorizontalDragUpdate: (d) {
                        if (width <= 0 || maxStart <= 0) return;
                        final deltaPx = d.localPosition.dx - _dragStartX;
                        final deltaMs =
                            ((deltaPx / width) * _totalPreviewMs).round();
                        final snapped =
                            (((_dragBaseStartMs + deltaMs) / 250).round() * 250)
                                .clamp(0, maxStart);
                        if (snapped != _startMs) {
                          setState(() {
                            _startMs = snapped;
                            _playheadMs = snapped;
                          });
                        }
                      },
                      onHorizontalDragEnd: (_) {
                        HapticFeedback.selectionClick();
                        unawaited(_restartFromStart());
                      },
                      child: Container(
                        height: 92,
                        width: width,
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF1C1C1E)
                              : const Color(0xFFEEEEF2),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: List.generate(_barCount, (idx) {
                                  final barMs =
                                      ((idx + 0.5) / _barCount) * _totalPreviewMs;
                                  final inWindow =
                                      barMs >= _startMs && barMs <= endMs;
                                  final played = inWindow && barMs <= _playheadMs;
                                  final Color barColor;
                                  if (played) {
                                    barColor = CupertinoColors.systemPink;
                                  } else if (inWindow) {
                                    barColor = isDark
                                        ? CupertinoColors.white
                                        : CupertinoColors.label.resolveFrom(ctx);
                                  } else {
                                    barColor = CupertinoColors.systemGrey
                                        .withValues(alpha: 0.42);
                                  }
                                  return Container(
                                    width: ((width - 12) / (_barCount * 1.7))
                                        .clamp(2.2, 4.0),
                                    height: 16 + _barHeights[idx] * 50,
                                    decoration: BoxDecoration(
                                      color: barColor,
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  );
                                }),
                              ),
                            ),
                            Positioned(
                              left: leftPx,
                              top: 6,
                              bottom: 6,
                              width: windowWidth,
                              child: IgnorePointer(
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: CupertinoColors.systemPink
                                        .withValues(alpha: 0.10),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: CupertinoColors.systemPink,
                                      width: 2.2,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 8),
                Center(
                  child: Text(
                    s.isTr
                        ? 'İstediğin bölümü seçmek için çubuğu sağa veya sola kaydır'
                        : 'Drag the highlight window left or right to pick your clip',
                    style: TextStyle(
                      fontSize: 12,
                      color: CupertinoColors.secondaryLabel.resolveFrom(context),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Center(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _durationOptions.map((dur) {
                      final selected = _clipDurationMs == dur;
                      return HigHoverSurface(
                        onTap: () => _selectDuration(dur),
                        selected: selected,
                        selectedColor: CupertinoColors.systemPink,
                        baseColor: cardBg,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: selected
                              ? CupertinoColors.systemPink
                              : CupertinoColors.separator.resolveFrom(context),
                          width: 0.8,
                        ),
                        child: Text(
                          '${dur ~/ 1000} sn',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: selected
                                ? CupertinoColors.white
                                : CupertinoColors.label.resolveFrom(context),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 22),
                if (_audioError != null)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        _audioError!,
                        style: const TextStyle(
                          color: CupertinoColors.systemRed,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                Center(
                  child: HigPointer(
                    child: CupertinoButton(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 22,
                        vertical: 10,
                      ),
                      color: CupertinoColors.systemPink,
                      borderRadius: BorderRadius.circular(26),
                      onPressed: _loadingAudio ? null : _togglePlayPause,
                      child: _loadingAudio
                          ? const CupertinoActivityIndicator(
                              color: CupertinoColors.white,
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _isPlaying
                                      ? CupertinoIcons.pause_fill
                                      : CupertinoIcons.play_fill,
                                  color: CupertinoColors.white,
                                  size: 18,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  _isPlaying ? 'Duraklat' : 'Dinle',
                                  style: const TextStyle(
                                    color: CupertinoColors.white,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AlbumArtThumb extends StatelessWidget {
  final String url;
  final double size;

  const _AlbumArtThumb({required this.url, required this.size});

  @override
  Widget build(BuildContext context) {
    final clean = url.trim();
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.2),
      child: Container(
        width: size,
        height: size,
        color: CupertinoColors.systemPink.withValues(alpha: 0.16),
        child: clean.isNotEmpty
            ? Image.network(
                clean,
                width: size,
                height: size,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Icon(
                  CupertinoIcons.music_note_2,
                  size: size * 0.48,
                  color: CupertinoColors.systemPink,
                ),
              )
            : Icon(
                CupertinoIcons.music_note_2,
                size: size * 0.48,
                color: CupertinoColors.systemPink,
              ),
      ),
    );
  }
}
