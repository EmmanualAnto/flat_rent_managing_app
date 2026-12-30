import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../responsive.dart';
import '../services/unsaved_work_guard.dart';
import '../theme.dart';
import '../utils/date_formatters.dart';
import '../widgets/app_header_bar.dart';
import '../widgets/app_loading.dart';
import '../widgets/loading_button.dart';

class MoveOutScreen extends StatefulWidget {
  const MoveOutScreen({super.key});

  @override
  State<MoveOutScreen> createState() => _MoveOutScreenState();
}

class _MoveOutScreenState extends State<MoveOutScreen> {
  int? _buildingId;
  int? _flatId;
  Lease? _activeLease;

  void _onFlatSelected() {
    if (_flatId == null) {
      setState(() => _activeLease = null);
      return;
    }
    setState(() => _activeLease = context.read<AppProvider>().getActiveLeaseByFlat(_flatId!));
  }

  void _confirmMoveOut() {
    if (_activeLease == null) return;
    bool movingOut = false;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDlg) => AlertDialog(
          title: const Text('Confirm Move Out'),
          content: Text(
            'Move out ${_activeLease!.tenantName} from Flat ${_activeLease!.flatNumber}?\n\n'
            'Security Deposit: ₹${_activeLease!.securityDeposit.toStringAsFixed(0)}\n'
            'Monthly Rent: ₹${context.read<AppProvider>().rentFor(_activeLease!).toStringAsFixed(0)}',
          ),
          actions: [
            TextButton(
              onPressed: movingOut ? null : () => Navigator.pop(dCtx),
              child: const Text('Cancel'),
            ),
            LoadingButton(
              label: 'Complete Move Out',
              loadingLabel: 'Moving tenant out...',
              icon: Icons.exit_to_app,
              backgroundColor: AppTheme.danger,
              expanded: false,
              busy: movingOut,
              onPressed: () async {
                setDlg(() => movingOut = true);
                final releasePending = UnsavedWorkGuard.markPending();
                try {
                  final p = context.read<AppProvider>();
                  await p.moveOut(
                    _activeLease!.id!,
                    isoDay(indiaNow()),
                  );
                  releasePending();
                  if (!dCtx.mounted) return;
                  Navigator.pop(dCtx);
                  if (!mounted) return;
                  Navigator.pop(context, true);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        p.isOnline
                            ? 'Move out completed'
                            : 'Moved out offline — queued for sync',
                      ),
                      backgroundColor: p.isOnline ? AppTheme.success : AppTheme.warning,
                    ),
                  );
                } catch (_) {
                  releasePending();
                  if (dCtx.mounted) setDlg(() => movingOut = false);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Could not complete move out — please try again'),
                        backgroundColor: AppTheme.danger,
                      ),
                    );
                  }
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final occupiedFlats = p.flats.where((f) => f.status == 'occupied').toList();
    if (_buildingId != null) occupiedFlats.retainWhere((f) => f.buildingId == _buildingId);

    return Scaffold(
      appBar: const AppHeaderBar(title: 'Move Out'),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          child: R.constrain(
            context,
            maxWidth: R.formMaxWidth(context),
            child: Column(
              children: [
                if (p.loading && p.flats.isEmpty) ...[
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: InlineLoadingPill(message: 'Loading occupied flats...'),
                  ),
                  const SizedBox(height: 12),
                ],
                Container(
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppTheme.sectionHeader(
                        'Select Occupied Flat',
                        icon: Icons.home_work_outlined,
                      ),
                      DropdownButtonFormField<int>(
                        initialValue: _buildingId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Building',
                          prefixIcon: Icon(Icons.business),
                        ),
                        items: p.buildings
                            .map((b) => DropdownMenuItem(
                                  value: b.id,
                                  child: Text(b.buildingName, overflow: TextOverflow.ellipsis),
                                ))
                            .toList(),
                        onChanged: (v) => setState(() {
                          _buildingId = v;
                          _flatId = null;
                          _activeLease = null;
                        }),
                      ),
                      const SizedBox(height: 14),
                      DropdownButtonFormField<int>(
                        initialValue: _flatId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Occupied Flat *',
                          prefixIcon: Icon(Icons.home),
                        ),
                        items: occupiedFlats
                            .map((f) => DropdownMenuItem(
                                  value: f.id,
                                  child: Text(
                                    '${f.flatNumber} — ${f.buildingName ?? p.getBuilding(f.buildingId)?.buildingName ?? ''}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ))
                            .toList(),
                        onChanged: (v) {
                          setState(() => _flatId = v);
                          _onFlatSelected();
                        },
                      ),
                    ],
                  ),
                ),
                if (_activeLease != null) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppTheme.sectionHeader(
                          'Lease Summary',
                          icon: Icons.assignment_outlined,
                        ),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: AppTheme.insetDecoration(radius: AppTheme.radiusMd),
                          child: Column(
                            children: [
                              _row(
                                'Tenant',
                                _activeLease!.tenantName ??
                                    p.getTenant(_activeLease!.tenantId)?.name ??
                                    '-',
                              ),
                              const Divider(),
                              _row(
                                'Flat',
                                _activeLease!.flatNumber ??
                                    p.getFlat(_activeLease!.flatId)?.flatNumber ??
                                    '-',
                              ),
                              const Divider(),
                              _row(
                                'Building',
                                _activeLease!.buildingName ??
                                    p.getBuilding(p.getFlat(_activeLease!.flatId)?.buildingId ?? 0)?.buildingName ??
                                    '-',
                              ),
                              const Divider(),
                              _row(
                                'Monthly Rent',
                                '₹${p.rentFor(_activeLease!).toStringAsFixed(0)}',
                                isMoney: true,
                              ),
                              const Divider(),
                              _row(
                                'Security Deposit',
                                '₹${_activeLease!.securityDeposit.toStringAsFixed(0)}',
                                isMoney: true,
                              ),
                              if (_activeLease!.advanceMonths > 0) ...[
                                const Divider(),
                                _row('Advance Months', '${_activeLease!.advanceMonths} mo'),
                              ],
                              const Divider(),
                              _row(
                                'Lease Period',
                                '${DateFormatters.formatDate(_activeLease!.leaseStart)} → ${DateFormatters.formatDate(_activeLease!.leaseEnd)}',
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _confirmMoveOut,
                      icon: const Icon(Icons.exit_to_app),
                      label: const Text('Complete Move Out'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.danger,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(String label, String value, {bool isMoney = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 5,
            child: Text(label, style: const TextStyle(fontSize: 13.5, color: AppTheme.textSecondary)),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 6,
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: isMoney
                  ? AppTheme.moneyStyle(fontSize: 14, color: AppTheme.textPrimary)
                  : const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                      color: AppTheme.textPrimary,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
