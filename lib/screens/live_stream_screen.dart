import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/feed_service.dart';
import '../services/live_recorder.dart';
import '../services/live_stream_service.dart';
import '../services/video_helper.dart';
import '../services/web_bridge.dart';
import '../widgets/friendly_error_view.dart';
import '../widgets/hig_avatar.dart';
import '../widgets/hig_hover.dart';
import '../widgets/hig_skeleton.dart';
import '../widgets/member_tag_badge.dart';

String _formatElapsed(Duration d) {
  final total = d.inSeconds.clamp(0, 35999);
  final m = total ~/ 60;
  final s = total % 60;
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

/// Full-screen live broadcast & viewer interface with live chat and
/// broadcaster Viewers List modal.
class LiveStreamScreen extends StatefulWidget {
  final LiveStreamService liveStreamService;
  final FeedService? feedService;

  const LiveStreamScreen({
    super.key,
    required this.liveStreamService,
    this.feedService,
  });

  @override
  State<LiveStreamScreen> createState() => _LiveStreamScreenState();
}

class _LiveStreamScreenState extends State<LiveStreamScreen> {
  final TextEditingController _msgCtrl = TextEditingController();
  final ScrollController _chatScrollCtrl = ScrollController();
  Timer? _elapsedTimer;
  Duration _elapsed = Duration.zero;
  RecordedLiveReplay? _savedReplay;
  bool _sendingMsg = false;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    widget.liveStreamService.addListener(_onUpdate);
    _updateElapsed();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      resumeWebMediaPlayback();
    });
    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) _updateElapsed();
    });
  }

  @override
  void dispose() {
    _elapsedTimer?.cancel();
    widget.liveStreamService.removeListener(_onUpdate);
    _msgCtrl.dispose();
    _chatScrollCtrl.dispose();
    super.dispose();
  }

  void _updateElapsed() {
    final started = widget.liveStreamService.currentStream?.startedAt;
    if (started == null) return;
    final diff = DateTime.now().difference(started);
    setState(() => _elapsed = diff.isNegative ? Duration.zero : diff);
  }

  void _onUpdate() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_chatScrollCtrl.hasClients) {
        _chatScrollCtrl.jumpTo(_chatScrollCtrl.position.maxScrollExtent);
      }
    });
  }

  Future<void> _sendMessage() async {
    final text = _msgCtrl.text.trim();
    if (text.isEmpty || _sendingMsg) return;
    setState(() => _sendingMsg = true);
    try {
      await widget.liveStreamService.sendMessage(text);
      _msgCtrl.clear();
    } catch (e) {
      if (mounted) showFriendlyErrorDialog(context, e);
    } finally {
      if (mounted) setState(() => _sendingMsg = false);
    }
  }

  Future<void> _toggleRecording() async {
    final svc = widget.liveStreamService;
    try {
      if (svc.isRecording) {
        final replay = await svc.stopRecording();
        if (replay != null && mounted) {
          setState(() => _savedReplay = replay);
        }
      } else {
        await svc.startRecording();
      }
    } catch (e) {
      if (mounted) showFriendlyErrorDialog(context, e);
    }
  }

  Future<void> _toggleCamera() async {
    try {
      await widget.liveStreamService.toggleCamera();
    } catch (e) {
      if (mounted) showFriendlyErrorDialog(context, e);
    }
  }

  Future<void> _toggleScreenShare() async {
    try {
      await widget.liveStreamService.toggleScreenShare();
    } catch (e) {
      if (mounted) showFriendlyErrorDialog(context, e);
    }
  }

  Future<void> _showPublishReplaySheet(
    RecordedLiveReplay replay, {
    required String initialTitle,
  }) async {
    final feed = widget.feedService;
    if (feed == null || !mounted) return;
    final captionCtrl = TextEditingController(text: initialTitle);
    var visibility = PostVisibility.public;
    var scope = 'all';
    var publishing = false;
    final sizeMb = (replay.bytes.length / (1024 * 1024)).toStringAsFixed(1);
    final durationLabel =
        _formatElapsed(Duration(milliseconds: replay.durationMs));
    final overLimit = replay.bytes.length > FeedService.maxFeedVideoBytes;

    await showCupertinoModalPopup<void>(
      context: context,
      barrierDismissible: false,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final s = AppStrings.of(ctx);
          final bg = CupertinoColors.systemGroupedBackground.resolveFrom(ctx);
          final cardBg = CupertinoColors.secondarySystemGroupedBackground
              .resolveFrom(ctx);
          final secondary = CupertinoColors.secondaryLabel.resolveFrom(ctx);
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(ctx).bottom,
            ),
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
              decoration: BoxDecoration(
                color: bg,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(20)),
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: CupertinoColors.separator.resolveFrom(ctx),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Icon(
                          CupertinoIcons.dot_radiowaves_left_right,
                          color: CupertinoColors.systemRed,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            s.isTr
                                ? 'Yayın Kaydedildi'
                                : 'Live Stream Recorded',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Text(
                          '$durationLabel · $sizeMb MB',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: secondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    CupertinoTextField(
                      controller: captionCtrl,
                      maxLength: 500,
                      maxLines: 3,
                      minLines: 2,
                      placeholder: s.isTr
                          ? 'Yayın tekrarı açıklaması...'
                          : 'Replay caption...',
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    const SizedBox(height: 10),
                    CupertinoSlidingSegmentedControl<PostVisibility>(
                      groupValue: visibility,
                      onValueChanged: (v) {
                        if (v != null) setModalState(() => visibility = v);
                      },
                      children: {
                        PostVisibility.public: HigSegmentLabel(
                          s.isTr ? 'Herkese Açık' : 'Public',
                        ),
                        PostVisibility.followers: HigSegmentLabel(
                          s.isTr ? 'Takipçiler' : 'Followers',
                        ),
                        PostVisibility.closeFriends: HigSegmentLabel(
                          s.isTr ? 'Yakın' : 'Close',
                        ),
                      },
                    ),
                    const SizedBox(height: 8),
                    CupertinoSlidingSegmentedControl<String>(
                      groupValue: scope,
                      onValueChanged: (v) {
                        if (v != null) setModalState(() => scope = v);
                      },
                      children: {
                        'all': HigSegmentLabel(
                          s.isTr ? 'Tamamı' : 'All Schools',
                        ),
                        'school': HigSegmentLabel(
                          s.isTr ? 'Okulum' : 'My School',
                        ),
                      },
                    ),
                    if (overLimit) ...[
                      const SizedBox(height: 8),
                      Text(
                        s.isTr
                            ? 'Kayıt 25 MB sınırını aşıyor. Yine de cihazına indirebilirsin.'
                            : 'Recording exceeds the 25 MB upload limit. You can still download it locally.',
                        style: const TextStyle(
                          fontSize: 12,
                          color: CupertinoColors.systemRed,
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    CupertinoButton.filled(
                      onPressed: (publishing || overLimit)
                          ? null
                          : () async {
                              setModalState(() => publishing = true);
                              try {
                                await feed.createPost(
                                  body: captionCtrl.text.trim(),
                                  visibility: visibility,
                                  schoolScope: scope,
                                  isLiveReplay: true,
                                  video: PreparedFeedVideo(
                                    videoBytes: replay.bytes,
                                    thumbnailBytes: replay.thumbnailBytes,
                                    durationMs: replay.durationMs,
                                    mimeType: replay.mimeType,
                                  ),
                                );
                                if (sheetCtx.mounted) {
                                  Navigator.of(sheetCtx).pop();
                                }
                              } catch (e) {
                                if (ctx.mounted) {
                                  setModalState(() => publishing = false);
                                  showFriendlyErrorDialog(ctx, e);
                                }
                              }
                            },
                      child: publishing
                          ? const CupertinoActivityIndicator(
                              color: CupertinoColors.white,
                            )
                          : Text(
                              s.isTr
                                  ? 'Yayın Tekrarı Olarak Paylaş'
                                  : 'Share as Live Replay',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        if (kIsWeb)
                          Expanded(
                            child: CupertinoButton(
                              onPressed: () {
                                final ext =
                                    replay.mimeType.contains('mp4') ? 'mp4' : 'webm';
                                unawaited(
                                  downloadWebBytes(
                                    bytes: replay.bytes,
                                    fileName: replay.fileName ??
                                        'EkipChat_Live_${DateTime.now().millisecondsSinceEpoch}.$ext',
                                    mimeType: replay.mimeType,
                                  ),
                                );
                              },
                              child: Text(s.isTr ? 'İndir' : 'Download'),
                            ),
                          ),
                        Expanded(
                          child: CupertinoButton(
                            onPressed: publishing
                                ? null
                                : () => Navigator.of(sheetCtx).pop(),
                            child: Text(s.close),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<bool> _showRecordingSavedDialog(RecordedLiveReplay replay) async {
    if (!mounted) return false;
    final sizeMb = (replay.bytes.length / (1024 * 1024)).toStringAsFixed(1);
    final durationLabel =
        _formatElapsed(Duration(milliseconds: replay.durationMs));
    final location = replay.savedPath ??
        replay.fileName ??
        (kIsWeb ? 'İndirilenler / Downloads' : 'EkipChat_Kayitlar');
    var copied = false;

    final shareRequested = await showCupertinoDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final s = AppStrings.of(ctx);
          final secondary = CupertinoColors.secondaryLabel.resolveFrom(ctx);
          final boxBg = CupertinoColors.tertiarySystemFill.resolveFrom(ctx);
          return CupertinoAlertDialog(
            title: Text(
              s.isTr
                  ? 'Yayın Cihaza Kaydedildi'
                  : 'Stream Saved to Device',
            ),
            content: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    s.isTr
                        ? 'Yayın otomatik olarak paylaşılmadı ($durationLabel · $sizeMb MB).'
                        : 'The stream was not shared automatically ($durationLabel · $sizeMb MB).',
                    style: const TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    s.isTr ? 'Dosya konumu:' : 'Saved location:',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: secondary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: boxBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      location,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(24, 24),
                    onPressed: () {
                      unawaited(Clipboard.setData(ClipboardData(text: location)));
                      setDialogState(() => copied = true);
                    },
                    child: Text(
                      copied
                          ? (s.isTr ? 'Konum kopyalandı' : 'Path copied')
                          : (s.isTr ? 'Konumu kopyala' : 'Copy path'),
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              if (kIsWeb)
                CupertinoDialogAction(
                  onPressed: () {
                    final fallbackName = replay.fileName ??
                        'EkipChat_Live_${DateTime.now().millisecondsSinceEpoch}.${replay.mimeType.contains('mp4') ? 'mp4' : 'webm'}';
                    unawaited(
                      downloadWebBytes(
                        bytes: replay.bytes,
                        fileName: fallbackName,
                        mimeType: replay.mimeType,
                      ),
                    );
                  },
                  child: Text(s.isTr ? 'Tekrar İndir' : 'Download Again'),
                ),
              if (widget.feedService != null)
                CupertinoDialogAction(
                  onPressed: () => Navigator.of(dCtx).pop(true),
                  child: Text(
                    s.isTr
                        ? 'Yayın Tekrarı Olarak Paylaş'
                        : 'Share as Live Replay',
                  ),
                ),
              CupertinoDialogAction(
                isDefaultAction: true,
                onPressed: () => Navigator.of(dCtx).pop(false),
                child: Text(s.ok),
              ),
            ],
          );
        },
      ),
    );
    return shareRequested == true;
  }

  Future<void> _handleClose() async {
    if (_closing) return;
    final svc = widget.liveStreamService;
    final s = AppStrings.of(context);
    if (svc.role == LiveRole.broadcaster) {
      final initialTitle = svc.currentStream?.title ?? '';
      final confirm = await showCupertinoDialog<bool>(
        context: context,
        builder: (dCtx) => CupertinoAlertDialog(
          title: Text(s.isTr ? 'Yayını Bitir' : 'End Live Stream'),
          content: Text(
            s.isTr
                ? 'Canlı yayını sonlandırmak istediğine emin misin?'
                : 'Are you sure you want to end this live stream?',
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(dCtx).pop(false),
              child: Text(s.cancel),
            ),
            CupertinoDialogAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.of(dCtx).pop(true),
              child: Text(s.isTr ? 'Yayını Bitir' : 'End Stream'),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
      _closing = true;
      final endedReplay = await svc.endBroadcast();
      final replay = endedReplay ?? _savedReplay;
      if (replay != null && mounted) {
        final wantsShare = await _showRecordingSavedDialog(replay);
        if (wantsShare && widget.feedService != null && mounted) {
          await _showPublishReplaySheet(replay, initialTitle: initialTitle);
        }
      }
      if (mounted) Navigator.of(context).pop();
      return;
    }

    _closing = true;
    await svc.leaveStream();
    if (mounted) Navigator.of(context).pop();
  }

  void _openViewersSheet() {
    HapticFeedback.selectionClick();
    final svc = widget.liveStreamService;
    showCupertinoModalPopup<void>(
      context: context,
      builder: (sheetCtx) => AnimatedBuilder(
        animation: svc,
        builder: (ctx, _) {
          final s = AppStrings.of(ctx);
          final viewers = svc.viewers;
          final bg =
              CupertinoColors.systemGroupedBackground.resolveFrom(ctx);
          final cardBg = CupertinoColors.secondarySystemGroupedBackground
              .resolveFrom(ctx);
          final sep = CupertinoColors.separator.resolveFrom(ctx);
          final secondary = CupertinoColors.secondaryLabel.resolveFrom(ctx);

          return Container(
            height: MediaQuery.sizeOf(ctx).height * 0.56,
            decoration: BoxDecoration(
              color: bg,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                children: [
                  const SizedBox(height: 8),
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: sep,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                    child: Row(
                      children: [
                        const Icon(
                          CupertinoIcons.eye_fill,
                          size: 18,
                          color: CupertinoColors.systemRed,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          s.isTr
                              ? 'İzleyiciler (${viewers.length})'
                              : 'Viewers (${viewers.length})',
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        HigPointer(
                          child: CupertinoButton(
                            padding: EdgeInsets.zero,
                            onPressed: () => Navigator.of(sheetCtx).pop(),
                            child: Text(s.close),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(height: 0.5, color: sep),
                  Expanded(
                    child: viewers.isEmpty
                        ? Center(
                            child: Text(
                              s.isTr
                                  ? 'Henüz izleyici yok.'
                                  : 'No viewers yet.',
                              style: TextStyle(fontSize: 14, color: secondary),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.all(14),
                            itemCount: viewers.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: 8),
                            itemBuilder: (_, idx) {
                              final viewer = viewers[idx];
                              final p = viewer.profile;
                              return Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: cardBg,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Row(
                                  children: [
                                    HigAvatar(
                                      initials: p?.initials ?? '?',
                                      colorHex: p?.avatarColor ?? '#007AFF',
                                      avatarUrl: p?.avatarUrl,
                                      size: 40,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  p?.displayName ??
                                                      (s.isTr
                                                          ? 'İzleyici'
                                                          : 'Viewer'),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                              if (p?.memberTag != null) ...[
                                                const SizedBox(width: 6),
                                                MemberTagBadge(
                                                  tag: p!.memberTag!,
                                                  fontSize: 9.5,
                                                ),
                                              ],
                                              if (p?.isModerator == true) ...[
                                                const SizedBox(width: 5),
                                                const ModBadge(fontSize: 9.5),
                                              ],
                                            ],
                                          ),
                                          if (p != null)
                                            Text(
                                              '@${p.username}',
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                color: secondary,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    const Icon(
                                      CupertinoIcons.circle_fill,
                                      size: 9,
                                      color: CupertinoColors.systemGreen,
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
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final svc = widget.liveStreamService;
    final s = AppStrings.of(context);
    final stream = svc.currentStream;
    final isHost = svc.role == LiveRole.broadcaster;
    final host = stream?.host;
    final messages = svc.messages;
    final viewerCount = svc.liveViewerCount;

    return CupertinoPageScaffold(
      backgroundColor: CupertinoColors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Video / Audio stage surface
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: resumeWebMediaPlayback,
            child: Stack(
              fit: StackFit.expand,
              children: [
          if (!svc.isObsStream &&
              isHost &&
              svc.hasLocalVideo &&
              !svc.isCameraOff)
            RTCVideoView(
              svc.localRenderer,
              mirror: !svc.isScreenShare && svc.isFrontCamera,
              objectFit: svc.isScreenShare
                  ? RTCVideoViewObjectFit.RTCVideoViewObjectFitContain
                  : RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
            )
          else if (!svc.isObsStream &&
              isHost &&
              svc.hasLocalVideo &&
              svc.isCameraOff &&
              !svc.isScreenShare)
            _AudioLiveStage(
              host: host,
              isTr: s.isTr,
              subtitle: s.isTr ? 'Kamera kapalı' : 'Camera off',
            )
          else if (!svc.isObsStream && isHost && !svc.hasLocalVideo)
            _AudioLiveStage(
              host: host,
              isTr: s.isTr,
              subtitle: s.isTr ? 'Sesli Canlı Yayın' : 'Audio Live Stream',
            )
          else if (svc.hasRemoteVideo)
            RTCVideoView(
              svc.remoteRenderer,
              objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
            )
          else if (svc.hasRemoteAudio)
            Stack(
              fit: StackFit.expand,
              children: [
                // Keep RTCVideoView mounted so Web <video> continues playing remote audio.
                Positioned(
                  left: 0,
                  top: 0,
                  width: 2,
                  height: 2,
                  child: Opacity(
                    opacity: 0.01,
                    child: RTCVideoView(svc.remoteRenderer),
                  ),
                ),
                _AudioLiveStage(
                  host: host,
                  isTr: s.isTr,
                  subtitle: s.isTr ? 'Sesli Canlı Yayın' : 'Audio Live Stream',
                ),
              ],
            )
          else
            Container(
              color: const Color(0xFF111214),
              child: Center(
                child: svc.streamEndedNotice
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            CupertinoIcons.dot_radiowaves_left_right,
                            size: 46,
                            color: CupertinoColors.systemGrey,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            s.isTr
                                ? 'Canlı yayın sona erdi'
                                : 'Live stream ended',
                            style: const TextStyle(
                              color: CupertinoColors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 16),
                          CupertinoButton.filled(
                            onPressed: _handleClose,
                            child: Text(s.close),
                          ),
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CupertinoActivityIndicator(
                            color: CupertinoColors.white,
                            radius: 15,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            s.isTr
                                ? 'Yayına bağlanılıyor...'
                                : 'Connecting to live stream...',
                            style: const TextStyle(
                              color: CupertinoColors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
              ],
            ),
          ),

          // Top gradient scrim
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 140,
            child: IgnorePointer(
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xB3000000), Color(0x00000000)],
                  ),
                ),
              ),
            ),
          ),

          // Bottom gradient scrim
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: 300,
            child: IgnorePointer(
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Color(0xD6000000), Color(0x00000000)],
                  ),
                ),
              ),
            ),
          ),

          // Foreground controls & live chat
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Top header bar
                  Row(
                    children: [
                      if (host != null) ...[
                        HigAvatar(
                          initials: host.initials,
                          colorHex: host.avatarColor,
                          avatarUrl: host.avatarUrl,
                          size: 38,
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              host?.displayName ?? 'EkipChat',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: CupertinoColors.white,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (stream != null && stream.title.trim().isNotEmpty)
                              Text(
                                stream.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xD9FFFFFF),
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (isHost && svc.isRecording) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xCCFF3B30),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                CupertinoIcons.circle_fill,
                                size: 8,
                                color: CupertinoColors.white,
                              ),
                              SizedBox(width: 4),
                              Text(
                                'REC',
                                style: TextStyle(
                                  color: CupertinoColors.white,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      if (svc.isObsStream) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: CupertinoColors.systemIndigo,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Text(
                            'OBS',
                            style: TextStyle(
                              color: CupertinoColors.white,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: CupertinoColors.systemRed,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          s.isTr
                              ? 'CANLI · ${_formatElapsed(_elapsed)}'
                              : 'LIVE · ${_formatElapsed(_elapsed)}',
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      HigPointer(
                        enabled: isHost,
                        child: GestureDetector(
                          onTap: isHost ? _openViewersSheet : null,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0x8A000000),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  CupertinoIcons.eye_fill,
                                  size: 13,
                                  color: CupertinoColors.white,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  '$viewerCount',
                                  style: const TextStyle(
                                    color: CupertinoColors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      HigPointer(
                        child: CupertinoButton(
                          padding: const EdgeInsets.all(6),
                          minimumSize: const Size(32, 32),
                          onPressed: _handleClose,
                          child: const Icon(
                            CupertinoIcons.xmark_circle_fill,
                            color: CupertinoColors.white,
                            size: 26,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  // Live chat messages
                  if (messages.isNotEmpty)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 200),
                      child: ListView.builder(
                        controller: _chatScrollCtrl,
                        padding: const EdgeInsets.only(bottom: 10),
                        itemCount: messages.length,
                        itemBuilder: (_, idx) {
                          final msg = messages[idx];
                          final name = msg.author?.displayName ?? 'EkipChat';
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0x80000000),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text.rich(
                                  TextSpan(
                                    children: [
                                      TextSpan(
                                        text: '$name  ',
                                        style: const TextStyle(
                                          color: Color(0xFF9EC5FF),
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      TextSpan(
                                        text: msg.body,
                                        style: const TextStyle(
                                          color: CupertinoColors.white,
                                          fontSize: 13,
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
                  // Input & controls row
                  Row(
                    children: [
                      Expanded(
                        child: CupertinoTextField(
                          controller: _msgCtrl,
                          placeholder: s.isTr
                              ? 'Yorum yaz...'
                              : 'Say something...',
                          placeholderStyle:
                              const TextStyle(color: Color(0x99FFFFFF)),
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 14,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x73000000),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: const Color(0x4DFFFFFF),
                              width: 0.7,
                            ),
                          ),
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => unawaited(_sendMessage()),
                        ),
                      ),
                      const SizedBox(width: 8),
                      HigPointer(
                        child: CupertinoButton(
                          padding: const EdgeInsets.all(8),
                          minimumSize: const Size(38, 38),
                          color: CupertinoColors.systemBlue,
                          borderRadius: BorderRadius.circular(19),
                          onPressed: _sendingMsg ? null : _sendMessage,
                          child: _sendingMsg
                              ? const CupertinoActivityIndicator(
                                  color: CupertinoColors.white,
                                  radius: 8,
                                )
                              : const Icon(
                                  CupertinoIcons.arrow_up,
                                  color: CupertinoColors.white,
                                  size: 18,
                                ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // Host / Viewer action bar
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: isHost
                          ? (svc.isObsStream
                              ? [
                                  _LiveToolbarPill(
                                    icon: svc.viewerAudioMuted
                                        ? CupertinoIcons.speaker_slash_fill
                                        : CupertinoIcons.speaker_2_fill,
                                    label: svc.viewerAudioMuted
                                        ? (s.isTr ? 'Ses Kapalı' : 'Muted')
                                        : (s.isTr ? 'Ses Açık' : 'Audio'),
                                    active: svc.viewerAudioMuted,
                                    onTap: svc.toggleViewerAudioMute,
                                  ),
                                  const SizedBox(width: 8),
                                  _LiveToolbarPill(
                                    icon: CupertinoIcons.person_2_fill,
                                    label: s.isTr
                                        ? 'İzleyiciler ($viewerCount)'
                                        : 'Viewers ($viewerCount)',
                                    onTap: _openViewersSheet,
                                  ),
                                ]
                              : [
                                  _LiveToolbarPill(
                                    icon: svc.isMuted
                                        ? CupertinoIcons.mic_slash_fill
                                        : CupertinoIcons.mic_fill,
                                    label: svc.isMuted
                                        ? (s.isTr ? 'Sessizde' : 'Muted')
                                        : (s.isTr ? 'Mikrofon' : 'Mic'),
                                    active: svc.isMuted,
                                    onTap: svc.toggleMute,
                                  ),
                                  if (!svc.isScreenShare) ...[
                                    const SizedBox(width: 8),
                                    _LiveToolbarPill(
                                      icon: svc.isCameraOff || !svc.hasLocalVideo
                                          ? CupertinoIcons.video_camera
                                          : CupertinoIcons.video_camera_solid,
                                      label:
                                          svc.isCameraOff || !svc.hasLocalVideo
                                              ? (s.isTr
                                                  ? 'Kamera Kapalı'
                                                  : 'Cam Off')
                                              : (s.isTr ? 'Kamera' : 'Cam'),
                                      active: svc.isCameraOff,
                                      onTap: () => unawaited(_toggleCamera()),
                                    ),
                                  ],
                                  if (svc.hasLocalVideo &&
                                      !svc.isScreenShare &&
                                      !svc.isCameraOff) ...[
                                    const SizedBox(width: 8),
                                    _LiveToolbarPill(
                                      icon: CupertinoIcons.camera_rotate_fill,
                                      label: s.isTr ? 'Çevir' : 'Flip',
                                      onTap: () =>
                                          unawaited(svc.switchCamera()),
                                    ),
                                  ],
                                  const SizedBox(width: 8),
                                  _LiveToolbarPill(
                                    icon: svc.isScreenShare
                                        ? CupertinoIcons.videocam_fill
                                        : CupertinoIcons.rectangle_on_rectangle,
                                    label: svc.isScreenShare
                                        ? (s.isTr ? 'Kameraya Dön' : 'Camera')
                                        : (s.isTr ? 'Ekran' : 'Screen'),
                                    active: svc.isScreenShare,
                                    activeColor: CupertinoColors.systemBlue,
                                    onTap: () =>
                                        unawaited(_toggleScreenShare()),
                                  ),
                                  const SizedBox(width: 8),
                                  _LiveToolbarPill(
                                    icon: svc.isRecording
                                        ? CupertinoIcons.stop_circle_fill
                                        : CupertinoIcons.circle_fill,
                                    label: svc.isRecording
                                        ? (s.isTr
                                            ? 'Kaydı Durdur'
                                            : 'Stop REC')
                                        : (s.isTr ? 'Kaydet' : 'Record'),
                                    active: svc.isRecording,
                                    onTap: () => unawaited(_toggleRecording()),
                                  ),
                                  const SizedBox(width: 8),
                                  _LiveToolbarPill(
                                    icon: CupertinoIcons.person_2_fill,
                                    label: s.isTr
                                        ? 'İzleyiciler ($viewerCount)'
                                        : 'Viewers ($viewerCount)',
                                    onTap: _openViewersSheet,
                                  ),
                                ])
                          : [
                              _LiveToolbarPill(
                                icon: svc.viewerAudioMuted
                                    ? CupertinoIcons.speaker_slash_fill
                                    : CupertinoIcons.speaker_2_fill,
                                label: svc.viewerAudioMuted
                                    ? (s.isTr ? 'Ses Kapalı' : 'Muted')
                                    : (s.isTr ? 'Ses Açık' : 'Audio'),
                                active: svc.viewerAudioMuted,
                                onTap: svc.toggleViewerAudioMute,
                              ),
                            ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AudioLiveStage extends StatelessWidget {
  final UserProfile? host;
  final bool isTr;
  final String subtitle;

  const _AudioLiveStage({
    required this.host,
    required this.isTr,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final initials = host?.initials ?? '?';
    final colorHex = host?.avatarColor ?? '#FF3B30';
    final avatarUrl = host?.avatarUrl;

    return Container(
      color: const Color(0xFF111214),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: CupertinoColors.systemRed,
                  width: 3,
                ),
              ),
              child: HigAvatar(
                initials: initials,
                colorHex: colorHex,
                avatarUrl: avatarUrl,
                size: 112,
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: CupertinoColors.systemRed,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                isTr ? 'CANLI' : 'LIVE',
                style: const TextStyle(
                  color: CupertinoColors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              subtitle,
              style: const TextStyle(
                color: Color(0xD9FFFFFF),
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LiveToolbarPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final Color activeColor;
  final VoidCallback onTap;

  const _LiveToolbarPill({
    required this.icon,
    required this.label,
    this.active = false,
    this.activeColor = CupertinoColors.systemRed,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return HigPointer(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          decoration: BoxDecoration(
            color: active ? activeColor : const Color(0x8A000000),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: const Color(0x40FFFFFF),
              width: 0.7,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: CupertinoColors.white, size: 16),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(
                  color: CupertinoColors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
