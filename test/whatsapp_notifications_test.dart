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
  group('International E.164 phone normalization & validation', () {
    test('normalizes Indian, Bahrain, UAE, Saudi, UK, and US formats with spaces, punctuation, + and 00 prefixes', () {
      final cases = <String, String>{
        // India (+91) — international & confident legacy Indian 10-digit
        '+91 98765 01234': '+919876501234',
        '0091 98765-01234': '+919876501234',
        '9876501234': '+919876501234',
        '98765 01234': '+919876501234',
        '09876501234': '+919876501234',
        '919876501234': '+919876501234',
        // Bahrain (+973)
        '+973 3912 3456': '+97339123456',
        '00973-3912-3456': '+97339123456',
        // UAE (+971)
        '+971 50 123 4567': '+971501234567',
        '00971 (50) 123-4567': '+971501234567',
        // Saudi Arabia (+966)
        '+966 50 123 4567': '+966501234567',
        '00966 55 987 6543': '+966559876543',
        // United Kingdom (+44) — including pasted trunk (0)
        '+44 7911 123456': '+447911123456',
        '+44 (0) 7911 123456': '+447911123456',
        '0044 7700 900123': '+447700900123',
        // United States (+1)
        '+1 (415) 555-2671': '+14155552671',
        '001 415-555-0199': '+14155550199',
      };
      for (final entry in cases.entries) {
        final res = WhatsAppHelper.normalizePhone(entry.key);
        expect(res.isValid, isTrue, reason: 'Failed for ${entry.key}: ${res.errorMessage}');
        expect(res.displayNumber, entry.value, reason: 'Wrong E.164 for ${entry.key}');
        expect(res.e164Digits, entry.value.substring(1));
      }
      expect(WhatsAppHelper.formatPhoneForInput('9876501234'), '+919876501234');
      expect(WhatsAppHelper.formatPhoneForInput('+973 3912 3456'), '+97339123456');
      expect(WhatsAppHelper.formatPhoneForInput('39123456'), '39123456');
    });

    test('rejects invalid country codes, wrong lengths, duplicate prefixes, and never guesses ambiguous local numbers as +91', () {
      for (final bad in const [
        '',
        '12345',
        '+91 919876501234', // duplicate +91
        '+999 12345678', // unassigned country code
        '+0 123456789', // country code starting with 0
        '+973 12345', // too short for Bahrain
        '+1 415 555 2671 99', // too long for US
        '+1 015 555 2671', // invalid NANP area code
        '4155552671', // ambiguous US 10-digit without country code -> must NOT guess +91
        '39123456', // Bahrain without country code
        '501234567', // UAE without country code
        '+91 abc 12345', // letters
      ]) {
        expect(
          WhatsAppHelper.normalizePhone(bad).isValid,
          isFalse,
          reason: 'Should reject "$bad"',
        );
      }

      // Form input mode requires explicit + or 00 country code even for 10-digit Indian numbers.
      expect(
        WhatsAppHelper.normalizePhone('9876501234', requireCountryCode: true).isValid,
        isFalse,
      );
      expect(
        WhatsAppHelper.normalizePhone('+91 98765 01234', requireCountryCode: true).isValid,
        isTrue,
      );
      expect(
        WhatsAppHelper.normalizePhone('00973 3912 3456', requireCountryCode: true).isValid,
        isTrue,
      );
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
      ReceiptService.webDownloadOverride = null;
      ReceiptService.whatsappChatLauncherOverride = null;
      ReceiptService.forceWebWorkflowForTesting = null;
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
      expect(find.textContaining('country code'), findsOneWidget);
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

    test('historical moved-out tenant payment receipt resolves previous tenant phone, never current flat occupant', () async {
      // Create a moved-out tenant with a Bahrain number on flat 1, while flat 1 has a DIFFERENT active occupant.
      final activeLease = app.leases.firstWhere((l) => l.moveOutDate == null);
      final currentTenant = app.getTenant(activeLease.tenantId)!;

      final previousTenant = await app.addTenant(
        Tenant(
          name: 'Historical Bahrain Tenant',
          phone: '+973 3912 3456',
        ),
      );
      final movedOutLease = Lease(
        id: 9001,
        tenantId: previousTenant.id!,
        flatId: activeLease.flatId,
        leaseStart: '2025-01-01',
        leaseEnd: '2025-12-31',
        moveOutDate: '2025-12-31',
        monthlyRent: 15000,
        tenantName: previousTenant.name,
        tenantPhone: previousTenant.phone,
        flatNumber: activeLease.flatNumber,
      );
      final historicalPayment = RentPayment(
        id: 9002,
        leaseId: movedOutLease.id!,
        tenantId: previousTenant.id,
        month: 11,
        year: 2025,
        amount: 15000,
        amountPaid: 15000,
        balance: 0,
        paymentDate: '2025-12-02',
        paymentMethod: 'Bank Transfer',
        status: 'paid',
        settled: true,
        tenantName: previousTenant.name,
      );

      final receipt = ReceiptData.fromPayment(
        historicalPayment,
        provider: app,
        lease: movedOutLease,
      );
      expect(receipt.tenantId, previousTenant.id);
      expect(receipt.recipientPhone, '+973 3912 3456');
      expect(receipt.recipientPhone, isNot(currentTenant.phone));
    });

    testWidgets('sendReceiptViaWhatsApp on Web/PWA downloads PNG locally, opens exact tenant wa.me chat, and never triggers generic share sheet',
        (tester) async {
      String? downloadedFile;
      int downloadedBytes = 0;
      Uri? launchedUri;
      var genericShareCalled = false;

      ReceiptService.forceWebWorkflowForTesting = true;
      ReceiptService.captureBytesOverride = (_) async =>
          Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);
      ReceiptService.webDownloadOverride = (bytes, fileName) async {
        downloadedFile = fileName;
        downloadedBytes = bytes.length;
        return true;
      };
      ReceiptService.whatsappChatLauncherOverride = (uri) async {
        launchedUri = uri;
        return true;
      };
      ReceiptService.shareFilesOverride = (_, {String? subject}) async {
        genericShareCalled = true;
      };

      const data = ReceiptData(
        receiptId: 55,
        receiptRef: '#55',
        flatNumber: 'B-204',
        tenantName: 'Ahmed Al-Mansoor',
        periodLabel: 'Dec 2026',
        paymentDate: '2026-12-10',
        paymentMethod: 'Bank Transfer',
        originalRent: 20000,
        discount: 0,
        netPayable: 20000,
        amountPaid: 20000,
        balance: 0,
        status: 'Paid',
        recipientPhone: '+973 3912 3456',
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

      final ok = await ReceiptService.sendReceiptViaWhatsApp(rootCtx, data: data);
      await tester.pump();

      expect(ok, isTrue);
      expect(downloadedFile, 'rent_receipt_55_Dec_2026.png');
      expect(downloadedBytes, 8);
      expect(launchedUri.toString(), 'https://wa.me/97339123456');
      expect(launchedUri.toString(), isNot(contains('20000')));
      expect(genericShareCalled, isFalse);
      expect(find.textContaining('Attach it in Ahmed Al-Mansoor'), findsOneWidget);
    });

    testWidgets('sendReceiptViaWhatsApp handles popup blocker with direct Open WhatsApp Chat dialog and never opens generic picker on missing phone',
        (tester) async {
      var genericShareCalled = false;
      Uri? retriedUri;
      var blockFirstLaunch = true;

      ReceiptService.forceWebWorkflowForTesting = true;
      ReceiptService.captureBytesOverride = (_) async =>
          Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);
      ReceiptService.webDownloadOverride = (_, _) async => true;
      ReceiptService.whatsappChatLauncherOverride = (uri) async {
        if (blockFirstLaunch) {
          blockFirstLaunch = false;
          return false; // simulate popup blocker
        }
        retriedUri = uri;
        return true;
      };
      ReceiptService.shareFilesOverride = (_, {String? subject}) async {
        genericShareCalled = true;
      };

      const validData = ReceiptData(
        receiptId: 56,
        receiptRef: '#56',
        flatNumber: 'B-204',
        tenantName: 'Sara Al-Harbi',
        periodLabel: 'Dec 2026',
        paymentDate: '2026-12-10',
        paymentMethod: 'UPI',
        originalRent: 15000,
        discount: 0,
        netPayable: 15000,
        amountPaid: 15000,
        balance: 0,
        status: 'Paid',
        recipientPhone: '+966 50 123 4567',
      );

      const missingPhoneData = ReceiptData(
        receiptId: 57,
        receiptRef: '#57',
        flatNumber: 'B-205',
        tenantName: 'No Phone Tenant',
        periodLabel: 'Dec 2026',
        paymentDate: '2026-12-10',
        paymentMethod: 'Cash',
        originalRent: 10000,
        discount: 0,
        netPayable: 10000,
        amountPaid: 10000,
        balance: 0,
        status: 'Paid',
        recipientPhone: '',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme,
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Column(
                children: [
                  ElevatedButton(
                    onPressed: () => ReceiptService.sendReceiptViaWhatsApp(ctx, data: validData),
                    child: const Text('Send Popup Test'),
                  ),
                  ElevatedButton(
                    onPressed: () => ReceiptService.sendReceiptViaWhatsApp(ctx, data: missingPhoneData),
                    child: const Text('Send Missing Test'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      // 1. Popup blocked -> shows Open Tenant WhatsApp Chat dialog -> tapping retries wa.me directly
      await tester.tap(find.text('Send Popup Test'));
      await tester.pumpAndSettle();
      expect(find.text('Open Tenant WhatsApp Chat'), findsOneWidget);
      expect(find.text('Open WhatsApp Chat'), findsOneWidget);
      await tester.tap(find.text('Open WhatsApp Chat'));
      await tester.pumpAndSettle();
      expect(retriedUri.toString(), 'https://wa.me/966501234567');
      expect(genericShareCalled, isFalse);

      // 2. Missing phone -> shows WhatsApp Number Required dialog, never opens generic picker
      await tester.tap(find.text('Send Missing Test'));
      await tester.pumpAndSettle();
      expect(find.text('WhatsApp Number Required'), findsOneWidget);
      expect(genericShareCalled, isFalse);
    });
  });
}
