import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

@JS('document')
external JSObject get _document;

/// Triggers a direct client-side file download in the browser using a data URL
/// `<a download>` element without uploading anything to any server or invoking
/// the generic Web Share sheet.
Future<bool> triggerWebFileDownload(
  Uint8List bytes,
  String fileName, {
  String mimeType = 'image/png',
}) async {
  try {
    final anchor = _document.callMethod<JSObject>('createElement'.toJS, 'a'.toJS);
    final dataUrl = 'data:$mimeType;base64,${base64Encode(bytes)}';
    anchor.setProperty('href'.toJS, dataUrl.toJS);
    anchor.setProperty('download'.toJS, fileName.toJS);
    anchor.setProperty('rel'.toJS, 'noopener'.toJS);
    final body = _document.getProperty<JSObject?>('body'.toJS);
    body?.callMethod<JSAny?>('appendChild'.toJS, anchor);
    anchor.callMethod<JSAny?>('click'.toJS);
    body?.callMethod<JSAny?>('removeChild'.toJS, anchor);
    return true;
  } catch (_) {
    return false;
  }
}
