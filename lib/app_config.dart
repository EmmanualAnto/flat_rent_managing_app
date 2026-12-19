import 'package:flutter/foundation.dart';

/// Runtime environment for the application.
enum AppEnvironment { demo, dev, prod }

/// Immutable environment configuration resolved from compile-time `--dart-define`
/// values or constructed explicitly in tests.
class EnvironmentConfig {
  final AppEnvironment environment;
  final bool isDemoMode;
  final String supabaseUrl;
  final String supabasePublishableKey;
  final String? configError;

  const EnvironmentConfig({
    required this.environment,
    required this.isDemoMode,
    required this.supabaseUrl,
    required this.supabasePublishableKey,
    this.configError,
  });

  String get environmentLabel {
    switch (environment) {
      case AppEnvironment.demo:
        return 'demo';
      case AppEnvironment.dev:
        return 'dev';
      case AppEnvironment.prod:
        return 'prod';
    }
  }

  bool get isValid => configError == null;

  /// Resolves an [EnvironmentConfig] from raw environment inputs and validates
  /// that live modes (`dev` / `prod`) provide valid, non-placeholder Supabase
  /// credentials.
  factory EnvironmentConfig.resolve({
    String appEnv = '',
    bool hasDemoModeFlag = false,
    bool demoModeFlag = true,
    String supabaseUrl = '',
    String supabasePublishableKey = '',
    String supabaseAnonKey = '',
  }) {
    final normalizedEnv = appEnv.trim().toLowerCase();
    final trimmedUrl = supabaseUrl.trim();
    final resolvedKey = supabasePublishableKey.trim().isNotEmpty
        ? supabasePublishableKey.trim()
        : supabaseAnonKey.trim();

    if (normalizedEnv.isNotEmpty &&
        normalizedEnv != 'demo' &&
        normalizedEnv != 'dev' &&
        normalizedEnv != 'prod') {
      return EnvironmentConfig(
        environment: AppEnvironment.demo,
        isDemoMode: true,
        supabaseUrl: '',
        supabasePublishableKey: '',
        configError:
            'Invalid APP_ENV "$appEnv". Expected "demo", "dev", or "prod".',
      );
    }

    late final AppEnvironment env;
    if (normalizedEnv == 'demo') {
      env = AppEnvironment.demo;
    } else if (normalizedEnv == 'dev') {
      env = AppEnvironment.dev;
    } else if (normalizedEnv == 'prod') {
      env = AppEnvironment.prod;
    } else {
      env = (hasDemoModeFlag && !demoModeFlag)
          ? AppEnvironment.dev
          : AppEnvironment.demo;
    }

    if (env == AppEnvironment.prod && hasDemoModeFlag && demoModeFlag) {
      return const EnvironmentConfig(
        environment: AppEnvironment.prod,
        isDemoMode: false,
        supabaseUrl: '',
        supabasePublishableKey: '',
        configError: 'DEMO_MODE cannot be true when APP_ENV is "prod".',
      );
    }

    final isDemo = hasDemoModeFlag ? demoModeFlag : env == AppEnvironment.demo;

    if (isDemo) {
      return const EnvironmentConfig(
        environment: AppEnvironment.demo,
        isDemoMode: true,
        supabaseUrl: '',
        supabasePublishableKey: '',
      );
    }

    final error = _validateLiveCredentials(trimmedUrl, resolvedKey);
    return EnvironmentConfig(
      environment: env,
      isDemoMode: false,
      supabaseUrl: error == null ? trimmedUrl : '',
      supabasePublishableKey: error == null ? resolvedKey : '',
      configError: error,
    );
  }

  static String? _validateLiveCredentials(String url, String key) {
    if (url.isEmpty) {
      return 'SUPABASE_URL is required when DEMO_MODE is false.';
    }

    final uri = Uri.tryParse(url);
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      return 'SUPABASE_URL "$url" is not a valid http/https URL.';
    }

    if (_looksLikePlaceholder(url)) {
      return 'SUPABASE_URL still contains a template placeholder. '
          'Set your own Supabase project URL.';
    }

    if (key.isEmpty) {
      return 'SUPABASE_PUBLISHABLE_KEY is required when DEMO_MODE is false.';
    }

    if (_looksLikePlaceholder(key)) {
      return 'SUPABASE_PUBLISHABLE_KEY still contains a template placeholder. '
          'Set your own Supabase publishable/anon key.';
    }

    return null;
  }

  static bool _looksLikePlaceholder(String value) {
    final upper = value.toUpperCase();
    return upper.contains('REPLACE_WITH_') || upper.contains('YOUR-PROJECT');
  }
}

/// Active application configuration.
///
/// Defaults to offline [AppEnvironment.demo] unless `APP_ENV=dev|prod` or
/// `DEMO_MODE=false` is supplied via `--dart-define` / `--dart-define-from-file`.
class AppConfig {
  static const String _envRaw = String.fromEnvironment('APP_ENV');
  static const bool _hasDemoFlag = bool.hasEnvironment('DEMO_MODE');
  static const bool _demoFlag = bool.fromEnvironment(
    'DEMO_MODE',
    defaultValue: true,
  );
  static const String _supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const String _supabasePublishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
  );
  static const String _supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
  );

  static final EnvironmentConfig _compileTime = EnvironmentConfig.resolve(
    appEnv: _envRaw,
    hasDemoModeFlag: _hasDemoFlag,
    demoModeFlag: _demoFlag,
    supabaseUrl: _supabaseUrl,
    supabasePublishableKey: _supabasePublishableKey,
    supabaseAnonKey: _supabaseAnonKey,
  );

  static EnvironmentConfig? _override;

  static EnvironmentConfig get current => _override ?? _compileTime;

  static AppEnvironment get environment => current.environment;
  static bool get isDemoMode => current.isDemoMode;
  static String get supabaseUrl => current.supabaseUrl;
  static String get supabasePublishableKey => current.supabasePublishableKey;
  static String? get configError => current.configError;

  @visibleForTesting
  static void setOverrideForTesting(EnvironmentConfig? config) {
    _override = config;
  }
}
