import 'package:flutter/foundation.dart';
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
  final String? countryCode;
  final String? localDigits;
  final String? e164Digits;
  final String? displayNumber;
  final String? errorMessage;

  const PhoneNormalizationResult({
    required this.isValid,
    this.countryCode,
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

  // Assigned ITU-T E.164 1-digit, 2-digit, and 3-digit country calling codes.
  static const Set<String> _cc1 = {'1', '7'};

  static const Set<String> _cc2 = {
    '20', '27', '30', '31', '32', '33', '34', '36', '39', '40', '41', '43',
    '44', '45', '46', '47', '48', '49', '51', '52', '53', '54', '55', '56',
    '57', '58', '60', '61', '62', '63', '64', '65', '66', '81', '82', '84',
    '86', '90', '91', '92', '93', '94', '95', '98',
  };

  static const Set<String> _cc3 = {
    '211', '212', '213', '216', '218', '220', '221', '222', '223', '224',
    '225', '226', '227', '228', '229', '230', '231', '232', '233', '234',
    '235', '236', '237', '238', '239', '240', '241', '242', '243', '244',
    '245', '246', '247', '248', '249', '250', '251', '252', '253', '254',
    '255', '256', '257', '258', '260', '261', '262', '263', '264', '265',
    '266', '267', '268', '269', '290', '291', '297', '298', '299', '350',
    '351', '352', '353', '354', '355', '356', '357', '358', '359', '370',
    '371', '372', '373', '374', '375', '376', '377', '378', '380', '381',
    '382', '383', '385', '386', '387', '389', '420', '421', '423', '500',
    '501', '502', '503', '504', '505', '506', '507', '508', '509', '590',
    '591', '592', '593', '594', '595', '596', '597', '598', '599', '670',
    '672', '673', '674', '675', '676', '677', '678', '679', '680', '681',
    '682', '683', '685', '686', '687', '688', '689', '690', '691', '692',
    '850', '852', '853', '855', '856', '880', '886', '960', '961', '962',
    '963', '964', '965', '966', '967', '968', '970', '971', '972', '973',
    '974', '975', '976', '977', '992', '993', '994', '995', '996', '998',
  };

  // National significant number (min, max) lengths for key countries.
  static const Map<String, (int, int)> _countryNationalLengths = {
    '1': (10, 10),   // US / Canada / NANP
    '33': (9, 9),    // France
    '44': (9, 10),   // United Kingdom
    '49': (7, 12),   // Germany
    '60': (9, 10),   // Malaysia
    '61': (9, 9),    // Australia
    '65': (8, 8),    // Singapore
    '91': (10, 10),  // India
    '965': (8, 8),   // Kuwait
    '966': (9, 9),   // Saudi Arabia
    '968': (8, 8),   // Oman
    '971': (8, 9),   // UAE
    '973': (8, 8),   // Bahrain
    '974': (8, 8),   // Qatar
  };

  // Countries where a single national trunk '0' may appear after the country
  // code when users paste formatted numbers like `+44 (0) 7911 123456`.
  static const Set<String> _trunkZeroStripCountries = {
    '33', '44', '49', '60', '61', '91', '966', '971',
  };

  static String? _extractCountryCode(String digits) {
    if (digits.isEmpty) return null;
    if (_cc1.contains(digits.substring(0, 1))) {
      return digits.substring(0, 1);
    }
    if (digits.length >= 2 && _cc2.contains(digits.substring(0, 2))) {
      return digits.substring(0, 2);
    }
    if (digits.length >= 3 && _cc3.contains(digits.substring(0, 3))) {
      return digits.substring(0, 3);
    }
    return null;
  }

  static bool _isConfidentLegacyIndianMobile(String tenDigits) =>
      tenDigits.length == 10 && RegExp(r'^[6-9][0-9]{9}$').hasMatch(tenDigits);

  /// Normalizes and validates an international phone number into E.164 format
  /// (`+<countryCode><nationalNumber>`).
  ///
  /// Accepted inputs:
  /// - International numbers with `+` or `00` prefix (spaces, hyphens,
  ///   parentheses, and dots allowed), e.g. `+91 98765 43210`, `+973 3912 3456`,
  ///   `+971 50 123 4567`, `+966 50 123 4567`, `+44 7911 123456`,
  ///   `+1 (415) 555-2671`, `0044 7911 123456`.
  /// - When [requireCountryCode] is `false` (default, for reading existing
  ///   historical records), confidently identifiable legacy Indian 10-digit
  ///   mobile numbers (`[6-9]\d{9}`, `0[6-9]\d{9}`, or `91[6-9]\d{9}`) are
  ///   normalized to `+91...`. Ambiguous local numbers without a country code
  ///   are NEVER guessed as Indian.
  static PhoneNormalizationResult normalizePhone(
    String? raw, {
    bool requireCountryCode = false,
  }) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) {
      return const PhoneNormalizationResult(
        isValid: false,
        errorMessage: 'Enter phone number with country code.',
      );
    }

    // Reject letters or unexpected symbols; allow digits, leading '+', spaces,
    // hyphens, parentheses, and dots.
    if (!RegExp(r'^\+?[0-9\s\-\(\)\.]+$').hasMatch(trimmed)) {
      return const PhoneNormalizationResult(
        isValid: false,
        errorMessage: 'Enter a valid phone number with country code (e.g. +91 98765 43210).',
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
    String internationalDigits;

    if (hasPlus) {
      internationalDigits = digits;
    } else if (hasDoubleZero) {
      internationalDigits = digits.substring(2);
    } else if (!requireCountryCode) {
      // Confidently identifiable legacy Indian mobile records ONLY.
      if (_isConfidentLegacyIndianMobile(digits)) {
        internationalDigits = '91$digits';
      } else if (digits.length == 11 &&
          digits.startsWith('0') &&
          _isConfidentLegacyIndianMobile(digits.substring(1))) {
        internationalDigits = '91${digits.substring(1)}';
      } else if (digits.length == 12 &&
          digits.startsWith('91') &&
          _isConfidentLegacyIndianMobile(digits.substring(2))) {
        internationalDigits = digits;
      } else {
        return const PhoneNormalizationResult(
          isValid: false,
          errorMessage: 'Enter phone number with country code (e.g. +91, +973, +971, +44, +1).',
        );
      }
    } else {
      return const PhoneNormalizationResult(
        isValid: false,
        errorMessage: 'Enter phone number with country code starting with + or 00 (e.g. +91, +973, +971).',
      );
    }

    if (internationalDigits.isEmpty || internationalDigits.startsWith('0')) {
      return const PhoneNormalizationResult(
        isValid: false,
        errorMessage: 'Enter a valid country calling code (e.g. +91, +973, +971, +44, +1).',
      );
    }

    final cc = _extractCountryCode(internationalDigits);
    if (cc == null) {
      return const PhoneNormalizationResult(
        isValid: false,
        errorMessage: 'Unrecognized country calling code. Check the country code and try again.',
      );
    }

    var national = internationalDigits.substring(cc.length);

    // Strip a single national trunk '0' when pasted inside international format
    // (e.g. +44 (0) 7911 123456 -> +447911123456).
    final bounds = _countryNationalLengths[cc];
    if (_trunkZeroStripCountries.contains(cc) && national.startsWith('0')) {
      final withoutZero = national.substring(1);
      final minLen = bounds?.$1 ?? 5;
      final maxLen = bounds?.$2 ?? 12;
      if (withoutZero.length >= minLen && withoutZero.length <= maxLen) {
        national = withoutZero;
      }
    }

    // Validate national number length & E.164 global bounds (7..15 digits).
    final e164 = '$cc$national';
    if (bounds != null) {
      if (national.length < bounds.$1 || national.length > bounds.$2) {
        return const PhoneNormalizationResult(
          isValid: false,
          errorMessage: 'Phone number length is invalid for the entered country code.',
        );
      }
    } else if (national.length < 5 || national.length > 12) {
      return const PhoneNormalizationResult(
        isValid: false,
        errorMessage: 'Phone number length is invalid for the entered country code.',
      );
    }

    if (e164.length < 7 || e164.length > 15) {
      return const PhoneNormalizationResult(
        isValid: false,
        errorMessage: 'Enter a valid international phone number (7 to 15 digits with country code).',
      );
    }

    // NANP (+1) area codes cannot start with 0 or 1.
    if (cc == '1' && (national.startsWith('0') || national.startsWith('1'))) {
      return const PhoneNormalizationResult(
        isValid: false,
        errorMessage: 'Enter a valid US/Canada phone number after +1.',
      );
    }

    return PhoneNormalizationResult(
      isValid: true,
      countryCode: cc,
      localDigits: national,
      e164Digits: e164,
      displayNumber: '+$e164',
    );
  }

  /// Formats a stored phone number cleanly for prefilling a single international
  /// phone input field:
  /// - Already-valid numbers (including legacy Indian 10-digit mobiles) return
  ///   their E.164 display string (`+<digits>`).
  /// - Ambiguous legacy values are returned trimmed as-is so the owner can add
  ///   the missing country code without guessing.
  static String formatPhoneForInput(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return '';
    final norm = normalizePhone(trimmed);
    if (norm.isValid && norm.displayNumber != null) {
      return norm.displayNumber!;
    }
    return trimmed;
  }

  /// Legacy helper retained for backward compatibility in existing callers/tests.
  static String extractIndianLocal10(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return '';
    final norm = normalizePhone(trimmed);
    if (norm.isValid && norm.countryCode == '91' && norm.localDigits != null) {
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

  /// Builds the official `https://wa.me/<e164Digits>` URI for a validated
  /// international number (optionally with prefilled text).
  static Uri? buildWhatsAppUri({required String phone, String? text}) {
    final norm = normalizePhone(phone);
    if (!norm.isValid || norm.e164Digits == null) return null;
    final digits = norm.e164Digits!;
    if (text != null && text.isNotEmpty) {
      return Uri.parse('https://wa.me/$digits?text=${Uri.encodeComponent(text)}');
    }
    return Uri.parse('https://wa.me/$digits');
  }

  /// Opens the exact recipient's WhatsApp conversation without pre-filling
  /// financial text (used by the direct WhatsApp receipt workflow on platforms
  /// where OS/browser APIs prohibit direct image attachment to a named chat).
  static Future<bool> openWhatsAppChat({
    required String phone,
    bool preferWebLink = false,
    Future<bool> Function(Uri uri)? launcher,
  }) async {
    final norm = normalizePhone(phone);
    if (!norm.isValid || norm.e164Digits == null) return false;
    final digits = norm.e164Digits!;
    final launchFn = launcher ??
        (Uri uri) => launchUrl(
              uri,
              mode: LaunchMode.externalApplication,
              webOnlyWindowName: '_blank',
            );

    final urls = (kIsWeb || preferWebLink)
        ? [Uri.parse('https://wa.me/$digits')]
        : [
            Uri.parse('whatsapp://send?phone=$digits'),
            Uri.parse('https://wa.me/$digits'),
          ];
    for (final uri in urls) {
      try {
        final ok = await launchFn(uri);
        if (ok) return true;
      } catch (_) {}
    }
    return false;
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
        (Uri uri) => launchUrl(
              uri,
              mode: LaunchMode.externalApplication,
              webOnlyWindowName: '_blank',
            );

    final urls = kIsWeb
        ? [Uri.parse('https://wa.me/$digits?text=${Uri.encodeComponent(message)}')]
        : [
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
