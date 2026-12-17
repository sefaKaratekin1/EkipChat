import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../models/models.dart';
import 'music_service.dart';

/// Ensures at most one feed post music clip plays at a time, starts muted on app entry,
/// persists global unmuted preference across visible music posts, and loops the chosen clip segment.
class FeedAudioController extends ChangeNotifier {
  final AudioPlayer _player = AudioPlayer();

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
    _stateSub = _player.playerStateStream.listen((state) {
      if (_disposed) return;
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

    _posSub = _player.positionStream.listen((pos) {
      if (_disposed || !_isPlaying || _isMuted || _suspended || !_isFeedActive) {
        return;
      }
      if (!_seekingLoop && pos.inMilliseconds >= _endMs - 80) {
        unawaited(_restartLoop());
      }
    });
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
    if (_seekingLoop || _disposed) return;
    _seekingLoop = true;
    try {
      await _player.seek(Duration(milliseconds: _startMs));
      if (!_isMuted && _isFeedActive && !_suspended && !_player.playing) {
        unawaited(_player.play());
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
      await _player.pause();
      if (_disposed || seq != _playSeq) return;

      var url = MusicService.resolvePlaybackUrl(
        trackId: music.trackId,
        previewUrl: music.previewUrl,
      );

      try {
        await _player.setUrl(url);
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
        await _player.setUrl(url);
      }

      if (_disposed || seq != _playSeq || _isMuted || !_isFeedActive || _suspended) {
        return;
      }

      await _player.setVolume(1.0);
      await _player.seek(Duration(milliseconds: _startMs));
      if (_disposed || seq != _playSeq || _isMuted || !_isFeedActive || _suspended) {
        return;
      }
      _isBuffering = false;
      _isPlaying = true;
      notifyListeners();
      unawaited(_player.play());
    } catch (_) {
      if (_disposed || seq != _playSeq) return;
      _isBuffering = false;
      _isPlaying = false;
      notifyListeners();
    }
  }

  Future<void> pauseCurrent({bool clearPost = false}) async {
    _playSeq++;
    if (clearPost) {
      _activePostId = null;
      _activeMusic = null;
    }
    _isPlaying = false;
    _isBuffering = false;
    notifyListeners();
    try {
      await _player.pause();
    } catch (_) {}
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
    unawaited(_player.dispose());
    super.dispose();
  }
}
