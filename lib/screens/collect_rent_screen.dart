import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../services/receipt_service.dart';
import '../services/unsaved_work_guard.dart';
import '../services/whatsapp_helper.dart';
import '../theme.dart';
import '../responsive.dart';
import '../utils/date_formatters.dart';
import '../utils/error_mapper.dart';
import '../utils/rent_calculator.dart';
import '../widgets/app_header_bar.dart';
import '../widgets/app_loading.dart';
import '../widgets/loading_button.dart';
import '../widgets/rent_receipt_widget.dart';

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
  int _paymentCount = 0;
  final _amountCtrl = TextEditingController();
  final _discountCtrl = TextEditingController();
  final _dateCtrl = TextEditingController();
  String _method = 'Cash';
  String _date = indiaNow().toIso8601String().split('T')[0];
  int _payMonth = indiaNow().month;
  int _payYear = indiaNow().year;
  CollectionScope _scope = CollectionScope.selectedMonth;
  bool _submitting = false;
  bool _confirming = false;
  bool _showingReceipt = false;
  bool _receiptFailed = false;
  bool _amountManuallyEdited = false;
  List<RentPayment> _recordedPayments = const [];
  CollectionPreview? _savedPreview;
  MultiPeriodCollectionPreview? _savedMulti;
  String? _recordedPeriodLabel;
  double? _recordedOriginalTotal;
  double? _recordedNetPayable;
  double? _recordedAmountPaid;
  double? _recordedDiscount;
  double? _recordedBalance;
  String? _recordedStatus;
  final _dirtyTracker = DirtyFormTracker();
  String _initAmount = '';
  String _initDiscount = '';

  void _syncDirty() {
    _dirtyTracker.setDirty(
      !_showingReceipt &&
          _recordedPayments.isEmpty &&
          (_amountCtrl.text != _initAmount ||
              _discountCtrl.text != _initDiscount),
    );
  }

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
      if (l.id != null) _paymentCount = p.getPaymentsByLease(l.id!).length;
      _flatId = l.flatId;
      final flat = p.getFlat(l.flatId);
      if (flat != null) _buildingId = flat.buildingId;
      if (l.id != null && l.leaseStart.isNotEmpty) {
        final now = indiaNow();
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
        _amountCtrl.text = moneyInput(widget.amount!);
      } else if (l.id != null) {
        _syncSuggestedAmount(p, force: true);
      }
    }
    _syncDateToPeriod();
    _initAmount = _amountCtrl.text;
    _initDiscount = _discountCtrl.text;
    _amountCtrl.addListener(_syncDirty);
    _discountCtrl.addListener(_syncDirty);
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
        _amountCtrl.text = moneyInput(multi.netPayable);
        return;
      }
    }
    final preview = _previewFor(p, _lease!);
    _amountCtrl.text = moneyInput(preview.remainingPayableBeforeEntry);
  }

  @override
  void dispose() {
    _dirtyTracker.dispose();
    _amountCtrl.dispose();
    _discountCtrl.dispose();
    _dateCtrl.dispose();
    super.dispose();
  }

  /// The payment date follows the period being paid for, so collecting an old
  /// month does not stamp today's date on the receipt.
  void _syncDateToPeriod() {
    final now = indiaNow();
    final lastDay = DateTime(_payYear, _payMonth + 1, 0).day;
    final day = (_payYear == now.year && _payMonth == now.month)
        ? now.day
        : now.day.clamp(1, lastDay);
    final selected = DateTime(_payYear, _payMonth, day);
    _date = DateFormatters.toStorageDate(selected);
    _dateCtrl.text = DateFormatters.formatDate(selected);
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: DateFormatters.tryParseDate(_date) ?? indiaNow(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
    );
    if (d != null) {
      setState(() {
        _date = DateFormatters.toStorageDate(d);
        _dateCtrl.text = DateFormatters.formatDate(d);
        _resetRequestKey();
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
        monthlyRent: activeLease.monthlyRent,
        changes: activeLease.changes,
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
    final now = indiaNow();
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
      _paymentCount = p.getPaymentsByLease(activeLease.id!).length;
      _recordedPayments = const [];
      _savedPreview = null;
      _savedMulti = null;
      _payMonth = oldestPending.month;
      _payYear = oldestPending.year;
      _scope = CollectionScope.selectedMonth;
      _resetPeriod(p);
      _syncDateToPeriod();
    });
  }

  double _monthDue(AppProvider p, Lease lease, int m, int y) {
    final rent = lease.rate(DateTime(y, m));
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
    final now = indiaNow();
    final moveOut = DateTime.tryParse(lease.moveOutDate ?? '');
    final endCap = moveOut != null && moveOut.isBefore(now) ? moveOut : now;
    final leasePayments = p.payments
        .where((pmt) => pmt.leaseId == lease.id)
        .toList();
    // Move-in advance rent and money received before the lease began are opening credit.
    double carryForward =
        RentCalculator.openingAdvanceCredit(lease) +
        leasePayments
            .where(
              (pmt) =>
                  pmt.year < startYear ||
                  (pmt.year == startYear && pmt.month < startMonth),
            )
            .fold<double>(0, (s, pmt) => s + pmt.amountPaid);
    final totalMonths =
        ((endCap.year - startYear) * 12) + (endCap.month - startMonth) + 1;
    for (int i = 0; i < totalMonths; i++) {
      final m = ((startMonth + i - 1) % 12) + 1;
      final y = startYear + ((startMonth + i - 1) ~/ 12);
      final monthTotal = leasePayments
          .where((pmt) => pmt.month == m && pmt.year == y)
          .fold<double>(0, (s, pmt) => s + pmt.amountPaid);
      final available = monthTotal + carryForward;
      final monthDue = _monthDue(p, lease, m, y);
      if (available + 0.005 < monthDue) return (month: m, year: y);
      carryForward = available - monthDue;
    }
    if (moveOut != null) {
      return (month: moveOut.month, year: moveOut.year);
    }
    // Everything up to now is covered — default to the next period (or the
    // lease start if it has not begun yet).
    final next = DateTime(now.year, now.month + 1);
    final start = DateTime(startYear, startMonth);
    final candidate = start.isAfter(next) ? start : next;
    return (month: candidate.month, year: candidate.year);
  }

  bool _advanceOnly = false;
  String _requestKey = newPaymentKey();

  void _resetRequestKey() {
    _requestKey = newPaymentKey();
  }

  void _resetPeriod(AppProvider p) {
    _advanceOnly = false;
    _discountCtrl.clear();
    _syncSuggestedAmount(p, force: true);
    _syncDateToPeriod();
    _resetRequestKey();
  }

  void _review(AppProvider p) {
    if (!mounted) return;
    final fresh = p.getLease(_leaseId!);
    setState(() {
      _lease = fresh;
      _paymentCount = p.getPaymentsByLease(_leaseId!).length;
      _scope = CollectionScope.selectedMonth;
      _resetPeriod(p);
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Lease or payments changed. Review the refreshed balance before continuing.',
        ),
      ),
    );
  }

  bool _stale(AppProvider p) {
    final fresh = p.getLease(_leaseId!);
    return fresh == null ||
        fresh.moveOutDate != _lease?.moveOutDate ||
        fresh.leaseStart != _lease?.leaseStart ||
        !identical(fresh.changes, _lease?.changes) ||
        p.getPaymentsByLease(_leaseId!).length != _paymentCount;
  }

  Future<bool> _confirmAdvance(
    double cash,
    double advance,
    DateTime period,
  ) async {
    final first = DateTime(period.year, period.month + 1);
    final scope = _scope == CollectionScope.totalOutstanding
        ? 'Total Pending, oldest unpaid month first'
        : '${_monthNames[period.month - 1]} ${period.year} only';
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            title: const Text('Confirm Advance Payment'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${_lease!.tenantName ?? "Tenant"} · ${_lease!.flatNumber ?? ""}',
                ),
                const SizedBox(height: 12),
                _row('Cash received', '₹${moneyInput(cash)}', isMoney: true),
                _row(
                  'Rent settled by cash',
                  '₹${moneyInput(cash - advance)}',
                  isMoney: true,
                ),
                _row(
                  'Advance credit',
                  '₹${moneyInput(advance)}',
                  isMoney: true,
                  valueColor: AppTheme.primary,
                ),
                const SizedBox(height: 12),
                Text(
                  'Rent allocation: $scope. Credit applies to unpaid rent from ${_monthNames[first.month - 1]} ${first.year} onward on this lease. Earlier arrears stay unchanged.',
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Confirm Payment'),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _save() async {
    if (_submitting || _confirming || _showingReceipt) return;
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
    final amountPaid = double.tryParse(rawPaidText) ?? -1;
    final discountText = _discountCtrl.text.trim();
    final rawDiscount = discountText.isEmpty
        ? 0.0
        : (double.tryParse(discountText) ?? -1);
    if (_stale(p)) {
      _review(p);
      return;
    }
    final rent = _lease!.rate(DateTime(_payYear, _payMonth));
    final leasePayments = p.getPaymentsByLease(_lease!.id!);

    if ((rawDiscount != 0 && !validRent(rawDiscount)) ||
        (amountPaid != 0 && !validRent(amountPaid))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Enter valid non-negative amounts with up to two decimal places.',
          ),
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
              'Discount cannot exceed total outstanding (₹${moneyInput(multi.totalOutstanding)})',
            ),
            backgroundColor: AppTheme.danger,
          ),
        );
        return;
      }
      if (_lease!.moveOutDate != null && multi.genuineAdvance > 0.005) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Cannot collect advance payment after move-out.'),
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
        if (activeAllocations.isEmpty) return;
        for (int i = 0; i < activeAllocations.length; i++) {
          final a = activeAllocations[i];
          final isLast = i == activeAllocations.length - 1;
          final extraAdvance = isLast ? multi.genuineAdvance : 0.0;
          final paidForRow = a.allocatedPaid + extraAdvance;
          final rowBalance = a.remainingAfter;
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
              advanceCredit: extraAdvance,
              paymentKey: '${_requestKey}_$i',
              balance: rowBalance,
              paymentDate: _date,
              paymentMethod: _method,
              status: rowStatus,
              settled: rowSettled,
              discount: a.newDiscount,
              monthlyRent: a.originalRent,
              tenantId: _lease!.tenantId,
              flatId: _lease!.flatId,
              buildingId: _lease!.buildingId,
              tenantName: _lease!.tenantName,
              flatNumber: _lease!.flatNumber,
              buildingName: _lease!.buildingName,
            ),
          );
        }

        _confirming = true;
        try {
          if (multi.genuineAdvance > 0.005) {
            final last = batch.last;
            if (!await _confirmAdvance(
                  amountPaid,
                  multi.genuineAdvance,
                  DateTime(last.year, last.month),
                ) ||
                !mounted) {
              return;
            }
            if (_stale(p)) {
              _review(p);
              return;
            }
          }
          setState(() => _submitting = true);
          final releasePending = UnsavedWorkGuard.markPending();
          try {
            final saved = await p.addPaymentsBatch(batch);
            _recordedPayments = saved;
            _dirtyTracker.setDirty(false);
          } finally {
            releasePending();
          }
          _savedMulti = multi;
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
        } on PaymentReview {
          _review(p);
          return;
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  ErrorMapper.friendly(
                    e,
                    action: 'record payment',
                    uncertainFinancial: true,
                  ),
                ),
                backgroundColor: AppTheme.danger,
              ),
            );
          }
          return;
        } finally {
          _confirming = false;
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
              'Discount cannot exceed eligible remaining rent (₹${moneyInput(preview.maxNewDiscount)})',
            ),
            backgroundColor: AppTheme.danger,
          ),
        );
        return;
      }
      if (preview.originalRent <= 0 ||
          preview.settled != _advanceOnly ||
          (_advanceOnly && (amountPaid <= 0 || _lease!.moveOutDate != null))) {
        return;
      }
      if (_lease!.moveOutDate != null && preview.advancePayment > 0.005) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Cannot collect advance payment after move-out.'),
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
      final balance = preview.remainingBalance;
      final status = amountPaid >= netPayable
          ? 'paid'
          : (amountPaid > 0 ? 'partial' : 'not_paid');
      final isSettled =
          (preview.previousDiscount + rawDiscount) > 0 &&
          amountPaid >= netPayable;

      // If this form submission already persisted a payment (for example before
      // a receipt presentation failure), never record a duplicate transaction.
      if (_recordedPayments.isEmpty) {
        _confirming = true;
        try {
          if (preview.advancePayment > 0.005) {
            if (!await _confirmAdvance(
                  amountPaid,
                  preview.advancePayment,
                  DateTime(_payYear, _payMonth),
                ) ||
                !mounted) {
              return;
            }
            if (_stale(p)) {
              _review(p);
              return;
            }
          }
          setState(() => _submitting = true);
          final releasePending = UnsavedWorkGuard.markPending();
          late final RentPayment saved;
          try {
            saved = await p.addPayment(
            RentPayment(
              leaseId: _leaseId!,
              month: _payMonth,
              year: _payYear,
              amount: netPayable,
              amountPaid: amountPaid,
              advanceCredit: preview.advancePayment,
              paymentKey: _requestKey,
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
          } finally {
            releasePending();
          }
          _recordedPayments = [saved];
          _dirtyTracker.setDirty(false);
          _savedPreview = preview;
          _recordedPeriodLabel = '$_payMonth/$_payYear';
          _recordedOriginalTotal = rent;
          _recordedNetPayable = netPayable;
          _recordedAmountPaid = amountPaid;
          _recordedDiscount = rawDiscount;
          _recordedBalance = saved.receiptBalance;
          _recordedStatus = _advanceOnly
              ? 'advance'
              : isSettled
              ? 'settled'
              : status;
        } on PaymentReview {
          _review(p);
          return;
        } on CrudFailure catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(e.message),
                backgroundColor: AppTheme.danger,
              ),
            );
          }
          return;
        } catch (e) {
          if (kDebugMode) {
            debugPrint('[collectRent] stage=ui_err type=${e.runtimeType}');
          }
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
          _confirming = false;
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

    final resolvedPeriod = _recordedPayments.length > 1
        ? (_recordedPeriodLabel ??
              ReceiptData.formatPeriod(recorded.month, recorded.year))
        : ReceiptData.formatPeriod(recorded.month, recorded.year);
    final receiptData = ReceiptData.fromSavedPayments(
      _recordedPayments,
      periodLabel: resolvedPeriod,
      originalTotal:
          _recordedOriginalTotal ?? (recorded.monthlyRent ?? recorded.amount),
      netPayable: _recordedNetPayable ?? recorded.amount,
      amountPaid: _recordedAmountPaid ?? recorded.amountPaid,
      discount: _recordedDiscount ?? recorded.discount,
      balance: _recordedBalance ?? recorded.balance,
      status:
          _recordedStatus ?? (recorded.settled ? 'settled' : recorded.status),
      date: recorded.paymentDate,
      method: recorded.paymentMethod,
      buildingName: recorded.buildingName ?? _lease?.buildingName,
      flatNumber:
          recorded.flatNumber ?? _lease?.flatNumber ?? widget.flatNo ?? '-',
      tenantName:
          recorded.tenantName ??
          _lease?.tenantName ??
          widget.tenantName ??
          'Tenant',
      tenantId: recorded.tenantId ?? _lease?.tenantId,
      recipientPhone: WhatsAppHelper.resolveTenantPhone(
        p,
        tenantId: recorded.tenantId ?? _lease?.tenantId,
        lease: _lease,
      ),
    );

    final receiptSw = Stopwatch()..start();
    try {
      await ReceiptService.showReceiptDialog(
        context,
        data: receiptData,
        isOnline: p.isOnline,
      );
      if (kDebugMode) {
        debugPrint(
          '[collectRent] stage=receipt_dialog_closed ms=${receiptSw.elapsedMilliseconds}',
        );
      }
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
        ? _savedPreview ?? _previewFor(p, selectedLease)
        : null;
    final multiPreview = selectedLease != null
        ? _savedMulti ?? _multiPreviewFor(p, selectedLease)
        : null;
    final isTotalScope =
        _scope == CollectionScope.totalOutstanding &&
        multiPreview != null &&
        multiPreview.totalOutstanding > 0;
    final outsideLease =
        !isTotalScope && preview != null && preview.originalRent <= 0;
    final settled =
        !isTotalScope && preview != null && preview.settled && !outsideLease;
    final blocked = outsideLease || (settled && !_advanceOnly);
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

    return PopScope<Object?>(
      canPop: !_submitting,
      child: Scaffold(
        appBar: const AppHeaderBar(title: 'Collect Rent'),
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
                                  Icon(
                                    Icons.info_outline,
                                    color: AppTheme.warning,
                                  ),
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
                                    '₹${moneyInput(rentAmount)}/mo',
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
                                      'Previously settled (${_monthNames[_payMonth - 1]})',
                                      '₹${moneyInput(preview.alreadyPaid)}',
                                      isMoney: true,
                                      valueColor: AppTheme.info,
                                    ),
                                  if (!isTotalScope && preview != null) ...[
                                    if (preview.previousDiscount > 0)
                                      _row(
                                        'Discount granted',
                                        '₹${moneyInput(preview.previousDiscount)}',
                                        isMoney: true,
                                      ),
                                    if (preview.appliedCredit > 0)
                                      _row(
                                        'Prior credit applied',
                                        '₹${moneyInput(preview.appliedCredit)}',
                                        isMoney: true,
                                      ),
                                    _row(
                                      'Remaining payable',
                                      '₹${moneyInput(preview.maxNewDiscount)}',
                                      isMoney: true,
                                    ),
                                  ],
                                  if (dues != null && dues.pendingRent > 0)
                                    _row(
                                      'Total Pending Rent',
                                      '₹${moneyInput(dues.pendingRent)}',
                                      isMoney: true,
                                      valueColor: AppTheme.danger,
                                    ),
                                  if (dues != null && dues.advanceAmount > 0)
                                    _row(
                                      'Advance Credit',
                                      '₹${moneyInput(dues.advanceAmount)}',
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
                                        'Total Pending (₹${moneyInput(multiPreview.totalOutstanding)})',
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
                                      _resetPeriod(p);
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
                              key: ValueKey('month-$_payMonth'),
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
                                  _resetPeriod(p);
                                });
                              },
                            );
                            final yearField = DropdownButtonFormField<int>(
                              key: ValueKey('year-$_payYear'),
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
                                  _resetPeriod(p);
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
                      if (outsideLease)
                        const Text('Choose a month within this lease.')
                      else if (settled) ...[
                        const Text(
                          'Rent Already Settled',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: AppTheme.success,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          "This month's rent has been fully settled. Select another rental month or record an advance payment.",
                        ),
                        Wrap(
                          children: [
                            TextButton(
                              onPressed: () {
                                setState(() {
                                  final d = DateTime(_payYear, _payMonth + 1);
                                  _payMonth = d.month;
                                  _payYear = d.year;
                                  _resetPeriod(p);
                                });
                              },
                              child: const Text('Select Another Month'),
                            ),
                            if (selectedLease?.moveOutDate == null)
                              TextButton(
                                onPressed: () {
                                  setState(() {
                                    _advanceOnly = !_advanceOnly;
                                    _amountCtrl.clear();
                                    _discountCtrl.clear();
                                    _date = isoDay(indiaNow());
                                    _dateCtrl.text = DateFormatters.formatDate(
                                      _date,
                                    );
                                    _resetRequestKey();
                                  });
                                },
                                child: Text(
                                  _advanceOnly
                                      ? 'Cancel Advance'
                                      : 'Record Advance Payment',
                                ),
                              ),
                          ],
                        ),
                      ],
                      if (!blocked) ...[
                        TextFormField(
                          controller: _amountCtrl,
                          textInputAction: TextInputAction.next,
                          decoration: InputDecoration(
                            labelText: _advanceOnly
                                ? 'Advance Amount (₹) *'
                                : 'Amount Paid (₹) *',
                            prefixIcon: const Icon(Icons.currency_rupee),
                            suffixIcon:
                                (!_advanceOnly &&
                                    selectedLease != null &&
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
                                    onPressed: () => setState(() {
                                      _syncSuggestedAmount(p, force: true);
                                      _resetRequestKey();
                                    }),
                                    child: Text(
                                      'Full ₹${moneyInput(isTotalScope ? multiPreview.netPayable : preview!.remainingPayableBeforeEntry)}',
                                    ),
                                  )
                                : null,
                          ),
                          keyboardType: TextInputType.number,
                          onChanged: (_) => setState(() {
                            _amountManuallyEdited = true;
                            _resetRequestKey();
                          }),
                        ),
                        const SizedBox(height: 12),
                        if (!_advanceOnly)
                          TextFormField(
                            controller: _discountCtrl,
                            textInputAction: TextInputAction.done,
                            decoration: InputDecoration(
                              labelText: 'Discount (₹, optional)',
                              prefixIcon: const Icon(Icons.discount_outlined),
                              helperText: selectedLease != null
                                  ? 'Waived from rent (max ₹${moneyInput(maxDiscountAllowed)})'
                                  : 'Waived from this month\'s rent',
                              errorText: discountInvalid
                                  ? 'Must be ₹0 – ₹${moneyInput(maxDiscountAllowed)}'
                                  : null,
                            ),
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setState(() {
                              _syncSuggestedAmount(p);
                              _resetRequestKey();
                            }),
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
                              [
                                    'Cash',
                                    'Bank Transfer',
                                    'Cheque',
                                    'UPI',
                                    'Other',
                                  ]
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
                          onChanged: (v) => setState(() {
                            _method = v!;
                            _resetRequestKey();
                          }),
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
                                    '₹${multiPreview.unpaidPeriods.map((a) => moneyInput(a.originalRent)).toSet().join(' / ₹')}',
                                    isMoney: true,
                                  ),
                                  _row(
                                    'Total Outstanding (${multiPreview.unpaidPeriodCount} mo)',
                                    '₹${moneyInput(multiPreview.totalOutstanding)}',
                                    isMoney: true,
                                  ),
                                  if (multiPreview.existingDiscounts > 0)
                                    _row(
                                      'Existing Discounts',
                                      '-₹${moneyInput(multiPreview.existingDiscounts)}',
                                      isMoney: true,
                                      valueColor: AppTheme.info,
                                    ),
                                  if (multiPreview.unpaidPeriods.any(
                                    (a) => a.advanceCreditApplied > 0,
                                  ))
                                    _row(
                                      'Existing Advance Credit',
                                      '-₹${moneyInput(multiPreview.unpaidPeriods.fold<double>(0, (s, a) => s + a.advanceCreditApplied))}',
                                      isMoney: true,
                                      valueColor: AppTheme.info,
                                    ),
                                  if (multiPreview.newDiscount > 0)
                                    _row(
                                      'Discount',
                                      '-₹${moneyInput(multiPreview.newDiscount)}',
                                      isMoney: true,
                                      valueColor: AppTheme.info,
                                    ),
                                  _row(
                                    'Net Payable',
                                    '₹${moneyInput(multiPreview.netPayable)}',
                                    isMoney: true,
                                  ),
                                  _row(
                                    'Amount Being Collected',
                                    '₹${moneyInput(multiPreview.amountPaid)}',
                                    isMoney: true,
                                    valueColor: AppTheme.success,
                                  ),
                                  if (multiPreview.remainingOutstanding > 0)
                                    _row(
                                      'Remaining Outstanding',
                                      '₹${moneyInput(multiPreview.remainingOutstanding)}',
                                      isMoney: true,
                                      valueColor: AppTheme.warning,
                                    ),
                                  if (multiPreview.genuineAdvance > 0)
                                    _row(
                                      'Advance Payment',
                                      '₹${moneyInput(multiPreview.genuineAdvance)}',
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
                                          '₹${moneyInput(preview.originalRent)}',
                                          isMoney: true,
                                        ),
                                        if (preview.alreadyPaid > 0)
                                          _row(
                                            'Previously settled by cash',
                                            '-₹${moneyInput(preview.alreadyPaid)}',
                                            isMoney: true,
                                            valueColor: AppTheme.info,
                                          ),
                                        if (preview.previousDiscount > 0)
                                          _row(
                                            'Previous Discount',
                                            '-₹${moneyInput(preview.previousDiscount)}',
                                            isMoney: true,
                                            valueColor: AppTheme.info,
                                          ),
                                        if (preview.appliedCredit > 0)
                                          _row(
                                            'Advance Credit Applied',
                                            '-₹${moneyInput(preview.appliedCredit)}',
                                            isMoney: true,
                                            valueColor: AppTheme.info,
                                          ),
                                        if (preview.discountApplied > 0)
                                          _row(
                                            'Discount',
                                            '-₹${moneyInput(preview.discountApplied)}',
                                            isMoney: true,
                                            valueColor: AppTheme.info,
                                          ),
                                        _row(
                                          'Net Payable',
                                          '₹${moneyInput(preview.remainingPayableBeforeEntry)}',
                                          isMoney: true,
                                        ),
                                        _row(
                                          'Amount Being Collected',
                                          '₹${moneyInput(preview.amountPaid)}',
                                          isMoney: true,
                                          valueColor: AppTheme.success,
                                        ),
                                        if (preview.remainingBalance > 0)
                                          _row(
                                            'Remaining Balance',
                                            '₹${moneyInput(preview.remainingBalance)}',
                                            isMoney: true,
                                            valueColor: AppTheme.warning,
                                          ),
                                        if (preview.advancePayment > 0)
                                          _row(
                                            'Advance Payment',
                                            '₹${moneyInput(preview.advancePayment)}',
                                            isMoney: true,
                                            valueColor: AppTheme.info,
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (!_advanceOnly &&
                                      preview.advancePayment > 0 &&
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
                                          'Allocate across Total Pending (₹${moneyInput(multiPreview.totalOutstanding)})',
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
                      : _advanceOnly
                      ? 'Save Advance'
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
                      (!blocked || hasSaved) &&
                      !_submitting &&
                      !_showingReceipt &&
                      (!hasSaved || _receiptFailed),
                  onPressed: hasSaved ? _presentReceipt : _save,
                );

                if (twoCol) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ?emptyBanner,
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 6,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [?propertyCard, detailsCard],
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            flex: 5,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                ?summaryCard,
                                ?breakdownCard,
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
                    ?emptyBanner,
                    ?propertyCard,
                    ?summaryCard,
                    detailsCard,
                    ?breakdownCard,
                    submitBtn,
                  ],
                );
              },
            ),
          ),
        ),
      ),
      ),
    );
  }

  List<int> get _yearOptions {
    final now = indiaNow().year;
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
