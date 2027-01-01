import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/models/flat_model.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/services/api_service.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/theme.dart';
import 'package:flat_rent_manager/widgets/document_attachments.dart';

class _OnDemandDocApi extends ApiService {
  int getDocCalls = 0;
  int getTenantsCalls = 0;
  int addDocCalls = 0;
  int deleteDocCalls = 0;
  bool failNextDocFetch = false;
  bool notFoundNextDocFetch = false;
  bool dropFirstAddResponse = false;
  final List<String?> seenAddRequestKeys = [];
  final Map<String, Tenant> _uploadLedger = {};
  Completer<Map<String, String>>? gate;

  final String samplePngBase64 = base64Encode(const [
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
    0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
    0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
    0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
    0x42, 0x60, 0x82,
  ]);

  List<Tenant> tenants = [
    Tenant(
      id: 1,
      name: 'Tenant One',
      phone: '+919876543210',
      updatedAt: '2026-12-23T10:00:00.000000+00:00',
      documents: const [
        {
          'id': 'doc_1_abc123',
          'name': 'Aadhaar Scan',
          'fileName': 'aadhaar.png',
          'type': 'image',
          'mime': 'image/png',
          'size': '67',
          'hasData': 'true',
        },
      ],
    ),
  ];

  @override
  Future<List<Building>> getBuildings() async => [Building(id: 1, buildingName: 'B1')];

  @override
  Future<List<Flat>> getFlats({int? buildingId}) async =>
      [Flat(id: 1, buildingId: 1, flatNumber: '101', monthlyRent: 10000, status: 'occupied')];

  @override
  Future<List<Tenant>> getTenants() async {
    getTenantsCalls++;
    return List<Tenant>.from(tenants);
  }

  @override
  Future<List<Lease>> getLeases() async => const [];

  @override
  Future<List<RentPayment>> getPayments({
    int? month,
    int? year,
    int? buildingId,
    String? status,
    int? leaseId,
  }) async =>
      const [];

  @override
  Future<Map<String, String>> getTenantDocument({
    required int tenantId,
    String? docId,
    int? docIndex,
  }) async {
    getDocCalls++;
    if (gate != null) return gate!.future;
    if (notFoundNextDocFetch) {
      notFoundNextDocFetch = false;
      throw const PostgrestException(message: 'Document not found', code: 'P0002');
    }
    if (failNextDocFetch) {
      failNextDocFetch = false;
      throw Exception('Network error');
    }
    return {
      'id': docId ?? 'doc_1_abc123',
      'name': 'Aadhaar Scan',
      'fileName': 'aadhaar.png',
      'type': 'image',
      'mime': 'image/png',
      'size': '67',
      'hasData': 'true',
      'data': samplePngBase64,
    };
  }

  @override
  Future<Tenant> addTenantDocuments({
    required int tenantId,
    required List<Map<String, String>> documents,
    required String expectedTenantUpdatedAt,
    String? requestKey,
  }) async {
    addDocCalls++;
    seenAddRequestKeys.add(requestKey);
    if (requestKey != null && _uploadLedger.containsKey(requestKey)) {
      return _uploadLedger[requestKey]!;
    }
    final updated = Tenant(
      id: tenantId,
      name: 'Tenant One',
      phone: '+919876543210',
      updatedAt: '2026-12-23T10:01:00.000000+00:00',
      documents: [
        ...tenants.first.documents,
        {
          'id': (documents.first['id'] ?? '').trim().isNotEmpty
              ? documents.first['id']!
              : 'doc_2_newdoc',
          'name': documents.first['name'] ?? 'New',
          'fileName': documents.first['fileName'] ?? 'new.pdf',
          'type': 'pdf',
          'mime': 'application/pdf',
          'size': '120',
          'hasData': 'true',
        },
      ],
    );
    tenants = [updated];
    if (requestKey != null) {
      _uploadLedger[requestKey] = updated;
    }
    if (dropFirstAddResponse) {
      dropFirstAddResponse = false;
      throw Exception('SocketException: connection reset after commit');
    }
    return updated;
  }

  @override
  Future<Tenant> deleteTenantDocument({
    required int tenantId,
    String? docId,
    int? docIndex,
    required String expectedTenantUpdatedAt,
  }) async {
    deleteDocCalls++;
    final updated = Tenant(
      id: tenantId,
      name: 'Tenant One',
      phone: '+919876543210',
      updatedAt: '2026-12-23T10:02:00.000000+00:00',
      documents: tenants.first.documents.where((d) => d['id'] != docId).toList(),
    );
    tenants = [updated];
    return updated;
  }
}

void main() {
  setUp(() async {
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
    final store = DataStore();
    store.activateForUser('doc-user', 'doc-user');
    await store.clearAllForCurrentUser();
  });

  tearDown(() => AppConfig.setOverrideForTesting(null));

  test('loadTenantDocument deduplicates simultaneous requests, caches within session, and clears on logout/account switch', () async {
    final api = _OnDemandDocApi();
    final app = AppProvider(api: api, retryDelays: const []);
    addTearDown(app.dispose);
    await app.bindSession('doc-user');

    final metaDoc = app.tenants.first.documents.first;
    expect(metaDoc['data'], isNull);

    // Concurrent calls for the same document share 1 in-flight network request.
    api.gate = Completer<Map<String, String>>();
    final f1 = app.loadTenantDocument(1, metaDoc, docIndex: 0);
    final f2 = app.loadTenantDocument(1, metaDoc, docIndex: 0);
    expect(api.getDocCalls, 1);
    api.gate!.complete({
      ...metaDoc,
      'data': api.samplePngBase64,
    });
    api.gate = null;

    final r1 = await f1;
    final r2 = await f2;
    expect(r1['data'], api.samplePngBase64);
    expect(r2['data'], api.samplePngBase64);

    // Subsequent call served from bounded memory cache (still 1 API call).
    final r3 = await app.loadTenantDocument(1, metaDoc, docIndex: 0);
    expect(r3['data'], api.samplePngBase64);
    expect(api.getDocCalls, 1);

    // Logout clears sensitive document cache; re-binding fetches fresh.
    app.unbindSession();
    await app.bindSession('doc-user');
    await app.loadTenantDocument(1, metaDoc, docIndex: 0);
    expect(api.getDocCalls, 2);
  });

  test('stale async document response is discarded when account switches mid-fetch', () async {
    final api = _OnDemandDocApi();
    final app = AppProvider(api: api, retryDelays: const []);
    addTearDown(app.dispose);
    await app.bindSession('acct-A');

    final metaDoc = app.tenants.first.documents.first;
    api.gate = Completer<Map<String, String>>();
    final pending = app.loadTenantDocument(1, metaDoc, docIndex: 0);

    // Switch account before document fetch finishes.
    final switchFuture = app.bindSession('acct-B');
    api.gate!.complete({...metaDoc, 'data': api.samplePngBase64});
    api.gate = null;

    await expectLater(
      pending,
      throwsA(isA<CrudFailure>().having((e) => e.message, 'message', contains('Session changed'))),
    );
    await switchFuture;
  });

  test('DataStore strips base64 data when persisting live-mode tenant cache', () async {
    final store = DataStore();
    store.activateForUser('cache-strip', 'cache-strip');
    await store.clearAllForCurrentUser();

    final bigData = base64Encode(List<int>.filled(4096, 42));
    await store.saveAllFromApi(
      const [],
      const [],
      [
        Tenant(
          id: 1,
          name: 'Cached Tenant',
          phone: '+919876543210',
          documents: [
            {
              'id': 'doc_1',
              'name': 'Big PDF',
              'fileName': 'big.pdf',
              'type': 'pdf',
              'mime': 'application/pdf',
              'data': bigData,
            },
          ],
        ),
      ],
      const [],
      const [],
    );

    // Reload from SharedPreferences: data must be stripped, metadata preserved.
    store.activateForUser('cache-strip', 'cache-strip');
    final reloaded = (await store.getTenants()).single;
    expect(reloaded.documents.single['name'], 'Big PDF');
    expect(reloaded.documents.single['size'], '4096');
    expect(reloaded.documents.single['hasData'], 'true');
    expect(reloaded.documents.single['data'], isNull);
  });

  test('addTenantDocuments and deleteTenantDocument use dedicated RPCs and evict cache', () async {
    final api = _OnDemandDocApi();
    final app = AppProvider(api: api, retryDelays: const []);
    addTearDown(app.dispose);
    await app.bindSession('doc-user');

    await app.addTenantDocuments(1, [
      {
        'name': 'Agreement',
        'fileName': 'agree.pdf',
        'type': 'pdf',
        'mime': 'application/pdf',
        'data': api.samplePngBase64,
      },
    ]);
    expect(api.addDocCalls, 1);
    expect(app.getTenant(1)!.documents.length, 2);

    await app.deleteTenantDocument(1, app.getTenant(1)!.documents.first);
    expect(api.deleteDocCalls, 1);
    expect(app.getTenant(1)!.documents.length, 1);
  });

  testWidgets('DocumentViewer loads on demand, shows error + Retry on failure, and recovers on Retry',
      (tester) async {
    final api = _OnDemandDocApi()..failNextDocFetch = true;
    final app = AppProvider(api: api, retryDelays: const []);
    addTearDown(app.dispose);
    await app.bindSession('doc-user');

    final metaDoc = app.tenants.first.documents.first;
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: app,
        child: MaterialApp(
          theme: AppTheme.theme,
          home: DocumentViewer(doc: metaDoc, tenantId: 1, docIndex: 0),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // First attempt failed -> Retry button visible.
    expect(find.text('Retry'), findsOneWidget);
    expect(api.getDocCalls, 1);

    // Tap Retry -> succeeds and renders image without error.
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsNothing);
    expect(find.byType(Image), findsOneWidget);
    expect(api.getDocCalls, 2);
  });

  test('loadAll invalidates cached document bytes when authoritative tenant updatedAt changes', () async {
    final api = _OnDemandDocApi();
    final app = AppProvider(api: api, retryDelays: const []);
    addTearDown(app.dispose);
    await app.bindSession('doc-user');

    final metaDoc = app.tenants.first.documents.first;
    await app.loadTenantDocument(1, metaDoc, docIndex: 0);
    expect(api.getDocCalls, 1);

    // Still cached when updatedAt is unchanged.
    await app.loadAll();
    await app.loadTenantDocument(1, metaDoc, docIndex: 0);
    expect(api.getDocCalls, 1);

    // Another device updates the tenant (newer updatedAt) -> cache must invalidate!
    api.tenants = [
      Tenant(
        id: 1,
        name: 'Tenant One',
        phone: '+919876543210',
        updatedAt: '2026-12-23T11:00:00.000000+00:00',
        documents: api.tenants.first.documents,
      ),
    ];
    await app.loadAll();
    await app.loadTenantDocument(1, metaDoc, docIndex: 0);
    expect(api.getDocCalls, 2);
  });

  test('addTenantDocuments recovers lost response after commit using same requestKey without duplicates', () async {
    final api = _OnDemandDocApi()..dropFirstAddResponse = true;
    final app = AppProvider(
      api: api,
      retryDelays: const [],
      moveInRetryDelays: const [Duration.zero],
    );
    addTearDown(app.dispose);
    await app.bindSession('doc-user');

    final saved = await app.addTenantDocuments(1, [
      {
        'name': 'Lease Copy',
        'fileName': 'lease.pdf',
        'type': 'pdf',
        'mime': 'application/pdf',
        'data': api.samplePngBase64,
      },
    ]);

    // Server-first metadata reconciliation recovers the committed attachment
    // in a single upload call without re-uploading attachment bytes.
    expect(api.addDocCalls, 1);
    expect(api.seenAddRequestKeys.length, 1);
    expect(api.seenAddRequestKeys[0], isNotNull);
    expect(
      saved.documents.length,
      2,
      reason: 'Reconciliation must recover without creating duplicate attachment',
    );
  });

  test('loadTenantDocument refreshes metadata when server reports P0002 stale document ID', () async {
    final api = _OnDemandDocApi()..notFoundNextDocFetch = true;
    final app = AppProvider(api: api, retryDelays: const []);
    addTearDown(app.dispose);
    await app.bindSession('doc-user');

    final beforeSyncCalls = api.getTenantsCalls;
    final metaDoc = app.tenants.first.documents.first;
    await expectLater(
      app.loadTenantDocument(1, metaDoc, docIndex: 0),
      throwsA(isA<CrudFailure>().having((e) => e.message, 'message', contains('Refreshing list'))),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(api.getTenantsCalls, greaterThan(beforeSyncCalls));
  });

  testWidgets('open DocumentViewer clears document and closes automatically on logout/account switch',
      (tester) async {
    final api = _OnDemandDocApi();
    final app = AppProvider(api: api, retryDelays: const []);
    addTearDown(app.dispose);
    await app.bindSession('acct-A');

    final metaDoc = app.tenants.first.documents.first;
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: app,
        child: MaterialApp(
          theme: AppTheme.theme,
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () => DocumentViewer.open(ctx, metaDoc, tenantId: 1, docIndex: 0),
                child: const Text('Open Doc'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Doc'));
    await tester.pumpAndSettle();
    expect(find.byType(DocumentViewer), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);

    // Logout while viewer is open -> viewer must clear bytes and pop automatically.
    app.unbindSession();
    await tester.pumpAndSettle();
    expect(find.byType(DocumentViewer), findsNothing);
    expect(find.text('Open Doc'), findsOneWidget);
  });
}
