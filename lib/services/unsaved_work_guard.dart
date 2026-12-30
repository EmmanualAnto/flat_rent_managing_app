import 'package:flutter/foundation.dart';

import 'unsaved_work_guard_stub.dart'
    if (dart.library.js_interop) 'unsaved_work_guard_web.dart' as platform;

/// Reference-counted guard that tracks unsaved form edits and active pending
/// write operations across the app.
///
/// On Web/PWA (`kIsWeb`), attaches the standard browser `beforeunload` warning
/// **only** while [isProtected] is true, and removes it immediately once edits
/// are saved, discarded, or the screen closes — never trapping idle users or
/// manipulating browser history.
class UnsavedWorkGuard {
  UnsavedWorkGuard._();

  static int _dirtyForms = 0;
  static int _pendingOperations = 0;

  @visibleForTesting
  static void Function(bool enabled)? beforeUnloadToggleOverride;

  static bool get hasUnsavedChanges => _dirtyForms > 0;
  static bool get hasPendingOperation => _pendingOperations > 0;
  static bool get isProtected => _dirtyForms > 0 || _pendingOperations > 0;

  static void _syncBrowserGuard() {
    final enabled = isProtected;
    if (beforeUnloadToggleOverride != null) {
      beforeUnloadToggleOverride!(enabled);
      return;
    }
    platform.setBeforeUnloadGuard(enabled);
  }

  /// Marks a form as having unsaved changes. Returns an idempotent release
  /// callback that must be invoked when the form is saved, reset, or disposed.
  static VoidCallback markDirty() {
    var released = false;
    _dirtyForms++;
    _syncBrowserGuard();
    return () {
      if (released) return;
      released = true;
      if (_dirtyForms > 0) _dirtyForms--;
      _syncBrowserGuard();
    };
  }

  /// Marks a critical mutation/save operation as in progress. Returns an
  /// idempotent release callback that must be invoked in `finally`.
  static VoidCallback markPending() {
    var released = false;
    _pendingOperations++;
    _syncBrowserGuard();
    return () {
      if (released) return;
      released = true;
      if (_pendingOperations > 0) _pendingOperations--;
      _syncBrowserGuard();
    };
  }

  @visibleForTesting
  static void resetForTesting() {
    _dirtyForms = 0;
    _pendingOperations = 0;
    _syncBrowserGuard();
  }
}

/// Lightweight per-screen helper that registers/releases a single dirty-form
/// token with [UnsavedWorkGuard] as form fields transition between clean and
/// modified states.
class DirtyFormTracker {
  VoidCallback? _release;

  bool get isDirty => _release != null;

  void setDirty(bool dirty) {
    if (dirty && _release == null) {
      _release = UnsavedWorkGuard.markDirty();
    } else if (!dirty && _release != null) {
      final rel = _release!;
      _release = null;
      rel();
    }
  }

  void dispose() => setDirty(false);
}
