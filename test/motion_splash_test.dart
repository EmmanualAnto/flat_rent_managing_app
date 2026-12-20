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
    expect(coloredBox.color, const Color(0xFF5040CE));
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
}
