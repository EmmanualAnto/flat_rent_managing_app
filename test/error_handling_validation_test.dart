import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/add_edit_flat_screen.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/theme.dart';
import 'package:flat_rent_manager/utils/error_mapper.dart';
import 'package:flat_rent_manager/widgets/account_menu_button.dart';
import 'package:flat_rent_manager/widgets/edit_tenant_dialog.dart';

void main() {
  group('ErrorMapper centralized customer-friendly mapping', () {
    test('maps PostgreSQL codes cleanly without leaking SQL, constraints, or PGRST internals', () {
      final cases = <(PostgrestException, String)>[
        (
          const PostgrestException(message: 'Not authenticated', code: '28000'),
          'session has expired',
        ),
        (
          const PostgrestException(message: 'permission denied for table tenants', code: '42501'),
          'do not have permission',
        ),
        (
          const PostgrestException(message: 'Tenant was modified in another session', code: '40001'),
          'modified in another session',
        ),
        (
          const PostgrestException(message: 'Document not found', code: 'P0002'),
          'already removed or updated',
        ),
        (
          const PostgrestException(
            message: 'update or delete on table "buildings" violates foreign key constraint "flats_buildingId_fkey"',
            code: '23503',
          ),
          'linked records exist',
        ),
        (
          const PostgrestException(
            message: 'duplicate key value violates unique constraint "idx_flats_unique"',
            code: '23505',
          ),
          'matching record already exists',
        ),
        (
          const PostgrestException(
            message: 'Could not find the function public.foo in the schema cache',
            code: 'PGRST202',
          ),
          'temporarily unavailable',
        ),
        (
          const PostgrestException(
            message: 'null value in column "monthlyRent" violates not-null constraint',
            code: '23514',
          ),
          'check the entered values',
        ),
      ];

      for (final (err, expectedFragment) in cases) {
        final msg = ErrorMapper.friendly(err, action: 'save record');
        expect(msg.toLowerCase(), contains(expectedFragment));
        expect(msg, isNot(contains('constraint')));
        expect(msg, isNot(contains('PGRST')));
        expect(msg, isNot(contains('schema cache')));
        expect(msg, isNot(contains('monthlyRent')));
      }
    });

    test('distinguishes uncertain financial failures from definitive rejections', () {
      final timeoutFinancial = ErrorMapper.friendly(
        TimeoutException('RPC timed out'),
        action: 'record payment',
        uncertainFinancial: true,
      );
      expect(timeoutFinancial.toLowerCase(), contains('may already have been saved'));
      expect(timeoutFinancial.toLowerCase(), contains('refresh to verify'));

      final networkFinancial = ErrorMapper.friendly(
        Exception('SocketException: Connection reset by peer'),
        action: 'record payment',
        uncertainFinancial: true,
      );
      expect(networkFinancial.toLowerCase(), contains('may already have been recorded'));
      expect(networkFinancial, isNot(contains('SocketException')));

      final gatewayFinancial = ErrorMapper.friendly(
        const PostgrestException(message: 'Bad Gateway', code: '502'),
        action: 'record payment',
        uncertainFinancial: true,
      );
      expect(gatewayFinancial.toLowerCase(), contains('may already have been recorded'));

      // Definitive rejection preserves clear rule message without ambiguity.
      final definitive = ErrorMapper.friendly(
        const PostgrestException(message: 'Flat is already occupied', code: 'P0001'),
        action: 'move in tenant',
      );
      expect(definitive, 'Flat is already occupied');
    });

    test('never leaks Dart runtimeType or raw Exception: prefixes', () {
      final msg = ErrorMapper.friendly(
        Exception('Internal failure: stacktrace xyz'),
        action: 'complete move-in',
      );
      expect(msg, isNot(contains('Exception:')));
      expect(msg, isNot(contains('stacktrace')));
      expect(msg, 'Could not complete move-in. Please check your connection and try again.');
    });
  });

  group('Inline form validation & duplicate prevention', () {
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

    testWidgets('ChangePasswordDialog shows inline errors for empty/mismatched fields',
        (tester) async {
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
                body: ElevatedButton(
                  onPressed: () => showChangePasswordDialog(ctx),
                  child: const Text('Change'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Change'));
      await tester.pumpAndSettle();

      // Submit empty -> inline errors below fields
      await tester.tap(find.text('Save'));
      await tester.pump();
      expect(find.text('Enter your current password'), findsOneWidget);
      expect(find.text('Password is required.'), findsOneWidget);
      expect(find.text('Confirm your new password'), findsOneWidget);

      // Mismatched confirmation -> inline mismatch error
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Current password'),
        'admin123',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'New password'),
        'newpass1',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Confirm new password'),
        'different',
      );
      await tester.tap(find.text('Save'));
      await tester.pump();
      expect(find.text('Passwords do not match'), findsOneWidget);
    });

    testWidgets('AddEditFlatScreen blocks duplicate flat number in same building',
        (tester) async {
      final existingFlat = app.flats.first;
      final initialCount = app.flats.length;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ChangeNotifierProvider<AppProvider>.value(value: app),
          ],
          child: MaterialApp(
            theme: AppTheme.theme,
            home: AddEditFlatScreen(buildingId: existingFlat.buildingId),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Flat Number *'),
        existingFlat.flatNumber,
      );
      final addBtn = find.widgetWithText(ElevatedButton, 'Add Flat');
      await tester.ensureVisible(addBtn);
      await tester.tap(addBtn);
      await tester.pumpAndSettle();

      expect(
        find.textContaining('already exists in this building'),
        findsOneWidget,
      );
      expect(app.flats.length, initialCount);
    });

    testWidgets('EditTenantScreen validates advance months upper bound and security deposit inline',
        (tester) async {
      final activeLease = app.leases.firstWhere((l) => l.moveOutDate == null);
      final tenant = app.getTenant(activeLease.tenantId)!;

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ChangeNotifierProvider<AppProvider>.value(value: app),
          ],
          child: MaterialApp(
            theme: AppTheme.theme,
            home: EditTenantScreen(tenantId: tenant.id!, initialTenant: tenant),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final advField = find.widgetWithText(TextFormField, 'Advance (months)');
      await tester.ensureVisible(advField);
      await tester.enterText(advField, '5000');

      final depField = find.widgetWithText(TextFormField, 'Security Deposit (₹)');
      await tester.ensureVisible(depField);
      await tester.enterText(depField, '-500');

      final saveBtn = find.text('Save Changes');
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      await tester.ensureVisible(advField);
      expect(find.text('Enter 0–1200 months'), findsOneWidget);
      expect(find.text('Enter a valid amount'), findsOneWidget);
    });
  });
}
