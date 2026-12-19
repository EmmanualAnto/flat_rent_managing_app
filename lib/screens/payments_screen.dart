import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../responsive.dart';
import '../services/whatsapp_helper.dart';
import '../theme.dart';
import '../widgets/account_menu_button.dart';
import '../widgets/app_fab.dart';
import '../widgets/app_loading.dart';
import '../widgets/screen_skeletons.dart';
import 'collect_rent_screen.dart';
import 'tenant_details_screen.dart';

class PaymentsScreen extends StatefulWidget {
  const PaymentsScreen({super.key});

  @override
  State<PaymentsScreen> createState() => _PaymentsScreenState();
}

class _PaymentsScreenState extends State<PaymentsScreen> {
  static const _monthNames = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  final _searchCtrl = TextEditingController();
  String _statusFilter = 'all';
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

  ({String label, Color color}) _statusInfo(RentPayment payment) {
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

      if (q.isNotEmpty) {
        final meta = _resolveMeta(p, payment);
        final period = _formatPeriod(payment.month, payment.year).toLowerCase();
        final matches = meta.tenantName.toLowerCase().contains(q) ||
            meta.flatNo.toLowerCase().contains(q) ||
            meta.bldName.toLowerCase().contains(q) ||
            payment.paymentMethod.toLowerCase().contains(q) ||
            payment.paymentDate.toLowerCase().contains(q) ||
            period.contains(q);
        if (!matches) return false;
      }
      return true;
    }).toList();

    list.sort((a, b) {
      final dateCmp = b.paymentDate.compareTo(a.paymentDate);
      if (dateCmp != 0) return dateCmp;
      return (b.id ?? 0).compareTo(a.id ?? 0);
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
    if (phone.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No phone number for this tenant')),
      );
      return;
    }
    setState(() => _sharingId = payment.id ?? -1);
    try {
      await WhatsAppHelper.sendPaymentReceipt(
        phone: phone,
        tenantName: tenantName,
        amountPaid: payment.amountPaid,
        monthYear: _formatPeriod(payment.month, payment.year),
        flatNumber: flatNo.isNotEmpty ? flatNo : null,
        buildingName: bldName.isNotEmpty ? bldName : null,
        paymentMethod: payment.paymentMethod,
        date: payment.paymentDate,
        balance: payment.balance > 0 ? payment.balance : 0,
        originalRent: payment.monthlyRent,
        discount: payment.discount,
        netPayable: payment.amount,
        advancePayment: payment.balance < 0 ? -payment.balance : 0,
      );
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
                      _detailRow('Payment Date', payment.paymentDate),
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
                      if (payment.balance > 0) ...[
                        const Divider(height: 1),
                        _detailRow(
                          'Remaining Balance',
                          '₹${payment.balance.toStringAsFixed(0)}',
                          valueColor: AppTheme.danger,
                          isMoney: true,
                        ),
                      ] else if (payment.balance < 0) ...[
                        const Divider(height: 1),
                        _detailRow(
                          'Advance Payment',
                          '₹${(-payment.balance).toStringAsFixed(0)}',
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

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final filtered = _filteredPayments(p);
    final filteredTotal = filtered.fold<double>(0, (s, item) => s + item.amountPaid);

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
                        Container(
                          decoration: const BoxDecoration(
                            color: AppTheme.cardBg,
                            border: Border(bottom: BorderSide(color: AppTheme.border)),
                          ),
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                          child: Column(
                            children: [
                              TextField(
                                controller: _searchCtrl,
                                decoration: InputDecoration(
                                  hintText: 'Search tenant, flat, building, method...',
                                  isDense: true,
                                  prefixIcon: const Icon(Icons.search, size: 20),
                                  suffixIcon: _searchCtrl.text.isNotEmpty
                                      ? IconButton(
                                          icon: const Icon(Icons.clear, size: 18),
                                          onPressed: () {
                                            _searchCtrl.clear();
                                            setState(() {});
                                          },
                                        )
                                      : null,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                ),
                                onChanged: (_) => setState(() {}),
                              ),
                              const SizedBox(height: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: AppTheme.insetDecoration(
                                  radius: AppTheme.radiusMd,
                                  color: AppTheme.lavender.withValues(alpha: 0.55),
                                  borderColor: AppTheme.lavenderBorder,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    const Icon(
                                      Icons.account_balance_wallet_outlined,
                                      size: 16,
                                      color: AppTheme.primaryDark,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Wrap(
                                        alignment: WrapAlignment.spaceBetween,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        spacing: 8,
                                        runSpacing: 2,
                                        children: [
                                          Text(
                                            '${filtered.length} ${filtered.length == 1 ? 'record' : 'records'}',
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                              color: AppTheme.primaryDark,
                                            ),
                                          ),
                                          Text(
                                            '₹${filteredTotal.toStringAsFixed(0)} collected',
                                            style: AppTheme.moneyStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w800,
                                              color: AppTheme.primaryDark,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 8),
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    for (final opt in const [
                                      ('all', 'All'),
                                      ('paid', 'Paid'),
                                      ('settled', 'Settled'),
                                      ('partial', 'Partial'),
                                      ('not_paid', 'Pending'),
                                    ])
                                      Padding(
                                        padding: const EdgeInsets.only(right: 6),
                                        child: ChoiceChip(
                                          label: Text(
                                            opt.$2,
                                            style: const TextStyle(fontSize: 12),
                                          ),
                                          selected: _statusFilter == opt.$1,
                                          onSelected: (_) =>
                                              setState(() => _statusFilter = opt.$1),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        Expanded(
                          child: filtered.isEmpty
                              ? const Center(
                                  child: Text(
                                    'No matching payments',
                                    style: TextStyle(color: AppTheme.textSecondary),
                                  ),
                                )
                              : ListView.builder(
                                  keyboardDismissBehavior:
                                      ScrollViewKeyboardDismissBehavior.onDrag,
                                  padding: EdgeInsets.fromLTRB(
                                    16,
                                    10,
                                    16,
                                    104 + MediaQuery.paddingOf(context).bottom,
                                  ),
                                  itemCount: filtered.length,
                                  itemBuilder: (_, i) {
                                    final payment = filtered[i];
                                    final statusInfo = _statusInfo(payment);
                                    final meta = _resolveMeta(p, payment);
                                    final period = _formatPeriod(payment.month, payment.year);
                                    final location = [
                                      if (meta.flatNo.isNotEmpty) 'Flat ${meta.flatNo}',
                                      if (meta.bldName.isNotEmpty) meta.bldName,
                                    ].join(' · ');

                                    return Container(
                                      margin: const EdgeInsets.only(bottom: 12),
                                      decoration: AppTheme.cardDecoration(
                                        radius: AppTheme.radiusLg,
                                      ),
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
                                                    background:
                                                        statusInfo.color.withValues(alpha: 0.12),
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
                                                          'Paid ${payment.paymentDate}',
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
                                                          ),
                                                      ],
                                                    ),
                                                  ),
                                                  IconButton(
                                                    icon: (_sharingId != null &&
                                                            _sharingId == (payment.id ?? -1))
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
}
