import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:whatsapp_share_plus/whatsapp_share_plus.dart';

import '../providers/app_provider.dart';
import '../theme.dart';
import '../widgets/edit_tenant_dialog.dart';
import '../widgets/loading_button.dart';
import '../widgets/rent_receipt_widget.dart';
import 'web_download.dart';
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

typedef ReceiptWebDownloadCallback = Future<bool> Function(
  Uint8List bytes,
  String fileName,
);

typedef WhatsAppChatLauncherCallback = Future<bool> Function(Uri uri);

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
  static ReceiptWebDownloadCallback? webDownloadOverride;

  @visibleForTesting
  static WhatsAppChatLauncherCallback? whatsappChatLauncherOverride;

  @visibleForTesting
  static bool? forceWebWorkflowForTesting;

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

  static Future<bool> _downloadOrSaveBytes(
    Uint8List bytes,
    String fileName, {
    required bool useWebDownload,
  }) async {
    if (useWebDownload) {
      if (webDownloadOverride != null) {
        return webDownloadOverride!(bytes, fileName);
      }
      final ok = await triggerWebFileDownload(bytes, fileName);
      if (ok) return true;
      // Fallback on web only if direct anchor download failed.
      final shareFn = shareFilesOverride ??
          (List<XFile> files, {String? subject}) =>
              SharePlus.instance.share(ShareParams(files: files, subject: subject));
      await shareFn([
        XFile.fromData(bytes, mimeType: 'image/png', name: fileName),
      ], subject: 'Rent Receipt');
      return true;
    }

    Directory? targetDir;
    try {
      targetDir = await (tempDirOverride != null
          ? tempDirOverride!()
          : getDownloadsDirectory());
    } catch (_) {}
    targetDir ??= await getApplicationDocumentsDirectory();

    final file = File('${targetDir.path}/$fileName');
    await file.writeAsBytes(bytes, flush: true);
    return true;
  }

  /// Directly targets the tenant's WhatsApp conversation for sending the PNG
  /// receipt image:
  /// - Validates the tenant's phone using the same international E.164 rules
  ///   as WhatsApp Notify; shows a clear error (never a generic contact picker)
  ///   when missing/invalid.
  /// - On Android, uses `whatsapp_share_plus` with `phone` (`jid` extra) to
  ///   attach the PNG directly to the tenant's WhatsApp chat.
  /// - On Web/PWA (and iOS/Desktop, where OS/browser APIs prohibit direct
  ///   image attachment to a named WhatsApp chat), downloads/saves the PNG
  ///   receipt locally and opens the tenant's exact `https://wa.me/<e164>`
  ///   chat with clear guidance to attach the downloaded image (handling
  ///   browser popup blockers with a direct tap-to-open dialog).
  static Future<bool> sendReceiptViaWhatsApp(
    BuildContext context, {
    required ReceiptData data,
    GlobalKey? boundaryKey,
  }) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final phoneNorm = WhatsAppHelper.normalizePhone(data.recipientPhone);
    if (!phoneNorm.isValid ||
        phoneNorm.e164Digits == null ||
        phoneNorm.displayNumber == null) {
      if (context.mounted) {
        AppProvider? provider;
        try {
          provider = context.read<AppProvider>();
        } catch (_) {}
        final tenant = (data.tenantId != null && provider != null)
            ? provider.getTenant(data.tenantId!)
            : null;
        await showDialog<void>(
          context: context,
          builder: (dCtx) => AlertDialog(
            title: const Text('WhatsApp Number Required'),
            content: Text(
              phoneNorm.errorMessage ??
                  'No valid international WhatsApp number is saved for ${data.tenantName}.',
            ),
            actions: [
              if (tenant != null)
                OutlinedButton.icon(
                  onPressed: () {
                    Navigator.pop(dCtx);
                    showEditTenantDialog(context, tenant);
                  },
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: const Text('Update Contact Details'),
                ),
              TextButton(
                onPressed: () => Navigator.pop(dCtx),
                child: const Text('Close'),
              ),
            ],
          ),
        );
      } else {
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              phoneNorm.errorMessage ??
                  'No valid WhatsApp phone number is saved for ${data.tenantName}.',
            ),
            backgroundColor: AppTheme.danger,
          ),
        );
      }
      return false;
    }

    try {
      final bytes = await captureReceiptPng(
        context,
        data,
        boundaryKey: boundaryKey,
      );
      final fileName = buildFileName(data);
      final shareLabel =
          'Rent Receipt for ${data.tenantName} — ${data.periodLabel}';
      final useWebWorkflow = forceWebWorkflowForTesting ?? kIsWeb;

      // Native Android supports direct image attachment + `jid` recipient hint
      // via `whatsapp_share_plus` (verified in ShareIntentBuilder.kt).
      final canTryAndroidDirect =
          !useWebWorkflow &&
          (whatsappImageShareOverride != null || Platform.isAndroid);

      if (canTryAndroidDirect) {
        final dir = await (tempDirOverride ?? getTemporaryDirectory)();
        final file = File(
          '${dir.path}/${DateTime.now().millisecondsSinceEpoch}_$fileName',
        );
        await file.writeAsBytes(bytes, flush: true);

        var sentDirectly = false;
        try {
          if (whatsappImageShareOverride != null) {
            sentDirectly = await whatsappImageShareOverride!(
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
            sentDirectly = res.isSuccess;
          }
        } catch (_) {
          sentDirectly = false;
        }
        if (sentDirectly) return true;
        // Do NOT silently fall back to a generic contact picker; fall through
        // to the direct-chat + downloaded-receipt guidance workflow below.
      }

      // Web/PWA, iOS, Desktop, or Android when direct intent failed:
      // 1. Download/save the PNG receipt locally (no public upload, no text replacement).
      await _downloadOrSaveBytes(bytes, fileName, useWebDownload: useWebWorkflow);

      // 2. Open the exact tenant's WhatsApp chat via official wa.me link.
      final opened = await WhatsAppHelper.openWhatsAppChat(
        phone: phoneNorm.displayNumber!,
        preferWebLink: useWebWorkflow,
        launcher: whatsappChatLauncherOverride,
      );

      if (opened) {
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              'Receipt downloaded ($fileName). Attach it in ${data.tenantName}\'s WhatsApp chat.',
            ),
            backgroundColor: AppTheme.success,
            duration: const Duration(seconds: 5),
          ),
        );
        return true;
      }

      // Popup blocker or launch failure: give the owner a direct button (user
      // gesture bypasses browser popup blockers) and clear attachment guidance.
      if (context.mounted) {
        await showDialog<void>(
          context: context,
          builder: (dCtx) => AlertDialog(
            title: const Text('Open Tenant WhatsApp Chat'),
            content: Text(
              'Receipt image downloaded as "$fileName".\n\n'
              'Your browser or device prevented opening WhatsApp automatically. '
              'Tap "Open WhatsApp Chat" below to open ${data.tenantName} '
              '(${phoneNorm.displayNumber}), then attach the downloaded receipt image.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dCtx),
                child: const Text('Close'),
              ),
              FilledButton.icon(
                onPressed: () async {
                  Navigator.pop(dCtx);
                  final retryOk = await WhatsAppHelper.openWhatsAppChat(
                    phone: phoneNorm.displayNumber!,
                    preferWebLink: useWebWorkflow,
                    launcher: whatsappChatLauncherOverride,
                  );
                  if (!retryOk) {
                    messenger?.showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Could not open WhatsApp. Ensure WhatsApp is installed or popups are allowed.',
                        ),
                        backgroundColor: AppTheme.danger,
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.chat_outlined, size: 18),
                label: const Text('Open WhatsApp Chat'),
              ),
            ],
          ),
        );
      }
      return false;
    } catch (_) {
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Could not prepare receipt for WhatsApp — please try again'),
          backgroundColor: AppTheme.danger,
        ),
      );
      return false;
    }
  }

  /// Generates a high-resolution PNG receipt and opens native/browser generic
  /// image sharing. Kept separate from direct WhatsApp targeting.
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
            (whatsappImageShareOverride != null || Platform.isAndroid);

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
  /// direct browser download on web).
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
      final useWebDownload = forceWebWorkflowForTesting ?? kIsWeb;

      await _downloadOrSaveBytes(bytes, fileName, useWebDownload: useWebDownload);
      messenger?.showSnackBar(
        SnackBar(
          content: Text(
            useWebDownload
                ? 'Receipt image downloaded'
                : 'Receipt saved as $fileName',
          ),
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
    bool sendingWhatsApp = false;
    bool sharingReceipt = false;
    bool savingReceipt = false;

    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) {
          final busy = sendingWhatsApp || sharingReceipt || savingReceipt;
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
                        final whatsappButton = LoadingButton(
                          label: 'Send on WhatsApp',
                          loadingLabel: 'Opening WhatsApp...',
                          icon: Icons.chat_outlined,
                          backgroundColor: AppTheme.success,
                          expanded: true,
                          height: 46,
                          busy: sendingWhatsApp,
                          enabled: !busy,
                          onPressed: () async {
                            setDlg(() => sendingWhatsApp = true);
                            try {
                              await sendReceiptViaWhatsApp(
                                ctx,
                                data: data,
                                boundaryKey: receiptKey,
                              );
                            } finally {
                              if (ctx.mounted) {
                                setDlg(() => sendingWhatsApp = false);
                              }
                            }
                          },
                        );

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
                              whatsappButton,
                              const SizedBox(height: 8),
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
                            whatsappButton,
                            const SizedBox(height: 8),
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
