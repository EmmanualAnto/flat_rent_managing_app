import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:whatsapp_share_plus/whatsapp_share_plus.dart';

import '../theme.dart';
import '../widgets/loading_button.dart';
import '../widgets/rent_receipt_widget.dart';
import 'whatsapp_helper.dart';

typedef ReceiptShareCallback = Future<void> Function(
  List<XFile> files, {
  String? subject,
});

typedef ReceiptCaptureOverride = Future<Uint8List> Function(ReceiptData data);

typedef WhatsAppImageShareCallback = Future<bool> Function({
  required String imagePath,
  required String phone,
  required String text,
});

/// Unified service for rendering, capturing, saving, and sharing image-based
/// rent payment receipts across the entire application.
class ReceiptService {
  ReceiptService._();

  /// Optional test hooks so widget tests can verify image-based sharing
  /// deterministically without invoking platform channels.
  @visibleForTesting
  static ReceiptShareCallback? shareFilesOverride;

  @visibleForTesting
  static ReceiptCaptureOverride? captureBytesOverride;

  @visibleForTesting
  static WhatsAppImageShareCallback? whatsappImageShareOverride;

  @visibleForTesting
  static Future<Directory> Function()? tempDirOverride;

  static String buildFileName(ReceiptData data) {
    final idPart = data.receiptId != null ? '${data.receiptId}' : 'payment';
    final periodPart = data.periodLabel
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
    return 'rent_receipt_${idPart}_$periodPart.png';
  }

  /// Captures [RentReceiptWidget] as a sharp high-resolution PNG byte buffer.
  ///
  /// When [boundaryKey] is attached to a mounted [RenderRepaintBoundary], it
  /// captures directly from that boundary; otherwise it renders the receipt
  /// off-screen in a temporary [OverlayEntry] and cleans it up immediately.
  static Future<Uint8List> captureReceiptPng(
    BuildContext context,
    ReceiptData data, {
    GlobalKey? boundaryKey,
    double pixelRatio = 3.0,
  }) async {
    if (captureBytesOverride != null) {
      return captureBytesOverride!(data);
    }

    final existingBoundary =
        boundaryKey?.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (existingBoundary != null) {
      return _captureBoundary(existingBoundary, pixelRatio: pixelRatio);
    }

    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) {
      throw StateError('No Overlay available to render receipt image.');
    }

    final offscreenKey = GlobalKey();
    final theme = Theme.of(context);
    final mediaQuery = MediaQuery.of(context);

    final entry = OverlayEntry(
      builder: (_) => Positioned(
        left: -10000,
        top: -10000,
        child: IgnorePointer(
          child: MediaQuery(
            data: mediaQuery,
            child: Theme(
              data: theme,
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Material(
                  type: MaterialType.transparency,
                  child: RepaintBoundary(
                    key: offscreenKey,
                    child: RentReceiptWidget(data: data, width: 360),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    overlay.insert(entry);
    try {
      await WidgetsBinding.instance.endOfFrame;
      final boundary =
          offscreenKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) {
        throw StateError('Could not render receipt image boundary.');
      }
      return await _captureBoundary(boundary, pixelRatio: pixelRatio);
    } finally {
      entry.remove();
    }
  }

  static Future<Uint8List> _captureBoundary(
    RenderRepaintBoundary boundary, {
    double pixelRatio = 3.0,
  }) async {
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw StateError('Failed to encode receipt image as PNG.');
      }
      return byteData.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  /// Generates a high-resolution PNG receipt and opens native image sharing
  /// (or browser share/download on web). Never falls back to plain-text
  /// financial breakdowns.
  static Future<bool> shareReceiptImage(
    BuildContext context, {
    required ReceiptData data,
    GlobalKey? boundaryKey,
  }) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final bytes = await captureReceiptPng(
        context,
        data,
        boundaryKey: boundaryKey,
      );
      final fileName = buildFileName(data);
      final shareLabel = 'Rent Receipt for ${data.tenantName} — ${data.periodLabel}';
      final shareFn = shareFilesOverride ??
          (List<XFile> files, {String? subject}) => SharePlus.instance.share(
                ShareParams(files: files, subject: subject),
              );

      if (kIsWeb ||
          (shareFilesOverride != null && whatsappImageShareOverride == null)) {
        await shareFn([
          XFile.fromData(
            bytes,
            mimeType: 'image/png',
            name: fileName,
          ),
        ], subject: shareLabel);
      } else {
        final dir = await (tempDirOverride ?? getTemporaryDirectory)();
        final file = File(
          '${dir.path}/${DateTime.now().millisecondsSinceEpoch}_$fileName',
        );
        await file.writeAsBytes(bytes, flush: true);

        final phoneNorm = WhatsAppHelper.normalizePhone(data.recipientPhone);
        final canTargetWhatsApp =
            phoneNorm.isValid &&
            phoneNorm.e164Digits != null &&
            (whatsappImageShareOverride != null ||
                Platform.isAndroid ||
                Platform.isIOS);

        var sharedDirectly = false;
        if (canTargetWhatsApp) {
          try {
            if (whatsappImageShareOverride != null) {
              sharedDirectly = await whatsappImageShareOverride!(
                imagePath: file.path,
                phone: phoneNorm.e164Digits!,
                text: shareLabel,
              );
            } else {
              final res = await WhatsAppShare.share(
                files: [ShareFile.fromPath(file.path)],
                phone: phoneNorm.e164Digits!,
                text: shareLabel,
              );
              sharedDirectly = res.isSuccess;
            }
          } catch (_) {
            sharedDirectly = false;
          }
        }

        if (!sharedDirectly) {
          await shareFn([
            XFile(file.path, mimeType: 'image/png', name: fileName),
          ], subject: shareLabel);
        }
      }
      return true;
    } catch (_) {
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Could not share receipt image — please try again'),
          backgroundColor: AppTheme.danger,
        ),
      );
      return false;
    }
  }

  /// Generates a high-resolution PNG receipt and saves it locally (or triggers
  /// browser download on web).
  static Future<bool> saveReceiptImage(
    BuildContext context, {
    required ReceiptData data,
    GlobalKey? boundaryKey,
  }) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final bytes = await captureReceiptPng(
        context,
        data,
        boundaryKey: boundaryKey,
      );
      final fileName = buildFileName(data);

      if (kIsWeb) {
        final shareFn = shareFilesOverride ??
            (List<XFile> files, {String? subject}) =>
                SharePlus.instance.share(ShareParams(files:files,subject:subject));
        await shareFn([
          XFile.fromData(
            bytes,
            mimeType: 'image/png',
            name: fileName,
          ),
        ], subject: 'Rent Receipt');
        messenger?.showSnackBar(
          const SnackBar(
            content: Text('Receipt image downloaded'),
            backgroundColor: AppTheme.success,
          ),
        );
        return true;
      }

      Directory? targetDir;
      try {
        targetDir = await getDownloadsDirectory();
      } catch (_) {}
      targetDir ??= await getApplicationDocumentsDirectory();

      final file = File('${targetDir.path}/$fileName');
      await file.writeAsBytes(bytes, flush: true);
      messenger?.showSnackBar(
        SnackBar(
          content: Text('Receipt saved as $fileName'),
          backgroundColor: AppTheme.success,
        ),
      );
      return true;
    } catch (_) {
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Could not save receipt image — please try again'),
          backgroundColor: AppTheme.danger,
        ),
      );
      return false;
    }
  }

  /// Displays the unified premium receipt dialog with Share Receipt,
  /// Save Image, and Close actions.
  static Future<void> showReceiptDialog(
    BuildContext context, {
    required ReceiptData data,
    bool isOnline = true,
  }) {
    final receiptKey = GlobalKey();
    bool sharingReceipt = false;
    bool savingReceipt = false;

    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          final busy = sharingReceipt || savingReceipt;
          return Dialog(
            backgroundColor: AppTheme.cardBg,
            surfaceTintColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 20,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppTheme.radiusXl),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Payment Receipt',
                            style: TextStyle(
                              fontFamily: AppTheme.fontFamily,
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close',
                          onPressed: busy ? null : () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close, size: 20),
                          color: AppTheme.textSecondary,
                        ),
                      ],
                    ),
                    if (!isOnline)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.warning.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(
                            AppTheme.radiusSm,
                          ),
                          border: Border.all(
                            color: AppTheme.warning.withValues(alpha: 0.3),
                          ),
                        ),
                        child: const Text(
                          'Saved offline — will sync automatically when connected.',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Center(
                          child: RepaintBoundary(
                            key: receiptKey,
                            child: RentReceiptWidget(data: data),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    LayoutBuilder(
                      builder: (_, constraints) {
                        final shareButton = LoadingButton(
                          label: 'Share Receipt',
                          loadingLabel: 'Sharing...',
                          icon: Icons.share_outlined,
                          backgroundColor: AppTheme.primary,
                          expanded: true,
                          height: 46,
                          busy: sharingReceipt,
                          enabled: !busy,
                          onPressed: () async {
                            setDlg(() => sharingReceipt = true);
                            try {
                              await shareReceiptImage(
                                ctx,
                                data: data,
                                boundaryKey: receiptKey,
                              );
                            } finally {
                              if (ctx.mounted) {
                                setDlg(() => sharingReceipt = false);
                              }
                            }
                          },
                        );

                        final saveButton = OutlinedButton.icon(
                          onPressed: busy
                              ? null
                              : () async {
                                  setDlg(() => savingReceipt = true);
                                  try {
                                    await saveReceiptImage(
                                      ctx,
                                      data: data,
                                      boundaryKey: receiptKey,
                                    );
                                  } finally {
                                    if (ctx.mounted) {
                                      setDlg(() => savingReceipt = false);
                                    }
                                  }
                                },
                          icon: savingReceipt
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.download_outlined, size: 18),
                          label: Text(
                            savingReceipt ? 'Saving...' : 'Save Image',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 46),
                            foregroundColor: AppTheme.primary,
                            side: const BorderSide(
                              color: AppTheme.lavenderBorder,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                AppTheme.radiusMd,
                              ),
                            ),
                          ),
                        );

                        final closeButton = TextButton(
                          onPressed: busy ? null : () => Navigator.pop(ctx),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 42),
                            foregroundColor: AppTheme.textSecondary,
                          ),
                          child: const Text('Close'),
                        );

                        if (constraints.maxWidth < 330) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              shareButton,
                              const SizedBox(height: 8),
                              saveButton,
                              const SizedBox(height: 4),
                              closeButton,
                            ],
                          );
                        }

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(child: saveButton),
                                const SizedBox(width: 10),
                                Expanded(child: shareButton),
                              ],
                            ),
                            const SizedBox(height: 4),
                            closeButton,
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
