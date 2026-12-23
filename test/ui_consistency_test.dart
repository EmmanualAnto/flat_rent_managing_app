import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/payments_screen.dart';
import 'package:flat_rent_manager/screens/reports_screen.dart';
import 'package:flat_rent_manager/screens/tenants_screen.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/theme.dart';
import 'package:flat_rent_manager/widgets/app_search_field.dart';

Widget _wrap(
  AppProvider app,
  AuthProvider auth,
  Widget child, {
  double textScale = 1.0,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AuthProvider>.value(value: auth),
      ChangeNotifierProvider<AppProvider>.value(value: app),
    ],
    child: MaterialApp(
      theme: AppTheme.theme,
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: inner ?? const SizedBox.shrink(),
      ),
      home: child,
    ),
  );
}

Future<void> _pumpBounded(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
}

void main() {
  late AppProvider app;
  late AuthProvider auth;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(EnvironmentConfig.resolve(appEnv: 'demo'));
    final store = DataStore();
    store.activateForUser('1', 'admin');
    await store.clearAllForCurrentUser();
    await store.resetDemoUsers();

    auth = AuthProvider();
    await auth.restore();
    app = AppProvider();
    await app.bindSession('${auth.user!['id']}');
    await app.flushPersistence();
  });

  tearDown(() async {
    await app.flushPersistence();
    app.dispose();
    auth.dispose();
    AppConfig.setOverrideForTesting(null);
  });

  test('AppTheme typography helpers all use PlusJakartaSans consistently', () {
    final styles = [
      AppTheme.pageTitleStyle(),
      AppTheme.sectionTitleStyle(),
      AppTheme.cardTitleStyle(),
      AppTheme.bodyStyle(),
      AppTheme.secondaryStyle(),
      AppTheme.labelStyle(),
      AppTheme.captionStyle(),
      AppTheme.inputStyle(),
      AppTheme.buttonStyle(),
      AppTheme.headingStyle(),
      AppTheme.moneyStyle(),
    ];
    for (final s in styles) {
      expect(s.fontFamily, AppTheme.fontFamily);
    }
  });

  testWidgets('PaymentsScreen and TenantsScreen share identical search, sort, and filter control heights',
      (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;

    // PaymentsScreen
    await tester.pumpWidget(_wrap(app, auth, const PaymentsScreen()));
    await _pumpBounded(tester);

    final paySearchSize = tester.getSize(find.byType(AppSearchField));
    final payFilterSize = tester.getSize(find.byType(AppFilterButton));
    expect(paySearchSize.height, greaterThanOrEqualTo(AppTheme.controlHeight));
    expect(payFilterSize.height, greaterThanOrEqualTo(AppTheme.controlHeight));
    expect((paySearchSize.height - payFilterSize.height).abs(), lessThanOrEqualTo(2.0));

    // TenantsScreen
    await tester.pumpWidget(_wrap(app, auth, const TenantsScreen()));
    await _pumpBounded(tester);

    final tenSearchSize = tester.getSize(find.byType(AppSearchField));
    final tenFilterSize = tester.getSize(find.byType(AppFilterButton));
    expect(tenSearchSize.height, greaterThanOrEqualTo(AppTheme.controlHeight));
    expect(tenFilterSize.height, greaterThanOrEqualTo(AppTheme.controlHeight));
    expect((tenSearchSize.height - tenFilterSize.height).abs(), lessThanOrEqualTo(2.0));
    expect((paySearchSize.height - tenSearchSize.height).abs(), lessThanOrEqualTo(1.0));
  });

  testWidgets('ReportsScreen uses unified AppFilterButton and AppSearchField in filter panel',
      (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;

    await tester.pumpWidget(_wrap(app, auth, const ReportsScreen()));
    await _pumpBounded(tester);

    final filterBtn = find.byType(AppFilterButton);
    expect(filterBtn, findsOneWidget);
    expect(
      tester.getSize(filterBtn).height,
      greaterThanOrEqualTo(AppTheme.controlHeight),
    );

    await tester.tap(filterBtn);
    await _pumpBounded(tester);
    expect(find.byType(AppSearchField), findsOneWidget);
  });

  testWidgets('AppSearchField clear button works and scales without overflow at 320px and 1.35x text',
      (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;

    final errors = <FlutterErrorDetails>[];
    final prevHandler = FlutterError.onError;
    FlutterError.onError = (d) => errors.add(d);
    addTearDown(() => FlutterError.onError = prevHandler);

    await tester.pumpWidget(
      _wrap(app, auth, const TenantsScreen(), textScale: 1.35),
    );
    await _pumpBounded(tester);

    await tester.enterText(find.byType(AppSearchField), 'Aarav');
    await _pumpBounded(tester);
    expect(find.byTooltip('Clear search'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear search'));
    await _pumpBounded(tester);
    expect(find.byTooltip('Clear search'), findsNothing);
    expect(errors, isEmpty);
  });
}
