import 'package:flutter/material.dart';

import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../services/whatsapp_helper.dart';
import '../theme.dart';
import '../utils/date_formatters.dart';
import 'brand_logo.dart';

/// Single monthly allocation line shown on multi-month receipts.
class ReceiptAllocationItem {
  final String periodLabel;
  final double originalRent;
  final double discount;
  final double netPayable;
  final double amountPaid;
  final double balance;

  const ReceiptAllocationItem({
    required this.periodLabel,
    required this.originalRent,
    required this.discount,
    required this.netPayable,
    required this.amountPaid,
    required this.balance,
  });
}

/// Immutable financial & property snapshot used to render and export a receipt.
class ReceiptData {
  final int? receiptId;
  final String? receiptRef;
  final String? buildingName;
  final String flatNumber;
  final String tenantName;
  final String periodLabel;
  final String paymentDate;
  final String paymentMethod;
  final double originalRent;
  final double discount;
  final double netPayable;
  final double amountPaid;
  final double balance;
  final String status;
  final int? tenantId;
  final String? recipientPhone;
  final double appliedCredit;
  final double? advanceCreated;
  double get advance => advanceCreated ?? (balance<0 ? -balance : 0);
  final List<ReceiptAllocationItem> allocations;

  const ReceiptData({
    this.receiptId,
    this.receiptRef,
    this.buildingName,
    required this.flatNumber,
    required this.tenantName,
    required this.periodLabel,
    required this.paymentDate,
    required this.paymentMethod,
    required this.originalRent,
    required this.discount,
    required this.netPayable,
    required this.amountPaid,
    required this.balance,
    required this.status,
    this.tenantId,
    this.recipientPhone,
    this.appliedCredit=0, this.advanceCreated,
    this.allocations = const [],
  });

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

  static String formatPeriod(int month, int year) {
    if (month >= 1 && month <= 12) {
      return '${_shortMonths[month - 1]} $year';
    }
    return '$month/$year';
  }

  static String statusLabelFromCode(String rawStatus, {bool settled = false}) {
    if (settled) return 'Settled';
    switch (rawStatus.toLowerCase()) {
      case 'paid':
        return 'Paid';
      case 'settled':
        return 'Settled';
      case 'advance': return 'Advance';
      case 'advance_paid':
        return 'Advance Paid';
      case 'partial':
        return 'Partial';
      default:
        return 'Pending';
    }
  }

  /// Builds receipt data directly from a persisted [RentPayment] record.
  factory ReceiptData.fromPayment(
    RentPayment payment, {
    required AppProvider provider,
    Lease? lease,
    Tenant? tenant,
    String? flatNumber,
    String? buildingName,
  }) {
    final resolvedLease = lease ?? provider.getLease(payment.leaseId);
    final resolvedFlat =
        resolvedLease != null ? provider.getFlat(resolvedLease.flatId) : null;
    final resolvedBuilding = resolvedFlat != null
        ? provider.getBuilding(resolvedFlat.buildingId)
        : null;
    final resolvedTenant = tenant ??
        (resolvedLease != null
            ? provider.getTenant(resolvedLease.tenantId)
            : null);

    final originalRent=payment.monthlyRent??(payment.amount+payment.discount);
    final netPayable=payment.amount;

    final resolvedFlatNo = flatNumber ??
        payment.flatNumber ??
        resolvedLease?.flatNumber ??
        resolvedFlat?.flatNumber ??
        '-';
    final resolvedBuildingName = buildingName ??
        payment.buildingName ??
        resolvedLease?.buildingName ??
        resolvedBuilding?.buildingName;
    final resolvedTenantName = payment.tenantName ??
        resolvedTenant?.name ??
        resolvedLease?.tenantName ??
        'Tenant';

    final resolvedTenantId =
        payment.tenantId ?? resolvedLease?.tenantId ?? resolvedTenant?.id;
    final resolvedPhone = WhatsAppHelper.resolveTenantPhone(
      provider,
      tenantId: resolvedTenantId,
      lease: resolvedLease,
      fallbackPhone: resolvedTenant?.phone,
    );

    return ReceiptData(
      receiptId: payment.id,
      receiptRef: payment.id != null ? '#${payment.id}' : null,
      buildingName:
          (resolvedBuildingName != null && resolvedBuildingName.isNotEmpty)
              ? resolvedBuildingName
              : null,
      flatNumber: resolvedFlatNo,
      tenantName: resolvedTenantName,
      periodLabel: formatPeriod(payment.month, payment.year),
      paymentDate: payment.paymentDate,
      paymentMethod: payment.paymentMethod,
      originalRent: originalRent,
      discount: payment.discount,
      netPayable: netPayable,
      amountPaid: payment.amountPaid,
      balance: payment.balance,
      advanceCreated: payment.advance,
      status: payment.advanceOnly ? "Advance" : statusLabelFromCode(payment.status, settled: payment.settled),
      tenantId: resolvedTenantId,
      recipientPhone: resolvedPhone.isNotEmpty ? resolvedPhone : null,
    );
  }

  /// Builds receipt data from one or more saved [RentPayment] records (including
  /// multi-month collections) using the persisted records.
  factory ReceiptData.fromSavedPayments(
    List<RentPayment> payments, {
    required String periodLabel,
    required double originalTotal,
    required double netPayable,
    required double amountPaid,
    required double discount,
    required double balance,
    required String status,
    required String date,
    required String method,
    String? buildingName,
    required String flatNumber,
    required String tenantName,
    int? tenantId,
    String? recipientPhone,
  }) {
    final first = payments.isNotEmpty ? payments.first : null;
    final ids = payments.map((p) => p.id).whereType<int>().toList();
    String? ref;
    if (ids.length == 1) {
      ref = '#${ids.first}';
    } else if (ids.length > 1) {
      ref = '#${ids.first}–#${ids.last}';
    }

    final allocations = payments.length > 1
        ? payments
              .map(
                (p) => ReceiptAllocationItem(
                  periodLabel: formatPeriod(p.month, p.year),
                  originalRent: p.monthlyRent ?? (p.amount + p.discount),
                  discount: p.discount,
                  netPayable: p.amount,
                  amountPaid: p.rentCash,
                  balance: p.balance,
                ),
              )
              .toList()
        : const <ReceiptAllocationItem>[];

    return ReceiptData(
      receiptId: first?.id,
      receiptRef: ref,
      buildingName: (buildingName != null && buildingName.isNotEmpty)
          ? buildingName
          : first?.buildingName,
      flatNumber: flatNumber,
      tenantName: tenantName,
      periodLabel: periodLabel,
      paymentDate: date,
      paymentMethod: method,
      originalRent: originalTotal,
      discount: discount,
      netPayable: netPayable,
      amountPaid: amountPaid,
      balance: balance,
      status: statusLabelFromCode(status),
      tenantId: tenantId,
      recipientPhone: recipientPhone,
      allocations: allocations,
    );
  }

  /// Builds receipt data from a monthly report row, preferring a matching
  /// persisted [RentPayment] when available for exact receipt reference.
  factory ReceiptData.fromReportRow(
    Map<String, dynamic> row, {
    required int month,
    required int year,
    List<RentPayment> leasePayments = const [],
  }) {
    final matching = leasePayments
        .where((p) => p.month == month && p.year == year)
        .toList()
      ..sort((a, b) => (b.id ?? 0).compareTo(a.id ?? 0));
    final latestForMonth = matching.isNotEmpty ? matching.first : null;

    final monthlyRent = (row['monthlyRent'] as num?)?.toDouble() ?? 0;
    final discount = (row['discount'] as num?)?.toDouble() ?? 0;
    final allocated = (row['allocatedAmount'] as num?)?.toDouble() ?? 0;
    final netPayable = (monthlyRent - discount).clamp(0.0, monthlyRent).toDouble();
    final remaining =
        (row['outstanding'] as num?)?.toDouble() ??
        (netPayable - allocated).clamp(0.0, double.infinity).toDouble();
    final rawStatus = row['status']?.toString() ?? 'paid';

    return ReceiptData(
      receiptId: latestForMonth?.id,
      receiptRef: latestForMonth?.id != null ? '#${latestForMonth!.id}' : null,
      buildingName: row['buildingName']?.toString(),
      flatNumber: row['flatNumber']?.toString() ?? '-',
      tenantName: row['tenantName']?.toString() ?? 'Tenant',
      periodLabel: formatPeriod(month, year),
      paymentDate:
          row['paymentDate']?.toString() ??
          latestForMonth?.paymentDate ??
          DateTime.now().toIso8601String().split('T')[0],
      paymentMethod:
          row['paymentMethod']?.toString() ??
          latestForMonth?.paymentMethod ??
          'Recorded',
      originalRent: monthlyRent,
      discount: discount,
      netPayable: netPayable,
      amountPaid:(row['cashReceived'] as num?)?.toDouble()??matching.fold<double>(0,(s,p)=>s+p.amountPaid),
      appliedCredit:(row['creditApplied'] as num?)?.toDouble()??0,
      advanceCreated:(row['advanceCreated'] as num?)?.toDouble()??matching.fold<double>(0,(s,p)=>s+p.advance),
      balance: remaining,
      status: statusLabelFromCode(
        rawStatus,
        settled: latestForMonth?.settled ?? false,
      ),
      tenantId: row['tenantId'] as int?,
      recipientPhone: row['tenantPhone']?.toString(),
    );
  }
}

/// Clean, branded, print-quality receipt widget rendered on screen and captured
/// as a high-resolution PNG for sharing and saving.
///
/// Contains no interactive buttons or dialog chrome.
class RentReceiptWidget extends StatelessWidget {
  final ReceiptData data;
  final double? width;

  const RentReceiptWidget({
    super.key,
    required this.data,
    this.width,
  });

  static String _money(double value) => '₹${moneyInput(value)}';

  Color _statusColor(String status) {
    switch (status.toLowerCase()) {
      case 'paid':
      case 'settled':
        return AppTheme.success;
      case 'advance paid':
        return AppTheme.info;
      case 'partial':
        return AppTheme.warning;
      default:
        return AppTheme.danger;
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final resolvedWidth = width ?? (screenWidth - 96.0).clamp(260.0, 360.0);
    final compact = resolvedWidth < 310;
    final pad = compact ? 14.0 : 18.0;
    final statusColor = _statusColor(data.status);

    return Container(
      width: resolvedWidth,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(color: AppTheme.lavenderBorder, width: 1.4),
        boxShadow: [
          BoxShadow(
            color: AppTheme.primaryDark.withValues(alpha: 0.06),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top blue-violet brand bar
          Container(
            height: 5,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [AppTheme.primaryDark, AppTheme.primary],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.all(pad),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header: Brand Logo + Receipt label & ref
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: BrandLogo(
                          variant: BrandLogoVariant.receipt,
                          height: 30,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        const Text(
                          'RENT RECEIPT',
                          style: TextStyle(
                            fontFamily: AppTheme.fontFamily,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.1,
                            color: AppTheme.primary,
                          ),
                        ),
                        if (data.receiptRef != null &&
                            data.receiptRef!.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            data.receiptRef!,
                            style: const TextStyle(
                              fontFamily: AppTheme.fontFamily,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Hero Amount Received + Status Pill
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? 12 : 16,
                    vertical: compact ? 12 : 14,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.lavender.withValues(alpha: 0.42),
                    borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                    border: Border.all(color: AppTheme.lavenderBorder),
                  ),
                  child: Column(
                    children: [
                      const Text(
                        'AMOUNT RECEIVED',
                        style: TextStyle(
                          fontFamily: AppTheme.fontFamily,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.0,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          _money(data.amountPaid),
                          style: AppTheme.moneyStyle(
                            fontSize: compact ? 24 : 28,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.primaryDark,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: statusColor.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: statusColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              data.status.toUpperCase(),
                              style: TextStyle(
                                fontFamily: AppTheme.fontFamily,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.6,
                                color: statusColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 14),
                const Divider(height: 1, color: AppTheme.border),
                const SizedBox(height: 10),

                // Tenant & Property Metadata
                _detailRow('Tenant', data.tenantName),
                if (data.buildingName != null &&
                    data.buildingName!.trim().isNotEmpty)
                  _detailRow('Building', data.buildingName!.trim()),
                _detailRow('Flat No', data.flatNumber),
                _detailRow('Rent Period', data.periodLabel),
                _detailRow(
                  'Payment Date',
                  DateFormatters.formatDate(data.paymentDate),
                ),
                _detailRow('Method', data.paymentMethod),

                const SizedBox(height: 10),
                const Divider(height: 1, color: AppTheme.border),
                const SizedBox(height: 10),

                // Financial Breakdown
                _detailRow(
                  'Original Rent',
                  _money(data.originalRent),
                  isMoney: true,
                ),
                if (data.discount > 0.005)
                  _detailRow(
                    'Discount',
                    '-${_money(data.discount)}',
                    isMoney: true,
                    valueColor: AppTheme.info,
                  ),
                _detailRow(
                  'Net Payable',
                  _money(data.netPayable),
                  isMoney: true,
                ),
                _detailRow(
                  'Amount Received',
                  _money(data.amountPaid),
                  isMoney: true,
                  boldLabel: true,
                  valueColor: AppTheme.primaryDark,
                ),
                if (data.appliedCredit>0.005)
                  _detailRow('Prior credit applied',_money(data.appliedCredit),isMoney:true),
                if(data.advance>0.005)
                  _detailRow('Rent settled by cash',_money(data.amountPaid-data.advance),isMoney:true),
                if (data.balance > 0.005)
                  _detailRow(
                    'Remaining Balance',
                    _money(data.balance),
                    isMoney: true,
                    valueColor: AppTheme.danger,
                  ),
                if (data.advance > 0.005)
                  _detailRow(
                    'Advance Payment',
                    _money(data.advance),
                    isMoney: true,
                    valueColor: AppTheme.info,
                  ),

                // Multi-month allocation breakdown
                if (data.allocations.length > 1) ...[
                  const SizedBox(height: 10),
                  const Divider(height: 1, color: AppTheme.border),
                  const SizedBox(height: 10),
                  const Text(
                    'ALLOCATION BREAKDOWN',
                    style: TextStyle(
                      fontFamily: AppTheme.fontFamily,
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.9,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  ...data.allocations.map(
                    (a) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              a.discount > 0.005
                                  ? '${a.periodLabel} (Disc -${_money(a.discount)})'
                                  : a.periodLabel,
                              style: const TextStyle(
                                fontFamily: AppTheme.fontFamily,
                                fontSize: 11.5,
                                color: AppTheme.textSecondary,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _money(a.amountPaid),
                            style: AppTheme.moneyStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],

                const SizedBox(height: 12),
                const Divider(height: 1, color: AppTheme.border),
                const SizedBox(height: 10),

                // Clean footer
                const Text(
                  'Thank you for your payment',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: AppTheme.fontFamily,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 2),
                const Text(
                  'Flat Rent Manager',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: AppTheme.fontFamily,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.primary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _detailRow(
    String label,
    String value, {
    bool isMoney = false,
    bool boldLabel = false,
    Color? valueColor,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 5,
            child: Text(
              label,
              style: TextStyle(
                fontFamily: AppTheme.fontFamily,
                fontSize: 12.5,
                color: boldLabel ? AppTheme.textPrimary : AppTheme.textSecondary,
                fontWeight: boldLabel ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 6,
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: isMoney
                  ? AppTheme.moneyStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: valueColor ?? AppTheme.textPrimary,
                    )
                  : TextStyle(
                      fontFamily: AppTheme.fontFamily,
                      fontSize: 12.5,
                      color: valueColor ?? AppTheme.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
