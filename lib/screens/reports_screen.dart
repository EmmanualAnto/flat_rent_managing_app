import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../services/receipt_service.dart';
import '../services/report_export_service.dart';
import '../theme.dart';
import '../responsive.dart';
import '../utils/date_formatters.dart';
import '../utils/rent_calculator.dart';
import '../widgets/account_menu_button.dart';
import '../widgets/app_loading.dart';
import '../widgets/rent_receipt_widget.dart';
import '../widgets/screen_skeletons.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  int? _buildingId;
  int _month = indiaNow().month;
  int _year = indiaNow().year;
  String _statusFilter = 'all';
  final _searchCtrl = TextEditingController();
  List<Map<String, dynamic>> _reportData = [];
  bool _loading = true;
  bool _hasComputedOnce = false;
  bool _showVacant = false;
  final Set<String> _collapsedBuildings = <String>{};
  int _lastDataVersion = -1;
  int _reportGeneration = 0;
  String? _exportingLabel;
  bool _sharingReceipt = false;
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    final p = context.read<AppProvider>();
    _lastDataVersion = p.writeVersion;
    if (!p.loading || p.flats.isNotEmpty) {
      // Compute synchronously when AppProvider already has data in memory so
      // switching to the Reports tab never flashes a skeleton or empty state.
      _computeReport(p, notify: false);
    } else {
      _loading = true;
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadReport({bool showLoadingIfEmpty = false}) async {
    if (!mounted) return;
    final p = context.read<AppProvider>();
    if (p.loading && p.flats.isEmpty) {
      if (!_loading) setState(() => _loading = true);
      return;
    }
    final gen = ++_reportGeneration;
    if (showLoadingIfEmpty && _reportData.isEmpty && !_loading) {
      setState(() => _loading = true);
    }
    if (!mounted || gen != _reportGeneration) return;
    _computeReport(p, notify: true);
  }

  void _computeReport(AppProvider p, {required bool notify}) {
    final gen = ++_reportGeneration;
    if (p.loading && p.flats.isEmpty) {
      if (notify && mounted) setState(() => _loading = true);
      return;
    }
    var buildingFlats = p.flats;
    if (_buildingId != null) buildingFlats = buildingFlats.where((f) => f.buildingId == _buildingId).toList();
    final month = _month;
    final year = _year;
    final search = _searchCtrl.text.trim().toLowerCase();
    final status = _statusFilter;
    final rows = <Map<String, dynamic>>[];
    for (var flat in buildingFlats) {
      final flatNumber = flat.flatNumber;
      final building = p.getBuilding(flat.buildingId);
      final buildingName = building?.buildingName ?? flat.buildingName ?? '';
      final flatLeases = p.getLeasesByFlat(flat.id!);
      final period = DateTime(year, month);
      final matches = flatLeases.where((l) {
        final end = DateTime.tryParse(l.moveOutDate ?? '');
        return !period.isBefore(l.startMonth) && (end == null || !period.isAfter(rentalMonth(end)));
      }).toList();
      if (matches.isEmpty && !_showVacant) continue;
      for (final leaseForMonth in <Lease?>[...matches, if (matches.isEmpty) null]) {
        final tenant = leaseForMonth != null ? p.getTenant(leaseForMonth.tenantId) : null;
        final rawTenantName = leaseForMonth != null
            ? (tenant?.name ?? leaseForMonth.tenantName ?? '')
            : '';
        final String? tenantName = rawTenantName.trim().isNotEmpty ? rawTenantName.trim() : null;
        if (search.isNotEmpty) {
          final flatMatches = flatNumber.toLowerCase().contains(search);
          final tenantMatches = (tenantName ?? '').toLowerCase().contains(search);
          final buildingMatches = buildingName.toLowerCase().contains(search);
          if (!flatMatches && !tenantMatches && !buildingMatches) continue;
        }
        final monthlyRent = leaseForMonth?.rate(DateTime(year, month)) ?? 0.0;
        final leasePayments = leaseForMonth != null
            ? p.getPaymentsByLease(leaseForMonth.id!)
            : const <RentPayment>[];
        double allocatedAmount = 0;
        double outstanding = 0;
        double discountThisMonth = 0;
        double netMonthRent = monthlyRent;
        double advanceAmount = 0;
        double creditApplied = 0;
        final monthPayments = leasePayments
            .where((pmt) => pmt.month == month && pmt.year == year)
            .toList();
        final paymentMethods = monthPayments.map((pmt) => pmt.paymentMethod).toSet().join(', ');
        final lastPaymentDate = monthPayments.isNotEmpty
            ? (monthPayments.map((pmt) => pmt.paymentDate).toList()..sort()).last
            : null;
        String st;
        if (tenantName == null || leaseForMonth == null) {
          st = 'vacant';
          netMonthRent = 0;
        } else {
          final preview = RentCalculator.previewCollection(
            lease: leaseForMonth,
            monthlyRent: monthlyRent,
            leasePayments: leasePayments,
            payMonth: month,
            payYear: year,
            enteredDiscount: 0,
            enteredPaid: 0,
          );
          creditApplied=preview.appliedCredit;
          discountThisMonth = preview.previousDiscount;
          netMonthRent = preview.netRentForPeriod;
          outstanding = preview.remainingPayableBeforeEntry;
          allocatedAmount = netMonthRent - outstanding;
          final creditAfter = preview.outgoingCredit - outstanding;
          if (creditAfter > 0.005) {
            st = 'advance_paid';
            advanceAmount = creditAfter;
          } else if (creditAfter >= -0.005) {
            st = 'paid';
          } else if (allocatedAmount > 0.005) {
            st = 'partial';
          } else {
            st = 'pending';
          }
        }
        if (status != 'all' && status != st) continue;
        rows.add({
          'flatNumber': flatNumber,
          'buildingName': buildingName,
          'tenantName': tenantName,
          'tenantPhone': tenant?.phone ?? leaseForMonth?.tenantPhone,
          'status': st,
          'monthlyRent': monthlyRent,
          'discount': discountThisMonth,
          'netRent': netMonthRent,
          'allocatedAmount': allocatedAmount,
          'outstanding': outstanding,
          'advanceAmount': advanceAmount,
          'cashReceived': monthPayments.fold<double>(0,(total,p)=>total+p.amountPaid),
          'advanceCreated': monthPayments.fold<double>(0,(total,p)=>total+p.advance),
          'creditApplied': creditApplied,
          'paymentMethod': paymentMethods.isNotEmpty ? paymentMethods : null,
          'paymentDate': lastPaymentDate,
          'leaseStart': leaseForMonth?.leaseStart,
          'leaseEnd': leaseForMonth?.leaseEnd,
          'leaseId': leaseForMonth?.id,
        });
      }
    }

    if (gen != _reportGeneration) return;
    if (notify) {
      if (mounted) {
        setState(() {
          _reportData = rows;
          _loading = false;
          _hasComputedOnce = true;
        });
      }
    } else {
      _reportData = rows;
      _loading = false;
      _hasComputedOnce = true;
    }
  }

  String _buildingName(AppProvider p) {
    if (_buildingId == null) return 'All Buildings';
    final b = p.buildings.firstWhere((b) => b.id == _buildingId, orElse: () => Building(buildingName: ''));
    return b.buildingName;
  }

  double get _totalNetRentDue => _reportData
      .where((r) => r['status'] != 'vacant')
      .fold<double>(
        0,
        (s, r) =>
            s +
            ((r['netRent'] as num?)?.toDouble() ??
                ((((r['monthlyRent'] as num?)?.toDouble() ?? 0) -
                        ((r['discount'] as num?)?.toDouble() ?? 0))
                    .clamp(0.0, double.infinity)
                    .toDouble())),
      );
  double get _totalCollected => _reportData.fold<double>(0, (s, r) => s + ((r['allocatedAmount'] as num?)?.toDouble() ?? 0));
  double get _totalCashReceived => _reportData.fold<double>(0, (s, r) => s + ((r['cashReceived'] as num?)?.toDouble() ?? 0));
  double get _totalCreditApplied => _reportData.fold<double>(0, (s, r) => s + ((r['creditApplied'] as num?)?.toDouble() ?? 0));
  double get _totalOutstanding => _reportData.fold<double>(0, (s, r) => s + ((r['outstanding'] as num?)?.toDouble() ?? 0));

  Color _statusColor(String status) {
    switch (status) {
      case 'paid': return AppTheme.success;
      case 'advance_paid': return AppTheme.info;
      case 'partial': return AppTheme.warning;
      case 'vacant': return AppTheme.vacant;
      case 'pending': return AppTheme.warning;
      default: return AppTheme.danger;
    }
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'paid': return 'Paid';
      case 'advance_paid': return 'Advance Paid';
      case 'partial': return 'Partial';
      case 'vacant': return 'Vacant';
      case 'pending': return 'Pending';
      default: return 'Pending';
    }
  }

  ReportExportPayload _buildExportPayload(AppProvider p) {
    return ReportExportPayload(
      month: _month,
      year: _year,
      periodLabel: '${_monthName(_month)} $_year',
      buildingLabel: _buildingName(p),
      statusFilterLabel:
          _statusFilter == 'all' ? 'All' : _statusLabel(_statusFilter),
      searchQuery: _searchCtrl.text.trim(),
      includeVacant: _showVacant,
      generatedAt: indiaNow(),
      rows: List<Map<String, dynamic>>.from(_reportData),
    );
  }

  Future<void> _runExport({
    required String loadingLabel,
    required String formatName,
    required Future<void> Function(ReportExportPayload payload) exporter,
  }) async {
    final p = context.read<AppProvider>();
    if (_exportingLabel != null || _loading || !_hasComputedOnce || p.loading) {
      return;
    }
    setState(() => _exportingLabel = loadingLabel);
    try {
      final payload = _buildExportPayload(p);
      await exporter(payload);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$formatName report ready'),
            backgroundColor: AppTheme.success,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not export $formatName report'),
            backgroundColor: AppTheme.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exportingLabel = null);
    }
  }

  Future<void> _exportPdf() => _runExport(
        loadingLabel: 'Exporting PDF...',
        formatName: 'PDF',
        exporter: ReportExportService.exportPdf,
      );

  Future<void> _exportExcel() => _runExport(
        loadingLabel: 'Exporting Excel...',
        formatName: 'Excel',
        exporter: ReportExportService.exportExcel,
      );

  Future<void> _exportCsv() => _runExport(
        loadingLabel: 'Exporting CSV...',
        formatName: 'CSV',
        exporter: ReportExportService.exportCsv,
      );

  int get _activeFilterCount {
    int c = 0;
    if (_statusFilter != 'all') c++;
    if (_showVacant) c++;
    if (_searchCtrl.text.trim().isNotEmpty) c++;
    return c;
  }

  void _resetFilters() {
    _searchCtrl.clear();
    setState(() {
      _statusFilter = 'all';
      _showVacant = false;
      _collapsedBuildings.clear();
    });
    _loadReport();
  }

  Future<void> _showPeriodPicker() async {
    int tempMonth = _month;
    int tempYear = _year;
    final years = List.generate(10, (i) => indiaNow().year - 2 + i);
    if (!years.contains(tempYear)) years.add(tempYear);
    years.sort();

    await R.showAdaptiveSheetOrDialog<void>(
      context,
      maxDialogWidth: 400,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDlg) => SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!R.isTablet(context)) AppTheme.sheetHandle(),
                  Text('Select Period', style: AppTheme.headingStyle(fontSize: 17)),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: DropdownButtonFormField<int>(
                          initialValue: tempMonth,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Month'),
                          items: List.generate(12, (i) => i + 1)
                              .map((m) => DropdownMenuItem(
                                    value: m,
                                    child: Text(_monthName(m)),
                                  ))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setDlg(() => tempMonth = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: DropdownButtonFormField<int>(
                          initialValue: tempYear,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Year'),
                          items: years
                              .map((y) => DropdownMenuItem(value: y, child: Text('$y')))
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setDlg(() => tempYear = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  ElevatedButton(
                    onPressed: () {
                      setState(() {
                        _month = tempMonth;
                        _year = tempYear;
                      });
                      Navigator.pop(dCtx);
                      _loadReport();
                    },
                    child: const Text('Apply Period'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showFilterPanel() async {
    String tempStatus = _statusFilter;
    bool tempVacant = _showVacant;
    var tempSearch=_searchCtrl.text; var resetKey=0;

    await R.showAdaptiveSheetOrDialog<void>(
      context,
      maxDialogWidth: 440,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDlg) {
          final hasAny = tempStatus != 'all' ||
              tempVacant ||
              tempSearch.trim().isNotEmpty;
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
                          'Filter Report',
                          style: AppTheme.headingStyle(fontSize: 17),
                        ),
                        if (hasAny)
                          TextButton(
                            onPressed: () {
                              tempSearch='';resetKey++;
                              setDlg(() {
                                tempStatus = 'all';
                                tempVacant = false;
                              });
                            },
                            child: const Text('Reset Filters'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key:ValueKey(resetKey), initialValue:tempSearch,
                      decoration: InputDecoration(
                        labelText: 'Search flat or tenant',
                        prefixIcon: const Icon(Icons.search, size: 19),
                        suffixIcon: tempSearch.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 17),
                                onPressed: () => setDlg(() {tempSearch='';resetKey++;}),
                              )
                            : null,
                      ),
                      onChanged: (v) => setDlg(() {tempSearch=v;}),
                    ),
                    const SizedBox(height: 14),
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
                          ('partial', 'Partial'),
                          ('pending', 'Pending'),
                          ('advance_paid', 'Advance Paid'),
                        ])
                          ChoiceChip(
                            label: Text(opt.$2),
                            selected: tempStatus == opt.$1,
                            onSelected: (_) => setDlg(() => tempStatus = opt.$1),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Include Vacant Flats',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                      value: tempVacant,
                      onChanged: (v) => setDlg(() => tempVacant = v),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () {
                              Navigator.pop(dCtx);
                              _resetFilters();
                            },
                            child: const Text('Reset Filters'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton(
                            onPressed: () {
                              _searchCtrl.text = tempSearch;
                              setState(() {
                                _statusFilter = tempStatus;
                                _showVacant = tempVacant;
                              });
                              Navigator.pop(dCtx);
                              _loadReport();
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

  String _monthName(int m) {
    const names = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return names[m - 1];
  }

  Widget _buildCompactReportHeader(AppProvider p) {
    final filterCount = _activeFilterCount;
    final bName = _buildingName(p);
    final periodText = '${_monthName(_month)} $_year';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: AppTheme.cardBg,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: Row(
            children: [
              // Compact Month / Year selector
              Tooltip(
                message: 'Change month & year',
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                  onTap: _showPeriodPicker,
                  child: Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: AppTheme.inputFill,
                      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                      border: Border.all(color: AppTheme.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.event_outlined,
                          size: 16,
                          color: AppTheme.primaryDark,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          periodText,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primaryDark,
                          ),
                        ),
                        const Icon(
                          Icons.arrow_drop_down,
                          size: 16,
                          color: AppTheme.textSecondary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Compact Building selector
              Expanded(
                child: PopupMenuButton<int?>(
                  tooltip: 'Select property',
                  initialValue: _buildingId,
                  onSelected: (v) {
                    setState(() {
                      _buildingId = v;
                      _collapsedBuildings.clear();
                    });
                    _loadReport();
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem<int?>(
                      value: null,
                      child: Text('All Buildings'),
                    ),
                    for (final b in p.buildings)
                      PopupMenuItem<int?>(
                        value: b.id,
                        child: Text(b.buildingName),
                      ),
                  ],
                  child: Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: _buildingId != null
                          ? AppTheme.lavender
                          : AppTheme.inputFill,
                      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                      border: Border.all(
                        color: _buildingId != null
                            ? AppTheme.lavenderBorder
                            : AppTheme.border,
                      ),
                    ),
                    child: Row(
                      children: [
                        if(MediaQuery.sizeOf(context).width>=380)const Icon(
                          Icons.business_outlined,
                          size: 16,
                          color: AppTheme.primaryDark,
                        ),
                        if(MediaQuery.sizeOf(context).width>=380) const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            bName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.primaryDark,
                            ),
                          ),
                        ),
                        const Icon(
                          Icons.arrow_drop_down,
                          size: 16,
                          color: AppTheme.textSecondary,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Filter panel button with active count badge
              Tooltip(
                message: 'Filter report',
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                  onTap: _showFilterPanel,
                  child: Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: filterCount > 0 ? AppTheme.lavender : AppTheme.inputFill,
                      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                      border: Border.all(
                        color: filterCount > 0 ? AppTheme.primary : AppTheme.border,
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
        ),
        if (filterCount > 0)
          Container(
            color: AppTheme.cardBg,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Row(
              children: [
                Text(
                  [
                    if (_statusFilter != 'all') _statusLabel(_statusFilter),
                    if (_showVacant) 'Vacant included',
                    if (_searchCtrl.text.trim().isNotEmpty)
                      '"${_searchCtrl.text.trim()}"',
                  ].join(' · '),
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: _resetFilters,
                  child: const Text(
                    'Reset',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (_reportData.isNotEmpty)
          SummaryBar(
            netRentDue: _totalNetRentDue,
            settledRent: _totalCollected,
            outstandingRent: _totalOutstanding,
            cashReceived: _totalCashReceived,
            creditApplied: _totalCreditApplied,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final currentVersion = p.writeVersion;
    if (currentVersion != _lastDataVersion) {
      _lastDataVersion = currentVersion;
      if (!p.loading || p.flats.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _loadReport();
        });
      }
    } else if (!p.loading && !_hasComputedOnce) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadReport();
      });
    }

    final isInitialLoading =
        (p.loading && p.flats.isEmpty) || (_loading && !_hasComputedOnce);
    final isInitialError =
        !isInitialLoading && p.error != null && p.flats.isEmpty && _reportData.isEmpty;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Reports'),
        actions: [
          if (_reportData.isNotEmpty)
            PopupMenuButton<String>(
              enabled:
                  _exportingLabel == null &&
                  !isInitialLoading &&
                  !_loading &&
                  _hasComputedOnce &&
                  !p.loading &&
                  !p.refreshing,
              icon: _exportingLabel != null
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.download_outlined),
              tooltip: _exportingLabel ?? 'Export Report',
              onSelected: (v) {
                switch (v) {
                  case 'pdf':
                    _exportPdf();
                    break;
                  case 'xlsx':
                    _exportExcel();
                    break;
                  case 'csv':
                    _exportCsv();
                    break;
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'pdf', child: ListTile(leading: Icon(Icons.picture_as_pdf), title: Text('Export PDF'), dense: true)),
                PopupMenuItem(value: 'xlsx', child: ListTile(leading: Icon(Icons.table_chart), title: Text('Export Excel'), dense: true)),
                PopupMenuItem(value: 'csv', child: ListTile(leading: Icon(Icons.text_snippet), title: Text('Export CSV'), dense: true)),
              ],
            ),
          const AccountMenuButton(),
          const SizedBox(width: 6),
        ],
      ),
      body: R.constrain(context, child: Column(children: [
        if (_exportingLabel != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: InlineLoadingPill(message: _exportingLabel!),
            ),
          ),
        if ((_loading || p.refreshing) && _reportData.isNotEmpty)
          const BrandedProgressBar(height: 2),
        Expanded(
          child: isInitialLoading
              ? const ReportsSkeleton()
              : isInitialError
                  ? ScreenErrorState(
                      message: p.error!,
                      onRetry: () => p.loadAll(),
                    )
                  : _reportData.isEmpty
                      ? ListView(
                          children: [
                            _buildCompactReportHeader(p),
                            const SizedBox(height: 64),
                            const Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.info_outline, size: 56, color: AppTheme.textSecondary),
                                SizedBox(height: 12),
                                Text(
                                  'No rent records found for selected month',
                                  style: TextStyle(fontSize: 15, color: AppTheme.textSecondary),
                                ),
                              ],
                            ),
                          ],
                        )
                      : LayoutBuilder(
                          builder: (ctx, constraints) {
                            final header = _buildCompactReportHeader(p);
                            final groups = _groupByBuilding();
                            final isWide = constraints.maxWidth >= 700;
                            if (!isWide) {
                              return _buildCompactMobileStatement(
                                ctx,
                                header,
                                groups,
                              );
                            }
                            return _buildDesktopStatement(
                              ctx,
                              header,
                              groups,
                              constraints.maxWidth,
                            );
                          },
                        ),
        )
      ])),
    );
  }

  List<({String buildingName, List<Map<String, dynamic>> rows, double pending})>
      _groupByBuilding() {
    final map = <String, List<Map<String, dynamic>>>{};
    for (final r in _reportData) {
      final bName = (r['buildingName']?.toString().isNotEmpty == true)
          ? r['buildingName'].toString()
          : 'Other';
      map.putIfAbsent(bName, () => []).add(r);
    }
    return map.entries.map((e) {
      final pending = e.value.fold<double>(
        0,
        (s, r) => s + ((r['outstanding'] as num?)?.toDouble() ?? 0),
      );
      return (buildingName: e.key, rows: e.value, pending: pending);
    }).toList();
  }

  Widget _buildCompactMobileStatement(
    BuildContext context,
    Widget header,
    List<({String buildingName, List<Map<String, dynamic>> rows, double pending})>
        groups,
  ) {
    final singleSelected = _buildingId != null || groups.length <= 1;
    // Flatten header + building headers + rows into a lazy list so header
    // scrolls away naturally and hundreds of flats render smoothly.
    final items = <Object>[header, '__COL_HEADER__'];
    for (final g in groups) {
      if (!singleSelected) {
        items.add(g);
      }
      final collapsed =
          !singleSelected && _collapsedBuildings.contains(g.buildingName);
      if (!collapsed) {
        items.addAll(g.rows);
      }
    }

    return RefreshIndicator(
      onRefresh: _loadReport,
      child: ListView.builder(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: items.length,
        itemBuilder: (ctx, i) {
          final item = items[i];
          if (item is Widget) return item;
          if (item == '__COL_HEADER__') {
            return Container(
              color: AppTheme.surfaceSubtle,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: const Row(
                children: [
                  Expanded(
                    child: Text(
                      'Flat / Tenant',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 76,
                    child: Text(
                      'Settled',
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ),
                  SizedBox(width: 10),
                  SizedBox(
                    width: 82,
                    child: Text(
                      'Pending',
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }

          if (item is ({String buildingName, List<Map<String, dynamic>> rows, double pending})) {
            final collapsed = _collapsedBuildings.contains(item.buildingName);
            return InkWell(
              onTap: () => setState(() {
                if (collapsed) {
                  _collapsedBuildings.remove(item.buildingName);
                } else {
                  _collapsedBuildings.add(item.buildingName);
                }
              }),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: const BoxDecoration(
                  color: AppTheme.lavender,
                  border: Border(
                    top: BorderSide(color: AppTheme.lavenderBorder),
                    bottom: BorderSide(color: AppTheme.lavenderBorder),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      collapsed
                          ? Icons.keyboard_arrow_right_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: AppTheme.primaryDark,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        item.buildingName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primaryDark,
                        ),
                      ),
                    ),
                    Flexible(child:FittedBox(fit:BoxFit.scaleDown, child:Text(
                      '${item.rows.length} ${item.rows.length == 1 ? 'flat' : 'flats'}',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textSecondary,
                      ),
                    ))),
                    const SizedBox(width: 10),
                    Flexible(flex:2,child:FittedBox(fit:BoxFit.scaleDown,child:Text(
                      item.pending > 0
                          ? 'Pending ₹${item.pending.toStringAsFixed(0)}'
                          : 'Settled',
                      style: AppTheme.moneyStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: item.pending > 0
                            ? AppTheme.danger
                            : AppTheme.success,
                      ),
                    ))),
                  ],
                ),
              ),
            );
          }

          final r = item as Map<String, dynamic>;
          return _buildCompactStatementRow(ctx, r);
        },
      ),
    );
  }

  Widget _buildCompactStatementRow(
    BuildContext context,
    Map<String, dynamic> r,
  ) {
    final status = r['status'] as String? ?? 'pending';
    final sColor = _statusColor(status);
    final tenantName = r['tenantName']?.toString();
    final paid = (r['allocatedAmount'] as num?)?.toDouble() ?? 0;
    final cashReceived = (r['cashReceived'] as num?)?.toDouble() ?? 0;
    final creditApplied = (r['creditApplied'] as num?)?.toDouble() ?? 0;
    final outstanding = (r['outstanding'] as num?)?.toDouble() ?? 0;
    final discount = (r['discount'] as num?)?.toDouble() ?? 0;

    return InkWell(
      onTap: () => _viewFlat(context, r),
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        decoration: const BoxDecoration(
          color: AppTheme.cardBg,
          border: Border(bottom: BorderSide(color: AppTheme.border)),
        ),
        child: Row(
          children: [
            Container(
              width: 7,
              height: 7,
              margin: const EdgeInsets.only(right: 10),
              decoration: BoxDecoration(
                color: sColor,
                shape: BoxShape.circle,
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          r['flatNumber']?.toString() ?? '-',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                      if (discount > 0) ...[
                        const SizedBox(width: 6),
                        Text(
                          'Disc ₹${discount.toStringAsFixed(0)}',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.info,
                          ),
                        ),
                      ],
                    ],
                  ),
                  Text(
                    tenantName ?? 'Vacant',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: tenantName == null
                          ? AppTheme.vacant
                          : AppTheme.textSecondary,
                      fontWeight: tenantName == null
                          ? FontWeight.w600
                          : FontWeight.normal,
                    ),
                  ),
                  if (creditApplied > 0.005 || (cashReceived - paid).abs() > 0.005)
                    Text(
                      [
                        'Cash ₹${moneyInput(cashReceived)}',
                        if (creditApplied > 0.005)
                          'Credit ₹${moneyInput(creditApplied)}',
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.info,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 76,
              child: Text(
                '₹${paid.toStringAsFixed(0)}',
                textAlign: TextAlign.end,
                style: AppTheme.moneyStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: paid > 0 ? AppTheme.success : AppTheme.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 82,
              child: Text(
                '₹${outstanding.toStringAsFixed(0)}',
                textAlign: TextAlign.end,
                style: AppTheme.moneyStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: outstanding > 0 ? AppTheme.danger : AppTheme.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDesktopStatement(
    BuildContext context,
    Widget header,
    List<({String buildingName, List<Map<String, dynamic>> rows, double pending})>
        groups,
    double availableWidth,
  ) {
    final singleSelected = _buildingId != null || groups.length <= 1;
    final minTableWidth = (availableWidth - 32).clamp(760.0, 1600.0);

    return RefreshIndicator(
      onRefresh: _loadReport,
      child: ListView.builder(
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: groups.length + 1,
        itemBuilder: (ctx, i) {
          if (i == 0) return header;
          final g = groups[i - 1];
          final collapsed =
              !singleSelected && _collapsedBuildings.contains(g.buildingName);
          return Container(
            margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!singleSelected)
                  InkWell(
                    onTap: () => setState(() {
                      if (collapsed) {
                        _collapsedBuildings.remove(g.buildingName);
                      } else {
                        _collapsedBuildings.add(g.buildingName);
                      }
                    }),
                    child: Container(
                      color: AppTheme.lavender,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            collapsed
                                ? Icons.keyboard_arrow_right_rounded
                                : Icons.keyboard_arrow_down_rounded,
                            size: 20,
                            color: AppTheme.primaryDark,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              g.buildingName,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.primaryDark,
                              ),
                            ),
                          ),
                          Text(
                            '${g.rows.length} ${g.rows.length == 1 ? 'flat' : 'flats'}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Text(
                            g.pending > 0
                                ? 'Pending ₹${g.pending.toStringAsFixed(0)}'
                                : 'All Settled',
                            style: AppTheme.moneyStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: g.pending > 0
                                  ? AppTheme.danger
                                  : AppTheme.success,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (!collapsed)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minWidth: minTableWidth),
                      child: ReportDataTable(
                        reportData: g.rows,
                        month: _month,
                        year: _year,
                        onViewFlat: _viewFlat,
                        onViewPayments: _viewPayments,
                        onShareReceipt: (r) => _shareReceipt(r),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _viewFlat(BuildContext ctx, Map<String, dynamic> r) {
    final bld = r['buildingName']?.toString() ?? '';
    final status = r['status']?.toString() ?? 'pending';
    final monthlyRent = (r['monthlyRent'] as num?)?.toDouble() ?? 0;
    final discount = (r['discount'] as num?)?.toDouble() ?? 0;
    final netRent = (monthlyRent - discount).clamp(0, monthlyRent).toDouble();
    final paid = (r['allocatedAmount'] as num?)?.toDouble() ?? 0;
    final outstanding = (r['outstanding'] as num?)?.toDouble() ?? 0;

    showDialog(
      context: ctx,
      builder: (dCtx) => AlertDialog(
        title: Text('Flat ${r['flatNumber']}${bld.isNotEmpty ? ' · $bld' : ''}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _dlgRow('Tenant', r['tenantName']?.toString() ?? 'Vacant'),
              _dlgRow('Status', _statusLabel(status)),
              const Divider(height: 16),
              _dlgRow('Original Rent', '₹${monthlyRent.toStringAsFixed(0)}'),
              if (discount > 0)
                _dlgRow('Discount', '-₹${discount.toStringAsFixed(0)}'),
              _dlgRow('Net Payable', '₹${netRent.toStringAsFixed(0)}'),
              _dlgRow('Settled Amount', '₹${paid.toStringAsFixed(0)}'),
              if (r['cashReceived'] != null)
                _dlgRow('Cash received', '₹${moneyInput(r['cashReceived'])}'),
              if ((r['creditApplied'] ?? 0) > 0)
                _dlgRow('Prior credit applied', '₹${moneyInput(r['creditApplied'])}'),
              if ((r['advanceCreated'] ?? 0) > 0)
                _dlgRow('Advance recorded', '₹${moneyInput(r['advanceCreated'])}'),
              _dlgRow('Outstanding', '₹${outstanding.toStringAsFixed(0)}'),
              if (r['paymentMethod'] != null)
                _dlgRow('Method', r['paymentMethod'].toString()),
              if (r['paymentDate'] != null)
                _dlgRow('Paid Date', DateFormatters.formatDate(r['paymentDate'])),
              if (r['leaseStart'] != null || r['leaseEnd'] != null)
                _dlgRow('Lease', '${DateFormatters.formatDate(r['leaseStart'])} → ${DateFormatters.formatDate(r['leaseEnd'])}'),
            ],
          ),
        ),
        actions: [
          if (r['leaseId'] != null)
            TextButton(
              onPressed: () {
                Navigator.pop(dCtx);
                _viewPayments(ctx, r);
              },
              child: const Text('Payments'),
            ),
          if (status == 'paid' || status == 'advance_paid')
            TextButton(
              onPressed: () {
                Navigator.pop(dCtx);
                _shareReceipt(r);
              },
              child: const Text('Share Receipt'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _dlgRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: Text(
              label,
              style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
            ),
          ),
          Expanded(
            flex: 6,
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _viewPayments(BuildContext ctx, Map<String, dynamic> r) {
    final leaseId = r['leaseId'] as int?;
    if (leaseId == null) return;
    final p = ctx.read<AppProvider>();
    final payments = p.getPaymentsByLease(leaseId);
    showDialog(
        context: ctx,
        builder: (_) => AlertDialog(
              title: Text('Payments - ${r['flatNumber']}'),
              content: SizedBox(
                width: double.maxFinite,
                child: payments.isEmpty
                    ? const Text('No payments recorded for this lease.')
                    : ListView(
                        shrinkWrap: true,
                        children: payments
                            .map((pmt) => ListTile(
                                  dense: true,
                                  title: Text('₹${pmt.amountPaid.toStringAsFixed(0)} · ${pmt.month}/${pmt.year}'),
                                  subtitle: Text('${pmt.paymentMethod} · ${DateFormatters.formatDate(pmt.paymentDate)}'),
                                  trailing: AppTheme.statusChip(
                                    pmt.settled ? 'Settled' : _statusLabel(pmt.status),
                                    pmt.settled ? AppTheme.success : _statusColor(pmt.status),
                                  ),
                                ))
                            .toList(),
                      ),
              ),
            ));
  }

  Future<void> _shareReceipt(Map<String, dynamic> r) async {
    if (_sharingReceipt) return;
    final p = context.read<AppProvider>();
    final leaseId = r['leaseId'] as int?;
    final leasePayments = leaseId != null
        ? p.getPaymentsByLease(leaseId)
        : const <RentPayment>[];
    final data = ReceiptData.fromReportRow(
      r,
      month: _month,
      year: _year,
      leasePayments: leasePayments,
    );
    setState(() => _sharingReceipt = true);
    try {
      await ReceiptService.shareReceiptImage(context, data: data);
    } finally {
      if (mounted) setState(() => _sharingReceipt = false);
    }
  }
}

class SummaryBar extends StatelessWidget {
  final double netRentDue;
  final double settledRent;
  final double outstandingRent;
  final double cashReceived;
  final double creditApplied;

  const SummaryBar({
    super.key,
    required this.netRentDue,
    required this.settledRent,
    required this.outstandingRent,
    this.cashReceived = 0,
    this.creditApplied = 0,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppTheme.cardBg,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _metric(
                  'Net Rent Due',
                  '₹${netRentDue.toStringAsFixed(0)}',
                  AppTheme.primaryDark,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _metric(
                  'Settled Rent',
                  '₹${settledRent.toStringAsFixed(0)}',
                  AppTheme.success,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _metric(
                  'Outstanding',
                  '₹${outstandingRent.toStringAsFixed(0)}',
                  outstandingRent > 0 ? AppTheme.danger : AppTheme.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: _metric(
                  'Cash Received',
                  '₹${moneyInput(cashReceived)}',
                  cashReceived > 0 ? AppTheme.primary : AppTheme.textSecondary,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _metric(
                  'Credit Applied',
                  '₹${moneyInput(creditApplied)}',
                  creditApplied > 0 ? AppTheme.info : AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _metric(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: AppTheme.insetDecoration(
        radius: AppTheme.radiusSm,
        color: AppTheme.inputFill,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: AppTheme.moneyStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// Report data table (desktop & tablet financial statement)
class ReportDataTable extends StatelessWidget {
  final List<Map<String, dynamic>> reportData;
  final int month;
  final int year;
  final Function(BuildContext, Map<String, dynamic>) onViewFlat;
  final Function(BuildContext, Map<String, dynamic>) onViewPayments;
  final Function(Map<String, dynamic>) onShareReceipt;

  const ReportDataTable({
    super.key,
    required this.reportData,
    required this.month,
    required this.year,
    required this.onViewFlat,
    required this.onViewPayments,
    required this.onShareReceipt,
  });

  Color _statusColor(String status) {
    switch (status) {
      case 'paid': return AppTheme.success;
      case 'advance_paid': return AppTheme.info;
      case 'partial': return AppTheme.warning;
      case 'vacant': return AppTheme.vacant;
      case 'pending': return AppTheme.warning;
      default: return AppTheme.danger;
    }
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'paid': return 'Paid';
      case 'advance_paid': return 'Advance Paid';
      case 'partial': return 'Partial';
      case 'vacant': return 'Vacant';
      case 'pending': return 'Pending';
      default: return 'Pending';
    }
  }

  @override
  Widget build(BuildContext context) {
    return DataTable(
      headingRowColor: WidgetStateProperty.all(AppTheme.surfaceSubtle),
      headingRowHeight: 40,
      dataRowMinHeight: 44,
      dataRowMaxHeight: 52,
      columnSpacing: 16,
      columns: const [
        DataColumn(label: Text('Flat', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
        DataColumn(label: Text('Tenant', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
        DataColumn(label: Text('Original Rent', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)), numeric: true),
        DataColumn(label: Text('Discount', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)), numeric: true),
        DataColumn(label: Text('Net Rent', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)), numeric: true),
        DataColumn(label: Text('Settled', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)), numeric: true),
        DataColumn(label: Text('Cash Received', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)), numeric: true),
        DataColumn(label: Text('Credit Applied', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)), numeric: true),
        DataColumn(label: Text('Pending', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)), numeric: true),
        DataColumn(label: Text('Status', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
        DataColumn(label: Text('Actions', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
      ],
      rows: reportData.map((r) {
        final status = r['status'] as String? ?? 'pending';
        final sColor = _statusColor(status);
        final originalRent = (r['monthlyRent'] as num?)?.toDouble() ?? 0;
        final discount = (r['discount'] as num?)?.toDouble() ?? 0;
        final netRent = (originalRent - discount).clamp(0, originalRent).toDouble();
        final settled = (r['allocatedAmount'] as num?)?.toDouble() ?? 0;
        final cashReceived = (r['cashReceived'] as num?)?.toDouble() ?? 0;
        final creditApplied = (r['creditApplied'] as num?)?.toDouble() ?? 0;
        final pending = (r['outstanding'] as num?)?.toDouble() ?? 0;

        return DataRow(
          onSelectChanged: (_) => onViewFlat(context, r),
          cells: [
            DataCell(Text(
              r['flatNumber']?.toString() ?? '',
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            )),
            DataCell(Text(
              r['tenantName']?.toString() ?? 'Vacant',
              style: TextStyle(
                fontSize: 13,
                color: r['tenantName'] == null
                    ? AppTheme.vacant
                    : AppTheme.textPrimary,
              ),
            )),
            DataCell(Text('₹${originalRent.toStringAsFixed(0)}', style: AppTheme.moneyStyle(fontSize: 12.5, fontWeight: FontWeight.w600))),
            DataCell(Text(
              discount > 0 ? '-₹${discount.toStringAsFixed(0)}' : '-',
              style: AppTheme.moneyStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: discount > 0 ? AppTheme.info : AppTheme.textSecondary,
              ),
            )),
            DataCell(Text('₹${netRent.toStringAsFixed(0)}', style: AppTheme.moneyStyle(fontSize: 12.5, fontWeight: FontWeight.w600))),
            DataCell(Text(
              '₹${settled.toStringAsFixed(0)}',
              style: AppTheme.moneyStyle(
                fontSize: 12.5,
                color: settled > 0 ? AppTheme.success : AppTheme.textSecondary,
              ),
            )),
            DataCell(Text(
              cashReceived > 0 ? '₹${moneyInput(cashReceived)}' : '-',
              style: AppTheme.moneyStyle(
                fontSize: 12.5,
                color: cashReceived > 0 ? AppTheme.primary : AppTheme.textSecondary,
              ),
            )),
            DataCell(Text(
              creditApplied > 0 ? '₹${moneyInput(creditApplied)}' : '-',
              style: AppTheme.moneyStyle(
                fontSize: 12.5,
                color: creditApplied > 0 ? AppTheme.info : AppTheme.textSecondary,
              ),
            )),
            DataCell(Text(
              '₹${pending.toStringAsFixed(0)}',
              style: AppTheme.moneyStyle(
                fontSize: 12.5,
                color: pending > 0 ? AppTheme.danger : AppTheme.textSecondary,
              ),
            )),
            DataCell(AppTheme.statusChip(_statusLabel(status), sColor)),
            DataCell(Row(mainAxisSize: MainAxisSize.min, children: [
              _actionIcon(Icons.visibility_outlined, 'View', () => onViewFlat(context, r)),
              if (r['leaseId'] != null)
                _actionIcon(Icons.history, 'Payments', () => onViewPayments(context, r)),
              if (status == 'paid' || status == 'advance_paid')
                _actionIcon(Icons.share_outlined, 'Share Receipt', () => onShareReceipt(r)),
            ])),
          ],
        );
      }).toList(),
    );
  }

  Widget _actionIcon(IconData icon, String tooltip, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(icon, size: 18, color: AppTheme.primary),
        ),
      ),
    );
  }
}
