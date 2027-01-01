import 'web_history_bridge_stub.dart'
    if (dart.library.js_interop) 'web_history_bridge_web.dart' as impl;

import 'package:flutter/foundation.dart';

/// Platform-safe browser history helpers used by [AppRouterDelegate] on Web/PWA.
class WebHistoryBridge {
  WebHistoryBridge._();

  static VoidCallback installFirstGestureArm(VoidCallback onArmed) =>
      impl.installFirstGestureArm(onArmed);

  static void historyGo(int delta) => impl.historyGo(delta);

  static void exitWebApp() => impl.exitWebApp();
}
