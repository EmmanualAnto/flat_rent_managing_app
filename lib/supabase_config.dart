import 'package:supabase_flutter/supabase_flutter.dart';
import 'app_config.dart';

/// Connection details for the Supabase project.
///
/// Values are provided at compile/run time via `--dart-define` or
/// `--dart-define-from-file` and validated by [AppConfig]. In demo mode,
/// Supabase is never initialized and no network requests are made.
///
/// The app does not use Supabase Auth. Sign-in happens inside Postgres
/// (`app_login`), and every request afterwards carries the session token in the
/// [tokenHeader] header. Row level security reads that header through
/// `app.session_user_id()` to decide which rows the caller may see.
class SupabaseConfig {
  static String get url => AppConfig.supabaseUrl;
  static String get publishableKey => AppConfig.supabasePublishableKey;

  static const String tokenHeader = 'x-app-token';

  static bool _initialized = false;

  static bool get isInitialized => _initialized;

  /// Initializes [Supabase] for live (`dev` / `prod`) environments.
  ///
  /// Throws a [StateError] if called in demo mode or with invalid
  /// credentials.
  static Future<void> initialize() async {
    final cfg = AppConfig.current;
    if (cfg.isDemoMode) {
      throw StateError('SupabaseConfig.initialize() cannot be called in demo mode.');
    }
    if (cfg.configError != null) {
      throw StateError(cfg.configError!);
    }
    await Supabase.initialize(
      url: cfg.supabaseUrl,
      publishableKey: cfg.supabasePublishableKey,
    );
    _initialized = true;
  }

  static SupabaseClient get client {
    if (AppConfig.isDemoMode) {
      throw StateError('Supabase client is disabled in offline demo mode.');
    }
    if (!_initialized) {
      throw StateError('SupabaseConfig.initialize() has not been called.');
    }
    return Supabase.instance.client;
  }

  /// Attaches [token] to every subsequent request, or clears it when null.
  static void useToken(String? token) {
    if (AppConfig.isDemoMode || !_initialized) return;
    client.headers = (token == null || token.isEmpty)
        ? const <String, String>{}
        : <String, String>{tokenHeader: token};
  }
}
