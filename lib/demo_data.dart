import 'app_config.dart';
import 'models/flat_model.dart';
import 'services/data_store.dart';

/// Whether the app is running in offline demo mode (driven by [AppConfig]).
bool get kDemoMode => AppConfig.isDemoMode;

/// Offline demo dataset for interviews and local evaluation.
///
/// Written once per user namespace into [DataStore] so edits made during demo
/// sessions persist across restarts unless [resetDemoData] is invoked.
Future<void> seedDemoData(DataStore store, {bool force = false}) async {
  if (!force && await store.isDemoSeeded()) {
    return;
  }

  if (force) {
    await store.clearAllForCurrentUser();
  }

  final buildings = [
    Building(id: 1, buildingName: 'Sunrise Residency', address: '12 MG Road', area: 'Indiranagar', caretakerName: 'Ramesh', caretakerPhone: '9845012345', securityPhone: '9845012346'),
    Building(id: 2, buildingName: 'Green Valley Apartments', address: '8 5th Cross', area: 'Koramangala', caretakerName: 'Suresh', caretakerPhone: '9845078901', securityPhone: '9845078902'),
  ];

  final flats = [
    Flat(id: 1, buildingId: 1, flatNumber: 'A-101', floor: '1', monthlyRent: 18500, status: 'occupied'),
    Flat(id: 2, buildingId: 1, flatNumber: 'A-102', floor: '1', monthlyRent: 16500, status: 'occupied'),
    Flat(id: 3, buildingId: 1, flatNumber: 'B-201', floor: '2', monthlyRent: 22000, status: 'vacant'),
    Flat(id: 4, buildingId: 2, flatNumber: 'G-01', floor: 'G', monthlyRent: 15000, status: 'occupied'),
    Flat(id: 5, buildingId: 2, flatNumber: 'G-02', floor: 'G', monthlyRent: 15000, status: 'vacant'),
    Flat(id: 6, buildingId: 2, flatNumber: 'S-301', floor: '3', monthlyRent: 26000, status: 'occupied'),
  ];

  final tenants = [
    Tenant(id: 1, name: 'Arjun Mehta', phone: '9876501234', ksebNo: 'KSEB-10482', address: 'Indiranagar, Bengaluru', idProof: 'Aadhaar'),
    Tenant(id: 2, name: 'Priya Nair', phone: '9876505678', ksebNo: 'KSEB-22910', address: 'Koramangala, Bengaluru', idProof: 'PAN'),
    Tenant(id: 3, name: 'Rahul Verma', phone: '9876511122', ksebNo: 'KSEB-33871', address: 'HSR Layout, Bengaluru', idProof: 'Aadhaar'),
    Tenant(id: 4, name: 'Sneha Iyer', phone: '9876544433', ksebNo: 'KSEB-44120', address: 'Whitefield, Bengaluru', idProof: 'Voter ID'),
  ];

  final leases = [
    Lease(id: 1, tenantId: 1, flatId: 1, leaseStart: '2026-01-01', leaseEnd: '2026-12-31', monthlyRent: 18500, advanceMonths: 2, securityDeposit: 37000, tenantName: 'Arjun Mehta', tenantPhone: '9876501234', flatNumber: 'A-101', buildingName: 'Sunrise Residency', buildingId: 1),
    Lease(id: 2, tenantId: 2, flatId: 2, leaseStart: '2026-03-01', leaseEnd: '2027-02-28', monthlyRent: 16500, advanceMonths: 1, securityDeposit: 16500, tenantName: 'Priya Nair', tenantPhone: '9876505678', flatNumber: 'A-102', buildingName: 'Sunrise Residency', buildingId: 1),
    Lease(id: 3, tenantId: 3, flatId: 4, leaseStart: '2026-02-15', leaseEnd: '2027-02-14', monthlyRent: 15000, advanceMonths: 2, securityDeposit: 30000, tenantName: 'Rahul Verma', tenantPhone: '9876511122', flatNumber: 'G-01', buildingName: 'Green Valley Apartments', buildingId: 2),
    Lease(id: 4, tenantId: 4, flatId: 6, leaseStart: '2026-05-01', leaseEnd: '2027-04-30', monthlyRent: 26000, advanceMonths: 3, securityDeposit: 78000, tenantName: 'Sneha Iyer', tenantPhone: '9876544433', flatNumber: 'S-301', buildingName: 'Green Valley Apartments', buildingId: 2),
  ];

  final payments = [
    RentPayment(id: 1, leaseId: 1, month: 10, year: 2026, amount: 18500, amountPaid: 18500, balance: 0, paymentDate: '2026-10-02', paymentMethod: 'UPI', status: 'paid', settled: true, tenantName: 'Arjun Mehta', flatNumber: 'A-101', buildingName: 'Sunrise Residency', buildingId: 1, tenantId: 1, flatId: 1, monthlyRent: 18500),
    RentPayment(id: 2, leaseId: 1, month: 11, year: 2026, amount: 18500, amountPaid: 10000, balance: 8500, paymentDate: '2026-11-03', paymentMethod: 'Cash', status: 'partial', settled: false, tenantName: 'Arjun Mehta', flatNumber: 'A-101', buildingName: 'Sunrise Residency', buildingId: 1, tenantId: 1, flatId: 1, monthlyRent: 18500),
    RentPayment(id: 3, leaseId: 2, month: 11, year: 2026, amount: 16500, amountPaid: 16500, balance: 0, paymentDate: '2026-11-01', paymentMethod: 'UPI', status: 'paid', settled: true, tenantName: 'Priya Nair', flatNumber: 'A-102', buildingName: 'Sunrise Residency', buildingId: 1, tenantId: 2, flatId: 2, monthlyRent: 16500),
    RentPayment(id: 4, leaseId: 3, month: 11, year: 2026, amount: 15000, amountPaid: 0, balance: 15000, paymentDate: '2026-11-05', paymentMethod: 'Cash', status: 'not_paid', settled: false, tenantName: 'Rahul Verma', flatNumber: 'G-01', buildingName: 'Green Valley Apartments', buildingId: 2, tenantId: 3, flatId: 4, monthlyRent: 15000),
    RentPayment(id: 5, leaseId: 4, month: 10, year: 2026, amount: 26000, amountPaid: 26000, balance: 0, paymentDate: '2026-10-04', paymentMethod: 'Bank Transfer', status: 'paid', settled: true, tenantName: 'Sneha Iyer', flatNumber: 'S-301', buildingName: 'Green Valley Apartments', buildingId: 2, tenantId: 4, flatId: 6, monthlyRent: 26000),
  ];

  await store.saveAllFromApi(buildings, flats, tenants, leases, payments);
  await store.addAmenityToCatalog({'name': 'Parking', 'icon': 'P'});
  await store.addAmenityToCatalog({'name': 'Gym', 'icon': 'G'});
  await store.addAmenityToCatalog({'name': 'Lift', 'icon': 'L'});
  await store.setDemoSeeded(true);
}

/// Deliberately restores the baseline demo dataset and demo user accounts,
/// discarding local demo edits.
Future<void> resetDemoData(DataStore store) async {
  await store.resetDemoUsers();
  await seedDemoData(store, force: true);
}
