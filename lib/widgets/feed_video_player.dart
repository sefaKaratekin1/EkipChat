import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/feed_audio_controller.dart';
import '../services/feed_service.dart';
import '../services/video_helper.dart';
import 'hig_hover.dart';
import 'hig_skeleton.dart';

String _formatVideoDuration(int ms) {
  final secs = (ms / 1000).round().clamp(0, 3599);
  final m = secs ~/ 60;
  final s = secs % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

bool _isMouseLikeEvent(PointerEvent event) {
  final name = event.kind.name;
  return name == 'mouse' || name == 'trackpad';
}

/// Renders an encrypted Feed video post with a lightweight decrypted JPEG thumbnail first,
/// lazy-downloads/decrypts the MP4 on tap, plays once (no auto-loop), and exposes clean
/// mouse-hover / tap-to-toggle controls (play/pause/replay, draggable scrubber, time, mute,
/// fullscreen) with no 10s skip buttons.
class EncryptedFeedVideoCard extends StatefulWidget {
  final FeedPost post;
  final FeedService feedService;
  final FeedAudioController audioController;

  const EncryptedFeedVideoCard({
    super.key,
    required this.post,
    required this.feedService,
    required this.audioController,
  });

  @override
  State<EncryptedFeedVideoCard> createState() => _EncryptedFeedVideoCardState();
}

class _EncryptedFeedVideoCardState extends State<EncryptedFeedVideoCard> {
  Uint8List? _thumbBytes;
  bool _loadingThumb = false;
  bool _loadingVideo = false;
  bool _videoFailed = false;
  String? _videoError;
  FeedVideoPlaybackHandle? _playback;
  bool _isPlaying = false;
  bool _isFinished = false;
  bool _isMuted = false;
  bool _isHovering = false;
  bool _showControls = false;
  bool _isScrubbing = false;
  bool _isFullscreen = false;
  int _playerEpoch = 0;
  double _scrubFraction = 0.0;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Timer? _controlsHideTimer;

  @override
  void initState() {
    super.initState();
    _loadThumbnail();
  }

  @override
  void didUpdateWidget(covariant EncryptedFeedVideoCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post.id != widget.post.id) {
      unawaited(_disposePlayback());
      _loadThumbnail();
    }
  }

  @override
  void dispose() {
    _controlsHideTimer?.cancel();
    unawaited(_disposePlayback());
    super.dispose();
  }

  Future<void> _disposePlayback() async {
    _controlsHideTimer?.cancel();
    final handle = _playback;
    _playback = null;
    if (handle != null) {
      handle.controller.removeListener(_onVideoStateChanged);
      await handle.dispose();
    }
  }

  void _scheduleControlsHide() {
    _controlsHideTimer?.cancel();
    if (!_isPlaying || _isFinished || _isScrubbing || _isHovering) return;
    _controlsHideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted &&
          _isPlaying &&
          !_isFinished &&
          !_isScrubbing &&
          !_isHovering) {
        setState(() => _showControls = false);
      }
    });
  }

  void _setHovering(bool active) {
    if (_isHovering == active || !mounted) return;
    setState(() {
      _isHovering = active;
      if (!active) {
        _showControls = false;
      }
    });
    _controlsHideTimer?.cancel();
  }

  void _onVideoStateChanged() {
    final ctrl = _playback?.controller;
    if (ctrl == null || !mounted) return;
    final val = ctrl.value;
    final pos = val.position;
    final dur = val.duration;
    final finished = dur > Duration.zero &&
        pos >= dur - const Duration(milliseconds: 200) &&
        !val.isPlaying;
    final playing = val.isPlaying;
    final wasPlaying = _isPlaying;

    if (finished && !_isFinished) {
      _controlsHideTimer?.cancel();
      setState(() {
        _isFinished = true;
        _isPlaying = false;
        _showControls = true;
        _position = dur;
        _duration = dur;
      });
      return;
    }

    final shouldUpdatePos =
        !_isScrubbing && (pos != _position || dur != _duration);
    if (playing != wasPlaying || shouldUpdatePos) {
      setState(() {
        _isPlaying = playing;
        if (playing) {
          _isFinished = false;
        }
        if (!_isScrubbing) {
          _position = pos;
        }
        _duration = dur;
      });
      if (!wasPlaying && playing) {
        if (_showControls && !_isHovering) {
          _scheduleControlsHide();
        }
      } else if (!playing) {
        _controlsHideTimer?.cancel();
      }
    }
  }

  Future<void> _loadThumbnail() async {
    final thumbItem = widget.post.thumbnailItem;
    if (thumbItem == null) return;
    final cached = widget.feedService.getCachedPostMedia(
      widget.post.id,
      thumbItem.driveFileId,
    );
    if (cached != null) {
      if (mounted) setState(() => _thumbBytes = cached);
      return;
    }
    if (mounted) setState(() => _loadingThumb = true);
    try {
      final bytes = await widget.feedService.loadPostMediaItem(
        widget.post,
        thumbItem,
      );
      if (mounted) {
        setState(() {
          _thumbBytes = bytes;
          _loadingThumb = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingThumb = false);
    }
  }

  Future<void> _startPlayback() async {
    if (_loadingVideo || widget.post.mediaItems.isEmpty) return;
    setState(() {
      _loadingVideo = true;
      _videoFailed = false;
      _videoError = null;
    });
    unawaited(widget.audioController.pauseCurrent(clearPost: true));

    try {
      final item = widget.post.mediaItems.first;
      final clearVideo = await widget.feedService.loadPostVideoItem(
        widget.post,
        item,
      );
      if (!mounted) return;
      final handle = await openFeedVideoPlayback(
        cacheId: widget.post.id,
        clearVideoBytes: clearVideo,
        mimeType: item.mediaMime.isNotEmpty ? item.mediaMime : 'video/mp4',
      );
      if (!mounted) {
        await handle.dispose();
        return;
      }
      await handle.controller.setLooping(false);
      await handle.controller.setVolume(_isMuted ? 0.0 : 1.0);
      handle.controller.addListener(_onVideoStateChanged);
      _playback = handle;
      await handle.controller.play();
      if (mounted) {
        setState(() {
          _loadingVideo = false;
          _isPlaying = true;
          _isFinished = false;
          _duration = handle.controller.value.duration;
          _position = Duration.zero;
          _showControls = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadingVideo = false;
          _videoFailed = true;
          _videoError = e.toString();
        });
      }
    }
  }

  void _onSurfaceTap() {
    if (_playback == null) {
      unawaited(_startPlayback());
      return;
    }
    if (_isHovering) {
      unawaited(_togglePlayPauseOrReplay());
      return;
    }
    setState(() => _showControls = !_showControls);
    if (_showControls && _isPlaying && !_isFinished) {
      _scheduleControlsHide();
    } else {
      _controlsHideTimer?.cancel();
    }
  }

  Future<void> _togglePlayPauseOrReplay() async {
    final ctrl = _playback?.controller;
    if (ctrl == null) {
      await _startPlayback();
      return;
    }
    if (_isFinished) {
      unawaited(widget.audioController.pauseCurrent(clearPost: true));
      await ctrl.seekTo(Duration.zero);
      await ctrl.play();
      if (mounted) {
        setState(() {
          _isFinished = false;
          _isPlaying = true;
          _position = Duration.zero;
          _showControls = true;
        });
        _scheduleControlsHide();
      }
      return;
    }
    if (ctrl.value.isPlaying) {
      _controlsHideTimer?.cancel();
      await ctrl.pause();
      if (mounted) {
        setState(() {
          _isPlaying = false;
          _showControls = true;
        });
      }
    } else {
      unawaited(widget.audioController.pauseCurrent(clearPost: true));
      await ctrl.play();
      if (mounted) {
        setState(() {
          _isPlaying = true;
          _isFinished = false;
          _showControls = true;
        });
        _scheduleControlsHide();
      }
    }
  }

  Future<void> _toggleMute() async {
    HapticFeedback.selectionClick();
    final nextMuted = !_isMuted;
    setState(() => _isMuted = nextMuted);
    final ctrl = _playback?.controller;
    if (ctrl != null) {
      await ctrl.setVolume(nextMuted ? 0.0 : 1.0);
    }
    if (_isPlaying && !_isHovering) _scheduleControlsHide();
  }

  Future<void> _seekToFraction(double fraction) async {
    final ctrl = _playback?.controller;
    final dur = _duration.inMilliseconds > 0
        ? _duration
        : (ctrl?.value.duration ?? Duration.zero);
    if (ctrl == null || dur <= Duration.zero) return;
    final clamped = fraction.clamp(0.0, 1.0);
    final target =
        Duration(milliseconds: (dur.inMilliseconds * clamped).round());
    await ctrl.seekTo(target);
    if (mounted) {
      setState(() {
        _position = target;
        if (clamped < 0.99) {
          _isFinished = false;
        }
      });
      if (_isPlaying && !_isHovering) _scheduleControlsHide();
    }
  }

  Future<void> _openFullscreen() async {
    final handle = _playback;
    if (handle == null || _isFullscreen) return;
    final navigator = Navigator.of(context, rootNavigator: true);
    _controlsHideTimer?.cancel();
    setState(() {
      _isFullscreen = true;
      _isHovering = false;
      _showControls = false;
    });
    // Ensure the card's VideoPlayer / Web HtmlElementView is fully unmounted
    // before the fullscreen route mounts its own VideoPlayer on the same controller.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || _playback != handle) return;
    try {
      await navigator.push(
        PageRouteBuilder<void>(
          opaque: true,
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
          pageBuilder: (_, __, ___) => _FullscreenFeedVideoModal(
            controller: handle.controller,
            initialMuted: _isMuted,
            onMutedChanged: (muted) {
              if (mounted) setState(() => _isMuted = muted);
            },
          ),
        ),
      );
    } finally {
      // Wait for the fullscreen VideoPlayer / HtmlElementView to fully detach
      // before remounting the card's VideoPlayer so Web/native surfaces stay live.
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && _playback == handle) {
        final val = handle.controller.value;
        final finished = val.duration > Duration.zero &&
            val.position >= val.duration - const Duration(milliseconds: 200) &&
            !val.isPlaying;
        setState(() {
          _isPlaying = val.isPlaying;
          _position = val.position;
          _duration = val.duration;
          _isFinished = finished;
          _playerEpoch++;
          _isFullscreen = false;
          _isHovering = false;
          _showControls = !val.isPlaying || finished;
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              _playback != handle ||
              !handle.controller.value.isInitialized) {
            return;
          }
          if (handle.controller.value.isPlaying) {
            unawaited(handle.controller.play());
          } else {
            unawaited(
              handle.controller.seekTo(handle.controller.value.position),
            );
          }
        });
      } else if (mounted) {
        setState(() {
          _isFullscreen = false;
          _isHovering = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final durationMs = widget.post.mediaDurationMs;
    final handle = _playback;
    final controlsVisible = handle != null &&
        !_isFullscreen &&
        (_isHovering ||
            _showControls ||
            !_isPlaying ||
            _isFinished ||
            _isScrubbing);
    final effectiveDuration = _duration.inMilliseconds > 0
        ? _duration
        : Duration(milliseconds: (durationMs ?? 0).clamp(0, 600000));
    final displayPos = _isScrubbing
        ? Duration(
            milliseconds:
                (effectiveDuration.inMilliseconds * _scrubFraction).round(),
          )
        : _position;
    final progress = _isScrubbing
        ? _scrubFraction
        : (effectiveDuration.inMilliseconds > 0
            ? (displayPos.inMilliseconds / effectiveDuration.inMilliseconds)
                .clamp(0.0, 1.0)
            : 0.0);

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: double.infinity,
        color: CupertinoColors.black,
        child: AspectRatio(
          aspectRatio: handle != null && handle.controller.value.aspectRatio > 0
              ? handle.controller.value.aspectRatio.clamp(0.56, 2.0)
              : 16 / 9,
          child: MouseRegion(
            onEnter: (event) {
              if (_isMouseLikeEvent(event)) _setHovering(true);
            },
            onHover: (event) {
              if (!_isHovering && _isMouseLikeEvent(event)) _setHovering(true);
            },
            onExit: (_) {
              if (_isHovering) _setHovering(false);
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (handle != null &&
                    !_isFullscreen &&
                    handle.controller.value.isInitialized)
                  IgnorePointer(
                    child: VideoPlayer(
                      handle.controller,
                      key: ValueKey('${widget.post.id}_$_playerEpoch'),
                    ),
                  )
                else if (_thumbBytes != null)
                  Image.memory(
                    _thumbBytes!,
                    fit: BoxFit.cover,
                  )
                else if (_loadingThumb)
                  const HigSkeletonBox(
                    width: double.infinity,
                    height: double.infinity,
                    borderRadius: 0,
                  )
                else
                  Container(
                    color: const Color(0xFF1C1C1E),
                    child: const Center(
                      child: Icon(
                        CupertinoIcons.videocam_fill,
                        size: 42,
                        color: CupertinoColors.systemGrey,
                      ),
                    ),
                  ),
                // Always-active hit surface above VideoPlayer so Web <video>
                // never steals hover, click, or tap events.
                if (handle != null && !_isFullscreen)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _onSurfaceTap,
                    ),
                  ),
                // Initial unloaded play button overlay
                if (handle == null)
                  HigPointer(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => unawaited(_startPlayback()),
                      child: Container(
                        color: CupertinoColors.black.withValues(alpha: 0.28),
                        child: Center(
                          child: _loadingVideo
                              ? Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const CupertinoActivityIndicator(
                                      color: CupertinoColors.white,
                                      radius: 14,
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      AppStrings.of(context).isTr
                                          ? 'Şifreli video çözülüyor...'
                                          : 'Decrypting video...',
                                      style: const TextStyle(
                                        color: CupertinoColors.white,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                )
                              : Container(
                                  width: 58,
                                  height: 58,
                                  decoration: BoxDecoration(
                                    color: CupertinoColors.black
                                        .withValues(alpha: 0.58),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: CupertinoColors.white
                                          .withValues(alpha: 0.75),
                                      width: 1.5,
                                    ),
                                  ),
                                  child: const Icon(
                                    CupertinoIcons.play_fill,
                                    color: CupertinoColors.white,
                                    size: 28,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ),
                // Top-right duration badge before playback starts
                if (handle == null && durationMs != null && durationMs > 0)
                  Positioned(
                    right: 10,
                    top: 10,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: CupertinoColors.black.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _formatVideoDuration(durationMs),
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ),
                // Hover / tap-to-toggle playback controls overlay (NO 10s skip buttons)
                if (handle != null && !_isFullscreen)
                  Positioned.fill(
                    child: IgnorePointer(
                      ignoring: !controlsVisible,
                      child: AnimatedOpacity(
                        opacity: controlsVisible ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 180),
                        child: _FeedVideoControlsOverlay(
                          isPlaying: _isPlaying,
                          isFinished: _isFinished,
                          isMuted: _isMuted,
                          isFullscreen: false,
                          progress: progress,
                          elapsedLabel:
                              _formatVideoDuration(displayPos.inMilliseconds),
                          totalLabel: _formatVideoDuration(
                            effectiveDuration.inMilliseconds,
                          ),
                          onBackgroundTap: _onSurfaceTap,
                          onPlayPauseReplay: () =>
                              unawaited(_togglePlayPauseOrReplay()),
                          onToggleMute: () => unawaited(_toggleMute()),
                          onFullscreen: () => unawaited(_openFullscreen()),
                          onScrubStart: (f) {
                            _controlsHideTimer?.cancel();
                            setState(() {
                              _isScrubbing = true;
                              _scrubFraction = f;
                            });
                          },
                          onScrubUpdate: (f) {
                            setState(() => _scrubFraction = f);
                          },
                          onScrubEnd: (f) {
                            final target = f ?? _scrubFraction;
                            setState(() => _isScrubbing = false);
                            unawaited(_seekToFraction(target));
                          },
                          onScrubCancel: () {
                            setState(() => _isScrubbing = false);
                            if (_isPlaying && !_isHovering) {
                              _scheduleControlsHide();
                            }
                          },
                        ),
                      ),
                    ),
                  ),
                if (_videoFailed)
                  Positioned(
                    left: 10,
                    right: 10,
                    bottom: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: CupertinoColors.systemRed.withValues(alpha: 0.88),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        _videoError ??
                            (AppStrings.of(context).isTr
                                ? 'Video yüklenemedi.'
                                : 'Failed to load video.'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: CupertinoColors.white,
                          fontSize: 11.5,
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

class _FeedVideoControlsOverlay extends StatelessWidget {
  final bool isPlaying;
  final bool isFinished;
  final bool isMuted;
  final bool isFullscreen;
  final double progress;
  final String elapsedLabel;
  final String totalLabel;
  final VoidCallback onBackgroundTap;
  final VoidCallback onPlayPauseReplay;
  final VoidCallback onToggleMute;
  final VoidCallback? onFullscreen;
  final ValueChanged<double> onScrubStart;
  final ValueChanged<double> onScrubUpdate;
  final ValueChanged<double?> onScrubEnd;
  final VoidCallback onScrubCancel;

  const _FeedVideoControlsOverlay({
    required this.isPlaying,
    required this.isFinished,
    required this.isMuted,
    this.isFullscreen = false,
    required this.progress,
    required this.elapsedLabel,
    required this.totalLabel,
    required this.onBackgroundTap,
    required this.onPlayPauseReplay,
    required this.onToggleMute,
    this.onFullscreen,
    required this.onScrubStart,
    required this.onScrubUpdate,
    required this.onScrubEnd,
    required this.onScrubCancel,
  });

  @override
  Widget build(BuildContext context) {
    final centerIcon = isFinished
        ? CupertinoIcons.arrow_counterclockwise
        : (isPlaying ? CupertinoIcons.pause_fill : CupertinoIcons.play_fill);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onBackgroundTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(color: const Color(0x2B000000)),
          Center(
            child: HigPointer(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onPlayPauseReplay,
                child: Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: const Color(0x9E000000),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0xC0FFFFFF),
                      width: 1.4,
                    ),
                  ),
                  child: Icon(
                    centerIcon,
                    color: CupertinoColors.white,
                    size: 26,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: Container(
                padding: const EdgeInsets.fromLTRB(10, 12, 8, 8),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0x00000000),
                      Color(0xC2000000),
                    ],
                  ),
                ),
                child: Row(
                  children: [
                    Text(
                      elapsedLabel,
                      style: const TextStyle(
                        color: CupertinoColors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (_, constraints) {
                          final width = constraints.maxWidth <= 0
                              ? 1.0
                              : constraints.maxWidth;
                          double fracFromDx(double dx) =>
                              (dx / width).clamp(0.0, 1.0);
                          return HigPointer(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTapDown: (d) =>
                                  onScrubStart(fracFromDx(d.localPosition.dx)),
                              onTapUp: (d) =>
                                  onScrubEnd(fracFromDx(d.localPosition.dx)),
                              onTapCancel: onScrubCancel,
                              onHorizontalDragStart: (d) =>
                                  onScrubStart(fracFromDx(d.localPosition.dx)),
                              onHorizontalDragUpdate: (d) =>
                                  onScrubUpdate(fracFromDx(d.localPosition.dx)),
                              onHorizontalDragEnd: (_) => onScrubEnd(null),
                              onHorizontalDragCancel: () => onScrubEnd(null),
                              child: SizedBox(
                                height: 32,
                                child: Center(
                                  child: Stack(
                                    alignment: Alignment.centerLeft,
                                    clipBehavior: Clip.none,
                                    children: [
                                      Container(
                                        height: 3.5,
                                        width: width,
                                        decoration: BoxDecoration(
                                          color: const Color(0x66FFFFFF),
                                          borderRadius:
                                              BorderRadius.circular(2),
                                        ),
                                      ),
                                      Container(
                                        height: 3.5,
                                        width:
                                            width * progress.clamp(0.0, 1.0),
                                        decoration: BoxDecoration(
                                          color: CupertinoColors.white,
                                          borderRadius:
                                              BorderRadius.circular(2),
                                        ),
                                      ),
                                      Positioned(
                                        left: (width *
                                                    progress.clamp(0.0, 1.0) -
                                                6)
                                            .clamp(
                                          0.0,
                                          (width - 12).clamp(0.0, width),
                                        ),
                                        child: Container(
                                          width: 12,
                                          height: 12,
                                          decoration: const BoxDecoration(
                                            color: CupertinoColors.white,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      totalLabel,
                      style: const TextStyle(
                        color: CupertinoColors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 4),
                    HigPointer(
                      child: CupertinoButton(
                        padding: const EdgeInsets.all(6),
                        minimumSize: const Size(34, 34),
                        onPressed: onToggleMute,
                        child: Icon(
                          isMuted
                              ? CupertinoIcons.speaker_slash_fill
                              : CupertinoIcons.speaker_2_fill,
                          color: CupertinoColors.white,
                          size: 17,
                        ),
                      ),
                    ),
                    if (onFullscreen != null)
                      HigPointer(
                        child: CupertinoButton(
                          padding: const EdgeInsets.all(6),
                          minimumSize: const Size(34, 34),
                          onPressed: onFullscreen,
                          child: Icon(
                            isFullscreen
                                ? CupertinoIcons.arrow_down_right_arrow_up_left
                                : CupertinoIcons.arrow_up_left_arrow_down_right,
                            color: CupertinoColors.white,
                            size: 16,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FullscreenFeedVideoModal extends StatefulWidget {
  final VideoPlayerController controller;
  final bool initialMuted;
  final ValueChanged<bool> onMutedChanged;

  const _FullscreenFeedVideoModal({
    required this.controller,
    required this.initialMuted,
    required this.onMutedChanged,
  });

  @override
  State<_FullscreenFeedVideoModal> createState() =>
      _FullscreenFeedVideoModalState();
}

class _FullscreenFeedVideoModalState extends State<_FullscreenFeedVideoModal> {
  bool _isPlaying = false;
  bool _isFinished = false;
  bool _isMuted = false;
  bool _isHovering = false;
  bool _showControls = true;
  bool _isScrubbing = false;
  double _scrubFraction = 0.0;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _isMuted = widget.initialMuted;
    final val = widget.controller.value;
    _isPlaying = val.isPlaying;
    _position = val.position;
    _duration = val.duration;
    _isFinished = val.duration > Duration.zero &&
        val.position >= val.duration - const Duration(milliseconds: 200) &&
        !val.isPlaying;
    widget.controller.addListener(_onChanged);
    if (_isPlaying) _scheduleHide();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (!_isPlaying || _isFinished || _isScrubbing || _isHovering) return;
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted &&
          _isPlaying &&
          !_isFinished &&
          !_isScrubbing &&
          !_isHovering) {
        setState(() => _showControls = false);
      }
    });
  }

  void _setHovering(bool active) {
    if (_isHovering == active || !mounted) return;
    setState(() {
      _isHovering = active;
      if (!active) {
        _showControls = false;
      }
    });
    _hideTimer?.cancel();
  }

  void _onChanged() {
    if (!mounted) return;
    final val = widget.controller.value;
    final finished = val.duration > Duration.zero &&
        val.position >= val.duration - const Duration(milliseconds: 200) &&
        !val.isPlaying;
    final wasPlaying = _isPlaying;
    setState(() {
      _isPlaying = val.isPlaying;
      _isFinished = finished;
      if (!_isScrubbing) _position = val.position;
      _duration = val.duration;
      if (finished) _showControls = true;
    });
    if (!wasPlaying && val.isPlaying) {
      if (_showControls && !_isHovering) {
        _scheduleHide();
      }
    } else if (finished || !val.isPlaying) {
      _hideTimer?.cancel();
    }
  }

  void _onSurfaceTap() {
    if (_isHovering) {
      unawaited(_togglePlayPauseReplay());
      return;
    }
    setState(() => _showControls = !_showControls);
    if (_showControls && _isPlaying && !_isFinished) {
      _scheduleHide();
    } else {
      _hideTimer?.cancel();
    }
  }

  Future<void> _togglePlayPauseReplay() async {
    if (_isFinished) {
      await widget.controller.seekTo(Duration.zero);
      await widget.controller.play();
      if (mounted) {
        setState(() {
          _isFinished = false;
          _isPlaying = true;
          _position = Duration.zero;
        });
        _scheduleHide();
      }
      return;
    }
    if (widget.controller.value.isPlaying) {
      _hideTimer?.cancel();
      await widget.controller.pause();
      if (mounted) {
        setState(() {
          _isPlaying = false;
          _showControls = true;
        });
      }
    } else {
      await widget.controller.play();
      if (mounted) {
        setState(() => _isPlaying = true);
        _scheduleHide();
      }
    }
  }

  Future<void> _toggleMute() async {
    final next = !_isMuted;
    setState(() => _isMuted = next);
    widget.onMutedChanged(next);
    await widget.controller.setVolume(next ? 0.0 : 1.0);
    if (_isPlaying && !_isHovering) _scheduleHide();
  }

  Future<void> _seekToFraction(double fraction) async {
    if (_duration <= Duration.zero) return;
    final clamped = fraction.clamp(0.0, 1.0);
    final target =
        Duration(milliseconds: (_duration.inMilliseconds * clamped).round());
    await widget.controller.seekTo(target);
    if (mounted) {
      setState(() {
        _position = target;
        if (clamped < 0.99) _isFinished = false;
      });
      if (_isPlaying && !_isHovering) _scheduleHide();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controlsVisible =
        _isHovering || _showControls || !_isPlaying || _isFinished || _isScrubbing;
    final displayPos = _isScrubbing
        ? Duration(
            milliseconds: (_duration.inMilliseconds * _scrubFraction).round(),
          )
        : _position;
    final progress = _isScrubbing
        ? _scrubFraction
        : (_duration.inMilliseconds > 0
            ? (displayPos.inMilliseconds / _duration.inMilliseconds)
                .clamp(0.0, 1.0)
            : 0.0);

    return CupertinoPageScaffold(
      backgroundColor: CupertinoColors.black,
      navigationBar: CupertinoNavigationBar(
        backgroundColor: CupertinoColors.black,
        leading: HigPointer(
          child: CupertinoButton(
            padding: EdgeInsets.zero,
            onPressed: () => Navigator.of(context).pop(),
            child: const Icon(
              CupertinoIcons.xmark,
              color: CupertinoColors.white,
            ),
          ),
        ),
      ),
      child: SafeArea(
        child: MouseRegion(
          onEnter: (event) {
            if (_isMouseLikeEvent(event)) _setHovering(true);
          },
          onHover: (event) {
            if (!_isHovering && _isMouseLikeEvent(event)) _setHovering(true);
          },
          onExit: (_) {
            if (_isHovering) _setHovering(false);
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              Center(
                child: AspectRatio(
                  aspectRatio: widget.controller.value.aspectRatio > 0
                      ? widget.controller.value.aspectRatio
                      : 16 / 9,
                  child: IgnorePointer(
                    child: VideoPlayer(widget.controller),
                  ),
                ),
              ),
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _onSurfaceTap,
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: !controlsVisible,
                  child: AnimatedOpacity(
                    opacity: controlsVisible ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 180),
                    child: _FeedVideoControlsOverlay(
                      isPlaying: _isPlaying,
                      isFinished: _isFinished,
                      isMuted: _isMuted,
                      isFullscreen: true,
                      progress: progress,
                      elapsedLabel:
                          _formatVideoDuration(displayPos.inMilliseconds),
                      totalLabel:
                          _formatVideoDuration(_duration.inMilliseconds),
                      onBackgroundTap: _onSurfaceTap,
                      onPlayPauseReplay: () =>
                          unawaited(_togglePlayPauseReplay()),
                      onToggleMute: () => unawaited(_toggleMute()),
                      onFullscreen: () => Navigator.of(context).pop(),
                      onScrubStart: (f) {
                        _hideTimer?.cancel();
                        setState(() {
                          _isScrubbing = true;
                          _scrubFraction = f;
                        });
                      },
                      onScrubUpdate: (f) => setState(() => _scrubFraction = f),
                      onScrubEnd: (f) {
                        final target = f ?? _scrubFraction;
                        setState(() => _isScrubbing = false);
                        unawaited(_seekToFraction(target));
                      },
                      onScrubCancel: () {
                        setState(() => _isScrubbing = false);
                        if (_isPlaying && !_isHovering) {
                          _scheduleHide();
                        }
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
