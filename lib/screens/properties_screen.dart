import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/flat_model.dart';
import '../providers/app_provider.dart';
import '../responsive.dart';
import '../theme.dart';
import '../widgets/account_menu_button.dart';
import '../widgets/app_fab.dart';
import '../widgets/app_loading.dart';
import '../widgets/rent_collection_progress.dart';
import '../widgets/screen_skeletons.dart';
import 'add_edit_building_screen.dart';
import 'building_details_screen.dart';

class PropertiesScreen extends StatelessWidget {
  const PropertiesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Properties'),
        actions: const [AccountMenuButton(), SizedBox(width: 6)],
      ),
      body: p.loading && p.buildings.isEmpty
          ? const PropertiesSkeleton()
          : p.error != null && p.buildings.isEmpty
              ? ScreenErrorState(
                  message: p.error!,
                  onRetry: () => p.loadAll(),
                )
              : p.buildings.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: AppTheme.emptyStateCard(
                      icon: Icons.business_outlined,
                      title: 'No properties yet',
                      subtitle: 'Tap Add Building below to set up your first property.',
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: () => p.loadAll(),
                  child: R.constrain(
                    context,
                    child: LayoutBuilder(
                      builder: (_, constraints) {
                        final cols = R.cardGridCols(constraints.maxWidth);
                        final spacing = 12.0;
                        final cardWidth = cols == 1
                            ? constraints.maxWidth - 32
                            : (constraints.maxWidth - 32 - (spacing * (cols - 1))) / cols;

                        Widget buildBuildingCard(Building b) {
                          final flats = p.getFlatsByBuilding(b.id!);
                          final occupied =
                              flats.where((f) => f.status == 'occupied').length;
                          final vacant = flats.length - occupied;
                          final totalPotential =
                              flats.fold<double>(0, (s, f) => s + f.monthlyRent);
                          final progress = p.buildingCollectionProgress(b.id!);
                          final location = [b.address, b.area]
                              .where((e) => e.isNotEmpty)
                              .join(' · ');

                          return Container(
                            width: cardWidth,
                            margin: cols == 1
                                ? const EdgeInsets.only(bottom: 12)
                                : EdgeInsets.zero,
                            decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                builder: (_) => BuildingDetailsScreen(building: b),
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    constraints: const BoxConstraints(
                                      minWidth: 54,
                                      minHeight: 58,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: [AppTheme.primaryDark, AppTheme.primaryMid],
                                      ),
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Text(
                                          '${flats.length}',
                                          style: AppTheme.moneyStyle(
                                            fontSize: 18,
                                            fontWeight: FontWeight.w800,
                                            color: Colors.white,
                                          ),
                                        ),
                                        Text(
                                          flats.length == 1 ? 'UNIT' : 'UNITS',
                                          style: TextStyle(
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w700,
                                            color: AppTheme.lavender.withValues(alpha: 0.9),
                                            letterSpacing: 0.5,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                b.buildingName,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 16,
                                                  fontWeight: FontWeight.w800,
                                                  color: AppTheme.textPrimary,
                                                  letterSpacing: -0.25,
                                                ),
                                              ),
                                            ),
                                            const Icon(
                                              Icons.chevron_right,
                                              color: AppTheme.textSecondary,
                                              size: 20,
                                            ),
                                          ],
                                        ),
                                        if (location.isNotEmpty) ...[
                                          const SizedBox(height: 2),
                                          Text(
                                            location,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              color: AppTheme.textSecondary,
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 10),
                                        RentCollectionProgressBar(
                                          progress: progress,
                                          scopeLabel: 'Rent Collection',
                                          onDark: false,
                                          showBreakdown: false,
                                          barHeight: 6,
                                        ),
                                        const SizedBox(height: 9),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 6,
                                          children: [
                                            _miniChip(
                                              '$occupied occupied',
                                              AppTheme.primary,
                                              bg: AppTheme.lavender,
                                            ),
                                            _miniChip(
                                              '$vacant vacant',
                                              AppTheme.vacant,
                                            ),
                                            if (totalPotential > 0)
                                              _miniChip(
                                                '₹${totalPotential.toStringAsFixed(0)}/mo',
                                                AppTheme.primaryDark,
                                                bg: AppTheme.surfaceSubtle,
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                        }

                        return ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(
                            16,
                            12,
                            16,
                            104 + MediaQuery.paddingOf(context).bottom,
                          ),
                          children: [
                            Container(
                              margin: const EdgeInsets.only(bottom: 14),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              decoration: BoxDecoration(
                                color: AppTheme.lavender.withValues(alpha: 0.72),
                                borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                                border: const Border.fromBorderSide(
                                  BorderSide(color: AppTheme.lavenderBorder),
                                ),
                              ),
                              child: Wrap(
                                spacing: 14,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  _portfolioMetric(
                                    Icons.business_outlined,
                                    '${p.totalBuildings} ${p.totalBuildings == 1 ? 'Building' : 'Buildings'}',
                                    AppTheme.primaryDark,
                                  ),
                                  _portfolioMetric(
                                    Icons.meeting_room_outlined,
                                    '${p.totalFlats} Units',
                                    AppTheme.primary,
                                  ),
                                  _portfolioMetric(
                                    Icons.check_circle_outline,
                                    '${p.vacantFlats} Available',
                                    AppTheme.vacant,
                                  ),
                                ],
                              ),
                            ),
                            if (cols == 1)
                              ...p.buildings.map(buildBuildingCard)
                            else
                              Wrap(
                                spacing: spacing,
                                runSpacing: spacing,
                                children: p.buildings.map(buildBuildingCard).toList(),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
      floatingActionButton: AppFab(
        heroTag: 'add_building_fab',
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const AddEditBuildingScreen()),
        ),
        icon: Icons.add_rounded,
        label: 'Add Building',
      ),
    );
  }

  Widget _portfolioMetric(IconData icon, String label, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ],
    );
  }

  Widget _miniChip(String label, Color color, {Color? bg}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
      decoration: BoxDecoration(
        color: bg ?? color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
