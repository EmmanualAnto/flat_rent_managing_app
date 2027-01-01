import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../widgets/exit_confirmation_scope.dart';
import 'web_history_bridge.dart';

/// Coordinates logical-root tab state between [MainShell] and
/// [AppRouterDelegate] / [ExitConfirmationScope] so pressing Back from a
/// non-Home bottom-navigation tab (Properties, Tenants, Payments, Reports,
/// Users) returns to Home before ever triggering exit confirmation.
class AppNavigationController {
  AppNavigationController._();
  static final AppNavigationController instance = AppNavigationController._();

  bool _onNonHomeTab = false;
  VoidCallback? _returnToHomeCallback;
  final Set<VoidCallback> _tabDepthListeners = <VoidCallback>{};

  bool get isOnNonHomeTab => _onNonHomeTab;

  void attachMainShell({
    required bool onNonHomeTab,
    required VoidCallback returnToHome,
  }) {
    _returnToHomeCallback = returnToHome;
    setNonHomeTab(onNonHomeTab);
  }

  void detachMainShell(VoidCallback returnToHome) {
    if (identical(_returnToHomeCallback, returnToHome)) {
      _returnToHomeCallback = null;
      setNonHomeTab(false);
    }
  }

  void setNonHomeTab(bool value) {
    if (_onNonHomeTab == value) return;
    _onNonHomeTab = value;
    for (final listener in List<VoidCallback>.from(_tabDepthListeners)) {
      listener();
    }
  }

  void addTabDepthListener(VoidCallback listener) =>
      _tabDepthListeners.add(listener);

  void removeTabDepthListener(VoidCallback listener) =>
      _tabDepthListeners.remove(listener);

  /// If [MainShell] is currently on a non-Home tab, switches back to Home and
  /// returns `true`. Otherwise returns `false`.
  bool tryReturnToHomeTab() {
    if (!_onNonHomeTab || _returnToHomeCallback == null) return false;
    _returnToHomeCallback!.call();
    return true;
  }

  @visibleForTesting
  void resetForTesting() {
    _onNonHomeTab = false;
    _returnToHomeCallback = null;
    _tabDepthListeners.clear();
  }
}

/// Lightweight history state representing the logical navigation depth on Web:
/// - `-1`: origin sentinel entry (pressing Back to `-1` from logical root `0`
///   triggers the custom exit confirmation dialog).
/// - `0`: logical application root (Home tab or LoginScreen).
/// - `>= 1`: non-Home tab (`+1`) plus each pushed page, dialog, or bottom sheet.
class AppRouteState {
  final int depth;
  const AppRouteState(this.depth);
}

class AppRouteInformationParser extends RouteInformationParser<AppRouteState> {
  const AppRouteInformationParser();

  @override
  Future<AppRouteState> parseRouteInformation(
    RouteInformation routeInformation,
  ) {
    final raw = routeInformation.state;
    if (raw is Map && raw['frmDepth'] is num) {
      return SynchronousFuture<AppRouteState>(
        AppRouteState((raw['frmDepth'] as num).toInt()),
      );
    }
    return SynchronousFuture<AppRouteState>(const AppRouteState(-1));
  }

  @override
  RouteInformation? restoreRouteInformation(AppRouteState configuration) {
    return RouteInformation(
      uri: Uri(path: '/'),
      state: <String, Object?>{'frmDepth': configuration.depth},
    );
  }
}

class _TrackedHistoryObserver extends NavigatorObserver {
  final void Function(int pushedRouteCount) onDepthChanged;
  int _pushedRoutes = 0;

  _TrackedHistoryObserver({required this.onDepthChanged});

  int get pushedRoutes => _pushedRoutes;

  bool _isTrackedRoute(Route<dynamic> route) {
    if (route.isFirst) return false;
    if (route.settings.name == ExitConfirmationCoordinator.dialogRouteName) {
      return false;
    }
    return true;
  }

  void _notify() => onDepthChanged(_pushedRoutes);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_isTrackedRoute(route)) {
      _pushedRoutes++;
      _notify();
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_isTrackedRoute(route)) {
      _pushedRoutes = (_pushedRoutes - 1).clamp(0, 1 << 20);
      _notify();
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (_isTrackedRoute(route)) {
      _pushedRoutes = (_pushedRoutes - 1).clamp(0, 1 << 20);
      _notify();
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final removed = oldRoute != null && _isTrackedRoute(oldRoute) ? 1 : 0;
    final added = newRoute != null && _isTrackedRoute(newRoute) ? 1 : 0;
    if (removed != added) {
      _pushedRoutes = (_pushedRoutes - removed + added).clamp(0, 1 << 20);
      _notify();
    }
  }
}

/// Unified root router delegate that preserves imperative `Navigator.push` /
/// `Navigator.pop` / `showDialog` / `showModalBottomSheet` across the entire
/// app while fixing multi-level Back navigation on Flutter Web/PWA and native
/// Android.
///
/// Key guarantees:
/// - Activates Flutter Web's `MultiEntriesBrowserHistory` instead of
///   `SingleEntryBrowserHistory`, eliminating Chromium's History Manipulation
///   Intervention bug where pressing Back twice (`Tenant -> Building -> Home`)
///   skipped the synthetic `popstate`-pushed entry and closed the PWA early.
/// - Pushes real browser history entries strictly during user-gesture forward
///   navigation and coalesces programmatic pops (`pop` + `push`, `pop` + `pop`,
///   AppBar Back) in a single microtask.
/// - Dismisses modals/dialogs/sheets before secondary screens, returns non-Home
///   bottom-navigation tabs to Home before root exit, and presents the custom
///   `Exit application?` dialog (`Stay` / `Exit App`) only at the logical root.
class AppRouterDelegate extends RouterDelegate<AppRouteState>
    with ChangeNotifier, PopNavigatorRouterDelegateMixin<AppRouteState> {
  @override
  final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  final Widget child;

  /// Optional test overrides for verifying Web/PWA history synchronization and
  /// exit confirmation in widget tests without a live browser.
  final bool? webHistoryEnabledOverride;
  final Future<void> Function()? onExitConfirmedOverride;
  final void Function(int delta)? historyGoOverride;
  final void Function(int depth)? pushBrowserDepthOverride;

  late final _TrackedHistoryObserver _observer;
  VoidCallback? _disposeGestureArm;

  bool _rootArmed = false;
  bool _exiting = false;
  bool _reconcileScheduled = false;
  bool _handlingBrowserPop = false;
  int _browserDepth = -1;
  int? _pendingProgrammaticTarget;

  bool get _webHistoryEnabled => webHistoryEnabledOverride ?? kIsWeb;

  int get logicalDepth =>
      _observer.pushedRoutes +
      (AppNavigationController.instance.isOnNonHomeTab ? 1 : 0);

  @visibleForTesting
  int get browserDepthForTesting => _browserDepth;

  @visibleForTesting
  bool get isRootArmedForTesting => _rootArmed;

  AppRouterDelegate({
    required this.child,
    this.webHistoryEnabledOverride,
    this.onExitConfirmedOverride,
    this.historyGoOverride,
    this.pushBrowserDepthOverride,
  }) {
    _observer = _TrackedHistoryObserver(onDepthChanged: (_) => _scheduleSync());
    AppNavigationController.instance.addTabDepthListener(_scheduleSync);

    if (_webHistoryEnabled) {
      if (pushBrowserDepthOverride == null) {
        SystemNavigator.selectMultiEntryHistory();
        _disposeGestureArm = WebHistoryBridge.installFirstGestureArm(
          armRootFromUserGesture,
        );
      }
    }
  }

  /// Arms the root browser history entry (`frmDepth: 0`) on top of the origin
  /// sentinel (`frmDepth: -1`) during the user's first gesture.
  @visibleForTesting
  void armRootFromUserGesture() {
    if (!_webHistoryEnabled || _rootArmed || _exiting) return;
    _rootArmed = true;
    _pushBrowserDepth(0);
  }

  void _pushBrowserDepth(int depth) {
    _browserDepth = depth;
    if (pushBrowserDepthOverride != null) {
      pushBrowserDepthOverride!(depth);
      return;
    }
    SystemNavigator.routeInformationUpdated(
      uri: Uri(path: '/'),
      state: <String, Object?>{'frmDepth': depth},
      replace: false,
    );
  }

  void _goToBrowserDepth(int targetDepth) {
    final delta = targetDepth - _browserDepth;
    if (delta == 0) return;
    _pendingProgrammaticTarget = targetDepth;
    if (historyGoOverride != null) {
      historyGoOverride!(delta);
    } else {
      WebHistoryBridge.historyGo(delta);
    }
  }

  void _scheduleSync() {
    if (!_webHistoryEnabled || _exiting || _reconcileScheduled) return;
    _reconcileScheduled = true;
    scheduleMicrotask(_reconcileBrowserDepth);
  }

  void _reconcileBrowserDepth() {
    _reconcileScheduled = false;
    if (!_webHistoryEnabled || _exiting) return;

    final target = logicalDepth;
    if (!_rootArmed) {
      if (target == 0) return;
      _rootArmed = true;
      _pushBrowserDepth(0);
    }

    if (target == _browserDepth) return;

    if (target > _browserDepth) {
      // Never push history entries inside a popstate callback (no user
      // activation) or while the exit confirmation dialog is open at sentinel.
      if (_handlingBrowserPop || ExitConfirmationCoordinator.isDialogOpen) {
        return;
      }
      for (var d = _browserDepth + 1; d <= target; d++) {
        _pushBrowserDepth(d);
      }
    } else {
      // Programmatic pop (AppBar Back, save-and-pop, modal dismiss, or direct
      // Home tab tap): step browser history backward atomically in one call.
      _goToBrowserDepth(target);
    }
  }

  // Return null so Flutter's Router never auto-pushes duplicate entries;
  // _reconcileBrowserDepth manages browser history entries deterministically.
  @override
  AppRouteState? get currentConfiguration => null;

  @override
  Future<void> setNewRoutePath(AppRouteState configuration) async {
    if (!_webHistoryEnabled || _exiting) return;

    final target = configuration.depth;

    // Consume popstate triggered by our own programmatic history.go(delta).
    if (_pendingProgrammaticTarget != null) {
      if (target == _pendingProgrammaticTarget) {
        _pendingProgrammaticTarget = null;
        _browserDepth = target;
        return;
      }
      _pendingProgrammaticTarget = null;
    }

    final previousBrowserDepth = _browserDepth;
    _browserDepth = target;

    // Initial route notification on cold start (`-1` when not yet armed).
    if (!_rootArmed && target < 0) return;

    // Browser Forward past our live Flutter stack -> realign cleanly without
    // creating phantom screens.
    if (target > logicalDepth) {
      _goToBrowserDepth(logicalDepth);
      return;
    }

    // Genuine user Back press (browser Back or Android PWA system Back).
    if (target < logicalDepth ||
        (target < 0 && previousBrowserDepth >= 0)) {
      await _handleBackNavigation(fromWebHistory: true);
    }
  }

  @override
  Future<bool> popRoute() async {
    return _handleBackNavigation(fromWebHistory: false);
  }

  Future<bool> _handleBackNavigation({required bool fromWebHistory}) async {
    if (_exiting) return false;
    final nav = navigatorKey.currentState;
    if (nav == null) return false;

    // Prevent duplicate exit confirmation dialogs on rapid repeated Back.
    if (ExitConfirmationCoordinator.isDialogOpen) {
      return true;
    }

    // 1. Always dismiss active dialogs, bottom sheets, menus, or pushed pages
    //    first (respecting every screen's PopScope unsaved-form guard).
    if (nav.canPop()) {
      if (fromWebHistory) _handlingBrowserPop = true;
      try {
        await nav.maybePop();
      } finally {
        if (fromWebHistory) {
          scheduleMicrotask(() => _handlingBrowserPop = false);
        }
      }
      return true;
    }

    // 2. Return from any non-Home bottom-navigation tab to Home before exit.
    if (AppNavigationController.instance.tryReturnToHomeTab()) {
      return true;
    }

    // 3. Truly at the logical root (Home tab or LoginScreen): show the custom
    //    Exit confirmation dialog (on Android native and Web/PWA). Fire
    //    asynchronously so Flutter's Router completes route processing cleanly
    //    while the dialog is visible.
    final ctx = nav.context;
    unawaited(
      ExitConfirmationCoordinator.requestExit(
        ctx,
        onStay: () {
          if (fromWebHistory && _webHistoryEnabled && _browserDepth < 0) {
            _goToBrowserDepth(0);
          }
        },
        onExitConfirmed: () async {
          _exiting = true;
          if (onExitConfirmedOverride != null) {
            await onExitConfirmedOverride!();
          } else if (fromWebHistory || _webHistoryEnabled) {
            WebHistoryBridge.exitWebApp();
          } else {
            await SystemNavigator.pop();
          }
        },
      ),
    );
    return true;
  }

  @override
  void dispose() {
    _disposeGestureArm?.call();
    AppNavigationController.instance.removeTabDepthListener(_scheduleSync);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Navigator(
      key: navigatorKey,
      observers: [_observer],
      initialRoute: '/',
      onGenerateRoute: (_) => MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/'),
        builder: (_) => child,
      ),
    );
  }
}
