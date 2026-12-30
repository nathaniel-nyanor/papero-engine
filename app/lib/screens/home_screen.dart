import 'dart:io';

import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image_picker/image_picker.dart';

import '../models/scan_document.dart';
import '../state/app_state.dart';
import '../theme/papero_theme.dart';
import '../widgets/minimal_controls.dart';
import '../widgets/state_banner.dart';
import 'document_screen.dart';

class HomeScreen extends StatefulWidget {
  final AppState state;

  const HomeScreen({super.key, required this.state});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _picker = ImagePicker();
  final _searchController = TextEditingController();
  String _query = '';
  bool _showSearch = false;
  bool _busy = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _captureFromCamera({String? targetDocId}) async {
    try {
      final photo = await _picker.pickImage(
        source: ImageSource.camera,
        maxWidth: 2600,
        maxHeight: 2600,
        imageQuality: 94,
      );
      if (photo == null || !mounted) return;
      if (targetDocId != null) {
        await widget.state.addPagesToDocument(targetDocId, [photo.path]);
        if (!mounted) return;
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) =>
                DocumentScreen(state: widget.state, docId: targetDocId),
          ),
        );
      } else {
        await _openNewDoc([photo.path]);
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Camera is unavailable here. Import images instead.'),
        ),
      );
    }
  }

  Future<void> _importFromGallery({String? targetDocId}) async {
    try {
      final picked = await _picker.pickMultiImage(
        maxWidth: 2600,
        maxHeight: 2600,
        imageQuality: 94,
      );
      if (picked.isEmpty || !mounted) return;
      final paths = picked.map((x) => x.path).toList();
      if (targetDocId != null) {
        await widget.state.addPagesToDocument(targetDocId, paths);
        if (!mounted) return;
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) =>
                DocumentScreen(state: widget.state, docId: targetDocId),
          ),
        );
      } else {
        await _openNewDoc(paths);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open gallery: $e')),
      );
    }
  }

  Future<void> _showAddPagesSheet(ScanDocument doc) async {
    final c = PaperoColors.of(context);
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Add to "${doc.title}"',
                style: TextStyle(
                  color: c.ink,
                  fontSize: 16.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 16),
              MinimalPrimaryButton(
                label: 'Scan with camera',
                icon: HugeIcons.strokeRoundedCamera01,
                onPressed: () => Navigator.pop(ctx, 'camera'),
              ),
              const SizedBox(height: 10),
              MinimalPrimaryButton(
                label: 'Choose photos',
                icon: HugeIcons.strokeRoundedImageAdd01,
                secondary: true,
                onPressed: () => Navigator.pop(ctx, 'gallery'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'camera') {
      await _captureFromCamera(targetDocId: doc.id);
    } else if (choice == 'gallery') {
      await _importFromGallery(targetDocId: doc.id);
    }
  }

  Future<void> _loadSamples() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final doc = await widget.state.createSampleDocument();
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => DocumentScreen(state: widget.state, docId: doc.id),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openNewDoc(List<String> paths) async {
    setState(() => _busy = true);
    try {
      final doc = await widget.state.createDocumentFromFiles(paths);
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => DocumentScreen(state: widget.state, docId: doc.id),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);
    final docs = widget.state.documents.where((d) {
      if (_query.trim().isEmpty) return true;
      return d.title.toLowerCase().contains(_query.trim().toLowerCase());
    }).toList();

    return Scaffold(
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Papero',
                        style: Theme.of(context).textTheme.displaySmall,
                      ),
                    ),
                    if (widget.state.documents.isNotEmpty)
                      _CircleIconButton(
                        icon: _showSearch
                            ? HugeIcons.strokeRoundedCancel01
                            : HugeIcons.strokeRoundedSearch01,
                        tooltip: _showSearch ? 'Close search' : 'Search library',
                        onTap: () {
                          setState(() {
                            _showSearch = !_showSearch;
                            if (!_showSearch) {
                              _searchController.clear();
                              _query = '';
                            }
                          });
                        },
                      ),
                  ],
                ),
              ),
            ),
            if (_showSearch)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                  child: TextField(
                    controller: _searchController,
                    autofocus: true,
                    onChanged: (v) => setState(() => _query = v),
                    decoration: InputDecoration(
                      hintText: 'Search scanned documents…',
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
            if (widget.state.loading)
              const SliverFillRemaining(
                child: Center(child: CircularProgressIndicator(strokeWidth: 1.8)),
              )
            else if (widget.state.documents.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
                  child: _EmptyLibraryView(
                    busy: _busy,
                    onScan: _captureFromCamera,
                    onImport: _importFromGallery,
                    onTrySamples: _loadSamples,
                  ),
                ),
              )
            else ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
                  child: Row(
                    children: [
                      Expanded(
                        child: MinimalPrimaryButton(
                          label: 'Scan',
                          icon: HugeIcons.strokeRoundedCamera01,
                          loading: _busy,
                          onPressed: _captureFromCamera,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: MinimalPrimaryButton(
                          label: 'Import',
                          icon: HugeIcons.strokeRoundedImageAdd01,
                          secondary: true,
                          loading: _busy,
                          onPressed: _importFromGallery,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                  child: Row(
                    children: [
                      Text(
                        'Library',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '· ${docs.length}',
                        style: TextStyle(color: c.inkMuted, fontSize: 11.5),
                      ),
                    ],
                  ),
                ),
              ),
              if (docs.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: StateBanner(
                      icon: HugeIcons.strokeRoundedSearch01,
                      title: 'No matching documents',
                      message: 'No scans match "$_query". Try another title.',
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
                  sliver: SliverList.separated(
                    itemCount: docs.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final doc = docs[index];
                      final exportCount =
                          widget.state.exportsForDocument(doc.id).length;
                      return _DocumentTile(
                        document: doc,
                        exportCount: exportCount,
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => DocumentScreen(
                                state: widget.state,
                                docId: doc.id,
                              ),
                            ),
                          );
                        },
                        onAddPages: () => _showAddPagesSheet(doc),
                        onDelete: () => _confirmDelete(doc),
                      );
                    },
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDelete(ScanDocument doc) async {
    final c = PaperoColors.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Delete "${doc.title}"?',
          style: TextStyle(
            color: c.ink,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        content: Text(
          'This removes the original scans and generated previews from this device.',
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
              'Delete',
              style: TextStyle(color: c.ink, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.state.deleteDocument(doc.id);
    }
  }
}

class _EmptyLibraryView extends StatelessWidget {
  final bool busy;
  final VoidCallback onScan;
  final VoidCallback onImport;
  final VoidCallback onTrySamples;

  const _EmptyLibraryView({
    required this.busy,
    required this.onScan,
    required this.onImport,
    required this.onTrySamples,
  });

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: c.ink,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedScanImage,
                    size: 22,
                    color: c.bg,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Scan to PDF',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: MinimalPrimaryButton(
                      label: 'Scan',
                      icon: HugeIcons.strokeRoundedCamera01,
                      loading: busy,
                      onPressed: onScan,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: MinimalPrimaryButton(
                      label: 'Import',
                      icon: HugeIcons.strokeRoundedImageAdd01,
                      secondary: true,
                      loading: busy,
                      onPressed: onImport,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Material(
          color: c.surfaceSubtle,
          borderRadius: BorderRadius.circular(999),
          child: InkWell(
            onTap: busy ? null : onTrySamples,
            borderRadius: BorderRadius.circular(999),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: [
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedBookOpen01,
                    size: 19,
                    color: c.ink,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Try sample scans',
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedArrowRight01,
                    size: 18,
                    color: c.inkMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DocumentTile extends StatelessWidget {
  final ScanDocument document;
  final int exportCount;
  final VoidCallback onTap;
  final VoidCallback onAddPages;
  final VoidCallback onDelete;

  const _DocumentTile({
    required this.document,
    required this.exportCount,
    required this.onTap,
    required this.onAddPages,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);
    final first = document.pages.isNotEmpty ? document.pages.first : null;
    final thumbPath =
        first?.thumbnailPath ?? first?.restoredPath ?? first?.originalPath;
    final hasThumb = thumbPath != null && File(thumbPath).existsSync();

    String statusText;
    if (document.pages.isEmpty) {
      statusText = 'Empty document';
    } else if (document.processingCount > 0) {
      statusText =
          'Processing ${document.processingCount} of ${document.pages.length}…';
    } else if (document.reviewCount > 0) {
      statusText =
          '${document.pages.length} ${document.pages.length == 1 ? 'page' : 'pages'} · ${document.reviewCount} to review';
    } else {
      statusText =
          '${document.pages.length} ${document.pages.length == 1 ? 'page' : 'pages'} · Ready';
    }

    return Material(
      color: c.surface,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Container(
                width: 54,
                height: 70,
                decoration: BoxDecoration(
                  color: c.surfaceHigh,
                  borderRadius: BorderRadius.circular(10),
                ),
                clipBehavior: Clip.antiAlias,
                child: hasThumb
                    ? Image.file(
                        File(thumbPath),
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                      )
                    : Center(
                        child: HugeIcon(
                          icon: HugeIcons.strokeRoundedFile02,
                          size: 20,
                          color: c.inkMuted,
                        ),
                      ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      document.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: c.ink,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        if (document.processingCount > 0) ...[
                          SizedBox(
                            width: 11,
                            height: 11,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.5,
                              color: c.inkSecondary,
                            ),
                          ),
                          const SizedBox(width: 6),
                        ] else if (document.reviewCount > 0) ...[
                          HugeIcon(
                            icon: HugeIcons.strokeRoundedAlertCircle,
                            size: 13,
                            color: c.ink,
                          ),
                          const SizedBox(width: 5),
                        ] else if (document.pages.isNotEmpty) ...[
                          HugeIcon(
                            icon: HugeIcons.strokeRoundedCheckmarkCircle02,
                            size: 13,
                            color: c.inkSecondary,
                          ),
                          const SizedBox(width: 5),
                        ],
                        Expanded(
                          child: Text(
                            statusText,
                            style: TextStyle(
                              color: c.inkSecondary,
                              fontSize: 12.2,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    Row(
                      children: [
                        MinimalPillChip(
                          label: 'Add',
                          icon: HugeIcons.strokeRoundedAdd01,
                          backgroundColor: c.surfaceHigh,
                          onTap: onAddPages,
                        ),
                        if (exportCount > 0) ...[
                          const SizedBox(width: 8),
                          Text(
                            '$exportCount PDF${exportCount == 1 ? '' : 's'}',
                            style: TextStyle(
                              color: c.inkMuted,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: onDelete,
                icon: HugeIcon(
                  icon: HugeIcons.strokeRoundedDelete02,
                  size: 18,
                  color: c.inkMuted,
                ),
                tooltip: 'Delete document',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CircleIconButton extends StatelessWidget {
  final List<List<dynamic>> icon;
  final String tooltip;
  final VoidCallback onTap;

  const _CircleIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: c.surface,
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: HugeIcon(icon: icon, size: 20, color: c.ink),
          ),
        ),
      ),
    );
  }
}
