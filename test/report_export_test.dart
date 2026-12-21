import 'dart:convert';
import 'dart:io';

import 'package:csv/csv.dart';
import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/reports_screen.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/services/report_export_service.dart';
import 'package:flat_rent_manager/theme.dart';

ReportExportPayload _samplePayload() {
  return ReportExportPayload(
    month: 12,
    year: 2026,
    periodLabel: 'Dec 2026',
    buildingLabel: 'All Buildings',
    statusFilterLabel: 'All',
    searchQuery: '',
    includeVacant: true,
    generatedAt: DateTime(2026, 12, 20),
    rows: [
      {
        'buildingName': 'Sunrise Residency',
        'flatNumber': 'A-101',
        'tenantName': 'Arjun Mehta',
        'status': 'paid',
        'monthlyRent': 18500.0,
        'discount': 0.0,
        'netRent': 18500.0,
        'allocatedAmount': 18500.0,
        'cashReceived': 15500.0,
        'creditApplied': 3000.0,
        'advanceCreated': 0.0,
        'outstanding': 0.0,
        'advanceAmount': 0.0,
        'paymentMethod': 'UPI',
        'paymentDate': '2026-12-02',
        'leaseEnd': '2026-12-31',
      },
      {
        'buildingName': 'Sunrise Residency',
        'flatNumber': 'A-102',
        'tenantName': 'Priya Nair — Very Long Tenant Name For Wrapping Test',
        'status': 'partial',
        'monthlyRent': 16500.0,
        'discount': 1500.0,
        'netRent': 15000.0,
        'allocatedAmount': 10000.0,
        'outstanding': 5000.0,
        'advanceAmount': 0.0,
        'paymentMethod': 'Cash, UPI',
        'paymentDate': '2026-12-08',
        'leaseEnd': '2027-02-28',
      },
      {
        'buildingName': 'Sunrise Residency',
        'flatNumber': 'A-103',
        'tenantName': null,
        'status': 'vacant',
        'monthlyRent': 14000.0,
        'discount': 0.0,
        'netRent': 0.0,
        'allocatedAmount': 0.0,
        'outstanding': 0.0,
        'advanceAmount': 0.0,
        'paymentMethod': null,
        'paymentDate': null,
        'leaseEnd': null,
      },
      {
        'buildingName': 'Green Valley Apartments',
        'flatNumber': 'G-01',
        'tenantName': '=SUM(A1:A2) Rahul Verma',
        'status': 'advance_paid',
        'monthlyRent': 150000.0,
        'discount': 5000.0,
        'netRent': 145000.0,
        'allocatedAmount': 145000.0,
        'outstanding': 0.0,
        'advanceAmount': 25000.0,
        'paymentMethod': 'Bank Transfer',
        'paymentDate': '2026-12-01',
        'leaseEnd': '2027-02-14',
      },
    ],
  );
}

double _cellNum(CellValue? v) {
  if (v is DoubleCellValue) return v.value;
  if (v is IntCellValue) return v.value.toDouble();
  throw StateError('Expected numeric Excel cell, got $v');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('PDF, Excel, and CSV exports reconcile with payload totals and write valid files',
      () async {
    final payload = _samplePayload();

    // Expected reconciled totals (vacant A-103 excluded from eligible obligations)
    expect(payload.totalFlats, 4);
    expect(payload.occupiedFlats, 3);
    expect(payload.vacantFlats, 1);
    expect(payload.totalOriginalRent, 185000.0);
    expect(payload.totalDiscount, 6500.0);
    expect(payload.totalNetRentDue, 178500.0);
    expect(payload.totalSettledRent, 173500.0);
    expect(payload.totalOutstandingRent, 5000.0);
    expect(payload.totalAdvanceCredit, 25000.0);
    // Fundamental accounting identities
    expect(payload.totalOriginalRent - payload.totalDiscount, payload.totalNetRentDue);
    expect(payload.totalNetRentDue, payload.totalSettledRent + payload.totalOutstandingRent);

    // 1. CSV verification
    final csvBytes = ReportExportService.buildCsvBytes(payload);
    final csvText = utf8.decode(csvBytes);
    final parsedCsv = const CsvToListConverter().convert(csvText);
    expect(parsedCsv.first, ReportExportService.headers);
    expect(parsedCsv.length, 5); // header + 4 rows
    // Formula-injection sanitization
    expect(parsedCsv[4][2].toString(), startsWith("'=SUM"));
    // dd-MM-yyyy date formatting
    expect(parsedCsv[1][11].toString(), '02-12-2026');
    expect(parsedCsv[1][12].toString(), '31-12-2026');
    expect(parsedCsv[1].skip(13).map((v) => double.parse(v.toString())), [15500, 3000, 0]);

    double csvOriginalSum = 0;
    double csvDiscountSum = 0;
    double csvNetSum = 0;
    double csvSettledSum = 0;
    double csvOutstandingSum = 0;
    for (int i = 1; i < parsedCsv.length; i++) {
      csvOriginalSum += double.parse(parsedCsv[i][4].toString());
      csvDiscountSum += double.parse(parsedCsv[i][5].toString());
      csvNetSum += double.parse(parsedCsv[i][6].toString());
      csvSettledSum += double.parse(parsedCsv[i][7].toString());
      csvOutstandingSum += double.parse(parsedCsv[i][8].toString());
    }
    expect(csvOriginalSum, payload.totalOriginalRent);
    expect(csvDiscountSum, payload.totalDiscount);
    expect(csvNetSum, payload.totalNetRentDue);
    expect(csvSettledSum, payload.totalSettledRent);
    expect(csvOutstandingSum, payload.totalOutstandingRent);
    expect(csvNetSum, csvSettledSum + csvOutstandingSum);

    // 2. Excel verification
    final xlsxBytes = ReportExportService.buildExcelBytes(payload);
    final decoded = Excel.decodeBytes(xlsxBytes);
    expect(decoded.sheets.keys.toList(), ['Rent Report']);
    final sheet = decoded.sheets['Rent Report']!;
    // Find Grand Total row and verify numeric cell types & values
    final grandRow = sheet.rows.last;
    expect(grandRow[0]?.value.toString(), 'Grand Total');
    expect(_cellNum(grandRow[4]?.value), payload.totalOriginalRent);
    expect(_cellNum(grandRow[5]?.value), payload.totalDiscount);
    expect(_cellNum(grandRow[6]?.value), payload.totalNetRentDue);
    expect(_cellNum(grandRow[7]?.value), payload.totalSettledRent);
    expect(_cellNum(grandRow[8]?.value), payload.totalOutstandingRent);
    expect(_cellNum(grandRow[9]?.value), payload.totalAdvanceCredit);

    // Verify genuine DateCellValue in first data row
    final headerIdx = sheet.rows.indexWhere(
      (r) => r.isNotEmpty && r[0]?.value.toString() == 'Building',
    );
    expect(headerIdx, greaterThan(0));
    final firstDataRow = sheet.rows[headerIdx + 1];
    expect(firstDataRow[11]?.value, isA<DateCellValue>());
    final paidDate = firstDataRow[11]!.value as DateCellValue;
    expect(paidDate.day, 2);
    expect(paidDate.month, 12);
    expect(paidDate.year, 2026);

    // 3. PDF verification
    final pdfBytes = await ReportExportService.buildPdfBytes(payload);
    expect(pdfBytes.length, greaterThan(1000));
    expect(ascii.decode(pdfBytes.sublist(0, 5)), '%PDF-');

    // Write actual sample files into scratch directory for inspection
    final outDir = Directory(
      r'C:\Users\Emmanual\.gemini\antigravity\brain\c9d39b76-a21c-4ae5-824c-2a44d0abc4cb\scratch\sample_exports',
    );
    outDir.createSync(recursive: true);
    File('${outDir.path}\\${payload.buildFileName('pdf')}').writeAsBytesSync(pdfBytes);
    File('${outDir.path}\\${payload.buildFileName('xlsx')}').writeAsBytesSync(xlsxBytes);
    File('${outDir.path}\\${payload.buildFileName('csv')}').writeAsBytesSync(csvBytes);
  });

  test('PDF, Excel, and CSV handle empty reports and 250-row multi-page scale reports',
      () async {
    final emptyPayload = ReportExportPayload(
      month: 12,
      year: 2026,
      periodLabel: 'Dec 2026',
      buildingLabel: 'Sunrise Residency',
      statusFilterLabel: 'Pending',
      searchQuery: 'none',
      includeVacant: false,
      generatedAt: DateTime(2026, 12, 20),
      rows: const [],
    );

    final emptyPdf = await ReportExportService.buildPdfBytes(emptyPayload);
    final emptyXlsx = ReportExportService.buildExcelBytes(emptyPayload);
    final emptyCsv = ReportExportService.buildCsvBytes(emptyPayload);
    expect(ascii.decode(emptyPdf.sublist(0, 5)), '%PDF-');
    expect(Excel.decodeBytes(emptyXlsx).sheets.containsKey('Rent Report'), isTrue);
    expect(const CsvToListConverter().convert(utf8.decode(emptyCsv)).length, 1);

    // 250-row multi-building scale test
    final largeRows = List<Map<String, dynamic>>.generate(250, (i) {
      final bld = i < 125 ? 'Sunrise Residency' : 'Green Valley Apartments';
      return {
        'buildingName': bld,
        'flatNumber': 'F-${(i + 1).toString().padLeft(3, '0')}',
        'tenantName': 'Tenant ${i + 1}',
        'status': i % 3 == 0 ? 'paid' : (i % 3 == 1 ? 'partial' : 'pending'),
        'monthlyRent': 15000.0,
        'discount': i % 5 == 0 ? 500.0 : 0.0,
        'netRent': i % 5 == 0 ? 14500.0 : 15000.0,
        'allocatedAmount': i % 3 == 0 ? (i % 5 == 0 ? 14500.0 : 15000.0) : (i % 3 == 1 ? 5000.0 : 0.0),
        'outstanding': i % 3 == 0 ? 0.0 : (i % 3 == 1 ? (i % 5 == 0 ? 9500.0 : 10000.0) : (i % 5 == 0 ? 14500.0 : 15000.0)),
        'advanceAmount': 0.0,
        'paymentMethod': i % 3 == 2 ? null : 'UPI',
        'paymentDate': i % 3 == 2 ? null : '2026-12-10',
        'leaseEnd': '2027-12-31',
      };
    });

    final largePayload = ReportExportPayload(
      month: 12,
      year: 2026,
      periodLabel: 'Dec 2026',
      buildingLabel: 'All Buildings',
      statusFilterLabel: 'All',
      searchQuery: '',
      includeVacant: false,
      generatedAt: DateTime(2026, 12, 20),
      rows: largeRows,
    );

    final largePdf = await ReportExportService.buildPdfBytes(largePayload);
    final largeXlsx = ReportExportService.buildExcelBytes(largePayload);
    final largeCsv = ReportExportService.buildCsvBytes(largePayload);
    expect(ascii.decode(largePdf.sublist(0, 5)), '%PDF-');
    expect(const CsvToListConverter().convert(utf8.decode(largeCsv)).length, 251);
    expect(Excel.decodeBytes(largeXlsx).sheets['Rent Report']!.rows.length, greaterThan(255));

    // Write multi-page 250-row sample PDF for visual inspection
    final outDir = Directory(
      r'C:\Users\Emmanual\.gemini\antigravity\brain\c9d39b76-a21c-4ae5-824c-2a44d0abc4cb\scratch\sample_exports',
    );
    outDir.createSync(recursive: true);
    File('${outDir.path}\\sample_250_rows.pdf').writeAsBytesSync(largePdf);
  });

  test('PDF, Excel, and CSV preserve decimal monetary amounts without rounding away paise',
      () async {
    final decimalPayload = ReportExportPayload(
      month: 12,
      year: 2026,
      periodLabel: 'Dec 2026',
      buildingLabel: 'Sunrise Residency',
      statusFilterLabel: 'All',
      searchQuery: '',
      includeVacant: false,
      generatedAt: DateTime(2026, 12, 20),
      rows: [
        {
          'buildingName': 'Sunrise Residency',
          'flatNumber': 'A-101',
          'tenantName': 'Decimal Tenant',
          'status': 'partial',
          'monthlyRent': 12345.75,
          'discount': 100.25,
          'netRent': 12245.50,
          'allocatedAmount': 10000.25,
          'outstanding': 2245.25,
          'advanceAmount': 0.0,
          'paymentMethod': 'UPI',
          'paymentDate': '2026-12-10',
          'leaseEnd': '2027-12-31',
        },
      ],
    );

    expect(decimalPayload.hasFractionalAmounts, isTrue);
    expect(decimalPayload.totalNetRentDue, decimalPayload.totalSettledRent + decimalPayload.totalOutstandingRent);

    final csvText = utf8.decode(ReportExportService.buildCsvBytes(decimalPayload));
    expect(csvText, contains('12345.75'));
    expect(csvText, contains('100.25'));
    expect(csvText, contains('12245.50'));
    expect(csvText, contains('2245.25'));

    final xlsx = Excel.decodeBytes(ReportExportService.buildExcelBytes(decimalPayload));
    final grandRow = xlsx.sheets['Rent Report']!.rows.last;
    expect(_cellNum(grandRow[4]?.value), 12345.75);
    expect(_cellNum(grandRow[6]?.value), 12245.50);
    expect(grandRow[6]?.cellStyle?.numberFormat.formatCode, '#,##0.00');

    final pdfBytes = await ReportExportService.buildPdfBytes(decimalPayload);
    expect(ascii.decode(pdfBytes.sublist(0, 5)), '%PDF-');
  });

  testWidgets('ReportsScreen exposes Export Report menu even when all building sections are collapsed',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(EnvironmentConfig.resolve(appEnv: 'demo'));
    final store = DataStore();
    store.activateForUser('1', 'admin');
    await store.clearAllForCurrentUser();
    await store.resetDemoUsers();

    final auth = AuthProvider();
    await auth.restore();
    final app = AppProvider();
    await app.bindSession('${auth.user!['id']}');
    await app.flushPersistence();

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<AppProvider>.value(value: app),
        ],
        child: MaterialApp(theme: AppTheme.theme, home: const ReportsScreen()),
      ),
    );
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 5),
    );

    // Collapse both buildings in the UI
    await tester.tap(find.text('Sunrise Residency'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Green Valley Apartments'));
    await tester.pumpAndSettle();

    expect(find.text('A-101'), findsNothing);
    // Export button remains available and enabled for the full dataset
    expect(find.byTooltip('Export Report'), findsOneWidget);
    await tester.tap(find.byTooltip('Export Report'));
    await tester.pumpAndSettle();
    expect(find.text('Export PDF'), findsOneWidget);
    expect(find.text('Export Excel'), findsOneWidget);
    expect(find.text('Export CSV'), findsOneWidget);

    await app.flushPersistence();
    app.dispose();
    auth.dispose();
    AppConfig.setOverrideForTesting(null);
  });
}
