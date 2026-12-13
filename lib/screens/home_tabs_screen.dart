import 'dart:async';

import 'package:flutter/cupertino.dart';

import '../l10n/app_strings.dart';
import '../services/app_state.dart';
import '../services/auth_service.dart';
import '../services/call_service.dart';
import '../services/chat_service.dart';
import '../services/push_service.dart';
import 'call_screen.dart';
import 'calls_history_screen.dart';
import 'chat_room_screen.dart';
import 'chats_list_screen.dart';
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
  String? _selectedConversationId;
  int _desktopNavIndex = 0; // 0=Chats, 1=Calls, 2=Support, 3=Mod, 4=Settings

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _chatService = ChatService(authService: widget.authService);
    _callService = CallService(
      authService: widget.authService,
      chatService: _chatService,
    );
    _chatService.addListener(_onStateChanged);
    _callService.addListener(_onStateChanged);
    _boot();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(_chatService.refreshConversations());
    }
  }

  Future<void> _boot() async {
    await _chatService.initialize();
    await _callService.initialize();
    unawaited(PushService.syncTokenForCurrentUser());
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _chatService.removeListener(_onStateChanged);
    _callService.removeListener(_onStateChanged);
    _callService.dispose();
    _chatService.dispose();
    super.dispose();
  }

  int get _totalUnread =>
      _chatService.conversations.fold(0, (sum, c) => sum + c.unreadCount);

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final unread = _totalUnread;
    final isMod = widget.authService.currentProfile?.isModerator == true;
    final hasSelectedConv = _selectedConversationId != null &&
        _chatService.conversations
            .any((c) => c.id == _selectedConversationId);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 820;
        final Widget mainView = isDesktop
            ? _buildDesktopShell(
                context,
                s: s,
                unread: unread,
                isMod: isMod,
                hasSelectedConv: hasSelectedConv,
              )
            : _buildMobileTabs(s, unread);

        return Stack(
          children: [
            mainView,
            if (_callService.phase != CallPhase.idle)
              Positioned.fill(
                child: CallScreen(
                  authService: widget.authService,
                  chatService: _chatService,
                  callService: _callService,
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
        (!isMod && _desktopNavIndex == 3) ? 0 : _desktopNavIndex;

    Widget content;
    switch (navIndex) {
      case 0:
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
                              'Sohbet seçin veya yeni bir mesaj başlatın.',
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
      case 1:
        content = CallsHistoryScreen(
          authService: widget.authService,
          chatService: _chatService,
          callService: _callService,
        );
      case 2:
        content = SupportTicketsScreen(
          authService: widget.authService,
          embedded: true,
        );
      case 3:
        content = ModTicketsScreen(
          authService: widget.authService,
          embedded: true,
        );
      default:
        content = SettingsScreen(
          appState: widget.appState,
          authService: widget.authService,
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
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: CupertinoColors.systemBlue,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    CupertinoIcons.lock_shield_fill,
                    color: CupertinoColors.white,
                    size: 22,
                  ),
                ),
                const SizedBox(height: 22),
                _railItem(
                  context,
                  icon: CupertinoIcons.chat_bubble_2_fill,
                  label: s.tabChats,
                  selected: navIndex == 0,
                  badgeCount: unread,
                  onTap: () => setState(() => _desktopNavIndex = 0),
                ),
                _railItem(
                  context,
                  icon: CupertinoIcons.phone_fill,
                  label: s.tabCalls,
                  selected: navIndex == 1,
                  onTap: () => setState(() => _desktopNavIndex = 1),
                ),
                _railItem(
                  context,
                  icon: CupertinoIcons.tickets_fill,
                  label: 'Destek',
                  selected: navIndex == 2,
                  onTap: () => setState(() => _desktopNavIndex = 2),
                ),
                if (isMod)
                  _railItem(
                    context,
                    icon: CupertinoIcons.shield_fill,
                    label: 'MOD',
                    selected: navIndex == 3,
                    accentColor: CupertinoColors.systemPurple,
                    onTap: () => setState(() => _desktopNavIndex = 3),
                  ),
                const Spacer(),
                _railItem(
                  context,
                  icon: CupertinoIcons.settings_solid,
                  label: s.tabSettings,
                  selected: navIndex == 4,
                  onTap: () => setState(() => _desktopNavIndex = 4),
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
    final color = selected
        ? accentColor
        : CupertinoColors.secondaryLabel.resolveFrom(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 66,
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: selected ? accentColor.withValues(alpha: 0.14) : null,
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
      ),
    );
  }

  Widget _buildMobileTabs(AppStrings s, int unread) {
    return CupertinoTabScaffold(
      tabBar: CupertinoTabBar(
        items: [
          BottomNavigationBarItem(
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                const Icon(CupertinoIcons.chat_bubble_2_fill),
                if (unread > 0)
                  Positioned(
                    right: -8,
                    top: -3,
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
            label: s.tabChats,
          ),
          BottomNavigationBarItem(
            icon: const Icon(CupertinoIcons.phone_fill),
            label: s.tabCalls,
          ),
          BottomNavigationBarItem(
            icon: const Icon(CupertinoIcons.settings_solid),
            label: s.tabSettings,
          ),
        ],
      ),
      tabBuilder: (context, index) {
        return CupertinoTabView(
          builder: (context) {
            switch (index) {
              case 0:
                return ChatsListScreen(
                  authService: widget.authService,
                  chatService: _chatService,
                  callService: _callService,
                );
              case 1:
                return CallsHistoryScreen(
                  authService: widget.authService,
                  chatService: _chatService,
                  callService: _callService,
                );
              default:
                return SettingsScreen(
                  appState: widget.appState,
                  authService: widget.authService,
                  onSignedOut: widget.onSignedOut,
                );
            }
          },
        );
      },
    );
  }
}
