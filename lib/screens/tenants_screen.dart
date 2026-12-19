import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/account_menu_button.dart';
import '../widgets/app_fab.dart';
import '../widgets/app_loading.dart';
import '../widgets/edit_tenant_dialog.dart';
import '../widgets/loading_button.dart';
import '../widgets/screen_skeletons.dart';
import 'move_in_screen.dart';
import 'tenant_details_screen.dart';

class TenantsScreen extends StatefulWidget {
  const TenantsScreen({super.key});

  @override
  State<TenantsScreen> createState() => _TenantsScreenState();
}

class _TenantsScreenState extends State<TenantsScreen> {
  String _sortBy = 'name';
  int? _filterBuilding;
  bool _showMovedOut = false;
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();

    final tenantBuildingMap = <int, String>{};
    final tenantBuildingIdMap = <int, int>{};
    final tenantFlatMap = <int, String>{};
    final tenantHasActive = <int, bool>{};
    final tenantHasMovedOut = <int, bool>{};
    final tenantPendingMap = <int, double>{};
    for (var lease in p.leases) {
      if (lease.moveOutDate != null) {
        tenantHasMovedOut[lease.tenantId] = true;
        continue;
      }
      tenantHasActive[lease.tenantId] = true;
      tenantPendingMap[lease.tenantId] =
          (tenantPendingMap[lease.tenantId] ?? 0) +
              p.computeLeaseDues(lease).pendingRent;
      String flatNo = lease.flatNumber ?? '';
      String bldName = lease.buildingName ?? '';
      int? bldId = lease.buildingId;
      if (flatNo.isEmpty || bldName.isEmpty || bldId == null) {
        final flat = p.getFlat(lease.flatId);
        if (flat != null) {
          if (flatNo.isEmpty) flatNo = flat.flatNumber;
          if (bldName.isEmpty || bldId == null) {
            final bld = p.getBuilding(flat.buildingId);
            bldName = bld?.buildingName ?? '';
            bldId = bld?.id ?? bldId;
          }
        }
      }
      tenantFlatMap[lease.tenantId] = flatNo;
      tenantBuildingMap[lease.tenantId] = bldName;
      if (bldId != null) tenantBuildingIdMap[lease.tenantId] = bldId;
    }

    bool isTenantMovedOut(int tenantId) =>
        tenantHasActive[tenantId] != true && tenantHasMovedOut[tenantId] == true;

    var filtered = p.tenants.where((t) {
      if (t.id == null) return false;
      if (!_showMovedOut && isTenantMovedOut(t.id!)) return false;
      if (_filterBuilding != null &&
          (tenantBuildingIdMap[t.id] ?? -1) != _filterBuilding) {
        return false;
      }
      if (_searchCtrl.text.isNotEmpty) {
        final q = _searchCtrl.text.toLowerCase();
        if (!t.name.toLowerCase().contains(q) &&
            !t.phone.contains(q) &&
            !t.phone2.contains(q) &&
            !t.ksebNo.toLowerCase().contains(q) &&
            !t.idProof.toLowerCase().contains(q)) {
          return false;
        }
      }
      return true;
    }).toList();

    filtered.sort((a, b) {
      switch (_sortBy) {
        case 'name':
          return a.name.compareTo(b.name);
        case 'building':
          return (tenantBuildingMap[a.id!] ?? '')
              .compareTo(tenantBuildingMap[b.id!] ?? '');
        case 'moved_out':
          return (isTenantMovedOut(a.id!) ? 1 : 0)
              .compareTo(isTenantMovedOut(b.id!) ? 1 : 0);
        default:
          return a.name.compareTo(b.name);
      }
    });

    return Scaffold(
      appBar: AppBar(
        title: const Text('Tenants'),
        actions: const [AccountMenuButton(), SizedBox(width: 6)],
      ),
      body: p.loading && p.tenants.isEmpty
          ? const TenantsSkeleton()
          : p.error != null && p.tenants.isEmpty
              ? ScreenErrorState(
                  message: p.error!,
                  onRetry: () => p.loadAll(),
                )
              : p.tenants.isEmpty &&
                  _searchCtrl.text.isEmpty &&
                  _filterBuilding == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: AppTheme.emptyStateCard(
                      icon: Icons.people_outline,
                      title: 'No tenants yet',
                      subtitle: 'Tap Move In below to assign a tenant to a vacant flat.',
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: () => p.loadAll(),
                  child: R.constrain(
                    context,
                    child: Column(
                      children: [
                        _buildFilters(p),
                        Expanded(
                          child: filtered.isEmpty
                              ? const Center(
                                  child: Text(
                                    'No matching tenants',
                                    style: TextStyle(color: AppTheme.textSecondary),
                                  ),
                                )
                              : LayoutBuilder(
                                  builder: (_, constraints) {
                                    final cols = R.cardGridCols(constraints.maxWidth);
                                    if (cols == 1) {
                                      return ListView.builder(
                                        keyboardDismissBehavior:
                                            ScrollViewKeyboardDismissBehavior.onDrag,
                                        padding: EdgeInsets.fromLTRB(
                                          16,
                                          8,
                                          16,
                                          104 + MediaQuery.paddingOf(context).bottom,
                                        ),
                                        itemCount: filtered.length,
                                        itemBuilder: (_, i) => _buildTenantCard(
                                          context,
                                          p,
                                          filtered[i],
                                          tenantFlatMap,
                                          tenantBuildingMap,
                                          isTenantMovedOut,
                                          tenantPendingMap,
                                        ),
                                      );
                                    }
                                    return GridView.builder(
                                      keyboardDismissBehavior:
                                          ScrollViewKeyboardDismissBehavior.onDrag,
                                      padding: EdgeInsets.fromLTRB(
                                        16,
                                        8,
                                        16,
                                        104 + MediaQuery.paddingOf(context).bottom,
                                      ),
                                      itemCount: filtered.length,
                                      gridDelegate:
                                          SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: cols,
                                        crossAxisSpacing: 12,
                                        mainAxisSpacing: 12,
                                        mainAxisExtent: 128,
                                      ),
                                      itemBuilder: (_, i) => _buildTenantCard(
                                        context,
                                        p,
                                        filtered[i],
                                        tenantFlatMap,
                                        tenantBuildingMap,
                                        isTenantMovedOut,
                                        tenantPendingMap,
                                      ),
                                    );
                                  },
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
      floatingActionButton: AppFab(
        heroTag: 'move_in_fab',
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const MoveInScreen()),
        ),
        icon: Icons.person_add_alt_1_rounded,
        label: 'Move In',
      ),
    );
  }

  Widget _buildTenantCard(
    BuildContext context,
    AppProvider p,
    Tenant t,
    Map<int, String> tenantFlatMap,
    Map<int, String> tenantBuildingMap,
    bool Function(int) isTenantMovedOut,
    Map<int, double> tenantPendingMap, {
    bool inGrid = false,
  }) {
    final flatDisplay = tenantFlatMap[t.id!] ?? '';
    final buildingDisplay = tenantBuildingMap[t.id!] ?? '';
    final movedOut = isTenantMovedOut(t.id!);
    final pendingAmt = tenantPendingMap[t.id!] ?? 0;
    final initial =
        t.name.trim().isNotEmpty ? t.name.trim()[0].toUpperCase() : '?';
    final flatLocation = [
      if (flatDisplay.isNotEmpty) 'Flat $flatDisplay',
      if (buildingDisplay.isNotEmpty) buildingDisplay,
    ].join(' · ');

    return Container(
      margin: inGrid ? EdgeInsets.zero : const EdgeInsets.only(bottom: 12),
      decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => TenantDetailsScreen(tenantId: t.id!),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 6, 14),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: movedOut ? AppTheme.surfaceSubtle : AppTheme.lavender,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: (movedOut ? AppTheme.textSecondary : AppTheme.primary)
                        .withValues(alpha: 0.2),
                  ),
                ),
                child: Center(
                  child: Text(
                                                    initial,
                                                    style: TextStyle(
                                                      color: movedOut
                                                          ? AppTheme.textSecondary
                                                          : AppTheme.primaryDark,
                                                      fontWeight: FontWeight.w800,
                                                      fontSize: 16,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 12),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Row(
                                                      children: [
                                                        Flexible(
                                                          child: Text(
                                                            t.name.isNotEmpty
                                                                ? t.name
                                                                : 'Unnamed Tenant',
                                                            maxLines: 1,
                                                            overflow: TextOverflow
                                                                .ellipsis,
                                                            style: const TextStyle(
                                                              fontWeight:
                                                                  FontWeight.w700,
                                                              fontSize: 15.5,
                                                              color: AppTheme
                                                                  .textPrimary,
                                                              letterSpacing: -0.2,
                                                            ),
                                                          ),
                                                        ),
                                                        if (movedOut) ...[
                                                          const SizedBox(width: 8),
                                                          AppTheme.statusChip(
                                                            'Moved Out',
                                                            AppTheme.textSecondary,
                                                          ),
                                                        ],
                                                      ],
                                                    ),
                                                    const SizedBox(height: 3),
                                                    Text(
                                                      [
                                                        if (flatLocation
                                                            .isNotEmpty)
                                                          flatLocation
                                                        else
                                                          'Flat -',
                                                        t.phone,
                                                      ].join(' · '),
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontSize: 13,
                                                        color: AppTheme
                                                            .textSecondary,
                                                      ),
                                                    ),
                                                    if (pendingAmt > 0 ||
                                                        t.documents.isNotEmpty ||
                                                        t.amenities.isNotEmpty) ...[
                                                      const SizedBox(height: 8),
                                                      Wrap(
                                                        spacing: 8,
                                                        runSpacing: 4,
                                                        crossAxisAlignment:
                                                            WrapCrossAlignment.center,
                                                        children: [
                                                          if (pendingAmt > 0)
                                                            AppTheme.statusChip(
                                                              'Due ₹${pendingAmt.toStringAsFixed(0)}',
                                                              AppTheme.danger,
                                                            ),
                                                          if (t.documents
                                                              .isNotEmpty)
                                                            Text(
                                                              '${t.documents.length} doc${t.documents.length == 1 ? '' : 's'}',
                                                              style: const TextStyle(
                                                                fontSize: 12,
                                                                fontWeight: FontWeight.w500,
                                                                color: AppTheme
                                                                    .textSecondary,
                                                              ),
                                                            ),
                                                          if (t.amenities
                                                              .isNotEmpty)
                                                            Text(
                                                              '${t.amenities.length} amenit${t.amenities.length == 1 ? 'y' : 'ies'}',
                                                              style: const TextStyle(
                                                                fontSize: 12,
                                                                fontWeight: FontWeight.w500,
                                                                color: AppTheme
                                                                    .textSecondary,
                                                              ),
                                                            ),
                                                        ],
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                              ),
                                              PopupMenuButton<String>(
                                                tooltip: 'Tenant actions',
                                                onSelected: (v) {
                                                  if (v == 'edit') {
                                                    showEditTenantDialog(
                                                        context, t);
                                                  } else if (v == 'view') {
                                                    Navigator.push(
                                                      context,
                                                      MaterialPageRoute(
                                                        builder: (_) =>
                                                            TenantDetailsScreen(
                                                          tenantId: t.id!,
                                                        ),
                                                      ),
                                                    );
                                                  } else if (v == 'delete') {
                                                    _deleteTenant(
                                                        context, t, p);
                                                  }
                                                },
                                                itemBuilder: (_) => const [
                                                  PopupMenuItem(
                                                    value: 'view',
                                                    child: ListTile(
                                                      leading: Icon(
                                                          Icons.visibility,
                                                          size: 20),
                                                      title: Text('View Details'),
                                                      dense: true,
                                                    ),
                                                  ),
                                                  PopupMenuItem(
                                                    value: 'edit',
                                                    child: ListTile(
                                                      leading: Icon(Icons.edit,
                                                          size: 20),
                                                      title: Text('Edit'),
                                                      dense: true,
                                                    ),
                                                  ),
                                                  PopupMenuItem(
                                                    value: 'delete',
                                                    child: ListTile(
                                                      leading: Icon(
                                                        Icons.delete,
                                                        size: 20,
                                                        color: AppTheme.danger,
                                                      ),
                                                      title: Text(
                                                        'Delete',
                                                        style: TextStyle(
                                                          color: AppTheme.danger,
                                                        ),
                                                      ),
                                                      dense: true,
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

  void _deleteTenant(BuildContext ctx, Tenant t, AppProvider p) {
    final check = p.checkTenantDeletion(t.id!);
    if (!check.allowed) {
      showDialog(
        context: ctx,
        builder: (dCtx) => AlertDialog(
          title: const Text('Cannot Delete Tenant'),
          content: Text(check.reason ?? 'This tenant cannot be deleted right now.'),
          actions: [
            if (check.hasActiveLease)
              TextButton(
                onPressed: () {
                  Navigator.pop(dCtx);
                  Navigator.push(
                    ctx,
                    MaterialPageRoute(
                      builder: (_) => TenantDetailsScreen(tenantId: t.id!),
                    ),
                  );
                },
                child: const Text('View / Move Out'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(dCtx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    final displayName = t.name.isNotEmpty ? t.name : 'this tenant';
    bool deleting = false;
    showDialog(
      context: ctx,
      barrierDismissible: false,
      builder: (dCtx) => StatefulBuilder(
        builder: (dCtx, setDlg) => AlertDialog(
          title: const Text('Delete Tenant'),
          content: Text('Permanently delete $displayName? This cannot be undone.'),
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
                  await p.deleteTenant(t.id!);
                  if (!dCtx.mounted) return;
                  Navigator.pop(dCtx);
                  if (!ctx.mounted) return;
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                      content: Text('Tenant deleted'),
                      backgroundColor: AppTheme.success,
                    ),
                  );
                } catch (e) {
                  if (dCtx.mounted) setDlg(() => deleting = false);
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(
                        content: Text(e.toString()),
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

  Widget _buildFilters(AppProvider p) {
    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.cardBg,
        border: Border(bottom: BorderSide(color: AppTheme.border)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        children: [
          TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: 'Search name, phone or ID proof',
              isDense: true,
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _searchCtrl.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, size: 18),
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() {});
                      },
                    )
                  : null,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final propertyDropdown = p.buildings.isEmpty
                  ? null
                  : DropdownButtonFormField<int?>(
                      initialValue: _filterBuilding,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Property',
                        isDense: true,
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: null,
                          child: Text('All Properties',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13)),
                        ),
                        ...p.buildings.map(
                          (b) => DropdownMenuItem(
                            value: b.id,
                            child: Text(b.buildingName,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13)),
                          ),
                        ),
                      ],
                      onChanged: (v) => setState(() => _filterBuilding = v),
                    );
              final sortDropdown = DropdownButtonFormField<String>(
                initialValue: _sortBy,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Sort',
                  isDense: true,
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                ),
                items: const [
                  DropdownMenuItem(
                    value: 'name',
                    child: Text('Name',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13)),
                  ),
                  DropdownMenuItem(
                    value: 'building',
                    child: Text('Property',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13)),
                  ),
                  DropdownMenuItem(
                    value: 'moved_out',
                    child: Text('Status',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13)),
                  ),
                ],
                onChanged: (v) => setState(() => _sortBy = v ?? 'name'),
              );
              final movedChip = FilterChip(
                label: const Text('Moved Out', style: TextStyle(fontSize: 12)),
                selected: _showMovedOut,
                onSelected: (v) => setState(() => _showMovedOut = v),
              );

              if (constraints.maxWidth < 420 && propertyDropdown != null) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: propertyDropdown),
                        const SizedBox(width: 8),
                        Expanded(child: sortDropdown),
                      ],
                    ),
                    const SizedBox(height: 8),
                    movedChip,
                  ],
                );
              }
              return Row(
                children: [
                  if (propertyDropdown != null) ...[
                    Expanded(child: propertyDropdown),
                    const SizedBox(width: 8),
                  ],
                  Expanded(child: sortDropdown),
                  const SizedBox(width: 8),
                  movedChip,
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
