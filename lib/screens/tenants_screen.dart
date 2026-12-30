import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../responsive.dart';
import '../theme.dart';
import '../utils/error_mapper.dart';
import '../widgets/app_fab.dart';
import '../widgets/app_header_bar.dart';
import '../widgets/app_loading.dart';
import '../widgets/app_search_field.dart';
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

  // Cached lease-derived tenant summary maps, invalidated whenever AppProvider
  // reindexes its collections or refreshes the billing period.
  int _cachedDataVersion = -1;
  AppProvider? _cachedProvider;
  Map<int, String> _tenantBuildingMap = const {};
  Map<int, int> _tenantBuildingIdMap = const {};
  Map<int, String> _tenantFlatMap = const {};
  Map<int, bool> _tenantHasActive = const {};
  Map<int, bool> _tenantHasMovedOut = const {};
  Map<int, double> _tenantPendingMap = const {};
  int _activeCount = 0;
  int _movedOutCount = 0;

  bool _isTenantMovedOut(int tenantId) =>
      _tenantHasActive[tenantId] != true &&
      _tenantHasMovedOut[tenantId] == true;

  void _ensureTenantSummaryCache(AppProvider p) {
    if (identical(_cachedProvider, p) && _cachedDataVersion == p.dataVersion) {
      return;
    }
    _cachedProvider = p;
    _cachedDataVersion = p.dataVersion;

    final buildingMap = <int, String>{};
    final buildingIdMap = <int, int>{};
    final flatMap = <int, String>{};
    final hasActive = <int, bool>{};
    final hasMovedOut = <int, bool>{};
    final pendingMap = <int, double>{};

    for (final lease in p.leases) {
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
      if (lease.moveOutDate != null) {
        hasMovedOut[lease.tenantId] = true;
        if (hasActive[lease.tenantId] != true) {
          if (flatNo.isNotEmpty) flatMap.putIfAbsent(lease.tenantId, () => flatNo);
          if (bldName.isNotEmpty) {
            buildingMap.putIfAbsent(lease.tenantId, () => bldName);
          }
          if (bldId != null) {
            buildingIdMap.putIfAbsent(lease.tenantId, () => bldId!);
          }
        }
        continue;
      }
      hasActive[lease.tenantId] = true;
      pendingMap[lease.tenantId] =
          (pendingMap[lease.tenantId] ?? 0) +
              p.computeLeaseDues(lease).pendingRent;
      flatMap[lease.tenantId] = flatNo;
      buildingMap[lease.tenantId] = bldName;
      if (bldId != null) buildingIdMap[lease.tenantId] = bldId;
    }

    _tenantBuildingMap = buildingMap;
    _tenantBuildingIdMap = buildingIdMap;
    _tenantFlatMap = flatMap;
    _tenantHasActive = hasActive;
    _tenantHasMovedOut = hasMovedOut;
    _tenantPendingMap = pendingMap;

    var active = 0;
    var movedOut = 0;
    for (final t in p.tenants) {
      final id = t.id;
      if (id == null) continue;
      if (_isTenantMovedOut(id)) {
        movedOut++;
      } else {
        active++;
      }
    }
    _activeCount = active;
    _movedOutCount = movedOut;
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    _ensureTenantSummaryCache(p);

    final tenantBuildingMap = _tenantBuildingMap;
    final tenantBuildingIdMap = _tenantBuildingIdMap;
    final tenantFlatMap = _tenantFlatMap;
    final tenantPendingMap = _tenantPendingMap;
    final isTenantMovedOut = _isTenantMovedOut;

    final q = _searchCtrl.text.trim().toLowerCase();
    var filtered = p.tenants.where((t) {
      if (t.id == null) return false;
      final movedOut = isTenantMovedOut(t.id!);
      if (_showMovedOut ? !movedOut : movedOut) return false;
      if (_filterBuilding != null &&
          (tenantBuildingIdMap[t.id] ?? -1) != _filterBuilding) {
        return false;
      }
      if (q.isNotEmpty) {
        final matchesDocument = t.documents.any(
          (d) =>
              (d['name'] ?? '').toLowerCase().contains(q) ||
              (d['fileName'] ?? '').toLowerCase().contains(q),
        );
        if (!t.name.toLowerCase().contains(q) &&
            !t.phone.contains(q) &&
            !t.phone2.contains(q) &&
            !t.ksebNo.toLowerCase().contains(q) &&
            !t.idProof.toLowerCase().contains(q) &&
            !matchesDocument) {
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

    final activeCount = _activeCount;
    final movedOutCount = _movedOutCount;

    return Scaffold(
      appBar: const AppHeaderBar(
        title: 'Tenants',
        showBackButton: false,
        showAccount: true,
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
                        Expanded(
                          child: LayoutBuilder(
                            builder: (ctx, constraints) {
                              final cols = R.cardGridCols(constraints.maxWidth);
                              final header = _buildCompactHeader(
                                ctx,
                                p,
                                filteredCount: filtered.length,
                                activeCount: activeCount,
                                movedOutCount: movedOutCount,
                              );
                              final bottomPad =
                                  104 + MediaQuery.paddingOf(context).bottom;
                              return CustomScrollView(
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                physics: const AlwaysScrollableScrollPhysics(),
                                slivers: [
                                  SliverToBoxAdapter(child: header),
                                  if (filtered.isEmpty)
                                    const SliverFillRemaining(
                                      hasScrollBody: false,
                                      child: Center(
                                        child: Text(
                                          'No matching tenants',
                                          style: TextStyle(
                                            color: AppTheme.textSecondary,
                                          ),
                                        ),
                                      ),
                                    )
                                  else if (cols == 1)
                                    SliverPadding(
                                      padding: EdgeInsets.fromLTRB(
                                        16,
                                        4,
                                        16,
                                        bottomPad,
                                      ),
                                      sliver: SliverList.builder(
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
                                      ),
                                    )
                                  else
                                    SliverPadding(
                                      padding: EdgeInsets.fromLTRB(
                                        16,
                                        4,
                                        16,
                                        bottomPad,
                                      ),
                                      sliver: SliverGrid.builder(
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
                                          inGrid: true,
                                        ),
                                      ),
                                    ),
                                ],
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
                        content: Text(ErrorMapper.friendly(e, action: 'delete tenant')),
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

  String get _sortLabel {
    switch (_sortBy) {
      case 'building':
        return 'Property';
      case 'moved_out':
        return 'Status';
      default:
        return 'Name';
    }
  }

  int get _activeFilterCount {
    int count = 0;
    if (_filterBuilding != null) count++;
    if (_showMovedOut) count++;
    return count;
  }

  void _resetFilters() {
    setState(() {
      _filterBuilding = null;
      _showMovedOut = false;
      _sortBy = 'name';
      _searchCtrl.clear();
    });
  }

  Future<void> _showFilterSheet(AppProvider p) async {
    int? tempBuilding = _filterBuilding;
    bool tempMovedOut = _showMovedOut;

    await R.showAdaptiveSheetOrDialog<void>(
      context,
      maxDialogWidth: 440,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheet) {
          final hasAny = tempBuilding != null || tempMovedOut;
          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!R.isTablet(context)) AppTheme.sheetHandle(),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        Text(
                          'Filter Tenants',
                          style: AppTheme.headingStyle(fontSize: 17),
                        ),
                        if (hasAny)
                          TextButton(
                            onPressed: () {
                              setSheet(() {
                                tempBuilding = null;
                                tempMovedOut = false;
                              });
                            },
                            child: const Text('Reset Filters'),
                          ),
                      ],
                    ),
                    if (p.buildings.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      DropdownButtonFormField<int?>(
                        initialValue: tempBuilding,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Property',
                          prefixIcon: Icon(Icons.business_outlined),
                        ),
                        items: [
                          const DropdownMenuItem<int?>(
                            value: null,
                            child: Text('All Properties'),
                          ),
                          ...p.buildings.map(
                            (b) => DropdownMenuItem<int?>(
                              value: b.id,
                              child: Text(
                                b.buildingName,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                        onChanged: (v) => setSheet(() => tempBuilding = v),
                      ),
                    ],
                    const SizedBox(height: 14),
                    const Text(
                      'Tenant Status',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          label: const Text('Active'),
                          selected: !tempMovedOut,
                          onSelected: (_) => setSheet(() => tempMovedOut = false),
                        ),
                        ChoiceChip(
                          label: const Text('Moved Out'),
                          selected: tempMovedOut,
                          onSelected: (_) => setSheet(() => tempMovedOut = true),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () {
                              setState(() {
                                _filterBuilding = null;
                                _showMovedOut = false;
                              });
                              Navigator.pop(sheetCtx);
                            },
                            child: const Text('Reset Filters'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton(
                            onPressed: () {
                              setState(() {
                                _filterBuilding = tempBuilding;
                                _showMovedOut = tempMovedOut;
                              });
                              Navigator.pop(sheetCtx);
                            },
                            child: const Text('Apply'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildStatusPill({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(99),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 32),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? AppTheme.lavender : AppTheme.cardBg,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(
            color: selected ? AppTheme.primary : AppTheme.border,
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
            color: selected ? AppTheme.primaryDark : AppTheme.textSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildCompactHeader(
    BuildContext context,
    AppProvider p, {
    required int filteredCount,
    required int activeCount,
    required int movedOutCount,
  }) {
    final filterCount = _activeFilterCount;
    final showSortLabel = R.sw(context) >= 460;
    final selectedBuildingName = _filterBuilding != null
        ? p.getBuilding(_filterBuilding!)?.buildingName
        : null;

    return Padding(
      key: const ValueKey('tenants_compact_header'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: AppSearchField(
                  controller: _searchCtrl,
                  hintText: 'Search name, phone or document',
                  onChanged: (_) => setState(() {}),
                  onClear: () => setState(() {}),
                ),
              ),
              const SizedBox(width: AppTheme.spaceSm),
              AppSortButton<String>(
                tooltip: 'Sort tenants',
                initialValue: _sortBy,
                active: _sortBy != 'name',
                label: _sortLabel,
                showLabel: showSortLabel,
                onSelected: (v) => setState(() => _sortBy = v),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'name', child: Text('Name')),
                  PopupMenuItem(value: 'building', child: Text('Property')),
                  PopupMenuItem(value: 'moved_out', child: Text('Status')),
                ],
              ),
              const SizedBox(width: AppTheme.spaceSm),
              AppFilterButton(
                tooltip: 'Filter tenants',
                activeCount: filterCount,
                onPressed: () => _showFilterSheet(p),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _buildStatusPill(
                    label: 'Active ($activeCount)',
                    selected: !_showMovedOut,
                    onTap: () {
                      if (_showMovedOut) setState(() => _showMovedOut = false);
                    },
                  ),
                  _buildStatusPill(
                    label: movedOutCount > 0
                        ? 'Moved Out ($movedOutCount)'
                        : 'Moved Out',
                    selected: _showMovedOut,
                    onTap: () {
                      if (!_showMovedOut) setState(() => _showMovedOut = true);
                    },
                  ),
                  if (filterCount > 0 ||
                      _sortBy != 'name' ||
                      _searchCtrl.text.isNotEmpty)
                    InkWell(
                      onTap: _resetFilters,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 2, vertical: 4),
                        child: Text(
                          'Reset',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              Text(
                selectedBuildingName != null
                    ? '$filteredCount · $selectedBuildingName'
                    : '$filteredCount ${filteredCount == 1 ? 'tenant' : 'tenants'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
