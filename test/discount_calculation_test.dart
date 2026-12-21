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
import 'package:flat_rent_manager/screens/payments_screen.dart';
import 'package:flat_rent_manager/screens/reports_screen.dart';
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
    child: MaterialApp(key: UniqueKey(), theme: AppTheme.theme, home: child),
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
  group('RentCalculator unit rules', () {
    final lease = Lease(
      id: 99,
      tenantId: 1,
      flatId: 1,
      leaseStart: '2026-01-01',
      leaseEnd: '2026-12-31',
      monthlyRent: 10000,
    );

    test('Full payment without discount has zero balance and zero advance', () {
      final preview = RentCalculator.previewCollection(
        lease: lease,
        monthlyRent: 10000,
        leasePayments: const [],
        payMonth: 1,
        payYear: 2026,
        enteredDiscount: 0,
        enteredPaid: 10000,
      );
      expect(preview.netRentForPeriod, 10000);
      expect(preview.remainingPayableBeforeEntry, 10000);
      expect(preview.remainingBalance, 0);
      expect(preview.advancePayment, 0);
    });

    test(
      'Full payment with discount reduces net payable and creates zero advance',
      () {
        final preview = RentCalculator.previewCollection(
          lease: lease,
          monthlyRent: 10000,
          leasePayments: const [],
          payMonth: 1,
          payYear: 2026,
          enteredDiscount: 1000,
          enteredPaid: 9000,
        );
        expect(preview.netRentForPeriod, 9000);
        expect(preview.remainingPayableBeforeEntry, 9000);
        expect(preview.remainingBalance, 0);
        expect(preview.advancePayment, 0);

        final dues = RentCalculator.computeLeaseDues(
          lease: lease,
          monthlyRent: 10000,
          payments: [
            RentPayment(
              leaseId: 99,
              month: 1,
              year: 2026,
              amount: 9000,
              amountPaid: 9000,
              balance: 0,
              paymentDate: '2026-01-05',
              status: 'paid',
              settled: true,
              discount: 1000,
            ),
          ],
          asOf: DateTime(2026, 1, 20),
        );
        // During Jan (before Jan becomes billable in Feb), ₹9,000 cash is prepaid
        // advance (discount of ₹1,000 is not cash and does not inflate advance).
        expect(dues.pendingRent, 0);
        expect(dues.advanceAmount, 9000);
        final febDues = RentCalculator.computeLeaseDues(
          lease: lease,
          monthlyRent: 10000,
          payments: [
            RentPayment(
              leaseId: 99,
              month: 1,
              year: 2026,
              amount: 9000,
              amountPaid: 9000,
              balance: 0,
              paymentDate: '2026-01-05',
              status: 'paid',
              settled: true,
              discount: 1000,
            ),
          ],
          asOf: DateTime(2026, 2, 1),
        );
        expect(febDues.pendingRent, 0);
        expect(febDues.advanceAmount, 0);
      },
    );

    test(
      'Partial payment with discount tracks remaining balance and prevents double discount',
      () {
        final firstPayment = RentPayment(
          id: 1,
          leaseId: 99,
          month: 1,
          year: 2026,
          amount: 9000,
          amountPaid: 6000,
          balance: 3000,
          paymentDate: '2026-01-05',
          status: 'partial',
          settled: false,
          discount: 1000,
        );
        final secondPreview = RentCalculator.previewCollection(
          lease: lease,
          monthlyRent: 10000,
          leasePayments: [firstPayment],
          payMonth: 1,
          payYear: 2026,
          enteredDiscount: 0,
          enteredPaid: 3000,
        );
        expect(secondPreview.alreadyPaid, 6000);
        expect(secondPreview.previousDiscount, 1000);
        expect(secondPreview.maxNewDiscount, 3000);
        expect(secondPreview.remainingPayableBeforeEntry, 3000);
        expect(secondPreview.remainingBalance, 0);
        expect(secondPreview.advancePayment, 0);
      },
    );

    test(
      'Existing advance credit and genuine overpayment after discount compute accurately',
      () {
        final janOverpay = RentPayment(
          id: 1,
          leaseId: 99,
          month: 1,
          year: 2026,
          amount: 10000,
          amountPaid: 12000,
          balance: -2000,
          paymentDate: '2026-01-05',
          status: 'paid',
          settled: false,
          discount: 0,
        );
        final febPreview = RentCalculator.previewCollection(
          lease: lease,
          monthlyRent: 10000,
          leasePayments: [janOverpay],
          payMonth: 2,
          payYear: 2026,
          enteredDiscount: 1000,
          enteredPaid: 9000,
        );
        expect(febPreview.advanceCreditAvailable, 2000);
        expect(febPreview.remainingPayableBeforeEntry, 7000);
        expect(febPreview.remainingBalance, 0);
        expect(febPreview.advancePayment, 2000);
      },
    );
  });

  group(
    'CollectRentScreen, PaymentsScreen, ReportsScreen & HomeScreen discount integration',
    () {
      late AppProvider app;
      late AuthProvider auth;

      setUp(() async {
        SharedPreferences.setMockInitialValues({});
        AppConfig.setOverrideForTesting(
          EnvironmentConfig.resolve(appEnv: 'demo'),
        );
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

      testWidgets(
        'Entering discount auto-updates collection amount, saves zero advance, updates history/receipt/reports, and persists',
        (tester) async {
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          // Set up a clean building, flat (₹10,000), tenant, and lease starting current month.
          final now = DateTime.now();
          final currentStart =
              '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-01';
          final nextEnd =
              '${(now.year + 1).toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-01';

          final bld = await tester.runAsync(
            () => app.addBuilding(Building(buildingName: 'Discount Plaza')),
          );
          final flat = await tester.runAsync(
            () => app.addFlat(
              Flat(
                buildingId: bld!.id!,
                flatNumber: 'D-101',
                floor: '1',
                monthlyRent: 10000,
              ),
            ),
          );
          final tenant = await tester.runAsync(
            () => app.addTenant(Tenant(name: 'Kiran Rao', phone: '9876512340')),
          );
          final lease = await tester.runAsync(
            () => app.createLease(
              Lease(
                tenantId: tenant!.id!,
                flatId: flat!.id!,
                leaseStart: currentStart,
                leaseEnd: nextEnd,
                monthlyRent: 10000,
              ),
            ),
          );

          await tester.pumpWidget(
            _wrapWithProviders(
              app,
              auth,
              CollectRentScreen(leaseId: lease!.id!),
            ),
          );
          await _pumpBounded(tester);

          // Initial auto-populated amount is ₹10,000.
          final discountField = find.widgetWithText(
            TextFormField,
            'Discount (₹, optional)',
          );
          expect(find.widgetWithText(TextFormField, '10000'), findsOneWidget);

          // Enter invalid negative or over-rent discount -> rejected without saving.
          await tester.enterText(discountField, '12000');
          await tester.pump();
          expect(find.textContaining('Must be ₹0 – ₹10000'), findsOneWidget);

          final recordBtn = find.widgetWithText(
            LoadingButton,
            'Record Payment',
          );
          await tester.ensureVisible(recordBtn);
          await _pumpBounded(tester);
          await tester.tap(recordBtn);
          await _pumpBounded(tester);
          expect(app.getPaymentsByLease(lease.id!), isEmpty);

          // Enter valid ₹1,000 discount -> Amount Paid automatically updates to ₹9,000!
          await tester.ensureVisible(discountField);
          await tester.enterText(discountField, '1000');
          await tester.pump();

          expect(find.widgetWithText(TextFormField, '9000'), findsOneWidget);
          expect(find.text('Monthly Rent'), findsWidgets);
          expect(find.text('-₹1000'), findsWidgets);
          expect(find.text('Net Payable'), findsOneWidget);
          expect(find.text('Advance Payment'), findsNothing);

          // Record discounted full payment.
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pump(const Duration(seconds: 5));
          await _pumpBounded(tester);
          await Scrollable.ensureVisible(
            tester.element(recordBtn),
            alignment: 0.5,
          );
          await _pumpBounded(tester);
          await tester.tap(recordBtn);
          await tester.pump();
          await tester.runAsync(() => app.flushPersistence());
          await _pumpBounded(tester);

          final savedList = app.getPaymentsByLease(lease.id!);
          expect(savedList.length, 1);
          final saved = savedList.first;
          expect(saved.amountPaid, 9000);
          expect(saved.discount, 1000);
          expect(saved.amount, 9000);
          expect(saved.balance, 0);
          expect(saved.status, 'paid');
          expect(saved.settled, isTrue);

          // Receipt shows Original Rent, Discount, Net Payable, and Amount Paid.
          expect(find.text('Payment Receipt'), findsOneWidget);
          expect(find.text('₹10000'), findsWidgets);
          expect(find.text('-₹1000'), findsWidgets);
          expect(find.text('₹9000'), findsWidgets);
          expect(find.text('Advance Payment'), findsNothing);

          await tester.tap(find.text('Close'));
          await _pumpBounded(tester);

          // Dues during current month: 0 pending, ₹9,000 prepaid cash advance (₹1,000 discount excluded).
          final dues = app.computeLeaseDues(lease);
          expect(dues.pendingRent, 0);
          expect(dues.advanceAmount, 9000);

          // HomeScreen: no pending red dot on flat D-101.
          await tester.pumpWidget(
            _wrapWithProviders(app, auth, const HomeScreen()),
          );
          await _pumpBounded(tester);
          expect(
            find.byKey(ValueKey('flat_pending_dot_${flat!.id}')),
            findsNothing,
          );

          // PaymentsScreen: shows ₹9,000 received and Discount ₹1,000 separately.
          await tester.pumpWidget(
            _wrapWithProviders(app, auth, const PaymentsScreen()),
          );
          await _pumpBounded(tester);
          expect(find.text('₹9000'), findsWidgets);
          expect(find.text('Discount ₹1000'), findsOneWidget);

          // ReportsScreen: shows Net Rent Due ₹9,000, Settled Rent ₹9,000, Discount ₹1,000, Outstanding ₹0.
          await tester.pumpWidget(
            _wrapWithProviders(app, auth, const ReportsScreen()),
          );
          await _pumpBounded(tester);
          expect(find.text('Disc ₹1000'), findsWidgets);
          expect(find.text('₹9000'), findsWidgets);

          // Reload into fresh AppProvider -> persisted values remain consistent.
          await app.flushPersistence();
          final reloaded = AppProvider();
          await reloaded.bindSession('${auth.user!['id']}');
          addTearDown(reloaded.dispose);
          final reloadedPmt = reloaded.getPaymentsByLease(lease.id!).first;
          expect(reloadedPmt.amountPaid, 9000);
          expect(reloadedPmt.discount, 1000);
          expect(reloadedPmt.amount, 9000);
          expect(reloadedPmt.balance, 0);
          expect(reloaded.computeLeaseDues(lease).advanceAmount, 9000);
        },
      );
    },
  );
}
