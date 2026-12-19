import 'package:flutter/material.dart';
import '../theme.dart';

/// Compact, pill-shaped floating action button aligned with the blue-violet
/// brand system, comfortable 48dp touch targets, and subtle shadow.
class AppFab extends StatelessWidget {
  final String heroTag;
  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool busy;

  const AppFab({
    super.key,
    required this.heroTag,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final disabled = onPressed == null || busy;
    return Material(
      color: Colors.transparent,
      elevation: 0,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          boxShadow: disabled
              ? const []
              : [
                  BoxShadow(
                    color: AppTheme.primaryDark.withValues(alpha: 0.22),
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ],
        ),
        child: FloatingActionButton.extended(
          heroTag: heroTag,
          onPressed: disabled ? null : onPressed,
          backgroundColor:
              disabled ? AppTheme.primary.withValues(alpha: 0.55) : AppTheme.primary,
          foregroundColor: Colors.white,
          elevation: 0,
          hoverElevation: 1,
          focusElevation: 1,
          highlightElevation: 0,
          shape: const StadiumBorder(),
          extendedPadding: const EdgeInsets.symmetric(horizontal: 18),
          extendedIconLabelSpacing: 8,
          icon: busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Icon(icon, size: 19),
          label: Text(
            busy ? 'Please wait...' : label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontFamily: AppTheme.fontFamily,
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.1,
            ),
          ),
        ),
      ),
    );
  }
}
