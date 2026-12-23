import 'dart:math';

class Building {
  final int? id;
  final String buildingName;
  final String address;
  final String area;
  final String caretakerName;
  final String caretakerPhone;
  final String securityPhone;
  final String createdAt;

  Building({this.id, required this.buildingName, this.address = '', this.area = '', this.caretakerName = '', this.caretakerPhone = '', this.securityPhone = '', String? createdAt})
    : createdAt = createdAt ?? DateTime.now().toIso8601String();

  Map<String, dynamic> toMap() => {
    if (id != null) 'id': id, 'buildingName': buildingName, 'address': address,
    'area': area, 'caretakerName': caretakerName, 'caretakerPhone': caretakerPhone,
    'securityPhone': securityPhone, 'createdAt': createdAt,
  };

  factory Building.fromMap(Map<String, dynamic> m) => Building(
    id: m['id'] as int?, buildingName: m['buildingName'] as String,
    address: (m['address'] as String?) ?? '',
    area: (m['area'] as String?) ?? '',
    caretakerName: (m['caretakerName'] as String?) ?? '',
    caretakerPhone: (m['caretakerPhone'] as String?) ?? '',
    securityPhone: (m['securityPhone'] as String?) ?? '',
    createdAt: m['createdAt'] as String?,
  );
}

class Flat {
  final int? id;
  final int buildingId;
  final String flatNumber;
  final String floor;
  final double monthlyRent;
  final String status;
  final String? buildingName;
  final Map<String, dynamic>? tenant;

  Flat({this.id, required this.buildingId, required this.flatNumber, this.floor = '', this.monthlyRent = 0, this.status = 'vacant', this.buildingName, this.tenant});

  Map<String, dynamic> toMap() => {
    if (id != null) 'id': id, 'buildingId': buildingId, 'flatNumber': flatNumber,
    'floor': floor, 'monthlyRent': monthlyRent, 'status': status,
  };

  factory Flat.fromMap(Map<String, dynamic> m) => Flat(
    id: m['id'] as int?, buildingId: m['buildingId'] as int,
    flatNumber: m['flatNumber'] as String, floor: (m['floor'] as String?) ?? '',
    monthlyRent: (m['monthlyRent'] as num?)?.toDouble() ?? 0,
    status: (m['status'] as String?) ?? 'vacant',
    buildingName: m['buildingName'] as String?,
    tenant: m['tenant'] as Map<String, dynamic>?,
  );

  String get statusLabel => status == 'occupied' ? 'Occupied' : 'Vacant';
}

class Tenant {
  final int? id;
  final String name;
  final String phone;
  final String phone2;
  final String ksebNo;
  final String address;
  final String idProof;
  final List<Map<String, String>> documents;
  final List<Map<String, dynamic>> amenities;
  final List<dynamic>? leases;
  final String? updatedAt;

  Tenant({this.id, required this.name, required this.phone, this.phone2 = '', this.ksebNo = '', this.address = '', this.idProof = '', this.documents = const [], this.amenities = const [], this.leases, this.updatedAt});

  Map<String, dynamic> toMap() => {
    if (id != null) 'id': id, 'name': name, 'phone': phone, 'phone2': phone2, 'ksebNo': ksebNo, 'address': address, 'idProof': idProof, 'documents': documents, 'amenities': amenities,
    if (updatedAt != null) 'updatedAt': updatedAt,
  };

  factory Tenant.fromMap(Map<String, dynamic> m) => Tenant(
    id: m['id'] as int?, name: m['name'] as String, phone: m['phone'] as String,
    phone2: (m['phone2'] as String?) ?? '',
    ksebNo: (m['ksebNo'] as String?) ?? '',
    address: (m['address'] as String?) ?? '',
    idProof: (m['idProof'] as String?) ?? '',
    documents: (m['documents'] as List<dynamic>?)?.map((e) => Map<String, String>.from(e as Map)).toList() ?? [],
    amenities: (m['amenities'] as List<dynamic>?)?.map((e) => Map<String, dynamic>.from(e as Map)).toList() ?? [],
    leases: m['leases'] as List<dynamic>?,
    updatedAt: m['updatedAt'] as String?,
  );
}

class Lease {
  final int? id;
  final int tenantId;
  final int flatId;
  final String leaseStart;
  final String leaseEnd;
  final double monthlyRent;
  final int advanceMonths;
  final double securityDeposit;
  final String? moveOutDate;
  final String? tenantName;
  final String? tenantPhone;
  final String? tenantAddress;
  final String? flatNumber;
  final String? buildingName;
  final int? buildingId;
  final String? updatedAt;

  final List<RentChange> changes;
  DateTime get startMonth => rentalMonth(DateTime.parse(leaseStart));
  double rate(DateTime period) {
    var result = monthlyRent;
    DateTime? latest;
    final end = moveOutDate == null ? null : rentalMonth(DateTime.parse(moveOutDate!));
    for (final c in changes) {
      if (c.date.isAfter(period) || (end != null && c.date.isAfter(end))) continue;
      if (latest == null || c.date.isAfter(latest)) {
        result = c.amount;
        latest = c.date;
      }
    }
    return result;
  }

  double get currentRent => rate(indiaNow());
  Lease({
    this.changes = const [],
    this.id,
    required this.tenantId,
    required this.flatId,
    required this.leaseStart,
    required this.leaseEnd,
    this.monthlyRent = 0,
    this.advanceMonths = 0,
    this.securityDeposit = 0,
    this.moveOutDate,
    this.tenantName,
    this.tenantPhone,
    this.tenantAddress,
    this.flatNumber,
    this.buildingName,
    this.buildingId,
    this.updatedAt,
  });

  Map<String, dynamic> toMap() => {
    if (id != null) 'id': id, 'tenantId': tenantId, 'flatId': flatId,
    if(changes.isNotEmpty) 'lease_rates':changes.map((c)=>c.toMap()).toList(),
    'leaseStart': leaseStart, 'leaseEnd': leaseEnd, 'monthlyRent': monthlyRent,
    'advanceMonths': advanceMonths, 'securityDeposit': securityDeposit,
    if (moveOutDate != null) 'moveOutDate': moveOutDate,
    if (tenantName != null) 'tenantName': tenantName,
    if (flatNumber != null) 'flatNumber': flatNumber,
    if (buildingName != null) 'buildingName': buildingName,
    if (buildingId != null) 'buildingId': buildingId,
    if (updatedAt != null) 'updatedAt': updatedAt,
  };

  factory Lease.fromMap(Map<String, dynamic> m) => Lease(
    changes: (m['lease_rates'] as List? ?? []).map((c)=>RentChange.fromMap(c)).toList(),
    id: m['id'] as int?, tenantId: m['tenantId'] as int, flatId: m['flatId'] as int,
    leaseStart: m['leaseStart'] as String, leaseEnd: m['leaseEnd'] as String,
    monthlyRent: (m['monthlyRent'] as num?)?.toDouble() ?? 0,
    advanceMonths: (m['advanceMonths'] as num?)?.toInt() ?? 0,
    securityDeposit: (m['securityDeposit'] as num?)?.toDouble() ?? 0,
    moveOutDate: m['moveOutDate'] as String?,
    tenantName: m['tenantName'] as String?, tenantPhone: m['tenantPhone'] as String?,
    tenantAddress: m['tenantAddress'] as String?,
    flatNumber: m['flatNumber'] as String?, buildingName: m['buildingName'] as String?,
    buildingId: m['buildingId'] as int?,
    updatedAt: m['updatedAt'] as String?,
  );

  Lease copyWith({
    int? id,
    List<RentChange>? changes,
    int? tenantId,
    int? flatId,
    String? leaseStart,
    String? leaseEnd,
    double? monthlyRent,
    int? advanceMonths,
    double? securityDeposit,
    String? moveOutDate,
    String? tenantName,
    String? tenantPhone,
    String? tenantAddress,
    String? flatNumber,
    String? buildingName,
    int? buildingId,
    String? updatedAt,
  }) => Lease(
    changes: changes??this.changes,
    id: id ?? this.id,
    tenantId: tenantId ?? this.tenantId,
    flatId: flatId ?? this.flatId,
    leaseStart: leaseStart ?? this.leaseStart,
    leaseEnd: leaseEnd ?? this.leaseEnd,
    monthlyRent: monthlyRent ?? this.monthlyRent,
    advanceMonths: advanceMonths ?? this.advanceMonths,
    securityDeposit: securityDeposit ?? this.securityDeposit,
    moveOutDate: moveOutDate ?? this.moveOutDate,
    tenantName: tenantName ?? this.tenantName,
    tenantPhone: tenantPhone ?? this.tenantPhone,
    tenantAddress: tenantAddress ?? this.tenantAddress,
    flatNumber: flatNumber ?? this.flatNumber,
    buildingName: buildingName ?? this.buildingName,
    buildingId: buildingId ?? this.buildingId,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

class RentPayment {
  final int? id;
  final int leaseId;
  final int month;
  final int year;
  final double amount;
  final double amountPaid;
  final double balance;
  final String paymentDate;
  final String paymentMethod;
  final String status;
  final bool settled;
  final double discount;
  final String? tenantName;
  final String? flatNumber;
  final String? buildingName;
  final int? buildingId;
  final int? tenantId;
  final int? flatId;
  final double? monthlyRent;

  /// Null on legacy entries, whose signed balance must remain intact.
  final double? advanceCredit;
  final String? paymentKey;
  double get advance => advanceCredit ?? (balance < 0 ? -balance : 0);
  double get rentCash => (amountPaid - advance).clamp(0.0, amountPaid).toDouble();
  bool get advanceOnly => advance > 0 && rentCash == 0 && discount == 0;
  double get receiptBalance => advance > 0 ? -advance : balance;

  RentPayment({this.advanceCredit, this.paymentKey, this.id, required this.leaseId, required this.month, required this.year, this.amount = 0, this.amountPaid = 0, this.balance = 0, required this.paymentDate, this.paymentMethod = 'Cash', this.status = 'not_paid', this.settled = false, this.discount = 0, this.tenantName, this.flatNumber, this.buildingName, this.buildingId, this.tenantId, this.flatId, this.monthlyRent});

  Map<String, dynamic> toMap() => {
    if (id != null) 'id': id, 'leaseId': leaseId, 'month': month, 'year': year,
    if (advanceCredit != null) 'advance_credit': advanceCredit,
    if (paymentKey != null) 'payment_key': paymentKey,
    'amount': amount, 'amountPaid': amountPaid, 'balance': balance,
    if(monthlyRent!=null) 'monthlyRent':monthlyRent,
    'paymentDate': paymentDate, 'paymentMethod': paymentMethod, 'status': status,
    'settled': settled, 'discount': discount,
    if (tenantName != null) 'tenantName': tenantName,
    if (flatNumber != null) 'flatNumber': flatNumber,
    if (buildingName != null) 'buildingName': buildingName,
  };

  factory RentPayment.fromMap(Map<String, dynamic> m) => RentPayment(
    id: (m['id'] as num?)?.toInt(), leaseId: (m['leaseId'] as num).toInt(),
    month: (m['month'] as num).toInt(), year: (m['year'] as num).toInt(),
    amount: (m['amount'] as num?)?.toDouble() ?? 0,
    advanceCredit: (m['advance_credit'] as num?)?.toDouble(),
    paymentKey: m['payment_key'] as String?,
    amountPaid: (m['amountPaid'] as num?)?.toDouble() ?? 0,
    balance: (m['balance'] as num?)?.toDouble() ?? 0,
    paymentDate: m['paymentDate'] as String,
    paymentMethod: (m['paymentMethod'] as String?) ?? 'Cash',
    status: (m['status'] as String?) ?? 'not_paid',
    settled: m['settled'] is bool ? m['settled'] as bool : ((m['settled'] as num?) ?? 0) > 0,
    discount: (m['discount'] as num?)?.toDouble() ?? 0,
    tenantName: m['tenantName'] as String?, flatNumber: m['flatNumber'] as String?,
    buildingName: m['buildingName'] as String?, buildingId: (m['buildingId'] as num?)?.toInt(),
    tenantId: (m['tenantId'] as num?)?.toInt(), flatId: (m['flatId'] as num?)?.toInt(),
    monthlyRent: m['monthlyRent'] != null ? (m['monthlyRent'] as num).toDouble() : null,
  );

  RentPayment copyWith({
    double? advanceCredit,
    String? paymentKey,
    int? id,
    int? leaseId,
    int? month,
    int? year,
    double? amount,
    double? amountPaid,
    double? balance,
    String? paymentDate,
    String? paymentMethod,
    String? status,
    bool? settled,
    double? discount,
    String? tenantName,
    String? flatNumber,
    String? buildingName,
    int? buildingId,
    int? tenantId,
    int? flatId,
    double? monthlyRent,
  }) => RentPayment(
    advanceCredit: advanceCredit ?? this.advanceCredit,
    paymentKey: paymentKey ?? this.paymentKey,
    id: id ?? this.id,
    leaseId: leaseId ?? this.leaseId,
    month: month ?? this.month,
    year: year ?? this.year,
    amount: amount ?? this.amount,
    amountPaid: amountPaid ?? this.amountPaid,
    balance: balance ?? this.balance,
    paymentDate: paymentDate ?? this.paymentDate,
    paymentMethod: paymentMethod ?? this.paymentMethod,
    status: status ?? this.status,
    settled: settled ?? this.settled,
    discount: discount ?? this.discount,
    tenantName: tenantName ?? this.tenantName,
    flatNumber: flatNumber ?? this.flatNumber,
    buildingName: buildingName ?? this.buildingName,
    buildingId: buildingId ?? this.buildingId,
    tenantId: tenantId ?? this.tenantId,
    flatId: flatId ?? this.flatId,
    monthlyRent: monthlyRent ?? this.monthlyRent,
  );
}

DateTime indiaNow([DateTime? instant]) {
  final d = (instant ?? DateTime.now()).toUtc().add(const Duration(hours: 5, minutes: 30));
  return DateTime(d.year, d.month, d.day, d.hour, d.minute, d.second);
}

DateTime rentalMonth(DateTime d) => DateTime(d.year, d.month);
String isoDay(DateTime d) => d.toIso8601String().substring(0, 10);
bool validRent(double n) =>
    n.isFinite && n >= 0.01 && n < 1e10 && (n * 100 - (n * 100).round()).abs() < 0.0001;

class RentChange {
  final int id;
  final DateTime date;
  final double amount;
  final bool acknowledged;
  const RentChange(this.id, this.date, this.amount, {this.acknowledged = false});
  factory RentChange.fromMap(Map<String, dynamic> m) => RentChange(
    m['id'],
    DateTime.parse(m['effective']),
    (m['amount'] as num).toDouble(),
    acknowledged: m['acknowledged'] ?? false,
  );
  Map<String, dynamic> toMap() => {
    'id': id,
    'effective': isoDay(date),
    'amount': amount,
    'acknowledged': acknowledged,
  };
  bool due(DateTime now) => !acknowledged && !date.isAfter(now);
}

String moneyInput(double n) => n.toStringAsFixed(n % 1 == 0 ? 0 : 2);

/// One identifier per attempted cash entry, retained across transport retries.
String newPaymentKey(){
  final random=Random.secure();
  return List.generate(16,(_)=>random.nextInt(256).toRadixString(16).padLeft(2,'0')).join();
}
