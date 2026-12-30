import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../providers/app_provider.dart';
import '../theme.dart';
import '../utils/error_mapper.dart';
import 'app_header_bar.dart';
import 'app_loading.dart';

/// Helpers shared by the move-in form and the tenant details page for the
/// documents stored on a tenant. Each document is one picked file with:
///   name     – display name of the attachment (user supplied)
///   fileName – original file name
///   type     – 'pdf' or 'image'
///   mime     – detected mime type
///   data     – base64 encoded bytes
String documentMime(Map<String, String> doc) {
  final mime = doc['mime'];
  if (mime != null && mime.isNotEmpty) return mime;
  final type = doc['type'] ?? '';
  if (type.contains('/')) return type;
  return _mimeForName(doc['fileName'] ?? doc['name'] ?? '');
}

String _mimeForName(String name) {
  final n = name.toLowerCase();
  if (n.endsWith('.pdf')) return 'application/pdf';
  if (n.endsWith('.png')) return 'image/png';
  if (n.endsWith('.gif')) return 'image/gif';
  if (n.endsWith('.webp')) return 'image/webp';
  if (n.endsWith('.bmp')) return 'image/bmp';
  if (n.endsWith('.heic') || n.endsWith('.heif')) return 'image/heic';
  return 'image/jpeg';
}

bool isPdfDocument(Map<String, String> doc) => documentMime(doc) == 'application/pdf';

String formatFileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String _documentSize(Map<String, String> doc) {
  final sizeNum = int.tryParse(doc['size'] ?? '');
  if (sizeNum != null && sizeNum > 0) return formatFileSize(sizeNum);
  final raw = doc['data'];
  if (raw == null || raw.isEmpty) return '';
  final pad = raw.endsWith('==') ? 2 : (raw.endsWith('=') ? 1 : 0);
  final approxBytes = (((raw.length * 3) ~/ 4) - pad).clamp(0, 1 << 30);
  return formatFileSize(approxBytes);
}

/// Opens the system file picker, then a small dialog asking for the document
/// name. Returns the picked documents (already base64 encoded).
Future<List<Map<String, String>>> pickDocuments(
  BuildContext context, {
  String? suggestedName,
}) async {
  final nameCtrl = TextEditingController(text: suggestedName ?? '');
  final name = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Text('Add Document'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(
          controller: nameCtrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Document name',
            hintText: 'e.g. Aadhaar, Rent Agreement',
          ),
        ),
        const SizedBox(height: 12),
        Text(
          'You can pick one or more images/PDF files next.',
          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: AppTheme.accent, foregroundColor: Colors.white),
          onPressed: () => Navigator.pop(ctx, nameCtrl.text.trim()),
          child: const Text('Choose Files'),
        ),
      ],
    ),
  );
  nameCtrl.dispose();
  if (name == null) return const [];

  List<PlatformFile> files;
  try {
    files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp', 'heic', 'heif'],
    );
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Could not open the file picker'),
        backgroundColor: AppTheme.danger,
      ));
    }
    return const [];
  }
  if (files.isEmpty) return const [];

  final docs = <Map<String, String>>[];
  for (final file in files) {
    final bytes = await file.readAsBytes();
    if (bytes.length > 10 * 1024 * 1024) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${file.name} is larger than 10 MB'),
          backgroundColor: AppTheme.warning,
        ));
      }
      continue;
    }
    final mime = _mimeForName(file.name);
    final displayName = name.isNotEmpty
        ? name
        : file.name.replaceAll(RegExp(r'\.[^.]+$'), '');
    docs.add({
      'name': displayName,
      'fileName': file.name,
      'type': mime == 'application/pdf' ? 'pdf' : 'image',
      'mime': mime,
      'size': '${bytes.length}',
      'hasData': 'true',
      'data': base64Encode(bytes),
    });
  }
  return docs;
}

/// Card-less editor used inside forms (move-in) and inside a card
/// (tenant details).
class DocumentsEditor extends StatefulWidget {
  final List<Map<String, String>> documents;
  final FutureOr<void> Function(List<Map<String, String>>) onChanged;
  final Future<void> Function(List<Map<String, String>> added)? onAddDocuments;
  final Future<void> Function(Map<String, String> doc, int index)? onRemoveDocument;
  final int? tenantId;
  final String emptyText;
  final bool showHeader;

  const DocumentsEditor({
    super.key,
    required this.documents,
    required this.onChanged,
    this.onAddDocuments,
    this.onRemoveDocument,
    this.tenantId,
    this.emptyText = 'No documents attached',
    this.showHeader = true,
  });

  @override
  State<DocumentsEditor> createState() => _DocumentsEditorState();
}

class _DocumentsEditorState extends State<DocumentsEditor> {
  bool _picking = false;
  String? _busyMessage;

  bool get _busy => _picking || _busyMessage != null;

  Future<void> _applyChange(
    List<Map<String, String>> updated,
    String loadingMessage,
  ) async {
    setState(() => _busyMessage = loadingMessage);
    try {
      await widget.onChanged(updated);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ErrorMapper.friendly(e, action: 'update documents')),
            backgroundColor: AppTheme.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busyMessage = null);
    }
  }

  Future<void> _add(BuildContext context) async {
    if (_busy) return;
    setState(() {
      _picking = true;
      _busyMessage = 'Preparing document...';
    });
    try {
      final picked = await pickDocuments(context);
      if (picked.isEmpty) return;
      if (mounted) setState(() => _busyMessage = 'Saving documents...');
      if (widget.onAddDocuments != null) {
        await widget.onAddDocuments!(picked);
      } else {
        await widget.onChanged([...widget.documents, ...picked]);
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ErrorMapper.friendly(e, action: 'upload documents')),
            backgroundColor: AppTheme.danger,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _picking = false;
          _busyMessage = null;
        });
      }
    }
  }

  Future<void> _remove(int index) async {
    if (_busy) return;
    final doc = widget.documents[index];
    final label = doc['name'] ?? doc['fileName'] ?? 'this document';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('Remove Document'),
        content: Text('Remove "$label"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dCtx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dCtx, true),
            style: TextButton.styleFrom(foregroundColor: AppTheme.danger),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    if (widget.onRemoveDocument != null) {
      setState(() => _busyMessage = 'Removing document...');
      try {
        await widget.onRemoveDocument!(doc, index);
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(e.toString()),
              backgroundColor: AppTheme.danger,
            ),
          );
        }
      } finally {
        if (mounted) setState(() => _busyMessage = null);
      }
      return;
    }
    final updated = [...widget.documents]..removeAt(index);
    await _applyChange(updated, 'Removing document...');
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (widget.showHeader)
        AppTheme.sectionHeader(
          'Documents',
          icon: Icons.folder_outlined,
          trailing: TextButton.icon(
            onPressed: _busy ? null : () => _add(context),
            icon: _busy
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.attach_file, size: 18),
            label: Text(_busy ? 'Working...' : 'Add'),
          ),
        )
      else
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _busy ? null : () => _add(context),
            icon: _busy
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.attach_file, size: 18),
            label: Text(_busy ? (_busyMessage ?? 'Working...') : 'Add Document'),
          ),
        ),
      if (_busyMessage != null) ...[
        const SizedBox(height: 6),
        InlineLoadingPill(message: _busyMessage!),
        const SizedBox(height: 6),
      ],
      if (widget.documents.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Text(widget.emptyText, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13)),
        )
      else
        ...widget.documents.asMap().entries.map((entry) {
          final index = entry.key;
          final doc = entry.value;
          final pdf = isPdfDocument(doc);
          final fileName = doc['fileName'] ?? doc['name'] ?? 'Document';
          final size = _documentSize(doc);
          return ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: (pdf ? AppTheme.danger : AppTheme.primary).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(pdf ? Icons.picture_as_pdf : Icons.image,
                  size: 20, color: pdf ? AppTheme.danger : AppTheme.primary),
            ),
            title: Text(doc['name'] ?? fileName, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
            subtitle: Text(
              [fileName, if (size.isNotEmpty) size].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
            ),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                icon: const Icon(Icons.visibility, size: 20),
                tooltip: 'View',
                onPressed: _busy
                    ? null
                    : () => DocumentViewer.open(
                          context,
                          doc,
                          tenantId: widget.tenantId,
                          docIndex: index,
                        ),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, size: 20, color: AppTheme.danger),
                tooltip: 'Remove',
                onPressed: _busy ? null : () => _remove(index),
              ),
            ]),
          );
        }),
      if (widget.documents.isEmpty && widget.showHeader)
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _busy ? null : () => _add(context),
            icon: const Icon(Icons.attach_file, size: 18),
            label: Text(_busy ? (_busyMessage ?? 'Working...') : 'Add Document'),
          ),
        ),
    ]);
  }
}

class DocumentViewer extends StatefulWidget {
  final Map<String, String> doc;
  final int? tenantId;
  final int? docIndex;

  const DocumentViewer({
    super.key,
    required this.doc,
    this.tenantId,
    this.docIndex,
  });

  static void open(
    BuildContext context,
    Map<String, String> doc, {
    int? tenantId,
    int? docIndex,
  }) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DocumentViewer(
          doc: doc,
          tenantId: tenantId,
          docIndex: docIndex,
        ),
      ),
    );
  }

  @override
  State<DocumentViewer> createState() => _DocumentViewerState();
}

class _DocumentViewerState extends State<DocumentViewer> {
  late Map<String, String> _doc = widget.doc;
  bool _loading = false;
  String? _loadError;
  bool _sharing = false;
  int? _initialSessionGen;
  bool _closingOnSessionChange = false;

  @override
  void initState() {
    super.initState();
    final hasInline = (_doc['data'] ?? '').isNotEmpty;
    final genuinelyEmpty = _doc['hasData'] == 'false';
    if (!hasInline && !genuinelyEmpty && widget.tenantId != null) {
      _fetchOnDemand();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    AppProvider? provider;
    try {
      provider = context.watch<AppProvider>();
    } catch (_) {
      provider = null;
    }
    if (provider == null) return;
    final currentGen = provider.sessionGen;
    _initialSessionGen ??= currentGen;
    if (currentGen != _initialSessionGen && !_closingOnSessionChange) {
      // Account switched or logged out while viewer was open: clear bytes
      // immediately and close the viewer so previous account data is never shown.
      _closingOnSessionChange = true;
      _doc = const {};
      _loading = false;
      _loadError = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).maybePop();
      });
    }
  }

  Future<void> _fetchOnDemand() async {
    if (widget.tenantId == null || _closingOnSessionChange) return;
    final provider = context.read<AppProvider>();
    final startGen = provider.sessionGen;
    _initialSessionGen ??= startGen;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final loaded = await provider.loadTenantDocument(
        widget.tenantId!,
        _doc,
        docIndex: widget.docIndex,
      );
      if (!mounted || _closingOnSessionChange || provider.sessionGen != startGen) {
        return;
      }
      setState(() {
        _doc = loaded;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || _closingOnSessionChange || provider.sessionGen != startGen) {
        return;
      }
      setState(() {
        _loading = false;
        _loadError = ErrorMapper.friendly(e, action: 'load document');
      });
    }
  }

  Uint8List get _bytes {
    try {
      return base64Decode(_doc['data'] ?? '');
    } catch (_) {
      return Uint8List(0);
    }
  }

  String get _name => _doc['fileName'] ?? _doc['name'] ?? 'Document';

  Future<void> _share() async {
    if (_sharing || _loading) return;
    final bytes = _bytes;
    if (bytes.isEmpty) return;
    setState(() => _sharing = true);
    try {
      await SharePlus.instance.share(ShareParams(files: [
        XFile.fromData(bytes, mimeType: documentMime(_doc), name: _name),
      ], text: _doc['name'] ?? _name));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not share document'),
            backgroundColor: AppTheme.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _loading ? Uint8List(0) : _bytes;
    final pdf = isPdfDocument(_doc);
    return Scaffold(
      appBar: AppHeaderBar(
        title: _doc['name'] ?? _name,
        actions: [
          IconButton(
            icon: _sharing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.share_rounded),
            tooltip: _sharing ? 'Sharing...' : 'Share',
            onPressed: (_sharing || _loading || bytes.isEmpty) ? null : _share,
          ),
        ],
      ),
      body: _loading
          ? const Center(
              child: InlineLoadingPill(message: 'Loading document...'),
            )
          : _loadError != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.cloud_off_rounded,
                          size: 36,
                          color: AppTheme.textSecondary,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _loadError!,
                          textAlign: TextAlign.center,
                          style: AppTheme.secondaryStyle(fontSize: 13.5),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _fetchOnDemand,
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                )
              : bytes.isEmpty
                  ? const Center(child: Text('This document has no data'))
                  : pdf
                      ? PdfPreview(
                          build: (format) async => bytes,
                          loadingWidget: const Center(
                            child: InlineLoadingPill(message: 'Loading PDF preview...'),
                          ),
                          canChangePageFormat: false,
                          canChangeOrientation: false,
                          canDebug: false,
                          allowPrinting: false,
                          allowSharing: false,
                          pdfFileName: _name,
                        )
                      : InteractiveViewer(
                          minScale: 0.5,
                          maxScale: 4,
                          child: Center(
                            child: Image.memory(
                              bytes,
                              fit: BoxFit.contain,
                              errorBuilder: (_, _, _) => const Center(child: Text('Cannot display document')),
                            ),
                          ),
                        ),
    );
  }
}
