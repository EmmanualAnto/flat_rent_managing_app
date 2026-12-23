import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/main.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/login_screen.dart';
import 'package:flat_rent_manager/services/api_service.dart';
import 'package:flat_rent_manager/widgets/connection_error_screen.dart';

const _tokenKey = 'auth.session.token';

class _MeApi extends ApiService {
  final List<Future<Map<String, dynamic>> Function()> steps;
  int calls = 0;
  _MeApi(this.steps);

  @override
  Future<Map<String, dynamic>> getMe() {
    final i = calls < steps.length ? calls : steps.length - 1;
    calls++;
    return steps[i]();
  }
}

Future<Map<String, dynamic>> _ok() async =>
    {'id': 1, 'username': 'owner', 'name': 'Owner', 'role': 'admin'};

Future<String?> _savedToken() async =>
    (await SharedPreferences.getInstance()).getString(_tokenKey);

AuthProvider _auth(_MeApi api, {Duration? timeout, List<Duration>? retries}) =>
    AuthProvider(
      api: api,
      verifyTimeout: timeout ?? const Duration(seconds: 2),
      restoreRetryDelays: retries ?? const [],
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({_tokenKey: 'saved-token'});
    AppConfig.setOverrideForTesting(
      EnvironmentConfig.resolve(
        appEnv: 'dev',
        hasDemoModeFlag: true,
        demoModeFlag: false,
        supabaseUrl: 'http://127.0.0.1:54321',
        supabasePublishableKey: 'sb_publishable_dev_local_key',
      ),
    );
  });

  tearDown(() => AppConfig.setOverrideForTesting(null));

  group('AuthProvider.restore()', () {
    test('valid session restores the user', () async {
      final auth = _auth(_MeApi([_ok]));
      await auth.restore();
      expect(auth.isLoggedIn, isTrue);
      expect(auth.connectionFailed, isFalse);
      expect(await _savedToken(), 'saved-token');
    });

    test('network failure keeps the saved token and reports a connection failure', () async {
      final auth = _auth(_MeApi([() async => throw Exception('SocketException')]));
      await auth.restore();
      expect(auth.restoring, isFalse);
      expect(auth.connectionFailed, isTrue);
      expect(auth.isLoggedIn, isFalse);
      expect(auth.user, isNull, reason: 'no account data without verification');
      expect(await _savedToken(), 'saved-token');
    });

    test('timeout keeps the saved token', () async {
      final auth = _auth(
        _MeApi([() => Completer<Map<String, dynamic>>().future]),
        timeout: const Duration(milliseconds: 40),
      );
      await auth.restore();
      expect(auth.connectionFailed, isTrue);
      expect(await _savedToken(), 'saved-token');
    });

    test('server error (5xx) keeps the saved token', () async {
      final auth = _auth(_MeApi([
        () async => throw const PostgrestException(message: 'Bad gateway', code: '502'),
      ]));
      await auth.restore();
      expect(auth.connectionFailed, isTrue);
      expect(await _savedToken(), 'saved-token');
    });

    test('expired session clears the saved token', () async {
      final auth = _auth(_MeApi([
        () async => throw const PostgrestException(message: 'Invalid or expired session'),
      ]));
      await auth.restore();
      expect(auth.connectionFailed, isFalse);
      expect(auth.isLoggedIn, isFalse);
      expect(await _savedToken(), isNull);
    });

    test('revoked / unauthorized session clears the saved token', () async {
      final auth = _auth(_MeApi([
        () async => throw const PostgrestException(message: 'denied', code: '401'),
      ]));
      await auth.restore();
      expect(await _savedToken(), isNull);
      expect(auth.isLoggedIn, isFalse);
    });

    test('server answering with no user clears the saved token', () async {
      final auth = _auth(_MeApi([
        () async {
          final Object? nothing = DateTime.now().year > 0 ? null : <String, dynamic>{};
          return Map<String, dynamic>.from(nothing as Map);
        },
      ]));
      await auth.restore();
      expect(await _savedToken(), isNull);
      expect(auth.connectionFailed, isFalse);
    });

    test('automatic re-check recovers from a brief outage', () async {
      final api = _MeApi([() async => throw Exception('offline'), _ok]);
      final auth = _auth(api, retries: const [Duration.zero]);
      await auth.restore();
      expect(api.calls, 2);
      expect(auth.isLoggedIn, isTrue);
      expect(auth.connectionFailed, isFalse);
    });

    test('manual retry after the connection returns signs the user in', () async {
      final api = _MeApi([() async => throw Exception('offline'), _ok]);
      final auth = _auth(api);
      await auth.restore();
      expect(auth.connectionFailed, isTrue);
      await auth.restore();
      expect(auth.connectionFailed, isFalse);
      expect(auth.isLoggedIn, isTrue);
    });

    test('discardSavedSession clears credentials after a connection failure', () async {
      final auth = _auth(_MeApi([() async => throw Exception('offline')]));
      await auth.restore();
      await auth.discardSavedSession();
      expect(auth.connectionFailed, isFalse);
      expect(await _savedToken(), isNull);
    });

    test('no saved token means signed out without a connection error', () async {
      SharedPreferences.setMockInitialValues({});
      final api = _MeApi([_ok]);
      final auth = _auth(api);
      await auth.restore();
      expect(api.calls, 0);
      expect(auth.isLoggedIn, isFalse);
      expect(auth.connectionFailed, isFalse);
    });

    test('logout clears the saved token (account switching starts clean)', () async {
      final auth = _auth(_MeApi([_ok]));
      await auth.restore();
      await auth.logout();
      expect(auth.isLoggedIn, isFalse);
      expect(await _savedToken(), isNull);
    });
  });

  testWidgets('RootGate shows a branded connection error and recovers on retry', (tester) async {
    final api = _MeApi([() async => throw Exception('offline'), _ok]);
    final auth = _auth(api);
    final app = AppProvider(retryDelays: const []);
    addTearDown(() {
      app.dispose();
      auth.dispose();
    });
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await auth.restore();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<AppProvider>.value(value: app),
        ],
        child: const MaterialApp(home: RootGate(enableSplash: false)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(ConnectionErrorScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
    expect(find.text('Try again'), findsOneWidget);

    await tester.tap(find.text('Sign in with a different account'));
    // SharedPreferences completes on the real event loop.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ConnectionErrorScreen), findsNothing);
    expect(await tester.runAsync(_savedToken), isNull);
  });

  test('isInvalidSessionError classification', () {
    expect(AuthProvider.isInvalidSessionError(TimeoutException('x')), isFalse);
    expect(AuthProvider.isInvalidSessionError(Exception('socket')), isFalse);
    expect(
      AuthProvider.isInvalidSessionError(
        const PostgrestException(message: 'JWT expired', code: 'PGRST301'),
      ),
      isTrue,
    );
    expect(
      AuthProvider.isInvalidSessionError(
        const PostgrestException(message: 'upstream unavailable', code: '503'),
      ),
      isFalse,
    );
  });
}
