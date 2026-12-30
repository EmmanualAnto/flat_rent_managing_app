import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../responsive.dart';
import '../services/unsaved_work_guard.dart';
import '../services/whatsapp_helper.dart';
import '../theme.dart';
import '../utils/error_mapper.dart';
import '../widgets/app_header_bar.dart';
import '../widgets/loading_button.dart';

class AddEditBuildingScreen extends StatefulWidget {
  final Building? building;
  const AddEditBuildingScreen({super.key, this.building});

  @override
  State<AddEditBuildingScreen> createState() => _AddEditBuildingScreenState();
}

class _AddEditBuildingScreenState extends State<AddEditBuildingScreen> {
  final _form = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _addrCtrl = TextEditingController();
  final _areaCtrl = TextEditingController();
  final _caretakerNameCtrl = TextEditingController();
  final _caretakerPhoneCtrl = TextEditingController();
  final _securityPhoneCtrl = TextEditingController();
  final _dirtyTracker = DirtyFormTracker();
  String _initName = '';
  String _initAddr = '';
  String _initArea = '';
  String _initCaretakerName = '';
  String _initCaretakerPhone = '';
  String _initSecurityPhone = '';
  bool get editing => widget.building != null;

  void _syncDirty() {
    _dirtyTracker.setDirty(
      _nameCtrl.text != _initName ||
          _addrCtrl.text != _initAddr ||
          _areaCtrl.text != _initArea ||
          _caretakerNameCtrl.text != _initCaretakerName ||
          _caretakerPhoneCtrl.text != _initCaretakerPhone ||
          _securityPhoneCtrl.text != _initSecurityPhone,
    );
  }

  @override
  void initState() {
    super.initState();
    if (editing) {
      _nameCtrl.text = widget.building!.buildingName;
      _addrCtrl.text = widget.building!.address;
      _areaCtrl.text = widget.building!.area;
      _caretakerNameCtrl.text = widget.building!.caretakerName;
      _caretakerPhoneCtrl.text =
          WhatsAppHelper.formatPhoneForInput(widget.building!.caretakerPhone);
      _securityPhoneCtrl.text =
          WhatsAppHelper.formatPhoneForInput(widget.building!.securityPhone);
    }
    _initName = _nameCtrl.text;
    _initAddr = _addrCtrl.text;
    _initArea = _areaCtrl.text;
    _initCaretakerName = _caretakerNameCtrl.text;
    _initCaretakerPhone = _caretakerPhoneCtrl.text;
    _initSecurityPhone = _securityPhoneCtrl.text;
    for (final c in [
      _nameCtrl,
      _addrCtrl,
      _areaCtrl,
      _caretakerNameCtrl,
      _caretakerPhoneCtrl,
      _securityPhoneCtrl,
    ]) {
      c.addListener(_syncDirty);
    }
  }

  @override
  void dispose() {
    _dirtyTracker.dispose();
    _nameCtrl.dispose();
    _addrCtrl.dispose();
    _areaCtrl.dispose();
    _caretakerNameCtrl.dispose();
    _caretakerPhoneCtrl.dispose();
    _securityPhoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final p = context.read<AppProvider>();
    final caretakerRaw = _caretakerPhoneCtrl.text.trim();
    final caretakerPhone = caretakerRaw.isEmpty
        ? ''
        : (WhatsAppHelper.normalizePhone(caretakerRaw, requireCountryCode: true)
                .displayNumber ??
            caretakerRaw);
    final securityRaw = _securityPhoneCtrl.text.trim();
    final securityPhone = securityRaw.isEmpty
        ? ''
        : (WhatsAppHelper.normalizePhone(securityRaw, requireCountryCode: true)
                .displayNumber ??
            securityRaw);
    final b = Building(
      id: widget.building?.id,
      buildingName: _nameCtrl.text.trim(),
      address: _addrCtrl.text.trim(),
      area: _areaCtrl.text.trim(),
      caretakerName: _caretakerNameCtrl.text.trim(),
      caretakerPhone: caretakerPhone,
      securityPhone: securityPhone,
      createdAt: widget.building?.createdAt,
    );
    final messenger = ScaffoldMessenger.of(context);
    final releasePending = UnsavedWorkGuard.markPending();
    try {
      if (editing) {
        await p.updateBuilding(b);
      } else {
        await p.addBuilding(b);
      }
      _dirtyTracker.setDirty(false);
      releasePending();
      if (!mounted) return;
      Navigator.pop(context, true);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            p.isOnline
                ? (editing ? 'Building updated' : 'Building added')
                : 'Saved offline — queued for sync',
          ),
          backgroundColor: p.isOnline ? AppTheme.success : AppTheme.warning,
        ),
      );
    } catch (e) {
      releasePending();
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            ErrorMapper.friendly(e, action: editing ? 'update building' : 'add building'),
          ),
          backgroundColor: AppTheme.danger,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppHeaderBar(title: editing ? 'Edit Building' : 'Add Building'),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          child: R.constrain(
            context,
            maxWidth: R.formMaxWidth(context),
            child: Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppTheme.sectionHeader(
                          'Property Details',
                          icon: Icons.business_outlined,
                        ),
                        _field(
                          controller: _nameCtrl,
                          label: 'Building Name',
                          icon: Icons.business,
                          required: true,
                        ),
                        const SizedBox(height: 12),
                        _field(
                          controller: _addrCtrl,
                          label: 'Address (optional)',
                          icon: Icons.location_on_outlined,
                        ),
                        const SizedBox(height: 12),
                        _field(
                          controller: _areaCtrl,
                          label: 'Area / Locality (optional)',
                          icon: Icons.map_outlined,
                        ),
                      ],
                    ),
                  ),
                  Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppTheme.sectionHeader(
                          'Building Contacts (optional)',
                          icon: Icons.contact_phone_outlined,
                        ),
                        _field(
                          controller: _caretakerNameCtrl,
                          label: 'Caretaker Name',
                          icon: Icons.person_outline,
                        ),
                        const SizedBox(height: 12),
                        _field(
                          controller: _caretakerPhoneCtrl,
                          label: 'Caretaker Phone',
                          icon: Icons.phone_outlined,
                          phone: true,
                        ),
                        const SizedBox(height: 12),
                        _field(
                          controller: _securityPhoneCtrl,
                          label: 'Security Phone',
                          icon: Icons.security_outlined,
                          phone: true,
                          isLast: true,
                        ),
                      ],
                    ),
                  ),
                  LoadingButton(
                    label: editing ? 'Save Changes' : 'Add Building',
                    loadingLabel: editing ? 'Updating building...' : 'Adding building...',
                    icon: Icons.check,
                    onPressed: _save,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    bool required = false,
    bool phone = false,
    bool isLast = false,
  }) {
    return TextFormField(
      controller: controller,
      textInputAction: isLast ? TextInputAction.done : TextInputAction.next,
      decoration: InputDecoration(
        labelText: '$label${required ? ' *' : ''}',
        hintText: phone ? '+91 98765 43210' : null,
        helperText: phone ? 'Enter phone number with country code' : null,
        prefixIcon: Icon(icon),
      ),
      keyboardType: phone ? TextInputType.phone : TextInputType.text,
      validator: required
          ? (v) => v == null || v.trim().isEmpty ? 'Enter building name' : null
          : phone
              ? (v) {
                  if (v == null || v.trim().isEmpty) return null;
                  final norm = WhatsAppHelper.normalizePhone(
                    v,
                    requireCountryCode: true,
                  );
                  return norm.isValid ? null : norm.errorMessage;
                }
              : null,
    );
  }
}
