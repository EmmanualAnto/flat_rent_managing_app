import 'package:flutter/foundation.dart';

/// No-op non-web implementation of browser history bridge.
VoidCallback installFirstGestureArm(VoidCallback onArmed) => () {};

void historyGo(int delta) {}

void exitWebApp() {}
