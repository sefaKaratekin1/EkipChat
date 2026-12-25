import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:video_player/video_player.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/feed_audio_controller.dart';
import '../services/feed_service.dart';
import '../services/video_helper.dart';
import 'hig_hover.dart';
import 'hig_skeleton.dart';

String _formatVideoDuration(int ms) {
  final secs = (ms / 1000).round().clamp(0, 599);
  final m = secs ~/ 60;
  final s = secs % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

/// Renders an encrypted Feed video post with a lightweight decrypted JPEG thumbnail first
/// (zero heavy video buffering while scrolling) and lazy-downloads/decrypts the MP4 on tap.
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
    unawaited(_disposePlayback());
    super.dispose();
  }

  Future<void> _disposePlayback() async {
    final handle = _playback;
    _playback = null;
    if (handle != null) {
      handle.controller.removeListener(_onVideoStateChanged);
      await handle.dispose();
    }
  }

  void _onVideoStateChanged() {
    final ctrl = _playback?.controller;
    if (ctrl == null || !mounted) return;
    final playing = ctrl.value.isPlaying;
    if (playing != _isPlaying) {
      setState(() => _isPlaying = playing);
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

  Future<void> _togglePlay() async {
    final existing = _playback;
    if (existing != null) {
      if (existing.controller.value.isPlaying) {
        await existing.controller.pause();
      } else {
        unawaited(widget.audioController.pauseCurrent(clearPost: true));
        await existing.controller.play();
      }
      return;
    }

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
      await handle.controller.setLooping(true);
      handle.controller.addListener(_onVideoStateChanged);
      _playback = handle;
      await handle.controller.play();
      if (mounted) {
        setState(() {
          _loadingVideo = false;
          _isPlaying = true;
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

  @override
  Widget build(BuildContext context) {
    final durationMs = widget.post.mediaDurationMs;
    final handle = _playback;

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: double.infinity,
        color: CupertinoColors.black,
        child: AspectRatio(
          aspectRatio: handle != null && handle.controller.value.aspectRatio > 0
              ? handle.controller.value.aspectRatio.clamp(0.56, 2.0)
              : 16 / 9,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (handle != null && handle.controller.value.isInitialized)
                GestureDetector(
                  onTap: _togglePlay,
                  child: VideoPlayer(handle.controller),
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
              if (handle == null || !_isPlaying)
                HigPointer(
                  child: GestureDetector(
                    onTap: _togglePlay,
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
              if (durationMs != null && durationMs > 0)
                Positioned(
                  right: 10,
                  top: 10,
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
    );
  }
}
