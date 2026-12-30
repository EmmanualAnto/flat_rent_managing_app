import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../responsive.dart';
import '../services/whatsapp_helper.dart';
import '../theme.dart';
import '../utils/error_mapper.dart';
import '../widgets/app_fab.dart';
import '../widgets/app_header_bar.dart';
import '../widgets/app_loading.dart';
import '../widgets/loading_button.dart';
import '../widgets/rent_collection_progress.dart';
import 'add_edit_building_screen.dart';
import 'add_edit_flat_screen.dart';
import 'move_in_screen.dart';
import 'tenant_details_screen.dart';

class BuildingDetailsScreen extends StatelessWidget {
  final Building building;
  const BuildingDetailsScreen({super.key, required this.building});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final current = p.getBuilding(building.id!) ?? building;
    final flats = p.getFlatsByBuilding(current.id!);
    final occupiedCount = flats.where((f) => f.status == 'occupied').length;
    final totalMonthlyRent = flats.fold<double>(0, (s, f) => s + p.occupiedRent(f));
    final location = [current.address, current.area].where((e) => e.isNotEmpty).join(' · ');
    final progress = p.buildingCollectionProgress(current.id!);

    return Scaffold(
      appBar: AppHeaderBar(
        title: current.buildingName,
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Building options',
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: (v) {
              if (v == 'edit') {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => AddEditBuildingScreen(building: current),
                  ),
                );
              }
              if (v == 'delete') _deleteBuilding(context, current, p);
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'edit',
                child: ListTile(leading: Icon(Icons.edit, size: 20), title: Text('Edit Building')),
              ),
              PopupMenuItem(
                value: 'delete',
                child: ListTile(
                  leading: Icon(Icons.delete, size: 20, color: AppTheme.danger),
                  title: Text('Delete Building', style: TextStyle(color: AppTheme.danger)),
                ),
              ),
            ],
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => p.loadAll(),
        child: R.constrain(
          context,
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              12,
              16,
              104 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                decoration: AppTheme.heroDecoration(radius: AppTheme.radiusLg),
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(Icons.business, color: Colors.white, size: 22),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                current.buildingName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                  letterSpacing: -0.25,
                                ),
                              ),
                              if (location.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  location,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: AppTheme.lavender.withValues(alpha: 0.88),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    RentCollectionProgressBar(
                      progress: progress,
                      scopeLabel: 'Building Rent Collection · Completed Months',
                      onDark: true,
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _heroChip('$occupiedCount/${flats.length} Occupied'),
                        _heroChip('${flats.length - occupiedCount} Vacant'),
                        if (flats.isNotEmpty)
                          _heroChip('₹${totalMonthlyRent.toStringAsFixed(0)}/mo total'),
                      ],
                    ),
                  ],
                ),
              ),
              if (current.caretakerName.isNotEmpty ||
                  current.caretakerPhone.isNotEmpty ||
                  current.securityPhone.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppTheme.sectionHeader(
                        'Building Contacts',
                        icon: Icons.contact_phone_outlined,
                      ),
                      if (current.caretakerName.isNotEmpty ||
                          current.caretakerPhone.isNotEmpty)
                        _contactRow(
                          Icons.person_outline,
                          'Caretaker',
                          current.caretakerName.isNotEmpty
                              ? current.caretakerName
                              : 'Not named',
                          current.caretakerPhone,
                        ),
                      if (current.securityPhone.isNotEmpty)
                        _contactRow(
                          Icons.security_outlined,
                          'Security',
                          current.securityPhone,
                          current.securityPhone,
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 4),
              AppTheme.sectionHeader(
                'Flats (${flats.length})',
                icon: Icons.door_front_door_outlined,
                trailing: TextButton.icon(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => AddEditFlatScreen(buildingId: building.id),
                    ),
                  ),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add Flat'),
                ),
              ),
              if (p.loading && flats.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: InlineLoadingPill(message: 'Loading flats...'),
                  ),
                )
              else if (flats.isEmpty)
                AppTheme.emptyStateCard(
                  icon: Icons.home_outlined,
                  title: 'No flats in this building yet',
                  subtitle: 'Tap Add Flat to create units and set monthly rent.',
                )
              else
                LayoutBuilder(
                  builder: (_, constraints) {
                    final cols = constraints.maxWidth >= 700 ? 2 : 1;
                    if (cols == 1) {
                      return Column(
                        children: flats.map((f) => _flatCard(context, f, p, current)).toList(),
                      );
                    }
                    const spacing = 12.0;
                    final cardW = (constraints.maxWidth - spacing) / 2;
                    return Wrap(
                      spacing: spacing,
                      runSpacing: 0,
                      children: flats
                          .map((f) => SizedBox(
                                width: cardW,
                                child: _flatCard(context, f, p, current),
                              ))
                          .toList(),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
      floatingActionButton: AppFab(
        heroTag: 'add_flat_fab',
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => AddEditFlatScreen(buildingId: building.id)),
        ),
        icon: Icons.add_rounded,
        label: 'Add Flat',
      ),
    );
  }

  Widget _heroChip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
    );
  }

  Widget _contactRow(IconData icon, String label, String name, String phone) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          AppTheme.iconBadge(icon, size: 36, iconSize: 18, radius: 10),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary)),
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          if (phone.isNotEmpty)
            IconButton(
              tooltip: 'Call $phone',
              onPressed: () => WhatsAppHelper.callPhone(phone: phone),
              style: IconButton.styleFrom(backgroundColor: AppTheme.lavender),
              icon: const Icon(Icons.phone_outlined, color: AppTheme.primary, size: 20),
            ),
        ],
      ),
    );
  }

  Widget _flatCard(BuildContext context, Flat f, AppProvider p, Building current) {
    final isOcc = f.status == 'occupied';
    final activeLease = (isOcc && f.id != null) ? p.getActiveLeaseByFlat(f.id!) : null;
    final tenant = activeLease != null ? p.getTenant(activeLease.tenantId) : null;
    final tenantName = tenant?.name ?? activeLease?.tenantName ?? (f.tenant?['name'] as String?);
    final pendingRent = activeLease != null ? p.computeLeaseDues(activeLease).pendingRent : 0.0;
    final badgeColor = isOcc ? AppTheme.occupied : AppTheme.vacant;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        onTap: () {
          if (isOcc && activeLease != null) {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => TenantDetailsScreen(tenantId: activeLease.tenantId),
              ),
            );
          } else if (!isOcc) {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => MoveInScreen(buildingId: current.id, flatId: f.id),
              ),
            );
          }
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: isOcc
                      ? (pendingRent > 0 ? const Color(0xFFFFF1F2) : AppTheme.lavender)
                      : const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: (pendingRent > 0 ? AppTheme.danger : badgeColor).withValues(alpha: 0.35),
                  ),
                ),
                child: Center(
                  child: Text(
                    f.flatNumber,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: isOcc
                          ? (pendingRent > 0 ? AppTheme.danger : AppTheme.primaryDark)
                          : AppTheme.vacant,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      f.floor.isNotEmpty
                          ? 'Flat ${f.flatNumber} · Floor ${f.floor}'
                          : 'Flat ${f.flatNumber}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    if(activeLease!=null) Text(
                      '₹${p.rentFor(activeLease).toStringAsFixed(0)}/mo',
                      style: AppTheme.moneyStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.primary,
                      ),
                    ),
                    if (tenantName != null && tenantName.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        'Tenant: $tenantName',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppTheme.textPrimary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        AppTheme.statusChip(
                          isOcc ? 'Occupied' : 'Vacant',
                          badgeColor,
                        ),
                        if (pendingRent > 0)
                          AppTheme.statusChip(
                            'Due ₹${pendingRent.toStringAsFixed(0)}',
                            AppTheme.danger,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Flat options',
                onSelected: (v) {
                  if (v == 'edit') {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => AddEditFlatScreen(flat: f)),
                    );
                  }
                  if (v == 'delete') _deleteFlat(context, f, p);
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'edit',
                    child: ListTile(leading: Icon(Icons.edit, size: 20), title: Text('Edit Flat')),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: ListTile(
                      leading: Icon(Icons.delete, size: 20, color: AppTheme.danger),
                      title: Text('Delete Flat', style: TextStyle(color: AppTheme.danger)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _deleteBuilding(BuildContext ctx, Building b, AppProvider p) {
    final check = p.checkBuildingDeletion(b.id!);
    if (!check.allowed) {
      showDialog(
        context: ctx,
        builder: (dCtx) => AlertDialog(
          title: const Text('Cannot Delete Building'),
          content: Text(check.reason ?? 'This building cannot be deleted right now.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    bool deleting = false;
    showDialog(
      context: ctx,
      barrierDismissible: false,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDlg) => AlertDialog(
          title: const Text('Delete Building'),
          content: Text('Delete "${b.buildingName}"? This permanently removes the building record.'),
          actions: [
            TextButton(
              onPressed: deleting ? null : () => Navigator.pop(dCtx),
              child: const Text('Cancel'),
            ),
            LoadingButton(
              label: 'Delete',
              loadingLabel: 'Deleting...',
              icon: Icons.delete,
              backgroundColor: AppTheme.danger,
              expanded: false,
              busy: deleting,
              onPressed: () async {
                setDlg(() => deleting = true);
                try {
                  await p.deleteBuilding(b.id!);
                  if (!dCtx.mounted) return;
                  Navigator.pop(dCtx);
                  if (!ctx.mounted) return;
                  Navigator.pop(ctx, true);
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                      content: Text('Building deleted'),
                      backgroundColor: AppTheme.success,
                    ),
                  );
                } catch (e) {
                  if (dCtx.mounted) setDlg(() => deleting = false);
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(
                        content: Text(ErrorMapper.friendly(e, action: 'delete')),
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

  void _deleteFlat(BuildContext ctx, Flat flat, AppProvider p) {
    final check = p.checkFlatDeletion(flat.id!);
    if (!check.allowed) {
      showDialog(
        context: ctx,
        builder: (dCtx) => AlertDialog(
          title: const Text('Cannot Delete Flat'),
          content: Text(check.reason ?? 'This flat cannot be deleted right now.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dCtx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    bool deleting = false;
    showDialog(
      context: ctx,
      barrierDismissible: false,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDlg) => AlertDialog(
          title: const Text('Delete Flat'),
          content: Text('Delete Flat ${flat.flatNumber}? This cannot be undone.'),
          actions: [
            TextButton(
              onPressed: deleting ? null : () => Navigator.pop(dCtx),
              child: const Text('Cancel'),
            ),
            LoadingButton(
              label: 'Delete',
              loadingLabel: 'Deleting...',
              icon: Icons.delete,
              backgroundColor: AppTheme.danger,
              expanded: false,
              busy: deleting,
              onPressed: () async {
                setDlg(() => deleting = true);
                try {
                  await p.deleteFlat(flat.id!);
                  if (!dCtx.mounted) return;
                  Navigator.pop(dCtx);
                  if (!ctx.mounted) return;
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                      content: Text('Flat deleted'),
                      backgroundColor: AppTheme.success,
                    ),
                  );
                } catch (e) {
                  if (dCtx.mounted) setDlg(() => deleting = false);
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(
                        content: Text(ErrorMapper.friendly(e, action: 'delete')),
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
}
