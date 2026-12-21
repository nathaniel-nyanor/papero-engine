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

  Future<void> _captureFromCamera() async {
    try {
      final photo = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 96,
      );
      if (photo == null || !mounted) return;
      await _openNewDoc([photo.path]);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Camera is unavailable here. Import images instead.'),
        ),
      );
    }
  }

  Future<void> _importFromGallery() async {
    try {
      final picked = await _picker.pickMultiImage(imageQuality: 96);
      if (picked.isEmpty || !mounted) return;
      await _openNewDoc(picked.map((x) => x.path).toList());
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open gallery: $e')),
      );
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
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Papero',
                            style: Theme.of(context).textTheme.displaySmall,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Offline scan restoration · On-device only',
                            style: TextStyle(
                              color: c.inkMuted,
                              fontSize: 12.5,
                              letterSpacing: -0.1,
                            ),
                          ),
                        ],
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
              // Quick capture bar at top of non-empty library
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
                      return _DocumentTile(
                        document: doc,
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
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: c.ink,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Center(
                  child: HugeIcon(
                    icon: HugeIcons.strokeRoundedScanImage,
                    size: 24,
                    color: c.bg,
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Straighter pages.\nNo cloud. No uploads.',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                'Every photo runs locally through the Papero restoration engine to straighten text, soften shadows, match margins, and export crisp PDFs.',
                style: TextStyle(
                  color: c.inkSecondary,
                  fontSize: 13.5,
                  height: 1.48,
                ),
              ),
              const SizedBox(height: 22),
              Row(
                children: [
                  Expanded(
                    child: MinimalPrimaryButton(
                      label: 'Scan page',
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
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            onTap: busy ? null : onTrySamples,
            borderRadius: BorderRadius.circular(18),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  HugeIcon(
                    icon: HugeIcons.strokeRoundedBookOpen01,
                    size: 20,
                    color: c.ink,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Try with sample scans',
                          style: TextStyle(
                            color: c.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Loads 2 bundled archival pages to test offline restoration.',
                          style: TextStyle(color: c.inkSecondary, fontSize: 12.2),
                        ),
                      ],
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
        const SizedBox(height: 22),
        const StateBanner(
          icon: HugeIcons.strokeRoundedInformationCircle,
          title: 'How offline processing works',
          message:
              '1. Paper color and edges are measured.  2. Skew and perspective are levelled.  3. Shadows are softened while keeping ink sharp.',
        ),
      ],
    );
  }
}

class _DocumentTile extends StatelessWidget {
  final ScanDocument document;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  const _DocumentTile({
    required this.document,
    required this.onTap,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final c = PaperoColors.of(context);
    final first = document.pages.isNotEmpty ? document.pages.first : null;
    final thumbPath = first?.thumbnailPath ?? first?.restoredPath ?? first?.originalPath;
    final hasThumb = thumbPath != null && File(thumbPath).existsSync();

    String statusText;
    if (document.pages.isEmpty) {
      statusText = 'Empty document';
    } else if (document.processingCount > 0) {
      statusText = 'Restoring ${document.processingCount} of ${document.pages.length}…';
    } else if (document.reviewCount > 0) {
      statusText =
          '${document.pages.length} ${document.pages.length == 1 ? 'page' : 'pages'} · ${document.reviewCount} to review';
    } else {
      statusText =
          '${document.pages.length} ${document.pages.length == 1 ? 'page' : 'pages'} · Ready for PDF';
    }

    return Material(
      color: c.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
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
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (document.lastPdfPath != null) ...[
                      const SizedBox(height: 5),
                      Text(
                        'PDF exported',
                        style: TextStyle(
                          color: c.inkMuted,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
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
