import 'dart:convert';
import 'dart:io';

import 'package:csv/csv.dart';
import 'package:excel/excel.dart' hide Border;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../utils/date_formatters.dart';
import '../widgets/brand_logo.dart';

/// Immutable snapshot of a computed monthly report ready for PDF, Excel, or CSV export.
class ReportExportPayload {
  final int month;
  final int year;
  final String periodLabel;
  final String buildingLabel;
  final String statusFilterLabel;
  final String searchQuery;
  final bool includeVacant;
  final DateTime generatedAt;
  final List<Map<String, dynamic>> rows;

  const ReportExportPayload({
    required this.month,
    required this.year,
    required this.periodLabel,
    required this.buildingLabel,
    required this.statusFilterLabel,
    required this.searchQuery,
    required this.includeVacant,
    required this.generatedAt,
    required this.rows,
  });

  int get totalFlats => rows.length;
  int get occupiedFlats => rows.where((r) => r['tenantName'] != null).length;
  int get vacantFlats => rows.where((r) => r['tenantName'] == null).length;
  int get paidFlats => rows
      .where((r) => r['status'] == 'paid' || r['status'] == 'advance_paid')
      .length;
  int get partialFlats => rows.where((r) => r['status'] == 'partial').length;
  int get pendingFlats => rows.where((r) => r['status'] == 'pending').length;
  int get advancePaidFlats =>
      rows.where((r) => r['status'] == 'advance_paid').length;

  static bool isVacantRow(Map<String, dynamic> r) =>
      r['status'] == 'vacant' || r['tenantName'] == null;

  /// Returns the reconciled eligible monetary amounts for a single report row.
  /// Vacant flats have no eligible rent obligation for the reporting period.
  static ({
    double originalRent,
    double discount,
    double netRent,
    double settledRent,
    double outstanding,
    double advance,
  }) rowAmounts(Map<String, dynamic> r) {
    if (isVacantRow(r)) {
      return (
        originalRent: 0.0,
        discount: 0.0,
        netRent: 0.0,
        settledRent: 0.0,
        outstanding: 0.0,
        advance: 0.0,
      );
    }
    final original = _num(r['monthlyRent']);
    final discount = _num(r['discount']);
    final netRent =
        (r['netRent'] as num?)?.toDouble() ??
        (original - discount).clamp(0.0, original).toDouble();
    final settled = _num(r['allocatedAmount']);
    final outstanding = _num(r['outstanding']);
    final advance = _num(r['advanceAmount']);
    return (
      originalRent: original,
      discount: discount,
      netRent: netRent,
      settledRent: settled,
      outstanding: outstanding,
      advance: advance,
    );
  }

  double get totalOriginalRent =>
      rows.fold<double>(0, (s, r) => s + rowAmounts(r).originalRent);
  double get totalDiscount =>
      rows.fold<double>(0, (s, r) => s + rowAmounts(r).discount);
  double get totalNetRentDue =>
      rows.fold<double>(0, (s, r) => s + rowAmounts(r).netRent);
  double get totalSettledRent =>
      rows.fold<double>(0, (s, r) => s + rowAmounts(r).settledRent);
  double get totalOutstandingRent =>
      rows.fold<double>(0, (s, r) => s + rowAmounts(r).outstanding);
  double get totalAdvanceCredit =>
      rows.fold<double>(0, (s, r) => s + rowAmounts(r).advance);
  double get totalCashReceived =>
      rows.fold<double>(0, (s, r) => s + (isVacantRow(r) ? 0.0 : _num(r['cashReceived'])));
  double get totalCreditApplied =>
      rows.fold<double>(0, (s, r) => s + (isVacantRow(r) ? 0.0 : _num(r['creditApplied'])));
  double get totalAdvanceRecorded =>
      rows.fold<double>(0, (s, r) => s + (isVacantRow(r) ? 0.0 : _num(r['advanceCreated'])));

  bool get hasFractionalAmounts {
    for (final r in rows) {
      final a = rowAmounts(r);
      for (final v in [
        a.originalRent,
        a.discount,
        a.netRent,
        a.settledRent,
        a.outstanding,
        a.advance,
      ]) {
        if ((v - v.roundToDouble()).abs() >= 0.005) return true;
      }
    }
    return false;
  }

  bool get hasActiveFilters =>
      statusFilterLabel != 'All' ||
      includeVacant ||
      searchQuery.trim().isNotEmpty;

  Map<String, List<Map<String, dynamic>>> get groupedByBuilding {
    final map = <String, List<Map<String, dynamic>>>{};
    for (final r in rows) {
      final raw = r['buildingName']?.toString().trim() ?? '';
      final key = raw.isNotEmpty ? raw : 'Other';
      map.putIfAbsent(key, () => <Map<String, dynamic>>[]).add(r);
    }
    return map;
  }

  String buildFileName(String ext) {
    final safeBuilding = buildingLabel
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    final buildingPart = safeBuilding.isNotEmpty ? safeBuilding : 'All_Buildings';
    final mm = month.toString().padLeft(2, '0');
    return 'monthly_rent_report_${buildingPart}_$mm-$year.$ext';
  }

  static double _num(Object? v) => (v as num?)?.toDouble() ?? 0.0;

  static String statusLabel(String status) {
    switch (status) {
      case 'paid':
        return 'Paid';
      case 'advance_paid':
        return 'Advance Paid';
      case 'partial':
        return 'Partial';
      case 'vacant':
        return 'Vacant';
      case 'pending':
      default:
        return 'Pending';
    }
  }
}

class ReportExportService {
  ReportExportService._();

  static const _splitFields = ['cashReceived', 'creditApplied', 'advanceCreated'];
  static const List<String> headers = [
    'Building',
    'Flat No',
    'Tenant Name',
    'Status',
    'Original Rent',
    'Discount',
    'Net Rent',
    'Settled Rent',
    'Outstanding',
    'Advance Credit',
    'Payment Method',
    'Paid Date',
    'Lease End Date',
    'Cash Received',
    'Prior Credit Applied',
    'Advance Recorded',
  ];

  static String _fmtPdfMoney(double value) {
    final rounded = value.roundToDouble();
    final str = (value - rounded).abs() < 0.005
        ? rounded.toStringAsFixed(0)
        : value.toStringAsFixed(2);
    return 'Rs. $str';
  }

  static String _fmtCsvNumber(double value) {
    final rounded = value.roundToDouble();
    if ((value - rounded).abs() < 0.005) {
      return rounded.toStringAsFixed(0);
    }
    return value.toStringAsFixed(2);
  }

  /// Guards user-supplied text against spreadsheet formula injection (`=`, `+`,
  /// `-`, `@`, tab, CR) when imported into Excel/Sheets.
  static String sanitizeCsvText(String raw) {
    if (raw.isEmpty) return raw;
    final first = raw[0];
    if (first == '=' ||
        first == '+' ||
        first == '-' ||
        first == '@' ||
        first == '\t' ||
        first == '\r') {
      return "'$raw";
    }
    return raw;
  }

  /// Builds clean, machine-readable UTF-8 CSV rows (header + complete dataset).
  static List<List<String>> buildCsvTable(ReportExportPayload payload) {
    final table = <List<String>>[List<String>.from(headers)];
    for (final r in payload.rows) {
      final amt = ReportExportPayload.rowAmounts(r);

      table.add([
        sanitizeCsvText(r['buildingName']?.toString() ?? ''),
        sanitizeCsvText(r['flatNumber']?.toString() ?? ''),
        sanitizeCsvText(r['tenantName']?.toString() ?? 'Vacant'),
        ReportExportPayload.statusLabel(r['status']?.toString() ?? 'pending'),
        _fmtCsvNumber(amt.originalRent),
        _fmtCsvNumber(amt.discount),
        _fmtCsvNumber(amt.netRent),
        _fmtCsvNumber(amt.settledRent),
        _fmtCsvNumber(amt.outstanding),
        _fmtCsvNumber(amt.advance),
        sanitizeCsvText(r['paymentMethod']?.toString() ?? ''),
        DateFormatters.formatDate(r['paymentDate'], fallback: ''),
        DateFormatters.formatDate(r['leaseEnd'], fallback: ''),
        for (final field in _splitFields)
          r[field] is num ? _fmtCsvNumber((r[field] as num).toDouble()) : '',
      ]);
    }
    return table;
  }

  static Uint8List buildCsvBytes(ReportExportPayload payload) {
    final csv = const ListToCsvConverter().convert(buildCsvTable(payload));
    return Uint8List.fromList(utf8.encode(csv));
  }

  /// Builds a styled Excel workbook with numeric financial cells, `dd-MM-yyyy`
  /// date cells, building subtotals, and reconciled grand totals.
  static Uint8List buildExcelBytes(ReportExportPayload payload) {
    final excel = Excel.createExcel();
    const sheetName = 'Rent Report';
    final sheet = excel[sheetName];
    if (excel.sheets.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }

    final moneyFormat = NumFormat.custom(
      formatCode: payload.hasFractionalAmounts ? '#,##0.00' : '#,##0',
    );
    final dateFormat = NumFormat.custom(formatCode: 'dd-mm-yyyy');

    final titleStyle = CellStyle(
      bold: true,
      fontSize: 14,
      fontColorHex: ExcelColor.fromHexString('#1E1B5E'),
    );
    final subtitleStyle = CellStyle(
      fontSize: 10,
      fontColorHex: ExcelColor.fromHexString('#626684'),
    );
    final summaryLabelStyle = CellStyle(
      bold: true,
      fontSize: 10,
      backgroundColorHex: ExcelColor.fromHexString('#ECEAFE'),
      fontColorHex: ExcelColor.fromHexString('#1E1B5E'),
    );
    final summaryMoneyStyle = CellStyle(
      bold: true,
      fontSize: 10,
      backgroundColorHex: ExcelColor.fromHexString('#ECEAFE'),
      fontColorHex: ExcelColor.fromHexString('#1E1B5E'),
      horizontalAlign: HorizontalAlign.Right,
      numberFormat: moneyFormat,
    );
    final headerStyle = CellStyle(
      bold: true,
      fontSize: 10,
      backgroundColorHex: ExcelColor.fromHexString('#1E1B5E'),
      fontColorHex: ExcelColor.fromHexString('#FFFFFF'),
    );
    final headerRightStyle = CellStyle(
      bold: true,
      fontSize: 10,
      backgroundColorHex: ExcelColor.fromHexString('#1E1B5E'),
      fontColorHex: ExcelColor.fromHexString('#FFFFFF'),
      horizontalAlign: HorizontalAlign.Right,
    );
    final moneyCellStyle = CellStyle(
      fontSize: 10,
      horizontalAlign: HorizontalAlign.Right,
      numberFormat: moneyFormat,
    );
    final dateCellStyle = CellStyle(
      fontSize: 10,
      horizontalAlign: HorizontalAlign.Center,
      numberFormat: dateFormat,
    );
    final subtotalStyle = CellStyle(
      bold: true,
      fontSize: 10,
      backgroundColorHex: ExcelColor.fromHexString('#F3F4FA'),
      fontColorHex: ExcelColor.fromHexString('#1E1B5E'),
    );
    final subtotalMoneyStyle = CellStyle(
      bold: true,
      fontSize: 10,
      backgroundColorHex: ExcelColor.fromHexString('#F3F4FA'),
      fontColorHex: ExcelColor.fromHexString('#1E1B5E'),
      horizontalAlign: HorizontalAlign.Right,
      numberFormat: moneyFormat,
    );
    final grandTotalStyle = CellStyle(
      bold: true,
      fontSize: 10,
      backgroundColorHex: ExcelColor.fromHexString('#ECEAFE'),
      fontColorHex: ExcelColor.fromHexString('#1E1B5E'),
    );
    final grandTotalMoneyStyle = CellStyle(
      bold: true,
      fontSize: 10,
      backgroundColorHex: ExcelColor.fromHexString('#ECEAFE'),
      fontColorHex: ExcelColor.fromHexString('#1E1B5E'),
      horizontalAlign: HorizontalAlign.Right,
      numberFormat: moneyFormat,
    );

    CellStyle statusStyle(String status) {
      switch (status) {
        case 'paid':
          return CellStyle(
            bold: true,
            fontSize: 10,
            fontColorHex: ExcelColor.fromHexString('#0E9F7E'),
          );
        case 'advance_paid':
          return CellStyle(
            bold: true,
            fontSize: 10,
            fontColorHex: ExcelColor.fromHexString('#2563EB'),
          );
        case 'partial':
          return CellStyle(
            bold: true,
            fontSize: 10,
            fontColorHex: ExcelColor.fromHexString('#D97706'),
          );
        case 'vacant':
          return CellStyle(
            fontSize: 10,
            fontColorHex: ExcelColor.fromHexString('#626684'),
          );
        default:
          return CellStyle(
            bold: true,
            fontSize: 10,
            fontColorHex: ExcelColor.fromHexString('#E11D48'),
          );
      }
    }

    int rowIndex = 0;

    void setCell(int col, CellValue value, {CellStyle? style}) {
      final cell = sheet.cell(
        CellIndex.indexByColumnRow(columnIndex: col, rowIndex: rowIndex),
      );
      cell.value = value;
      if (style != null) cell.cellStyle = style;
    }

    // Title & metadata
    setCell(
      0,
      TextCellValue('Flat Rent Manager — Monthly Rent Report'),
      style: titleStyle,
    );
    rowIndex++;
    setCell(
      0,
      TextCellValue(
        'Period: ${payload.periodLabel}  |  Property: ${payload.buildingLabel}  |  Generated: ${DateFormatters.formatDate(payload.generatedAt)}',
      ),
      style: subtitleStyle,
    );
    rowIndex++;
    if (payload.hasActiveFilters) {
      setCell(
        0,
        TextCellValue(
          'Filters: Status=${payload.statusFilterLabel}, Include Vacant=${payload.includeVacant ? 'Yes' : 'No'}${payload.searchQuery.trim().isNotEmpty ? ', Search="${payload.searchQuery.trim()}"' : ''}',
        ),
        style: subtitleStyle,
      );
      rowIndex++;
    }
    rowIndex++;

    // Compact numeric summary row
    setCell(0, TextCellValue('Summary'), style: summaryLabelStyle);
    setCell(
      1,
      TextCellValue(
        '${payload.totalFlats} flats (${payload.occupiedFlats} occupied, ${payload.vacantFlats} vacant)',
      ),
      style: summaryLabelStyle,
    );
    setCell(2, TextCellValue('Original Rent'), style: summaryLabelStyle);
    setCell(3, DoubleCellValue(payload.totalOriginalRent), style: summaryMoneyStyle);
    setCell(4, TextCellValue('Discounts'), style: summaryLabelStyle);
    setCell(5, DoubleCellValue(payload.totalDiscount), style: summaryMoneyStyle);
    setCell(6, TextCellValue('Net Rent Due'), style: summaryLabelStyle);
    setCell(7, DoubleCellValue(payload.totalNetRentDue), style: summaryMoneyStyle);
    setCell(8, TextCellValue('Settled Rent'), style: summaryLabelStyle);
    setCell(9, DoubleCellValue(payload.totalSettledRent), style: summaryMoneyStyle);
    setCell(10, TextCellValue('Outstanding'), style: summaryLabelStyle);
    setCell(
      11,
      DoubleCellValue(payload.totalOutstandingRent),
      style: summaryMoneyStyle,
    );
    rowIndex += 2;

    // Table headers
    const numericCols = {4, 5, 6, 7, 8, 9, 13, 14, 15};
    for (int c = 0; c < headers.length; c++) {
      setCell(
        c,
        TextCellValue(headers[c]),
        style: numericCols.contains(c) ? headerRightStyle : headerStyle,
      );
    }
    rowIndex++;

    if (payload.rows.isEmpty) {
      setCell(
        0,
        TextCellValue('No matching records for the selected period and filters.'),
        style: subtitleStyle,
      );
      rowIndex++;
    } else {
      final groups = payload.groupedByBuilding;
      for (final entry in groups.entries) {
        double bOrig = 0, bDisc = 0, bNet = 0, bSettled = 0, bOut = 0, bAdv = 0;
        double bCash = 0, bCredit = 0, bAdvRec = 0;
        for (final r in entry.value) {
          final amt = ReportExportPayload.rowAmounts(r);
          final original = amt.originalRent;
          final discount = amt.discount;
          final netRent = amt.netRent;
          final settled = amt.settledRent;
          final outstanding = amt.outstanding;
          final advance = amt.advance;
          final status = r['status']?.toString() ?? 'pending';

          bOrig += original;
          bDisc += discount;
          bNet += netRent;
          bSettled += settled;
          bOut += outstanding;
          bAdv += advance;
          if (!ReportExportPayload.isVacantRow(r)) {
            bCash += (r['cashReceived'] as num?)?.toDouble() ?? 0;
            bCredit += (r['creditApplied'] as num?)?.toDouble() ?? 0;
            bAdvRec += (r['advanceCreated'] as num?)?.toDouble() ?? 0;
          }

          setCell(0, TextCellValue(r['buildingName']?.toString() ?? ''));
          setCell(1, TextCellValue(r['flatNumber']?.toString() ?? ''));
          setCell(2, TextCellValue(r['tenantName']?.toString() ?? 'Vacant'));
          setCell(
            3,
            TextCellValue(ReportExportPayload.statusLabel(status)),
            style: statusStyle(status),
          );
          setCell(4, DoubleCellValue(original), style: moneyCellStyle);
          setCell(5, DoubleCellValue(discount), style: moneyCellStyle);
          setCell(6, DoubleCellValue(netRent), style: moneyCellStyle);
          setCell(7, DoubleCellValue(settled), style: moneyCellStyle);
          setCell(8, DoubleCellValue(outstanding), style: moneyCellStyle);
          setCell(9, DoubleCellValue(advance), style: moneyCellStyle);
          setCell(10, TextCellValue(r['paymentMethod']?.toString() ?? '-'));

          final paidDt = DateFormatters.tryParseDate(r['paymentDate']?.toString());
          if (paidDt != null) {
            setCell(
              11,
              DateCellValue(
                year: paidDt.year,
                month: paidDt.month,
                day: paidDt.day,
              ),
              style: dateCellStyle,
            );
          } else {
            setCell(11, TextCellValue('-'));
          }

          final leaseEndDt = DateFormatters.tryParseDate(r['leaseEnd']?.toString());
          if (leaseEndDt != null) {
            setCell(
              12,
              DateCellValue(
                year: leaseEndDt.year,
                month: leaseEndDt.month,
                day: leaseEndDt.day,
              ),
              style: dateCellStyle,
            );
          } else {
            setCell(12, TextCellValue('-'));
          }
          for (var i = 0; i < _splitFields.length; i++) {
            final value = r[_splitFields[i]];
            if (value is num) {
              setCell(13 + i, DoubleCellValue(value.toDouble()), style: moneyCellStyle);
            }
          }
          rowIndex++;
        }

        if (groups.length > 1) {
          setCell(0, TextCellValue('${entry.key} Subtotal'), style: subtotalStyle);
          setCell(
            1,
            TextCellValue('${entry.value.length} flats'),
            style: subtotalStyle,
          );
          setCell(2, TextCellValue(''), style: subtotalStyle);
          setCell(3, TextCellValue(''), style: subtotalStyle);
          setCell(4, DoubleCellValue(bOrig), style: subtotalMoneyStyle);
          setCell(5, DoubleCellValue(bDisc), style: subtotalMoneyStyle);
          setCell(6, DoubleCellValue(bNet), style: subtotalMoneyStyle);
          setCell(7, DoubleCellValue(bSettled), style: subtotalMoneyStyle);
          setCell(8, DoubleCellValue(bOut), style: subtotalMoneyStyle);
          setCell(9, DoubleCellValue(bAdv), style: subtotalMoneyStyle);
          setCell(10, TextCellValue(''), style: subtotalStyle);
          setCell(11, TextCellValue(''), style: subtotalStyle);
          setCell(12, TextCellValue(''), style: subtotalStyle);
          setCell(13, DoubleCellValue(bCash), style: subtotalMoneyStyle);
          setCell(14, DoubleCellValue(bCredit), style: subtotalMoneyStyle);
          setCell(15, DoubleCellValue(bAdvRec), style: subtotalMoneyStyle);
          rowIndex++;
        }
      }

      // Grand Total row
      setCell(0, TextCellValue('Grand Total'), style: grandTotalStyle);
      setCell(
        1,
        TextCellValue('${payload.totalFlats} flats'),
        style: grandTotalStyle,
      );
      setCell(2, TextCellValue(''), style: grandTotalStyle);
      setCell(3, TextCellValue(''), style: grandTotalStyle);
      setCell(4, DoubleCellValue(payload.totalOriginalRent), style: grandTotalMoneyStyle);
      setCell(5, DoubleCellValue(payload.totalDiscount), style: grandTotalMoneyStyle);
      setCell(6, DoubleCellValue(payload.totalNetRentDue), style: grandTotalMoneyStyle);
      setCell(7, DoubleCellValue(payload.totalSettledRent), style: grandTotalMoneyStyle);
      setCell(8, DoubleCellValue(payload.totalOutstandingRent), style: grandTotalMoneyStyle);
      setCell(9, DoubleCellValue(payload.totalAdvanceCredit), style: grandTotalMoneyStyle);
      setCell(10, TextCellValue(''), style: grandTotalStyle);
      setCell(11, TextCellValue(''), style: grandTotalStyle);
      setCell(12, TextCellValue(''), style: grandTotalStyle);
      setCell(13, DoubleCellValue(payload.totalCashReceived), style: grandTotalMoneyStyle);
      setCell(14, DoubleCellValue(payload.totalCreditApplied), style: grandTotalMoneyStyle);
      setCell(15, DoubleCellValue(payload.totalAdvanceRecorded), style: grandTotalMoneyStyle);
    }

    const colWidths = <int, double>{
      0: 22,
      1: 11,
      2: 22,
      3: 14,
      4: 14,
      5: 12,
      6: 14,
      7: 14,
      8: 14,
      9: 15,
      10: 16,
      11: 13,
      12: 14,
      13: 18,
      14: 22,
      15: 20,
    };
    colWidths.forEach(sheet.setColumnWidth);

    final bytes = excel.save();
    return Uint8List.fromList(bytes ?? const <int>[]);
  }

  /// Builds a clean, print-ready financial statement PDF grouped by building
  /// with repeating headers, page numbers, and reconciled totals.
  static Future<Uint8List> buildPdfBytes(ReportExportPayload payload) async {
    pw.Font? regularFont;
    pw.Font? boldFont;
    pw.MemoryImage? logoImage;

    try {
      final regData = await rootBundle.load('assets/fonts/PlusJakartaSans-Regular.ttf');
      final boldData = await rootBundle.load('assets/fonts/PlusJakartaSans-Bold.ttf');
      regularFont = pw.Font.ttf(regData);
      boldFont = pw.Font.ttf(boldData);
    } catch (_) {}

    try {
      final logoBytes = await rootBundle.load(BrandAssets.receipt);
      logoImage = pw.MemoryImage(logoBytes.buffer.asUint8List());
    } catch (_) {}

    final theme = (regularFont != null && boldFont != null)
        ? pw.ThemeData.withFont(base: regularFont, bold: boldFont)
        : pw.ThemeData.base();

    final primary = PdfColor.fromInt(0xFF5748D8);
    final primaryDark = PdfColor.fromInt(0xFF1E1B5E);
    final lavender = PdfColor.fromInt(0xFFECEAFE);
    final surfaceSubtle = PdfColor.fromInt(0xFFF3F4FA);
    final border = PdfColor.fromInt(0xFFE1E4F1);
    final textPrimary = PdfColor.fromInt(0xFF1E1E36);
    final textSecondary = PdfColor.fromInt(0xFF626684);
    final success = PdfColor.fromInt(0xFF0E9F7E);
    final danger = PdfColor.fromInt(0xFFE11D48);

    final doc = pw.Document(theme: theme);
    final generatedStr = DateFormatters.formatDate(payload.generatedAt);
    final groups = payload.groupedByBuilding;

    pw.Widget summaryTile(String label, String value, {PdfColor? color}) {
      return pw.Expanded(
        child: pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: pw.BoxDecoration(
            color: surfaceSubtle,
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
            border: pw.Border.all(color: border, width: 0.7),
          ),
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                label,
                style: pw.TextStyle(fontSize: 7.5, color: textSecondary),
              ),
              pw.SizedBox(height: 3),
              pw.Text(
                value,
                style: pw.TextStyle(
                  fontSize: 10.5,
                  fontWeight: pw.FontWeight.bold,
                  color: color ?? primaryDark,
                ),
              ),
            ],
          ),
        ),
      );
    }

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.fromLTRB(24, 22, 24, 24),
        footer: (ctx) => pw.Container(
          padding: const pw.EdgeInsets.only(top: 6),
          decoration: pw.BoxDecoration(
            border: pw.Border(top: pw.BorderSide(color: border, width: 0.6)),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                'Flat Rent Manager · Monthly Rent Report (${payload.periodLabel})',
                style: pw.TextStyle(fontSize: 7.5, color: textSecondary),
              ),
              pw.Text(
                'Page ${ctx.pageNumber} of ${ctx.pagesCount}',
                style: pw.TextStyle(
                  fontSize: 7.5,
                  fontWeight: pw.FontWeight.bold,
                  color: textSecondary,
                ),
              ),
            ],
          ),
        ),
        build: (ctx) {
          final widgets = <pw.Widget>[
            // Branded Header
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'Monthly Rent Report',
                      style: pw.TextStyle(
                        fontSize: 17,
                        fontWeight: pw.FontWeight.bold,
                        color: primaryDark,
                      ),
                    ),
                    pw.SizedBox(height: 3),
                    pw.Text(
                      'Period: ${payload.periodLabel}   |   Property: ${payload.buildingLabel}   |   Generated: $generatedStr',
                      style: pw.TextStyle(fontSize: 9, color: textSecondary),
                    ),
                    if (payload.hasActiveFilters) ...[
                      pw.SizedBox(height: 2),
                      pw.Text(
                        'Filters: Status=${payload.statusFilterLabel}, Include Vacant=${payload.includeVacant ? 'Yes' : 'No'}${payload.searchQuery.trim().isNotEmpty ? ', Search="${payload.searchQuery.trim()}"' : ''}',
                        style: pw.TextStyle(fontSize: 8, color: primary),
                      ),
                    ],
                  ],
                ),
                if (logoImage != null) pw.Image(logoImage, height: 32),
              ],
            ),
            pw.SizedBox(height: 10),
            pw.Container(height: 2, color: primary),
            pw.SizedBox(height: 10),

            // Financial Summary Strip
            pw.Row(
              children: [
                summaryTile(
                  'Original Rent',
                  _fmtPdfMoney(payload.totalOriginalRent),
                ),
                pw.SizedBox(width: 8),
                summaryTile(
                  'Discounts',
                  _fmtPdfMoney(payload.totalDiscount),
                ),
                pw.SizedBox(width: 8),
                summaryTile(
                  'Net Rent Due',
                  _fmtPdfMoney(payload.totalNetRentDue),
                  color: primary,
                ),
                pw.SizedBox(width: 8),
                summaryTile(
                  'Settled Rent',
                  _fmtPdfMoney(payload.totalSettledRent),
                  color: success,
                ),
                pw.SizedBox(width: 8),
                summaryTile(
                  'Outstanding',
                  _fmtPdfMoney(payload.totalOutstandingRent),
                  color: payload.totalOutstandingRent > 0 ? danger : success,
                ),
              ],
            ),
            pw.SizedBox(height: 6),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  'Flats: ${payload.totalFlats} (${payload.occupiedFlats} occupied, ${payload.vacantFlats} vacant)  ·  Paid: ${payload.paidFlats}  ·  Partial: ${payload.partialFlats}  ·  Pending: ${payload.pendingFlats}',
                  style: pw.TextStyle(fontSize: 8, color: textSecondary),
                ),
                pw.Text(
                  'Settled Rent reflects payments & credits allocated to ${payload.periodLabel}.',
                  style: pw.TextStyle(fontSize: 7.5, color: textSecondary),
                ),
              ],
            ),
            if (payload.rows.any((row) => row['cashReceived'] != null))
              pw.Text(
                [for (var i = 0; i < _splitFields.length; i++)
                  '${headers[13 + i]} ${_fmtPdfMoney(payload.rows.fold<double>(0, (sum, row) => sum + ((row[_splitFields[i]] as num?) ?? 0)))}',
                ].join('     '),
                style: pw.TextStyle(fontSize: 8, color: textSecondary),
              ),
            pw.SizedBox(height: 12),
          ];

          if (payload.rows.isEmpty) {
            widgets.add(
              pw.Container(
                width: double.infinity,
                padding: const pw.EdgeInsets.all(18),
                decoration: pw.BoxDecoration(
                  color: surfaceSubtle,
                  borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
                  border: pw.Border.all(color: border),
                ),
                child: pw.Text(
                  'No matching records for ${payload.periodLabel}.',
                  style: pw.TextStyle(fontSize: 10, color: textSecondary),
                ),
              ),
            );
            return widgets;
          }

          const pdfHeaders = [
            'Flat',
            'Tenant',
            'Status',
            'Original',
            'Discount',
            'Net Rent',
            'Settled',
            'Cash Recv',
            'Credit Used',
            'Outstanding',
            'Advance',
            'Method',
            'Paid Date',
            'Lease End',
          ];

          const colWidths = <int, pw.TableColumnWidth>{
            0: pw.FlexColumnWidth(0.8),
            1: pw.FlexColumnWidth(1.6),
            2: pw.FlexColumnWidth(0.9),
            3: pw.FlexColumnWidth(0.95),
            4: pw.FlexColumnWidth(0.85),
            5: pw.FlexColumnWidth(0.95),
            6: pw.FlexColumnWidth(0.95),
            7: pw.FlexColumnWidth(0.95),
            8: pw.FlexColumnWidth(0.95),
            9: pw.FlexColumnWidth(0.95),
            10: pw.FlexColumnWidth(0.9),
            11: pw.FlexColumnWidth(1.0),
            12: pw.FlexColumnWidth(0.95),
            13: pw.FlexColumnWidth(0.95),
          };

          const alignments = <int, pw.Alignment>{
            0: pw.Alignment.centerLeft,
            1: pw.Alignment.centerLeft,
            2: pw.Alignment.centerLeft,
            3: pw.Alignment.centerRight,
            4: pw.Alignment.centerRight,
            5: pw.Alignment.centerRight,
            6: pw.Alignment.centerRight,
            7: pw.Alignment.centerRight,
            8: pw.Alignment.centerRight,
            9: pw.Alignment.centerRight,
            10: pw.Alignment.centerRight,
            11: pw.Alignment.centerLeft,
            12: pw.Alignment.centerLeft,
            13: pw.Alignment.centerLeft,
          };

          for (final entry in groups.entries) {
            double bOrig = 0, bDisc = 0, bNet = 0, bSettled = 0, bCash = 0, bCredit = 0, bOut = 0, bAdv = 0;
            final tableData = <List<String>>[pdfHeaders];

            for (final r in entry.value) {
              final amt = ReportExportPayload.rowAmounts(r);
              final original = amt.originalRent;
              final discount = amt.discount;
              final netRent = amt.netRent;
              final settled = amt.settledRent;
              final cash = ReportExportPayload.isVacantRow(r) ? 0.0 : ((r['cashReceived'] as num?)?.toDouble() ?? 0.0);
              final credit = ReportExportPayload.isVacantRow(r) ? 0.0 : ((r['creditApplied'] as num?)?.toDouble() ?? 0.0);
              final outstanding = amt.outstanding;
              final advance = amt.advance;

              bOrig += original;
              bDisc += discount;
              bNet += netRent;
              bSettled += settled;
              bCash += cash;
              bCredit += credit;
              bOut += outstanding;
              bAdv += advance;

              tableData.add([
                r['flatNumber']?.toString() ?? '-',
                r['tenantName']?.toString() ?? 'Vacant',
                ReportExportPayload.statusLabel(r['status']?.toString() ?? 'pending'),
                _fmtPdfMoney(original),
                _fmtPdfMoney(discount),
                _fmtPdfMoney(netRent),
                _fmtPdfMoney(settled),
                _fmtPdfMoney(cash),
                _fmtPdfMoney(credit),
                _fmtPdfMoney(outstanding),
                _fmtPdfMoney(advance),
                r['paymentMethod']?.toString() ?? '-',
                DateFormatters.formatDate(r['paymentDate']),
                DateFormatters.formatDate(r['leaseEnd']),
              ]);
            }

            tableData.add([
              'Subtotal',
              '${entry.value.length} flats',
              '',
              _fmtPdfMoney(bOrig),
              _fmtPdfMoney(bDisc),
              _fmtPdfMoney(bNet),
              _fmtPdfMoney(bSettled),
              _fmtPdfMoney(bCash),
              _fmtPdfMoney(bCredit),
              _fmtPdfMoney(bOut),
              _fmtPdfMoney(bAdv),
              '',
              '',
              '',
            ]);

            widgets.add(
              pw.Container(
                width: double.infinity,
                padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: pw.BoxDecoration(
                  color: lavender,
                  borderRadius: const pw.BorderRadius.only(
                    topLeft: pw.Radius.circular(4),
                    topRight: pw.Radius.circular(4),
                  ),
                ),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text(
                      entry.key,
                      style: pw.TextStyle(
                        fontSize: 10,
                        fontWeight: pw.FontWeight.bold,
                        color: primaryDark,
                      ),
                    ),
                    pw.Text(
                      '${entry.value.length} flats  ·  Net: ${_fmtPdfMoney(bNet)}  ·  Settled: ${_fmtPdfMoney(bSettled)}  ·  Pending: ${_fmtPdfMoney(bOut)}',
                      style: pw.TextStyle(
                        fontSize: 8,
                        fontWeight: pw.FontWeight.bold,
                        color: primaryDark,
                      ),
                    ),
                  ],
                ),
              ),
            );

            widgets.add(
              pw.TableHelper.fromTextArray(
                data: tableData,
                columnWidths: colWidths,
                cellAlignments: alignments,
                headerStyle: pw.TextStyle(
                  fontWeight: pw.FontWeight.bold,
                  fontSize: 7.5,
                  color: PdfColors.white,
                ),
                headerDecoration: pw.BoxDecoration(color: primaryDark),
                cellStyle: pw.TextStyle(fontSize: 7.5, color: textPrimary),
                oddRowDecoration: pw.BoxDecoration(color: surfaceSubtle),
                border: pw.TableBorder.all(color: border, width: 0.5),
                cellPadding: const pw.EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 4,
                ),
              ),
            );
            widgets.add(pw.SizedBox(height: 12));
          }

          if (groups.length > 1) {
            widgets.add(
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: pw.BoxDecoration(
                  color: lavender,
                  borderRadius: const pw.BorderRadius.all(pw.Radius.circular(4)),
                  border: pw.Border.all(color: primary, width: 0.8),
                ),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text(
                      'Grand Total (${payload.totalFlats} flats)',
                      style: pw.TextStyle(
                        fontSize: 9.5,
                        fontWeight: pw.FontWeight.bold,
                        color: primaryDark,
                      ),
                    ),
                    pw.Text(
                      'Original: ${_fmtPdfMoney(payload.totalOriginalRent)}   ·   Discount: ${_fmtPdfMoney(payload.totalDiscount)}   ·   Net: ${_fmtPdfMoney(payload.totalNetRentDue)}   ·   Settled: ${_fmtPdfMoney(payload.totalSettledRent)}   ·   Outstanding: ${_fmtPdfMoney(payload.totalOutstandingRent)}',
                      style: pw.TextStyle(
                        fontSize: 8.5,
                        fontWeight: pw.FontWeight.bold,
                        color: primaryDark,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          return widgets;
        },
      ),
    );

    return doc.save();
  }

  static Future<void> exportPdf(ReportExportPayload payload) async {
    final bytes = await buildPdfBytes(payload);
    await Printing.sharePdf(
      bytes: bytes,
      filename: payload.buildFileName('pdf'),
    );
  }

  static Future<void> _shareFileBytes({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
  }) async {
    if (kIsWeb) {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(bytes, mimeType: mimeType, name: fileName)],
          subject: 'Monthly Rent Report',
        ),
      );
    } else {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/$fileName');
      await file.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: mimeType, name: fileName)],
          subject: 'Monthly Rent Report',
        ),
      );
    }
  }

  static Future<void> exportExcel(ReportExportPayload payload) async {
    final bytes = buildExcelBytes(payload);
    await _shareFileBytes(
      bytes: bytes,
      fileName: payload.buildFileName('xlsx'),
      mimeType:
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );
  }

  static Future<void> exportCsv(ReportExportPayload payload) async {
    final bytes = buildCsvBytes(payload);
    await _shareFileBytes(
      bytes: bytes,
      fileName: payload.buildFileName('csv'),
      mimeType: 'text/csv',
    );
  }
}
