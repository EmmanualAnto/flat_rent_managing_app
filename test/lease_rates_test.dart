import 'package:flat_rent_manager/services/report_export_service.dart';
import 'package:flat_rent_manager/screens/move_in_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/models/flat_model.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/utils/rent_calculator.dart';
import 'package:flat_rent_manager/services/whatsapp_helper.dart';
import 'package:flat_rent_manager/widgets/lease_rates.dart';

void main() {
  final base = Lease(
    id: 1,
    flatId: 1,
    tenantId: 1,
    leaseStart: '2026-11-15',
    leaseEnd: '2029-10-31',
    monthlyRent: 15000,
  );
  final jan = RentChange(1, DateTime(2027), 17000);
  final aug = RentChange(2, DateTime(2027, 8), 13000);
  final lease = base.copyWith(changes: [aug, jan]);
  final today = DateTime(2026, 12);
  RentPayment pay(
    int month,
    double cash, {
    double discount = 0,
    bool settled = false,
  }) => RentPayment(
    leaseId: 1,
    year: month < 11 ? 2027 : 2026,
    month: month,
    amountPaid: cash,
    discount: discount,
    settled: settled,
    paymentDate: '2026-12-01',
  );
  test(
    'period rates reconcile across year boundary, discounts, advances and reminders',
    () {
      final preview = RentCalculator.previewTotalOutstanding(
        lease: lease,
        monthlyRent: 1,
        leasePayments: [],
        enteredDiscount: 1000,
        enteredPaid: 48000,
        asOf: DateTime(2027, 2),
      );
      expect(preview.totalOutstanding, 47000);
      expect(preview.allocations.map((a) => a.originalRent), [
        15000,
        15000,
        17000,
      ]);
      expect(preview.genuineAdvance, 2000);
      expect(
        WhatsAppHelper.buildRentReminder(
          tenantName: 'Test',
          lease: lease,
          monthlyRent: 1,
          leasePayments: [],
          asOf: DateTime(2027, 1, 28),
        ).payableAmount,
        47000,
      );
      final selected = RentCalculator.previewCollection(
        lease: lease,
        monthlyRent: 1,
        leasePayments: [pay(12, 16000)],
        payMonth: 1,
        payYear: 2027,
        enteredDiscount: 500,
        enteredPaid: 0,
      );
      expect(selected.remainingPayableBeforeEntry, 15500);
      final progress = RentCalculator.computeCollectionProgress(
        activeLeases: [lease],
        rentForLease: (l) => 0,
        paymentsForLease: (_) => [pay(8, 13000)],
        asOf: DateTime(2027, 2),
      );
      expect(progress.pendingRent, 47000);
      expect(progress.totalNetDue, 47000);
    },
  );
  test('edit and cancel preserve independent boundaries and ended leases', () {
    final edited = RentCalculator.revise(
      lease,
      [],
      jan,
      RentChange(3, DateTime(2027, 2), 18000),
      today,
    );
    expect(edited.rate(jan.date), 15000);
    expect(edited.rate(DateTime(2027, 3)), 18000);
    expect(edited.rate(aug.date), 13000);
    expect(
      RentCalculator.revise(lease, [], jan, null, today).rate(aug.date),
      13000,
    );
    expect(lease.copyWith(moveOutDate: '2027-02-01').rate(aug.date), 17000);
    expect(
      () => RentCalculator.revise(lease, [], null, jan, today),
      throwsStateError,
    );
    expect(
      () => RentCalculator.revise(lease, [pay(1, 10)], jan, null, today),
      throwsStateError,
    );
    expect(
      () => RentCalculator.revise(lease, [], jan, null, jan.date),
      throwsStateError,
    );
  });
  test(
    'protect only affected months, including carried credit and settlement',
    () {
      final dec = RentChange(3, today, 16000);
      for (final p in [
        pay(12, 15000),
        pay(12, 1),
        pay(12, 0, discount: 1),
        pay(12, 0, settled: true),
        pay(11, 16000),
      ]) {
        expect(
          () => RentCalculator.revise(lease, [p], null, dec, DateTime(2027, 3)),
          throwsStateError,
        );
      }
      final changed = RentCalculator.revise(
        lease,
        [pay(1, 17000)],
        null,
        dec,
        DateTime(2027, 3),
      );
      expect(changed.rate(today), 16000);
      expect(changed.rate(jan.date), 17000);
    },
  );
  test(
    'IST boundary, missed changes and acknowledgment survive serialization',
    () {
      expect(jan.due(indiaNow(DateTime.utc(2026, 12, 31, 18, 29))), false);
      expect(jan.due(indiaNow(DateTime.utc(2026, 12, 31, 18, 30))), true);
      expect(
        Lease.fromMap(
          lease.toMap(),
        ).changes.where((c) => c.due(DateTime(2028))),
        hasLength(2),
      );
      expect(
        RentChange.fromMap({
          ...jan.toMap(),
          'acknowledged': true,
        }).due(DateTime(2028)),
        false,
      );
    },
  );
  test(
    'monthly export reconciles discounted lease rate and applied credit',
    () {
      final period = DateTime(2027, 1);
      final rate = lease.rate(period);
      final preview = RentCalculator.previewCollection(
        lease: lease,
        monthlyRent: rate,
        leasePayments: [pay(12, 16000), pay(1, 3000, discount: 500)],
        payMonth: 1,
        payYear: 2027,
        enteredDiscount: 0,
        enteredPaid: 0,
      );
      final amounts = ReportExportPayload.rowAmounts({
        'status': 'partial',
        'tenantName': 'Test',
        'monthlyRent': rate,
        'discount': preview.previousDiscount,
        'allocatedAmount':
            preview.netRentForPeriod - preview.remainingPayableBeforeEntry,
        'outstanding': preview.remainingPayableBeforeEntry,
      });
      expect(amounts.netRent, 16500);
      expect(amounts.settledRent, 4000);
      expect(amounts.outstanding, 12500);
    },
  );

  group('demo', () {
    late AppProvider p;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      AppConfig.setOverrideForTesting(
        EnvironmentConfig.resolve(appEnv: 'demo'),
      );
      DataStore().activateForUser('1', 'admin');
      p = AppProvider();
      await p.bindSession('1');
    });
    tearDown(() {
      p.dispose();
      AppConfig.setOverrideForTesting(null);
    });
    test(
      'acknowledgements deduplicate missed changes across reloads',
      () async {
        final store = DataStore();
        final lease = p.leases.first;
        final prior = DateTime(indiaNow().year - 1);
        final missed = [
          RentChange(801, prior, 14000),
          RentChange(802, DateTime(prior.year, 2), 13000),
        ];
        await store.saveAllFromApi(p.buildings, p.flats, p.tenants, [
          lease.copyWith(leaseStart: isoDay(prior), changes: missed),
        ], p.payments);
        await p.loadAll();
        expect(
          p.leases.single.changes.where((c) => c.due(indiaNow())),
          hasLength(2),
        );
        await p.acknowledge([801, 802]);
        store.activateForUser('1', 'admin');
        await p.loadAll();
        expect(
          p.leases.single.changes.where((c) => c.due(indiaNow())),
          isEmpty,
        );
        expect(p.leases.single.currentRent, 13000);
      },
    );
    test(
      'a pending write blocks a second save and a stale balance is rejected',
      () async {
        final row = RentPayment(
          leaseId: 1,
          month: 3,
          year: 2026,
          amount: 18500,
          monthlyRent: 18500,
          amountPaid: 2000,
          balance: 16500,
          paymentDate: '2026-03-12',
          status: 'partial',
        );
        final save = p.addPayment(row);
        await expectLater(p.addPayment(row), throwsA(isA<CrudFailure>()));
        await save;
        await expectLater(p.addPayment(row), throwsA(isA<CrudFailure>()));
        expect(
          p.getPaymentsByLease(1).where((r) => r.month == 3),
          hasLength(1),
        );
      },
    );
    testWidgets(
      'move-in starts with an empty agreed rent even on a legacy flat',
      (tester) async {
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: p,
            child: const MaterialApp(
              home: MoveInScreen(buildingId: 1, flatId: 3),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final field = find.widgetWithText(TextFormField, 'Monthly Rent (₹) *');
        expect(tester.widget<TextFormField>(field).controller!.text, isEmpty);
        expect(find.textContaining('Listed rent'), findsNothing);
      },
    );
    test(
      'vacancy, independent agreements, stale payments, snapshots and reload',
      () async {
        final f = await p.addFlat(Flat(buildingId: 1, flatNumber: 'T'));
        expect(p.occupiedRent(f), 0);
        await expectLater(
          p.createLease(base.copyWith(flatId: f.id, monthlyRent: 0)),
          throwsA(isA<CrudFailure>()),
        );
        final first = await p.createLease(base.copyWith(flatId: f.id));
        final future = RentChange(123, DateTime(2090), 20000);
        await p.changeRent(first, null, future);
        final stale = pay(1, 500).copyWith(
          year: 2090,
          leaseId: first.id,
          monthlyRent: 15000,
          amount: 15000,
          balance: 14500,
        );
        await expectLater(p.addPayment(stale), throwsA(isA<CrudFailure>()));
        final saved = await p.addPayment(stale.copyWith(year: 2027));
        await p.moveOut(first.id!, '2027-02-01');
        expect(p.occupiedRent(f), 0);
        final second = await p.createLease(
          base.copyWith(
            tenantId: 2,
            flatId: f.id,
            leaseStart: '2027-03-01',
            monthlyRent: 12000,
          ),
        );
        await p.flushPersistence();
        DataStore().activateForUser('1', 'admin');
        final reloaded = AppProvider();
        addTearDown(reloaded.dispose);
        await reloaded.bindSession('1');
        expect(reloaded.getLease(first.id!)!.changes.single.amount, 20000);
        expect(reloaded.getLease(second.id!)!.rate(future.date), 12000);
        expect(
          reloaded.getPaymentsByLease(first.id!).single.toMap(),
          saved.toMap(),
        );
      },
    );
    testWidgets('schedule on mobile and reload history', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final l = p.leases.first;
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: p,
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: Builder(
                  builder: (context) =>
                      LeaseRates(context.watch<AppProvider>().getLease(l.id!)!),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Change Rent'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '19000');
      await tester.pump();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(p.getLease(l.id!)!.changes.single.amount, 19000);
      await tester.tap(find.text('Rent Change History'));
      await tester.pumpAndSettle();
      expect(find.text('Scheduled'), findsOneWidget);
    });
  });
}
