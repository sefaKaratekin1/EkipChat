import 'package:flutter/cupertino.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config/app_config.dart';
import 'screens/auth_screen.dart';
import 'screens/home_tabs_screen.dart';
import 'screens/setup_server_screen.dart';
import 'services/app_state.dart';
import 'services/auth_service.dart';
import 'services/link_history_service.dart';
import 'services/notification_service.dart';
import 'services/update_service.dart';
import 'services/web_bridge.dart';
import 'theme/hig_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    await AppConfig.load();
  } catch (_) {}

  try {
    await NotificationService.initialize();
  } catch (_) {}

  try {
    await LinkHistoryService.instance.load();
  } catch (_) {}

  final appState = AppState();
  try {
    await appState.load();
  } catch (_) {}

  var supabaseReady = false;
  String? startupError;

  if (AppConfig.isConfigured &&
      AppConfig.isValidHttpsUrl(AppConfig.supabaseUrl) &&
      !AppConfig.isForbiddenSecretKey(AppConfig.supabaseAnonKey)) {
    try {
      await Supabase.initialize(
        url: AppConfig.supabaseUrl.trim(),
        publishableKey: AppConfig.supabaseAnonKey.trim(),
      );
      supabaseReady = true;
    } catch (e) {
      startupError = e.toString();
    }
  }

  runApp(
    EkipChatApp(
      appState: appState,
      startupError: startupError,
      supabaseInitialized: supabaseReady,
    ),
  );
}

class EkipChatApp extends StatefulWidget {
  final AppState appState;
  final String? startupError;
  final bool supabaseInitialized;

  const EkipChatApp({
    super.key,
    required this.appState,
    this.startupError,
    this.supabaseInitialized = true,
  });

  @override
  State<EkipChatApp> createState() => _EkipChatAppState();
}

class _EkipChatAppState extends State<EkipChatApp> with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  final AuthService _authService = AuthService();
  bool _checkingSession = true;
  late bool _serverReady =
      widget.supabaseInitialized && AppConfig.isConfigured;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.appState.addListener(_onChanged);
    _authService.addListener(_onChanged);
    _restoreIfConfigured();
    if (_serverReady) {
      UpdateService.startRealtimeWatch(_navigatorKey);
    }
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    widget.appState.syncWithDeviceLanguageIfAuto();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted && _serverReady) {
      final navCtx = _navigatorKey.currentContext;
      if (navCtx != null) {
        UpdateService.checkAndPrompt(navCtx);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    UpdateService.stopRealtimeWatch();
    widget.appState.removeListener(_onChanged);
    _authService.removeListener(_onChanged);
    _authService.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _restoreIfConfigured() async {
    if (!_serverReady) {
      setState(() => _checkingSession = false);
      return;
    }
    final pendingDemo = consumeWebDemoLogin();
    try {
      await _authService.tryRestoreSession();
      if (pendingDemo != null) {
        final demoUser = pendingDemo['username']!;
        final demoPass = pendingDemo['password']!;
        final currentUser =
            (_authService.currentProfile?.username ?? '').toLowerCase();
        if (!_authService.isAuthenticated ||
            currentUser != demoUser.toLowerCase()) {
          if (_authService.isAuthenticated) {
            try {
              await _authService.signOut();
            } catch (_) {}
          }
          try {
            await _authService.signInWithUsername(
              username: demoUser,
              password: demoPass,
              unlockingLabel: widget.appState.locale.languageCode == 'tr'
                  ? 'Demo hesabına giriş yapılıyor...'
                  : 'Signing in to demo account...',
            );
          } catch (_) {}
        }
      }
    } finally {
      if (mounted) {
        setState(() => _checkingSession = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final navCtx = _navigatorKey.currentContext;
          if (mounted && navCtx != null) {
            UpdateService.checkAndPrompt(navCtx);
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final platformBrightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final effectiveBrightness =
        widget.appState.forcedBrightness ?? platformBrightness;

    Widget home;
    if (widget.startupError != null && !_serverReady) {
      home = CupertinoPageScaffold(
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    CupertinoIcons.exclamationmark_triangle_fill,
                    size: 44,
                    color: CupertinoColors.systemRed,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    widget.appState.locale.languageCode == 'tr'
                        ? 'Bağlantı Başlatılamadı'
                        : 'Connection Failed',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    widget.startupError!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13,
                      color: CupertinoColors.secondaryLabel,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    } else if (!_serverReady) {
      home = SetupServerScreen(
        onConfigured: () {
          setState(() {
            _serverReady = true;
            _checkingSession = true;
          });
          UpdateService.startRealtimeWatch(_navigatorKey);
          _restoreIfConfigured();
        },
      );
    } else if (_checkingSession) {
      home = const CupertinoPageScaffold(
        child: Center(child: CupertinoActivityIndicator(radius: 16)),
      );
    } else if (_authService.isAuthenticated) {
      home = HomeTabsScreen(
        appState: widget.appState,
        authService: _authService,
        onSignedOut: () => setState(() {}),
      );
    } else {
      home = AuthScreen(
        authService: _authService,
        onAuthenticated: () => setState(() {}),
      );
    }

    return CupertinoApp(
      navigatorKey: _navigatorKey,
      title: 'EkipChat',
      debugShowCheckedModeBanner: false,
      theme: HigTheme.buildCupertinoTheme(effectiveBrightness),
      locale: widget.appState.locale,
      supportedLocales: const [
        Locale('tr'),
        Locale('en'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: home,
    );
  }
}
