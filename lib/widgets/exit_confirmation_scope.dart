import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme.dart';

/// Intercepts the Android system back action when the root route would
/// otherwise close the application, showing a confirmation dialog without
/// logging out or clearing stored data.
class ExitConfirmationScope extends StatefulWidget {
  final Widget child;

  /// Optional override for tests to simulate Android or non-Android platforms.
  final bool? enabled;

  /// Optional override for tests to verify exit without terminating the test process.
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
  bool _dialogOpen = false;

  bool get _isEnabled =>
      widget.enabled ?? ExitConfirmationScope.isSupportedPlatform;

  Future<void> _handleRootBack() async {
    if (_dialogOpen || !mounted) return;
    if (Navigator.of(context).canPop()) return;

    _dialogOpen = true;
    bool shouldExit = false;
    try {
      final result = await showDialog<bool>(
        context: context,
        barrierDismissible: true,
        builder: (dCtx) => const PopScope<bool>(canPop:false,child:_ExitConfirmationDialog()),
      );
      shouldExit = result == true;
    } finally {
      _dialogOpen = false;
    }

    if (!shouldExit || !mounted) return;
    if (widget.onExitConfirmed != null) {
      await widget.onExitConfirmed!();
    } else {
      await SystemNavigator.pop();
    }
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
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                side: const BorderSide(color: AppTheme.border),
                foregroundColor: AppTheme.textPrimary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                ),
              ),
              child: const Text(
                'No, Stay',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            );
            final exitBtn = ElevatedButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                ),
              ),
              child: const Text(
                'Yes, Exit',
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
