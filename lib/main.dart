import 'package:flutter/cupertino.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config/app_config.dart';
import 'screens/auth_screen.dart';
import 'screens/home_tabs_screen.dart';
import 'screens/setup_server_screen.dart';
import 'services/app_state.dart';
import 'services/auth_service.dart';
import 'services/notification_service.dart';
import 'services/update_service.dart';
import 'theme/hig_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppConfig.load();
  await NotificationService.initialize();

  final appState = AppState();
  await appState.load();

  if (AppConfig.isConfigured) {
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      publishableKey: AppConfig.supabaseAnonKey,
    );
  }

  runApp(EkipChatApp(appState: appState));
}

class EkipChatApp extends StatefulWidget {
  final AppState appState;

  const EkipChatApp({super.key, required this.appState});

  @override
  State<EkipChatApp> createState() => _EkipChatAppState();
}

class _EkipChatAppState extends State<EkipChatApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  final AuthService _authService = AuthService();
  bool _checkingSession = true;
  bool _serverReady = AppConfig.isConfigured;

  @override
  void initState() {
    super.initState();
    widget.appState.addListener(_onChanged);
    _authService.addListener(_onChanged);
    _restoreIfConfigured();
  }

  @override
  void dispose() {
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
    try {
      await _authService.tryRestoreSession();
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
    if (!_serverReady) {
      home = SetupServerScreen(
        onConfigured: () {
          setState(() {
            _serverReady = true;
            _checkingSession = true;
          });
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
