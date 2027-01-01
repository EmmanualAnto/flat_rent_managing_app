import 'package:flutter/material.dart';

/// Centralized local branding asset paths for Flat Rent Manager.
class BrandAssets {
  BrandAssets._();

  static const String original = 'assets/branding/flat_rent_manager_logo.png';
  static const String full = 'assets/branding/logo_full.png';
  static const String light = 'assets/branding/logo_light.png';
  static const String dark = 'assets/branding/logo_dark.png';
  static const String horizontal = 'assets/branding/logo_horizontal.png';
  static const String symbol = 'assets/branding/logo_symbol.png';
  static const String symbolLight = 'assets/branding/logo_symbol_light.png';
  static const String symbolDark = 'assets/branding/logo_symbol_dark.png';
  static const String appIcon = 'assets/branding/app_icon.png';
  static const String appIconForeground = 'assets/branding/app_icon_foreground.png';
  static const String splash = 'assets/branding/splash_logo.png';
  static const String receipt = 'assets/branding/receipt_logo.png';

  static const Color brandBlueViolet = Color(0xFF4F46C1);

  /// Pre-caches the startup brand logos (`logo_dark.png` for LoginScreen and
  /// `logo_symbol_light.png` for HomeScreen/rail) into Flutter's [ImageCache]
  /// during splash playback so the very first visible frame renders completely
  /// with zero delayed logo pop-in.
  static Future<void> precacheStartupLogos(BuildContext context) async {
    Future<void> safeCache(String asset) async {
      try {
        await precacheImage(AssetImage(asset), context);
      } catch (_) {}
    }

    await Future.wait<void>([
      safeCache(dark),
      safeCache(symbolLight),
    ]);
  }
}

enum BrandLogoVariant {
  full,
  light,
  dark,
  horizontal,
  symbol,
  symbolLight,
  symbolDark,
  splash,
  receipt,
}

/// Reusable bundled logo widget with automatic light/dark selection and crisp
/// local rendering (no network dependency).
class BrandLogo extends StatelessWidget {
  final BrandLogoVariant variant;
  final double? width;
  final double? height;
  final BoxFit fit;
  final bool? onDark;
  final String semanticLabel;

  const BrandLogo({
    super.key,
    this.variant = BrandLogoVariant.full,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.onDark,
    this.semanticLabel = 'Flat Rent Manager',
  });

  String _resolveAsset(BuildContext context) {
    final isDarkSurface =
        onDark ?? (Theme.of(context).brightness == Brightness.dark);
    switch (variant) {
      case BrandLogoVariant.full:
        return BrandAssets.full;
      case BrandLogoVariant.light:
        return isDarkSurface ? BrandAssets.dark : BrandAssets.light;
      case BrandLogoVariant.dark:
        return isDarkSurface ? BrandAssets.dark : BrandAssets.light;
      case BrandLogoVariant.horizontal:
        return BrandAssets.horizontal;
      case BrandLogoVariant.symbol:
        return isDarkSurface ? BrandAssets.symbolDark : BrandAssets.symbolLight;
      case BrandLogoVariant.symbolLight:
        return BrandAssets.symbolLight;
      case BrandLogoVariant.symbolDark:
        return BrandAssets.symbolDark;
      case BrandLogoVariant.splash:
        return BrandAssets.splash;
      case BrandLogoVariant.receipt:
        return BrandAssets.receipt;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      _resolveAsset(context),
      width: width,
      height: height,
      fit: fit,
      gaplessPlayback: true,
      filterQuality: FilterQuality.high,
      semanticLabel: semanticLabel,
    );
  }
}
