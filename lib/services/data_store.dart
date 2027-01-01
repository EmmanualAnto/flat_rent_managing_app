import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../app_config.dart';
import '../models/flat_model.dart';

class DataStore {
  static final DataStore _instance = DataStore._internal();
  factory DataStore() => _instance;
  DataStore._internal();

  List<Building> _buildings = [];
  List<Flat> _flats = [];
  List<Tenant> _tenants = [];
  List<Lease> _leases = [];
  List<RentPayment> _payments = [];
  List<Map<String, dynamic>> _pendingOps = [];
  List<Map<String, dynamic>> _amenitiesCatalog = [];
  int _bSeq = 0, _fSeq = 0, _tSeq = 0, _lSeq = 0, _pSeq = 0;
  bool _loaded = false;
  bool _prefsOk = true;
  bool _demoSeeded = false;
  String _namespace = 'default';
  int _namespaceVersion = 0;
  int _lastMirroredVersion = 0;
  SharedPreferences? _prefs;
  Future<void>? _persistQueue;
  final Set<String> _dirtyKeys = <String>{};

  /// Monotonic token incremented whenever the active account/namespace changes.
  int get namespaceVersion => _namespaceVersion;

  static const Set<String> allTables = {
    'buildings',
    'flats',
    'tenants',
    'leases',
    'payments',
    'pendingOps',
    'amenitiesCatalog',
    'meta',
  };

  static const String _demoUsersKey = 'demo_users';
  static const String _demoUserSeqKey = 'demo_user_seq';
  static final RegExp _usernamePattern = RegExp(r'^[A-Za-z0-9._-]{3,32}$');

  String _k(String key) => '${_namespace}_$key';

  void activateForUser(String userId, String username) {
    final envPrefix = AppConfig.isDemoMode
        ? ''
        : '${AppConfig.current.environmentLabel}_';
    _namespace = '$envPrefix$userId';
    _buildings = [];
    _flats = [];
    _tenants = [];
    _leases = [];
    _payments = [];
    _pendingOps = [];
    _amenitiesCatalog = [];
    _bSeq = 0; _fSeq = 0; _tSeq = 0; _lSeq = 0; _pSeq = 0;
    _loaded = false;
    _demoSeeded = false;
    _prefsOk = true;
    _namespaceVersion++;
    _lastMirroredVersion = 0;
    _prefs=null; _persistQueue=null; _dirtyKeys.clear();
  }

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    if (!_prefsOk) { _loaded = true; return; }
    try {
      final prefs=_prefs??=await SharedPreferences.getInstance();
      _buildings = _decodeList(prefs.getString(_k('buildings')), Building.fromMap);
      _flats = _decodeList(prefs.getString(_k('flats')), Flat.fromMap);
      _tenants = _decodeList(prefs.getString(_k('tenants')), Tenant.fromMap);
      _leases = _decodeList(prefs.getString(_k('leases')), Lease.fromMap);
      _payments = _decodeList(prefs.getString(_k('payments')), RentPayment.fromMap);
      _pendingOps = _decodeListRaw(prefs.getString(_k('pendingOps')));
      _amenitiesCatalog = _decodeListRaw(prefs.getString(_k('amenitiesCatalog')));
      _demoSeeded = prefs.getBool(_k('demoSeeded')) ?? false;
      _bSeq = prefs.getInt(_k('bSeq')) ?? _buildings.fold(0, (m, b) => b.id != null && b.id! > m ? b.id! : m);
      _fSeq = prefs.getInt(_k('fSeq')) ?? _flats.fold(0, (m, f) => f.id != null && f.id! > m ? f.id! : m);
      _tSeq = prefs.getInt(_k('tSeq')) ?? _tenants.fold(0, (m, t) => t.id != null && t.id! > m ? t.id! : m);
      _lSeq = prefs.getInt(_k('lSeq')) ?? _leases.fold(0, (m, l) => l.id != null && l.id! > m ? l.id! : m);
      _pSeq = prefs.getInt(_k('pSeq')) ?? _payments.fold(0, (m, p) => p.id != null && p.id! > m ? p.id! : m);
    } catch (_) { _prefsOk = false; }
    _loaded = true;
  }

  List<T> _decodeList<T>(String? json, T Function(Map<String, dynamic>) fromMap) {
    if (json == null || json.isEmpty) return [];
    return (jsonDecode(json) as List).map((e) => fromMap(e as Map<String, dynamic>)).toList();
  }

  List<Map<String, dynamic>> _decodeListRaw(String? json) {
    if (json == null || json.isEmpty) return [];
    return (jsonDecode(json) as List).cast<Map<String, dynamic>>();
  }

  Future<void> _persist([Set<String>? dirty]) async {
    if (!_prefsOk) throw StateError('Storage unavailable');
    _dirtyKeys.addAll(dirty ?? allTables);
    // Chain writes so overlapping saves don't race each other.
    final ns = _namespace;
    final version = _namespaceVersion;
    final previous = _persistQueue;
    final next = previous == null
        ? _writeNow(ns, version)
        : previous.then((_) => _writeNow(ns, version));
    late final Future<void> queued;
    queued = next.catchError((Object _) {}).whenComplete(() {
      if (identical(_persistQueue, queued)) _persistQueue = null;
    });
    _persistQueue = queued;
    return next;
  }

  /// Strips base64 `data` from tenant documents when persisting live-mode cache
  /// so local storage never retains multi-MB sensitive attachments.
  static Map<String, dynamic> _tenantCacheMap(Tenant t) {
    final map = t.toMap();
    if (AppConfig.isDemoMode) return map;
    map['documents'] = t.documents.map((d) {
      final rawData = d['data'] ?? '';
      final hasData = rawData.isNotEmpty
          ? 'true'
          : (d['hasData'] ?? 'false');
      var size = d['size'] ?? '';
      if (size.isEmpty && rawData.isNotEmpty) {
        final pad = rawData.endsWith('==') ? 2 : (rawData.endsWith('=') ? 1 : 0);
        size = '${(((rawData.length * 3) ~/ 4) - pad).clamp(0, 1 << 30)}';
      }
      return <String, String>{
        if ((d['id'] ?? '').isNotEmpty) 'id': d['id']!,
        'name': d['name'] ?? '',
        'fileName': d['fileName'] ?? '',
        'type': d['type'] ?? '',
        'mime': d['mime'] ?? '',
        if (size.isNotEmpty) 'size': size,
        'hasData': hasData,
      };
    }).toList();
    return map;
  }

  Future<void> _writeNow(String ns, int version) async {
    if (!_prefsOk || ns != _namespace || version != _namespaceVersion) return;
    final dirty = Set<String>.from(_dirtyKeys);
    _dirtyKeys.clear();
    if (dirty.isEmpty) return;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      // Serialize and write only the tables that actually changed so mutating
      // a building/flat/lease/payment never re-encodes tenant base64 docs.
      final futures = <Future<Object?>>[
        if (dirty.contains('buildings'))
          prefs.setString(_k('buildings'), jsonEncode(_buildings.map((b) => b.toMap()).toList())),
        if (dirty.contains('flats'))
          prefs.setString(_k('flats'), jsonEncode(_flats.map((f) => f.toMap()).toList())),
        if (dirty.contains('tenants'))
          prefs.setString(_k('tenants'), jsonEncode(_tenants.map(_tenantCacheMap).toList())),
        if (dirty.contains('leases'))
          prefs.setString(_k('leases'), jsonEncode(_leases.map((l) => l.toMap()).toList())),
        if (dirty.contains('payments'))
          prefs.setString(_k('payments'), jsonEncode(_payments.map((p) => p.toMap()).toList())),
        if (dirty.contains('pendingOps'))
          prefs.setString(_k('pendingOps'), jsonEncode(_pendingOps)),
        if (dirty.contains('amenitiesCatalog'))
          prefs.setString(_k('amenitiesCatalog'), jsonEncode(_amenitiesCatalog)),
        if (dirty.contains('meta')) ...[
          prefs.setBool(_k('demoSeeded'), _demoSeeded),
          prefs.setInt(_k('bSeq'), _bSeq),
          prefs.setInt(_k('fSeq'), _fSeq),
          prefs.setInt(_k('tSeq'), _tSeq),
          prefs.setInt(_k('lSeq'), _lSeq),
          prefs.setInt(_k('pSeq'), _pSeq),
        ],
      ];
      final writes = await Future.wait<Object?>(futures);
      if (writes.contains(false)) throw StateError('Could not save local data');
    } catch (_) {
      _dirtyKeys.addAll(dirty);
      _loaded = false;
      rethrow;
    }
  }

  // --- Buildings ---
  Future<List<Building>> getBuildings() async { await _ensureLoaded(); return List.unmodifiable(_buildings); }
  Future<Building?> getBuilding(int id) async { await _ensureLoaded(); try { return _buildings.firstWhere((b) => b.id == id); } catch (_) { return null; } }
  Future<Building> insertBuilding(Building b) async {
    await _ensureLoaded();
    final n = Building(id: ++_bSeq, buildingName: b.buildingName, address: b.address, area: b.area, caretakerName: b.caretakerName, caretakerPhone: b.caretakerPhone, securityPhone: b.securityPhone);
    _buildings.add(n); _addPendingOp('insert', 'building', n.toMap()); await _persist(); return n;
  }
  Future<void> updateBuilding(Building b) async { await _ensureLoaded(); final i = _buildings.indexWhere((x) => x.id == b.id); if (i != -1) { _buildings[i] = b; _addPendingOp('update', 'building', b.toMap()); await _persist(); } }
  Future<void> deleteBuilding(int id) async { await _ensureLoaded(); _buildings.removeWhere((b) => b.id == id); _addPendingOp('delete', 'building', {'id': id}); await _persist(); }

  // --- Flats ---
  Future<List<Flat>> getFlats({int? buildingId}) async {
    await _ensureLoaded();
    if (buildingId != null) {
      return List.unmodifiable(_flats.where((f) => f.buildingId == buildingId));
    }
    return List.unmodifiable(_flats);
  }
  Future<Flat?> getFlat(int id) async { await _ensureLoaded(); try { return _flats.firstWhere((f) => f.id == id); } catch (_) { return null; } }
  Future<Flat> insertFlat(Flat f) async {
    await _ensureLoaded();
    final n = Flat(id: ++_fSeq, buildingId: f.buildingId, flatNumber: f.flatNumber, floor: f.floor, monthlyRent: f.monthlyRent, status: f.status);
    _flats.add(n); _addPendingOp('insert', 'flat', n.toMap()); await _persist(); return n;
  }
  Future<void> updateFlat(Flat f) async { await _ensureLoaded(); final i = _flats.indexWhere((x) => x.id == f.id); if (i != -1) { _flats[i] = f; _addPendingOp('update', 'flat', f.toMap()); await _persist(); } }
  Future<void> deleteFlat(int id) async { await _ensureLoaded(); _flats.removeWhere((f) => f.id == id); _addPendingOp('delete', 'flat', {'id': id}); await _persist(); }

  // --- Tenants ---
  Future<List<Tenant>> getTenants() async { await _ensureLoaded(); return List.unmodifiable(_tenants); }
  Future<Tenant?> getTenant(int id) async { await _ensureLoaded(); try { return _tenants.firstWhere((t) => t.id == id); } catch (_) { return null; } }
  Future<Tenant> insertTenant(Tenant t) async {
    await _ensureLoaded();
    final n = Tenant(
      id: ++_tSeq,
      name: t.name,
      phone: t.phone,
      phone2: t.phone2,
      ksebNo: t.ksebNo,
      address: t.address,
      idProof: t.idProof,
      documents: t.documents.map((d) => Map<String, String>.from(d)).toList(),
      amenities: t.amenities.map((a) => Map<String, dynamic>.from(a)).toList(),
    );
    _tenants.add(n); _addPendingOp('insert', 'tenant', n.toMap()); await _persist(); return n;
  }
  Future<void> updateTenant(Tenant t) async {
    await _ensureLoaded();
    final i = _tenants.indexWhere((x) => x.id == t.id);
    if (i != -1) {
      final cloned = Tenant(
        id: t.id,
        name: t.name,
        phone: t.phone,
        phone2: t.phone2,
        ksebNo: t.ksebNo,
        address: t.address,
        idProof: t.idProof,
        documents: t.documents.map((d) => Map<String, String>.from(d)).toList(),
        amenities: t.amenities.map((a) => Map<String, dynamic>.from(a)).toList(),
        leases: t.leases,
      );
      _tenants[i] = cloned;
      _addPendingOp('update', 'tenant', cloned.toMap());
      await _persist();
    }
  }
  Future<void> deleteTenant(int id) async { await _ensureLoaded(); _tenants.removeWhere((t) => t.id == id); _addPendingOp('delete', 'tenant', {'id': id}); await _persist(); }

  // --- Leases ---
  Future<List<Lease>> getLeases() async { await _ensureLoaded(); return List.unmodifiable(_leases); }
  Future<Lease?> getLease(int id) async { await _ensureLoaded(); try { return _leases.firstWhere((l) => l.id == id); } catch (_) { return null; } }
  Future<Lease?> getActiveLeaseByFlat(int flatId) async { await _ensureLoaded(); try { return _leases.firstWhere((l) => l.flatId == flatId && l.moveOutDate == null); } catch (_) { return null; } }
  Future<Lease> insertLease(Lease l) async {
    await _ensureLoaded();
    final flat = _flats.firstWhere((f) => f.id == l.flatId, orElse: () => Flat(buildingId: 0, flatNumber: ''));
    final bld = _buildings.firstWhere((b) => b.id == flat.buildingId, orElse: () => Building(buildingName: ''));
    final tenant = _tenants.firstWhere((t) => t.id == l.tenantId, orElse: () => Tenant(name: '', phone: ''));
    final n = Lease(id: ++_lSeq, tenantId: l.tenantId, flatId: l.flatId, leaseStart: l.leaseStart, leaseEnd: l.leaseEnd, monthlyRent: l.monthlyRent, advanceMonths: l.advanceMonths, securityDeposit: l.securityDeposit, moveOutDate: l.moveOutDate, flatNumber: flat.flatNumber.isNotEmpty ? flat.flatNumber : l.flatNumber, buildingName: bld.buildingName.isNotEmpty ? bld.buildingName : l.buildingName, buildingId: flat.buildingId != 0 ? flat.buildingId : l.buildingId, tenantName: tenant.name.isNotEmpty ? tenant.name : l.tenantName, tenantPhone: tenant.phone.isNotEmpty ? tenant.phone : l.tenantPhone);
    _leases.add(n);
    final fi = _flats.indexWhere((f) => f.id == l.flatId);
    if (fi != -1 && l.moveOutDate == null) _flats[fi] = Flat(id: _flats[fi].id, buildingId: _flats[fi].buildingId, flatNumber: _flats[fi].flatNumber, floor: _flats[fi].floor, monthlyRent: _flats[fi].monthlyRent, status: 'occupied');
    _addPendingOp('insert', 'lease', n.toMap()); await _persist(); return n;
  }
  Future<void> updateLease(Lease l) async {
    await _ensureLoaded();
    final i = _leases.indexWhere((x) => x.id == l.id);
    if (i != -1) {
      _leases[i] = l;
      _addPendingOp('update', 'lease', l.toMap());
      await _persist();
    }
  }

  Future<void> moveOutLease(int leaseId, String date) async {
    await _ensureLoaded();
    final i = _leases.indexWhere((l) => l.id == leaseId);
    if (i != -1) {
      final old = _leases[i];
      _leases[i]=old.copyWith(moveOutDate:date);
      final fi = _flats.indexWhere((f) => f.id == old.flatId);
      if (fi != -1) _flats[fi] = Flat(id: _flats[fi].id, buildingId: _flats[fi].buildingId, flatNumber: _flats[fi].flatNumber, floor: _flats[fi].floor, monthlyRent: _flats[fi].monthlyRent, status: 'vacant');
      _addPendingOp('moveOut', 'lease', {'id': leaseId, 'moveOutDate': date}); await _persist();
    }
  }

  // --- Payments ---
  Future<List<RentPayment>> getPayments({int? leaseId}) async {
    await _ensureLoaded();
    var r = _payments.toList();
    if (leaseId != null) r = r.where((p) => p.leaseId == leaseId).toList();
    r.sort((a, b) => b.year != a.year ? b.year - a.year : b.month - a.month);
    return List.unmodifiable(r);
  }
  Future<RentPayment> insertPayment(RentPayment p) async {
    await _ensureLoaded();
    final n = p.copyWith(id: ++_pSeq);
    _payments.add(n); _addPendingOp('insert', 'payment', n.toMap()); await _persist(); return n;
  }

  // --- Pending Ops ---
  void _addPendingOp(String action, String table, Map<String, dynamic> data) {
    // Offline demo mode never syncs to a remote backend.
    if (AppConfig.isDemoMode) return;
    _pendingOps.add({'action': action, 'table': table, 'data': data, 'timestamp': DateTime.now().toIso8601String()});
  }

  Future<List<Map<String, dynamic>>> getPendingOps() async { await _ensureLoaded(); return List.unmodifiable(_pendingOps); }

  Future<void> clearPendingOps() async {
    await _ensureLoaded();
    if (_pendingOps.isEmpty) return;
    _pendingOps.clear();
    await _persist(const {'pendingOps'});
  }

  static const int _maxPendingEntries = 24;

  Future<Map<String, Map<String, dynamic>>> _readPendingMap(
    String bucket,
  ) async {
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      final raw = prefs.getString(_k(bucket));
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return {};
      // Multi-entry format: { "entries": { "<fp>": { ... } } }
      final entries = decoded['entries'];
      if (entries is Map) {
        final out = <String, Map<String, dynamic>>{};
        entries.forEach((k, v) {
          if (k is String && v is Map) {
            out[k] = Map<String, dynamic>.from(v);
          }
        });
        return out;
      }
      // Backwards-compatible migration from legacy single-slot { "fp": ..., ... }.
      final legacyFp = decoded['fp'];
      if (legacyFp is String && legacyFp.isNotEmpty) {
        final copy = Map<String, dynamic>.from(decoded)..remove('fp');
        copy.putIfAbsent('ts', () => DateTime.now().millisecondsSinceEpoch);
        return {legacyFp: copy};
      }
    } catch (_) {}
    return {};
  }

  Future<void> _writePendingMap(
    String bucket,
    Map<String, Map<String, dynamic>> map,
  ) async {
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      if (map.isEmpty) {
        await prefs.remove(_k(bucket));
        return;
      }
      if (map.length > _maxPendingEntries) {
        final ordered = map.entries.toList()
          ..sort(
            (a, b) =>
                ((a.value['ts'] as num?)?.toInt() ?? 0).compareTo(
                  (b.value['ts'] as num?)?.toInt() ?? 0,
                ),
          );
        while (ordered.length > _maxPendingEntries) {
          map.remove(ordered.removeAt(0).key);
        }
      }
      await prefs.setString(_k(bucket), jsonEncode({'entries': map}));
    } catch (_) {}
  }

  /// Account-scoped multi-entry durable move-in idempotency store (stores ONLY
  /// non-reversible fingerprints, opaque request keys, and request-bound doc IDs
  /// — never tenant PII or attachment bytes).
  Future<({String key, List<String> docIds})?> getPendingMoveIn(
    String fingerprint,
  ) async {
    final map = await _readPendingMap('pendingMoveIn');
    final entry = map[fingerprint];
    if (entry == null || entry['key'] is! String) return null;
    final rawIds = entry['docIds'];
    final docIds = rawIds is List ? rawIds.map((e) => '$e').toList() : <String>[];
    return (key: entry['key'] as String, docIds: docIds);
  }

  Future<String?> getPendingMoveInKey(String fingerprint) async =>
      (await getPendingMoveIn(fingerprint))?.key;

  Future<void> savePendingMoveIn(
    String fingerprint,
    String key, {
    List<String> docIds = const [],
  }) async {
    final map = await _readPendingMap('pendingMoveIn');
    map[fingerprint] = {
      'key': key,
      if (docIds.isNotEmpty) 'docIds': docIds,
      'ts': DateTime.now().millisecondsSinceEpoch,
    };
    await _writePendingMap('pendingMoveIn', map);
  }

  Future<void> savePendingMoveInKey(String fingerprint, String key) =>
      savePendingMoveIn(fingerprint, key);

  Future<void> clearPendingMoveInKey([String? fingerprint]) async {
    if (fingerprint == null) {
      await _writePendingMap('pendingMoveIn', {});
      return;
    }
    final map = await _readPendingMap('pendingMoveIn');
    if (map.remove(fingerprint) != null) {
      await _writePendingMap('pendingMoveIn', map);
    }
  }

  /// Account-scoped multi-entry durable document-upload idempotency store
  /// (stores ONLY fingerprint, opaque request key, and request-bound doc IDs).
  Future<({String key, List<String> docIds})?> getPendingDocUpload(
    String fingerprint,
  ) async {
    final map = await _readPendingMap('pendingDocUpload');
    final entry = map[fingerprint];
    if (entry == null || entry['key'] is! String) return null;
    final rawIds = entry['docIds'];
    final docIds = rawIds is List ? rawIds.map((e) => '$e').toList() : <String>[];
    return (key: entry['key'] as String, docIds: docIds);
  }

  Future<String?> getPendingDocUploadKey(String fingerprint) async =>
      (await getPendingDocUpload(fingerprint))?.key;

  Future<void> savePendingDocUpload(
    String fingerprint,
    String key, {
    List<String> docIds = const [],
  }) async {
    final map = await _readPendingMap('pendingDocUpload');
    map[fingerprint] = {
      'key': key,
      if (docIds.isNotEmpty) 'docIds': docIds,
      'ts': DateTime.now().millisecondsSinceEpoch,
    };
    await _writePendingMap('pendingDocUpload', map);
  }

  Future<void> savePendingDocUploadKey(String fingerprint, String key) =>
      savePendingDocUpload(fingerprint, key);

  Future<void> clearPendingDocUploadKey([String? fingerprint]) async {
    if (fingerprint == null) {
      await _writePendingMap('pendingDocUpload', {});
      return;
    }
    final map = await _readPendingMap('pendingDocUpload');
    if (map.remove(fingerprint) != null) {
      await _writePendingMap('pendingDocUpload', map);
    }
  }

  /// Account-scoped multi-entry durable rent-payment idempotency store.
  Future<List<String>?> getPendingPaymentKeys(String fingerprint) async {
    final map = await _readPendingMap('pendingPayment');
    final entry = map[fingerprint];
    if (entry == null || entry['keys'] is! List) return null;
    return (entry['keys'] as List).map((e) => '$e').toList();
  }

  Future<void> savePendingPaymentKeys(
    String fingerprint,
    List<String> keys,
  ) async {
    final map = await _readPendingMap('pendingPayment');
    map[fingerprint] = {
      'keys': keys,
      'ts': DateTime.now().millisecondsSinceEpoch,
    };
    await _writePendingMap('pendingPayment', map);
  }

  Future<void> clearPendingPaymentKeys([String? fingerprint]) async {
    if (fingerprint == null) {
      await _writePendingMap('pendingPayment', {});
      return;
    }
    final map = await _readPendingMap('pendingPayment');
    if (map.remove(fingerprint) != null) {
      await _writePendingMap('pendingPayment', map);
    }
  }

  /// Prunes ONLY persisted payment-key entries whose keys are all authoritatively
  /// confirmed present on the server, leaving unresolved operations intact.
  Future<void> pruneConfirmedPendingPaymentKeys(
    Set<String> confirmedPaymentKeys,
  ) async {
    if (confirmedPaymentKeys.isEmpty) return;
    final map = await _readPendingMap('pendingPayment');
    if (map.isEmpty) return;
    var changed = false;
    final toRemove = <String>[];
    for (final e in map.entries) {
      final rawKeys = e.value['keys'];
      if (rawKeys is List &&
          rawKeys.isNotEmpty &&
          rawKeys.every((k) => confirmedPaymentKeys.contains('$k'))) {
        toRemove.add(e.key);
      }
    }
    for (final fp in toRemove) {
      map.remove(fp);
      changed = true;
    }
    if (changed) {
      await _writePendingMap('pendingPayment', map);
    }
  }

  Future<void> removePendingOp(int index) async { await _ensureLoaded(); if (index < _pendingOps.length) { _pendingOps.removeAt(index); await _persist(); } }

  // --- Amenities Catalog ---
  Future<List<Map<String, dynamic>>> getAmenitiesCatalog() async { await _ensureLoaded(); return List.unmodifiable(_amenitiesCatalog); }
  Future<void> addAmenityToCatalog(Map<String, dynamic> amenity) async {
    await _ensureLoaded();
    if (!_amenitiesCatalog.any((a) => a['name'] == amenity['name'])) {
      _amenitiesCatalog.add(amenity);
      await _persist();
    }
  }
  Future<void> removeAmenityFromCatalog(String name) async {
    await _ensureLoaded();
    _amenitiesCatalog.removeWhere((a) => a['name'] == name);
    await _persist();
  }

  // --- Bulk save from API ---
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
    if (expectedNamespaceVersion != null &&
        expectedNamespaceVersion != _namespaceVersion) {
      return;
    }
    await _ensureLoaded();
    if (expectedNamespaceVersion != null &&
        expectedNamespaceVersion != _namespaceVersion) {
      return;
    }
    if (writeVersion != null && writeVersion < _lastMirroredVersion) {
      // Never overwrite newer in-memory collections with an older snapshot,
      // but still persist any dirty tables from the delayed write using the
      // already-newer in-memory collections so cross-table writes are not lost.
      if (dirtyTables != null && dirtyTables.isNotEmpty) {
        await _persist({...dirtyTables, 'meta'});
      }
      return;
    }
    if (writeVersion != null) _lastMirroredVersion = writeVersion;
    // Own mutable copies so unmodifiable/caller-owned lists never break later mutations.
    _buildings = List<Building>.from(buildings);
    _flats = List<Flat>.from(flats);
    _tenants = List<Tenant>.from(tenants);
    _leases = List<Lease>.from(leases);
    _payments = List<RentPayment>.from(payments);
    _bSeq = _buildings.fold(_bSeq, (m, b) => b.id != null && b.id! > m ? b.id! : m);
    _fSeq = _flats.fold(_fSeq, (m, f) => f.id != null && f.id! > m ? f.id! : m);
    _tSeq = _tenants.fold(_tSeq, (m, t) => t.id != null && t.id! > m ? t.id! : m);
    _lSeq = _leases.fold(_lSeq, (m, l) => l.id != null && l.id! > m ? l.id! : m);
    _pSeq = _payments.fold(_pSeq, (m, p) => p.id != null && p.id! > m ? p.id! : m);
    await _persist(
      dirtyTables != null ? {...dirtyTables, 'meta'} : allTables,
    );
  }

  // --- Demo Mode State & Local User Management ---
  Future<bool> isDemoSeeded() async {
    await _ensureLoaded();
    return _demoSeeded;
  }

  Future<void> setDemoSeeded(bool value) async {
    await _ensureLoaded();
    _demoSeeded = value;
    await _persist();
  }

  Future<void> flush() => _persistQueue??Future.value();

  Future<void> clearAllForCurrentUser() async {
    await _ensureLoaded();
    _buildings = [];
    _flats = [];
    _tenants = [];
    _leases = [];
    _payments = [];
    _pendingOps = [];
    _amenitiesCatalog = [];
    _bSeq = 0;
    _fSeq = 0;
    _tSeq = 0;
    _lSeq = 0;
    _pSeq = 0;
    _demoSeeded = false;
    _namespaceVersion++;
    _lastMirroredVersion = 0;
    _persistQueue = null;
    _dirtyKeys.clear();
    await clearPendingMoveInKey();
    await clearPendingDocUploadKey();
    await clearPendingPaymentKeys();
    await _persist();
  }

  List<Map<String, dynamic>> _defaultDemoUsers() => [
        {
          'id': 1,
          'username': 'admin',
          'password': 'admin123',
          'name': 'Demo Admin',
          'role': 'admin',
          'is_active': true,
          'must_change_password': false,
          'last_login_at': DateTime.now().toIso8601String(),
          'created_at': DateTime.now().toIso8601String(),
        },
      ];

  Future<({List<Map<String, dynamic>> users, int seq})> _loadDemoUsersStore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_demoUsersKey);
      if (raw != null && raw.isNotEmpty) {
        final list = (jsonDecode(raw) as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        final maxId = list.fold<int>(
          0,
          (m, u) => ((u['id'] as num?)?.toInt() ?? 0) > m
              ? (u['id'] as num).toInt()
              : m,
        );
        final seq = prefs.getInt(_demoUserSeqKey) ?? maxId;
        return (users: list, seq: seq < maxId ? maxId : seq);
      }
    } catch (_) {}
    final defaults = _defaultDemoUsers();
    await _saveDemoUsersStore(defaults, 1);
    return (users: defaults, seq: 1);
  }

  Future<void> _saveDemoUsersStore(List<Map<String, dynamic>> users, int seq) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_demoUsersKey, jsonEncode(users));
      await prefs.setInt(_demoUserSeqKey, seq);
    } catch (_) {}
  }

  Map<String, dynamic> _publicDemoUser(Map<String, dynamic> u) => {
        'id': u['id'],
        'username': u['username'],
        'name': u['name'] ?? '',
        'role': u['role'] ?? 'user',
        'is_active': u['is_active'] ?? true,
        'must_change_password': u['must_change_password'] ?? false,
        'mustChangePassword': u['must_change_password'] ?? false,
        'last_login_at': u['last_login_at'],
        'created_at': u['created_at'],
      };

  Future<List<Map<String, dynamic>>> getDemoUsers() async {
    final store = await _loadDemoUsersStore();
    return store.users.map(_publicDemoUser).toList();
  }

  Future<Map<String, dynamic>?> findDemoUserById(int id) async {
    final store = await _loadDemoUsersStore();
    for (final u in store.users) {
      if ((u['id'] as num?)?.toInt() == id && (u['is_active'] ?? true) == true) {
        return _publicDemoUser(u);
      }
    }
    return null;
  }

  Future<({Map<String, dynamic>? user, String? error})> authenticateDemoUser(
    String username,
    String password,
  ) async {
    final trimmed = username.trim();
    if (trimmed.isEmpty || password.isEmpty) {
      return (user: null, error: 'Username and password are required');
    }
    final store = await _loadDemoUsersStore();
    final idx = store.users.indexWhere(
      (u) => (u['username'] as String? ?? '').toLowerCase() == trimmed.toLowerCase(),
    );
    if (idx == -1) {
      return (user: null, error: 'Invalid username or password');
    }
    final user = store.users[idx];
    if (user['is_active'] == false) {
      return (user: null, error: 'This account has been disabled');
    }
    if (user['password'] != password) {
      return (user: null, error: 'Invalid username or password');
    }
    store.users[idx] = {
      ...user,
      'last_login_at': DateTime.now().toIso8601String(),
    };
    await _saveDemoUsersStore(store.users, store.seq);
    return (user: _publicDemoUser(store.users[idx]), error: null);
  }

  Future<Map<String, dynamic>> createDemoUser({
    required String username,
    required String name,
    required String password,
    required String role,
  }) async {
    final trimmed = username.trim();
    if (!_usernamePattern.hasMatch(trimmed)) {
      throw ArgumentError(
        'Username must be 3-32 characters (letters, numbers, dot, dash or underscore)',
      );
    }
    if (password.isEmpty) {
      throw ArgumentError('Password cannot be empty');
    }
    if (role != 'admin' && role != 'user') {
      throw ArgumentError('Invalid role');
    }
    final store = await _loadDemoUsersStore();
    final exists = store.users.any(
      (u) => (u['username'] as String? ?? '').toLowerCase() == trimmed.toLowerCase(),
    );
    if (exists) {
      throw StateError('Username "$trimmed" is already taken');
    }
    final nextId = store.seq + 1;
    final created = <String, dynamic>{
      'id': nextId,
      'username': trimmed,
      'password': password,
      'name': name.trim(),
      'role': role,
      'is_active': true,
      'must_change_password': false,
      'last_login_at': null,
      'created_at': DateTime.now().toIso8601String(),
    };
    final updated = [...store.users, created];
    await _saveDemoUsersStore(updated, nextId);
    return _publicDemoUser(created);
  }

  Future<Map<String, dynamic>> updateDemoUser(
    int id, {
    String? name,
    String? role,
    String? password,
    bool? isActive,
    int? currentAdminId,
  }) async {
    final store = await _loadDemoUsersStore();
    final idx = store.users.indexWhere((u) => (u['id'] as num?)?.toInt() == id);
    if (idx == -1) {
      throw StateError('User not found');
    }
    if (role != null && role != 'admin' && role != 'user') {
      throw ArgumentError('Invalid role');
    }
    if (currentAdminId != null && id == currentAdminId && role != null && role != 'admin') {
      throw StateError('You cannot remove your own admin role');
    }
    if (currentAdminId != null && id == currentAdminId && isActive == false) {
      throw StateError('You cannot disable your own account');
    }
    if (password != null && password.isEmpty) {
      throw ArgumentError('Password cannot be empty');
    }
    final existing = store.users[idx];
    final updatedUser = <String, dynamic>{
      ...existing,
      if (name != null) 'name': name.trim(),
      'role': ?role,
      'password': ?password,
      'is_active': ?isActive,
      if (password != null) 'must_change_password': false,
    };
    store.users[idx] = updatedUser;
    await _saveDemoUsersStore(store.users, store.seq);
    return _publicDemoUser(updatedUser);
  }

  Future<void> deleteDemoUser(int id, {int? currentAdminId}) async {
    if (currentAdminId != null && id == currentAdminId) {
      throw StateError('You cannot delete your own account');
    }
    final store = await _loadDemoUsersStore();
    final idx = store.users.indexWhere((u) => (u['id'] as num?)?.toInt() == id);
    if (idx == -1) {
      throw StateError('User not found');
    }
    final target = store.users[idx];
    if (target['role'] == 'admin') {
      final activeAdmins = store.users
          .where((u) => u['role'] == 'admin' && (u['is_active'] ?? true) == true)
          .length;
      if (activeAdmins <= 1) {
        throw StateError('Cannot delete the last admin');
      }
    }
    store.users.removeAt(idx);
    await _saveDemoUsersStore(store.users, store.seq);
  }

  Future<void> changeDemoUserPassword(
    int id,
    String currentPassword,
    String newPassword,
  ) async {
    if (newPassword.isEmpty) {
      throw ArgumentError('Password cannot be empty');
    }
    final store = await _loadDemoUsersStore();
    final idx = store.users.indexWhere((u) => (u['id'] as num?)?.toInt() == id);
    if (idx == -1) {
      throw StateError('User not found');
    }
    if (store.users[idx]['password'] != currentPassword) {
      throw StateError('Current password is incorrect');
    }
    store.users[idx] = {
      ...store.users[idx],
      'password': newPassword,
      'must_change_password': false,
    };
    await _saveDemoUsersStore(store.users, store.seq);
  }

  Future<void> resetDemoUsers() async {
    await _saveDemoUsersStore(_defaultDemoUsers(), 1);
  }
}
