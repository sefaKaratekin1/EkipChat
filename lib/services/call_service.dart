import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';
import '../models/models.dart';
import 'auth_service.dart';
import 'chat_service.dart';
import 'notification_service.dart';

enum CallPhase { idle, outgoing, incoming, active }

class CallService extends ChangeNotifier {
  final AuthService authService;
  final ChatService chatService;

  CallService({
    required this.authService,
    required this.chatService,
  });

  static const int maxTotalParticipants = 10;
  static const int maxVideoParticipants = 6;

  SupabaseClient get _client => Supabase.instance.client;

  RealtimeChannel? _callLogsChannel;
  RealtimeChannel? _roomChannel;

  CallPhase _phase = CallPhase.idle;
  CallLogItem? _activeCall;
  CallLogItem? _incomingCall;
  List<CallLogItem> _callHistory = [];

  bool _isVideoCall = false;
  bool _isMuted = false;
  bool _isCameraOn = false;
  bool _isSpeakerOn = false;
  String? _callStatusNote;
  DateTime? _connectedAt;
  Timer? _durationTimer;
  Timer? _joinRetryTimer;
  Duration _callDuration = Duration.zero;

  MediaStream? _localStream;
  Future<void>? _mediaInitFuture;
  final RTCVideoRenderer localRenderer = RTCVideoRenderer();
  bool _localRendererReady = false;

  final Map<String, RTCPeerConnection> _peerConnections = {};
  final Map<String, RTCVideoRenderer> _remoteRenderers = {};
  final Map<String, Future<RTCVideoRenderer>> _rendererInitFutures = {};
  final Map<String, MediaStream> _remoteStreams = {};
  final Map<String, bool> _remoteVideoFlags = {};
  final Map<String, bool> _remoteDescriptionSet = {};
  final Map<String, List<RTCIceCandidate>> _pendingIceCandidates = {};
  final Set<String> _participantsInRoom = {};

  CallPhase get phase => _phase;
  CallLogItem? get activeCall => _activeCall;
  CallLogItem? get incomingCall => _incomingCall;
  List<CallLogItem> get callHistory => _callHistory;
  bool get isVideoCall => _isVideoCall;
  bool get isMuted => _isMuted;
  bool get isCameraOn => _isCameraOn;
  bool get isSpeakerOn => _isSpeakerOn;
  String? get callStatusNote => _callStatusNote;
  Duration get callDuration => _callDuration;
  Map<String, RTCVideoRenderer> get remoteRenderers => _remoteRenderers;
  Map<String, bool> get remoteVideoFlags => _remoteVideoFlags;
  Set<String> get participantsInRoom => _participantsInRoom;

  String? get _myId => authService.currentProfile?.id;

  Future<void> initialize() async {
    if (!_localRendererReady) {
      await localRenderer.initialize();
      _localRendererReady = true;
    }
    await refreshCallHistory();
    _listenForCallLogs();
  }

  void _listenForCallLogs() {
    _callLogsChannel?.unsubscribe();
    final myId = _myId;
    if (myId == null) return;

    _callLogsChannel = _client.channel('ekipchat-calls-$myId')
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'call_logs',
        callback: (payload) => _onCallLogInsert(payload.newRecord),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.update,
        schema: 'public',
        table: 'call_logs',
        callback: (payload) => _onCallLogUpdate(payload.newRecord),
      )
      ..subscribe();
  }

  Future<void> refreshCallHistory() async {
    final myId = _myId;
    if (myId == null) return;
    try {
      final rows = await _client
          .from('call_logs')
          .select()
          .order('started_at', ascending: false)
          .limit(50);
      _callHistory = rows.map((r) => CallLogItem.fromMap(r)).toList();
      notifyListeners();
    } catch (_) {}
  }

  void _onCallLogInsert(Map<String, dynamic> record) {
    if (record.isEmpty) return;
    final log = CallLogItem.fromMap(record);
    _callHistory = [log, ..._callHistory];

    if (log.initiatorId != _myId &&
        log.status == 'ringing' &&
        _phase == CallPhase.idle) {
      _incomingCall = log;
      _phase = CallPhase.incoming;
      _isVideoCall = log.isVideo;

      final callerName = _resolveCallerName(log);
      unawaited(NotificationService.showIncomingCallNotification(
        callerName: callerName,
        isVideo: log.isVideo,
        callId: log.id,
      ));
    }
    notifyListeners();
  }

  void _onCallLogUpdate(Map<String, dynamic> record) {
    if (record.isEmpty) return;
    final updated = CallLogItem.fromMap(record);
    final idx = _callHistory.indexWhere((c) => c.id == updated.id);
    if (idx != -1) {
      _callHistory[idx] = updated;
    }

    if (_incomingCall?.id == updated.id &&
        (updated.status == 'ended' ||
            updated.status == 'missed' ||
            updated.status == 'declined')) {
      _incomingCall = null;
      if (_phase == CallPhase.incoming) {
        _phase = CallPhase.idle;
      }
    }

    if (_activeCall?.id == updated.id) {
      _activeCall = updated;
      if (updated.status == 'active' && _phase == CallPhase.outgoing) {
        _phase = CallPhase.active;
        _startDurationTimer();
        for (final pid in updated.participantIds) {
          if (pid != _myId) _participantsInRoom.add(pid);
        }
      } else if (updated.status == 'ended' ||
          updated.status == 'declined' ||
          updated.status == 'missed') {
        unawaited(_teardownMediaAndRoom());
      }
    }
    notifyListeners();
  }

  String _resolveCallerName(CallLogItem log) {
    for (final c in chatService.conversations) {
      if (c.id == log.conversationId) {
        if (c.isGroup) return c.displayTitle(_myId ?? '');
        for (final m in c.members) {
          if (m.userId == log.initiatorId && m.profile != null) {
            return m.profile!.displayName;
          }
        }
      }
    }
    return 'EkipChat';
  }

  Future<bool> _ensurePermissions({required bool needVideo}) async {
    final perms = <Permission>[Permission.microphone];
    if (needVideo) perms.add(Permission.camera);
    final statuses = await perms.request();
    final micOk = statuses[Permission.microphone]?.isGranted ?? false;
    final camOk = !needVideo || (statuses[Permission.camera]?.isGranted ?? false);
    return micOk && camOk;
  }

  Future<void> _configureAudioRouting() async {
    if (Platform.isIOS) {
      await Helper.setAppleAudioConfiguration(
        AppleAudioConfiguration(
          appleAudioCategory: AppleAudioCategory.playAndRecord,
          appleAudioCategoryOptions: {
            AppleAudioCategoryOption.allowBluetooth,
            if (_isSpeakerOn) AppleAudioCategoryOption.defaultToSpeaker,
          },
          appleAudioMode: _isVideoCall
              ? AppleAudioMode.videoChat
              : AppleAudioMode.voiceChat,
        ),
      );
    }
    await Helper.setSpeakerphoneOn(_isSpeakerOn);
  }

  /// Starts an outgoing 1-to-1 or group call (up to 6 video, up to 10 audio).
  Future<void> startCall({
    required String conversationId,
    required bool isVideo,
  }) async {
    final myId = _myId;
    if (myId == null || _phase != CallPhase.idle) return;

    final granted = await _ensurePermissions(needVideo: isVideo);
    if (!granted) {
      _callStatusNote = 'Mikrofon veya kamera izni verilmedi.';
      notifyListeners();
      return;
    }

    _callStatusNote = null;
    _isVideoCall = isVideo;
    _isCameraOn = isVideo;
    _isMuted = false;
    _isSpeakerOn = isVideo;
    _phase = CallPhase.outgoing;
    notifyListeners();

    _mediaInitFuture = _acquireLocalMedia(video: isVideo);
    await _mediaInitFuture;

    final row = await _client
        .from('call_logs')
        .insert({
          'conversation_id': conversationId,
          'initiator_id': myId,
          'is_video': isVideo,
          'status': 'ringing',
          'participant_ids': [myId],
        })
        .select()
        .single();

    final call = CallLogItem.fromMap(row);
    _activeCall = call;
    _participantsInRoom
      ..clear()
      ..add(myId);

    await _joinSignalingRoom(call.id);
    notifyListeners();
  }

  /// Accepts an incoming call or joins an active group call.
  Future<void> acceptIncomingCall() async {
    final call = _incomingCall;
    final myId = _myId;
    if (call == null || myId == null) return;

    if (call.participantIds.length >= maxTotalParticipants) {
      _callStatusNote =
          'Bu arama maksimum 10 katılımcı sınırına ulaştı.';
      await declineIncomingCall();
      return;
    }

    var useVideo = call.isVideo;
    if (useVideo && call.participantIds.length >= maxVideoParticipants) {
      useVideo = false;
      _callStatusNote =
          '6 görüntülü katılımcı sınırına ulaşıldığı için sesli olarak katıldınız.';
    } else {
      _callStatusNote = null;
    }

    final granted = await _ensurePermissions(needVideo: useVideo);
    if (!granted) {
      await declineIncomingCall();
      return;
    }

    _incomingCall = null;
    _activeCall = call;
    _isVideoCall = call.isVideo;
    _isCameraOn = useVideo;
    _isMuted = false;
    _isSpeakerOn = useVideo;
    _phase = CallPhase.active;
    _startDurationTimer();
    notifyListeners();

    _mediaInitFuture = _acquireLocalMedia(video: useVideo);
    await _mediaInitFuture;

    final updatedParticipants = {
      ...call.participantIds,
      myId,
    }.toList();

    await _client.from('call_logs').update({
      'status': 'active',
      'participant_ids': updatedParticipants,
    }).eq('id', call.id);

    _participantsInRoom
      ..clear()
      ..addAll(updatedParticipants);

    await _joinSignalingRoom(call.id);
    notifyListeners();
  }

  Future<void> declineIncomingCall() async {
    final call = _incomingCall;
    if (call == null) return;
    _incomingCall = null;
    _phase = CallPhase.idle;
    notifyListeners();

    try {
      if (call.participantIds.length <= 1) {
        await _client.from('call_logs').update({
          'status': 'declined',
          'ended_at': DateTime.now().toUtc().toIso8601String(),
        }).eq('id', call.id);
      }
    } catch (_) {}
  }

  Future<void> endCall() async {
    final call = _activeCall;
    final myId = _myId;
    if (call == null || myId == null) {
      await _teardownMediaAndRoom();
      return;
    }

    final wasNeverAnswered = _phase == CallPhase.outgoing &&
        _participantsInRoom.length <= 1;
    final durationSec = _callDuration.inSeconds;

    await _roomChannel?.sendBroadcastMessage(
      event: 'signal',
      payload: {'type': 'leave', 'from': myId},
    );

    final remaining = _participantsInRoom.where((id) => id != myId).toList();
    final shouldCloseRoom = remaining.isEmpty || call.participantIds.length <= 2;

    if (shouldCloseRoom) {
      final finalStatus = wasNeverAnswered ? 'missed' : 'ended';
      await _client.from('call_logs').update({
        'status': finalStatus,
        'ended_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', call.id);

      try {
        await chatService.sendMessage(
          conversationId: call.conversationId,
          messageType: 'call',
          text: wasNeverAnswered
              ? (call.isVideo
                  ? 'Cevapsız görüntülü arama'
                  : 'Cevapsız sesli arama')
              : (call.isVideo ? 'Görüntülü arama' : 'Sesli arama'),
          customPayload: DecryptedPayload(
            text: wasNeverAnswered ? 'Cevapsız arama' : 'Arama tamamlandı',
            callIsVideo: call.isVideo,
            callStatus: finalStatus,
            callDurationSec: durationSec,
          ),
        );
      } catch (_) {}
    } else {
      await _client.from('call_logs').update({
        'participant_ids': remaining,
      }).eq('id', call.id);
    }

    await _teardownMediaAndRoom();
    await refreshCallHistory();
  }

  Future<void> _acquireLocalMedia({required bool video}) async {
    if (!_localRendererReady) {
      await localRenderer.initialize();
      _localRendererReady = true;
    }

    await _configureAudioRouting();

    final constraints = <String, dynamic>{
      'audio': {
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
      },
      'video': video
          ? {
              'facingMode': 'user',
              'width': {'ideal': 640},
              'height': {'ideal': 480},
              'frameRate': {'ideal': 24},
            }
          : false,
    };

    _localStream = await navigator.mediaDevices.getUserMedia(constraints);
    localRenderer.srcObject = _localStream;
    await Helper.setSpeakerphoneOn(_isSpeakerOn);
    notifyListeners();
  }

  Future<void> _joinSignalingRoom(String callId) async {
    final myId = _myId;
    if (myId == null) return;

    _joinRetryTimer?.cancel();
    await _roomChannel?.unsubscribe();

    final channel = _client.channel(
      'call-room:$callId',
      opts: const RealtimeChannelConfig(self: false),
    )
      ..onBroadcast(
        event: 'signal',
        callback: (payload) => unawaited(_handleSignal(payload)),
      )
      ..subscribe((status, [error]) {
        if (status == RealtimeSubscribeStatus.subscribed) {
          unawaited(_sendJoinBurst(myId));
        }
      });

    _roomChannel = channel;
  }

  Future<void> _sendJoinBurst(String myId) async {
    Future<void> sendJoin() async {
      await _roomChannel?.sendBroadcastMessage(
        event: 'signal',
        payload: {
          'type': 'join',
          'from': myId,
          'has_video': _isCameraOn,
        },
      );
    }

    await sendJoin();
    var attempts = 0;
    _joinRetryTimer?.cancel();
    _joinRetryTimer = Timer.periodic(const Duration(seconds: 2), (timer) {
      attempts++;
      if (_phase == CallPhase.idle ||
          _peerConnections.isNotEmpty ||
          attempts >= 6) {
        timer.cancel();
        return;
      }
      unawaited(sendJoin());
    });
  }

  Future<void> _handleSignal(Map<String, dynamic> rawPayload) async {
    final myId = _myId;
    if (myId == null) return;

    // Supabase Realtime v2 wraps broadcast data under the 'payload' key.
    final payload = rawPayload['payload'] is Map
        ? Map<String, dynamic>.from(rawPayload['payload'] as Map)
        : rawPayload;

    final type = payload['type'] as String?;
    final from = payload['from'] as String?;
    final to = payload['to'] as String?;

    if (from == null || from == myId) return;
    if (to != null && to != myId) return;

    if (_mediaInitFuture != null) {
      await _mediaInitFuture;
    }

    switch (type) {
      case 'join':
        _participantsInRoom.add(from);
        if (payload.containsKey('has_video')) {
          _remoteVideoFlags[from] = payload['has_video'] as bool? ?? false;
        }
        if (_phase == CallPhase.outgoing) {
          _phase = CallPhase.active;
          _startDurationTimer();
        }
        if (myId.compareTo(from) < 0) {
          if (!_peerConnections.containsKey(from)) {
            await _initiateOfferToPeer(from);
          }
        } else {
          await _roomChannel?.sendBroadcastMessage(
            event: 'signal',
            payload: {
              'type': 'peer-present',
              'from': myId,
              'to': from,
              'has_video': _isCameraOn,
            },
          );
        }
        notifyListeners();
        break;

      case 'peer-present':
        _participantsInRoom.add(from);
        if (payload.containsKey('has_video')) {
          _remoteVideoFlags[from] = payload['has_video'] as bool? ?? false;
        }
        if (_phase == CallPhase.outgoing) {
          _phase = CallPhase.active;
          _startDurationTimer();
        }
        if (myId.compareTo(from) < 0 &&
            !_peerConnections.containsKey(from)) {
          await _initiateOfferToPeer(from);
        }
        notifyListeners();
        break;

      case 'offer':
        _participantsInRoom.add(from);
        if (payload.containsKey('has_video')) {
          _remoteVideoFlags[from] = payload['has_video'] as bool? ?? false;
        }
        if (_phase == CallPhase.outgoing) {
          _phase = CallPhase.active;
          _startDurationTimer();
        }
        final sdp = payload['sdp'] as String?;
        if (sdp == null) return;
        final pc = await _ensurePeerConnection(from);
        await pc.setRemoteDescription(RTCSessionDescription(sdp, 'offer'));
        _remoteDescriptionSet[from] = true;
        await _flushPendingIceCandidates(from, pc);

        final answer = await pc.createAnswer({
          'offerToReceiveAudio': true,
          'offerToReceiveVideo': true,
        });
        await pc.setLocalDescription(answer);
        await _roomChannel?.sendBroadcastMessage(
          event: 'signal',
          payload: {
            'type': 'answer',
            'from': myId,
            'to': from,
            'sdp': answer.sdp,
            'has_video': _isCameraOn,
          },
        );
        notifyListeners();
        break;

      case 'answer':
        if (payload.containsKey('has_video')) {
          _remoteVideoFlags[from] = payload['has_video'] as bool? ?? false;
        }
        final sdp = payload['sdp'] as String?;
        final pc = _peerConnections[from];
        if (sdp != null && pc != null) {
          await pc.setRemoteDescription(RTCSessionDescription(sdp, 'answer'));
          _remoteDescriptionSet[from] = true;
          await _flushPendingIceCandidates(from, pc);
        }
        notifyListeners();
        break;

      case 'ice':
        final cand = payload['candidate'] as String?;
        final sdpMid = payload['sdpMid'] as String?;
        final sdpMLineIndex = (payload['sdpMLineIndex'] as num?)?.toInt();
        if (cand == null) return;
        final candidate = RTCIceCandidate(cand, sdpMid, sdpMLineIndex);
        final pc = _peerConnections[from];
        if (pc == null || _remoteDescriptionSet[from] != true) {
          _pendingIceCandidates.putIfAbsent(from, () => []).add(candidate);
        } else {
          await pc.addCandidate(candidate);
        }
        break;

      case 'media-state':
        _remoteVideoFlags[from] = payload['has_video'] as bool? ?? false;
        notifyListeners();
        break;

      case 'leave':
        await _removePeer(from);
        if (_participantsInRoom.length <= 1 && _activeCall != null) {
          if (_peerConnections.isEmpty) {
            await endCall();
          }
        }
        notifyListeners();
        break;
    }
  }

  Future<void> _flushPendingIceCandidates(
    String peerId,
    RTCPeerConnection pc,
  ) async {
    final queued = _pendingIceCandidates.remove(peerId);
    if (queued == null || queued.isEmpty) return;
    for (final c in queued) {
      try {
        await pc.addCandidate(c);
      } catch (_) {}
    }
  }

  Future<RTCVideoRenderer> _getOrCreateRenderer(String peerId) {
    final existing = _remoteRenderers[peerId];
    if (existing != null) return Future.value(existing);
    return _rendererInitFutures.putIfAbsent(peerId, () async {
      final r = RTCVideoRenderer();
      await r.initialize();
      _remoteRenderers[peerId] = r;
      return r;
    });
  }

  Future<RTCPeerConnection> _ensurePeerConnection(String peerId) async {
    final existing = _peerConnections[peerId];
    if (existing != null) return existing;

    final pc = await createPeerConnection({
      'iceServers': AppConfig.iceServers,
      'sdpSemantics': 'unified-plan',
      'iceCandidatePoolSize': 10,
    });

    final stream = _localStream;
    if (stream != null) {
      for (final track in stream.getTracks()) {
        await pc.addTrack(track, stream);
      }
    }

    pc.onIceCandidate = (RTCIceCandidate candidate) {
      if (candidate.candidate == null) return;
      unawaited(_roomChannel?.sendBroadcastMessage(
        event: 'signal',
        payload: {
          'type': 'ice',
          'from': _myId,
          'to': peerId,
          'candidate': candidate.candidate,
          'sdpMid': candidate.sdpMid,
          'sdpMLineIndex': candidate.sdpMLineIndex,
        },
      ));
    };

    pc.onIceConnectionState = (RTCIceConnectionState state) {
      if (state == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          state == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        _callStatusNote = null;
        unawaited(_configureAudioRouting());
        notifyListeners();
      } else if (state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
        _callStatusNote =
            'Ağ bağlantısı kurulamadı. Farklı ağlar (4G/Wi-Fi) için Sunucu Ayarları\'ndan ücretsiz TURN sunucusu ekleyin.';
        notifyListeners();
      }
    };

    pc.onTrack = (RTCTrackEvent event) async {
      MediaStream remoteStream;
      if (event.streams.isNotEmpty) {
        remoteStream = event.streams.first;
      } else {
        remoteStream = _remoteStreams[peerId] ??
            await createLocalMediaStream('remote_$peerId');
        await remoteStream.addTrack(event.track);
      }

      event.track.enabled = true;
      if (event.track.kind == 'video') {
        _remoteVideoFlags.putIfAbsent(peerId, () => true);
      }

      _remoteStreams[peerId] = remoteStream;
      final renderer = await _getOrCreateRenderer(peerId);
      renderer.srcObject = remoteStream;
      notifyListeners();
    };

    _peerConnections[peerId] = pc;
    return pc;
  }

  Future<void> _initiateOfferToPeer(String peerId) async {
    final myId = _myId;
    if (myId == null) return;
    final pc = await _ensurePeerConnection(peerId);
    final offer = await pc.createOffer({
      'offerToReceiveAudio': true,
      'offerToReceiveVideo': true,
    });
    await pc.setLocalDescription(offer);
    await _roomChannel?.sendBroadcastMessage(
      event: 'signal',
      payload: {
        'type': 'offer',
        'from': myId,
        'to': peerId,
        'sdp': offer.sdp,
        'has_video': _isCameraOn,
      },
    );
  }

  Future<void> _removePeer(String peerId) async {
    _participantsInRoom.remove(peerId);
    _remoteVideoFlags.remove(peerId);
    _remoteDescriptionSet.remove(peerId);
    _pendingIceCandidates.remove(peerId);
    _rendererInitFutures.remove(peerId);
    final pc = _peerConnections.remove(peerId);
    await pc?.close();
    final stream = _remoteStreams.remove(peerId);
    await stream?.dispose();
    final renderer = _remoteRenderers.remove(peerId);
    await renderer?.dispose();
  }

  void toggleMute() {
    _isMuted = !_isMuted;
    final audioTracks = _localStream?.getAudioTracks() ?? const [];
    for (final t in audioTracks) {
      t.enabled = !_isMuted;
    }
    notifyListeners();
  }

  Future<void> toggleCamera() async {
    final activeVideoCount = _remoteVideoFlags.values.where((v) => v).length +
        (_isCameraOn ? 1 : 0);
    if (!_isCameraOn && activeVideoCount >= maxVideoParticipants) {
      _callStatusNote =
          'Grup aramasında en fazla 6 kişi aynı anda kamera açabilir (10 kişiye kadar sesli).';
      notifyListeners();
      return;
    }

    final videoTracks = _localStream?.getVideoTracks() ?? const [];
    if (videoTracks.isNotEmpty) {
      _isCameraOn = !_isCameraOn;
      for (final t in videoTracks) {
        t.enabled = _isCameraOn;
      }
    } else if (!_isCameraOn) {
      final ok = await _ensurePermissions(needVideo: true);
      if (!ok) return;
      final vidStream = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': {
          'facingMode': 'user',
          'width': {'ideal': 640},
          'height': {'ideal': 480},
        },
      });
      final newTrack = vidStream.getVideoTracks().first;
      await _localStream?.addTrack(newTrack);
      localRenderer.srcObject = _localStream;
      _isCameraOn = true;
      _isVideoCall = true;
      for (final entry in _peerConnections.entries) {
        await entry.value.addTrack(newTrack, _localStream!);
        // Renegotiate so remote peer receives newly added video track
        await _initiateOfferToPeer(entry.key);
      }
    }

    await _roomChannel?.sendBroadcastMessage(
      event: 'signal',
      payload: {
        'type': 'media-state',
        'from': _myId,
        'has_video': _isCameraOn,
      },
    );
    notifyListeners();
  }

  Future<void> switchCamera() async {
    final videoTracks = _localStream?.getVideoTracks() ?? const [];
    if (videoTracks.isNotEmpty) {
      await Helper.switchCamera(videoTracks.first);
    }
  }

  Future<void> toggleSpeaker() async {
    _isSpeakerOn = !_isSpeakerOn;
    await _configureAudioRouting();
    notifyListeners();
  }

  void _startDurationTimer() {
    _connectedAt ??= DateTime.now();
    _durationTimer?.cancel();
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_connectedAt != null) {
        _callDuration = DateTime.now().difference(_connectedAt!);
        notifyListeners();
      }
    });
  }

  Future<void> _teardownMediaAndRoom() async {
    _durationTimer?.cancel();
    _durationTimer = null;
    _joinRetryTimer?.cancel();
    _joinRetryTimer = null;
    _connectedAt = null;
    _mediaInitFuture = null;
    _callDuration = Duration.zero;
    _phase = CallPhase.idle;
    _activeCall = null;
    _callStatusNote = null;
    _participantsInRoom.clear();
    _remoteVideoFlags.clear();
    _remoteDescriptionSet.clear();
    _pendingIceCandidates.clear();
    _rendererInitFutures.clear();

    await _roomChannel?.unsubscribe();
    _roomChannel = null;

    for (final pc in _peerConnections.values) {
      await pc.close();
    }
    _peerConnections.clear();

    for (final s in _remoteStreams.values) {
      await s.dispose();
    }
    _remoteStreams.clear();

    for (final r in _remoteRenderers.values) {
      await r.dispose();
    }
    _remoteRenderers.clear();

    if (_localStream != null) {
      for (final t in _localStream!.getTracks()) {
        await t.stop();
      }
      await _localStream!.dispose();
      _localStream = null;
    }
    if (_localRendererReady) {
      localRenderer.srcObject = null;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _callLogsChannel?.unsubscribe();
    unawaited(_teardownMediaAndRoom());
    if (_localRendererReady) {
      unawaited(localRenderer.dispose());
    }
    super.dispose();
  }
}
