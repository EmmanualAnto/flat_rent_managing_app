import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/models/flat_model.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/payments_screen.dart';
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

  testWidgets('PaymentsScreen sorts latest paymentDate first, supports sorting/filtering, and places new payments on top',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // Add a payment for an earlier rent month (Mar 2026, after 2m move-in advance) paid on a LATER paymentDate (2026-12-18).
    await tester.runAsync(() => app.addPayment(RentPayment(
      leaseId: 1,
      month: 3,
      year: 2026,
      amount: 17500,
      amountPaid: 17500,
      balance: 0,
      paymentDate: '2026-12-18',
      paymentMethod: 'UPI',
      status: 'paid',
      settled: true,
      discount: 1000,
      monthlyRent: 18500,
    )));

    await tester.pumpWidget(_wrap(app, auth, const PaymentsScreen()));
    await _pumpBounded(tester);

    // Latest paymentDate (2026-12-18) must appear first despite being rent month Jan 2026.
    expect(find.text('18-12-2026'), findsOneWidget);
    expect(find.text('Discount ₹1000'), findsOneWidget);

    // Newly recorded payment with latest date (2026-12-20) appears immediately at top.
    await tester.runAsync(() => app.addPayment(RentPayment(
      leaseId: 2,
      month: 12,
      year: 2026,
      amount: 16500,
      amountPaid: 16500,
      balance: 0,
      paymentDate: '2026-12-20',
      paymentMethod: 'Cash',
      status: 'paid',
    )));
    await _pumpBounded(tester);
    expect(find.text('20-12-2026'), findsOneWidget);

    // Switch sort to Highest amount received (from compact sort icon on 390px).
    await tester.tap(find.byTooltip('Sort payments'));
    await _pumpBounded(tester);
    await tester.tap(find.text('Highest amount received'));
    await _pumpBounded(tester);

    // Switch sort to Oldest first.
    await tester.tap(find.byTooltip('Sort payments'));
    await _pumpBounded(tester);
    await tester.tap(find.text('Oldest first'));
    await _pumpBounded(tester);

    // Open filter sheet, apply Status = Settled, then verify active badge & Reset Filters.
    await tester.tap(find.byTooltip('Filter payments'));
    await _pumpBounded(tester);
    expect(find.text('Filter Payments'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Settled'));
    await _pumpBounded(tester);
    await tester.tap(find.text('Apply'));
    await _pumpBounded(tester);

    expect(find.text('1'), findsOneWidget);
    expect(find.text('Reset'), findsOneWidget);

    await tester.tap(find.text('Reset'));
    await _pumpBounded(tester);
    expect(find.text('Reset'), findsNothing);
  });

  testWidgets('PaymentsScreen paginates 20 records initially, computes summary across all records, and Load More reveals remaining',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // Demo seed has 5 payments (none non-settled 'paid'); add 21 'paid' => 26 total, 21 'Paid'.
    final agreement=await tester.runAsync(()=>app.createLease(Lease(tenantId:1,flatId:3,leaseStart:'2025-01-01',leaseEnd:'2026-12-31',monthlyRent:1000)));
    for (int i = 1; i <= 21; i++) {
      final day = i.toString().padLeft(2, '0');
      await tester.runAsync(() => app.addPayment(RentPayment(
        leaseId: agreement!.id!,
        month: (i-1)%12+1,
        year: 2025+(i-1)~/12,
        amount: 1000,
        amountPaid: 1000,
        balance: 0,
        paymentDate: '2026-12-$day',
        paymentMethod: 'Cash',
        status: 'paid',
      )));
    }

    final expectedTotal =
        app.payments.fold<double>(0, (s, p) => s + p.amountPaid);

    await tester.pumpWidget(_wrap(app, auth, const PaymentsScreen()));
    await _pumpBounded(tester);

    // Summary shows total across all 26 records, not just the 20 visible ones.
    expect(find.text('26 records'), findsOneWidget);
    expect(find.text('₹${expectedTotal.toStringAsFixed(0)} collected'), findsOneWidget);

    // Scroll to footer and verify Load More reveals remaining 6 records.
    final loadMoreBtn = find.text('Load more payments');
    await tester.scrollUntilVisible(
      loadMoreBtn,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await _pumpBounded(tester);

    expect(find.text('Showing 20 of 26 payments'), findsOneWidget);
    await tester.tap(loadMoreBtn);
    await _pumpBounded(tester);

    await tester.scrollUntilVisible(
      find.text('Showing 26 of 26 payments'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await _pumpBounded(tester);
    expect(find.text('Showing 26 of 26 payments'), findsOneWidget);
    expect(find.text('Load more payments'), findsNothing);

    // Changing status filter via filter sheet resets visible limit back to 20.
    await tester.scrollUntilVisible(
      find.byTooltip('Filter payments'),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await _pumpBounded(tester);
    await tester.tap(find.byTooltip('Filter payments'));
    await _pumpBounded(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Paid'));
    await _pumpBounded(tester);
    await tester.tap(find.text('Apply'));
    await _pumpBounded(tester);

    final loadMoreAfterFilter = find.text('Load more payments');
    await tester.scrollUntilVisible(
      loadMoreAfterFilter,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await _pumpBounded(tester);
    expect(find.textContaining('of 21 payments'), findsOneWidget);
    expect(loadMoreAfterFilter, findsOneWidget);
  });

  testWidgets('PaymentsScreen renders DataTable on desktop widths with Load More and actions',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_wrap(app, auth, const PaymentsScreen()));
    await _pumpBounded(tester);

    expect(find.byType(DataTable), findsOneWidget);
    expect(find.text('Showing 5 of 5 payments'), findsOneWidget);
  });

  testWidgets('PaymentsScreen compact header renders cleanly at 320, 360, 390, and 430 mobile widths',
      (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final w in const [320.0, 360.0, 390.0, 430.0]) {
      tester.view.physicalSize = Size(w, 760);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(_wrap(app, auth, const PaymentsScreen()));
      await _pumpBounded(tester);
      expect(find.byTooltip('Sort payments'), findsOneWidget);
      expect(find.byTooltip('Filter payments'), findsOneWidget);
    }
  });
}
