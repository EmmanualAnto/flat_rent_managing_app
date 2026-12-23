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

  static String? _activeToken;
  static int _epoch = 0;

  /// Incremented every time the active session token changes. Fetches compare
  /// it before and after a request so a snapshot that straddled an account
  /// switch (and may have used another account's headers) is never applied.
  static int get sessionEpoch => _epoch;

  /// Attaches [token] to every subsequent request, or clears it when null.
  static void useToken(String? token) {
    final next = (token == null || token.isEmpty) ? null : token;
    if (next != _activeToken) _epoch++;
    _activeToken = next;
    if (AppConfig.isDemoMode || !_initialized) return;
    client.headers = _activeToken == null
        ? const <String, String>{}
        : <String, String>{tokenHeader: _activeToken!};
  }

  /// Re-applies the active session token right before authenticated reads.
  ///
  /// Row level security answers requests without a valid token with HTTP 200
  /// and an empty list (not an error), so a missing header would otherwise be
  /// indistinguishable from a genuinely empty account.
  static void reapplyToken() {
    if (AppConfig.isDemoMode || !_initialized || _activeToken == null) return;
    final current = client.headers[tokenHeader];
    if (current != _activeToken) useToken(_activeToken);
  }
}
