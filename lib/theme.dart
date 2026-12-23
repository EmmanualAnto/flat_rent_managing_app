import 'package:flutter/material.dart';

class AppTheme {
  static const String fontFamily = 'PlusJakartaSans';

  // Refined blue-violet & midnight indigo visual system.
  static const Color primary = Color(0xFF5748D8);
  static const Color primaryDark = Color(0xFF1E1B5E);
  static const Color primaryMid = Color(0xFF332D9B);
  static const Color primaryLight = Color(0xFF7265E6);
  static const Color lavender = Color(0xFFECEAFE);
  static const Color lavenderBorder = Color(0xFFD6D2FA);
  static const Color accent = Color(0xFF5748D8);

  // Layered neutral surfaces & ink hierarchy.
  static const Color surface = Color(0xFFF3F4FA);
  static const Color surfaceSubtle = Color(0xFFE9ECF6);
  static const Color inputFill = Color(0xFFF7F8FC);
  static const Color cardBg = Color(0xFFFFFFFF);
  static const Color textPrimary = Color(0xFF1E1E36);
  static const Color textSecondary = Color(0xFF626684);
  static const Color border = Color(0xFFE1E4F1);

  // Unified semantic status colours.
  static const Color occupied = Color(0xFF5748D8);
  static const Color vacant = Color(0xFF0E9F7E);
  static const Color success = Color(0xFF0E9F7E);
  static const Color warning = Color(0xFFD97706);
  static const Color danger = Color(0xFFE11D48);
  static const Color info = Color(0xFF2563EB);

  static const double radiusSm = 10;
  static const double radiusMd = 14;
  static const double radiusLg = 18;
  static const double radiusXl = 22;

  // Centralized spacing & control sizing tokens.
  static const double spaceXs = 4;
  static const double spaceSm = 8;
  static const double spaceMd = 12;
  static const double spaceLg = 16;
  static const double spaceXl = 24;
  static const double pagePadding = 16;
  static const double cardPadding = 16;
  static const double controlHeight = 42;
  static const double iconSm = 16;
  static const double iconMd = 18;
  static const double iconLg = 20;

  static TextStyle moneyStyle({
    double fontSize = 15,
    FontWeight fontWeight = FontWeight.w700,
    Color color = textPrimary,
  }) =>
      TextStyle(
        fontFamily: fontFamily,
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        letterSpacing: -0.3,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static TextStyle headingStyle({
    double fontSize = 20,
    FontWeight fontWeight = FontWeight.w700,
    Color color = textPrimary,
  }) =>
      TextStyle(
        fontFamily: fontFamily,
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        letterSpacing: -0.4,
      );

  static TextStyle pageTitleStyle({Color color = textPrimary}) => TextStyle(
        fontFamily: fontFamily,
        fontSize: 18.5,
        fontWeight: FontWeight.w700,
        color: color,
        letterSpacing: -0.35,
        height: 1.2,
      );

  static TextStyle sectionTitleStyle({Color color = textPrimary}) => TextStyle(
        fontFamily: fontFamily,
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: color,
        letterSpacing: -0.25,
      );

  static TextStyle cardTitleStyle({Color color = textPrimary}) => TextStyle(
        fontFamily: fontFamily,
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: color,
        letterSpacing: -0.2,
      );

  static TextStyle bodyStyle({
    double fontSize = 14,
    FontWeight fontWeight = FontWeight.w500,
    Color color = textPrimary,
  }) =>
      TextStyle(
        fontFamily: fontFamily,
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
      );

  static TextStyle secondaryStyle({
    double fontSize = 12.5,
    FontWeight fontWeight = FontWeight.w500,
    Color color = textSecondary,
  }) =>
      TextStyle(
        fontFamily: fontFamily,
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
      );

  static TextStyle labelStyle({
    double fontSize = 12.5,
    FontWeight fontWeight = FontWeight.w600,
    Color color = primaryDark,
  }) =>
      TextStyle(
        fontFamily: fontFamily,
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
      );

  static TextStyle captionStyle({
    double fontSize = 11.5,
    FontWeight fontWeight = FontWeight.w600,
    Color color = textSecondary,
  }) =>
      TextStyle(
        fontFamily: fontFamily,
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
      );

  static TextStyle inputStyle({Color color = textPrimary}) => TextStyle(
        fontFamily: fontFamily,
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
        color: color,
      );

  static TextStyle buttonStyle({
    double fontSize = 14,
    FontWeight fontWeight = FontWeight.w600,
    Color? color,
  }) =>
      TextStyle(
        fontFamily: fontFamily,
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        letterSpacing: -0.1,
      );

  static ThemeData get theme => ThemeData(
        useMaterial3: true,
        fontFamily: fontFamily,
        colorScheme: ColorScheme.fromSeed(
          seedColor: primary,
          primary: primary,
          secondary: primaryDark,
          surface: surface,
          error: danger,
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: surface,
        scrollbarTheme: ScrollbarThemeData(
          thumbVisibility: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.hovered) ||
                states.contains(WidgetState.dragged),
          ),
          thickness: const WidgetStatePropertyAll(6),
          radius: const Radius.circular(99),
          thumbColor: WidgetStatePropertyAll(
            primaryDark.withValues(alpha: 0.25),
          ),
        ),
        pageTransitionsTheme: const PageTransitionsTheme(
          builders: {
            TargetPlatform.android: CupertinoPageTransitionsBuilder(),
            TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
            TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
            TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
            TargetPlatform.linux: FadeUpwardsPageTransitionsBuilder(),
          },
        ),
        appBarTheme: const AppBarTheme(
          centerTitle: false,
          elevation: 0,
          scrolledUnderElevation: 0,
          toolbarHeight: 52,
          backgroundColor: cardBg,
          foregroundColor: textPrimary,
          surfaceTintColor: Colors.transparent,
          shadowColor: Colors.transparent,
          titleTextStyle: TextStyle(
            fontFamily: fontFamily,
            fontSize: 18.5,
            fontWeight: FontWeight.w700,
            color: textPrimary,
            letterSpacing: -0.35,
            height: 1.2,
          ),
          iconTheme: IconThemeData(color: textPrimary, size: 20),
          actionsIconTheme: IconThemeData(color: textPrimary, size: 20),
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          color: cardBg,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusLg),
            side: const BorderSide(color: border),
          ),
          margin: const EdgeInsets.only(bottom: 12),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            elevation: 0,
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(radiusMd),
            ),
            backgroundColor: primary,
            foregroundColor: Colors.white,
            textStyle: const TextStyle(
              fontFamily: fontFamily,
              fontSize: 15,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.1,
            ),
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(radiusMd),
            ),
            backgroundColor: primary,
            foregroundColor: Colors.white,
            textStyle: const TextStyle(
              fontFamily: fontFamily,
              fontSize: 15,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.1,
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(radiusMd),
            ),
            side: const BorderSide(color: border),
            backgroundColor: cardBg,
            foregroundColor: primaryDark,
            textStyle: const TextStyle(
              fontFamily: fontFamily,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            minimumSize: const Size(48, 44),
            foregroundColor: primary,
            textStyle: const TextStyle(
              fontFamily: fontFamily,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        floatingActionButtonTheme: const FloatingActionButtonThemeData(
          elevation: 2,
          hoverElevation: 4,
          focusElevation: 4,
          highlightElevation: 1,
          backgroundColor: primary,
          foregroundColor: Colors.white,
          shape: StadiumBorder(),
          extendedPadding: EdgeInsets.symmetric(horizontal: 18),
          extendedIconLabelSpacing: 8,
          extendedSizeConstraints: BoxConstraints(minHeight: 48, maxHeight: 48),
          extendedTextStyle: TextStyle(
            fontFamily: fontFamily,
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.1,
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: inputFill,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radiusMd),
            borderSide: const BorderSide(color: border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radiusMd),
            borderSide: const BorderSide(color: border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radiusMd),
            borderSide: const BorderSide(color: primary, width: 1.8),
          ),
          errorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radiusMd),
            borderSide: const BorderSide(color: danger),
          ),
          focusedErrorBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(radiusMd),
            borderSide: const BorderSide(color: danger, width: 1.6),
          ),
          prefixIconColor: textSecondary,
          labelStyle: const TextStyle(
            fontFamily: fontFamily,
            color: textSecondary,
            fontSize: 14,
            fontWeight: FontWeight.w500,
          ),
          hintStyle: TextStyle(
            fontFamily: fontFamily,
            color: textSecondary.withValues(alpha: 0.7),
            fontSize: 14,
          ),
        ),
        chipTheme: ChipThemeData(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusSm)),
          side: const BorderSide(color: border),
          backgroundColor: cardBg,
          selectedColor: lavender,
          checkmarkColor: primary,
          labelStyle: const TextStyle(
            fontFamily: fontFamily,
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: textPrimary,
          ),
          secondaryLabelStyle: const TextStyle(
            fontFamily: fontFamily,
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: primaryDark,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: cardBg,
          surfaceTintColor: Colors.transparent,
          indicatorColor: lavender,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          height: 70,
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return const TextStyle(
                fontFamily: fontFamily,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: primary,
              );
            }
            return const TextStyle(
              fontFamily: fontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: textSecondary,
            );
          }),
          iconTheme: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return const IconThemeData(color: primary, size: 24);
            }
            return const IconThemeData(color: textSecondary, size: 22);
          }),
        ),
        navigationRailTheme: NavigationRailThemeData(
          backgroundColor: cardBg,
          indicatorColor: lavender,
          selectedIconTheme: const IconThemeData(color: primary, size: 24),
          unselectedIconTheme: const IconThemeData(color: textSecondary, size: 22),
          selectedLabelTextStyle: const TextStyle(
            fontFamily: fontFamily,
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: primary,
          ),
          unselectedLabelTextStyle: const TextStyle(
            fontFamily: fontFamily,
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: textSecondary,
          ),
        ),
        dialogTheme: DialogThemeData(
          backgroundColor: cardBg,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusLg),
            side: const BorderSide(color: border),
          ),
          titleTextStyle: const TextStyle(
            fontFamily: fontFamily,
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: textPrimary,
            letterSpacing: -0.3,
          ),
        ),
        bottomSheetTheme: const BottomSheetThemeData(
          backgroundColor: cardBg,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(radiusXl)),
          ),
        ),
        popupMenuTheme: PopupMenuThemeData(
          color: cardBg,
          surfaceTintColor: Colors.transparent,
          elevation: 3,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMd),
            side: const BorderSide(color: border),
          ),
          textStyle: const TextStyle(
            fontFamily: fontFamily,
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            color: textPrimary,
          ),
        ),
        listTileTheme: const ListTileThemeData(
          iconColor: textSecondary,
          titleTextStyle: TextStyle(
            fontFamily: fontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: textPrimary,
          ),
          subtitleTextStyle: TextStyle(
            fontFamily: fontFamily,
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: textSecondary,
          ),
        ),
        snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          backgroundColor: primaryDark,
          contentTextStyle: const TextStyle(
            fontFamily: fontFamily,
            color: Colors.white,
            fontWeight: FontWeight.w600,
            fontSize: 14,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMd),
          ),
        ),
        dividerTheme: const DividerThemeData(color: border, thickness: 1, space: 1),
        textTheme: const TextTheme(
          headlineLarge: TextStyle(
            fontFamily: fontFamily,
            fontSize: 26,
            fontWeight: FontWeight.w800,
            color: textPrimary,
            letterSpacing: -0.6,
          ),
          headlineMedium: TextStyle(
            fontFamily: fontFamily,
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: textPrimary,
            letterSpacing: -0.45,
          ),
          headlineSmall: TextStyle(
            fontFamily: fontFamily,
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: textPrimary,
            letterSpacing: -0.25,
          ),
          titleLarge: TextStyle(
            fontFamily: fontFamily,
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: textPrimary,
            letterSpacing: -0.2,
          ),
          titleMedium: TextStyle(
            fontFamily: fontFamily,
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: textPrimary,
          ),
          bodyLarge: TextStyle(
            fontFamily: fontFamily,
            fontSize: 15,
            color: textPrimary,
          ),
          bodyMedium: TextStyle(
            fontFamily: fontFamily,
            fontSize: 14,
            color: textSecondary,
          ),
          labelLarge: TextStyle(
            fontFamily: fontFamily,
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: textSecondary,
          ),
        ),
      );

  static BoxDecoration heroDecoration({double radius = radiusXl}) => BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [primaryDark, primaryMid],
        ),
        borderRadius: BorderRadius.circular(radius),
        boxShadow: [
          BoxShadow(
            color: primaryDark.withValues(alpha: 0.18),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      );

  static BoxDecoration cardDecoration({
    double radius = radiusLg,
    Color color = cardBg,
    Color borderColor = border,
  }) =>
      BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor),
        boxShadow: [
          BoxShadow(
            color: primaryDark.withValues(alpha: 0.045),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      );

  static BoxDecoration insetDecoration({
    double radius = radiusMd,
    Color color = surface,
    Color borderColor = border,
  }) =>
      BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor),
      );

  static BoxDecoration statCard(Color color) => BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(radiusLg),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      );

  static BoxDecoration actionBtn(Color color) => BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(radiusMd),
        border: Border.all(color: color.withValues(alpha: 0.24)),
      );

  static Widget iconBadge(
    IconData icon, {
    Color color = primary,
    Color background = lavender,
    double size = 42,
    double iconSize = 20,
    double radius = 12,
  }) =>
      Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(radius),
        ),
        child: Icon(icon, color: color, size: iconSize),
      );

  static Widget sheetHandle() => Center(
        child: Container(
          width: 44,
          height: 4,
          margin: const EdgeInsets.only(bottom: 16),
          decoration: BoxDecoration(
            color: border,
            borderRadius: BorderRadius.circular(99),
          ),
        ),
      );

  static Widget statusChip(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.11),
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: color.withValues(alpha: 0.24)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: fontFamily,
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: color,
            letterSpacing: 0.1,
          ),
        ),
      );

  static Widget sectionHeader(
    String title, {
    Widget? trailing,
    IconData? icon,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          children: [
            if (icon != null) ...[
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: lavender,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 16, color: primary),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Text(
                title,
                style: const TextStyle(
                  fontFamily: fontFamily,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: textPrimary,
                  letterSpacing: -0.25,
                ),
              ),
            ),
            ?trailing,
          ],
        ),
      );

  static Widget emptyStateCard({
    required IconData icon,
    required String title,
    required String subtitle,
  }) =>
      Container(
        decoration: cardDecoration(radius: radiusLg),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            iconBadge(icon, size: 60, iconSize: 28, radius: 18),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: fontFamily,
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: textPrimary,
                letterSpacing: -0.25,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: fontFamily,
                fontSize: 13.5,
                color: textSecondary,
              ),
            ),
          ],
        ),
      );
}
