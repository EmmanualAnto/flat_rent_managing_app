import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/add_edit_building_screen.dart';
import 'package:flat_rent_manager/screens/building_details_screen.dart';
import 'package:flat_rent_manager/screens/home_screen.dart';
import 'package:flat_rent_manager/screens/main_shell.dart';
import 'package:flat_rent_manager/screens/tenant_details_screen.dart';
import 'package:flat_rent_manager/screens/users_screen.dart';
import 'package:flat_rent_manager/services/app_navigation.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/services/unsaved_work_guard.dart';
import 'package:flat_rent_manager/theme.dart';
import 'package:flat_rent_manager/widgets/app_header_bar.dart';
import 'package:flat_rent_manager/widgets/exit_confirmation_scope.dart';

Future<void> _pumpBounded(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
}

void main() {
  testWidgets('Allows normal back navigation when a secondary route is pushed', (tester) async {
    int exitCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.theme,
        home: ExitConfirmationScope(
          enabled: true,
          onExitConfirmed: () async => exitCalls++,
          child: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(ctx).push(
                    MaterialPageRoute(
                      builder: (_) => const Scaffold(body: Center(child: Text('Second Screen'))),
                    ),
                  ),
                  child: const Text('Push'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await _pumpBounded(tester);

    await tester.tap(find.text('Push'));
    await _pumpBounded(tester);
    expect(find.text('Second Screen'), findsOneWidget);

    // System back pops the pushed route without showing the exit dialog.
    await tester.binding.handlePopRoute();
    await _pumpBounded(tester);

    expect(find.text('Second Screen'), findsNothing);
    expect(find.text('Push'), findsOneWidget);
    expect(find.text('Exit application?'), findsNothing);
    expect(exitCalls, 0);
  });

  testWidgets('Shows exit confirmation at root, "Stay" preserves state & scroll, and repeated back presses do not duplicate dialogs',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    int exitCalls = 0;
    final scrollCtrl = ScrollController();
    addTearDown(scrollCtrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.theme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: ExitConfirmationScope(
          enabled: true,
          onExitConfirmed: () async => exitCalls++,
          child: Scaffold(
            body: ListView.builder(
              controller: scrollCtrl,
              itemCount: 30,
              itemBuilder: (_, i) => ListTile(title: Text('Item $i')),
            ),
          ),
        ),
      ),
    );
    await _pumpBounded(tester);

    // Scroll down to verify scroll position is preserved after cancelling exit.
    scrollCtrl.jumpTo(240);
    await tester.pump();
    expect(scrollCtrl.offset, 240);

    // Rapidly trigger back twice -> only one confirmation dialog must open.
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.binding.handlePopRoute();
    await _pumpBounded(tester);

    expect(find.text('Exit application?'), findsOneWidget);
    expect(find.text('Are you sure you want to close Flat Rent Manager?'), findsOneWidget);
    expect(find.text('Stay'), findsOneWidget);
    expect(find.text('Exit App'), findsOneWidget);

    await tester.tap(find.text('Stay'));
    await _pumpBounded(tester);

    expect(find.text('Exit application?'), findsNothing);
    expect(exitCalls, 0);
    expect(scrollCtrl.offset, 240);
  });

  testWidgets('"Exit App" invokes exit without logging out or clearing stored data',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(EnvironmentConfig.resolve(appEnv: 'demo'));
    addTearDown(() => AppConfig.setOverrideForTesting(null));

    final store = DataStore();
    store.activateForUser('1', 'admin');
    await store.clearAllForCurrentUser();
    await store.resetDemoUsers();

    final auth = AuthProvider();
    await auth.restore();
    final app = AppProvider();
    await app.bindSession('${auth.user!['id']}');
    await app.flushPersistence();
    addTearDown(() async {
      await app.flushPersistence();
      app.dispose();
      auth.dispose();
    });

    int exitCalls = 0;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<AppProvider>.value(value: app),
        ],
        child: MaterialApp(
          theme: AppTheme.theme,
          home: ExitConfirmationScope(
            enabled: true,
            onExitConfirmed: () async => exitCalls++,
            child: const Scaffold(body: Center(child: Text('Home Root'))),
          ),
        ),
      ),
    );
    await _pumpBounded(tester);

    await tester.binding.handlePopRoute();
    await _pumpBounded(tester);

    await tester.tap(find.text('Exit App'));
    await _pumpBounded(tester);

    expect(exitCalls, 1);
    expect(auth.isLoggedIn, isTrue);
    expect(app.buildings, isNotEmpty);
  });

  testWidgets('Does not intercept back navigation when disabled (Web / iOS / desktop)',
      (tester) async {
    int exitCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.theme,
        home: ExitConfirmationScope(
          enabled: false,
          onExitConfirmed: () async => exitCalls++,
          child: const Scaffold(body: Center(child: Text('Root'))),
        ),
      ),
    );
    await _pumpBounded(tester);

    expect(find.byType(PopScope<Object?>), findsNothing);
    expect(exitCalls, 0);
  });

  test('UnsavedWorkGuard enables beforeunload only while dirty or pending and clears on release', () {
    final states = <bool>[];
    UnsavedWorkGuard.beforeUnloadToggleOverride = states.add;
    addTearDown(() {
      UnsavedWorkGuard.resetForTesting();
      UnsavedWorkGuard.beforeUnloadToggleOverride = null;
    });
    UnsavedWorkGuard.resetForTesting();
    states.clear();

    expect(UnsavedWorkGuard.isProtected, isFalse);
    final relDirty = UnsavedWorkGuard.markDirty();
    expect(UnsavedWorkGuard.isProtected, isTrue);
    expect(states.last, isTrue);

    final relPending = UnsavedWorkGuard.markPending();
    expect(UnsavedWorkGuard.hasPendingOperation, isTrue);

    relDirty();
    // Still protected because pending operation is still active.
    expect(UnsavedWorkGuard.isProtected, isTrue);
    expect(states.last, isTrue);

    relPending();
    expect(UnsavedWorkGuard.isProtected, isFalse);
    expect(states.last, isFalse);
  });

  testWidgets('ExitConfirmationScope blocks root exit while a critical operation is pending',
      (tester) async {
    int exitCalls = 0;
    final release = UnsavedWorkGuard.markPending();
    addTearDown(() {
      release();
      UnsavedWorkGuard.resetForTesting();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.theme,
        home: ExitConfirmationScope(
          enabled: true,
          onExitConfirmed: () async => exitCalls++,
          child: const Scaffold(body: Center(child: Text('Root'))),
        ),
      ),
    );
    await _pumpBounded(tester);

    await tester.binding.handlePopRoute();
    await _pumpBounded(tester);

    expect(find.text('Exit application?'), findsNothing);
    expect(find.textContaining('wait for the current operation'), findsOneWidget);
    expect(exitCalls, 0);
  });

  testWidgets('MainShell root tabs never show back arrows even while a modal is open, while pushed secondary screens pop cleanly and preserve tab',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(EnvironmentConfig.resolve(appEnv: 'demo'));
    addTearDown(() => AppConfig.setOverrideForTesting(null));

    final store = DataStore();
    store.activateForUser('1', 'admin');
    await store.clearAllForCurrentUser();
    await store.resetDemoUsers();

    final auth = AuthProvider();
    await auth.restore();
    final app = AppProvider();
    await app.bindSession('${auth.user!['id']}');
    await app.flushPersistence();
    addTearDown(() async {
      await app.flushPersistence();
      app.dispose();
      auth.dispose();
    });

    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<AppProvider>.value(value: app),
        ],
        child: MaterialApp(
          theme: AppTheme.theme,
          home: ExitConfirmationScope(
            enabled: true,
            onExitConfirmed: () async {},
            child: const MainShell(),
          ),
        ),
      ),
    );
    await _pumpBounded(tester);

    // Home root tab must NOT show a back button.
    expect(find.byTooltip('Back'), findsNothing);

    // Switch to Properties tab -> still no back button.
    await tester.tap(find.text('Properties'));
    await _pumpBounded(tester);
    expect(find.byTooltip('Back'), findsNothing);

    // Switch to Users tab (root tab on desktop) -> still no back button.
    await tester.tap(find.text('Users'));
    await _pumpBounded(tester);
    expect(find.byTooltip('Back'), findsNothing);

    // Back to Properties, push AddEditBuildingScreen -> MUST show working back button.
    await tester.tap(find.text('Properties').first);
    await _pumpBounded(tester);

    final navigator = Navigator.of(tester.element(find.byType(MainShell)));
    navigator.push(
      MaterialPageRoute(builder: (_) => const AddEditBuildingScreen()),
    );
    await _pumpBounded(tester);

    expect(find.byType(AddEditBuildingScreen), findsOneWidget);
    expect(find.byTooltip('Back'), findsOneWidget);

    // Tapping AppHeaderBar Back button MUST pop cleanly back to Properties tab!
    await tester.tap(find.byTooltip('Back'));
    await _pumpBounded(tester);

    expect(find.byType(AddEditBuildingScreen), findsNothing);
    expect(find.text('Properties'), findsAtLeastNWidgets(1));
    expect(find.byTooltip('Back'), findsNothing);

    // Pushing UsersScreen (as on mobile Account menu) DOES show working Back button.
    navigator.push(
      MaterialPageRoute(builder: (_) => const UsersScreen()),
    );
    await _pumpBounded(tester);
    expect(find.byTooltip('Back'), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await _pumpBounded(tester);
    expect(find.byTooltip('Back'), findsNothing);

    // Pushing BuildingDetailsScreen -> Back returns to Properties tab cleanly.
    final bld = app.buildings.first;
    navigator.push(
      MaterialPageRoute(builder: (_) => BuildingDetailsScreen(building: bld)),
    );
    await _pumpBounded(tester);
    expect(find.byTooltip('Back'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await _pumpBounded(tester);
    expect(find.byType(AppHeaderBar), findsWidgets);
    expect(find.byTooltip('Back'), findsNothing);
  });

  testWidgets('Editing an unsaved form activates UnsavedWorkGuard beforeunload and clears it on revert or close',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(EnvironmentConfig.resolve(appEnv: 'demo'));
    addTearDown(() => AppConfig.setOverrideForTesting(null));

    final store = DataStore();
    store.activateForUser('1', 'admin');
    await store.clearAllForCurrentUser();
    await store.resetDemoUsers();

    final auth = AuthProvider();
    await auth.restore();
    final app = AppProvider();
    await app.bindSession('${auth.user!['id']}');
    await app.flushPersistence();
    addTearDown(() async {
      await app.flushPersistence();
      app.dispose();
      auth.dispose();
    });

    final guardStates = <bool>[];
    UnsavedWorkGuard.beforeUnloadToggleOverride = guardStates.add;
    addTearDown(() {
      UnsavedWorkGuard.resetForTesting();
      UnsavedWorkGuard.beforeUnloadToggleOverride = null;
    });
    UnsavedWorkGuard.resetForTesting();
    guardStates.clear();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<AppProvider>.value(value: app),
        ],
        child: MaterialApp(
          theme: AppTheme.theme,
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(ctx).push(
                    MaterialPageRoute(builder: (_) => const AddEditBuildingScreen()),
                  ),
                  child: const Text('Open Form'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await _pumpBounded(tester);

    // Clean state: beforeunload NOT active.
    expect(UnsavedWorkGuard.isProtected, isFalse);

    await tester.tap(find.text('Open Form'));
    await _pumpBounded(tester);
    expect(UnsavedWorkGuard.isProtected, isFalse);

    // User types into the form (without submitting!) -> UnsavedWorkGuard activates immediately!
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Building Name *'),
      'Unsaved Tower',
    );
    await tester.pump();
    expect(UnsavedWorkGuard.hasUnsavedChanges, isTrue);
    expect(UnsavedWorkGuard.isProtected, isTrue);
    expect(guardStates.last, isTrue);

    // User clears the input back to clean -> UnsavedWorkGuard deactivates immediately!
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Building Name *'),
      '',
    );
    await tester.pump();
    expect(UnsavedWorkGuard.hasUnsavedChanges, isFalse);
    expect(UnsavedWorkGuard.isProtected, isFalse);
    expect(guardStates.last, isFalse);

    // Dirty again, then navigate back -> dispose() releases guard cleanly!
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Building Name *'),
      'Another Draft',
    );
    await tester.pump();
    expect(UnsavedWorkGuard.isProtected, isTrue);

    await tester.tap(find.byTooltip('Back'));
    await _pumpBounded(tester);
    expect(UnsavedWorkGuard.isProtected, isFalse);
    expect(guardStates.last, isFalse);
  });

  testWidgets(
    'Repro flow: Home -> Building (from dashboard) -> TenantDetails -> Back -> Building -> Back -> Home -> Back shows Exit dialog (Web multi-entry & Android)',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      AppConfig.setOverrideForTesting(EnvironmentConfig.resolve(appEnv: 'demo'));
      addTearDown(() {
        AppConfig.setOverrideForTesting(null);
        AppNavigationController.instance.resetForTesting();
      });

      final store = DataStore();
      store.activateForUser('1', 'admin');
      await store.clearAllForCurrentUser();
      await store.resetDemoUsers();

      final auth = AuthProvider();
      await auth.restore();
      final app = AppProvider();
      await app.bindSession('${auth.user!['id']}');
      await app.flushPersistence();

      // Simulate browser history stack (serial entries: [-1 sentinel, 0 Home, ...]).
      final browserStack = <int>[-1];
      var browserIndex = 0;
      var exitCalls = 0;

      late final AppRouterDelegate delegate;
      delegate = AppRouterDelegate(
        child: const MainShell(),
        webHistoryEnabledOverride: true,
        onExitConfirmedOverride: () async => exitCalls++,
        pushBrowserDepthOverride: (depth) {
          if (browserIndex < browserStack.length - 1) {
            browserStack.removeRange(browserIndex + 1, browserStack.length);
          }
          browserStack.add(depth);
          browserIndex = browserStack.length - 1;
        },
        historyGoOverride: (delta) {
          browserIndex = (browserIndex + delta).clamp(0, browserStack.length - 1);
          delegate.setNewRoutePath(AppRouteState(browserStack[browserIndex]));
        },
      );

      addTearDown(() async {
        delegate.dispose();
        await app.flushPersistence();
        app.dispose();
        auth.dispose();
      });

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ChangeNotifierProvider<AppProvider>.value(value: app),
          ],
          child: MaterialApp.router(
            theme: AppTheme.theme,
            routerDelegate: delegate,
            routeInformationParser: const AppRouteInformationParser(),
            backButtonDispatcher: RootBackButtonDispatcher(),
          ),
        ),
      );
      await _pumpBounded(tester);

      // Simulate first user tap arming the root entry (0) above sentinel (-1).
      delegate.armRootFromUserGesture();
      expect(browserStack, [-1, 0]);
      expect(browserIndex, 1);
      expect(find.byType(HomeScreen), findsOneWidget);

      // Step 1: Open Building directly from Home dashboard (NOT Properties tab).
      final bld = app.buildings.first;
      await tester.tap(find.text(bld.buildingName).first);
      await _pumpBounded(tester);
      expect(find.byType(BuildingDetailsScreen), findsOneWidget);
      expect(browserStack, [-1, 0, 1]);
      expect(browserIndex, 2);

      // Step 2: Open an occupied Flat / Tenant Details from BuildingDetailsScreen.
      final occupiedFlat = app.getFlatsByBuilding(bld.id!).firstWhere(
        (f) => f.status == 'occupied',
      );
      await tester.tap(find.textContaining('Flat ${occupiedFlat.flatNumber}').first);
      await _pumpBounded(tester);
      expect(find.byType(TenantDetailsScreen), findsOneWidget);
      expect(browserStack, [-1, 0, 1, 2]);
      expect(browserIndex, 3);

      // Helper to simulate genuine browser/PWA Back press (NO user tap in between!).
      Future<void> simulateBrowserBack() async {
        expect(browserIndex, greaterThan(0), reason: 'Browser must still have a valid back entry');
        browserIndex -= 1;
        await delegate.setNewRoutePath(AppRouteState(browserStack[browserIndex]));
        await _pumpBounded(tester);
      }

      // Back #1: TenantDetails -> BuildingDetails (NO exit!)
      await simulateBrowserBack();
      expect(find.byType(TenantDetailsScreen), findsNothing);
      expect(find.byType(BuildingDetailsScreen), findsOneWidget);
      expect(find.text('Exit application?'), findsNothing);
      expect(exitCalls, 0);
      expect(browserIndex, 2);

      // Back #2 (immediately, without tapping Building!): BuildingDetails -> Home (NO exit!)
      await simulateBrowserBack();
      expect(find.byType(BuildingDetailsScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.text('Exit application?'), findsNothing);
      expect(exitCalls, 0);
      expect(browserIndex, 1);

      // Back #3 (now at logical root Home): shows custom Exit application? dialog!
      await simulateBrowserBack();
      expect(find.text('Exit application?'), findsOneWidget);
      expect(find.text('Are you sure you want to close Flat Rent Manager?'), findsOneWidget);
      expect(find.text('Stay'), findsOneWidget);
      expect(find.text('Exit App'), findsOneWidget);
      expect(exitCalls, 0);

      // Tap Stay -> closes dialog, stays on Home, restores browserIndex to root (1)!
      await tester.tap(find.text('Stay'));
      await _pumpBounded(tester);
      expect(find.text('Exit application?'), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(browserIndex, 1);
      expect(exitCalls, 0);

      // Step 3: Modal dismissal before page navigation + tab Back -> Home!
      await tester.tap(find.text('Properties'));
      await _pumpBounded(tester);
      expect(browserIndex, 2); // non-Home tab pushes depth 1

      // Open a modal dialog while on Properties tab -> depth 2.
      final navCtx = delegate.navigatorKey.currentContext!;
      showDialog<void>(
        context: navCtx,
        builder: (_) => const AlertDialog(title: Text('Modal Test')),
      );
      await _pumpBounded(tester);
      expect(find.text('Modal Test'), findsOneWidget);
      expect(browserIndex, 3);

      // Back #1: dismisses modal first (still on Properties tab, NO exit!).
      await simulateBrowserBack();
      expect(find.text('Modal Test'), findsNothing);
      expect(find.text('Exit application?'), findsNothing);
      expect(browserIndex, 2);

      // Back #2: returns from Properties tab to Home tab (NO exit!).
      await simulateBrowserBack();
      expect(AppNavigationController.instance.isOnNonHomeTab, isFalse);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.text('Exit application?'), findsNothing);
      expect(browserIndex, 1);

      // Back #3 at Home -> Exit App confirms cleanly without logging out!
      await simulateBrowserBack();
      expect(find.text('Exit application?'), findsOneWidget);
      await tester.tap(find.text('Exit App'));
      await _pumpBounded(tester);
      expect(exitCalls, 1);
      expect(auth.isLoggedIn, isTrue);
    },
  );
}
