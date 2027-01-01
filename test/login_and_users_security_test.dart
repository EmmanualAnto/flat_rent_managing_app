import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/screens/login_screen.dart';
import 'package:flat_rent_manager/screens/users_screen.dart';
import 'package:flat_rent_manager/services/api_service.dart';
import 'package:flat_rent_manager/theme.dart';
import 'package:flat_rent_manager/widgets/account_menu_button.dart';
import 'package:flat_rent_manager/widgets/brand_logo.dart';

class _SimulatedAdminAuthApi extends ApiService {
  int getUsersCalls = 0;
  int updateUserCalls = 0;
  bool sessionRevoked = false;
  Object? failNextUpdateWith;
  String? lastUpdatedPassword;
  int? lastUpdatedUserId;

  final List<Map<String, dynamic>> users = [
    {
      'id': 1,
      'username': 'admin',
      'name': 'Admin Owner',
      'role': 'admin',
      'isActive': true,
      'mustChangePassword': false,
    },
    {
      'id': 2,
      'username': 'staff',
      'name': 'Staff Member',
      'role': 'user',
      'isActive': true,
      'mustChangePassword': false,
    },
  ];

  @override
  Future<Map<String, dynamic>> login(String username, String password) async {
    if (username.trim() == 'admin' && password == 'ValidPass1!') {
      sessionRevoked = false;
      return {
        'token': 'tok_admin_live_1',
        'user': Map<String, dynamic>.from(users.first),
      };
    }
    throw AuthFailure('Invalid username or password');
  }

  @override
  Future<Map<String, dynamic>> getMe() async {
    if (sessionRevoked) {
      throw const PostgrestException(message: 'Not authenticated', code: '28000');
    }
    return Map<String, dynamic>.from(users.first);
  }

  @override
  Future<List<dynamic>> getUsers() async {
    getUsersCalls++;
    if (sessionRevoked) {
      throw const PostgrestException(message: 'Not authenticated', code: '28000');
    }
    return users.map((u) => Map<String, dynamic>.from(u)).toList();
  }

  @override
  Future<Map<String, dynamic>> updateUser(
    dynamic id, {
    String? name,
    String? role,
    String? password,
  }) async {
    updateUserCalls++;
    if (failNextUpdateWith != null) {
      final err = failNextUpdateWith!;
      failNextUpdateWith = null;
      throw err;
    }
    if (sessionRevoked) {
      throw const PostgrestException(message: 'Not authenticated', code: '28000');
    }
    final targetId = (id as num).toInt();
    lastUpdatedUserId = targetId;
    lastUpdatedPassword = password;
    final idx = users.indexWhere((u) => u['id'] == targetId);
    if (name != null) users[idx]['name'] = name;
    if (role != null) users[idx]['role'] = role;
    // Mirror PostgreSQL app_admin_update_user(): updating the logged-in admin's
    // own password revokes all active sessions for user_id = 1.
    if (targetId == 1 && password != null && password.isNotEmpty) {
      sessionRevoked = true;
    }
    return Map<String, dynamic>.from(users[idx]);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    AppConfig.setOverrideForTesting(null);
  });

  group('TASK 1 — Premium responsive login screen', () {
    testWidgets(
      'renders desktop two-column split, tablet, and compact 320px mobile layouts without overflow',
      (tester) async {
        AppConfig.setOverrideForTesting(
          EnvironmentConfig.resolve(
            appEnv: 'dev',
            supabaseUrl: 'https://example.supabase.co',
            supabaseAnonKey: 'sb_publishable_test_key_1234567890',
          ),
        );

        final api = _SimulatedAdminAuthApi();
        final auth = AuthProvider(api: api, restoreRetryDelays: const []);
        addTearDown(auth.dispose);

        // Desktop 1280x800: two-column layout with brand showcase & form panel
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ChangeNotifierProvider<AuthProvider>.value(
            value: auth,
            child: MaterialApp(theme: AppTheme.theme, home: const LoginScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('PROPERTY MANAGEMENT'), findsOneWidget);
        expect(find.text('Properties & Units'), findsOneWidget);
        expect(find.byType(BrandLogo), findsOneWidget);
        expect(find.text('Welcome Back'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Tablet 768x1024: single-column refined card
        tester.view.physicalSize = const Size(768, 1024);
        await tester.pumpAndSettle();
        expect(find.text('PROPERTY MANAGEMENT'), findsNothing);
        expect(find.byType(BrandLogo), findsOneWidget);
        expect(find.text('Welcome Back'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Compact mobile 320x640 with 1.3x text scale
        tester.view.physicalSize = const Size(320, 640);
        await tester.pumpWidget(
          ChangeNotifierProvider<AuthProvider>.value(
            value: auth,
            child: MaterialApp(
              theme: AppTheme.theme,
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx).copyWith(
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: child!,
              ),
              home: const LoginScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(BrandLogo), findsOneWidget);
        expect(find.text('Welcome Back'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'handles failed and successful authentication with clear inline feedback',
      (tester) async {
        AppConfig.setOverrideForTesting(
          EnvironmentConfig.resolve(
            appEnv: 'dev',
            supabaseUrl: 'https://example.supabase.co',
            supabaseAnonKey: 'sb_publishable_test_key_1234567890',
          ),
        );

        final api = _SimulatedAdminAuthApi();
        final auth = AuthProvider(api: api, restoreRetryDelays: const []);
        addTearDown(auth.dispose);

        await tester.pumpWidget(
          ChangeNotifierProvider<AuthProvider>.value(
            value: auth,
            child: MaterialApp(theme: AppTheme.theme, home: const LoginScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Wrong password -> displays clear error banner
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Username'),
          'admin',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Password'),
          'WrongPass1!',
        );
        await tester.tap(find.text('Sign In'));
        await tester.pumpAndSettle();

        expect(find.text('Invalid username or password'), findsOneWidget);
        expect(auth.isLoggedIn, isFalse);

        // Typing clears the error; valid password logs in cleanly
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Password'),
          'ValidPass1!',
        );
        await tester.pump();
        expect(find.text('Invalid username or password'), findsNothing);

        await tester.tap(find.text('Sign In'));
        await tester.pumpAndSettle();
        expect(auth.isLoggedIn, isTrue);
      },
    );
  });

  group('TASK 2 & TASK 3 — Password-update session handling & visibility toggles', () {
    Future<({AuthProvider auth, _SimulatedAdminAuthApi api})> pumpUsersHarness(
      WidgetTester tester,
    ) async {
      AppConfig.setOverrideForTesting(
        EnvironmentConfig.resolve(
          appEnv: 'dev',
          supabaseUrl: 'https://example.supabase.co',
          supabaseAnonKey: 'sb_publishable_test_key_1234567890',
        ),
      );
      final api = _SimulatedAdminAuthApi();
      final auth = AuthProvider(api: api, restoreRetryDelays: const []);
      final err = await auth.login('admin', 'ValidPass1!');
      expect(err, isNull);
      addTearDown(auth.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<AuthProvider>.value(
          value: auth,
          child: MaterialApp(
            theme: AppTheme.theme,
            home: Consumer<AuthProvider>(
              builder: (_, a, _) => a.isLoggedIn
                  ? UsersScreen(isRootTab: true, api: api)
                  : const LoginScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (auth: auth, api: api);
    }

    testWidgets(
      'Updating own password produces ONE clear reauthentication notice on LoginScreen without "Session expired" or contradictory snackbars',
      (tester) async {
        final h = await pumpUsersHarness(tester);
        expect(h.api.getUsersCalls, 1);

        // Open Edit dialog for currently logged-in admin (first card)
        await tester.tap(find.byTooltip('User actions').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit'));
        await tester.pumpAndSettle();

        expect(find.text('Edit admin'), findsOneWidget);

        // Password fields start empty and obscured by default
        final passFields = tester
            .widgetList<TextField>(find.byType(TextField))
            .toList();
        // Fields: [Name, Reset password, Confirm new password]
        expect(passFields[1].controller?.text, isEmpty);
        expect(passFields[1].obscureText, isTrue);
        expect(passFields[2].obscureText, isTrue);

        // Enter new password & toggle visibility independently
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Reset password (optional)'),
          'NewStrong99',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Confirm new password'),
          'NewStrong99',
        );
        await tester.pump();

        // Self-password sign-out warning hint appears
        expect(
          find.textContaining('Updating your own password will sign you out'),
          findsOneWidget,
        );

        await tester.tap(find.byTooltip('Show password'));
        await tester.pump();
        final afterToggle = tester
            .widgetList<TextField>(find.byType(TextField))
            .toList();
        expect(afterToggle[1].obscureText, isFalse);
        expect(afterToggle[2].obscureText, isTrue);

        // Submit -> revokes session server-side, does NOT call getUsers() again,
        // redirects cleanly to LoginScreen with ONE accurate confirmation.
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        expect(h.api.updateUserCalls, 1);
        expect(
          h.api.getUsersCalls,
          1,
          reason: 'Must NOT call getUsers() with the just-revoked session',
        );
        expect(h.auth.isLoggedIn, isFalse);
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(
          find.text(
            'Password updated successfully. Please sign in with your new password.',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Session expired'), findsNothing);
        expect(find.text('User updated successfully.'), findsNothing);
      },
    );

    testWidgets(
      'Updating another user password keeps admin session active and displays single success confirmation',
      (tester) async {
        final h = await pumpUsersHarness(tester);
        expect(h.api.getUsersCalls, 1);

        // Open Edit dialog for second user ('staff')
        await tester.tap(find.byTooltip('User actions').at(1));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit'));
        await tester.pumpAndSettle();

        expect(find.text('Edit staff'), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Reset password (optional)'),
          'StaffPass99',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Confirm new password'),
          'StaffPass99',
        );
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        expect(h.auth.isLoggedIn, isTrue);
        expect(h.api.getUsersCalls, 2);
        expect(find.byType(UsersScreen), findsOneWidget);
        expect(
          find.text('User and password updated successfully.'),
          findsOneWidget,
        );
        expect(find.textContaining('Session expired'), findsNothing);
      },
    );

    testWidgets(
      'Failed update never displays success and genuine expired session redirects cleanly to LoginScreen',
      (tester) async {
        final h = await pumpUsersHarness(tester);

        // Scenario A: Non-auth server error -> stays in dialog, shows error, NO success
        h.api.failNextUpdateWith = const PostgrestException(
          message: 'Password is too weak',
          code: '22023',
        );
        await tester.tap(find.byTooltip('User actions').at(1));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Reset password (optional)'),
          'StaffPass99',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Confirm new password'),
          'StaffPass99',
        );
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        expect(find.text('Edit staff'), findsOneWidget);
        expect(find.textContaining('Password is too weak'), findsOneWidget);
        expect(find.textContaining('updated successfully'), findsNothing);
        expect(h.auth.isLoggedIn, isTrue);

        // Scenario B: Genuine expired session (28000) -> redirects to Login with ONE message
        h.api.failNextUpdateWith = const PostgrestException(
          message: 'Not authenticated',
          code: '28000',
        );
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();

        expect(h.auth.isLoggedIn, isFalse);
        expect(find.byType(LoginScreen), findsOneWidget);
        expect(
          find.text('Your session expired. Please sign in again.'),
          findsOneWidget,
        );
        expect(find.textContaining('updated successfully'), findsNothing);
      },
    );

    testWidgets(
      'Add User and Change Password dialogs obscure passwords by default and toggle visibility independently',
      (tester) async {
        await pumpUsersHarness(tester);

        // Add User dialog
        await tester.tap(find.text('Add User'));
        await tester.pumpAndSettle();

        List<TextField> dialogFields() =>
            tester.widgetList<TextField>(find.byType(TextField)).toList();

        // Fields: [Username, Name, Password, Confirm password]
        expect(dialogFields()[2].obscureText, isTrue);
        expect(dialogFields()[3].obscureText, isTrue);

        await tester.tap(find.byTooltip('Show password'));
        await tester.pump();
        expect(dialogFields()[2].obscureText, isFalse);
        expect(dialogFields()[3].obscureText, isTrue);

        await tester.tap(find.byTooltip('Show confirm password'));
        await tester.pump();
        expect(dialogFields()[2].obscureText, isFalse);
        expect(dialogFields()[3].obscureText, isFalse);

        // Mismatched confirmation shows inline validation error
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Username *'),
          'newstaff',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Password *'),
          'SecretPass1',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Confirm password *'),
          'DifferentPass1',
        );
        await tester.tap(find.text('Create'));
        await tester.pump();
        expect(find.text('Passwords do not match.'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        // Change Password dialog (Account menu) also has independent eye toggles
        final auth = AuthProvider();
        final app = AppProvider();
        addTearDown(() {
          auth.dispose();
          app.dispose();
        });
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
                  body: ElevatedButton(
                    onPressed: () => showChangePasswordDialog(ctx),
                    child: const Text('Open Change Pw'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Change Pw'));
        await tester.pumpAndSettle();

        expect(dialogFields()[0].obscureText, isTrue);
        expect(dialogFields()[1].obscureText, isTrue);
        expect(dialogFields()[2].obscureText, isTrue);

        await tester.tap(find.byTooltip('Show current password'));
        await tester.pump();
        expect(dialogFields()[0].obscureText, isFalse);
        expect(dialogFields()[1].obscureText, isTrue);
        expect(dialogFields()[2].obscureText, isTrue);

        await tester.tap(find.byTooltip('Show new password'));
        await tester.pump();
        expect(dialogFields()[1].obscureText, isFalse);
        expect(dialogFields()[2].obscureText, isTrue);

        await tester.tap(find.byTooltip('Show confirm password'));
        await tester.pump();
        expect(dialogFields()[2].obscureText, isFalse);
      },
    );
  });
}
