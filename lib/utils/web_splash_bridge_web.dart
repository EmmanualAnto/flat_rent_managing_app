import 'dart:js_interop';

@JS('__frmWebSplashActive')
external bool? get _jsWebSplashActive;

@JS('__frmNotifyAppReady')
external void _jsNotifyAppReady();

bool get webSplashHandled => _jsWebSplashActive == true;

void notifyWebAppReady() {
  if (_jsWebSplashActive == true) {
    _jsNotifyAppReady();
  }
}
