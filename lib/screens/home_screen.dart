import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../responsive.dart';
import '../services/whatsapp_helper.dart';
import '../theme.dart';
import '../widgets/account_menu_button.dart';
import '../widgets/app_fab.dart';
import '../widgets/app_loading.dart';
import '../widgets/brand_logo.dart';
import '../widgets/rent_collection_progress.dart';
import '../widgets/screen_skeletons.dart';
import 'building_details_screen.dart';
import 'collect_rent_screen.dart';
import 'move_in_screen.dart';
import 'tenant_details_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            BrandLogo(
              variant: BrandLogoVariant.symbolLight,
              width: 26,
              height: 26,
            ),
            SizedBox(width: 8),
            Text('Home'),
          ],
        ),
        actions: [
          Tooltip(
            message: p.isOnline ? 'Connected' : 'Offline mode',
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 11),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: (p.isOnline ? AppTheme.success : AppTheme.warning)
                    .withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(
                  color: (p.isOnline ? AppTheme.success : AppTheme.warning)
                      .withValues(alpha: 0.28),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: p.isOnline ? AppTheme.success : AppTheme.warning,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    p.isOnline ? 'Online' : 'Offline',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: p.isOnline ? AppTheme.success : AppTheme.warning,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 2),
          const AccountMenuButton(),
          const SizedBox(width: 6),
        ],
      ),
      body: p.loading && p.buildings.isEmpty
          ? const HomeDashboardSkeleton()
          : p.error != null && p.buildings.isEmpty
              ? ScreenErrorState(
                  message: p.error!,
                  onRetry: () => p.loadAll(),
                )
              : RefreshIndicator(
              onRefresh: () => p.loadAll(),
              child: R.constrain(
                context,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    16,
                    12,
                    16,
                    104 + MediaQuery.paddingOf(context).bottom,
                  ),
                  children: [
                    _buildOverviewHero(p),
                    const SizedBox(height: 16),
                    if (p.buildings.isEmpty)
                      _buildEmptyState()
                    else
                      ...p.buildings.map((b) => _buildingSection(context, p, b)),
                    if (p.error != null) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppTheme.warning.withValues(alpha: 0.09),
                          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                          border: Border.all(
                            color: AppTheme.warning.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.info_outline, color: AppTheme.warning, size: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                p.error!,
                                style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
      floatingActionButton: AppFab(
        heroTag: 'dashboard_collect_rent',
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const CollectRentScreen()),
        ),
        icon: Icons.add_rounded,
        label: 'Collect Rent',
      ),
    );
  }

  Widget _buildOverviewHero(AppProvider p) {
    final hasPending = p.pendingRent > 0;
    final progress = p.portfolioCollectionProgress;

    return Container(
      decoration: AppTheme.heroDecoration(radius: AppTheme.radiusLg),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hasPending ? 'Pending Rent' : 'Rent Status',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.lavender.withValues(alpha: 0.9),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '₹${p.pendingRent.toStringAsFixed(0)}',
                      style: AppTheme.moneyStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: hasPending
                          ? AppTheme.danger.withValues(alpha: 0.28)
                          : AppTheme.success.withValues(alpha: 0.28),
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(
                        color: (hasPending ? const Color(0xFFFDA4AF) : const Color(0xFF6EE7B7))
                            .withValues(alpha: 0.45),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: hasPending
                                ? const Color(0xFFFDA4AF)
                                : const Color(0xFF6EE7B7),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          hasPending ? 'Due' : 'Settled',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (p.totalMonthlyRent > 0) ...[
                    const SizedBox(height: 4),
                    Text(
                      '₹${p.totalMonthlyRent.toStringAsFixed(0)}/mo roll',
                      style: AppTheme.moneyStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.lavender.withValues(alpha: 0.88),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          RentCollectionProgressBar(
            progress: progress,
            scopeLabel: 'Rent Collection · Completed Months',
            onDark: true,
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final metrics = [
                ('${p.totalBuildings}', 'Buildings'),
                ('${p.totalFlats}', 'Flats'),
                ('${p.occupiedFlats}', 'Occupied'),
                ('${p.vacantFlats}', 'Vacant'),
              ];
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: constraints.maxWidth),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (int i = 0; i < metrics.length; i++) ...[
                        if (i > 0) const SizedBox(width: 8),
                        _heroMetricChip(metrics[i].$1, metrics[i].$2),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _heroMetricChip(String value, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            style: AppTheme.moneyStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: AppTheme.lavender.withValues(alpha: 0.9),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return AppTheme.emptyStateCard(
      icon: Icons.business_outlined,
      title: 'No buildings yet',
      subtitle: 'Open the Properties tab to add your first building and flats.',
    );
  }

  Widget _buildingSection(BuildContext context, AppProvider p, Building building) {
    final flats = p.flats.where((f) => f.buildingId == building.id).toList();
    final occupied = flats.where((f) => f.status == 'occupied').length;
    final pendingUnits =
        flats.where((f) => _leaseDuesForFlat(p, f).pendingRent > 0).length;
    final subtitle = [building.address, building.area].where((e) => e.isNotEmpty).join(' · ');

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => BuildingDetailsScreen(building: building),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
              child: Row(
                children: [
                  AppTheme.iconBadge(
                    Icons.business,
                    size: 38,
                    iconSize: 19,
                    radius: 11,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          building.buildingName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textPrimary,
                            letterSpacing: -0.25,
                          ),
                        ),
                        if (subtitle.isNotEmpty)
                          Text(
                            subtitle,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (pendingUnits > 0) ...[
                    Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: AppTheme.danger,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                  ],
                  _occupancyBadge(occupied, flats.length),
                  const SizedBox(width: 2),
                  const Icon(Icons.chevron_right, color: AppTheme.textSecondary, size: 20),
                ],
              ),
            ),
          ),
          if (flats.isNotEmpty) ...[
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (_, constraints) => GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: flats.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: R.flatGridCols(constraints.maxWidth),
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 1,
                ),
                itemBuilder: (ctx, i) {
                  final f = flats[i];
                  final dues = _leaseDuesForFlat(p, f);
                  return _flatBox(
                    context,
                    p,
                    f,
                    pendingRent: dues.pendingRent,
                    advanceAmount: dues.advanceAmount,
                  );
                },
              ),
            ),
          ] else ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: AppTheme.insetDecoration(radius: AppTheme.radiusMd),
              child: const Text(
                'No flats added yet',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _occupancyBadge(int occupied, int total) {
    final full = total > 0 && occupied == total;
    final color = total == 0
        ? AppTheme.textSecondary
        : (full ? AppTheme.primaryDark : AppTheme.vacant);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: full ? AppTheme.lavender : color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Text(
        '$occupied/$total',
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }

  ({double pendingRent, double advanceAmount}) _leaseDuesForFlat(
    AppProvider p,
    Flat flat,
  ) {
    if (flat.status != 'occupied' || flat.id == null) {
      return (pendingRent: 0.0, advanceAmount: 0.0);
    }
    final lease = p.getActiveLeaseByFlat(flat.id!);
    if (lease == null) {
      return (pendingRent: 0.0, advanceAmount: 0.0);
    }
    return p.computeLeaseDues(lease);
  }

  Widget _flatBox(
    BuildContext context,
    AppProvider p,
    Flat flat, {
    double pendingRent = 0,
    double advanceAmount = 0,
  }) {
    final isOccupied = flat.status == 'occupied';
    final hasPending = isOccupied && pendingRent > 0;
    final hasAdvance = isOccupied && !hasPending && advanceAmount > 0;

    final Color bgColor;
    final Color borderColor;
    final Color numberColor;
    final Color statusColor;
    final String statusLabel;
    final String? amountText;

    if (!isOccupied) {
      bgColor = AppTheme.inputFill;
      borderColor = AppTheme.border;
      numberColor = AppTheme.textPrimary;
      statusColor = AppTheme.textSecondary;
      statusLabel = 'Vacant';
      amountText = null;
    } else if (hasPending) {
      bgColor = const Color(0xFFFFF1F2);
      borderColor = AppTheme.danger.withValues(alpha: 0.55);
      numberColor = AppTheme.danger;
      statusColor = AppTheme.danger;
      statusLabel = 'Pending Rent';
      amountText = '₹${pendingRent.toStringAsFixed(0)}';
    } else if (hasAdvance) {
      bgColor = const Color(0xFFECFDF5);
      borderColor = const Color(0xFF6EE7B7);
      numberColor = const Color(0xFF065F46);
      statusColor = AppTheme.success;
      statusLabel = 'Advance';
      amountText = '₹${advanceAmount.toStringAsFixed(0)}';
    } else {
      bgColor = const Color(0xFFF3F1FF);
      borderColor = AppTheme.lavenderBorder;
      numberColor = AppTheme.primaryDark;
      statusColor = AppTheme.success;
      statusLabel = 'No pending amount';
      amountText = null;
    }

    return Material(
      key: flat.id != null ? ValueKey('flat_tile_${flat.id}') : null,
      color: bgColor,
      borderRadius: BorderRadius.circular(AppTheme.radiusMd),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        onTap: () => _showFlatBottomSheet(context, p, flat),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            border: Border.all(
              color: borderColor,
              width: hasPending ? 1.5 : 1,
            ),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        flat.flatNumber,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          color: numberColor,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      statusLabel,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 9.5,
                        height: 1.15,
                        fontWeight: FontWeight.w700,
                        color: hasPending || hasAdvance
                            ? statusColor
                            : (isOccupied ? AppTheme.primaryMid : statusColor),
                      ),
                    ),
                    if (amountText != null) ...[
                      const SizedBox(height: 2),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          amountText,
                          maxLines: 1,
                          style: AppTheme.moneyStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: statusColor,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (hasPending)
                Positioned(
                  top: 6,
                  right: 6,
                  child: Container(
                    key: flat.id != null ? ValueKey('flat_pending_dot_${flat.id}') : null,
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: AppTheme.danger,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                  ),
                )
              else if (isOccupied)
                Positioned(
                  top: 6,
                  right: 6,
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      color: AppTheme.success.withValues(alpha: 0.16),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.check,
                      size: 9,
                      color: AppTheme.success,
                    ),
                  ),
                )
              else
                Positioned(
                  top: 7,
                  right: 7,
                  child: Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.55),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _showFlatBottomSheet(BuildContext context, AppProvider p, Flat flat) {
    final isOccupied = flat.status == 'occupied';
    final activeLease =
        (isOccupied && flat.id != null) ? p.getActiveLeaseByFlat(flat.id!) : null;
    final tenant = activeLease != null ? p.getTenant(activeLease.tenantId) : null;
    final building = p.getBuilding(flat.buildingId);
    final buildingName = building?.buildingName ?? flat.buildingName ?? '';

    double pendingRent = 0;
    double advanceAmount = 0;
    if (activeLease != null) {
      final dues = p.computeLeaseDues(activeLease);
      pendingRent = dues.pendingRent;
      advanceAmount = dues.advanceAmount;
    }

    final statusColor = isOccupied
        ? (pendingRent > 0 ? AppTheme.danger : AppTheme.occupied)
        : AppTheme.vacant;

    Widget buildSheetBody(ScrollController? scrollCtrl) => SafeArea(
      top: false,
      child: ListView(
        controller: scrollCtrl,
        shrinkWrap: scrollCtrl == null,
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        children: [
          if (scrollCtrl != null) AppTheme.sheetHandle(),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                  border: Border.all(color: statusColor.withValues(alpha: 0.2)),
                ),
                child: Row(
                  children: [
                    AppTheme.iconBadge(
                      isOccupied ? Icons.person : Icons.home,
                      color: Colors.white,
                      background: statusColor,
                      size: 46,
                      iconSize: 22,
                      radius: 14,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Flat ${flat.flatNumber}',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textPrimary,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isOccupied
                                ? '${tenant?.name ?? activeLease?.tenantName ?? 'Occupied'}${buildingName.isNotEmpty ? ' · $buildingName' : ''}'
                                : '${buildingName.isNotEmpty ? '$buildingName · ' : ''}Available to rent',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: isOccupied ? AppTheme.textSecondary : AppTheme.vacant,
                              fontWeight: isOccupied ? FontWeight.w500 : FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    AppTheme.statusChip(
                      isOccupied ? 'Occupied' : 'Vacant',
                      isOccupied ? AppTheme.occupied : AppTheme.vacant,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: AppTheme.insetDecoration(radius: AppTheme.radiusMd),
                child: Column(
                  children: [
                    if (buildingName.isNotEmpty) ...[
                      _bottomSheetRow('Building', buildingName),
                      const Divider(),
                    ],
                    _bottomSheetRow('Flat Number', flat.flatNumber),
                    if (flat.floor.isNotEmpty) ...[
                      const Divider(),
                      _bottomSheetRow('Floor', flat.floor),
                    ],
                    const Divider(),
                    if (isOccupied && tenant != null) ...[
                      _bottomSheetRow('Tenant', tenant.name),
                      const Divider(),
                      _bottomSheetRow(
                        'Phone',
                        tenant.phone,
                        onTap: () => WhatsAppHelper.callPhone(phone: tenant.phone),
                        valueColor: AppTheme.primary,
                      ),
                      if (tenant.phone2.isNotEmpty) ...[
                        const Divider(),
                        _bottomSheetRow(
                          'Alternate Phone',
                          tenant.phone2,
                          onTap: () => WhatsAppHelper.callPhone(phone: tenant.phone2),
                          valueColor: AppTheme.primary,
                        ),
                      ],
                      const Divider(),
                    ],
                    _bottomSheetRow(
                      'Monthly Rent',
                      '₹${flat.monthlyRent.toStringAsFixed(0)}',
                      isMoney: true,
                    ),
                    if (isOccupied && activeLease != null) ...[
                      const Divider(),
                      _bottomSheetRow(
                        'Lease Period',
                        '${activeLease.leaseStart} → ${activeLease.leaseEnd}',
                      ),
                      if (activeLease.securityDeposit > 0) ...[
                        const Divider(),
                        _bottomSheetRow(
                          'Security Deposit',
                          '₹${activeLease.securityDeposit.toStringAsFixed(0)}',
                          isMoney: true,
                        ),
                      ],
                      if (activeLease.advanceMonths > 0) ...[
                        const Divider(),
                        _bottomSheetRow(
                          'Advance Months',
                          '${activeLease.advanceMonths} mo',
                        ),
                      ],
                      const Divider(),
                      _bottomSheetRow(
                        'Pending Rent',
                        '₹${pendingRent.toStringAsFixed(0)}',
                        isMoney: true,
                        valueColor:
                            pendingRent > 0 ? AppTheme.danger : AppTheme.success,
                      ),
                      const Divider(),
                      _bottomSheetRow(
                        'Advance Credit',
                        '₹${advanceAmount.toStringAsFixed(0)}',
                        isMoney: true,
                        valueColor:
                            advanceAmount > 0 ? AppTheme.info : AppTheme.textSecondary,
                      ),
                    ],
                  ],
                ),
              ),
              if (isOccupied && activeLease != null && activeLease.id != null) ...[
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (_, constraints) {
                    final collectBtn = ElevatedButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => CollectRentScreen(
                              leaseId: activeLease.id,
                              tenantName: tenant?.name,
                              flatNo: flat.flatNumber,
                            ),
                          ),
                        );
                      },
                      icon: const Icon(Icons.payments, size: 18),
                      label: const Text(
                        'Collect Rent',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                      ),
                    );
                    final notifyBtn = tenant == null
                        ? null
                        : OutlinedButton.icon(
                            onPressed: () {
                              Navigator.pop(context);
                              _showNotifyDialog(context, tenant, activeLease);
                            },
                            icon: const Icon(Icons.notifications_outlined, size: 18),
                            label: const Text(
                              'Notify',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          );
                    if (notifyBtn == null) {
                      return SizedBox(width: double.infinity, child: collectBtn);
                    }
                    final stackThreshold =
                        MediaQuery.textScalerOf(context).scale(1) > 1.15
                            ? 370.0
                            : 330.0;
                    if (constraints.maxWidth < stackThreshold) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          collectBtn,
                          const SizedBox(height: 10),
                          notifyBtn,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: collectBtn),
                        const SizedBox(width: 10),
                        Expanded(child: notifyBtn),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => TenantDetailsScreen(tenantId: activeLease.tenantId),
                        ),
                      );
                    },
                    icon: const Icon(Icons.person_outline, size: 18),
                    label: const Text(
                      'View Tenant & Payment History',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ],
              if (!isOccupied) ...[
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => MoveInScreen(
                            buildingId: flat.buildingId,
                            flatId: flat.id,
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.person_add, size: 18),
                    label: const Text('Move In Tenant'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.vacant,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
              ],
            ],
          ),
        );

    if (!R.isTablet(context)) {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (_) => DraggableScrollableSheet(
          initialChildSize: isOccupied ? 0.74 : 0.5,
          minChildSize: 0.35,
          maxChildSize: 0.92,
          expand: false,
          builder: (_, scrollCtrl) => buildSheetBody(scrollCtrl),
        ),
      );
    } else {
      R.showAdaptiveSheetOrDialog(
        context,
        maxDialogWidth: 520,
        builder: (_) => buildSheetBody(null),
      );
    }
  }

  double? _pendingForLease(AppProvider p, Tenant t, Lease lease) {
    final match = p.dueSummary.firstWhere(
      (d) => d['leaseId'] == lease.id,
      orElse: () => p.dueSummary.firstWhere(
        (d) => d['tenantId'] == t.id,
        orElse: () => <String, dynamic>{},
      ),
    );
    return (match['dueAmount'] as num?)?.toDouble();
  }

  void _showNotifyDialog(BuildContext ctx, Tenant t, Lease lease) {
    showDialog(
      context: ctx,
      builder: (dCtx) => AlertDialog(
        title: const Text('Notify Tenant'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: AppTheme.iconBadge(
                Icons.chat_outlined,
                color: AppTheme.success,
                background: AppTheme.success.withValues(alpha: 0.12),
                size: 38,
                iconSize: 19,
              ),
              title: Text(t.phone2.isNotEmpty ? 'WhatsApp (${t.phone})' : 'WhatsApp'),
              onTap: () {
                Navigator.pop(dCtx);
                final p = ctx.read<AppProvider>();
                WhatsAppHelper.sendReminder(
                  phone: t.phone,
                  tenantName: t.name,
                  rentAmount: p.rentFor(lease),
                  dueDay: 5,
                  flatNumber: lease.flatNumber,
                  buildingName: lease.buildingName,
                  pendingAmount: _pendingForLease(p, t, lease),
                  leaseEnd: lease.leaseEnd,
                );
              },
            ),
            if (t.phone2.isNotEmpty)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: AppTheme.iconBadge(
                  Icons.chat_outlined,
                  color: AppTheme.success,
                  background: AppTheme.success.withValues(alpha: 0.12),
                  size: 38,
                  iconSize: 19,
                ),
                title: Text('WhatsApp (${t.phone2})'),
                onTap: () {
                  Navigator.pop(dCtx);
                  final p = ctx.read<AppProvider>();
                  WhatsAppHelper.sendReminder(
                    phone: t.phone2,
                    tenantName: t.name,
                    rentAmount: p.rentFor(lease),
                    dueDay: 5,
                    flatNumber: lease.flatNumber,
                    buildingName: lease.buildingName,
                    pendingAmount: _pendingForLease(p, t, lease),
                    leaseEnd: lease.leaseEnd,
                  );
                },
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: AppTheme.iconBadge(
                Icons.phone_outlined,
                size: 38,
                iconSize: 19,
              ),
              title: Text('Call ${t.phone}'),
              onTap: () {
                Navigator.pop(dCtx);
                WhatsAppHelper.callPhone(phone: t.phone);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _bottomSheetRow(
    String label,
    String value, {
    Color? valueColor,
    bool isMoney = false,
    VoidCallback? onTap,
  }) {
    final textStyle = isMoney
        ? AppTheme.moneyStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: valueColor ?? AppTheme.textPrimary,
          )
        : TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: valueColor ?? AppTheme.textPrimary,
          );

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 5,
              child: Text(
                label,
                style: const TextStyle(fontSize: 13.5, color: AppTheme.textSecondary),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 6,
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: textStyle,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
