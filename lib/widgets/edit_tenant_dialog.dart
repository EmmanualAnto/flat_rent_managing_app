import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../responsive.dart';
import '../services/unsaved_work_guard.dart';
import '../services/whatsapp_helper.dart';
import '../theme.dart';
import '../utils/date_formatters.dart';
import '../utils/error_mapper.dart';
import 'app_header_bar.dart';
import 'document_attachments.dart';
import 'loading_button.dart';

/// Opens the full mobile-friendly Edit Tenant & Active Lease editor from
/// TenantsScreen or TenantDetailsScreen.
Future<void> showEditTenantDialog(BuildContext context, Tenant tenant) async {
  if (tenant.id == null) return;
  await Navigator.push<bool>(
    context,
    MaterialPageRoute(
      builder: (_) => EditTenantScreen(tenantId: tenant.id!, initialTenant: tenant),
    ),
  );
}

class EditTenantScreen extends StatefulWidget {
  final int tenantId;
  final Tenant initialTenant;

  const EditTenantScreen({
    super.key,
    required this.tenantId,
    required this.initialTenant,
  });

  @override
  State<EditTenantScreen> createState() => _EditTenantScreenState();
}

class _EditTenantScreenState extends State<EditTenantScreen> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _phone2Ctrl;
  late final TextEditingController _ksebCtrl;
  late final TextEditingController _addressCtrl;

  // Active lease controllers (populated if an active lease exists).
  final _advanceCtrl = TextEditingController();
  final _depositCtrl = TextEditingController();
  DateTime? _leaseStart;
  DateTime? _leaseEnd;
  Lease? _activeLease;

  late List<Map<String, String>> _documents;
  bool _documentsChanged = false;
  final Set<String> _removedDocIds = <String>{};
  late List<Map<String, dynamic>> _selectedAmenities;
  bool _saving = false;
  final _dirtyTracker = DirtyFormTracker();
  String _initName = '';
  String _initPhone = '';
  String _initPhone2 = '';
  String _initKseb = '';
  String _initAddress = '';
  String _initAdvance = '';
  String _initDeposit = '';

  void _syncDirty() {
    _dirtyTracker.setDirty(
      _documentsChanged ||
          _nameCtrl.text != _initName ||
          _phoneCtrl.text != _initPhone ||
          _phone2Ctrl.text != _initPhone2 ||
          _ksebCtrl.text != _initKseb ||
          _addressCtrl.text != _initAddress ||
          _advanceCtrl.text != _initAdvance ||
          _depositCtrl.text != _initDeposit,
    );
  }

  static const Map<String, IconData> _amenityIcons = {
    'fan': Icons.wind_power,
    'ceiling fan': Icons.wind_power,
    'ac': Icons.ac_unit,
    'air conditioner': Icons.ac_unit,
    'light': Icons.lightbulb,
    'lights': Icons.lightbulb,
    'tube light': Icons.lightbulb_outline,
    'bed': Icons.bed,
    'bedsheet': Icons.bed,
    'sofa': Icons.weekend,
    'tv': Icons.tv,
    'television': Icons.tv,
    'fridge': Icons.kitchen,
    'refrigerator': Icons.kitchen,
    'washing machine': Icons.local_laundry_service,
    'geyser': Icons.hot_tub,
    'water heater': Icons.hot_tub,
    'water purifier': Icons.water_drop,
    'ro': Icons.water_drop,
    'curtain': Icons.curtains,
    'curtains': Icons.curtains,
    'wardrobe': Icons.inventory_2,
    'almirah': Icons.inventory_2,
    'mirror': Icons.center_focus_strong,
    'table': Icons.table_chart,
    'dining table': Icons.table_chart,
    'chair': Icons.chair,
    'wifi': Icons.wifi,
    'internet': Icons.wifi,
    'microwave': Icons.microwave,
    'oven': Icons.microwave,
    'exhaust fan': Icons.air,
    'chimney': Icons.air,
    'camera': Icons.videocam,
    'cctv': Icons.videocam,
    'intercom': Icons.phone_in_talk,
    'lock': Icons.lock,
    'smart lock': Icons.lock,
    'mattress': Icons.bed,
    'pillow': Icons.bed,
    'dining chair': Icons.chair,
    'shoe rack': Icons.inventory,
    'bookshelf': Icons.library_books,
    'power backup': Icons.battery_charging_full,
    'inverter': Icons.battery_charging_full,
    'generator': Icons.electric_bolt,
    'modular kitchen': Icons.kitchen,
    'balcony': Icons.balcony,
    'parking': Icons.local_parking,
    'car parking': Icons.local_parking,
    'bike parking': Icons.two_wheeler,
    'elevator': Icons.elevator,
    'lift': Icons.elevator,
    'security': Icons.security,
  };

  @override
  void initState() {
    super.initState();
    final t = widget.initialTenant;
    _nameCtrl = TextEditingController(text: t.name);
    _phoneCtrl = TextEditingController(
      text: WhatsAppHelper.formatPhoneForInput(t.phone),
    );
    _phone2Ctrl = TextEditingController(
      text: WhatsAppHelper.formatPhoneForInput(t.phone2),
    );
    _ksebCtrl = TextEditingController(text: t.ksebNo);
    _addressCtrl = TextEditingController(text: t.address);
    _documents = t.documents.map((d) => Map<String, String>.from(d)).toList();
    _selectedAmenities =
        t.amenities.map((a) => Map<String, dynamic>.from(a)).toList();

    final p = context.read<AppProvider>();
    final leases = p.getLeasesByTenant(widget.tenantId);
    Lease? active;
    for (final l in leases) {
      if (l.moveOutDate == null) {
        active = l;
        break;
      }
    }
    _activeLease = active;
    if (active != null) {
      _advanceCtrl.text = active.advanceMonths.toString();
      _depositCtrl.text = active.securityDeposit == active.securityDeposit.roundToDouble()
          ? active.securityDeposit.toStringAsFixed(0)
          : active.securityDeposit.toString();
      _leaseStart = _parseDate(active.leaseStart) ?? DateTime.now();
      _leaseEnd = _parseDate(active.leaseEnd) ??
          (_leaseStart ?? DateTime.now()).add(const Duration(days: 330));
    }
    _initName = _nameCtrl.text;
    _initPhone = _phoneCtrl.text;
    _initPhone2 = _phone2Ctrl.text;
    _initKseb = _ksebCtrl.text;
    _initAddress = _addressCtrl.text;
    _initAdvance = _advanceCtrl.text;
    _initDeposit = _depositCtrl.text;
    for (final c in [
      _nameCtrl,
      _phoneCtrl,
      _phone2Ctrl,
      _ksebCtrl,
      _addressCtrl,
      _advanceCtrl,
      _depositCtrl,
    ]) {
      c.addListener(_syncDirty);
    }
  }

  DateTime? _parseDate(String raw) => DateFormatters.tryParseDate(raw);

  String _fmtIsoDate(DateTime d) => DateFormatters.toStorageDate(d);

  String _fmtDisplayDate(DateTime d) => DateFormatters.formatDate(d);

  IconData _iconForAmenity(String name) =>
      _amenityIcons[name.toLowerCase().trim()] ?? Icons.home_repair_service_outlined;

  @override
  void dispose() {
    _dirtyTracker.dispose();
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _phone2Ctrl.dispose();
    _ksebCtrl.dispose();
    _addressCtrl.dispose();
    _advanceCtrl.dispose();
    _depositCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool isStart}) async {
    final initial = isStart
        ? (_leaseStart ?? DateTime.now())
        : (_leaseEnd ?? DateTime.now().add(const Duration(days: 330)));
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2015),
      lastDate: DateTime(2040),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isStart) {
        _leaseStart = picked;
        if (_leaseEnd != null && _leaseEnd!.isBefore(picked)) {
          _leaseEnd = picked.add(const Duration(days: 330));
        }
      } else {
        _leaseEnd = picked;
      }
    });
  }

  Future<void> _showAddCustomAmenityDialog() async {
    final nameCtrl = TextEditingController();
    final qtyCtrl = TextEditingController(text: '1');
    final formKey = GlobalKey<FormState>();

    final added = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Add Amenity'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: nameCtrl,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Amenity Name *',
                  prefixIcon: Icon(Icons.chair_outlined),
                ),
                validator: (v) =>
                    v == null || v.trim().isEmpty ? 'Enter amenity name' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: qtyCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Quantity',
                  prefixIcon: Icon(Icons.numbers),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              final count = int.tryParse(qtyCtrl.text.trim()) ?? 1;
              Navigator.pop(dCtx, {
                'name': nameCtrl.text.trim(),
                'count': count < 1 ? 1 : count,
              });
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    qtyCtrl.dispose();
    if (added == null || !mounted) return;

    await context.read<AppProvider>().addAmenityToCatalog({
      'name': added['name'],
      'icon': 'category',
    });
    if (!mounted) return;
    setState(() {
      final idx = _selectedAmenities.indexWhere(
        (a) =>
            (a['name'] ?? '').toString().toLowerCase() ==
            added['name'].toString().toLowerCase(),
      );
      if (idx != -1) {
        _selectedAmenities[idx]['count'] = added['count'];
      } else {
        _selectedAmenities.add(added);
      }
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!_formKey.currentState!.validate()) return;

    final active = _activeLease;
    if (active != null && _leaseStart != null && _leaseEnd != null) {
      if (_leaseEnd!.isBefore(_leaseStart!)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Lease end date cannot be before lease start date'),
            backgroundColor: AppTheme.danger,
          ),
        );
        return;
      }
    }

    final phoneNorm = WhatsAppHelper.normalizePhone(
      _phoneCtrl.text.trim(),
      requireCountryCode: true,
    );
    final phone2Raw = _phone2Ctrl.text.trim();
    final phone2Norm = phone2Raw.isNotEmpty
        ? WhatsAppHelper.normalizePhone(phone2Raw, requireCountryCode: true)
        : null;

    setState(() => _saving = true);
    final releasePending = UnsavedWorkGuard.markPending();
    final p = context.read<AppProvider>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      final updatedTenant = Tenant(
        id: widget.tenantId,
        name: _nameCtrl.text.trim(),
        phone: phoneNorm.displayNumber ?? _phoneCtrl.text.trim(),
        phone2: phone2Norm?.displayNumber ?? phone2Raw,
        ksebNo: _ksebCtrl.text.trim(),
        address: _addressCtrl.text.trim(),
        // Preserve any previously stored legacy ID proof text for backward compatibility.
        idProof: widget.initialTenant.idProof,
        documents: _documents,
        amenities: _selectedAmenities,
      );
      Lease? leaseToUpdate;
      if (active != null && active.id != null) {
        final nextStart = _leaseStart != null ? _fmtIsoDate(_leaseStart!) : active.leaseStart;
        final nextEnd = _leaseEnd != null ? _fmtIsoDate(_leaseEnd!) : active.leaseEnd;
        final nextAdvance = int.tryParse(_advanceCtrl.text.trim()) ?? 0;
        final nextDeposit = double.tryParse(_depositCtrl.text.trim()) ?? 0;

        final leaseChanged = nextStart != active.leaseStart ||
            nextEnd != active.leaseEnd ||
            nextAdvance != active.advanceMonths ||
            nextDeposit != active.securityDeposit;

        if (leaseChanged) {
          leaseToUpdate = active.copyWith(
            leaseStart: nextStart,
            leaseEnd: nextEnd,
            advanceMonths: nextAdvance,
            securityDeposit: nextDeposit,
          );
        }
      }

      await p.updateTenantAndLease(
        updatedTenant,
        leaseToUpdate,
        expectedTenantUpdatedAt: widget.initialTenant.updatedAt,
        expectedLeaseUpdatedAt: active?.updatedAt,
        includeDocuments: _documentsChanged,
        removedDocIds: _removedDocIds.isEmpty ? null : _removedDocIds.toList(),
      );

      if (!mounted) return;
      _dirtyTracker.setDirty(false);
      releasePending();
      Navigator.pop(context, true);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            p.isOnline ? 'Tenant details updated' : 'Tenant details saved locally',
          ),
          backgroundColor: p.isOnline ? AppTheme.success : AppTheme.warning,
        ),
      );
    } catch (e) {
      releasePending();
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(ErrorMapper.friendly(e, action: 'update tenant')),
          backgroundColor: AppTheme.danger,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final catalog = p.amenitiesCatalog;
    final currentLease = _activeLease;
    final pastLeaseCount =
        p.getLeasesByTenant(widget.tenantId).where((l) => l.moveOutDate != null).length;

    return PopScope<Object?>(
      canPop: !_saving,
      child: Scaffold(
        appBar: const AppHeaderBar(title: 'Edit Tenant'),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
          child: R.constrain(
            context,
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Section 1: Tenant Profile & Contact Details
                  Container(
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppTheme.sectionHeader(
                          'Tenant Details',
                          icon: Icons.person_outline,
                        ),
                        TextFormField(
                          controller: _nameCtrl,
                          textCapitalization: TextCapitalization.words,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'Full Name *',
                            prefixIcon: Icon(Icons.person_outline),
                          ),
                          validator: (v) =>
                              v == null || v.trim().isEmpty ? 'Enter tenant name' : null,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _phoneCtrl,
                          keyboardType: TextInputType.phone,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'Primary Mobile *',
                            hintText: '+91 98765 43210',
                            helperText: 'Enter phone number with country code',
                            prefixIcon: Icon(Icons.phone_outlined),
                          ),
                          validator: (v) {
                            final norm = WhatsAppHelper.normalizePhone(
                              v,
                              requireCountryCode: true,
                            );
                            return norm.isValid ? null : norm.errorMessage;
                          },
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _phone2Ctrl,
                          keyboardType: TextInputType.phone,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'Alternate Mobile (optional)',
                            hintText: '+91 98765 43210',
                            helperText: 'Enter phone number with country code',
                            prefixIcon: Icon(Icons.phone_android_outlined),
                          ),
                          validator: (v) {
                            if (v == null || v.trim().isEmpty) return null;
                            final norm = WhatsAppHelper.normalizePhone(
                              v,
                              requireCountryCode: true,
                            );
                            return norm.isValid ? null : norm.errorMessage;
                          },
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _ksebCtrl,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'KSEB Consumer No (optional)',
                            prefixIcon: Icon(Icons.bolt_outlined),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _addressCtrl,
                          maxLines: 2,
                          textInputAction: TextInputAction.done,
                          decoration: const InputDecoration(
                            labelText: 'Permanent Address (optional)',
                            prefixIcon: Icon(Icons.location_on_outlined),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Section 2: Active Lease Details (never alters historical leases/payments)
                  Container(
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppTheme.sectionHeader(
                          'Active Lease Details',
                          icon: Icons.assignment_outlined,
                          trailing: currentLease != null
                              ? AppTheme.statusChip('Active', AppTheme.success)
                              : AppTheme.statusChip('None', AppTheme.textSecondary),
                        ),
                        if (currentLease == null) ...[
                          Text(
                            pastLeaseCount > 0
                                ? 'This tenant has moved out. Past lease records ($pastLeaseCount) and payment history are preserved as read-only.'
                                : 'No active lease is linked to this tenant.',
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppTheme.textSecondary,
                              height: 1.4,
                            ),
                          ),
                        ] else ...[
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.lavender,
                              borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                            ),
                            child: Text(
                              [
                                if (currentLease.flatNumber?.isNotEmpty == true)
                                  'Flat ${currentLease.flatNumber}',
                                if (currentLease.buildingName?.isNotEmpty == true)
                                  currentLease.buildingName!,
                              ].join(' · '),
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                                color: AppTheme.primaryDark,
                              ),
                            ),
                          ),
                          Row(
                            children: [
                              Expanded(
                                child: _DatePickerTile(
                                  label: 'Lease Start *',
                                  value: _leaseStart != null
                                      ? _fmtDisplayDate(_leaseStart!)
                                      : DateFormatters.formatDate(currentLease.leaseStart),
                                  onTap: () => _pickDate(isStart: true),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: _DatePickerTile(
                                  label: 'Lease End *',
                                  value: _leaseEnd != null
                                      ? _fmtDisplayDate(_leaseEnd!)
                                      : DateFormatters.formatDate(currentLease.leaseEnd),
                                  onTap: () => _pickDate(isStart: false),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  controller: _advanceCtrl,
                                  keyboardType: TextInputType.number,
                                  textInputAction: TextInputAction.next,
                                  decoration: const InputDecoration(
                                    labelText: 'Advance (months)',
                                    prefixIcon: Icon(Icons.calendar_view_month_outlined),
                                  ),
                                  validator: (v) {
                                    if (v == null || v.trim().isEmpty) return null;
                                    final n = int.tryParse(v.trim());
                                    if (n == null || n < 0 || n > 1200) {
                                      return 'Enter 0–1200 months';
                                    }
                                    return null;
                                  },
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextFormField(
                                  controller: _depositCtrl,
                                  keyboardType: const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                                  textInputAction: TextInputAction.done,
                                  decoration: const InputDecoration(
                                    labelText: 'Security Deposit (₹)',
                                    prefixIcon: Icon(Icons.savings_outlined),
                                  ),
                                  validator: (v) {
                                    if (v == null || v.trim().isEmpty) return null;
                                    final n = double.tryParse(v.trim());
                                    if (n == null ||
                                        !n.isFinite ||
                                        n < 0 ||
                                        n >= 10000000000 ||
                                        (n * 100).roundToDouble() != n * 100) {
                                      return 'Enter a valid amount';
                                    }
                                    return null;
                                  },
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'Updates only the active lease and flat rent. Past moved-out leases and payment history remain unchanged.',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: AppTheme.textSecondary,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),

                  // Section 3: Amenities
                  Container(
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppTheme.sectionHeader(
                          'Amenities (${_selectedAmenities.length})',
                          icon: Icons.chair_outlined,
                          trailing: TextButton.icon(
                            onPressed: _showAddCustomAmenityDialog,
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('Custom'),
                          ),
                        ),
                        if (catalog.isNotEmpty)
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: catalog.map((item) {
                              final name = (item['name'] ?? '').toString();
                              final selected = _selectedAmenities.any(
                                (a) => (a['name'] ?? '').toString() == name,
                              );
                              return FilterChip(
                                selected: selected,
                                avatar: Icon(_iconForAmenity(name), size: 16),
                                label: Text(name),
                                onSelected: (on) {
                                  setState(() {
                                    if (on) {
                                      _selectedAmenities.add({'name': name, 'count': 1});
                                    } else {
                                      _selectedAmenities.removeWhere(
                                        (a) => (a['name'] ?? '').toString() == name,
                                      );
                                    }
                                  });
                                },
                              );
                            }).toList(),
                          ),
                        if (_selectedAmenities.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          ..._selectedAmenities.asMap().entries.map((entry) {
                            final idx = entry.key;
                            final item = entry.value;
                            final name = (item['name'] ?? '').toString();
                            final count = (item['count'] as num?)?.toInt() ?? 1;
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: [
                                  Icon(
                                    _iconForAmenity(name),
                                    size: 18,
                                    color: AppTheme.primary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      name,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 13.5,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.remove_circle_outline, size: 20),
                                    onPressed: () {
                                      setState(() {
                                        if (count > 1) {
                                          _selectedAmenities[idx]['count'] = count - 1;
                                        } else {
                                          _selectedAmenities.removeAt(idx);
                                        }
                                      });
                                    },
                                  ),
                                  Text(
                                    '$count',
                                    style: const TextStyle(fontWeight: FontWeight.w700),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.add_circle_outline, size: 20),
                                    onPressed: () => setState(
                                      () => _selectedAmenities[idx]['count'] = count + 1,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }),
                        ] else if (catalog.isEmpty) ...[
                          const Text(
                            'No amenities added yet.',
                            style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                          ),
                        ],
                      ],
                    ),
                  ),

                  // Section 4: Documents & Attachments
                  Container(
                    margin: const EdgeInsets.only(bottom: 18),
                    decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
                    padding: const EdgeInsets.all(16),
                    child: DocumentsEditor(
                      tenantId: widget.tenantId,
                      documents: _documents,
                      emptyText: 'No documents attached yet.',
                      onChanged: (docs) {
                        setState(() {
                          final nextIds = docs
                              .map((d) => (d['id'] ?? '').trim())
                              .where((id) => id.isNotEmpty)
                              .toSet();
                          for (final prev in _documents) {
                            final id = (prev['id'] ?? '').trim();
                            if (id.isNotEmpty && !nextIds.contains(id)) {
                              _removedDocIds.add(id);
                            }
                          }
                          _documents = docs;
                          _documentsChanged = true;
                          _syncDirty();
                        });
                      },
                    ),
                  ),

                  LoadingButton(
                    label: 'Save Changes',
                    loadingLabel: 'Saving changes...',
                    icon: Icons.check,
                    busy: _saving,
                    onPressed: _save,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}

class _DatePickerTile extends StatelessWidget {
  final String label;
  final String value;
  final VoidCallback onTap;

  const _DatePickerTile({
    required this.label,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: const Icon(Icons.calendar_today_outlined, size: 18),
        ),
        child: Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
