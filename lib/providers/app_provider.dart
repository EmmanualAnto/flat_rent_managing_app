import 'dart:async';
import 'dart:collection';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../app_config.dart';
import '../demo_data.dart' as demo;
import '../models/flat_model.dart';
import '../services/api_service.dart';
import '../services/data_store.dart';
import '../supabase_config.dart';
import '../utils/error_mapper.dart';
import '../utils/rent_calculator.dart';

class PaymentReview extends CrudFailure {
  const PaymentReview()
    : super(
        'Payment details changed. Review the refreshed balance before continuing.',
      );
}

class CrudFailure implements Exception {
  final String message;

  /// True when a write timed out or lost connection after submission and may
  /// already have committed on the server (never report as a definite failure).
  final bool uncertainOutcome;

  const CrudFailure(this.message, {this.uncertainOutcome = false});

  @override
  String toString() => message;
}

class DeletionCheck {
  final bool allowed;
  final String? reason;
  final int flatCount;
  final int occupiedCount;
  final int leaseCount;
  final int paymentCount;
  final bool hasActiveLease;

  const DeletionCheck({
    required this.allowed,
    this.reason,
    this.flatCount = 0,
    this.occupiedCount = 0,
    this.leaseCount = 0,
    this.paymentCount = 0,
    this.hasActiveLease = false,
  });
}

class AppProvider extends ChangeNotifier {
  final ApiService _api;
  final DataStore _store;

  /// Delays between automatic retries of the initial live fetch.
  final List<Duration> retryDelays;

  /// Per-attempt timeout for `move_in_tenant` RPC calls.
  final Duration moveInTimeout;

  /// Bounded automatic retry delays for transient/ambiguous `move_in_tenant`
  /// failures using the exact same idempotency key (capped to 1 fast retry so
  /// prolonged outages give timely feedback instead of stalling indefinitely).
  final List<Duration> moveInRetryDelays;

  AppProvider({
    ApiService? api,
    DataStore? store,
    this.retryDelays = const [
      Duration(milliseconds: 400),
      Duration(milliseconds: 1200),
    ],
    this.moveInTimeout = const Duration(seconds: 15),
    this.moveInRetryDelays = const [Duration(milliseconds: 400)],
  }) : _api = api ?? ApiService(),
       _store = store ?? DataStore();

  /// Incremented whenever the bound session changes so that responses that
  /// belong to a previous session are never applied.
  int _sessionGen = 0;
  bool _reloadQueued = false;

  /// True once an authenticated server fetch has been applied for the bound
  /// session. Local cache (missing, empty or populated) never sets it, so an
  /// unverified empty state is never treated as a completed initial load.
  bool _serverVerified = false;

  /// Counts real data mutations (not period refreshes). A server snapshot is
  /// only discarded when the user changed data while it was in flight.
  int _dataWrites = 0;

  /// Whether the first authenticated server synchronization has completed.
  bool get serverVerified => _serverVerified;

  bool _loading = true;
  bool _movingIn = false;

  /// Scales timeout cleanly for larger Base64 document uploads on slow mobile
  /// uplinks without altering fast unit-test timeouts (< 5 s).
  Duration _effectiveUploadTimeout(
    Duration base,
    List<Map<String, String>> docs,
  ) {
    if (base < const Duration(seconds: 5)) return base;
    var totalChars = 0;
    for (final d in docs) {
      totalChars += (d['data'] ?? '').length;
    }
    if (totalChars == 0) return base;
    final extraSeconds = ((totalChars / (512 * 1024)).ceil() * 10).clamp(0, 30);
    return base + Duration(seconds: extraSeconds);
  }

  int _documentsPayloadKB(List<Map<String, String>> docs) {
    var totalChars = 0;
    for (final d in docs) {
      totalChars += (d['data'] ?? '').length;
    }
    return (totalChars / 1024).ceil();
  }
  bool _refreshing = false;
  bool _isOnline = true;
  bool _hydrated = false;
  bool _disposed = false;
  int _writeVersion = 0;
  String? _sessionKey;
  Future<void>? _loadFuture;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  List<Building> _buildings = [];
  List<Flat> _flats = [];
  List<Tenant> _tenants = [];
  List<Lease> _leases = [];
  List<RentPayment> _payments = [];
  List<dynamic> _dueSummary = [];
  Map<String, dynamic> _occupancy = {};
  List<Map<String, dynamic>> _amenitiesCatalog = [];
  String? _error;

  // Fast lookups, rebuilt whenever the collections change.
  int _dataVersion = 0;
  int get dataVersion => _dataVersion;
  final Map<int, Building> _buildingById = {};
  final Map<int, Flat> _flatById = {};
  final Map<int, List<Flat>> _flatsByBuilding = {};
  final Map<int, Tenant> _tenantById = {};
  final Map<int, Lease> _leaseById = {};
  final Map<int, Lease> _activeLeaseByFlat = {};
  final Map<int, List<Lease>> _leasesByFlat = {};
  final Map<int, List<Lease>> _leasesByTenant = {};
  final Map<int, List<RentPayment>> _paymentsByLease = {};

  // Version-scoped derived financial caches (invalidated in _reindex() and on
  // IST billing-month/year rollover).
  @visibleForTesting
  DateTime Function()? clockOverrideForTesting;

  String _cachePeriodKey = '';
  int _occupiedFlatsCount = 0;
  int _vacantFlatsCount = 0;
  double _totalMonthlyRentCache = 0;
  final Map<int, ({double pendingRent, double advanceAmount})> _leaseDuesCache =
      {};
  RentCollectionProgress? _portfolioProgressCache;
  final Map<int, RentCollectionProgress> _buildingProgressCache = {};

  String _currentPeriodKey() {
    final now = clockOverrideForTesting != null
        ? clockOverrideForTesting!()
        : indiaNow();
    return '${now.year}-${now.month}';
  }

  void _ensureFreshBillingPeriod() {
    final key = _currentPeriodKey();
    if (_cachePeriodKey == key) return;
    _cachePeriodKey = key;
    _leaseDuesCache.clear();
    _portfolioProgressCache = null;
    _buildingProgressCache.clear();
  }

  // Bounded, account-isolated on-demand document cache (cleared on logout / account switch).
  static const int _maxCachedDocs = 8;
  static const int _maxCachedDocChars = 16 * 1024 * 1024; // ~12 MB decoded
  final LinkedHashMap<String, Map<String, String>> _docCache = LinkedHashMap();
  int _docCacheChars = 0;
  final Map<String, Future<Map<String, String>>> _docInFlight = {};

  void _clearDocumentCache() {
    _docCache.clear();
    _docCacheChars = 0;
    _docInFlight.clear();
  }

  void _evictTenantDocumentCache(int tenantId, {String? docId}) {
    final prefix = '$tenantId:';
    final keysToRemove = _docCache.keys.where((k) {
      if (!k.startsWith(prefix)) return false;
      return docId == null || k == '$prefix$docId';
    }).toList();
    for (final k in keysToRemove) {
      final removed = _docCache.remove(k);
      _docCacheChars -= (removed?['data']?.length ?? 0);
    }
    if (_docCacheChars < 0) _docCacheChars = 0;
  }

  void _putDocumentCache(String key, Map<String, String> doc) {
    final existing = _docCache.remove(key);
    if (existing != null) {
      _docCacheChars -= (existing['data']?.length ?? 0);
    }
    final len = doc['data']?.length ?? 0;
    if (len > _maxCachedDocChars) return;
    _docCache[key] = Map<String, String>.from(doc);
    _docCacheChars += len;
    while (_docCache.length > _maxCachedDocs ||
        _docCacheChars > _maxCachedDocChars) {
      final oldestKey = _docCache.keys.first;
      final removed = _docCache.remove(oldestKey);
      _docCacheChars -= (removed?['data']?.length ?? 0);
    }
    if (_docCacheChars < 0) _docCacheChars = 0;
  }

  /// Loads a single tenant document on demand with request deduplication,
  /// bounded account-isolated caching, and stale-session rejection.
  Future<Map<String, String>> loadTenantDocument(
    int tenantId,
    Map<String, String> doc, {
    int? docIndex,
  }) async {
    final existingData = doc['data'] ?? '';
    if (existingData.isNotEmpty) return doc;
    if (doc['hasData'] == 'false' || AppConfig.isDemoMode) return doc;

    final docId = (doc['id'] ?? '').trim();
    if (docId.isEmpty) {
      unawaited(loadAll());
      throw const CrudFailure(
        'Document metadata is outdated. Refreshing list...',
      );
    }
    final cacheKey = '$tenantId:$docId';
    final cached = _docCache.remove(cacheKey);
    if (cached != null) {
      _docCache[cacheKey] = cached; // LRU refresh
      return cached;
    }

    final inFlight = _docInFlight[cacheKey];
    if (inFlight != null) return inFlight;

    final gen = _sessionGen;
    final epoch = SupabaseConfig.sessionEpoch;
    final sw = Stopwatch()..start();
    _logStage('docLoad', 'rpc_start');

    final future = () async {
      try {
        final fullDoc = await _api.getTenantDocument(
          tenantId: tenantId,
          docId: docId.isNotEmpty ? docId : null,
          docIndex: docIndex,
        );
        if (_disposed ||
            gen != _sessionGen ||
            epoch != SupabaseConfig.sessionEpoch) {
          _logStage(
            'docLoad',
            'discarded_session_change',
            elapsedMs: sw.elapsedMilliseconds,
          );
          throw const CrudFailure('Session changed. Document load cancelled.');
        }
        _putDocumentCache(cacheKey, fullDoc);
        _logStage('docLoad', 'rpc_ok', elapsedMs: sw.elapsedMilliseconds);
        return fullDoc;
      } on PostgrestException catch (e) {
        _logStage(
          'docLoad',
          'rpc_postgrest_err',
          elapsedMs: sw.elapsedMilliseconds,
          code: e.code ?? 'postgrest',
        );
        if (e.code == 'P0002' || e.code == '40001') {
          _evictTenantDocumentCache(
            tenantId,
            docId: docId.isNotEmpty ? docId : null,
          );
          unawaited(loadAll());
          throw const CrudFailure(
            'This document was removed or updated. Refreshing list...',
          );
        }
        throw CrudFailure(_friendlyCrudError('load document', e));
      } catch (e) {
        if (e is CrudFailure) rethrow;
        _logStage(
          'docLoad',
          'rpc_err',
          elapsedMs: sw.elapsedMilliseconds,
          code: e.runtimeType.toString(),
        );
        throw const CrudFailure(
          'Could not load document. Check your connection and retry.',
        );
      } finally {
        _docInFlight.remove(cacheKey);
      }
    }();

    _docInFlight[cacheKey] = future;
    return future;
  }

  /// Exact request-bound metadata reconciliation for document uploads. Never
  /// downloads attachment bytes and never fuzzy-matches by filename, size, or
  /// count: recovers ONLY when every unique client-assigned document ID from
  /// this exact upload request is present verbatim on the server.
  Future<Tenant?> _reconcileUploadedDocuments(
    int tenantId,
    List<String> expectedDocIds,
  ) async {
    if (expectedDocIds.isEmpty) return null;
    try {
      final serverTenants = await _api.getTenants().timeout(
        const Duration(seconds: 8),
      );
      final serverTenant = serverTenants
          .where((t) => t.id == tenantId)
          .firstOrNull;
      if (serverTenant == null) return null;
      final serverDocIds = serverTenant.documents
          .map((d) => (d['id'] ?? '').trim())
          .where((id) => id.isNotEmpty)
          .toSet();
      final allMatchedById = expectedDocIds.every(serverDocIds.contains);
      if (allMatchedById) return serverTenant;
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Appends new document(s) to a tenant without re-uploading existing attachments.
  /// Uses a durable account-scoped idempotency key ([requestKey]) and unique
  /// request-bound document IDs persisted across retries and browser refreshes,
  /// and reconciles strictly by exact document ID before re-uploading bytes on
  /// timeout or ambiguous errors.
  Future<Tenant> addTenantDocuments(
    int tenantId,
    List<Map<String, String>> newDocs, {
    String? expectedTenantUpdatedAt,
    String? requestKey,
  }) async {
    if (newDocs.isEmpty) {
      final existing = getTenant(tenantId);
      if (existing != null) return existing;
      throw const CrudFailure('Tenant not found.');
    }
    final existing = getTenant(tenantId);
    if (existing == null) throw const CrudFailure('Tenant not found.');

    final Tenant saved;
    if (AppConfig.isDemoMode) {
      final updated = Tenant(
        id: existing.id,
        name: existing.name,
        phone: existing.phone,
        phone2: existing.phone2,
        ksebNo: existing.ksebNo,
        address: existing.address,
        idProof: existing.idProof,
        documents: [...existing.documents, ...newDocs],
        amenities: existing.amenities,
        updatedAt: existing.updatedAt,
      );
      await _store.updateTenant(updated);
      saved = updated;
      _isOnline = true;
    } else {
      final token = expectedTenantUpdatedAt ?? existing.updatedAt;
      if (token == null || token.isEmpty) {
        unawaited(loadAll());
        throw const CrudFailure(
          'Record version is unavailable. Refreshing latest data — please retry.',
        );
      }
      final docFp = _docUploadFingerprint(tenantId, token, newDocs);
      final pending = await _store.getPendingDocUpload(docFp);
      final isRecoveryRetry =
          (requestKey != null && requestKey.isNotEmpty) || pending != null;
      final key = (requestKey != null && requestKey.isNotEmpty)
          ? requestKey
          : (pending?.key ?? newPaymentKey());
      final assignedDocIds = <String>[];
      final docsToUpload = <Map<String, String>>[];
      for (var i = 0; i < newDocs.length; i++) {
        final existingId = (newDocs[i]['id'] ?? '').trim();
        final pendingId =
            (pending != null &&
                pending.key == key &&
                i < pending.docIds.length &&
                pending.docIds[i].trim().isNotEmpty)
            ? pending.docIds[i].trim()
            : '';
        final assignedId = existingId.isNotEmpty
            ? existingId
            : (pendingId.isNotEmpty ? pendingId : 'doc_${key}_$i');
        assignedDocIds.add(assignedId);
        docsToUpload.add({...newDocs[i], 'id': assignedId});
      }
      final gen = _sessionGen;
      final epoch = SupabaseConfig.sessionEpoch;
      final hasLargePayload = _documentsPayloadKB(docsToUpload) > 0;
      await _store.savePendingDocUpload(docFp, key, docIds: assignedDocIds);

      bool sessionStillValid() =>
          !_disposed &&
          gen == _sessionGen &&
          epoch == SupabaseConfig.sessionEpoch;

      final uploadTimeout = _effectiveUploadTimeout(
        moveInTimeout,
        docsToUpload,
      );
      Tenant? rpcResult;

      // On recovery retry (e.g. after timeout or browser refresh), check
      // lightweight server metadata strictly by exact request-bound docIds
      // first to avoid re-uploading attachment bytes.
      if (isRecoveryRetry) {
        final recovered = await _reconcileUploadedDocuments(
          tenantId,
          assignedDocIds,
        );
        if (!sessionStillValid()) {
          throw const CrudFailure('Session changed. Upload cancelled.');
        }
        if (recovered != null) {
          rpcResult = recovered;
          _isOnline = true;
        }
      }

      var attempt = 0;
      while (rpcResult == null) {
        if (!sessionStillValid()) {
          throw const CrudFailure('Session changed. Upload cancelled.');
        }
        attempt++;
        try {
          rpcResult = await _api
              .addTenantDocuments(
                tenantId: tenantId,
                documents: docsToUpload,
                expectedTenantUpdatedAt: token,
                requestKey: key,
              )
              .timeout(uploadTimeout);
          if (!sessionStillValid()) {
            throw const CrudFailure('Session changed. Upload cancelled.');
          }
          _isOnline = true;
          break;
        } on PostgrestException catch (e) {
          if (!sessionStillValid()) {
            throw const CrudFailure('Session changed. Upload cancelled.');
          }
          if (e.code == '40001') {
            // Confirm whether OUR exact upload committed before treating 40001
            // as an external concurrent edit conflict.
            final recovered = await _reconcileUploadedDocuments(
              tenantId,
              assignedDocIds,
            );
            if (!sessionStillValid()) {
              throw const CrudFailure('Session changed. Upload cancelled.');
            }
            if (recovered != null) {
              rpcResult = recovered;
              _isOnline = true;
              break;
            }
            unawaited(_store.clearPendingDocUploadKey(docFp));
            unawaited(loadAll());
            throw CrudFailure(_friendlyCrudError('add documents', e));
          }
          if (_isDefinitiveRejection(e)) {
            unawaited(_store.clearPendingDocUploadKey(docFp));
            throw CrudFailure(_friendlyCrudError('add documents', e));
          }
          final recovered = await _reconcileUploadedDocuments(
            tenantId,
            assignedDocIds,
          );
          if (!sessionStillValid()) {
            throw const CrudFailure('Session changed. Upload cancelled.');
          }
          if (recovered != null) {
            rpcResult = recovered;
            _isOnline = true;
            break;
          }
          if (!hasLargePayload && attempt <= moveInRetryDelays.length) {
            await Future<void>.delayed(moveInRetryDelays[attempt - 1]);
            continue;
          }
          _isOnline = false;
          unawaited(loadAll());
          throw const CrudFailure(
            'Could not confirm document upload. Refreshing to verify whether your documents were saved.',
            uncertainOutcome: true,
          );
        } on TimeoutException {
          if (!sessionStillValid()) {
            throw const CrudFailure('Session changed. Upload cancelled.');
          }
          // Reconcile server metadata strictly by exact request-bound docIds —
          // never blindly re-upload large Base64 payloads while the original
          // upload may still be running.
          final recovered = await _reconcileUploadedDocuments(
            tenantId,
            assignedDocIds,
          );
          if (!sessionStillValid()) {
            throw const CrudFailure('Session changed. Upload cancelled.');
          }
          if (recovered != null) {
            rpcResult = recovered;
            _isOnline = true;
            break;
          }
          if (!hasLargePayload && attempt <= moveInRetryDelays.length) {
            await Future<void>.delayed(moveInRetryDelays[attempt - 1]);
            continue;
          }
          _isOnline = false;
          unawaited(loadAll());
          throw const CrudFailure(
            'Document upload timed out before confirmation. Your upload may still be completing — refresh or tap Retry to verify without duplicating attachments.',
            uncertainOutcome: true,
          );
        } catch (e) {
          if (e is CrudFailure) rethrow;
          if (!sessionStillValid()) {
            throw const CrudFailure('Session changed. Upload cancelled.');
          }
          final recovered = await _reconcileUploadedDocuments(
            tenantId,
            assignedDocIds,
          );
          if (!sessionStillValid()) {
            throw const CrudFailure('Session changed. Upload cancelled.');
          }
          if (recovered != null) {
            rpcResult = recovered;
            _isOnline = true;
            break;
          }
          if (!hasLargePayload && attempt <= moveInRetryDelays.length) {
            await Future<void>.delayed(moveInRetryDelays[attempt - 1]);
            continue;
          }
          _isOnline = false;
          unawaited(loadAll());
          throw const CrudFailure(
            'Connection lost while uploading documents. Refresh or retry to verify without duplicating attachments.',
            uncertainOutcome: true,
          );
        }
      }
      saved = rpcResult;
      unawaited(_store.clearPendingDocUploadKey(docFp));
    }

    await _commitConfirmed(
      () {
        _tenants = [
          for (final x in _tenants)
            if (x.id == saved.id) saved else x,
        ];
      },
      dirty: const {'tenants'},
      persistDemo: true,
    );
    return saved;
  }

  /// Removes a single document from a tenant without downloading/re-uploading others.
  Future<Tenant> deleteTenantDocument(
    int tenantId,
    Map<String, String> doc, {
    int? docIndex,
    String? expectedTenantUpdatedAt,
  }) async {
    final existing = getTenant(tenantId);
    if (existing == null) throw const CrudFailure('Tenant not found.');
    final docId = (doc['id'] ?? '').trim();

    final Tenant saved;
    if (AppConfig.isDemoMode) {
      final nextDocs = [...existing.documents];
      if (docId.isNotEmpty) {
        nextDocs.removeWhere((d) => (d['id'] ?? '').trim() == docId);
      } else if (docIndex != null &&
          docIndex >= 0 &&
          docIndex < nextDocs.length) {
        nextDocs.removeAt(docIndex);
      }
      final updated = Tenant(
        id: existing.id,
        name: existing.name,
        phone: existing.phone,
        phone2: existing.phone2,
        ksebNo: existing.ksebNo,
        address: existing.address,
        idProof: existing.idProof,
        documents: nextDocs,
        amenities: existing.amenities,
        updatedAt: existing.updatedAt,
      );
      await _store.updateTenant(updated);
      saved = updated;
      _isOnline = true;
    } else {
      if (docId.isEmpty) {
        unawaited(loadAll());
        throw const CrudFailure(
          'Document metadata is outdated. Refreshing list...',
        );
      }
      final token = expectedTenantUpdatedAt ?? existing.updatedAt;
      if (token == null || token.isEmpty) {
        unawaited(loadAll());
        throw const CrudFailure(
          'Record version is unavailable. Refreshing latest data — please retry.',
        );
      }
      try {
        saved = await _api.deleteTenantDocument(
          tenantId: tenantId,
          docId: docId.isNotEmpty ? docId : null,
          docIndex: docIndex,
          expectedTenantUpdatedAt: token,
        );
        _isOnline = true;
      } on PostgrestException catch (e) {
        if (e.code == '40001') unawaited(loadAll());
        if (e.code == 'P0002') {
          _evictTenantDocumentCache(
            tenantId,
            docId: docId.isNotEmpty ? docId : null,
          );
          unawaited(loadAll());
          throw const CrudFailure(
            'This document was already removed. Refreshing list...',
          );
        }
        throw CrudFailure(_friendlyCrudError('remove document', e));
      } catch (_) {
        _isOnline = false;
        throw const CrudFailure(
          'Could not remove document. Check your connection and try again.',
        );
      }
    }

    _evictTenantDocumentCache(tenantId, docId: docId.isNotEmpty ? docId : null);
    await _commitConfirmed(
      () {
        _tenants = [
          for (final x in _tenants)
            if (x.id == saved.id) saved else x,
        ];
      },
      dirty: const {'tenants'},
      persistDemo: true,
    );
    return saved;
  }

  bool get loading => _loading;
  bool get refreshing => _refreshing;
  bool get isOnline => _isOnline;
  int get sessionGen => _sessionGen;
  int get writeVersion => _writeVersion;
  String? get error => _error;
  List<Building> get buildings => UnmodifiableListView(_buildings);
  List<Flat> get flats => UnmodifiableListView(_flats);
  List<Tenant> get tenants => UnmodifiableListView(_tenants);
  List<Lease> get leases => UnmodifiableListView(_leases);
  List<RentPayment> get payments => UnmodifiableListView(_payments);
  List<dynamic> get dueSummary => _dueSummary;
  Map<String, dynamic> get occupancy => _occupancy;
  List<Map<String, dynamic>> get amenitiesCatalog =>
      UnmodifiableListView(_amenitiesCatalog);

  int get totalBuildings => _buildings.length;
  int get totalFlats => _flats.length;
  int get occupiedFlats => _occupiedFlatsCount;
  int get vacantFlats => _vacantFlatsCount;
  double get totalMonthlyRent => _totalMonthlyRentCache;
  double get pendingRent {
    double total = 0;
    for (var d in _dueSummary) {
      total += (d['dueAmount'] as num?)?.toDouble() ?? 0;
    }
    return total;
  }

  void clearError() {
    _error = null;
    notifyListeners();
  }

  void _reindex() {
    _dataVersion++;
    _cachePeriodKey = _currentPeriodKey();
    _buildingById.clear();
    _flatById.clear();
    _flatsByBuilding.clear();
    _tenantById.clear();
    _leaseById.clear();
    _activeLeaseByFlat.clear();
    _leasesByFlat.clear();
    _leasesByTenant.clear();
    _paymentsByLease.clear();
    _leaseDuesCache.clear();
    _portfolioProgressCache = null;
    _buildingProgressCache.clear();
    _occupiedFlatsCount = 0;
    _vacantFlatsCount = 0;
    _totalMonthlyRentCache = 0;

    for (final b in _buildings) {
      if (b.id != null) _buildingById[b.id!] = b;
    }
    for (final f in _flats) {
      if (f.id != null) _flatById[f.id!] = f;
      _flatsByBuilding.putIfAbsent(f.buildingId, () => []).add(f);
      if (f.status == 'occupied') {
        _occupiedFlatsCount++;
      } else if (f.status == 'vacant') {
        _vacantFlatsCount++;
      }
    }
    for (final t in _tenants) {
      if (t.id != null) _tenantById[t.id!] = t;
    }
    for (final l in _leases) {
      if (l.id != null) _leaseById[l.id!] = l;
      _leasesByFlat.putIfAbsent(l.flatId, () => []).add(l);
      _leasesByTenant.putIfAbsent(l.tenantId, () => []).add(l);
      if (l.moveOutDate == null) _activeLeaseByFlat[l.flatId] = l;
    }
    for (final l in _activeLeaseByFlat.values) {
      _totalMonthlyRentCache += rentFor(l);
    }
    for (final p in _payments) {
      _paymentsByLease.putIfAbsent(p.leaseId, () => []).add(p);
    }
  }

  String _friendlyCrudError(String action, Object error) =>
      ErrorMapper.friendly(error, action: action);

  DeletionCheck checkBuildingDeletion(int buildingId) {
    final bFlats = _flats.where((f) => f.buildingId == buildingId).toList();
    final occupied = bFlats
        .where(
          (f) =>
              f.status == 'occupied' ||
              (f.id != null && _activeLeaseByFlat.containsKey(f.id!)),
        )
        .length;
    final bLeases = <Lease>[
      for (final f in bFlats)
        if (f.id != null) ...getLeasesByFlat(f.id!),
    ];
    final bPayments = <RentPayment>[
      for (final l in bLeases)
        if (l.id != null) ...getPaymentsByLease(l.id!),
    ];
    if (occupied > 0) {
      return DeletionCheck(
        allowed: false,
        reason:
            'Cannot delete building while $occupied flat(s) are occupied. Move out active tenants first.',
        flatCount: bFlats.length,
        occupiedCount: occupied,
        leaseCount: bLeases.length,
        paymentCount: bPayments.length,
      );
    }
    if (bPayments.isNotEmpty) {
      return DeletionCheck(
        allowed: false,
        reason:
            'Cannot delete building because its flats have ${bPayments.length} recorded rent payment(s) in financial history.',
        flatCount: bFlats.length,
        leaseCount: bLeases.length,
        paymentCount: bPayments.length,
      );
    }
    if (bLeases.isNotEmpty) {
      return DeletionCheck(
        allowed: false,
        reason:
            'Cannot delete building because its flats have ${bLeases.length} lease record(s) in history.',
        flatCount: bFlats.length,
        leaseCount: bLeases.length,
      );
    }
    if (bFlats.isNotEmpty) {
      return DeletionCheck(
        allowed: false,
        reason:
            'Cannot delete building while ${bFlats.length} flat(s) still belong to it. Delete empty flats first.',
        flatCount: bFlats.length,
      );
    }
    return const DeletionCheck(allowed: true);
  }

  DeletionCheck checkFlatDeletion(int flatId) {
    final flat = _flatById[flatId];
    final fLeases = getLeasesByFlat(flatId);
    final hasActive =
        flat?.status == 'occupied' ||
        _activeLeaseByFlat.containsKey(flatId) ||
        fLeases.any((l) => l.moveOutDate == null);
    final fPayments = <RentPayment>[
      for (final l in fLeases)
        if (l.id != null) ...getPaymentsByLease(l.id!),
    ];
    if (hasActive) {
      return DeletionCheck(
        allowed: false,
        reason:
            'This flat is occupied. Move out the active tenant before deleting the flat.',
        hasActiveLease: true,
        leaseCount: fLeases.length,
        paymentCount: fPayments.length,
      );
    }
    if (fPayments.isNotEmpty) {
      return DeletionCheck(
        allowed: false,
        reason:
            'Cannot delete flat because it has ${fPayments.length} rent payment record(s) in financial history.',
        leaseCount: fLeases.length,
        paymentCount: fPayments.length,
      );
    }
    if (fLeases.isNotEmpty) {
      return DeletionCheck(
        allowed: false,
        reason:
            'Cannot delete flat because it has ${fLeases.length} lease record(s) in history.',
        leaseCount: fLeases.length,
      );
    }
    return const DeletionCheck(allowed: true);
  }

  DeletionCheck checkTenantDeletion(int tenantId) {
    final tLeases = getLeasesByTenant(tenantId);
    final hasActive = tLeases.any((l) => l.moveOutDate == null);
    final tPayments = <RentPayment>[
      for (final l in tLeases)
        if (l.id != null) ...getPaymentsByLease(l.id!),
    ];
    if (hasActive) {
      return DeletionCheck(
        allowed: false,
        reason:
            'This tenant has an active lease. Use Move Out to end the tenancy instead of deleting.',
        hasActiveLease: true,
        leaseCount: tLeases.length,
        paymentCount: tPayments.length,
      );
    }
    if (tPayments.isNotEmpty) {
      return DeletionCheck(
        allowed: false,
        reason:
            'Cannot permanently delete tenant because they have ${tPayments.length} recorded rent payment(s). Historical records must be preserved.',
        leaseCount: tLeases.length,
        paymentCount: tPayments.length,
      );
    }
    if (tLeases.isNotEmpty) {
      return DeletionCheck(
        allowed: false,
        reason:
            'Cannot permanently delete tenant because they have ${tLeases.length} lease record(s) in history.',
        leaseCount: tLeases.length,
      );
    }
    return const DeletionCheck(allowed: true);
  }

  /// Loads local cache first (so the UI paints instantly) and then refreshes
  /// from the server. Network calls are made in parallel.
  Future<void> loadAll() {
    final existing = _loadFuture;
    if (existing != null) return existing;
    late final Future<void> future;
    future = _load().whenComplete(() {
      if (identical(_loadFuture, future)) _loadFuture = null;
    });
    _loadFuture = future;
    return future;
  }

  /// Called on logout: drops in-memory data and ignores in-flight responses so
  /// the next account never sees the previous account's records.
  void unbindSession() {
    if (_sessionKey == null) return;
    _sessionKey = null;
    _sessionGen++;
    _loadFuture = null;
    _clearInMemory();
    _safeNotify();
  }

  void _clearInMemory() {
    _buildings = [];
    _flats = [];
    _tenants = [];
    _leases = [];
    _payments = [];
    _dueSummary = [];
    _occupancy = {};
    _amenitiesCatalog = [];
    _hydrated = false;
    _loading = true;
    _refreshing = false;
    _isOnline = true;
    _error = null;
    _writeVersion = 0;
    _serverVerified = false;
    _dataWrites = 0;
    _reloadQueued = false;
    _clearDocumentCache();
    _reindex();
  }

  /// Called when a user session starts. Clears another user's cached data.
  Future<void> bindSession(String key) {
    if (_sessionKey == key) return loadAll();
    _sessionKey = key;
    _sessionGen++;
    _loadFuture = null;
    _clearInMemory();
    return loadAll();
  }

  Future<void> _load() async {
    // Until the first authenticated sync is verified the screens must keep
    // showing skeletons wherever no usable records exist.
    if (!_serverVerified && (!_loading || _error != null)) {
      _loading = true;
      _error = null;
      _safeNotify();
    }

    if (!_hydrated) {
      // Show cached records immediately (if any) while sync is pending. The
      // cache never ends the loading state, even when it holds data for only
      // some collections or none at all.
      final hadAnyBefore =
          _buildings.isNotEmpty ||
          _flats.isNotEmpty ||
          _tenants.isNotEmpty ||
          _leases.isNotEmpty ||
          _payments.isNotEmpty;
      await _hydrate();
      final hasAnyAfter =
          _buildings.isNotEmpty ||
          _flats.isNotEmpty ||
          _tenants.isNotEmpty ||
          _leases.isNotEmpty ||
          _payments.isNotEmpty;
      if (hasAnyAfter != hadAnyBefore) _safeNotify();
    }

    if (AppConfig.isDemoMode) {
      _refreshing = true;
      notifyListeners();
      try {
        await demo.seedDemoData(_store);
        _buildings = List<Building>.from(await _store.getBuildings());
        _flats = List<Flat>.from(await _store.getFlats());
        _tenants = List<Tenant>.from(await _store.getTenants());
        _leases = List<Lease>.from(await _store.getLeases());
        _payments = List<RentPayment>.from(await _store.getPayments());
        _amenitiesCatalog = List<Map<String, dynamic>>.from(
          await _store.getAmenitiesCatalog(),
        );
        _reindex();
        _writeVersion++;
        _dueSummary = _computeDueLocally();
        _occupancy = {
          'totalFlats': totalFlats,
          'occupiedFlats': occupiedFlats,
          'vacantFlats': vacantFlats,
        };
        _isOnline = true;
        _error = null;
        _serverVerified = true;
      } finally {
        _loading = false;
        _refreshing = false;
        notifyListeners();
      }
      return;
    }

    _refreshing = true;
    notifyListeners();

    final gen = _sessionGen;
    final writesAtStart = _dataWrites;
    try {
      List<Object> results;
      var attempt = 0;

      bool isAllEmpty(List<Object> r) =>
          (r[0] as List).isEmpty &&
          (r[1] as List).isEmpty &&
          (r[2] as List).isEmpty &&
          (r[3] as List).isEmpty &&
          (r[4] as List).isEmpty;

      Future<List<Object>> fetchSnapshot() async {
        final epoch = SupabaseConfig.sessionEpoch;
        SupabaseConfig.reapplyToken();
        final r = await Future.wait<Object>([
          _api.getBuildings(),
          _api.getFlats(),
          _api.getTenants(),
          _api.getLeases(),
          _api.getPayments(),
        ]);
        // The session identity changed while requests were in flight, so some
        // of them may have carried another account's headers.
        if (epoch != SupabaseConfig.sessionEpoch) {
          throw StateError('Session changed during load');
        }
        return r;
      }

      // Identity of the session the headers currently belong to must be the
      // account this provider is bound to.
      Future<void> verifyIdentity() async {
        final me = await _api.getMe();
        final expected = int.tryParse(_sessionKey ?? '');
        final actual = (me['id'] as num?)?.toInt();
        if (expected != null && actual != expected) {
          throw StateError('Session does not match the signed-in account');
        }
      }

      while (true) {
        try {
          results = await fetchSnapshot();
          if (isAllEmpty(results)) {
            // An empty list is also what RLS returns for an unauthenticated
            // request, and a later successful getMe() cannot prove the
            // earlier snapshot was authenticated. Verify the identity, then
            // fetch again and trust "empty" only if the fresh snapshot is.
            await verifyIdentity();
            results = await fetchSnapshot();
            if (isAllEmpty(results)) await verifyIdentity();
          }
          break;
        } catch (e) {
          if (gen != _sessionGen || attempt >= retryDelays.length) rethrow;
          await Future<void>.delayed(retryDelays[attempt++]);
          if (gen != _sessionGen) return;
        }
      }
      if (gen != _sessionGen) return;

      // If the user changed data while this request was in flight, keep the
      // optimistic local data instead of overwriting it with a stale snapshot,
      // then refresh once more. Loading stays unresolved until a snapshot is
      // actually applied, so a discarded snapshot can never expose an empty
      // state.
      if (writesAtStart != _dataWrites) {
        _reloadQueued = true;
      } else {
        final nextTenants = List<Tenant>.from(results[2] as List<Tenant>);
        // Invalidate cached document bytes for any tenant whose authoritative
        // metadata/version changed (e.g., edited on another device) or was deleted.
        final nextTenantIds = <int>{};
        for (final t in nextTenants) {
          final tid = t.id;
          if (tid == null) continue;
          nextTenantIds.add(tid);
          final prev = _tenantById[tid];
          if (prev != null &&
              (prev.updatedAt != t.updatedAt ||
                  prev.documents.length != t.documents.length)) {
            _evictTenantDocumentCache(tid);
          }
        }
        for (final prevId in _tenantById.keys) {
          if (!nextTenantIds.contains(prevId)) {
            _evictTenantDocumentCache(prevId);
          }
        }
        _buildings = List<Building>.from(results[0] as List<Building>);
        _flats = List<Flat>.from(results[1] as List<Flat>);
        _tenants = nextTenants;
        _leases = List<Lease>.from(results[3] as List<Lease>);
        _payments = List<RentPayment>.from(results[4] as List<RentPayment>);
        _isOnline = true;
        _error = null;
        _reindex();
        // Compute derived financial summaries before notifying so no frame
        // ever renders zero totals while data is already in memory.
        _dueSummary = _computeDueLocally();
        _occupancy = {
          'totalFlats': totalFlats,
          'occupiedFlats': occupiedFlats,
          'vacantFlats': vacantFlats,
        };
        _writeVersion++;
        _serverVerified = true;
        _loading = false;
        _refreshing = false;
        _safeNotify();
      }

      final amenities = await _store.getAmenitiesCatalog();
      if (gen != _sessionGen) return;
      _amenitiesCatalog = amenities;

      // Mirror to disk without blocking the UI, prune any pending payment keys
      // now authoritatively confirmed on the server, and never replay stale
      // offline ops into live Supabase.
      unawaited(_mirror().catchError((Object _) {}));
      unawaited(_store.clearPendingOps().catchError((Object _) {}));
      final confirmedPaymentKeys = _payments
          .map((p) => p.paymentKey)
          .whereType<String>()
          .where((k) => k.isNotEmpty)
          .toSet();
      if (confirmedPaymentKeys.isNotEmpty) {
        try {
          await _store.pruneConfirmedPendingPaymentKeys(confirmedPaymentKeys);
        } catch (_) {}
      }
    } catch (_) {
      if (gen != _sessionGen) return;
      if (!_hydrated) await _hydrate();
      _isOnline = false;
      final hasData =
          _buildings.isNotEmpty || _flats.isNotEmpty || _tenants.isNotEmpty;
      _error = hasData
          ? 'Offline — showing saved data'
          : 'Could not load your data. Check your connection and retry.';
      if (_dueSummary.isEmpty) _dueSummary = _computeDueLocally();
      // A failed sync resolves the loading state with an explicit error so
      // screens show an error/retry (or cached records), never an empty state.
      _loading = false;
      _refreshing = false;
      _safeNotify();
    } finally {
      if (gen == _sessionGen) {
        if (_reloadQueued) {
          _reloadQueued = false;
          scheduleMicrotask(() {
            if (!_disposed && gen == _sessionGen) unawaited(loadAll());
          });
        } else if (_refreshing) {
          _refreshing = false;
          _safeNotify();
        }
      }
    }
  }

  Future<void> _hydrate() async {
    if (_hydrated) return;
    _hydrated = true;
    try {
      final buildings = await _store.getBuildings();
      final flats = await _store.getFlats();
      final tenants = await _store.getTenants();
      final leases = await _store.getLeases();
      final payments = await _store.getPayments();
      if (_buildings.isEmpty && buildings.isNotEmpty) {
        _buildings = List<Building>.from(buildings);
      }
      if (_flats.isEmpty && flats.isNotEmpty) _flats = List<Flat>.from(flats);
      if (_tenants.isEmpty && tenants.isNotEmpty) {
        _tenants = List<Tenant>.from(tenants);
      }
      if (_leases.isEmpty && leases.isNotEmpty) {
        _leases = List<Lease>.from(leases);
      }
      if (_payments.isEmpty && payments.isNotEmpty) {
        _payments = List<RentPayment>.from(payments);
      }
      _amenitiesCatalog = List<Map<String, dynamic>>.from(
        await _store.getAmenitiesCatalog(),
      );
      _reindex();
      _dueSummary = _computeDueLocally();
      _occupancy = {
        'totalFlats': totalFlats,
        'occupiedFlats': occupiedFlats,
        'vacantFlats': vacantFlats,
      };
    } catch (_) {}
  }

  Future<void> _mirror([Set<String>? dirtyTables]) async {
    final gen = _sessionGen;
    final nsVersion = _store.namespaceVersion;
    final version = _writeVersion;
    final bSnap = List<Building>.from(_buildings);
    final fSnap = List<Flat>.from(_flats);
    final tSnap = List<Tenant>.from(_tenants);
    final lSnap = List<Lease>.from(_leases);
    final pSnap = List<RentPayment>.from(_payments);
    if (gen != _sessionGen) return;
    await _store.saveAllFromApi(
      bSnap,
      fSnap,
      tSnap,
      lSnap,
      pSnap,
      dirtyTables: dirtyTables,
      expectedNamespaceVersion: nsVersion,
      writeVersion: version,
    );
  }

  void _applyCommitState(void Function() change, {bool dataChange = true}) {
    change();
    _writeVersion++;
    if (dataChange) _dataWrites++;
    _reindex();
    _dueSummary = _computeDueLocally();
    _occupancy = {
      'totalFlats': totalFlats,
      'occupiedFlats': occupiedFlats,
      'vacantFlats': vacantFlats,
    };
    _safeNotify();
  }

  void _commit(void Function() change, {Set<String>? dirty}) {
    _applyCommitState(change);
    unawaited(_mirror(dirty).catchError((Object _) {}));
  }

  /// Applies an already-confirmed write to in-memory state immediately.
  ///
  /// In live mode Supabase has already confirmed persistence, so local cache
  /// mirroring runs asynchronously in the background (writing only [dirty]
  /// tables) instead of blocking the UI/dialog close. In demo mode local
  /// storage is the source of truth, so [persistDemo] awaits the dirty write
  /// only when the individual store method did not already persist it.
  Future<void> _commitConfirmed(
    void Function() change, {
    required Set<String> dirty,
    bool persistDemo = false,
  }) async {
    _applyCommitState(change);
    if (AppConfig.isDemoMode) {
      if (persistDemo) await _mirror(dirty);
    } else {
      unawaited(_mirror(dirty).catchError((Object _) {}));
    }
  }

  Flat _flatWithBuildingName(Flat f, String? buildingName) => Flat(
    id: f.id,
    buildingId: f.buildingId,
    flatNumber: f.flatNumber,
    floor: f.floor,
    monthlyRent: f.monthlyRent,
    status: f.status,
    buildingName: buildingName ?? f.buildingName,
    tenant: f.tenant,
  );

  Flat _flatWithStatus(Flat f, String status) => Flat(
    id: f.id,
    buildingId: f.buildingId,
    flatNumber: f.flatNumber,
    floor: f.floor,
    monthlyRent: f.monthlyRent,
    status: status,
    buildingName: f.buildingName,
    tenant: f.tenant,
  );

  // --- Buildings ---
  Future<Building> addBuilding(Building b) async {
    Building saved;
    if (AppConfig.isDemoMode) {
      saved = await _store.insertBuilding(b);
      _isOnline = true;
    } else {
      try {
        saved = await _api.createBuilding(b);
        _isOnline = true;
      } catch (e) {
        throw CrudFailure(_friendlyCrudError('add building', e));
      }
    }
    await _commitConfirmed(
      () => _buildings = [..._buildings, saved],
      dirty: const {'buildings'},
    );
    return saved;
  }

  Future<Building> updateBuilding(Building b) async {
    final Building saved;
    if (AppConfig.isDemoMode) {
      await _store.updateBuilding(b);
      saved = b;
      _isOnline = true;
    } else {
      try {
        saved = await _api.updateBuilding(b);
        _isOnline = true;
      } catch (e) {
        throw CrudFailure(_friendlyCrudError('update building', e));
      }
    }
    await _commitConfirmed(
      () {
        _buildings = [
          for (final x in _buildings)
            if (x.id == saved.id) saved else x,
        ];
        _flats = [
          for (final f in _flats)
            if (f.buildingId == saved.id)
              _flatWithBuildingName(f, saved.buildingName)
            else
              f,
        ];
        _leases = [
          for (final l in _leases)
            if (l.buildingId == saved.id ||
                _flatById[l.flatId]?.buildingId == saved.id)
              l.copyWith(buildingName: saved.buildingName)
            else
              l,
        ];
        _payments = [
          for (final p in _payments)
            if (p.buildingId == saved.id ||
                _leaseById[p.leaseId]?.buildingId == saved.id ||
                _flatById[p.flatId ?? _leaseById[p.leaseId]?.flatId]
                        ?.buildingId ==
                    saved.id)
              p.copyWith(buildingName: saved.buildingName)
            else
              p,
        ];
      },
      dirty: const {'buildings', 'flats', 'leases', 'payments'},
      persistDemo: true,
    );
    return saved;
  }

  Future<void> deleteBuilding(int id) async {
    final check = checkBuildingDeletion(id);
    if (!check.allowed) {
      throw CrudFailure(check.reason ?? 'Cannot delete building.');
    }
    if (AppConfig.isDemoMode) {
      await _store.deleteBuilding(id);
      _isOnline = true;
    } else {
      try {
        await _api.deleteBuilding(id);
        _isOnline = true;
      } catch (e) {
        throw CrudFailure(_friendlyCrudError('delete building', e));
      }
    }
    await _commitConfirmed(() {
      _buildings = _buildings.where((b) => b.id != id).toList();
      _flats = _flats.where((f) => f.buildingId != id).toList();
    }, dirty: const {'buildings', 'flats'});
  }

  // --- Flats ---
  Future<Flat> addFlat(Flat f) async {
    final buildingName =
        f.buildingName ?? _buildingById[f.buildingId]?.buildingName;
    final Flat saved;
    if (AppConfig.isDemoMode) {
      final inserted = await _store.insertFlat(f);
      saved = _flatWithBuildingName(inserted, buildingName);
      _isOnline = true;
    } else {
      try {
        final created = await _api.createFlat(f);
        saved = _flatWithBuildingName(
          created,
          created.buildingName ?? buildingName,
        );
        _isOnline = true;
      } catch (e) {
        throw CrudFailure(_friendlyCrudError('add flat', e));
      }
    }
    await _commitConfirmed(
      () => _flats = [..._flats, saved],
      dirty: const {'flats'},
    );
    return saved;
  }

  Future<Flat> updateFlat(Flat f) async {
    final existing = f.id != null ? _flatById[f.id!] : null;
    final buildingName =
        _buildingById[f.buildingId]?.buildingName ??
        f.buildingName ??
        existing?.buildingName;

    final Flat saved;
    if (AppConfig.isDemoMode) {
      saved = _flatWithBuildingName(
        Flat(
          id: f.id,
          buildingId: f.buildingId,
          flatNumber: f.flatNumber,
          floor: f.floor,
          monthlyRent: existing?.monthlyRent ?? 0,
          status: f.status,
          buildingName: buildingName,
          tenant: f.tenant ?? existing?.tenant,
        ),
        buildingName,
      );
      await _store.updateFlat(saved);
      _isOnline = true;
    } else {
      try {
        final remoteSaved = await _api.updateFlat(f);
        saved = Flat(
          id: remoteSaved.id,
          buildingId: remoteSaved.buildingId,
          flatNumber: remoteSaved.flatNumber,
          floor: remoteSaved.floor,
          monthlyRent: remoteSaved.monthlyRent,
          status: remoteSaved.status,
          buildingName: remoteSaved.buildingName ?? buildingName,
          tenant: remoteSaved.tenant ?? f.tenant ?? existing?.tenant,
        );
        _isOnline = true;
      } catch (e) {
        throw CrudFailure(_friendlyCrudError('update flat', e));
      }
    }

    await _commitConfirmed(
      () {
        _flats = [
          for (final x in _flats)
            if (x.id == saved.id) saved else x,
        ];
        _leases = [
          for (final l in _leases)
            if (l.flatId == saved.id)
              l.copyWith(
                flatNumber: saved.flatNumber,
                buildingId: saved.buildingId,
                buildingName: saved.buildingName,
              )
            else
              l,
        ];
        _payments = [
          for (final p in _payments)
            if (p.flatId == saved.id ||
                _leaseById[p.leaseId]?.flatId == saved.id)
              p.copyWith(
                flatNumber: saved.flatNumber,
                buildingId: saved.buildingId,
                buildingName: saved.buildingName,
              )
            else
              p,
        ];
      },
      dirty: const {'flats', 'leases', 'payments'},
      persistDemo: true,
    );
    return saved;
  }

  Future<void> deleteFlat(int id) async {
    final check = checkFlatDeletion(id);
    if (!check.allowed) {
      throw CrudFailure(check.reason ?? 'Cannot delete flat.');
    }
    if (AppConfig.isDemoMode) {
      await _store.deleteFlat(id);
      _isOnline = true;
    } else {
      try {
        await _api.deleteFlat(id);
        _isOnline = true;
      } catch (e) {
        throw CrudFailure(_friendlyCrudError('delete flat', e));
      }
    }
    await _commitConfirmed(
      () => _flats = _flats.where((f) => f.id != id).toList(),
      dirty: const {'flats'},
    );
  }

  // --- Tenants ---
  Future<Tenant> addTenant(Tenant t) async {
    Tenant saved;
    if (AppConfig.isDemoMode) {
      saved = await _store.insertTenant(t);
      _isOnline = true;
    } else {
      try {
        saved = await _api.createTenant(t);
        _isOnline = true;
      } catch (e) {
        throw CrudFailure(_friendlyCrudError('add tenant', e));
      }
    }
    await _commitConfirmed(
      () => _tenants = [..._tenants, saved],
      dirty: const {'tenants'},
    );
    return saved;
  }

  /// Returns true only when [e] is a definitive client/business rejection from
  /// PostgreSQL (meaning the transaction definitely rolled back). Ambiguous
  /// gateway, connection, or timeout PostgrestExceptions return false so
  /// idempotency keys are retained for safe recovery.
  static bool _isDefinitiveRejection(PostgrestException e) {
    const definitiveCodes = {
      '22023', // invalid_parameter_value
      '23503', // foreign_key_violation
      '23505', // unique_violation
      '23514', // check_violation
      '28000', // invalid_authorization_specification
      '42501', // insufficient_privilege
      'P0001', // raise_exception (business rule)
      'P0002', // no_data_found
    };
    return definitiveCodes.contains((e.code ?? '').toUpperCase());
  }

  Future<Tenant> updateTenant(Tenant t) async {
    if (!AppConfig.isDemoMode) {
      if (t.id == null) {
        throw const CrudFailure('Cannot update tenant without an id.');
      }
      final expectedAt = t.updatedAt ?? getTenant(t.id!)?.updatedAt;
      final res = await updateTenantAndLease(
        t,
        null,
        expectedTenantUpdatedAt: expectedAt,
      );
      return res.tenant;
    }
    await _store.updateTenant(t);
    final saved = t;
    _isOnline = true;
    await _commitConfirmed(
      () {
        _tenants = [
          for (final x in _tenants)
            if (x.id == saved.id) saved else x,
        ];
        _leases = [
          for (final l in _leases)
            if (l.tenantId == saved.id)
              l.copyWith(
                tenantName: saved.name,
                tenantPhone: saved.phone,
                tenantAddress: saved.address,
              )
            else
              l,
        ];
        _payments = [
          for (final p in _payments)
            if (p.tenantId == saved.id ||
                _leaseById[p.leaseId]?.tenantId == saved.id)
              p.copyWith(tenantName: saved.name)
            else
              p,
        ];
      },
      dirty: const {'tenants', 'leases', 'payments'},
      persistDemo: true,
    );
    return saved;
  }

  Future<void> deleteTenant(int id) async {
    final check = checkTenantDeletion(id);
    if (!check.allowed) {
      throw CrudFailure(check.reason ?? 'Cannot delete tenant.');
    }
    if (AppConfig.isDemoMode) {
      await _store.deleteTenant(id);
      _isOnline = true;
    } else {
      try {
        await _api.deleteTenant(id);
        _isOnline = true;
      } catch (e) {
        throw CrudFailure(_friendlyCrudError('delete tenant', e));
      }
    }
    await _commitConfirmed(
      () => _tenants = _tenants.where((t) => t.id != id).toList(),
      dirty: const {'tenants'},
    );
  }

  static String _fnv1a64(String raw) {
    var h1 = 0x811c9dc5;
    var h2 = 0x01000193;
    for (var i = 0; i < raw.length; i++) {
      final c = raw.codeUnitAt(i);
      h1 = ((h1 ^ c) * 0x01000193) & 0xffffffff;
      h2 = ((h2 ^ (c + i)) * 0x01000193) & 0xffffffff;
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
  }

  /// Non-reversible 64-bit FNV-1a hex fingerprint for move-in idempotency key
  /// lookup so no sensitive tenant PII is ever persisted in SharedPreferences.
  /// Excludes client-assigned `id` from document signatures so re-selecting the
  /// exact same file after a browser refresh restores the persisted key/docIds.
  static String _moveInFingerprint(Tenant t, Lease l) {
    final docSig = t.documents
        .map((d) {
          final data = d['data'] ?? '';
          final head = data.length > 32 ? data.substring(0, 32) : data;
          final tail = data.length > 32 ? data.substring(data.length - 32) : '';
          return '${(d['name'] ?? '').trim()}:${(d['fileName'] ?? '').trim()}:'
              '${data.length}:$head:$tail';
        })
        .join(',');
    final raw =
        '${l.flatId}|${t.name.trim()}|${t.phone.trim()}|${t.phone2.trim()}|'
        '${t.ksebNo.trim()}|${t.address.trim()}|${t.idProof.trim()}|'
        '${t.documents.length}|$docSig|${t.amenities.length}|'
        '${l.leaseStart}|${l.leaseEnd}|${l.monthlyRent.toStringAsFixed(2)}|'
        '${l.advanceMonths}|${l.securityDeposit.toStringAsFixed(2)}';
    return _fnv1a64(raw);
  }

  static String _docUploadFingerprint(
    int tenantId,
    String expectedUpdatedAt,
    List<Map<String, String>> docs,
  ) {
    final parts = docs
        .map((d) {
          final data = d['data'] ?? '';
          final head = data.length > 32 ? data.substring(0, 32) : data;
          final tail = data.length > 32
              ? data.substring(data.length - 32)
              : '';
          return '${(d['name'] ?? '').trim()}|'
              '${(d['fileName'] ?? '').trim()}|${data.length}|$head|$tail';
        })
        .join(';;');
    return _fnv1a64('$tenantId|$expectedUpdatedAt|$parts');
  }

  static String _paymentBatchFingerprint(Lease lease, List<RentPayment> batch) {
    final parts = batch
        .map((p) {
          final effectiveRent =
              p.monthlyRent ?? lease.rate(DateTime(p.year, p.month));
          return '${p.year}-${p.month}|${effectiveRent.toStringAsFixed(2)}|'
              '${p.amount.toStringAsFixed(2)}|'
              '${p.amountPaid.toStringAsFixed(2)}|'
              '${p.discount.toStringAsFixed(2)}|'
              '${(p.advanceCredit ?? 0).toStringAsFixed(2)}|'
              '${p.balance.toStringAsFixed(2)}|'
              '${p.paymentDate}|${p.paymentMethod}|${p.advanceOnly}';
        })
        .join(';;');
    return _fnv1a64('${lease.id}|$parts');
  }

  /// Atomically validates and saves tenant profile + optional active lease
  /// via the `update_tenant_and_lease` RPC (1 round-trip, zero partial success,
  /// mandatory optimistic concurrency via original snapshot `updatedAt`).
  Future<({Tenant tenant, Lease? lease})> updateTenantAndLease(
    Tenant t,
    Lease? lease, {
    String? expectedTenantUpdatedAt,
    String? expectedLeaseUpdatedAt,
    bool includeDocuments = false,
    List<String>? removedDocIds,
  }) async {
    if (t.id == null) {
      throw const CrudFailure('Cannot update tenant without an id.');
    }
    final existingTenant = getTenant(t.id!);

    Lease? leaseToSave;
    Lease? beforeLease;
    if (lease != null) {
      if (lease.moveOutDate != null) {
        throw const CrudFailure(
          'Historical moved-out leases cannot be modified.',
        );
      }
      beforeLease = getLease(lease.id!);
      if (beforeLease == null ||
          beforeLease.moveOutDate != null ||
          beforeLease.monthlyRent != lease.monthlyRent ||
          beforeLease.flatId != lease.flatId ||
          beforeLease.tenantId != lease.tenantId ||
          ((beforeLease.leaseStart != lease.leaseStart ||
                  beforeLease.advanceMonths != lease.advanceMonths) &&
              (beforeLease.changes.isNotEmpty ||
                  getPaymentsByLease(lease.id!).isNotEmpty))) {
        throw const CrudFailure(
          'Cannot alter a financial agreement. Use Change Rent.',
        );
      }
      leaseToSave = lease.copyWith(changes: beforeLease.changes);
    }

    final Tenant savedTenant;
    final Lease? savedLease;

    if (AppConfig.isDemoMode) {
      await _store.updateTenant(t);
      if (leaseToSave != null) await _store.updateLease(leaseToSave);
      savedTenant = t;
      savedLease = leaseToSave;
      _isOnline = true;
    } else {
      final tenantToken =
          expectedTenantUpdatedAt ?? t.updatedAt ?? existingTenant?.updatedAt;
      final leaseToken = leaseToSave == null
          ? null
          : (expectedLeaseUpdatedAt ??
                leaseToSave.updatedAt ??
                beforeLease?.updatedAt);
      if (tenantToken == null || tenantToken.isEmpty) {
        unawaited(loadAll());
        throw const CrudFailure(
          'Record version is unavailable. Refreshing latest data — please retry.',
        );
      }
      if (leaseToSave != null && (leaseToken == null || leaseToken.isEmpty)) {
        unawaited(loadAll());
        throw const CrudFailure(
          'Lease version is unavailable. Refreshing latest data — please retry.',
        );
      }
      try {
        final editTimeout = _effectiveUploadTimeout(
          moveInTimeout,
          includeDocuments ? t.documents : const [],
        );
        final res = await _api
            .updateTenantAndLease(
              tenant: t,
              lease: leaseToSave,
              expectedTenantUpdatedAt: tenantToken,
              expectedLeaseUpdatedAt: leaseToken,
              includeDocuments: includeDocuments,
              removedDocIds: removedDocIds,
            )
            .timeout(editTimeout);
        savedTenant = res.tenant;
        savedLease = res.lease;
        _isOnline = true;
        if (includeDocuments && savedTenant.id != null) {
          _evictTenantDocumentCache(savedTenant.id!);
        }
      } on PostgrestException catch (e) {
        if (e.code == '40001') {
          // Reconcile local state with the authoritative server record so the
          // user sees the latest version before retrying.
          unawaited(loadAll());
        }
        throw CrudFailure(_friendlyCrudError('update tenant', e));
      } on TimeoutException {
        _isOnline = false;
        unawaited(loadAll());
        throw const CrudFailure(
          'Saving changes timed out before confirmation. Refreshing to verify whether your update was saved.',
          uncertainOutcome: true,
        );
      } catch (_) {
        // Network drop / lost response: the atomic edit MAY have committed on
        // the server; keep stale-edit protection intact and reconcile.
        _isOnline = false;
        unawaited(loadAll());
        throw const CrudFailure(
          'Connection lost while saving changes. Refresh to verify whether your update was saved before retrying.',
          uncertainOutcome: true,
        );
      }
    }

    final enrichedLease = savedLease != null
        ? _enrichLease(
            savedLease.copyWith(
              tenantName: savedTenant.name,
              tenantPhone: savedTenant.phone,
              tenantAddress: savedTenant.address,
            ),
          )
        : null;

    await _commitConfirmed(
      () {
        _tenants = [
          for (final x in _tenants)
            if (x.id == savedTenant.id) savedTenant else x,
        ];
        _leases = [
          for (final l in _leases)
            if (enrichedLease != null && l.id == enrichedLease.id)
              enrichedLease
            else if (l.tenantId == savedTenant.id)
              l.copyWith(
                tenantName: savedTenant.name,
                tenantPhone: savedTenant.phone,
                tenantAddress: savedTenant.address,
              )
            else
              l,
        ];
        _payments = [
          for (final p in _payments)
            if (p.tenantId == savedTenant.id ||
                _leaseById[p.leaseId]?.tenantId == savedTenant.id)
              p.copyWith(tenantName: savedTenant.name)
            else
              p,
        ];
      },
      dirty: const {'tenants', 'leases', 'payments'},
      persistDemo: true,
    );

    return (tenant: savedTenant, lease: enrichedLease);
  }

  /// Sanitized diagnostic logger for operation stages (never logs credentials,
  /// tokens, tenant PII, or document contents).
  void _logStage(
    String op,
    String stage, {
    int? attempt,
    int? elapsedMs,
    int? count,
    String? code,
  }) {
    if (!kDebugMode) return;
    final parts = <String>[
      '[$op] stage=$stage',
      if (attempt != null) 'attempt=$attempt',
      if (elapsedMs != null) 'ms=$elapsedMs',
      if (count != null) 'count=$count',
      if (code != null && code.isNotEmpty) 'code=$code',
    ];
    debugPrint(parts.join(' '));
  }

  void _logMoveInStage(
    String stage, {
    int? attempt,
    int? elapsedMs,
    String? code,
  }) => _logStage(
    'moveIn',
    stage,
    attempt: attempt,
    elapsedMs: elapsedMs,
    code: code,
  );

  /// Atomically creates a tenant, creates their initial lease, and updates
  /// flat occupancy via `move_in_tenant` RPC (1 round-trip, durable
  /// account-scoped idempotency key, and bounded automatic retry/reconciliation
  /// on transient or ambiguous failures).
  Future<({Tenant tenant, Lease lease})> moveIn(
    Tenant tenant,
    Lease leaseTemplate, {
    String? requestKey,
    void Function(String status)? onStatusChanged,
  }) async {
    if (_movingIn) {
      throw const CrudFailure('A move-in submission is already in progress.');
    }
    _movingIn = true;
    try {
      return await _moveInInternal(
        tenant,
        leaseTemplate,
        requestKey: requestKey,
        onStatusChanged: onStatusChanged,
      );
    } finally {
      _movingIn = false;
    }
  }

  /// Exact request-bound metadata reconciliation for Move-In with attachments.
  /// Queries flats, leases, and metadata-only tenants (zero Base64 bytes) and
  /// recovers ONLY when EVERY unique client-assigned request-bound document ID
  /// from this exact Move-In request is present verbatim on the server tenant
  /// AND all tenant/lease fields match. Never fuzzy-matches without unique IDs;
  /// attachment-free Move-Ins use PostgreSQL's `app.move_in_requests` ledger
  /// directly via `move_in_tenant`.
  Future<
    ({
      ({Tenant tenant, Lease lease, Flat flat})? matched,
      bool occupiedByOther,
    })
  > _reconcileMoveInFromServer(
    Tenant tenant,
    Lease leaseTemplate,
    Set<int> priorLeaseIds, {
    required List<String> expectedDocIds,
    required bool allowExistingLeaseMatch,
  }) async {
    if (expectedDocIds.isEmpty) {
      return (matched: null, occupiedByOther: false);
    }
    try {
      final results = await Future.wait([
        _api.getFlats(),
        _api.getLeases(),
        _api.getTenants(),
      ]).timeout(const Duration(seconds: 8));
      final serverFlats = results[0] as List<Flat>;
      final serverLeases = results[1] as List<Lease>;
      final serverTenants = results[2] as List<Tenant>;

      final activeOnFlat = serverLeases
          .where((l) => l.flatId == leaseTemplate.flatId && l.moveOutDate == null)
          .firstOrNull;
      if (activeOnFlat == null) {
        return (matched: null, occupiedByOther: false);
      }
      if (!allowExistingLeaseMatch &&
          activeOnFlat.id != null &&
          priorLeaseIds.contains(activeOnFlat.id)) {
        return (matched: null, occupiedByOther: true);
      }
      final serverTenant = serverTenants
          .where((t) => t.id == activeOnFlat.tenantId)
          .firstOrNull;
      if (serverTenant == null) {
        return (matched: null, occupiedByOther: true);
      }
      final serverDocIds = serverTenant.documents
          .map((d) => (d['id'] ?? '').trim())
          .where((id) => id.isNotEmpty)
          .toSet();
      final exactDocsMatch = expectedDocIds.every(serverDocIds.contains);
      final sameMoveIn =
          exactDocsMatch &&
          serverTenant.name.trim() == tenant.name.trim() &&
          serverTenant.phone.trim() == tenant.phone.trim() &&
          serverTenant.phone2.trim() == tenant.phone2.trim() &&
          serverTenant.ksebNo.trim() == tenant.ksebNo.trim() &&
          serverTenant.address.trim() == tenant.address.trim() &&
          activeOnFlat.leaseStart == leaseTemplate.leaseStart &&
          activeOnFlat.leaseEnd == leaseTemplate.leaseEnd &&
          (activeOnFlat.monthlyRent - leaseTemplate.monthlyRent).abs() < 0.005 &&
          activeOnFlat.advanceMonths == leaseTemplate.advanceMonths &&
          (activeOnFlat.securityDeposit - leaseTemplate.securityDeposit).abs() <
              0.005;
      if (!sameMoveIn) {
        return (matched: null, occupiedByOther: true);
      }
      final rawFlat =
          serverFlats.where((f) => f.id == leaseTemplate.flatId).firstOrNull ??
          getFlat(leaseTemplate.flatId) ??
          Flat(
            id: leaseTemplate.flatId,
            buildingId: leaseTemplate.buildingId ?? 0,
            flatNumber: leaseTemplate.flatNumber ?? '',
            status: 'occupied',
          );
      final serverFlat = _flatWithStatus(rawFlat, 'occupied');
      return (
        matched: (tenant: serverTenant, lease: activeOnFlat, flat: serverFlat),
        occupiedByOther: false,
      );
    } catch (_) {
      return (matched: null, occupiedByOther: false);
    }
  }

  Future<({Tenant tenant, Lease lease})> _moveInInternal(
    Tenant tenant,
    Lease leaseTemplate, {
    String? requestKey,
    void Function(String status)? onStatusChanged,
  }) async {
    final totalSw = Stopwatch()..start();
    if (!validRent(leaseTemplate.monthlyRent) ||
        leaseTemplate.changes.isNotEmpty) {
      throw const CrudFailure('Enter a valid agreed rent');
    }

    onStatusChanged?.call('Saving tenant details...');

    final fp = AppConfig.isDemoMode
        ? null
        : _moveInFingerprint(tenant, leaseTemplate);
    final pending = fp == null ? null : await _store.getPendingMoveIn(fp);
    final isRecoveryRetry =
        (requestKey != null && requestKey.isNotEmpty) || pending != null;

    if (!isRecoveryRetry &&
        _activeLeaseByFlat.containsKey(leaseTemplate.flatId)) {
      throw const CrudFailure('This flat is already occupied.');
    }

    final Tenant createdTenant;
    final Lease createdLease;
    Flat? updatedFlat;

    if (AppConfig.isDemoMode) {
      createdTenant = await _store.insertTenant(tenant);
      final lease = leaseTemplate.copyWith(
        tenantId: createdTenant.id!,
        tenantName: createdTenant.name,
        tenantPhone: createdTenant.phone,
        tenantAddress: createdTenant.address,
      );
      createdLease = await _store.insertLease(lease);
      _isOnline = true;
    } else {
      final key = (requestKey != null && requestKey.isNotEmpty)
          ? requestKey
          : (pending?.key ?? newPaymentKey());
      final assignedDocIds = <String>[];
      final docsWithIds = <Map<String, String>>[];
      for (var i = 0; i < tenant.documents.length; i++) {
        final d = tenant.documents[i];
        final existingId = (d['id'] ?? '').trim();
        final pendingId =
            (pending != null &&
                pending.key == key &&
                i < pending.docIds.length &&
                pending.docIds[i].trim().isNotEmpty)
            ? pending.docIds[i].trim()
            : '';
        final assignedId = existingId.isNotEmpty
            ? existingId
            : (pendingId.isNotEmpty ? pendingId : 'doc_${key}_$i');
        assignedDocIds.add(assignedId);
        docsWithIds.add({...d, 'id': assignedId});
      }
      final tenantToSend = tenant.documents.isEmpty
          ? tenant
          : Tenant(
              id: tenant.id,
              name: tenant.name,
              phone: tenant.phone,
              phone2: tenant.phone2,
              ksebNo: tenant.ksebNo,
              address: tenant.address,
              idProof: tenant.idProof,
              documents: docsWithIds,
              amenities: tenant.amenities,
              leases: tenant.leases,
              updatedAt: tenant.updatedAt,
            );
      final gen = _sessionGen;
      final epoch = SupabaseConfig.sessionEpoch;
      final effectiveTimeout = _effectiveUploadTimeout(
        moveInTimeout,
        tenantToSend.documents,
      );
      final payloadKB = _documentsPayloadKB(tenantToSend.documents);
      final hasLargeDocuments = payloadKB > 0;
      final canReconcileByDocIds =
          hasLargeDocuments && assignedDocIds.isNotEmpty;
      final priorLeaseIds = _leases
          .where((l) => l.flatId == leaseTemplate.flatId && l.id != null)
          .map((l) => l.id!)
          .toSet();
      await _store.savePendingMoveIn(fp!, key, docIds: assignedDocIds);

      bool sessionStillValid() =>
          !_disposed &&
          gen == _sessionGen &&
          epoch == SupabaseConfig.sessionEpoch;

      ({Tenant tenant, Lease lease, Flat flat})? rpcRes;

      // On a manual retry or post-refresh recovery with attachments, reconcile
      // lightweight server state strictly by exact request-bound docIds FIRST
      // to avoid re-uploading Base64 document payloads. Attachment-free
      // move-ins (< 1 KB) skip fuzzy reconciliation and go directly to
      // move_in_tenant so PostgreSQL's app.move_in_requests ledger adjudicates.
      if (isRecoveryRetry && canReconcileByDocIds) {
        onStatusChanged?.call('Checking whether your details were saved...');
        final check = await _reconcileMoveInFromServer(
          tenantToSend,
          leaseTemplate,
          priorLeaseIds,
          expectedDocIds: assignedDocIds,
          allowExistingLeaseMatch: true,
        );
        if (!sessionStillValid()) {
          _logMoveInStage('cancelled_session_change', attempt: 0);
          throw const CrudFailure('Session changed. Move-in cancelled.');
        }
        if (check.matched != null) {
          _logMoveInStage('reconcile_recovered', attempt: 0);
          rpcRes = check.matched;
        } else if (check.occupiedByOther) {
          unawaited(_store.clearPendingMoveInKey(fp));
          throw const CrudFailure('This flat is already occupied.');
        }
      }

      var attempt = 0;
      while (rpcRes == null) {
        if (!sessionStillValid()) {
          _logMoveInStage('cancelled_session_change', attempt: attempt);
          throw const CrudFailure('Session changed. Move-in cancelled.');
        }
        attempt++;
        if (attempt > 1 || isRecoveryRetry) {
          onStatusChanged?.call('Checking whether your details were saved...');
        }
        final attemptSw = Stopwatch()..start();
        _logMoveInStage(
          'rpc_start',
          attempt: attempt,
          code: 'payloadKB=$payloadKB',
        );
        Timer? slowNoticeTimer;
        if (attempt == 1 &&
            !isRecoveryRetry &&
            effectiveTimeout >= const Duration(seconds: 5)) {
          slowNoticeTimer = Timer(const Duration(seconds: 4), () {
            if (sessionStillValid()) {
              onStatusChanged?.call('Your connection is slow. Please wait...');
            }
          });
        }
        try {
          rpcRes = await _api
              .moveInTenant(
                requestKey: key,
                tenant: tenantToSend,
                lease: leaseTemplate,
              )
              .timeout(effectiveTimeout);
          slowNoticeTimer?.cancel();
          _logMoveInStage(
            'rpc_ok',
            attempt: attempt,
            elapsedMs: attemptSw.elapsedMilliseconds,
          );
          if (!sessionStillValid()) {
            _logMoveInStage('discarded_session_change', attempt: attempt);
            throw const CrudFailure('Session changed. Move-in cancelled.');
          }
          break;
        } on PostgrestException catch (e) {
          slowNoticeTimer?.cancel();
          final errCode = e.code ?? 'postgrest';
          _logMoveInStage(
            'rpc_postgrest_err',
            attempt: attempt,
            elapsedMs: attemptSw.elapsedMilliseconds,
            code: errCode,
          );
          if (!sessionStillValid()) {
            throw const CrudFailure('Session changed. Move-in cancelled.');
          }
          // Clear pending key ONLY for this fingerprint on definitive rejections.
          if (_isDefinitiveRejection(e)) {
            unawaited(_store.clearPendingMoveInKey(fp));
            throw CrudFailure(_friendlyCrudError('move in tenant', e));
          }
          // Reconcile server state strictly by exact docIds before re-upload.
          if (canReconcileByDocIds) {
            onStatusChanged?.call('Checking whether your details were saved...');
            final check = await _reconcileMoveInFromServer(
              tenantToSend,
              leaseTemplate,
              priorLeaseIds,
              expectedDocIds: assignedDocIds,
              allowExistingLeaseMatch: isRecoveryRetry,
            );
            if (!sessionStillValid()) {
              throw const CrudFailure('Session changed. Move-in cancelled.');
            }
            if (check.matched != null) {
              _logMoveInStage('reconcile_recovered', attempt: attempt);
              rpcRes = check.matched;
              break;
            }
            if (check.occupiedByOther) {
              unawaited(_store.clearPendingMoveInKey(fp));
              throw const CrudFailure('This flat is already occupied.');
            }
          }
          if (!hasLargeDocuments && attempt - 1 < moveInRetryDelays.length) {
            await Future<void>.delayed(moveInRetryDelays[attempt - 1]);
            if (!sessionStillValid()) {
              _logMoveInStage('cancelled_during_backoff', attempt: attempt);
              throw const CrudFailure('Session changed. Move-in cancelled.');
            }
            continue;
          }
          _isOnline = false;
          unawaited(loadAll());
          throw const CrudFailure(
            'The server did not confirm move-in in time. Your request was preserved — tap Save again or refresh to verify without creating duplicates.',
            uncertainOutcome: true,
          );
        } on TimeoutException {
          slowNoticeTimer?.cancel();
          _logMoveInStage(
            'rpc_timeout',
            attempt: attempt,
            elapsedMs: attemptSw.elapsedMilliseconds,
            code: 'timeout',
          );
          if (!sessionStillValid()) {
            throw const CrudFailure('Session changed. Move-in cancelled.');
          }
          // Authoritative metadata-only reconciliation strictly by exact
          // request-bound docIds FIRST: recovers a committed upload without
          // re-uploading large document bytes.
          if (canReconcileByDocIds) {
            onStatusChanged?.call('Checking whether your details were saved...');
            final check = await _reconcileMoveInFromServer(
              tenantToSend,
              leaseTemplate,
              priorLeaseIds,
              expectedDocIds: assignedDocIds,
              allowExistingLeaseMatch: isRecoveryRetry,
            );
            if (!sessionStillValid()) {
              throw const CrudFailure('Session changed. Move-in cancelled.');
            }
            if (check.matched != null) {
              _logMoveInStage('reconcile_recovered', attempt: attempt);
              rpcRes = check.matched;
              break;
            }
            if (check.occupiedByOther) {
              unawaited(_store.clearPendingMoveInKey(fp));
              throw const CrudFailure('This flat is already occupied.');
            }
          }
          // Never blindly re-upload multi-KB/MB Base64 document payloads while
          // the original timed-out upload may still be running on a slow uplink.
          if (!hasLargeDocuments && attempt - 1 < moveInRetryDelays.length) {
            await Future<void>.delayed(moveInRetryDelays[attempt - 1]);
            if (!sessionStillValid()) {
              _logMoveInStage('cancelled_during_backoff', attempt: attempt);
              throw const CrudFailure('Session changed. Move-in cancelled.');
            }
            continue;
          }
          _isOnline = false;
          unawaited(loadAll());
          throw const CrudFailure(
            'Your connection timed out before confirmation. Your details may still be saving — refresh or tap Save again to verify without re-uploading duplicates.',
            uncertainOutcome: true,
          );
        } catch (e) {
          slowNoticeTimer?.cancel();
          if (e is CrudFailure) rethrow;
          _logMoveInStage(
            'rpc_err',
            attempt: attempt,
            elapsedMs: attemptSw.elapsedMilliseconds,
            code: e.runtimeType.toString(),
          );
          if (!sessionStillValid()) {
            throw const CrudFailure('Session changed. Move-in cancelled.');
          }
          if (canReconcileByDocIds) {
            onStatusChanged?.call('Checking whether your details were saved...');
            final check = await _reconcileMoveInFromServer(
              tenantToSend,
              leaseTemplate,
              priorLeaseIds,
              expectedDocIds: assignedDocIds,
              allowExistingLeaseMatch: isRecoveryRetry,
            );
            if (!sessionStillValid()) {
              throw const CrudFailure('Session changed. Move-in cancelled.');
            }
            if (check.matched != null) {
              _logMoveInStage('reconcile_recovered', attempt: attempt);
              rpcRes = check.matched;
              break;
            }
            if (check.occupiedByOther) {
              unawaited(_store.clearPendingMoveInKey(fp));
              throw const CrudFailure('This flat is already occupied.');
            }
          }
          if (!hasLargeDocuments && attempt - 1 < moveInRetryDelays.length) {
            await Future<void>.delayed(moveInRetryDelays[attempt - 1]);
            if (!sessionStillValid()) {
              _logMoveInStage('cancelled_during_backoff', attempt: attempt);
              throw const CrudFailure('Session changed. Move-in cancelled.');
            }
            continue;
          }
          _isOnline = false;
          unawaited(loadAll());
          throw const CrudFailure(
            'Connection lost while completing move-in. Tap Save again or refresh to safely verify without creating duplicates.',
            uncertainOutcome: true,
          );
        }
      }

      final resolvedMoveIn = rpcRes;
      if (resolvedMoveIn == null) {
        throw const CrudFailure(
          'Could not confirm move-in. Refresh to verify.',
          uncertainOutcome: true,
        );
      }
      createdTenant = resolvedMoveIn.tenant;
      createdLease = resolvedMoveIn.lease;
      updatedFlat = resolvedMoveIn.flat;
      _isOnline = true;
      unawaited(_store.clearPendingMoveInKey(fp));
    }

    final enriched = _enrichLease(
      createdLease.copyWith(
        tenantName: createdTenant.name,
        tenantPhone: createdTenant.phone,
        tenantAddress: createdTenant.address,
      ),
    );
    await _commitConfirmed(() {
      final hasTenant = _tenants.any((t) => t.id == createdTenant.id);
      _tenants = hasTenant
          ? [
              for (final t in _tenants)
                if (t.id == createdTenant.id) createdTenant else t,
            ]
          : [..._tenants, createdTenant];

      final hasLease = _leases.any((l) => l.id == enriched.id);
      _leases = hasLease
          ? [
              for (final l in _leases)
                if (l.id == enriched.id) enriched else l,
            ]
          : [..._leases, enriched];

      final i = _flats.indexWhere((f) => f.id == enriched.flatId);
      if (i != -1) {
        final existingFlat = _flats[i];
        final flatFromServer = updatedFlat;
        _flats[i] = flatFromServer != null
            ? _flatWithBuildingName(
                flatFromServer,
                flatFromServer.buildingName ?? existingFlat.buildingName,
              )
            : _flatWithStatus(existingFlat, 'occupied');
      }
    }, dirty: const {'tenants', 'leases', 'flats'});
    _logMoveInStage('commit_done', elapsedMs: totalSw.elapsedMilliseconds);
    return (tenant: createdTenant, lease: enriched);
  }

  Future<Lease> updateLease(Lease l) async {
    if (l.moveOutDate != null) {
      throw const CrudFailure(
        'Historical moved-out leases cannot be modified.',
      );
    }
    final Lease saved;
    final before = getLease(l.id!);
    if (before == null ||
        before.moveOutDate != null ||
        before.monthlyRent != l.monthlyRent ||
        before.flatId != l.flatId ||
        before.tenantId != l.tenantId ||
        ((before.leaseStart != l.leaseStart ||
                before.advanceMonths != l.advanceMonths) &&
            (before.changes.isNotEmpty ||
                getPaymentsByLease(l.id!).isNotEmpty))) {
      throw const CrudFailure(
        'Cannot alter a financial agreement. Use Change Rent.',
      );
    }
    l = l.copyWith(changes: before.changes);
    if (AppConfig.isDemoMode) {
      await _store.updateLease(l);
      saved = l;
      _isOnline = true;
    } else {
      try {
        saved = await _api.updateLease(l);
        _isOnline = true;
      } catch (e) {
        throw CrudFailure(_friendlyCrudError('update lease', e));
      }
    }
    final enriched = _enrichLease(saved);
    await _commitConfirmed(() {
      _leases = [
        for (final x in _leases)
          if (x.id == enriched.id) enriched else x,
      ];
    }, dirty: const {'leases'});
    return enriched;
  }

  Lease _enrichLease(Lease l) {
    final tenant = _tenantById[l.tenantId];
    final flat = _flatById[l.flatId];
    final building = flat != null
        ? _buildingById[flat.buildingId]
        : (l.buildingId != null ? _buildingById[l.buildingId!] : null);
    return l.copyWith(
      tenantName: (l.tenantName == null || l.tenantName!.isEmpty)
          ? tenant?.name
          : l.tenantName,
      tenantPhone: (l.tenantPhone == null || l.tenantPhone!.isEmpty)
          ? tenant?.phone
          : l.tenantPhone,
      tenantAddress: (l.tenantAddress == null || l.tenantAddress!.isEmpty)
          ? tenant?.address
          : l.tenantAddress,
      flatNumber: (l.flatNumber == null || l.flatNumber!.isEmpty)
          ? flat?.flatNumber
          : l.flatNumber,
      buildingId: l.buildingId ?? flat?.buildingId ?? building?.id,
      buildingName: (l.buildingName == null || l.buildingName!.isEmpty)
          ? (building?.buildingName ?? flat?.buildingName)
          : l.buildingName,
    );
  }

  RentPayment _enrichPayment(RentPayment p) {
    final lease = _leaseById[p.leaseId];
    final tenantId = p.tenantId ?? lease?.tenantId;
    final flatId = p.flatId ?? lease?.flatId;
    final tenant = tenantId != null ? _tenantById[tenantId] : null;
    final flat = flatId != null ? _flatById[flatId] : null;
    final buildingId = p.buildingId ?? lease?.buildingId ?? flat?.buildingId;
    final building = buildingId != null ? _buildingById[buildingId] : null;
    return p.copyWith(
      tenantId: tenantId,
      flatId: flatId,
      buildingId: buildingId,
      tenantName: (p.tenantName == null || p.tenantName!.isEmpty)
          ? (tenant?.name ?? lease?.tenantName)
          : p.tenantName,
      flatNumber: (p.flatNumber == null || p.flatNumber!.isEmpty)
          ? (flat?.flatNumber ?? lease?.flatNumber)
          : p.flatNumber,
      buildingName: (p.buildingName == null || p.buildingName!.isEmpty)
          ? (building?.buildingName ??
                lease?.buildingName ??
                flat?.buildingName)
          : p.buildingName,
    );
  }

  // --- Leases ---
  Future<Lease> createLease(Lease l) async {
    if (!validRent(l.monthlyRent) || l.changes.isNotEmpty) {
      throw const CrudFailure('Enter a valid agreed rent');
    }
    Lease result;
    if (AppConfig.isDemoMode) {
      result = await _store.insertLease(l);
      _isOnline = true;
    } else {
      try {
        result = await _api.createLease(l);
        _isOnline = true;
      } catch (_) {
        _isOnline = false;
        throw const CrudFailure('Could not save lease. Refresh and retry.');
      }
    }
    final enriched = _enrichLease(result);
    _commit(() {
      _leases = [..._leases, enriched];
      if (enriched.moveOutDate == null) {
        final i = _flats.indexWhere((f) => f.id == l.flatId);
        if (i != -1) _flats[i] = _flatWithStatus(_flats[i], 'occupied');
      }
    }, dirty: const {'leases', 'flats'});
    return enriched;
  }

  Lease? _buildLocalMovedOutLease(int leaseId, String date) {
    for (final l in _leases) {
      if (l.id == leaseId) {
        return l.copyWith(moveOutDate: date);
      }
    }
    return null;
  }

  Future<void> moveOut(int leaseId, String date) async {
    Lease? updated;
    if (AppConfig.isDemoMode) {
      await _store.moveOutLease(leaseId, date);
      updated = _buildLocalMovedOutLease(leaseId, date);
      _isOnline = true;
    } else {
      try {
        updated = await _api
            .moveOut(leaseId, date)
            .timeout(const Duration(seconds: 20));
        _isOnline = true;
      } on PostgrestException catch (e) {
        if (_isDefinitiveRejection(e)) {
          throw CrudFailure(_friendlyCrudError('save move-out', e));
        }
        _isOnline = false;
        unawaited(loadAll());
        throw const CrudFailure(
          'Could not confirm move-out. Refreshing to verify whether move-out was saved.',
          uncertainOutcome: true,
        );
      } on TimeoutException {
        _isOnline = false;
        unawaited(loadAll());
        throw const CrudFailure(
          'Move-out timed out before confirmation. Refreshing to verify whether move-out was saved.',
          uncertainOutcome: true,
        );
      } catch (_) {
        _isOnline = false;
        unawaited(loadAll());
        throw const CrudFailure(
          'Connection lost while saving move-out. Refresh to verify before retrying.',
          uncertainOutcome: true,
        );
      }
    }
    final result = updated != null
        ? _enrichLease(updated.copyWith(changes: getLease(leaseId)?.changes))
        : null;
    _commit(() {
      if (result != null) {
        _leases = [
          for (final l in _leases)
            if (l.id == leaseId) result else l,
        ];
        final fi = _flats.indexWhere((f) => f.id == result.flatId);
        if (fi != -1) _flats[fi] = _flatWithStatus(_flats[fi], 'vacant');
      }
    }, dirty: const {'leases', 'flats'});
  }

  // --- Payments ---

  bool _savingFinance = false;
  Future<T> _financialWrite<T>(Future<T> Function() save) async {
    if (_savingFinance) throw const CrudFailure('Another save is in progress.');
    _savingFinance = true;
    try {
      return await save();
    } finally {
      _savingFinance = false;
    }
  }

  bool _samePaymentPayload(
    RentPayment existing,
    RentPayment candidate,
    Lease lease,
  ) {
    final existingAdv = existing.advanceCredit ?? 0;
    final candidateAdv = candidate.advanceCredit ?? 0;
    final expectedRent =
        candidate.monthlyRent ??
        lease.rate(DateTime(candidate.year, candidate.month));
    return existing.leaseId == candidate.leaseId &&
        existing.month == candidate.month &&
        existing.year == candidate.year &&
        existing.paymentDate == candidate.paymentDate &&
        existing.paymentMethod == candidate.paymentMethod &&
        existing.monthlyRent != null &&
        (existing.monthlyRent! - expectedRent).abs() < 0.005 &&
        (existing.amount - candidate.amount).abs() < 0.005 &&
        (existing.amountPaid - candidate.amountPaid).abs() < 0.005 &&
        (existing.discount - candidate.discount).abs() < 0.005 &&
        (existingAdv - candidateAdv).abs() < 0.005 &&
        (existing.balance - candidate.balance).abs() < 0.005;
  }

  /// Checks whether any request keys in [batch] already exist in [existing].
  /// Returns the existing rows ONLY when every item has a unique key matching
  /// an existing row's complete financial payload; throws [CrudFailure] on
  /// partial, duplicate, or payload-mismatched reuse.
  List<RentPayment>? _recoverByPaymentKey(
    List<RentPayment> existing,
    List<RentPayment> batch,
    Lease lease,
  ) {
    final byKey = <String, RentPayment>{
      for (final p in existing)
        if (p.paymentKey != null) p.paymentKey!: p,
    };
    final matched = <RentPayment>[];
    final seenKeys = <String>{};
    var foundAny = false;
    for (final item in batch) {
      final k = item.paymentKey;
      if (k == null) continue;
      if (!seenKeys.add(k)) {
        throw const CrudFailure(
          'Payment request key already used for a different payment.',
        );
      }
      final prev = byKey[k];
      if (prev != null) {
        foundAny = true;
        if (!_samePaymentPayload(prev, item, lease)) {
          throw const CrudFailure(
            'Payment request key already used for a different payment.',
          );
        }
        matched.add(prev);
      }
    }
    if (!foundAny) return null;
    if (matched.length != batch.length) {
      throw const CrudFailure(
        'Payment request key already used for a different payment.',
      );
    }
    return matched;
  }

  /// Refreshes ONLY the specified lease and its payments (2 lightweight queries
  /// in 1 parallel RTT) instead of downloading all 5 tables + tenant base64 docs.
  Future<bool> _reconcileLeasePayments(int leaseId) async {
    final sw = Stopwatch()..start();
    final gen = _sessionGen;
    try {
      final res = await Future.wait<Object>([
        _api.getLease(leaseId),
        _api.getPayments(leaseId: leaseId),
      ]);
      if (gen != _sessionGen) return false;
      final freshLease = _enrichLease(res[0] as Lease);
      final freshLeasePayments = (res[1] as List<RentPayment>)
          .map(_enrichPayment)
          .toList();
      _isOnline = true;
      _applyCommitState(() {
        _leases = [
          for (final x in _leases)
            if (x.id == leaseId) freshLease else x,
        ];
        _payments = [
          ..._payments.where((p) => p.leaseId != leaseId),
          ...freshLeasePayments,
        ];
      });
      unawaited(
        _mirror(const {'leases', 'payments'}).catchError((Object _) {}),
      );
      final confirmedKeys = freshLeasePayments
          .map((p) => p.paymentKey)
          .whereType<String>()
          .where((k) => k.isNotEmpty)
          .toSet();
      if (confirmedKeys.isNotEmpty) {
        unawaited(
          _store
              .pruneConfirmedPendingPaymentKeys(confirmedKeys)
              .catchError((Object _) {}),
        );
      }
      _logStage(
        'collectRent',
        'reconcile_lease_ok',
        elapsedMs: sw.elapsedMilliseconds,
        count: freshLeasePayments.length,
      );
      return true;
    } catch (e) {
      _logStage(
        'collectRent',
        'reconcile_lease_fallback',
        elapsedMs: sw.elapsedMilliseconds,
        code: e.runtimeType.toString(),
      );
      await loadAll();
      return _isOnline;
    }
  }

  Future<RentPayment> addPayment(RentPayment p) async =>
      (await addPaymentsBatch([p])).single;
  Future<List<RentPayment>> addPaymentsBatch(
    List<RentPayment> batch,
  ) => _financialWrite(() async {
    final totalSw = Stopwatch()..start();
    if (batch.isEmpty) return <RentPayment>[];
    final calcSw = Stopwatch()..start();
    final l = getLease(batch.first.leaseId)!;
    final previous = getPaymentsByLease(l.id!);

    // Reuse any durable pending payment keys persisted before a browser
    // refresh or ambiguous network failure for this exact financial payload.
    final payFp = AppConfig.isDemoMode
        ? null
        : _paymentBatchFingerprint(l, batch);
    final persistedKeys = payFp == null
        ? null
        : await _store.getPendingPaymentKeys(payFp);
    final effectiveBatch =
        (persistedKeys != null && persistedKeys.length == batch.length)
        ? [
            for (var i = 0; i < batch.length; i++)
              batch[i].copyWith(paymentKey: persistedKeys[i]),
          ]
        : batch;

    final localRecovered = _recoverByPaymentKey(_payments, effectiveBatch, l);
    if (localRecovered != null) {
      if (payFp != null) unawaited(_store.clearPendingPaymentKeys(payFp));
      _logStage(
        'collectRent',
        'local_key_recovered',
        elapsedMs: totalSw.elapsedMilliseconds,
        count: localRecovered.length,
      );
      return localRecovered.map(_enrichPayment).toList();
    }
    if (persistedKeys != null && persistedKeys.length == batch.length) {
      // Reconcile server state FIRST before re-submitting after a browser
      // refresh or ambiguous failure.
      final reconciled = await _reconcileLeasePayments(l.id!);
      if (reconciled && _isOnline) {
        final freshLease = getLease(l.id!) ?? l;
        final recovered = _recoverByPaymentKey(
          _payments,
          effectiveBatch,
          freshLease,
        );
        if (recovered != null) {
          unawaited(_store.clearPendingPaymentKeys(payFp));
          _logStage(
            'collectRent',
            'persisted_key_recovered',
            elapsedMs: totalSw.elapsedMilliseconds,
            count: recovered.length,
          );
          return recovered.map(_enrichPayment).toList();
        }
      }
    }

    final rows = <RentPayment>[];
    final keys = _payments.map((p) => p.paymentKey).whereType<String>().toSet();
    DateTime? lastPeriod;
    var seq = _payments.fold<int>(0, (n, p) => (p.id ?? 0) > n ? p.id! : n);
    for (final p in effectiveBatch) {
      final rate = l.rate(DateTime(p.year, p.month));
      if (p.leaseId != l.id ||
          (p.monthlyRent != null && p.monthlyRent != rate)) {
        throw const CrudFailure('Lease changed. Refresh before collecting.');
      }
      if (p.month < 1 ||
          p.month > 12 ||
          !p.amount.isFinite ||
          !p.balance.isFinite ||
          !p.amountPaid.isFinite ||
          p.amountPaid < 0 ||
          !p.discount.isFinite ||
          p.discount < 0) {
        throw const CrudFailure('Invalid payment.');
      }
      final preview = RentCalculator.previewCollection(
        lease: l,
        monthlyRent: rate,
        leasePayments: [...previous, ...rows],
        payMonth: p.month,
        payYear: p.year,
        enteredDiscount: p.discount,
        enteredPaid: p.amountPaid,
      );
      final advance = p.advanceCredit ?? 0;
      final key = p.paymentKey ?? newPaymentKey();
      final period = DateTime(p.year, p.month);
      if (!keys.add(key) ||
          (lastPeriod != null && !period.isAfter(lastPeriod))) {
        throw const PaymentReview();
      }
      lastPeriod = period;
      if (preview.originalRent <= 0 ||
          (p.amountPaid == 0 && p.discount == 0) ||
          (p.amountPaid == 0 && preview.remainingPayableBeforeEntry > 0.005) ||
          !advance.isFinite ||
          advance < 0 ||
          [
            p.amountPaid,
            p.discount,
            advance,
          ].any((n) => n != 0 && !validRent(n))) {
        throw const CrudFailure('Enter a valid payment or full discount.');
      }
      if (l.moveOutDate != null &&
          (advance > 0 || preview.advancePayment > 0.005 || preview.settled)) {
        throw const CrudFailure(
          'Cannot collect advance payment after move-out.',
        );
      }
      if (preview.settled &&
          !(p.advanceOnly && advance > 0 && batch.length == 1)) {
        throw const CrudFailure('Rent Already Settled');
      }
      if ((advance - preview.advancePayment).abs() > 0.005 ||
          (advance > 0 && (p.paymentKey == null || p != effectiveBatch.last))) {
        throw const CrudFailure(
          'Confirm the advance credit before recording it.',
        );
      }
      if ((p.discount > preview.maxNewDiscount + 0.005 ||
          (p.amount - preview.remainingPayableBeforeEntry).abs() > 0.005 ||
          (p.balance - preview.remainingBalance).abs() > 0.005)) {
        throw const CrudFailure('Balance changed. Refresh before collecting.');
      }
      rows.add(
        p.copyWith(
          id: ++seq,
          monthlyRent: rate,
          paymentKey: key,
          advanceCredit: advance,
          balance: preview.remainingBalance,
        ),
      );
    }
    _logStage(
      'collectRent',
      'validate_calc',
      elapsedMs: calcSw.elapsedMilliseconds,
      count: rows.length,
    );
    if (payFp != null) {
      await _store.savePendingPaymentKeys(
        payFp,
        rows.map((r) => r.paymentKey!).toList(),
      );
    }
    final List<RentPayment> saved;
    final rpcSw = Stopwatch()..start();
    try {
      saved = AppConfig.isDemoMode
          ? rows
          : await _api
                .recordBatch(l, previous, rows)
                .timeout(const Duration(seconds: 25));
      _logStage(
        'collectRent',
        'rpc_ok',
        elapsedMs: rpcSw.elapsedMilliseconds,
        count: saved.length,
      );
    } on TimeoutException {
      _logStage(
        'collectRent',
        'rpc_timeout',
        elapsedMs: rpcSw.elapsedMilliseconds,
        code: 'timeout',
      );
      final reconciled = await _reconcileLeasePayments(l.id!);
      if (reconciled && _isOnline) {
        final freshLease = getLease(l.id!) ?? l;
        final recovered = _recoverByPaymentKey(_payments, rows, freshLease);
        if (recovered != null) {
          if (payFp != null) unawaited(_store.clearPendingPaymentKeys(payFp));
          _logStage(
            'collectRent',
            'timeout_key_recovered',
            elapsedMs: totalSw.elapsedMilliseconds,
            count: recovered.length,
          );
          return recovered.map(_enrichPayment).toList();
        }
      }
      _isOnline = false;
      throw const CrudFailure(
        'Payment confirmation timed out. Please refresh to verify whether the payment was recorded before retrying.',
        uncertainOutcome: true,
      );
    } on PostgrestException catch (e) {
      _logStage(
        'collectRent',
        'rpc_postgrest_err',
        elapsedMs: rpcSw.elapsedMilliseconds,
        code: e.code ?? 'postgrest',
      );
      if (e.code != 'P0001' && e.code != '23505') {
        if (payFp != null && _isDefinitiveRejection(e)) {
          unawaited(_store.clearPendingPaymentKeys(payFp));
        }
        rethrow;
      }
      // Targeted single-lease reconciliation avoids downloading all 5 tables +
      // base64 tenant attachments when verifying a payment conflict or retry.
      final reconciled = await _reconcileLeasePayments(l.id!);
      if (!reconciled || !_isOnline) {
        throw const CrudFailure(
          'Cannot verify payment. Reconnect and refresh before retrying.',
          uncertainOutcome: true,
        );
      }
      final freshLease = getLease(l.id!) ?? l;
      final recovered = _recoverByPaymentKey(_payments, rows, freshLease);
      if (recovered != null) {
        if (payFp != null) unawaited(_store.clearPendingPaymentKeys(payFp));
        _logStage(
          'collectRent',
          'server_key_recovered',
          elapsedMs: totalSw.elapsedMilliseconds,
          count: recovered.length,
        );
        return recovered.map(_enrichPayment).toList();
      }
      if (payFp != null) unawaited(_store.clearPendingPaymentKeys(payFp));
      if (e.code == '23505') {
        throw const CrudFailure(
          'Payment request key already used for a different payment.',
        );
      }
      throw const PaymentReview();
    } catch (e) {
      _logStage(
        'collectRent',
        'rpc_err',
        elapsedMs: rpcSw.elapsedMilliseconds,
        code: e.runtimeType.toString(),
      );
      if (!AppConfig.isDemoMode && e is! CrudFailure) {
        final reconciled = await _reconcileLeasePayments(l.id!);
        if (reconciled && _isOnline) {
          final freshLease = getLease(l.id!) ?? l;
          final recovered = _recoverByPaymentKey(_payments, rows, freshLease);
          if (recovered != null) {
            if (payFp != null) unawaited(_store.clearPendingPaymentKeys(payFp));
            _logStage(
              'collectRent',
              'err_key_recovered',
              elapsedMs: totalSw.elapsedMilliseconds,
              count: recovered.length,
            );
            return recovered.map(_enrichPayment).toList();
          }
        }
        _isOnline = false;
        throw const CrudFailure(
          'Connection lost before payment confirmation. Your request key was saved — refresh or retry to verify without creating a duplicate payment.',
          uncertainOutcome: true,
        );
      }
      rethrow;
    }
    if (saved.length != batch.length) {
      throw const CrudFailure(
        'Payment response incomplete. Refresh to verify.',
        uncertainOutcome: true,
      );
    }
    if (payFp != null) unawaited(_store.clearPendingPaymentKeys(payFp));
    _isOnline = true;
    final commitSw = Stopwatch()..start();
    final enriched = saved.map(_enrichPayment).toList();
    final savedIds = enriched.map((e) => e.id).whereType<int>().toSet();
    final all = [
      ..._payments.where((p) => !savedIds.contains(p.id)),
      ...enriched,
    ];
    await _saveFinance(_leases, all);
    _logStage(
      'collectRent',
      'commit_recalc_done',
      elapsedMs: commitSw.elapsedMilliseconds,
      count: enriched.length,
    );
    _logStage(
      'collectRent',
      'total_done',
      elapsedMs: totalSw.elapsedMilliseconds,
      count: enriched.length,
    );
    return enriched;
  });

  Future<void> _saveFinance(
    List<Lease> leases,
    List<RentPayment> payments,
  ) async {
    const financeTables = {'leases', 'payments'};
    if (AppConfig.isDemoMode) {
      await _store.saveAllFromApi(
        _buildings,
        _flats,
        _tenants,
        leases,
        payments,
        dirtyTables: financeTables,
      );
    }
    _applyCommitState(() {
      _leases = leases;
      _payments = payments;
    });
    if (!AppConfig.isDemoMode) {
      unawaited(
        _mirror(financeTables).catchError((Object _) {
          _error = 'Saved online. Could not refresh local cache.';
          _safeNotify();
        }),
      );
    }
  }

  Future<void> changeRent(Lease lease, RentChange? old, RentChange? next) =>
      _financialWrite(() async {
        if (getLease(lease.id!) != lease) {
          throw const CrudFailure('Lease changed. Reopen the form.');
        }
        final payments = getPaymentsByLease(lease.id!);
        final candidate = RentCalculator.revise(
          lease,
          payments,
          old,
          next,
          indiaNow(),
        );
        final changes = AppConfig.isDemoMode
            ? candidate.changes
            : await _api.changeRate(lease, payments, old, next);
        if (changes.length != candidate.changes.length) {
          throw const CrudFailure('Schedule changed. Refresh to review.');
        }
        _isOnline = true;
        await _saveFinance([
          for (final l in _leases)
            if (l.id == lease.id) l.copyWith(changes: changes) else l,
        ], _payments);
      });
  Future<void> acknowledge(List<int> ids) => _financialWrite(() async {
    if (!AppConfig.isDemoMode) await _api.acknowledge(ids);
    await _saveFinance([
      for (final l in _leases)
        l.copyWith(
          changes: [
            for (final c in l.changes)
              if (ids.contains(c.id))
                RentChange(c.id, c.date, c.amount, acknowledged: true)
              else
                c,
          ],
        ),
    ], _payments);
  });

  List<Map<String, dynamic>> _computeDueLocally() {
    final result = <int, Map<String, dynamic>>{};
    for (var lease in _leases.where((l) => l.moveOutDate == null)) {
      final tenant = getTenant(lease.tenantId);
      if (tenant == null) continue;
      final flat = getFlat(lease.flatId);
      if (flat == null) continue;
      final due = computeLeaseDues(lease).pendingRent;
      final rent = rentFor(lease);
      if (due > 0) {
        final key = lease.id ?? -lease.tenantId;
        result[key] = {
          'leaseId': lease.id,
          'tenantId': lease.tenantId,
          'tenantName': tenant.name,
          'flatNumber': flat.flatNumber,
          'dueAmount': due,
          'monthsDue': rent > 0 ? (due / rent).ceil() : 0,
        };
      }
    }
    return result.values.toList();
  }

  Future<void> retrySync() async {
    _error = null;
    if (!_serverVerified) _loading = true;
    _safeNotify();
    if (AppConfig.isDemoMode) {
      await loadAll();
      return;
    }
    try {
      await _store.clearPendingOps();
      await loadAll();
    } catch (e) {
      _error = 'Sync failed — still offline';
      _loading = false;
      _safeNotify();
    }
  }

  Future<void> flushPersistence() => _store.flush();

  /// Deliberately resets demo data and reloads state in demo mode.
  Future<void> resetDemoData() async {
    if (!AppConfig.isDemoMode) return;
    _loading = true;
    _error = null;
    notifyListeners();
    await demo.resetDemoData(_store);
    _buildings = [];
    _flats = [];
    _tenants = [];
    _leases = [];
    _payments = [];
    _amenitiesCatalog = [];
    _hydrated = false;
    _writeVersion++;
    _reindex();
    await loadAll();
  }

  Building? getBuilding(int id) => _buildingById[id];
  Flat? getFlat(int id) => _flatById[id];
  Tenant? getTenant(int id) => _tenantById[id];
  Lease? getLease(int id) => _leaseById[id];

  double rentFor(Lease lease) => lease.currentRent;
  double occupiedRent(Flat flat) =>
      _activeLeaseByFlat[flat.id]?.currentRent ?? 0;
  void refreshPeriod() => _applyCommitState(() {}, dataChange: false);

  Lease? getActiveLeaseByFlat(int flatId) => _activeLeaseByFlat[flatId];
  List<Lease> getLeasesByTenant(int tenantId) =>
      _leasesByTenant[tenantId] ?? const <Lease>[];
  List<Lease> getLeasesByFlat(int flatId) =>
      _leasesByFlat[flatId] ?? const <Lease>[];
  List<Flat> getFlatsByBuilding(int buildingId) =>
      _flatsByBuilding[buildingId] ?? const <Flat>[];
  List<RentPayment> getPaymentsByLease(int leaseId) =>
      _paymentsByLease[leaseId] ?? const <RentPayment>[];

  ({double pendingRent, double advanceAmount}) computeLeaseDues(Lease lease) {
    _ensureFreshBillingPeriod();
    final id = lease.id;
    final canUseCache = id != null && identical(lease, _leaseById[id]);
    if (canUseCache) {
      final cached = _leaseDuesCache[id];
      if (cached != null) return cached;
    }
    final payments = id != null
        ? (_paymentsByLease[id] ?? const <RentPayment>[])
        : const <RentPayment>[];
    final now = clockOverrideForTesting != null
        ? clockOverrideForTesting!()
        : indiaNow();
    final result = RentCalculator.computeLeaseDues(
      lease: lease,
      monthlyRent: lease.rate(now),
      payments: payments,
      asOf: now,
    );
    final summary = (
      pendingRent: result.pendingRent,
      advanceAmount: result.advanceAmount,
    );
    if (canUseCache) {
      _leaseDuesCache[id] = summary;
    }
    return summary;
  }

  RentCollectionProgress get portfolioCollectionProgress {
    _ensureFreshBillingPeriod();
    final now = clockOverrideForTesting != null
        ? clockOverrideForTesting!()
        : indiaNow();
    return _portfolioProgressCache ??= RentCalculator.computeCollectionProgress(
      activeLeases: _leases.where((l) => l.moveOutDate == null),
      rentForLease: (l) => l.rate(now),
      paymentsForLease: getPaymentsByLease,
      asOf: now,
    );
  }

  RentCollectionProgress buildingCollectionProgress(int buildingId) {
    _ensureFreshBillingPeriod();
    final cached = _buildingProgressCache[buildingId];
    if (cached != null) return cached;
    final now = clockOverrideForTesting != null
        ? clockOverrideForTesting!()
        : indiaNow();
    final buildingFlats = _flatsByBuilding[buildingId] ?? const <Flat>[];
    final activeLeases = <Lease>[
      for (final f in buildingFlats)
        if (f.id != null && _activeLeaseByFlat[f.id!] != null)
          _activeLeaseByFlat[f.id!]!,
    ];
    final computed = RentCalculator.computeCollectionProgress(
      activeLeases: activeLeases,
      rentForLease: (l) => l.rate(now),
      paymentsForLease: getPaymentsByLease,
      asOf: now,
    );
    _buildingProgressCache[buildingId] = computed;
    return computed;
  }

  Future<void> addAmenityToCatalog(Map<String, dynamic> amenity) async {
    await _store.addAmenityToCatalog(amenity);
    _amenitiesCatalog = await _store.getAmenitiesCatalog();
    notifyListeners();
  }

  Future<void> removeAmenityFromCatalog(String name) async {
    await _store.removeAmenityFromCatalog(name);
    _amenitiesCatalog = await _store.getAmenitiesCatalog();
    notifyListeners();
  }
}
