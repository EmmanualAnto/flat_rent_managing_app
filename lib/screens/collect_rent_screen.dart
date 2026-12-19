import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:provider/provider.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:whatsapp_share_plus/whatsapp_share_plus.dart';
import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../theme.dart';
import '../responsive.dart';
import '../utils/rent_calculator.dart';
import '../widgets/app_loading.dart';
import '../widgets/brand_logo.dart';
import '../widgets/loading_button.dart';

enum CollectionScope { totalOutstanding, selectedMonth }

class CollectRentScreen extends StatefulWidget {
  final int? leaseId;
  final String? tenantName;
  final String? flatNo;
  final double? amount;
  final bool collectTotalPending;
  const CollectRentScreen({
    super.key,
    this.leaseId,
    this.tenantName,
    this.flatNo,
    this.amount,
    this.collectTotalPending = false,
  });

  @override
  State<CollectRentScreen> createState() => _CollectRentScreenState();
}

class _CollectRentScreenState extends State<CollectRentScreen> {
  int? _buildingId;
  int? _flatId;
  int? _leaseId;
  Lease? _lease;
  final _amountCtrl = TextEditingController();
  final _discountCtrl = TextEditingController();
  final _dateCtrl = TextEditingController();
  String _method = 'Cash';
  String _date = DateTime.now().toIso8601String().split('T')[0];
  int _payMonth = DateTime.now().month;
  int _payYear = DateTime.now().year;
  CollectionScope _scope = CollectionScope.selectedMonth;
  bool _submitting = false;
  bool _showingReceipt = false;
  bool _receiptFailed = false;
  bool _amountManuallyEdited = false;
  List<RentPayment> _recordedPayments = const [];
  String? _recordedPeriodLabel;
  double? _recordedOriginalTotal;
  double? _recordedNetPayable;
  double? _recordedAmountPaid;
  double? _recordedDiscount;
  double? _recordedBalance;
  String? _recordedStatus;

  static const _monthNames = [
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

  @override
  void initState() {
    super.initState();
    if (widget.leaseId != null) {
      final p = context.read<AppProvider>();
      _leaseId = widget.leaseId;
      var l = p.leases.firstWhere(
        (x) => x.id == _leaseId,
        orElse: () =>
            Lease(tenantId: 0, flatId: 0, leaseStart: '', leaseEnd: ''),
      );
      if (l.id != null) {
        final tenant = p.getTenant(l.tenantId);
        final flat = p.getFlat(l.flatId);
        final building = flat != null ? p.getBuilding(flat.buildingId) : null;
        l = l.copyWith(
          tenantName: (l.tenantName?.isNotEmpty == true)
              ? l.tenantName
              : tenant?.name,
          tenantPhone: (l.tenantPhone?.isNotEmpty == true)
              ? l.tenantPhone
              : tenant?.phone,
          flatNumber: (l.flatNumber?.isNotEmpty == true)
              ? l.flatNumber
              : flat?.flatNumber,
          buildingId: l.buildingId ?? flat?.buildingId ?? building?.id,
          buildingName: (l.buildingName?.isNotEmpty == true)
              ? l.buildingName
              : (building?.buildingName ?? flat?.buildingName),
        );
      }
      _lease = l;
      _flatId = l.flatId;
      final flat = p.getFlat(l.flatId);
      if (flat != null) _buildingId = flat.buildingId;
      if (l.id != null && l.leaseStart.isNotEmpty) {
        final now = DateTime.now();
        final startParts = l.leaseStart.split('-');
        final startMonth = startParts.length >= 2
            ? int.tryParse(startParts[1]) ?? 1
            : 1;
        final startYear = startParts.length >= 3
            ? int.tryParse(startParts[0]) ?? now.year
            : now.year;
        final oldestPending = _findOldestPendingMonth(
          p,
          l,
          startMonth,
          startYear,
        );
        _payMonth = oldestPending.month;
        _payYear = oldestPending.year;
      }
      if (l.id != null && widget.collectTotalPending) {
        final multi = _multiPreviewFor(p, l);
        if (multi.totalOutstanding > 0) {
          _scope = CollectionScope.totalOutstanding;
        }
      }
      if (widget.amount != null) {
        _amountManuallyEdited = true;
        _amountCtrl.text = widget.amount!.toStringAsFixed(0);
      } else if (l.id != null) {
        _syncSuggestedAmount(p, force: true);
      }
    }
    _syncDateToPeriod();
  }

  MultiPeriodCollectionPreview _multiPreviewFor(AppProvider p, Lease lease) {
    final leasePayments = lease.id != null
        ? p.getPaymentsByLease(lease.id!)
        : const <RentPayment>[];
    final rawDiscount = double.tryParse(_discountCtrl.text.trim()) ?? 0;
    final rawPaid = double.tryParse(_amountCtrl.text.trim()) ?? 0;
    return RentCalculator.previewTotalOutstanding(
      lease: lease,
      monthlyRent: p.rentFor(lease),
      leasePayments: leasePayments,
      enteredDiscount: rawDiscount < 0 ? 0 : rawDiscount,
      enteredPaid: rawPaid,
    );
  }

  CollectionPreview _previewFor(AppProvider p, Lease lease) {
    final leasePayments = lease.id != null
        ? p.getPaymentsByLease(lease.id!)
        : const <RentPayment>[];
    final rawDiscount = double.tryParse(_discountCtrl.text.trim()) ?? 0;
    final rawPaid = double.tryParse(_amountCtrl.text.trim()) ?? 0;
    return RentCalculator.previewCollection(
      lease: lease,
      monthlyRent: p.rentFor(lease),
      leasePayments: leasePayments,
      payMonth: _payMonth,
      payYear: _payYear,
      enteredDiscount: rawDiscount,
      enteredPaid: rawPaid,
    );
  }

  void _syncSuggestedAmount(AppProvider p, {bool force = false}) {
    if (_lease == null || _lease!.id == null) return;
    if (_amountManuallyEdited && !force) return;
    if (force) _amountManuallyEdited = false;
    if (_scope == CollectionScope.totalOutstanding) {
      final multi = _multiPreviewFor(p, _lease!);
      if (multi.totalOutstanding > 0) {
        _amountCtrl.text = multi.netPayable.toStringAsFixed(0);
        return;
      }
    }
    final preview = _previewFor(p, _lease!);
    _amountCtrl.text = preview.remainingPayableBeforeEntry.toStringAsFixed(0);
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _discountCtrl.dispose();
    _dateCtrl.dispose();
    super.dispose();
  }

  /// The payment date follows the period being paid for, so collecting an old
  /// month does not stamp today's date on the receipt.
  void _syncDateToPeriod() {
    final now = DateTime.now();
    final lastDay = DateTime(_payYear, _payMonth + 1, 0).day;
    final day = (_payYear == now.year && _payMonth == now.month)
        ? now.day
        : now.day.clamp(1, lastDay);
    _date =
        '${_payYear.toString().padLeft(4, '0')}-${_payMonth.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
    _dateCtrl.text = _date;
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
    );
    if (d != null) {
      setState(() {
        _date =
            '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
        _dateCtrl.text = _date;
      });
    }
  }

  void _onFlatSelected() {
    final p = context.read<AppProvider>();
    var activeLease = p.leases.firstWhere(
      (l) => l.flatId == _flatId && l.moveOutDate == null,
      orElse: () => Lease(tenantId: 0, flatId: 0, leaseStart: '', leaseEnd: ''),
    );
    if (activeLease.id == null) {
      setState(() {
        _leaseId = null;
        _lease = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No active lease for this flat'),
          backgroundColor: AppTheme.danger,
        ),
      );
      return;
    }
    // Fill in missing details from tenants/flats lists
    if (activeLease.tenantName?.isEmpty != false ||
        activeLease.flatNumber?.isEmpty != false ||
        activeLease.buildingName?.isEmpty != false) {
      final tenant = p.tenants.firstWhere(
        (t) => t.id == activeLease.tenantId,
        orElse: () => Tenant(name: '', phone: ''),
      );
      final flat = p.flats.firstWhere(
        (f) => f.id == activeLease.flatId,
        orElse: () => Flat(buildingId: 0, flatNumber: ''),
      );
      final building = p.buildings.firstWhere(
        (b) => b.id == flat.buildingId,
        orElse: () => Building(buildingName: ''),
      );
      activeLease = Lease(
        id: activeLease.id,
        tenantId: activeLease.tenantId,
        flatId: activeLease.flatId,
        leaseStart: activeLease.leaseStart,
        leaseEnd: activeLease.leaseEnd,
        monthlyRent: flat.monthlyRent,
        advanceMonths: activeLease.advanceMonths,
        securityDeposit: activeLease.securityDeposit,
        moveOutDate: activeLease.moveOutDate,
        tenantName: tenant.name.isNotEmpty
            ? tenant.name
            : activeLease.tenantName,
        tenantPhone: tenant.phone.isNotEmpty
            ? tenant.phone
            : activeLease.tenantPhone,
        flatNumber: flat.flatNumber.isNotEmpty
            ? flat.flatNumber
            : activeLease.flatNumber,
        buildingName: building.buildingName.isNotEmpty
            ? building.buildingName
            : flat.buildingName,
        buildingId: building.id ?? activeLease.buildingId,
      );
    }
    final now = DateTime.now();
    final leaseStartParts = activeLease.leaseStart.split('-');
    final leaseStartMonth = leaseStartParts.length >= 2
        ? int.tryParse(leaseStartParts[1]) ?? 1
        : 1;
    final leaseStartYear = leaseStartParts.length >= 3
        ? int.tryParse(leaseStartParts[0]) ?? now.year
        : now.year;
    final oldestPending = _findOldestPendingMonth(
      p,
      activeLease,
      leaseStartMonth,
      leaseStartYear,
    );
    setState(() {
      _leaseId = activeLease.id;
      _lease = activeLease;
      _recordedPayments = const [];
      _payMonth = oldestPending.month;
      _payYear = oldestPending.year;
      _scope = CollectionScope.selectedMonth;
      _syncSuggestedAmount(p, force: true);
      _syncDateToPeriod();
    });
  }

  double _monthDue(AppProvider p, Lease lease, int m, int y) {
    final rent = p.rentFor(lease);
    final monthPmts = p.payments.where(
      (pmt) => pmt.leaseId == lease.id && pmt.month == m && pmt.year == y,
    );
    final disc = RentCalculator.monthDiscount(monthPmts, m, y, rent);
    return (rent - disc).clamp(0.0, rent).toDouble();
  }

  ({int month, int year}) _findOldestPendingMonth(
    AppProvider p,
    Lease lease,
    int startMonth,
    int startYear,
  ) {
    final now = DateTime.now();
    final leasePayments = p.payments
        .where((pmt) => pmt.leaseId == lease.id)
        .toList();
    // Money received before the lease began is advance credit.
    double carryForward = leasePayments
        .where(
          (pmt) =>
              pmt.year < startYear ||
              (pmt.year == startYear && pmt.month < startMonth),
        )
        .fold<double>(0, (s, pmt) => s + pmt.amountPaid);
    final totalMonths =
        ((now.year - startYear) * 12) + (now.month - startMonth) + 1;
    for (int i = 0; i < totalMonths; i++) {
      final m = ((startMonth + i - 1) % 12) + 1;
      final y = startYear + ((startMonth + i - 1) ~/ 12);
      final monthTotal = leasePayments
          .where((pmt) => pmt.month == m && pmt.year == y)
          .fold<double>(0, (s, pmt) => s + pmt.amountPaid);
      final available = monthTotal + carryForward;
      final monthDue = _monthDue(p, lease, m, y);
      if (available + 0.5 < monthDue) return (month: m, year: y);
      carryForward = available - monthDue;
    }
    // Everything up to now is covered — default to the next period (or the
    // lease start if it has not begun yet).
    final next = DateTime(now.year, now.month + 1);
    final start = DateTime(startYear, startMonth);
    final candidate = start.isAfter(next) ? start : next;
    return (month: candidate.month, year: candidate.year);
  }

  Future<void> _save() async {
    if (_submitting || _showingReceipt) return;
    if (_recordedPayments.isNotEmpty) {
      await _presentReceipt();
      return;
    }
    if (_leaseId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select a flat with active lease')),
      );
      return;
    }
    if (_amountCtrl.text.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Enter amount')));
      return;
    }
    final p = context.read<AppProvider>();
    if (_lease == null || _lease!.id == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Lease error — please reselect the flat'),
          backgroundColor: AppTheme.danger,
        ),
      );
      return;
    }

    final rawPaidText = _amountCtrl.text.trim();
    final amountPaid = double.tryParse(rawPaidText) ?? 0;
    final discountText = _discountCtrl.text.trim();
    final rawDiscount = discountText.isEmpty
        ? 0.0
        : (double.tryParse(discountText) ?? -1);
    final rent = p.rentFor(_lease!);
    final leasePayments = p.getPaymentsByLease(_lease!.id!);

    if (rawDiscount < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Discount cannot be negative'),
          backgroundColor: AppTheme.danger,
        ),
      );
      return;
    }

    if (_scope == CollectionScope.totalOutstanding) {
      final multi = RentCalculator.previewTotalOutstanding(
        lease: _lease!,
        monthlyRent: rent,
        leasePayments: leasePayments,
        enteredDiscount: rawDiscount,
        enteredPaid: amountPaid,
      );
      if (rawDiscount > multi.totalOutstanding) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Discount cannot exceed total outstanding (₹${multi.totalOutstanding.toStringAsFixed(0)})',
            ),
            backgroundColor: AppTheme.danger,
          ),
        );
        return;
      }
      if (amountPaid < 0 || (amountPaid == 0 && multi.netPayable > 0)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Enter a valid amount'),
            backgroundColor: AppTheme.danger,
          ),
        );
        return;
      }

      if (_recordedPayments.isEmpty) {
        final activeAllocations = multi.allocations
            .where((a) => a.allocatedPaid > 0 || a.newDiscount > 0)
            .toList();
        final batch = <RentPayment>[];
        if (activeAllocations.isEmpty) {
          batch.add(
            RentPayment(
              leaseId: _leaseId!,
              month: _payMonth,
              year: _payYear,
              amount: 0,
              amountPaid: amountPaid,
              balance: -amountPaid,
              paymentDate: _date,
              paymentMethod: _method,
              status: 'paid',
              settled: false,
              discount: 0,
              monthlyRent: rent,
              tenantId: _lease!.tenantId,
              flatId: _lease!.flatId,
              buildingId: _lease!.buildingId,
              tenantName: _lease!.tenantName,
              flatNumber: _lease!.flatNumber,
              buildingName: _lease!.buildingName,
            ),
          );
        } else {
          for (int i = 0; i < activeAllocations.length; i++) {
            final a = activeAllocations[i];
            final isLast = i == activeAllocations.length - 1;
            final extraAdvance = isLast ? multi.genuineAdvance : 0.0;
            final paidForRow = a.allocatedPaid + extraAdvance;
            final rowBalance = a.netPayable - paidForRow;
            final rowStatus = paidForRow >= a.netPayable
                ? 'paid'
                : (paidForRow > 0 ? 'partial' : 'not_paid');
            final rowSettled =
                (a.previousDiscount + a.newDiscount) > 0 &&
                paidForRow >= a.netPayable;
            batch.add(
              RentPayment(
                leaseId: _leaseId!,
                month: a.month,
                year: a.year,
                amount: a.netPayable,
                amountPaid: paidForRow,
                balance: rowBalance,
                paymentDate: _date,
                paymentMethod: _method,
                status: rowStatus,
                settled: rowSettled,
                discount: a.newDiscount,
                monthlyRent: rent,
                tenantId: _lease!.tenantId,
                flatId: _lease!.flatId,
                buildingId: _lease!.buildingId,
                tenantName: _lease!.tenantName,
                flatNumber: _lease!.flatNumber,
                buildingName: _lease!.buildingName,
              ),
            );
          }
        }

        setState(() => _submitting = true);
        try {
          final saved = await p.addPaymentsBatch(batch);
          _recordedPayments = saved;
          _recordedOriginalTotal = multi.totalOutstanding;
          _recordedNetPayable = multi.netPayable;
          _recordedAmountPaid = amountPaid;
          _recordedDiscount = rawDiscount;
          _recordedBalance = multi.remainingOutstanding > 0
              ? multi.remainingOutstanding
              : -multi.genuineAdvance;
          _recordedStatus = multi.remainingOutstanding > 0
              ? 'partial'
              : (rawDiscount > 0 ? 'settled' : 'paid');
          if (activeAllocations.length == 1) {
            final only = activeAllocations.first;
            _recordedPeriodLabel = '${only.month}/${only.year}';
          } else if (activeAllocations.length > 1) {
            final first = activeAllocations.first;
            final last = activeAllocations.last;
            _recordedPeriodLabel =
                '${_monthNames[first.month - 1]} ${first.year} – ${_monthNames[last.month - 1]} ${last.year} (${activeAllocations.length} mo)';
          } else {
            _recordedPeriodLabel = '$_payMonth/$_payYear';
          }
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(e.toString()),
                backgroundColor: AppTheme.danger,
              ),
            );
          }
          return;
        } finally {
          if (mounted) setState(() => _submitting = false);
        }
      }
    } else {
      final preview = RentCalculator.previewCollection(
        lease: _lease!,
        monthlyRent: rent,
        leasePayments: leasePayments,
        payMonth: _payMonth,
        payYear: _payYear,
        enteredDiscount: rawDiscount,
        enteredPaid: amountPaid,
      );
      if (rawDiscount > preview.maxNewDiscount) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Discount cannot exceed eligible remaining rent (₹${preview.maxNewDiscount.toStringAsFixed(0)})',
            ),
            backgroundColor: AppTheme.danger,
          ),
        );
        return;
      }
      if (amountPaid < 0 ||
          (amountPaid == 0 && preview.remainingPayableBeforeEntry > 0)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Enter a valid amount'),
            backgroundColor: AppTheme.danger,
          ),
        );
        return;
      }

      final netPayable = preview.remainingPayableBeforeEntry;
      final balance = netPayable - amountPaid;
      final status = amountPaid >= netPayable
          ? 'paid'
          : (amountPaid > 0 ? 'partial' : 'not_paid');
      final isSettled =
          (preview.previousDiscount + rawDiscount) > 0 &&
          amountPaid >= netPayable;

      // If this form submission already persisted a payment (for example before
      // a receipt presentation failure), never record a duplicate transaction.
      if (_recordedPayments.isEmpty) {
        setState(() => _submitting = true);
        try {
          final saved = await p.addPayment(
            RentPayment(
              leaseId: _leaseId!,
              month: _payMonth,
              year: _payYear,
              amount: netPayable,
              amountPaid: amountPaid,
              balance: balance,
              paymentDate: _date,
              paymentMethod: _method,
              status: status,
              settled: isSettled,
              discount: rawDiscount,
              monthlyRent: rent,
              tenantId: _lease!.tenantId,
              flatId: _lease!.flatId,
              buildingId: _lease!.buildingId,
              tenantName: _lease!.tenantName,
              flatNumber: _lease!.flatNumber,
              buildingName: _lease!.buildingName,
            ),
          );
          _recordedPayments = [saved];
          _recordedPeriodLabel = '$_payMonth/$_payYear';
          _recordedOriginalTotal = rent;
          _recordedNetPayable = netPayable;
          _recordedAmountPaid = amountPaid;
          _recordedDiscount = rawDiscount;
          _recordedBalance = saved.balance;
          _recordedStatus = isSettled ? 'settled' : status;
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Could not record payment — please try again'),
                backgroundColor: AppTheme.danger,
              ),
            );
          }
          return;
        } finally {
          if (mounted) setState(() => _submitting = false);
        }
      }
    }

    if (!mounted) return;
    await _presentReceipt();
  }

  Future<void> _presentReceipt() async {
    if (!mounted || _showingReceipt || _recordedPayments.isEmpty) return;
    final p = context.read<AppProvider>();
    final recorded = _recordedPayments.first;

    setState(() {
      _showingReceipt = true;
      _receiptFailed = false;
    });

    if (!p.isOnline) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Payment recorded offline — queued for sync'),
          backgroundColor: AppTheme.warning,
        ),
      );
    }

    try {
      await _showReceipt(
        recorded,
        _recordedAmountPaid ?? recorded.amountPaid,
        _recordedStatus ?? (recorded.settled ? 'settled' : recorded.status),
        _recordedDiscount ?? recorded.discount,
        _recordedOriginalTotal ?? (recorded.monthlyRent ?? recorded.amount),
        _recordedNetPayable ?? recorded.amount,
        _recordedBalance ?? recorded.balance,
        _recordedPeriodLabel ?? '${recorded.month}/${recorded.year}',
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _showingReceipt = false;
          _receiptFailed = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Payment saved, but receipt preview could not be opened',
            ),
            backgroundColor: AppTheme.warning,
          ),
        );
      }
      return;
    }

    if (!mounted) return;
    setState(() => _showingReceipt = false);
    Navigator.pop(context, true);
  }

  Future<void> _showReceipt(
    RentPayment saved,
    double amountPaid,
    String status,
    double discount,
    double originalTotal,
    double netPayable,
    double balance,
    String periodLabel,
  ) {
    final rKey = GlobalKey();
    final p = context.read<AppProvider>();
    bool sharingReceipt = false;
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('Payment Receipt'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!p.isOnline)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.warning.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                      border: Border.all(
                        color: AppTheme.warning.withValues(alpha: 0.3),
                      ),
                    ),
                    child: const Text(
                      'Saved offline — will sync automatically when connected.',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                RepaintBoundary(
                  key: rKey,
                  child: _ReceiptWidget(
                    receiptId: saved.id,
                    buildingName: saved.buildingName ?? _lease?.buildingName,
                    flatNumber:
                        saved.flatNumber ??
                        _lease?.flatNumber ??
                        widget.flatNo ??
                        '-',
                    tenantName:
                        saved.tenantName ??
                        _lease?.tenantName ??
                        widget.tenantName ??
                        'Tenant',
                    periodLabel: periodLabel,
                    monthlyRent: originalTotal,
                    netPayable: netPayable,
                    amountPaid: amountPaid,
                    discount: discount,
                    balance: balance,
                    status: status == 'paid'
                        ? 'Paid'
                        : (status == 'settled'
                              ? 'Settled'
                              : (status == 'partial' ? 'Partial' : 'Unpaid')),
                    date: _date,
                    method: _method,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: sharingReceipt ? null : () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
            LoadingButton(
              label: 'Share Receipt',
              loadingLabel: 'Generating receipt...',
              icon: Icons.share,
              backgroundColor: AppTheme.accent,
              expanded: false,
              height: 46,
              busy: sharingReceipt,
              onPressed: () async {
                final t = _lease;
                if (t == null) return;
                setDlg(() => sharingReceipt = true);
                final name = saved.tenantName ?? t.tenantName ?? 'Tenant';
                final monthYear = '$_payMonth/$_payYear';
                final tenant = p.tenants.firstWhere(
                  (x) => x.id == t.tenantId,
                  orElse: () => Tenant(name: name, phone: ''),
                );
                final phone = tenant.phone;
                try {
                  final boundary =
                      rKey.currentContext?.findRenderObject()
                          as RenderRepaintBoundary?;
                  if (boundary != null) {
                    final image = await boundary.toImage(pixelRatio: 3);
                    final byteData = await image.toByteData(
                      format: ui.ImageByteFormat.png,
                    );
                    if (byteData != null) {
                      final bytes = byteData.buffer.asUint8List();
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (kIsWeb || phone.isEmpty) {
                        await Share.shareXFiles([
                          XFile.fromData(
                            bytes,
                            mimeType: 'image/png',
                            name: 'rent_receipt_$monthYear.png',
                          ),
                        ], text: 'Rent Receipt for $name — $monthYear');
                      } else {
                        final dir = await getTemporaryDirectory();
                        final file = File(
                          '${dir.path}/receipt_${DateTime.now().millisecondsSinceEpoch}.png',
                        );
                        await file.writeAsBytes(bytes);
                        try {
                          await WhatsappSharePlus.shareImageToWhatsapp(
                            imagePath: file.path,
                            text: 'Rent Receipt for $name — $monthYear',
                            phone: phone,
                          );
                        } catch (_) {
                          await Share.shareXFiles([
                            XFile(file.path),
                          ], text: 'Rent Receipt for $name — $monthYear');
                        }
                      }
                      return;
                    }
                  }
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Could not generate receipt image'),
                        backgroundColor: AppTheme.danger,
                      ),
                    );
                  }
                } catch (_) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Failed to share receipt'),
                        backgroundColor: AppTheme.danger,
                      ),
                    );
                  }
                } finally {
                  if (ctx.mounted) setDlg(() => sharingReceipt = false);
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final hasOccupiedFlats = p.flats.any((f) => f.status == 'occupied');
    final selectedLease = (_lease != null && _lease!.id != null)
        ? _lease!
        : null;
    final dues = selectedLease != null
        ? p.computeLeaseDues(selectedLease)
        : null;
    final preview = selectedLease != null
        ? _previewFor(p, selectedLease)
        : null;
    final multiPreview = selectedLease != null
        ? _multiPreviewFor(p, selectedLease)
        : null;
    final isTotalScope =
        _scope == CollectionScope.totalOutstanding &&
        multiPreview != null &&
        multiPreview.totalOutstanding > 0;
    final rentAmount = preview?.originalRent ?? 0.0;
    final enteredDiscountRaw = double.tryParse(_discountCtrl.text.trim()) ?? 0;
    final maxDiscountAllowed = isTotalScope
        ? multiPreview.totalOutstanding
        : (preview?.maxNewDiscount ?? 0.0);
    final discountInvalid =
        selectedLease != null &&
        (_discountCtrl.text.trim().isNotEmpty &&
            ((double.tryParse(_discountCtrl.text.trim()) ?? -1) < 0 ||
                enteredDiscountRaw > maxDiscountAllowed));

    return Scaffold(
      appBar: AppBar(title: const Text('Collect Rent')),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          child: R.constrain(
            context,
            child: LayoutBuilder(
              builder: (_, constraints) {
                final twoCol = constraints.maxWidth >= 860;
                final emptyBanner =
                    (widget.leaseId == null && !hasOccupiedFlats)
                    ? (p.loading && p.flats.isEmpty
                        ? Container(
                            margin: const EdgeInsets.only(bottom: 14),
                            alignment: Alignment.centerLeft,
                            child: const InlineLoadingPill(
                              message: 'Loading occupied flats...',
                            ),
                          )
                        : Container(
                            margin: const EdgeInsets.only(bottom: 14),
                            decoration: AppTheme.cardDecoration(
                              radius: AppTheme.radiusLg,
                            ),
                            padding: const EdgeInsets.all(16),
                            child: const Row(
                              children: [
                                Icon(Icons.info_outline, color: AppTheme.warning),
                                SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'No occupied flats available. Move a tenant into a vacant flat first.',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ))
                    : null;

                final propertyCard = (widget.leaseId == null)
                    ? Container(
                        margin: const EdgeInsets.only(bottom: 14),
                        decoration: AppTheme.cardDecoration(
                          radius: AppTheme.radiusLg,
                        ),
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AppTheme.sectionHeader(
                              'Select Property & Flat',
                              icon: Icons.home_work_outlined,
                            ),
                            DropdownButtonFormField<int>(
                              initialValue: _buildingId,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Building',
                                prefixIcon: Icon(Icons.business),
                              ),
                              items: p.buildings
                                  .map(
                                    (b) => DropdownMenuItem(
                                      value: b.id,
                                      child: Text(
                                        b.buildingName,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) => setState(() {
                                _buildingId = v;
                                _flatId = null;
                                _leaseId = null;
                                _lease = null;
                                _amountCtrl.clear();
                              }),
                            ),
                            const SizedBox(height: 12),
                            DropdownButtonFormField<int>(
                              initialValue: _flatId,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Occupied Flat *',
                                prefixIcon: Icon(Icons.home),
                              ),
                              items: p.flats
                                  .where(
                                    (f) =>
                                        f.buildingId == _buildingId &&
                                        f.status == 'occupied',
                                  )
                                  .map((f) {
                                    final activeLease = p.leases.firstWhere(
                                      (l) =>
                                          l.flatId == f.id &&
                                          l.moveOutDate == null,
                                      orElse: () => Lease(
                                        tenantId: 0,
                                        flatId: 0,
                                        leaseStart: '',
                                        leaseEnd: '',
                                      ),
                                    );
                                    final tenantName =
                                        activeLease.tenantName?.isNotEmpty ==
                                            true
                                        ? activeLease.tenantName!
                                        : (p
                                                  .getTenant(
                                                    activeLease.tenantId,
                                                  )
                                                  ?.name ??
                                              '');
                                    return DropdownMenuItem(
                                      value: f.id,
                                      child: Text(
                                        tenantName.isNotEmpty
                                            ? '${f.flatNumber} — $tenantName'
                                            : f.flatNumber,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    );
                                  })
                                  .toList(),
                              onChanged: (v) {
                                setState(() => _flatId = v);
                                WidgetsBinding.instance.addPostFrameCallback(
                                  (_) => _onFlatSelected(),
                                );
                              },
                            ),
                          ],
                        ),
                      )
                    : null;

                final summaryCard = (selectedLease != null)
                    ? Container(
                        margin: const EdgeInsets.only(bottom: 14),
                        decoration: AppTheme.cardDecoration(
                          radius: AppTheme.radiusLg,
                        ),
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AppTheme.sectionHeader(
                              'Tenant & Rent Summary',
                              icon: Icons.person_outline,
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: AppTheme.insetDecoration(
                                radius: AppTheme.radiusMd,
                              ),
                              child: Column(
                                children: [
                                  if (selectedLease.buildingName?.isNotEmpty ==
                                      true)
                                    _row(
                                      'Building',
                                      selectedLease.buildingName!,
                                    ),
                                  _row('Flat', selectedLease.flatNumber ?? '-'),
                                  _row(
                                    'Tenant',
                                    selectedLease.tenantName ?? '-',
                                  ),
                                  _row(
                                    'Monthly Rent',
                                    '₹${rentAmount.toStringAsFixed(0)}/mo',
                                    isMoney: true,
                                  ),
                                  _row(
                                    'Collection Scope',
                                    isTotalScope
                                        ? 'Total Pending (${multiPreview.unpaidPeriodCount} mo)'
                                        : '${_monthNames[_payMonth - 1]} $_payYear',
                                  ),
                                  if (!isTotalScope &&
                                      preview != null &&
                                      preview.alreadyPaid > 0)
                                    _row(
                                      'Already Recorded (${_monthNames[_payMonth - 1]})',
                                      '₹${preview.alreadyPaid.toStringAsFixed(0)}',
                                      isMoney: true,
                                      valueColor: AppTheme.info,
                                    ),
                                  if (dues != null && dues.pendingRent > 0)
                                    _row(
                                      'Total Pending Rent',
                                      '₹${dues.pendingRent.toStringAsFixed(0)}',
                                      isMoney: true,
                                      valueColor: AppTheme.danger,
                                    )
                                  else if (dues != null &&
                                      dues.advanceAmount > 0)
                                    _row(
                                      'Advance Credit',
                                      '₹${dues.advanceAmount.toStringAsFixed(0)}',
                                      isMoney: true,
                                      valueColor: AppTheme.info,
                                    ),
                                ],
                              ),
                            ),
                            if (multiPreview != null &&
                                multiPreview.totalOutstanding > 0) ...[
                              const SizedBox(height: 12),
                              SizedBox(
                                width: double.infinity,
                                child: SegmentedButton<CollectionScope>(
                                  segments: [
                                    ButtonSegment<CollectionScope>(
                                      value: CollectionScope.totalOutstanding,
                                      label: Text(
                                        'Total Pending (₹${multiPreview.totalOutstanding.toStringAsFixed(0)})',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    ButtonSegment<CollectionScope>(
                                      value: CollectionScope.selectedMonth,
                                      label: Text(
                                        'Selected Month',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                  selected: {_scope},
                                  onSelectionChanged: (sel) {
                                    setState(() {
                                      _scope = sel.first;
                                      _syncSuggestedAmount(p, force: true);
                                    });
                                  },
                                ),
                              ),
                            ],
                          ],
                        ),
                      )
                    : null;

                final detailsCard = Container(
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: AppTheme.cardDecoration(
                    radius: AppTheme.radiusLg,
                  ),
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppTheme.sectionHeader(
                        'Payment Details',
                        icon: Icons.payments_outlined,
                      ),
                      if (!isTotalScope) ...[
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final monthField = DropdownButtonFormField<int>(
                              initialValue: _payMonth,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Rent Month',
                                prefixIcon: Icon(Icons.event),
                              ),
                              items: List.generate(12, (i) => i + 1)
                                  .map(
                                    (m) => DropdownMenuItem(
                                      value: m,
                                      child: Text(
                                        _monthNames[m - 1],
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v == null) return;
                                setState(() {
                                  _payMonth = v;
                                  _syncSuggestedAmount(p);
                                  _syncDateToPeriod();
                                });
                              },
                            );
                            final yearField = DropdownButtonFormField<int>(
                              initialValue: _payYear,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Year',
                              ),
                              items: _yearOptions
                                  .map(
                                    (y) => DropdownMenuItem(
                                      value: y,
                                      child: Text(
                                        '$y',
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) {
                                if (v == null) return;
                                setState(() {
                                  _payYear = v;
                                  _syncSuggestedAmount(p);
                                  _syncDateToPeriod();
                                });
                              },
                            );
                            final stackThreshold =
                                MediaQuery.textScalerOf(context).scale(1) > 1.15
                                ? 320.0
                                : 280.0;
                            if (constraints.maxWidth < stackThreshold) {
                              return Column(
                                children: [
                                  monthField,
                                  const SizedBox(height: 12),
                                  yearField,
                                ],
                              );
                            }
                            return Row(
                              children: [
                                Expanded(flex: 3, child: monthField),
                                const SizedBox(width: 10),
                                Expanded(flex: 2, child: yearField),
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                      ],
                      TextFormField(
                        controller: _amountCtrl,
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(
                          labelText: 'Amount Paid (₹) *',
                          prefixIcon: const Icon(Icons.currency_rupee),
                          suffixIcon:
                              (selectedLease != null &&
                                  _amountManuallyEdited &&
                                  ((isTotalScope
                                          ? (multiPreview.amountPaid -
                                                    multiPreview.netPayable)
                                                .abs()
                                          : ((preview?.amountPaid ?? 0) -
                                                    (preview?.remainingPayableBeforeEntry ??
                                                        0))
                                                .abs()) >
                                      0.5))
                              ? TextButton(
                                  onPressed: () => setState(
                                    () => _syncSuggestedAmount(p, force: true),
                                  ),
                                  child: Text(
                                    'Full ₹${(isTotalScope ? multiPreview.netPayable : preview!.remainingPayableBeforeEntry).toStringAsFixed(0)}',
                                  ),
                                )
                              : null,
                        ),
                        keyboardType: TextInputType.number,
                        onChanged: (_) =>
                            setState(() => _amountManuallyEdited = true),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _discountCtrl,
                        textInputAction: TextInputAction.done,
                        decoration: InputDecoration(
                          labelText: 'Discount (₹, optional)',
                          prefixIcon: const Icon(Icons.discount_outlined),
                          helperText: selectedLease != null
                              ? 'Waived from rent (max ₹${maxDiscountAllowed.toStringAsFixed(0)})'
                              : 'Waived from this month\'s rent',
                          errorText: discountInvalid
                              ? 'Must be ₹0 – ₹${maxDiscountAllowed.toStringAsFixed(0)}'
                              : null,
                        ),
                        keyboardType: TextInputType.number,
                        onChanged: (_) =>
                            setState(() => _syncSuggestedAmount(p)),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: _method,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Payment Method',
                          prefixIcon: Icon(Icons.payment),
                        ),
                        items:
                            ['Cash', 'Bank Transfer', 'Cheque', 'UPI', 'Other']
                                .map(
                                  (m) => DropdownMenuItem(
                                    value: m,
                                    child: Text(
                                      m,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                        onChanged: (v) => setState(() => _method = v!),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        readOnly: true,
                        controller: _dateCtrl,
                        onTap: _pickDate,
                        decoration: InputDecoration(
                          labelText: 'Payment Date',
                          prefixIcon: const Icon(Icons.date_range),
                          suffixIcon: IconButton(
                            icon: const Icon(Icons.calendar_month),
                            onPressed: _pickDate,
                          ),
                        ),
                      ),
                    ],
                  ),
                );

                final Widget? breakdownCard = isTotalScope
                    ? Container(
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: AppTheme.cardDecoration(
                          radius: AppTheme.radiusLg,
                        ),
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AppTheme.sectionHeader(
                              'Payment Breakdown',
                              icon: Icons.calculate_outlined,
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: AppTheme.insetDecoration(
                                radius: AppTheme.radiusMd,
                              ),
                              child: Column(
                                children: [
                                  _row(
                                    'Monthly Rent',
                                    '₹${multiPreview.monthlyRent.toStringAsFixed(0)}',
                                    isMoney: true,
                                  ),
                                  _row(
                                    'Total Outstanding (${multiPreview.unpaidPeriodCount} mo)',
                                    '₹${multiPreview.totalOutstanding.toStringAsFixed(0)}',
                                    isMoney: true,
                                  ),
                                  if (multiPreview.existingDiscounts > 0)
                                    _row(
                                      'Existing Discounts',
                                      '-₹${multiPreview.existingDiscounts.toStringAsFixed(0)}',
                                      isMoney: true,
                                      valueColor: AppTheme.info,
                                    ),
                                  if (multiPreview.existingAdvanceCredit > 0)
                                    _row(
                                      'Existing Advance Credit',
                                      '-₹${multiPreview.existingAdvanceCredit.toStringAsFixed(0)}',
                                      isMoney: true,
                                      valueColor: AppTheme.info,
                                    ),
                                  if (multiPreview.newDiscount > 0)
                                    _row(
                                      'Discount',
                                      '-₹${multiPreview.newDiscount.toStringAsFixed(0)}',
                                      isMoney: true,
                                      valueColor: AppTheme.info,
                                    ),
                                  _row(
                                    'Net Payable',
                                    '₹${multiPreview.netPayable.toStringAsFixed(0)}',
                                    isMoney: true,
                                  ),
                                  _row(
                                    'Amount Being Collected',
                                    '₹${multiPreview.amountPaid.toStringAsFixed(0)}',
                                    isMoney: true,
                                    valueColor: AppTheme.success,
                                  ),
                                  if (multiPreview.remainingOutstanding > 0)
                                    _row(
                                      'Remaining Outstanding',
                                      '₹${multiPreview.remainingOutstanding.toStringAsFixed(0)}',
                                      isMoney: true,
                                      valueColor: AppTheme.warning,
                                    ),
                                  if (multiPreview.genuineAdvance > 0)
                                    _row(
                                      'Advance Payment',
                                      '₹${multiPreview.genuineAdvance.toStringAsFixed(0)}',
                                      isMoney: true,
                                      valueColor: AppTheme.info,
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      )
                    : (preview != null
                          ? Container(
                              margin: const EdgeInsets.only(bottom: 16),
                              decoration: AppTheme.cardDecoration(
                                radius: AppTheme.radiusLg,
                              ),
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  AppTheme.sectionHeader(
                                    'Payment Breakdown',
                                    icon: Icons.calculate_outlined,
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    decoration: AppTheme.insetDecoration(
                                      radius: AppTheme.radiusMd,
                                    ),
                                    child: Column(
                                      children: [
                                        _row(
                                          'Monthly Rent',
                                          '₹${preview.originalRent.toStringAsFixed(0)}',
                                          isMoney: true,
                                        ),
                                        if (preview.alreadyPaid > 0)
                                          _row(
                                            'Previously Paid',
                                            '-₹${preview.alreadyPaid.toStringAsFixed(0)}',
                                            isMoney: true,
                                            valueColor: AppTheme.info,
                                          ),
                                        if (preview.previousDiscount > 0)
                                          _row(
                                            'Previous Discount',
                                            '-₹${preview.previousDiscount.toStringAsFixed(0)}',
                                            isMoney: true,
                                            valueColor: AppTheme.info,
                                          ),
                                        if (preview.advanceCreditAvailable > 0)
                                          _row(
                                            'Advance Credit Applied',
                                            '-₹${preview.advanceCreditAvailable.toStringAsFixed(0)}',
                                            isMoney: true,
                                            valueColor: AppTheme.info,
                                          ),
                                        if (preview.discountApplied > 0)
                                          _row(
                                            'Discount',
                                            '-₹${preview.discountApplied.toStringAsFixed(0)}',
                                            isMoney: true,
                                            valueColor: AppTheme.info,
                                          ),
                                        _row(
                                          'Net Payable',
                                          '₹${preview.remainingPayableBeforeEntry.toStringAsFixed(0)}',
                                          isMoney: true,
                                        ),
                                        _row(
                                          'Amount Being Collected',
                                          '₹${preview.amountPaid.toStringAsFixed(0)}',
                                          isMoney: true,
                                          valueColor: AppTheme.success,
                                        ),
                                        if (preview.remainingBalance > 0)
                                          _row(
                                            'Remaining Balance',
                                            '₹${preview.remainingBalance.toStringAsFixed(0)}',
                                            isMoney: true,
                                            valueColor: AppTheme.warning,
                                          ),
                                        if (preview.advancePayment > 0)
                                          _row(
                                            'Advance Payment',
                                            '₹${preview.advancePayment.toStringAsFixed(0)}',
                                            isMoney: true,
                                            valueColor: AppTheme.info,
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (preview.advancePayment > 0 &&
                                      multiPreview != null &&
                                      multiPreview.totalOutstanding >
                                          preview
                                              .remainingPayableBeforeEntry) ...[
                                    const SizedBox(height: 10),
                                    SizedBox(
                                      width: double.infinity,
                                      child: OutlinedButton.icon(
                                        onPressed: () => setState(() {
                                          _scope =
                                              CollectionScope.totalOutstanding;
                                          _amountManuallyEdited = true;
                                        }),
                                        icon: const Icon(
                                          Icons.layers_outlined,
                                          size: 18,
                                        ),
                                        label: Text(
                                          'Allocate across Total Pending (₹${multiPreview.totalOutstanding.toStringAsFixed(0)})',
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            )
                          : null);

                final hasSaved = _recordedPayments.isNotEmpty;
                final submitBtn = LoadingButton(
                  label: hasSaved
                      ? (_receiptFailed ? 'View Receipt' : 'Payment Recorded')
                      : 'Record Payment',
                  loadingLabel: 'Recording payment...',
                  icon: hasSaved
                      ? (_receiptFailed
                          ? Icons.receipt_long_outlined
                          : Icons.check_circle)
                      : Icons.check_circle_outline,
                  backgroundColor: AppTheme.primary,
                  busy: _submitting,
                  manageLoading: false,
                  enabled:
                      !_submitting && !_showingReceipt && (!hasSaved || _receiptFailed),
                  onPressed: hasSaved ? _presentReceipt : _save,
                );

                if (twoCol) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (emptyBanner != null) emptyBanner,
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 6,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (propertyCard != null) propertyCard,
                                detailsCard,
                              ],
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            flex: 5,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (summaryCard != null) summaryCard,
                                if (breakdownCard != null) breakdownCard,
                                submitBtn,
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (emptyBanner != null) emptyBanner,
                    if (propertyCard != null) propertyCard,
                    if (summaryCard != null) summaryCard,
                    detailsCard,
                    if (breakdownCard != null) breakdownCard,
                    submitBtn,
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  List<int> get _yearOptions {
    final now = DateTime.now().year;
    return <int>{for (int y = now - 3; y <= now + 5; y++) y, _payYear}.toList()
      ..sort();
  }

  Widget _row(
    String label,
    String value, {
    Color? valueColor,
    bool isMoney = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 6,
            child: Text(
              label,
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 14,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 5,
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: isMoney
                  ? AppTheme.moneyStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: valueColor ?? AppTheme.textPrimary,
                    )
                  : TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      color: valueColor ?? AppTheme.textPrimary,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReceiptWidget extends StatelessWidget {
  final int? receiptId;
  final String? buildingName;
  final String flatNumber, tenantName, periodLabel, status, date, method;
  final double monthlyRent, netPayable, amountPaid, discount, balance;

  const _ReceiptWidget({
    this.receiptId,
    this.buildingName,
    required this.flatNumber,
    required this.tenantName,
    required this.periodLabel,
    required this.monthlyRent,
    required this.netPayable,
    required this.amountPaid,
    required this.discount,
    required this.balance,
    required this.status,
    required this.date,
    required this.method,
  });

  @override
  Widget build(BuildContext context) {
    // Size from MediaQuery instead of LayoutBuilder because AlertDialog measures
    // intrinsic content width, which LayoutBuilder does not support.
    final screenWidth = MediaQuery.sizeOf(context).width;
    final available = (screenWidth - 136.0).clamp(160.0, 360.0);
    final narrow = screenWidth <= 420;
    return Container(
      width: available,
      padding: EdgeInsets.all(narrow ? 16 : 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(color: AppTheme.primary, width: 1.8),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const BrandLogo(variant: BrandLogoVariant.receipt, height: 36),
          const SizedBox(height: 12),
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: narrow ? 14 : 24,
              vertical: 8,
            ),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [AppTheme.primaryDark, AppTheme.primary],
              ),
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(
              status.toUpperCase(),
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: narrow ? 18 : 22,
                letterSpacing: narrow ? 2 : 4,
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Rent Receipt',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: AppTheme.textPrimary,
            ),
          ),
          const Divider(height: 24),
          if (receiptId != null) _row('Receipt No', '#$receiptId'),
          if (buildingName != null && buildingName!.isNotEmpty)
            _row('Building', buildingName!),
          _row('Flat No', flatNumber),
          _row('Tenant', tenantName),
          _row('Period', periodLabel),
          _row('Original Rent', '₹${monthlyRent.toStringAsFixed(0)}'),
          if (discount > 0)
            _row('Discount', '-₹${discount.toStringAsFixed(0)}'),
          _row('Net Payable', '₹${netPayable.toStringAsFixed(0)}'),
          _row('Amount Paid', '₹${amountPaid.toStringAsFixed(0)}'),
          if (balance > 0)
            _row('Remaining Balance', '₹${balance.toStringAsFixed(0)}'),
          if (balance < 0)
            _row('Advance Payment', '₹${(-balance).toStringAsFixed(0)}'),
          _row('Method', method),
          _row('Date', date),
          const Divider(height: 24),
          const Text(
            'Thank you!',
            style: TextStyle(
              fontSize: 14,
              color: AppTheme.textSecondary,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 5,
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                color: AppTheme.textSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 6,
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(
                fontSize: 13,
                color: AppTheme.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
