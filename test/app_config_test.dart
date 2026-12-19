import 'package:flutter_test/flutter_test.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/supabase_config.dart';

void main() {
  tearDown(() {
    AppConfig.setOverrideForTesting(null);
  });

  group('EnvironmentConfig.resolve', () {
    test('defaults to offline demo mode when no flags are provided', () {
      final cfg = EnvironmentConfig.resolve();

      expect(cfg.environment, AppEnvironment.demo);
      expect(cfg.isDemoMode, isTrue);
      expect(cfg.isValid, isTrue);
      expect(cfg.configError, isNull);
    });

    test('resolves explicit dev configuration with valid local URL and key', () {
      final cfg = EnvironmentConfig.resolve(
        appEnv: 'dev',
        hasDemoModeFlag: true,
        demoModeFlag: false,
        supabaseUrl: 'http://127.0.0.1:54321',
        supabasePublishableKey: 'sb_publishable_dev_local_key',
      );

      expect(cfg.environment, AppEnvironment.dev);
      expect(cfg.isDemoMode, isFalse);
      expect(cfg.isValid, isTrue);
      expect(cfg.supabaseUrl, 'http://127.0.0.1:54321');
      expect(cfg.supabasePublishableKey, 'sb_publishable_dev_local_key');
    });

    test('resolves prod configuration and falls back to SUPABASE_ANON_KEY', () {
      final cfg = EnvironmentConfig.resolve(
        appEnv: 'prod',
        supabaseUrl: 'https://example-prod-project.supabase.co',
        supabaseAnonKey: 'anon_prod_key_value',
      );

      expect(cfg.environment, AppEnvironment.prod);
      expect(cfg.isDemoMode, isFalse);
      expect(cfg.isValid, isTrue);
      expect(cfg.supabasePublishableKey, 'anon_prod_key_value');
    });

    test('accepts the configured production Supabase project URL and publishable key', () {
      final cfg = EnvironmentConfig.resolve(
        appEnv: 'prod',
        hasDemoModeFlag: true,
        demoModeFlag: false,
        supabaseUrl: 'https://jinlgznwppfvzpmabbgm.supabase.co',
        supabasePublishableKey: 'sb_publishable_example_client_key',
      );

      expect(cfg.environment, AppEnvironment.prod);
      expect(cfg.isDemoMode, isFalse);
      expect(cfg.isValid, isTrue);
      expect(cfg.configError, isNull);
      expect(cfg.supabaseUrl, 'https://jinlgznwppfvzpmabbgm.supabase.co');
    });

    test('rejects missing URL, placeholder values, and missing key in live mode', () {
      final missingUrl = EnvironmentConfig.resolve(
        appEnv: 'dev',
        supabasePublishableKey: 'real-key',
      );
      expect(missingUrl.isValid, isFalse);
      expect(missingUrl.configError, contains('SUPABASE_URL'));

      final placeholderKey = EnvironmentConfig.resolve(
        appEnv: 'dev',
        supabaseUrl: 'http://127.0.0.1:54321',
        supabasePublishableKey: 'REPLACE_WITH_LOCAL_OR_DEV_SUPABASE_PUBLISHABLE_KEY',
      );
      expect(placeholderKey.isValid, isFalse);
      expect(placeholderKey.configError, contains('placeholder'));

      final missingKey = EnvironmentConfig.resolve(
        appEnv: 'prod',
        supabaseUrl: 'https://example-prod.supabase.co',
      );
      expect(missingKey.isValid, isFalse);
      expect(missingKey.configError, contains('SUPABASE_PUBLISHABLE_KEY'));
    });

    test('rejects DEMO_MODE=true when APP_ENV=prod and rejects unknown APP_ENV', () {
      final prodDemo = EnvironmentConfig.resolve(
        appEnv: 'prod',
        hasDemoModeFlag: true,
        demoModeFlag: true,
      );
      expect(prodDemo.isValid, isFalse);
      expect(prodDemo.configError, contains('DEMO_MODE cannot be true'));

      final badEnv = EnvironmentConfig.resolve(appEnv: 'staging');
      expect(badEnv.isValid, isFalse);
      expect(badEnv.configError, contains('Invalid APP_ENV'));
    });
  });

  group('SupabaseConfig in demo mode', () {
    test('disables Supabase client access and makes useToken a safe no-op', () {
      AppConfig.setOverrideForTesting(EnvironmentConfig.resolve(appEnv: 'demo'));

      expect(() => SupabaseConfig.client, throwsStateError);
      expect(() => SupabaseConfig.useToken('demo-token'), returnsNormally);
    });
  });
}
