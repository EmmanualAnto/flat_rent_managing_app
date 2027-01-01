import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/main.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/login_screen.dart';
import 'package:flat_rent_manager/screens/main_shell.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/theme.dart';
import 'package:flat_rent_manager/widgets/brand_logo.dart';
import 'package:flat_rent_manager/widgets/motion_splash_screen.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(EnvironmentConfig.resolve(appEnv: 'demo'));
    final store = DataStore();
    store.activateForUser('1', 'admin');
    await store.clearAllForCurrentUser();
    await store.resetDemoUsers();
  });

  tearDown(() {
    AppConfig.setOverrideForTesting(null);
  });

  testWidgets('MotionSplashScreen falls back to static BrandLogo on video failure and completes',
      (tester) async {
    var finished = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.theme,
        home: MotionSplashScreen(
          controllerFactory: (_) =>
              VideoPlayerController.asset('assets/videos/missing.mp4'),
          onFinished: () => finished = true,
        ),
      ),
    );

    // Trigger initialization catch -> fallback logo
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final coloredBox = tester.widget<ColoredBox>(find.byType(ColoredBox).first);
    expect(coloredBox.color, const Color(0xFF5040CF));
    expect(find.byType(BrandLogo), findsOneWidget);
    expect(finished, isFalse);

    // After fallback duration, onFinished fires cleanly
    await tester.pump(const Duration(milliseconds: 950));
    expect(finished, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('MotionSplashScreen respects reduced-motion preference across phone and tablet sizes',
      (tester) async {
    for (final size in const [Size(320, 640), Size(390, 844), Size(768, 1024)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;

      var controllerCreated = false;
      var finished = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme,
          home: MotionSplashScreen(
            key: ValueKey(size),
            reducedMotionOverride: true,
            controllerFactory: (asset) {
              controllerCreated = true;
              return VideoPlayerController.asset(asset);
            },
            onFinished: () => finished = true,
          ),
        ),
      );
      await tester.pump();

      expect(controllerCreated, isFalse);
      expect(find.byType(BrandLogo), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 950));
      expect(finished, isTrue);
      expect(tester.takeException(), isNull);
    }

    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  testWidgets('RootGate plays splash once per cold launch and routes authenticated vs unauthenticated sessions',
      (tester) async {
    final auth = AuthProvider();
    await auth.restore();
    final app = AppProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<AppProvider>.value(value: app),
        ],
        child: MaterialApp(
          theme: AppTheme.theme,
          home: const RootGate(),
        ),
      ),
    );

    // Initially shows MotionSplashScreen on cold launch
    expect(find.byType(MotionSplashScreen), findsOneWidget);

    // Let fallback complete -> routes to MainShell (demo auto-restores admin)
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 5),
    );
    expect(find.byType(MotionSplashScreen), findsNothing);
    expect(find.byType(MainShell), findsOneWidget);

    // Logout -> routes to LoginScreen without replaying splash
    await auth.logout();
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 5),
    );
    expect(find.byType(MotionSplashScreen), findsNothing);
    expect(find.byType(LoginScreen), findsOneWidget);

    await app.flushPersistence();
    app.dispose();
    auth.dispose();
  });

  testWidgets('RootGate skips duplicate Flutter splash when web bootstrap splash handled video and notifies ready once',
      (tester) async {
    final auth = AuthProvider();
    await auth.restore();
    final app = AppProvider();
    var webReadyCalls = 0;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<AppProvider>.value(value: app),
        ],
        child: MaterialApp(
          theme: AppTheme.theme,
          home: RootGate(
            webSplashHandledOverride: true,
            onWebAppReady: () => webReadyCalls++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 5),
    );

    expect(find.byType(MotionSplashScreen), findsNothing);
    expect(find.byType(MainShell), findsOneWidget);
    expect(webReadyCalls, 1);

    // Logout routes directly to LoginScreen without replaying splash or re-notifying.
    await auth.logout();
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 5),
    );
    expect(find.byType(MotionSplashScreen), findsNothing);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(webReadyCalls, 1);

    await app.flushPersistence();
    app.dispose();
    auth.dispose();
  });

  testWidgets('MotionSplashScreen holds final frame with subtle loader while holdUntilReady is true',
      (tester) async {
    var finished = false;

    Widget buildSplash(bool holding) => MaterialApp(
      theme: AppTheme.theme,
      home: MotionSplashScreen(
        reducedMotionOverride: true,
        holdUntilReady: holding,
        onFinished: () => finished = true,
      ),
    );

    await tester.pumpWidget(buildSplash(true));
    await tester.pump(const Duration(milliseconds: 950));

    // Animation/fallback completed, but holdUntilReady keeps splash active with subtle loader.
    expect(finished, isFalse);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    // Once initialization finishes (holdUntilReady -> false), onFinished fires cleanly
    // on the post-frame callback without throwing setState-during-build.
    await tester.pumpWidget(buildSplash(false));
    await tester.pump();
    expect(finished, isTrue);
    expect(tester.takeException(), isNull);
  });

  test(
    'web/index.html, manifest.json, and native colors match rendered splash video #5040CF, preload login logo, keep one loader, and preserve keyboard handoff',
    () {
      final html = File('web/index.html').readAsStringSync();
      final manifest = File('web/manifest.json').readAsStringSync();
      final androidColors = File(
        'android/app/src/main/res/values/colors.xml',
      ).readAsStringSync();

      // Exact rendered MP4 background match across HTML, manifest, and Android.
      expect(html, contains('--splash-background: #5040CF;'));
      expect(html, contains('name="theme-color" content="#5040CF"'));
      expect(html, contains('function syncSplashEdgeColor()'));
      expect(manifest, contains('"background_color": "#5040CF"'));
      expect(manifest, contains('"theme_color": "#5040CF"'));
      expect(androidColors, contains('#5040CF'));

      // Preloads bundled login logo concurrently with splash playback.
      expect(html, contains('assets/assets/branding/logo_dark.png'));

      // Preloads video when motion is allowed, skipping reduced-motion users.
      expect(html, contains('splashPreload.as = "video"'));
      expect(html, contains('splash_animation.mp4?v=3'));
      expect(html, contains('(prefers-reduced-motion: reduce)'));
      // No redundant 48KB solid-color poster preload or initial static-logo src.
      expect(html, isNot(contains('splash_poster.png')));
      expect(html, contains('id="frm-splash-fallback"'));
      expect(html, contains('hidden'));
      // Reveals video only on first decoded frame.
      expect(html, contains('requestVideoFrameCallback'));
      // Single bottom horizontal loader and timing telemetry.
      expect(
        RegExp(r'id="frm-splash-loader"').allMatches(html).length,
        equals(1),
      );
      expect(html, contains('window.__frmSplashMetrics'));
      // Preserves recent keyboard viewport & surface background handoff even
      // after Flutter Web engine updates the viewport meta tag.
      expect(html, contains('interactive-widget=resizes-content'));
      expect(html, contains('function ensureViewportMeta()'));
      expect(html, contains('--app-surface: #F3F4FA;'));
      expect(
        html,
        contains('document.documentElement.classList.add("frm-app-ready");'),
      );
    },
  );

  testWidgets(
    'MotionSplashScreen shows only one subtle horizontal loader and zero circular spinners',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme,
          home: MotionSplashScreen(
            reducedMotionOverride: true,
            holdUntilReady: true,
            onFinished: () {},
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );
}
