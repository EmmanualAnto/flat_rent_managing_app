import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flat_rent_manager/app_config.dart';
import 'package:flat_rent_manager/models/flat_model.dart';
import 'package:flat_rent_manager/providers/app_provider.dart';
import 'package:flat_rent_manager/providers/auth_provider.dart';
import 'package:flat_rent_manager/services/data_store.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppConfig.setOverrideForTesting(EnvironmentConfig.resolve(appEnv: 'demo'));
    final store = DataStore();
    store.activateForUser('1', 'admin');
    await store.clearAllForCurrentUser();
    await store.resetDemoUsers();
  });

  tearDown(() {
    AppConfig.setOverrideForTesting(null);
  });

  test('demo restore seeds once and preserves local edits across restarts', () async {
    final auth1 = AuthProvider();
    await auth1.restore();

    expect(auth1.isLoggedIn, isTrue);
    expect(auth1.isAdmin, isTrue);
    expect(auth1.displayName, 'Demo Admin');

    final app1 = AppProvider();
    await app1.bindSession('${auth1.user!['id']}');
    expect(app1.isOnline, isTrue);
    expect(app1.error, isNull);
    expect(app1.buildings.length, 2);

    await app1.addBuilding(Building(buildingName: 'Custom Demo Tower'));
    await app1.flushPersistence();
    expect(app1.buildings.length, 3);
    expect(await DataStore().getPendingOps(), isEmpty);

    // Simulate app restart with a fresh AuthProvider and AppProvider.
    final auth2 = AuthProvider();
    await auth2.restore();
    final app2 = AppProvider();
    await app2.bindSession('${auth2.user!['id']}');
    await app2.flushPersistence();

    expect(app2.buildings.length, 3);
    expect(
      app2.buildings.any((b) => b.buildingName == 'Custom Demo Tower'),
      isTrue,
    );

    auth1.dispose();
    app1.dispose();
    auth2.dispose();
    app2.dispose();
  });

  test('deliberate resetDemoData restores baseline demo dataset', () async {
    final auth = AuthProvider();
    await auth.restore();
    final app = AppProvider();
    await app.bindSession('${auth.user!['id']}');

    await app.addBuilding(Building(buildingName: 'Temporary Building'));
    expect(app.buildings.length, 3);

    await app.resetDemoData();
    expect(app.buildings.length, 2);
    expect(
      app.buildings.any((b) => b.buildingName == 'Temporary Building'),
      isFalse,
    );

    auth.dispose();
    app.dispose();
  });

  test('demo logout, login, and password change work offline', () async {
    final auth = AuthProvider();
    await auth.restore();
    expect(auth.isLoggedIn, isTrue);

    await auth.logout();
    expect(auth.isLoggedIn, isFalse);

    // Restarting while signed out stays on the login screen.
    final authAfterRestart = AuthProvider();
    await authAfterRestart.restore();
    expect(authAfterRestart.isLoggedIn, isFalse);

    final badErr = await authAfterRestart.login('admin', 'wrong');
    expect(badErr, 'Invalid username or password');
    expect(authAfterRestart.isLoggedIn, isFalse);

    final okErr = await authAfterRestart.login('ADMIN', 'admin123');
    expect(okErr, isNull);
    expect(authAfterRestart.isLoggedIn, isTrue);

    final badPwChange = await authAfterRestart.changePassword('wrong', 'newpass');
    expect(badPwChange, 'Current password is incorrect');

    final okPwChange = await authAfterRestart.changePassword('admin123', 'newpass');
    expect(okPwChange, isNull);

    await authAfterRestart.logout();
    expect(await authAfterRestart.login('admin', 'admin123'), 'Invalid username or password');
    expect(await authAfterRestart.login('admin', 'newpass'), isNull);

    auth.dispose();
    authAfterRestart.dispose();
  });

  test('demo user management supports local CRUD and protects last admin', () async {
    final store = DataStore();
    final initial = await store.getDemoUsers();
    expect(initial.length, 1);
    expect(initial.first['username'], 'admin');

    final created = await store.createDemoUser(
      username: 'staff1',
      name: 'Staff One',
      password: 'secret',
      role: 'user',
    );
    expect(created['username'], 'staff1');
    expect(created['role'], 'user');

    final listAfterCreate = await store.getDemoUsers();
    expect(listAfterCreate.length, 2);

    await expectLater(
      () => store.deleteDemoUser(1, currentAdminId: 1),
      throwsStateError,
    );

    final updated = await store.updateDemoUser(
      created['id'] as int,
      name: 'Staff Updated',
      role: 'admin',
      currentAdminId: 1,
    );
    expect(updated['name'], 'Staff Updated');
    expect(updated['role'], 'admin');

    await store.deleteDemoUser(created['id'] as int, currentAdminId: 1);
    final listAfterDelete = await store.getDemoUsers();
    expect(listAfterDelete.length, 1);
  });
}
