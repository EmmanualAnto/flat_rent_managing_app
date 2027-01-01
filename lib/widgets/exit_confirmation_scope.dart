import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/app_navigation.dart';
import '../services/unsaved_work_guard.dart';
import '../theme.dart';

/// Shared coordinator for the reusable custom exit confirmation dialog shown
/// only when the user attempts to exit from the application's logical root.
class ExitConfirmationCoordinator {
  ExitConfirmationCoordinator._();

  /// Route name used to identify the exit dialog so the browser history
  /// observer does not push an extra history entry for the confirmation modal.
  static const String dialogRouteName = '__frm_exit_confirmation__';

  static bool _dialogOpen = false;
  static bool get isDialogOpen => _dialogOpen;

  /// Presents the branded exit confirmation dialog with a subtle entrance
  /// animation. Returns `true` if the user tapped `Exit App`, `false` otherwise.
  static Future<bool> showExitDialog(BuildContext context) async {
    final result = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 180),
      routeSettings: const RouteSettings(name: dialogRouteName),
      pageBuilder: (dCtx, _, _) => const PopScope<bool>(
        canPop: false,
        child: _ExitConfirmationDialog(),
      ),
      transitionBuilder: (dCtx, anim, _, child) {
        final curved = CurvedAnimation(
          parent: anim,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
    return result == true;
  }

  /// Handles a logical-root exit attempt with duplicate-dialog prevention and
  /// pending-operation protection. Never logs out or clears saved data.
  static Future<void> requestExit(
    BuildContext context, {
    VoidCallback? onStay,
    Future<void> Function()? onExitConfirmed,
  }) async {
    if (_dialogOpen || !context.mounted) return;

    if (UnsavedWorkGuard.hasPendingOperation) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Please wait for the current operation to finish.'),
          backgroundColor: AppTheme.warning,
        ),
      );
      onStay?.call();
      return;
    }

    _dialogOpen = true;
    var shouldExit = false;
    try {
      shouldExit = await showExitDialog(context);
    } finally {
      _dialogOpen = false;
    }

    if (!context.mounted) return;
    if (!shouldExit) {
      onStay?.call();
      return;
    }
    if (onExitConfirmed != null) {
      await onExitConfirmed();
    } else {
      await SystemNavigator.pop();
    }
  }
}

/// Intercepts system back actions **only** when the root route would otherwise
/// close the application, returning non-Home tabs to Home first and then
/// showing the custom confirmation dialog without logging out or clearing data.
class ExitConfirmationScope extends StatefulWidget {
  final Widget child;

  /// Optional override for tests to simulate Android or non-Android platforms.
  final bool? enabled;

  /// Optional override for tests to verify exit without terminating the process.
  final Future<void> Function()? onExitConfirmed;

  const ExitConfirmationScope({
    super.key,
    required this.child,
    this.enabled,
    this.onExitConfirmed,
  });

  static bool get isSupportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  State<ExitConfirmationScope> createState() => _ExitConfirmationScopeState();
}

class _ExitConfirmationScopeState extends State<ExitConfirmationScope> {
  bool get _isEnabled =>
      widget.enabled ?? ExitConfirmationScope.isSupportedPlatform;

  Future<void> _handleRootBack() async {
    if (ExitConfirmationCoordinator.isDialogOpen || !mounted) return;
    // Never intercept ordinary back navigation when a secondary route or modal
    // is active above the root route.
    if (Navigator.of(context).canPop() ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }

    // Return from any non-Home tab to Home before prompting to exit.
    if (AppNavigationController.instance.tryReturnToHomeTab()) {
      return;
    }

    await ExitConfirmationCoordinator.requestExit(
      context,
      onExitConfirmed: widget.onExitConfirmed,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_isEnabled) {
      return widget.child;
    }
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleRootBack();
      },
      child: widget.child,
    );
  }
}

class _ExitConfirmationDialog extends StatelessWidget {
  const _ExitConfirmationDialog();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.cardBg,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusXl),
        side: const BorderSide(color: AppTheme.border),
      ),
      icon: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: AppTheme.lavender,
          shape: BoxShape.circle,
          border: Border.all(color: AppTheme.lavenderBorder),
        ),
        child: const Icon(
          Icons.exit_to_app_rounded,
          color: AppTheme.primary,
          size: 26,
        ),
      ),
      title: Text(
        'Exit application?',
        textAlign: TextAlign.center,
        style: AppTheme.headingStyle(
          fontSize: 19,
          fontWeight: FontWeight.w800,
          color: AppTheme.textPrimary,
        ),
      ),
      content: const Text(
        'Are you sure you want to close Flat Rent Manager?',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 14,
          height: 1.45,
          color: AppTheme.textSecondary,
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
      actions: [
        Builder(
          builder: (_) {
            final stayBtn = OutlinedButton(
              onPressed: () => Navigator.of(context).pop(false),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                side: const BorderSide(color: AppTheme.border),
                foregroundColor: AppTheme.textPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                ),
              ),
              child: const Text(
                'Stay',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            );
            final exitBtn = ElevatedButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                ),
              ),
              child: const Text(
                'Exit App',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            );
            if (MediaQuery.sizeOf(context).width < 380) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  exitBtn,
                  const SizedBox(height: 10),
                  stayBtn,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: stayBtn),
                const SizedBox(width: 10),
                Expanded(child: exitBtn),
              ],
            );
          },
        ),
      ],
    );
  }
}
