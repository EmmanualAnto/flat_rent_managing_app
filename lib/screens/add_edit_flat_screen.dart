import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/loading_button.dart';

class AddEditFlatScreen extends StatefulWidget {
  final Flat? flat;
  final int? buildingId;
  const AddEditFlatScreen({super.key, this.flat, this.buildingId});

  @override
  State<AddEditFlatScreen> createState() => _AddEditFlatScreenState();
}

class _AddEditFlatScreenState extends State<AddEditFlatScreen> {
  final _form = GlobalKey<FormState>();
  final _flatNoCtrl = TextEditingController();
  final _floorCtrl = TextEditingController();
  final _rentCtrl = TextEditingController();
  int? _buildingId;
  bool get editing => widget.flat != null;

  @override
  void initState() {
    super.initState();
    _buildingId = widget.flat?.buildingId ?? widget.buildingId;
    if (editing) {
      final flat = widget.flat!;
      _flatNoCtrl.text = flat.flatNumber;
      _floorCtrl.text = flat.floor;
      _rentCtrl.text = flat.monthlyRent == flat.monthlyRent.roundToDouble()
          ? flat.monthlyRent.toStringAsFixed(0)
          : flat.monthlyRent.toString();
    }
  }

  @override
  void dispose() {
    _flatNoCtrl.dispose();
    _floorCtrl.dispose();
    _rentCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (_buildingId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a building')),
      );
      return;
    }
    final p = context.read<AppProvider>();
    final selectedBuilding = p.getBuilding(_buildingId!);
    final f = Flat(
      id: widget.flat?.id,
      buildingId: _buildingId!,
      flatNumber: _flatNoCtrl.text.trim(),
      floor: _floorCtrl.text.trim(),
      monthlyRent: double.tryParse(_rentCtrl.text.trim()) ?? 0,
      status: widget.flat?.status ?? 'vacant',
      buildingName: selectedBuilding?.buildingName ?? widget.flat?.buildingName,
      tenant: widget.flat?.tenant,
    );
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (editing) {
        await p.updateFlat(f);
      } else {
        await p.addFlat(f);
      }
      if (!mounted) return;
      Navigator.pop(context, true);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            p.isOnline
                ? (editing ? 'Flat updated' : 'Flat added')
                : 'Saved offline — queued for sync',
          ),
          backgroundColor: p.isOnline ? AppTheme.success : AppTheme.warning,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(e.toString()),
          backgroundColor: AppTheme.danger,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final hasLeaseHistory =
        editing && widget.flat?.id != null && p.getLeasesByFlat(widget.flat!.id!).isNotEmpty;
    final currentBuildingName = _buildingId != null
        ? (p.getBuilding(_buildingId!)?.buildingName ?? widget.flat?.buildingName ?? 'Unknown')
        : (widget.flat?.buildingName ?? 'Unknown');
    return Scaffold(
      appBar: AppBar(title: Text(editing ? 'Edit Flat' : 'Add Flat')),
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
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppTheme.sectionHeader(
                          'Flat Information',
                          icon: Icons.home_outlined,
                        ),
                        if (!editing || !hasLeaseHistory) ...[
                          DropdownButtonFormField<int>(
                            initialValue: p.buildings.any((b) => b.id == _buildingId)
                                ? _buildingId
                                : null,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Building *',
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
                            onChanged: (v) => setState(() => _buildingId = v),
                            validator: (v) => v == null ? 'Select a building' : null,
                          ),
                          const SizedBox(height: 12),
                        ] else ...[
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: AppTheme.lavender,
                              borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.business_outlined, size: 18, color: AppTheme.primary),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'Building: $currentBuildingName (locked due to lease history)',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: AppTheme.textPrimary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],
                        TextFormField(
                          controller: _flatNoCtrl,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'Flat Number *',
                            prefixIcon: Icon(Icons.tag),
                          ),
                          validator: (v) =>
                              v == null || v.trim().isEmpty ? 'Enter flat number' : null,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _floorCtrl,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'Floor (optional, e.g. G, 1, 2)',
                            prefixIcon: Icon(Icons.layers_outlined),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _rentCtrl,
                          textInputAction: TextInputAction.done,
                          decoration: const InputDecoration(
                            labelText: 'Monthly Rent (₹) *',
                            prefixIcon: Icon(Icons.currency_rupee),
                          ),
                          keyboardType: TextInputType.number,
                          validator: (v) {
                            if (v == null || v.trim().isEmpty) {
                              return 'Enter monthly rent';
                            }
                            final parsed = double.tryParse(v.trim());
                            if (parsed == null || parsed < 0) {
                              return 'Enter a valid rent amount';
                            }
                            return null;
                          },
                        ),
                      ],
                    ),
                  ),
                  LoadingButton(
                    label: editing ? 'Save Changes' : 'Add Flat',
                    loadingLabel: editing ? 'Updating flat...' : 'Adding flat...',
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
}
