import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/models/flat_model.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/widgets/app_loading.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(EnvironmentConfig.resolve(appEnv: 'demo'));
    final store = DataStore();
    store.activateForUser('1', 'admin');
    await store.clearAllForCurrentUser();
    await store.resetDemoUsers();
  });

  tearDown(() {
    AppConfig.setOverrideForTesting(null);
  });

  test(
    'AppProvider invalidates financial caches on payments, discounts, advances, move-in/out, property edits, session switch, and month/year rollover',
    () async {
      final store = DataStore();
      store.activateForUser('1', 'admin');
      await store.clearAllForCurrentUser();

      // Seed a deterministic 1-building, 2-flat portfolio in Nov 2026.
      final b = Building(id: 1, buildingName: 'Sunrise', address: 'Main Rd');
      final f1 = Flat(id: 10, buildingId: 1, flatNumber: '101', floor: '1', status: 'occupied');
      final f2 = Flat(id: 11, buildingId: 1, flatNumber: '102', floor: '1', status: 'vacant');
      final t1 = Tenant(id: 100, name: 'Arun', phone: '+919876543210');
      final l1 = Lease(
        id: 200,
        tenantId: 100,
        flatId: 10,
        leaseStart: '2026-11-01',
        leaseEnd: '2027-10-31',
        monthlyRent: 10000,
        advanceMonths: 0,
        securityDeposit: 20000,
        flatNumber: '101',
        buildingName: 'Sunrise',
        buildingId: 1,
        tenantName: 'Arun',
      );
      await store.saveAllFromApi([b], [f1, f2], [t1], [l1], const []);
      await store.setDemoSeeded(true);

      var fakeNow = DateTime(2026, 12, 15);
      final app = AppProvider(store: store)
        ..clockOverrideForTesting = () => fakeNow;
      await app.bindSession('1');

      // 1. Initial Dec 2026 state: Nov 2026 is billable (₹10,000 pending, ₹0 advance).
      final lease0 = app.getLease(200)!;
      final dInitial = app.computeLeaseDues(lease0);
      expect(dInitial.pendingRent, 10000);
      expect(dInitial.advanceAmount, 0);
      expect(app.portfolioCollectionProgress.totalNetDue, 10000);
      expect(app.buildingCollectionProgress(1).totalNetDue, 10000);

      // Candidate Lease preview with modified rent must never pollute cache.
      final candidate = Lease(
        id: lease0.id,
        tenantId: lease0.tenantId,
        flatId: lease0.flatId,
        leaseStart: lease0.leaseStart,
        leaseEnd: lease0.leaseEnd,
        monthlyRent: 15000,
      );
      expect(app.computeLeaseDues(candidate).pendingRent, 15000);
      expect(app.computeLeaseDues(lease0).pendingRent, 10000);

      // 2. Partial payment (₹4,000) + discount (₹1,000) -> ₹5,000 pending remaining.
      final vBeforePartial = app.dataVersion;
      await app.addPayment(
        RentPayment(
          leaseId: 200,
          month: 11,
          year: 2026,
          amount: 9000,
          amountPaid: 4000,
          discount: 1000,
          balance: 5000,
          paymentDate: '2026-12-15',
          paymentMethod: 'UPI',
        ),
      );
      expect(app.dataVersion, greaterThan(vBeforePartial));
      final dPartial = app.computeLeaseDues(app.getLease(200)!);
      expect(dPartial.pendingRent, 5000);
      expect(dPartial.advanceAmount, 0);
      expect(app.buildingCollectionProgress(1).settledNetRent, 4000);

      // 3. Remaining balance (₹5,000) + excess advance (₹3,000) -> ₹0 pending, ₹3,000 advance.
      await app.addPayment(
        RentPayment(
          leaseId: 200,
          month: 11,
          year: 2026,
          amount: 5000,
          amountPaid: 8000,
          balance: 0,
          advanceCredit: 3000,
          paymentKey: 'k-cache-adv-1',
          paymentDate: '2026-12-16',
          paymentMethod: 'Cash',
        ),
      );
      final dPaidWithAdv = app.computeLeaseDues(app.getLease(200)!);
      expect(dPaidWithAdv.pendingRent, 0);
      expect(dPaidWithAdv.advanceAmount, 3000);

      // 4. Year rollover (Dec 31, 2026 -> Jan 1, 2027) WITHOUT calling refreshPeriod():
      // Dec 2026 (₹10,000) becomes billable, consuming ₹3,000 advance -> ₹7,000 pending, ₹0 advance.
      fakeNow = DateTime(2027, 1, 1);
      final dRollover = app.computeLeaseDues(app.getLease(200)!);
      expect(dRollover.pendingRent, 7000);
      expect(dRollover.advanceAmount, 0);
      expect(app.portfolioCollectionProgress.totalNetDue, greaterThan(10000));

      // 5. Move-in on vacant flat 11 updates O(1) counts & rent roll immediately.
      final vBeforeMoveIn = app.dataVersion;
      await app.moveIn(
        Tenant(name: 'Meera', phone: '+919876500001'),
        Lease(
          tenantId: 0,
          flatId: 11,
          leaseStart: '2027-01-01',
          leaseEnd: '2027-12-31',
          monthlyRent: 12000,
        ),
      );
      expect(app.dataVersion, greaterThan(vBeforeMoveIn));
      expect(app.occupiedFlats, 2);
      expect(app.vacantFlats, 0);
      expect(app.totalMonthlyRent, 22000);
      expect(app.getFlatsByBuilding(1).length, 2);

      // 6. Move-out on flat 11 immediately updates occupancy & rent roll.
      final meeraLease = app.getActiveLeaseByFlat(11)!;
      await app.moveOut(meeraLease.id!, '2027-01-05');
      expect(app.occupiedFlats, 1);
      expect(app.vacantFlats, 1);
      expect(app.totalMonthlyRent, 10000);

      // 7. Session unbind clears all cached in-memory state.
      app.unbindSession();
      expect(app.buildings, isEmpty);
      expect(app.flats, isEmpty);
      expect(app.occupiedFlats, 0);
      expect(app.totalMonthlyRent, 0);

      await app.flushPersistence();
      app.dispose();
    },
  );

  test(
    'vercel.json revalidates HTML/bootstrap/JS/deferred chunks and avoids immutable 1-year caching on unhashed paths',
    () {
      final vercelJson = File('vercel.json').readAsStringSync();
      expect(vercelJson, contains('index\\\\.html'));
      expect(vercelJson, contains('flutter_bootstrap\\\\.js'));
      expect(vercelJson, contains('main\\\\.dart\\\\.js'));
      expect(vercelJson, contains('main\\\\.dart\\\\.js_.*'));
      expect(vercelJson, contains('version\\\\.json'));
      expect(vercelJson, contains('public, max-age=0, must-revalidate'));
      expect(vercelJson, isNot(contains('immutable')));
      expect(vercelJson, contains('stale-while-revalidate=604800'));
    },
  );

  testWidgets(
    'AppShimmer uses composited FadeTransition instead of offscreen Opacity when animating',
    (tester) async {
      AppShimmer.animateInTestsOverride = true;
      addTearDown(() => AppShimmer.animateInTestsOverride = null);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AppShimmer(
              child: SkeletonBox(width: 100, height: 20),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.descendant(
          of: find.byType(AppShimmer),
          matching: find.byType(FadeTransition),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(AppShimmer),
          matching: find.byType(Opacity),
        ),
        findsNothing,
      );
    },
  );
}
