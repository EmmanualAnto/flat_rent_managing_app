import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'app_config.dart';
import 'providers/app_provider.dart';
import 'providers/auth_provider.dart';
import 'screens/login_screen.dart';
import 'screens/main_shell.dart';
import 'supabase_config.dart';
import 'theme.dart';
import 'widgets/exit_confirmation_scope.dart';
import 'widgets/screen_skeletons.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try { await SharedPreferences.getInstance(); } catch (_) {}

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
                          Icon(Icons.error_outline, color: AppTheme.danger, size: 28),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Environment Configuration Error',
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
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
                        style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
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

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()..restore()),
        ChangeNotifierProvider(create: (_) => AppProvider()),
      ],
      child: MaterialApp(
        title: 'Flat Rent Manager',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.theme,
        home: const ExitConfirmationScope(child: RootGate()),
      ),
    );
  }
}

class RootGate extends StatelessWidget {
  const RootGate({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final Widget child;
    if (auth.restoring) {
      child = const StartupLoadingScreen(key: ValueKey('startup_loading'));
    } else if (auth.isLoggedIn) {
      child = const MainShell(key: ValueKey('main_shell'));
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
