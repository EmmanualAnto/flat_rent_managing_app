import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/models/flat_model.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/building_details_screen.dart';
import 'package:flat_rent_manager/screens/home_screen.dart';
import 'package:flat_rent_manager/screens/properties_screen.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/theme.dart';
import 'package:flat_rent_manager/utils/rent_calculator.dart';
import 'package:flat_rent_manager/widgets/rent_collection_progress.dart';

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
  group('RentCalculator.computeCollectionProgress & semantic colours', () {
    final asOf = DateTime(2026, 2, 15);
    final janLease = Lease(
      id: 1,
      tenantId: 1,
      flatId: 1,
      leaseStart: '2026-01-01',
      leaseEnd: '2026-12-31',
      monthlyRent: 10000,
    );

    test('Calculates 0%, 25%, 50%, 75%, and 100% accurately with matching semantic colours', () {
      for (final entry in const [
        (0.0, Color(0xFFB91C1C)),
        (2500.0, Color(0xFFE11D48)),
        (5000.0, Color(0xFFD97706)),
        (7500.0, Color(0xFF16A34A)),
        (10000.0, Color(0xFF059669)),
      ]) {
        final paid = entry.$1;
        final expectedColor = entry.$2;
        final progress = RentCalculator.computeCollectionProgress(
          activeLeases: [janLease],
          rentForLease: (l) => l.monthlyRent,
          paymentsForLease: (_) => paid == 0
              ? const []
              : [
                  RentPayment(
                    leaseId: 1,
                    month: 1,
                    year: 2026,
                    amount: 10000,
                    amountPaid: paid,
                    balance: 10000 - paid,
                    paymentDate: '2026-01-05',
                    status: paid >= 10000 ? 'paid' : 'partial',
                  ),
                ],
          asOf: asOf,
        );
        final expectedPct = (paid / 10000) * 100;
        expect(progress.hasDue, isTrue);
        expect(progress.percentage, closeTo(expectedPct, 0.01));
        expect(
          collectionProgressColors(progress.percentage).start,
          expectedColor,
        );
      }
    });

    test('Discounts reduce net obligation and genuine advance payments never inflate above 100%', () {
      // ₹10,000 rent with ₹1,000 discount -> ₹9,000 net due; ₹9,000 paid + ₹3,000 advance = ₹12,000 collected.
      final progress = RentCalculator.computeCollectionProgress(
        activeLeases: [janLease],
        rentForLease: (l) => l.monthlyRent,
        paymentsForLease: (_) => [
          RentPayment(
            leaseId: 1,
            month: 1,
            year: 2026,
            amount: 9000,
            amountPaid: 12000,
            balance: -3000,
            paymentDate: '2026-01-05',
            status: 'paid',
            settled: true,
            discount: 1000,
          ),
        ],
        asOf: asOf,
      );

      expect(progress.totalNetDue, 9000);
      expect(progress.settledNetRent, 9000);
      expect(progress.pendingRent, 0);
      expect(progress.percentage, 100);
    });

    test('No eligible rent obligations produce neutral hasDue=false state', () {
      final febLease = Lease(
        id: 2,
        tenantId: 1,
        flatId: 1,
        leaseStart: '2026-02-01',
        leaseEnd: '2027-01-31',
        monthlyRent: 10000,
      );
      final progress = RentCalculator.computeCollectionProgress(
        activeLeases: [febLease],
        rentForLease: (l) => l.monthlyRent,
        paymentsForLease: (_) => const [],
        asOf: asOf,
      );
      expect(progress.hasDue, isFalse);
      expect(progress.totalNetDue, 0);
      expect(progress.percentage, 0);
    });

    test('Portfolio percentage is monetary-weighted across buildings with unequal rents', () {
      final bigLease = Lease(
        id: 1,
        tenantId: 1,
        flatId: 1,
        leaseStart: '2026-01-01',
        leaseEnd: '2026-12-31',
        monthlyRent: 30000,
      );
      final smallLease = Lease(
        id: 2,
        tenantId: 2,
        flatId: 2,
        leaseStart: '2026-01-01',
        leaseEnd: '2026-12-31',
        monthlyRent: 10000,
      );
      // Big building: ₹30,000 paid (100%); Small building: ₹0 paid (0%).
      // Monetary weighted = 30,000 / 40,000 = 75% (NOT 50% unweighted average).
      final progress = RentCalculator.computeCollectionProgress(
        activeLeases: [bigLease, smallLease],
        rentForLease: (l) => l.monthlyRent,
        paymentsForLease: (id) => id == 1
            ? [
                RentPayment(
                  leaseId: 1,
                  month: 1,
                  year: 2026,
                  amount: 30000,
                  amountPaid: 30000,
                  balance: 0,
                  paymentDate: '2026-01-05',
                  status: 'paid',
                ),
              ]
            : const [],
        asOf: asOf,
      );

      expect(progress.totalNetDue, 40000);
      expect(progress.settledNetRent, 30000);
      expect(progress.pendingRent, 10000);
      expect(progress.percentage, 75);
    });
  });

  group('Home, Properties, and BuildingDetails progress bar integration', () {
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

    testWidgets('Home, Properties, and BuildingDetails display RentCollectionProgressBar and update dynamically',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = DataStore();
      await store.clearAllForCurrentUser();
      await store.setDemoSeeded(true);
      await app.loadAll();

      final now = DateTime.now();
      final prevMonth = DateTime(now.year, now.month - 1, 1);
      final prevStart =
          '${prevMonth.year.toString().padLeft(4, '0')}-${prevMonth.month.toString().padLeft(2, '0')}-01';
      final endStr =
          '${(now.year + 1).toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-01';

      final bld = await tester.runAsync(
        () => app.addBuilding(Building(buildingName: 'Progress Heights')),
      );
      final flat = await tester.runAsync(
        () => app.addFlat(Flat(buildingId: bld!.id!, flatNumber: 'P-101', floor: '1', monthlyRent: 20000)),
      );
      final tenant = await tester.runAsync(
        () => app.addTenant(Tenant(name: 'Ananya Sen', phone: '9876511100')),
      );
      final lease = await tester.runAsync(
        () => app.createLease(
          Lease(
            tenantId: tenant!.id!,
            flatId: flat!.id!,
            leaseStart: prevStart,
            leaseEnd: endStr,
            monthlyRent: 20000,
          ),
        ),
      );

      // 0% initially
      await tester.pumpWidget(_wrap(app, auth, const HomeScreen()));
      await _pumpBounded(tester);
      expect(find.byType(RentCollectionProgressBar), findsOneWidget);
      expect(find.text('0%'), findsOneWidget);

      // Pay ₹10,000 -> 50% immediately
      await tester.runAsync(() => app.addPayment(RentPayment(
        leaseId: lease!.id!,
        month: prevMonth.month,
        year: prevMonth.year,
        amount: 20000,
        amountPaid: 10000,
        balance: 10000,
        paymentDate: prevStart,
        status: 'partial',
      )));
      await _pumpBounded(tester);
      expect(find.text('50%'), findsOneWidget);

      // PropertiesScreen & BuildingDetailsScreen also show 50%
      await tester.pumpWidget(_wrap(app, auth, const PropertiesScreen()));
      await _pumpBounded(tester);
      expect(find.byType(RentCollectionProgressBar), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);

      await tester.pumpWidget(_wrap(app, auth, BuildingDetailsScreen(building: bld!)));
      await _pumpBounded(tester);
      expect(find.byType(RentCollectionProgressBar), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
    });
  });
}
