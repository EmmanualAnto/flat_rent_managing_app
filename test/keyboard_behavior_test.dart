import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:flat_rent_manager/main.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/responsive.dart';
import 'package:flat_rent_manager/screens/add_edit_building_screen.dart';
import 'package:flat_rent_manager/screens/login_screen.dart';
import 'package:flat_rent_manager/screens/main_shell.dart';
import 'package:flat_rent_manager/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Web viewport & splash background handoff', () {
    test(
      'web/index.html uses interactive-widget=resizes-content and transitions body background to #F3F4FA on splash dismissal',
      () {
        final html = File('web/index.html').readAsStringSync();
        expect(html, contains('interactive-widget=resizes-content'));
        expect(html, contains('overscroll-behavior: none;'));
        expect(html, contains('--app-surface: #F3F4FA;'));
        expect(html, contains('html.frm-app-ready,'));
        expect(
          html,
          contains('document.documentElement.classList.add("frm-app-ready");'),
        );
      },
    );
  });

  group('Mobile keyboard layout & inset behavior', () {
    testWidgets(
      'MainShell keeps mobile NavigationBar anchored beneath keyboard and adjusts inner viewInsets without overflow or leftover padding',
      (tester) async {
        SharedPreferences.setMockInitialValues({'auth.demo.signedOut': true});
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final auth = AuthProvider();
        await auth.loginDemoAdmin();
        addTearDown(() async {
          await auth.logout();
        });
        final app = AppProvider();

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider<AppProvider>.value(value: app),
            ],
            child: MaterialApp(
              theme: AppTheme.theme,
              home: const MainShell(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Tenants tab which has a search field.
        await tester.tap(find.text('Tenants').last);
        await tester.pumpAndSettle();

        final navBarBefore = tester.getRect(find.byType(NavigationBar));
        final outerScaffold = tester.widget<Scaffold>(
          find.byType(Scaffold).first,
        );
        expect(outerScaffold.resizeToAvoidBottomInset, isFalse);

        // Simulate software keyboard opening (320dp tall).
        tester.view.viewInsets = const FakeViewPadding(bottom: 320.0);
        await tester.pumpAndSettle();

        final navBarDuring = tester.getRect(find.byType(NavigationBar));
        // NavigationBar stays anchored at the bottom instead of jumping above
        // the keyboard.
        expect(navBarDuring.top, equals(navBarBefore.top));
        expect(navBarDuring.bottom, equals(navBarBefore.bottom));

        // Inner tab Scaffold receives exact remaining keyboard inset
        // (320 - 71 = 249dp) so content sits flush with the keyboard.
        final innerScaffoldEl = tester.element(find.byType(Scaffold).at(1));
        expect(MediaQuery.viewInsetsOf(innerScaffoldEl).bottom, equals(249.0));
        expect(tester.takeException(), isNull);

        // Simulate software keyboard closing.
        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();

        expect(MediaQuery.viewInsetsOf(innerScaffoldEl).bottom, equals(0.0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Tapping outside a focused TextFormField dismisses focus while preserving entered text',
      (tester) async {
        SharedPreferences.setMockInitialValues({'auth.demo.signedOut': true});
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(const MyApp(enableSplash: false));
        await tester.pumpAndSettle();

        expect(find.byType(LoginScreen), findsOneWidget);

        final usernameField = find.byType(TextFormField).first;
        await tester.tap(usernameField);
        await tester.pump();
        await tester.enterText(usernameField, 'owner_user');
        await tester.pump();

        expect(FocusManager.instance.primaryFocus, isNotNull);
        expect(FocusManager.instance.primaryFocus is FocusScopeNode, isFalse);

        // Tap on non-interactive heading text outside the input field.
        await tester.tap(find.text('Welcome Back'));
        await tester.pump();

        final focusAfter = FocusManager.instance.primaryFocus;
        expect(
          focusAfter == null || focusAfter is FocusScopeNode,
          isTrue,
        );
        expect(find.text('owner_user'), findsOneWidget);
      },
    );

    testWidgets(
      'AddEditBuildingScreen handles keyboard inset open/close without overflow and preserves values',
      (tester) async {
        SharedPreferences.setMockInitialValues({'auth.demo.signedOut': true});
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final app = AppProvider();

        await tester.pumpWidget(
          ChangeNotifierProvider<AppProvider>.value(
            value: app,
            child: MaterialApp(
              theme: AppTheme.theme,
              home: const AddEditBuildingScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final nameField = find.byType(TextFormField).first;
        await tester.tap(nameField);
        await tester.enterText(nameField, 'Emerald Heights');
        await tester.pump();

        tester.view.viewInsets = const FakeViewPadding(bottom: 310.0);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Emerald Heights'), findsOneWidget);

        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Emerald Heights'), findsOneWidget);
      },
    );

    testWidgets(
      'R.showAdaptiveSheetOrDialog pads mobile modal bottom sheet by viewInsets.bottom',
      (tester) async {
        SharedPreferences.setMockInitialValues({'auth.demo.signedOut': true});
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.theme,
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    onPressed: () {
                      R.showAdaptiveSheetOrDialog<void>(
                        ctx,
                        builder: (_) => const SizedBox(
                          height: 120,
                          child: Center(child: Text('Sheet Input Body')),
                        ),
                      );
                    },
                    child: const Text('Open Sheet'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Sheet'));
        await tester.pumpAndSettle();

        final beforeRect = tester.getRect(find.text('Sheet Input Body'));

        tester.view.viewInsets = const FakeViewPadding(bottom: 260.0);
        await tester.pumpAndSettle();

        final duringRect = tester.getRect(find.text('Sheet Input Body'));
        expect(duringRect.bottom, lessThan(beforeRect.bottom));
        expect(beforeRect.bottom - duringRect.bottom, closeTo(260.0, 1.0));

        tester.view.viewInsets = FakeViewPadding.zero;
        await tester.pumpAndSettle();

        final afterRect = tester.getRect(find.text('Sheet Input Body'));
        expect(afterRect.bottom, closeTo(beforeRect.bottom, 1.0));
      },
    );
  });
}
