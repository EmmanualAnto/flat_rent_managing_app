import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart' show launchUrl, LaunchMode;

import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../theme.dart';
import '../utils/date_formatters.dart';
import '../utils/rent_calculator.dart';
import '../widgets/edit_tenant_dialog.dart';

enum ReminderScenario {
  upcoming,
  dueToday,
  overdue,
  partial,
  multipleOverdue,
  settled,
}

class PhoneNormalizationResult {
  final bool isValid;
  final String? localDigits;
  final String? e164Digits;
  final String? displayNumber;
  final String? errorMessage;

  const PhoneNormalizationResult({
    required this.isValid,
    this.localDigits,
    this.e164Digits,
    this.displayNumber,
    this.errorMessage,
  });
}

class RentReminderPlan {
  final ReminderScenario scenario;
  final String message;
  final double payableAmount;
  final String periodSummary;
  final DateTime? dueDate;
  final bool isSettled;

  const RentReminderPlan({
    required this.scenario,
    required this.message,
    required this.payableAmount,
    required this.periodSummary,
    this.dueDate,
    this.isSettled = false,
  });
}

class WhatsAppHelper {
  static const int defaultDueDay = 5;

  static const List<String> _shortMonths = [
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

  /// Normalizes and validates an Indian mobile number (`+91`) for WhatsApp and
  /// phone calls.
  ///
  /// Accepted inputs:
  /// - 10-digit Indian mobile number (e.g. `9876501234`, `98765 01234`)
  /// - `0` + 10-digit Indian number (e.g. `09876501234`)
  /// - `+91`, `91`, or `0091` followed by 10 digits
  ///
  /// Prevents duplicate `+91` prefixes and rejects non-Indian international
  /// numbers (e.g. `+971...`, `+1...`, `0044...`) or invalid lengths.
  static PhoneNormalizationResult normalizePhone(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) {
      return const PhoneNormalizationResult(
        isValid: false,
        errorMessage: 'No phone number is saved for this tenant.',
      );
    }

    final hasPlus = trimmed.startsWith('+');
    final digits = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) {
      return const PhoneNormalizationResult(
        isValid: false,
        errorMessage: 'Phone number contains no digits.',
      );
    }

    final hasDoubleZero = !hasPlus && trimmed.startsWith('00');
    String local;

    if (hasPlus) {
      if (!digits.startsWith('91')) {
        return const PhoneNormalizationResult(
          isValid: false,
          errorMessage: 'Only Indian (+91) mobile numbers are supported.',
        );
      }
      local = digits.substring(2);
    } else if (hasDoubleZero) {
      final after00 = digits.substring(2);
      if (!after00.startsWith('91')) {
        return const PhoneNormalizationResult(
          isValid: false,
          errorMessage: 'Only Indian (+91) mobile numbers are supported.',
        );
      }
      local = after00.substring(2);
    } else if (digits.length == 10) {
      local = digits;
    } else if (digits.length == 11 && digits.startsWith('0')) {
      local = digits.substring(1);
    } else if (digits.length == 12 && digits.startsWith('91')) {
      local = digits.substring(2);
    } else if (digits.length > 10) {
      return const PhoneNormalizationResult(
        isValid: false,
        errorMessage:
            'Enter a valid 10-digit Indian (+91) mobile number without duplicate country codes.',
      );
    } else {
      return const PhoneNormalizationResult(
        isValid: false,
        errorMessage: 'Enter a valid 10-digit Indian (+91) mobile number.',
      );
    }

    if (local.length == 11 && local.startsWith('0')) {
      local = local.substring(1);
    }

    if (local.length != 10) {
      return const PhoneNormalizationResult(
        isValid: false,
        errorMessage:
            'Enter a valid 10-digit Indian (+91) mobile number without duplicate country codes.',
      );
    }

    final e164 = '91$local';
    return PhoneNormalizationResult(
      isValid: true,
      localDigits: local,
      e164Digits: e164,
      displayNumber: '+$e164',
    );
  }

  /// Extracts the 10-digit local Indian number for prefilling `+91`-prefixed
  /// contact form inputs without duplicating the `+91` prefix.
  static String extractIndianLocal10(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return '';
    final norm = normalizePhone(trimmed);
    if (norm.isValid && norm.localDigits != null) {
      return norm.localDigits!;
    }
    return trimmed;
  }

  static String _formatPeriod(int month, int year) {
    if (month >= 1 && month <= 12) {
      return '${_shortMonths[month - 1]} $year';
    }
    return '$month/$year';
  }

  static String _money(double amount) {
    final rounded = amount.roundToDouble();
    if ((amount - rounded).abs() < 0.005) {
      return '₹${rounded.toStringAsFixed(0)}';
    }
    return '₹${amount.toStringAsFixed(2)}';
  }

  /// Builds an intelligent, polite rent reminder from actual lease allocations,
  /// remaining balances, and the configured monthly due day.
  static RentReminderPlan buildRentReminder({
    required String tenantName,
    required Lease lease,
    required double monthlyRent,
    required List<RentPayment> leasePayments,
    int dueDay = defaultDueDay,
    String? flatNumber,
    String? buildingName,
    DateTime? asOf,
  }) {
    final nowRaw = asOf ?? indiaNow();
    final today = DateTime(nowRaw.year, nowRaw.month, nowRaw.day);

    final lastDayOfMonth = DateTime(today.year, today.month + 1, 0).day;
    final safeDueDay = dueDay.clamp(1, lastDayOfMonth);
    final currentDueDate = DateTime(today.year, today.month, safeDueDay);

    final multiPrior = RentCalculator.previewTotalOutstanding(
      lease: lease,
      monthlyRent: monthlyRent,
      leasePayments: leasePayments,
      enteredDiscount: 0,
      enteredPaid: 0,
      asOf: today,
    );
    final currentPreview = RentCalculator.previewCollection(
      lease: lease,
      monthlyRent: monthlyRent,
      leasePayments: leasePayments,
      payMonth: today.month,
      payYear: today.year,
      enteredDiscount: 0,
      enteredPaid: 0,
    );

    final priorUnpaid = multiPrior.unpaidPeriods;
    final priorTotal = multiPrior.totalOutstanding;
    final currentRemaining = currentPreview.remainingPayableBeforeEntry;
    final hasCurrentDue = currentRemaining > 0.005;
    final isCurrentPastDue = today.isAfter(currentDueDate);
    final isCurrentDueToday = today.isAtSameMomentAs(currentDueDate);

    final resolvedFlat = (flatNumber != null && flatNumber.trim().isNotEmpty)
        ? flatNumber.trim()
        : (lease.flatNumber ?? '-');
    final resolvedBuilding =
        (buildingName != null && buildingName.trim().isNotEmpty)
            ? buildingName.trim()
            : (lease.buildingName ?? '');
    final locationLine = resolvedBuilding.isNotEmpty
        ? 'Flat $resolvedFlat, $resolvedBuilding'
        : 'Flat $resolvedFlat';

    final currentPeriodLabel = _formatPeriod(today.month, today.year);

    // 1. Fully settled (including advance-settled)
    if (priorUnpaid.isEmpty && !hasCurrentDue) {
      final msg = StringBuffer()
        ..writeln('Hello $tenantName,')
        ..writeln('')
        ..writeln(
          'This is a quick confirmation for $locationLine: your rent for $currentPeriodLabel is fully settled. No payment is currently due.',
        );
      if (lease.leaseEnd.trim().isNotEmpty) {
        msg.writeln('Lease End Date: ${DateFormatters.formatDate(lease.leaseEnd)}');
      }
      msg
        ..writeln('')
        ..write('Thank you.');

      return RentReminderPlan(
        scenario: ReminderScenario.settled,
        message: msg.toString(),
        payableAmount: 0,
        periodSummary: currentPeriodLabel,
        dueDate: currentDueDate,
        isSettled: true,
      );
    }

    // Build overdue list including current month only if today > currentDueDate
    final overduePeriods = <({String label, double remaining, bool partial})>[
      for (final p in priorUnpaid)
        (
          label: _formatPeriod(p.month, p.year),
          remaining: p.netPayable,
          partial: p.previousPaid + p.advanceCreditApplied > 0.005,
        ),
      if (hasCurrentDue && isCurrentPastDue)
        (
          label: currentPeriodLabel,
          remaining: currentRemaining,
          partial: currentPreview.alreadyPaid + currentPreview.appliedCredit > 0.005,
        ),
    ];

    // 2. Multiple overdue rental periods
    if (overduePeriods.length > 1) {
      final overdueTotal =
          overduePeriods.fold<double>(0, (s, p) => s + p.remaining);
      final periodLabels = overduePeriods.map((p) => p.label).join(', ');
      final msg = StringBuffer()
        ..writeln('Hello $tenantName,')
        ..writeln('')
        ..writeln(
          'This is a polite reminder regarding overdue rent for $locationLine.',
        )
        ..writeln('Overdue Periods: $periodLabels')
        ..writeln('Total Outstanding Balance: ${_money(overdueTotal)}');
      if (hasCurrentDue && !isCurrentPastDue) {
        msg.writeln(
          'Upcoming ($currentPeriodLabel due ${DateFormatters.formatDate(currentDueDate)}): ${_money(currentRemaining)}',
        );
      }
      if (lease.leaseEnd.trim().isNotEmpty) {
        msg.writeln('Lease End Date: ${DateFormatters.formatDate(lease.leaseEnd)}');
      }
      msg
        ..writeln('')
        ..write('Please arrange the payment at your earliest convenience. Thank you.');

      return RentReminderPlan(
        scenario: ReminderScenario.multipleOverdue,
        message: msg.toString(),
        payableAmount: overdueTotal,
        periodSummary: periodLabels,
        dueDate: currentDueDate,
      );
    }

    // 3. Single overdue period (either 1 prior month or current month past due date)
    if (overduePeriods.length == 1) {
      final item = overduePeriods.first;
      final isPartial = item.partial;
      final isPriorOnly = priorUnpaid.length == 1 && (!hasCurrentDue || !isCurrentPastDue);
      final dueDt = isPriorOnly
          ? DateTime(
              priorUnpaid.first.year,
              priorUnpaid.first.month,
              dueDay.clamp(
                1,
                DateTime(priorUnpaid.first.year, priorUnpaid.first.month + 1, 0).day,
              ),
            )
          : currentDueDate;
      final daysOverdue = today.difference(dueDt).inDays;

      final msg = StringBuffer()
        ..writeln('Hello $tenantName,')
        ..writeln('')
        ..writeln(
          isPartial
              ? 'This is a polite reminder that a remaining rent balance for $locationLine (${item.label}) is overdue by $daysOverdue ${daysOverdue == 1 ? 'day' : 'days'}.'
              : 'This is a polite reminder that rent for $locationLine (${item.label}) is overdue by $daysOverdue ${daysOverdue == 1 ? 'day' : 'days'}.',
        )
        ..writeln(
          '${isPartial ? 'Remaining Balance' : 'Amount Due'}: ${_money(item.remaining)}',
        )
        ..writeln('Due Date: ${DateFormatters.formatDate(dueDt)}');
      if (isPriorOnly && hasCurrentDue && !isCurrentPastDue) {
        msg.writeln(
          'Upcoming ($currentPeriodLabel due ${DateFormatters.formatDate(currentDueDate)}): ${_money(currentRemaining)}',
        );
      }
      if (lease.leaseEnd.trim().isNotEmpty) {
        msg.writeln('Lease End Date: ${DateFormatters.formatDate(lease.leaseEnd)}');
      }
      msg
        ..writeln('')
        ..write('Please arrange the payment at your earliest convenience. Thank you.');

      return RentReminderPlan(
        scenario: isPartial ? ReminderScenario.partial : ReminderScenario.overdue,
        message: msg.toString(),
        payableAmount: item.remaining + (isPriorOnly && hasCurrentDue ? currentRemaining : 0),
        periodSummary: item.label,
        dueDate: dueDt,
      );
    }

    // 4. Current period due today or upcoming (never classified as overdue)
    final isPartial = currentPreview.alreadyPaid + currentPreview.appliedCredit > 0.005;
    final daysUntilDue = currentDueDate.difference(today).inDays;
    final scenario = isCurrentDueToday
        ? ReminderScenario.dueToday
        : (isPartial ? ReminderScenario.partial : ReminderScenario.upcoming);

    final headline = isCurrentDueToday
        ? (isPartial
            ? 'This is a gentle reminder that the remaining rent balance for $locationLine ($currentPeriodLabel) is due today.'
            : 'This is a gentle reminder that rent for $locationLine ($currentPeriodLabel) is due today.')
        : (isPartial
            ? 'This is a gentle reminder regarding the remaining rent balance for $locationLine ($currentPeriodLabel), due in $daysUntilDue ${daysUntilDue == 1 ? 'day' : 'days'}.'
            : 'This is a gentle reminder that upcoming rent for $locationLine ($currentPeriodLabel) is due in $daysUntilDue ${daysUntilDue == 1 ? 'day' : 'days'}.');

    final msg = StringBuffer()
      ..writeln('Hello $tenantName,')
      ..writeln('')
      ..writeln(headline)
      ..writeln(
        '${isPartial ? 'Remaining Balance' : 'Amount Payable'}: ${_money(currentRemaining)}',
      )
      ..writeln('Due Date: ${DateFormatters.formatDate(currentDueDate)}');
    if (lease.leaseEnd.trim().isNotEmpty) {
      msg.writeln('Lease End Date: ${DateFormatters.formatDate(lease.leaseEnd)}');
    }
    msg
      ..writeln('')
      ..write('Thank you.');

    return RentReminderPlan(
      scenario: scenario,
      message: msg.toString(),
      payableAmount: currentRemaining + priorTotal,
      periodSummary: currentPeriodLabel,
      dueDate: currentDueDate,
    );
  }

  /// Resolves the primary/designated phone number for a tenant or lease.
  static String resolveTenantPhone(
    AppProvider provider, {
    int? tenantId,
    Lease? lease,
    String? fallbackPhone,
  }) {
    final resolvedTenantId = tenantId ?? lease?.tenantId;
    final tenant =
        resolvedTenantId != null ? provider.getTenant(resolvedTenantId) : null;
    if (tenant != null && tenant.phone.trim().isNotEmpty) {
      return tenant.phone.trim();
    }
    if (tenant != null && tenant.phone2.trim().isNotEmpty) {
      return tenant.phone2.trim();
    }
    if (lease?.tenantPhone != null && lease!.tenantPhone!.trim().isNotEmpty) {
      return lease.tenantPhone!.trim();
    }
    return fallbackPhone?.trim() ?? '';
  }

  /// Opens WhatsApp with the pre-filled reminder message for manual review
  /// and sending by the landlord. Returns `false` if the phone is invalid or
  /// WhatsApp could not be launched.
  static Future<bool> openWhatsAppReminder({
    required String phone,
    required String message,
    Future<bool> Function(Uri uri)? launcher,
  }) async {
    final norm = normalizePhone(phone);
    if (!norm.isValid || norm.e164Digits == null) return false;
    final digits = norm.e164Digits!;
    final launchFn = launcher ??
        (Uri uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

    final urls = [
      Uri.parse('whatsapp://send?phone=$digits&text=${Uri.encodeComponent(message)}'),
      Uri.parse('https://wa.me/$digits?text=${Uri.encodeComponent(message)}'),
    ];
    for (final uri in urls) {
      try {
        final ok = await launchFn(uri);
        if (ok) return true;
      } catch (_) {}
    }
    return false;
  }

  static Future<bool> callPhone({
    required String phone,
    Future<bool> Function(Uri uri)? launcher,
  }) async {
    final norm = normalizePhone(phone);
    if (!norm.isValid || norm.e164Digits == null) return false;
    final launchFn = launcher ??
        (Uri uri) => launchUrl(uri, mode: LaunchMode.externalApplication);
    try {
      return await launchFn(Uri.parse('tel:+${norm.e164Digits}'));
    } catch (_) {
      return false;
    }
  }

  /// Unified Notify bottom-sheet / dialog used across HomeScreen and
  /// TenantDetailsScreen. Validates contact numbers, generates an intelligent
  /// reminder from RentCalculator, and offers Contact Editing if missing/invalid.
  static Future<void> showNotifySheet(
    BuildContext context, {
    required Tenant tenant,
    required Lease lease,
  }) async {
    final p = context.read<AppProvider>();
    final monthlyRent = p.rentFor(lease);
    final leasePayments = lease.id != null
        ? p.getPaymentsByLease(lease.id!)
        : const <RentPayment>[];
    final plan = buildRentReminder(
      tenantName: tenant.name,
      lease: lease,
      monthlyRent: monthlyRent,
      leasePayments: leasePayments,
    );

    final primaryNorm = normalizePhone(tenant.phone);
    final secondaryNorm =
        tenant.phone2.trim().isNotEmpty ? normalizePhone(tenant.phone2) : null;
    final hasValidContact =
        primaryNorm.isValid || (secondaryNorm?.isValid ?? false);

    await showDialog<void>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Notify Tenant'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: (plan.isSettled ? AppTheme.success : AppTheme.lavender)
                        .withValues(alpha: plan.isSettled ? 0.1 : 0.6),
                    borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                    border: Border.all(
                      color: plan.isSettled
                          ? AppTheme.success.withValues(alpha: 0.3)
                          : AppTheme.lavenderBorder,
                    ),
                  ),
                  child: Text(
                    plan.message,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (!hasValidContact) ...[
                  Text(
                    primaryNorm.errorMessage ??
                        'No valid WhatsApp phone number is configured for ${tenant.name}.',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.danger,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(dCtx);
                      showEditTenantDialog(context, tenant);
                    },
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Update Contact Details'),
                  ),
                ],
                if (primaryNorm.isValid)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: AppTheme.iconBadge(
                      Icons.chat_outlined,
                      color: AppTheme.success,
                      background: AppTheme.success.withValues(alpha: 0.12),
                      size: 38,
                      iconSize: 19,
                    ),
                    title: Text(
                      secondaryNorm?.isValid == true
                          ? 'WhatsApp (${primaryNorm.displayNumber})'
                          : 'WhatsApp',
                    ),
                    subtitle: Text(primaryNorm.displayNumber ?? tenant.phone),
                    onTap: () async {
                      Navigator.pop(dCtx);
                      final ok = await openWhatsAppReminder(
                        phone: tenant.phone,
                        message: plan.message,
                      );
                      if (!ok && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Could not open WhatsApp for this number'),
                            backgroundColor: AppTheme.danger,
                          ),
                        );
                      }
                    },
                  ),
                if (secondaryNorm != null && secondaryNorm.isValid)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: AppTheme.iconBadge(
                      Icons.chat_outlined,
                      color: AppTheme.success,
                      background: AppTheme.success.withValues(alpha: 0.12),
                      size: 38,
                      iconSize: 19,
                    ),
                    title: Text('WhatsApp (${secondaryNorm.displayNumber})'),
                    onTap: () async {
                      Navigator.pop(dCtx);
                      final ok = await openWhatsAppReminder(
                        phone: tenant.phone2,
                        message: plan.message,
                      );
                      if (!ok && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Could not open WhatsApp for this number'),
                            backgroundColor: AppTheme.danger,
                          ),
                        );
                      }
                    },
                  ),
                if (primaryNorm.isValid)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: AppTheme.iconBadge(
                      Icons.phone_outlined,
                      size: 38,
                      iconSize: 19,
                    ),
                    title: Text('Call ${primaryNorm.displayNumber}'),
                    onTap: () {
                      Navigator.pop(dCtx);
                      callPhone(phone: tenant.phone);
                    },
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}
