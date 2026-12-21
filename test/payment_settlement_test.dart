import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/models/flat_model.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/screens/collect_rent_screen.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/utils/rent_calculator.dart';
import 'package:flat_rent_manager/widgets/rent_receipt_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late AppProvider app;
  late Lease lease;
  final now = indiaNow();
  final start = DateTime(now.year, now.month - 2);
  DateTime period(int offset) => DateTime(start.year, start.month + offset);
  RentPayment row(
    double due,
    double cash, {
    int offset = 0,
    double discount = 0,
    double advance = 0,
  }) {
    final d = period(offset);
    return RentPayment(
      leaseId: lease.id!,
      month: d.month,
      year: d.year,
      monthlyRent: lease.rate(d),
      amount: due,
      amountPaid: cash,
      discount: discount,
      balance: (due - cash).clamp(0.0, double.infinity).toDouble(),
      paymentKey: newPaymentKey(),
      advanceCredit: advance,
      paymentDate: isoDay(now),
      status: cash >= due ? 'paid' : 'partial',
      settled: discount > 0 && cash >= due,
    );
  }

  CollectionPreview preview(int offset) => RentCalculator.previewCollection(
    lease: lease,
    monthlyRent: lease.monthlyRent,
    leasePayments: app.getPaymentsByLease(lease.id!),
    payMonth: period(offset).month,
    payYear: period(offset).year,
    enteredDiscount: 0,
    enteredPaid: 0,
  );
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(EnvironmentConfig.resolve(appEnv: 'demo'));
    DataStore().activateForUser('1', 'admin');
    app = AppProvider();
    await app.bindSession('1');
    lease = await app.createLease(
      Lease(
        tenantId: 1,
        flatId: 3,
        leaseStart: isoDay(start),
        leaseEnd: isoDay(period(12)),
        monthlyRent: 10000,
      ),
    );
    await app.flushPersistence();
  });
  tearDown(() {
    app.dispose();
    AppConfig.setOverrideForTesting(null);
  });
  test(
    'paise settle exactly and legacy receipts preserve signed overpayments',
    () async {
      await app.addPayment(row(10000, 9999.90));
      expect(preview(0).maxNewDiscount, 0.10);
      await app.addPayment(row(0.10, 0.10));
      expect(preview(0).settled, true);
      expect(preview(1).appliedCredit, 0);
      final old = RentPayment.fromMap({
        ...row(10000, 13000).toMap(),
        'balance': -3000,
        'payment_key': null,
        'advance_credit': null,
      });
      final receipt = ReceiptData.fromPayment(old, provider: app);
      expect(receipt.amountPaid, 13000);
      expect(receipt.advance, 3000);
      expect(old.balance, -3000);
    },
  );
  test(
    'partial rent, stale snapshot, exact settlement and duplicate rejection',
    () async {
      final first = row(10000, 4000);
      final saving = app.addPayment(first);
      await expectLater(app.addPayment(first), throwsA(isA<CrudFailure>()));
      await saving;
      expect(preview(0).remainingPayableBeforeEntry, 6000);
      await expectLater(
        app.addPayment(row(10000, 6000)),
        throwsA(isA<CrudFailure>()),
      );
      await app.addPayment(row(6000, 6000));
      expect(preview(0).settled, isTrue);
      await expectLater(app.addPayment(row(0, 1)), throwsA(isA<CrudFailure>()));
      await expectLater(app.addPayment(row(0, 0)), throwsA(isA<CrudFailure>()));
      expect(app.getPaymentsByLease(lease.id!), hasLength(2));
    },
  );
  test('advance is explicit, consumed once and survives restart', () async {
    await expectLater(
      app.addPayment(row(10000, 13000)),
      throwsA(isA<CrudFailure>()),
    );
    final saved = await app.addPayment(row(10000, 13000, advance: 3000));
    expect(saved.balance, 0);
    expect(saved.rentCash, 10000);
    expect(preview(0).alreadyPaid, 10000);
    expect(preview(1).appliedCredit, 3000);
    expect(preview(1).remainingPayableBeforeEntry, 7000);
    await app.addPayment(row(7000, 7000, offset: 1));
    expect(preview(1).settled, isTrue);
    expect(preview(2).appliedCredit, 0);
    expect(app.computeLeaseDues(lease).advanceAmount, 0);
    DataStore().activateForUser('1', 'admin');
    await app.loadAll();
    expect(
      app
          .getPaymentsByLease(lease.id!)
          .singleWhere((r) => r.id == saved.id)
          .toMap(),
      saved.toMap(),
    );
    expect(preview(2).remainingPayableBeforeEntry, 10000);
    final receipt = ReceiptData.fromReportRow(
      {
        'monthlyRent': 10000,
        'allocatedAmount': 10000,
        'cashReceived': 7000,
        'creditApplied': 3000,
      },
      month: period(1).month,
      year: period(1).year,
    );
    expect(receipt.amountPaid, 7000);
    expect(receipt.appliedCredit, 3000);
  });
  test(
    'separate advance does not settle earlier arrears or a new lease',
    () async {
      await app.addPayment(row(10000, 10000, offset: 1));
      final extra = row(0, 3000, advance: 3000, offset: 1);
      final savedExtra = await app.addPayment(extra);
      expect((await app.addPayment(extra)).id, savedExtra.id);
      await expectLater(
        app.addPayment(extra.copyWith(amountPaid: 3500, advanceCredit: 3500)),
        throwsA(isA<CrudFailure>()),
      );
      expect(preview(0).maxNewDiscount, 10000);
      expect(preview(1).alreadyPaid, 10000);
      expect(preview(2).maxNewDiscount, 7000);
      await app.moveOut(lease.id!, isoDay(now));
      lease = await app.createLease(
        Lease(
          tenantId: 2,
          flatId: 3,
          leaseStart: isoDay(now),
          leaseEnd: isoDay(period(10)),
          monthlyRent: 10000,
        ),
      );
      expect(preview(2).appliedCredit, 0);
    },
  );
  test(
    'partial with discount and discount-only settlement cannot be repeated',
    () async {
      await app.addPayment(row(8000, 4000, discount: 2000));
      expect(preview(0).maxNewDiscount, 4000);
      await expectLater(
        app.addPayment(row(0, 0, discount: 4100)),
        throwsA(isA<CrudFailure>()),
      );
      final finalDiscount = row(0, 0, discount: 4000);
      final savedDiscount = await app.addPayment(finalDiscount);
      expect((await app.addPayment(finalDiscount)).id, savedDiscount.id);
      await expectLater(
        app.addPayment(row(0, 0, discount: 4000)),
        throwsA(isA<CrudFailure>()),
      );
      await app.addPayment(row(8000, 8000, discount: 2000, offset: 1));
      expect(preview(1).settled, true);
      expect(preview(2).appliedCredit, 0);
    },
  );
  test('atomic batch uses dated amounts and credits only the excess', () async {
    await app.changeRent(lease, null, RentChange(100, period(1), 12000));
    lease = app.getLease(lease.id!)!;
    await app.addPayment(row(10000, 5000));
    final first = row(5000, 5000);
    await expectLater(
      app.addPaymentsBatch([first, row(10000, 10000, offset: 1)]),
      throwsA(isA<CrudFailure>()),
    );
    expect(preview(0).alreadyPaid, 5000);
    await app.addPaymentsBatch([
      first,
      row(12000, 15000, offset: 1, advance: 3000),
    ]);
    expect(preview(0).settled, true);
    expect(preview(1).settled, true);
    expect(preview(2).remainingPayableBeforeEntry, 9000);
  });
  Future<void> open(WidgetTester t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      ChangeNotifierProvider.value(
        value: app,
        child: MaterialApp(home: CollectRentScreen(leaseId: lease.id)),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String text) async {
    final f = find.text(text);
    await Scrollable.ensureVisible(t.element(f), alignment: 0.5);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  testWidgets(
    'another payment while confirming requires review, never an advance',
    (t) async {
      await open(t);
      await t.enterText(
        find.widgetWithText(TextFormField, 'Amount Paid (₹) *'),
        '13000',
      );
      await t.pumpAndSettle();
      await tap(t, 'Record Payment');
      await t.runAsync(() => app.addPayment(row(10000, 10000)));
      await tap(t, 'Confirm Payment');
      expect(
        find.textContaining('Review the refreshed balance'),
        findsOneWidget,
      );
      expect(find.text('Rent Already Settled'), findsOneWidget);
      expect(app.getPaymentsByLease(lease.id!).single.advance, 0);
      expect(find.text('Payment Receipt'), findsNothing);
    },
  );
  testWidgets('overpayment can be cancelled and requires confirmation', (
    t,
  ) async {
    await open(t);
    await t.enterText(
      find.widgetWithText(TextFormField, 'Amount Paid (₹) *'),
      '13000',
    );
    await t.pumpAndSettle();
    await tap(t, 'Record Payment');
    expect(find.text('Confirm Advance Payment'), findsOneWidget);
    expect(app.getPaymentsByLease(lease.id!), isEmpty);
    await tap(t, 'Cancel');
    expect(app.getPaymentsByLease(lease.id!), isEmpty);
    await tap(t, 'Record Payment');
    await tap(t, 'Confirm Payment');
    expect(app.getPaymentsByLease(lease.id!).single.advance, 3000);
    expect(find.text('Payment Receipt'), findsOneWidget);
  });
  testWidgets('settled period blocks rent and allows a separate advance', (
    t,
  ) async {
    await t.runAsync(() => app.addPayment(row(10000, 10000, offset: 1)));
    await open(t);
    final month = find
        .byWidgetPredicate(
          (w) =>
              w is DropdownButtonFormField<int> &&
              w.initialValue == start.month,
        )
        .first;
    await t.ensureVisible(month);
    await t.pumpAndSettle();
    await t.tap(month);
    await t.pumpAndSettle();
    const names = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    await t.tap(find.text(names[period(1).month - 1]).last);
    await t.pumpAndSettle();
    if (start.year != period(1).year) {
      await t.tap(find.text(start.year.toString()).first);
      await t.pumpAndSettle();
      await t.tap(find.text(period(1).year.toString()).last);
      await t.pumpAndSettle();
    }
    expect(find.text('Rent Already Settled'), findsOneWidget);
    expect(
      find.widgetWithText(TextFormField, 'Amount Paid (₹) *'),
      findsNothing,
    );
    await tap(t, 'Record Advance Payment');
    await t.enterText(
      find.widgetWithText(TextFormField, 'Advance Amount (₹) *'),
      '3000',
    );
    await t.pumpAndSettle();
    await tap(t, 'Save Advance');
    await tap(t, 'Confirm Payment');
    expect(
      app.getPaymentsByLease(lease.id!).where((r) => r.advanceOnly).length,
      1,
    );
    expect(preview(2).remainingPayableBeforeEntry, 7000);
  });

  test('moved-out lease allows settling historical unpaid rent but blocks rent changes, post-moveout periods, and extra advances', () async {
    // Move out in period(1); period(0) and period(1) are unpaid.
    final moveOut = period(1);
    await app.moveOut(lease.id!, isoDay(DateTime(moveOut.year, moveOut.month, 15)));
    lease = app.getLease(lease.id!)!;

    // Rent change after move-out is blocked.
    await expectLater(
      app.changeRent(lease, null, RentChange(200, period(2), 12000)),
      throwsStateError,
    );

    // Post-move-out period (period(2)) is blocked.
    await expectLater(
      app.addPayment(row(10000, 10000, offset: 2)),
      throwsA(isA<CrudFailure>()),
    );

    // Overpayment / extra advance after move-out is blocked.
    await expectLater(
      app.addPayment(row(10000, 12000, offset: 0, advance: 2000)),
      throwsA(isA<CrudFailure>()),
    );

    // Settling historical unpaid rent (period(0) with discount + period(1) full) succeeds.
    await app.addPaymentsBatch([
      row(9000, 9000, offset: 0, discount: 1000),
      row(10000, 10000, offset: 1),
    ]);
    expect(preview(0).settled, isTrue);
    expect(preview(1).settled, isTrue);

    // Advance-only payment on settled month after move-out is blocked.
    await expectLater(
      app.addPayment(row(0, 1000, offset: 1, advance: 1000)),
      throwsA(isA<CrudFailure>()),
    );
  });

  test('retry recovery compares complete financial payload and works after application restart', () async {
    final original = row(9000, 6000, discount: 1000);
    final saved = await app.addPayment(original);
    await app.flushPersistence();
    expect(app.getPaymentsByLease(lease.id!), hasLength(1));

    // Retrying with the exact same paymentKey and payload recovers the existing row without duplicating.
    final recovered = await app.addPayment(original);
    expect(recovered.id, saved.id);
    expect(app.getPaymentsByLease(lease.id!), hasLength(1));

    // Simulate full application restart with a brand-new AppProvider instance.
    DataStore().activateForUser('1', 'admin');
    final restarted = AppProvider();
    addTearDown(restarted.dispose);
    await restarted.bindSession('1');

    // Exact-payload retry after restart recovers the committed payment without duplicating.
    final recoveredAfterRestart = await restarted.addPayment(original);
    expect(recoveredAfterRestart.id, saved.id);
    expect(restarted.getPaymentsByLease(lease.id!), hasLength(1));

    // Reusing the same paymentKey with ANY altered financial field is rejected after restart.
    for (final mutated in [
      original.copyWith(amountPaid: 4000, balance: 5000),
      original.copyWith(amount: 8000, balance: 2000),
      original.copyWith(discount: 500),
      original.copyWith(advanceCredit: 500),
      original.copyWith(monthlyRent: 12000),
      original.copyWith(month: period(1).month, year: period(1).year),
      original.copyWith(paymentDate: '2026-01-01'),
      original.copyWith(paymentMethod: 'UPI'),
    ]) {
      await expectLater(
        restarted.addPayment(mutated),
        throwsA(isA<CrudFailure>()),
      );
    }
    expect(restarted.getPaymentsByLease(lease.id!), hasLength(1));
  });

  test('move-in advanceMonths is included once and securityDeposit remains separate', () async {
    final advLease = await app.createLease(
      Lease(
        tenantId: 2,
        flatId: 5,
        leaseStart: isoDay(start),
        leaseEnd: isoDay(period(12)),
        monthlyRent: 10000,
        advanceMonths: 2,
        securityDeposit: 50000,
      ),
    );
    // Month 0: 20,000 opening advance covers 10,000 -> 10,000 carries to Month 1.
    final m0 = RentCalculator.previewCollection(
      lease: advLease,
      monthlyRent: 10000,
      leasePayments: const [],
      payMonth: period(0).month,
      payYear: period(0).year,
      enteredDiscount: 0,
      enteredPaid: 0,
    );
    expect(m0.advanceCreditAvailable, 20000);
    expect(m0.appliedCredit, 10000);
    expect(m0.settled, isTrue);

    // Month 1: 10,000 carry covers 10,000 -> 0 carries to Month 2.
    final m1 = RentCalculator.previewCollection(
      lease: advLease,
      monthlyRent: 10000,
      leasePayments: const [],
      payMonth: period(1).month,
      payYear: period(1).year,
      enteredDiscount: 0,
      enteredPaid: 0,
    );
    expect(m1.advanceCreditAvailable, 10000);
    expect(m1.settled, isTrue);

    // Month 2: 0 carry -> full 10,000 due; 50,000 security deposit is NOT applied.
    final m2 = RentCalculator.previewCollection(
      lease: advLease,
      monthlyRent: 10000,
      leasePayments: const [],
      payMonth: period(2).month,
      payYear: period(2).year,
      enteredDiscount: 0,
      enteredPaid: 0,
    );
    expect(m2.advanceCreditAvailable, 0);
    expect(m2.remainingPayableBeforeEntry, 10000);
  });

  group('Advance rent recognition & move-in advanceMonths (controlled billing dates)', () {
    Lease novLease({
      int advanceMonths = 0,
      double securityDeposit = 50000,
      List<RentChange> changes = const [],
      String? moveOutDate,
    }) => Lease(
      id: 700,
      tenantId: 1,
      flatId: 1,
      leaseStart: '2026-11-01',
      leaseEnd: '2027-10-31',
      monthlyRent: 10000,
      advanceMonths: advanceMonths,
      securityDeposit: securityDeposit,
      changes: changes,
      moveOutDate: moveOutDate,
    );

    RentPayment pmt(
      int year,
      int month,
      double paid, {
      double discount = 0,
      double advance = 0,
      double amount = 10000,
      double monthlyRent = 10000,
    }) => RentPayment(
      leaseId: 700,
      year: year,
      month: month,
      amount: amount,
      amountPaid: paid,
      discount: discount,
      advanceCredit: advance,
      balance: (amount - paid + advance).clamp(0.0, double.infinity).toDouble(),
      paymentDate: '$year-${month.toString().padLeft(2, '0')}-05',
      status: (amount - paid + advance) <= 0.005 ? 'paid' : 'partial',
      settled: discount > 0 && (amount - paid + advance) <= 0.005,
      monthlyRent: monthlyRent,
    );

    test('Dec prepaid rent (partial, full, + unallocated advance) transitions cleanly into Jan', () {
      final l = novLease(advanceMonths: 0);
      final dec = DateTime(2026, 12, 15);
      final jan = DateTime(2027, 1, 1);

      // 1. Nov unpaid during Dec -> pending 10,000, advance 0.
      var d = RentCalculator.computeLeaseDues(lease: l, monthlyRent: 10000, payments: const [], asOf: dec);
      expect(d.pendingRent, 10000);
      expect(d.advanceAmount, 0);

      // 2. Nov fully paid -> pending 0, advance 0.
      final novPaid = pmt(2026, 11, 10000);
      d = RentCalculator.computeLeaseDues(lease: l, monthlyRent: 10000, payments: [novPaid], asOf: dec);
      expect(d.pendingRent, 0);
      expect(d.advanceAmount, 0);

      // 3. Dec prepaid ₹4,000 during Dec -> pending 0, advance 4,000 (prepaidRent 4,000).
      final decPart1 = pmt(2026, 12, 4000, amount: 10000);
      d = RentCalculator.computeLeaseDues(lease: l, monthlyRent: 10000, payments: [novPaid, decPart1], asOf: dec);
      expect(d.pendingRent, 0);
      expect(d.advanceAmount, 4000);
      expect(d.prepaidRent, 4000);
      expect(d.unallocatedCredit, 0);

      // 4. Dec prepaid fully (+₹6,000 = ₹10,000) during Dec -> pending 0, advance 10,000.
      final decPart2 = pmt(2026, 12, 6000, amount: 6000);
      d = RentCalculator.computeLeaseDues(lease: l, monthlyRent: 10000, payments: [novPaid, decPart1, decPart2], asOf: dec);
      expect(d.pendingRent, 0);
      expect(d.advanceAmount, 10000);
      expect(d.prepaidRent, 10000);
      expect(d.unallocatedCredit, 0);

      // 5. Additional unallocated advance ₹3,000 -> pending 0, total advance 13,000.
      final decExtra = pmt(2026, 12, 3000, amount: 0, advance: 3000);
      final allPayments = [novPaid, decPart1, decPart2, decExtra];
      d = RentCalculator.computeLeaseDues(lease: l, monthlyRent: 10000, payments: allPayments, asOf: dec);
      expect(d.pendingRent, 0);
      expect(d.advanceAmount, 13000);
      expect(d.prepaidRent, 10000);
      expect(d.unallocatedCredit, 3000);

      // 6. When Jan 2027 begins -> Dec settles automatically, pending 0, remaining advance 3,000.
      d = RentCalculator.computeLeaseDues(lease: l, monthlyRent: 10000, payments: allPayments, asOf: jan);
      expect(d.pendingRent, 0);
      expect(d.advanceAmount, 3000);
      expect(d.prepaidRent, 0);
      expect(d.unallocatedCredit, 3000);
    });

    test('move-in advanceMonths 0, 1, 2, 3 across Nov -> Dec -> Jan -> Feb with rent change & deposit separation', () {
      final nov = DateTime(2026, 11, 15);
      final dec = DateTime(2026, 12, 1);
      final jan = DateTime(2027, 1, 1);
      final feb = DateTime(2027, 2, 1);

      // 0 advance months (securityDeposit 50,000 excluded).
      final l0 = novLease(advanceMonths: 0);
      expect(RentCalculator.computeLeaseDues(lease: l0, monthlyRent: 10000, payments: const [], asOf: nov).advanceAmount, 0);
      var d0 = RentCalculator.computeLeaseDues(lease: l0, monthlyRent: 10000, payments: const [], asOf: dec);
      expect(d0.pendingRent, 10000);
      expect(d0.advanceAmount, 0);

      // 1 advance month: Nov covered -> Dec starts at pending 0, advance 0; Jan starts at pending 10,000.
      final l1 = novLease(advanceMonths: 1);
      expect(RentCalculator.computeLeaseDues(lease: l1, monthlyRent: 10000, payments: const [], asOf: nov).advanceAmount, 10000);
      var d1 = RentCalculator.computeLeaseDues(lease: l1, monthlyRent: 10000, payments: const [], asOf: dec);
      expect(d1.pendingRent, 0);
      expect(d1.advanceAmount, 0);
      d1 = RentCalculator.computeLeaseDues(lease: l1, monthlyRent: 10000, payments: const [], asOf: jan);
      expect(d1.pendingRent, 10000);
      expect(d1.advanceAmount, 0);

      // 2 advance months: Nov consumes 10k -> Dec has 10k advance; Dec consumes 10k -> Jan has 0 advance.
      final l2 = novLease(advanceMonths: 2);
      expect(RentCalculator.computeLeaseDues(lease: l2, monthlyRent: 10000, payments: const [], asOf: nov).advanceAmount, 20000);
      var d2 = RentCalculator.computeLeaseDues(lease: l2, monthlyRent: 10000, payments: const [], asOf: dec);
      expect(d2.pendingRent, 0);
      expect(d2.advanceAmount, 10000);
      d2 = RentCalculator.computeLeaseDues(lease: l2, monthlyRent: 10000, payments: const [], asOf: jan);
      expect(d2.pendingRent, 0);
      expect(d2.advanceAmount, 0);
      d2 = RentCalculator.computeLeaseDues(lease: l2, monthlyRent: 10000, payments: const [], asOf: feb);
      expect(d2.pendingRent, 10000);
      expect(d2.advanceAmount, 0);

      // 3 advance months + scheduled rent increase to 12,000 in Jan 2027:
      // Opening move-in advance stays ₹30,000 (never retroactively increased to ₹36,000).
      final l3 = novLease(
        advanceMonths: 3,
        changes: [RentChange(1, DateTime(2027, 1, 1), 12000)],
      );
      expect(RentCalculator.computeLeaseDues(lease: l3, monthlyRent: 10000, payments: const [], asOf: dec).advanceAmount, 20000);
      expect(RentCalculator.computeLeaseDues(lease: l3, monthlyRent: 10000, payments: const [], asOf: jan).advanceAmount, 10000);
      final d3Feb = RentCalculator.computeLeaseDues(lease: l3, monthlyRent: 10000, payments: const [], asOf: feb);
      expect(d3Feb.pendingRent, 2000); // Jan 12,000 - remaining 10,000 move-in advance
      expect(d3Feb.advanceAmount, 0);
    });

    test('multiple future prepayments, arrears alongside future prepayment, discounts, and rent decrease', () {
      final l = novLease(
        advanceMonths: 0,
        changes: [RentChange(1, DateTime(2027, 2, 1), 8000)],
      );
      final dec = DateTime(2026, 12, 15);
      final jan = DateTime(2027, 1, 1);

      // Nov unpaid (10,000 arrear) + Dec prepaid (9,000 cash + 1,000 discount) + Jan prepaid (10,000) + Feb prepaid (8,000).
      // Future prepayments must NOT silently settle earlier Nov arrear, and ₹1,000 discount must NOT inflate advance.
      final payments = [
        pmt(2026, 12, 9000, discount: 1000, amount: 9000),
        pmt(2027, 1, 10000, amount: 10000),
        pmt(2027, 2, 8000, amount: 8000, monthlyRent: 8000),
      ];
      final dDec = RentCalculator.computeLeaseDues(lease: l, monthlyRent: 10000, payments: payments, asOf: dec);
      expect(dDec.pendingRent, 10000); // Nov arrear preserved
      expect(dDec.advanceAmount, 27000); // 9k + 10k + 8k cash only (discount excluded)
      expect(dDec.prepaidRent, 27000);
      expect(dDec.unallocatedCredit, 0);

      // When Jan begins: Dec settles automatically (9k cash + 1k discount = 10k), Nov still pending 10k, Jan+Feb = 18k advance.
      final dJan = RentCalculator.computeLeaseDues(lease: l, monthlyRent: 10000, payments: payments, asOf: jan);
      expect(dJan.pendingRent, 10000);
      expect(dJan.advanceAmount, 18000);
    });
  });
}
