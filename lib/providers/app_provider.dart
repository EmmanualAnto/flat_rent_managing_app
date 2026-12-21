import 'dart:async';
import 'dart:collection';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../app_config.dart';
import '../demo_data.dart' as demo;
import '../models/flat_model.dart';
import '../services/api_service.dart';
import '../services/data_store.dart';
import '../utils/rent_calculator.dart';

class PaymentReview extends CrudFailure {
  const PaymentReview()
    : super(
        'Payment details changed. Review the refreshed balance before continuing.',
      );
}

class CrudFailure implements Exception {
  final String message;
  const CrudFailure(this.message);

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

  AppProvider({ApiService? api, DataStore? store})
    : _api = api ?? ApiService(),
      _store = store ?? DataStore();

  bool _loading = true;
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
  final Map<int, Building> _buildingById = {};
  final Map<int, Flat> _flatById = {};
  final Map<int, Tenant> _tenantById = {};
  final Map<int, Lease> _leaseById = {};
  final Map<int, Lease> _activeLeaseByFlat = {};
  final Map<int, List<Lease>> _leasesByFlat = {};
  final Map<int, List<Lease>> _leasesByTenant = {};
  final Map<int, List<RentPayment>> _paymentsByLease = {};

  bool get loading => _loading;
  bool get refreshing => _refreshing;
  bool get isOnline => _isOnline;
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
  int get occupiedFlats => _flats.where((f) => f.status == 'occupied').length;
  int get vacantFlats => _flats.where((f) => f.status == 'vacant').length;
  double get totalMonthlyRent =>
      _activeLeaseByFlat.values.fold<double>(0, (s, l) => s + rentFor(l));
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
    _buildingById.clear();
    _flatById.clear();
    _tenantById.clear();
    _leaseById.clear();
    _activeLeaseByFlat.clear();
    _leasesByFlat.clear();
    _leasesByTenant.clear();
    _paymentsByLease.clear();
    for (final b in _buildings) {
      if (b.id != null) _buildingById[b.id!] = b;
    }
    for (final f in _flats) {
      if (f.id != null) _flatById[f.id!] = f;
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
    for (final p in _payments) {
      _paymentsByLease.putIfAbsent(p.leaseId, () => []).add(p);
    }
  }

  String _friendlyCrudError(String action, Object error) {
    if (error is CrudFailure) return error.message;
    if (error is PostgrestException) {
      final code = error.code;
      if (code == '23503') {
        return 'Cannot complete $action because linked records exist in the database.';
      }
      if (code == '23505') {
        return 'A matching record already exists (${error.message}).';
      }
      if (code == '42501') {
        return 'You do not have permission to $action.';
      }
      if (error.message.trim().isNotEmpty) {
        return 'Failed to $action: ${error.message}';
      }
    }
    if (error is StateError) return error.message;
    return 'Failed to $action. Check your connection and try again.';
  }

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
    final future = _load().whenComplete(() => _loadFuture = null);
    _loadFuture = future;
    return future;
  }

  /// Called when a user session starts. Clears another user's cached data.
  Future<void> bindSession(String key) {
    if (_sessionKey == key) return loadAll();
    _sessionKey = key;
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
    _reindex();
    return loadAll();
  }

  Future<void> _load() async {
    if (!_hydrated) {
      // Show cached data immediately instead of a blocking spinner.
      if (_buildings.isEmpty &&
          _flats.isEmpty &&
          _tenants.isEmpty &&
          _leases.isEmpty &&
          _payments.isEmpty) {
        _loading = true;
        notifyListeners();
      }
      await _hydrate();
      final hasData =
          _buildings.isNotEmpty ||
          _flats.isNotEmpty ||
          _tenants.isNotEmpty ||
          _leases.isNotEmpty ||
          _payments.isNotEmpty;
      _loading = !hasData;
      notifyListeners();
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
      } finally {
        _loading = false;
        _refreshing = false;
        notifyListeners();
      }
      return;
    }

    _refreshing = true;
    notifyListeners();

    final versionAtStart = _writeVersion;
    try {
      final results = await Future.wait<Object>([
        _api.getBuildings(),
        _api.getFlats(),
        _api.getTenants(),
        _api.getLeases(),
        _api.getPayments(),
      ]);

      // If the user changed data while this request was in flight, keep the
      // optimistic local data instead of overwriting it with a stale snapshot.
      if (versionAtStart == _writeVersion) {
        _buildings = List<Building>.from(results[0] as List<Building>);
        _flats = List<Flat>.from(results[1] as List<Flat>);
        _tenants = List<Tenant>.from(results[2] as List<Tenant>);
        _leases = List<Lease>.from(results[3] as List<Lease>);
        _payments = List<RentPayment>.from(results[4] as List<RentPayment>);
        _isOnline = true;
        _error = null;
        _reindex();
        _writeVersion++;
        _loading = false;
        notifyListeners();
      }

      // These summaries are derived from data we already have, so compute
      // them locally instead of spending two more round-trips.
      _dueSummary = _computeDueLocally();
      _occupancy = {
        'totalFlats': totalFlats,
        'occupiedFlats': occupiedFlats,
        'vacantFlats': vacantFlats,
      };
      _amenitiesCatalog = await _store.getAmenitiesCatalog();
      _isOnline = true;
      _error = null;

      // Mirror to disk without blocking the UI, and never replay stale offline ops into live Supabase.
      unawaited(
        _store.saveAllFromApi(_buildings, _flats, _tenants, _leases, _payments),
      );
      unawaited(_store.clearPendingOps());
    } catch (_) {
      if (!_hydrated) await _hydrate();
      _isOnline = false;
      _error = 'Offline — showing saved data';
      if (_dueSummary.isEmpty) _dueSummary = _computeDueLocally();
    } finally {
      _loading = false;
      _refreshing = false;
      notifyListeners();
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

  Future<void> _mirror() async {
    await _store.saveAllFromApi(
      _buildings,
      _flats,
      _tenants,
      _leases,
      _payments,
    );
  }

  void _applyCommitState(void Function() change) {
    change();
    _writeVersion++;
    _reindex();
    _dueSummary = _computeDueLocally();
    _occupancy = {
      'totalFlats': totalFlats,
      'occupiedFlats': occupiedFlats,
      'vacantFlats': vacantFlats,
    };
    _safeNotify();
  }

  void _commit(void Function() change) {
    _applyCommitState(change);
    unawaited(_mirror());
  }

  Future<void> _commitAndPersist(void Function() change) async {
    _applyCommitState(change);
    await _mirror();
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
    await _commitAndPersist(() => _buildings = [..._buildings, saved]);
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
    await _commitAndPersist(() {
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
    });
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
    await _commitAndPersist(() {
      _buildings = _buildings.where((b) => b.id != id).toList();
      _flats = _flats.where((f) => f.buildingId != id).toList();
    });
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
    await _commitAndPersist(() => _flats = [..._flats, saved]);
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

    await _commitAndPersist(() {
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
          if (p.flatId == saved.id || _leaseById[p.leaseId]?.flatId == saved.id)
            p.copyWith(
              flatNumber: saved.flatNumber,
              buildingId: saved.buildingId,
              buildingName: saved.buildingName,
            )
          else
            p,
      ];
    });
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
    await _commitAndPersist(
      () => _flats = _flats.where((f) => f.id != id).toList(),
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
    await _commitAndPersist(() => _tenants = [..._tenants, saved]);
    return saved;
  }

  Future<Tenant> updateTenant(Tenant t) async {
    final Tenant saved;
    if (AppConfig.isDemoMode) {
      await _store.updateTenant(t);
      saved = t;
      _isOnline = true;
    } else {
      try {
        saved = await _api.updateTenant(t);
        _isOnline = true;
      } catch (e) {
        throw CrudFailure(_friendlyCrudError('update tenant', e));
      }
    }
    await _commitAndPersist(() {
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
    });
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
    await _commitAndPersist(
      () => _tenants = _tenants.where((t) => t.id != id).toList(),
    );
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
    await _commitAndPersist(() {
      _leases = [
        for (final x in _leases)
          if (x.id == enriched.id) enriched else x,
      ];
    });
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
    });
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
        updated = await _api.moveOut(leaseId, date);
        _isOnline = true;
      } catch (_) {
        _isOnline = false;
        throw const CrudFailure('Could not save move-out. Refresh and retry.');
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
    });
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

  Future<RentPayment> addPayment(RentPayment p) async =>
      (await addPaymentsBatch([p])).single;
  Future<List<RentPayment>> addPaymentsBatch(
    List<RentPayment> batch,
  ) => _financialWrite(() async {
    if (batch.isEmpty) return <RentPayment>[];
    final l = getLease(batch.first.leaseId)!;
    final previous = getPaymentsByLease(l.id!);
    final localRecovered = _recoverByPaymentKey(_payments, batch, l);
    if (localRecovered != null) {
      return localRecovered.map(_enrichPayment).toList();
    }
    final rows = <RentPayment>[];
    final keys = _payments.map((p) => p.paymentKey).whereType<String>().toSet();
    DateTime? lastPeriod;
    var seq = _payments.fold<int>(0, (n, p) => (p.id ?? 0) > n ? p.id! : n);
    for (final p in batch) {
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
          (advance > 0 && (p.paymentKey == null || p != batch.last))) {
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
    final List<RentPayment> saved;
    try {
      saved = AppConfig.isDemoMode
          ? rows
          : await _api.recordBatch(l, previous, rows);
    } on PostgrestException catch (e) {
      if (e.code != 'P0001' && e.code != '23505') rethrow;
      await loadAll();
      if (!_isOnline) {
        throw const CrudFailure(
          'Cannot verify payment. Reconnect and refresh before retrying.',
        );
      }
      final freshLease = getLease(l.id!) ?? l;
      final recovered = _recoverByPaymentKey(_payments, rows, freshLease);
      if (recovered != null) {
        return recovered.map(_enrichPayment).toList();
      }
      if (e.code == '23505') {
        throw const CrudFailure(
          'Payment request key already used for a different payment.',
        );
      }
      throw const PaymentReview();
    }
    if (saved.length != batch.length) {
      throw const CrudFailure(
        'Payment response incomplete. Refresh to verify.',
      );
    }
    _isOnline = true;
    final enriched = saved.map(_enrichPayment).toList();
    final savedIds = enriched.map((e) => e.id).whereType<int>().toSet();
    final all = [
      ..._payments.where((p) => !savedIds.contains(p.id)),
      ...enriched,
    ];
    await _saveFinance(_leases, all);
    return enriched;
  });

  Future<void> _saveFinance(
    List<Lease> leases,
    List<RentPayment> payments,
  ) async {
    if (AppConfig.isDemoMode) {
      await _store.saveAllFromApi(
        _buildings,
        _flats,
        _tenants,
        leases,
        payments,
      );
    }
    _applyCommitState(() {
      _leases = leases;
      _payments = payments;
    });
    if (!AppConfig.isDemoMode) {
      await _mirror().catchError((Object _) {
        _error = 'Saved online. Could not refresh local cache.';
        _safeNotify();
      });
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
    notifyListeners();
    if (AppConfig.isDemoMode) {
      await loadAll();
      return;
    }
    try {
      await _store.clearPendingOps();
      await loadAll();
    } catch (e) {
      _error = 'Sync failed — still offline';
      notifyListeners();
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
  void refreshPeriod() => _applyCommitState(() {});

  Lease? getActiveLeaseByFlat(int flatId) => _activeLeaseByFlat[flatId];
  List<Lease> getLeasesByTenant(int tenantId) =>
      _leasesByTenant[tenantId] ?? const <Lease>[];
  List<Lease> getLeasesByFlat(int flatId) =>
      _leasesByFlat[flatId] ?? const <Lease>[];
  List<Flat> getFlatsByBuilding(int buildingId) =>
      _flats.where((f) => f.buildingId == buildingId).toList();
  List<RentPayment> getPaymentsByLease(int leaseId) =>
      _paymentsByLease[leaseId] ?? const <RentPayment>[];

  ({double pendingRent, double advanceAmount}) computeLeaseDues(Lease lease) {
    final id = lease.id;
    final payments = id != null
        ? (_paymentsByLease[id] ?? const <RentPayment>[])
        : const <RentPayment>[];
    final result = RentCalculator.computeLeaseDues(
      lease: lease,
      monthlyRent: rentFor(lease),
      payments: payments,
    );
    return (pendingRent: result.pendingRent, advanceAmount: result.advanceAmount);
  }

  RentCollectionProgress get portfolioCollectionProgress =>
      RentCalculator.computeCollectionProgress(
        activeLeases: _leases.where((l) => l.moveOutDate == null),
        rentForLease: rentFor,
        paymentsForLease: getPaymentsByLease,
      );

  RentCollectionProgress buildingCollectionProgress(int buildingId) {
    final buildingFlatIds = _flats
        .where((f) => f.buildingId == buildingId)
        .map((f) => f.id)
        .toSet();
    return RentCalculator.computeCollectionProgress(
      activeLeases: _leases.where(
        (l) => l.moveOutDate == null && buildingFlatIds.contains(l.flatId),
      ),
      rentForLease: rentFor,
      paymentsForLease: getPaymentsByLease,
    );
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
