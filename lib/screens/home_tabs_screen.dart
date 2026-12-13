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
import 'chats_list_screen.dart';
import 'settings_screen.dart';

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

    return Stack(
      children: [
        CupertinoTabScaffold(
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
        ),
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
  }
}
