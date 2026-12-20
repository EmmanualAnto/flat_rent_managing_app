import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/reports_screen.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/theme.dart';

Widget _wrap(AppProvider app, AuthProvider auth, Widget child) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ChangeNotifierProvider<AppProvider>.value(value: app),
    ],
    child: MaterialApp(theme: AppTheme.theme, home: child),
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

  testWidgets('ReportsScreen shows compact mobile statement grouped by collapsible buildings and detail dialog on tap',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_wrap(app, auth, const ReportsScreen()));
    await _pumpBounded(tester);

    // Compact summary & statement columns
    expect(find.text('Net Rent Due'), findsOneWidget);
    expect(find.text('Settled Rent'), findsOneWidget);
    expect(find.text('Outstanding'), findsOneWidget);
    expect(find.text('Flat / Tenant'), findsOneWidget);

    // Building headers present and collapsible
    expect(find.text('Sunrise Residency'), findsOneWidget);
    expect(find.text('Green Valley Apartments'), findsOneWidget);
    expect(find.text('A-101'), findsOneWidget);

    // Collapse Sunrise Residency -> A-101 hides, summary totals remain unchanged
    await tester.tap(find.text('Sunrise Residency'));
    await _pumpBounded(tester);
    expect(find.text('A-101'), findsNothing);
    expect(find.text('Net Rent Due'), findsOneWidget);

    // Expand Sunrise Residency again and tap A-101 to open detail dialog
    await tester.tap(find.text('Sunrise Residency'));
    await _pumpBounded(tester);
    await tester.tap(find.text('A-101'));
    await _pumpBounded(tester);

    expect(find.text('Original Rent'), findsOneWidget);
    expect(find.text('Net Payable'), findsOneWidget);
    expect(find.text('Settled Amount'), findsOneWidget);
    expect(find.text('Payments'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await _pumpBounded(tester);

    // Single Export button offers PDF, Excel, CSV
    await tester.tap(find.byTooltip('Export Report'));
    await _pumpBounded(tester);
    expect(find.text('Export PDF'), findsOneWidget);
    expect(find.text('Export Excel'), findsOneWidget);
    expect(find.text('Export CSV'), findsOneWidget);
  });

  testWidgets('ReportsScreen renders desktop financial DataTable with full rent breakdown columns',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_wrap(app, auth, const ReportsScreen()));
    await _pumpBounded(tester);

    expect(find.byType(DataTable), findsWidgets);
    expect(find.text('Original Rent'), findsWidgets);
    expect(find.text('Discount'), findsWidgets);
    expect(find.text('Net Rent'), findsWidgets);
    expect(find.text('Settled'), findsWidgets);
    expect(find.text('Pending'), findsWidgets);
  });

  testWidgets('ReportsScreen compact header & filter panel work cleanly at 320, 360, 390, and 430 mobile widths',
      (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final w in const [320.0, 360.0, 390.0, 430.0]) {
      tester.view.physicalSize = Size(w, 760);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(_wrap(app, auth, const ReportsScreen()));
      await _pumpBounded(tester);

      expect(find.byTooltip('Change month & year'), findsOneWidget);
      expect(find.byTooltip('Select property'), findsOneWidget);
      expect(find.byTooltip('Filter report'), findsOneWidget);
    }

    // Apply status filter -> active filter count badge & Reset link appear.
    await tester.tap(find.byTooltip('Filter report'));
    await _pumpBounded(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Partial'));
    await _pumpBounded(tester);
    await tester.tap(find.text('Apply'));
    await _pumpBounded(tester);

    expect(find.text('1'), findsOneWidget);
    expect(find.text('Reset'), findsOneWidget);
    await tester.tap(find.text('Reset'));
    await _pumpBounded(tester);
    expect(find.text('Reset'), findsNothing);
  });
}
