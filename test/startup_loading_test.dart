import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/models/flat_model.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/home_screen.dart';
import 'package:flat_rent_manager/screens/payments_screen.dart';
import 'package:flat_rent_manager/screens/properties_screen.dart';
import 'package:flat_rent_manager/screens/reports_screen.dart';
import 'package:flat_rent_manager/screens/tenants_screen.dart';
import 'package:flat_rent_manager/services/api_service.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/supabase_config.dart';
import 'package:flat_rent_manager/theme.dart';
import 'package:flat_rent_manager/widgets/app_loading.dart';
import 'package:flat_rent_manager/widgets/screen_skeletons.dart';

typedef _Snapshot = ({List<Building> buildings, List<Flat> flats});

class _FakeApi extends ApiService {
  /// Each call to a read consumes one behaviour; the last one repeats.
  final List<Future<_Snapshot> Function()> behaviours;
  final Future<Map<String, dynamic>> Function() me;
  int fetchCalls = 0;
  int meCalls = 0;

  _FakeApi(this.behaviours, {Future<Map<String, dynamic>> Function()? me})
      : me = me ?? (() async => {'id': 1});

  Future<_Snapshot> _next() {
    final n = fetchCalls - 1;
    final i = n < behaviours.length ? n : behaviours.length - 1;
    return behaviours[i]();
  }

  Future<_Snapshot>? _current;

  // getBuildings starts a new "attempt"; the other reads reuse its snapshot.
  @override
  Future<List<Building>> getBuildings() async {
    fetchCalls++;
    _current = _next();
    return (await _current!).buildings;
  }

  @override
  Future<List<Flat>> getFlats({int? buildingId}) async {
    await Future<void>.microtask(() {});
    return (await _current!).flats;
  }

  @override
  Future<List<Tenant>> getTenants() async => const [];

  @override
  Future<List<Lease>> getLeases() async => const [];

  @override
  Future<List<RentPayment>> getPayments({
    int? month,
    int? year,
    int? buildingId,
    String? status,
    int? leaseId,
  }) async =>
      const [];

  @override
  Future<Map<String, dynamic>> getMe() {
    meCalls++;
    return me();
  }
}

Building _b(int id, String name) => Building(id: id, buildingName: name);
Flat _f(int id, int bid) =>
    Flat(id: id, buildingId: bid, flatNumber: 'F$id', monthlyRent: 1000);

Future<_Snapshot> _data(String name) async =>
    (buildings: [_b(1, name)], flats: [_f(1, 1)]);

Future<_Snapshot> _empty() async => (buildings: <Building>[], flats: <Flat>[]);

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(
      EnvironmentConfig.resolve(
        appEnv: 'dev',
        hasDemoModeFlag: true,
        demoModeFlag: false,
        supabaseUrl: 'http://127.0.0.1:54321',
        supabasePublishableKey: 'sb_publishable_dev_local_key',
      ),
    );
    final store = DataStore();
    store.activateForUser('loading-test', 'tester');
    await store.clearAllForCurrentUser();
  });

  tearDown(() => AppConfig.setOverrideForTesting(null));

  test('loading stays true until the first live fetch resolves', () async {
    final gate = Completer<_Snapshot>();
    final api = _FakeApi([() => gate.future]);
    final app = AppProvider(api: api, retryDelays: const []);
    addTearDown(app.dispose);

    expect(app.loading, isTrue);
    final f = app.bindSession('u1');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(app.loading, isTrue, reason: 'must not show empty state yet');
    expect(app.buildings, isEmpty);

    gate.complete((buildings: [_b(1, 'Tower')], flats: [_f(1, 1)]));
    await f;
    expect(app.loading, isFalse);
    expect(app.buildings.single.buildingName, 'Tower');
    expect(app.error, isNull);
  });

  test('transient failure is retried automatically without hot reload', () async {
    final api = _FakeApi([
      () async => throw Exception('network down'),
      () => _data('Tower'),
    ]);
    final app = AppProvider(api: api, retryDelays: const [Duration.zero]);
    addTearDown(app.dispose);

    await app.bindSession('u1');
    expect(api.fetchCalls, 2);
    expect(app.buildings.single.buildingName, 'Tower');
    expect(app.isOnline, isTrue);
    expect(app.error, isNull);
  });

  test('persistent failure with no cache reports an error, not an empty account', () async {
    final api = _FakeApi([() async => throw Exception('network down')]);
    final app = AppProvider(api: api, retryDelays: const [Duration.zero]);
    addTearDown(app.dispose);

    await app.bindSession('u1');
    expect(app.loading, isFalse);
    expect(app.isOnline, isFalse);
    expect(app.error, contains('Could not load'));
    expect(app.buildings, isEmpty);
  });

  test('all-empty snapshot with an invalid session is an error (RLS returns 200 + [])', () async {
    final api = _FakeApi(
      [_empty],
      me: () async => throw Exception('Invalid session'),
    );
    final app = AppProvider(api: api, retryDelays: const []);
    addTearDown(app.dispose);

    await app.bindSession('u1');
    expect(api.meCalls, 1);
    expect(app.error, isNotNull);
    expect(app.isOnline, isFalse);
  });

  test('genuinely empty account with a valid session is not an error', () async {
    final api = _FakeApi([_empty]);
    final app = AppProvider(api: api, retryDelays: const []);
    addTearDown(app.dispose);

    await app.bindSession('u1');
    expect(app.loading, isFalse);
    expect(app.error, isNull);
    expect(app.isOnline, isTrue);
    expect(app.buildings, isEmpty);
  });

  test('response for a previous account is never applied after switching sessions', () async {
    final slowA = Completer<_Snapshot>();
    var call = 0;
    final api = _FakeApi([
      () {
        call++;
        return call == 1 ? slowA.future : _data('Account B');
      },
    ]);
    final app = AppProvider(api: api, retryDelays: const []);
    addTearDown(app.dispose);

    final a = app.bindSession('A');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final b = app.bindSession('B');
    await b;
    expect(app.buildings.single.buildingName, 'Account B');

    slowA.complete((buildings: [_b(9, 'Account A')], flats: <Flat>[]));
    await a;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(app.buildings.single.buildingName, 'Account B');
  });

  test('empty snapshot is re-fetched; getMe alone does not prove it was authenticated', () async {
    final api = _FakeApi([_empty, () => _data('Tower')]);
    final app = AppProvider(api: api, retryDelays: const []);
    addTearDown(app.dispose);

    await app.bindSession('u1');
    expect(api.fetchCalls, 2);
    expect(api.meCalls, greaterThanOrEqualTo(1));
    expect(app.buildings.single.buildingName, 'Tower');
    expect(app.error, isNull);
  });

  test('snapshot that straddles a session change is discarded and retried', () async {
    final api = _FakeApi([
      () {
        SupabaseConfig.useToken('tok-${DateTime.now().microsecondsSinceEpoch}-a');
        return _data('Other account');
      },
      () => _data('Mine'),
    ]);
    final app = AppProvider(api: api, retryDelays: const [Duration.zero]);
    addTearDown(app.dispose);

    await app.bindSession('u1');
    expect(api.fetchCalls, 2);
    expect(app.buildings.single.buildingName, 'Mine');
  });

  test('session identity that does not match the bound account is rejected', () async {
    final api = _FakeApi([_empty], me: () async => {'id': 7});
    final app = AppProvider(api: api, retryDelays: const []);
    addTearDown(app.dispose);

    await app.bindSession('5');
    expect(app.error, isNotNull);
    expect(app.buildings, isEmpty);
    expect(app.isOnline, isFalse);
  });

  test('unbindSession clears records and ignores in-flight responses', () async {
    final slow = Completer<_Snapshot>();
    final api = _FakeApi([() => slow.future]);
    final app = AppProvider(api: api, retryDelays: const []);
    addTearDown(app.dispose);

    final f = app.bindSession('A');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    app.unbindSession();
    slow.complete((buildings: [_b(1, 'Account A')], flats: <Flat>[]));
    await f;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(app.buildings, isEmpty);
    expect(app.loading, isTrue);
  });

  group('Widget frame-by-frame loading state transitions (no premature empty state)', () {
    Widget wrapScreen(AppProvider app, AuthProvider auth, Widget screen) {
      return MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<AppProvider>.value(value: app),
        ],
        child: MaterialApp(
          theme: AppTheme.theme,
          home: screen,
        ),
      );
    }

    Future<void> pumpFrames(
      WidgetTester tester, {
      int count = 5,
      void Function()? assertEachFrame,
    }) async {
      for (var i = 0; i < count; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        assertEachFrame?.call();
      }
    }

    testWidgets('No local cache: HomeScreen keeps skeleton across delayed sync & lifecycle refreshPeriod, never flashes No buildings yet',
        (tester) async {
      final gate = Completer<_Snapshot>();
      final api = _FakeApi([() => gate.future]);
      final app = AppProvider(api: api, retryDelays: const []);
      final auth = AuthProvider(api: api, restoreRetryDelays: const []);
      addTearDown(() {
        app.dispose();
        auth.dispose();
      });

      await tester.pumpWidget(wrapScreen(app, auth, const HomeScreen()));
      final loadFuture = app.bindSession('1');

      void assertNoPrematureEmpty() {
        expect(find.text('No buildings yet'), findsNothing);
        expect(find.byType(HomeDashboardSkeleton), findsOneWidget);
      }

      await pumpFrames(tester, assertEachFrame: assertNoPrematureEmpty);

      // Simulate Chrome tab focus/resume triggering refreshPeriod() mid-fetch.
      app.refreshPeriod();
      await pumpFrames(tester, assertEachFrame: assertNoPrematureEmpty);

      gate.complete((buildings: [_b(1, 'Sunrise Heights')], flats: [_f(10, 1)]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await loadFuture;
      await tester.pump();

      expect(find.text('No buildings yet'), findsNothing);
      expect(find.byType(HomeDashboardSkeleton), findsNothing);
      expect(find.text('Sunrise Heights'), findsOneWidget);
      expect(app.serverVerified, isTrue);
    });

    testWidgets('Empty/partial local cache followed by delayed non-empty server data never flashes No buildings yet',
        (tester) async {
      // Seed partial cache: buildings=[], flats=[f1] (previously set _loading=false!).
      final store = DataStore();
      store.activateForUser('1', 'admin');
      await store.saveAllFromApi(
        const [],
        [_f(10, 1)],
        const [],
        const [],
        const [],
      );

      final gate = Completer<_Snapshot>();
      final api = _FakeApi([() => gate.future]);
      final app = AppProvider(api: api, retryDelays: const []);
      final auth = AuthProvider(api: api, restoreRetryDelays: const []);
      addTearDown(() {
        app.dispose();
        auth.dispose();
      });

      await tester.pumpWidget(wrapScreen(app, auth, const HomeScreen()));
      final loadFuture = app.bindSession('1');

      await pumpFrames(
        tester,
        count: 6,
        assertEachFrame: () {
          expect(find.text('No buildings yet'), findsNothing);
          expect(find.byType(HomeDashboardSkeleton), findsOneWidget);
        },
      );

      gate.complete((buildings: [_b(1, 'Emerald Residency')], flats: [_f(10, 1)]));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await loadFuture;
      await tester.pump();

      expect(find.text('No buildings yet'), findsNothing);
      expect(find.text('Emerald Residency'), findsOneWidget);
    });

    testWidgets('Existing cached buildings stay visible during background refresh without skeleton or empty flash',
        (tester) async {
      final store = DataStore();
      store.activateForUser('1', 'admin');
      await store.saveAllFromApi(
        [_b(1, 'Cached Tower')],
        [_f(10, 1)],
        const [],
        const [],
        const [],
      );

      final gate = Completer<_Snapshot>();
      final api = _FakeApi([() => gate.future]);
      final app = AppProvider(api: api, retryDelays: const []);
      final auth = AuthProvider(api: api, restoreRetryDelays: const []);
      addTearDown(() {
        app.dispose();
        auth.dispose();
      });

      await tester.pumpWidget(wrapScreen(app, auth, const HomeScreen()));
      final loadFuture = app.bindSession('1');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Cached building is visible while server sync is still in flight.
      expect(find.text('Cached Tower'), findsOneWidget);
      expect(find.text('No buildings yet'), findsNothing);
      expect(app.refreshing, isTrue);

      gate.complete((buildings: [_b(1, 'Updated Tower')], flats: [_f(10, 1)]));
      await tester.pump();
      await loadFuture;
      await tester.pump();

      expect(find.text('Updated Tower'), findsOneWidget);
      expect(find.text('No buildings yet'), findsNothing);
      expect(app.refreshing, isFalse);
    });

    testWidgets('Genuinely empty server results show No buildings yet ONLY after verified server sync',
        (tester) async {
      final gate = Completer<_Snapshot>();
      final api = _FakeApi([() => gate.future, _empty]);
      final app = AppProvider(api: api, retryDelays: const []);
      final auth = AuthProvider(api: api, restoreRetryDelays: const []);
      addTearDown(() {
        app.dispose();
        auth.dispose();
      });

      await tester.pumpWidget(wrapScreen(app, auth, const HomeScreen()));
      final loadFuture = app.bindSession('1');

      await pumpFrames(
        tester,
        assertEachFrame: () {
          expect(find.text('No buildings yet'), findsNothing);
          expect(find.byType(HomeDashboardSkeleton), findsOneWidget);
        },
      );

      gate.complete((buildings: <Building>[], flats: <Flat>[]));
      await tester.pump();
      await loadFuture;
      await tester.pump();

      expect(app.serverVerified, isTrue);
      expect(find.byType(HomeDashboardSkeleton), findsNothing);
      expect(find.text('No buildings yet'), findsOneWidget);
    });

    testWidgets('Failed initial sync shows error & retry state, never empty state, and retry recovers cleanly',
        (tester) async {
      final retryGate = Completer<_Snapshot>();
      final api = _FakeApi([
        () async => throw Exception('offline'),
        () => retryGate.future,
      ]);
      final app = AppProvider(api: api, retryDelays: const []);
      final auth = AuthProvider(api: api, restoreRetryDelays: const []);
      addTearDown(() {
        app.dispose();
        auth.dispose();
      });

      await tester.pumpWidget(wrapScreen(app, auth, const HomeScreen()));
      final firstLoad = app.bindSession('1');
      await tester.pump();
      await firstLoad;
      await tester.pump();

      expect(find.byType(ScreenErrorState), findsOneWidget);
      expect(find.text('No buildings yet'), findsNothing);

      // Trigger retrySync: must transition to skeleton, never flash empty state.
      final retryFuture = app.retrySync();
      await tester.pump();
      expect(find.text('No buildings yet'), findsNothing);
      expect(find.byType(HomeDashboardSkeleton), findsOneWidget);

      retryGate.complete((buildings: [_b(1, 'Recovered Tower')], flats: [_f(10, 1)]));
      await tester.pump();
      await retryFuture;
      await tester.pump();

      expect(find.text('Recovered Tower'), findsOneWidget);
      expect(find.text('No buildings yet'), findsNothing);
    });

    testWidgets('Account switching during loading keeps skeleton and applies only new account records',
        (tester) async {
      final slowA = Completer<_Snapshot>();
      final gateB = Completer<_Snapshot>();
      var call = 0;
      final api = _FakeApi([
        () {
          call++;
          return call == 1 ? slowA.future : gateB.future;
        },
      ]);
      final app = AppProvider(api: api, retryDelays: const []);
      final auth = AuthProvider(api: api, restoreRetryDelays: const []);
      addTearDown(() {
        app.dispose();
        auth.dispose();
      });

      await tester.pumpWidget(wrapScreen(app, auth, const HomeScreen()));
      final loadA = app.bindSession('1');
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(HomeDashboardSkeleton), findsOneWidget);
      expect(find.text('No buildings yet'), findsNothing);

      // Switch to account 2 while account 1 is still loading.
      final loadB = app.bindSession('2');
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(HomeDashboardSkeleton), findsOneWidget);
      expect(find.text('No buildings yet'), findsNothing);

      // Account 1 responds late: must be ignored.
      slowA.complete((buildings: [_b(99, 'Account 1 Tower')], flats: <Flat>[]));
      await tester.pump();
      await loadA;
      await tester.pump();
      expect(find.text('Account 1 Tower'), findsNothing);
      expect(find.text('No buildings yet'), findsNothing);
      expect(find.byType(HomeDashboardSkeleton), findsOneWidget);

      // Account 2 resolves.
      gateB.complete((buildings: [_b(2, 'Account 2 Tower')], flats: [_f(20, 2)]));
      await tester.pump();
      await loadB;
      await tester.pump();
      expect(find.text('Account 2 Tower'), findsOneWidget);
      expect(find.text('Account 1 Tower'), findsNothing);
    });

    testWidgets('Properties, Tenants, Payments, and Reports never flash empty state during unresolved initial sync',
        (tester) async {
      final gate = Completer<_Snapshot>();
      final api = _FakeApi([() => gate.future]);
      final app = AppProvider(api: api, retryDelays: const []);
      final auth = AuthProvider(api: api, restoreRetryDelays: const []);
      addTearDown(() {
        app.dispose();
        auth.dispose();
      });

      final loadFuture = app.bindSession('1');

      final checks = <({Widget screen, String forbiddenEmpty, Type skeleton})>[
        (
          screen: const PropertiesScreen(),
          forbiddenEmpty: 'No properties yet',
          skeleton: PropertiesSkeleton,
        ),
        (
          screen: const TenantsScreen(),
          forbiddenEmpty: 'No tenants yet',
          skeleton: TenantsSkeleton,
        ),
        (
          screen: const PaymentsScreen(),
          forbiddenEmpty: 'No payments yet',
          skeleton: PaymentsSkeleton,
        ),
        (
          screen: const ReportsScreen(),
          forbiddenEmpty: 'No flats to report',
          skeleton: ReportsSkeleton,
        ),
      ];

      for (final c in checks) {
        await tester.pumpWidget(wrapScreen(app, auth, c.screen));
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text(c.forbiddenEmpty), findsNothing, reason: '${c.screen}');
        expect(find.byType(c.skeleton), findsOneWidget, reason: '${c.screen}');
      }

      gate.complete((buildings: [_b(1, 'Tower')], flats: [_f(10, 1)]));
      await tester.pump();
      await loadFuture;
    });
  });
}
