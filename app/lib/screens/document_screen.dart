import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';

import '../models/scan_document.dart';
import '../state/app_state.dart';
import '../theme/papero_theme.dart';
import '../widgets/minimal_controls.dart';
import '../widgets/state_banner.dart';
import 'page_editor_screen.dart';
import 'pdf_export_screen.dart';

class DocumentScreen extends StatefulWidget {
  final AppState state;
  final String docId;

  const DocumentScreen({
    super.key,
    required this.state,
    required this.docId,
  });

  @override
  State<DocumentScreen> createState() => _DocumentScreenState();
}

class _DocumentScreenState extends State<DocumentScreen> {
  final _picker = ImagePicker();
  bool _gridView = false;

  Future<void> _addFromCamera() async {
    try {
      final photo = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 96,
      );
      if (photo == null) return;
      await widget.state.addPagesToDocument(widget.docId, [photo.path]);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Page added to this document.'),
          action: SnackBarAction(
            label: 'Scan next',
            textColor: PaperoColors.of(context).bg,
            onPressed: _addFromCamera,
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Camera is unavailable here. Add images instead.'),
        ),
      );
    }
  }

  Future<void> _addFromGallery() async {
    try {
      final picked = await _picker.pickMultiImage(imageQuality: 96);
      if (picked.isEmpty) return;
      final added = await widget.state.addPagesToDocument(
        widget.docId,
        picked.map((x) => x.path).toList(),
      );
      if (!mounted || added.isEmpty) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Added ${added.length} page${added.length == 1 ? '' : 's'} to this document.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open gallery: $e')),
      );
    }
  }

  Future<void> _rename(ScanDocument doc) async {
    final c = PaperoColors.of(context);
    final controller = TextEditingController(text: doc.title);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Rename document',
          style: TextStyle(color: c.ink, fontSize: 17, fontWeight: FontWeight.w600),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Document title'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancel', style: TextStyle(color: c.inkSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: Text(
              'Save',
              style: TextStyle(color: c.ink, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    controller.dispose();
    if (updated != null && updated.trim().isNotEmpty) {
      await widget.state.renameDocument(doc.id, updated);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);

    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final doc = widget.state.findDocument(widget.docId);
        if (doc == null) {
          return Scaffold(
            appBar: AppBar(),
            body: const Center(child: Text('Document removed.')),
          );
        }

        final processing = doc.processingCount;
        final reviews = doc.reviewCount;
        final docExports = widget.state.exportsForDocument(doc.id);
        final lastExport = docExports.isNotEmpty ? docExports.first : null;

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
            title: GestureDetector(
              onTap: () => _rename(doc),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(doc.title, overflow: TextOverflow.ellipsis),
                  ),
                  const SizedBox(width: 6),
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedEdit02,
                    size: 15,
                    color: c.inkMuted,
                  ),
                ],
              ),
            ),
            actions: [
              IconButton(
                tooltip: 'Re-analyze all pages',
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedRefresh,
                  size: 20,
                  color: c.ink,
                ),
                onPressed: processing > 0
                    ? null
                    : () => widget.state.reprocessDocument(doc.id),
              ),
            ],
          ),
          body: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                  children: [
                    if (processing > 0)
                      StateBanner(
                        icon: HugeIcons.strokeRoundedSparkles,
                        loading: true,
                        title:
                            'Processing $processing page${processing == 1 ? '' : 's'} offline…',
                        message: doc.matchMargins && doc.pages.length > 1
                            ? 'Analyzing pages one-by-one so recurring layouts share even margins.'
                            : 'Auto-straightening, flattening shadows, and applying tone.',
                      )
                    else if (reviews > 0)
                      StateBanner(
                        icon: HugeIcons.strokeRoundedAlertCircle,
                        title: '$reviews page${reviews == 1 ? '' : 's'} worth checking',
                        message:
                            'Tap any flagged page below to compare Before / After, rotate, or adjust corners.',
                      )
                    else if (doc.pages.isNotEmpty)
                      StateBanner(
                        icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                        title:
                            'All ${doc.pages.length} page${doc.pages.length == 1 ? '' : 's'} ready',
                        message: doc.matchMargins && doc.pages.length > 1
                            ? 'Tap any page to edit or navigate Prev / Next. Drag rows in List view to reorder.'
                            : 'Tap any page to inspect Before / After or fine-tune color and tone.',
                      ),
                    const SizedBox(height: 12),
                    // Prominent top action bar for adding multiple pages right away
                    Row(
                      children: [
                        Expanded(
                          child: MinimalPrimaryButton(
                            label: 'Scan page',
                            icon: HugeIcons.strokeRoundedCameraAdd01,
                            secondary: true,
                            compact: true,
                            onPressed: _addFromCamera,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: MinimalPrimaryButton(
                            label: 'Add images',
                            icon: HugeIcons.strokeRoundedImageAdd01,
                            secondary: true,
                            compact: true,
                            onPressed: _addFromGallery,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Tooltip(
                          message: _gridView ? 'Switch to list view' : 'Switch to grid view',
                          child: Material(
                            color: c.surface,
                            shape: const CircleBorder(),
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: () => setState(() => _gridView = !_gridView),
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: HugeIcon(
                                  icon: _gridView
                                      ? HugeIcons.strokeRoundedLeftToRightListBullet
                                      : HugeIcons.strokeRoundedGridView,
                                  size: 18,
                                  color: c.ink,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (lastExport != null) ...[
                      const SizedBox(height: 12),
                      Material(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(999),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () => OpenFilex.open(lastExport.internalPath),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                HugeIcon(
                                  icon: HugeIcons.strokeRoundedFolderOpen,
                                  size: 15,
                                  color: c.inkSecondary,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Last PDF: ${lastExport.savedLocation}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: c.inkSecondary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'Open',
                                  style: TextStyle(
                                    color: c.ink,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    if (doc.pages.length > 1) ...[
                      MinimalToggleRow(
                        icon: HugeIcons.strokeRoundedLayers01,
                        title: 'Match margins across pages',
                        subtitle:
                            'Groups pages with similar proportions to align text blocks consistently.',
                        value: doc.matchMargins,
                        onChanged: (v) =>
                            widget.state.toggleMatchMargins(doc.id, v),
                      ),
                      const SizedBox(height: 14),
                    ],
                    if (doc.pages.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(top: 16),
                        child: StateBanner(
                          icon: HugeIcons.strokeRoundedFile02,
                          title: 'No pages yet',
                          message:
                              'Use Scan page or Add images above to add pages to this document.',
                        ),
                      )
                    else if (_gridView)
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.72,
                        ),
                        itemCount: doc.pages.length,
                        itemBuilder: (context, index) {
                          final page = doc.pages[index];
                          return _PageGridCard(
                            index: index,
                            page: page,
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => PageEditorScreen(
                                    state: widget.state,
                                    docId: doc.id,
                                    pageId: page.id,
                                  ),
                                ),
                              );
                            },
                            onRotate: () =>
                                widget.state.rotatePage(doc.id, page.id, 1),
                            onDelete: () =>
                                widget.state.deletePage(doc.id, page.id),
                          );
                        },
                      )
                    else
                      ReorderableListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        buildDefaultDragHandles: false,
                        itemCount: doc.pages.length,
                        onReorderItem: (oldIndex, newIndex) =>
                            widget.state.reorderPages(doc.id, oldIndex, newIndex),
                        proxyDecorator: (child, index, animation) => Material(
                          color: Colors.transparent,
                          elevation: 0,
                          child: child,
                        ),
                        itemBuilder: (context, index) {
                          final page = doc.pages[index];
                          return Padding(
                            key: ValueKey(page.id),
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _PageRowTile(
                              index: index,
                              page: page,
                              onTap: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => PageEditorScreen(
                                      state: widget.state,
                                      docId: doc.id,
                                      pageId: page.id,
                                    ),
                                  ),
                                );
                              },
                              onRotate: () =>
                                  widget.state.rotatePage(doc.id, page.id, 1),
                              onDelete: () =>
                                  widget.state.deletePage(doc.id, page.id),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
                  child: SizedBox(
                    width: double.infinity,
                    child: MinimalPrimaryButton(
                      label: doc.pages.isEmpty
                          ? 'Add a page first'
                          : 'Export PDF (${doc.pages.length} ${doc.pages.length == 1 ? 'page' : 'pages'})',
                      icon: HugeIcons.strokeRoundedPdf02,
                      onPressed: doc.pages.isEmpty || processing > 0
                          ? null
                          : () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => PdfExportScreen(
                                    state: widget.state,
                                    docId: doc.id,
                                  ),
                                ),
                              );
                            },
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

class _PageGridCard extends StatelessWidget {
  final int index;
  final ScanPage page;
  final VoidCallback onTap;
  final VoidCallback onRotate;
  final VoidCallback onDelete;

  const _PageGridCard({
    required this.index,
    required this.page,
    required this.onTap,
    required this.onRotate,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);
    final previewPath =
        page.thumbnailPath ?? page.restoredPath ?? page.originalPath;
    final hasFile = File(previewPath).existsSync();
    final isBusy = page.status == PageStatus.queued ||
        page.status == PageStatus.analyzing ||
        page.status == PageStatus.restoring;

    return Material(
      color: c.surface,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(
                    color: c.surfaceHigh,
                    child: hasFile
                        ? Image.file(
                            File(previewPath),
                            key: ValueKey('${page.id}_v${page.renderRevision}'),
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                          )
                        : null,
                  ),
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: c.ink,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '${index + 1}',
                        style: TextStyle(
                          color: c.bg,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  if (page.needsReview)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: c.bg.withValues(alpha: 0.9),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'Review',
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  if (isBusy)
                    Container(
                      color: c.bg.withValues(alpha: 0.55),
                      child: const Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 1.8),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      page.enhanceMode.label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.inkSecondary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Rotate 90° clockwise',
                    onPressed: isBusy ? null : onRotate,
                    icon: HugeIcon(
                      icon: HugeIcons.strokeRoundedRotateClockwise,
                      size: 16,
                      color: c.inkSecondary,
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Remove page',
                    onPressed: onDelete,
                    icon: HugeIcon(
                      icon: HugeIcons.strokeRoundedDelete02,
                      size: 16,
                      color: c.inkMuted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PageRowTile extends StatelessWidget {
  final int index;
  final ScanPage page;
  final VoidCallback onTap;
  final VoidCallback onRotate;
  final VoidCallback onDelete;

  const _PageRowTile({
    required this.index,
    required this.page,
    required this.onTap,
    required this.onRotate,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);
    final previewPath =
        page.thumbnailPath ?? page.restoredPath ?? page.originalPath;
    final hasFile = File(previewPath).existsSync();
    final isBusy = page.status == PageStatus.queued ||
        page.status == PageStatus.analyzing ||
        page.status == PageStatus.restoring;

    return Material(
      color: c.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              ReorderableDragStartListener(
                index: index,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 16),
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedDragDropVertical,
                    size: 16,
                    color: c.inkMuted,
                  ),
                ),
              ),
              Container(
                width: 48,
                height: 64,
                decoration: BoxDecoration(
                  color: c.surfaceHigh,
                  borderRadius: BorderRadius.circular(8),
                ),
                clipBehavior: Clip.antiAlias,
                child: hasFile
                    ? Image.file(
                        File(previewPath),
                        key: ValueKey('${page.id}_v${page.renderRevision}'),
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                      )
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'Page ${index + 1}',
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (page.needsReview) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: c.ink,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'Review',
                              style: TextStyle(
                                color: c.bg,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      isBusy
                          ? page.statusLabel
                          : (page.diagnostics?.summary ?? page.statusLabel),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.inkSecondary,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Rotate 90° clockwise',
                onPressed: isBusy ? null : onRotate,
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedRotateClockwise,
                  size: 18,
                  color: c.inkSecondary,
                ),
              ),
              IconButton(
                tooltip: 'Remove page',
                onPressed: onDelete,
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedDelete02,
                  size: 18,
                  color: c.inkMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
