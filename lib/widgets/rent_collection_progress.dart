import 'package:flutter/material.dart';
import '../theme.dart';
import '../utils/rent_calculator.dart';

/// Semantic colour pair for a given collection percentage in `[0, 100]`.
({Color start, Color end, Color label}) collectionProgressColors(
  double percentage, {
  bool hasDue = true,
}) {
  if (!hasDue) {
    return (
      start: AppTheme.textSecondary,
      end: AppTheme.textSecondary,
      label: AppTheme.textSecondary,
    );
  }
  if (percentage < 25) {
    return (
      start: const Color(0xFFB91C1C),
      end: const Color(0xFFDC2626),
      label: const Color(0xFFB91C1C),
    );
  }
  if (percentage < 50) {
    return (
      start: const Color(0xFFE11D48),
      end: const Color(0xFFFB7185),
      label: const Color(0xFFE11D48),
    );
  }
  if (percentage < 75) {
    return (
      start: const Color(0xFFD97706),
      end: const Color(0xFFF59E0B),
      label: const Color(0xFFD97706),
    );
  }
  if (percentage < 100) {
    return (
      start: const Color(0xFF16A34A),
      end: const Color(0xFF4ADE80),
      label: const Color(0xFF16A34A),
    );
  }
  return (
    start: const Color(0xFF059669),
    end: const Color(0xFF10B981),
    label: const Color(0xFF059669),
  );
}

/// Reusable semantic rent collection progress indicator used on Home,
/// Properties cards, and Building Details.
class RentCollectionProgressBar extends StatelessWidget {
  final RentCollectionProgress progress;
  final String scopeLabel;
  final bool onDark;
  final bool showBreakdown;
  final double barHeight;

  const RentCollectionProgressBar({
    super.key,
    required this.progress,
    this.scopeLabel = 'Rent Collection (Completed Months)',
    this.onDark = false,
    this.showBreakdown = true,
    this.barHeight = 7,
  });

  @override
  Widget build(BuildContext context) {
    final hasDue = progress.hasDue;
    final pct = progress.percentage.clamp(0.0, 100.0);
    final colors = collectionProgressColors(pct, hasDue: hasDue);
    final ratio = hasDue ? (pct / 100.0).clamp(0.0, 1.0) : 0.0;
    final pctText = hasDue ? '${pct.round()}%' : 'No rent due';

    final titleColor = onDark
        ? AppTheme.lavender.withValues(alpha: 0.92)
        : AppTheme.textSecondary;
    final trackColor = onDark
        ? Colors.white.withValues(alpha: 0.16)
        : AppTheme.surfaceSubtle;
    final badgeBg = onDark
        ? Colors.white.withValues(alpha: 0.14)
        : colors.label.withValues(alpha: 0.10);
    final badgeTextColor = onDark
        ? (hasDue ? Colors.white : AppTheme.lavender)
        : colors.label;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                scopeLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: titleColor,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
              decoration: BoxDecoration(
                color: badgeBg,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                pctText,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: badgeTextColor,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: SizedBox(
            height: barHeight,
            width: double.infinity,
            child: Stack(
              children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: trackColor),
                  ),
                ),
                if (ratio > 0)
                  FractionallySizedBox(
                    widthFactor: ratio,
                    heightFactor: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [colors.start, colors.end],
                        ),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (showBreakdown && hasDue) ...[
          const SizedBox(height: 7),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              _metric(
                'Net Due',
                '₹${progress.totalNetDue.toStringAsFixed(0)}',
                onDark ? Colors.white : AppTheme.textPrimary,
                onDark,
              ),
              _metric(
                'Settled',
                '₹${progress.settledNetRent.toStringAsFixed(0)}',
                onDark ? const Color(0xFF6EE7B7) : AppTheme.success,
                onDark,
              ),
              _metric(
                'Pending',
                '₹${progress.pendingRent.toStringAsFixed(0)}',
                progress.pendingRent > 0
                    ? (onDark ? const Color(0xFFFDA4AF) : AppTheme.danger)
                    : (onDark ? AppTheme.lavender : AppTheme.textSecondary),
                onDark,
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _metric(String label, String value, Color valueColor, bool onDark) {
    return RichText(
      text: TextSpan(
        style: TextStyle(
          fontFamily: AppTheme.fontFamily,
          fontSize: 11.5,
          color: onDark
              ? AppTheme.lavender.withValues(alpha: 0.85)
              : AppTheme.textSecondary,
        ),
        children: [
          TextSpan(text: '$label '),
          TextSpan(
            text: value,
            style: AppTheme.moneyStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }
}
