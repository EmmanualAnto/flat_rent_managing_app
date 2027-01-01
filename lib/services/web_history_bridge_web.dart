import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';

@JS('window')
external JSObject get _window;

/// Registers a one-shot capture listener for the first user pointer or keyboard
/// interaction so the root history entry is pushed during a real user gesture
/// (satisfying Chromium's History Manipulation Intervention without trapping
/// users who have never interacted with the page).
VoidCallback installFirstGestureArm(VoidCallback onArmed) {
  var fired = false;
  late final JSFunction jsHandler;

  void removeListeners() {
    try {
      _window.callMethod<JSAny?>(
        'removeEventListener'.toJS,
        'pointerdown'.toJS,
        jsHandler,
        true.toJS,
      );
      _window.callMethod<JSAny?>(
        'removeEventListener'.toJS,
        'keydown'.toJS,
        jsHandler,
        true.toJS,
      );
    } catch (_) {}
  }

  jsHandler = ((JSAny? _) {
    if (fired) return;
    fired = true;
    removeListeners();
    onArmed();
  }).toJS;

  try {
    _window.callMethod<JSAny?>(
      'addEventListener'.toJS,
      'pointerdown'.toJS,
      jsHandler,
      true.toJS,
    );
    _window.callMethod<JSAny?>(
      'addEventListener'.toJS,
      'keydown'.toJS,
      jsHandler,
      true.toJS,
    );
  } catch (_) {}

  return () {
    if (fired) return;
    fired = true;
    removeListeners();
  };
}

/// Navigates browser history by [delta] steps (e.g. `-1` for back, `1` for
/// forward) to keep browser history synchronized with programmatic pops or
/// cancelled exit confirmation.
void historyGo(int delta) {
  if (delta == 0) return;
  try {
    final history = _window.getProperty<JSObject>('history'.toJS);
    history.callMethod<JSAny?>('go'.toJS, delta.toJS);
  } catch (_) {}
}

/// Exits the web/PWA application cleanly from the origin sentinel entry without
/// trapping the user in browser history.
void exitWebApp() {
  try {
    final history = _window.getProperty<JSObject>('history'.toJS);
    history.callMethod<JSAny?>('go'.toJS, (-1).toJS);
  } catch (_) {}
  // Fallback for standalone PWA windows launched with no prior history entry.
  Future<void>.delayed(const Duration(milliseconds: 120), () {
    try {
      _window.callMethod<JSAny?>('close'.toJS);
    } catch (_) {}
  });
}
