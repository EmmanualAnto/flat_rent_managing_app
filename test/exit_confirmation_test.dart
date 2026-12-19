import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/services/data_store.dart';
import 'package:flat_rent_manager/theme.dart';
import 'package:flat_rent_manager/widgets/exit_confirmation_scope.dart';

Future<void> _pumpBounded(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
}

void main() {
  testWidgets('Allows normal back navigation when a secondary route is pushed', (tester) async {
    int exitCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.theme,
        home: ExitConfirmationScope(
          enabled: true,
          onExitConfirmed: () async => exitCalls++,
          child: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => Navigator.of(ctx).push(
                    MaterialPageRoute(
                      builder: (_) => const Scaffold(body: Center(child: Text('Second Screen'))),
                    ),
                  ),
                  child: const Text('Push'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await _pumpBounded(tester);

    await tester.tap(find.text('Push'));
    await _pumpBounded(tester);
    expect(find.text('Second Screen'), findsOneWidget);

    // System back pops the pushed route without showing the exit dialog.
    await tester.binding.handlePopRoute();
    await _pumpBounded(tester);

    expect(find.text('Second Screen'), findsNothing);
    expect(find.text('Push'), findsOneWidget);
    expect(find.text('Exit application?'), findsNothing);
    expect(exitCalls, 0);
  });

  testWidgets('Shows exit confirmation at root, "No, Stay" preserves state & scroll, and repeated back presses do not duplicate dialogs',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    int exitCalls = 0;
    final scrollCtrl = ScrollController();
    addTearDown(scrollCtrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.theme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: ExitConfirmationScope(
          enabled: true,
          onExitConfirmed: () async => exitCalls++,
          child: Scaffold(
            body: ListView.builder(
              controller: scrollCtrl,
              itemCount: 30,
              itemBuilder: (_, i) => ListTile(title: Text('Item $i')),
            ),
          ),
        ),
      ),
    );
    await _pumpBounded(tester);

    // Scroll down to verify scroll position is preserved after cancelling exit.
    scrollCtrl.jumpTo(240);
    await tester.pump();
    expect(scrollCtrl.offset, 240);

    // Rapidly trigger back twice -> only one confirmation dialog must open.
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.binding.handlePopRoute();
    await _pumpBounded(tester);

    expect(find.text('Exit application?'), findsOneWidget);
    expect(find.text('Are you sure you want to close Flat Rent Manager?'), findsOneWidget);
    expect(find.text('No, Stay'), findsOneWidget);
    expect(find.text('Yes, Exit'), findsOneWidget);

    await tester.tap(find.text('No, Stay'));
    await _pumpBounded(tester);

    expect(find.text('Exit application?'), findsNothing);
    expect(exitCalls, 0);
    expect(scrollCtrl.offset, 240);
  });

  testWidgets('"Yes, Exit" invokes exit without logging out or clearing stored data',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(EnvironmentConfig.resolve(appEnv: 'demo'));
    addTearDown(() => AppConfig.setOverrideForTesting(null));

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

    int exitCalls = 0;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: auth),
          ChangeNotifierProvider<AppProvider>.value(value: app),
        ],
        child: MaterialApp(
          theme: AppTheme.theme,
          home: ExitConfirmationScope(
            enabled: true,
            onExitConfirmed: () async => exitCalls++,
            child: const Scaffold(body: Center(child: Text('Home Root'))),
          ),
        ),
      ),
    );
    await _pumpBounded(tester);

    await tester.binding.handlePopRoute();
    await _pumpBounded(tester);

    await tester.tap(find.text('Yes, Exit'));
    await _pumpBounded(tester);

    expect(exitCalls, 1);
    expect(auth.isLoggedIn, isTrue);
    expect(app.buildings, isNotEmpty);
  });

  testWidgets('Does not intercept back navigation when disabled (Web / iOS / desktop)',
      (tester) async {
    int exitCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.theme,
        home: ExitConfirmationScope(
          enabled: false,
          onExitConfirmed: () async => exitCalls++,
          child: const Scaffold(body: Center(child: Text('Root'))),
        ),
      ),
    );
    await _pumpBounded(tester);

    expect(find.byType(PopScope<Object?>), findsNothing);
    expect(exitCalls, 0);
  });
}
