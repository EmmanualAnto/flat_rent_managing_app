import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/payments_screen.dart';
import 'package:flat_rent_manager/screens/reports_screen.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/theme.dart';
import 'package:flat_rent_manager/utils/date_formatters.dart';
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
  group('DateFormatters unit tests', () {
    test('formats DateTime and ISO strings as dd-MM-yyyy with zero-padded day/month', () {
      expect(DateFormatters.formatDate(DateTime(2026, 1, 5)), '05-01-2026');
      expect(DateFormatters.formatDate('2026-12-20'), '20-12-2026');
      expect(DateFormatters.formatDate('2026-03-04T23:55:00Z'), '04-03-2026');
      expect(DateFormatters.formatDate(null), '-');
      expect(DateFormatters.formatDate('   '), '-');
    });

    test('preserves time when formatting DateTime via formatDateTime', () {
      expect(
        DateFormatters.formatDateTime(DateTime(2026, 12, 20, 14, 35)),
        '20-12-2026 14:35',
      );
      expect(DateFormatters.formatDateTime('2026-12-20'), '20-12-2026');
      expect(DateFormatters.formatDateTime(null), '-');
    });

    test('parses dd-MM-yyyy and rejects invalid calendar dates', () {
      expect(
        DateFormatters.tryParseDate('20-12-2026'),
        DateTime(2026, 12, 20),
      );
      expect(
        DateFormatters.toStorageDate('20-12-2026'),
        '2026-12-20',
      );
      expect(DateFormatters.tryParseDate('31-02-2026'), isNull);
    });

    test('matchesDateQuery matches both dd-MM-yyyy and yyyy-MM-dd', () {
      expect(DateFormatters.matchesDateQuery('2026-12-20', '20-12-2026'), isTrue);
      expect(DateFormatters.matchesDateQuery('2026-12-20', '2026-12-20'), isTrue);
      expect(DateFormatters.matchesDateQuery('2026-12-20', '19-12-2026'), isFalse);
    });
  });

  group('UI date formatting across screens and viewports', () {
    late AppProvider app;
    late AuthProvider auth;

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
    });

    tearDown(() async {
      await app.flushPersistence();
      app.dispose();
      auth.dispose();
      AppConfig.setOverrideForTesting(null);
    });

    testWidgets('RentReceiptWidget formats paymentDate as dd-MM-yyyy and preserves month/year period',
        (tester) async {
      const data = ReceiptData(
        receiptId: 12,
        receiptRef: '#12',
        buildingName: 'Sunrise Residency',
        flatNumber: 'A-101',
        tenantName: 'Arjun Nair',
        periodLabel: 'Dec 2026',
        paymentDate: '2026-12-05',
        paymentMethod: 'UPI',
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
          home: const Scaffold(
            body: SingleChildScrollView(
              child: Center(child: RentReceiptWidget(data: data)),
            ),
          ),
        ),
      );
      await _pumpBounded(tester);

      expect(find.text('05-12-2026'), findsOneWidget);
      expect(find.text('Dec 2026'), findsOneWidget);
    });

    testWidgets('PaymentsScreen renders dd-MM-yyyy dates on mobile, tablet, and desktop',
        (tester) async {
      final firstPayment = app.payments.first;
      final expectedDate = DateFormatters.formatDate(firstPayment.paymentDate);

      for (final size in const [
        Size(390, 844),
        Size(768, 1024),
        Size(1280, 800),
      ]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(_wrap(app, auth, const PaymentsScreen()));
        await _pumpBounded(tester);

        expect(find.textContaining(expectedDate), findsWidgets);
        expect(tester.takeException(), isNull);
      }

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    testWidgets('ReportsScreen detail dialog displays dd-MM-yyyy Paid Date and Lease dates',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_wrap(app, auth, const ReportsScreen()));
      await _pumpBounded(tester);

      await tester.tap(find.text('A-101'));
      await _pumpBounded(tester);

      final lease = app.leases.firstWhere((l) => l.flatNumber == 'A-101');
      expect(
        find.text(
          '${DateFormatters.formatDate(lease.leaseStart)} → ${DateFormatters.formatDate(lease.leaseEnd)}',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
