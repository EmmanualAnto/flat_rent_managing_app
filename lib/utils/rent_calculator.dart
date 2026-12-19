import '../models/flat_model.dart';

class CollectionPreview {
  final double originalRent;
  final double alreadyPaid;
  final double previousDiscount;
  final double advanceCreditAvailable;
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
  static ({int year, int month}) parseYearMonth(String isoDate, DateTime fallback) {
    final parts = isoDate.split('T').first.split('-');
    final year = parts.length >= 1 ? int.tryParse(parts[0]) ?? fallback.year : fallback.year;
    final month = parts.length >= 2 ? int.tryParse(parts[1]) ?? fallback.month : fallback.month;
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
    return total.clamp(0.0, originalRent < 0 ? 0.0 : originalRent).toDouble();
  }

  /// Total cash received for `(month, year)`.
  static double monthPaid(Iterable<RentPayment> payments, int month, int year) {
    return payments
        .where((p) => p.month == month && p.year == year)
        .fold<double>(0, (s, p) => s + (p.amountPaid > 0 ? p.amountPaid : 0));
  }

  /// Genuine advance credit available going into `(targetYear, targetMonth)` from
  /// payments made before that period (including pre-lease payments).
  static double advanceCreditEnteringPeriod({
    required Lease lease,
    required double monthlyRent,
    required List<RentPayment> payments,
    required int targetMonth,
    required int targetYear,
  }) {
    final start = parseYearMonth(lease.leaseStart, DateTime(targetYear, targetMonth));
    final monthsBeforeTarget =
        ((targetYear - start.year) * 12) + (targetMonth - start.month);

    double dueBeforeTarget = 0;
    for (int i = 0; i < monthsBeforeTarget; i++) {
      final y = start.year + ((start.month + i - 1) ~/ 12);
      final m = ((start.month + i - 1) % 12) + 1;
      final disc = monthDiscount(payments, m, y, monthlyRent);
      dueBeforeTarget += (monthlyRent - disc).clamp(0.0, monthlyRent);
    }

    final paidBeforeTarget = payments
        .where((p) => p.year < targetYear || (p.year == targetYear && p.month < targetMonth))
        .fold<double>(0, (s, p) => s + p.amountPaid);

    final carry = paidBeforeTarget - dueBeforeTarget;
    return carry > 0 ? carry : 0.0;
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
    final safeRent = monthlyRent < 0 ? 0.0 : monthlyRent;
    final alreadyPaid = monthPaid(leasePayments, payMonth, payYear);
    final previousDiscount = monthDiscount(leasePayments, payMonth, payYear, safeRent);
    final advanceCredit = advanceCreditEnteringPeriod(
      lease: lease,
      monthlyRent: safeRent,
      payments: leasePayments,
      targetMonth: payMonth,
      targetYear: payYear,
    );

    final maxNewDiscount =
        (safeRent - previousDiscount - alreadyPaid - advanceCredit)
            .clamp(0.0, safeRent)
            .toDouble();
    final clampedDiscount =
        enteredDiscount.clamp(0.0, maxNewDiscount).toDouble();
    final netRentForPeriod =
        (safeRent - previousDiscount - clampedDiscount).clamp(0.0, safeRent).toDouble();
    final remainingPayableBeforeEntry =
        (netRentForPeriod - alreadyPaid - advanceCredit)
            .clamp(0.0, double.infinity)
            .toDouble();

    final safePaid = enteredPaid < 0 ? 0.0 : enteredPaid;
    final remainingBalance =
        (remainingPayableBeforeEntry - safePaid).clamp(0.0, double.infinity).toDouble();
    final advancePayment =
        (safePaid - remainingPayableBeforeEntry).clamp(0.0, double.infinity).toDouble();

    return CollectionPreview(
      originalRent: safeRent,
      alreadyPaid: alreadyPaid,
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

  /// Computes lease-level pending rent (across completed months) and genuine
  /// advance credit (excluding cash already covering the current month).
  static ({double pendingRent, double advanceAmount}) computeLeaseDues({
    required Lease lease,
    required double monthlyRent,
    required List<RentPayment> payments,
    DateTime? asOf,
  }) {
    final now = asOf ?? DateTime.now();
    final start = parseYearMonth(lease.leaseStart, now);
    final monthsBeforeCurrent = ((now.year - start.year) * 12) + (now.month - start.month);

    double completedDue = 0;
    for (int i = 0; i < monthsBeforeCurrent; i++) {
      final y = start.year + ((start.month + i - 1) ~/ 12);
      final m = ((start.month + i - 1) % 12) + 1;
      final disc = monthDiscount(payments, m, y, monthlyRent);
      completedDue += (monthlyRent - disc).clamp(0.0, monthlyRent);
    }

    final totalCollected = payments.fold<double>(0, (s, p) => s + p.amountPaid);
    final netAfterCompleted = totalCollected - completedDue;
    if (netAfterCompleted < 0) {
      return (pendingRent: -netAfterCompleted, advanceAmount: 0.0);
    }

    // If payments have already been recorded for the current (or future) month,
    // subtract that month's net obligation so a discounted or full current-month
    // payment is never misreported as an advance credit.
    final currentMonthPayments =
        payments.where((p) => p.year == now.year && p.month == now.month);
    if (currentMonthPayments.isNotEmpty) {
      final currentDisc = monthDiscount(payments, now.month, now.year, monthlyRent);
      final currentNetDue = (monthlyRent - currentDisc).clamp(0.0, monthlyRent);
      final genuineAdvance =
          (netAfterCompleted - currentNetDue).clamp(0.0, double.infinity).toDouble();
      return (pendingRent: 0.0, advanceAmount: genuineAdvance);
    }

    return (pendingRent: 0.0, advanceAmount: netAfterCompleted);
  }
}
