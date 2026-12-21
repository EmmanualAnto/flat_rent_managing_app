import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/models/flat_model.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/collect_rent_screen.dart';
import 'package:flat_rent_manager/screens/home_screen.dart';
import 'package:flat_rent_manager/screens/login_screen.dart';
import 'package:flat_rent_manager/screens/main_shell.dart';
import 'package:flat_rent_manager/screens/move_in_screen.dart';
import 'package:flat_rent_manager/screens/move_out_screen.dart';
import 'package:flat_rent_manager/screens/payments_screen.dart';
import 'package:flat_rent_manager/screens/properties_screen.dart';
import 'package:flat_rent_manager/screens/reports_screen.dart';
import 'package:flat_rent_manager/screens/tenant_details_screen.dart';
import 'package:flat_rent_manager/screens/tenants_screen.dart';
import 'package:flat_rent_manager/screens/users_screen.dart';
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

  testWidgets('HomeScreen preserves building sections, square flat grid, pending indicator, and bottom sheet on small phones with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      _wrapWithApp(app, auth, const HomeScreen(), textScale: 1.35),
    );
    await _pumpBounded(tester);

    await tester.scrollUntilVisible(find.text('Sunrise Residency'),100,scrollable:find.byType(Scrollable).first);
    await _pumpBounded(tester);
    expect(find.text('Sunrise Residency'), findsOneWidget);
    expect(find.text('A-101'), findsOneWidget);
    expect(find.text('B-201'), findsOneWidget);

    // Confirm square proportions on the clickable flat tile and red pending marker.
    final flatTileSize = tester.getSize(find.byKey(const ValueKey('flat_tile_1')));
    expect(flatTileSize.width, closeTo(flatTileSize.height, 0.5));
    expect(find.byKey(const ValueKey('flat_pending_dot_1')), findsOneWidget);
    expect(find.byKey(const ValueKey('flat_pending_dot_3')), findsNothing);

    // Ensure the second building section and its square flats are accessible.
    final secondBuilding = find.text('Green Valley Apartments');
    await tester.scrollUntilVisible(
      secondBuilding,
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await _pumpBounded(tester);
    expect(secondBuilding, findsOneWidget);
    expect(find.text('G-01'), findsOneWidget);

    // Scroll back to A-101 and tap it to open its detail sheet.
    await tester.scrollUntilVisible(
      find.text('A-101'),
      -150,
      scrollable: find.byType(Scrollable).first,
    );
    await _pumpBounded(tester);

    await tester.tap(find.text('A-101'));
    await _pumpBounded(tester);

    expect(find.text('Flat A-101'), findsOneWidget);

    // Scroll inside the DraggableScrollableSheet so action buttons at the bottom
    // are brought into view on 320x640 screens with 1.35x text scaling.
    final viewTenantFinder = find.text('View Tenant & Payment History');
    await tester.scrollUntilVisible(
      viewTenantFinder,
      150,
      scrollable: find.byType(Scrollable).last,
    );
    await _pumpBounded(tester);

    expect(find.text('Collect Rent'), findsWidgets);
    expect(viewTenantFinder, findsOneWidget);
  });

  testWidgets('MainShell uses 5-tab NavigationBar on phones and Account sheet exposes Manage Users and Reset Demo Data', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_wrapWithApp(app, auth, const MainShell()));
    await _pumpBounded(tester);

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.text('Properties'), findsOneWidget);
    expect(find.text('Tenants'), findsOneWidget);
    expect(find.text('Payments'), findsOneWidget);
    expect(find.text('Reports'), findsOneWidget);

    // Open Account bottom sheet.
    await tester.tap(find.byTooltip('Account'));
    await _pumpBounded(tester);

    expect(find.text('Demo Admin'), findsOneWidget);
    expect(find.text('Change Password'), findsOneWidget);
    expect(find.text('Manage Users'), findsOneWidget);
    expect(find.text('Reset Demo Data'), findsOneWidget);
    expect(find.text('Sign Out'), findsOneWidget);
  });

  testWidgets('MainShell adapts to NavigationRail on tablet/desktop width', (tester) async {
    tester.view.physicalSize = const Size(900, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_wrapWithApp(app, auth, const MainShell()));
    await _pumpBounded(tester);

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Users'), findsOneWidget);
  });

  testWidgets('ReportsScreen renders compact statement on phones and DataTable on tablets without overflow', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      _wrapWithApp(app, auth, const ReportsScreen(), textScale: 1.3),
    );
    await _pumpBounded(tester);

    expect(find.byType(DataTable), findsNothing);
    expect(find.text('Net Rent Due'), findsOneWidget);
    expect(find.text('A-101'), findsOneWidget);
    expect(find.text('Arjun Mehta'), findsOneWidget);

    // Switch to tablet width.
    tester.view.physicalSize = const Size(800, 900);
    await _pumpBounded(tester);

    expect(find.byType(DataTable), findsWidgets);
  });

  testWidgets('Core screens render cleanly across 320, 360, 390, and 430 mobile widths with enlarged text', (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final width in const [320.0, 360.0, 390.0, 430.0]) {
      tester.view.physicalSize = Size(width, 760);
      tester.view.devicePixelRatio = 1.0;

      for (final screen in const [
        LoginScreen(),
        PropertiesScreen(),
        TenantsScreen(),
        PaymentsScreen(),
        TenantDetailsScreen(tenantId: 1),
        MoveInScreen(),
        MoveOutScreen(),
        CollectRentScreen(leaseId: 1),
      ]) {
        await tester.pumpWidget(
          _wrapWithApp(app, auth, screen, textScale: 1.3),
        );
        await _pumpBounded(tester);
      }
    }
  });

  testWidgets('UsersScreen preserves read-only status badges without Active Account switch in edit dialog', (tester) async {
    await tester.pumpWidget(_wrapWithApp(app, auth, const UsersScreen()));
    await _pumpBounded(tester);

    expect(find.text('Demo Admin'), findsOneWidget);

    await tester.tap(find.byTooltip('User actions').first);
    await _pumpBounded(tester);
    await tester.tap(find.text('Edit'));
    await _pumpBounded(tester);

    expect(find.text('Edit admin'), findsOneWidget);
    expect(find.text('Active Account'), findsNothing);
  });

  testWidgets('HomeScreen flat tiles display pending rent, partial, discounted settled, advance credit, zero balance, and vacant states on narrow mobile', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = DataStore();
    await store.clearAllForCurrentUser();
    await store.setDemoSeeded(true); await app.loadAll();

    final now = DateTime.now();
    final prevMonthDate = DateTime(now.year, now.month - 1, 1);
    final prevStart =
        '${prevMonthDate.year.toString().padLeft(4, '0')}-${prevMonthDate.month.toString().padLeft(2, '0')}-01';
    final curStart =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-01';
    final endStr =
        '${(now.year + 1).toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-01';

    final bld = await tester.runAsync(() => app.addBuilding(Building(buildingName: 'Balance Plaza')));
    final fPending = await tester.runAsync(
      () => app.addFlat(Flat(buildingId: bld!.id!, flatNumber: 'F-101', floor: '1', monthlyRent: 10000)),
    );
    final fPartial = await tester.runAsync(
      () => app.addFlat(Flat(buildingId: bld!.id!, flatNumber: 'F-102', floor: '1', monthlyRent: 10000)),
    );
    final fDiscounted = await tester.runAsync(
      () => app.addFlat(Flat(buildingId: bld!.id!, flatNumber: 'F-103', floor: '1', monthlyRent: 10000)),
    );
    final fAdvance = await tester.runAsync(
      () => app.addFlat(Flat(buildingId: bld!.id!, flatNumber: 'F-104', floor: '1', monthlyRent: 10000)),
    );
    final fZero = await tester.runAsync(
      () => app.addFlat(Flat(buildingId: bld!.id!, flatNumber: 'F-105', floor: '1', monthlyRent: 10000)),
    );
    final fVacant = await tester.runAsync(
      () => app.addFlat(Flat(buildingId: bld!.id!, flatNumber: 'F-106', floor: '1', monthlyRent: 12500)),
    );

    final t1 = await tester.runAsync(() => app.addTenant(Tenant(name: 'Tenant One', phone: '9000000001')));
    final t2 = await tester.runAsync(() => app.addTenant(Tenant(name: 'Tenant Two', phone: '9000000002')));
    final t3 = await tester.runAsync(() => app.addTenant(Tenant(name: 'Tenant Three', phone: '9000000003')));
    final t4 = await tester.runAsync(() => app.addTenant(Tenant(name: 'Tenant Four', phone: '9000000004')));
    final t5 = await tester.runAsync(() => app.addTenant(Tenant(name: 'Tenant Five', phone: '9000000005')));

    // 1. Outstanding rent (prevMonth unpaid -> ₹10,000 pending).
    await tester.runAsync(() => app.createLease(Lease(
      tenantId: t1!.id!, flatId: fPending!.id!, leaseStart: prevStart, leaseEnd: endStr, monthlyRent: 10000,
    )));
    // 2. Partial payment (prevMonth ₹6,000 paid -> ₹4,000 pending).
    final l2 = await tester.runAsync(() => app.createLease(Lease(
      tenantId: t2!.id!, flatId: fPartial!.id!, leaseStart: prevStart, leaseEnd: endStr, monthlyRent: 10000,
    )));
    await tester.runAsync(() => app.addPayment(RentPayment(
      leaseId: l2!.id!, month: prevMonthDate.month, year: prevMonthDate.year,
      amount: 10000, amountPaid: 6000, balance: 4000, paymentDate: prevStart, status: 'partial',
    )));
    // 3. Discounted settlement (prevMonth ₹1,000 discount + ₹9,000 paid -> No pending amount, no advance).
    final l3 = await tester.runAsync(() => app.createLease(Lease(
      tenantId: t3!.id!, flatId: fDiscounted!.id!, leaseStart: prevStart, leaseEnd: endStr, monthlyRent: 10000,
    )));
    await tester.runAsync(() => app.addPayment(RentPayment(
      leaseId: l3!.id!, month: prevMonthDate.month, year: prevMonthDate.year,
      amount: 9000, amountPaid: 9000, balance: 0, paymentDate: prevStart, status: 'paid', settled: true, discount: 1000,
    )));
    // 4. Genuine advance credit (current month ₹13,000 paid on ₹10,000 rent -> ₹3,000 Advance).
    final l4 = await tester.runAsync(() => app.createLease(Lease(
      tenantId: t4!.id!, flatId: fAdvance!.id!, leaseStart: curStart, leaseEnd: endStr, monthlyRent: 10000,
    )));
    await tester.runAsync(() => app.addPayment(RentPayment(
      leaseId: l4!.id!, month: now.month, year: now.year,
      amount: 10000, amountPaid: 13000, balance: 0, advanceCredit:3000, paymentKey:newPaymentKey(), paymentDate: curStart, status: 'paid',
    )));
    // 5. Zero balance (current month started, 0 pending & 0 advance).
    await tester.runAsync(() => app.createLease(Lease(
      tenantId: t5!.id!, flatId: fZero!.id!, leaseStart: curStart, leaseEnd: endStr, monthlyRent: 10000,
    )));

    await tester.pumpWidget(_wrapWithApp(app, auth, const HomeScreen(), textScale: 1.35));
    await _pumpBounded(tester);

    // Tile 1: Pending Rent ₹10000 + red dot
    final tile1 = find.byKey(ValueKey('flat_tile_${fPending!.id}'));
    await tester.scrollUntilVisible(tile1,100,scrollable:find.byType(Scrollable).first);
    await _pumpBounded(tester);
    expect(find.descendant(of: tile1, matching: find.text('Pending Rent')), findsOneWidget);
    expect(find.descendant(of: tile1, matching: find.text('₹10000')), findsOneWidget);
    expect(find.byKey(ValueKey('flat_pending_dot_${fPending.id}')), findsOneWidget);

    // Tile 2: Partial payment -> Pending Rent ₹4000 + red dot
    final tile2 = find.byKey(ValueKey('flat_tile_${fPartial!.id}'));
    expect(find.descendant(of: tile2, matching: find.text('Pending Rent')), findsOneWidget);
    expect(find.descendant(of: tile2, matching: find.text('₹4000')), findsOneWidget);
    expect(find.byKey(ValueKey('flat_pending_dot_${fPartial.id}')), findsOneWidget);

    // Tile 3: Discounted settlement -> No pending amount, NO Advance, NO red dot
    final tile3 = find.byKey(ValueKey('flat_tile_${fDiscounted!.id}'));
    expect(find.descendant(of: tile3, matching: find.text('No pending amount')), findsOneWidget);
    expect(find.descendant(of: tile3, matching: find.text('Advance')), findsNothing);
    expect(find.byKey(ValueKey('flat_pending_dot_${fDiscounted.id}')), findsNothing);

    // Tile 4: Prepaid current month (₹10,000) + unallocated advance (₹3,000) = ₹13,000 Advance
    final tile4 = find.byKey(ValueKey('flat_tile_${fAdvance!.id}'));
    expect(find.descendant(of: tile4, matching: find.text('Advance')), findsOneWidget);
    expect(find.descendant(of: tile4, matching: find.text('₹13000')), findsOneWidget);
    expect(find.byKey(ValueKey('flat_pending_dot_${fAdvance.id}')), findsNothing);

    // Tile 5: Zero balance -> No pending amount (monthly rent not shown on tile)
    final tile5 = find.byKey(ValueKey('flat_tile_${fZero!.id}'));
    expect(find.descendant(of: tile5, matching: find.text('No pending amount')), findsOneWidget);
    expect(find.descendant(of: tile5, matching: find.text('₹10000')), findsNothing);

    // Tile 6: Vacant -> Vacant only, no ₹12500 on tile
    final tile6 = find.byKey(ValueKey('flat_tile_${fVacant!.id}'));
    expect(find.descendant(of: tile6, matching: find.text('Vacant')), findsOneWidget);
    expect(find.descendant(of: tile6, matching: find.text('₹12500')), findsNothing);

    // Tapping settled flat still shows Monthly Rent in the details bottom sheet.
    await tester.tap(tile3);
    await _pumpBounded(tester);
    expect(find.text('Monthly Rent'), findsOneWidget);
    expect(find.text('₹10000'), findsWidgets);
  });
}
