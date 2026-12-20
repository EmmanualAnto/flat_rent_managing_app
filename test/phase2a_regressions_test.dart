import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/models/flat_model.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/building_details_screen.dart';
import 'package:flat_rent_manager/screens/move_in_screen.dart';
import 'package:flat_rent_manager/screens/payments_screen.dart';
import 'package:flat_rent_manager/screens/reports_screen.dart';
import 'package:flat_rent_manager/screens/tenants_screen.dart';
import 'package:flat_rent_manager/services/data_store.dart';

Widget _wrapWithProviders(AppProvider app, AuthProvider auth, Widget child) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ChangeNotifierProvider<AppProvider>.value(value: app),
    ],
    child: MaterialApp(home: child),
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

  testWidgets('PaymentsScreen displays amount paid, metadata, and detail sheet on narrow mobile', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_wrapWithProviders(app, auth, const PaymentsScreen()));
    await _pumpBounded(tester);

    // Most recent payments appear immediately; scroll to inspect the oldest entry too.
    expect(find.text('₹10000'), findsOneWidget);
    expect(find.text('₹16500'), findsOneWidget);
    expect(find.text('Arjun Mehta'), findsWidgets);
    expect(find.textContaining('Flat A-101 · Sunrise Residency'), findsWidgets);
    expect(find.textContaining('Paid 2026-11-03'), findsOneWidget);
    expect(find.text('Entry Bal ₹8500'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('₹18500'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await _pumpBounded(tester);
    expect(find.text('₹18500'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('₹10000'),
      -200,
      scrollable: find.byType(Scrollable).last,
    );
    await _pumpBounded(tester);

    await tester.tap(find.text('₹10000'));
    await _pumpBounded(tester);

    expect(find.text('Payable (This Entry)'), findsOneWidget);
    expect(find.text('Entry Balance Remaining'), findsOneWidget);
    expect(find.text('View Tenant'), findsOneWidget);
  });

  test('AppProvider.addPayment enriches missing tenant, flat, and building metadata', () async {
    final saved = await app.addPayment(
      RentPayment(
        leaseId: 1,
        month: 12,
        year: 2026,
        amount: 18500,
        amountPaid: 18500,
        balance: 0,
        paymentDate: '2026-12-01',
        paymentMethod: 'UPI',
        status: 'paid',
      ),
    );
    await app.flushPersistence();

    expect(saved.tenantName, 'Arjun Mehta');
    expect(saved.flatNumber, 'A-101');
    expect(saved.buildingName, 'Sunrise Residency');
    expect(saved.tenantId, 1);
    expect(saved.flatId, 1);
    expect(saved.buildingId, 1);
  });

  testWidgets('TenantsScreen shows active tenant with prior moved-out lease and handles empty names', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // Run DataStore/SharedPreferences persistence outside FakeAsync so real async
    // completion queues are not stalled before widget pumping begins.
    await tester.runAsync(() async {
      await app.createLease(
        Lease(
          tenantId: 1,
          flatId: 3,
          leaseStart: '2025-01-01',
          leaseEnd: '2025-12-31',
          monthlyRent: 22000,
          moveOutDate: '2025-12-31',
        ),
      );
      await app.addTenant(Tenant(name: '', phone: '9000000000'));
      await app.flushPersistence();
    });

    final arjunLeases = app.getLeasesByTenant(1);
    expect(arjunLeases.any((l) => l.moveOutDate == null), isTrue);
    expect(arjunLeases.any((l) => l.moveOutDate != null), isTrue);

    await tester.pumpWidget(_wrapWithProviders(app, auth, const TenantsScreen()));
    await _pumpBounded(tester);

    expect(find.text('Unnamed Tenant'), findsOneWidget);
    expect(find.text('?'), findsOneWidget);
    expect(find.text('Arjun Mehta'), findsOneWidget);
  });

  testWidgets('ReportsScreen search matches tenant or flat, handles vacant flats, and refreshes on rent update', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_wrapWithProviders(app, auth, const ReportsScreen()));
    await _pumpBounded(tester);

    // Open adaptive filter panel and search by tenant name only -> Arjun Mehta visible.
    await tester.tap(find.byTooltip('Filter report'));
    await _pumpBounded(tester);
    await tester.enterText(find.byType(TextFormField), 'Arjun');
    await tester.tap(find.text('Apply'));
    await _pumpBounded(tester);

    expect(find.text('Arjun Mehta'), findsOneWidget);
    expect(find.text('Priya Nair'), findsNothing);

    // Reset filters and enable Include Vacant Flats.
    await tester.tap(find.byTooltip('Filter report'));
    await _pumpBounded(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Reset Filters'));
    await _pumpBounded(tester);
    await tester.tap(find.byType(SwitchListTile));
    await _pumpBounded(tester);
    await tester.tap(find.text('Apply'));
    await _pumpBounded(tester);

    final verticalReportList = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    );
    await tester.scrollUntilVisible(
      find.textContaining('B-201'),
      200,
      scrollable: verticalReportList,
    );
    await _pumpBounded(tester);

    expect(find.textContaining('B-201'), findsWidgets);
    expect(find.text('Vacant'), findsWidgets);

    // Scroll back to top so A-101 is visible when checking rent refresh.
    await tester.scrollUntilVisible(
      find.textContaining('A-101'),
      -200,
      scrollable: verticalReportList,
    );
    await _pumpBounded(tester);

    // Update flat 1 rent (same list lengths) and confirm report refreshes.
    final flat1 = app.getFlat(1)!;
    await tester.runAsync(() async {
      await app.updateFlat(
        Flat(
          id: flat1.id,
          buildingId: flat1.buildingId,
          flatNumber: flat1.flatNumber,
          floor: flat1.floor,
          monthlyRent: 19900,
          status: flat1.status,
        ),
      );
      await app.flushPersistence();
    });
    await tester.pump();
    await _pumpBounded(tester);
    expect(find.text('₹19900'), findsWidgets);
  });

  testWidgets('BuildingDetailsScreen resolves active tenant from lease and renders on narrow screens', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final b1 = app.getBuilding(1)!;
    await tester.pumpWidget(_wrapWithProviders(app, auth, BuildingDetailsScreen(building: b1)));
    await _pumpBounded(tester);

    expect(find.text('Tenant: Arjun Mehta'), findsOneWidget);
    expect(find.text('Tenant: Priya Nair'), findsOneWidget);
  });

  testWidgets('MoveInScreen saves ID Proof and Advance Rent months', (tester) async {
    await tester.pumpWidget(
      _wrapWithProviders(app, auth, const MoveInScreen(buildingId: 1, flatId: 3)),
    );
    await _pumpBounded(tester);

    expect(find.widgetWithText(TextFormField, 'ID Proof (optional, e.g. Aadhaar, PAN)'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Advance Rent (months, optional)'), findsOneWidget);
  });

  test('DataStore and AppProvider collections support sequential mutations and persist', () async {
    await app.addBuilding(Building(buildingName: 'Test Tower'));
    await app.addFlat(Flat(buildingId: 1, flatNumber: 'C-301', floor: '3', monthlyRent: 24000));
    final addedTenant = await app.addTenant(Tenant(name: 'Test Resident', phone: '9876599999'));
    final activeLease = await app.createLease(
      Lease(
        tenantId: addedTenant.id!,
        flatId: 3,
        leaseStart: '2026-06-01',
        leaseEnd: '2027-05-31',
        monthlyRent: 22000,
      ),
    );
    await app.addPayment(
      RentPayment(
        leaseId: activeLease.id!,
        month: 12,
        year: 2026,
        amount: 22000,
        amountPaid: 22000,
        balance: 0,
        paymentDate: '2026-12-01',
        paymentMethod: 'UPI',
        status: 'paid',
      ),
    );
    await app.moveOut(activeLease.id!, '2026-12-15');
    await app.flushPersistence();

    final reloaded = AppProvider();
    await reloaded.bindSession('${auth.user!['id']}');
    await reloaded.flushPersistence();
    addTearDown(reloaded.dispose);

    expect(reloaded.buildings.any((b) => b.buildingName == 'Test Tower'), isTrue);
    expect(reloaded.flats.any((f) => f.flatNumber == 'C-301'), isTrue);
    expect(reloaded.tenants.any((t) => t.name == 'Test Resident'), isTrue);
    expect(reloaded.getFlat(3)?.status, 'vacant');
    expect(reloaded.payments.any((p) => p.leaseId == activeLease.id), isTrue);
  });
}
