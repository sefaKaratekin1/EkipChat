import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/auth_service.dart';
import '../services/call_service.dart';
import '../services/chat_service.dart';
import '../widgets/hig_avatar.dart';
import '../widgets/hig_hover.dart';

class CallScreen extends StatelessWidget {
  final AuthService authService;
  final ChatService chatService;
  final CallService callService;

  const CallScreen({
    super.key,
    required this.authService,
    required this.chatService,
    required this.callService,
  });

  ConversationItem? _findConv(String? convId) {
    if (convId == null) return null;
    for (final c in chatService.conversations) {
      if (c.id == convId) return c;
    }
    return null;
  }

  UserProfile? _findProfile(ConversationItem? conv, String userId) {
    if (conv == null) return null;
    for (final m in conv.members) {
      if (m.userId == userId) return m.profile;
    }
    return null;
  }

  String _formatDuration(Duration d) {
    final hrs = d.inHours;
    final mins = (d.inMinutes % 60).toString().padLeft(2, '0');
    final secs = (d.inSeconds % 60).toString().padLeft(2, '0');
    if (hrs > 0) return '$hrs:$mins:$secs';
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final myId = authService.currentProfile?.id ?? '';
    final phase = callService.phase;
    final call = phase == CallPhase.incoming
        ? callService.incomingCall
        : callService.activeCall;
    final conv = _findConv(call?.conversationId ?? callService.activeConversationId);
    final title = conv?.displayTitle(myId) ?? s.appName;
    final cameraAvailable = callService.hasCamera;

    if (phase == CallPhase.ended) {
      return CupertinoPageScaffold(
        backgroundColor: const Color(0xFF0E131F),
        child: SafeArea(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 64),
                child: Column(
                  children: [
                    HigAvatar(
                      initials: conv?.displayInitials(myId) ?? 'EC',
                      colorHex: conv?.displayColor(myId) ?? '#007AFF',
                      avatarUrl: conv?.displayAvatarUrl(myId),
                      size: 108,
                      isGroup: conv?.isGroup ?? false,
                    ),
                    const SizedBox(height: 20),
                    Text(
                      title,
                      style: const TextStyle(
                        color: CupertinoColors.white,
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          CupertinoIcons.phone_down_fill,
                          size: 16,
                          color: CupertinoColors.systemRed,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          callService.endedStatusText ?? s.callEndedBanner,
                          style: const TextStyle(
                            color: CupertinoColors.systemRed,
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 48),
                child: _RoundCallButton(
                  icon: CupertinoIcons.xmark,
                  label: s.close,
                  color: const Color(0xFF3A3A3C),
                  size: 62,
                  onPressed: callService.dismissEndedCall,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (phase == CallPhase.incoming && call != null) {
      final caller = _findProfile(conv, call.initiatorId);
      return CupertinoPageScaffold(
        backgroundColor: const Color(0xFF0E131F),
        child: SafeArea(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 52),
                child: Column(
                  children: [
                    HigAvatar(
                      initials: caller?.initials ??
                          conv?.displayInitials(myId) ??
                          'EC',
                      colorHex: caller?.avatarColor ??
                          conv?.displayColor(myId) ??
                          '#007AFF',
                      avatarUrl: caller?.avatarUrl ??
                          conv?.displayAvatarUrl(myId),
                      size: 108,
                      isGroup: conv?.isGroup ?? false,
                    ),
                    const SizedBox(height: 20),
                    Text(
                      conv?.isGroup == true
                          ? '$title (${caller?.displayName ?? ''})'
                          : (caller?.displayName ?? title),
                      style: const TextStyle(
                        color: CupertinoColors.white,
                        fontSize: 28,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      call.isVideo ? s.incomingVideoCall : s.incomingVoiceCall,
                      style: const TextStyle(
                        color: Color(0xCCFFFFFF),
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(
                          CupertinoIcons.lock_fill,
                          size: 13,
                          color: CupertinoColors.systemGreen,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          AppStrings.of(context).isTr
                              ? 'DTLS-SRTP Uçtan Uca Şifreli'
                              : 'DTLS-SRTP End-to-End Encrypted',
                          style: const TextStyle(
                            color: CupertinoColors.systemGreen,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 48, left: 40, right: 40),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _RoundCallButton(
                      icon: CupertinoIcons.phone_down_fill,
                      label: s.decline,
                      color: CupertinoColors.systemRed,
                      size: 70,
                      onPressed: () {
                        HapticFeedback.mediumImpact();
                        callService.declineIncomingCall();
                      },
                    ),
                    _RoundCallButton(
                      icon: call.isVideo
                          ? CupertinoIcons.video_camera_solid
                          : CupertinoIcons.phone_fill,
                      label: s.accept,
                      color: CupertinoColors.systemGreen,
                      size: 70,
                      onPressed: () {
                        HapticFeedback.mediumImpact();
                        callService.acceptIncomingCall();
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    final remoteIds = callService.participantsInRoom
        .where((id) => id != myId)
        .toList();

    return CupertinoPageScaffold(
      backgroundColor: const Color(0xFF0A0D14),
      child: SafeArea(
        child: Stack(
          children: [
            // Participant Grid (supports up to 10 participants; up to 6 video tiles)
            Positioned.fill(
              child: remoteIds.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          HigAvatar(
                            initials: conv?.displayInitials(myId) ?? 'EC',
                            colorHex: conv?.displayColor(myId) ?? '#007AFF',
                            avatarUrl: conv?.displayAvatarUrl(myId),
                            size: 104,
                            isGroup: conv?.isGroup ?? false,
                          ),
                          const SizedBox(height: 20),
                          Text(
                            title,
                            style: const TextStyle(
                              color: CupertinoColors.white,
                              fontSize: 26,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            phase == CallPhase.outgoing
                                ? s.ringing
                                : _formatDuration(callService.callDuration),
                            style: const TextStyle(
                              color: Color(0xCCFFFFFF),
                              fontSize: 16,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    )
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(10, 68, 10, 128),
                      child: GridView.builder(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: remoteIds.length <= 1
                              ? 1
                              : (remoteIds.length <= 4 ? 2 : 3),
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                          childAspectRatio: remoteIds.length <= 1 ? 0.72 : 0.85,
                        ),
                        itemCount: remoteIds.length,
                        itemBuilder: (context, idx) {
                          final peerId = remoteIds[idx];
                          final profile = _findProfile(conv, peerId);
                          final renderer = callService.remoteRenderers[peerId];
                          final hasVideo =
                              callService.remoteVideoFlags[peerId] ?? false;
                          final isScreen =
                              callService.remoteScreenShareFlags[peerId] ??
                                  false;
                          final iceStatus =
                              callService.peerIceState[peerId] ?? 'checking';

                          return ClipRRect(
                            borderRadius: BorderRadius.circular(18),
                            child: Container(
                              color: const Color(0xFF1A202E),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (renderer != null && hasVideo)
                                    RTCVideoView(
                                      renderer,
                                      objectFit: isScreen
                                          ? RTCVideoViewObjectFit
                                              .RTCVideoViewObjectFitContain
                                          : RTCVideoViewObjectFit
                                              .RTCVideoViewObjectFitCover,
                                    )
                                  else ...[
                                    if (renderer != null)
                                      Positioned(
                                        width: 1,
                                        height: 1,
                                        child: Opacity(
                                          opacity: 0.01,
                                          child: RTCVideoView(renderer),
                                        ),
                                      ),
                                    Center(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          HigAvatar(
                                            initials: profile?.initials ?? '?',
                                            colorHex: profile?.avatarColor ??
                                                '#007AFF',
                                            avatarUrl: profile?.avatarUrl,
                                            size: 62,
                                          ),
                                          const SizedBox(height: 8),
                                          Text(
                                            profile?.displayName ?? 'Katılımcı',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: CupertinoColors.white,
                                              fontSize: 14,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                  Positioned(
                                    left: 10,
                                    bottom: 8,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0x88000000),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Container(
                                            width: 7,
                                            height: 7,
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: iceStatus == 'connected'
                                                  ? CupertinoColors.systemGreen
                                                  : (iceStatus == 'failed'
                                                      ? CupertinoColors
                                                          .systemRed
                                                      : CupertinoColors
                                                          .systemOrange),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            iceStatus == 'connected'
                                                ? (profile?.displayName ??
                                                    'Üye')
                                                : '${profile?.displayName ?? 'Üye'} (${iceStatus == 'failed' ? 'Ağ Hatası' : 'Bağlanıyor...'})',
                                            style: const TextStyle(
                                              color: CupertinoColors.white,
                                              fontSize: 12,
                                            ),
                                          ),
                                          if (isScreen) ...[
                                            const SizedBox(width: 6),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 5,
                                                vertical: 1.5,
                                              ),
                                              decoration: BoxDecoration(
                                                color:
                                                    CupertinoColors.systemBlue,
                                                borderRadius:
                                                    BorderRadius.circular(5),
                                              ),
                                              child: Text(
                                                s.isTr ? 'Ekran' : 'Screen',
                                                style: const TextStyle(
                                                  color: CupertinoColors.white,
                                                  fontSize: 9.5,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
            ),

            // Top Info Bar
            Positioned(
              top: 10,
              left: 16,
              right: 16,
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            const Icon(
                              CupertinoIcons.lock_fill,
                              size: 12,
                              color: CupertinoColors.systemGreen,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              phase == CallPhase.active
                                  ? '${_formatDuration(callService.callDuration)} · ${callService.participantsInRoom.length}/10'
                                  : s.calling,
                              style: const TextStyle(
                                color: Color(0xCCFFFFFF),
                                fontSize: 13,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Local PiP Preview
            if (callService.isCameraOn || callService.isScreenSharing)
              Positioned(
                top: 68,
                right: 14,
                width: 104,
                height: 148,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: const Color(0x55FFFFFF),
                        width: 1.5,
                      ),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: RTCVideoView(
                      callService.localRenderer,
                      mirror: !callService.isScreenSharing,
                      objectFit: callService.isScreenSharing
                          ? RTCVideoViewObjectFit.RTCVideoViewObjectFitContain
                          : RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                    ),
                  ),
                ),
              ),

            // Status Note (e.g. 6-video limit reached)
            if (callService.callStatusNote != null)
              Positioned(
                left: 20,
                right: 20,
                bottom: 124,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xCC1C1C1E),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    callService.callStatusNote!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: CupertinoColors.white,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),

            // Bottom Frosted HIG Control Dock
            Positioned(
              left: 16,
              right: 16,
              bottom: 20,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xCC1C1C1E),
                  borderRadius: BorderRadius.circular(28),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _RoundCallButton(
                      icon: callService.isMuted
                          ? CupertinoIcons.mic_slash_fill
                          : CupertinoIcons.mic_fill,
                      label: callService.isMuted ? s.unmute : s.mute,
                      color: callService.isMuted
                          ? CupertinoColors.white
                          : const Color(0xFF3A3A3C),
                      iconColor: callService.isMuted
                          ? CupertinoColors.black
                          : CupertinoColors.white,
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        callService.toggleMute();
                      },
                    ),
                    _RoundCallButton(
                      icon: callService.isCameraOn
                          ? CupertinoIcons.video_camera_solid
                          : CupertinoIcons.video_camera,
                      label: !cameraAvailable
                          ? 'Kamera Yok'
                          : (callService.isCameraOn ? s.cameraOn : s.cameraOff),
                      color: callService.isCameraOn
                          ? CupertinoColors.white
                          : const Color(0xFF3A3A3C),
                      iconColor: callService.isCameraOn
                          ? CupertinoColors.black
                          : CupertinoColors.white,
                      onPressed: !cameraAvailable
                          ? null
                          : () {
                              HapticFeedback.selectionClick();
                              callService.toggleCamera();
                            },
                    ),
                    if (callService.isCameraOn &&
                        !callService.isScreenSharing &&
                        (!kIsWeb || callService.canSwitchCamera))
                      _RoundCallButton(
                        icon: CupertinoIcons.camera_rotate_fill,
                        label: s.switchCamera,
                        color: const Color(0xFF3A3A3C),
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          callService.switchCamera();
                        },
                      ),
                    if (kIsWeb)
                      _RoundCallButton(
                        icon: callService.isScreenSharing
                            ? CupertinoIcons.stop_circle_fill
                            : CupertinoIcons.rectangle_on_rectangle,
                        label: callService.isScreenSharing
                            ? (s.isTr ? 'Paylaşımı Kes' : 'Stop Share')
                            : (s.isTr ? 'Ekran' : 'Screen'),
                        color: callService.isScreenSharing
                            ? CupertinoColors.white
                            : const Color(0xFF3A3A3C),
                        iconColor: callService.isScreenSharing
                            ? CupertinoColors.systemBlue
                            : CupertinoColors.white,
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          callService.toggleScreenShare();
                        },
                      ),
                    if (!kIsWeb)
                      _RoundCallButton(
                        icon: callService.isSpeakerOn
                            ? CupertinoIcons.speaker_3_fill
                            : CupertinoIcons.speaker_1_fill,
                        label: s.speaker,
                        color: callService.isSpeakerOn
                            ? CupertinoColors.white
                            : const Color(0xFF3A3A3C),
                        iconColor: callService.isSpeakerOn
                            ? CupertinoColors.black
                            : CupertinoColors.white,
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          callService.toggleSpeaker();
                        },
                      ),
                    _RoundCallButton(
                      icon: CupertinoIcons.phone_down_fill,
                      label: s.endCall,
                      color: CupertinoColors.systemRed,
                      onPressed: () {
                        HapticFeedback.mediumImpact();
                        callService.endCall();
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoundCallButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final Color iconColor;
  final double size;
  final VoidCallback? onPressed;

  const _RoundCallButton({
    required this.icon,
    required this.label,
    required this.color,
    this.iconColor = CupertinoColors.white,
    this.size = 54,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Opacity(
      opacity: enabled ? 1.0 : 0.38,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          HigPointer(
            enabled: enabled,
            child: CupertinoButton(
              padding: EdgeInsets.zero,
              minimumSize: Size(size, size),
              onPressed: onPressed,
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: iconColor, size: size * 0.44),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: const TextStyle(
              color: Color(0xCCFFFFFF),
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }
}
