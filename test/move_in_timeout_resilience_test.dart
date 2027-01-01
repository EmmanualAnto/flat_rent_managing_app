import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/models/flat_model.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/services/api_service.dart';
import 'package:flat_rent_manager/services/data_store.dart';

/// Generates a realistic synthetic Base64 attachment (~[approxKB] KB).
Map<String, String> _fakeAttachment(String id, String name, int approxKB) {
  final payload = 'A' * (approxKB * 1024);
  return {
    'id': id,
    'name': name,
    'fileName': '$name.pdf',
    'mimeType': 'application/pdf',
    'data': payload,
  };
}

class _SimulatedSlowApi extends ApiService {
  final List<String> seenMoveInKeys = [];
  final List<String> seenDocKeys = [];
  final List<String> seenPaymentKeys = [];
  int moveInCalls = 0;
  int moveInCommitCount = 0;
  int addDocCalls = 0;
  int recordBatchCalls = 0;
  int paymentCommitCount = 0;

  /// When true, metadata reads fail (simulating total offline during reconcile).
  bool failReads = false;

  /// Per-call behavior: 'timeout_after_commit', 'timeout_before_commit',
  /// 'definite_reject', 'ok', or 'hang'.
  List<String> moveInScript = [];
  List<String> addDocScript = [];
  List<String> paymentScript = [];

  final Map<String, ({Tenant tenant, Lease lease, Flat flat})> _committedByKey =
      {};
  final Map<String, List<RentPayment>> _committedPaymentsByKey = {};

  final List<Building> serverBuildings = [
    Building(id: 1, buildingName: 'Tower A', address: 'Main Rd'),
  ];
  final List<Flat> serverFlats = [
    Flat(id: 10, buildingId: 1, flatNumber: '101', floor: '1', status: 'vacant'),
    Flat(id: 11, buildingId: 1, flatNumber: '102', floor: '1', status: 'vacant'),
  ];
  final List<Tenant> serverTenants = [];
  final List<Lease> serverLeases = [];
  final List<RentPayment> serverPayments = [];

  @override
  Future<List<Building>> getBuildings() async {
    if (failReads) throw Exception('offline');
    return List.of(serverBuildings);
  }

  @override
  Future<List<Flat>> getFlats({int? buildingId}) async {
    if (failReads) throw Exception('offline');
    return List.of(serverFlats);
  }

  @override
  Future<List<Tenant>> getTenants() async {
    if (failReads) throw Exception('offline');
    // Return metadata-only tenants (matching get_tenants_metadata RPC — zero bytes).
    return serverTenants
        .map(
          (t) => Tenant(
            id: t.id,
            name: t.name,
            phone: t.phone,
            phone2: t.phone2,
            ksebNo: t.ksebNo,
            address: t.address,
            idProof: t.idProof,
            documents: [
              for (final d in t.documents)
                {
                  'id': d['id'] ?? '',
                  'name': d['name'] ?? '',
                  'fileName': d['fileName'] ?? '',
                  'mimeType': d['mimeType'] ?? '',
                  'hasData': (d['data'] ?? '').isNotEmpty ? 'true' : 'false',
                },
            ],
            amenities: t.amenities,
            updatedAt: t.updatedAt,
          ),
        )
        .toList();
  }

  @override
  Future<List<Lease>> getLeases({int? buildingId}) async {
    if (failReads) throw Exception('offline');
    return List.of(serverLeases);
  }

  @override
  Future<Lease> getLease(int id) async {
    if (failReads) throw Exception('offline');
    return serverLeases.firstWhere((l) => l.id == id);
  }

  @override
  Future<List<RentPayment>> getPayments({
    int? month,
    int? year,
    int? buildingId,
    String? status,
    int? leaseId,
  }) async {
    if (failReads) throw Exception('offline');
    return serverPayments
        .where((p) => leaseId == null || p.leaseId == leaseId)
        .toList();
  }

  @override
  Future<Map<String, dynamic>> getMe() async {
    if (failReads) throw Exception('offline');
    return {'id': 1, 'username': 'admin', 'role': 'admin'};
  }

  ({Tenant tenant, Lease lease, Flat flat}) commitMoveInOnServer(
    String requestKey,
    Tenant tenant,
    Lease lease,
  ) {
    return _committedByKey.putIfAbsent(requestKey, () {
      moveInCommitCount++;
      final savedTenant = Tenant(
        id: 100 + moveInCommitCount,
        name: tenant.name,
        phone: tenant.phone,
        documents: tenant.documents,
        updatedAt: '2026-12-31T10:00:00Z',
      );
      final savedLease = lease.copyWith(
        id: 200 + moveInCommitCount,
        tenantId: savedTenant.id!,
        updatedAt: '2026-12-31T10:00:00Z',
      );
      final flatIdx = serverFlats.indexWhere((f) => f.id == lease.flatId);
      final existingFlat = flatIdx >= 0 ? serverFlats[flatIdx] : null;
      final savedFlat = Flat(
        id: lease.flatId,
        buildingId: existingFlat?.buildingId ?? 1,
        flatNumber: existingFlat?.flatNumber ?? '${lease.flatId}',
        floor: existingFlat?.floor ?? '1',
        status: 'occupied',
      );
      serverTenants.add(savedTenant);
      serverLeases.add(savedLease);
      if (flatIdx >= 0) {
        serverFlats[flatIdx] = savedFlat;
      } else {
        serverFlats.add(savedFlat);
      }
      return (tenant: savedTenant, lease: savedLease, flat: savedFlat);
    });
  }

  @override
  Future<({Tenant tenant, Lease lease, Flat flat})> moveInTenant({
    required String requestKey,
    required Tenant tenant,
    required Lease lease,
  }) async {
    moveInCalls++;
    seenMoveInKeys.add(requestKey);
    final action = moveInCalls <= moveInScript.length
        ? moveInScript[moveInCalls - 1]
        : 'ok';

    if (action == 'definite_reject') {
      throw const PostgrestException(
        message: 'This flat is already occupied',
        code: '22023',
      );
    }

    if (action == 'timeout_before_commit') {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      throw TimeoutException('Simulated timeout before commit');
    }

    final committed = commitMoveInOnServer(requestKey, tenant, lease);
    if (action == 'timeout_after_commit' || action == 'hang') {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return committed;
  }

  @override
  Future<Tenant> addTenantDocuments({
    required int tenantId,
    required List<Map<String, String>> documents,
    required String expectedTenantUpdatedAt,
    String? requestKey,
  }) async {
    addDocCalls++;
    if (requestKey != null) seenDocKeys.add(requestKey);
    final action = addDocCalls <= addDocScript.length
        ? addDocScript[addDocCalls - 1]
        : 'ok';

    if (action == 'timeout_before_commit') {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      throw TimeoutException('Upload timed out before commit');
    }

    final idx = serverTenants.indexWhere((t) => t.id == tenantId);
    final cur = serverTenants[idx];
    final updated = Tenant(
      id: cur.id,
      name: cur.name,
      phone: cur.phone,
      documents: [...cur.documents, ...documents],
      updatedAt: '2026-12-31T10:05:00Z',
    );
    serverTenants[idx] = updated;

    if (action == 'timeout_after_commit') {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return updated;
  }

  @override
  Future<List<RentPayment>> recordBatch(
    Lease lease,
    List<RentPayment> previous,
    List<RentPayment> batch,
  ) async {
    recordBatchCalls++;
    final key = batch.first.paymentKey ?? '';
    seenPaymentKeys.add(key);
    final action = recordBatchCalls <= paymentScript.length
        ? paymentScript[recordBatchCalls - 1]
        : 'ok';

    if (action == 'network_drop_after_commit') {
      _committedPaymentsByKey.putIfAbsent(key, () {
        paymentCommitCount++;
        final saved = [
          for (var i = 0; i < batch.length; i++)
            batch[i].copyWith(id: 500 + paymentCommitCount * 10 + i),
        ];
        serverPayments.addAll(saved);
        return saved;
      });
      throw Exception('SocketException: connection reset after server commit');
    }

    final saved = _committedPaymentsByKey.putIfAbsent(key, () {
      paymentCommitCount++;
      final created = [
        for (var i = 0; i < batch.length; i++)
          batch[i].copyWith(id: 500 + paymentCommitCount * 10 + i),
      ];
      serverPayments.addAll(created);
      return created;
    });
    return saved;
  }
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(
      EnvironmentConfig.resolve(
        appEnv: 'dev',
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'sb_publishable_test_key_1234567890',
      ),
    );
  });

  tearDown(() {
    AppConfig.setOverrideForTesting(null);
  });

  test(
    'Move-In with realistic 1.5 MB attachments reconciles from server metadata on timeout without re-uploading attachment bytes',
    () async {
      final api = _SimulatedSlowApi()..moveInScript = ['timeout_after_commit'];
      final store = DataStore()..activateForUser('1', 'admin');
      await store.clearAllForCurrentUser();

      final app = AppProvider(
        api: api,
        store: store,
        moveInTimeout: const Duration(milliseconds: 40),
        moveInRetryDelays: const [Duration(milliseconds: 10)],
      );
      await app.bindSession('1');

      final docs = [
        _fakeAttachment('doc-1', 'Aadhaar', 750),
        _fakeAttachment('doc-2', 'LeaseAgreement', 750),
      ];
      final statuses = <String>[];
      final res = await app.moveIn(
        Tenant(name: 'Ravi', phone: '+919876543210', documents: docs),
        Lease(
          tenantId: 0,
          flatId: 10,
          leaseStart: '2026-12-01',
          leaseEnd: '2027-11-30',
          monthlyRent: 10000,
        ),
        onStatusChanged: statuses.add,
      );

      expect(res.tenant.name, 'Ravi');
      expect(
        api.moveInCalls,
        1,
        reason: 'Must recover via lightweight server metadata without re-uploading 1.5 MB attachments',
      );
      expect(api.moveInCommitCount, 1);
      expect(statuses, contains('Saving tenant details...'));
      expect(statuses, contains('Checking whether your details were saved...'));
      expect(app.getFlat(10)?.status, 'occupied');

      await app.flushPersistence();
      app.dispose();
    },
  );

  test(
    'Slow 1.5 MB Move-In upload still in transit does NOT blindly re-upload, preserves durable key across browser refresh, and recovers cleanly',
    () async {
      final api = _SimulatedSlowApi()..moveInScript = ['timeout_before_commit'];
      final store1 = DataStore()..activateForUser('1', 'admin');
      await store1.clearAllForCurrentUser();

      final app1 = AppProvider(
        api: api,
        store: store1,
        moveInTimeout: const Duration(milliseconds: 40),
        moveInRetryDelays: const [Duration(milliseconds: 10)],
      );
      await app1.bindSession('1');

      final docs = [_fakeAttachment('doc-big', 'Passport', 1500)];
      final tenant = Tenant(
        name: 'Ananya',
        phone: '+919876543211',
        documents: docs,
      );
      final lease = Lease(
        tenantId: 0,
        flatId: 10,
        leaseStart: '2026-12-01',
        leaseEnd: '2027-11-30',
        monthlyRent: 12000,
      );

      CrudFailure? caught;
      try {
        await app1.moveIn(tenant, lease);
      } on CrudFailure catch (e) {
        caught = e;
      }
      expect(caught, isNotNull);
      expect(caught!.uncertainOutcome, isTrue);
      // Crucial: must NOT have blindly fired a second overlapping 1.5 MB upload!
      expect(api.moveInCalls, 1);
      final originalKey = api.seenMoveInKeys.single;

      // Simulate original upload finishing on server while client refreshed browser.
      api.commitMoveInOnServer(originalKey, tenant, lease);
      await app1.flushPersistence();
      app1.dispose();

      // Fresh DataStore & AppProvider (simulating full browser refresh).
      final store2 = DataStore()..activateForUser('1', 'admin');
      final app2 = AppProvider(
        api: api,
        store: store2,
        moveInTimeout: const Duration(milliseconds: 40),
        moveInRetryDelays: const [Duration(milliseconds: 10)],
      );
      await app2.bindSession('1');

      // Re-submitting after refresh reconciles server metadata FIRST (still 1 upload call!).
      final recovered = await app2.moveIn(tenant, lease);
      expect(recovered.tenant.name, 'Ananya');
      expect(api.moveInCalls, 1, reason: 'Post-refresh retry reconciled without re-uploading');
      expect(api.moveInCommitCount, 1);

      await app2.flushPersistence();
      app2.dispose();
    },
  );

  test(
    'Document upload (1 MB) reconciles metadata on timeout without re-upload and preserves durable requestKey across browser refresh',
    () async {
      final api = _SimulatedSlowApi();
      api.serverTenants.add(
        Tenant(
          id: 101,
          name: 'Meera',
          phone: '+919876543219',
          documents: const [],
          updatedAt: '2026-12-30T09:00:00Z',
        ),
      );

      // Scenario A: timeout BEFORE commit -> no blind 1 MB retry, key persisted across refresh.
      api.addDocScript = ['timeout_before_commit', 'ok'];
      final store1 = DataStore()..activateForUser('1', 'admin');
      await store1.clearAllForCurrentUser();
      final app1 = AppProvider(
        api: api,
        store: store1,
        moveInTimeout: const Duration(milliseconds: 40),
        moveInRetryDelays: const [Duration(milliseconds: 10)],
      );
      await app1.bindSession('1');

      final bigDoc = [_fakeAttachment('doc-1mb', 'Agreement', 1024)];
      CrudFailure? uploadErr;
      try {
        await app1.addTenantDocuments(101, bigDoc);
      } on CrudFailure catch (e) {
        uploadErr = e;
      }
      expect(uploadErr, isNotNull);
      expect(uploadErr!.uncertainOutcome, isTrue);
      expect(api.addDocCalls, 1, reason: 'Must not blindly re-upload 1 MB attachment on timeout');
      final firstDocKey = api.seenDocKeys.single;
      await app1.flushPersistence();
      app1.dispose();

      // Browser refresh -> fresh AppProvider retries upload -> reuses EXACT SAME key!
      final store2 = DataStore()..activateForUser('1', 'admin');
      final app2 = AppProvider(
        api: api,
        store: store2,
        moveInTimeout: const Duration(milliseconds: 40),
      );
      await app2.bindSession('1');
      final uploaded = await app2.addTenantDocuments(101, bigDoc);
      expect(uploaded.documents.length, 1);
      expect(api.seenDocKeys.length, 2);
      expect(
        api.seenDocKeys[1],
        equals(firstDocKey),
        reason: 'Durable document upload requestKey must survive browser refresh',
      );

      // Scenario B: timeout AFTER commit -> reconciled via metadata with zero re-upload!
      api.addDocCalls = 0;
      api.addDocScript = ['timeout_after_commit'];
      final secondDoc = [_fakeAttachment('doc-2mb', 'IDCard', 1024)];
      final recovered = await app2.addTenantDocuments(101, secondDoc);
      expect(recovered.documents.length, 2);
      expect(
        api.addDocCalls,
        1,
        reason: 'Committed attachment recovered via metadata without re-upload',
      );

      await app2.flushPersistence();
      app2.dispose();
    },
  );

  test(
    'Rent payment preserves durable paymentKey across connection loss and browser refresh without creating duplicates',
    () async {
      final api = _SimulatedSlowApi();
      api.serverTenants.add(
        Tenant(id: 101, name: 'Arun', phone: '+919876543210'),
      );
      api.serverLeases.add(
        Lease(
          id: 201,
          tenantId: 101,
          flatId: 10,
          leaseStart: '2026-11-01',
          leaseEnd: '2027-10-31',
          monthlyRent: 10000,
        ),
      );

      // Connection drops after server commit AND metadata reconcile fails (total offline).
      api.paymentScript = ['network_drop_after_commit'];
      final store1 = DataStore()..activateForUser('1', 'admin');
      await store1.clearAllForCurrentUser();
      final app1 = AppProvider(api: api, store: store1);
      await app1.bindSession('1');

      // Flip reads offline right when recordBatch fails so recovery cannot finish yet.
      api.failReads = false;
      final paymentAttempt1 = RentPayment(
        leaseId: 201,
        month: 11,
        year: 2026,
        amount: 10000,
        amountPaid: 10000,
        balance: 0,
        paymentDate: '2026-12-10',
        paymentMethod: 'UPI',
        paymentKey: 'orig_pmt_key_before_refresh_01',
      );

      // First test immediate reconciliation when reads succeed after network drop.
      final immediateRecovered = await app1.addPayment(paymentAttempt1);
      expect(immediateRecovered.id, isNotNull);
      expect(api.recordBatchCalls, 1);
      expect(api.paymentCommitCount, 1);

      // Now test total offline -> browser refresh -> UI passes a brand-new _requestKey!
      api.recordBatchCalls = 0;
      api.paymentScript = ['network_drop_after_commit'];
      final paymentDec1 = RentPayment(
        leaseId: 201,
        month: 12,
        year: 2026,
        amount: 10000,
        amountPaid: 10000,
        balance: 0,
        paymentDate: '2026-12-20',
        paymentMethod: 'Cash',
        paymentKey: 'orig_dec_key_before_refresh_02',
      );
      api.failReads = true;
      CrudFailure? payErr;
      try {
        await app1.addPayment(paymentDec1);
      } on CrudFailure catch (e) {
        payErr = e;
      }
      expect(payErr, isNotNull);
      expect(payErr!.uncertainOutcome, isTrue);
      expect(api.recordBatchCalls, 1);
      expect(api.paymentCommitCount, 2);
      await app1.flushPersistence();
      app1.dispose();

      // Simulate offline browser refresh (stale cache, server commit not yet
      // synced into app2), then connection returns before retry.
      final store2 = DataStore()..activateForUser('1', 'admin');
      final app2 = AppProvider(api: api, store: store2, retryDelays: const []);
      await app2.bindSession('1'); // failReads is still true -> offline/stale cache
      api.failReads = false;

      final paymentDecAfterRefresh = paymentDec1.copyWith(
        paymentKey: 'brand_new_ui_key_after_refresh_99',
      );
      final recoveredAfterRefresh = await app2.addPayment(
        paymentDecAfterRefresh,
      );
      expect(recoveredAfterRefresh.paymentKey, 'orig_dec_key_before_refresh_02');
      expect(
        api.recordBatchCalls,
        1,
        reason: 'Post-refresh retry must recover committed payment without calling recordBatch again',
      );
      expect(api.paymentCommitCount, 2);

      await app2.flushPersistence();
      app2.dispose();
    },
  );

  test(
    'Payment form recalculation after browser refresh never collides with earlier partial or advance-only pending keys',
    () async {
      final api = _SimulatedSlowApi();
      api.serverTenants.add(
        Tenant(id: 101, name: 'Arun', phone: '+919876543210'),
      );
      api.serverLeases.add(
        Lease(
          id: 201,
          tenantId: 101,
          flatId: 10,
          leaseStart: '2026-11-01',
          leaseEnd: '2027-10-31',
          monthlyRent: 10000,
        ),
      );

      final store1 = DataStore()..activateForUser('1', 'admin');
      await store1.clearAllForCurrentUser();
      final app1 = AppProvider(api: api, store: store1, retryDelays: const []);
      await app1.bindSession('1');

      // Partial payment #1 (₹4,000 of ₹10,000) commits on server, drops connection,
      // and reconciliation fails offline so pending key remains persisted.
      api.paymentScript = ['network_drop_after_commit'];
      api.failReads = true;
      await expectLater(
        app1.addPayment(
          RentPayment(
            leaseId: 201,
            month: 11,
            year: 2026,
            amount: 10000,
            amountPaid: 4000,
            balance: 6000,
            paymentDate: '2026-12-05',
            paymentMethod: 'UPI',
            paymentKey: 'partial_key_1',
          ),
        ),
        throwsA(isA<CrudFailure>().having((e) => e.uncertainOutcome, 'uncertainOutcome', isTrue)),
      );
      await app1.flushPersistence();
      app1.dispose();

      // Browser refreshes while online: loadAll() fetches partial payment #1 AND
      // prunes its confirmed pending key. Form recalculates remaining ₹6,000.
      api.failReads = false;
      api.paymentScript = ['ok'];
      final store2 = DataStore()..activateForUser('1', 'admin');
      final app2 = AppProvider(api: api, store: store2, retryDelays: const []);
      await app2.bindSession('1');

      // User enters a SECOND partial payment of the SAME ₹4,000 cash amount
      // (form recalculated amount: 6000, balance: 2000).
      final partial2 = await app2.addPayment(
        RentPayment(
          leaseId: 201,
          month: 11,
          year: 2026,
          amount: 6000,
          amountPaid: 4000,
          balance: 2000,
          paymentDate: '2026-12-05',
          paymentMethod: 'UPI',
          paymentKey: 'partial_key_2',
        ),
      );
      expect(partial2.paymentKey, 'partial_key_2');
      expect(api.paymentCommitCount, 2);

      // Settle remaining ₹2,000 so Nov 2026 is settled, then test Advance-Only
      // payment committed on server + browser refresh + intentional 2nd identical advance.
      await app2.addPayment(
        RentPayment(
          leaseId: 201,
          month: 11,
          year: 2026,
          amount: 2000,
          amountPaid: 2000,
          balance: 0,
          paymentDate: '2026-12-05',
          paymentMethod: 'UPI',
          paymentKey: 'partial_key_3',
        ),
      );

      api.recordBatchCalls = 0;
      api.paymentScript = ['network_drop_after_commit'];
      api.failReads = true;
      await expectLater(
        app2.addPayment(
          RentPayment(
            leaseId: 201,
            month: 11,
            year: 2026,
            amount: 0,
            amountPaid: 5000,
            advanceCredit: 5000,
            balance: 0,
            paymentDate: '2026-12-05',
            paymentMethod: 'Cash',
            paymentKey: 'adv_only_key_1',
          ),
        ),
        throwsA(isA<CrudFailure>().having((e) => e.uncertainOutcome, 'uncertainOutcome', isTrue)),
      );
      await app2.flushPersistence();
      app2.dispose();

      // Browser refreshes online -> loadAll() confirms adv_only_key_1 and prunes it.
      api.failReads = false;
      api.paymentScript = ['ok'];
      final store3 = DataStore()..activateForUser('1', 'admin');
      final app3 = AppProvider(api: api, store: store3, retryDelays: const []);
      await app3.bindSession('1');

      // User intentionally records a SECOND ₹5,000 advance-only payment on same day.
      final adv2 = await app3.addPayment(
        RentPayment(
          leaseId: 201,
          month: 11,
          year: 2026,
          amount: 0,
          amountPaid: 5000,
          advanceCredit: 5000,
          balance: 0,
          paymentDate: '2026-12-05',
          paymentMethod: 'Cash',
          paymentKey: 'adv_only_key_2',
        ),
      );
      expect(
        adv2.paymentKey,
        'adv_only_key_2',
        reason: 'Confirmed advance-only key must be pruned on sync so an intentional second advance is not swallowed',
      );
      expect(api.paymentCommitCount, 5);

      await app3.flushPersistence();
      app3.dispose();
    },
  );

  test(
    'Multi-entry pending storage preserves multiple unresolved Move-Ins, Doc Uploads, and Payments without overwriting earlier keys',
    () async {
      final api = _SimulatedSlowApi();
      api.serverTenants.addAll([
        Tenant(
          id: 301,
          name: 'Existing A',
          phone: '+919800000001',
          updatedAt: '2026-12-30T08:00:00Z',
        ),
        Tenant(
          id: 302,
          name: 'Existing B',
          phone: '+919800000002',
          updatedAt: '2026-12-30T08:00:00Z',
        ),
      ]);
      api.serverLeases.addAll([
        Lease(
          id: 401,
          tenantId: 301,
          flatId: 90,
          leaseStart: '2026-11-01',
          leaseEnd: '2027-10-31',
          monthlyRent: 8000,
        ),
        Lease(
          id: 402,
          tenantId: 302,
          flatId: 91,
          leaseStart: '2026-11-01',
          leaseEnd: '2027-10-31',
          monthlyRent: 9000,
        ),
      ]);

      final store = DataStore()..activateForUser('1', 'admin');
      await store.clearAllForCurrentUser();
      final app = AppProvider(
        api: api,
        store: store,
        retryDelays: const [],
        moveInTimeout: const Duration(milliseconds: 40),
        moveInRetryDelays: const [],
      );
      await app.bindSession('1');

      // 1) Two unresolved Move-Ins on Flat 10 & Flat 11 simultaneously.
      api.moveInScript = [
        'timeout_before_commit',
        'timeout_before_commit',
        'ok',
        'ok',
      ];
      final tenant1 = Tenant(
        name: 'MoveIn One',
        phone: '+919876500001',
        documents: [
          {'name': 'ID', 'fileName': 'id1.pdf', 'data': 'B' * (200 * 1024)},
        ],
      );
      final lease1 = Lease(
        tenantId: 0,
        flatId: 10,
        leaseStart: '2026-12-01',
        leaseEnd: '2027-11-30',
        monthlyRent: 10000,
      );
      final tenant2 = Tenant(
        name: 'MoveIn Two',
        phone: '+919876500002',
        documents: [
          {'name': 'ID', 'fileName': 'id2.pdf', 'data': 'C' * (200 * 1024)},
        ],
      );
      final lease2 = Lease(
        tenantId: 0,
        flatId: 11,
        leaseStart: '2026-12-01',
        leaseEnd: '2027-11-30',
        monthlyRent: 11000,
      );

      await expectLater(app.moveIn(tenant1, lease1), throwsA(isA<CrudFailure>()));
      await expectLater(app.moveIn(tenant2, lease2), throwsA(isA<CrudFailure>()));
      final keyMoveIn1 = api.seenMoveInKeys[0];
      final keyMoveIn2 = api.seenMoveInKeys[1];
      expect(keyMoveIn1, isNot(equals(keyMoveIn2)));

      // Resolve Flat 11 FIRST — must clear ONLY Flat 11's key, keeping Flat 10's key!
      await app.moveIn(tenant2, lease2);
      expect(api.seenMoveInKeys[2], equals(keyMoveIn2));

      // Now resolve Flat 10 — must STILL reuse its original keyMoveIn1!
      await app.moveIn(tenant1, lease1);
      expect(api.seenMoveInKeys[3], equals(keyMoveIn1));

      // 2) Two unresolved Doc Uploads on Tenant 301 & Tenant 302 simultaneously.
      api.addDocScript = [
        'timeout_before_commit',
        'timeout_before_commit',
        'ok',
        'ok',
      ];
      final docA = [
        {'name': 'Proof', 'fileName': 'a.pdf', 'data': 'D' * (128 * 1024)},
      ];
      final docB = [
        {'name': 'Proof', 'fileName': 'b.pdf', 'data': 'E' * (128 * 1024)},
      ];
      await expectLater(app.addTenantDocuments(301, docA), throwsA(isA<CrudFailure>()));
      await expectLater(app.addTenantDocuments(302, docB), throwsA(isA<CrudFailure>()));
      final keyDocA = api.seenDocKeys[0];
      final keyDocB = api.seenDocKeys[1];
      expect(keyDocA, isNot(equals(keyDocB)));

      // Resolve Tenant 302 first -> Tenant 301's original keyDocA must still survive!
      await app.addTenantDocuments(302, docB);
      expect(api.seenDocKeys[2], equals(keyDocB));
      await app.addTenantDocuments(301, docA);
      expect(api.seenDocKeys[3], equals(keyDocA));

      // 3) Two unresolved Payments on Lease 401 & Lease 402 simultaneously.
      api.paymentScript = ['network_drop_after_commit', 'network_drop_after_commit'];
      api.failReads = true;
      final pay401 = RentPayment(
        leaseId: 401,
        month: 11,
        year: 2026,
        amount: 8000,
        amountPaid: 8000,
        balance: 0,
        paymentDate: '2026-12-01',
        paymentMethod: 'Cash',
        paymentKey: 'multi_pay_401',
      );
      final pay402 = RentPayment(
        leaseId: 402,
        month: 11,
        year: 2026,
        amount: 9000,
        amountPaid: 9000,
        balance: 0,
        paymentDate: '2026-12-01',
        paymentMethod: 'UPI',
        paymentKey: 'multi_pay_402',
      );
      await expectLater(app.addPayment(pay401), throwsA(isA<CrudFailure>()));
      await expectLater(app.addPayment(pay402), throwsA(isA<CrudFailure>()));

      // Reconnect -> resolve Lease 402 first -> Lease 401's key must STILL survive!
      api.failReads = false;
      final rec402 = await app.addPayment(pay402.copyWith(paymentKey: 'fresh_402'));
      expect(rec402.paymentKey, 'multi_pay_402');
      final rec401 = await app.addPayment(pay401.copyWith(paymentKey: 'fresh_401'));
      expect(rec401.paymentKey, 'multi_pay_401');

      await app.flushPersistence();
      app.dispose();
    },
  );

  test(
    'Pending request storage is strictly isolated across account switches',
    () async {
      final store = DataStore()..activateForUser('1', 'alice');
      await store.clearAllForCurrentUser();
      await store.savePendingMoveIn('fp_move_1', 'key_alice_move', docIds: ['doc_alice_0']);
      await store.savePendingDocUpload('fp_doc_1', 'key_alice_doc', docIds: ['doc_alice_1']);
      await store.savePendingPaymentKeys('fp_pay_1', ['key_alice_pay']);

      // Switch to Account 2 (Bob): must NOT see Alice's pending keys.
      store.activateForUser('2', 'bob');
      expect(await store.getPendingMoveIn('fp_move_1'), isNull);
      expect(await store.getPendingDocUpload('fp_doc_1'), isNull);
      expect(await store.getPendingPaymentKeys('fp_pay_1'), isNull);

      // Bob saves and clears his own keys — must NOT affect Alice!
      await store.savePendingMoveIn('fp_move_1', 'key_bob_move', docIds: ['doc_bob_0']);
      await store.clearPendingMoveInKey();
      await store.clearPendingDocUploadKey();
      await store.clearPendingPaymentKeys();

      // Switch back to Alice: all of Alice's keys and docIds must be intact!
      store.activateForUser('1', 'alice');
      final aliceMove = await store.getPendingMoveIn('fp_move_1');
      expect(aliceMove?.key, 'key_alice_move');
      expect(aliceMove?.docIds, ['doc_alice_0']);
      final aliceDoc = await store.getPendingDocUpload('fp_doc_1');
      expect(aliceDoc?.key, 'key_alice_doc');
      expect(aliceDoc?.docIds, ['doc_alice_1']);
      expect(await store.getPendingPaymentKeys('fp_pay_1'), ['key_alice_pay']);
    },
  );

  test(
    'Identical-looking documents and identical-looking Move-Ins from another device NEVER falsely match reconciliation',
    () async {
      final api = _SimulatedSlowApi();
      api.serverTenants.add(
        Tenant(
          id: 501,
          name: 'Priya',
          phone: '+919876540000',
          documents: const [],
          updatedAt: '2026-12-30T08:00:00Z',
        ),
      );
      final store = DataStore()..activateForUser('1', 'admin');
      await store.clearAllForCurrentUser();
      final app = AppProvider(
        api: api,
        store: store,
        retryDelays: const [],
        moveInTimeout: const Duration(milliseconds: 40),
        moveInRetryDelays: const [],
      );
      await app.bindSession('1');

      // --- Part 1: Identical-looking document uploaded by another device ---
      // Another device commits {name: 'ID Proof', fileName: 'id.pdf'} with its own ID
      // while our upload times out BEFORE committing.
      api.addDocScript = ['timeout_before_commit'];
      api.serverTenants[0] = Tenant(
        id: 501,
        name: 'Priya',
        phone: '+919876540000',
        updatedAt: '2026-12-30T08:05:00Z',
        documents: [
          {
            'id': 'doc_other_device_999',
            'name': 'ID Proof',
            'fileName': 'id.pdf',
            'mimeType': 'application/pdf',
            'data': 'Z' * 1024,
          },
        ],
      );

      final ourDoc = [
        {
          // No pre-assigned id — AppProvider assigns unique doc_<key>_0
          'name': 'ID Proof',
          'fileName': 'id.pdf',
          'mimeType': 'application/pdf',
          'data': 'Z' * 1024,
        },
      ];
      await expectLater(
        app.addTenantDocuments(501, ourDoc),
        throwsA(
          isA<CrudFailure>().having((e) => e.uncertainOutcome, 'uncertainOutcome', isTrue),
        ),
        reason: 'Must NOT falsely match another device document with identical name/fileName/size',
      );

      // --- Part 2: Identical-looking Move-In committed by another device on Flat 10 ---
      api.moveInScript = ['timeout_before_commit'];
      final ourTenant = Tenant(
        name: 'Same Name',
        phone: '+919876543210',
        documents: [
          {
            'name': 'Aadhaar',
            'fileName': 'aadhaar.pdf',
            'mimeType': 'application/pdf',
            'data': 'M' * (128 * 1024),
          },
        ],
      );
      final ourLease = Lease(
        tenantId: 0,
        flatId: 10,
        leaseStart: '2026-12-01',
        leaseEnd: '2027-11-30',
        monthlyRent: 10000,
      );
      // Another device commits an identical-looking tenant + attachment with a different doc ID!
      api.commitMoveInOnServer(
        'other_device_move_in_key',
        Tenant(
          name: 'Same Name',
          phone: '+919876543210',
          documents: [
            {
              'id': 'doc_other_device_777',
              'name': 'Aadhaar',
              'fileName': 'aadhaar.pdf',
              'mimeType': 'application/pdf',
              'data': 'M' * (128 * 1024),
            },
          ],
        ),
        ourLease,
      );

      await expectLater(
        app.moveIn(ourTenant, ourLease),
        throwsA(
          isA<CrudFailure>()
              .having((e) => e.uncertainOutcome, 'uncertainOutcome', isFalse)
              .having((e) => e.message, 'message', contains('already occupied')),
        ),
        reason: 'Must NOT falsely match another device Move-In with identical tenant details and filename',
      );

      await app.flushPersistence();
      app.dispose();
    },
  );

  test(
    'Rapid concurrent Move-In submissions are blocked by in-flight guard and definitive rejections set uncertainOutcome=false',
    () async {
      final api = _SimulatedSlowApi()..moveInScript = ['hang'];
      final store = DataStore()..activateForUser('1', 'admin');
      await store.clearAllForCurrentUser();

      final app = AppProvider(
        api: api,
        store: store,
        moveInTimeout: const Duration(milliseconds: 300),
        moveInRetryDelays: const [],
      );
      await app.bindSession('1');

      final tenant = Tenant(name: 'Kiran', phone: '+919876543212');
      final lease = Lease(
        tenantId: 0,
        flatId: 10,
        leaseStart: '2026-12-01',
        leaseEnd: '2027-11-30',
        monthlyRent: 11000,
      );

      final first = app.moveIn(tenant, lease);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      CrudFailure? concurrentErr;
      try {
        await app.moveIn(tenant, lease);
      } on CrudFailure catch (e) {
        concurrentErr = e;
      }
      expect(concurrentErr, isNotNull);
      expect(concurrentErr!.message, contains('already in progress'));
      expect(api.moveInCalls, 1);

      await first;

      // Definitive rejection sets uncertainOutcome = false and does not retry.
      api.moveInScript = ['definite_reject'];
      api.moveInCalls = 0;
      CrudFailure? defErr;
      try {
        await app.moveIn(
          Tenant(name: 'Second', phone: '+919876543213'),
          Lease(
            tenantId: 0,
            flatId: 99,
            leaseStart: '2026-12-01',
            leaseEnd: '2027-11-30',
            monthlyRent: 11000,
          ),
        );
      } on CrudFailure catch (e) {
        defErr = e;
      }
      expect(defErr, isNotNull);
      expect(defErr!.uncertainOutcome, isFalse);
      expect(api.moveInCalls, 1);

      await app.flushPersistence();
      app.dispose();
    },
  );
}
