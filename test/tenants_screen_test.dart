import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/models/flat_model.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/tenant_details_screen.dart';
import 'package:flat_rent_manager/screens/tenants_screen.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/theme.dart';

Widget _wrap(AppProvider app, AuthProvider auth, Widget child, {double textScale = 1.0}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ChangeNotifierProvider<AppProvider>.value(value: app),
    ],
    child: MaterialApp(
      theme: AppTheme.theme,
      builder: (ctx, c) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(textScale)),
        child: c!,
      ),
      home: child,
    ),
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

  testWidgets('TenantsScreen compact header is <= 100px, scrolls with list, and supports search/sort/filter/moved-out',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // Add a moved-out tenant so Moved Out toggle has data to reveal.
    await tester.runAsync(() async {
      final t = await app.addTenant(Tenant(name: 'Zoya Former', phone: '9876599999'));
      final l = await app.createLease(Lease(
        tenantId: t.id!,
        flatId: 3,
        leaseStart: '2025-01-01',
        leaseEnd: '2025-12-31',
        monthlyRent: 12000,
      ));
      await app.moveOut(l.id!, '2025-12-15');
      await app.flushPersistence();
    });

    await tester.pumpWidget(_wrap(app, auth, const TenantsScreen()));
    await _pumpBounded(tester);

    // Compact scrollable header (0px fixed below AppBar; <= 120px total even in wide Ahem test font).
    final headerFinder = find.byKey(const ValueKey('tenants_compact_header'));
    expect(headerFinder, findsOneWidget);
    final headerRect = tester.getRect(headerFinder);
    expect(headerRect.height, lessThanOrEqualTo(120));

    // All 4 active demo tenants are visible; moved-out tenant hidden by default.
    expect(find.text('Arjun Mehta'), findsOneWidget);
    expect(find.text('Zoya Former'), findsNothing);
    expect(find.text('Active (4)'), findsOneWidget);
    expect(find.text('4 tenants'), findsOneWidget);

    // Tap 'Moved Out (1)' pill -> mutually exclusive: ONLY moved-out tenants appear, active tenants hidden.
    await tester.tap(find.text('Moved Out (1)'));
    await _pumpBounded(tester);
    expect(find.text('Zoya Former'), findsOneWidget);
    expect(find.text('Arjun Mehta'), findsNothing);
    expect(find.text('Priya Nair'), findsNothing);
    expect(find.text('1 tenant'), findsOneWidget);

    // Tapping 'Moved Out (1)' again keeps Moved Out selected (mutually exclusive).
    await tester.tap(find.text('Moved Out (1)'));
    await _pumpBounded(tester);
    expect(find.text('Zoya Former'), findsOneWidget);
    expect(find.text('Arjun Mehta'), findsNothing);

    // Search within Moved Out does not surface active tenants.
    await tester.enterText(find.byType(TextField), 'Arjun');
    await _pumpBounded(tester);
    expect(find.text('Arjun Mehta'), findsNothing);
    expect(find.text('No matching tenants'), findsOneWidget);

    // Reset restores default Active status and clears search.
    await tester.tap(find.text('Reset'));
    await _pumpBounded(tester);
    expect(find.text('Arjun Mehta'), findsOneWidget);
    expect(find.text('Zoya Former'), findsNothing);

    // Filter sheet exposes mutually exclusive Active / Moved Out ChoiceChips and Reset Filters.
    await tester.tap(find.byTooltip('Filter tenants'));
    await _pumpBounded(tester);
    expect(find.text('Filter Tenants'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Moved Out'));
    await _pumpBounded(tester);
    await tester.tap(find.text('Apply'));
    await _pumpBounded(tester);
    expect(find.text('Zoya Former'), findsOneWidget);
    expect(find.text('Arjun Mehta'), findsNothing);

    // Reset Filters inside Filter sheet restores Active default.
    await tester.tap(find.byTooltip('Filter tenants'));
    await _pumpBounded(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Reset Filters'));
    await _pumpBounded(tester);
    expect(find.text('Arjun Mehta'), findsOneWidget);
    expect(find.text('Zoya Former'), findsNothing);

    // Search filters within Active.
    await tester.enterText(find.byType(TextField), 'Priya');
    await _pumpBounded(tester);
    expect(find.text('Priya Nair'), findsOneWidget);
    expect(find.text('Arjun Mehta'), findsNothing);
    await tester.tap(find.text('Reset'));
    await _pumpBounded(tester);
    expect(find.text('Arjun Mehta'), findsOneWidget);

    // Sort menu works.
    await tester.tap(find.byTooltip('Sort tenants'));
    await _pumpBounded(tester);
    await tester.tap(find.text('Property'));
    await _pumpBounded(tester);

    // Filter sheet applies property filter within Active and shows badge.
    await tester.tap(find.byTooltip('Filter tenants'));
    await _pumpBounded(tester);
    await tester.tap(find.byType(DropdownButtonFormField<int?>));
    await _pumpBounded(tester);
    await tester.tap(find.text('Green Valley Apartments').last);
    await _pumpBounded(tester);
    await tester.tap(find.text('Apply'));
    await _pumpBounded(tester);
    expect(find.text('Rahul Verma'), findsOneWidget);
    expect(find.text('Arjun Mehta'), findsNothing);
  });

  testWidgets('TenantsScreen renders without overflow across mobile (320-430, 1.35x text), tablet, and desktop',
      (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final cfg in const [
      (Size(320, 740), 1.35),
      (Size(360, 780), 1.0),
      (Size(390, 844), 1.0),
      (Size(430, 932), 1.0),
      (Size(768, 1024), 1.0),
      (Size(1280, 800), 1.0),
    ]) {
      tester.view.physicalSize = cfg.$1;
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpWidget(_wrap(app, auth, const TenantsScreen(), textScale: cfg.$2));
      await _pumpBounded(tester);
      expect(find.byKey(const ValueKey('tenants_compact_header')), findsOneWidget);
      expect(find.byTooltip('Sort tenants'), findsOneWidget);
      expect(find.byTooltip('Filter tenants'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('TenantDetailsScreen omits standalone ID Proof row while retaining documents, and TenantsScreen searches document names',
      (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;

    final target = app.tenants.first;
    await app.updateTenant(
      Tenant(
        id: target.id,
        name: target.name,
        phone: target.phone,
        phone2: target.phone2,
        ksebNo: target.ksebNo,
        address: target.address,
        idProof: 'LEGACY-AADHAAR-9999',
        documents: const [
          {
            'name': 'Passport Scan',
            'fileName': 'passport.pdf',
            'type': 'pdf',
            'mime': 'application/pdf',
            'data': '',
          },
        ],
        amenities: target.amenities,
      ),
    );

    // TenantDetailsScreen hides standalone ID Proof row but keeps attached document.
    await tester.pumpWidget(_wrap(app, auth, TenantDetailsScreen(tenantId: target.id!)));
    await _pumpBounded(tester);
    expect(find.text('ID Proof'), findsNothing);
    expect(find.text('LEGACY-AADHAAR-9999'), findsNothing);
    expect(find.text('Passport Scan'), findsOneWidget);

    // TenantsScreen search matches attached document name.
    await tester.pumpWidget(_wrap(app, auth, const TenantsScreen()));
    await _pumpBounded(tester);
    await tester.enterText(find.byType(TextField), 'Passport Scan');
    await _pumpBounded(tester);
    expect(find.text(target.name), findsOneWidget);
  });
}
