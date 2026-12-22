import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:open_filex/open_filex.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../models/scan_document.dart';
import '../state/app_state.dart';
import '../theme/papero_theme.dart';
import '../widgets/minimal_controls.dart';
import '../widgets/state_banner.dart';
import 'document_screen.dart';

class ExportsScreen extends StatefulWidget {
  final AppState state;

  const ExportsScreen({super.key, required this.state});

  @override
  State<ExportsScreen> createState() => _ExportsScreenState();
}

class _ExportsScreenState extends State<ExportsScreen> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _formatDate(DateTime dt) {
    final now = DateTime.now();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    if (now.year == dt.year && now.month == dt.month && now.day == dt.day) {
      return 'Today · $hh:$mm';
    }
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

  Future<void> _openPdf(PdfExportRecord record) async {
    final file = File(record.internalPath);
    if (!file.existsSync()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('PDF file could not be found on device.')),
      );
      return;
    }
    await OpenFilex.open(record.internalPath);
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

  Future<void> _printPdf(PdfExportRecord record) async {
    final file = File(record.internalPath);
    if (!file.existsSync()) return;
    final bytes = await file.readAsBytes();
    await Printing.layoutPdf(onLayout: (_) async => bytes);
  }

  Future<void> _confirmDelete(PdfExportRecord record) async {
    final c = PaperoColors.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Remove from history?',
          style: TextStyle(color: c.ink, fontSize: 17, fontWeight: FontWeight.w600),
        ),
        content: Text(
          'Deletes the in-app archive copy of "${record.fileName}". Copies already saved in Downloads/Papero remain in your phone storage.',
          style: TextStyle(color: c.inkSecondary, fontSize: 13.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: c.inkSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              'Remove',
              style: TextStyle(color: c.ink, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.state.deleteExport(record.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);

    return Scaffold(
      body: SafeArea(
        child: ListenableBuilder(
          listenable: widget.state,
          builder: (context, _) {
            final q = _query.trim().toLowerCase();
            final list = widget.state.exports.where((e) {
              if (q.isEmpty) return true;
              return e.fileName.toLowerCase().contains(q) ||
                  e.documentTitle.toLowerCase().contains(q);
            }).toList();

            return CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Exports',
                          style: Theme.of(context).textTheme.displaySmall,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'History of built PDFs · Saved to Downloads/Papero',
                          style: TextStyle(color: c.inkMuted, fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                    child: const StateBanner(
                      icon: HugeIcons.strokeRoundedFolderDownload,
                      title: 'Where your PDFs live',
                      message:
                          'On Android, every exported PDF is saved directly to Downloads/Papero/ so it appears in your Files app, and kept here as an offline backup.',
                    ),
                  ),
                ),
                if (widget.state.exports.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                      child: TextField(
                        controller: _searchController,
                        onChanged: (v) => setState(() => _query = v),
                        decoration: InputDecoration(
                          hintText: 'Search exported PDFs…',
                          prefixIcon: Padding(
                            padding: const EdgeInsets.all(14),
                            child: HugeIcon(
                              icon: HugeIcons.strokeRoundedSearch01,
                              size: 18,
                              color: c.inkMuted,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (list.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                      child: StateBanner(
                        icon: HugeIcons.strokeRoundedPdf02,
                        title: widget.state.exports.isEmpty
                            ? 'No PDFs exported yet'
                            : 'No matching exports',
                        message: widget.state.exports.isEmpty
                            ? 'Open a document in Library and tap Export PDF. Every build will appear here with its saved file path.'
                            : 'No exports match "$_query".',
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
                    sliver: SliverList.separated(
                      itemCount: list.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, index) {
                        final record = list[index];
                        final sourceExists =
                            widget.state.findDocument(record.documentId) != null;
                        return Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: c.surface,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 40,
                                    height: 40,
                                    decoration: BoxDecoration(
                                      color: c.ink,
                                      shape: BoxShape.circle,
                                    ),
                                    child: Center(
                                      child: HugeIcon(
                                        icon: HugeIcons.strokeRoundedPdf02,
                                        size: 18,
                                        color: c.bg,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          record.fileName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: c.ink,
                                            fontSize: 14.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${record.documentTitle} · ${record.pageCount} ${record.pageCount == 1 ? 'page' : 'pages'} · ${AppState.formatBytes(record.bytes)} · ${record.presetLabel}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: c.inkSecondary,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Remove from history',
                                    onPressed: () => _confirmDelete(record),
                                    icon: HugeIcon(
                                      icon: HugeIcons.strokeRoundedDelete02,
                                      size: 18,
                                      color: c.inkMuted,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              GestureDetector(
                                onTap: () => _copyLocation(record.savedLocation),
                                child: Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: c.surfaceHigh,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Row(
                                    children: [
                                      HugeIcon(
                                        icon: HugeIcons.strokeRoundedFolderOpen,
                                        size: 14,
                                        color: c.inkSecondary,
                                      ),
                                      const SizedBox(width: 7),
                                      Expanded(
                                        child: Text(
                                          record.savedLocation,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: c.inkSecondary,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      HugeIcon(
                                        icon: HugeIcons.strokeRoundedCopy01,
                                        size: 13,
                                        color: c.inkMuted,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                _formatDate(record.createdAt),
                                style: TextStyle(color: c.inkMuted, fontSize: 11.5),
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  MinimalPrimaryButton(
                                    label: 'Open',
                                    icon: HugeIcons.strokeRoundedView,
                                    compact: true,
                                    onPressed: () => _openPdf(record),
                                  ),
                                  MinimalPillChip(
                                    label: 'Share',
                                    icon: HugeIcons.strokeRoundedShare01,
                                    backgroundColor: c.surfaceHigh,
                                    onTap: () => _sharePdf(record),
                                  ),
                                  MinimalPillChip(
                                    label: 'Print',
                                    icon: HugeIcons.strokeRoundedPrinter,
                                    backgroundColor: c.surfaceHigh,
                                    onTap: () => _printPdf(record),
                                  ),
                                  if (sourceExists)
                                    MinimalPillChip(
                                      label: 'Open work',
                                      icon: HugeIcons.strokeRoundedFolderOpen,
                                      backgroundColor: c.surfaceHigh,
                                      onTap: () {
                                        Navigator.of(context).push(
                                          MaterialPageRoute(
                                            builder: (_) => DocumentScreen(
                                              state: widget.state,
                                              docId: record.documentId,
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
