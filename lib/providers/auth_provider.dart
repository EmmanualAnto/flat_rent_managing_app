import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../app_config.dart';
import '../services/api_service.dart';
import '../services/data_store.dart';
import '../supabase_config.dart';
import '../demo_data.dart';
import '../utils/error_mapper.dart';

/// Session state for the database-backed login (or offline demo session).
///
/// The only credential kept on the device is the opaque session token returned
/// by `app_login`. It is stored in SharedPreferences and replayed on startup;
/// the server decides whether it is still valid.
class AuthProvider extends ChangeNotifier {
  static const String _tokenKey = 'auth.session.token';
  static const String _demoSignedOutKey = 'auth.demo.signedOut';
  static const String _demoUserIdKey = 'auth.demo.userId';

  final ApiService _api;
  final DataStore _store = DataStore();

  /// Max time a saved-session check may take before it counts as a temporary
  /// connectivity failure.
  final Duration verifyTimeout;

  /// Delays between automatic re-checks after a temporary failure.
  final List<Duration> restoreRetryDelays;

  AuthProvider({
    ApiService? api,
    this.verifyTimeout = const Duration(seconds: 12),
    this.restoreRetryDelays = const [Duration(milliseconds: 700)],
  }) : _api = api ?? ApiService();

  Map<String, dynamic>? _user;
  String? _token;
  bool _restoring = true;
  bool _connectionFailed = false;
  String? _sessionNotice;
  bool _sessionNoticeIsError = false;

  Map<String, dynamic>? get user => _user;
  String? get token => _token;
  bool get restoring => _restoring;

  /// One-time informational banner displayed on [LoginScreen] after an
  /// intentional reauthentication redirect (e.g. self-password update or
  /// genuine session expiry).
  String? get sessionNotice => _sessionNotice;
  bool get sessionNoticeIsError => _sessionNoticeIsError;

  /// True when a saved session exists but could not be verified because of a
  /// temporary problem (offline, timeout, server error). The saved session is
  /// kept and verification can be retried with [restore].
  bool get connectionFailed => _connectionFailed;
  bool get isLoggedIn => _token != null && _user != null;
  bool get isAdmin => _user?['role'] == 'admin';
  bool get mustChangePassword => _user?['mustChangePassword'] == true;

  String get username => _user?['username'] as String? ?? '';

  String get displayName {
    final name = _user?['name'] as String?;
    return (name == null || name.isEmpty) ? username : name;
  }

  void clearSessionNotice() {
    if (_sessionNotice == null) return;
    _sessionNotice = null;
    _sessionNoticeIsError = false;
    notifyListeners();
  }

  /// True only when the server explicitly rejected the session (revoked,
  /// expired, unknown or malformed). Everything else — offline, timeouts,
  /// 5xx responses — is temporary and must never erase saved credentials.
  @visibleForTesting
  static bool isInvalidSessionError(Object e) {
    if (e is TimeoutException) return false;
    if (e is PostgrestException) {
      final code = (e.code ?? '').toUpperCase();
      if (const {'401', '403', '42501', '28000', 'PGRST301', 'PGRST302'}
          .contains(code)) {
        return true;
      }
      final msg = e.message.toLowerCase();
      return msg.contains('session') ||
          msg.contains('expired') ||
          msg.contains('revoked') ||
          msg.contains('not authenticated') ||
          msg.contains('unauthorized') ||
          msg.contains('jwt') ||
          msg.contains('invalid token');
    }
    // The server answered but returned no usable user (e.g. null).
    if (e is TypeError || e is FormatException) return true;
    return false;
  }

  Future<void> restore() async {
    _restoring = true;
    _connectionFailed = false;
    notifyListeners();

    if (AppConfig.isDemoMode) {
      await _restoreDemo();
      _restoring = false;
      notifyListeners();
      return;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_tokenKey);

      if (saved != null && saved.isNotEmpty) {
        SupabaseConfig.useToken(saved);
        _token = saved;

        var attempt = 0;
        while (true) {
          try {
            final me = await _api.getMe().timeout(verifyTimeout);
            _applyUser(me);
            break;
          } catch (e) {
            if (isInvalidSessionError(e)) rethrow;
            if (attempt >= restoreRetryDelays.length) {
              // Temporary failure: keep the saved session, do not log in and do
              // not expose any account data. The UI offers a retry.
              _user = null;
              _connectionFailed = true;
              break;
            }
            await Future<void>.delayed(restoreRetryDelays[attempt++]);
          }
        }
      }
    } catch (_) {
      // Explicitly invalid, revoked or expired session.
      await _clearSession();
    }

    _restoring = false;
    notifyListeners();
  }

  /// Lets the user abandon an unverifiable saved session and sign in again.
  Future<void> discardSavedSession() async {
    _connectionFailed = false;
    _sessionNotice = null;
    _sessionNoticeIsError = false;
    await _clearSession();
    notifyListeners();
  }

  Future<void> _restoreDemo() async {
    bool signedOut = false;
    int userId = 1;
    try {
      final prefs = await SharedPreferences.getInstance();
      signedOut = prefs.getBool(_demoSignedOutKey) ?? false;
      userId = prefs.getInt(_demoUserIdKey) ?? 1;
    } catch (_) {}

    if (signedOut) {
      _token = null;
      _user = null;
      return;
    }

    var demoUser = await _store.findDemoUserById(userId);
    demoUser ??= await _store.findDemoUserById(1);
    demoUser ??= const <String, dynamic>{
      'id': 1,
      'username': 'admin',
      'name': 'Demo Admin',
      'role': 'admin',
      'mustChangePassword': false,
    };

    _token = 'offline-demo-session';
    _applyUser(demoUser);
    await seedDemoData(_store);
  }

  Future<String?> login(String username, String password) async {
    if (username.trim().isEmpty || password.isEmpty) {
      return 'Username and password are required';
    }

    if (AppConfig.isDemoMode) {
      final res = await _store.authenticateDemoUser(username, password);
      if (res.user == null) {
        return res.error ?? 'Invalid username or password';
      }
      final user = res.user!;
      _token = 'offline-demo-session';
      _sessionNotice = null;
      _sessionNoticeIsError = false;
      _applyUser(user);
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_demoSignedOutKey, false);
        await prefs.setInt(_demoUserIdKey, (user['id'] as num).toInt());
      } catch (_) {}
      await seedDemoData(_store);
      notifyListeners();
      return null;
    }

    try {
      final res = await _api.login(username, password);
      _token = res['token'] as String;
      _sessionNotice = null;
      _sessionNoticeIsError = false;
      _applyUser(Map<String, dynamic>.from(res['user'] as Map));

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_tokenKey, _token!);

      notifyListeners();
      return null;
    } on AuthFailure catch (e) {
      return e.message;
    } on PostgrestException catch (e) {
      return ErrorMapper.friendly(e, action: 'sign in');
    } catch (e) {
      return 'Cannot reach the server. Check your connection and try again.';
    }
  }

  /// One-tap convenience sign-in as Demo Admin when running in offline demo mode.
  Future<void> loginDemoAdmin() async {
    if (!AppConfig.isDemoMode) return;
    var demoUser = await _store.findDemoUserById(1);
    if (demoUser == null) {
      await _store.resetDemoUsers();
      demoUser = await _store.findDemoUserById(1);
    }
    demoUser ??= const <String, dynamic>{
      'id': 1,
      'username': 'admin',
      'name': 'Demo Admin',
      'role': 'admin',
      'mustChangePassword': false,
    };
    _token = 'offline-demo-session';
    _sessionNotice = null;
    _sessionNoticeIsError = false;
    _applyUser(demoUser);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_demoSignedOutKey, false);
      await prefs.setInt(_demoUserIdKey, (demoUser['id'] as num).toInt());
    } catch (_) {}
    await seedDemoData(_store);
    notifyListeners();
  }

  Future<void> logout() async {
    _sessionNotice = null;
    _sessionNoticeIsError = false;
    if (AppConfig.isDemoMode) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_demoSignedOutKey, true);
      } catch (_) {}
      await _clearSession();
      notifyListeners();
      return;
    }
    await _api.logout();
    await _clearSession();
    notifyListeners();
  }

  /// Cleanly signs out the local session when the server has already revoked
  /// the current token (for example after an admin resets their own password
  /// or when a session genuinely expires) and carries a single accurate notice
  /// to [LoginScreen] without issuing a failing logout RPC.
  Future<void> requireReauthentication({
    required String notice,
    bool isError = false,
  }) async {
    if (AppConfig.isDemoMode) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_demoSignedOutKey, true);
      } catch (_) {}
    }
    await _clearSession();
    _sessionNotice = notice;
    _sessionNoticeIsError = isError;
    notifyListeners();
  }

  /// Refreshes the currently signed-in user's profile metadata (e.g. display
  /// name after editing their own profile without changing password).
  Future<void> refreshProfile() async {
    if (!isLoggedIn) return;
    if (AppConfig.isDemoMode) {
      final id = (_user?['id'] as num?)?.toInt();
      if (id == null) return;
      final refreshed = await _store.findDemoUserById(id);
      if (refreshed != null) {
        _applyUser(refreshed);
        notifyListeners();
      }
      return;
    }
    try {
      final me = await _api.getMe();
      _applyUser(me);
      notifyListeners();
    } catch (_) {}
  }

  /// Changes the password of the signed-in user and refreshes the profile.
  Future<String?> changePassword(String currentPassword, String newPassword) async {
    if (AppConfig.isDemoMode) {
      final id = (_user?['id'] as num?)?.toInt();
      if (id == null) return 'Not signed in';
      try {
        await _store.changeDemoUserPassword(id, currentPassword, newPassword);
        final refreshed = await _store.findDemoUserById(id);
        if (refreshed != null) _applyUser(refreshed);
        notifyListeners();
        return null;
      } on ArgumentError catch (e) {
        return e.message?.toString() ?? 'Invalid password';
      } on StateError catch (e) {
        return e.message;
      } catch (_) {
        return 'Could not change the password. Try again.';
      }
    }

    try {
      await _api.changePassword(
        currentPassword: currentPassword,
        newPassword: newPassword,
      );
      final me = await _api.getMe();
      _applyUser(me);
      notifyListeners();
      return null;
    } on PostgrestException catch (e) {
      return ErrorMapper.friendly(e, action: 'change password');
    } catch (_) {
      return 'Could not change the password. Try again.';
    }
  }

  void _applyUser(Map<String, dynamic> me) {
    _user = me;
    _store.activateForUser('${me['id']}', username);
  }

  Future<void> _clearSession() async {
    _token = null;
    _user = null;
    _connectionFailed = false;
    ApiService.currentUserId = null;
    SupabaseConfig.useToken(null);

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_tokenKey);
    } catch (_) {}
  }
}
