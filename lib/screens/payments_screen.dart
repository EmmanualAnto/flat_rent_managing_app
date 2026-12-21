import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../responsive.dart';
import '../services/receipt_service.dart';
import '../theme.dart';
import '../utils/date_formatters.dart';
import '../widgets/account_menu_button.dart';
import '../widgets/app_fab.dart';
import '../widgets/app_loading.dart';
import '../widgets/rent_receipt_widget.dart';
import '../widgets/screen_skeletons.dart';
import 'collect_rent_screen.dart';
import 'tenant_details_screen.dart';

enum _PaymentSort { latestFirst, oldestFirst, highestAmount }

class PaymentsScreen extends StatefulWidget {
  const PaymentsScreen({super.key});

  @override
  State<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends State<PaymentsScreen> {
  static const int _pageSize = 20;
  static const _monthNames = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  final _searchCtrl = TextEditingController();
  String _statusFilter = 'all';
  String _periodFilter = 'all';
  _PaymentSort _sort = _PaymentSort.latestFirst;
  int _visibleLimit = _pageSize;
  int? _sharingId;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String _formatPeriod(int month, int year) {
    if (month >= 1 && month <= 12) {
      return '${_monthNames[month - 1]} $year';
    }
    return '$month/$year';
  }

  String _formatDateHeader(String isoDate) => DateFormatters.formatDate(isoDate);

  List<({String key, String label})> _periodOptions(AppProvider p) {
    final seen = <String>{};
    final items = <({int year, int month, String key, String label})>[];
    for (final pmt in p.payments) {
      final key = '${pmt.year}-${pmt.month.toString().padLeft(2, '0')}';
      if (seen.add(key)) {
        items.add((
          year: pmt.year,
          month: pmt.month,
          key: key,
          label: _formatPeriod(pmt.month, pmt.year),
        ));
      }
    }
    items.sort((a, b) {
      final yCmp = b.year.compareTo(a.year);
      if (yCmp != 0) return yCmp;
      return b.month.compareTo(a.month);
    });
    return [
      for (final item in items) (key: item.key, label: item.label),
    ];
  }

  ({String label, Color color}) _statusInfo(RentPayment payment) {
    if(payment.advanceOnly) return (label:'Advance',color:AppTheme.info);
    if (payment.settled) {
      return (label: 'Settled', color: AppTheme.success);
    }
    switch (payment.status) {
      case 'paid':
        return (label: 'Paid', color: AppTheme.success);
      case 'partial':
        return (label: 'Partial', color: AppTheme.warning);
      default:
        return (label: 'Pending', color: AppTheme.danger);
    }
  }

  ({
    String tenantName,
    String tenantPhone,
    int? tenantId,
    String flatNo,
    String bldName,
  }) _resolveMeta(AppProvider p, RentPayment payment) {
    final lease = p.getLease(payment.leaseId);
    final tenantId = payment.tenantId ?? lease?.tenantId;
    final tenant = tenantId != null ? p.getTenant(tenantId) : null;
    final flatId = payment.flatId ?? lease?.flatId;
    final flat = (flatId != null && flatId != 0) ? p.getFlat(flatId) : null;
    final buildingId = payment.buildingId ?? lease?.buildingId ?? flat?.buildingId;
    final building = buildingId != null ? p.getBuilding(buildingId) : null;

    final tenantName = (tenant?.name.isNotEmpty == true)
        ? tenant!.name
        : (payment.tenantName?.isNotEmpty == true
            ? payment.tenantName!
            : (lease?.tenantName?.isNotEmpty == true ? lease!.tenantName! : 'Tenant'));
    final tenantPhone = tenant?.phone ?? lease?.tenantPhone ?? '';
    final flatNo = (payment.flatNumber?.isNotEmpty == true)
        ? payment.flatNumber!
        : (lease?.flatNumber?.isNotEmpty == true
            ? lease!.flatNumber!
            : (flat?.flatNumber ?? ''));
    final bldName = (payment.buildingName?.isNotEmpty == true)
        ? payment.buildingName!
        : (lease?.buildingName?.isNotEmpty == true
            ? lease!.buildingName!
            : (building?.buildingName ?? flat?.buildingName ?? ''));

    return (
      tenantName: tenantName,
      tenantPhone: tenantPhone,
      tenantId: tenantId,
      flatNo: flatNo,
      bldName: bldName,
    );
  }

  List<RentPayment> _filteredPayments(AppProvider p) {
    final q = _searchCtrl.text.trim().toLowerCase();
    final list = p.payments.where((payment) {
      if (_statusFilter == 'settled' && !payment.settled) return false;
      if (_statusFilter == 'paid' && (payment.status != 'paid' || payment.settled)) {
        return false;
      }
      if (_statusFilter == 'partial' && payment.status != 'partial') return false;
      if (_statusFilter == 'not_paid' && payment.status != 'not_paid') return false;

      if (_periodFilter != 'all') {
        final key = '${payment.year}-${payment.month.toString().padLeft(2, '0')}';
        if (key != _periodFilter) return false;
      }

      if (q.isNotEmpty) {
        final meta = _resolveMeta(p, payment);
        final period = _formatPeriod(payment.month, payment.year).toLowerCase();
        final matches = meta.tenantName.toLowerCase().contains(q) ||
            meta.flatNo.toLowerCase().contains(q) ||
            meta.bldName.toLowerCase().contains(q) ||
            payment.paymentMethod.toLowerCase().contains(q) ||
            DateFormatters.matchesDateQuery(payment.paymentDate, q) ||
            period.contains(q);
        if (!matches) return false;
      }
      return true;
    }).toList();

    list.sort((a, b) {
      switch (_sort) {
        case _PaymentSort.latestFirst:
          final dateCmp = b.paymentDate.compareTo(a.paymentDate);
          if (dateCmp != 0) return dateCmp;
          return (b.id ?? 0).compareTo(a.id ?? 0);
        case _PaymentSort.oldestFirst:
          final dateCmp = a.paymentDate.compareTo(b.paymentDate);
          if (dateCmp != 0) return dateCmp;
          return (a.id ?? 0).compareTo(b.id ?? 0);
        case _PaymentSort.highestAmount:
          final amtCmp = b.amountPaid.compareTo(a.amountPaid);
          if (amtCmp != 0) return amtCmp;
          final dateCmp = b.paymentDate.compareTo(a.paymentDate);
          if (dateCmp != 0) return dateCmp;
          return (b.id ?? 0).compareTo(a.id ?? 0);
      }
    });
    return list;
  }

  Future<void> _shareReceipt(
    BuildContext context,
    RentPayment payment,
    String tenantName,
    String phone,
    String flatNo,
    String bldName,
  ) async {
    if (_sharingId != null) return;
    final p = context.read<AppProvider>();
    setState(() => _sharingId = payment.id ?? -1);
    try {
      final data = ReceiptData.fromPayment(
        payment,
        provider: p,
        flatNumber: flatNo.isNotEmpty ? flatNo : null,
        buildingName: bldName.isNotEmpty ? bldName : null,
      );
      await ReceiptService.shareReceiptImage(context, data: data);
    } finally {
      if (mounted) setState(() => _sharingId = null);
    }
  }

  void _showPaymentDetails(
    BuildContext context,
    RentPayment payment,
    ({
      String tenantName,
      String tenantPhone,
      int? tenantId,
      String flatNo,
      String bldName,
    }) meta,
  ) {
    final statusInfo = _statusInfo(payment);
    final period = _formatPeriod(payment.month, payment.year);

    R.showAdaptiveSheetOrDialog<void>(
      context,
      maxDialogWidth: 520,
      builder: (sheetCtx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!R.isTablet(context)) AppTheme.sheetHandle(),
                Row(
                  children: [
                    AppTheme.iconBadge(
                      Icons.payments,
                      color: statusInfo.color,
                      background: statusInfo.color.withValues(alpha: 0.12),
                      size: 46,
                      iconSize: 22,
                      radius: 14,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '₹${payment.amountPaid.toStringAsFixed(0)}',
                            style: AppTheme.moneyStyle(
                              fontSize: 23,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.primaryDark,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${meta.tenantName} · $period',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    AppTheme.statusChip(statusInfo.label, statusInfo.color),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: AppTheme.insetDecoration(radius: AppTheme.radiusMd),
                  child: Column(
                    children: [
                      if (payment.id != null) ...[
                        _detailRow('Receipt Ref', '#${payment.id}'),
                        const Divider(height: 1),
                      ],
                      _detailRow('Tenant', meta.tenantName),
                      const Divider(height: 1),
                      _detailRow(
                        'Flat',
                        meta.flatNo.isNotEmpty ? 'Flat ${meta.flatNo}' : '-',
                      ),
                      if (meta.bldName.isNotEmpty) ...[
                        const Divider(height: 1),
                        _detailRow('Building', meta.bldName),
                      ],
                      const Divider(height: 1),
                      _detailRow('Rent Period', period),
                      const Divider(height: 1),
                      _detailRow('Payment Date', DateFormatters.formatDate(payment.paymentDate)),
                      const Divider(height: 1),
                      _detailRow('Method', payment.paymentMethod),
                      if (payment.monthlyRent != null) ...[
                        const Divider(height: 1),
                        _detailRow(
                          'Original Rent',
                          '₹${payment.monthlyRent!.toStringAsFixed(0)}',
                          isMoney: true,
                        ),
                      ],
                      if (payment.discount > 0) ...[
                        const Divider(height: 1),
                        _detailRow(
                          'Discount Granted',
                          '-₹${payment.discount.toStringAsFixed(0)}',
                          valueColor: AppTheme.info,
                          isMoney: true,
                        ),
                      ],
                      const Divider(height: 1),
                      _detailRow(
                        'Net Rent Payable',
                        '₹${payment.amount.toStringAsFixed(0)}',
                        isMoney: true,
                      ),
                      const Divider(height: 1),
                      _detailRow(
                        'Amount Received',
                        '₹${payment.amountPaid.toStringAsFixed(0)}',
                        valueColor: AppTheme.success,
                        isMoney: true,
                      ),
                      if (payment.advance>0)
                        _detailRow('Rent settled by cash','₹${moneyInput(payment.rentCash)}',isMoney:true),
                      if (payment.balance > 0) ...[
                        const Divider(height: 1),
                        _detailRow(
                          'Remaining Balance',
                          '₹${payment.balance.toStringAsFixed(0)}',
                          valueColor: AppTheme.danger,
                          isMoney: true,
                        ),
                      ] else if (payment.advance > 0) ...[
                        const Divider(height: 1),
                        _detailRow(
                          'Advance Payment',
                          '₹${moneyInput(payment.advance)}',
                          valueColor: AppTheme.info,
                          isMoney: true,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (_, constraints) {
                    final shareBtn = ElevatedButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetCtx);
                        _shareReceipt(
                          context,
                          payment,
                          meta.tenantName,
                          meta.tenantPhone,
                          meta.flatNo,
                          meta.bldName,
                        );
                      },
                      icon: const Icon(Icons.share, size: 18),
                      label: const Text(
                        'Share Receipt',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                      ),
                    );
                    final viewBtn = meta.tenantId == null
                        ? null
                        : OutlinedButton.icon(
                            onPressed: () {
                              Navigator.pop(sheetCtx);
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      TenantDetailsScreen(tenantId: meta.tenantId!),
                                ),
                              );
                            },
                            icon: const Icon(Icons.person_outline, size: 18),
                            label: const Text(
                              'View Tenant',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                    if (viewBtn == null) {
                      return SizedBox(width: double.infinity, child: shareBtn);
                    }
                    final stackThreshold =
                        MediaQuery.textScalerOf(context).scale(1) > 1.15
                            ? 370.0
                            : 330.0;
                    if (constraints.maxWidth < stackThreshold) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          shareBtn,
                          const SizedBox(height: 10),
                          viewBtn,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: shareBtn),
                        const SizedBox(width: 10),
                        Expanded(child: viewBtn),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _detailRow(
    String label,
    String value, {
    Color? valueColor,
    bool isMoney = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 5,
            child: Text(label, style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary)),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 6,
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: isMoney
                  ? AppTheme.moneyStyle(
                      fontSize: 13.5,
                      color: valueColor ?? AppTheme.textPrimary,
                    )
                  : TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: valueColor ?? AppTheme.textPrimary,
                    ),
            ),
          ),
        ],
      ),
    );
  }

  String get _sortLabel {
    switch (_sort) {
      case _PaymentSort.latestFirst:
        return 'Latest first';
      case _PaymentSort.oldestFirst:
        return 'Oldest first';
      case _PaymentSort.highestAmount:
        return 'Highest amount';
    }
  }

  int _activeFilterCount(String activePeriod) {
    int count = 0;
    if (_statusFilter != 'all') count++;
    if (activePeriod != 'all') count++;
    return count;
  }

  void _resetFilters() {
    setState(() {
      _statusFilter = 'all';
      _periodFilter = 'all';
      _sort = _PaymentSort.latestFirst;
      _searchCtrl.clear();
      _visibleLimit = _pageSize;
    });
  }

  Future<void> _showFilterSheet(
    List<({String key, String label})> periods,
    String activePeriod,
  ) async {
    String tempStatus = _statusFilter;
    String tempPeriod = activePeriod;

    await R.showAdaptiveSheetOrDialog<void>(
      context,
      maxDialogWidth: 440,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheet) {
          final hasAny = tempStatus != 'all' || tempPeriod != 'all';
          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!R.isTablet(context)) AppTheme.sheetHandle(),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          'Filter Payments',
                          style: AppTheme.headingStyle(fontSize: 17),
                        ),
                        if (hasAny)
                          TextButton(
                            onPressed: () {
                              setSheet(() {
                                tempStatus = 'all';
                                tempPeriod = 'all';
                              });
                            },
                            child: const Text('Reset Filters'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Status',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final opt in const [
                          ('all', 'All'),
                          ('paid', 'Paid'),
                          ('settled', 'Settled'),
                          ('partial', 'Partial'),
                          ('not_paid', 'Pending'),
                        ])
                          ChoiceChip(
                            label: Text(opt.$2),
                            selected: tempStatus == opt.$1,
                            onSelected: (_) => setSheet(() => tempStatus = opt.$1),
                          ),
                      ],
                    ),
                    if (periods.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      DropdownButtonFormField<String>(
                        initialValue: tempPeriod,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Rent Month',
                          prefixIcon: Icon(Icons.event_outlined),
                        ),
                        items: [
                          const DropdownMenuItem(
                            value: 'all',
                            child: Text('All rent months'),
                          ),
                          for (final per in periods)
                            DropdownMenuItem(
                              value: per.key,
                              child: Text('For ${per.label}'),
                            ),
                        ],
                        onChanged: (v) =>
                            setSheet(() => tempPeriod = v ?? 'all'),
                      ),
                    ],
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () {
                              setState(() {
                                _statusFilter = 'all';
                                _periodFilter = 'all';
                                _visibleLimit = _pageSize;
                              });
                              Navigator.pop(sheetCtx);
                            },
                            child: const Text('Reset Filters'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton(
                            onPressed: () {
                              setState(() {
                                _statusFilter = tempStatus;
                                _periodFilter = tempPeriod;
                                _visibleLimit = _pageSize;
                              });
                              Navigator.pop(sheetCtx);
                            },
                            child: const Text('Apply'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildCompactHeader(
    BuildContext context,
    int filteredCount,
    double filteredTotal,
    List<({String key, String label})> periods,
    String activePeriod, {
    double horizontalPadding = 16,
  }) {
    final filterCount = _activeFilterCount(activePeriod);
    final showSortLabel = R.sw(context) >= 460;

    return Padding(
      padding: EdgeInsets.fromLTRB(horizontalPadding, 10, horizontalPadding, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  decoration: InputDecoration(
                    hintText: 'Search tenant, flat, method...',
                    isDense: true,
                    prefixIcon: const Icon(Icons.search, size: 19),
                    suffixIcon: _searchCtrl.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 17),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _visibleLimit = _pageSize);
                            },
                          )
                        : null,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                  onChanged: (_) => setState(() => _visibleLimit = _pageSize),
                ),
              ),
              const SizedBox(width: 8),
              PopupMenuButton<_PaymentSort>(
                tooltip: 'Sort payments',
                initialValue: _sort,
                onSelected: (v) => setState(() {
                  _sort = v;
                  _visibleLimit = _pageSize;
                }),
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: _PaymentSort.latestFirst,
                    child: Text('Latest first'),
                  ),
                  PopupMenuItem(
                    value: _PaymentSort.oldestFirst,
                    child: Text('Oldest first'),
                  ),
                  PopupMenuItem(
                    value: _PaymentSort.highestAmount,
                    child: Text('Highest amount received'),
                  ),
                ],
                child: Container(
                  height: 40,
                  padding: EdgeInsets.symmetric(
                    horizontal: showSortLabel ? 10 : 9,
                  ),
                  decoration: BoxDecoration(
                    color: _sort != _PaymentSort.latestFirst
                        ? AppTheme.lavender
                        : AppTheme.cardBg,
                    borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                    border: Border.all(
                      color: _sort != _PaymentSort.latestFirst
                          ? AppTheme.lavenderBorder
                          : AppTheme.border,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.sort_rounded,
                        size: 18,
                        color: AppTheme.primaryDark,
                      ),
                      if (showSortLabel) ...[
                        const SizedBox(width: 5),
                        Text(
                          _sortLabel,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.primaryDark,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: 'Filter payments',
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                  onTap: () => _showFilterSheet(periods, activePeriod),
                  child: Container(
                    height: 40,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: filterCount > 0 ? AppTheme.lavender : AppTheme.cardBg,
                      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                      border: Border.all(
                        color: filterCount > 0
                            ? AppTheme.primary
                            : AppTheme.border,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.tune_rounded,
                          size: 18,
                          color: filterCount > 0
                              ? AppTheme.primary
                              : AppTheme.primaryDark,
                        ),
                        if (filterCount > 0) ...[
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.primary,
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              '$filterCount',
                              style: const TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text(
                '$filteredCount ${filteredCount == 1 ? 'record' : 'records'}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textSecondary,
                ),
              ),
              if (filterCount > 0) ...[
                const SizedBox(width: 8),
                InkWell(
                  onTap: _resetFilters,
                  child: const Text(
                    'Reset',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.primary,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '₹${filteredTotal.toStringAsFixed(0)} collected',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: AppTheme.moneyStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.primaryDark,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final filtered = _filteredPayments(p);
    final visible = filtered.take(_visibleLimit).toList();
    final hasMore = visible.length < filtered.length;
    final filteredTotal = filtered.fold<double>(0, (s, item) => s + item.amountPaid);
    final periods = _periodOptions(p);
    final activePeriod = periods.any((e) => e.key == _periodFilter) ? _periodFilter : 'all';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Payments'),
        actions: const [AccountMenuButton(), SizedBox(width: 6)],
      ),
      body: p.loading && p.payments.isEmpty
          ? const PaymentsSkeleton()
          : p.error != null && p.payments.isEmpty
              ? ScreenErrorState(
                  message: p.error!,
                  onRetry: () => p.loadAll(),
                )
              : p.payments.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: AppTheme.emptyStateCard(
                      icon: Icons.payments_outlined,
                      title: 'No payments yet',
                      subtitle: 'Tap Collect Rent below to record your first rent payment.',
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: () => p.loadAll(),
                  child: R.constrain(
                    context,
                    child: Column(
                      children: [
                        if (p.refreshing && p.payments.isNotEmpty)
                          const BrandedProgressBar(height: 2),
                        Expanded(
                          child: LayoutBuilder(
                            builder: (ctx, constraints) {
                              final header = _buildCompactHeader(
                                ctx,
                                filtered.length,
                                filteredTotal,
                                periods,
                                activePeriod,
                                horizontalPadding:
                                    constraints.maxWidth >= 760 ? 16 : 16,
                              );
                              if (filtered.isEmpty) {
                                return ListView(
                                  keyboardDismissBehavior:
                                      ScrollViewKeyboardDismissBehavior.onDrag,
                                  children: [
                                    header,
                                    const SizedBox(height: 64),
                                    const Center(
                                      child: Text(
                                        'No matching payments',
                                        style: TextStyle(
                                          color: AppTheme.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              }
                              if (constraints.maxWidth >= 760) {
                                return _buildDesktopTable(
                                  ctx,
                                  p,
                                  header,
                                  visible,
                                  filtered.length,
                                  hasMore,
                                  constraints.maxWidth,
                                );
                              }
                              return _buildMobileList(
                                ctx,
                                p,
                                header,
                                visible,
                                filtered.length,
                                hasMore,
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
      floatingActionButton: AppFab(
        heroTag: 'payments_collect_fab',
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const CollectRentScreen()),
        ),
        icon: Icons.add_rounded,
        label: 'Collect Rent',
      ),
    );
  }

  Widget _buildPaginationFooter(int visibleCount, int totalCount, bool hasMore) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 12),
      child: Column(
        children: [
          Text(
            'Showing $visibleCount of $totalCount ${totalCount == 1 ? 'payment' : 'payments'}',
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: AppTheme.textSecondary,
            ),
          ),
          if (hasMore) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => setState(() => _visibleLimit += _pageSize),
              icon: const Icon(Icons.expand_more_rounded, size: 19),
              label: const Text('Load more payments'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMobileList(
    BuildContext context,
    AppProvider p,
    Widget header,
    List<RentPayment> visible,
    int totalCount,
    bool hasMore,
  ) {
    final groupByDate =
        _sort == _PaymentSort.latestFirst || _sort == _PaymentSort.oldestFirst;
    return ListView.builder(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.only(
        bottom: 104 + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount: visible.length + 2,
      itemBuilder: (_, i) {
        if (i == 0) return header;
        if (i == visible.length + 1) {
          return _buildPaginationFooter(visible.length, totalCount, hasMore);
        }
        final pIdx = i - 1;
        final payment = visible[pIdx];
        final prevDate = pIdx > 0 ? visible[pIdx - 1].paymentDate : null;
        final showDateHeader = groupByDate && payment.paymentDate != prevDate;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (showDateHeader)
                Padding(
                  padding: EdgeInsets.fromLTRB(2, pIdx == 0 ? 4 : 8, 2, 6),
                  child: Text(
                    _formatDateHeader(payment.paymentDate),
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textSecondary,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
              _buildPaymentCard(context, p, payment),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPaymentCard(
    BuildContext context,
    AppProvider p,
    RentPayment payment,
  ) {
    final statusInfo = _statusInfo(payment);
    final meta = _resolveMeta(p, payment);
    final period = _formatPeriod(payment.month, payment.year);
    final location = [
      if (meta.flatNo.isNotEmpty) 'Flat ${meta.flatNo}',
      if (meta.bldName.isNotEmpty) meta.bldName,
    ].join(' · ');

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        onTap: () => _showPaymentDetails(context, payment, meta),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppTheme.iconBadge(
                    Icons.payments_outlined,
                    color: statusInfo.color,
                    background: statusInfo.color.withValues(alpha: 0.12),
                    size: 42,
                    iconSize: 20,
                    radius: 12,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          meta.tenantName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            color: AppTheme.textPrimary,
                            letterSpacing: -0.2,
                          ),
                        ),
                        if (location.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            location,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '₹${payment.amountPaid.toStringAsFixed(0)}',
                        style: AppTheme.moneyStyle(
                          fontSize: 17.5,
                          fontWeight: FontWeight.w800,
                          color: statusInfo.color,
                        ),
                      ),
                      const SizedBox(height: 4),
                      AppTheme.statusChip(
                        statusInfo.label,
                        statusInfo.color,
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Divider(height: 1),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      children: [
                        Text(
                          'For $period',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.primaryDark,
                          ),
                        ),
                        Text(
                          'Paid ${DateFormatters.formatDate(payment.paymentDate)}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        Text(
                          payment.paymentMethod,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        if (payment.discount > 0)
                          Text(
                            'Discount ₹${payment.discount.toStringAsFixed(0)}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.info,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        if (payment.balance > 0)
                          Text(
                            'Entry Bal ₹${payment.balance.toStringAsFixed(0)}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.danger,
                              fontWeight: FontWeight.w700,
                            ),
                          )
                        else if (payment.advance > 0)
                          Text(
                            'Advance ₹${moneyInput(payment.advance)}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.info,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: (_sharingId != null && _sharingId == (payment.id ?? -1))
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.primary,
                            ),
                          )
                        : const Icon(
                            Icons.share_outlined,
                            size: 20,
                            color: AppTheme.primary,
                          ),
                    tooltip: 'Share Receipt',
                    visualDensity: VisualDensity.compact,
                    onPressed: _sharingId != null
                        ? null
                        : () => _shareReceipt(
                              context,
                              payment,
                              meta.tenantName,
                              meta.tenantPhone,
                              meta.flatNo,
                              meta.bldName,
                            ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopTable(
    BuildContext context,
    AppProvider p,
    Widget header,
    List<RentPayment> visible,
    int totalCount,
    bool hasMore,
    double availableWidth,
  ) {
    final minTableW = (availableWidth - 32).clamp(740.0, 1400.0);
    return ListView(
      padding: EdgeInsets.only(
        bottom: 104 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        header,
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Container(
          decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: minTableW),
              child: DataTable(
                headingRowColor: const WidgetStatePropertyAll(AppTheme.surfaceSubtle),
                dataRowMinHeight: 56,
                dataRowMaxHeight: 68,
                columns: const [
                  DataColumn(label: Text('Tenant')),
                  DataColumn(label: Text('Flat & Building')),
                  DataColumn(label: Text('Rent Month')),
                  DataColumn(label: Text('Payment Date')),
                  DataColumn(label: Text('Method')),
                  DataColumn(label: Text('Amount Paid'), numeric: true),
                  DataColumn(label: Text('Details')),
                  DataColumn(label: Text('Status')),
                  DataColumn(label: Text('Actions')),
                ],
                rows: visible.map((payment) {
                  final statusInfo = _statusInfo(payment);
                  final meta = _resolveMeta(p, payment);
                  final period = _formatPeriod(payment.month, payment.year);
                  final location = [
                    if (meta.flatNo.isNotEmpty) 'Flat ${meta.flatNo}',
                    if (meta.bldName.isNotEmpty) meta.bldName,
                  ].join(' · ');
                  final extras = [
                    if (payment.discount > 0)
                      'Discount ₹${payment.discount.toStringAsFixed(0)}',
                    if (payment.balance > 0)
                      'Entry Bal ₹${payment.balance.toStringAsFixed(0)}',
                    if (payment.advance > 0)
                      'Advance ₹${moneyInput(payment.advance)}',
                  ].join(' · ');

                  return DataRow(
                    onSelectChanged: (_) => _showPaymentDetails(context, payment, meta),
                    cells: [
                      DataCell(
                        Text(
                          meta.tenantName,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      DataCell(Text(location.isNotEmpty ? location : '-')),
                      DataCell(Text(period)),
                      DataCell(Text(DateFormatters.formatDate(payment.paymentDate))),
                      DataCell(Text(payment.paymentMethod)),
                      DataCell(
                        Text(
                          '₹${payment.amountPaid.toStringAsFixed(0)}',
                          style: AppTheme.moneyStyle(
                            fontSize: 14,
                            color: statusInfo.color,
                          ),
                        ),
                      ),
                      DataCell(
                        Text(
                          extras.isNotEmpty ? extras : '-',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ),
                      DataCell(
                        AppTheme.statusChip(statusInfo.label, statusInfo.color),
                      ),
                      DataCell(
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'View Details',
                              icon: const Icon(Icons.visibility_outlined, size: 19),
                              onPressed: () => _showPaymentDetails(context, payment, meta),
                            ),
                            IconButton(
                              tooltip: 'Share Receipt',
                              icon: const Icon(
                                Icons.share_outlined,
                                size: 19,
                                color: AppTheme.primary,
                              ),
                              onPressed: _sharingId != null
                                  ? null
                                  : () => _shareReceipt(
                                        context,
                                        payment,
                                        meta.tenantName,
                                        meta.tenantPhone,
                                        meta.flatNo,
                                        meta.bldName,
                                      ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                }).toList(),
              ),
            ),
          ),
          ),
        ),
        const SizedBox(height: 10),
        _buildPaginationFooter(visible.length, totalCount, hasMore),
      ],
    );
  }
}
