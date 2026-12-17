import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../models/models.dart';
import 'music_service.dart';
import 'web_bridge.dart';

/// Ensures at most one feed post music clip plays at a time, starts muted on app entry,
/// persists global unmuted preference across visible music posts, and loops the chosen clip segment.
class FeedAudioController extends ChangeNotifier {
  final AudioPlayer? _player = kIsWeb ? null : AudioPlayer();

  bool _isMuted = true;
  bool _isFeedActive = true;
  bool _suspended = false;
  String? _activePostId;
  PostMusic? _activeMusic;
  bool _isPlaying = false;
  bool _isBuffering = false;
  int _startMs = 0;
  int _endMs = 15000;
  int _playSeq = 0;
  bool _seekingLoop = false;
  bool _disposed = false;

  StreamSubscription<PlayerState>? _stateSub;
  StreamSubscription<Duration>? _posSub;

  FeedAudioController() {
    final player = _player;
    if (player == null) return;
    _stateSub = player.playerStateStream.listen((state) {
      if (_disposed) return;
      final shouldBeStopped =
          _isMuted || !_isFeedActive || _suspended || _activePostId == null;
      if (shouldBeStopped) {
        if (state.playing) {
          unawaited(player.pause());
        }
        if (_isPlaying || _isBuffering) {
          _isPlaying = false;
          _isBuffering = false;
          notifyListeners();
        }
        return;
      }
      final completed = state.processingState == ProcessingState.completed;
      if (completed && _isPlaying && !_isMuted && _isFeedActive && !_suspended) {
        unawaited(_restartLoop());
        return;
      }
      final buffering = state.processingState == ProcessingState.loading ||
          state.processingState == ProcessingState.buffering;
      final playing = state.playing && !completed;
      if (_isBuffering != buffering || _isPlaying != playing) {
        _isBuffering = buffering;
        _isPlaying = playing;
        notifyListeners();
      }
    });

    _posSub = player.positionStream.listen((pos) {
      if (_disposed ||
          !_isPlaying ||
          _isMuted ||
          _suspended ||
          !_isFeedActive ||
          _activePostId == null) {
        return;
      }
      if (!_seekingLoop && pos.inMilliseconds >= _endMs - 80) {
        unawaited(_restartLoop());
      }
    });
  }

  /// Computes vertical overlap in logical pixels between a card and the visible viewport.
  static double visibleOverlap({
    required double cardTop,
    required double cardHeight,
    required double viewportTop,
    required double viewportBottom,
  }) {
    if (cardHeight <= 0 || viewportBottom <= viewportTop) return 0.0;
    return math.max(
      0.0,
      math.min(cardTop + cardHeight, viewportBottom) -
          math.max(cardTop, viewportTop),
    );
  }

  /// Returns true when at least 35% of the card (capped at 140 logical px) is inside the viewport.
  static bool isCardSufficientlyVisible({
    required double cardTop,
    required double cardHeight,
    required double viewportTop,
    required double viewportBottom,
  }) {
    if (cardHeight <= 0 || viewportBottom <= viewportTop) return false;
    final overlap = visibleOverlap(
      cardTop: cardTop,
      cardHeight: cardHeight,
      viewportTop: viewportTop,
      viewportBottom: viewportBottom,
    );
    final minRequired = math.min(cardHeight * 0.35, 140.0);
    return overlap >= minRequired;
  }

  bool get isMuted => _isMuted;
  bool get isFeedActive => _isFeedActive;
  bool get suspended => _suspended;
  String? get activePostId => _activePostId;
  PostMusic? get activeMusic => _activeMusic;
  bool get isPlaying => _isPlaying;
  bool get isBuffering => _isBuffering;

  bool isPostPlaying(String postId) =>
      !_isMuted && !_suspended && _isFeedActive && _activePostId == postId && (_isPlaying || _isBuffering);

  Future<void> _restartLoop() async {
    final player = _player;
    if (player == null ||
        _seekingLoop ||
        _disposed ||
        _isMuted ||
        !_isFeedActive ||
        _suspended ||
        _activePostId == null) {
      return;
    }
    final seq = _playSeq;
    _seekingLoop = true;
    try {
      await player.seek(Duration(milliseconds: _startMs));
      if (_disposed ||
          seq != _playSeq ||
          _isMuted ||
          !_isFeedActive ||
          _suspended ||
          _activePostId == null) {
        return;
      }
      if (!player.playing) {
        unawaited(player.play());
      }
    } catch (_) {
    } finally {
      _seekingLoop = false;
    }
  }

  Future<void> toggleMuteForPost(FeedPost post) async {
    if (!post.hasMusic) return;
    if (_isMuted) {
      _isMuted = false;
      notifyListeners();
      await playPost(post);
      return;
    }

    if (_activePostId == post.id) {
      _isMuted = true;
      await pauseCurrent(clearPost: true);
      return;
    }

    await playPost(post);
  }

  Future<void> playPost(FeedPost post) async {
    if (_disposed) return;
    final music = post.music;
    if (music == null || _isMuted || !_isFeedActive || _suspended) return;

    if (_activePostId == post.id && (_isPlaying || _isBuffering)) {
      return;
    }

    final seq = ++_playSeq;
    _activePostId = post.id;
    _activeMusic = music;
    _startMs = music.startMs;
    _endMs = music.endMs;
    _isBuffering = true;
    _isPlaying = false;
    notifyListeners();

    try {
      if (kIsWeb) {
        pauseWebAudio('feed');
        if (_disposed || seq != _playSeq) return;

        var url = MusicService.resolvePlaybackUrl(
          trackId: music.trackId,
          previewUrl: music.previewUrl,
        );
        var ok = await playWebAudio(
          slot: 'feed',
          url: url,
          startMs: _startMs,
          endMs: _endMs,
          loop: true,
        );
        if (!ok && !_disposed && seq == _playSeq) {
          final fresh = await MusicService.lookupTrack(music.trackId);
          if (_disposed || seq != _playSeq) return;
          if (fresh != null && fresh.previewUrl.isNotEmpty) {
            url = MusicService.resolvePlaybackUrl(
              trackId: fresh.trackId,
              previewUrl: fresh.previewUrl,
            );
            ok = await playWebAudio(
              slot: 'feed',
              url: url,
              startMs: _startMs,
              endMs: _endMs,
              loop: true,
            );
          }
        }
        if (seq != _playSeq) return;
        if (_disposed || _isMuted || !_isFeedActive || _suspended) {
          pauseWebAudio('feed');
          _isBuffering = false;
          _isPlaying = false;
          notifyListeners();
          return;
        }
        _isBuffering = false;
        _isPlaying = ok;
        notifyListeners();
        return;
      }

      final player = _player;
      if (player == null) return;
      await player.pause();
      if (_disposed || seq != _playSeq) return;

      var url = MusicService.resolvePlaybackUrl(
        trackId: music.trackId,
        previewUrl: music.previewUrl,
      );

      try {
        await player.setUrl(url);
      } catch (_) {
        if (_disposed || seq != _playSeq) return;
        final fresh = await MusicService.lookupTrack(music.trackId);
        if (_disposed || seq != _playSeq) return;
        if (fresh == null || fresh.previewUrl.isEmpty) {
          rethrow;
        }
        url = MusicService.resolvePlaybackUrl(
          trackId: fresh.trackId,
          previewUrl: fresh.previewUrl,
        );
        await player.setUrl(url);
      }

      if (_disposed || seq != _playSeq || _isMuted || !_isFeedActive || _suspended) {
        if (player.playing) {
          unawaited(player.pause());
        }
        return;
      }

      await player.setVolume(1.0);
      await player.seek(Duration(milliseconds: _startMs));
      if (_disposed || seq != _playSeq || _isMuted || !_isFeedActive || _suspended) {
        if (player.playing) {
          unawaited(player.pause());
        }
        return;
      }
      _isBuffering = false;
      _isPlaying = true;
      notifyListeners();
      unawaited(player.play());
    } catch (_) {
      if (_disposed || seq != _playSeq) return;
      _isBuffering = false;
      _isPlaying = false;
      notifyListeners();
    }
  }

  Future<void> pauseCurrent({bool clearPost = false}) async {
    final hadState = _isPlaying ||
        _isBuffering ||
        (clearPost && (_activePostId != null || _activeMusic != null));
    _playSeq++;
    if (clearPost) {
      _activePostId = null;
      _activeMusic = null;
    }
    _isPlaying = false;
    _isBuffering = false;
    if (hadState) {
      notifyListeners();
    }
    if (kIsWeb) {
      if (clearPost) {
        stopWebAudio('feed');
      } else {
        pauseWebAudio('feed');
      }
      return;
    }
    final player = _player;
    if (player != null && (player.playing || hadState)) {
      try {
        await player.pause();
      } catch (_) {}
    }
  }

  Future<void> setFeedActive(bool active) async {
    if (_isFeedActive == active) return;
    _isFeedActive = active;
    if (!active) {
      await pauseCurrent(clearPost: true);
    } else {
      notifyListeners();
    }
  }

  Future<void> setSuspended(bool value) async {
    if (_suspended == value) return;
    _suspended = value;
    if (value) {
      await pauseCurrent(clearPost: false);
    } else {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _playSeq++;
    _stateSub?.cancel();
    _posSub?.cancel();
    if (kIsWeb) {
      stopWebAudio('feed');
    } else {
      final player = _player;
      if (player != null) {
        unawaited(player.dispose());
      }
    }
    super.dispose();
  }
}
