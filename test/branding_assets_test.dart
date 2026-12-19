import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flat_rent_manager/widgets/brand_logo.dart';

void main() {
  test('All required branding asset files exist on disk', () {
    const requiredAssets = [
      BrandAssets.original,
      BrandAssets.full,
      BrandAssets.light,
      BrandAssets.dark,
      BrandAssets.horizontal,
      BrandAssets.symbol,
      BrandAssets.symbolLight,
      BrandAssets.symbolDark,
      BrandAssets.appIcon,
      BrandAssets.appIconForeground,
      BrandAssets.splash,
      BrandAssets.receipt,
    ];
    for (final path in requiredAssets) {
      final f = File(path);
      expect(f.existsSync(), isTrue, reason: 'Missing asset: $path');
      expect(f.lengthSync(), greaterThan(500), reason: 'Asset too small: $path');
    }
  });

  testWidgets('BrandLogo renders all variants cleanly on light and dark themes', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        home: const Scaffold(
          body: Column(
            children: [
              BrandLogo(variant: BrandLogoVariant.full, width: 64, height: 64),
              BrandLogo(variant: BrandLogoVariant.light, width: 64, height: 64),
              BrandLogo(variant: BrandLogoVariant.horizontal, height: 32),
              BrandLogo(variant: BrandLogoVariant.symbol, width: 28, height: 28),
              BrandLogo(variant: BrandLogoVariant.splash, width: 64, height: 64),
              BrandLogo(variant: BrandLogoVariant.receipt, height: 32),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(BrandLogo), findsNWidgets(6));

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(
          body: Column(
            children: [
              BrandLogo(variant: BrandLogoVariant.dark, width: 64, height: 64),
              BrandLogo(variant: BrandLogoVariant.symbol, width: 28, height: 28),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(BrandLogo), findsNWidgets(2));
  });
}
