import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/models/flat_model.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/building_details_screen.dart';
import 'package:flat_rent_manager/screens/collect_rent_screen.dart';
import 'package:flat_rent_manager/screens/home_screen.dart';
import 'package:flat_rent_manager/screens/move_in_screen.dart';
import 'package:flat_rent_manager/screens/move_out_screen.dart';
import 'package:flat_rent_manager/screens/payments_screen.dart';
import 'package:flat_rent_manager/screens/reports_screen.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/theme.dart';
import 'package:flat_rent_manager/widgets/app_loading.dart';
import 'package:flat_rent_manager/widgets/brand_logo.dart';
import 'package:flat_rent_manager/widgets/loading_button.dart';
import 'package:flat_rent_manager/widgets/screen_skeletons.dart';

class _ControlledAppProvider extends AppProvider {
  bool fakeLoading = false;
  bool fakeRefreshing = false;
  String? fakeError;
  List<Building> fakeBuildings = const [];
  List<Flat> fakeFlats = const [];
  int fakeWriteVersion = 0;
  int loadAllCalls = 0;

  @override
  bool get loading => fakeLoading;

  @override
  bool get refreshing => fakeRefreshing;

  @override
  String? get error => fakeError;

  @override
  List<Building> get buildings => fakeBuildings;

  @override
  List<Flat> get flats => fakeFlats;

  @override
  int get writeVersion => fakeWriteVersion;

  @override
  int get totalBuildings => fakeBuildings.length;

  @override
  Future<void> loadAll() async {
    loadAllCalls++;
  }

  void notify() => notifyListeners();
}

Widget _wrap(Widget child, {double textScale = 1.0}) {
  return MaterialApp(
    theme: AppTheme.theme,
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
      ),
      child: inner ?? const SizedBox.shrink(),
    ),
    home: child,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(EnvironmentConfig.resolve(appEnv: 'demo'));
  });

  tearDown(() {
    AppShimmer.animateInTestsOverride = null;
    AppConfig.setOverrideForTesting(null);
  });

  testWidgets('LoadingButton shows action-specific label, prevents duplicate taps, keeps dimensions, and resets on completion', (tester) async {
    final completer = Completer<void>();
    int calls = 0;

    await tester.pumpWidget(
      _wrap(
        Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: LoadingButton(
              label: 'Record Payment',
              loadingLabel: 'Recording payment...',
              icon: Icons.check_circle_outline,
              onPressed: () {
                calls++;
                return completer.future;
              },
            ),
          ),
        ),
      ),
    );

    final idleSize = tester.getSize(find.byType(LoadingButton));
    expect(find.text('Record Payment'), findsOneWidget);

    await tester.tap(find.byType(LoadingButton));
    await tester.pump();

    expect(calls, 1);
    expect(find.text('Recording payment...'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(tester.getSize(find.byType(LoadingButton)), idleSize);

    // Repeated tap while busy must be ignored.
    await tester.tap(find.byType(LoadingButton), warnIfMissed: false);
    await tester.pump();
    expect(calls, 1);

    completer.complete();
    await tester.pumpAndSettle();

    expect(find.text('Record Payment'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.getSize(find.byType(LoadingButton)), idleSize);
  });

  testWidgets('LoadingButton clears loading state on failure so the user can retry', (tester) async {
    int attempts = 0;
    bool shouldFail = true;

    await tester.pumpWidget(
      _wrap(
        Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: LoadingButton(
              label: 'Save',
              loadingLabel: 'Saving...',
              onPressed: () async {
                attempts++;
                await Future<void>.delayed(Duration.zero);
                if (shouldFail) throw StateError('network failed');
              },
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(LoadingButton));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isA<StateError>());
    expect(attempts, 1);
    expect(find.text('Save'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    shouldFail = false;
    await tester.tap(find.byType(LoadingButton));
    await tester.pumpAndSettle();

    expect(attempts, 2);
    expect(find.text('Save'), findsOneWidget);
  });

  testWidgets('StartupLoadingScreen renders branded splash and settles without hanging', (tester) async {
    await tester.pumpWidget(_wrap(const StartupLoadingScreen()));
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 2),
    );

    expect(find.byType(BrandLogo), findsOneWidget);
    expect(find.bySemanticsLabel('Flat Rent Manager'), findsOneWidget);
    expect(find.text('Preparing your workspace...'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });

  testWidgets('Screen skeletons render cleanly across narrow widths with enlarged text and do not hang pumpAndSettle', (tester) async {
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final width in const [320.0, 360.0, 390.0, 430.0]) {
      tester.view.physicalSize = Size(width, 760);
      tester.view.devicePixelRatio = 1.0;

      for (final skeleton in const [
        Scaffold(body: HomeDashboardSkeleton()),
        Scaffold(body: PropertiesSkeleton()),
        Scaffold(body: TenantsSkeleton()),
        Scaffold(body: TenantDetailsSkeleton()),
        Scaffold(body: PaymentsSkeleton()),
        Scaffold(body: ReportsSkeleton()),
        Scaffold(body: UsersSkeleton()),
      ]) {
        await tester.pumpWidget(_wrap(skeleton, textScale: 1.3));
        await tester.pumpAndSettle(
          const Duration(milliseconds: 100),
          EnginePhase.sendSemanticsUpdate,
          const Duration(seconds: 2),
        );
      }
    }

    // Verify HomeDashboardSkeleton retains square placeholder tiles.
    await tester.pumpWidget(_wrap(const Scaffold(body: HomeDashboardSkeleton())));
    await tester.pumpAndSettle();
    expect(find.byType(GridView), findsNWidgets(2));
  });

  testWidgets('AppShimmer animates smoothly when enabled and disposes cleanly', (tester) async {
    AppShimmer.animateInTestsOverride = true;
    await tester.pumpWidget(
      _wrap(
        const Scaffold(
          body: AppShimmer(
            child: SkeletonBox(width: 120, height: 24),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.descendant(
        of: find.byType(AppShimmer),
        matching: find.byType(FadeTransition),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AppShimmer),
        matching: find.byType(Opacity),
      ),
      findsNothing,
    );

    await tester.pumpWidget(_wrap(const Scaffold(body: SizedBox.shrink())));
    await tester.pump();
  });

  testWidgets('HomeScreen shows skeleton during initial load, error recovery on empty failure, and retains content on background refresh', (tester) async {
    final fakeApp = _ControlledAppProvider()..fakeLoading = true;
    final auth = AuthProvider();
    addTearDown(fakeApp.dispose);
    addTearDown(auth.dispose);

    Widget buildHome() => MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ChangeNotifierProvider<AppProvider>.value(value: fakeApp),
          ],
          child: MaterialApp(theme: AppTheme.theme, home: const HomeScreen()),
        );

    await tester.pumpWidget(buildHome());
    await tester.pumpAndSettle();
    expect(find.byType(HomeDashboardSkeleton), findsOneWidget);

    // Transition to error state with no cached buildings -> shows Retry UI.
    fakeApp.fakeLoading = false;
    fakeApp.fakeError = 'Network unreachable';
    fakeApp.notify();
    await tester.pumpAndSettle();

    expect(find.byType(ScreenErrorState), findsOneWidget);
    expect(find.text('Network unreachable'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(fakeApp.loadAllCalls, 1);

    // Transition to populated state while refreshing -> keeps buildings visible.
    fakeApp.fakeError = null;
    fakeApp.fakeRefreshing = true;
    fakeApp.fakeBuildings = [Building(id: 1, buildingName: 'Sunrise Residency')];
    fakeApp.notify();
    await tester.pumpAndSettle();

    expect(find.byType(HomeDashboardSkeleton), findsNothing);
    expect(find.text('Sunrise Residency'), findsOneWidget);
  });

  testWidgets('CollectRentScreen records payment once, opens receipt without assertions, and shows record in PaymentsScreen', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = DataStore();
    store.activateForUser('1', 'admin');
    await store.clearAllForCurrentUser();
    await store.resetDemoUsers();

    final auth = AuthProvider();
    await auth.restore();
    final app = _CountingPaymentAppProvider();
    await app.bindSession('${auth.user!['id']}');
    await app.flushPersistence();
    addTearDown(() async {
      await app.flushPersistence();
      app.dispose();
      auth.dispose();
    });

    final initialCount = app.payments.length;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<AppProvider>.value(value: app),
        ],
        child: MaterialApp(
          theme: AppTheme.theme,
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.push(
                    ctx,
                    MaterialPageRoute(
                      builder: (_) => const CollectRentScreen(leaseId: 1),
                    ),
                  ),
                  child: const Text('Open Collect'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Collect'));
    await tester.pumpAndSettle();

    // Verify partial + discount workflow calculation (18500 - 1500 = 17000 payable, 12000 paid -> 5000 balance).
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), '12000');
    await tester.enterText(fields.at(1), '1500');
    await tester.pump();

    expect(find.text('₹17000'), findsWidgets);
    expect(find.text('₹5000'), findsWidgets);

    final recordBtn = find.widgetWithText(LoadingButton, 'Record Payment');
    await tester.scrollUntilVisible(
      recordBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    // Tap Record Payment, verify immediate loading label, tap again while busy
    // (must be ignored), then let DataStore persistence complete cleanly.
    await tester.tap(recordBtn);
    await tester.pump();
    expect(find.text('Recording payment...'), findsOneWidget);

    await tester.tap(find.byType(LoadingButton), warnIfMissed: false);
    await tester.pump();
    app.addPaymentGate.complete();
    await tester.pump();
    await tester.runAsync(() => app.flushPersistence());
    await tester.pumpAndSettle();

    // Payment was saved exactly once and receipt dialog opened cleanly without assertions.
    expect(app.payments.length, initialCount + 1);
    final recorded = app.payments.last;
    expect(recorded.amountPaid, 12000);
    expect(recorded.discount, 1500);
    expect(recorded.amount, 17000);
    expect(recorded.balance, 5000);
    expect(recorded.status, 'partial');

    expect(find.text('Payment Receipt'), findsOneWidget);
    expect(find.text('RENT RECEIPT'), findsOneWidget);
    expect(find.text('PARTIAL'), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    expect(find.text('Open Collect'), findsOneWidget);

    // Verify the new payment appears in PaymentsScreen with accurate metadata.
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<AppProvider>.value(value: app),
        ],
        child: MaterialApp(theme: AppTheme.theme, home: const PaymentsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(find.text('₹12000'),150,scrollable:find.byWidgetPredicate((w)=>w is Scrollable && w.axisDirection==AxisDirection.down).last);
    await tester.pumpAndSettle();
    expect(find.text('₹12000'), findsOneWidget);
    expect(find.text('Discount ₹1500'), findsOneWidget);
    expect(find.text('Entry Bal ₹5000'), findsOneWidget);
  });

  testWidgets('CollectRentScreen isolates payment persistence when addPayment succeeds before UI return and supports full payment', (tester) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = DataStore();
    store.activateForUser('1', 'admin');
    await store.clearAllForCurrentUser();
    await store.resetDemoUsers();

    final auth = AuthProvider();
    await auth.restore();
    final app = _CountingPaymentAppProvider();
    await app.bindSession('${auth.user!['id']}');
    await app.flushPersistence();
    addTearDown(() async {
      await app.flushPersistence();
      app.dispose();
      auth.dispose();
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<AppProvider>.value(value: app),
        ],
        child: MaterialApp(
          theme: AppTheme.theme,
          home: const CollectRentScreen(leaseId: 2),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final recordBtn = find.widgetWithText(LoadingButton, 'Record Payment');
    await tester.scrollUntilVisible(
      recordBtn,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    // Tap twice rapidly on full payment (flat 2 rent = 16500).
    await tester.tap(recordBtn);
    await tester.pump();
    await tester.tap(find.byType(LoadingButton), warnIfMissed: false);
    await tester.pump();

    app.addPaymentGate.complete();
    await tester.pump();
    await tester.runAsync(() => app.flushPersistence());
    await tester.pumpAndSettle();

    expect(app.addPaymentCalls, 1);
    expect(app.payments.last.amountPaid, 16500);
    expect(app.payments.last.status, 'paid');
    expect(find.text('PAID'), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });

  testWidgets('ReportsScreen shows skeleton instead of empty-state flash during initial load and handles retry and genuine empty state',
      (tester) async {
    final fakeApp = _ControlledAppProvider()..fakeLoading = true;
    final auth = AuthProvider();
    addTearDown(() {
      fakeApp.dispose();
      auth.dispose();
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<AppProvider>.value(value: fakeApp),
        ],
        child: MaterialApp(theme: AppTheme.theme, home: const ReportsScreen()),
      ),
    );
    // Inspect first frame immediately (before any post-frame callbacks complete).
    expect(find.byType(ReportsSkeleton), findsOneWidget);
    expect(find.text('No rent records found for selected month'), findsNothing);
    expect(find.byTooltip('Export Report'), findsNothing);

    await tester.pump();
    expect(find.byType(ReportsSkeleton), findsOneWidget);
    expect(find.text('No rent records found for selected month'), findsNothing);

    // Initial load failure shows ScreenErrorState with Retry.
    fakeApp.fakeLoading = false;
    fakeApp.fakeError = 'Network unreachable';
    fakeApp.notify();
    await tester.pump();
    await tester.pump();
    expect(find.byType(ScreenErrorState), findsOneWidget);
    expect(find.text('No rent records found for selected month'), findsNothing);

    await tester.tap(find.text('Retry'));
    expect(fakeApp.loadAllCalls, 1);

    // Genuinely empty completion shows empty state only after loading finishes.
    fakeApp.fakeError = null;
    fakeApp.fakeWriteVersion++;
    fakeApp.notify();
    await tester.pump();
    await tester.pump();
    expect(find.text('No rent records found for selected month'), findsOneWidget);
  });

  testWidgets('ReportsScreen computes synchronously on first frame when AppProvider already has data',
      (tester) async {
    final store = DataStore();
    store.activateForUser('1', 'admin');
    await store.clearAllForCurrentUser();
    await store.resetDemoUsers();

    final auth = AuthProvider();
    await auth.restore();
    final app = AppProvider();
    await app.bindSession('${auth.user!['id']}');
    await app.flushPersistence();
    addTearDown(() async {
      await app.flushPersistence();
      app.dispose();
      auth.dispose();
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<AppProvider>.value(value: app),
        ],
        child: MaterialApp(theme: AppTheme.theme, home: const ReportsScreen()),
      ),
    );
    // First frame already shows report data with zero flash of empty state or skeleton.
    expect(find.text('No rent records found for selected month'), findsNothing);
    expect(find.byType(ReportsSkeleton), findsNothing);
    expect(find.textContaining('A-101'), findsWidgets);
  });

  testWidgets('BuildingDetails, CollectRent, MoveIn, and MoveOut do not flash empty states while AppProvider is loading',
      (tester) async {
    final fakeApp = _ControlledAppProvider()..fakeLoading = true;
    final auth = AuthProvider();
    addTearDown(() {
      fakeApp.dispose();
      auth.dispose();
    });

    for (final screen in [
      BuildingDetailsScreen(building: Building(id: 1, buildingName: 'Sunrise')),
      const CollectRentScreen(),
      const MoveInScreen(),
      const MoveOutScreen(),
    ]) {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ChangeNotifierProvider<AppProvider>.value(value: fakeApp),
          ],
          child: MaterialApp(theme: AppTheme.theme, home: screen),
        ),
      );
      expect(find.text('No flats in this building yet'), findsNothing);
      expect(
        find.text('No occupied flats available. Move a tenant into a vacant flat first.'),
        findsNothing,
      );
      expect(find.byType(InlineLoadingPill), findsOneWidget);
    }
  });

  testWidgets('CollectRentScreen clears "Recording payment..." before showing receipt and never shows receipt on failed save',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = DataStore();
    store.activateForUser('1', 'admin');
    await store.clearAllForCurrentUser();
    await store.resetDemoUsers();

    final auth = AuthProvider();
    await auth.restore();
    final app = _CountingPaymentAppProvider()..shouldFailNext = true;
    await app.bindSession('${auth.user!['id']}');
    await app.flushPersistence();
    addTearDown(() async {
      await app.flushPersistence();
      app.dispose();
      auth.dispose();
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<AppProvider>.value(value: app),
        ],
        child: MaterialApp(
          theme: AppTheme.theme,
          home: const CollectRentScreen(leaseId: 2),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final recordBtn = find.widgetWithText(LoadingButton, 'Record Payment');
    await tester.ensureVisible(recordBtn);

    // 1. Failed save: loading appears during pending save, then clears with error & NO receipt.
    await tester.tap(recordBtn);
    await tester.pump();
    expect(find.text('Recording payment...'), findsOneWidget);
    expect(find.text('Payment Receipt'), findsNothing);

    app.addPaymentGate.complete();
    await tester.pumpAndSettle();

    expect(find.text('Payment Receipt'), findsNothing);
    expect(find.text('Recording payment...'), findsNothing);
    expect(find.text('Record Payment'), findsOneWidget);
    expect(find.text('Could not record payment — please try again'), findsOneWidget);

    // 2. Retry succeeds: loading clears BEFORE receipt appears, background button shows "Payment Recorded".
    app.shouldFailNext = false;
    app.addPaymentGate = Completer<void>();

    await tester.pump(const Duration(seconds:5));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(LoadingButton, 'Record Payment'));
    await tester.pump();
    expect(find.text('Recording payment...'), findsOneWidget);
    expect(find.text('Payment Receipt'), findsNothing);

    // Duplicate tap while persisting must be ignored.
    await tester.tap(find.byType(LoadingButton), warnIfMissed: false);
    await tester.pump();

    app.addPaymentGate.complete();
    await tester.pump();
    await tester.runAsync(() => app.flushPersistence());
    await tester.pumpAndSettle();

    expect(app.addPaymentCalls, 2); // 1 failed + 1 retry
    expect(find.text('Payment Receipt'), findsOneWidget);
    expect(find.text('Recording payment...'), findsNothing);
    expect(find.text('Payment Recorded'), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
  });
}

class _CountingPaymentAppProvider extends AppProvider {
  int addPaymentCalls = 0;
  bool shouldFailNext = false;
  Completer<void> addPaymentGate = Completer<void>();

  @override
  Future<RentPayment> addPayment(RentPayment p) async {
    addPaymentCalls++;
    await addPaymentGate.future;
    if (shouldFailNext) {
      throw StateError('Simulated save failure');
    }
    return super.addPayment(p);
  }
}
