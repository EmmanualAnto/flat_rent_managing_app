import 'package:flutter/material.dart';
import '../responsive.dart';
import '../theme.dart';
import 'app_loading.dart';
import 'brand_logo.dart';

/// Branded startup surface shown briefly while restoring session and cache.
class StartupLoadingScreen extends StatelessWidget {
  final String message;

  const StartupLoadingScreen({
    super.key,
    this.message = 'Preparing your workspace...',
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.surface,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const BrandLogo(
                    variant: BrandLogoVariant.splash,
                    width: 148,
                    height: 148,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 20),
                  BrandedProgressBar(
                    width: 164,
                    height: 4,
                    borderRadius: BorderRadius.circular(99),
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

/// Home dashboard skeleton matching the hero overview + building sections +
/// clickable square flat grid proportions.
class HomeDashboardSkeleton extends StatelessWidget {
  const HomeDashboardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final cols = R.gridCols(context);
    return AppShimmer(
      child: R.constrain(
        context,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
          children: [
            Container(
              decoration: AppTheme.heroDecoration(radius: AppTheme.radiusLg),
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SkeletonBox(
                              width: 82,
                              height: 11,
                              color: Colors.white.withValues(alpha: 0.22),
                            ),
                            const SizedBox(height: 8),
                            SkeletonBox(
                              width: 120,
                              height: 24,
                              color: Colors.white.withValues(alpha: 0.28),
                            ),
                          ],
                        ),
                      ),
                      SkeletonBox(
                        width: 68,
                        height: 24,
                        radius: 99,
                        color: Colors.white.withValues(alpha: 0.2),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SkeletonBox(
                    height: 5,
                    radius: 99,
                    color: Colors.white.withValues(alpha: 0.18),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: List.generate(
                      4,
                      (_) => Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: SkeletonBox(
                            height: 28,
                            radius: AppTheme.radiusSm,
                            color: Colors.white.withValues(alpha: 0.14),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            for (int b = 0; b < 2; b++)
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        SkeletonBox(width: 38, height: 38, radius: 11),
                        SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SkeletonBox(width: 140, height: 15),
                              SizedBox(height: 6),
                              SkeletonBox(width: 100, height: 11),
                            ],
                          ),
                        ),
                        SizedBox(width: 8),
                        SkeletonBox(width: 44, height: 22, radius: 99),
                      ],
                    ),
                    const SizedBox(height: 12),
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: cols,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        childAspectRatio: 1,
                      ),
                      itemBuilder: (_, _) => Container(
                        decoration: BoxDecoration(
                          color: AppTheme.surface,
                          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                          border: Border.all(color: AppTheme.border),
                        ),
                        padding: const EdgeInsets.all(8),
                        child: const Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SkeletonBox(width: 40, height: 14),
                            SizedBox(height: 6),
                            SkeletonBox(width: 32, height: 9),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class PropertiesSkeleton extends StatelessWidget {
  const PropertiesSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return AppShimmer(
      child: R.constrain(
        context,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
          children: [
            const SkeletonBox(
              height: 44,
              radius: AppTheme.radiusMd,
              color: AppTheme.lavender,
            ),
            const SizedBox(height: 14),
            for (int i = 0; i < 3; i++)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
                padding: const EdgeInsets.all(14),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonBox(width: 52, height: 58, radius: 14),
                    SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SkeletonBox(width: 150, height: 16),
                          SizedBox(height: 6),
                          SkeletonBox(width: 110, height: 12),
                          SizedBox(height: 10),
                          SkeletonBox(height: 5, radius: 99),
                          SizedBox(height: 10),
                          Row(
                            children: [
                              SkeletonBox(width: 72, height: 22, radius: 99),
                              SizedBox(width: 6),
                              SkeletonBox(width: 68, height: 22, radius: 99),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class TenantsSkeleton extends StatelessWidget {
  const TenantsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return AppShimmer(
      child: R.constrain(
        context,
        child: Column(
          children: [
            Container(
              decoration: const BoxDecoration(
                color: AppTheme.cardBg,
                border: Border(bottom: BorderSide(color: AppTheme.border)),
              ),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: const Column(
                children: [
                  SkeletonBox(height: 42, radius: AppTheme.radiusMd),
                  SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: SkeletonBox(height: 38, radius: AppTheme.radiusMd)),
                      SizedBox(width: 8),
                      Expanded(child: SkeletonBox(height: 38, radius: AppTheme.radiusMd)),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 96),
                itemCount: 4,
                itemBuilder: (_, _) => Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
                  padding: const EdgeInsets.all(14),
                  child: const Row(
                    children: [
                      SkeletonCircle(size: 46),
                      SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SkeletonBox(width: 136, height: 15),
                            SizedBox(height: 6),
                            SkeletonBox(width: 180, height: 12),
                            SizedBox(height: 8),
                            SkeletonBox(width: 76, height: 20, radius: 99),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class TenantDetailsSkeleton extends StatelessWidget {
  const TenantDetailsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return AppShimmer(
      child: R.constrain(
        context,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            Container(
              margin: const EdgeInsets.only(bottom: 14),
              decoration: AppTheme.heroDecoration(radius: AppTheme.radiusLg),
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  SkeletonCircle(
                    size: 52,
                    color: Colors.white.withValues(alpha: 0.2),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SkeletonBox(
                          width: 140,
                          height: 18,
                          color: Colors.white.withValues(alpha: 0.24),
                        ),
                        const SizedBox(height: 6),
                        SkeletonBox(
                          width: 110,
                          height: 12,
                          color: Colors.white.withValues(alpha: 0.18),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            for (int i = 0; i < 3; i++)
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
                padding: const EdgeInsets.all(16),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonBox(width: 130, height: 15),
                    SizedBox(height: 14),
                    SkeletonBox(height: 14),
                    SizedBox(height: 10),
                    SkeletonBox(height: 14),
                    SizedBox(height: 10),
                    SkeletonBox(width: 180, height: 14),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class PaymentsSkeleton extends StatelessWidget {
  const PaymentsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return AppShimmer(
      child: R.constrain(
        context,
        child: Column(
          children: [
            Container(
              decoration: const BoxDecoration(
                color: AppTheme.cardBg,
                border: Border(bottom: BorderSide(color: AppTheme.border)),
              ),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
              child: const Column(
                children: [
                  SkeletonBox(height: 42, radius: AppTheme.radiusMd),
                  SizedBox(height: 8),
                  SkeletonBox(
                    height: 36,
                    radius: AppTheme.radiusMd,
                    color: AppTheme.lavender,
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 96),
                itemCount: 4,
                itemBuilder: (_, _) => Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
                  padding: const EdgeInsets.all(14),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          SkeletonBox(width: 42, height: 42, radius: 12),
                          SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SkeletonBox(width: 120, height: 15),
                                SizedBox(height: 6),
                                SkeletonBox(width: 150, height: 12),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              SkeletonBox(width: 68, height: 18),
                              SizedBox(height: 6),
                              SkeletonBox(width: 54, height: 20, radius: 99),
                            ],
                          ),
                        ],
                      ),
                      SizedBox(height: 12),
                      SkeletonBox(width: 190, height: 11),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ReportsSkeleton extends StatelessWidget {
  const ReportsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return AppShimmer(
      child: R.constrain(
        context,
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          itemCount: 4,
          itemBuilder: (_, i) {
            if (i == 0) {
              return const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    Expanded(child: SkeletonBox(height: 42, radius: 12)),
                    SizedBox(width: 8),
                    Expanded(child: SkeletonBox(height: 42, radius: 12)),
                    SizedBox(width: 8),
                    Expanded(child: SkeletonBox(height: 42, radius: 12)),
                  ],
                ),
              );
            }
            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
              padding: const EdgeInsets.all(14),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: SkeletonBox(width: 140, height: 15)),
                      SizedBox(width: 8),
                      SkeletonBox(width: 64, height: 22, radius: 99),
                    ],
                  ),
                  SizedBox(height: 12),
                  SkeletonBox(height: 44, radius: AppTheme.radiusMd),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class UsersSkeleton extends StatelessWidget {
  const UsersSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return AppShimmer(
      child: R.constrain(
        context,
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
          itemCount: 4,
          itemBuilder: (_, _) => Container(
            margin: const EdgeInsets.only(bottom: 12),
            decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            child: const Row(
              children: [
                SkeletonCircle(size: 42),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonBox(width: 128, height: 15),
                      SizedBox(height: 6),
                      SkeletonBox(width: 164, height: 12),
                    ],
                  ),
                ),
                SkeletonBox(width: 58, height: 22, radius: 99),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
