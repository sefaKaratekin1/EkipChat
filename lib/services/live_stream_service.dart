import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';
import '../models/models.dart';
import 'auth_service.dart';
import 'live_recorder.dart';
import 'profanity_filter_service.dart';
import 'screen_share_helper.dart';
import 'web_bridge.dart';

enum LiveRole { none, broadcaster, viewer }

enum LiveBroadcastSource { camera, screen, audio }

/// Manages WebRTC 1-to-N live streaming sessions, active streams discovery,
/// live viewers list (for the broadcaster), ephemeral SDP/ICE signaling, and live chat.
class LiveStreamService extends ChangeNotifier {
  final AuthService authService;

  static LiveStreamService? activeInstance;
  static Future<void> Function(LiveStreamItem stream)? onTapLiveStream;

  LiveStreamService({required this.authService}) {
    activeInstance = this;
  }

  static const int maxBroadcastPeers = 25;

  SupabaseClient get _client => Supabase.instance.client;
  String? get _myId => authService.currentProfile?.id;

  RealtimeChannel? _streamsListChannel;
  RealtimeChannel? _roomChannel;
  Timer? _pollTimer;
  Timer? _heartbeatTimer;

  List<LiveStreamItem> _activeStreams = [];
  LiveRole _role = LiveRole.none;
  LiveStreamItem? _currentStream;
  List<LiveStreamViewerItem> _viewers = [];
  List<LiveStreamMessageItem> _messages = [];
  final Map<String, UserProfile> _profileCache = {};

  MediaStream? _localStream;
  MediaStream? _extraMicStream;
  final RTCVideoRenderer localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();
  bool _localRendererReady = false;
  bool _remoteRendererReady = false;

  // Broadcaster: viewerId -> send-only peer connection
  final Map<String, RTCPeerConnection> _viewerPcs = {};
  final Map<String, bool> _viewerRemoteDescSet = {};
  final Map<String, List<RTCIceCandidate>> _viewerPendingIce = {};

  // Viewer / OBS WHEP: single receive-only peer connection
  RTCPeerConnection? _hostPc;
  MediaStream? _remoteLiveStream;
  bool _hostRemoteDescSet = false;
  final List<RTCIceCandidate> _hostPendingIce = [];
  String? _whepResourceUrl;

  final Set<String> _processedSignalIds = {};
  final LiveStreamRecorder _recorder = LiveStreamRecorder();
  bool _isMuted = false;
  bool _viewerAudioMuted = false;
  bool _isFrontCamera = true;
  bool _isCameraOff = false;
  bool _hasLocalVideo = false;
  bool _hasRemoteVideo = false;
  bool _hasRemoteAudio = false;
  LiveBroadcastSource _broadcastSource = LiveBroadcastSource.camera;
  bool _isConnecting = false;
  bool _streamEndedNotice = false;
  String? _statusMessage;

  List<LiveStreamItem> get activeStreams => _activeStreams;
  LiveRole get role => _role;
  LiveStreamItem? get currentStream => _currentStream;
  List<LiveStreamViewerItem> get viewers => _viewers;
  List<LiveStreamMessageItem> get messages => _messages;
  bool get isMuted => _isMuted;
  bool get viewerAudioMuted => _viewerAudioMuted;
  bool get isFrontCamera => _isFrontCamera;
  bool get isCameraOff => _isCameraOff;
  bool get hasLocalVideo => _hasLocalVideo;
  bool get hasRemoteVideo => _hasRemoteVideo;
  bool get hasRemoteAudio => _hasRemoteAudio;
  bool get isConnectedMedia => _hasRemoteVideo || _hasRemoteAudio;
  LiveBroadcastSource get broadcastSource => _broadcastSource;
  bool get isScreenShare => _broadcastSource == LiveBroadcastSource.screen;
  bool get isRecording => _recorder.isRecording;
  bool get isConnecting => _isConnecting;
  bool get streamEndedNotice => _streamEndedNotice;
  String? get statusMessage => _statusMessage;
  bool get isInStream => _role != LiveRole.none && _currentStream != null;
  bool get isObsStream => _currentStream?.isObs == true;

  LiveStreamItem? activeStreamForHost(String? userId) {
    if (userId == null || userId.isEmpty) return null;
    for (final s in _activeStreams) {
      if (s.hostId == userId && s.isLive) return s;
    }
    return null;
  }

  Future<void> endStreamById(String streamId) async {
    await _client.rpc<dynamic>(
      'end_live_stream',
      params: {'p_stream_id': streamId},
    );
    await refreshActiveStreams();
  }

  /// Fetches the current user's OBS RTMP/WHEP config (never returns plaintext key).
  Future<Map<String, dynamic>> getMyObsConfig() async {
    final res = await _client.rpc<dynamic>('get_my_obs_stream_config');
    if (res is Map) return Map<String, dynamic>.from(res);
    return const <String, dynamic>{};
  }

  /// Generates or rotates the user's OBS stream key (plaintext returned once).
  Future<Map<String, dynamic>> rotateMyObsStreamKey({
    String? title,
    String? visibility,
    String? schoolScope,
  }) async {
    final cleanTitle = title?.trim();
    if (cleanTitle != null && cleanTitle.isNotEmpty) {
      final check = ProfanityFilterService.checkBlockedContent(cleanTitle);
      if (check.isBlocked) {
        throw StateError(check.reason ?? 'Başlık uygunsuz ifade içeriyor.');
      }
    }
    final res = await _client.rpc<dynamic>(
      'rotate_my_obs_stream_key',
      params: {
        'p_title': cleanTitle,
        'p_visibility': visibility,
        'p_school_scope': schoolScope,
      },
    );
    if (res is Map) return Map<String, dynamic>.from(res);
    throw StateError('OBS yayın anahtarı oluşturulamadı.');
  }

  /// Updates default OBS title/visibility/scope (and active OBS stream if live).
  Future<Map<String, dynamic>> updateMyObsSettings({
    required String title,
    required String visibility,
    required String schoolScope,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isNotEmpty) {
      final check = ProfanityFilterService.checkBlockedContent(cleanTitle);
      if (check.isBlocked) {
        throw StateError(check.reason ?? 'Başlık uygunsuz ifade içeriyor.');
      }
    }
    final res = await _client.rpc<dynamic>(
      'update_my_obs_stream_settings',
      params: {
        'p_title': cleanTitle,
        'p_visibility': visibility,
        'p_school_scope': schoolScope,
      },
    );
    await refreshActiveStreams();
    if (res is Map) return Map<String, dynamic>.from(res);
    return const <String, dynamic>{};
  }

  int get liveViewerCount => _viewers.isNotEmpty
      ? _viewers.length
      : (_currentStream?.viewerCount ?? 0);

  Future<void> initialize() async {
    activeInstance = this;
    await refreshActiveStreams();
    _listenForActiveStreams();
  }

  void _listenForActiveStreams() {
    _streamsListChannel?.unsubscribe();
    final myId = _myId;
    if (myId == null) return;

    _streamsListChannel = _client.channel('ekipchat-live-streams-$myId')
      ..onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'live_streams',
        callback: (payload) {
          unawaited(refreshActiveStreams());
          final rec = payload.newRecord;
          if (_currentStream != null &&
              rec.isNotEmpty &&
              rec['id'] == _currentStream!.id) {
            final nextStatus = rec['status'] as String? ?? 'live';
            final nextCount =
                (rec['viewer_count'] as num?)?.toInt() ?? _currentStream!.viewerCount;
            _currentStream = _currentStream!.copyWith(
              status: nextStatus,
              viewerCount: nextCount,
            );
            if (nextStatus == 'ended' && _role == LiveRole.viewer) {
              _streamEndedNotice = true;
              unawaited(_teardownMediaAndRoom(keepEndedNotice: true));
            }
            notifyListeners();
          }
        },
      )
      ..subscribe();
  }

  Future<Map<String, UserProfile>> _hydrateProfiles(Iterable<String> ids) async {
    final missing = ids
        .where((id) => id.isNotEmpty && !_profileCache.containsKey(id))
        .toSet()
        .toList();
    if (missing.isNotEmpty) {
      try {
        final rows = await _client
            .from('profiles')
            .select(AuthService.publicProfileColumns)
            .inFilter('id', missing);
        for (final raw in rows) {
          final p = UserProfile.fromMap(Map<String, dynamic>.from(raw as Map));
          _profileCache[p.id] = p;
        }
      } catch (_) {}
    }
    return _profileCache;
  }

  Future<void> refreshActiveStreams() async {
    final myId = _myId;
    if (myId == null) return;
    try {
      final rows = await _client
          .from('live_streams')
          .select()
          .eq('status', 'live')
          .order('started_at', ascending: false)
          .limit(30);
      final list = rows
          .map((r) => Map<String, dynamic>.from(r as Map))
          .toList();
      final hostIds = list.map((r) => r['host_id'] as String? ?? '');
      final profiles = await _hydrateProfiles(hostIds);
      _activeStreams = list.map((r) {
        final hostId = r['host_id'] as String? ?? '';
        return LiveStreamItem.fromMap(r).copyWith(host: profiles[hostId]);
      }).toList();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _ensureRenderersInitialized() async {
    if (!_localRendererReady) {
      await localRenderer.initialize();
      _localRendererReady = true;
    }
    if (!_remoteRendererReady) {
      await remoteRenderer.initialize();
      _remoteRendererReady = true;
    }
  }

  Future<void> _requestBroadcastPermissions(LiveBroadcastSource source) async {
    if (kIsWeb || source == LiveBroadcastSource.screen) return;
    if (source == LiveBroadcastSource.audio) {
      final mic = await Permission.microphone.request();
      if (mic == PermissionStatus.permanentlyDenied) {
        throw StateError(
          'Sesli canlı yayın için mikrofon izni gerekli. Lütfen ayarlardan izin verin.',
        );
      }
      if (mic != PermissionStatus.granted) {
        throw StateError('Sesli canlı yayın için mikrofon izni verilmedi.');
      }
      return;
    }
    final statuses = await [
      Permission.camera,
      Permission.microphone,
    ].request();
    final cam = statuses[Permission.camera];
    final mic = statuses[Permission.microphone];
    if (cam == PermissionStatus.permanentlyDenied ||
        mic == PermissionStatus.permanentlyDenied) {
      throw StateError(
        'Canlı yayın için kamera ve mikrofon izni gerekli. Lütfen ayarlardan izin verin.',
      );
    }
    if (cam != PermissionStatus.granted || mic != PermissionStatus.granted) {
      throw StateError('Canlı yayın için kamera ve mikrofon izni verilmedi.');
    }
  }

  Map<String, dynamic> _videoConstraints({required bool hd}) {
    final map = <String, dynamic>{
      'width': {'ideal': hd ? 1280 : 640},
      'height': {'ideal': hd ? 720 : 480},
      'frameRate': {'ideal': hd ? 30 : 24, 'max': 30},
    };
    if (!kIsWeb) {
      map['facingMode'] = _isFrontCamera ? 'user' : 'environment';
    }
    return map;
  }

  Future<MediaStream> _captureBroadcastStream({
    required LiveBroadcastSource source,
    required Map<String, dynamic> audioConstraints,
  }) async {
    if (source == LiveBroadcastSource.screen) {
      final displayStream = await ScreenShareHelper.captureDisplayMedia(
        withAudio: kIsWeb,
      );
      if (displayStream.getAudioTracks().isEmpty) {
        try {
          final mic = await navigator.mediaDevices.getUserMedia({
            'audio': audioConstraints,
            'video': false,
          });
          _extraMicStream = mic;
          for (final track in mic.getAudioTracks()) {
            await displayStream.addTrack(track);
          }
        } catch (_) {
          // Screen share without microphone is still valid on PCs without a mic.
        }
      }
      for (final track in displayStream.getVideoTracks()) {
        track.onEnded = () {
          if (_role == LiveRole.broadcaster) {
            unawaited(endBroadcast());
          }
        };
      }
      _broadcastSource = LiveBroadcastSource.screen;
      return displayStream;
    }

    if (source == LiveBroadcastSource.audio) {
      try {
        final stream = await navigator.mediaDevices.getUserMedia({
          'audio': audioConstraints,
          'video': false,
        });
        _broadcastSource = LiveBroadcastSource.audio;
        return stream;
      } catch (_) {
        try {
          final stream = await navigator.mediaDevices.getUserMedia({
            'audio': true,
            'video': false,
          });
          _broadcastSource = LiveBroadcastSource.audio;
          return stream;
        } catch (_) {
          throw StateError(
            'Mikrofon bulunamadı. Lütfen cihazınızda mikrofon bağlı ve tarayıcı izninin açık olduğundan emin olun.',
          );
        }
      }
    }

    // Camera mode with resilient 4-step fallback for PCs / webcams
    try {
      final stream = await navigator.mediaDevices.getUserMedia({
        'audio': audioConstraints,
        'video': _videoConstraints(hd: true),
      });
      _broadcastSource = LiveBroadcastSource.camera;
      return stream;
    } catch (_) {}

    try {
      final stream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': true,
      });
      _broadcastSource = LiveBroadcastSource.camera;
      return stream;
    } catch (_) {}

    try {
      final stream = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': true,
      });
      _broadcastSource = LiveBroadcastSource.camera;
      return stream;
    } catch (_) {}

    try {
      final stream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': false,
      });
      _broadcastSource = LiveBroadcastSource.audio;
      return stream;
    } catch (_) {
      throw StateError(
        'Kamera veya mikrofon bulunamadı. PC\'de kamera kapalıysa veya yoksa "Ekran" ya da "Sadece Ses" seçeneğiyle yayın açabilirsiniz.',
      );
    }
  }

  Future<void> _configureLiveAudioSession() async {
    if (kIsWeb) return;
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await Helper.setAppleAudioConfiguration(
          AppleAudioConfiguration(
            appleAudioCategory: AppleAudioCategory.playAndRecord,
            appleAudioCategoryOptions: const {
              AppleAudioCategoryOption.allowBluetooth,
              AppleAudioCategoryOption.defaultToSpeaker,
            },
            appleAudioMode: AppleAudioMode.videoChat,
          ),
        );
      }
      await Helper.setSpeakerphoneOn(true);
    } catch (_) {}
  }

  Future<void> startBroadcast({
    required String title,
    required String visibility,
    required String schoolScope,
    LiveBroadcastSource source = LiveBroadcastSource.camera,
    bool recordStream = false,
  }) async {
    final me = authService.currentProfile;
    if (me == null) {
      throw StateError('Oturum açmanız gerekiyor.');
    }
    final cleanTitle = title.trim();
    if (cleanTitle.isNotEmpty) {
      final check = ProfanityFilterService.checkBlockedContent(cleanTitle);
      if (check.isBlocked) {
        throw StateError(
          check.reason ?? 'Başlık uygunsuz ifade içeriyor.',
        );
      }
    }

    await _teardownMediaAndRoom();
    _isConnecting = true;
    _statusMessage = null;
    _streamEndedNotice = false;
    _broadcastSource = source;
    notifyListeners();

    try {
      await _requestBroadcastPermissions(source);
      await _ensureRenderersInitialized();
      await _configureLiveAudioSession();

      final audioConstraints = <String, dynamic>{
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
      };
      _localStream = await _captureBroadcastStream(
        source: source,
        audioConstraints: audioConstraints,
      );
      _hasLocalVideo = _localStream?.getVideoTracks().isNotEmpty ?? false;
      if (_localStream != null && _hasLocalVideo) {
        localRenderer.srcObject = _localStream;
      }
      _isMuted = false;
      _isCameraOff = false;

      final res = await _client.rpc(
        'start_live_stream',
        params: {
          'p_title': cleanTitle,
          'p_visibility': visibility,
          'p_school_scope': schoolScope,
        },
      );
      final map = Map<String, dynamic>.from(res as Map);
      final stream = LiveStreamItem.fromMap(map).copyWith(host: me);
      _role = LiveRole.broadcaster;
      _currentStream = stream;
      _viewers = [];
      _messages = [];
      _processedSignalIds.clear();
      _isConnecting = false;
      notifyListeners();

      _subscribeToRoom(stream.id);
      await _refreshRoomData(stream.id);
      await refreshActiveStreams();
      if (recordStream && _localStream != null) {
        try {
          await startRecording();
        } catch (_) {
          // Recording error must not interrupt a live broadcast.
        }
      }
    } catch (e) {
      final msg = e.toString().toLowerCase();
      if (msg.contains('sona ermiş') || msg.contains('bulunamadı')) {
        unawaited(refreshActiveStreams());
      }
      await _teardownMediaAndRoom();
      rethrow;
    }
  }

  Future<void> joinStream(LiveStreamItem stream) async {
    final myId = _myId;
    if (myId == null) {
      throw StateError('Oturum açmanız gerekiyor.');
    }

    await _teardownMediaAndRoom();
    _isConnecting = true;
    _hasRemoteVideo = false;
    _viewerAudioMuted = false;
    _streamEndedNotice = false;
    _statusMessage = null;
    notifyListeners();

    try {
      await _ensureRenderersInitialized();
      await _configureLiveAudioSession();

      if (stream.isObs) {
        final isHost = stream.hostId == myId;
        LiveStreamItem joined = stream;
        if (!isHost) {
          final res = await _client.rpc(
            'join_live_stream',
            params: {'p_stream_id': stream.id},
          );
          final map = Map<String, dynamic>.from(res as Map);
          joined = LiveStreamItem.fromMap(map).copyWith(host: stream.host);
        }

        _role = isHost ? LiveRole.broadcaster : LiveRole.viewer;
        _currentStream = joined;
        _viewers = [];
        _messages = [];
        _processedSignalIds.clear();
        notifyListeners();

        _subscribeToRoom(joined.id);
        await _refreshRoomData(joined.id);
        await _connectObsWhep(joined);

        if (!isHost) {
          _heartbeatTimer?.cancel();
          _heartbeatTimer = Timer.periodic(const Duration(seconds: 20), (_) {
            if (_role == LiveRole.viewer && _currentStream != null) {
              unawaited(_touchViewerHeartbeat(_currentStream!.id));
            }
          });
        }
        return;
      }

      if (!stream.isObs && stream.hostId == myId) {
        throw StateError('Bu canlı yayın zaten size ait.');
      }

      final res = await _client.rpc(
        'join_live_stream',
        params: {'p_stream_id': stream.id},
      );
      final map = Map<String, dynamic>.from(res as Map);
      final joined = LiveStreamItem.fromMap(map).copyWith(host: stream.host);

      _role = LiveRole.viewer;
      _currentStream = joined;
      _viewers = [];
      _messages = [];
      _processedSignalIds.clear();
      notifyListeners();

      _subscribeToRoom(joined.id);
      await _refreshRoomData(joined.id);

      // Signal broadcaster that this viewer is ready to receive an SDP offer
      await _sendSignal(
        streamId: joined.id,
        toUserId: joined.hostId,
        type: 'viewer_ready',
        payload: {'ts': DateTime.now().millisecondsSinceEpoch},
      );

      _heartbeatTimer?.cancel();
      _heartbeatTimer = Timer.periodic(const Duration(seconds: 20), (_) {
        if (_role == LiveRole.viewer && _currentStream != null) {
          unawaited(_touchViewerHeartbeat(_currentStream!.id));
        }
      });
    } catch (e) {
      final msg = e.toString().toLowerCase();
      if (msg.contains('sona ermiş') || msg.contains('bulunamadı')) {
        unawaited(refreshActiveStreams());
      }
      await _teardownMediaAndRoom();
      rethrow;
    }
  }

  Future<void> _touchViewerHeartbeat(String streamId) async {
    final myId = _myId;
    if (myId == null) return;
    try {
      await _client
          .from('live_stream_viewers')
          .update({'last_seen_at': DateTime.now().toUtc().toIso8601String()})
          .eq('stream_id', streamId)
          .eq('viewer_id', myId);
    } catch (_) {}
  }

  void _subscribeToRoom(String streamId) {
    _roomChannel?.unsubscribe();
    final myId = _myId;
    if (myId == null) return;

    _roomChannel = _client.channel('ekipchat-live-room-$streamId-$myId')
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'live_stream_signals',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'to_user_id',
          value: myId,
        ),
        callback: (payload) => unawaited(_handleSignalRow(payload.newRecord)),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'live_stream_viewers',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'stream_id',
          value: streamId,
        ),
        callback: (_) => unawaited(_refreshViewers(streamId)),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'live_stream_messages',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'stream_id',
          value: streamId,
        ),
        callback: (_) => unawaited(_refreshMessages(streamId)),
      )
      ..subscribe();

    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 2500), (_) {
      final active = _currentStream;
      if (active == null || _role == LiveRole.none) return;
      unawaited(_pollSignals(active.id));
      if (_role == LiveRole.broadcaster) {
        unawaited(_refreshViewers(active.id));
      }
    });
  }

  Future<void> _refreshRoomData(String streamId) async {
    await Future.wait([
      _refreshViewers(streamId),
      _refreshMessages(streamId),
      _pollSignals(streamId),
    ]);
  }

  Future<void> _refreshViewers(String streamId) async {
    if (_currentStream?.id != streamId) return;
    if (_role != LiveRole.broadcaster &&
        authService.currentProfile?.isModerator != true) {
      return;
    }
    try {
      final rows = await _client
          .from('live_stream_viewers')
          .select()
          .eq('stream_id', streamId)
          .isFilter('left_at', null)
          .order('joined_at', ascending: false);
      final list = rows
          .map((r) => Map<String, dynamic>.from(r as Map))
          .where((r) => r['viewer_id'] != _currentStream?.hostId)
          .toList();
      final profiles = await _hydrateProfiles(
        list.map((r) => r['viewer_id'] as String? ?? ''),
      );
      _viewers = list.map((r) {
        final vId = r['viewer_id'] as String? ?? '';
        return LiveStreamViewerItem(
          streamId: streamId,
          viewerId: vId,
          joinedAt: DateTime.tryParse(r['joined_at'] as String? ?? '') ??
              DateTime.now(),
          lastSeenAt: DateTime.tryParse(r['last_seen_at'] as String? ?? '') ??
              DateTime.now(),
          profile: profiles[vId],
        );
      }).toList();
      if (_currentStream != null) {
        _currentStream = _currentStream!.copyWith(viewerCount: _viewers.length);
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _refreshMessages(String streamId) async {
    if (_currentStream?.id != streamId) return;
    try {
      final rows = await _client
          .from('live_stream_messages')
          .select()
          .eq('stream_id', streamId)
          .order('created_at', ascending: false)
          .limit(60);
      final list = rows
          .map((r) => Map<String, dynamic>.from(r as Map))
          .toList()
          .reversed
          .toList();
      final profiles = await _hydrateProfiles(
        list.map((r) => r['author_id'] as String? ?? ''),
      );
      _messages = list.map((r) {
        final authorId = r['author_id'] as String? ?? '';
        return LiveStreamMessageItem(
          id: r['id'] as String? ?? '',
          streamId: streamId,
          authorId: authorId,
          body: r['body'] as String? ?? '',
          createdAt: DateTime.tryParse(r['created_at'] as String? ?? '') ??
              DateTime.now(),
          author: profiles[authorId],
        );
      }).toList();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _pollSignals(String streamId) async {
    final myId = _myId;
    if (myId == null) return;
    try {
      final rows = await _client
          .from('live_stream_signals')
          .select()
          .eq('stream_id', streamId)
          .eq('to_user_id', myId)
          .order('created_at', ascending: true)
          .limit(50);
      for (final raw in rows) {
        await _handleSignalRow(Map<String, dynamic>.from(raw as Map));
      }
    } catch (_) {}
  }

  Future<void> _sendSignal({
    required String streamId,
    required String toUserId,
    required String type,
    required Map<String, dynamic> payload,
  }) async {
    final myId = _myId;
    if (myId == null || toUserId == myId) return;
    try {
      await _client.from('live_stream_signals').insert({
        'stream_id': streamId,
        'from_user_id': myId,
        'to_user_id': toUserId,
        'signal_type': type,
        'payload': payload,
      });
    } catch (_) {}
  }

  Future<void> _handleSignalRow(Map<String, dynamic> row) async {
    if (row.isEmpty) return;
    final id = row['id'] as String? ?? '';
    final streamId = row['stream_id'] as String? ?? '';
    if (streamId != _currentStream?.id) return;
    if (id.isNotEmpty && !_processedSignalIds.add(id)) return;

    final fromUserId = row['from_user_id'] as String? ?? '';
    final type = row['signal_type'] as String? ?? '';
    final rawPayload = row['payload'];
    final payload = rawPayload is Map
        ? Map<String, dynamic>.from(rawPayload)
        : const <String, dynamic>{};

    if (id.isNotEmpty) {
      unawaited(_deleteSignalSafely(id));
    }

    if (_role == LiveRole.broadcaster) {
      await _handleBroadcasterSignal(streamId, fromUserId, type, payload);
    } else if (_role == LiveRole.viewer) {
      await _handleViewerSignal(streamId, fromUserId, type, payload);
    }
  }

  Future<void> _deleteSignalSafely(String id) async {
    try {
      await _client.from('live_stream_signals').delete().eq('id', id);
    } catch (_) {}
  }

  Future<void> _handleBroadcasterSignal(
    String streamId,
    String viewerId,
    String type,
    Map<String, dynamic> payload,
  ) async {
    if (type == 'viewer_ready') {
      if (_viewerPcs.length >= maxBroadcastPeers &&
          !_viewerPcs.containsKey(viewerId)) {
        return;
      }
      await _createOfferForViewer(streamId, viewerId);
      await _refreshViewers(streamId);
    } else if (type == 'answer') {
      final pc = _viewerPcs[viewerId];
      final sdp = payload['sdp'] as String?;
      if (pc != null && sdp != null) {
        await pc.setRemoteDescription(RTCSessionDescription(sdp, 'answer'));
        _viewerRemoteDescSet[viewerId] = true;
        final pending = _viewerPendingIce.remove(viewerId) ?? const [];
        for (final cand in pending) {
          try {
            await pc.addCandidate(cand);
          } catch (_) {}
        }
      }
    } else if (type == 'ice') {
      final candMap = payload['candidate'];
      if (candMap is Map) {
        final cand = RTCIceCandidate(
          candMap['candidate'] as String? ?? '',
          candMap['sdpMid'] as String?,
          (candMap['sdpMLineIndex'] as num?)?.toInt(),
        );
        final pc = _viewerPcs[viewerId];
        if (pc != null && (_viewerRemoteDescSet[viewerId] == true)) {
          try {
            await pc.addCandidate(cand);
          } catch (_) {}
        } else {
          _viewerPendingIce.putIfAbsent(viewerId, () => []).add(cand);
        }
      }
    } else if (type == 'bye') {
      await _closeViewerPc(viewerId);
      await _refreshViewers(streamId);
    }
  }

  Future<void> _createOfferForViewer(String streamId, String viewerId) async {
    await _closeViewerPc(viewerId);
    final stream = _localStream;
    if (stream == null) return;

    final pc = await createPeerConnection({
      'iceServers': AppConfig.iceServers,
      'sdpSemantics': 'unified-plan',
      'iceCandidatePoolSize': 6,
    });
    _viewerPcs[viewerId] = pc;
    _viewerRemoteDescSet[viewerId] = false;

    final addedTrackIds = <String>{};
    for (final track in stream.getTracks()) {
      if (track.id != null && !addedTrackIds.add(track.id!)) continue;
      await pc.addTrack(track, stream);
    }
    final extraMic = _extraMicStream;
    if (extraMic != null) {
      for (final track in extraMic.getAudioTracks()) {
        if (track.id != null && !addedTrackIds.add(track.id!)) continue;
        await pc.addTrack(track, stream);
      }
    }

    pc.onIceCandidate = (cand) {
      if (cand.candidate == null || cand.candidate!.isEmpty) return;
      unawaited(
        _sendSignal(
          streamId: streamId,
          toUserId: viewerId,
          type: 'ice',
          payload: {
            'candidate': {
              'candidate': cand.candidate,
              'sdpMid': cand.sdpMid,
              'sdpMLineIndex': cand.sdpMLineIndex,
            },
          },
        ),
      );
    };

    pc.onConnectionState = (state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateClosed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        unawaited(_closeViewerPc(viewerId));
      }
    };

    final offer = await pc.createOffer({
      'offerToReceiveAudio': false,
      'offerToReceiveVideo': false,
    });
    await pc.setLocalDescription(offer);
    await _sendSignal(
      streamId: streamId,
      toUserId: viewerId,
      type: 'offer',
      payload: {'sdp': offer.sdp},
    );
  }

  Future<void> _closeViewerPc(String viewerId) async {
    final pc = _viewerPcs.remove(viewerId);
    _viewerRemoteDescSet.remove(viewerId);
    _viewerPendingIce.remove(viewerId);
    if (pc != null) {
      try {
        await pc.close();
      } catch (_) {}
    }
  }

  Future<void> _attachRemoteTrack(RTCTrackEvent event) async {
    MediaStream remote;
    if (_remoteLiveStream != null) {
      remote = _remoteLiveStream!;
    } else if (event.streams.isNotEmpty) {
      remote = event.streams.first;
    } else {
      remote = await createLocalMediaStream('remote_live');
    }
    final existingIds = remote
        .getTracks()
        .map((t) => t.id)
        .whereType<String>()
        .toSet();
    if (event.track.id == null || !existingIds.contains(event.track.id)) {
      try {
        await remote.addTrack(event.track);
      } catch (_) {}
    }
    _remoteLiveStream = remote;
    if (event.track.kind == 'audio') {
      event.track.enabled = !_viewerAudioMuted;
      _hasRemoteAudio = true;
    }
    if (event.track.kind == 'video' || remote.getVideoTracks().isNotEmpty) {
      _hasRemoteVideo = true;
    }
    if (remote.getAudioTracks().isNotEmpty) {
      _hasRemoteAudio = true;
    }
    _applyViewerAudioMute(remote);
    remoteRenderer.srcObject = remote;
    resumeWebMediaPlayback();
    _isConnecting = false;
    notifyListeners();
  }

  Future<void> _handleViewerSignal(
    String streamId,
    String hostId,
    String type,
    Map<String, dynamic> payload,
  ) async {
    if (hostId != _currentStream?.hostId) return;

    if (type == 'offer') {
      final sdp = payload['sdp'] as String?;
      if (sdp == null) return;
      await _closeHostPc();

      final pc = await createPeerConnection({
        'iceServers': AppConfig.iceServers,
        'sdpSemantics': 'unified-plan',
        'iceCandidatePoolSize': 6,
      });
      _hostPc = pc;
      _hostRemoteDescSet = false;

      pc.onTrack = (event) {
        unawaited(_attachRemoteTrack(event));
      };

      pc.onIceCandidate = (cand) {
        if (cand.candidate == null || cand.candidate!.isEmpty) return;
        unawaited(
          _sendSignal(
            streamId: streamId,
            toUserId: hostId,
            type: 'ice',
            payload: {
              'candidate': {
                'candidate': cand.candidate,
                'sdpMid': cand.sdpMid,
                'sdpMLineIndex': cand.sdpMLineIndex,
              },
            },
          ),
        );
      };

      pc.onConnectionState = (state) {
        if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          _isConnecting = false;
          notifyListeners();
        }
      };

      await pc.setRemoteDescription(RTCSessionDescription(sdp, 'offer'));
      _hostRemoteDescSet = true;
      for (final cand in _hostPendingIce) {
        try {
          await pc.addCandidate(cand);
        } catch (_) {}
      }
      _hostPendingIce.clear();

      final answer = await pc.createAnswer();
      await pc.setLocalDescription(answer);
      await _sendSignal(
        streamId: streamId,
        toUserId: hostId,
        type: 'answer',
        payload: {'sdp': answer.sdp},
      );
    } else if (type == 'ice') {
      final candMap = payload['candidate'];
      if (candMap is Map) {
        final cand = RTCIceCandidate(
          candMap['candidate'] as String? ?? '',
          candMap['sdpMid'] as String?,
          (candMap['sdpMLineIndex'] as num?)?.toInt(),
        );
        if (_hostPc != null && _hostRemoteDescSet) {
          try {
            await _hostPc!.addCandidate(cand);
          } catch (_) {}
        } else {
          _hostPendingIce.add(cand);
        }
      }
    } else if (type == 'bye') {
      _streamEndedNotice = true;
      await _teardownMediaAndRoom(keepEndedNotice: true);
    }
  }

  Future<void> _connectObsWhep(LiveStreamItem stream) async {
    final rawUrl = stream.playbackUrl;
    if (rawUrl == null || rawUrl.isEmpty) {
      throw StateError('OBS yayın adresi bulunamadı.');
    }
    final accessToken = _client.auth.currentSession?.accessToken;
    if (accessToken == null || accessToken.isEmpty) {
      throw StateError('Oturum belirteci bulunamadı.');
    }

    await _closeHostPc();
    final pc = await createPeerConnection({
      'iceServers': AppConfig.iceServers,
      'sdpSemantics': 'unified-plan',
      'iceCandidatePoolSize': 4,
    });
    _hostPc = pc;
    _hostRemoteDescSet = false;

    await pc.addTransceiver(
      kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
      init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
    );
    await pc.addTransceiver(
      kind: RTCRtpMediaType.RTCRtpMediaTypeAudio,
      init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
    );

    pc.onTrack = (event) {
      unawaited(_attachRemoteTrack(event));
    };

    final gatheringDone = Completer<void>();
    final srflxReady = Completer<void>();
    final pendingTrickle = <RTCIceCandidate>[];
    String? iceUfrag;
    String? icePwd;

    Future<void> sendTrickleCandidate(RTCIceCandidate cand) async {
      final url = _whepResourceUrl;
      final rawCand = cand.candidate;
      if (url == null || url.isEmpty || rawCand == null || rawCand.isEmpty) {
        return;
      }
      final mid = (cand.sdpMid != null && cand.sdpMid!.isNotEmpty)
          ? cand.sdpMid!
          : '0';
      final mediaType = mid == '1' ? 'audio' : 'video';
      final ufrag = iceUfrag;
      final pwd = icePwd;
      final fragLines = <String>[
        if (ufrag != null && ufrag.isNotEmpty) 'a=ice-ufrag:$ufrag',
        if (pwd != null && pwd.isNotEmpty) 'a=ice-pwd:$pwd',
        'm=$mediaType 9 RTP/AVP 0',
        'a=mid:$mid',
        'a=$rawCand',
      ];
      try {
        await http.patch(
          Uri.parse(url),
          headers: const {'Content-Type': 'application/trickle-ice-sdpfrag'},
          body: '${fragLines.join('\r\n')}\r\n',
        );
      } catch (_) {}
    }

    pc.onIceCandidate = (cand) {
      final raw = cand.candidate;
      if (raw == null || raw.isEmpty) return;
      if (raw.contains('typ srflx') && !srflxReady.isCompleted) {
        srflxReady.complete();
      }
      if (_whepResourceUrl != null) {
        unawaited(sendTrickleCandidate(cand));
      } else {
        pendingTrickle.add(cand);
      }
    };

    pc.onIceGatheringState = (state) {
      if (state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !gatheringDone.isCompleted) {
        gatheringDone.complete();
      }
    };

    pc.onIceConnectionState = (state) {
      if (state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
        _isConnecting = false;
        _statusMessage = 'OBS yayın bağlantısı kurulamadı. Ağınızı kontrol edin.';
        notifyListeners();
      } else if (state ==
              RTCIceConnectionState.RTCIceConnectionStateConnected ||
          state == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        _statusMessage = null;
        notifyListeners();
      }
    };

    pc.onConnectionState = (state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        _isConnecting = false;
        _statusMessage = 'OBS yayın bağlantısı kesildi.';
        notifyListeners();
      }
    };

    final offer = await pc.createOffer({
      'offerToReceiveAudio': true,
      'offerToReceiveVideo': true,
    });
    await pc.setLocalDescription(offer);

    try {
      await Future.any<void>([
        gatheringDone.future,
        srflxReady.future.then(
          (_) => Future<void>.delayed(const Duration(milliseconds: 250)),
        ),
      ]).timeout(const Duration(milliseconds: 2500));
    } catch (_) {}

    final localDesc = await pc.getLocalDescription();
    final offerSdp = localDesc?.sdp ?? offer.sdp ?? '';
    iceUfrag = RegExp(r'^a=ice-ufrag:([^\r\n]+)', multiLine: true)
        .firstMatch(offerSdp)
        ?.group(1)
        ?.trim();
    icePwd = RegExp(r'^a=ice-pwd:([^\r\n]+)', multiLine: true)
        .firstMatch(offerSdp)
        ?.group(1)
        ?.trim();

    final baseUri = Uri.parse(rawUrl);
    final whepUri = baseUri.replace(
      queryParameters: {
        ...baseUri.queryParameters,
        'token': accessToken,
      },
    );

    final resp = await http.post(
      whepUri,
      headers: const {'Content-Type': 'application/sdp'},
      body: offerSdp,
    );

    if (resp.statusCode != 200 && resp.statusCode != 201) {
      await _closeHostPc();
      throw StateError(
        'OBS yayınına bağlanılamadı (HTTP ${resp.statusCode}). Yayın sunucusunun açık olduğundan emin olun.',
      );
    }

    final loc = resp.headers['location'];
    if (loc != null && loc.trim().isNotEmpty) {
      _whepResourceUrl = whepUri.resolve(loc.trim()).toString();
    }

    await pc.setRemoteDescription(RTCSessionDescription(resp.body, 'answer'));
    _hostRemoteDescSet = true;

    if (_whepResourceUrl != null && pendingTrickle.isNotEmpty) {
      final toFlush = List<RTCIceCandidate>.of(pendingTrickle);
      pendingTrickle.clear();
      for (final cand in toFlush) {
        unawaited(sendTrickleCandidate(cand));
      }
    }
  }

  Future<void> _deleteWhepResource(String url) async {
    try {
      await http.delete(Uri.parse(url));
    } catch (_) {}
  }

  Future<void> _closeHostPc() async {
    final whepUrl = _whepResourceUrl;
    _whepResourceUrl = null;
    if (whepUrl != null && whepUrl.isNotEmpty) {
      unawaited(_deleteWhepResource(whepUrl));
    }
    final pc = _hostPc;
    _hostPc = null;
    _hostRemoteDescSet = false;
    _hostPendingIce.clear();
    if (pc != null) {
      try {
        await pc.close();
      } catch (_) {}
    }
  }

  void _applyViewerAudioMute(MediaStream? stream) {
    if (stream == null) return;
    for (final track in stream.getAudioTracks()) {
      track.enabled = !_viewerAudioMuted;
    }
  }

  void toggleMute() {
    if (_role != LiveRole.broadcaster) return;
    _isMuted = !_isMuted;
    for (final track in _localStream?.getAudioTracks() ?? const []) {
      track.enabled = !_isMuted;
    }
    for (final track in _extraMicStream?.getAudioTracks() ?? const []) {
      track.enabled = !_isMuted;
    }
    notifyListeners();
  }

  void toggleViewerAudioMute() {
    if (_role != LiveRole.viewer && !isObsStream) return;
    _viewerAudioMuted = !_viewerAudioMuted;
    _applyViewerAudioMute(_remoteLiveStream ?? remoteRenderer.srcObject);
    if (!_viewerAudioMuted) {
      resumeWebMediaPlayback();
    }
    notifyListeners();
  }

  Future<void> toggleCamera() async {
    if (_role != LiveRole.broadcaster || isScreenShare) return;
    final stream = _currentStream;
    if (stream == null) return;

    final existingVideo = _localStream?.getVideoTracks() ?? const [];
    if (_hasLocalVideo && existingVideo.isNotEmpty) {
      _isCameraOff = !_isCameraOff;
      for (final track in existingVideo) {
        track.enabled = !_isCameraOff;
      }
      notifyListeners();
      return;
    }

    // Started as audio-only: open camera and attach video track to active peers.
    MediaStream? camStream;
    try {
      camStream = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': _videoConstraints(hd: true),
      });
    } catch (_) {
      try {
        camStream = await navigator.mediaDevices.getUserMedia({
          'audio': false,
          'video': true,
        });
      } catch (_) {}
    }
    if (camStream == null || camStream.getVideoTracks().isEmpty) {
      throw StateError(
        'Kamera açılamadı. Kamera iznini kontrol edin.',
      );
    }
    final newTrack = camStream.getVideoTracks().first;
    if (_localStream != null) {
      await _localStream!.addTrack(newTrack);
    } else {
      _localStream = camStream;
    }
    _broadcastSource = LiveBroadcastSource.camera;
    _hasLocalVideo = true;
    _isCameraOff = false;
    localRenderer.srcObject = _localStream;
    await _replaceOrAddBroadcastVideoTrack(stream.id, newTrack);
    notifyListeners();
  }

  Future<void> switchCamera() async {
    if (_role != LiveRole.broadcaster ||
        _localStream == null ||
        !_hasLocalVideo ||
        isScreenShare ||
        _isCameraOff) {
      return;
    }
    final stream = _currentStream;
    if (stream == null) return;
    final videoTracks = _localStream!.getVideoTracks();
    if (videoTracks.isEmpty) return;

    if (!kIsWeb) {
      try {
        final switched = await Helper.switchCamera(videoTracks.first);
        _isFrontCamera = switched;
        notifyListeners();
        return;
      } catch (_) {
        // Fall through to full track swap if native switch fails.
      }
    }

    final prevFront = _isFrontCamera;
    final nextFront = !prevFront;
    final targetFacing = nextFront ? 'user' : 'environment';
    String? prevDeviceId;
    try {
      final settings = videoTracks.first.getSettings();
      prevDeviceId = settings['deviceId']?.toString();
    } catch (_) {}

    // Stop & release old camera track first so mobile browsers unlock hardware.
    for (final oldVideo in _localStream!.getVideoTracks().toList()) {
      try {
        oldVideo.stop();
      } catch (_) {}
      try {
        await _localStream!.removeTrack(oldVideo);
      } catch (_) {}
    }

    MediaStream? nextStream;
    try {
      nextStream = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': {
          'facingMode': {'exact': targetFacing},
          'width': {'ideal': 1280},
          'height': {'ideal': 720},
        },
      });
    } catch (_) {}

    if (nextStream == null) {
      try {
        nextStream = await navigator.mediaDevices.getUserMedia({
          'audio': false,
          'video': {'facingMode': targetFacing},
        });
      } catch (_) {}
    }

    if (nextStream == null) {
      try {
        final devices = await navigator.mediaDevices.enumerateDevices();
        final videoInputs =
            devices.where((d) => d.kind == 'videoinput').toList();
        if (videoInputs.length > 1) {
          final currentIdx = prevDeviceId == null
              ? -1
              : videoInputs.indexWhere((d) => d.deviceId == prevDeviceId);
          final nextDevice =
              videoInputs[(currentIdx + 1) % videoInputs.length];
          nextStream = await navigator.mediaDevices.getUserMedia({
            'audio': false,
            'video': {
              'deviceId': {'exact': nextDevice.deviceId},
            },
          });
        }
      } catch (_) {}
    }

    if (nextStream != null && nextStream.getVideoTracks().isNotEmpty) {
      final newTrack = nextStream.getVideoTracks().first;
      newTrack.enabled = !_isCameraOff;
      await _localStream!.addTrack(newTrack);
      _isFrontCamera = nextFront;
      localRenderer.srcObject = _localStream;
      await _replaceOrAddBroadcastVideoTrack(stream.id, newTrack);
      notifyListeners();
      return;
    }

    // Restore previous camera if switching was unsupported on this device.
    try {
      final fallbackStream = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': {
          'facingMode': prevFront ? 'user' : 'environment',
        },
      });
      if (fallbackStream.getVideoTracks().isNotEmpty) {
        final restoredTrack = fallbackStream.getVideoTracks().first;
        restoredTrack.enabled = !_isCameraOff;
        await _localStream!.addTrack(restoredTrack);
        localRenderer.srcObject = _localStream;
        await _replaceOrAddBroadcastVideoTrack(stream.id, restoredTrack);
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> sendMessage(String rawText) async {
    final myId = _myId;
    final stream = _currentStream;
    if (myId == null || stream == null || !stream.isLive) return;
    final clean = rawText.trim();
    if (clean.isEmpty) return;
    final check = ProfanityFilterService.checkBlockedContent(clean);
    if (check.isBlocked) {
      throw StateError(
        check.reason ?? 'Mesaj uygunsuz ifade içeriyor.',
      );
    }
    await _client.from('live_stream_messages').insert({
      'stream_id': stream.id,
      'author_id': myId,
      'body': clean,
    });
    await _refreshMessages(stream.id);
  }

  Future<void> toggleScreenShare() async {
    if (_role != LiveRole.broadcaster) return;
    final stream = _currentStream;
    if (stream == null) return;

    if (isScreenShare) {
      await ScreenShareHelper.stopAndroidForegroundService();
      // Switch back from screen share to camera
      MediaStream? camStream;
      try {
        camStream = await navigator.mediaDevices.getUserMedia({
          'audio': false,
          'video': _videoConstraints(hd: true),
        });
      } catch (_) {
        try {
          camStream = await navigator.mediaDevices.getUserMedia({
            'audio': false,
            'video': true,
          });
        } catch (_) {}
      }
      final existingAudio = _localStream?.getAudioTracks() ?? const [];
      for (final oldVideo in _localStream?.getVideoTracks() ?? const []) {
        try {
          oldVideo.stop();
        } catch (_) {}
        try {
          await _localStream?.removeTrack(oldVideo);
        } catch (_) {}
      }
      if (camStream == null || camStream.getVideoTracks().isEmpty) {
        _broadcastSource = LiveBroadcastSource.audio;
        _hasLocalVideo = false;
        _isCameraOff = false;
        localRenderer.srcObject = null;
        notifyListeners();
        return;
      }
      final newTrack = camStream.getVideoTracks().first;
      if (_localStream != null) {
        await _localStream!.addTrack(newTrack);
      } else {
        _localStream = camStream;
        for (final a in existingAudio) {
          await _localStream!.addTrack(a);
        }
      }
      _broadcastSource = LiveBroadcastSource.camera;
      _hasLocalVideo = true;
      _isCameraOff = false;
      localRenderer.srcObject = _localStream;
      await _replaceOrAddBroadcastVideoTrack(stream.id, newTrack);
      notifyListeners();
      return;
    }

    // Switch from camera / audio-only to screen share
    try {
      final display = await ScreenShareHelper.captureDisplayMedia(
        withAudio: false,
      );
      final newTracks = display.getVideoTracks();
      if (newTracks.isEmpty) {
        await display.dispose();
        await ScreenShareHelper.stopAndroidForegroundService();
        return;
      }
      final screenTrack = newTracks.first;
      screenTrack.onEnded = () {
        if (_role == LiveRole.broadcaster && isScreenShare) {
          unawaited(toggleScreenShare());
        }
      };

      for (final oldVideo in _localStream?.getVideoTracks() ?? const []) {
        try {
          oldVideo.stop();
        } catch (_) {}
        try {
          await _localStream?.removeTrack(oldVideo);
        } catch (_) {}
      }
      if (_localStream != null) {
        await _localStream!.addTrack(screenTrack);
      } else {
        _localStream = display;
      }
      _broadcastSource = LiveBroadcastSource.screen;
      _hasLocalVideo = true;
      _isCameraOff = false;
      localRenderer.srcObject = _localStream;
      await _replaceOrAddBroadcastVideoTrack(stream.id, screenTrack);
      notifyListeners();
    } catch (_) {
      await ScreenShareHelper.stopAndroidForegroundService();
      rethrow;
    }
  }

  Future<void> _replaceOrAddBroadcastVideoTrack(
    String streamId,
    MediaStreamTrack newTrack,
  ) async {
    final targetStream = _localStream;
    for (final entry in _viewerPcs.entries) {
      final pc = entry.value;
      final senders = await pc.getSenders();
      RTCRtpSender? videoSender;
      for (final s in senders) {
        if (s.track?.kind == 'video') {
          videoSender = s;
          break;
        }
      }
      if (videoSender != null) {
        await videoSender.replaceTrack(newTrack);
      } else if (targetStream != null) {
        await pc.addTrack(newTrack, targetStream);
        final offer = await pc.createOffer({
          'offerToReceiveAudio': false,
          'offerToReceiveVideo': false,
        });
        await pc.setLocalDescription(offer);
        await _sendSignal(
          streamId: streamId,
          toUserId: entry.key,
          type: 'offer',
          payload: {'sdp': offer.sdp},
        );
      }
    }
  }

  Future<void> startRecording() async {
    if (_role != LiveRole.broadcaster) return;
    final stream = _localStream;
    if (stream == null || _recorder.isRecording) return;
    await _recorder.start(stream);
    notifyListeners();
  }

  Future<RecordedLiveReplay?> stopRecording() async {
    if (!_recorder.isRecording) return null;
    final replay = await _recorder.stop();
    notifyListeners();
    return replay;
  }

  Future<RecordedLiveReplay?> endBroadcast() async {
    RecordedLiveReplay? recorded;
    if (_recorder.isRecording) {
      try {
        recorded = await _recorder.stop();
      } catch (_) {}
    }
    final stream = _currentStream;
    if (stream != null) {
      for (final viewerId in _viewerPcs.keys.toList()) {
        unawaited(
          _sendSignal(
            streamId: stream.id,
            toUserId: viewerId,
            type: 'bye',
            payload: const {},
          ),
        );
      }
      try {
        await _client.rpc(
          'end_live_stream',
          params: {'p_stream_id': stream.id},
        );
      } catch (_) {}
    }
    await _teardownMediaAndRoom();
    await refreshActiveStreams();
    return recorded;
  }

  Future<void> leaveStream() async {
    final stream = _currentStream;
    if (stream != null && _role == LiveRole.viewer) {
      unawaited(
        _sendSignal(
          streamId: stream.id,
          toUserId: stream.hostId,
          type: 'bye',
          payload: const {},
        ),
      );
      try {
        await _client.rpc(
          'leave_live_stream',
          params: {'p_stream_id': stream.id},
        );
      } catch (_) {}
    }
    await _teardownMediaAndRoom();
    await refreshActiveStreams();
  }

  Future<void> _teardownMediaAndRoom({bool keepEndedNotice = false}) async {
    if (_recorder.isRecording) {
      try {
        await _recorder.stop();
      } catch (_) {}
    }
    _pollTimer?.cancel();
    _pollTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _roomChannel?.unsubscribe();
    _roomChannel = null;

    for (final vId in _viewerPcs.keys.toList()) {
      await _closeViewerPc(vId);
    }
    await _closeHostPc();

    final extraMic = _extraMicStream;
    _extraMicStream = null;
    if (extraMic != null) {
      for (final track in extraMic.getTracks()) {
        try {
          track.stop();
        } catch (_) {}
      }
      try {
        await extraMic.dispose();
      } catch (_) {}
    }

    final local = _localStream;
    _localStream = null;
    if (local != null) {
      for (final track in local.getTracks()) {
        try {
          track.stop();
        } catch (_) {}
      }
      try {
        await local.dispose();
      } catch (_) {}
    }
    final remoteLive = _remoteLiveStream;
    _remoteLiveStream = null;
    if (remoteLive != null) {
      try {
        await remoteLive.dispose();
      } catch (_) {}
    }
    if (_localRendererReady) {
      localRenderer.srcObject = null;
    }
    if (_remoteRendererReady) {
      remoteRenderer.srcObject = null;
    }

    _role = LiveRole.none;
    if (!keepEndedNotice) {
      _currentStream = null;
      _streamEndedNotice = false;
    }
    _viewers = [];
    _messages = [];
    _hasLocalVideo = false;
    _hasRemoteVideo = false;
    _hasRemoteAudio = false;
    _broadcastSource = LiveBroadcastSource.camera;
    _isConnecting = false;
    _isMuted = false;
    _isCameraOff = false;
    _viewerAudioMuted = false;
    unawaited(ScreenShareHelper.stopAndroidForegroundService());
    notifyListeners();
  }

  @override
  void dispose() {
    if (activeInstance == this) {
      activeInstance = null;
    }
    _streamsListChannel?.unsubscribe();
    unawaited(_teardownMediaAndRoom());
    if (_localRendererReady) {
      unawaited(localRenderer.dispose());
    }
    if (_remoteRendererReady) {
      unawaited(remoteRenderer.dispose());
    }
    super.dispose();
  }
}
