import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/add_edit_building_screen.dart';
import 'package:flat_rent_manager/screens/building_details_screen.dart';
import 'package:flat_rent_manager/screens/collect_rent_screen.dart';
import 'package:flat_rent_manager/screens/home_screen.dart';
import 'package:flat_rent_manager/screens/main_shell.dart';
import 'package:flat_rent_manager/screens/move_in_screen.dart';
import 'package:flat_rent_manager/screens/move_out_screen.dart';
import 'package:flat_rent_manager/screens/reports_screen.dart';
import 'package:flat_rent_manager/screens/tenant_details_screen.dart';
import 'package:flat_rent_manager/screens/users_screen.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/theme.dart';
import 'package:flat_rent_manager/widgets/account_menu_button.dart';
import 'package:flat_rent_manager/widgets/app_header_bar.dart';
import 'package:flat_rent_manager/widgets/brand_logo.dart';

Widget _wrapWithApp(
  AppProvider app,
  AuthProvider auth,
  Widget child,
) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ChangeNotifierProvider<AppProvider>.value(value: app),
    ],
    child: MaterialApp(
      theme: AppTheme.theme,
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

  test('AppHeaderBar preferredSize is compact (53px with hairline, 52px without)', () {
    const withDivider = AppHeaderBar(title: 'Home');
    const withoutDivider = AppHeaderBar(title: 'Home', showDivider: false);

    expect(withDivider.preferredSize.height, 53.0);
    expect(withDivider.preferredSize.height, lessThan(kToolbarHeight));
    expect(withoutDivider.preferredSize.height, 52.0);
  });

  testWidgets('AppHeaderBar handles long titles at 320px width with zero overflow', (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;

    final errors = <FlutterErrorDetails>[];
    final prevHandler = FlutterError.onError;
    FlutterError.onError = (details) => errors.add(details);
    addTearDown(() => FlutterError.onError = prevHandler);

    await tester.pumpWidget(
      _wrapWithApp(
        app,
        auth,
        Scaffold(
          appBar: AppHeaderBar(
            title: 'Very Long Property Or Tenant Name That Must Truncate Gracefully',
            showAccount: true,
            actions: [
              IconButton(
                icon: const Icon(Icons.edit_outlined),
                tooltip: 'Edit',
                onPressed: () {},
              ),
              IconButton(
                icon: const Icon(Icons.more_vert_rounded),
                tooltip: 'More',
                onPressed: () {},
              ),
            ],
          ),
          body: const SizedBox.shrink(),
        ),
      ),
    );
    await _pumpBounded(tester);

    expect(errors, isEmpty);
    final headerRect = tester.getRect(find.byType(AppHeaderBar));
    expect(headerRect.height, 53.0);
    expect(find.byType(AccountMenuButton), findsOneWidget);
  });

  testWidgets('HomeScreen at 320px renders compact brand logo, Online pill, and Account without overflow',
      (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;

    final errors = <FlutterErrorDetails>[];
    final prevHandler = FlutterError.onError;
    FlutterError.onError = (details) => errors.add(details);
    addTearDown(() => FlutterError.onError = prevHandler);

    await tester.pumpWidget(_wrapWithApp(app, auth, const HomeScreen()));
    await _pumpBounded(tester);

    expect(errors, isEmpty);
    expect(find.byType(AppHeaderBar), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AppHeaderBar),
        matching: find.byType(BrandLogo),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AppHeaderBar),
        matching: find.byType(AccountMenuButton),
      ),
      findsOneWidget,
    );
    expect(find.text('Online'), findsOneWidget);
  });

  testWidgets('MainShell avoids duplicated AccountMenuButton and BrandLogo on tablet and desktop',
      (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // Mobile (390px): AppHeaderBar hosts AccountMenuButton and Home BrandLogo.
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;

    await tester.pumpWidget(_wrapWithApp(app, auth, const MainShell()));
    await _pumpBounded(tester);

    expect(
      find.descendant(
        of: find.byType(AppHeaderBar),
        matching: find.byType(AccountMenuButton),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AppHeaderBar),
        matching: find.byType(BrandLogo),
      ),
      findsOneWidget,
    );

    // Tablet (768px): NavigationRail hosts BrandLogo and AccountMenuButton;
    // AppHeaderBar must not duplicate them.
    tester.view.physicalSize = const Size(768, 1024);
    await _pumpBounded(tester);

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AppHeaderBar),
        matching: find.byType(AccountMenuButton),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(AppHeaderBar),
        matching: find.byType(BrandLogo),
      ),
      findsNothing,
    );

    // Desktop (1280px): DesktopSidebar hosts BrandLogo and account button;
    // AppHeaderBar must not duplicate them.
    tester.view.physicalSize = const Size(1280, 720);
    await _pumpBounded(tester);

    expect(
      find.descendant(
        of: find.byType(AppHeaderBar),
        matching: find.byType(AccountMenuButton),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(AppHeaderBar),
        matching: find.byType(BrandLogo),
      ),
      findsNothing,
    );
  });

  testWidgets('Pushed detail and form screens show refined back button and preserve actions',
      (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;

    final firstBuilding = app.buildings.first;
    final firstTenant = app.tenants.first;

    final pushedScreens = <({String label, Widget screen, List<String> expectedTooltips})>[
      (
        label: 'BuildingDetailsScreen',
        screen: BuildingDetailsScreen(building: firstBuilding),
        expectedTooltips: ['Back', 'Building options'],
      ),
      (
        label: 'TenantDetailsScreen',
        screen: TenantDetailsScreen(tenantId: firstTenant.id!),
        expectedTooltips: ['Back', 'Edit Tenant', 'More options'],
      ),
      (
        label: 'AddEditBuildingScreen',
        screen: const AddEditBuildingScreen(),
        expectedTooltips: ['Back'],
      ),
      (
        label: 'CollectRentScreen',
        screen: const CollectRentScreen(),
        expectedTooltips: ['Back'],
      ),
      (
        label: 'MoveInScreen',
        screen: const MoveInScreen(),
        expectedTooltips: ['Back'],
      ),
      (
        label: 'MoveOutScreen',
        screen: const MoveOutScreen(),
        expectedTooltips: ['Back'],
      ),
      (
        label: 'UsersScreen',
        screen: const UsersScreen(),
        expectedTooltips: ['Back', 'Refresh'],
      ),
    ];

    for (final entry in pushedScreens) {
      await tester.pumpWidget(
        _wrapWithApp(
          app,
          auth,
          Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(ctx).push(
                    MaterialPageRoute(builder: (_) => entry.screen),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await _pumpBounded(tester);

      await tester.tap(find.text('Open'));
      await _pumpBounded(tester);

      expect(find.byType(AppHeaderBar), findsOneWidget, reason: entry.label);
      for (final tip in entry.expectedTooltips) {
        expect(find.byTooltip(tip), findsOneWidget, reason: '${entry.label} -> $tip');
      }

      // Tapping Back pops cleanly back to launcher screen.
      await tester.tap(find.byTooltip('Back'));
      await _pumpBounded(tester);
      expect(find.text('Open'), findsOneWidget, reason: '${entry.label} pop');
    }
  });

  testWidgets('ReportsScreen preserves Export Report action in AppHeaderBar', (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;

    await tester.pumpWidget(_wrapWithApp(app, auth, const ReportsScreen()));
    await _pumpBounded(tester);

    expect(find.byType(AppHeaderBar), findsOneWidget);
    expect(find.byTooltip('Export Report'), findsOneWidget);
  });

  testWidgets('Touch targets are >= 48x48dp on mobile & tablet, 40x40dp on desktop, and never overlap',
      (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final errors = <FlutterErrorDetails>[];
    final prevHandler = FlutterError.onError;
    FlutterError.onError = (details) => errors.add(details);
    addTearDown(() => FlutterError.onError = prevHandler);

    // 1. Mobile 320px: ReportsScreen has Export Report (PopupMenuButton) + AccountMenuButton.
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;

    await tester.pumpWidget(_wrapWithApp(app, auth, const ReportsScreen()));
    await _pumpBounded(tester);

    expect(errors, isEmpty);
    expect(tester.getSize(find.byType(AppHeaderBar)).height, 53.0);

    final exportRect = tester.getRect(
      find.ancestor(
        of: find.byIcon(Icons.download_rounded),
        matching: find.byType(IconButton),
      ),
    );
    final accountRect = tester.getRect(
      find.descendant(
        of: find.byType(AccountMenuButton),
        matching: find.byType(IconButton),
      ),
    );
    expect(exportRect.width, greaterThanOrEqualTo(48.0));
    expect(exportRect.height, greaterThanOrEqualTo(48.0));
    expect(accountRect.width, greaterThanOrEqualTo(48.0));
    expect(accountRect.height, greaterThanOrEqualTo(48.0));
    expect(exportRect.right, lessThanOrEqualTo(accountRect.left));

    // Visible account avatar stays 32x32dp inside the 48x48dp touch target.
    final avatarSize = tester.getSize(
      find.descendant(
        of: find.byType(AccountMenuButton),
        matching: find.byType(Container),
      ),
    );
    expect(avatarSize, const Size(32, 32));

    // 2. Mobile 320px: Pushed TenantDetailsScreen has Back + Edit + More options.
    final firstTenant = app.tenants.first;
    await tester.pumpWidget(
      _wrapWithApp(
        app,
        auth,
        Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => Navigator.of(ctx).push(
                  MaterialPageRoute(
                    builder: (_) => TenantDetailsScreen(tenantId: firstTenant.id!),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await _pumpBounded(tester);
    await tester.tap(find.text('Open'));
    await _pumpBounded(tester);

    expect(errors, isEmpty);
    expect(tester.getSize(find.byType(AppHeaderBar)).height, 53.0);

    final backRect = tester.getRect(
      find.ancestor(
        of: find.byIcon(Icons.arrow_back_rounded),
        matching: find.byType(IconButton),
      ),
    );
    final editRect = tester.getRect(
      find.ancestor(
        of: find.byIcon(Icons.edit_outlined),
        matching: find.byType(IconButton),
      ),
    );
    final moreRect = tester.getRect(
      find.ancestor(
        of: find.byIcon(Icons.more_vert_rounded),
        matching: find.byType(IconButton),
      ),
    );
    expect(backRect.width, greaterThanOrEqualTo(48.0));
    expect(backRect.height, greaterThanOrEqualTo(48.0));
    expect(editRect.width, greaterThanOrEqualTo(48.0));
    expect(editRect.height, greaterThanOrEqualTo(48.0));
    expect(moreRect.width, greaterThanOrEqualTo(48.0));
    expect(moreRect.height, greaterThanOrEqualTo(48.0));
    expect(editRect.right, lessThanOrEqualTo(moreRect.left));

    // 3. Tablet 768px: Touch targets remain >= 48x48dp.
    tester.view.physicalSize = const Size(768, 1024);
    await _pumpBounded(tester);

    final tabletBackSize = tester.getSize(
      find.ancestor(
        of: find.byIcon(Icons.arrow_back_rounded),
        matching: find.byType(IconButton),
      ),
    );
    final tabletEditSize = tester.getSize(
      find.ancestor(
        of: find.byIcon(Icons.edit_outlined),
        matching: find.byType(IconButton),
      ),
    );
    expect(tabletBackSize.width, greaterThanOrEqualTo(48.0));
    expect(tabletBackSize.height, greaterThanOrEqualTo(48.0));
    expect(tabletEditSize.width, greaterThanOrEqualTo(48.0));
    expect(tabletEditSize.height, greaterThanOrEqualTo(48.0));

    // 4. Desktop 1280px: Compact 40x40dp controls retained.
    tester.view.physicalSize = const Size(1280, 720);
    await _pumpBounded(tester);

    final desktopBackSize = tester.getSize(
      find.ancestor(
        of: find.byIcon(Icons.arrow_back_rounded),
        matching: find.byType(IconButton),
      ),
    );
    final desktopEditSize = tester.getSize(
      find.ancestor(
        of: find.byIcon(Icons.edit_outlined),
        matching: find.byType(IconButton),
      ),
    );
    expect(desktopBackSize, const Size(40, 40));
    expect(desktopEditSize, const Size(40, 40));
  });
}
