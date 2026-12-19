import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:provider/provider.dart';
import 'package:csv/csv.dart';
import 'package:excel/excel.dart' hide Border;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../services/whatsapp_helper.dart';
import '../theme.dart';
import '../responsive.dart';
import '../utils/rent_calculator.dart';
import '../widgets/account_menu_button.dart';
import '../widgets/app_loading.dart';
import '../widgets/brand_logo.dart';
import '../widgets/screen_skeletons.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  int? _buildingId;
  int _month = DateTime.now().month;
  int _year = DateTime.now().year;
  String _statusFilter = 'all';
  final _searchCtrl = TextEditingController();
  List<Map<String, dynamic>> _reportData = [];
  bool _loading = true;
  bool _hasComputedOnce = false;
  bool _showVacant = false;
  int _lastDataVersion = -1;
  int _reportGeneration = 0;
  String? _exportingLabel;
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
      Lease? leaseForMonth;
      for (var l in flatLeases) {
        final startParts = l.leaseStart.split('-');
        if (startParts.length < 3) continue;
        final startY = int.tryParse(startParts[0]) ?? 0;
        final startM = int.tryParse(startParts[1]) ?? 0;
        if (startY > year || (startY == year && startM > month)) continue;
        final endStr = l.moveOutDate ?? l.leaseEnd;
        final endParts = endStr.split('-');
        if (endParts.length >= 3) {
          final endY = int.tryParse(endParts[0]) ?? 9999;
          final endM = int.tryParse(endParts[1]) ?? 9999;
          if (endY < year || (endY == year && endM < month)) continue;
        }
        leaseForMonth = l;
        break;
      }
      if (leaseForMonth == null) {
        if (!_showVacant) continue;
      }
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
      final monthlyRent = leaseForMonth != null ? p.rentFor(leaseForMonth) : flat.monthlyRent;
      final leasePayments = leaseForMonth != null ? p.getPaymentsByLease(leaseForMonth.id!) : const <RentPayment>[];
      double allocatedAmount = 0;
      double outstanding = 0;
      double discountThisMonth = 0;
      final monthPayments = leasePayments.where((pmt) => pmt.month == month && pmt.year == year).toList();
      final paymentMethods = monthPayments.map((pmt) => pmt.paymentMethod).toSet().join(', ');
      final lastPaymentDate = monthPayments.isNotEmpty
          ? (monthPayments.map((pmt) => pmt.paymentDate).toList()..sort()).last
          : null;
      String st;
      if (tenantName == null || leaseForMonth == null) {
        st = 'vacant';
      } else {
        final sp = leaseForMonth.leaseStart.split('-');
        final sy = sp.length >= 3 ? int.tryParse(sp[0]) ?? year : year;
        final sm = sp.length >= 2 ? int.tryParse(sp[1]) ?? month : month;
        final monthsCount = (year - sy) * 12 + (month - sm) + 1;
        final count = monthsCount > 0 ? monthsCount : 0;

        double discountsThroughMonth = 0;
        double discountsBeforeMonth = 0;
        for (int i = 0; i < count; i++) {
          final m = ((sm + i - 1) % 12) + 1;
          final y = sy + ((sm + i - 1) ~/ 12);
          final mDisc = RentCalculator.monthDiscount(leasePayments, m, y, monthlyRent);
          discountsThroughMonth += mDisc;
          if (i < count - 1) discountsBeforeMonth += mDisc;
        }
        discountThisMonth = RentCalculator.monthDiscount(leasePayments, month, year, monthlyRent);
        final totalPaid = leasePayments.fold<double>(0, (s, pmt) => s + pmt.amountPaid);

        // Rent owed from the start of the lease through the report month.
        final rentDue = monthlyRent * count - discountsThroughMonth;
        final rentDueBefore = monthlyRent * (count > 0 ? count - 1 : 0) - discountsBeforeMonth;

        // Every payment counts as credit, including advance payments made
        // before the lease started or for future months. Discounts reduce the
        // net rent due for the month and are never counted as cash collected.
        final netMonthRent = (monthlyRent - discountThisMonth).clamp(0.0, monthlyRent).toDouble();
        final creditBefore = totalPaid - rentDueBefore;
        allocatedAmount = creditBefore.clamp(0.0, netMonthRent).toDouble();
        outstanding = (netMonthRent - allocatedAmount).clamp(0.0, double.infinity).toDouble();

        final creditAfter = totalPaid - rentDue;
        if (creditAfter > 0.5) {
          st = 'advance_paid';
        } else if (creditAfter >= -0.5) {
          st = 'paid';
        } else if (allocatedAmount > 0.5) {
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
        'allocatedAmount': allocatedAmount,
        'outstanding': outstanding,
        'paymentMethod': paymentMethods.isNotEmpty ? paymentMethods : null,
        'paymentDate': lastPaymentDate,
        'leaseStart': leaseForMonth?.leaseStart,
        'leaseEnd': leaseForMonth?.leaseEnd,
        'leaseId': leaseForMonth?.id,
      });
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

  int get _totalFlats => _reportData.length;
  int get _occupiedFlats => _reportData.where((r) => r['tenantName'] != null).length;
  int get _vacantFlats => _reportData.where((r) => r['tenantName'] == null).length;
  int get _paidFlats => _reportData.where((r) => r['status'] == 'paid' || r['status'] == 'advance_paid').length;
  int get _pendingFlats => _reportData.where((r) => r['status'] == 'pending').length;
  int get _partialFlats => _reportData.where((r) => r['status'] == 'partial').length;
  int get _advancePaidFlats => _reportData.where((r) => r['status'] == 'advance_paid').length;
  double get _totalRentExpected => _reportData.fold<double>(0, (s, r) => s + ((r['monthlyRent'] as num?)?.toDouble() ?? 0));
  double get _totalCollected => _reportData.fold<double>(0, (s, r) => s + ((r['allocatedAmount'] as num?)?.toDouble() ?? 0));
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

  List<List<String>> _csvRows() {
    final rows = <List<String>>[
      ['Building', 'Flat No', 'Tenant Name', 'Status', 'Monthly Rent', 'Discount', 'Allocated Paid', 'Outstanding', 'Method', 'Paid Date', 'Lease End Date']
    ];
    for (var r in _reportData) {
      rows.add([
        r['buildingName']?.toString() ?? '',
        r['flatNumber']?.toString() ?? '',
        r['tenantName']?.toString() ?? 'Vacant',
        _statusLabel(r['status']?.toString() ?? 'pending'),
        ((r['monthlyRent'] as num?)?.toDouble() ?? 0).toStringAsFixed(0),
        ((r['discount'] as num?)?.toDouble() ?? 0).toStringAsFixed(0),
        ((r['allocatedAmount'] as num?)?.toDouble() ?? 0).toStringAsFixed(0),
        ((r['outstanding'] as num?)?.toDouble() ?? 0).toStringAsFixed(0),
        r['paymentMethod']?.toString() ?? '-',
        r['paymentDate']?.toString() ?? '-',
        r['leaseEnd']?.toString() ?? '-',
      ]);
    }
    return rows;
  }

  Future<void> _exportPdf() async {
    if (_exportingLabel != null) return;
    setState(() => _exportingLabel = 'Exporting PDF...');
    try {
      final doc = pw.Document();
      final name = _buildingName(context.read<AppProvider>());
      final safeName = name.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
      pw.MemoryImage? logoImage;
      try {
        final logoBytes = await rootBundle.load(BrandAssets.receipt);
        logoImage = pw.MemoryImage(logoBytes.buffer.asUint8List());
      } catch (_) {}
      doc.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        build: (ctx) => [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'Monthly Report - $name ($_month/$_year)',
                    style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
                  ),
                ],
              ),
              if (logoImage != null) pw.Image(logoImage, height: 32),
            ],
          ),
          pw.SizedBox(height: 10),
          pw.Divider(),
          pw.SizedBox(height: 8),
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9),
            cellStyle: const pw.TextStyle(fontSize: 8),
            data: _csvRows(),
          ),
          pw.SizedBox(height: 16),
          pw.Paragraph(text: 'Summary: Total: $_totalFlats, Occupied: $_occupiedFlats, Vacant: $_vacantFlats'),
          pw.Paragraph(text: 'Paid: $_paidFlats, Pending: $_pendingFlats, Partial: $_partialFlats, Advance Paid: $_advancePaidFlats'),
          pw.Paragraph(text: 'Expected: Rs.${_totalRentExpected.toStringAsFixed(0)}, Collected: Rs.${_totalCollected.toStringAsFixed(0)}, Outstanding: Rs.${_totalOutstanding.toStringAsFixed(0)}'),
        ],
      ));
      await Printing.sharePdf(bytes: await doc.save(), filename: 'monthly_report_${safeName}_$_month-$_year.pdf');
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not export PDF report'),
            backgroundColor: AppTheme.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exportingLabel = null);
    }
  }

  Future<void> _exportExcel() async {
    if (_exportingLabel != null) return;
    setState(() => _exportingLabel = 'Exporting Excel...');
    try {
      final excel = Excel.createExcel();
      final sheet = excel['Report'];
      if (excel.sheets.containsKey('Sheet1')) {
        excel.delete('Sheet1');
      }
      final rows = _csvRows();
      for (var data in rows) {
        sheet.appendRow(data.map((s) => TextCellValue(s) as CellValue?).toList());
      }
      sheet.appendRow([TextCellValue('')]);
      sheet.appendRow([
        TextCellValue('Totals'),
        TextCellValue('$_totalFlats flats ($_occupiedFlats occupied, $_vacantFlats vacant)'),
        TextCellValue(''),
        TextCellValue(''),
        TextCellValue(_totalRentExpected.toStringAsFixed(0)),
        TextCellValue(''),
        TextCellValue(_totalCollected.toStringAsFixed(0)),
        TextCellValue(_totalOutstanding.toStringAsFixed(0)),
      ]);
      final fileBytes = excel.save();
      if (fileBytes == null) return;
      final name = 'monthly_report_$_month-$_year.xlsx';
      if (kIsWeb) {
        await Share.shareXFiles([XFile.fromData(Uint8List.fromList(fileBytes), mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', name: name)], text: 'Monthly Report');
      } else {
        final dir = await getTemporaryDirectory();
        final file = File('${dir.path}/$name');
        await file.writeAsBytes(fileBytes);
        await Share.shareXFiles([XFile(file.path)], text: 'Monthly Report');
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not export Excel report'),
            backgroundColor: AppTheme.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exportingLabel = null);
    }
  }

  Future<void> _exportCsv() async {
    if (_exportingLabel != null) return;
    setState(() => _exportingLabel = 'Exporting CSV...');
    try {
      final rows = _csvRows();
      final csv = const ListToCsvConverter().convert(rows);
      final name = 'monthly_report_$_month-$_year.csv';
      if (kIsWeb) {
        await Share.shareXFiles([XFile.fromData(utf8.encode(csv), mimeType: 'text/csv', name: name)], text: 'Monthly Report');
      } else {
        final dir = await getTemporaryDirectory();
        final file = File('${dir.path}/$name');
        await file.writeAsString(csv);
        await Share.shareXFiles([XFile(file.path)], text: 'Monthly Report');
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not export CSV report'),
            backgroundColor: AppTheme.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exportingLabel = null);
    }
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
              enabled: _exportingLabel == null && !isInitialLoading && !p.loading,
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
        FiltersSection(
          buildingId: _buildingId,
          buildings: p.buildings,
          month: _month,
          year: _year,
          statusFilter: _statusFilter,
          searchCtrl: _searchCtrl,
          showVacant: _showVacant,
          onBuildingChanged: (v) {
            setState(() => _buildingId = v);
            _loadReport();
          },
          onMonthChanged: (v) {
            setState(() => _month = v!);
            _loadReport();
          },
          onYearChanged: (v) {
            setState(() => _year = v!);
            _loadReport();
          },
          onStatusChanged: (v) {
            setState(() => _statusFilter = v!);
            _loadReport();
          },
          onSearchChanged: () {
            _searchDebounce?.cancel();
            _searchDebounce = Timer(const Duration(milliseconds: 250), () {
              if (mounted) _loadReport();
            });
          },
          onShowVacantChanged: (v) {
            setState(() => _showVacant = v);
            _loadReport();
          },
        ),
        if (_reportData.isNotEmpty)
          SummaryBar(
            totalFlats: _totalFlats,
            occupiedFlats: _occupiedFlats,
            vacantFlats: _vacantFlats,
            paidFlats: _paidFlats,
            pendingFlats: _pendingFlats,
            partialFlats: _partialFlats,
            advancePaidFlats: _advancePaidFlats,
            totalRentExpected: _totalRentExpected,
            totalCollected: _totalCollected,
            totalOutstanding: _totalOutstanding,
          ),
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
        const Divider(height: 1),
        Expanded(
          child: isInitialLoading
              ? const ReportsSkeleton()
              : isInitialError
                  ? ScreenErrorState(
                      message: p.error!,
                      onRetry: () => p.loadAll(),
                    )
                  : _reportData.isEmpty
                      ? const Center(
                          child: Column(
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
                        )
                      : LayoutBuilder(
                          builder: (ctx, constraints) {
                            if (constraints.maxWidth < 600) {
                              return RefreshIndicator(
                                onRefresh: _loadReport,
                                child: ListView.builder(
                                  keyboardDismissBehavior:
                                      ScrollViewKeyboardDismissBehavior.onDrag,
                                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                                  itemCount: _reportData.length,
                                  itemBuilder: (_, i) => _buildMobileReportCard(ctx, _reportData[i]),
                                ),
                              );
                            }
                            final minTableWidth =
                                (constraints.maxWidth - 32).clamp(720.0, 1600.0);
                            return RefreshIndicator(
                              onRefresh: _loadReport,
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.all(16),
                                child: Container(
                                  decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
                                  clipBehavior: Clip.antiAlias,
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(minWidth: minTableWidth),
                                      child: ReportDataTable(
                                        reportData: _reportData,
                                        month: _month,
                                        year: _year,
                                        onViewFlat: _viewFlat,
                                        onViewPayments: _viewPayments,
                                        onShareReceipt: (r) => _shareReceipt(r),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
        )
      ])),
    );
  }

  Widget _buildMobileReportCard(BuildContext context, Map<String, dynamic> r) {
    final status = r['status'] as String? ?? 'pending';
    final sColor = _statusColor(status);
    final bld = r['buildingName']?.toString() ?? '';
    final tenantName = r['tenantName']?.toString();
    final rent = (r['monthlyRent'] as num?)?.toDouble() ?? 0;
    final paid = (r['allocatedAmount'] as num?)?.toDouble() ?? 0;
    final outstanding = (r['outstanding'] as num?)?.toDouble() ?? 0;
    final discount = (r['discount'] as num?)?.toDouble() ?? 0;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        onTap: () => _viewFlat(context, r),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Flat ${r['flatNumber'] ?? ''}${bld.isNotEmpty ? ' · $bld' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          tenantName ?? 'Vacant',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: tenantName == null
                                ? AppTheme.vacant
                                : AppTheme.textSecondary,
                            fontWeight: tenantName == null
                                ? FontWeight.w600
                                : FontWeight.normal,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  AppTheme.statusChip(_statusLabel(status), sColor),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: AppTheme.insetDecoration(radius: AppTheme.radiusMd),
                child: Row(
                  children: [
                    Expanded(
                      child: _reportMetric('Rent', '₹${rent.toStringAsFixed(0)}'),
                    ),
                    Expanded(
                      child: _reportMetric(
                        'Paid',
                        '₹${paid.toStringAsFixed(0)}',
                        color: AppTheme.success,
                      ),
                    ),
                    Expanded(
                      child: _reportMetric(
                        'Outstanding',
                        '₹${outstanding.toStringAsFixed(0)}',
                        color: outstanding > 0 ? AppTheme.danger : AppTheme.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              if (discount > 0 || r['paymentMethod'] != null) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 10,
                  runSpacing: 4,
                  children: [
                    if (discount > 0)
                      Text(
                        'Discount ₹${discount.toStringAsFixed(0)}',
                        style: const TextStyle(fontSize: 12, color: AppTheme.info),
                      ),
                    if (r['paymentMethod'] != null)
                      Text(
                        '${r['paymentMethod']}${r['paymentDate'] != null ? ' · ${r['paymentDate']}' : ''}',
                        style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    TextButton.icon(
                      onPressed: () => _viewFlat(context, r),
                      icon: const Icon(Icons.visibility_outlined, size: 17),
                      label: const Text('Details'),
                    ),
                    if (r['leaseId'] != null)
                      TextButton.icon(
                        onPressed: () => _viewPayments(context, r),
                        icon: const Icon(Icons.history, size: 17),
                        label: const Text('Payments'),
                      ),
                    if (status == 'paid' || status == 'advance_paid')
                      IconButton(
                        tooltip: 'Share Receipt',
                        onPressed: () => _shareReceipt(r),
                        icon: const Icon(Icons.share_outlined, size: 20, color: AppTheme.primary),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _reportMetric(String label, String value, {Color color = AppTheme.textPrimary}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
        const SizedBox(height: 2),
        Text(
          value,
          style: AppTheme.moneyStyle(fontSize: 14, color: color),
        ),
      ],
    );
  }

  void _viewFlat(BuildContext ctx, Map<String, dynamic> r) {
    final bld = r['buildingName']?.toString() ?? '';
    showDialog(
        context: ctx,
        builder: (_) => AlertDialog(
              title: Text('Flat ${r['flatNumber']}${bld.isNotEmpty ? ' · $bld' : ''}'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Tenant: ${r['tenantName'] ?? 'Vacant'}'),
                  Text('Status: ${_statusLabel(r['status']?.toString() ?? 'pending')}'),
                  Text('Rent: ₹${((r['monthlyRent'] as num?)?.toDouble() ?? 0).toStringAsFixed(0)}'),
                  if (((r['discount'] as num?)?.toDouble() ?? 0) > 0)
                    Text('Discount: ₹${((r['discount'] as num?)?.toDouble() ?? 0).toStringAsFixed(0)}'),
                  Text('Paid (Allocated): ₹${((r['allocatedAmount'] as num?)?.toDouble() ?? 0).toStringAsFixed(0)}'),
                  Text('Outstanding: ₹${((r['outstanding'] as num?)?.toDouble() ?? 0).toStringAsFixed(0)}'),
                  if (r['paymentMethod'] != null) Text('Method: ${r['paymentMethod']}'),
                  if (r['paymentDate'] != null) Text('Paid Date: ${r['paymentDate']}'),
                  Text('Lease: ${r['leaseStart'] ?? '-'} → ${r['leaseEnd'] ?? '-'}'),
                ],
              ),
            ));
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
                                  subtitle: Text('${pmt.paymentMethod} · ${pmt.paymentDate}'),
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
    final tenantName = r['tenantName']?.toString() ?? '';
    final flatNumber = r['flatNumber']?.toString() ?? '';
    final phone = r['tenantPhone']?.toString() ?? '';
    final allocatedAmount = (r['allocatedAmount'] as num?)?.toDouble() ?? 0;
    final monthlyRent = (r['monthlyRent'] as num?)?.toDouble() ?? 0;
    final discount = (r['discount'] as num?)?.toDouble() ?? 0;
    final buildingName = r['buildingName']?.toString();
    final paymentMethod = r['paymentMethod']?.toString();
    final paymentDate = r['paymentDate']?.toString() ?? DateTime.now().toIso8601String().split('T')[0];
    if (phone.isNotEmpty) {
      WhatsAppHelper.sendPaymentReceipt(
        phone: phone,
        tenantName: tenantName,
        amountPaid: allocatedAmount,
        monthYear: '$_month/$_year',
        flatNumber: flatNumber,
        buildingName: (buildingName != null && buildingName.isNotEmpty) ? buildingName : null,
        paymentMethod: paymentMethod,
        date: paymentDate,
        balance: (monthlyRent - discount - allocatedAmount).clamp(0, double.infinity).toDouble(),
        originalRent: monthlyRent,
        discount: discount,
        netPayable: (monthlyRent - discount).clamp(0, monthlyRent).toDouble(),
      );
    }
  }
}

// --- Filter Section ---
class FiltersSection extends StatelessWidget {
  final int? buildingId;
  final List<Building> buildings;
  final int month;
  final int year;
  final String statusFilter;
  final TextEditingController searchCtrl;
  final bool showVacant;
  final ValueChanged<int?> onBuildingChanged;
  final ValueChanged<int?> onMonthChanged;
  final ValueChanged<int?> onYearChanged;
  final ValueChanged<String?> onStatusChanged;
  final VoidCallback onSearchChanged;
  final ValueChanged<bool> onShowVacantChanged;

  const FiltersSection({
    super.key,
    this.buildingId,
    required this.buildings,
    required this.month,
    required this.year,
    required this.statusFilter,
    required this.searchCtrl,
    required this.showVacant,
    required this.onBuildingChanged,
    required this.onMonthChanged,
    required this.onYearChanged,
    required this.onStatusChanged,
    required this.onSearchChanged,
    required this.onShowVacantChanged,
  });

  String _monthName(int m) {
    const names = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return names[m - 1];
  }

  @override
  Widget build(BuildContext context) {
    final buildingDropdown = DropdownButtonFormField<int?>(
      initialValue: buildingId,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Property',
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      ),
      items: [
        const DropdownMenuItem(
          value: null,
          child: Text('All Properties', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13)),
        ),
        ...buildings.map(
          (b) => DropdownMenuItem(
            value: b.id,
            child: Text(b.buildingName, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
          ),
        ),
      ],
      onChanged: onBuildingChanged,
    );

    final monthDropdown = DropdownButtonFormField<int>(
      initialValue: month,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Month',
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      ),
      items: List.generate(12, (i) => i + 1)
          .map((m) => DropdownMenuItem(value: m, child: Text(_monthName(m), overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))))
          .toList(),
      onChanged: onMonthChanged,
    );

    final yearDropdown = DropdownButtonFormField<int>(
      initialValue: year,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Year',
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      ),
      items: List.generate(10, (i) => DateTime.now().year - 2 + i)
          .map((y) => DropdownMenuItem(value: y, child: Text('$y', style: const TextStyle(fontSize: 13))))
          .toList(),
      onChanged: onYearChanged,
    );

    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.cardBg,
        border: Border(bottom: BorderSide(color: AppTheme.border)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 460;
          return Column(
            children: [
              if (isNarrow) ...[
                buildingDropdown,
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: monthDropdown),
                    const SizedBox(width: 8),
                    Expanded(child: yearDropdown),
                  ],
                ),
              ] else
                Row(
                  children: [
                    Expanded(flex: 2, child: buildingDropdown),
                    const SizedBox(width: 8),
                    Expanded(child: monthDropdown),
                    const SizedBox(width: 8),
                    Expanded(child: yearDropdown),
                  ],
                ),
              const SizedBox(height: 8),
              if (isNarrow) ...[
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: statusFilter,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Status',
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        ),
                        items: const [
                          DropdownMenuItem(value: 'all', child: Text('All', style: TextStyle(fontSize: 13))),
                          DropdownMenuItem(value: 'paid', child: Text('Paid', style: TextStyle(fontSize: 13))),
                          DropdownMenuItem(value: 'pending', child: Text('Pending', style: TextStyle(fontSize: 13))),
                          DropdownMenuItem(value: 'partial', child: Text('Partial', style: TextStyle(fontSize: 13))),
                          DropdownMenuItem(value: 'advance_paid', child: Text('Advance Paid', style: TextStyle(fontSize: 13))),
                        ],
                        onChanged: onStatusChanged,
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilterChip(
                      label: const Text('Vacant', style: TextStyle(fontSize: 12)),
                      selected: showVacant,
                      onSelected: onShowVacantChanged,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                TextFormField(
                  controller: searchCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Search flat/tenant',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    prefixIcon: Icon(Icons.search, size: 20),
                  ),
                  onChanged: (_) => onSearchChanged(),
                ),
              ] else
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: statusFilter,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Status',
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                        ),
                        items: const [
                          DropdownMenuItem(value: 'all', child: Text('All', style: TextStyle(fontSize: 13))),
                          DropdownMenuItem(value: 'paid', child: Text('Paid', style: TextStyle(fontSize: 13))),
                          DropdownMenuItem(value: 'pending', child: Text('Pending', style: TextStyle(fontSize: 13))),
                          DropdownMenuItem(value: 'partial', child: Text('Partial', style: TextStyle(fontSize: 13))),
                          DropdownMenuItem(value: 'advance_paid', child: Text('Advance Paid', style: TextStyle(fontSize: 13))),
                        ],
                        onChanged: onStatusChanged,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextFormField(
                        controller: searchCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Search flat/tenant',
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          prefixIcon: Icon(Icons.search, size: 20),
                        ),
                        onChanged: (_) => onSearchChanged(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilterChip(
                      label: const Text('Vacant', style: TextStyle(fontSize: 12)),
                      selected: showVacant,
                      onSelected: onShowVacantChanged,
                    ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}

// Summary bar (auto-sizing so large system text scales never clip)
class SummaryBar extends StatelessWidget {
  final int totalFlats, occupiedFlats, vacantFlats, paidFlats, pendingFlats,
      partialFlats, advancePaidFlats;
  final double totalRentExpected, totalCollected, totalOutstanding;

  const SummaryBar({
    super.key,
    required this.totalFlats,
    required this.occupiedFlats,
    required this.vacantFlats,
    required this.paidFlats,
    required this.pendingFlats,
    required this.partialFlats,
    required this.advancePaidFlats,
    required this.totalRentExpected,
    required this.totalCollected,
    required this.totalOutstanding,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppTheme.cardBg,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            _miniCard('Expected', '₹${totalRentExpected.toStringAsFixed(0)}', AppTheme.primaryDark, isMoney: true),
            _miniCard('Collected', '₹${totalCollected.toStringAsFixed(0)}', AppTheme.success, isMoney: true),
            _miniCard('Outstanding', '₹${totalOutstanding.toStringAsFixed(0)}', AppTheme.danger, isMoney: true),
            _miniCard('Total', '$totalFlats', AppTheme.primary),
            _miniCard('Occupied', '$occupiedFlats', AppTheme.occupied),
            _miniCard('Vacant', '$vacantFlats', AppTheme.vacant),
            _miniCard('Paid', '$paidFlats', AppTheme.success),
            _miniCard('Pending', '$pendingFlats', AppTheme.danger),
            _miniCard('Partial', '$partialFlats', AppTheme.warning),
            _miniCard('Advance', '$advancePaidFlats', AppTheme.info),
          ],
        ),
      ),
    );
  }

  Widget _miniCard(String label, String value, Color color, {bool isMoney = false}) {
    return Container(
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: color == AppTheme.primary
            ? AppTheme.lavender
            : color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            value,
            style: isMoney
                ? AppTheme.moneyStyle(fontSize: 12, color: color)
                : TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: color),
          ),
          Text(
            label,
            style: TextStyle(fontSize: 10, color: color.withValues(alpha: 0.85)),
          ),
        ],
      ),
    );
  }
}

// Report data table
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
      headingRowColor:
          WidgetStateProperty.all(AppTheme.lavender),
      columnSpacing: 16,
      columns: const [
        DataColumn(
            label: Text('Flat',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
        DataColumn(
            label: Text('Building',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
        DataColumn(
            label: Text('Tenant',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
        DataColumn(
            label: Text('Status',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
        DataColumn(
            label: Text('Rent',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
        DataColumn(
            label: Text('Paid',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
        DataColumn(
            label: Text('Outstanding',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
        DataColumn(
            label: Text('Actions',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12))),
      ],
      rows: reportData.map((r) {
        final status = r['status'] as String? ?? 'pending';
        final sColor = _statusColor(status);
        return DataRow(cells: [
          DataCell(Text(r['flatNumber']?.toString() ?? '',
              style:
                  const TextStyle(fontWeight: FontWeight.w500, fontSize: 13))),
          DataCell(Text(r['buildingName']?.toString() ?? '-',
              style: const TextStyle(fontSize: 13))),
          DataCell(Text(r['tenantName']?.toString() ?? 'Vacant',
              style: TextStyle(
                  fontSize: 13,
                  color: r['tenantName'] == null
                      ? AppTheme.textSecondary
                      : AppTheme.textPrimary))),
          DataCell(AppTheme.statusChip(_statusLabel(status), sColor)),
          DataCell(Text(
              '₹${((r['monthlyRent'] as num?)?.toDouble() ?? 0).toStringAsFixed(0)}',
              style: const TextStyle(fontSize: 13))),
          DataCell(Text(
              '₹${((r['allocatedAmount'] as num?)?.toDouble() ?? 0).toStringAsFixed(0)}',
              style: const TextStyle(fontSize: 13))),
          DataCell(Text(
              '₹${((r['outstanding'] as num?)?.toDouble() ?? 0).toStringAsFixed(0)}',
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: ((r['outstanding'] as num?)?.toDouble() ?? 0) > 0
                      ? AppTheme.danger
                      : AppTheme.textPrimary))),
          DataCell(Row(mainAxisSize: MainAxisSize.min, children: [
            _actionIcon(Icons.visibility, 'View',
                () => onViewFlat(context, r)),
            if (r['leaseId'] != null)
              _actionIcon(Icons.history, 'Payments',
                  () => onViewPayments(context, r)),
            if (status == 'paid' || status == 'advance_paid')
              _actionIcon(Icons.share, 'Share Receipt',
                  () => onShareReceipt(r)),
          ])),
        ]);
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
