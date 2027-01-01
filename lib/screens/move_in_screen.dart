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
import '../widgets/app_header_bar.dart';
import '../widgets/app_loading.dart';
import '../widgets/document_attachments.dart';
import '../widgets/loading_button.dart';

class MoveInScreen extends StatefulWidget {
  final int? buildingId;
  final int? flatId;
  const MoveInScreen({super.key, this.buildingId, this.flatId});

  @override
  State<MoveInScreen> createState() => _MoveInScreenState();
}

class _MoveInScreenState extends State<MoveInScreen> {
  int _step = 0;
  int? _buildingId;
  int? _flatId;

  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _phone2Ctrl = TextEditingController();
  final _ksebCtrl = TextEditingController();
  final _addrCtrl = TextEditingController();
  List<Map<String, String>> _documents = [];
  final _leaseStartCtrl = TextEditingController();
  final _leaseEndCtrl = TextEditingController();
  final _advanceMonthsCtrl = TextEditingController(text: '0');
  final _depositCtrl = TextEditingController();
  final _rentCtrl = TextEditingController();
  final List<Map<String, dynamic>> _selectedAmenities = [];
  bool _saving = false;
  String _statusMessage = 'Saving tenant details...';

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
    'coffee table': Icons.table_chart,
    'side table': Icons.table_chart,
    'power backup': Icons.battery_charging_full,
    'inverter': Icons.battery_charging_full,
    'generator': Icons.electric_bolt,
    'water tank': Icons.water,
    'gas pipeline': Icons.local_gas_station,
    'modular kitchen': Icons.kitchen,
    'kitchen cabinet': Icons.kitchen,
    'bathroom fittings': Icons.bathtub,
    'geyser bathroom': Icons.bathtub,
    'shower': Icons.shower,
    'wash basin': Icons.bathtub,
    'toilet': Icons.wc,
    'soap dish': Icons.bathtub,
    'towel rack': Icons.bathtub,
    'dustbin': Icons.delete_outline,
    'fire extinguisher': Icons.fire_extinguisher,
    'smoke detector': Icons.smoke_free,
    'doorbell': Icons.doorbell,
    'nameplate': Icons.abc,
    'iron': Icons.iron,
    'ironing board': Icons.iron,
    'vacuum cleaner': Icons.cleaning_services,
    'air purifier': Icons.air,
    'dehumidifier': Icons.air,
    'water heater geyser': Icons.hot_tub,
    'storage': Icons.storage,
    'loft': Icons.archive,
    'balcony': Icons.balcony,
    'parking': Icons.local_parking,
    'car parking': Icons.local_parking,
    'bike parking': Icons.two_wheeler,
    'elevator': Icons.elevator,
    'lift': Icons.elevator,
    'staircase': Icons.stairs,
    'garden': Icons.yard,
    'pool': Icons.pool,
    'gym': Icons.fitness_center,
    'clubhouse': Icons.meeting_room,
    'play area': Icons.sports_baseball,
    'community hall': Icons.groups,
    'security': Icons.security,
    'guard': Icons.security,
  };

  final _dirtyTracker = DirtyFormTracker();

  void _syncDirty() {
    _dirtyTracker.setDirty(
      _nameCtrl.text.trim().isNotEmpty ||
          _phoneCtrl.text.trim().isNotEmpty ||
          _phone2Ctrl.text.trim().isNotEmpty ||
          _ksebCtrl.text.trim().isNotEmpty ||
          _addrCtrl.text.trim().isNotEmpty ||
          _rentCtrl.text.trim().isNotEmpty ||
          _depositCtrl.text.trim().isNotEmpty ||
          _documents.isNotEmpty ||
          _selectedAmenities.isNotEmpty,
    );
  }

  @override
  void dispose() {
    _dirtyTracker.dispose();
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _phone2Ctrl.dispose();
    _ksebCtrl.dispose();
    _addrCtrl.dispose();
    _leaseStartCtrl.dispose();
    _leaseEndCtrl.dispose();
    _advanceMonthsCtrl.dispose();
    _depositCtrl.dispose();
    _rentCtrl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    for (final c in [
      _nameCtrl,
      _phoneCtrl,
      _phone2Ctrl,
      _ksebCtrl,
      _addrCtrl,
      _rentCtrl,
      _depositCtrl,
    ]) {
      c.addListener(_syncDirty);
    }
    if (widget.buildingId != null && widget.flatId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            _buildingId = widget.buildingId;
            _flatId = widget.flatId;
            _step = 1;
          });
        }
      });
    }
  }

  Future<void> _pickDate(TextEditingController ctrl) async {
    final initial = DateFormatters.tryParseDate(ctrl.text) ?? DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (d != null) {
      ctrl.text = DateFormatters.formatDate(d);
    }
  }

  void _next() {
    if (_step == 0) {
      if (_flatId == null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Select a flat')));
        return;
      }
      setState(() => _step = 1);
    } else {
      _save();
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_flatId == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Select a flat')));
      return;
    }
    if (_nameCtrl.text.trim().isEmpty || _phoneCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Name and Phone required')));
      return;
    }
    final phoneNorm = WhatsAppHelper.normalizePhone(
      _phoneCtrl.text.trim(),
      requireCountryCode: true,
    );
    if (!phoneNorm.isValid || phoneNorm.displayNumber == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            phoneNorm.errorMessage ??
                'Enter phone number with country code (e.g. +91 98765 43210)',
          ),
          backgroundColor: AppTheme.danger,
        ),
      );
      return;
    }
    String normalizedPhone2 = '';
    if (_phone2Ctrl.text.trim().isNotEmpty) {
      final phone2Norm = WhatsAppHelper.normalizePhone(
        _phone2Ctrl.text.trim(),
        requireCountryCode: true,
      );
      if (!phone2Norm.isValid || phone2Norm.displayNumber == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              phone2Norm.errorMessage ??
                  'Enter alternate phone number with country code',
            ),
            backgroundColor: AppTheme.danger,
          ),
        );
        return;
      }
      normalizedPhone2 = phone2Norm.displayNumber!;
    }
    if (_leaseStartCtrl.text.isEmpty || _leaseEndCtrl.text.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Lease dates required')));
      return;
    }
    final startDate = DateFormatters.tryParseDate(_leaseStartCtrl.text.trim());
    final endDate = DateFormatters.tryParseDate(_leaseEndCtrl.text.trim());
    if (startDate == null || endDate == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter valid lease start and end dates'),
          backgroundColor: AppTheme.danger,
        ),
      );
      return;
    }
    if (endDate.isBefore(startDate)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Lease end date cannot be before start date'),
          backgroundColor: AppTheme.danger,
        ),
      );
      return;
    }
    final p = context.read<AppProvider>();
    final existingFlat = p.getFlat(_flatId!);
    final existingBld = existingFlat != null
        ? p.getBuilding(existingFlat.buildingId)
        : null;
    final rent = double.tryParse(_rentCtrl.text.trim()) ?? 0;
    if (!validRent(rent)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a valid monthly rent'),
          backgroundColor: AppTheme.danger,
        ),
      );
      return;
    }
    final advanceRaw = _advanceMonthsCtrl.text.trim();
    final advanceMonths = advanceRaw.isEmpty ? 0 : int.tryParse(advanceRaw);
    if (advanceMonths == null || advanceMonths < 0 || advanceMonths > 1200) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Advance months must be a whole number between 0 and 1200.'),
          backgroundColor: AppTheme.danger,
        ),
      );
      return;
    }
    final depositRaw = _depositCtrl.text.trim();
    final securityDeposit = depositRaw.isEmpty ? 0.0 : double.tryParse(depositRaw);
    if (securityDeposit == null ||
        !securityDeposit.isFinite ||
        securityDeposit < 0 ||
        securityDeposit >= 10000000000 ||
        (securityDeposit * 100).roundToDouble() != securityDeposit * 100) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a valid security deposit amount (up to 2 decimal places).'),
          backgroundColor: AppTheme.danger,
        ),
      );
      return;
    }
    setState(() {
      _saving = true;
      _statusMessage = 'Saving tenant details...';
    });
    final releasePending = UnsavedWorkGuard.markPending();
    try {
      final tenant = Tenant(
        name: _nameCtrl.text.trim(),
        phone: phoneNorm.displayNumber!,
        phone2: normalizedPhone2,
        ksebNo: _ksebCtrl.text.trim(),
        address: _addrCtrl.text.trim(),
        documents: List<Map<String, String>>.from(_documents),
        amenities: _selectedAmenities,
      );
      final messenger = ScaffoldMessenger.of(context);
      final lease = Lease(
        tenantId: 0,
        flatId: _flatId!,
        leaseStart: DateFormatters.toStorageDate(_leaseStartCtrl.text.trim()),
        leaseEnd: DateFormatters.toStorageDate(_leaseEndCtrl.text.trim()),
        monthlyRent: rent,
        advanceMonths: advanceMonths,
        securityDeposit: securityDeposit,
        tenantName: tenant.name,
        tenantPhone: tenant.phone,
        flatNumber: existingFlat?.flatNumber,
        buildingName: existingBld?.buildingName ?? existingFlat?.buildingName,
        buildingId: existingFlat?.buildingId,
      );
      await p.moveIn(
        tenant,
        lease,
        onStatusChanged: (status) {
          if (mounted && _statusMessage != status) {
            setState(() => _statusMessage = status);
          }
        },
      );
      _dirtyTracker.setDirty(false);
      if (!mounted) return;
      Navigator.pop(context, true);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            p.isOnline
                ? 'Tenant moved in successfully'
                : 'Moved in offline — queued for sync',
          ),
          backgroundColor: p.isOnline ? AppTheme.success : AppTheme.warning,
        ),
      );
    } on CrudFailure catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.message),
            backgroundColor:
                e.uncertainOutcome ? AppTheme.warning : AppTheme.danger,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ErrorMapper.friendly(e, action: 'complete move-in')),
            backgroundColor: AppTheme.danger,
          ),
        );
      }
    } finally {
      releasePending();
      if (mounted) setState(() => _saving = false);
    }
  }

  IconData _getAmenityIcon(String name) {
    final lower = name.toLowerCase().trim();
    if (_amenityIcons.containsKey(lower)) return _amenityIcons[lower]!;
    for (final entry in _amenityIcons.entries) {
      if (lower.contains(entry.key) || entry.key.contains(lower)) {
        return entry.value;
      }
    }
    return Icons.category;
  }

  Color _getAmenityColor(String name) {
    final lower = name.toLowerCase().trim();
    if (lower.contains('fan') || lower.contains('ac') || lower.contains('air')) {
      return AppTheme.info;
    }
    if (lower.contains('light') || lower.contains('lamp')) {
      return AppTheme.warning;
    }
    if (lower.contains('bed') ||
        lower.contains('mattress') ||
        lower.contains('pillow')) {
      return AppTheme.primary;
    }
    if (lower.contains('fridge') ||
        lower.contains('refrigerator') ||
        lower.contains('kitchen')) {
      return AppTheme.success;
    }
    if (lower.contains('security') ||
        lower.contains('lock') ||
        lower.contains('guard')) {
      return AppTheme.danger;
    }
    return AppTheme.primary;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final vacantFlats = p.flats.where((f) => f.status == 'vacant').toList();
    if (_buildingId != null) {
      vacantFlats.retainWhere((f) => f.buildingId == _buildingId);
    }

    return PopScope<Object?>(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppHeaderBar(
          title: _step == 0 ? 'Move In — Select Flat' : 'Move In — Details',
        ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          child: R.constrain(
            context,
            child: Column(
              children: [
                if (p.loading && p.flats.isEmpty) ...[
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: InlineLoadingPill(
                      message: 'Loading properties and flats...',
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                _stepIndicator(),
                const SizedBox(height: 18),
                _step == 0 ? _buildStep1(p, vacantFlats) : _buildStep2(p),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }

  Widget _stepIndicator() {
    return Container(
      decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          _stepDot(0, 'Select Flat'),
          _stepLine(),
          _stepDot(1, 'Tenant & Lease'),
        ],
      ),
    );
  }

  Widget _stepDot(int index, String label) {
    final active = _step >= index;
    final done = _step > index;
    return Expanded(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: done
                  ? AppTheme.success
                  : (active ? AppTheme.primary : AppTheme.surfaceSubtle),
            ),
            child: Center(
              child: done
                  ? const Icon(Icons.check, color: Colors.white, size: 16)
                  : Text(
                      '${index + 1}',
                      style: TextStyle(
                        color: active ? Colors.white : AppTheme.textSecondary,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                color: active ? AppTheme.primaryDark : AppTheme.textSecondary,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _stepLine() {
    return Container(
      width: 28,
      height: 2,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      color: _step > 0 ? AppTheme.success : AppTheme.border,
    );
  }

  Widget _buildStep1(AppProvider p, List<Flat> vacantFlats) {
    return Container(
      decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTheme.sectionHeader(
            'Choose a Vacant Flat',
            icon: Icons.home_outlined,
          ),
          DropdownButtonFormField<int>(
            initialValue: _buildingId,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Building',
              prefixIcon: Icon(Icons.business),
            ),
            items: p.buildings
                .map(
                  (b) => DropdownMenuItem(
                    value: b.id,
                    child: Text(
                      b.buildingName,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            onChanged: (v) => setState(() {
              _buildingId = v;
              _flatId = null;
            }),
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<int>(
            initialValue: _flatId,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Vacant Flat *',
              prefixIcon: Icon(Icons.home),
            ),
            items: vacantFlats
                .map(
                  (f) => DropdownMenuItem(
                    value: f.id,
                    child: Text(
                      '${f.flatNumber} — Floor ${f.floor}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            onChanged: (v) => setState(() => _flatId = v),
          ),
          const SizedBox(height: 22),
          ElevatedButton(onPressed: _next, child: const Text('Continue')),
        ],
      ),
    );
  }

  Widget _buildStep2(AppProvider p) {
    final selectedFlat = _flatId != null ? p.getFlat(_flatId!) : null;
    final selectedBuilding = selectedFlat != null
        ? p.getBuilding(selectedFlat.buildingId)
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (selectedFlat != null)
          Container(
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTheme.lavender,
              borderRadius: BorderRadius.circular(AppTheme.radiusLg),
              border: Border.all(
                color: AppTheme.primary.withValues(alpha: 0.22),
              ),
            ),
            child: Row(
              children: [
                AppTheme.iconBadge(
                  Icons.home_outlined,
                  color: Colors.white,
                  background: AppTheme.primary,
                  size: 40,
                  iconSize: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Flat ${selectedFlat.flatNumber}${selectedBuilding != null ? ' · ${selectedBuilding.buildingName}' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                          color: AppTheme.primaryDark,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        selectedFlat.floor.isEmpty ? '' : 'Floor ${selectedFlat.floor}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.flatId == null)
                  TextButton(
                    onPressed: () => setState(() => _step = 0),
                    child: const Text('Change'),
                  ),
              ],
            ),
          ),
        Container(
          margin: const EdgeInsets.only(bottom: 14),
          decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppTheme.sectionHeader(
                'Tenant Information',
                icon: Icons.person_outline,
              ),
              TextFormField(
                controller: _nameCtrl,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Tenant Name *',
                  prefixIcon: Icon(Icons.person),
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _phoneCtrl,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Mobile Number *',
                  hintText: '+91 98765 43210',
                  helperText: 'Enter phone number with country code',
                  prefixIcon: Icon(Icons.phone),
                ),
                keyboardType: TextInputType.phone,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _phone2Ctrl,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Alternate Mobile (optional)',
                  hintText: '+91 98765 43210',
                  helperText: 'Enter phone number with country code',
                  prefixIcon: Icon(Icons.phone_android),
                ),
                keyboardType: TextInputType.phone,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _ksebCtrl,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'KSEB Consumer No (optional)',
                  prefixIcon: Icon(Icons.bolt),
                ),
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _addrCtrl,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Address (optional)',
                  prefixIcon: Icon(Icons.location_on),
                ),
              ),
            ],
          ),
        ),
        Container(
          margin: const EdgeInsets.only(bottom: 14),
          decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
          padding: const EdgeInsets.all(16),
          child: DocumentsEditor(
            documents: _documents,
            onChanged: (docs) => setState(() => _documents = docs),
            emptyText:
                'Attach ID proof, agreement or other documents (images/PDF)',
          ),
        ),
        Container(
          margin: const EdgeInsets.only(bottom: 14),
          decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppTheme.sectionHeader(
                'Lease & Rent Details',
                icon: Icons.assignment_outlined,
              ),
              TextFormField(
                controller: _leaseStartCtrl,
                readOnly: true,
                decoration: InputDecoration(
                  labelText: 'Lease Start *',
                  prefixIcon: const Icon(Icons.date_range),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.calendar_month),
                    onPressed: () => _pickDate(_leaseStartCtrl),
                  ),
                ),
                onTap: () => _pickDate(_leaseStartCtrl),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _leaseEndCtrl,
                readOnly: true,
                decoration: InputDecoration(
                  labelText: 'Lease End *',
                  prefixIcon: const Icon(Icons.date_range),
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.calendar_month),
                    onPressed: () => _pickDate(_leaseEndCtrl),
                  ),
                ),
                onTap: () => _pickDate(_leaseEndCtrl),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _rentCtrl,
                validator:(v)=>validRent(double.tryParse(v?.trim()??'')??0)?null:'Enter a valid monthly rent',
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Monthly Rent (₹) *',
                  prefixIcon: Icon(Icons.currency_rupee),
                ),
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _advanceMonthsCtrl,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: 'Advance Rent (months, optional)',
                  prefixIcon: Icon(Icons.event_repeat),
                ),
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _depositCtrl,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: 'Security Deposit (₹, optional)',
                  prefixIcon: Icon(Icons.money),
                ),
                keyboardType: TextInputType.number,
              ),
            ],
          ),
        ),
        Container(
          margin: const EdgeInsets.only(bottom: 16),
          decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
          padding: const EdgeInsets.all(16),
          child: _buildAmenitiesSection(p),
        ),
        LoadingButton(
          label: 'Save & Create Lease',
          loadingLabel: _statusMessage,
          icon: Icons.check_circle,
          backgroundColor: AppTheme.primary,
          busy: _saving,
          onPressed: _save,
        ),
      ],
    );
  }

  Widget _buildAmenitiesSection(AppProvider p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppTheme.sectionHeader(
          'Amenities',
          icon: Icons.chair_outlined,
          trailing: TextButton.icon(
            onPressed: () => _showAddAmenityDialog(p),
            icon: const Icon(Icons.add, size: 17),
            label: const Text('Add New'),
          ),
        ),
        const Text(
          'Tap to select, long press to remove',
          style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
        ),
        const SizedBox(height: 12),
        if (p.amenitiesCatalog.isEmpty && _selectedAmenities.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(22),
            decoration: AppTheme.insetDecoration(radius: AppTheme.radiusMd),
            child: const Column(
              children: [
                Icon(Icons.chair_alt, size: 32, color: AppTheme.textSecondary),
                SizedBox(height: 8),
                Text(
                  'No amenities yet',
                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                ),
                SizedBox(height: 2),
                Text(
                  'Tap "Add New" to create amenities',
                  style: TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                ),
              ],
            ),
          )
        else ...[
          if (p.amenitiesCatalog.isNotEmpty) ...[
            const Text(
              'Available Amenities',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: p.amenitiesCatalog.map((a) {
                final name = a['name'] as String? ?? '';
                final isSelected = _selectedAmenities.any(
                  (s) => s['name'] == name,
                );
                final color = _getAmenityColor(name);
                return GestureDetector(
                  onTap: () {
                    setState(() {
                      if (isSelected) {
                        _selectedAmenities.removeWhere(
                          (s) => s['name'] == name,
                        );
                      } else {
                        _selectedAmenities.add({'name': name, 'count': 1});
                      }
                    });
                  },
                  onLongPress: () => _showRemoveAmenityDialog(p, name),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: isSelected ? AppTheme.lavender : AppTheme.cardBg,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isSelected ? AppTheme.primary : AppTheme.border,
                        width: isSelected ? 1.5 : 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _getAmenityIcon(name),
                          size: 17,
                          color: isSelected ? AppTheme.primary : color,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          name,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: isSelected
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: isSelected
                                ? AppTheme.primaryDark
                                : AppTheme.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
          if (_selectedAmenities.isNotEmpty) ...[
            const SizedBox(height: 16),
            const Text(
              'Selected Amenities',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            ..._selectedAmenities.map((a) {
              final name = a['name'] as String? ?? '';
              final count = a['count'] as int? ?? 1;
              final color = _getAmenityColor(name);
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: AppTheme.insetDecoration(radius: AppTheme.radiusMd),
                child: Row(
                  children: [
                    AppTheme.iconBadge(
                      _getAmenityIcon(name),
                      color: color,
                      background: color.withValues(alpha: 0.12),
                      size: 36,
                      iconSize: 18,
                      radius: 10,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        name,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    Container(
                      decoration: BoxDecoration(
                        color: AppTheme.lavender,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(
                              Icons.remove,
                              size: 17,
                              color: AppTheme.primaryDark,
                            ),
                            onPressed: () {
                              setState(() {
                                if (count <= 1) {
                                  _selectedAmenities.removeWhere(
                                    (s) => s['name'] == name,
                                  );
                                } else {
                                  final idx = _selectedAmenities.indexWhere(
                                    (s) => s['name'] == name,
                                  );
                                  if (idx != -1) {
                                    _selectedAmenities[idx] = {
                                      'name': name,
                                      'count': count - 1,
                                    };
                                  }
                                }
                              });
                            },
                            constraints: const BoxConstraints(
                              minWidth: 34,
                              minHeight: 34,
                            ),
                          ),
                          Text(
                            '$count',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.primaryDark,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.add,
                              size: 17,
                              color: AppTheme.primaryDark,
                            ),
                            onPressed: () {
                              setState(() {
                                final idx = _selectedAmenities.indexWhere(
                                  (s) => s['name'] == name,
                                );
                                if (idx != -1) {
                                  _selectedAmenities[idx] = {
                                    'name': name,
                                    'count': count + 1,
                                  };
                                }
                              });
                            },
                            constraints: const BoxConstraints(
                              minWidth: 34,
                              minHeight: 34,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ],
      ],
    );
  }

  void _showAddAmenityDialog(AppProvider p) {
    final ctrl = TextEditingController();
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Amenity'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: ctrl,
                decoration: const InputDecoration(
                  labelText: 'Amenity Name *',
                  hintText: 'e.g. Fan, AC, Bed',
                ),
                textCapitalization: TextCapitalization.words,
                validator: (v) =>
                    v == null || v.trim().isEmpty ? 'Required' : null,
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: AppTheme.insetDecoration(radius: AppTheme.radiusSm),
                child: const Row(
                  children: [
                    Icon(
                      Icons.lightbulb_outline,
                      size: 16,
                      color: AppTheme.primary,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Tip: Common names get matching icons',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              final name = ctrl.text.trim();
              final exists = p.amenitiesCatalog.any(
                (a) =>
                    (a['name'] as String?)?.toLowerCase() == name.toLowerCase(),
              );
              if (exists) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(
                    content: Text('Amenity already exists'),
                    backgroundColor: AppTheme.warning,
                  ),
                );
                return;
              }
              p.addAmenityToCatalog({'name': name, 'icon': name.toLowerCase()});
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('$name added to amenities'),
                  backgroundColor: AppTheme.success,
                ),
              );
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }

  void _showRemoveAmenityDialog(AppProvider p, String name) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Amenity'),
        content: Text('Remove "$name" from the amenities catalog?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              p.removeAmenityFromCatalog(name);
              setState(
                () => _selectedAmenities.removeWhere((s) => s['name'] == name),
              );
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('$name removed from catalog'),
                  backgroundColor: AppTheme.success,
                ),
              );
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.danger,
              foregroundColor: Colors.white,
            ),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
  }
}
