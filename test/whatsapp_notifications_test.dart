import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/models/flat_model.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/services/receipt_service.dart';
import 'package:flat_rent_manager/services/whatsapp_helper.dart';
import 'package:flat_rent_manager/theme.dart';
import 'package:flat_rent_manager/widgets/rent_receipt_widget.dart';

void main() {
  group('Indian (+91) phone normalization & validation', () {
    test('normalizes 10-digit, 0-prefixed, 91, +91, and 0091 Indian numbers without duplicate prefixes', () {
      for (final raw in const [
        '9876501234',
        '98765 01234',
        '09876501234',
        '919876501234',
        '+91 98765 01234',
        '00919876501234',
      ]) {
        final res = WhatsAppHelper.normalizePhone(raw);
        expect(res.isValid, isTrue, reason: 'Failed for $raw');
        expect(res.localDigits, '9876501234');
        expect(res.e164Digits, '919876501234');
        expect(res.displayNumber, '+919876501234');
      }
      expect(WhatsAppHelper.extractIndianLocal10('+91 9876501234'), '9876501234');
      expect(WhatsAppHelper.extractIndianLocal10('00919876501234'), '9876501234');
    });

    test('rejects missing, duplicate-prefix, invalid-length, and non-Indian international numbers', () {
      expect(WhatsAppHelper.normalizePhone('').isValid, isFalse);
      expect(WhatsAppHelper.normalizePhone('12345').isValid, isFalse);
      expect(WhatsAppHelper.normalizePhone('+91 919876501234').isValid, isFalse);
      expect(WhatsAppHelper.normalizePhone('+971 50 123 4567').isValid, isFalse);
      expect(WhatsAppHelper.normalizePhone('0044 7700 900123').isValid, isFalse);
      expect(WhatsAppHelper.normalizePhone('+1 415 555 0199').isValid, isFalse);
    });
  });

  group('Intelligent rent reminder scenarios', () {
    final lease = Lease(
      id: 1,
      tenantId: 1,
      flatId: 1,
      leaseStart: '2026-12-01',
      leaseEnd: '2027-11-30',
      monthlyRent: 18500,
      flatNumber: 'A-101',
      buildingName: 'Sunrise Residency',
    );

    test('upcoming rent before due date is never marked overdue', () {
      final plan = WhatsAppHelper.buildRentReminder(
        tenantName: 'Arjun Mehta',
        lease: lease,
        monthlyRent: 18500,
        leasePayments: const [],
        asOf: DateTime(2026, 12, 2),
      );
      expect(plan.scenario, ReminderScenario.upcoming);
      expect(plan.payableAmount, 18500);
      expect(plan.message, contains('due in 3 days'));
      expect(plan.message, contains('05-12-2026'));
      expect(plan.message, isNot(contains('overdue')));
    });

    test('rent due today reports due today with dd-MM-yyyy', () {
      final plan = WhatsAppHelper.buildRentReminder(
        tenantName: 'Arjun Mehta',
        lease: lease,
        monthlyRent: 18500,
        leasePayments: const [],
        asOf: DateTime(2026, 12, 5),
      );
      expect(plan.scenario, ReminderScenario.dueToday);
      expect(plan.message, contains('due today'));
      expect(plan.message, contains('05-12-2026'));
      expect(plan.message, contains('₹18500'));
    });

    test('rent after due date reports exact overdue days', () {
      final plan = WhatsAppHelper.buildRentReminder(
        tenantName: 'Arjun Mehta',
        lease: lease,
        monthlyRent: 18500,
        leasePayments: const [],
        asOf: DateTime(2026, 12, 10),
      );
      expect(plan.scenario, ReminderScenario.overdue);
      expect(plan.message, contains('overdue by 5 days'));
      expect(plan.message, contains('05-12-2026'));
      expect(plan.message, contains('₹18500'));
    });

    test('partial payment mentions remaining balance instead of full rent', () {
      final plan = WhatsAppHelper.buildRentReminder(
        tenantName: 'Arjun Mehta',
        lease: lease,
        monthlyRent: 18500,
        leasePayments: [
          RentPayment(
            id: 1,
            leaseId: 1,
            month: 12,
            year: 2026,
            amount: 18500,
            amountPaid: 10000,
            balance: 8500,
            paymentDate: '2026-12-03',
            status: 'partial',
          ),
        ],
        asOf: DateTime(2026, 12, 8),
      );
      expect(plan.scenario, ReminderScenario.partial);
      expect(plan.payableAmount, 8500);
      expect(plan.message, contains('Remaining Balance: ₹8500'));
      expect(plan.message, isNot(contains('18500')));
    });

    test('multiple overdue periods lists all overdue months and total outstanding', () {
      final octLease = lease.copyWith(leaseStart: '2026-10-01');
      final plan = WhatsAppHelper.buildRentReminder(
        tenantName: 'Arjun Mehta',
        lease: octLease,
        monthlyRent: 18500,
        leasePayments: const [],
        asOf: DateTime(2026, 12, 10),
      );
      expect(plan.scenario, ReminderScenario.multipleOverdue);
      expect(plan.payableAmount, 55500);
      expect(plan.message, contains('Oct 2026, Nov 2026, Dec 2026'));
      expect(plan.message, contains('Total Outstanding Balance: ₹55500'));
    });

    test('fully settled rent sends confirmation without payment-due demand', () {
      final plan = WhatsAppHelper.buildRentReminder(
        tenantName: 'Arjun Mehta',
        lease: lease,
        monthlyRent: 18500,
        leasePayments: [
          RentPayment(
            id: 1,
            leaseId: 1,
            month: 12,
            year: 2026,
            amount: 18500,
            amountPaid: 18500,
            balance: 0,
            paymentDate: '2026-12-02',
            status: 'paid',
            settled: true,
          ),
        ],
        asOf: DateTime(2026, 12, 10),
      );
      expect(plan.scenario, ReminderScenario.settled);
      expect(plan.isSettled, isTrue);
      expect(plan.payableAmount, 0);
      expect(plan.message, contains('fully settled'));
      expect(plan.message, isNot(contains('overdue')));
    });
  });

  group('Recipient resolution, missing contact UI, and PNG receipt WhatsApp sharing', () {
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
      ReceiptService.captureBytesOverride = null;
      ReceiptService.shareFilesOverride = null;
      ReceiptService.whatsappImageShareOverride = null;
      ReceiptService.tempDirOverride = null;
      await app.flushPersistence();
      app.dispose();
      auth.dispose();
      AppConfig.setOverrideForTesting(null);
    });

    test('resolveTenantPhone selects designated primary phone before phone2', () {
      final firstLease = app.leases.first;
      final tenant = app.getTenant(firstLease.tenantId)!;
      expect(
        WhatsAppHelper.resolveTenantPhone(app, lease: firstLease),
        tenant.phone,
      );
    });

    testWidgets('showNotifySheet prompts to update contact when phone is missing/invalid',
        (tester) async {
      final invalidTenant = Tenant(id: 99, name: 'No Phone Tenant', phone: '123');
      final lease = Lease(
        id: 99,
        tenantId: 99,
        flatId: 1,
        leaseStart: '2026-12-01',
        leaseEnd: '2027-11-30',
        monthlyRent: 15000,
        flatNumber: 'A-101',
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ChangeNotifierProvider<AppProvider>.value(value: app),
          ],
          child: MaterialApp(
            theme: AppTheme.theme,
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => WhatsAppHelper.showNotifySheet(
                      ctx,
                      tenant: invalidTenant,
                      lease: lease,
                    ),
                    child: const Text('Notify'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Notify'));
      await tester.pumpAndSettle();

      expect(find.text('Notify Tenant'), findsOneWidget);
      expect(find.text('Update Contact Details'), findsOneWidget);
      expect(find.textContaining('10-digit Indian'), findsOneWidget);
    });

    testWidgets('ReceiptService targets tenant WhatsApp with PNG and falls back to PNG SharePlus',
        (tester) async {
      String? targetedPhone;
      String? targetedCaption;
      final fallbackBatches = <List<XFile>>[];

      ReceiptService.tempDirOverride = () async => Directory.systemTemp;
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
      ReceiptService.whatsappImageShareOverride = ({
        required String imagePath,
        required String phone,
        required String text,
      }) async {
        targetedPhone = phone;
        targetedCaption = text;
        return false; // force fallback to SharePlus
      };
      ReceiptService.shareFilesOverride = (files, {String? subject}) async {
        fallbackBatches.add(files);
      };

      const data = ReceiptData(
        receiptId: 5,
        receiptRef: '#5',
        flatNumber: 'A-101',
        tenantName: 'Arjun Mehta',
        periodLabel: 'Dec 2026',
        paymentDate: '2026-12-05',
        paymentMethod: 'UPI',
        originalRent: 18500,
        discount: 0,
        netPayable: 18500,
        amountPaid: 18500,
        balance: 0,
        status: 'Paid',
        recipientPhone: '+91 98765 01234',
      );

      late BuildContext rootCtx;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme,
          home: Builder(
            builder: (ctx) {
              rootCtx = ctx;
              return const Scaffold(body: SizedBox());
            },
          ),
        ),
      );

      final ok = await tester.runAsync(
        () => ReceiptService.shareReceiptImage(rootCtx, data: data),
      );
      expect(ok, isTrue);
      expect(targetedPhone, '919876501234');
      expect(targetedCaption, 'Rent Receipt for Arjun Mehta — Dec 2026');
      expect(targetedCaption, isNot(contains('18500')));
      expect(fallbackBatches.length, 1);
      expect(fallbackBatches.first.first.mimeType, 'image/png');
    });
  });
}
