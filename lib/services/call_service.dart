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
  RealtimeChannel? _signalsChannel;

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
  Timer? _signalPollTimer;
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
  final Map<String, String> _peerIceState = {};
  final Set<String> _participantsInRoom = {};
  final Set<String> _processedSignalIds = {};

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
  Map<String, String> get peerIceState => _peerIceState;
  Set<String> get participantsInRoom => _participantsInRoom;

  String? get _myId => authService.currentProfile?.id;

  CallLogItem? activeCallForConversation(String conversationId) {
    for (final c in _callHistory) {
      if (c.conversationId == conversationId &&
          (c.status == 'ringing' || c.status == 'active') &&
          _activeCall?.id != c.id) {
        return c;
      }
    }
    return null;
  }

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
    _callHistory = [log, ..._callHistory.where((c) => c.id != log.id)];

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
    } else {
      _callHistory = [updated, ..._callHistory];
    }

    if (_incomingCall?.id == updated.id) {
      _incomingCall = updated;
      if (updated.status == 'ended' ||
          updated.status == 'missed' ||
          updated.status == 'declined') {
        _incomingCall = null;
        if (_phase == CallPhase.incoming) {
          _phase = CallPhase.idle;
        }
      }
    }

    if (_activeCall?.id == updated.id) {
      _activeCall = updated;
      if (updated.status == 'active') {
        if (_phase == CallPhase.outgoing) {
          _phase = CallPhase.active;
          _startDurationTimer();
        }
        // Always sync all participants from DB into room set (3+ participants)
        _participantsInRoom.addAll(updated.participantIds);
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
    if (kIsWeb) return true;
    final perms = <Permission>[Permission.microphone];
    if (needVideo) perms.add(Permission.camera);
    final statuses = await perms.request();
    final micOk = statuses[Permission.microphone]?.isGranted ?? false;
    final camOk = !needVideo || (statuses[Permission.camera]?.isGranted ?? false);
    return micOk && camOk;
  }

  Future<void> _configureAudioRouting() async {
    if (kIsWeb) return;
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

    for (final conv in chatService.conversations) {
      if (conv.id == conversationId && !conv.isGroup) {
        final peer = conv.peerProfile(myId);
        if (peer != null && chatService.isDmBlocked(peer.id)) {
          _callStatusNote = chatService.isBlockedByMe(peer.id)
              ? 'Engellediğiniz kişiyi arayamazsınız.'
              : 'Bu kişi sizi engellediği için arama başlatılamıyor.';
          notifyListeners();
          return;
        }
        break;
      }
    }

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

    await _joinSignalingRoom(call.id, call.conversationId);
    notifyListeners();
  }

  /// Accepts an incoming call or joins an ongoing group call atomically.
  Future<void> acceptIncomingCall() async {
    final call = _incomingCall;
    if (call == null) return;
    await joinExistingCall(call);
  }

  Future<void> joinExistingCall(CallLogItem call) async {
    final myId = _myId;
    if (myId == null) return;

    // Atomically join on server so concurrent group accepts never overwrite each other
    final joinedRaw = await _client.rpc<dynamic>(
      'join_call',
      params: {'p_call_id': call.id},
    );
    final joinedMap = joinedRaw is List
        ? Map<String, dynamic>.from(joinedRaw.first as Map)
        : Map<String, dynamic>.from(joinedRaw as Map);
    final joinedCall = CallLogItem.fromMap(joinedMap);

    if (joinedCall.participantIds.length > maxTotalParticipants) {
      _callStatusNote = 'Bu arama maksimum 10 katılımcı sınırına ulaştı.';
      await _client.rpc('leave_call', params: {
        'p_call_id': joinedCall.id,
        'p_final_status': 'ended',
      });
      await declineIncomingCall();
      return;
    }

    var useVideo = joinedCall.isVideo;
    if (useVideo && joinedCall.participantIds.length > maxVideoParticipants) {
      useVideo = false;
      _callStatusNote =
          '6 görüntülü katılımcı sınırına ulaşıldığı için sesli olarak katıldınız.';
    } else {
      _callStatusNote = null;
    }

    final granted = await _ensurePermissions(needVideo: useVideo);
    if (!granted) {
      await _client.rpc('leave_call', params: {
        'p_call_id': joinedCall.id,
        'p_final_status': 'ended',
      });
      await declineIncomingCall();
      return;
    }

    _incomingCall = null;
    _activeCall = joinedCall;
    _isVideoCall = joinedCall.isVideo;
    _isCameraOn = useVideo;
    _isMuted = false;
    _isSpeakerOn = useVideo;
    _phase = CallPhase.active;
    _participantsInRoom
      ..clear()
      ..addAll(joinedCall.participantIds);
    _startDurationTimer();
    notifyListeners();

    _mediaInitFuture = _acquireLocalMedia(video: useVideo);
    await _mediaInitFuture;

    await _joinSignalingRoom(joinedCall.id, joinedCall.conversationId);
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
        await _client.rpc<dynamic>(
          'decline_call',
          params: {'p_call_id': call.id},
        );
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

    final wasNeverAnswered =
        _phase == CallPhase.outgoing && _participantsInRoom.length <= 1;
    final durationSec = _callDuration.inSeconds;

    try {
      await _sendSignal(
        callId: call.id,
        conversationId: call.conversationId,
        signalType: 'leave',
        payload: {'has_video': false},
      );
    } catch (_) {}

    final finalStatus = wasNeverAnswered ? 'missed' : 'ended';
    CallLogItem? updatedAfterLeave;
    try {
      final res = await _client.rpc<dynamic>(
        'leave_call',
        params: {
          'p_call_id': call.id,
          'p_final_status': finalStatus,
        },
      );
      if (res is Map) {
        updatedAfterLeave = CallLogItem.fromMap(Map<String, dynamic>.from(res));
      } else if (res is List && res.isNotEmpty && res.first is Map) {
        updatedAfterLeave =
            CallLogItem.fromMap(Map<String, dynamic>.from(res.first as Map));
      }
    } catch (_) {}

    if (updatedAfterLeave != null &&
        (updatedAfterLeave.status == 'ended' ||
            updatedAfterLeave.status == 'missed')) {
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

  Future<void> _sendSignal({
    required String callId,
    required String conversationId,
    required String signalType,
    String? recipientId,
    Map<String, dynamic> payload = const {},
  }) async {
    final myId = _myId;
    if (myId == null) return;
    await _client.from('call_signals').insert({
      'call_id': callId,
      'conversation_id': conversationId,
      'sender_id': myId,
      'recipient_id': recipientId,
      'signal_type': signalType,
      'payload': payload,
    });
  }

  Future<void> _joinSignalingRoom(String callId, String conversationId) async {
    final myId = _myId;
    if (myId == null) return;

    _signalPollTimer?.cancel();
    await _signalsChannel?.unsubscribe();

    _signalsChannel = _client.channel('call-signals:$callId')
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'call_signals',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'call_id',
          value: callId,
        ),
        callback: (payload) => unawaited(_handleSignalRow(payload.newRecord)),
      )
      ..subscribe();

    // Catch any signals already written before our subscription became active
    await _fetchBacklogSignals(callId);

    // Announce our presence reliably in Postgres
    await _sendSignal(
      callId: callId,
      conversationId: conversationId,
      signalType: 'join',
      payload: {'has_video': _isCameraOn},
    );

    // Safety poll for the first 10 seconds in case a WebSocket frame was delayed
    var polls = 0;
    _signalPollTimer = Timer.periodic(const Duration(seconds: 2), (t) {
      polls++;
      if (_phase == CallPhase.idle || polls >= 5) {
        t.cancel();
        return;
      }
      unawaited(_fetchBacklogSignals(callId));
    });
  }

  Future<void> _fetchBacklogSignals(String callId) async {
    try {
      final rows = await _client
          .from('call_signals')
          .select()
          .eq('call_id', callId)
          .order('created_at', ascending: true);
      for (final row in rows) {
        await _handleSignalRow(row);
      }
    } catch (_) {}
  }

  Future<void> _handleSignalRow(Map<String, dynamic> row) async {
    final myId = _myId;
    final call = _activeCall;
    if (myId == null || call == null || row.isEmpty) return;

    final signalId = row['id'] as String?;
    if (signalId == null || !_processedSignalIds.add(signalId)) return;

    final type = row['signal_type'] as String?;
    final from = row['sender_id'] as String?;
    final to = row['recipient_id'] as String?;
    final payloadRaw = row['payload'];
    final payload = payloadRaw is Map
        ? Map<String, dynamic>.from(payloadRaw)
        : <String, dynamic>{};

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
          await _sendSignal(
            callId: call.id,
            conversationId: call.conversationId,
            signalType: 'peer-present',
            recipientId: from,
            payload: {'has_video': _isCameraOn},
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
        await _sendSignal(
          callId: call.id,
          conversationId: call.conversationId,
          signalType: 'answer',
          recipientId: from,
          payload: {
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
      final call = _activeCall;
      if (candidate.candidate == null || call == null) return;
      unawaited(_sendSignal(
        callId: call.id,
        conversationId: call.conversationId,
        signalType: 'ice',
        recipientId: peerId,
        payload: {
          'candidate': candidate.candidate,
          'sdpMid': candidate.sdpMid,
          'sdpMLineIndex': candidate.sdpMLineIndex,
        },
      ));
    };

    pc.onIceConnectionState = (RTCIceConnectionState state) {
      if (state == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          state == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        _peerIceState[peerId] = 'connected';
        _callStatusNote = null;
        unawaited(_configureAudioRouting());
        notifyListeners();
      } else if (state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
        _peerIceState[peerId] = 'failed';
        _callStatusNote =
            'Ağ bağlantısı kurulamadı. Farklı ağlar (4G/Wi-Fi) için Sunucu Ayarları\'ndan ücretsiz TURN sunucusu ekleyin.';
        notifyListeners();
      } else if (state == RTCIceConnectionState.RTCIceConnectionStateChecking) {
        _peerIceState[peerId] = 'checking';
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
      for (final t in remoteStream.getAudioTracks()) {
        t.enabled = true;
      }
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
    final call = _activeCall;
    if (call == null) return;
    final pc = await _ensurePeerConnection(peerId);
    final offer = await pc.createOffer({
      'offerToReceiveAudio': true,
      'offerToReceiveVideo': true,
    });
    await pc.setLocalDescription(offer);
    await _sendSignal(
      callId: call.id,
      conversationId: call.conversationId,
      signalType: 'offer',
      recipientId: peerId,
      payload: {
        'sdp': offer.sdp,
        'has_video': _isCameraOn,
      },
    );
  }

  Future<void> _removePeer(String peerId) async {
    _participantsInRoom.remove(peerId);
    _remoteVideoFlags.remove(peerId);
    _peerIceState.remove(peerId);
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
        await _initiateOfferToPeer(entry.key);
      }
    }

    final call = _activeCall;
    if (call != null) {
      await _sendSignal(
        callId: call.id,
        conversationId: call.conversationId,
        signalType: 'media-state',
        payload: {'has_video': _isCameraOn},
      );
    }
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
    _signalPollTimer?.cancel();
    _signalPollTimer = null;
    _connectedAt = null;
    _mediaInitFuture = null;
    _callDuration = Duration.zero;
    _phase = CallPhase.idle;
    _activeCall = null;
    _callStatusNote = null;
    _participantsInRoom.clear();
    _remoteVideoFlags.clear();
    _peerIceState.clear();
    _remoteDescriptionSet.clear();
    _pendingIceCandidates.clear();
    _rendererInitFutures.clear();
    _processedSignalIds.clear();

    await _signalsChannel?.unsubscribe();
    _signalsChannel = null;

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
