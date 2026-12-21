import 'web_splash_bridge_stub.dart'
    if (dart.library.js_interop) 'web_splash_bridge_web.dart' as impl;

/// True when the HTML web bootstrap splash is handling the cold-launch video.
bool get webSplashHandled => impl.webSplashHandled;

/// Signals to the web bootstrap splash that Flutter has restored the session
/// and mounted the initial screen (`MainShell` or `LoginScreen`).
void notifyWebAppReady() => impl.notifyWebAppReady();
