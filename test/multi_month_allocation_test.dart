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
import 'package:flat_rent_manager/screens/tenant_details_screen.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/theme.dart';
import 'package:flat_rent_manager/utils/rent_calculator.dart';
import 'package:flat_rent_manager/widgets/loading_button.dart';

Widget _wrapWithProviders(AppProvider app, AuthProvider auth, Widget child) {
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
  group('Multi-month chronological allocation unit tests (₹1,35,000 pending)', () {
    // 9 unpaid completed months across a year boundary: Jul 2026 .. Mar 2027 (asOf Apr 2027)
    final lease = Lease(
      id: 77,
      tenantId: 1,
      flatId: 1,
      leaseStart: '2026-07-01',
      leaseEnd: '2027-06-30',
      monthlyRent: 15000,
    );
    final asOf = DateTime(2027, 4, 15);

    test('Payment of ₹1,35,000 clears all 9 unpaid months with ₹0 pending and ₹0 advance', () {
      final preview = RentCalculator.previewTotalOutstanding(
        lease: lease,
        monthlyRent: 15000,
        leasePayments: const [],
        enteredDiscount: 0,
        enteredPaid: 135000,
        asOf: asOf,
      );

      expect(preview.totalOutstanding, 135000);
      expect(preview.unpaidPeriodCount, 9);
      expect(preview.remainingOutstanding, 0);
      expect(preview.genuineAdvance, 0);
      expect(preview.allocations.length, 9);
      expect(preview.allocations.first.month, 7);
      expect(preview.allocations.first.year, 2026);
      expect(preview.allocations.last.month, 3);
      expect(preview.allocations.last.year, 2027);
      expect(preview.allocations.every((a) => a.allocatedPaid == 15000 && a.remainingAfter == 0), isTrue);
    });

    test('Payment of ₹1,00,000 leaves ₹35,000 pending and ₹0 advance (oldest unpaid first)', () {
      final preview = RentCalculator.previewTotalOutstanding(
        lease: lease,
        monthlyRent: 15000,
        leasePayments: const [],
        enteredDiscount: 0,
        enteredPaid: 100000,
        asOf: asOf,
      );

      expect(preview.totalOutstanding, 135000);
      expect(preview.remainingOutstanding, 35000);
      expect(preview.genuineAdvance, 0);
      // First 6 months (Jul..Dec 2026) receive 15,000 each = 90,000
      for (int i = 0; i < 6; i++) {
        expect(preview.allocations[i].allocatedPaid, 15000);
        expect(preview.allocations[i].remainingAfter, 0);
      }
      // 7th month (Jan 2027) receives 10,000 partial, 5,000 remaining
      expect(preview.allocations[6].month, 1);
      expect(preview.allocations[6].year, 2027);
      expect(preview.allocations[6].allocatedPaid, 10000);
      expect(preview.allocations[6].remainingAfter, 5000);
      // Feb & Mar 2027 remain unpaid (15,000 each)
      expect(preview.allocations[7].allocatedPaid, 0);
      expect(preview.allocations[8].allocatedPaid, 0);
    });

    test('Payment of ₹1,40,000 clears ₹1,35,000 pending and records ₹5,000 genuine advance', () {
      final preview = RentCalculator.previewTotalOutstanding(
        lease: lease,
        monthlyRent: 15000,
        leasePayments: const [],
        enteredDiscount: 0,
        enteredPaid: 140000,
        asOf: asOf,
      );

      expect(preview.totalOutstanding, 135000);
      expect(preview.remainingOutstanding, 0);
      expect(preview.genuineAdvance, 5000);
    });

    test('Prior partial payments, prior discounts, and pre-lease advance reduce total outstanding accurately', () {
      final priorPayments = [
        // Pre-lease advance of 5,000 (Jun 2026)
        RentPayment(
          id: 1,
          leaseId: 77,
          month: 6,
          year: 2026,
          amount: 5000,
          amountPaid: 5000,
          balance: -5000,
          paymentDate: '2026-06-25',
          status: 'paid',
        ),
        // Partial payment + discount in Jul 2026 (15,000 - 2,000 disc - 5,000 carry - 3,000 paid = 5,000 unpaid)
        RentPayment(
          id: 2,
          leaseId: 77,
          month: 7,
          year: 2026,
          amount: 13000,
          amountPaid: 3000,
          balance: 10000,
          paymentDate: '2026-07-05',
          status: 'partial',
          discount: 2000,
        ),
      ];

      // Total for 9 months = 135,000 - 2,000 disc - 5,000 pre-lease - 3,000 paid = 125,000
      final preview = RentCalculator.previewTotalOutstanding(
        lease: lease,
        monthlyRent: 15000,
        leasePayments: priorPayments,
        enteredDiscount: 5000,
        enteredPaid: 120000,
        asOf: asOf,
      );

      expect(preview.totalOutstanding, 125000);
      expect(preview.netPayable, 120000);
      expect(preview.remainingOutstanding, 0);
      expect(preview.genuineAdvance, 0);
    });
  });

  group('HomeScreen + CollectRentScreen multi-month end-to-end integration', () {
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

    Future<({Flat flat, Lease lease})> createNineMonthsPendingLease(
      WidgetTester tester,
    ) async {
      final now = DateTime.now();
      final nineMonthsAgo = DateTime(now.year, now.month - 9, 1);
      final leaseStart =
          '${nineMonthsAgo.year.toString().padLeft(4, '0')}-${nineMonthsAgo.month.toString().padLeft(2, '0')}-01';
      final leaseEnd =
          '${(now.year + 1).toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-01';

      final bld = await tester.runAsync(
        () => app.addBuilding(Building(buildingName: 'Arrears Tower')),
      );
      final flat = await tester.runAsync(
        () => app.addFlat(
          Flat(
            buildingId: bld!.id!,
            flatNumber: 'M-901',
            floor: '9',
            monthlyRent: 15000,
          ),
        ),
      );
      final tenant = await tester.runAsync(
        () => app.addTenant(Tenant(name: 'Vikram Singh', phone: '9876509090')),
      );
      final lease = await tester.runAsync(
        () => app.createLease(
          Lease(
            tenantId: tenant!.id!,
            flatId: flat!.id!,
            leaseStart: leaseStart,
            leaseEnd: leaseEnd,
            monthlyRent: 15000,
          ),
        ),
      );
      return (flat: flat!, lease: lease!);
    }

    testWidgets('Home -> Collect Rent defaults to Selected Month, allows switching to Total Pending to clear ₹1,35,000, and persists',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final created = await createNineMonthsPendingLease(tester);
      final flat = created.flat;
      final lease = created.lease;

      // 1. HomeScreen displays Pending Rent ₹135000
      await tester.pumpWidget(_wrapWithProviders(app, auth, const HomeScreen()));
      await _pumpBounded(tester);

      final tile = find.byKey(ValueKey('flat_tile_${flat.id}'));
      await tester.scrollUntilVisible(
        tile,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await _pumpBounded(tester);
      expect(find.descendant(of: tile, matching: find.text('Pending Rent')), findsOneWidget);
      expect(find.descendant(of: tile, matching: find.text('₹135000')), findsOneWidget);

      // 2. Tap flat -> tap Collect Rent -> defaults to Selected Month (15000), Total Pending available
      await tester.tap(tile);
      await _pumpBounded(tester);
      await tester.drag(find.byType(DraggableScrollableSheet),const Offset(0,-350));
      await _pumpBounded(tester);
      await tester.tap(find.text('Collect Rent').hitTestable());
      await _pumpBounded(tester);

      expect(find.widgetWithText(TextFormField, '15000'), findsOneWidget);
      expect(find.text('Total Pending (₹135000)'), findsOneWidget);

      // Entering 135000 while in Selected Month offers inline Total Pending switch
      await tester.enterText(find.widgetWithText(TextFormField, 'Amount Paid (₹) *'), '135000');
      await tester.pump();
      final switchBtn = find.text('Allocate across Total Pending (₹135000)');
      await tester.ensureVisible(switchBtn);
      await tester.tap(switchBtn);
      await _pumpBounded(tester);

      expect(find.text('Total Outstanding (9 mo)'), findsOneWidget);
      expect(find.text('Advance Payment'), findsNothing);

      // 3. Record ₹1,35,000 -> Receipt opens with ₹0 balance & no Advance Payment
      final recordBtn = find.widgetWithText(LoadingButton, 'Record Payment');
      await tester.ensureVisible(recordBtn);
      await tester.tap(recordBtn);
      await tester.runAsync(() => app.flushPersistence());
      await _pumpBounded(tester);

      expect(find.text('Payment Receipt'), findsOneWidget);
      expect(find.text('₹135000'), findsWidgets);
      expect(find.text('Advance Payment'), findsNothing);

      await tester.tap(find.text('Close'));
      await _pumpBounded(tester);

      // 4. HomeScreen now shows No pending amount and no red dot
      expect(find.descendant(of: tile, matching: find.text('No pending amount')), findsOneWidget);
      expect(find.byKey(ValueKey('flat_pending_dot_${flat.id}')), findsNothing);
      final dues = app.computeLeaseDues(lease);
      expect(dues.pendingRent, 0);
      expect(dues.advanceAmount, 0);
      expect(app.getPaymentsByLease(lease.id!).length, 9);

      // 5. Reload into fresh AppProvider and verify persistence
      await app.flushPersistence();
      final reloaded = AppProvider();
      await reloaded.bindSession('${auth.user!['id']}');
      addTearDown(reloaded.dispose);
      final reloadedDues = reloaded.computeLeaseDues(lease);
      expect(reloadedDues.pendingRent, 0);
      expect(reloadedDues.advanceAmount, 0);
      expect(reloaded.getPaymentsByLease(lease.id!).length, 9);
    });

    testWidgets('Paying ₹1,00,000 against ₹1,35,000 leaves ₹35,000 pending and ₹0 advance',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final created = await createNineMonthsPendingLease(tester);
      await tester.pumpWidget(
        _wrapWithProviders(
          app,
          auth,
          CollectRentScreen(leaseId: created.lease.id!, collectTotalPending: true),
        ),
      );
      await _pumpBounded(tester);

      final amountField = find.widgetWithText(TextFormField, 'Amount Paid (₹) *');
      await tester.enterText(amountField, '100000');
      await tester.pump();

      expect(find.text('Remaining Outstanding'), findsOneWidget);
      expect(find.text('₹35000'), findsWidgets);
      expect(find.text('Advance Payment'), findsNothing);

      final recordBtn = find.widgetWithText(LoadingButton, 'Record Payment');
      await tester.ensureVisible(recordBtn);
      await tester.tap(recordBtn);
      await tester.runAsync(() => app.flushPersistence());
      await _pumpBounded(tester);

      await tester.tap(find.text('Close'));
      await _pumpBounded(tester);

      final dues = app.computeLeaseDues(created.lease);
      expect(dues.pendingRent, 35000);
      expect(dues.advanceAmount, 0);
    });

    testWidgets('Paying ₹1,40,000 against ₹1,35,000 clears pending and records ₹5,000 genuine advance',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final created = await createNineMonthsPendingLease(tester);
      await tester.pumpWidget(
        _wrapWithProviders(
          app,
          auth,
          CollectRentScreen(leaseId: created.lease.id!, collectTotalPending: true),
        ),
      );
      await _pumpBounded(tester);

      final amountField = find.widgetWithText(TextFormField, 'Amount Paid (₹) *');
      await tester.enterText(amountField, '140000');
      await tester.pump();

      expect(find.text('Advance Payment'), findsOneWidget);
      expect(find.text('₹5000'), findsWidgets);
      expect(find.text('Remaining Outstanding'), findsNothing);

      final recordBtn = find.widgetWithText(LoadingButton, 'Record Payment');
      await tester.ensureVisible(recordBtn);
      await tester.tap(recordBtn);
      await tester.runAsync(() => app.flushPersistence());
      await _pumpBounded(tester);
      expect(find.text('Confirm Advance Payment'),findsOneWidget);
      expect(app.getPaymentsByLease(created.lease.id!),isEmpty);
      await tester.tap(find.text('Confirm Payment'));
      await _pumpBounded(tester);

      await tester.tap(find.text('Close'));
      await _pumpBounded(tester);

      final dues = app.computeLeaseDues(created.lease);
      expect(dues.pendingRent, 0);
      expect(dues.advanceAmount, 5000);
    });

    testWidgets('TenantDetailsScreen payment history shows full labels, discount breakdown, and actual amount received',
        (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final bld = await tester.runAsync(
        () => app.addBuilding(Building(buildingName: 'History Heights')),
      );
      final flat = await tester.runAsync(
        () => app.addFlat(Flat(buildingId: bld!.id!, flatNumber: 'H-101', floor: '1', monthlyRent: 10000)),
      );
      final tenant = await tester.runAsync(
        () => app.addTenant(Tenant(name: 'Meera Nair', phone: '9876540001')),
      );
      final lease = await tester.runAsync(
        () => app.createLease(
          Lease(
            tenantId: tenant!.id!,
            flatId: flat!.id!,
            leaseStart: '2026-01-01',
            leaseEnd: '2026-12-31',
            monthlyRent: 10000,
          ),
        ),
      );
      await tester.runAsync(() => app.addPayment(RentPayment(
        leaseId: lease!.id!,
        month: 1,
        year: 2026,
        amount: 9000,
        amountPaid: 9000,
        balance: 0,
        paymentDate: '2026-01-05',
        paymentMethod: 'UPI',
        status: 'paid',
        settled: true,
        discount: 1000,
        monthlyRent: 10000,
      )));
      await tester.runAsync(() => app.addPayment(RentPayment(
        leaseId: lease!.id!,
        month: 2,
        year: 2026,
        amount: 10000,
        amountPaid: 6000,
        balance: 4000,
        paymentDate: '2026-02-05',
        paymentMethod: 'Cash',
        status: 'partial',
        settled: false,
        discount: 0,
        monthlyRent: 10000,
      )));

      await tester.pumpWidget(
        _wrapWithProviders(app, auth, TenantDetailsScreen(tenantId: tenant!.id!)),
      );
      await _pumpBounded(tester);

      final historyTitle = find.text('Payment History');
      await tester.scrollUntilVisible(
        historyTitle,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await _pumpBounded(tester);

      expect(find.text('₹9000'), findsOneWidget);
      expect(find.text('Original Rent: ₹10000'), findsWidgets);
      expect(find.text('Discount Granted: -₹1000'), findsOneWidget);
      expect(find.text('Net Payable: ₹9000'), findsOneWidget);
      expect(find.text('₹6000'), findsOneWidget);
      expect(find.text('Remaining Balance: ₹4000'), findsOneWidget);
      // Zero-value discount rows and abbreviated labels must not appear.
      expect(find.textContaining('Discount Granted: -₹0'), findsNothing);
      expect(find.textContaining('Disc ₹'), findsNothing);
    });
  });
}
