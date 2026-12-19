import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/responsive.dart';
import 'package:flat_rent_manager/screens/collect_rent_screen.dart';
import 'package:flat_rent_manager/screens/home_screen.dart';
import 'package:flat_rent_manager/screens/login_screen.dart';
import 'package:flat_rent_manager/screens/main_shell.dart';
import 'package:flat_rent_manager/screens/payments_screen.dart';
import 'package:flat_rent_manager/screens/properties_screen.dart';
import 'package:flat_rent_manager/screens/reports_screen.dart';
import 'package:flat_rent_manager/screens/tenant_details_screen.dart';
import 'package:flat_rent_manager/screens/tenants_screen.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/theme.dart';

Widget _wrapWithApp(
  AppProvider app,
  AuthProvider auth,
  Widget child, {
  double textScale = 1.0,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ChangeNotifierProvider<AppProvider>.value(value: app),
    ],
    child: MaterialApp(
      theme: AppTheme.theme,
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: inner ?? const SizedBox.shrink(),
      ),
      home: child,
    ),
  );
}

Future<void> _pumpBounded(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
}

void main() {
  late AppProvider app;
  late AuthProvider auth;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(EnvironmentConfig.resolve(appEnv: 'demo'));
    final store = DataStore();
    store.activateForUser('1', 'admin');
    await store.clearAllForCurrentUser();
    await store.resetDemoUsers();

    auth = AuthProvider();
    await auth.restore();
    app = AppProvider();
    await app.bindSession('${auth.user!['id']}');
    await app.flushPersistence();
  });

  tearDown(() async {
    await app.flushPersistence();
    app.dispose();
    auth.dispose();
    AppConfig.setOverrideForTesting(null);
  });

  test('R.flatGridCols and R.cardGridCols scale cleanly from 320px to 1920px', () {
    expect(R.flatGridCols(320), 3);
    expect(R.flatGridCols(390), 3);
    expect(R.flatGridCols(520), 4);
    expect(R.flatGridCols(768), 5);
    expect(R.flatGridCols(1024), 6);
    expect(R.flatGridCols(1280), 7);
    expect(R.flatGridCols(1440), 8);

    expect(R.cardGridCols(390), 1);
    expect(R.cardGridCols(768), 2);
    expect(R.cardGridCols(1280), 3);
  });

  testWidgets('MainShell transitions between NavigationBar, NavigationRail, and DesktopSidebar while preserving selected tab',
      (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // Start on mobile (390x844) and switch to Tenants tab (index 2).
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;

    await tester.pumpWidget(_wrapWithApp(app, auth, const MainShell()));
    await _pumpBounded(tester);

    expect(find.byType(NavigationBar), findsOneWidget);
    await tester.tap(find.text('Tenants'));
    await _pumpBounded(tester);
    expect(find.text('Move In'), findsOneWidget);

    // Resize to tablet (768x1024) -> NavigationRail, still on Tenants tab.
    tester.view.physicalSize = const Size(768, 1024);
    await _pumpBounded(tester);
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Move In'), findsOneWidget);

    // Resize to desktop (1280x720) -> Expanded DesktopSidebar with collapse toggle, still on Tenants tab.
    tester.view.physicalSize = const Size(1280, 720);
    await _pumpBounded(tester);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.byTooltip('Collapse sidebar'), findsOneWidget);
    expect(find.text('Move In'), findsOneWidget);

    // Collapse sidebar manually -> Expand sidebar tooltip appears.
    await tester.tap(find.byTooltip('Collapse sidebar'));
    await _pumpBounded(tester);
    expect(find.byTooltip('Expand sidebar'), findsOneWidget);
  });

  testWidgets('HomeScreen preserves square flat tiles and uses adaptive Dialog on desktop',
      (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;

    await tester.pumpWidget(_wrapWithApp(app, auth, const HomeScreen()));
    await _pumpBounded(tester);

    final tileSize = tester.getSize(find.byKey(const ValueKey('flat_tile_1')));
    expect(tileSize.width, closeTo(tileSize.height, 0.5));
    expect(tileSize.width, lessThanOrEqualTo(180));

    // Tapping a flat on desktop opens an adaptive bounded Dialog rather than a full-width sheet.
    await tester.tap(find.byKey(const ValueKey('flat_tile_1')));
    await _pumpBounded(tester);
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('Flat A-101'), findsOneWidget);
  });

  testWidgets('All major screens render without overflow across mobile, tablet, and desktop viewports',
      (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const viewports = <Size>[
      Size(320, 640),
      Size(360, 780),
      Size(390, 844),
      Size(430, 932),
      Size(768, 1024),
      Size(1024, 768),
      Size(1280, 720),
      Size(1440, 900),
      Size(1920, 1080),
    ];

    for (final size in viewports) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      final textScale = size.width < 600 ? 1.25 : 1.1;

      for (final screen in const [
        LoginScreen(),
        HomeScreen(),
        PropertiesScreen(),
        TenantsScreen(),
        TenantDetailsScreen(tenantId: 1),
        CollectRentScreen(leaseId: 1),
        PaymentsScreen(),
        ReportsScreen(),
      ]) {
        await tester.pumpWidget(
          _wrapWithApp(app, auth, screen, textScale: textScale),
        );
        await _pumpBounded(tester);
      }
    }
  });
}
