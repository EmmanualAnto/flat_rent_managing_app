import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('window')
external JSObject get _window;

JSFunction? _listener;
bool _attached = false;

/// Attaches or removes a standard browser `beforeunload` listener so the
/// browser shows its native leave-site confirmation ONLY while there are
/// unsaved form edits or an in-flight save operation.
void setBeforeUnloadGuard(bool enabled) {
  if (enabled == _attached) return;
  try {
    if (enabled) {
      _listener ??= ((JSObject event) {
        event.callMethod<JSAny?>('preventDefault'.toJS);
        event.setProperty('returnValue'.toJS, ''.toJS);
      }).toJS;
      _window.callMethod<JSAny?>(
        'addEventListener'.toJS,
        'beforeunload'.toJS,
        _listener!,
      );
      _attached = true;
      _window.setProperty('__frmBeforeUnloadActive'.toJS, true.toJS);
    } else if (_listener != null) {
      _window.callMethod<JSAny?>(
        'removeEventListener'.toJS,
        'beforeunload'.toJS,
        _listener!,
      );
      _attached = false;
      _window.setProperty('__frmBeforeUnloadActive'.toJS, false.toJS);
    }
  } catch (_) {}
}
