import 'dart:io';

import 'package:flutter/material.dart';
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
  String? _exportedPath;
  int? _exportedBytes;

  @override
  void initState() {
    super.initState();
    final doc = widget.state.findDocument(widget.docId);
    _nameController = TextEditingController(text: doc?.title ?? 'Papero Scan');
    _pagePreset = widget.state.defaultPdfPreset;
    _qualityPreset = widget.state.defaultQualityPreset;
    if (doc?.lastPdfPath != null && File(doc!.lastPdfPath!).existsSync()) {
      _exportedPath = doc.lastPdfPath;
      _exportedBytes = File(doc.lastPdfPath!).lengthSync();
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _buildPdf() async {
    setState(() => _building = true);
    try {
      final result = await widget.state.exportPdf(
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
      setState(() {
        _exportedPath = result.path;
        _exportedBytes = result.bytes;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not create PDF: $e')),
      );
    } finally {
      if (mounted) setState(() => _building = false);
    }
  }

  Future<void> _sharePdf() async {
    if (_exportedPath == null) return;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(_exportedPath!, mimeType: 'application/pdf')],
        text: _nameController.text.trim(),
      ),
    );
  }

  Future<void> _openPdf() async {
    if (_exportedPath == null) return;
    await OpenFilex.open(_exportedPath!);
  }

  Future<void> _printPdf() async {
    if (_exportedPath == null) return;
    final bytes = await File(_exportedPath!).readAsBytes();
    await Printing.layoutPdf(onLayout: (_) async => bytes);
  }

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);
    final doc = widget.state.findDocument(widget.docId);
    final pageCount = doc?.pages.length ?? 0;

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
                if (_exportedPath != null) ...[
                  StateBanner(
                    icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                    inverted: true,
                    title: 'PDF saved offline',
                    message:
                        '$pageCount ${pageCount == 1 ? 'page' : 'pages'} · ${_exportedBytes != null ? AppState.formatBytes(_exportedBytes!) : ''}',
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: MinimalPrimaryButton(
                          label: 'Open',
                          icon: HugeIcons.strokeRoundedView,
                          secondary: true,
                          onPressed: _openPdf,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: MinimalPrimaryButton(
                          label: 'Share',
                          icon: HugeIcons.strokeRoundedShare01,
                          secondary: true,
                          onPressed: _sharePdf,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: MinimalPrimaryButton(
                          label: 'Print',
                          icon: HugeIcons.strokeRoundedPrinter,
                          secondary: true,
                          onPressed: _printPdf,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                ],
                Text('File name', style: Theme.of(context).textTheme.labelMedium),
                const SizedBox(height: 8),
                TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(hintText: 'Papero Scan'),
                ),
                const SizedBox(height: 20),
                Text('Page size', style: Theme.of(context).textTheme.labelMedium),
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
                Text('Quality & size', style: Theme.of(context).textTheme.labelMedium),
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
                  title: 'Use restored pages',
                  subtitle:
                      'Turn off to export the untouched original photos instead.',
                  value: _useRestored,
                  onChanged: (v) => setState(() => _useRestored = v),
                ),
                const SizedBox(height: 10),
                MinimalToggleRow(
                  icon: HugeIcons.strokeRoundedCrop,
                  title: 'Add subtle print margin',
                  subtitle: 'Adds clean breathing room around each page inside the PDF.',
                  value: _addMargin,
                  onChanged: (v) => setState(() => _addMargin = v),
                ),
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
                  label: _exportedPath == null ? 'Build PDF' : 'Rebuild PDF',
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
  }
}
