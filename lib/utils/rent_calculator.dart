import '../models/flat_model.dart';

class RentCollectionProgress {
  final double totalNetDue;
  final double settledNetRent;
  final double pendingRent;
  final double percentage;

  const RentCollectionProgress({
    required this.totalNetDue,
    required this.settledNetRent,
    required this.pendingRent,
    required this.percentage,
  });

  bool get hasDue => totalNetDue > 0.005;
}

class PeriodAllocation {
  final int month;
  final int year;
  final double originalRent;
  final double previousPaid;
  final double previousDiscount;
  final double advanceCreditApplied;
  final double newDiscount;
  final double netPayable;
  final double allocatedPaid;
  final double remainingAfter;

  const PeriodAllocation({
    required this.month,
    required this.year,
    required this.originalRent,
    required this.previousPaid,
    required this.previousDiscount,
    required this.advanceCreditApplied,
    required this.newDiscount,
    required this.netPayable,
    required this.allocatedPaid,
    required this.remainingAfter,
  });
}

class MultiPeriodCollectionPreview {
  final double monthlyRent;
  final double previousOutstanding;
  final double currentPeriodPayable;
  final double totalOutstanding;
  final double existingDiscounts;
  final double existingAdvanceCredit;
  final double newDiscount;
  final double netPayable;
  final double amountPaid;
  final double remainingOutstanding;
  final double genuineAdvance;
  final int unpaidPeriodCount;
  final List<PeriodAllocation> unpaidPeriods;
  final List<PeriodAllocation> allocations;

  const MultiPeriodCollectionPreview({
    required this.monthlyRent,
    required this.previousOutstanding,
    required this.currentPeriodPayable,
    required this.totalOutstanding,
    required this.existingDiscounts,
    required this.existingAdvanceCredit,
    required this.newDiscount,
    required this.netPayable,
    required this.amountPaid,
    required this.remainingOutstanding,
    required this.genuineAdvance,
    required this.unpaidPeriodCount,
    required this.unpaidPeriods,
    required this.allocations,
  });
}

class CollectionPreview {
  final double originalRent;
  final double alreadyPaid;
  final double previousDiscount;
  final double advanceCreditAvailable;
  final double cashReceived;
  double get appliedCredit => advanceCreditAvailable
      .clamp(
        0.0,
        (originalRent - previousDiscount - alreadyPaid).clamp(
          0.0,
          double.infinity,
        ),
      )
      ._rupees;
  double get outgoingCredit =>
      (cashReceived +
              advanceCreditAvailable -
              (originalRent - previousDiscount))
          .clamp(0.0, double.infinity)
          ._rupees;
  bool get settled => maxNewDiscount < 0.005;
  final double maxNewDiscount;
  final double discountApplied;
  final double netRentForPeriod;
  final double remainingPayableBeforeEntry;
  final double amountPaid;
  final double remainingBalance;
  final double advancePayment;

  const CollectionPreview({
    required this.originalRent,
    required this.alreadyPaid,
    required this.previousDiscount,
    required this.advanceCreditAvailable,
    required this.cashReceived,
    required this.maxNewDiscount,
    required this.discountApplied,
    required this.netRentForPeriod,
    required this.remainingPayableBeforeEntry,
    required this.amountPaid,
    required this.remainingBalance,
    required this.advancePayment,
  });
}

/// Shared rent, discount, balance, and advance calculation rules used by
/// AppProvider, CollectRentScreen, and ReportsScreen.
class RentCalculator {
  static Lease revise(
    Lease lease,
    List<RentPayment> payments,
    RentChange? old,
    RentChange? next,
    DateTime now,
  ) {
    final current = rentalMonth(now);
    if (lease.moveOutDate != null) throw StateError('This lease has ended.');
    final changes = [...lease.changes];
    if (old != null && (!old.date.isAfter(current) || !changes.remove(old))) {
      throw StateError('Only scheduled changes can be edited.');
    }
    if (next != null) {
      if (!validRent(next.amount)) {
        throw StateError(
          'Enter a positive rent with up to two decimal places.',
        );
      }
      if (next.date != rentalMonth(next.date) ||
          next.date.isBefore(lease.startMonth)) {
        throw StateError('Choose a month within the lease.');
      }
      if (changes.any((c) => c.date == next.date)) {
        throw StateError('There is already a change for this month.');
      }
      changes.add(
        RentChange(
          next.id,
          next.date,
          next.amount,
          acknowledged: !next.date.isAfter(current),
        ),
      );
    }
    final revised = lease.copyWith(changes: changes);
    final dates = {
      if (old != null) old.date,
      if (next != null) next.date,
      ...changes.map((c) => c.date),
    };
    if (!dates.any((d) => lease.rate(d) != revised.rate(d))) {
      throw StateError('Choose a different rent or month.');
    }
    for (final p in payments) {
      final d = DateTime(p.year, p.month);
      if (lease.rate(d) != revised.rate(d) &&
          (p.amountPaid > 0 ||
              p.discount > 0 ||
              p.settled ||
              p.status != 'not_paid')) {
        throw StateError(
          '${p.month}/${p.year} has a payment, discount or settlement.',
        );
      }
    }
    for (final d in dates) {
      if (lease.rate(d) != revised.rate(d) &&
          advanceCreditEnteringPeriod(
                lease: lease,
                monthlyRent: lease.monthlyRent,
                payments: payments,
                targetMonth: d.month,
                targetYear: d.year,
              ) >
              0.005) {
        throw StateError('${d.month}/${d.year} has applied advance credit.');
      }
    }
    return revised;
  }

  static ({int year, int month}) parseYearMonth(
    String isoDate,
    DateTime fallback,
  ) {
    final parts = isoDate.split('T').first.split('-');
    final year = parts.isNotEmpty
        ? int.tryParse(parts[0]) ?? fallback.year
        : fallback.year;
    final month = parts.length >= 2
        ? int.tryParse(parts[1]) ?? fallback.month
        : fallback.month;
    return (year: year, month: month);
  }

  /// Total discount granted for `(month, year)`, clamped to `[0, originalRent]`.
  static double monthDiscount(
    Iterable<RentPayment> payments,
    int month,
    int year,
    double originalRent,
  ) {
    final total = payments
        .where((p) => p.month == month && p.year == year)
        .fold<double>(0, (s, p) => s + (p.discount > 0 ? p.discount : 0));
    return total.clamp(0.0, originalRent < 0 ? 0.0 : originalRent)._rupees;
  }

  /// Total cash received for `(month, year)`.
  static double monthPaid(Iterable<RentPayment> payments, int month, int year) {
    return payments
        .where((p) => p.month == month && p.year == year)
        .fold<double>(0, (s, p) => s + (p.amountPaid > 0 ? p.amountPaid : 0));
  }

  /// Opening advance rent recorded during tenant move-in (`advanceMonths * monthlyRent`).
  /// Security deposits remain separate and are never included here.
  static double openingAdvanceCredit(Lease lease) =>
      lease.advanceMonths > 0 ? _money(lease.advanceMonths * lease.monthlyRent) : 0.0;

  /// Genuine advance credit available going into `(targetYear, targetMonth)` from
  /// move-in advance rent and payments made before that period.
  static double advanceCreditEnteringPeriod({
    required Lease lease,
    required double monthlyRent,
    required List<RentPayment> payments,
    required int targetMonth,
    required int targetYear,
  }) {
    final start = parseYearMonth(
      lease.leaseStart,
      DateTime(targetYear, targetMonth),
    );
    final monthsBeforeTarget =
        ((targetYear - start.year) * 12) + (targetMonth - start.month);

    var carry = openingAdvanceCredit(lease) +
        payments
            .where((p) => DateTime(p.year, p.month).isBefore(lease.startMonth))
            .fold<double>(0, (s, p) => s + p.amountPaid);
    for (int i = 0; i < monthsBeforeTarget; i++) {
      final d = DateTime(start.year, start.month + i);
      final rate = lease.rate(d);
      carry =
          (carry +
                  monthPaid(payments, d.month, d.year) +
                  monthDiscount(payments, d.month, d.year, rate) -
                  rate)
              .clamp(0.0, double.infinity)
              ._rupees;
    }
    return carry;
  }

  /// Computes the live breakdown for collecting rent for `(payMonth, payYear)`.
  static CollectionPreview previewCollection({
    required Lease lease,
    required double monthlyRent,
    required List<RentPayment> leasePayments,
    required int payMonth,
    required int payYear,
    required double enteredDiscount,
    required double enteredPaid,
  }) {
    final period = DateTime(payYear, payMonth);
    final end = DateTime.tryParse(lease.moveOutDate ?? '');
    final safeRent =
        period.isBefore(lease.startMonth) ||
            (end != null && period.isAfter(rentalMonth(end)))
        ? 0.0
        : lease.rate(period);
    final cashReceived = monthPaid(leasePayments, payMonth, payYear);
    final previousDiscount = monthDiscount(
      leasePayments,
      payMonth,
      payYear,
      safeRent,
    );
    final advanceCredit = advanceCreditEnteringPeriod(
      lease: lease,
      monthlyRent: safeRent,
      payments: leasePayments,
      targetMonth: payMonth,
      targetYear: payYear,
    );

    // Existing rent cash has priority. Excess cash travels forward once,
    // even when a subsequent month was prepaid before the advance arrived.
    final alreadyPaid = leasePayments
        .where((p) => p.month == payMonth && p.year == payYear)
        .fold<double>(0, (s, p) => s + p.rentCash)
        .clamp(0.0, safeRent - previousDiscount)
        ._rupees;
    final maxNewDiscount =
        (safeRent - previousDiscount - alreadyPaid - advanceCredit)
            .clamp(0.0, safeRent)
            ._rupees;
    final clampedDiscount = enteredDiscount.clamp(0.0, maxNewDiscount)._rupees;
    final netRentForPeriod = (safeRent - previousDiscount - clampedDiscount)
        .clamp(0.0, safeRent)
        ._rupees;
    final remainingPayableBeforeEntry =
        (netRentForPeriod - alreadyPaid - advanceCredit)
            .clamp(0.0, double.infinity)
            ._rupees;

    final safePaid = enteredPaid < 0 ? 0.0 : enteredPaid;
    final remainingBalance = (remainingPayableBeforeEntry - safePaid)
        .clamp(0.0, double.infinity)
        ._rupees;
    final advancePayment = (safePaid - remainingPayableBeforeEntry)
        .clamp(0.0, double.infinity)
        ._rupees;

    return CollectionPreview(
      originalRent: safeRent,
      alreadyPaid: alreadyPaid,
      cashReceived: cashReceived,
      previousDiscount: previousDiscount,
      advanceCreditAvailable: advanceCredit,
      maxNewDiscount: maxNewDiscount,
      discountApplied: clampedDiscount,
      netRentForPeriod: netRentForPeriod,
      remainingPayableBeforeEntry: remainingPayableBeforeEntry,
      amountPaid: safePaid,
      remainingBalance: remainingBalance,
      advancePayment: advancePayment,
    );
  }

  /// Computes lease-level pending rent (across completed billable months) and
  /// total available advance rent, distinguishing:
  /// - [pendingRent]: unpaid billable rent across completed months.
  /// - [prepaidRent]: cash allocated to specific not-yet-billable periods.
  /// - [unallocatedCredit]: unused move-in prepaid rent + unallocated advance credit.
  /// - [advanceAmount]: total available advance (`prepaidRent + unallocatedCredit`),
  ///   excluding discounts and security deposits, without double counting.
  static ({
    double pendingRent,
    double advanceAmount,
    double prepaidRent,
    double unallocatedCredit,
  }) computeLeaseDues({
    required Lease lease,
    required double monthlyRent,
    required List<RentPayment> payments,
    DateTime? asOf,
  }) {
    final cutoff = asOf ?? indiaNow();
    final end = DateTime.tryParse(lease.moveOutDate ?? '');
    final effectiveNow = end != null && end.isBefore(cutoff)
        ? DateTime(end.year, end.month + 1)
        : cutoff;
    final preview = previewTotalOutstanding(
      lease: lease,
      monthlyRent: monthlyRent,
      leasePayments: payments,
      enteredDiscount: 0,
      enteredPaid: 0,
      asOf: cutoff,
    );
    final billableCutoff = DateTime(effectiveNow.year, effectiveNow.month);
    final futureBoundary = billableCutoff.isAfter(lease.startMonth)
        ? billableCutoff
        : lease.startMonth;

    // Payments on periods >= futureBoundary are not yet billable and were not
    // included in preview.existingAdvanceCredit (which covers < futureBoundary).
    // Only actual cash paid is counted; discounts never inflate advance rent.
    double prepaidRent = 0;
    double futureUnallocated = 0;
    for (final p in payments) {
      if (p.amountPaid <= 0) continue;
      final period = DateTime(p.year, p.month);
      if (period.isBefore(futureBoundary)) continue;
      if (end != null && period.isAfter(rentalMonth(end))) continue;
      prepaidRent += p.rentCash;
      futureUnallocated += p.advance;
    }
    final cleanPrepaid = prepaidRent._rupees;
    final cleanUnallocated =
        (preview.existingAdvanceCredit + futureUnallocated)._rupees;
    final totalAdvance = (cleanPrepaid + cleanUnallocated)._rupees;

    return (
      pendingRent: preview.totalOutstanding,
      advanceAmount: totalAdvance,
      prepaidRent: cleanPrepaid,
      unallocatedCredit: cleanUnallocated,
    );
  }

  /// Monetary-weighted rent collection progress across completed months up to
  /// `asOf` (matching [computeLeaseDues] and dashboard pending-rent rules).
  static RentCollectionProgress computeCollectionProgress({
    required Iterable<Lease> activeLeases,
    required double Function(Lease) rentForLease,
    required List<RentPayment> Function(int leaseId) paymentsForLease,
    DateTime? asOf,
  }) {
    final now = asOf ?? indiaNow();
    double totalNetDue = 0;
    double settledNetRent = 0;
    double pendingRent = 0;

    for (final lease in activeLeases) {
      if (lease.moveOutDate != null) continue;
      final payments = lease.id != null
          ? paymentsForLease(lease.id!)
          : const <RentPayment>[];
      final start = parseYearMonth(lease.leaseStart, now);
      final monthsBeforeCurrent =
          ((now.year - start.year) * 12) + (now.month - start.month);

      double leaseDue = 0;
      for (int i = 0; i < monthsBeforeCurrent; i++) {
        final y = start.year + ((start.month + i - 1) ~/ 12);
        final m = ((start.month + i - 1) % 12) + 1;
        final monthlyRent = lease.rate(DateTime(y, m));
        final disc = monthDiscount(payments, m, y, monthlyRent);
        leaseDue += (monthlyRent - disc).clamp(0.0, monthlyRent);
      }

      final leasePending = computeLeaseDues(
        lease: lease,
        monthlyRent: lease.monthlyRent,
        payments: payments,
        asOf: now,
      ).pendingRent;
      final leaseSettled = (leaseDue - leasePending)
          .clamp(0.0, leaseDue)
          ._rupees;

      totalNetDue += leaseDue;
      settledNetRent += leaseSettled;
      pendingRent += leasePending;
    }

    final pct = totalNetDue > 0.005
        ? ((settledNetRent / totalNetDue) * 100.0).clamp(0.0, 100.0).toDouble()
        : 0.0;

    return RentCollectionProgress(
      totalNetDue: totalNetDue,
      settledNetRent: settledNetRent,
      pendingRent: pendingRent,
      percentage: pct,
    );
  }

  /// Chronologically (oldest unpaid month first) computes total pending rent
  /// across completed months up to `asOf` (matching [computeLeaseDues]), and
  /// allocates `enteredDiscount` and `enteredPaid` across those unpaid periods.
  static MultiPeriodCollectionPreview previewTotalOutstanding({
    required Lease lease,
    required double monthlyRent,
    required List<RentPayment> leasePayments,
    required double enteredDiscount,
    required double enteredPaid,
    DateTime? asOf,
  }) {
    final cutoff = asOf ?? indiaNow();
    final end = DateTime.tryParse(lease.moveOutDate ?? '');
    final now = end != null && end.isBefore(cutoff)
        ? DateTime(end.year, end.month + 1)
        : cutoff;
    final safeRent = lease.rate(now);
    final start = parseYearMonth(lease.leaseStart, now);
    final monthsBeforeCurrent =
        ((now.year - start.year) * 12) + (now.month - start.month);

    // Move-in advance rent and pre-lease payments carry forward as initial credit.
    double carryCredit = openingAdvanceCredit(lease) +
        leasePayments
            .where(
              (p) =>
                  p.year < start.year ||
                  (p.year == start.year && p.month < start.month),
            )
            .fold<double>(0, (s, p) => s + p.amountPaid);

    final unpaidPeriods = <PeriodAllocation>[];
    double existingDiscounts = 0;

    for (int i = 0; i < monthsBeforeCurrent; i++) {
      final d = DateTime(start.year, start.month + i);
      final y = d.year, m = d.month;
      final periodRent = lease.rate(d);
      final prevDisc = monthDiscount(leasePayments, m, y, periodRent);
      final prevPaid = monthPaid(leasePayments, m, y);
      final netMonthDue = (periodRent - prevDisc)
          .clamp(0.0, periodRent)
          ._rupees;
      final avail = prevPaid + carryCredit;
      final creditApplied = carryCredit
          .clamp(0.0, (netMonthDue - prevPaid).clamp(0.0, netMonthDue))
          ._rupees;
      final unpaid = (netMonthDue - avail).clamp(0.0, netMonthDue)._rupees;
      carryCredit = (avail - netMonthDue).clamp(0.0, double.infinity)._rupees;

      if (unpaid > 0.005) {
        existingDiscounts += prevDisc;
        unpaidPeriods.add(
          PeriodAllocation(
            month: m,
            year: y,
            originalRent: periodRent,
            previousPaid: prevPaid,
            previousDiscount: prevDisc,
            advanceCreditApplied: creditApplied,
            newDiscount: 0,
            netPayable: unpaid,
            allocatedPaid: 0,
            remainingAfter: unpaid,
          ),
        );
      }
    }

    final totalOutstanding = _money(
      unpaidPeriods.fold<double>(0, (s, p) => s + p.netPayable),
    );
    final clampedDiscount = enteredDiscount
        .clamp(0.0, totalOutstanding)
        ._rupees;
    final netPayable = (totalOutstanding - clampedDiscount)
        .clamp(0.0, double.infinity)
        ._rupees;
    final safePaid = enteredPaid < 0 ? 0.0 : enteredPaid;
    final remainingOutstanding = (netPayable - safePaid)
        .clamp(0.0, double.infinity)
        ._rupees;
    final genuineAdvance = (safePaid - netPayable)
        .clamp(0.0, double.infinity)
        ._rupees;

    // Allocate discount & cash chronologically (oldest unpaid month first).
    double remDiscount = clampedDiscount;
    double remCash = safePaid;
    final allocations = <PeriodAllocation>[];
    for (final slot in unpaidPeriods) {
      final discHere = remDiscount > slot.netPayable
          ? slot.netPayable
          : remDiscount;
      remDiscount = _money(remDiscount - discHere);
      final payableHere = (slot.netPayable - discHere)
          .clamp(0.0, double.infinity)
          ._rupees;
      final paidHere = remCash > payableHere ? payableHere : remCash;
      remCash = _money(remCash - paidHere);
      final remHere = (payableHere - paidHere)
          .clamp(0.0, double.infinity)
          ._rupees;

      allocations.add(
        PeriodAllocation(
          month: slot.month,
          year: slot.year,
          originalRent: slot.originalRent,
          previousPaid: slot.previousPaid,
          previousDiscount: slot.previousDiscount,
          advanceCreditApplied: slot.advanceCreditApplied,
          newDiscount: discHere,
          netPayable: payableHere,
          allocatedPaid: paidHere,
          remainingAfter: remHere,
        ),
      );
    }

    return MultiPeriodCollectionPreview(
      monthlyRent: safeRent,
      previousOutstanding: totalOutstanding,
      currentPeriodPayable: 0,
      totalOutstanding: totalOutstanding,
      existingDiscounts: existingDiscounts,
      existingAdvanceCredit: carryCredit,
      newDiscount: clampedDiscount,
      netPayable: netPayable,
      amountPaid: safePaid,
      remainingOutstanding: remainingOutstanding,
      genuineAdvance: genuineAdvance,
      unpaidPeriodCount: unpaidPeriods.length,
      unpaidPeriods: unpaidPeriods,
      allocations: allocations,
    );
  }
}

double _money(num value) =>
    value.isFinite ? (value * 100).roundToDouble() / 100 : value.toDouble();

extension on num {
  double get _rupees => _money(this);
}
