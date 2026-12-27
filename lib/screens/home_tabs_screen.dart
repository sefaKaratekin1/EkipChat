import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';

import '../l10n/app_strings.dart';
import '../models/models.dart';
import '../services/app_state.dart';
import '../services/auth_service.dart';
import '../services/call_service.dart';
import '../services/chat_service.dart';
import '../services/feed_audio_controller.dart';
import '../services/feed_service.dart';
import '../services/live_stream_service.dart';
import '../services/notification_service.dart';
import '../services/push_service.dart';
import '../services/support_service.dart';
import '../widgets/ekipchat_logo.dart';
import '../widgets/friendly_error_view.dart';
import '../widgets/hig_hover.dart';
import '../widgets/school_selector.dart';
import 'call_screen.dart';
import 'calls_history_screen.dart';
import 'chat_room_screen.dart';
import 'chats_list_screen.dart';
import 'feed_screen.dart';
import 'live_stream_screen.dart';
import 'mod_tickets_screen.dart';
import 'settings_screen.dart';
import 'support_tickets_screen.dart';

class HomeTabsScreen extends StatefulWidget {
  final AppState appState;
  final AuthService authService;
  final VoidCallback onSignedOut;

  const HomeTabsScreen({
    super.key,
    required this.appState,
    required this.authService,
    required this.onSignedOut,
  });

  @override
  State<HomeTabsScreen> createState() => _HomeTabsScreenState();
}

class _HomeTabsScreenState extends State<HomeTabsScreen>
    with WidgetsBindingObserver {
  late final ChatService _chatService;
  late final CallService _callService;
  late final FeedService _feedService;
  late final LiveStreamService _liveStreamService;
  late final FeedAudioController _feedAudioController;
  final CupertinoTabController _mobileTabController =
      CupertinoTabController(initialIndex: 0);
  String? _selectedConversationId;
  int _desktopNavIndex = 0; // 0=Feed, 1=Chats, 2=Calls, 3=Support, 4=Mod, 5=Settings
  bool _appBackgrounded = false;
  bool _lastDesktopMode = false;
  bool _webPushBannerDismissed = false;
  bool _webPushEnabling = false;

  Timer? _modTicketTimer;
  Timer? _modBannerHideTimer;
  Timer? _socialBannerHideTimer;
  final Set<String> _knownOpenTicketIds = {};
  bool _modTicketsPrimed = false;
  int _openModTicketCount = 0;
  String? _modTicketBannerText;
  String? _socialBannerText;
  OverlayEntry? _callOverlayEntry;
  bool _overlaySyncScheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _chatService = ChatService(authService: widget.authService);
    _callService = CallService(
      authService: widget.authService,
      chatService: _chatService,
    );
    _feedService = FeedService(authService: widget.authService);
    _feedService.onSocialNotification = _showSocialBanner;
    _liveStreamService = LiveStreamService(authService: widget.authService);
    LiveStreamService.onTapLiveStream = _openLiveStreamGlobally;
    _feedAudioController = FeedAudioController();
    _mobileTabController.addListener(_onMobileTabChanged);
    _chatService.addListener(_onStateChanged);
    _callService.addListener(_onStateChanged);
    _feedService.addListener(_onStateChanged);
    _liveStreamService.addListener(_onStateChanged);
    _boot();
  }

  void _onMobileTabChanged() {
    if (!_lastDesktopMode) {
      unawaited(
        _feedAudioController.setFeedActive(_mobileTabController.index == 0),
      );
    }
  }

  void _syncFeedAudioSuspension() {
    final inCall = _callService.phase != CallPhase.idle;
    unawaited(_feedAudioController.setCallActive(inCall));
    unawaited(
      _feedAudioController.setSuspended(
        _appBackgrounded || inCall,
        releaseAudioSession: !inCall,
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appBackgrounded = state != AppLifecycleState.resumed;
    _syncFeedAudioSuspension();
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(_chatService.refreshConversations());
      unawaited(_callService.refreshCallHistory());
      unawaited(_feedService.refreshFeed());
      unawaited(_liveStreamService.refreshActiveStreams());
      unawaited(PushService.syncTokenForCurrentUser());
      if (widget.authService.currentProfile?.isModerator == true) {
        unawaited(_checkOpenModTickets());
      }
    }
  }

  Future<void> _boot() async {
    await _chatService.initialize();
    await _callService.initialize();
    unawaited(_feedService.initialize());
    unawaited(_liveStreamService.initialize());
    _scheduleCallOverlaySync();
    unawaited(PushService.syncTokenForCurrentUser());
    if (widget.authService.currentProfile?.isModerator == true) {
      await _checkOpenModTickets();
      _modTicketTimer?.cancel();
      _modTicketTimer = Timer.periodic(const Duration(seconds: 15), (_) {
        if (mounted) {
          unawaited(_checkOpenModTickets());
        }
      });
    }
  }

  void _showSocialBanner(String text) {
    if (!mounted) return;
    _socialBannerHideTimer?.cancel();
    setState(() => _socialBannerText = text);
    _socialBannerHideTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) {
        setState(() => _socialBannerText = null);
      }
    });
  }

  void _showModBanner(String text) {
    if (!mounted) return;
    _modBannerHideTimer?.cancel();
    setState(() => _modTicketBannerText = text);
    _modBannerHideTimer = Timer(const Duration(seconds: 8), () {
      if (mounted) {
        setState(() => _modTicketBannerText = null);
      }
    });
  }

  Future<void> _checkOpenModTickets() async {
    if (widget.authService.currentProfile?.isModerator != true) return;
    try {
      final open = await SupportService.modListTickets(status: 'open');
      final reviewCount = await FeedService.modCountReviewPosts();
      final openIds = open.map((t) => t.id).toSet();
      final newTickets =
          open.where((t) => !_knownOpenTicketIds.contains(t.id)).toList();

      _knownOpenTicketIds
        ..clear()
        ..addAll(openIds);

      if (mounted) {
        setState(() => _openModTicketCount = open.length + reviewCount);
      }

      if (!_modTicketsPrimed) {
        _modTicketsPrimed = true;
        if (open.isNotEmpty) {
          final isTr = mounted ? AppStrings.of(context).isTr : true;
          _showModBanner(
            open.length == 1
                ? (isTr
                    ? 'İlgilenmeniz gereken bir ticket var (${open.first.ticketCode})'
                    : 'There is a ticket waiting for you (${open.first.ticketCode})')
                : (isTr
                    ? 'İlgilenmeniz gereken ${open.length} ticket var'
                    : 'There are ${open.length} tickets waiting for you'),
          );
        }
        return;
      }

      if (newTickets.isNotEmpty) {
        final newest = newTickets.first;
        final isTr = mounted ? AppStrings.of(context).isTr : true;
        unawaited(
          NotificationService.showModTicketNotification(
            ticketCode: newest.ticketCode,
            subject: newest.subject,
            categoryPrefix: newest.category.localizedPrefixBadge(isTr),
          ),
        );
        _showModBanner(
          isTr
              ? 'İlgilenmeniz gereken bir ticket var (${newest.ticketCode})'
              : 'There is a ticket waiting for you (${newest.ticketCode})',
        );
      }
    } catch (_) {}
  }

  void _onStateChanged() {
    if (_selectedConversationId != null &&
        !_chatService.conversations
            .any((c) => c.id == _selectedConversationId)) {
      _selectedConversationId = null;
    }
    _scheduleCallOverlaySync();
    _syncFeedAudioSuspension();
    if (mounted) setState(() {});
  }

  void _scheduleCallOverlaySync() {
    if (_overlaySyncScheduled || !mounted) return;
    _overlaySyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _overlaySyncScheduled = false;
      _syncCallOverlayNow();
    });
  }

  void _syncCallOverlayNow() {
    if (!mounted) return;
    final shouldShow = _callService.phase != CallPhase.idle;
    if (shouldShow && _callOverlayEntry == null) {
      final entry = OverlayEntry(
        builder: (_) => AnimatedBuilder(
          animation: _callService,
          builder: (_, __) {
            if (_callService.phase == CallPhase.idle) {
              return const SizedBox.shrink();
            }
            return CallScreen(
              authService: widget.authService,
              chatService: _chatService,
              callService: _callService,
            );
          },
        ),
      );
      Overlay.of(context, rootOverlay: true).insert(entry);
      _callOverlayEntry = entry;
    } else if (!shouldShow && _callOverlayEntry != null) {
      _callOverlayEntry?.remove();
      _callOverlayEntry = null;
    }
  }

  Future<void> _openLiveStreamGlobally(LiveStreamItem stream) async {
    if (!mounted) return;
    final myId = widget.authService.currentProfile?.id;
    final s = AppStrings.of(context);
    if (!stream.isObs && stream.hostId == myId) {
      final endNow = await showCupertinoDialog<bool>(
        context: context,
        builder: (dCtx) => CupertinoAlertDialog(
          title: Text(
            s.isTr ? 'Bu canlı yayın size ait' : 'This live stream is yours',
          ),
          content: Text(
            s.isTr
                ? 'Aktif görünen eski bir WebRTC yayınınız var. Sonlandırmak ister misiniz?'
                : 'You have an active WebRTC live stream. Would you like to end it?',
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
      if (endNow == true && mounted) {
        try {
          await _liveStreamService.endStreamById(stream.id);
        } catch (e) {
          if (mounted) showFriendlyErrorDialog(context, e);
        }
      }
      return;
    }

    final rootNav = Navigator.of(context, rootNavigator: true);
    try {
      await _feedAudioController.setSuspended(true, releaseAudioSession: true);
      await _liveStreamService.joinStream(stream);
      if (!mounted) return;
      await rootNav.push<void>(
        CupertinoPageRoute<void>(
          fullscreenDialog: true,
          builder: (_) => LiveStreamScreen(
            liveStreamService: _liveStreamService,
            feedService: _feedService,
          ),
        ),
      );
    } catch (e) {
      if (mounted) showFriendlyErrorDialog(context, e);
    } finally {
      unawaited(
        _feedAudioController.setSuspended(
          _appBackgrounded || _callService.phase != CallPhase.idle,
          releaseAudioSession: false,
        ),
      );
    }
  }

  @override
  void dispose() {
    if (LiveStreamService.onTapLiveStream == _openLiveStreamGlobally) {
      LiveStreamService.onTapLiveStream = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    _callOverlayEntry?.remove();
    _callOverlayEntry = null;
    _modTicketTimer?.cancel();
    _modBannerHideTimer?.cancel();
    _socialBannerHideTimer?.cancel();
    _chatService.removeListener(_onStateChanged);
    _callService.removeListener(_onStateChanged);
    _liveStreamService.removeListener(_onStateChanged);
    _feedService.removeListener(_onStateChanged);
    _mobileTabController.removeListener(_onMobileTabChanged);
    _mobileTabController.dispose();
    _feedAudioController.dispose();
    _liveStreamService.dispose();
    _feedService.dispose();
    _callService.dispose();
    _chatService.dispose();
    super.dispose();
  }

  int get _totalUnread =>
      _chatService.conversations.fold(0, (sum, c) => sum + c.unreadCount);

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final me = widget.authService.currentProfile;
    if (me != null && me.schoolCode == null) {
      return SchoolOnboardingScreen(
        onSave: (code) async {
          await widget.authService.setInitialSchool(code);
          await _feedService.refreshFeed();
          if (mounted) setState(() {});
        },
        onSignOut: () => unawaited(widget.authService.signOut()),
      );
    }
    final unread = _totalUnread;
    final isMod = me?.isModerator == true;
    final hasSelectedConv = _selectedConversationId != null &&
        _chatService.conversations
            .any((c) => c.id == _selectedConversationId);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 820;
        if (_lastDesktopMode != isDesktop) {
          _lastDesktopMode = isDesktop;
          final active = isDesktop
              ? _desktopNavIndex == 0
              : _mobileTabController.index == 0;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              unawaited(_feedAudioController.setFeedActive(active));
            }
          });
        }
        final Widget mainView = isDesktop
            ? _buildDesktopShell(
                context,
                s: s,
                unread: unread,
                isMod: isMod,
                hasSelectedConv: hasSelectedConv,
              )
            : _buildMobileTabs(context, s, unread);

        return Stack(
          children: [
            mainView,
            if (_callService.phase == CallPhase.idle &&
                _callService.callStatusNote != null)
              Positioned(
                top: 12,
                left: 16,
                right: 16,
                child: SafeArea(
                  bottom: false,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 480),
                      child: HigHoverSurface(
                        onTap: _callService.clearStatusNote,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
                        baseColor: CupertinoColors
                            .secondarySystemGroupedBackground
                            .resolveFrom(context),
                        hoverColor: Color.alphaBlend(
                          CupertinoColors.systemRed.withValues(alpha: 0.14),
                          CupertinoColors.secondarySystemGroupedBackground
                              .resolveFrom(context),
                        ),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: CupertinoColors.systemRed
                              .withValues(alpha: 0.55),
                          width: 1,
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              CupertinoIcons.phone_down_fill,
                              color: CupertinoColors.systemRed,
                              size: 18,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _callService.callStatusNote!,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            HigPointer(
                              child: GestureDetector(
                                onTap: _callService.clearStatusNote,
                                child: Icon(
                                  CupertinoIcons.xmark_circle_fill,
                                  size: 18,
                                  color: CupertinoColors.secondaryLabel
                                      .resolveFrom(context),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (isMod && _modTicketBannerText != null)
              Positioned(
                top: 12,
                left: 16,
                right: 16,
                child: SafeArea(
                  bottom: false,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 480),
                      child: HigHoverSurface(
                        onTap: () {
                          _modBannerHideTimer?.cancel();
                          setState(() => _modTicketBannerText = null);
                          if (isDesktop) {
                            setState(() => _desktopNavIndex = 4);
                          } else {
                            Navigator.of(context, rootNavigator: true).push(
                              CupertinoPageRoute(
                                builder: (_) => ModTicketsScreen(
                                  authService: widget.authService,
                                  onTicketsChanged: _checkOpenModTickets,
                                ),
                              ),
                            );
                          }
                        },
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
                        baseColor: CupertinoColors.secondarySystemGroupedBackground
                            .resolveFrom(context),
                        hoverColor: Color.alphaBlend(
                          CupertinoColors.systemPurple.withValues(alpha: 0.16),
                          CupertinoColors.secondarySystemGroupedBackground
                              .resolveFrom(context),
                        ),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: CupertinoColors.systemPurple
                              .withValues(alpha: 0.55),
                          width: 1,
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              CupertinoIcons.bell_fill,
                              color: CupertinoColors.systemPurple,
                              size: 18,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _modTicketBannerText!,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            HigPointer(
                              child: GestureDetector(
                                onTap: () {
                                  _modBannerHideTimer?.cancel();
                                  setState(() => _modTicketBannerText = null);
                                },
                                child: Icon(
                                  CupertinoIcons.xmark_circle_fill,
                                  size: 18,
                                  color: CupertinoColors.secondaryLabel
                                      .resolveFrom(context),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_socialBannerText != null &&
                _callService.phase == CallPhase.idle)
              Positioned(
                top: (isMod && _modTicketBannerText != null) ? 64 : 12,
                left: 16,
                right: 16,
                child: SafeArea(
                  bottom: false,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 480),
                      child: HigHoverSurface(
                        onTap: () {
                          _socialBannerHideTimer?.cancel();
                          setState(() => _socialBannerText = null);
                          unawaited(_feedService.refreshFeed());
                          if (isDesktop) {
                            setState(() => _desktopNavIndex = 0);
                            unawaited(_feedAudioController.setFeedActive(true));
                          } else {
                            _mobileTabController.index = 0;
                            unawaited(_feedAudioController.setFeedActive(true));
                          }
                        },
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
                        baseColor: CupertinoColors.secondarySystemGroupedBackground
                            .resolveFrom(context),
                        hoverColor: Color.alphaBlend(
                          CupertinoColors.systemPink.withValues(alpha: 0.16),
                          CupertinoColors.secondarySystemGroupedBackground
                              .resolveFrom(context),
                        ),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color:
                              CupertinoColors.systemPink.withValues(alpha: 0.55),
                          width: 1,
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              CupertinoIcons.heart_fill,
                              color: CupertinoColors.systemPink,
                              size: 18,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _socialBannerText!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            HigPointer(
                              child: GestureDetector(
                                onTap: () {
                                  _socialBannerHideTimer?.cancel();
                                  setState(() => _socialBannerText = null);
                                },
                                child: Icon(
                                  CupertinoIcons.xmark_circle_fill,
                                  size: 18,
                                  color: CupertinoColors.secondaryLabel
                                      .resolveFrom(context),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (kIsWeb &&
                !_webPushBannerDismissed &&
                _callService.phase == CallPhase.idle &&
                (PushService.needsWebPushPrompt ||
                    PushService.needsIosPwaInstallHint))
              Positioned(
                bottom: isDesktop ? 20 : 88,
                left: 16,
                right: 16,
                child: SafeArea(
                  top: false,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          color: CupertinoColors.secondarySystemGroupedBackground
                              .resolveFrom(context),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: CupertinoColors.systemBlue
                                .withValues(alpha: 0.45),
                            width: 1,
                          ),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x24000000),
                              blurRadius: 14,
                              offset: Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              CupertinoIcons.bell_fill,
                              color: CupertinoColors.systemBlue,
                              size: 18,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                PushService.needsIosPwaInstallHint
                                    ? (s.isTr
                                        ? 'iPhone\'da kapalı bildirim için: Paylaş → Ana Ekrana Ekle yapıp oradan açın.'
                                        : 'For closed-app notifications on iPhone: Share → Add to Home Screen.')
                                    : (s.isTr
                                        ? 'Kapalıyken bildirim almak için arka plan bildirimlerini açın.'
                                        : 'Enable background push notifications for closed-app alerts.'),
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (PushService.needsWebPushPrompt) ...[
                              const SizedBox(width: 8),
                              HigPointer(
                                child: CupertinoButton(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  minimumSize: const Size(30, 30),
                                  color: CupertinoColors.systemBlue,
                                  borderRadius: BorderRadius.circular(8),
                                  onPressed: _webPushEnabling
                                      ? null
                                      : () async {
                                          setState(
                                            () => _webPushEnabling = true,
                                          );
                                          try {
                                            await PushService
                                                .enableWebPushFromUserGesture();
                                          } finally {
                                            if (mounted) {
                                              setState(() {
                                                _webPushEnabling = false;
                                                if (NotificationService
                                                        .webPermissionStatus ==
                                                    'granted') {
                                                  _webPushBannerDismissed =
                                                      true;
                                                }
                                              });
                                            }
                                          }
                                        },
                                  child: _webPushEnabling
                                      ? const CupertinoActivityIndicator(
                                          color: CupertinoColors.white,
                                          radius: 7,
                                        )
                                      : Text(
                                          s.isTr ? 'Aç' : 'Enable',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                            color: CupertinoColors.white,
                                          ),
                                        ),
                                ),
                              ),
                            ],
                            const SizedBox(width: 6),
                            HigPointer(
                              child: GestureDetector(
                                onTap: () => setState(
                                  () => _webPushBannerDismissed = true,
                                ),
                                child: Icon(
                                  CupertinoIcons.xmark_circle_fill,
                                  size: 18,
                                  color: CupertinoColors.secondaryLabel
                                      .resolveFrom(context),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildDesktopShell(
    BuildContext context, {
    required AppStrings s,
    required int unread,
    required bool isMod,
    required bool hasSelectedConv,
  }) {
    final navIndex =
        (!isMod && _desktopNavIndex == 4) ? 0 : _desktopNavIndex;

    Widget content;
    switch (navIndex) {
      case 0:
        content = FeedScreen(
          authService: widget.authService,
          feedService: _feedService,
          feedAudioController: _feedAudioController,
          chatService: _chatService,
          callService: _callService,
          liveStreamService: _liveStreamService,
        );
      case 1:
        content = Row(
          children: [
            SizedBox(
              width: 340,
              child: ChatsListScreen(
                authService: widget.authService,
                chatService: _chatService,
                callService: _callService,
                selectedConversationId: _selectedConversationId,
                onSelectConversation: (conv) {
                  setState(() => _selectedConversationId = conv.id);
                },
              ),
            ),
            Container(
              width: 0.5,
              color: CupertinoColors.separator.resolveFrom(context),
            ),
            Expanded(
              child: hasSelectedConv
                  ? ChatRoomScreen(
                      key: ValueKey(_selectedConversationId),
                      conversationId: _selectedConversationId!,
                      authService: widget.authService,
                      chatService: _chatService,
                      callService: _callService,
                      embedded: true,
                    )
                  : CupertinoPageScaffold(
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              CupertinoIcons.chat_bubble_2,
                              size: 64,
                              color: CupertinoColors.tertiaryLabel
                                  .resolveFrom(context),
                            ),
                            const SizedBox(height: 12),
                            Text(
                              s.appName,
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              s.selectChatPrompt,
                              style: TextStyle(
                                color: CupertinoColors.secondaryLabel
                                    .resolveFrom(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
          ],
        );
      case 2:
        content = CallsHistoryScreen(
          authService: widget.authService,
          chatService: _chatService,
          callService: _callService,
        );
      case 3:
        content = SupportTicketsScreen(
          authService: widget.authService,
          embedded: true,
        );
      case 4:
        content = ModTicketsScreen(
          authService: widget.authService,
          feedService: _feedService,
          feedAudioController: _feedAudioController,
          embedded: true,
          onTicketsChanged: _checkOpenModTickets,
        );
      default:
        content = SettingsScreen(
          appState: widget.appState,
          authService: widget.authService,
          feedService: _feedService,
          feedAudioController: _feedAudioController,
          chatService: _chatService,
          callService: _callService,
          onSignedOut: widget.onSignedOut,
        );
    }

    return Row(
      children: [
        Container(
          width: 78,
          color: CupertinoColors.secondarySystemGroupedBackground
              .resolveFrom(context),
          child: SafeArea(
            child: Column(
              children: [
                const SizedBox(height: 14),
                const EkipChatLogo(size: 42, borderRadius: 12),
                const SizedBox(height: 22),
                _railItem(
                  context,
                  icon: CupertinoIcons.sparkles,
                  label: s.tabFeed,
                  selected: navIndex == 0,
                  onTap: () {
                    setState(() => _desktopNavIndex = 0);
                    unawaited(_feedAudioController.setFeedActive(true));
                  },
                ),
                _railItem(
                  context,
                  icon: CupertinoIcons.chat_bubble_2_fill,
                  label: s.tabChats,
                  selected: navIndex == 1,
                  badgeCount: unread,
                  onTap: () {
                    setState(() => _desktopNavIndex = 1);
                    unawaited(_feedAudioController.setFeedActive(false));
                  },
                ),
                _railItem(
                  context,
                  icon: CupertinoIcons.phone_fill,
                  label: s.tabCalls,
                  selected: navIndex == 2,
                  onTap: () {
                    setState(() => _desktopNavIndex = 2);
                    unawaited(_feedAudioController.setFeedActive(false));
                  },
                ),
                _railItem(
                  context,
                  icon: CupertinoIcons.tickets_fill,
                  label: s.tabSupport,
                  selected: navIndex == 3,
                  onTap: () {
                    setState(() => _desktopNavIndex = 3);
                    unawaited(_feedAudioController.setFeedActive(false));
                  },
                ),
                if (isMod)
                  _railItem(
                    context,
                    icon: CupertinoIcons.shield_fill,
                    label: 'MOD',
                    selected: navIndex == 4,
                    badgeCount: _openModTicketCount,
                    accentColor: CupertinoColors.systemPurple,
                    onTap: () {
                      setState(() => _desktopNavIndex = 4);
                      unawaited(_feedAudioController.setFeedActive(false));
                    },
                  ),
                const Spacer(),
                _railItem(
                  context,
                  icon: CupertinoIcons.settings_solid,
                  label: s.tabSettings,
                  selected: navIndex == 5,
                  onTap: () {
                    setState(() => _desktopNavIndex = 5);
                    unawaited(_feedAudioController.setFeedActive(false));
                  },
                ),
                const SizedBox(height: 14),
              ],
            ),
          ),
        ),
        Container(
          width: 0.5,
          color: CupertinoColors.separator.resolveFrom(context),
        ),
        Expanded(child: content),
      ],
    );
  }

  Widget _railItem(
    BuildContext context, {
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
    int badgeCount = 0,
    Color accentColor = CupertinoColors.systemBlue,
  }) {
    final secondaryColor = CupertinoColors.secondaryLabel.resolveFrom(context);
    return HigHoverBuilder(
      onTap: onTap,
      builder: (context, hovered, pressed) {
        final active = selected || hovered || pressed;
        final color = active ? accentColor : secondaryColor;
        final Color? bgColor;
        if (selected || pressed) {
          bgColor = accentColor.withValues(alpha: 0.18);
        } else if (hovered) {
          bgColor = accentColor.withValues(alpha: 0.12);
        } else {
          bgColor = null;
        }

        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 66,
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(icon, size: 22, color: color),
                  if (badgeCount > 0)
                    Positioned(
                      right: -9,
                      top: -4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: CupertinoColors.systemRed,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          badgeCount > 99 ? '99+' : '$badgeCount',
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildMobileTabs(BuildContext context, AppStrings s, int unread) {
    final isDark = CupertinoTheme.brightnessOf(context) == Brightness.dark;
    return CupertinoTabScaffold(
      controller: _mobileTabController,
      tabBar: CupertinoTabBar(
        height: 58,
        iconSize: 24,
        backgroundColor:
            isDark ? const Color(0xFF141416) : const Color(0xFFF8F8FA),
        border: Border(
          top: BorderSide(
            color: CupertinoColors.separator.resolveFrom(context),
            width: 0.5,
          ),
        ),
        items: [
          BottomNavigationBarItem(
            icon: const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Icon(CupertinoIcons.sparkles),
            ),
            label: s.tabFeed,
          ),
          BottomNavigationBarItem(
            icon: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  const Icon(CupertinoIcons.chat_bubble_2_fill),
                  if (unread > 0)
                    Positioned(
                      right: -8,
                      top: -4,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: CupertinoColors.systemRed,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          unread > 99 ? '99+' : '$unread',
                          style: const TextStyle(
                            color: CupertinoColors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            label: s.tabChats,
          ),
          BottomNavigationBarItem(
            icon: const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Icon(CupertinoIcons.phone_fill),
            ),
            label: s.tabCalls,
          ),
          BottomNavigationBarItem(
            icon: const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Icon(CupertinoIcons.settings_solid),
            ),
            label: s.tabSettings,
          ),
        ],
      ),
      tabBuilder: (context, index) {
        return CupertinoTabView(
          builder: (context) {
            switch (index) {
              case 0:
                return FeedScreen(
                  authService: widget.authService,
                  feedService: _feedService,
                  feedAudioController: _feedAudioController,
                  chatService: _chatService,
                  callService: _callService,
                  liveStreamService: _liveStreamService,
                );
              case 1:
                return ChatsListScreen(
                  authService: widget.authService,
                  chatService: _chatService,
                  callService: _callService,
                );
              case 2:
                return CallsHistoryScreen(
                  authService: widget.authService,
                  chatService: _chatService,
                  callService: _callService,
                );
              default:
                return SettingsScreen(
                  appState: widget.appState,
                  authService: widget.authService,
                  feedService: _feedService,
                  feedAudioController: _feedAudioController,
                  chatService: _chatService,
                  callService: _callService,
                  onSignedOut: widget.onSignedOut,
                );
            }
          },
        );
      },
    );
  }
}
