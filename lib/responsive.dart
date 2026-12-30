import 'package:flutter/material.dart';

enum ScreenSize { smallMobile, mobile, tablet, desktop, largeDesktop }

class R {
  static double sw(BuildContext context) => MediaQuery.sizeOf(context).width;
  static double sh(BuildContext context) => MediaQuery.sizeOf(context).height;

  static ScreenSize screenSize(BuildContext context) {
    final w = sw(context);
    if (w < 375) return ScreenSize.smallMobile;
    if (w < 600) return ScreenSize.mobile;
    if (w < 1024) return ScreenSize.tablet;
    if (w < 1440) return ScreenSize.desktop;
    return ScreenSize.largeDesktop;
  }

  static bool isSmallMobile(BuildContext context) => sw(context) < 375;
  static bool isMobile(BuildContext context) => sw(context) < 600;
  static bool isTablet(BuildContext context) => sw(context) >= 600;
  static bool isDesktop(BuildContext context) => sw(context) >= 1024;
  static bool isLargeDesktop(BuildContext context) => sw(context) >= 1440;
  static bool isWide(BuildContext context) => sw(context) >= 600;

  static double pad(BuildContext context, double phone, {double? tablet}) =>
      isTablet(context) ? (tablet ?? phone * 1.4) : phone;

  static double font(BuildContext context, double phone, {double? tablet}) =>
      isTablet(context) ? (tablet ?? phone * 1.1) : phone;

  static double icon(BuildContext context, double phone, {double? tablet}) =>
      isTablet(context) ? (tablet ?? phone * 1.15) : phone;

  /// Computes square flat tile columns from the actual available grid width so
  /// tiles remain compact (~88–128px) on every viewport from 320px to 1920px+.
  static int flatGridCols(double availableWidth) {
    if (availableWidth < 360) return 3;
    if (availableWidth < 480) return 3;
    if (availableWidth < 620) return 4;
    if (availableWidth < 860) return 5;
    if (availableWidth < 1100) return 6;
    if (availableWidth < 1340) return 7;
    return 8;
  }

  static int gridCols(BuildContext context) => flatGridCols(sw(context));

  /// Responsive column count for card grids (properties, tenants, payments, users).
  static int cardGridCols(double availableWidth) {
    if (availableWidth >= 1180) return 3;
    if (availableWidth >= 680) return 2;
    return 1;
  }

  static double maxWidth(BuildContext context) {
    final w = sw(context);
    if (w >= 1024) return 860;
    if (w >= 600) return 560;
    return w;
  }

  static double formMaxWidth(BuildContext context) {
    final w = sw(context);
    if (w >= 600) return 580;
    return w;
  }

  static double contentMaxWidth(BuildContext context) {
    final w = sw(context);
    if (w >= 1440) return 1260;
    if (w >= 1024) return 1120;
    if (w >= 600) return 820;
    return w;
  }

  static Widget constrain(
    BuildContext context, {
    required Widget child,
    double? maxWidth,
  }) {
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth ?? contentMaxWidth(context)),
        child: child,
      ),
    );
  }

  static double sheetHeight(BuildContext context) {
    final h = sh(context);
    if (isTablet(context)) return h * 0.72;
    return h * 0.85;
  }

  /// Presents [builder] as a modal bottom sheet on mobile (`< 600px`) and as a
  /// centered, bounded dialog on tablet/desktop (`>= 600px`).
  static Future<T?> showAdaptiveSheetOrDialog<T>(
    BuildContext context, {
    required WidgetBuilder builder,
    double maxDialogWidth = 540,
  }) {
    if (!isTablet(context)) {
      return showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        builder: (sheetCtx) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(sheetCtx).bottom,
          ),
          child: builder(sheetCtx),
        ),
      );
    }
    return showDialog<T>(
      context: context,
      builder: (dCtx) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
        ),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: maxDialogWidth,
            maxHeight: sh(dCtx) * 0.86,
          ),
          child: builder(dCtx),
        ),
      ),
    );
  }
}
