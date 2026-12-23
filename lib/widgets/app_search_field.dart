import 'package:flutter/material.dart';
import '../theme.dart';

/// Unified, compact search field used across Payments, Tenants, and Reports.
///
/// Uses a consistent `minHeight` ([AppTheme.controlHeight] = `42dp`) so it
/// aligns cleanly with [AppSortButton] and [AppFilterButton] while expanding
/// gracefully under enlarged accessibility text scales.
class AppSearchField extends StatelessWidget {
  final TextEditingController? controller;
  final String? initialValue;
  final String hintText;
  final ValueChanged<String> onChanged;
  final VoidCallback? onClear;
  final bool showClear;
  final Color fillColor;

  const AppSearchField({
    super.key,
    this.controller,
    this.initialValue,
    required this.hintText,
    required this.onChanged,
    this.onClear,
    this.showClear = false,
    this.fillColor = AppTheme.cardBg,
  });

  @override
  Widget build(BuildContext context) {
    final hasText = showClear || (controller?.text.isNotEmpty ?? false);
    final decoration = InputDecoration(
      hintText: hintText,
      hintStyle: TextStyle(
        fontFamily: AppTheme.fontFamily,
        fontSize: 13.5,
        fontWeight: FontWeight.w400,
        color: AppTheme.textSecondary.withValues(alpha: 0.78),
      ),
      filled: true,
      fillColor: fillColor,
      isDense: true,
      constraints: const BoxConstraints(minHeight: AppTheme.controlHeight),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      prefixIcon: const Icon(
        Icons.search_rounded,
        size: AppTheme.iconMd,
        color: AppTheme.textSecondary,
      ),
      prefixIconConstraints: const BoxConstraints(
        minWidth: 38,
        minHeight: AppTheme.controlHeight,
      ),
      suffixIcon: hasText
          ? IconButton(
              tooltip: 'Clear search',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(
                minWidth: 36,
                minHeight: AppTheme.controlHeight,
              ),
              icon: const Icon(
                Icons.close_rounded,
                size: 17,
                color: AppTheme.textSecondary,
              ),
              onPressed: () {
                controller?.clear();
                onClear?.call();
              },
            )
          : null,
      suffixIconConstraints: const BoxConstraints(
        minWidth: 36,
        minHeight: AppTheme.controlHeight,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        borderSide: const BorderSide(color: AppTheme.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        borderSide: const BorderSide(color: AppTheme.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        borderSide: const BorderSide(color: AppTheme.primary, width: 1.6),
      ),
    );

    if (controller != null) {
      return TextField(
        controller: controller,
        style: AppTheme.inputStyle(),
        textAlignVertical: TextAlignVertical.center,
        decoration: decoration,
        onChanged: onChanged,
      );
    }

    return TextFormField(
      initialValue: initialValue,
      style: AppTheme.inputStyle(),
      textAlignVertical: TextAlignVertical.center,
      decoration: decoration,
      onChanged: onChanged,
    );
  }
}

/// Unified sort button aligned to [AppSearchField] (`42dp` min height).
class AppSortButton<T> extends StatelessWidget {
  final String tooltip;
  final T initialValue;
  final bool active;
  final String label;
  final bool showLabel;
  final ValueChanged<T> onSelected;
  final PopupMenuItemBuilder<T> itemBuilder;
  final Color idleBackground;

  const AppSortButton({
    super.key,
    required this.tooltip,
    required this.initialValue,
    required this.active,
    required this.label,
    required this.showLabel,
    required this.onSelected,
    required this.itemBuilder,
    this.idleBackground = AppTheme.cardBg,
  });

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<T>(
      tooltip: tooltip,
      initialValue: initialValue,
      onSelected: onSelected,
      itemBuilder: itemBuilder,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: AppTheme.controlHeight,
          minWidth: AppTheme.controlHeight,
        ),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: showLabel ? 11 : 10,
            vertical: 8,
          ),
          decoration: BoxDecoration(
            color: active ? AppTheme.lavender : idleBackground,
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            border: Border.all(
              color: active ? AppTheme.lavenderBorder : AppTheme.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(
                Icons.sort_rounded,
                size: AppTheme.iconMd,
                color: AppTheme.primaryDark,
              ),
              if (showLabel) ...[
                const SizedBox(width: 6),
                Text(
                  label,
                  style: AppTheme.labelStyle(),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Unified filter trigger button aligned to [AppSearchField] (`42dp` min height),
/// with an optional active filter count badge.
class AppFilterButton extends StatelessWidget {
  final String tooltip;
  final int activeCount;
  final VoidCallback onPressed;
  final Color idleBackground;

  const AppFilterButton({
    super.key,
    required this.tooltip,
    required this.activeCount,
    required this.onPressed,
    this.idleBackground = AppTheme.cardBg,
  });

  @override
  Widget build(BuildContext context) {
    final active = activeCount > 0;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active ? AppTheme.lavender : idleBackground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          side: BorderSide(
            color: active ? AppTheme.primary : AppTheme.border,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: AppTheme.controlHeight,
              minWidth: AppTheme.controlHeight,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.tune_rounded,
                    size: AppTheme.iconMd,
                    color: active ? AppTheme.primary : AppTheme.primaryDark,
                  ),
                  if (active) ...[
                    const SizedBox(width: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5.5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.primary,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        '$activeCount',
                        style: const TextStyle(
                          fontFamily: AppTheme.fontFamily,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                          height: 1.1,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
