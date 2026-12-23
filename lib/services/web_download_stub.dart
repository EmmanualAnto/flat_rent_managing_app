import 'dart:typed_data';

/// Triggers a browser file download on Web; no-op returning `false` on native.
Future<bool> triggerWebFileDownload(
  Uint8List bytes,
  String fileName, {
  String mimeType = 'image/png',
}) async =>
    false;
