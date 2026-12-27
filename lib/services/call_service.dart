import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_config.dart';
import '../models/models.dart';
import 'auth_service.dart';
import 'chat_service.dart';
import 'notification_service.dart';
import 'screen_share_helper.dart';
import 'web_bridge.dart';

enum CallPhase { idle, outgoing, incoming, active, ended }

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
  String? _outgoingConversationId;
  String? _endedConversationId;
  String? _endedStatusText;
  Timer? _endedDismissTimer;
  List<CallLogItem> _callHistory = [];

  bool _isVideoCall = false;
  bool _isMuted = false;
  bool _isCameraOn = false;
  bool _isSpeakerOn = false;
  bool _isScreenSharing = false;
  bool _cameraWasOnBeforeScreenShare = false;
  MediaStream? _screenStream;
  bool _hasCamera = true;
  int _cameraCount = 1;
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
  final Map<String, bool> _remoteScreenShareFlags = {};
  final Map<String, bool> _remoteDescriptionSet = {};
  final Map<String, List<RTCIceCandidate>> _pendingIceCandidates = {};
  final Map<String, String> _peerIceState = {};
  final Set<String> _participantsInRoom = {};
  final Set<String> _processedSignalIds = {};

  CallPhase get phase => _phase;
  CallLogItem? get activeCall => _activeCall;
  CallLogItem? get incomingCall => _incomingCall;
  String? get activeConversationId =>
      _activeCall?.conversationId ??
      _incomingCall?.conversationId ??
      _outgoingConversationId ??
      _endedConversationId;
  String? get endedStatusText => _endedStatusText;
  List<CallLogItem> get callHistory => _callHistory;
  bool get isVideoCall => _isVideoCall;
  bool get isMuted => _isMuted;
  bool get isCameraOn => _isCameraOn;
  bool get isSpeakerOn => _isSpeakerOn;
  bool get isScreenSharing => _isScreenSharing;
  bool get hasCamera => _hasCamera;
  bool get canSwitchCamera => _cameraCount > 1;
  String? get callStatusNote => _callStatusNote;
  Duration get callDuration => _callDuration;
  Map<String, RTCVideoRenderer> get remoteRenderers => _remoteRenderers;
  Map<String, bool> get remoteVideoFlags => _remoteVideoFlags;
  Map<String, bool> get remoteScreenShareFlags => _remoteScreenShareFlags;
  Map<String, String> get peerIceState => _peerIceState;
  Set<String> get participantsInRoom => _participantsInRoom;

  void dismissEndedCall() {
    _endedDismissTimer?.cancel();
    _endedDismissTimer = null;
    if (_phase != CallPhase.ended &&
        _endedConversationId == null &&
        _endedStatusText == null) {
      return;
    }
    _endedConversationId = null;
    _endedStatusText = null;
    if (_phase == CallPhase.ended) {
      _phase = CallPhase.idle;
    }
    notifyListeners();
  }

  Future<void> _enterEndedState({
    required String? conversationId,
    String text = 'Arama sona erdi',
    Duration dismissAfter = const Duration(milliseconds: 2200),
  }) async {
    if (_phase == CallPhase.ended) return;
    _endedDismissTimer?.cancel();
    await _teardownMediaAndRoom(
      nextPhase: CallPhase.ended,
      endedConversationId: conversationId,
      endedStatusText: text,
    );
    _endedDismissTimer = Timer(dismissAfter, dismissEndedCall);
  }

  void clearStatusNote() {
    if (_callStatusNote == null) return;
    _callStatusNote = null;
    notifyListeners();
  }

  Future<void> refreshMediaDevices() async {
    try {
      final devices = await navigator.mediaDevices.enumerateDevices();
      final videoCount =
          devices.where((d) => d.kind == 'videoinput').length;
      final permissionGranted =
          devices.any((d) => d.label.trim().isNotEmpty);
      if (videoCount > 0) {
        if (_cameraCount != videoCount || !_hasCamera) {
          _cameraCount = videoCount;
          _hasCamera = true;
          notifyListeners();
        }
      } else if (!kIsWeb || permissionGranted) {
        if (_cameraCount != 0 || _hasCamera) {
          _cameraCount = 0;
          _hasCamera = false;
          notifyListeners();
        }
      }
    } catch (_) {
      // Keep safe defaults if enumerateDevices is unavailable.
    }
  }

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
    await refreshMediaDevices();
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

      if (_phase == CallPhase.idle) {
        final now = DateTime.now();
        for (final c in _callHistory) {
          if (c.status == 'ringing' &&
              c.initiatorId != myId &&
              now.difference(c.startedAt).inSeconds.abs() <= 65) {
            _incomingCall = c;
            _phase = CallPhase.incoming;
            _isVideoCall = c.isVideo;
            break;
          }
        }
      }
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
        if (_phase != CallPhase.ended) {
          unawaited(_enterEndedState(conversationId: updated.conversationId));
        }
      } else if (updated.status == 'active' &&
          _phase == CallPhase.active &&
          _myId != null &&
          updated.participantIds.where((id) => id != _myId).isEmpty &&
          _participantsInRoom.any((id) => id != _myId)) {
        unawaited(_enterEndedState(conversationId: updated.conversationId));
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
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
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
    } catch (_) {}
  }

  /// Starts an outgoing 1-to-1 or group call (up to 6 video, up to 10 audio).
  Future<void> startCall({
    required String conversationId,
    required bool isVideo,
  }) async {
    if (_phase == CallPhase.ended) {
      dismissEndedCall();
    }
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

    var effectiveVideo = isVideo;
    String? initialNote;
    if (effectiveVideo && !_hasCamera) {
      effectiveVideo = false;
      initialNote =
          'Bu cihazda kamera bulunamadığı için sesli arama başlatıldı.';
    }

    final granted = await _ensurePermissions(needVideo: effectiveVideo);
    if (!granted) {
      _callStatusNote = 'Mikrofon veya kamera izni verilmedi.';
      notifyListeners();
      return;
    }

    _callStatusNote = initialNote;
    _outgoingConversationId = conversationId;
    _isVideoCall = effectiveVideo;
    _isCameraOn = effectiveVideo;
    _isMuted = false;
    _isSpeakerOn = effectiveVideo;
    _phase = CallPhase.outgoing;
    notifyListeners();

    try {
      try {
        _mediaInitFuture = _acquireLocalMedia(video: effectiveVideo);
        await _mediaInitFuture;
      } catch (_) {
        if (effectiveVideo) {
          await refreshMediaDevices();
          effectiveVideo = false;
          _isVideoCall = false;
          _isCameraOn = false;
          _isSpeakerOn = false;
          _callStatusNote = 'Kamera açılamadığı için sesli aramaya geçildi.';
          notifyListeners();
          _mediaInitFuture = _acquireLocalMedia(video: false);
          await _mediaInitFuture;
        } else {
          rethrow;
        }
      }
    } catch (e) {
      final clean = e
          .toString()
          .replaceFirst(RegExp(r'^Bad state:\s*'), '')
          .replaceFirst(RegExp(r'^Exception:\s*'), '')
          .trim();
      _callStatusNote = clean.isNotEmpty
          ? clean
          : 'Mikrofon bulunamadı veya tarayıcı izni verilmedi.';
      await _teardownMediaAndRoom(preserveNote: true);
      return;
    }

    try {
      final row = await _client
          .from('call_logs')
          .insert({
            'conversation_id': conversationId,
            'initiator_id': myId,
            'is_video': effectiveVideo,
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
    } catch (e) {
      _callStatusNote = 'Arama başlatılamadı: $e';
      await _teardownMediaAndRoom(preserveNote: true);
    }
  }

  /// Accepts an incoming call or joins an ongoing group call atomically.
  Future<void> acceptIncomingCall() async {
    final call = _incomingCall;
    if (call == null) return;
    await joinExistingCall(call);
  }

  Future<void> joinExistingCall(CallLogItem call) async {
    if (_phase == CallPhase.ended) {
      dismissEndedCall();
    }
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
    if (useVideo && !_hasCamera) {
      useVideo = false;
      _callStatusNote = 'Kamera bulunamadığı için sesli olarak katıldınız.';
    } else if (useVideo &&
        joinedCall.participantIds.length > maxVideoParticipants) {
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
    _outgoingConversationId = joinedCall.conversationId;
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

    try {
      try {
        _mediaInitFuture = _acquireLocalMedia(video: useVideo);
        await _mediaInitFuture;
      } catch (_) {
        if (useVideo) {
          await refreshMediaDevices();
          useVideo = false;
          _isCameraOn = false;
          _isSpeakerOn = false;
          _callStatusNote = 'Kamera açılamadığı için sesli olarak katıldınız.';
          notifyListeners();
          _mediaInitFuture = _acquireLocalMedia(video: false);
          await _mediaInitFuture;
        } else {
          rethrow;
        }
      }

      await _joinSignalingRoom(joinedCall.id, joinedCall.conversationId);
      notifyListeners();
    } catch (e) {
      try {
        await _client.rpc('leave_call', params: {
          'p_call_id': joinedCall.id,
          'p_final_status': 'ended',
        });
      } catch (_) {}
      final clean = e
          .toString()
          .replaceFirst(RegExp(r'^Bad state:\s*'), '')
          .replaceFirst(RegExp(r'^Exception:\s*'), '')
          .trim();
      _callStatusNote = clean.isNotEmpty
          ? clean
          : 'Mikrofon bulunamadı veya tarayıcı izni verilmedi.';
      await _teardownMediaAndRoom(preserveNote: true);
    }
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

    await _enterEndedState(
      conversationId: call.conversationId,
      dismissAfter: const Duration(milliseconds: 1200),
    );
    await refreshCallHistory();
  }

  static Map<String, dynamic> _buildVideoConstraints({required bool hd}) {
    if (!hd) {
      return const <String, dynamic>{
        'facingMode': 'user',
        'width': <String, dynamic>{'ideal': 640},
        'height': <String, dynamic>{'ideal': 480},
        'frameRate': <String, dynamic>{'ideal': 24},
      };
    }
    if (kIsWeb) {
      return const <String, dynamic>{
        'facingMode': 'user',
        'width': <String, dynamic>{'ideal': 1280, 'min': 640},
        'height': <String, dynamic>{'ideal': 720, 'min': 360},
        'frameRate': <String, dynamic>{'ideal': 30, 'min': 20},
      };
    }
    return const <String, dynamic>{
      'facingMode': 'user',
      'width': <String, dynamic>{'ideal': 1280},
      'height': <String, dynamic>{'ideal': 720},
      'frameRate': <String, dynamic>{'ideal': 30},
    };
  }

  /// Raises SDP video bitrate hints (`b=AS:` + `x-google-*`) inside the `m=video` section
  /// without altering `m=audio` or RTX payload lines (`apt=`).
  @visibleForTesting
  static String boostVideoSdpBitrate(
    String sdp, {
    required bool isGroup,
  }) {
    final eol = sdp.contains('\r\n') ? '\r\n' : '\n';
    final lines = sdp.split(RegExp(r'\r?\n'));
    final maxKbps = isGroup ? 1000 : 2500;
    final startKbps = isGroup ? 600 : 1200;
    final minKbps = isGroup ? 200 : 450;

    final out = <String>[];
    var inVideo = false;
    var insertedBand = false;

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.startsWith('m=')) {
        inVideo = line.startsWith('m=video ');
        insertedBand = false;
        out.add(line);
        continue;
      }

      if (!inVideo) {
        out.add(line);
        continue;
      }

      if (line.startsWith('b=AS:')) {
        if (!insertedBand) {
          out.add('b=AS:$maxKbps');
          insertedBand = true;
        }
        continue;
      }

      if (line.startsWith('c=')) {
        out.add(line);
        if (!insertedBand) {
          out.add('b=AS:$maxKbps');
          insertedBand = true;
        }
        continue;
      }

      if (line.startsWith('a=fmtp:') &&
          !line.contains('apt=') &&
          !line.contains('x-google-start-bitrate')) {
        final suffix =
            'x-google-start-bitrate=$startKbps;x-google-min-bitrate=$minKbps;x-google-max-bitrate=$maxKbps';
        final sep = line.contains('=') || line.contains(';') ? ';' : ' ';
        final cleanLine =
            line.endsWith(';') ? line.substring(0, line.length - 1) : line;
        out.add('$cleanLine$sep$suffix');
        continue;
      }

      out.add(line);
    }

    return out.join(eol);
  }

  Future<void> _acquireLocalMedia({required bool video}) async {
    if (!_localRendererReady) {
      await localRenderer.initialize();
      _localRendererReady = true;
    }

    await _configureAudioRouting();

    final audioConstraints = <String, dynamic>{
      'echoCancellation': true,
      'noiseSuppression': true,
      'autoGainControl': true,
    };

    if (video) {
      try {
        _localStream = await navigator.mediaDevices.getUserMedia({
          'audio': audioConstraints,
          'video': _buildVideoConstraints(hd: true),
        });
      } catch (_) {
        try {
          _localStream = await navigator.mediaDevices.getUserMedia({
            'audio': audioConstraints,
            'video': _buildVideoConstraints(hd: false),
          });
        } catch (_) {
          try {
            _localStream = await navigator.mediaDevices.getUserMedia({
              'audio': true,
              'video': true,
            });
          } catch (_) {
            try {
              _localStream = await navigator.mediaDevices.getUserMedia({
                'audio': false,
                'video': true,
              });
              _isMuted = true;
              _callStatusNote =
                  'Mikrofon bulunamadı; yalnızca kamera ile bağlanıldı.';
            } catch (e) {
              _handleMediaAcquireError(e);
            }
          }
        }
      }
    } else {
      try {
        _localStream = await navigator.mediaDevices.getUserMedia({
          'audio': audioConstraints,
          'video': false,
        });
      } catch (_) {
        try {
          _localStream = await navigator.mediaDevices.getUserMedia({
            'audio': true,
            'video': false,
          });
        } catch (e) {
          _handleMediaAcquireError(e);
        }
      }
    }

    if ((_localStream?.getVideoTracks().isNotEmpty ?? false)) {
      localRenderer.srcObject = _localStream;
    } else {
      localRenderer.srcObject = null;
    }
    unawaited(refreshMediaDevices());
    notifyListeners();
  }

  void _handleMediaAcquireError(Object error) {
    final lower = error.toString().toLowerCase();
    if (lower.contains('notfounderror') ||
        lower.contains('devicesnotfound') ||
        lower.contains('requested device not found')) {
      // Allow listen-only mode on PCs without a physical microphone.
      _localStream = null;
      _isMuted = true;
      _isCameraOn = false;
      _callStatusNote =
          'Mikrofon bulunamadı — yalnızca dinleme modunda bağlanılıyor.';
      return;
    }
    if (lower.contains('notallowederror') ||
        lower.contains('permissiondenied') ||
        lower.contains('permission dismissed')) {
      throw StateError(
        'Tarayıcı mikrofon iznini engelledi. Adres çubuğundaki kilit/mikrofon simgesinden izin verip tekrar deneyin.',
      );
    }
    if (lower.contains('notreadableerror') ||
        lower.contains('trackstarterror')) {
      throw StateError(
        'Mikrofon başka bir uygulama (ör. OBS veya başka sekme) tarafından kullanılıyor.',
      );
    }
    throw StateError('Mikrofon başlatılamadı: $error');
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

    // Keep polling throughout outgoing/active call in case a WebSocket frame is missed
    _signalPollTimer =
        Timer.periodic(const Duration(milliseconds: 2500), (t) {
      if (_phase != CallPhase.outgoing && _phase != CallPhase.active) {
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

        final rawAnswer = await pc.createAnswer({
          'offerToReceiveAudio': true,
          'offerToReceiveVideo': true,
        });
        final isGroup =
            _peerConnections.length > 1 || _participantsInRoom.length > 2;
        final boostedSdp = rawAnswer.sdp != null
            ? boostVideoSdpBitrate(rawAnswer.sdp!, isGroup: isGroup)
            : null;
        var answer = boostedSdp != null
            ? RTCSessionDescription(boostedSdp, rawAnswer.type)
            : rawAnswer;
        try {
          await pc.setLocalDescription(answer);
        } catch (_) {
          answer = rawAnswer;
          await pc.setLocalDescription(rawAnswer);
        }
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
        unawaited(_refreshAllVideoSenderQualities());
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
        _remoteScreenShareFlags[from] =
            payload['is_screen_share'] as bool? ?? false;
        notifyListeners();
        break;

      case 'leave':
        await _removePeer(from);
        if (_phase == CallPhase.active &&
            _participantsInRoom.where((id) => id != myId).isEmpty &&
            _peerConnections.isEmpty) {
          try {
            await _client.rpc<dynamic>(
              'leave_call',
              params: {
                'p_call_id': call.id,
                'p_final_status': 'ended',
              },
            );
          } catch (_) {}
          await _enterEndedState(conversationId: call.conversationId);
        } else {
          unawaited(_refreshAllVideoSenderQualities());
          notifyListeners();
        }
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
    final screenStream = _isScreenSharing ? _screenStream : null;
    if (screenStream != null) {
      if (stream != null) {
        for (final track in stream.getAudioTracks()) {
          await pc.addTrack(track, stream);
        }
      }
      for (final track in screenStream.getVideoTracks()) {
        await pc.addTrack(track, screenStream);
      }
      await _applyVideoSenderQuality(pc);
    } else if (stream != null) {
      for (final track in stream.getTracks()) {
        await pc.addTrack(track, stream);
      }
      await _applyVideoSenderQuality(pc);
    } else {
      // Listen-only mode (no mic/camera on PC): ensure SDP still receives media.
      await pc.addTransceiver(
        kind: RTCRtpMediaType.RTCRtpMediaTypeAudio,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
      );
      if (_isVideoCall) {
        await pc.addTransceiver(
          kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
          init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
        );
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
        unawaited(_applyVideoSenderQuality(pc));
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
      if (_remoteStreams[peerId] != null) {
        remoteStream = _remoteStreams[peerId]!;
      } else if (event.streams.isNotEmpty) {
        remoteStream = event.streams.first;
      } else {
        remoteStream = await createLocalMediaStream('remote_$peerId');
      }

      final existingIds = remoteStream
          .getTracks()
          .map((t) => t.id)
          .whereType<String>()
          .toSet();
      if (event.track.id == null || !existingIds.contains(event.track.id)) {
        try {
          await remoteStream.addTrack(event.track);
        } catch (_) {}
      }

      event.track.enabled = true;
      for (final t in remoteStream.getAudioTracks()) {
        t.enabled = true;
      }
      if (event.track.kind == 'video') {
        _remoteVideoFlags[peerId] = true;
      }

      _remoteStreams[peerId] = remoteStream;
      final renderer = await _getOrCreateRenderer(peerId);
      renderer.srcObject = remoteStream;
      resumeWebMediaPlayback();
      notifyListeners();
    };

    _peerConnections[peerId] = pc;
    return pc;
  }

  Future<void> _applyVideoSenderQuality(RTCPeerConnection pc) async {
    try {
      final isGroup =
          _peerConnections.length > 1 || _participantsInRoom.length > 2;
      final senders = await pc.getSenders();
      for (final sender in senders) {
        if (sender.track?.kind != 'video') continue;
        final params = sender.parameters;
        params.degradationPreference = isGroup
            ? RTCDegradationPreference.BALANCED
            : RTCDegradationPreference.MAINTAIN_RESOLUTION;
        final encodings = (params.encodings != null && params.encodings!.isNotEmpty)
            ? params.encodings!
            : [RTCRtpEncoding()];
        for (final enc in encodings) {
          enc.maxBitrate = isGroup ? 1000000 : 2500000;
          enc.minBitrate = isGroup ? 200000 : 450000;
          enc.maxFramerate = isGroup ? 24 : 30;
          enc.scaleResolutionDownBy = 1.0;
          enc.priority = RTCPriorityType.high;
          enc.networkPriority = RTCPriorityType.high;
        }
        params.encodings = encodings;
        try {
          await sender.setParameters(params);
        } catch (_) {
          // Fallback for Web/mobile drivers rejecting degradationPreference or priority
          try {
            final safeParams = sender.parameters;
            final safeEncodings =
                (safeParams.encodings != null && safeParams.encodings!.isNotEmpty)
                    ? safeParams.encodings!
                    : [RTCRtpEncoding()];
            for (final enc in safeEncodings) {
              enc.maxBitrate = isGroup ? 1000000 : 2500000;
              enc.maxFramerate = isGroup ? 24 : 30;
              enc.scaleResolutionDownBy = 1.0;
            }
            safeParams.encodings = safeEncodings;
            await sender.setParameters(safeParams);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  Future<void> _refreshAllVideoSenderQualities() async {
    for (final pc in List<RTCPeerConnection>.of(_peerConnections.values)) {
      await _applyVideoSenderQuality(pc);
    }
  }

  Future<void> _initiateOfferToPeer(String peerId) async {
    final call = _activeCall;
    if (call == null) return;
    final pc = await _ensurePeerConnection(peerId);
    final rawOffer = await pc.createOffer({
      'offerToReceiveAudio': true,
      'offerToReceiveVideo': true,
    });
    final isGroup =
        _peerConnections.length > 1 || _participantsInRoom.length > 2;
    final boostedSdp = rawOffer.sdp != null
        ? boostVideoSdpBitrate(rawOffer.sdp!, isGroup: isGroup)
        : null;
    var offer = boostedSdp != null
        ? RTCSessionDescription(boostedSdp, rawOffer.type)
        : rawOffer;
    try {
      await pc.setLocalDescription(offer);
    } catch (_) {
      offer = rawOffer;
      await pc.setLocalDescription(rawOffer);
    }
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
    unawaited(_refreshAllVideoSenderQualities());
  }

  Future<void> _removePeer(String peerId) async {
    _participantsInRoom.remove(peerId);
    _remoteVideoFlags.remove(peerId);
    _remoteScreenShareFlags.remove(peerId);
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

  Future<void> _attachOrReplaceLocalTrack(
    MediaStreamTrack track,
    MediaStream ownerStream,
    String kind,
  ) async {
    for (final entry in _peerConnections.entries) {
      final peerId = entry.key;
      final pc = entry.value;
      var handled = false;
      var needsRenegotiation = false;

      try {
        final transceivers = await pc.getTransceivers();
        for (final t in transceivers) {
          final tk = t.sender.track?.kind ?? t.receiver.track?.kind;
          if (tk == kind) {
            final curDir = await t.getDirection();
            if (curDir != TransceiverDirection.SendRecv &&
                curDir != TransceiverDirection.SendOnly) {
              await t.setDirection(TransceiverDirection.SendRecv);
              needsRenegotiation = true;
            }
            await t.sender.replaceTrack(track);
            handled = true;
            break;
          }
        }
      } catch (_) {}

      if (!handled) {
        try {
          final senders = await pc.getSenders();
          for (final s in senders) {
            if (s.track?.kind == kind) {
              await s.replaceTrack(track);
              handled = true;
              break;
            }
          }
        } catch (_) {}
      }

      if (!handled) {
        await pc.addTrack(track, ownerStream);
        needsRenegotiation = true;
      }

      if (kind == 'video') {
        await _applyVideoSenderQuality(pc);
      }
      if (needsRenegotiation) {
        await _initiateOfferToPeer(peerId);
      }
    }
  }

  Future<void> toggleMute() async {
    final existingAudio = _localStream?.getAudioTracks() ?? const [];
    if (_isMuted && existingAudio.isEmpty) {
      MediaStream? micStream;
      try {
        try {
          micStream = await navigator.mediaDevices.getUserMedia({
            'audio': const <String, dynamic>{
              'echoCancellation': true,
              'noiseSuppression': true,
              'autoGainControl': true,
            },
            'video': false,
          });
        } catch (_) {
          micStream = await navigator.mediaDevices.getUserMedia({
            'audio': true,
            'video': false,
          });
        }
        final audioTracks = micStream.getAudioTracks();
        if (audioTracks.isEmpty) {
          await micStream.dispose();
          _callStatusNote = 'Mikrofon bulunamadı.';
          notifyListeners();
          return;
        }
        final newAudio = audioTracks.first;
        newAudio.enabled = true;
        if (_localStream == null) {
          _localStream = micStream;
        } else {
          await _localStream!.addTrack(newAudio);
        }
        await _attachOrReplaceLocalTrack(newAudio, _localStream!, 'audio');
        _isMuted = false;
        _callStatusNote = null;
        notifyListeners();
        return;
      } catch (e) {
        if (micStream != null && micStream != _localStream) {
          for (final t in micStream.getTracks()) {
            try {
              t.stop();
            } catch (_) {}
          }
          try {
            await micStream.dispose();
          } catch (_) {}
        }
        final lower = e.toString().toLowerCase();
        if (lower.contains('notfounderror') ||
            lower.contains('devicesnotfound') ||
            lower.contains('requested device not found')) {
          _callStatusNote =
              'Mikrofon bulunamadı. Windows ses ayarlarından mikrofonu etkinleştirip tekrar deneyin.';
        } else if (lower.contains('notallowederror') ||
            lower.contains('permissiondenied')) {
          _callStatusNote =
              'Tarayıcı mikrofon iznini engelledi. Adres çubuğundan izin verin.';
        } else if (lower.contains('notreadableerror') ||
            lower.contains('trackstarterror')) {
          _callStatusNote =
              'Mikrofon başka bir uygulama tarafından kullanılıyor.';
        } else {
          _callStatusNote = 'Mikrofon açılamadı: $e';
        }
        _isMuted = true;
        notifyListeners();
        return;
      }
    }

    _isMuted = !_isMuted;
    for (final t in existingAudio) {
      t.enabled = !_isMuted;
    }
    notifyListeners();
  }

  Future<void> toggleScreenShare() async {
    if (_isScreenSharing) {
      await stopScreenShare();
    } else {
      await startScreenShare();
    }
  }

  Future<void> startScreenShare() async {
    if (_isScreenSharing) return;

    try {
      final screenStream = await ScreenShareHelper.captureDisplayMedia(
        withAudio: false,
      );
      final videoTracks = screenStream.getVideoTracks();
      if (videoTracks.isEmpty) {
        await screenStream.dispose();
        await ScreenShareHelper.stopAndroidForegroundService();
        return;
      }
      final screenTrack = videoTracks.first;
      screenTrack.onEnded = () {
        if (_isScreenSharing) {
          unawaited(stopScreenShare());
        }
      };

      _cameraWasOnBeforeScreenShare = _isCameraOn;
      _screenStream = screenStream;
      _isScreenSharing = true;
      _isVideoCall = true;
      localRenderer.srcObject = screenStream;

      for (final entry in _peerConnections.entries) {
        final pc = entry.value;
        final senders = await pc.getSenders();
        RTCRtpSender? videoSender;
        for (final sender in senders) {
          if (sender.track?.kind == 'video') {
            videoSender = sender;
            break;
          }
        }
        if (videoSender != null) {
          await videoSender.replaceTrack(screenTrack);
          await _applyVideoSenderQuality(pc);
        } else {
          await pc.addTrack(screenTrack, screenStream);
          await _applyVideoSenderQuality(pc);
          await _initiateOfferToPeer(entry.key);
        }
      }

      final call = _activeCall;
      if (call != null) {
        await _sendSignal(
          callId: call.id,
          conversationId: call.conversationId,
          signalType: 'media-state',
          payload: {'has_video': true, 'is_screen_share': true},
        );
      }
      notifyListeners();
    } catch (_) {
      await ScreenShareHelper.stopAndroidForegroundService();
      _callStatusNote = 'Ekran paylaşımı başlatılamadı veya iptal edildi.';
      notifyListeners();
    }
  }

  Future<void> stopScreenShare() async {
    if (!_isScreenSharing) return;
    await ScreenShareHelper.stopAndroidForegroundService();
    final oldScreen = _screenStream;
    _screenStream = null;
    _isScreenSharing = false;
    if (oldScreen != null) {
      for (final t in oldScreen.getTracks()) {
        try {
          t.stop();
        } catch (_) {}
      }
      try {
        await oldScreen.dispose();
      } catch (_) {}
    }

    final camTracks = _localStream?.getVideoTracks() ?? const [];
    final restoreCam = _cameraWasOnBeforeScreenShare && camTracks.isNotEmpty;
    if (restoreCam) {
      final camTrack = camTracks.first;
      camTrack.enabled = true;
      _isCameraOn = true;
      localRenderer.srcObject = _localStream;
      for (final pc in _peerConnections.values) {
        final senders = await pc.getSenders();
        for (final sender in senders) {
          if (sender.track?.kind == 'video') {
            await sender.replaceTrack(camTrack);
          }
        }
        await _applyVideoSenderQuality(pc);
      }
    } else {
      _isCameraOn = false;
      localRenderer.srcObject = null;
      for (final pc in _peerConnections.values) {
        final senders = await pc.getSenders();
        for (final sender in senders) {
          if (sender.track?.kind == 'video') {
            await sender.replaceTrack(null);
          }
        }
      }
    }
    _cameraWasOnBeforeScreenShare = false;

    final call = _activeCall;
    if (call != null) {
      await _sendSignal(
        callId: call.id,
        conversationId: call.conversationId,
        signalType: 'media-state',
        payload: {'has_video': _isCameraOn, 'is_screen_share': false},
      );
    }
    notifyListeners();
  }

  Future<void> toggleCamera() async {
    if (_isScreenSharing) {
      await stopScreenShare();
      return;
    }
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
      if (_isCameraOn) {
        unawaited(_refreshAllVideoSenderQualities());
      }
    } else if (!_isCameraOn) {
      if (!_hasCamera) {
        _callStatusNote = 'Bu cihazda kamera bulunamadı.';
        notifyListeners();
        return;
      }
      final ok = await _ensurePermissions(needVideo: true);
      if (!ok) return;
      MediaStream? vidStream;
      try {
        try {
          vidStream = await navigator.mediaDevices.getUserMedia({
            'audio': false,
            'video': _buildVideoConstraints(hd: true),
          });
        } catch (_) {
          try {
            vidStream = await navigator.mediaDevices.getUserMedia({
              'audio': false,
              'video': _buildVideoConstraints(hd: false),
            });
          } catch (_) {
            vidStream = await navigator.mediaDevices.getUserMedia({
              'audio': false,
              'video': true,
            });
          }
        }
        final newTracks = vidStream.getVideoTracks();
        if (newTracks.isEmpty) {
          throw StateError('Kamera bulunamadı.');
        }
        final newTrack = newTracks.first;
        newTrack.enabled = true;
        if (_localStream == null) {
          _localStream = vidStream;
        } else {
          await _localStream!.addTrack(newTrack);
        }
        if (!_localRendererReady) {
          await localRenderer.initialize();
          _localRendererReady = true;
        }
        localRenderer.srcObject = _localStream;
        _isCameraOn = true;
        _isVideoCall = true;
        _callStatusNote = null;
        await _attachOrReplaceLocalTrack(newTrack, _localStream!, 'video');
      } catch (e) {
        if (vidStream != null && vidStream != _localStream) {
          for (final t in vidStream.getTracks()) {
            try {
              t.stop();
            } catch (_) {}
          }
          try {
            await vidStream.dispose();
          } catch (_) {}
        }
        _isCameraOn = false;
        unawaited(refreshMediaDevices());
        final lower = e.toString().toLowerCase();
        if (lower.contains('notallowederror') ||
            lower.contains('permissiondenied')) {
          _callStatusNote =
              'Tarayıcı kamera iznini engelledi. Adres çubuğundan izin verin.';
        } else if (lower.contains('notreadableerror') ||
            lower.contains('trackstarterror')) {
          _callStatusNote =
              'Kamera başka bir uygulama (ör. OBS) tarafından kullanılıyor.';
        } else {
          _callStatusNote = 'Kamera açılamadı veya cihazda kamera bulunamadı.';
        }
        notifyListeners();
        return;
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
    if (kIsWeb) return;
    final videoTracks = _localStream?.getVideoTracks() ?? const [];
    if (videoTracks.isNotEmpty) {
      try {
        await Helper.switchCamera(videoTracks.first);
      } catch (_) {}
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

  Future<void> _teardownMediaAndRoom({
    bool preserveNote = false,
    CallPhase nextPhase = CallPhase.idle,
    String? endedConversationId,
    String? endedStatusText,
  }) async {
    _durationTimer?.cancel();
    _durationTimer = null;
    _signalPollTimer?.cancel();
    _signalPollTimer = null;
    _connectedAt = null;
    _mediaInitFuture = null;
    _callDuration = Duration.zero;
    _phase = nextPhase;
    _activeCall = null;
    _outgoingConversationId = null;
    _endedConversationId =
        nextPhase == CallPhase.ended ? endedConversationId : null;
    _endedStatusText =
        nextPhase == CallPhase.ended ? endedStatusText : null;
    if (!preserveNote) {
      _callStatusNote = null;
    }
    _participantsInRoom.clear();
    _remoteVideoFlags.clear();
    _remoteScreenShareFlags.clear();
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

    if (_screenStream != null) {
      for (final t in _screenStream!.getTracks()) {
        try {
          t.stop();
        } catch (_) {}
      }
      try {
        await _screenStream!.dispose();
      } catch (_) {}
      _screenStream = null;
    }
    _isScreenSharing = false;
    _cameraWasOnBeforeScreenShare = false;
    unawaited(ScreenShareHelper.stopAndroidForegroundService());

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
    _endedDismissTimer?.cancel();
    _callLogsChannel?.unsubscribe();
    unawaited(_teardownMediaAndRoom());
    if (_localRendererReady) {
      unawaited(localRenderer.dispose());
    }
    super.dispose();
  }
}
