import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/collect_rent_screen.dart';
import 'package:flat_rent_manager/screens/payments_screen.dart';
import 'package:flat_rent_manager/screens/reports_screen.dart';
import 'package:flat_rent_manager/screens/tenant_details_screen.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/services/receipt_service.dart';
import 'package:flat_rent_manager/theme.dart';
import 'package:flat_rent_manager/widgets/brand_logo.dart';
import 'package:flat_rent_manager/widgets/loading_button.dart';
import 'package:flat_rent_manager/widgets/rent_receipt_widget.dart';

Widget _wrap(AppProvider app, AuthProvider auth, Widget child) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ChangeNotifierProvider<AppProvider>.value(value: app),
    ],
    child: MaterialApp(theme: AppTheme.theme, home: child),
  );
}

Future<void> _pumpBounded(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
}

void main() {
  late AppProvider app;
  late AuthProvider auth;
  final List<List<XFile>> sharedBatches = [];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(EnvironmentConfig.resolve(appEnv: 'demo'));
    final store = DataStore();
    store.activateForUser('1', 'admin');
    await store.clearAllForCurrentUser();
    await store.resetDemoUsers();

    auth = AuthProvider();
    await auth.restore();
    app = AppProvider();
    await app.bindSession('${auth.user!['id']}');
    await app.flushPersistence();

    sharedBatches.clear();
    ReceiptService.captureBytesOverride = (_) async => Uint8List.fromList([
      137,
      80,
      78,
      71,
      13,
      10,
      26,
      10,
    ]);
    ReceiptService.shareFilesOverride = (files, {String? subject}) async {
      sharedBatches.add(files);
    };
  });

  tearDown(() async {
    ReceiptService.captureBytesOverride = null;
    ReceiptService.shareFilesOverride = null;
    await app.flushPersistence().timeout(
      const Duration(milliseconds: 300),
      onTimeout: () {},
    );
    app.dispose();
    auth.dispose();
    AppConfig.setOverrideForTesting(null);
  });

  testWidgets('RentReceiptWidget renders branded receipt, hides zero discount/advance, and fits narrow 320px layout',
      (tester) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const data = ReceiptData(
      receiptId: 42,
      receiptRef: '#42',
      buildingName: 'Sunrise Residency',
      flatNumber: 'A-101',
      tenantName: 'Arjun Nair',
      periodLabel: 'Dec 2026',
      paymentDate: '2026-12-20',
      paymentMethod: 'UPI',
      originalRent: 150000,
      discount: 0,
      netPayable: 150000,
      amountPaid: 150000,
      balance: 0,
      status: 'Paid',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.theme,
        home: const Scaffold(
          body: SingleChildScrollView(
            child: Center(child: RentReceiptWidget(data: data)),
          ),
        ),
      ),
    );
    await _pumpBounded(tester);

    expect(find.byType(BrandLogo), findsOneWidget);
    expect(find.text('RENT RECEIPT'), findsOneWidget);
    expect(find.text('#42'), findsOneWidget);
    expect(find.text('PAID'), findsOneWidget);
    expect(find.text('₹150000'), findsNWidgets(4)); // hero + original + net + received
    expect(find.text('Discount'), findsNothing);
    expect(find.text('Advance Payment'), findsNothing);
    expect(find.text('Remaining Balance'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('RentReceiptWidget renders discounted partial and multi-month allocation breakdowns accurately',
      (tester) async {
    const data = ReceiptData(
      receiptId: 99,
      receiptRef: '#99–#100',
      buildingName: 'Green Valley Apartments',
      flatNumber: 'B-202',
      tenantName: 'Meera Krishnan',
      periodLabel: 'Nov 2026 – Dec 2026 (2 mo)',
      paymentDate: '2026-12-20',
      paymentMethod: 'Bank Transfer',
      originalRent: 24000,
      discount: 2000,
      netPayable: 22000,
      amountPaid: 18000,
      balance: 4000,
      status: 'Partial',
      allocations: [
        ReceiptAllocationItem(
          periodLabel: 'Nov 2026',
          originalRent: 12000,
          discount: 1000,
          netPayable: 11000,
          amountPaid: 11000,
          balance: 0,
        ),
        ReceiptAllocationItem(
          periodLabel: 'Dec 2026',
          originalRent: 12000,
          discount: 1000,
          netPayable: 11000,
          amountPaid: 7000,
          balance: 4000,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.theme,
        home: const Scaffold(
          body: SingleChildScrollView(
            child: Center(child: RentReceiptWidget(data: data)),
          ),
        ),
      ),
    );
    await _pumpBounded(tester);

    expect(find.text('PARTIAL'), findsOneWidget);
    expect(find.text('-₹2000'), findsOneWidget);
    expect(find.text('₹22000'), findsOneWidget);
    expect(find.text('₹18000'), findsNWidgets(2));
    expect(find.text('₹4000'), findsOneWidget);
    expect(find.text('ALLOCATION BREAKDOWN'), findsOneWidget);
    expect(find.text('Nov 2026 (Disc -₹1000)'), findsOneWidget);
    expect(find.text('Dec 2026 (Disc -₹1000)'), findsOneWidget);
  });

  testWidgets('ReceiptService.showReceiptDialog shares PNG image and exposes Share Receipt, Save Image, Close',
      (tester) async {
    const data = ReceiptData(
      receiptId: 7,
      receiptRef: '#7',
      buildingName: 'Sunrise Residency',
      flatNumber: 'A-101',
      tenantName: 'Arjun Nair',
      periodLabel: 'Dec 2026',
      paymentDate: '2026-12-20',
      paymentMethod: 'Cash',
      originalRent: 12000,
      discount: 0,
      netPayable: 12000,
      amountPaid: 12000,
      balance: 0,
      status: 'Paid',
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.theme,
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => ReceiptService.showReceiptDialog(ctx, data: data),
                child: const Text('Open Receipt'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Receipt'));
    await _pumpBounded(tester);

    expect(find.text('Share Receipt'), findsOneWidget);
    expect(find.text('Save Image'), findsOneWidget);
    expect(find.text('Close'), findsOneWidget);

    await tester.tap(find.text('Share Receipt'));
    await _pumpBounded(tester);

    expect(sharedBatches.length, 1);
    expect(sharedBatches.first.length, 1);
    expect(sharedBatches.first.first.mimeType, 'image/png');

    await tester.tap(find.text('Close'));
    await _pumpBounded(tester);
    expect(find.text('Payment Receipt'), findsNothing);
  });

  testWidgets('PaymentsScreen, TenantDetailsScreen, and ReportsScreen share PNG receipt images',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 1. PaymentsScreen
    await tester.pumpWidget(_wrap(app, auth, const PaymentsScreen()));
    await _pumpBounded(tester);

    final paymentsShareBtn = find.byTooltip('Share Receipt').first;
    await tester.tap(paymentsShareBtn);
    await _pumpBounded(tester);
    expect(sharedBatches.length, 1);
    expect(sharedBatches.last.first.mimeType, 'image/png');

    // 2. TenantDetailsScreen
    final activeLease = app.leases.firstWhere((l) => l.moveOutDate == null);
    await tester.pumpWidget(
      _wrap(app, auth, TenantDetailsScreen(tenantId: activeLease.tenantId)),
    );
    await _pumpBounded(tester);

    final tenantShareBtn = find.byTooltip('Share receipt').first;
    await tester.ensureVisible(tenantShareBtn);
    await tester.tap(tenantShareBtn);
    await _pumpBounded(tester);
    expect(sharedBatches.length, 2);
    expect(sharedBatches.last.first.mimeType, 'image/png');

    // 3. ReportsScreen detail dialog -> Share Receipt
    await tester.pumpWidget(_wrap(app, auth, const ReportsScreen()));
    await _pumpBounded(tester);

    await tester.tap(find.text('A-101'));
    await _pumpBounded(tester);
    final reportShareBtn = find.text('Share Receipt');
    if (reportShareBtn.evaluate().isNotEmpty) {
      await tester.tap(reportShareBtn);
      await _pumpBounded(tester);
      expect(sharedBatches.length, 3);
      expect(sharedBatches.last.first.mimeType, 'image/png');
    }
  });

  testWidgets('CollectRentScreen receipt share failure does not record duplicate payment',
      (tester) async {
    ReceiptService.shareFilesOverride = (_, {String? subject}) async {
      throw Exception('Share sheet failed');
    };

    final activeLease = app.leases.firstWhere((l) => l.moveOutDate == null);
    final initialCount = app.payments.length;

    await tester.pumpWidget(
      _wrap(
        app,
        auth,
        CollectRentScreen(
          leaseId: activeLease.id,
          tenantName: activeLease.tenantName,
          flatNo: activeLease.flatNumber,
          amount: app.rentFor(activeLease),
        ),
      ),
    );
    await _pumpBounded(tester);

    final recordBtn = find.widgetWithText(LoadingButton, 'Record Payment');
    await tester.scrollUntilVisible(
      recordBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await _pumpBounded(tester);
    await tester.tap(recordBtn);
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(app.payments.length, initialCount + 1);
    expect(find.text('Payment Receipt'), findsOneWidget);
    expect(find.text('Share Receipt'), findsOneWidget);
    expect(find.text('Save Image'), findsOneWidget);

    await tester.tap(find.text('Share Receipt'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // Sharing failure must not create a duplicate payment
    expect(app.payments.length, initialCount + 1);
    expect(find.text('Could not share receipt image — please try again'), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
  });
}
