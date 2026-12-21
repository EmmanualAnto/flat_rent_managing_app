import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/models/flat_model.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/add_edit_building_screen.dart';
import 'package:flat_rent_manager/screens/add_edit_flat_screen.dart';
import 'package:flat_rent_manager/screens/building_details_screen.dart';
import 'package:flat_rent_manager/screens/tenant_details_screen.dart';
import 'package:flat_rent_manager/screens/tenants_screen.dart';
import 'package:flat_rent_manager/services/api_service.dart';
import 'package:flat_rent_manager/services/data_store.dart';

Widget _wrapWithProviders(AppProvider app, AuthProvider auth, Widget child) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ChangeNotifierProvider<AppProvider>.value(value: app),
    ],
    child: MaterialApp(key:ValueKey(child.runtimeType),home: child),
  );
}

Future<void> _pumpBounded(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
}

class _StubFailingApiService extends ApiService {
  final List<Building> seedBuildings;
  final List<Flat> seedFlats;
  final List<Tenant> seedTenants;
  final List<Lease> seedLeases;
  final List<RentPayment> seedPayments;

  _StubFailingApiService({
    required this.seedBuildings,
    required this.seedFlats,
    required this.seedTenants,
    this.seedLeases = const [],
    this.seedPayments = const [],
  });

  @override
  Future<List<Building>> getBuildings() async => seedBuildings;

  @override
  Future<List<Flat>> getFlats({int? buildingId}) async => seedFlats;

  @override
  Future<List<Tenant>> getTenants() async => seedTenants;

  @override
  Future<List<Lease>> getLeases() async => seedLeases;

  @override
  Future<List<RentPayment>> getPayments({
    int? month,
    int? year,
    int? buildingId,
    String? status,
    int? leaseId,
  }) async => seedPayments;

  @override
  Future<Building> updateBuilding(Building b) async {
    throw const PostgrestException(message: 'Permission denied', code: '42501');
  }

  @override
  Future<Flat> updateFlat(Flat f) async {
    throw const PostgrestException(message: 'Permission denied', code: '42501');
  }

  @override
  Future<Tenant> updateTenant(Tenant t) async {
    throw const PostgrestException(message: 'Permission denied', code: '42501');
  }

  @override
  Future<void> deleteBuilding(int id) async {
    throw const PostgrestException(message: 'Permission denied', code: '42501');
  }

  @override
  Future<void> deleteFlat(int id) async {
    throw const PostgrestException(message: 'Permission denied', code: '42501');
  }

  @override
  Future<void> deleteTenant(int id) async {
    throw const PostgrestException(message: 'Permission denied', code: '42501');
  }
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

  testWidgets(
    'Building and Flat edits sync across dependent models and persist after reload',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final building = app.buildings.first;
      final originalCreatedAt = building.createdAt;
      final buildingFlats = app.getFlatsByBuilding(building.id!);
      final occupiedFlat = buildingFlats.firstWhere(
        (f) => f.status == 'occupied',
      );

      await tester.pumpWidget(
        _wrapWithProviders(
          app,
          auth,
          AddEditBuildingScreen(building: building),
        ),
      );
      await _pumpBounded(tester);

      await tester.enterText(
        find.widgetWithText(TextFormField, building.buildingName),
        'Sapphire Heights',
      );
      final saveBldBtn = find.text('Save Changes');
      await tester.ensureVisible(saveBldBtn);
      await tester.tap(saveBldBtn);
      await _pumpBounded(tester);

      final updatedBuilding = app.getBuilding(building.id!)!;
      expect(updatedBuilding.buildingName, 'Sapphire Heights');
      expect(updatedBuilding.createdAt, originalCreatedAt);
      expect(
        app
            .getFlatsByBuilding(building.id!)
            .every((f) => f.buildingName == 'Sapphire Heights'),
        isTrue,
      );
      expect(
        app.leases
            .where((l) => l.buildingId == building.id)
            .every((l) => l.buildingName == 'Sapphire Heights'),
        isTrue,
      );

      final agreed = app.getActiveLeaseByFlat(occupiedFlat.id!)!.monthlyRent;
      await tester.pumpWidget(
        _wrapWithProviders(app, auth, AddEditFlatScreen(flat: occupiedFlat)),
      );
      await _pumpBounded(tester);

      expect(find.textContaining('Building: Sapphire Heights'), findsOneWidget);
      expect(find.text('Monthly Rent (₹) *'), findsNothing);
      await tester.enterText(find.widgetWithText(TextFormField,'Flat Number *'),'R-101');
      final saveFlatBtn = find.text('Save Changes');
      await tester.ensureVisible(saveFlatBtn);
      await tester.tap(saveFlatBtn);
      await _pumpBounded(tester);

      expect(app.getFlat(occupiedFlat.id!)!.flatNumber,'R-101');
      expect(app.getFlat(occupiedFlat.id!)!.monthlyRent, occupiedFlat.monthlyRent);
      expect(app.getActiveLeaseByFlat(occupiedFlat.id!)!.monthlyRent, agreed);

      // Reload into a fresh AppProvider and verify persistence.
      await app.flushPersistence();
      final reloaded = AppProvider();
      await reloaded.bindSession('${auth.user!['id']}');
      addTearDown(reloaded.dispose);
      expect(
        reloaded.getBuilding(building.id!)!.buildingName,
        'Sapphire Heights',
      );
      expect(reloaded.getFlat(occupiedFlat.id!)!.flatNumber,'R-101');
      expect(reloaded.getFlat(occupiedFlat.id!)!.monthlyRent, occupiedFlat.monthlyRent);
      expect(
        reloaded.getActiveLeaseByFlat(occupiedFlat.id!)!.monthlyRent,
        agreed,
      );
    },
  );

  testWidgets(
    'EditTenantScreen edits all tenant and active lease fields without altering historical leases',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final activeTenant = app.tenants.firstWhere(
        (t) => app.getLeasesByTenant(t.id!).any((l) => l.moveOutDate == null),
      );
      final vacantFlat = app.flats.firstWhere((f) => f.status == 'vacant');

      // Give this tenant a historical moved-out lease and payment that must remain untouched.
      final historicalLease = await tester.runAsync(
        () => app.createLease(
          Lease(
            tenantId: activeTenant.id!,
            flatId: vacantFlat.id!,
            leaseStart: '2024-01-01',
            leaseEnd: '2024-12-31',
            monthlyRent: 9500,
            advanceMonths: 1,
            securityDeposit: 15000,
          ),
        ),
      );
      await tester.runAsync(
        () => app.addPayment(
          RentPayment(
            leaseId: historicalLease!.id!,
            month: 12,
            year: 2024,
            amount: 9500,
            amountPaid: 9500,
            balance: 0,
            paymentDate: '2024-12-05',
            paymentMethod: 'Cash',
            status: 'paid',
            settled: true,
          ),
        ),
      );
      await tester.runAsync(()=>app.moveOut(historicalLease!.id!, '2024-12-20'));

      await tester.pumpWidget(
        _wrapWithProviders(
          app,
          auth,
          TenantDetailsScreen(tenantId: activeTenant.id!),
        ),
      );
      await _pumpBounded(tester);

      await tester.tap(find.byTooltip('Edit Tenant'));
      await _pumpBounded(tester);

      expect(find.text('Edit Tenant'), findsOneWidget);
      expect(find.text('Active Lease Details'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextFormField, activeTenant.name),
        'Rohan Updated',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Alternate Mobile (optional)'),
        '9876500099',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'KSEB Consumer No (optional)'),
        'KSEB-998811',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Permanent Address (optional)'),
        '42 MG Road, Kochi',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'ID Proof Details (optional)'),
        'Aadhaar 4321-8765-0001',
      );

      final leaseRentField = find.widgetWithText(
        TextFormField,
        'Monthly Rent (₹) *',
      );
      expect(leaseRentField,findsNothing);
      final agreement=app.getLeasesByTenant(activeTenant.id!).firstWhere((l)=>l.moveOutDate==null);
      final legacy=app.getFlat(agreement.flatId)!.monthlyRent;

      final depositField = find.widgetWithText(
        TextFormField,
        'Security Deposit (₹)',
      );
      await tester.ensureVisible(depositField);
      await tester.enterText(depositField, '60000');

      FocusManager.instance.primaryFocus?.unfocus();
      await _pumpBounded(tester);
      final saveBtn = find.text('Save Changes');
      await tester.ensureVisible(saveBtn);
      await _pumpBounded(tester);
      await tester.tap(saveBtn);
      await _pumpBounded(tester);

      final savedTenant = app.getTenant(activeTenant.id!)!;
      expect(savedTenant.name, 'Rohan Updated');
      expect(savedTenant.phone2, '+919876500099');
      expect(savedTenant.ksebNo, 'KSEB-998811');
      expect(savedTenant.address, '42 MG Road, Kochi');
      expect(savedTenant.idProof, 'Aadhaar 4321-8765-0001');

      final activeAfter = app
          .getLeasesByTenant(activeTenant.id!)
          .firstWhere((l) => l.moveOutDate == null);
      expect(activeAfter.monthlyRent, agreement.monthlyRent);
      expect(activeAfter.securityDeposit, 60000);
      expect(app.getFlat(activeAfter.flatId)!.monthlyRent, legacy);

      // Historical moved-out lease and its payment values remain unchanged.
      final oldLeaseAfter = app.getLease(historicalLease!.id!)!;
      expect(oldLeaseAfter.monthlyRent, 9500);
      expect(oldLeaseAfter.securityDeposit, 15000);
      expect(oldLeaseAfter.moveOutDate, '2024-12-20');
      final oldPaymentAfter = app.getPaymentsByLease(historicalLease.id!).first;
      expect(oldPaymentAfter.amountPaid, 9500);
      expect(oldPaymentAfter.tenantName, 'Rohan Updated');
    },
  );

  testWidgets(
    'Document removal requires confirmation and persists when confirmed',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final tenant = await tester.runAsync(
        () => app.addTenant(
          Tenant(
            name: 'Doc Test Tenant',
            phone: '9000011223',
            documents: const [
              {
                'name': 'Lease Copy',
                'fileName': 'lease.pdf',
                'type': 'pdf',
                'mime': 'application/pdf',
                'data': '',
              },
            ],
          ),
        ),
      );

      await tester.pumpWidget(
        _wrapWithProviders(
          app,
          auth,
          TenantDetailsScreen(tenantId: tenant!.id!),
        ),
      );
      await _pumpBounded(tester);

      final removeBtn = find.byTooltip('Remove');
      await tester.ensureVisible(removeBtn);
      await tester.tap(removeBtn);
      await _pumpBounded(tester);

      expect(find.text('Remove Document'), findsOneWidget);
      expect(find.text('Remove "Lease Copy"?'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await _pumpBounded(tester);
      expect(app.getTenant(tenant.id!)!.documents.length, 1);

      await tester.tap(find.byTooltip('Remove'));
      await _pumpBounded(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Remove'));
      await _pumpBounded(tester);

      expect(app.getTenant(tenant.id!)!.documents, isEmpty);
    },
  );

  testWidgets(
    'Deletion guards block occupied/historical records and allow safe deletions',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. Building with flats is blocked.
      final bldWithFlats = app.buildings.first;
      expect(app.checkBuildingDeletion(bldWithFlats.id!).allowed, isFalse);
      await expectLater(
        () => app.deleteBuilding(bldWithFlats.id!),
        throwsA(isA<CrudFailure>()),
      );

      // 2. Tenant with active lease shows explanation dialog & offers View / Move Out.
      final activeTenant = app.tenants.firstWhere(
        (t) => app.getLeasesByTenant(t.id!).any((l) => l.moveOutDate == null),
      );
      await tester.pumpWidget(
        _wrapWithProviders(app, auth, const TenantsScreen()),
      );
      await _pumpBounded(tester);

      expect(find.textContaining(activeTenant.name),findsWidgets);
      // Open popup menu on activeTenant card.
      final actionsMenu = find.byTooltip('Tenant actions').first;
      await tester.tap(actionsMenu);
      await _pumpBounded(tester);
      await tester.tap(find.text('Delete'));
      await _pumpBounded(tester);

      expect(find.text('Cannot Delete Tenant'), findsOneWidget);
      expect(find.textContaining('Move Out'), findsWidgets);
      await tester.tap(find.text('OK'));
      await _pumpBounded(tester);

      // 3. Create an empty building, vacant flat with 0 leases, and unleased tenant -> delete all safely.
      final emptyBld = await tester.runAsync(
        () => app.addBuilding(Building(buildingName: 'Temp Annex')),
      );
      final emptyFlat = await tester.runAsync(
        () => app.addFlat(
          Flat(
            buildingId: emptyBld!.id!,
            flatNumber: 'T-01',
            monthlyRent: 5000,
          ),
        ),
      );
      final unleasedTenant = await tester.runAsync(
        () =>
            app.addTenant(Tenant(name: 'Prospect Tenant', phone: '9111122233')),
      );

      expect(app.checkFlatDeletion(emptyFlat!.id!).allowed, isTrue);
      await app.deleteFlat(emptyFlat.id!);
      expect(app.getFlat(emptyFlat.id!), isNull);

      expect(app.checkBuildingDeletion(emptyBld!.id!).allowed, isTrue);
      await tester.pumpWidget(
        _wrapWithProviders(
          app,
          auth,
          BuildingDetailsScreen(building: emptyBld),
        ),
      );
      await _pumpBounded(tester);

      await tester.tap(find.byTooltip('Building options'));
      await _pumpBounded(tester);
      await tester.tap(find.text('Delete Building'));
      await _pumpBounded(tester);
      expect(find.text('Delete Building'), findsOneWidget);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Delete'));
      await _pumpBounded(tester);
      expect(app.getBuilding(emptyBld.id!), isNull);

      expect(app.checkTenantDeletion(unleasedTenant!.id!).allowed, isTrue);
      await app.deleteTenant(unleasedTenant.id!);
      expect(app.getTenant(unleasedTenant.id!), isNull);
    },
  );

  test(
    'Live-mode update and delete failures preserve local records without silent data loss',
    () async {
      AppConfig.setOverrideForTesting(
        EnvironmentConfig.resolve(
          appEnv: 'dev',
          supabaseUrl: 'https://example.supabase.co',
          supabasePublishableKey: 'sb_publishable_test_key',
        ),
      );
      final seedBld = Building(
        id: 10,
        buildingName: 'Live Tower',
        address: 'MG Road',
      );
      final seedFlat = Flat(
        id: 20,
        buildingId: 10,
        flatNumber: 'L-101',
        monthlyRent: 15000,
        status: 'vacant',
        buildingName: 'Live Tower',
      );
      final seedTenant = Tenant(
        id: 30,
        name: 'Live Tenant',
        phone: '9998887776',
      );

      final failingApi = _StubFailingApiService(
        seedBuildings: [seedBld],
        seedFlats: [seedFlat],
        seedLeases: const [],seedPayments:const [],
        seedTenants: [seedTenant],
      );

      final liveApp = AppProvider(api: failingApi);
      addTearDown(liveApp.dispose);
      await liveApp.bindSession('live_test');

      // Empty building & vacant flat pass local dependency guards, so the server error is exercised.
      await expectLater(
        () => liveApp.updateBuilding(Building(id: 10, buildingName: 'Changed')),
        throwsA(isA<CrudFailure>()),
      );
      expect(liveApp.getBuilding(10)!.buildingName, 'Live Tower');

      await expectLater(
        () => liveApp.updateFlat(
          Flat(id: 20, buildingId: 10, flatNumber: 'L-999', monthlyRent: 99999),
        ),
        throwsA(isA<CrudFailure>()),
      );
      expect(liveApp.getFlat(20)!.flatNumber, 'L-101');
      expect(liveApp.getFlat(20)!.monthlyRent, 15000);

      await expectLater(
        () => liveApp.updateTenant(
          Tenant(id: 30, name: 'Hacked Name', phone: '000'),
        ),
        throwsA(isA<CrudFailure>()),
      );
      expect(liveApp.getTenant(30)!.name, 'Live Tenant');

      await expectLater(
        () => liveApp.deleteFlat(20),
        throwsA(isA<CrudFailure>()),
      );
      expect(liveApp.getFlat(20), isNotNull);

      await expectLater(
        () => liveApp.deleteTenant(30),
        throwsA(isA<CrudFailure>()),
      );
      expect(liveApp.getTenant(30), isNotNull);
    },
  );
}
