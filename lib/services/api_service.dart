import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/flat_model.dart';
import '../supabase_config.dart';
import '../utils/rent_calculator.dart';

/// Raised when the database rejects a sign-in (bad password, locked, disabled).
class AuthFailure implements Exception {
  final String message;
  AuthFailure(this.message);

  @override
  String toString() => message;
}

class ApiService {
  /// Id of the signed-in app user, used to stamp `user_id` on new rows.
  static int? currentUserId;

  static int _requireUserId() {
    final uid = currentUserId;
    if (uid == null) {
      throw StateError('Session expired — please sign in again');
    }
    return uid;
  }

  static SupabaseClient get _client => SupabaseConfig.client;

  static void warmUp() {
    // Managed Supabase; no cold-starts
  }

  // --- Auth (username + password, verified inside Postgres) ---
  Future<Map<String, dynamic>> login(String username, String password) async {
    final res = await _client.rpc('app_login', params: {
      'p_username': username.trim(),
      'p_password': password,
    });
    final data = Map<String, dynamic>.from(res as Map);

    // app_login reports failures in the payload so the attempt counter it
    // writes is not rolled back by an exception.
    if (data['ok'] != true) {
      throw AuthFailure(data['error'] as String? ?? 'Login failed');
    }

    final token = data['token'] as String;
    final user = Map<String, dynamic>.from(data['user'] as Map);

    SupabaseConfig.useToken(token);
    currentUserId = (user['id'] as num).toInt();

    return {'token': token, 'user': user};
  }

  Future<void> logout() async {
    try {
      await _client.rpc('app_logout');
    } catch (_) {
      // The session may already be gone; clearing it locally is enough.
    }
    SupabaseConfig.useToken(null);
    currentUserId = null;
  }

  Future<Map<String, dynamic>> getMe() async {
    final res = await _client.rpc('app_me');
    final user = Map<String, dynamic>.from(res as Map);
    currentUserId = (user['id'] as num).toInt();
    return user;
  }

  Future<void> changePassword({required String currentPassword, required String newPassword}) async {
    await _client.rpc('app_change_password', params: {
      'p_current': currentPassword,
      'p_new': newPassword,
    });
  }

  // --- Admin: Users ---
  Future<List<dynamic>> getUsers() async {
    final data = await _client.rpc('app_admin_list_users');
    return (data as List).cast<dynamic>();
  }

  Future<Map<String, dynamic>> createUser({required String username, required String name, required String password, required String role}) async {
    final res = await _client.rpc('app_admin_create_user', params: {
      'p_username': username.trim(),
      'p_password': password,
      'p_name': name.trim(),
      'p_role': role,
    });
    return Map<String, dynamic>.from(res as Map);
  }

  Future<Map<String, dynamic>> updateUser(dynamic id, {String? name, String? role, String? password}) async {
    final res = await _client.rpc('app_admin_update_user', params: {
      'p_id': id,
      'p_name': name,
      'p_role': role,
      'p_password': password,
      'p_is_active': null,
    });
    return Map<String, dynamic>.from(res as Map);
  }

  Future<void> deleteUser(dynamic id) async {
    await _client.rpc('app_admin_delete_user', params: {'p_id': id});
  }

  // --- Buildings ---
  Future<List<Building>> getBuildings() async {
    final data = await _client.from('buildings').select().order('id');
    return (data as List).map((e) => Building.fromMap(Map<String, dynamic>.from(e))).toList();
  }

  Future<Building> createBuilding(Building b) async {
    final map = b.toMap();
    map.remove('id');
    map['user_id'] = _requireUserId();
    final res = await _client.from('buildings').insert(map).select().single();
    return Building.fromMap(Map<String, dynamic>.from(res));
  }

  Future<Building> updateBuilding(Building b) async {
    if (b.id == null) {
      throw StateError('Cannot update building without an id');
    }
    final map = b.toMap();
    map.remove('id');
    map.remove('createdAt');
    map['updatedAt'] = DateTime.now().toIso8601String();
    final res = await _client.from('buildings').update(map).eq('id', b.id!).select().single();
    return Building.fromMap(Map<String, dynamic>.from(res));
  }

  Future<void> deleteBuilding(int id) async {
    await _client.from('buildings').delete().eq('id', id);
  }

  // --- Flats ---
  Future<List<Flat>> getFlats({int? buildingId}) async {
    dynamic data;
    try {
      var q = _client.from('flats').select('*, buildings("buildingName")');
      if (buildingId != null) q = q.eq('buildingId', buildingId);
      data = await q.order('id');
    } catch (_) {
      var q = _client.from('flats').select('*');
      if (buildingId != null) q = q.eq('buildingId', buildingId);
      data = await q.order('id');
    }

    return (data as List).map((e) {
      final m = Map<String, dynamic>.from(e);
      if (m['buildings'] is Map) {
        m['buildingName'] = m['buildings']['buildingName'];
      }
      return Flat.fromMap(m);
    }).toList();
  }

  Future<List<Flat>> getFlatsByBuilding(int buildingId) async {
    return getFlats(buildingId: buildingId);
  }

  Future<Flat> getFlat(int id) async {
    Map<String, dynamic> m;
    try {
      final res = await _client.from('flats').select('*, buildings("buildingName")').eq('id', id).single();
      m = Map<String, dynamic>.from(res);
      if (m['buildings'] is Map) {
        m['buildingName'] = m['buildings']['buildingName'];
      }
    } catch (_) {
      final res = await _client.from('flats').select('*').eq('id', id).single();
      m = Map<String, dynamic>.from(res);
    }
    return Flat.fromMap(m);
  }

  Future<Flat> createFlat(Flat f) async {
    final map = f.toMap();
    map.remove('id');
    map.remove('buildingName');
    map.remove('tenant');
    map['user_id'] = _requireUserId();
    final res = await _client.from('flats').insert(map).select().single();
    final created = Flat.fromMap(Map<String, dynamic>.from(res));
    return Flat(
      id: created.id,
      buildingId: created.buildingId,
      flatNumber: created.flatNumber,
      floor: created.floor,
      monthlyRent: created.monthlyRent,
      status: created.status,
      buildingName: created.buildingName ?? f.buildingName,
      tenant: f.tenant,
    );
  }

  Future<Flat> updateFlat(Flat f) async {
    if (f.id == null) {
      throw StateError('Cannot update flat without an id');
    }
    final map = f.toMap();
    map.remove('id');
    map.remove('monthlyRent');
    map.remove('status');
    map.remove('buildingName');
    map.remove('tenant');
    map['updatedAt'] = DateTime.now().toIso8601String();
    final res = await _client.from('flats').update(map).eq('id', f.id!).select().single();
    final updated = Flat.fromMap(Map<String, dynamic>.from(res));
    return Flat(
      id: updated.id,
      buildingId: updated.buildingId,
      flatNumber: updated.flatNumber,
      floor: updated.floor,
      monthlyRent: updated.monthlyRent,
      status: updated.status,
      buildingName: updated.buildingName ?? f.buildingName,
      tenant: updated.tenant ?? f.tenant,
    );
  }

  Future<void> deleteFlat(int id) async {
    await _client.from('flats').delete().eq('id', id);
  }

  // --- Tenants ---
  /// Retrieves all tenants for the signed-in account using metadata-only
  /// document projection (`list_tenants_metadata` RPC), avoiding downloading
  /// base64 attachment contents during ordinary startup/list/sync requests.
  /// Falls back to direct table select only if the RPC is not yet installed.
  Future<List<Tenant>> getTenants() async {
    SupabaseConfig.reapplyToken();
    try {
      final data = await _client.rpc('list_tenants_metadata');
      return (data as List)
          .map((e) => Tenant.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
    } on PostgrestException catch (e) {
      if (e.code != 'PGRST202') rethrow;
      final data = await _client.from('tenants').select().order('id');
      return (data as List)
          .map((e) => Tenant.fromMap(Map<String, dynamic>.from(e)))
          .toList();
    }
  }

  /// Fetches the full content of a single tenant document on demand.
  Future<Map<String, String>> getTenantDocument({
    required int tenantId,
    String? docId,
    int? docIndex,
  }) async {
    SupabaseConfig.reapplyToken();
    final res = await _client.rpc(
      'get_tenant_document',
      params: {
        'p_tenant_id': tenantId,
        'p_doc_id': docId,
        'p_doc_index': docIndex,
      },
    );
    if (res is! Map) {
      throw const FormatException('Unexpected get_tenant_document response');
    }
    return Map<String, String>.from(
      res.map((k, v) => MapEntry(k.toString(), (v ?? '').toString())),
    );
  }

  /// Appends new document(s) to a tenant without re-uploading existing attachments.
  /// Supplying [requestKey] enables idempotent lost-response retry recovery.
  Future<Tenant> addTenantDocuments({
    required int tenantId,
    required List<Map<String, String>> documents,
    required String expectedTenantUpdatedAt,
    String? requestKey,
  }) async {
    SupabaseConfig.reapplyToken();
    final res = await _client.rpc(
      'add_tenant_documents',
      params: {
        'p_tenant_id': tenantId,
        'p_documents': documents,
        'p_expected_tenant_updated_at': expectedTenantUpdatedAt,
        'p_request_key': requestKey,
      },
    );
    return Tenant.fromMap(Map<String, dynamic>.from(res as Map));
  }

  /// Removes a single document from a tenant without downloading/re-uploading others.
  Future<Tenant> deleteTenantDocument({
    required int tenantId,
    String? docId,
    int? docIndex,
    required String expectedTenantUpdatedAt,
  }) async {
    SupabaseConfig.reapplyToken();
    final res = await _client.rpc(
      'delete_tenant_document',
      params: {
        'p_tenant_id': tenantId,
        'p_doc_id': docId,
        'p_expected_tenant_updated_at': expectedTenantUpdatedAt,
        'p_doc_index': docIndex,
      },
    );
    return Tenant.fromMap(Map<String, dynamic>.from(res as Map));
  }

  Future<Tenant> getTenant(int id) async {
    final res = await _client.from('tenants').select().eq('id', id).single();
    return Tenant.fromMap(Map<String, dynamic>.from(res));
  }

  Future<Tenant> createTenant(Tenant t) async {
    final map = t.toMap();
    map.remove('id');
    map.remove('leases');
    map['user_id'] = _requireUserId();
    final res = await _client.from('tenants').insert(map).select().single();
    return Tenant.fromMap(Map<String, dynamic>.from(res));
  }

  Future<Tenant> updateTenant(Tenant t) async {
    if (t.id == null) {
      throw StateError('Cannot update tenant without an id');
    }
    final map = t.toMap();
    map.remove('id');
    map.remove('leases');
    // Never overwrite stored document attachments through a direct table update.
    map.remove('documents');
    map['updatedAt'] = DateTime.now().toIso8601String();
    final res = await _client.from('tenants').update(map).eq('id', t.id!).select().single();
    return Tenant.fromMap(Map<String, dynamic>.from(res));
  }

  Future<void> deleteTenant(int id) async {
    await _client.from('tenants').delete().eq('id', id);
  }

  // --- Leases ---
  Future<List<Lease>> getLeases() async {
    dynamic data;
    try {
      data = await _client.from('leases').select('*, lease_rates(*), tenants(name, phone, address), flats("flatNumber", "buildingId", buildings("buildingName"))').order('id');
    } catch (_) {
      data = await _client.from('leases').select('*,lease_rates(*)').order('id');
    }

    return (data as List).map((e) {
      final m = Map<String, dynamic>.from(e);
      if (m['tenants'] is Map) {
        m['tenantName'] = m['tenants']['name'];
        m['tenantPhone'] = m['tenants']['phone'];
        m['tenantAddress'] = m['tenants']['address'];
      }
      if (m['flats'] is Map) {
        m['flatNumber'] = m['flats']['flatNumber'];
        m['buildingId'] = m['flats']['buildingId'];
        if (m['flats']['buildings'] is Map) {
          m['buildingName'] = m['flats']['buildings']['buildingName'];
        }
      }
      return Lease.fromMap(m);
    }).toList();
  }

  Future<Lease> getLease(int id) async {
    Map<String, dynamic> m;
    try {
      final res = await _client.from('leases').select('*, lease_rates(*), tenants(name, phone, address), flats("flatNumber", "buildingId", buildings("buildingName"))').eq('id', id).single();
      m = Map<String, dynamic>.from(res);
      if (m['tenants'] is Map) {
        m['tenantName'] = m['tenants']['name'];
        m['tenantPhone'] = m['tenants']['phone'];
        m['tenantAddress'] = m['tenants']['address'];
      }
      if (m['flats'] is Map) {
        m['flatNumber'] = m['flats']['flatNumber'];
        m['buildingId'] = m['flats']['buildingId'];
        if (m['flats']['buildings'] is Map) {
          m['buildingName'] = m['flats']['buildings']['buildingName'];
        }
      }
    } catch (_) {
      final res = await _client.from('leases').select('*,lease_rates(*)').eq('id', id).single();
      m = Map<String, dynamic>.from(res);
    }
    return Lease.fromMap(m);
  }

  Future<Lease> getLeaseByFlat(int flatId) async {
    final res = await _client.from('leases').select('*,lease_rates(*)').eq('flatId', flatId).filter('moveOutDate', 'is', null).maybeSingle();
    if (res == null) throw Exception('No active lease found for flat $flatId');
    return Lease.fromMap(Map<String, dynamic>.from(res));
  }

  Future<Lease> createLease(Lease l) async {
    final map = l.toMap();
    map.remove('id');
    map.remove('lease_rates');
    map.remove('tenantName');
    map.remove('tenantPhone');
    map.remove('tenantAddress');
    map.remove('flatNumber');
    map.remove('buildingName');
    map.remove('buildingId');
    map['user_id'] = _requireUserId();
    final res = await _client.from('leases').insert(map).select().single();
    final created = Lease.fromMap(Map<String, dynamic>.from(res));
    return created.copyWith(
      tenantName: created.tenantName ?? l.tenantName,
      tenantPhone: created.tenantPhone ?? l.tenantPhone,
      tenantAddress: created.tenantAddress ?? l.tenantAddress,
      flatNumber: created.flatNumber ?? l.flatNumber,
      buildingName: created.buildingName ?? l.buildingName,
      buildingId: created.buildingId ?? l.buildingId,
    );
  }

  Future<Lease> updateLease(Lease l) async {
    if (l.id == null) {
      throw StateError('Cannot update lease without an id');
    }
    final res = await _client.from('leases').update({
      'leaseStart': l.leaseStart,
      'leaseEnd': l.leaseEnd,
      'advanceMonths': l.advanceMonths,
      'securityDeposit': l.securityDeposit,
      'updatedAt': DateTime.now().toIso8601String(),
    }).eq('id', l.id!).select().single();
    final updated = Lease.fromMap(Map<String, dynamic>.from(res));
    return updated.copyWith(
      changes:l.changes,
      tenantName: updated.tenantName ?? l.tenantName,
      tenantPhone: updated.tenantPhone ?? l.tenantPhone,
      tenantAddress: updated.tenantAddress ?? l.tenantAddress,
      flatNumber: updated.flatNumber ?? l.flatNumber,
      buildingName: updated.buildingName ?? l.buildingName,
      buildingId: updated.buildingId ?? l.buildingId,
    );
  }

  Future<Lease> moveOut(int leaseId, String moveOutDate) async {
    SupabaseConfig.reapplyToken();
    final res = await _client.from('leases').update({
      'moveOutDate': moveOutDate,
      'updatedAt': DateTime.now().toIso8601String(),
    }).eq('id', leaseId).select().single();
    return Lease.fromMap(Map<String, dynamic>.from(res));
  }

  Future<void> deleteLease(int id) async {
    await _client.from('leases').delete().eq('id', id);
  }

  /// Atomic server-side Move In via `move_in_tenant` RPC.
  Future<({Tenant tenant, Lease lease, Flat flat})> moveInTenant({
    required String requestKey,
    required Tenant tenant,
    required Lease lease,
  }) async {
    SupabaseConfig.reapplyToken();
    final res = await _client.rpc(
      'move_in_tenant',
      params: {
        'p_request_key': requestKey,
        'p_tenant': {
          'name': tenant.name,
          'phone': tenant.phone,
          'phone2': tenant.phone2,
          'ksebNo': tenant.ksebNo,
          'address': tenant.address,
          'idProof': tenant.idProof,
          'documents': tenant.documents,
          'amenities': tenant.amenities,
        },
        'p_lease': {
          'flatId': lease.flatId,
          'leaseStart': lease.leaseStart,
          'leaseEnd': lease.leaseEnd,
          'monthlyRent': lease.monthlyRent,
          'advanceMonths': lease.advanceMonths,
          'securityDeposit': lease.securityDeposit,
        },
      },
    );
    if (res is! Map) {
      throw const FormatException('Unexpected move_in_tenant response shape');
    }
    final data = Map<String, dynamic>.from(res);
    final createdTenant = Tenant.fromMap(
      Map<String, dynamic>.from(data['tenant'] as Map),
    );
    final createdLease = Lease.fromMap(
      Map<String, dynamic>.from(data['lease'] as Map),
    );
    final updatedFlat = Flat.fromMap(
      Map<String, dynamic>.from(data['flat'] as Map),
    );
    return (tenant: createdTenant, lease: createdLease, flat: updatedFlat);
  }

  /// Atomic server-side tenant + lease edit via `update_tenant_and_lease` RPC.
  /// When [includeDocuments] is false (ordinary profile/lease edits), `documents`
  /// is omitted so existing stored attachment contents are preserved untouched.
  Future<({Tenant tenant, Lease? lease})> updateTenantAndLease({
    required Tenant tenant,
    Lease? lease,
    String? expectedTenantUpdatedAt,
    String? expectedLeaseUpdatedAt,
    bool includeDocuments = false,
    List<String>? removedDocIds,
  }) async {
    if (tenant.id == null) {
      throw StateError('Cannot update tenant without an id');
    }
    SupabaseConfig.reapplyToken();
    final tenantPayload = <String, dynamic>{
      'name': tenant.name,
      'phone': tenant.phone,
      'phone2': tenant.phone2,
      'ksebNo': tenant.ksebNo,
      'address': tenant.address,
      'idProof': tenant.idProof,
      'amenities': tenant.amenities,
      if (includeDocuments) 'documents': tenant.documents,
    };
    final res = await _client.rpc(
      'update_tenant_and_lease',
      params: {
        'p_tenant_id': tenant.id,
        'p_tenant': tenantPayload,
        'p_expected_tenant_updated_at': expectedTenantUpdatedAt,
        'p_lease_id': lease?.id,
        'p_lease': lease == null
            ? null
            : {
                'leaseStart': lease.leaseStart,
                'leaseEnd': lease.leaseEnd,
                'advanceMonths': lease.advanceMonths,
                'securityDeposit': lease.securityDeposit,
              },
        'p_expected_lease_updated_at': expectedLeaseUpdatedAt,
        'p_removed_doc_ids': removedDocIds,
      },
    );
    final data = Map<String, dynamic>.from(res as Map);
    final savedTenant = Tenant.fromMap(
      Map<String, dynamic>.from(data['tenant'] as Map),
    );
    final savedLease = data['lease'] == null
        ? null
        : Lease.fromMap(Map<String, dynamic>.from(data['lease'] as Map));
    return (tenant: savedTenant, lease: savedLease);
  }

  // --- Payments ---
  Future<List<RentPayment>> getPayments({int? month, int? year, int? buildingId, String? status, int? leaseId}) async {
    dynamic data;
    try {
      var q = _client.from('rent_payments').select('*, leases("tenantId", "flatId", tenants(name), flats("flatNumber", "buildingId", buildings("buildingName")))');
      if (month != null) q = q.eq('month', month);
      if (year != null) q = q.eq('year', year);
      if (leaseId != null) q = q.eq('leaseId', leaseId);
      if (status != null && status != 'all') q = q.eq('status', status);
      data = await q.order('id', ascending: false);
    } catch (_) {
      var q = _client.from('rent_payments').select('*');
      if (month != null) q = q.eq('month', month);
      if (year != null) q = q.eq('year', year);
      if (leaseId != null) q = q.eq('leaseId', leaseId);
      if (status != null && status != 'all') q = q.eq('status', status);
      data = await q.order('id', ascending: false);
    }

    return (data as List).map((e) {
      final m = Map<String, dynamic>.from(e);
      if (m['leases'] is Map) {
        m['tenantId'] = m['leases']['tenantId'];
        m['flatId'] = m['leases']['flatId'];
        if (m['leases']['tenants'] is Map) {
          m['tenantName'] = m['leases']['tenants']['name'];
        }
        if (m['leases']['flats'] is Map) {
          m['flatNumber'] = m['leases']['flats']['flatNumber'];
          m['buildingId'] = m['leases']['flats']['buildingId'];
          if (m['leases']['flats']['buildings'] is Map) {
            m['buildingName'] = m['leases']['flats']['buildings']['buildingName'];
          }
        }
      }
      return RentPayment.fromMap(m);
    }).where((p) {
      if (buildingId != null && p.buildingId != null && p.buildingId != buildingId) return false;
      return true;
    }).toList();
  }


  Map<String, dynamic> _expected(Lease lease, List<RentPayment> payments) => {
    'lid': lease.id,
    'expected_start': lease.leaseStart,
    'rates': lease.changes.map((c) => c.id).toList()..sort(),
    'paid': payments.map((p) => p.id!).toList()..sort(),
  };
  Future<List<RentPayment>> recordBatch(
    Lease lease,
    List<RentPayment> payments,
    List<RentPayment> batch,
  ) async {
    SupabaseConfig.reapplyToken();
    final rows = await _client.rpc(
      'record_lease_payments',
      params: {..._expected(lease, payments), 'items': batch.map((p) => p.toMap()).toList()},
    );
    return (rows as List).map((m) => RentPayment.fromMap(m)).toList();
  }

  Future<List<RentChange>> changeRate(
    Lease lease,
    List<RentPayment> payments,
    RentChange? old,
    RentChange? next,
  ) async {
    SupabaseConfig.reapplyToken();
    final rows = await _client.rpc(
      'change_lease_rate',
      params: {
        ..._expected(lease, payments),
        'old_id': old?.id,
        'starts': next?.toMap()['effective'],
        'price': next?.amount,
      },
    );
    return (rows as List).map((m) => RentChange.fromMap(m)).toList();
  }

  Future<void> acknowledge(List<int> ids) async {
    SupabaseConfig.reapplyToken();
    await _client.rpc('ack_lease_rates', params: {'ids': ids});
  }

  Future<List<dynamic>> getDueSummary() async {
    try {
      final leases = await getLeases();
      final active = leases.where((l) => l.moveOutDate == null).toList();
      final summary = <Map<String, dynamic>>[];
      for (final l in active) {
        final p = await getPayments(leaseId: l.id);
        final dues = RentCalculator.computeLeaseDues(
          lease: l,
          monthlyRent: l.currentRent,
          payments: p,
        );
        summary.add({
          'leaseId': l.id,
          'tenantName': l.tenantName,
          'flatNumber': l.flatNumber,
          'buildingName': l.buildingName,
          'monthlyRent': l.currentRent,
          'dueAmount': dues.pendingRent,
        });
      }
      return summary;
    } catch (_) {
      return [];
    }
  }

  Future<List<dynamic>> getMonthlyReport({int? buildingId, required int month, required int year, String status = 'all', String search = ''}) async {
    final payments = await getPayments(month: month, year: year, buildingId: buildingId, status: status == 'all' ? null : status);
    final list = payments.map((p) => p.toMap()).toList();
    if (search.isEmpty) return list;
    final s = search.toLowerCase();
    return list.where((m) {
      final name = (m['tenantName'] ?? '').toString().toLowerCase();
      final flat = (m['flatNumber'] ?? '').toString().toLowerCase();
      return name.contains(s) || flat.contains(s);
    }).toList();
  }

  Future<List<dynamic>> getLeaseExpiry(int days) async {
    final leases = await getLeases();
    final now = DateTime.now();
    final cutoff = now.add(Duration(days: days));
    return leases.where((l) {
      if (l.moveOutDate != null) return false;
      final end = DateTime.tryParse(l.leaseEnd);
      if (end == null) return false;
      return end.isAfter(now) && end.isBefore(cutoff);
    }).map((l) => l.toMap()).toList();
  }

  Future<Map<String, dynamic>> getOccupancy() async {
    try {
      final flats = await getFlats();
      final total = flats.length;
      final occupied = flats.where((f) => f.status == 'occupied').length;
      final vacant = total - occupied;
      final rate = total == 0 ? 0 : (occupied / total * 100).round();
      return {
        'totalFlats': total,
        'occupiedFlats': occupied,
        'vacantFlats': vacant,
        'occupancyRate': rate,
      };
    } catch (_) {
      return {'totalFlats': 0, 'occupiedFlats': 0, 'vacantFlats': 0, 'occupancyRate': 0};
    }
  }
}
