import 'package:flutter/material.dart';
import '../theme.dart';

/// Lightweight pulse/shimmer container tuned to the blue-violet palette.
///
/// Respects reduced-motion accessibility settings (`MediaQuery.disableAnimations`)
/// and defaults to static rendering under Flutter's test binding (unless
/// [animateInTestsOverride] is set to `true`) so `pumpAndSettle` never hangs.
class AppShimmer extends StatefulWidget {
  final Widget child;
  final bool active;

  @visibleForTesting
  static bool? animateInTestsOverride;

  const AppShimmer({
    super.key,
    required this.child,
    this.active = true,
  });

  @override
  State<AppShimmer> createState() => _AppShimmerState();
}

class _AppShimmerState extends State<AppShimmer>
    with SingleTickerProviderStateMixin {
  AnimationController? _ctrl;
  Animation<double>? _opacityAnim;

  bool get _shouldAnimate {
    if (!widget.active) return false;
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reducedMotion) return false;
    final bindingName = WidgetsBinding.instance.runtimeType.toString();
    final isWidgetTest = bindingName.contains('TestWidgetsFlutterBinding');
    if (isWidgetTest) {
      return AppShimmer.animateInTestsOverride ?? false;
    }
    return true;
  }

  void _syncController() {
    if (_shouldAnimate) {
      if (_ctrl == null) {
        final ctrl = AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 1350),
        )..repeat(reverse: true);
        _ctrl = ctrl;
        _opacityAnim = Tween<double>(begin: 0.58, end: 1.0).animate(ctrl);
      }
    } else {
      _ctrl?.dispose();
      _ctrl = null;
      _opacityAnim = null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncController();
  }

  @override
  void didUpdateWidget(covariant AppShimmer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncController();
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final anim = _opacityAnim;
    if (anim == null) {
      return widget.child;
    }
    // Use FadeTransition (composited RenderAnimatedOpacity) rather than
    // AnimatedBuilder + Opacity to avoid 60fps offscreen saveLayer allocations.
    return FadeTransition(
      opacity: anim,
      child: widget.child,
    );
  }
}

/// Rounded rectangular skeleton block using the app's surface-subtle tint.
class SkeletonBox extends StatelessWidget {
  final double? width;
  final double height;
  final double radius;
  final Color? color;

  const SkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.radius = 8,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color ?? AppTheme.surfaceSubtle,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

/// Circular skeleton placeholder for avatars and status dots.
class SkeletonCircle extends StatelessWidget {
  final double size;
  final Color? color;

  const SkeletonCircle({
    super.key,
    required this.size,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color ?? AppTheme.surfaceSubtle,
        shape: BoxShape.circle,
      ),
    );
  }
}

/// Compact, non-blocking inline operation pill (e.g. "Exporting PDF...").
class InlineLoadingPill extends StatelessWidget {
  final String message;
  final Color color;

  const InlineLoadingPill({
    super.key,
    required this.message,
    this.color = AppTheme.primary,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.lavender,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        border: const Border.fromBorderSide(
          BorderSide(color: AppTheme.lavenderBorder),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 15,
            height: 15,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: color,
            ),
          ),
          const SizedBox(width: 9),
          Flexible(
            child: Text(
              message,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: AppTheme.primaryDark,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact progress bar that respects reduced-motion and test-binding rules so
/// `pumpAndSettle` never stalls on indeterminate animations.
class BrandedProgressBar extends StatelessWidget {
  final double height;
  final double? width;
  final BorderRadiusGeometry? borderRadius;

  const BrandedProgressBar({
    super.key,
    this.height = 4,
    this.width,
    this.borderRadius,
  });

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final bindingName = WidgetsBinding.instance.runtimeType.toString();
    final isWidgetTest = bindingName.contains('TestWidgetsFlutterBinding');
    final animate =
        !reducedMotion && (!isWidgetTest || (AppShimmer.animateInTestsOverride ?? false));

    Widget bar = SizedBox(
      width: width,
      height: height,
      child: LinearProgressIndicator(
        minHeight: height,
        value: animate ? null : 0.65,
        backgroundColor: AppTheme.lavender,
        color: AppTheme.primary,
      ),
    );
    if (borderRadius != null) {
      bar = ClipRRect(borderRadius: borderRadius!, child: bar);
    }
    return bar;
  }
}

/// Consistent empty/error recovery card when initial load fails with no cache.
class ScreenErrorState extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const ScreenErrorState({
    super.key,
    required this.message,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          decoration: AppTheme.cardDecoration(radius: AppTheme.radiusLg),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppTheme.iconBadge(
                Icons.cloud_off_outlined,
                color: AppTheme.warning,
                background: AppTheme.warning.withValues(alpha: 0.12),
                size: 58,
                iconSize: 28,
                radius: 16,
              ),
              const SizedBox(height: 14),
              const Text(
                'Could not load data',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13.5, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 18),
              ElevatedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
