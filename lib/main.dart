import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app_config.dart';
import 'providers/app_provider.dart';
import 'providers/auth_provider.dart';
import 'screens/login_screen.dart';
import 'screens/main_shell.dart';
import 'services/app_navigation.dart';
import 'supabase_config.dart';
import 'theme.dart';
import 'utils/web_splash_bridge.dart';
import 'widgets/brand_logo.dart';
import 'widgets/connection_error_screen.dart';
import 'widgets/motion_splash_screen.dart';
import 'widgets/screen_skeletons.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await SharedPreferences.getInstance();
  } catch (_) {}

  final configError = AppConfig.configError;
  if (configError != null) {
    runApp(_ConfigErrorApp(message: configError));
    return;
  }

  if (!AppConfig.isDemoMode) {
    try {
      await SupabaseConfig.initialize();
    } catch (e) {
      runApp(_ConfigErrorApp(message: 'Failed to initialize Supabase: $e'));
      return;
    }
  }

  runApp(const MyApp());
}

class _ConfigErrorApp extends StatelessWidget {
  final String message;
  const _ConfigErrorApp({required this.message});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Rent Manager — Configuration Error',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.theme,
      home: Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(
                            Icons.error_outline,
                            color: AppTheme.danger,
                            size: 28,
                          ),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Environment Configuration Error',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Text(message, style: const TextStyle(fontSize: 14)),
                      const SizedBox(height: 16),
                      const Text(
                        'Run with --dart-define-from-file=env.demo.json for offline demo mode, '
                        'or copy env.dev.example.json to env.dev.json and pass '
                        '--dart-define-from-file=env.dev.json.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MyApp extends StatefulWidget {
  @visibleForTesting
  final bool enableSplash;

  @visibleForTesting
  final Future<void> Function()? onExitConfirmed;

  const MyApp({super.key, this.enableSplash = true, this.onExitConfirmed});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  static const _routeParser = AppRouteInformationParser();
  late final AppRouterDelegate _routerDelegate;
  final RootBackButtonDispatcher _backButtonDispatcher =
      RootBackButtonDispatcher();

  @override
  void initState() {
    super.initState();
    _routerDelegate = AppRouterDelegate(
      child: RootGate(enableSplash: widget.enableSplash),
      onExitConfirmedOverride: widget.onExitConfirmed,
    );
  }

  @override
  void dispose() {
    _routerDelegate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()..restore()),
        ChangeNotifierProvider(create: (_) => AppProvider()),
      ],
      child: MaterialApp.router(
        title: 'Flat Rent Manager',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.theme,
        routerDelegate: _routerDelegate,
        routeInformationParser: _routeParser,
        backButtonDispatcher: _backButtonDispatcher,
        builder: (context, child) => GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () {
            final currentFocus = FocusManager.instance.primaryFocus;
            if (currentFocus != null &&
                currentFocus.context != null &&
                currentFocus is! FocusScopeNode) {
              currentFocus.unfocus();
            }
          },
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    );
  }
}

class RootGate extends StatefulWidget {
  final bool enableSplash;

  /// Optional test override simulating whether the web bootstrap splash already
  /// handled the cold-launch video.
  @visibleForTesting
  final bool? webSplashHandledOverride;

  /// Optional test callback invoked when RootGate notifies the web splash that
  /// the initial screen is ready.
  @visibleForTesting
  final VoidCallback? onWebAppReady;

  const RootGate({
    super.key,
    this.enableSplash = true,
    this.webSplashHandledOverride,
    this.onWebAppReady,
  });

  @override
  State<RootGate> createState() => _RootGateState();
}

class _RootGateState extends State<RootGate> {
  bool get _handledByWebSplash =>
      widget.webSplashHandledOverride ?? webSplashHandled;

  late bool _splashDone = !widget.enableSplash || _handledByWebSplash;
  bool _notifiedWebReady = false;
  bool _precacheStarted = false;
  bool _logosReady = false;
  Timer? _logoReadyCapTimer;
  String? _preboundSessionKey;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_precacheStarted) {
      _precacheStarted = true;
      // Pre-cache bundled startup logos concurrently while the splash plays so
      // LoginScreen and HomeScreen paint their logos on frame 1 with no pop-in.
      unawaited(
        BrandAssets.precacheStartupLogos(context).whenComplete(() {
          _logoReadyCapTimer?.cancel();
          if (!mounted || _logosReady) return;
          setState(() => _logosReady = true);
        }),
      );
    }
  }

  @override
  void dispose() {
    _logoReadyCapTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();

    // Never add artificial startup delay if asset precaching is unusually slow:
    // cap waiting to 300ms once auth restoration completes.
    if (!auth.restoring && !_logosReady && _logoReadyCapTimer == null) {
      _logoReadyCapTimer = Timer(const Duration(milliseconds: 300), () {
        if (!mounted || _logosReady) return;
        setState(() => _logosReady = true);
      });
    }

    // Begin hydrating AppProvider concurrently while the splash video plays
    // when an authenticated session is restored early.
    if (!auth.restoring && auth.isLoggedIn) {
      final sessionKey = '${auth.user?['id']}';
      if (_preboundSessionKey != sessionKey) {
        _preboundSessionKey = sessionKey;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          context.read<AppProvider>().bindSession(sessionKey);
        });
      }
    } else if (!auth.restoring && !auth.isLoggedIn) {
      if (_preboundSessionKey != null) {
        // Signed out: drop the previous account's in-memory records and
        // ignore any response still in flight for that account.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          context.read<AppProvider>().unbindSession();
        });
      }
      _preboundSessionKey = null;
    }

    // Signal the web bootstrap splash once session restoration AND logo
    // precaching finish so the video crossfades directly into a fully rendered
    // Login or Home screen on its very first visible frame.
    if (_handledByWebSplash &&
        !auth.restoring &&
        _logosReady &&
        !_notifiedWebReady) {
      _notifiedWebReady = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        (widget.onWebAppReady ?? notifyWebAppReady)();
      });
    }

    final Widget child;
    if (!_splashDone) {
      child = MotionSplashScreen(
        key: const ValueKey('motion_splash'),
        holdUntilReady: auth.restoring || !_logosReady,
        onFinished: () {
          if (mounted) setState(() => _splashDone = true);
        },
      );
    } else if (auth.restoring || (_handledByWebSplash && !_logosReady)) {
      child = _handledByWebSplash
          ? const ColoredBox(
              key: ValueKey('web_splash_hold'),
              color: MotionSplashScreen.backgroundColor,
              child: SizedBox.expand(),
            )
          : const StartupLoadingScreen(key: ValueKey('startup_loading'));
    } else if (auth.isLoggedIn) {
      child = const MainShell(key: ValueKey('main_shell'));
    } else if (auth.connectionFailed) {
      child = ConnectionErrorScreen(
        key: const ValueKey('connection_error'),
        onRetry: () => context.read<AuthProvider>().restore(),
        onUseDifferentAccount: () =>
            context.read<AuthProvider>().discardSavedSession(),
      );
    } else {
      child = const LoginScreen(key: ValueKey('login_screen'));
    }

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      child: child,
    );
  }
}
