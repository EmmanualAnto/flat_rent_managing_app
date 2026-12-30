import 'package:flutter/material.dart';
import '../responsive.dart';
import '../theme.dart';
import 'account_menu_button.dart';

/// Unified, minimal, compact AppBar used across Flat Rent Manager.
///
/// Design system properties:
/// - Clean white surface (`AppTheme.cardBg`) with `0` elevation and a subtle
///   `1px` bottom hairline (`AppTheme.border`).
/// - Compact `52px` toolbar (`53px` total with hairline) to maximize content area.
/// - Consistent typography (`18.5px`, `w700`, `PlusJakartaSans`, `-0.35` tracking)
///   with single-line ellipsis for narrow screens and long titles.
/// - Refined `20px` icon buttons with rounded-square (`10px`) hover, press, and
///   keyboard-focus feedback.
/// - Automatically suppresses the trailing [AccountMenuButton] on tablet/desktop
///   (`width >= 600`) and pushed routes so account controls are never duplicated
///   alongside the navigation rail or desktop sidebar.
class AppHeaderBar extends StatelessWidget implements PreferredSizeWidget {
  static const double toolbarHeight = 52;
  static const double dividerHeight = 1;

  /// Plain text title. Ignored if [titleWidget] is provided.
  final String? title;

  /// Custom title widget (e.g., compact brand symbol + title on Home).
  final Widget? titleWidget;

  /// Contextual action buttons shown on the trailing side.
  final List<Widget>? actions;

  /// Custom leading widget. If null and [showBackButton] is true, a refined
  /// back button is shown automatically whenever the route can pop.
  final Widget? leading;

  /// Whether to automatically show a back button when `Navigator.canPop` is true.
  final bool showBackButton;

  /// Whether to show the compact [AccountMenuButton] on mobile root tabs.
  /// Automatically hidden on tablet/desktop (`>= 600px`) where the navigation
  /// rail / desktop sidebar already hosts the account control.
  final bool showAccount;

  /// Optional callback forwarded to [AccountMenuButton.onManageUsers].
  final VoidCallback? onManageUsers;

  /// Whether to render the subtle `1px` bottom separator.
  final bool showDivider;

  const AppHeaderBar({
    super.key,
    this.title,
    this.titleWidget,
    this.actions,
    this.leading,
    this.showBackButton = true,
    this.showAccount = false,
    this.onManageUsers,
    this.showDivider = true,
  });

  @override
  Size get preferredSize => Size.fromHeight(
        toolbarHeight + (showDivider ? dividerHeight : 0),
      );

  /// Shared button style for all icon actions inside [AppHeaderBar], giving
  /// `48x48dp` touch targets on mobile/tablet (`compact: false`) and compact
  /// `40x40dp` targets on desktop (`compact: true`), while keeping visible
  /// icons at `20dp`.
  static ButtonStyle headerIconButtonStyle({bool compact = false}) {
    final double target = compact ? 40 : 48;
    return ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(target, target)),
      fixedSize: WidgetStatePropertyAll(Size(target, target)),
      tapTargetSize: compact
          ? MaterialTapTargetSize.shrinkWrap
          : MaterialTapTargetSize.padded,
      padding: const WidgetStatePropertyAll(EdgeInsets.zero),
      iconSize: const WidgetStatePropertyAll(20),
      foregroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return AppTheme.textSecondary.withValues(alpha: 0.45);
        }
        if (states.contains(WidgetState.hovered) ||
            states.contains(WidgetState.focused) ||
            states.contains(WidgetState.pressed)) {
          return AppTheme.primaryDark;
        }
        return AppTheme.textPrimary;
      }),
      backgroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.pressed)) {
          return AppTheme.primary.withValues(alpha: 0.12);
        }
        if (states.contains(WidgetState.focused)) {
          return AppTheme.lavender;
        }
        if (states.contains(WidgetState.hovered)) {
          return AppTheme.surface;
        }
        return Colors.transparent;
      }),
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.pressed)) {
          return AppTheme.primary.withValues(alpha: 0.10);
        }
        if (states.contains(WidgetState.hovered)) {
          return AppTheme.primary.withValues(alpha: 0.06);
        }
        if (states.contains(WidgetState.focused)) {
          return AppTheme.primary.withValues(alpha: 0.12);
        }
        return Colors.transparent;
      }),
      shape: WidgetStateProperty.resolveWith((states) {
        final focused = states.contains(WidgetState.focused);
        return RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTheme.radiusSm),
          side: focused
              ? BorderSide(
                  color: AppTheme.primary.withValues(alpha: 0.45),
                  width: 1.5,
                )
              : BorderSide.none,
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    final canPopRoute = route?.impliesAppBarDismissal ?? false;
    final isWide = R.isWide(context);
    final isDesktop = R.isDesktop(context);
    final horizontalPad = isWide ? 20.0 : 16.0;
    final trailingPad = isDesktop ? 12.0 : (isWide ? 8.0 : 4.0);

    final Widget? resolvedLeading = leading ??
        (showBackButton && canPopRoute
            ? Padding(
                padding: EdgeInsets.only(left: isDesktop ? 6 : 4),
                child: Center(
                  child: IconButton(
                    tooltip: 'Back',
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                ),
              )
            : null);

    // Account access lives in NavigationRail (tablet) and _DesktopSidebar
    // (desktop), so only render it in the AppBar on mobile root screens.
    final includeAccount = showAccount && !isWide && !canPopRoute;

    final List<Widget> resolvedActions = [
      if (actions != null)
        for (int i = 0; i < actions!.length; i++) ...[
          if (i > 0) const SizedBox(width: 2),
          actions![i],
        ],
      if (includeAccount) ...[
        if (actions != null && actions!.isNotEmpty) const SizedBox(width: 2),
        AccountMenuButton(onManageUsers: onManageUsers),
      ],
      if ((actions != null && actions!.isNotEmpty) || includeAccount)
        SizedBox(width: trailingPad),
    ];

    final Widget? resolvedTitle = titleWidget ??
        (title != null
            ? Text(
                title!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              )
            : null);

    return IconButtonTheme(
      data: IconButtonThemeData(
        style: headerIconButtonStyle(compact: isDesktop),
      ),
      child: AppBar(
        toolbarHeight: toolbarHeight,
        automaticallyImplyLeading: false,
        leading: resolvedLeading,
        leadingWidth: resolvedLeading != null ? (isDesktop ? 50 : 52) : null,
        titleSpacing: resolvedLeading != null
            ? (isDesktop ? 4 : 2)
            : horizontalPad,
        title: resolvedTitle,
        actions: resolvedActions.isEmpty ? null : resolvedActions,
        bottom: showDivider
            ? const PreferredSize(
                preferredSize: Size.fromHeight(dividerHeight),
                child: Divider(
                  height: dividerHeight,
                  thickness: dividerHeight,
                  color: AppTheme.border,
                ),
              )
            : null,
      ),
    );
  }
}
