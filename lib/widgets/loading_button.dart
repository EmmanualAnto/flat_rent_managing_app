import 'package:flutter/material.dart';
import '../theme.dart';

/// Primary asynchronous action button with inline progress indicator,
/// action-specific loading label, stable dimensions, and double-tap protection.
class LoadingButton extends StatefulWidget {
  final String label;
  final String? loadingLabel;
  final IconData? icon;
  final Future<void> Function()? onPressed;
  final Color? backgroundColor;
  final Color? foregroundColor;
  final bool expanded;
  final double height;
  final bool busy;
  final bool enabled;
  final bool manageLoading;

  const LoadingButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.loadingLabel,
    this.icon,
    this.backgroundColor,
    this.foregroundColor,
    this.expanded = true,
    this.height = 50,
    this.busy = false,
    this.enabled = true,
    this.manageLoading = true,
  });

  @override
  State<LoadingButton> createState() => _LoadingButtonState();
}

class _LoadingButtonState extends State<LoadingButton> {
  bool _internalLoading = false;

  bool get _isLoading => _internalLoading || widget.busy;

  Future<void> _handle() async {
    if (_isLoading || !widget.enabled || widget.onPressed == null) return;
    if (widget.manageLoading) {
      setState(() => _internalLoading = true);
    }
    try {
      await widget.onPressed!();
    } catch (e, st) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: e,
          stack: st,
          library: 'flat_rent_manager',
          context: ErrorDescription('while executing LoadingButton action'),
        ),
      );
    } finally {
      if (widget.manageLoading && mounted) {
        setState(() => _internalLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bg = widget.backgroundColor ?? AppTheme.primary;
    final fg = widget.foregroundColor ?? Colors.white;
    final isDisabled = !widget.enabled || _isLoading || widget.onPressed == null;
    final displayText = _isLoading ? (widget.loadingLabel ?? widget.label) : widget.label;

    final child = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (_isLoading) ...[
          SizedBox(
            width: 17,
            height: 17,
            child: CircularProgressIndicator(
              strokeWidth: 2.2,
              color: fg,
            ),
          ),
          const SizedBox(width: 9),
        ] else if (widget.icon != null) ...[
          Icon(widget.icon, size: 19),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: Text(
            displayText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.1,
            ),
          ),
        ),
      ],
    );

    return SizedBox(
      width: widget.expanded ? double.infinity : null,
      height: widget.height,
      child: ElevatedButton(
        onPressed: isDisabled ? null : _handle,
        style: ElevatedButton.styleFrom(
          elevation: 0,
          backgroundColor: bg,
          foregroundColor: fg,
          disabledBackgroundColor: _isLoading
              ? bg.withValues(alpha: 0.8)
              : bg.withValues(alpha: 0.42),
          disabledForegroundColor: fg.withValues(alpha: 0.94),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          ),
        ),
        child: child,
      ),
    );
  }
}
