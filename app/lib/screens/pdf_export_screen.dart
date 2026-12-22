import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:open_filex/open_filex.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../models/scan_document.dart';
import '../services/pdf_service.dart';
import '../state/app_state.dart';
import '../theme/papero_theme.dart';
import '../widgets/minimal_controls.dart';
import '../widgets/state_banner.dart';

class PdfExportScreen extends StatefulWidget {
  final AppState state;
  final String docId;

  const PdfExportScreen({
    super.key,
    required this.state,
    required this.docId,
  });

  @override
  State<PdfExportScreen> createState() => _PdfExportScreenState();
}

class _PdfExportScreenState extends State<PdfExportScreen> {
  late TextEditingController _nameController;
  late PdfPagePreset _pagePreset;
  late PdfQualityPreset _qualityPreset;
  bool _addMargin = false;
  bool _useRestored = true;
  bool _building = false;
  PdfExportRecord? _latestRecord;

  @override
  void initState() {
    super.initState();
    final doc = widget.state.findDocument(widget.docId);
    _nameController = TextEditingController(text: doc?.title ?? 'Papero Scan');
    _pagePreset = widget.state.defaultPdfPreset;
    _qualityPreset = widget.state.defaultQualityPreset;
    final history = widget.state.exportsForDocument(widget.docId);
    if (history.isNotEmpty) {
      _latestRecord = history.first;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  String _formatDate(DateTime dt) {
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final month = dt.month.toString().padLeft(2, '0');
    final day = dt.day.toString().padLeft(2, '0');
    return '$month/$day/${dt.year} · $hh:$mm';
  }

  Future<void> _copyLocation(String location) async {
    await Clipboard.setData(ClipboardData(text: location));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Copied path: $location')),
    );
  }

  Future<void> _buildPdf() async {
    setState(() => _building = true);
    try {
      final record = await widget.state.exportPdf(
        widget.docId,
        PdfExportOptions(
          fileName: _nameController.text.trim().isEmpty
              ? 'Papero Scan'
              : _nameController.text.trim(),
          pagePreset: _pagePreset,
          qualityPreset: _qualityPreset,
          marginPoints: _addMargin ? 24 : 0,
          useRestored: _useRestored,
        ),
      );
      if (!mounted) return;
      setState(() => _latestRecord = record);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved to ${record.savedLocation}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not create PDF: $e')),
      );
    } finally {
      if (mounted) setState(() => _building = false);
    }
  }

  Future<void> _sharePdf(PdfExportRecord record) async {
    if (!File(record.internalPath).existsSync()) return;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(record.internalPath, mimeType: 'application/pdf')],
        text: record.fileName,
      ),
    );
  }

  Future<void> _openPdf(PdfExportRecord record) async {
    if (!File(record.internalPath).existsSync()) return;
    await OpenFilex.open(record.internalPath);
  }

  Future<void> _printPdf(PdfExportRecord record) async {
    final file = File(record.internalPath);
    if (!file.existsSync()) return;
    final bytes = await file.readAsBytes();
    await Printing.layoutPdf(onLayout: (_) async => bytes);
  }

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);

    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final doc = widget.state.findDocument(widget.docId);
        final pageCount = doc?.pages.length ?? 0;
        final history = widget.state.exportsForDocument(widget.docId);
        final active = _latestRecord ?? (history.isNotEmpty ? history.first : null);

        return Scaffold(
          appBar: AppBar(
            leading: IconButton(
              icon: HugeIcon(
                icon: HugeIcons.strokeRoundedArrowLeft01,
                size: 22,
                color: c.ink,
              ),
              onPressed: () => Navigator.of(context).pop(),
            ),
            title: const Text('Export PDF'),
          ),
          body: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
                  children: [
                    if (active != null) ...[
                      StateBanner(
                        icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                        inverted: true,
                        title: 'PDF saved offline',
                        message:
                            '${active.fileName} · ${active.pageCount} ${active.pageCount == 1 ? 'page' : 'pages'} · ${AppState.formatBytes(active.bytes)}',
                      ),
                      const SizedBox(height: 10),
                      GestureDetector(
                        onTap: () => _copyLocation(active.savedLocation),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            color: c.surface,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            children: [
                              HugeIcon(
                                icon: HugeIcons.strokeRoundedFolderOpen,
                                size: 16,
                                color: c.inkSecondary,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  active.savedLocation,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: c.ink,
                                    fontSize: 12.2,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              MinimalPillChip(
                                label: 'Copy path',
                                icon: HugeIcons.strokeRoundedCopy01,
                                backgroundColor: c.surfaceHigh,
                                onTap: () => _copyLocation(active.savedLocation),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: MinimalPrimaryButton(
                              label: 'Open',
                              icon: HugeIcons.strokeRoundedView,
                              secondary: true,
                              compact: true,
                              onPressed: () => _openPdf(active),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: MinimalPrimaryButton(
                              label: 'Share',
                              icon: HugeIcons.strokeRoundedShare01,
                              secondary: true,
                              compact: true,
                              onPressed: () => _sharePdf(active),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: MinimalPrimaryButton(
                              label: 'Print',
                              icon: HugeIcons.strokeRoundedPrinter,
                              secondary: true,
                              compact: true,
                              onPressed: () => _printPdf(active),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 22),
                    ],
                    Text('File name',
                        style: Theme.of(context).textTheme.labelMedium),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _nameController,
                      decoration: const InputDecoration(hintText: 'Papero Scan'),
                    ),
                    const SizedBox(height: 20),
                    Text('Page size',
                        style: Theme.of(context).textTheme.labelMedium),
                    const SizedBox(height: 8),
                    MinimalSegmented<PdfPagePreset>(
                      selected: _pagePreset,
                      items: const [
                        (PdfPagePreset.autoMatch, 'Match scan'),
                        (PdfPagePreset.a4, 'A4'),
                        (PdfPagePreset.letter, 'Letter'),
                      ],
                      onChanged: (v) => setState(() => _pagePreset = v),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      switch (_pagePreset) {
                        PdfPagePreset.autoMatch =>
                          'Each PDF page preserves the exact proportions of its scan.',
                        PdfPagePreset.a4 =>
                          'Standard 210 × 297 mm sheet, automatically rotated for landscape scans.',
                        PdfPagePreset.letter =>
                          'Standard 8.5 × 11 in sheet, automatically rotated for landscape scans.',
                      },
                      style: TextStyle(color: c.inkMuted, fontSize: 12),
                    ),
                    const SizedBox(height: 20),
                    Text('Quality & size',
                        style: Theme.of(context).textTheme.labelMedium),
                    const SizedBox(height: 8),
                    MinimalSegmented<PdfQualityPreset>(
                      selected: _qualityPreset,
                      items: const [
                        (PdfQualityPreset.compact, 'Compact'),
                        (PdfQualityPreset.balanced, 'Balanced'),
                        (PdfQualityPreset.high, 'High'),
                      ],
                      onChanged: (v) => setState(() => _qualityPreset = v),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      switch (_qualityPreset) {
                        PdfQualityPreset.compact =>
                          'Smaller file size for quick messaging (1400 px edge).',
                        PdfQualityPreset.balanced =>
                          'Recommended for reading and sharing (1900 px edge).',
                        PdfQualityPreset.high =>
                          'Maximum sharpness for printing and archiving (2600 px edge).',
                      },
                      style: TextStyle(color: c.inkMuted, fontSize: 12),
                    ),
                    const SizedBox(height: 18),
                    MinimalToggleRow(
                      icon: HugeIcons.strokeRoundedSparkles,
                      title: 'Use enhanced pages',
                      subtitle:
                          'Turn off to export the untouched original photos instead.',
                      value: _useRestored,
                      onChanged: (v) => setState(() => _useRestored = v),
                    ),
                    const SizedBox(height: 10),
                    MinimalToggleRow(
                      icon: HugeIcons.strokeRoundedCrop,
                      title: 'Add subtle print margin',
                      subtitle:
                          'Adds clean breathing room around each page inside the PDF.',
                      value: _addMargin,
                      onChanged: (v) => setState(() => _addMargin = v),
                    ),
                    if (history.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      Text(
                        'Build history for this document',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      const SizedBox(height: 10),
                      for (final record in history) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: c.surface,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                record.fileName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: c.ink,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${_formatDate(record.createdAt)} · ${AppState.formatBytes(record.bytes)} · ${record.presetLabel}',
                                style: TextStyle(color: c.inkMuted, fontSize: 11.5),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                record.savedLocation,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: c.inkSecondary,
                                  fontSize: 11.5,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  MinimalPillChip(
                                    label: 'Open',
                                    icon: HugeIcons.strokeRoundedView,
                                    backgroundColor: c.surfaceHigh,
                                    onTap: () => _openPdf(record),
                                  ),
                                  const SizedBox(width: 8),
                                  MinimalPillChip(
                                    label: 'Share',
                                    icon: HugeIcons.strokeRoundedShare01,
                                    backgroundColor: c.surfaceHigh,
                                    onTap: () => _sharePdf(record),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: SizedBox(
                    width: double.infinity,
                    child: MinimalPrimaryButton(
                      label: active == null ? 'Build PDF' : 'Build new PDF',
                      icon: HugeIcons.strokeRoundedPdf02,
                      loading: _building,
                      onPressed: pageCount == 0 ? null : _buildPdf,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
