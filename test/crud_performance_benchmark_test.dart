import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/models/flat_model.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/services/api_service.dart';
import 'package:flat_rent_manager/services/data_store.dart';

/// Instrumented in-memory fake live API with configurable simulated network
/// latency so we can benchmark AppProvider + DataStore overhead and exact API
/// call counts deterministically.
class _BenchmarkApi extends ApiService {
  final Duration netLatency;
  int apiCalls = 0;
  int _nextId = 1000;

  final List<Building> buildings;
  final List<Flat> flats;
  final List<Tenant> tenants;
  final List<Lease> leases;
  final List<RentPayment> payments;

  _BenchmarkApi({
    required this.buildings,
    required this.flats,
    required this.tenants,
    required this.leases,
    required this.payments,
    this.netLatency = const Duration(milliseconds: 5),
  });

  Future<void> _delay() async {
    apiCalls++;
    if (netLatency > Duration.zero) {
      await Future<void>.delayed(netLatency);
    }
  }

  @override
  Future<List<Building>> getBuildings() async {
    await _delay();
    return List<Building>.from(buildings);
  }

  @override
  Future<List<Flat>> getFlats({int? buildingId}) async {
    await _delay();
    return List<Flat>.from(flats);
  }

  @override
  Future<List<Tenant>> getTenants() async {
    await _delay();
    return List<Tenant>.from(tenants);
  }

  @override
  Future<List<Lease>> getLeases() async {
    await _delay();
    return List<Lease>.from(leases);
  }

  @override
  Future<List<RentPayment>> getPayments({
    int? month,
    int? year,
    int? buildingId,
    String? status,
    int? leaseId,
  }) async {
    await _delay();
    return List<RentPayment>.from(payments);
  }

  @override
  Future<Building> createBuilding(Building b) async {
    await _delay();
    final created = Building(
      id: ++_nextId,
      buildingName: b.buildingName,
      address: b.address,
      area: b.area,
    );
    buildings.add(created);
    return created;
  }

  @override
  Future<Building> updateBuilding(Building b) async {
    await _delay();
    return b;
  }

  @override
  Future<void> deleteBuilding(int id) async {
    await _delay();
    buildings.removeWhere((b) => b.id == id);
  }

  @override
  Future<Flat> createFlat(Flat f) async {
    await _delay();
    final created = Flat(
      id: ++_nextId,
      buildingId: f.buildingId,
      flatNumber: f.flatNumber,
      floor: f.floor,
      monthlyRent: f.monthlyRent,
      status: f.status,
      buildingName: f.buildingName,
    );
    flats.add(created);
    return created;
  }

  @override
  Future<Flat> updateFlat(Flat f) async {
    await _delay();
    return f;
  }

  @override
  Future<void> deleteFlat(int id) async {
    await _delay();
    flats.removeWhere((f) => f.id == id);
  }

  @override
  Future<Tenant> createTenant(Tenant t) async {
    await _delay();
    final created = Tenant(
      id: ++_nextId,
      name: t.name,
      phone: t.phone,
      phone2: t.phone2,
      ksebNo: t.ksebNo,
      address: t.address,
      idProof: t.idProof,
      documents: t.documents,
      amenities: t.amenities,
    );
    tenants.add(created);
    return created;
  }

  @override
  Future<Tenant> updateTenant(Tenant t) async {
    await _delay();
    return t;
  }

  @override
  Future<void> deleteTenant(int id) async {
    await _delay();
    tenants.removeWhere((t) => t.id == id);
  }

  @override
  Future<Lease> createLease(Lease l) async {
    await _delay();
    final created = l.copyWith(id: ++_nextId);
    leases.add(created);
    return created;
  }

  @override
  Future<Lease> updateLease(Lease l) async {
    await _delay();
    return l;
  }

  @override
  Future<Lease> moveOut(int leaseId, String moveOutDate) async {
    await _delay();
    final idx = leases.indexWhere((l) => l.id == leaseId);
    final updated = leases[idx].copyWith(moveOutDate: moveOutDate);
    leases[idx] = updated;
    return updated;
  }

  @override
  Future<({Tenant tenant, Lease lease, Flat flat})> moveInTenant({
    required String requestKey,
    required Tenant tenant,
    required Lease lease,
  }) async {
    await _delay();
    final createdTenant = Tenant(
      id: ++_nextId,
      name: tenant.name,
      phone: tenant.phone,
      phone2: tenant.phone2,
      ksebNo: tenant.ksebNo,
      address: tenant.address,
      idProof: tenant.idProof,
      documents: tenant.documents,
      amenities: tenant.amenities,
      updatedAt: '2026-12-22T10:00:00.000Z',
    );
    tenants.add(createdTenant);
    final createdLease = lease.copyWith(
      id: ++_nextId,
      tenantId: createdTenant.id!,
      updatedAt: '2026-12-22T10:00:00.000Z',
    );
    leases.add(createdLease);
    final fi = flats.indexWhere((f) => f.id == lease.flatId);
    final oldFlat = flats[fi];
    final updatedFlat = Flat(
      id: oldFlat.id,
      buildingId: oldFlat.buildingId,
      flatNumber: oldFlat.flatNumber,
      floor: oldFlat.floor,
      monthlyRent: oldFlat.monthlyRent,
      status: 'occupied',
      buildingName: oldFlat.buildingName,
    );
    flats[fi] = updatedFlat;
    return (tenant: createdTenant, lease: createdLease, flat: updatedFlat);
  }

  @override
  Future<({Tenant tenant, Lease? lease})> updateTenantAndLease({
    required Tenant tenant,
    Lease? lease,
    String? expectedTenantUpdatedAt,
    String? expectedLeaseUpdatedAt,
    bool includeDocuments = false,
    List<String>? removedDocIds,
  }) async {
    await _delay();
    final savedTenant = Tenant(
      id: tenant.id,
      name: tenant.name,
      phone: tenant.phone,
      phone2: tenant.phone2,
      ksebNo: tenant.ksebNo,
      address: tenant.address,
      idProof: tenant.idProof,
      documents: tenant.documents,
      amenities: tenant.amenities,
      updatedAt: '2026-12-22T10:05:00.000Z',
    );
    final savedLease = lease?.copyWith(updatedAt: '2026-12-22T10:05:00.000Z');
    return (tenant: savedTenant, lease: savedLease);
  }
}

void main() {
  test('CRUD benchmark with representative dataset (5 buildings, 40 flats, 35 tenants w/ docs, 200 payments)', () async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(
      EnvironmentConfig.resolve(
        appEnv: 'dev',
        hasDemoModeFlag: true,
        demoModeFlag: false,
        supabaseUrl: 'http://127.0.0.1:54321',
        supabasePublishableKey: 'sb_publishable_dev_local_key',
      ),
    );
    addTearDown(() => AppConfig.setOverrideForTesting(null));

    final store = DataStore();
    store.activateForUser('bench', 'bench');
    await store.clearAllForCurrentUser();

    // Representative dataset: 5 buildings, 40 flats, 35 tenants (each with a 40KB base64 doc), 35 active leases, 200 payments.
    final fakeDocData = 'A' * 40000;
    final buildings = [
      for (var i = 1; i <= 5; i++)
        Building(id: i, buildingName: 'Tower $i', address: 'Addr $i'),
    ];
    final flats = [
      for (var i = 1; i <= 40; i++)
        Flat(
          id: i,
          buildingId: ((i - 1) % 5) + 1,
          flatNumber: '${100 + i}',
          floor: '${(i % 4) + 1}',
          monthlyRent: 12000,
          status: i <= 35 ? 'occupied' : 'vacant',
          buildingName: 'Tower ${((i - 1) % 5) + 1}',
        ),
    ];
    final tenants = [
      for (var i = 1; i <= 35; i++)
        Tenant(
          id: i,
          name: 'Tenant $i',
          phone: '+919876500${i.toString().padLeft(3, '0')}',
          documents: [
            {
              'name': 'ID Proof $i',
              'fileName': 'id_$i.pdf',
              'type': 'pdf',
              'mime': 'application/pdf',
              'data': fakeDocData,
            },
          ],
        ),
    ];
    final leases = [
      for (var i = 1; i <= 35; i++)
        Lease(
          id: i,
          tenantId: i,
          flatId: i,
          leaseStart: '2026-01-01',
          leaseEnd: '2026-12-31',
          monthlyRent: 12000,
          tenantName: 'Tenant $i',
          flatNumber: '${100 + i}',
          buildingId: ((i - 1) % 5) + 1,
          buildingName: 'Tower ${((i - 1) % 5) + 1}',
        ),
    ];
    final payments = [
      for (var i = 1; i <= 200; i++)
        RentPayment(
          id: i,
          leaseId: ((i - 1) % 35) + 1,
          month: ((i - 1) % 6) + 1,
          year: 2026,
          amount: 12000,
          amountPaid: 12000,
          balance: 0,
          paymentDate: '2026-02-05',
          paymentMethod: 'UPI',
          status: 'paid',
          monthlyRent: 12000,
        ),
    ];

    final api = _BenchmarkApi(
      buildings: buildings,
      flats: flats,
      tenants: tenants,
      leases: leases,
      payments: payments,
      netLatency: const Duration(milliseconds: 50),
    );
    final app = AppProvider(api: api, retryDelays: const []);
    addTearDown(app.dispose);

    await app.bindSession('bench');
    await app.flushPersistence();

    Future<({int ms, int calls, int notifies})> measure(
      String name,
      Future<void> Function() op,
    ) async {
      final startCalls = api.apiCalls;
      var notifies = 0;
      void listener() => notifies++;
      app.addListener(listener);
      final sw = Stopwatch()..start();
      await op();
      sw.stop();
      app.removeListener(listener);
      final calls = api.apiCalls - startCalls;
      // ignore: avoid_print
      print('BENCH [$name]: ${sw.elapsedMilliseconds}ms | apiCalls=$calls | notifies=$notifies');
      return (ms: sw.elapsedMilliseconds, calls: calls, notifies: notifies);
    }

    // 1. Add Building
    late Building newBld;
    await measure('addBuilding', () async {
      newBld = await app.addBuilding(Building(buildingName: 'New Tower'));
    });

    // 2. Update Building
    await measure('updateBuilding', () async {
      await app.updateBuilding(Building(id: newBld.id, buildingName: 'New Tower Renamed'));
    });

    // 3. Add Flat
    late Flat newFlat;
    await measure('addFlat', () async {
      newFlat = await app.addFlat(Flat(buildingId: newBld.id!, flatNumber: 'N-1', monthlyRent: 15000));
    });

    // 4. Delete Flat + Delete Building
    await measure('deleteFlat', () async {
      await app.deleteFlat(newFlat.id!);
    });
    await measure('deleteBuilding', () async {
      await app.deleteBuilding(newBld.id!);
    });

    // 5. Move In (unified atomic moveIn on vacant flat 36)
    late Tenant movedInTenant;
    late Lease movedInLease;
    final moveInRes = await measure('moveIn (tenant + lease)', () async {
      final res = await app.moveIn(
        Tenant(name: 'Fresh Tenant', phone: '+919999900001'),
        Lease(
          tenantId: 0,
          flatId: 36,
          leaseStart: '2026-11-01',
          leaseEnd: '2027-10-31',
          monthlyRent: 14000,
        ),
      );
      movedInTenant = res.tenant;
      movedInLease = res.lease;
    });
    expect(moveInRes.calls, 1);
    expect(moveInRes.notifies, 1);
    expect(app.getFlat(36)!.status, 'occupied');

    // 6. Edit Tenant + Active Lease (single atomic updateTenantAndLease RPC)
    final editRes = await measure('editTenantAndLease', () async {
      await app.updateTenantAndLease(
        Tenant(
          id: movedInTenant.id,
          name: 'Fresh Tenant Edited',
          phone: '+919999900001',
        ),
        movedInLease.copyWith(securityDeposit: 50000),
      );
    });
    expect(editRes.calls, 1);
    expect(editRes.notifies, 1);
    expect(app.getTenant(movedInTenant.id!)!.name, 'Fresh Tenant Edited');
    expect(app.getLease(movedInLease.id!)!.securityDeposit, 50000);

    // 7. Move Out
    await measure('moveOut', () async {
      await app.moveOut(movedInLease.id!, '2026-12-20');
    });

    await app.flushPersistence();
    expect(app.getFlat(36)!.status, 'vacant');
  });

  test('atomic moveIn recovers committed result on retry with same requestKey and rejects payload mismatch', () async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(
      EnvironmentConfig.resolve(
        appEnv: 'dev',
        hasDemoModeFlag: true,
        demoModeFlag: false,
        supabaseUrl: 'http://127.0.0.1:54321',
        supabasePublishableKey: 'sb_publishable_dev_local_key',
      ),
    );
    addTearDown(() => AppConfig.setOverrideForTesting(null));

    final store = DataStore();
    store.activateForUser('idemp-movein', 'idemp-movein');
    await store.clearAllForCurrentUser();

    final api = _IdempotentMoveInApi();
    final app = AppProvider(
      api: api,
      retryDelays: const [],
      moveInRetryDelays: const [],
    );
    addTearDown(app.dispose);

    await app.bindSession('idemp-movein');
    const reqKey = 'movein_req_key_1234567890';
    final tenant = Tenant(name: 'Committed Tenant', phone: '+919888877778');
    final lease = Lease(
      tenantId: 0,
      flatId: 1,
      leaseStart: '2026-11-01',
      leaseEnd: '2027-10-31',
      monthlyRent: 10000,
    );

    // 1st attempt: server commits, network drops completely (reads also unreachable).
    api.dropFirstResponse = true;
    api.failReads = true;
    await expectLater(
      () => app.moveIn(tenant, lease, requestKey: reqKey),
      throwsA(isA<CrudFailure>()),
    );
    expect(app.tenants, isEmpty);

    // 2nd attempt with SAME requestKey & SAME payload once network returns:
    // reconciles committed rows without duplicates.
    api.failReads = false;
    final recovered = await app.moveIn(tenant, lease, requestKey: reqKey);
    expect(recovered.tenant.id, 501);
    expect(recovered.lease.id, 601);
    expect(api.commitCount, 1);
    expect(app.tenants.length, 1);
    expect(app.leases.length, 1);
    expect(app.getFlat(1)!.status, 'occupied');

    // Reusing SAME requestKey with a DIFFERENT payload is rejected (23505).
    await expectLater(
      () => app.moveIn(
        Tenant(name: 'Different Person', phone: '+919888877779'),
        lease.copyWith(flatId: 2),
        requestKey: reqKey,
      ),
      throwsA(isA<CrudFailure>()),
    );
  });

  test('atomic updateTenantAndLease rejects stale edits without partial updates', () async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(
      EnvironmentConfig.resolve(
        appEnv: 'dev',
        hasDemoModeFlag: true,
        demoModeFlag: false,
        supabaseUrl: 'http://127.0.0.1:54321',
        supabasePublishableKey: 'sb_publishable_dev_local_key',
      ),
    );
    addTearDown(() => AppConfig.setOverrideForTesting(null));

    final store = DataStore();
    store.activateForUser('stale-edit', 'stale-edit');
    await store.clearAllForCurrentUser();

    final api = _StaleEditApi();
    final app = AppProvider(api: api, retryDelays: const []);
    addTearDown(app.dispose);

    await app.bindSession('stale-edit');
    api.rejectAsStale = true;
    await expectLater(
      () => app.updateTenantAndLease(
        Tenant(id: 1, name: 'Stale Name', phone: '+919876543210'),
        app.getLease(1)!.copyWith(securityDeposit: 45000),
      ),
      throwsA(
        isA<CrudFailure>().having(
          (e) => e.message,
          'message',
          contains('modified in another session'),
        ),
      ),
    );
    // Neither tenant nor lease was partially mutated locally.
    expect(app.getTenant(1)!.name, 'Original Name');
    expect(app.getLease(1)!.securityDeposit, 20000);
  });

  test('durable moveIn key recovers across app restart without persisting tenant PII and stays account-isolated', () async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(
      EnvironmentConfig.resolve(
        appEnv: 'dev',
        hasDemoModeFlag: true,
        demoModeFlag: false,
        supabaseUrl: 'http://127.0.0.1:54321',
        supabasePublishableKey: 'sb_publishable_dev_local_key',
      ),
    );
    addTearDown(() => AppConfig.setOverrideForTesting(null));

    final store = DataStore();
    store.activateForUser('acct1', 'acct1');
    await store.clearAllForCurrentUser();

    final api = _IdempotentMoveInApi();
    final app1 = AppProvider(
      api: api,
      retryDelays: const [],
      moveInRetryDelays: const [],
    );
    addTearDown(app1.dispose);
    await app1.bindSession('acct1');

    final tenant = Tenant(name: 'Sensitive Secret Name', phone: '+919876501234');
    final lease = Lease(
      tenantId: 0,
      flatId: 1,
      leaseStart: '2026-11-01',
      leaseEnd: '2027-10-31',
      monthlyRent: 10000,
    );

    // 1st attempt: server commits, network drops (reads also unreachable).
    api.dropFirstResponse = true;
    api.failReads = true;
    await expectLater(() => app1.moveIn(tenant, lease), throwsA(isA<CrudFailure>()));

    // Verify no tenant PII was persisted in SharedPreferences for pendingMoveIn.
    final prefs = await SharedPreferences.getInstance();
    final pendingRaw = prefs.getString('dev_acct1_pendingMoveIn');
    expect(pendingRaw, isNotNull);
    expect(pendingRaw!.contains('Sensitive Secret Name'), isFalse);
    expect(pendingRaw.contains('9876501234'), isFalse);

    // Account 2 cannot see Account 1's pending key.
    store.activateForUser('acct2', 'acct2');
    expect(await store.getPendingMoveInKey('any'), isNull);

    // Simulate full browser refresh / app restart under Account 1 once network returns.
    api.failReads = false;
    store.activateForUser('acct1', 'acct1');
    final app2 = AppProvider(api: api, retryDelays: const []);
    addTearDown(app2.dispose);
    await app2.bindSession('acct1');

    // Re-submitting the same form recovers the exact committed tenant & lease (commitCount stays 1!).
    final recovered = await app2.moveIn(tenant, lease);
    expect(recovered.tenant.id, 501);
    expect(recovered.lease.id, 601);
    expect(api.commitCount, 1);
  });

  test('updateTenantAndLease enforces mandatory original snapshot token and reconciles on 40001 / lost response', () async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(
      EnvironmentConfig.resolve(
        appEnv: 'dev',
        hasDemoModeFlag: true,
        demoModeFlag: false,
        supabaseUrl: 'http://127.0.0.1:54321',
        supabasePublishableKey: 'sb_publishable_dev_local_key',
      ),
    );
    addTearDown(() => AppConfig.setOverrideForTesting(null));

    final store = DataStore();
    store.activateForUser('strict-tok', 'strict-tok');
    await store.clearAllForCurrentUser();

    final api = _StaleEditApi();
    final app = AppProvider(api: api, retryDelays: const []);
    addTearDown(app.dispose);
    await app.bindSession('strict-tok');

    // Lost response after server commit: does not silently overwrite, keeps stale-edit protection.
    api.dropResponse = true;
    await expectLater(
      () => app.updateTenantAndLease(
        Tenant(id: 1, name: 'Updated Name', phone: '+919876543210'),
        app.getLease(1)!.copyWith(securityDeposit: 45000),
        expectedTenantUpdatedAt: '2026-12-22T09:00:00.000Z',
        expectedLeaseUpdatedAt: '2026-12-22T09:00:00.000Z',
      ),
      throwsA(isA<CrudFailure>().having((e) => e.message, 'message', contains('Refresh to verify'))),
    );

    // Retrying with the original snapshot token after server already committed triggers 40001 and reconciles!
    api.dropResponse = false;
    api.rejectAsStale = true;
    await expectLater(
      () => app.updateTenantAndLease(
        Tenant(id: 1, name: 'Updated Name', phone: '+919876543210'),
        app.getLease(1)!.copyWith(securityDeposit: 45000),
        expectedTenantUpdatedAt: '2026-12-22T09:00:00.000Z',
        expectedLeaseUpdatedAt: '2026-12-22T09:00:00.000Z',
      ),
      throwsA(isA<CrudFailure>().having((e) => e.message, 'message', contains('modified in another session'))),
    );
  });

  test('microsecond updatedAt tokens survive JSON/DataStore round-trip verbatim, legacy null tokens refresh instead of bypassing RPC, and 502 gateway errors retain pending moveIn key', () async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(
      EnvironmentConfig.resolve(
        appEnv: 'dev',
        hasDemoModeFlag: true,
        demoModeFlag: false,
        supabaseUrl: 'http://127.0.0.1:54321',
        supabasePublishableKey: 'sb_publishable_dev_local_key',
      ),
    );
    addTearDown(() => AppConfig.setOverrideForTesting(null));

    const microTs = '2026-12-22T18:30:12.123456+00:00';
    final store = DataStore();
    store.activateForUser('micro-test', 'micro-test');
    await store.clearAllForCurrentUser();

    // 1. Exact microsecond timestamp-token preservation through DataStore JSON serialization
    await store.saveAllFromApi(
      [Building(id: 1, buildingName: 'B1')],
      [Flat(id: 1, buildingId: 1, flatNumber: '101', monthlyRent: 10000, status: 'occupied')],
      [Tenant(id: 1, name: 'Micro Tenant', phone: '+919876543210', updatedAt: microTs)],
      [
        Lease(
          id: 1,
          tenantId: 1,
          flatId: 1,
          leaseStart: '2026-01-01',
          leaseEnd: '2026-12-31',
          monthlyRent: 10000,
          updatedAt: microTs,
        ),
      ],
      const [],
    );
    store.activateForUser('micro-test', 'micro-test');
    expect((await store.getTenants()).single.updatedAt, microTs);
    expect((await store.getLeases()).single.updatedAt, microTs);

    // 2. Legacy cached record with NULL updatedAt must refresh safely instead of bypassing RPC
    final legacyApi = _LegacyNullTokenApi();
    final app = AppProvider(api: legacyApi, retryDelays: const []);
    addTearDown(app.dispose);
    await app.bindSession('micro-test');
    await expectLater(
      () => app.updateTenant(Tenant(id: 1, name: 'Bypass Try', phone: '+919876543210')),
      throwsA(isA<CrudFailure>().having((e) => e.message, 'message', contains('Refreshing latest data'))),
    );
    expect(legacyApi.directUpdateTenantCalls, 0, reason: 'Must NEVER fall back to direct updateTenant');

    // 3. Ambiguous 502 gateway PostgrestException retains durable pending moveIn key for safe recovery
    final gatewayApi = _IdempotentMoveInApi()..gatewayErrorOnFirst = true;
    final appGw = AppProvider(
      api: gatewayApi,
      retryDelays: const [],
      moveInRetryDelays: const [],
    );
    addTearDown(appGw.dispose);
    store.activateForUser('gw-test', 'gw-test');
    await store.clearAllForCurrentUser();
    await appGw.bindSession('gw-test');

    final t = Tenant(name: 'Gateway Tenant', phone: '+919876500999');
    final l = Lease(
      tenantId: 0,
      flatId: 1,
      leaseStart: '2026-11-01',
      leaseEnd: '2027-10-31',
      monthlyRent: 10000,
    );
    gatewayApi.failReads = true;
    await expectLater(() => appGw.moveIn(t, l), throwsA(isA<CrudFailure>()));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('dev_gw-test_pendingMoveIn'), isNotNull, reason: 'Pending key must be retained on 502 gateway failure');

    gatewayApi.failReads = false;
    final recovered = await appGw.moveIn(t, l);
    expect(recovered.tenant.id, 501);
    expect(gatewayApi.commitCount, 1);
  });

  test('moveIn automatically recovers from timeout-before-commit, lost-response-after-commit, and 502 gateway failure without user re-tapping, while failing fast on definitive rejection', () async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(
      EnvironmentConfig.resolve(
        appEnv: 'dev',
        hasDemoModeFlag: true,
        demoModeFlag: false,
        supabaseUrl: 'http://127.0.0.1:54321',
        supabasePublishableKey: 'sb_publishable_dev_local_key',
      ),
    );
    addTearDown(() => AppConfig.setOverrideForTesting(null));

    final store = DataStore();
    final tenant = Tenant(name: 'Auto Recover Tenant', phone: '+919876511111');
    final lease = Lease(
      tenantId: 0,
      flatId: 1,
      leaseStart: '2026-11-01',
      leaseEnd: '2027-10-31',
      monthlyRent: 10000,
    );

    // Scenario A: Timeout BEFORE commit -> auto-retries with same key and commits cleanly.
    store.activateForUser('auto-timeout', 'auto-timeout');
    await store.clearAllForCurrentUser();
    final timeoutApi = _IdempotentMoveInApi()..hangBeforeCommitOnFirst = true;
    final appTimeout = AppProvider(
      api: timeoutApi,
      retryDelays: const [],
      moveInTimeout: const Duration(milliseconds: 40),
      moveInRetryDelays: const [Duration.zero],
    );
    addTearDown(appTimeout.dispose);
    await appTimeout.bindSession('auto-timeout');

    final resTimeout = await appTimeout.moveIn(tenant, lease);
    expect(resTimeout.tenant.id, 501);
    expect(timeoutApi.commitCount, 1);
    expect(timeoutApi.seenKeys.length, 2);
    expect(timeoutApi.seenKeys[0], timeoutApi.seenKeys[1], reason: 'Must reuse exact idempotency key');

    // Scenario B: Lost response AFTER commit (attachment-free Move-In < 1 KB)
    // skips fuzzy metadata matching and replays the exact idempotency key to
    // move_in_tenant so PostgreSQL's app.move_in_requests ledger adjudicates
    // authoritatively with 0 duplicates.
    store.activateForUser('auto-lost', 'auto-lost');
    await store.clearAllForCurrentUser();
    final lostApi = _IdempotentMoveInApi()..dropFirstResponse = true;
    final appLost = AppProvider(
      api: lostApi,
      retryDelays: const [],
      moveInRetryDelays: const [Duration.zero],
    );
    addTearDown(appLost.dispose);
    await appLost.bindSession('auto-lost');

    final resLost = await appLost.moveIn(tenant, lease);
    expect(resLost.tenant.id, 501);
    expect(lostApi.commitCount, 1);
    expect(lostApi.seenKeys.length, 2);
    expect(lostApi.seenKeys[0], lostApi.seenKeys[1]);

    // Scenario C: Temporary 502 gateway failure -> auto-recovers on retry.
    store.activateForUser('auto-502', 'auto-502');
    await store.clearAllForCurrentUser();
    final gwApi = _IdempotentMoveInApi()..gatewayErrorOnFirst = true;
    final appGw = AppProvider(
      api: gwApi,
      retryDelays: const [],
      moveInRetryDelays: const [Duration.zero],
    );
    addTearDown(appGw.dispose);
    await appGw.bindSession('auto-502');

    final resGw = await appGw.moveIn(tenant, lease);
    expect(resGw.tenant.id, 501);
    expect(gwApi.commitCount, 1);

    // Scenario D: Definitive business rejection (P0001) fails fast on 1st attempt (no auto-retry).
    store.activateForUser('auto-def', 'auto-def');
    await store.clearAllForCurrentUser();
    final defApi = _IdempotentMoveInApi()..definitiveErrorOnFirst = true;
    final appDef = AppProvider(
      api: defApi,
      retryDelays: const [],
      moveInRetryDelays: const [Duration.zero, Duration.zero],
    );
    addTearDown(appDef.dispose);
    await appDef.bindSession('auto-def');

    await expectLater(
      () => appDef.moveIn(tenant, lease),
      throwsA(isA<CrudFailure>().having((e) => e.message, 'message', contains('Flat is already occupied'))),
    );
    expect(defApi.seenKeys.length, 1, reason: 'Definitive rejection must NOT auto-retry');
  });

  test('moveIn retries are cancelled immediately on logout or account switch without firing a second request', () async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(
      EnvironmentConfig.resolve(
        appEnv: 'dev',
        hasDemoModeFlag: true,
        demoModeFlag: false,
        supabaseUrl: 'http://127.0.0.1:54321',
        supabasePublishableKey: 'sb_publishable_dev_local_key',
      ),
    );
    addTearDown(() => AppConfig.setOverrideForTesting(null));

    final store = DataStore();
    store.activateForUser('acct-cancel', 'acct-cancel');
    await store.clearAllForCurrentUser();

    final api = _IdempotentMoveInApi()
      ..gatewayErrorOnFirst = true
      ..failReads = true;
    final app = AppProvider(
      api: api,
      retryDelays: const [],
      moveInRetryDelays: const [Duration(milliseconds: 120)],
    );
    addTearDown(app.dispose);
    api.failReads = false;
    await app.bindSession('acct-cancel');
    api.failReads = true;

    final future = app.moveIn(
      Tenant(name: 'Logout Test', phone: '+919876500111'),
      Lease(
        tenantId: 0,
        flatId: 1,
        leaseStart: '2026-11-01',
        leaseEnd: '2027-10-31',
        monthlyRent: 10000,
      ),
    );

    // Log out while retry backoff is sleeping.
    await Future<void>.delayed(const Duration(milliseconds: 30));
    app.unbindSession();

    await expectLater(
      future,
      throwsA(isA<CrudFailure>().having((e) => e.message, 'message', contains('Session changed'))),
    );
    // Must NEVER fire a 2nd attempt after logout.
    expect(api.seenKeys.length, 1);
  });

  test('addPaymentsBatch uses targeted single-lease reconciliation on P0001/23505 without full 5-table reload', () async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(
      EnvironmentConfig.resolve(
        appEnv: 'dev',
        hasDemoModeFlag: true,
        demoModeFlag: false,
        supabaseUrl: 'http://127.0.0.1:54321',
        supabasePublishableKey: 'sb_publishable_dev_local_key',
      ),
    );
    addTearDown(() => AppConfig.setOverrideForTesting(null));

    final store = DataStore();
    store.activateForUser('pay-reconcile', 'pay-reconcile');
    await store.clearAllForCurrentUser();

    final api = _PaymentReconcileApi();
    final app = AppProvider(api: api, retryDelays: const []);
    addTearDown(app.dispose);
    await app.bindSession('pay-reconcile');

    final tenantsCallsBefore = api.getTenantsCalls;
    final buildingsCallsBefore = api.getBuildingsCalls;

    final recovered = await app.addPayment(
      RentPayment(
        leaseId: 1,
        month: 12,
        year: 2026,
        amount: 10000,
        amountPaid: 10000,
        advanceCredit: 0,
        balance: 0,
        paymentDate: '2026-12-05',
        paymentMethod: 'UPI',
        status: 'paid',
        monthlyRent: 10000,
        paymentKey: 'reconcile_key_000000001',
      ),
    );

    expect(recovered.id, 777);
    expect(api.getLeaseCalls, 1);
    expect(api.getLeasePaymentsCalls, 1);
    // Zero full-table downloads of buildings or base64 tenant documents!
    expect(api.getTenantsCalls, tenantsCallsBefore);
    expect(api.getBuildingsCalls, buildingsCallsBefore);
  });

  test('DataStore preserves cross-table dirty writes when older write arrives after newer write on another table', () async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(
      EnvironmentConfig.resolve(
        appEnv: 'dev',
        hasDemoModeFlag: true,
        demoModeFlag: false,
        supabaseUrl: 'http://127.0.0.1:54321',
        supabasePublishableKey: 'sb_publishable_dev_local_key',
      ),
    );
    addTearDown(() => AppConfig.setOverrideForTesting(null));

    final store = DataStore();
    store.activateForUser('cross-table', 'cross-table');
    await store.clearAllForCurrentUser();
    final ns = store.namespaceVersion;

    final b1 = Building(id: 1, buildingName: 'Tower 1');
    final f1 = Flat(id: 1, buildingId: 1, flatNumber: '101', monthlyRent: 10000);
    final f2 = Flat(id: 2, buildingId: 1, flatNumber: '102', monthlyRent: 12000);

    // Write 2 (newer, dirty: flats) lands first with BOTH b1 and [f1, f2].
    await store.saveAllFromApi(
      [b1],
      [f1, f2],
      const [],
      const [],
      const [],
      dirtyTables: const {'flats'},
      expectedNamespaceVersion: ns,
      writeVersion: 2,
    );
    // Write 1 (older, dirty: buildings) arrives late with stale flats [f1].
    await store.saveAllFromApi(
      [b1],
      [f1],
      const [],
      const [],
      const [],
      dirtyTables: const {'buildings'},
      expectedNamespaceVersion: ns,
      writeVersion: 1,
    );

    // Reload fresh from SharedPreferences to verify BOTH tables were persisted with latest data.
    store.activateForUser('cross-table', 'cross-table');
    expect((await store.getBuildings()).map((b) => b.buildingName).toList(), ['Tower 1']);
    expect((await store.getFlats()).map((f) => f.flatNumber).toList(), ['101', '102']);
  });

  test('DataStore ignores out-of-order older snapshots and cross-account stale cache writes', () async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(
      EnvironmentConfig.resolve(
        appEnv: 'dev',
        hasDemoModeFlag: true,
        demoModeFlag: false,
        supabaseUrl: 'http://127.0.0.1:54321',
        supabasePublishableKey: 'sb_publishable_dev_local_key',
      ),
    );
    addTearDown(() => AppConfig.setOverrideForTesting(null));

    final store = DataStore();
    store.activateForUser('acctA', 'acctA');
    await store.clearAllForCurrentUser();
    final nsA = store.namespaceVersion;

    // Newer snapshot (writeVersion 2) followed by delayed older snapshot (writeVersion 1).
    await store.saveAllFromApi(
      [Building(id: 1, buildingName: 'Newer Building')],
      const [],
      const [],
      const [],
      const [],
      dirtyTables: const {'buildings'},
      expectedNamespaceVersion: nsA,
      writeVersion: 2,
    );
    await store.saveAllFromApi(
      [Building(id: 1, buildingName: 'Stale Older Building')],
      const [],
      const [],
      const [],
      const [],
      dirtyTables: const {'buildings'},
      expectedNamespaceVersion: nsA,
      writeVersion: 1,
    );
    expect((await store.getBuildings()).single.buildingName, 'Newer Building');

    // Switch to Account B; a late mirror from Account A (nsA) must NEVER pollute Account B.
    store.activateForUser('acctB', 'acctB');
    await store.clearAllForCurrentUser();
    await store.saveAllFromApi(
      [Building(id: 99, buildingName: 'Account A Leak')],
      const [],
      const [],
      const [],
      const [],
      dirtyTables: const {'buildings'},
      expectedNamespaceVersion: nsA,
      writeVersion: 3,
    );
    expect(await store.getBuildings(), isEmpty);
  });

  test('Confirmed server write remains intact in memory and recoverable when local cache fails', () async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(
      EnvironmentConfig.resolve(
        appEnv: 'dev',
        hasDemoModeFlag: true,
        demoModeFlag: false,
        supabaseUrl: 'http://127.0.0.1:54321',
        supabasePublishableKey: 'sb_publishable_dev_local_key',
      ),
    );
    addTearDown(() => AppConfig.setOverrideForTesting(null));

    final failingStore = _FailingCacheStore();
    final api = _BenchmarkApi(
      buildings: [Building(id: 1, buildingName: 'Initial')],
      flats: [],
      tenants: [],
      leases: [],
      payments: [],
      netLatency: Duration.zero,
    );
    final app = AppProvider(api: api, store: failingStore, retryDelays: const []);
    addTearDown(app.dispose);

    await app.bindSession('cache-fail');
    final created = await app.addBuilding(Building(buildingName: 'Server Confirmed'));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // In-memory state and online status remain intact despite cache write error.
    expect(app.isOnline, isTrue);
    expect(app.getBuilding(created.id!)?.buildingName, 'Server Confirmed');

    // Server still has it; reload recovers cleanly.
    await app.loadAll();
    expect(app.getBuilding(created.id!)?.buildingName, 'Server Confirmed');
  });
}

class _IdempotentMoveInApi extends _BenchmarkApi {
  bool dropFirstResponse = false;
  bool gatewayErrorOnFirst = false;
  bool hangBeforeCommitOnFirst = false;
  bool definitiveErrorOnFirst = false;
  bool failReads = false;
  int commitCount = 0;

  @override
  Future<List<Flat>> getFlats({int? buildingId}) async {
    if (failReads) throw Exception('Network offline');
    return super.getFlats(buildingId: buildingId);
  }

  @override
  Future<List<Lease>> getLeases({int? buildingId}) async {
    if (failReads) throw Exception('Network offline');
    return super.getLeases();
  }

  @override
  Future<List<Tenant>> getTenants() async {
    if (failReads) throw Exception('Network offline');
    return super.getTenants();
  }
  final List<String> seenKeys = [];
  final Map<String, ({String sig, Tenant tenant, Lease lease, Flat flat})> _ledger = {};

  _IdempotentMoveInApi()
      : super(
          buildings: [Building(id: 1, buildingName: 'B1')],
          flats: [
            Flat(id: 1, buildingId: 1, flatNumber: '101', monthlyRent: 10000, status: 'vacant'),
            Flat(id: 2, buildingId: 1, flatNumber: '102', monthlyRent: 10000, status: 'vacant'),
          ],
          tenants: [],
          leases: [],
          payments: [],
          netLatency: Duration.zero,
        );

  @override
  Future<({Tenant tenant, Lease lease, Flat flat})> moveInTenant({
    required String requestKey,
    required Tenant tenant,
    required Lease lease,
  }) async {
    seenKeys.add(requestKey);
    if (hangBeforeCommitOnFirst) {
      hangBeforeCommitOnFirst = false;
      await Future<void>.delayed(const Duration(seconds: 5));
    }
    if (definitiveErrorOnFirst) {
      definitiveErrorOnFirst = false;
      throw const PostgrestException(message: 'Flat is already occupied', code: 'P0001');
    }
    final sig = '${tenant.name}|${tenant.phone}|${lease.flatId}|${lease.monthlyRent}';
    final existing = _ledger[requestKey];
    if (existing != null) {
      if (existing.sig != sig) {
        throw const PostgrestException(
          message: 'Duplicate move-in request key with different payload',
          code: '23505',
        );
      }
      return (tenant: existing.tenant, lease: existing.lease, flat: existing.flat);
    }

    commitCount++;
    final createdTenant = Tenant(id: 501, name: tenant.name, phone: tenant.phone);
    final createdLease = lease.copyWith(id: 601, tenantId: 501);
    final updatedFlat = Flat(
      id: lease.flatId,
      buildingId: 1,
      flatNumber: '10${lease.flatId}',
      monthlyRent: 10000,
      status: 'occupied',
    );
    tenants.add(createdTenant);
    leases.add(createdLease);
    _ledger[requestKey] = (
      sig: sig,
      tenant: createdTenant,
      lease: createdLease,
      flat: updatedFlat,
    );

    if (gatewayErrorOnFirst) {
      gatewayErrorOnFirst = false;
      throw const PostgrestException(message: 'Bad Gateway', code: '502');
    }
    if (dropFirstResponse) {
      dropFirstResponse = false;
      throw Exception('SocketException: connection reset after commit');
    }
    return (tenant: createdTenant, lease: createdLease, flat: updatedFlat);
  }
}

class _LegacyNullTokenApi extends _BenchmarkApi {
  int directUpdateTenantCalls = 0;

  _LegacyNullTokenApi()
      : super(
          buildings: [Building(id: 1, buildingName: 'B1')],
          flats: [Flat(id: 1, buildingId: 1, flatNumber: '101', monthlyRent: 10000, status: 'occupied')],
          tenants: [Tenant(id: 1, name: 'Legacy Cached', phone: '+919876543210')], // updatedAt is null!
          leases: [],
          payments: [],
          netLatency: Duration.zero,
        );

  @override
  Future<Tenant> updateTenant(Tenant t) async {
    directUpdateTenantCalls++;
    return t;
  }
}

class _PaymentReconcileApi extends _BenchmarkApi {
  int getTenantsCalls = 0;
  int getBuildingsCalls = 0;
  int getLeaseCalls = 0;
  int getLeasePaymentsCalls = 0;

  _PaymentReconcileApi()
      : super(
          buildings: [Building(id: 1, buildingName: 'B1')],
          flats: [Flat(id: 1, buildingId: 1, flatNumber: '101', monthlyRent: 10000, status: 'occupied')],
          tenants: [Tenant(id: 1, name: 'T1', phone: '+919876543210')],
          leases: [
            Lease(
              id: 1,
              tenantId: 1,
              flatId: 1,
              leaseStart: '2026-11-01',
              leaseEnd: '2027-10-31',
              monthlyRent: 10000,
            ),
          ],
          payments: [],
          netLatency: Duration.zero,
        );

  @override
  Future<List<Building>> getBuildings() {
    getBuildingsCalls++;
    return super.getBuildings();
  }

  @override
  Future<List<Tenant>> getTenants() {
    getTenantsCalls++;
    return super.getTenants();
  }

  @override
  Future<List<RentPayment>> recordBatch(
    Lease lease,
    List<RentPayment> payments,
    List<RentPayment> batch,
  ) async {
    // Simulate duplicate key / P0001 where row 777 already committed on server.
    this.payments.add(batch.single.copyWith(id: 777));
    throw const PostgrestException(message: 'Duplicate payment request key', code: '23505');
  }

  @override
  Future<Lease> getLease(int id) async {
    getLeaseCalls++;
    return leases.firstWhere((l) => l.id == id);
  }

  @override
  Future<List<RentPayment>> getPayments({
    int? month,
    int? year,
    int? buildingId,
    String? status,
    int? leaseId,
  }) async {
    if (leaseId != null) {
      getLeasePaymentsCalls++;
      return payments.where((p) => p.leaseId == leaseId).toList();
    }
    return super.getPayments(
      month: month,
      year: year,
      buildingId: buildingId,
      status: status,
      leaseId: leaseId,
    );
  }
}

class _StaleEditApi extends _BenchmarkApi {
  bool rejectAsStale = false;
  bool dropResponse = false;

  _StaleEditApi()
      : super(
          buildings: [Building(id: 1, buildingName: 'B1')],
          flats: [Flat(id: 1, buildingId: 1, flatNumber: '101', monthlyRent: 10000, status: 'occupied')],
          tenants: [
            Tenant(
              id: 1,
              name: 'Original Name',
              phone: '+919876543210',
              updatedAt: '2026-12-22T09:00:00.000Z',
            ),
          ],
          leases: [
            Lease(
              id: 1,
              tenantId: 1,
              flatId: 1,
              leaseStart: '2026-01-01',
              leaseEnd: '2026-12-31',
              monthlyRent: 10000,
              securityDeposit: 20000,
              updatedAt: '2026-12-22T09:00:00.000Z',
            ),
          ],
          payments: [],
          netLatency: Duration.zero,
        );

  @override
  Future<({Tenant tenant, Lease? lease})> updateTenantAndLease({
    required Tenant tenant,
    Lease? lease,
    String? expectedTenantUpdatedAt,
    String? expectedLeaseUpdatedAt,
    bool includeDocuments = false,
    List<String>? removedDocIds,
  }) async {
    if (dropResponse) {
      throw Exception('SocketException: connection reset after commit');
    }
    if (rejectAsStale) {
      throw const PostgrestException(
        message: 'Tenant was modified in another session. Refresh and retry.',
        code: '40001',
      );
    }
    return (tenant: tenant, lease: lease);
  }
}

class _FailingCacheStore implements DataStore {
  final DataStore _delegate = DataStore();

  @override
  int get namespaceVersion => _delegate.namespaceVersion;

  @override
  Future<List<Building>> getBuildings() => _delegate.getBuildings();

  @override
  Future<List<Flat>> getFlats({int? buildingId}) =>
      _delegate.getFlats(buildingId: buildingId);

  @override
  Future<List<Tenant>> getTenants() => _delegate.getTenants();

  @override
  Future<List<Lease>> getLeases() => _delegate.getLeases();

  @override
  Future<List<RentPayment>> getPayments({int? leaseId}) =>
      _delegate.getPayments(leaseId: leaseId);

  @override
  Future<List<Map<String, dynamic>>> getAmenitiesCatalog() =>
      _delegate.getAmenitiesCatalog();

  @override
  Future<void> clearPendingOps() => _delegate.clearPendingOps();

  @override
  Future<void> saveAllFromApi(
    List<Building> buildings,
    List<Flat> flats,
    List<Tenant> tenants,
    List<Lease> leases,
    List<RentPayment> payments, {
    Set<String>? dirtyTables,
    int? expectedNamespaceVersion,
    int? writeVersion,
  }) async {
    throw StateError('Simulated localStorage quota exceeded');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
