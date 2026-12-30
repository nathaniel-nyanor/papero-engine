import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine/engine.dart';
import '../models/scan_document.dart';
import '../services/document_store.dart';
import '../services/pdf_service.dart';
import '../services/processing_service.dart';

class AppState extends ChangeNotifier {
  final DocumentStore _store = DocumentStore();
  List<ScanDocument> _documents = [];
  List<PdfExportRecord> _exports = [];
  bool _loading = true;
  ThemeMode _themeMode = ThemeMode.light;
  Adjustments _defaultOptions = defaultAdjustments;
  PdfPagePreset _defaultPdfPreset = PdfPagePreset.autoMatch;
  PdfQualityPreset _defaultQualityPreset = PdfQualityPreset.balanced;
  int _storageBytes = 0;
  int _idSeq = 0;
  final Map<String, int> _pageJobToken = {};

  List<ScanDocument> get documents => List.unmodifiable(_documents);
  List<PdfExportRecord> get exports => List.unmodifiable(_exports);
  bool get loading => _loading;
  ThemeMode get themeMode => _themeMode;
  Adjustments get defaultOptions => _defaultOptions;
  PdfPagePreset get defaultPdfPreset => _defaultPdfPreset;
  PdfQualityPreset get defaultQualityPreset => _defaultQualityPreset;
  int get storageBytes => _storageBytes;

  List<PdfExportRecord> exportsForDocument(String docId) =>
      _exports.where((e) => e.documentId == docId).toList();

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final modeIndex = prefs.getInt('theme_mode') ?? 1;
    _themeMode =
        ThemeMode.values[modeIndex.clamp(0, ThemeMode.values.length - 1)];
    _defaultPdfPreset = PdfPagePreset.values[
        (prefs.getInt('pdf_preset') ?? 0)
            .clamp(0, PdfPagePreset.values.length - 1)];
    _defaultQualityPreset = PdfQualityPreset.values[
        (prefs.getInt('pdf_quality') ?? 1)
            .clamp(0, PdfQualityPreset.values.length - 1)];
    _defaultOptions = Adjustments(
      straighten: prefs.getBool('opt_straighten') ?? true,
      center: prefs.getBool('opt_center') ?? true,
      match: prefs.getBool('opt_match') ?? true,
      clean: prefs.getBool('opt_clean') ?? true,
      strength: prefs.getDouble('opt_strength') ?? 100,
      showThrough: prefs.getBool('opt_show_through') ?? true,
      sharpen: prefs.getDouble('opt_sharpen') ?? 20,
      contrast: prefs.getDouble('opt_contrast') ?? 0,
      deyellow: prefs.getDouble('opt_deyellow') ?? 0,
      brightness: prefs.getDouble('opt_brightness') ?? 0,
    );

    _documents = await _store.loadDocuments();
    _exports = await _store.loadExports();
    _storageBytes = await _store.storageBytes();
    _loading = false;
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('theme_mode', mode.index);
  }

  Future<void> setDefaultOptions(Adjustments options) async {
    _defaultOptions = options;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('opt_straighten', options.straighten);
    await prefs.setBool('opt_center', options.center);
    await prefs.setBool('opt_match', options.match);
    await prefs.setBool('opt_clean', options.clean);
    await prefs.setDouble('opt_strength', options.strength);
    await prefs.setBool('opt_show_through', options.showThrough);
    await prefs.setDouble('opt_sharpen', options.sharpen);
    await prefs.setDouble('opt_contrast', options.contrast);
    await prefs.setDouble('opt_deyellow', options.deyellow);
    await prefs.setDouble('opt_brightness', options.brightness);
  }

  Future<void> setDefaultPdfPreset(PdfPagePreset preset) async {
    _defaultPdfPreset = preset;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('pdf_preset', preset.index);
  }

  Future<void> setDefaultQualityPreset(PdfQualityPreset preset) async {
    _defaultQualityPreset = preset;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('pdf_quality', preset.index);
  }

  ScanDocument? findDocument(String id) {
    for (final d in _documents) {
      if (d.id == id) return d;
    }
    return null;
  }

  String _newId() => '${DateTime.now().microsecondsSinceEpoch}_${++_idSeq}';

  String _suggestedTitle() {
    final now = DateTime.now();
    final month = now.month.toString().padLeft(2, '0');
    final day = now.day.toString().padLeft(2, '0');
    final count = _documents.length + 1;
    return 'Scan $count · $month/$day';
  }

  Future<void> _evictImage(String? path) async {
    if (path == null || path.isEmpty) return;
    try {
      await FileImage(File(path)).evict();
    } catch (_) {}
  }

  Future<ScanDocument> createDocumentFromFiles(
    List<String> filePaths, {
    String? title,
  }) async {
    final docId = _newId();
    final now = DateTime.now();
    final pages = <ScanPage>[];
    for (var i = 0; i < filePaths.length; i++) {
      try {
        final pageId = '${docId}_p${_newId()}';
        final copied = await _store.copyPageFile(docId, pageId, filePaths[i]);
        pages.add(
          ScanPage(
            id: pageId,
            originalPath: copied,
            adjustments: _defaultOptions,
            status: PageStatus.queued,
          ),
        );
      } catch (_) {
        // Skip unreadable source files without failing the rest of the batch.
      }
    }
    final doc = ScanDocument(
      id: docId,
      title: title ?? _suggestedTitle(),
      createdAt: now,
      updatedAt: now,
      pages: pages,
    );
    _documents = [doc, ..._documents];
    await _persist();
    _processDocumentPages(docId);
    return doc;
  }

  Future<ScanDocument> createSampleDocument() async {
    final docId = _newId();
    final now = DateTime.now();
    final samples = [
      'assets/examples/floral.webp',
      'assets/examples/vivarium.webp',
    ];
    final pages = <ScanPage>[];
    for (var i = 0; i < samples.length; i++) {
      final pageId = '${docId}_s${_newId()}';
      final copied = await _store.copyAssetFile(docId, pageId, samples[i]);
      pages.add(
        ScanPage(
          id: pageId,
          originalPath: copied,
          adjustments: _defaultOptions,
          enhanceMode: EnhanceMode.paperoAuto,
          status: PageStatus.queued,
        ),
      );
    }
    final doc = ScanDocument(
      id: docId,
      title: 'Sample Archive',
      createdAt: now,
      updatedAt: now,
      pages: pages,
    );
    _documents = [doc, ..._documents];
    await _persist();
    _processDocumentPages(docId);
    return doc;
  }

  /// Appends one or more image files to [docId] safely without clobbering
  /// concurrent processing state on existing pages. Returns the newly added
  /// page IDs so callers can navigate to them if desired.
  Future<List<String>> addPagesToDocument(
    String docId,
    List<String> filePaths,
  ) async {
    if (findDocument(docId) == null || filePaths.isEmpty) return const [];
    final newPages = <ScanPage>[];
    for (final srcPath in filePaths) {
      try {
        final pageId = '${docId}_p${_newId()}';
        final copied = await _store.copyPageFile(docId, pageId, srcPath);
        newPages.add(
          ScanPage(
            id: pageId,
            originalPath: copied,
            adjustments: _defaultOptions,
            status: PageStatus.queued,
          ),
        );
      } catch (_) {
        // Ignore individual unreadable paths so valid selections still import.
      }
    }
    if (newPages.isEmpty) return const [];

    // Re-fetch latest document state AFTER async file copies to prevent stale overwrites.
    final latestDoc = findDocument(docId);
    if (latestDoc == null) return const [];

    _replaceDocument(
      latestDoc.copyWith(
        pages: [...latestDoc.pages, ...newPages],
        updatedAt: DateTime.now(),
      ),
    );
    await _persist();

    final newIds = newPages.map((p) => p.id).toList();
    if (latestDoc.matchMargins &&
        latestDoc.pages.length + newPages.length > 1) {
      _processDocumentPages(docId);
    } else {
      _processSelectedPages(docId, newIds);
    }
    return newIds;
  }

  Future<void> _runBounded(
    List<Future<void> Function()> tasks, {
    int concurrency = 2,
  }) async {
    if (tasks.isEmpty) return;
    var next = 0;
    final workers = tasks.length < concurrency ? tasks.length : concurrency;
    await Future.wait([
      for (var w = 0; w < workers; w++)
        () async {
          while (next < tasks.length) {
            final index = next++;
            await tasks[index]();
          }
        }(),
    ]);
  }

  Future<void> _processSelectedPages(String docId, List<String> pageIds) async {
    await _runBounded([
      for (final pageId in pageIds) () => _processSinglePage(docId, pageId),
    ]);
  }

  Future<void> renameDocument(String docId, String newTitle) async {
    final doc = findDocument(docId);
    if (doc == null) return;
    final trimmed = newTitle.trim();
    if (trimmed.isEmpty) return;
    _replaceDocument(doc.copyWith(title: trimmed, updatedAt: DateTime.now()));
    await _persist();
  }

  Future<void> deleteDocument(String docId) async {
    final doc = findDocument(docId);
    if (doc != null) {
      for (final p in doc.pages) {
        _pageJobToken[p.id] = (_pageJobToken[p.id] ?? 0) + 1;
        await _evictImage(p.restoredPath);
        await _evictImage(p.thumbnailPath);
      }
    }
    _documents = _documents.where((d) => d.id != docId).toList();
    await _store.deleteDocumentFiles(docId);
    await _persist();
  }

  Future<void> toggleMatchMargins(String docId, bool enabled) async {
    final doc = findDocument(docId);
    if (doc == null) return;
    final updatedPages = doc.pages
        .map((p) => p.copyWith(
              adjustments: p.adjustments.copyWith(match: enabled),
              status: PageStatus.queued,
            ))
        .toList();
    _replaceDocument(
      doc.copyWith(
        matchMargins: enabled,
        pages: updatedPages,
        updatedAt: DateTime.now(),
      ),
    );
    await _persist();
    await _processDocumentPages(docId);
  }

  Future<void> reorderPages(String docId, int oldIndex, int newIndex) async {
    final doc = findDocument(docId);
    if (doc == null) return;
    final pages = List<ScanPage>.from(doc.pages);
    if (oldIndex < 0 || oldIndex >= pages.length) return;
    final target = newIndex.clamp(0, pages.length - 1);
    final moved = pages.removeAt(oldIndex);
    pages.insert(target, moved);
    _replaceDocument(doc.copyWith(pages: pages, updatedAt: DateTime.now()));
    await _persist();
  }

  Future<void> deletePage(String docId, String pageId) async {
    final doc = findDocument(docId);
    if (doc == null) return;
    final removed = doc.pages.where((p) => p.id == pageId).firstOrNull;
    _pageJobToken[pageId] = (_pageJobToken[pageId] ?? 0) + 1;
    final pages = doc.pages.where((p) => p.id != pageId).toList();
    _replaceDocument(doc.copyWith(pages: pages, updatedAt: DateTime.now()));
    if (removed != null) {
      await _evictImage(removed.restoredPath);
      await _evictImage(removed.thumbnailPath);
    }
    await _store.deletePageFiles(docId, pageId);
    await _persist();
  }

  Future<void> rotatePage(String docId, String pageId, int delta) async {
    final doc = findDocument(docId);
    if (doc == null) return;
    final pages = doc.pages.map((p) {
      if (p.id != pageId) return p;
      return p.copyWith(
        rotationQuarterTurns: (p.rotationQuarterTurns + delta) % 4,
        clearCrop: true,
        status: PageStatus.analyzing,
        clearError: true,
      );
    }).toList();
    _replaceDocument(doc.copyWith(pages: pages, updatedAt: DateTime.now()));
    await _persist();
    await _processSinglePage(docId, pageId);
  }

  Future<void> updatePageSettings(
    String docId,
    String pageId, {
    Adjustments? adjustments,
    PageOverride? override,
    EnhanceMode? enhanceMode,
    List<Point>? cropCorners,
    bool clearCrop = false,
  }) async {
    final doc = findDocument(docId);
    if (doc == null) return;
    final pages = doc.pages.map((p) {
      if (p.id != pageId) return p;
      return p.copyWith(
        adjustments: adjustments ?? p.adjustments,
        override: override ?? p.override,
        enhanceMode: enhanceMode ?? p.enhanceMode,
        cropCorners: cropCorners,
        clearCrop: clearCrop,
        status: PageStatus.restoring,
        clearError: true,
      );
    }).toList();
    _replaceDocument(doc.copyWith(pages: pages, updatedAt: DateTime.now()));
    notifyListeners();
    await _processSinglePage(docId, pageId);
  }

  Future<void> applySettingsToAllPages(
    String docId, {
    required Adjustments adjustments,
    required EnhanceMode enhanceMode,
  }) async {
    final doc = findDocument(docId);
    if (doc == null) return;
    final pages = doc.pages
        .map((p) => p.copyWith(
              adjustments: adjustments,
              enhanceMode: enhanceMode,
              status: PageStatus.restoring,
              clearError: true,
            ))
        .toList();
    _replaceDocument(doc.copyWith(pages: pages, updatedAt: DateTime.now()));
    await _persist();
    await _processDocumentPages(docId);
  }

  Future<void> reprocessDocument(String docId) async {
    final doc = findDocument(docId);
    if (doc == null) return;
    final pages = doc.pages
        .map((p) => p.copyWith(status: PageStatus.analyzing, clearError: true))
        .toList();
    _replaceDocument(doc.copyWith(pages: pages));
    notifyListeners();
    await _processDocumentPages(docId);
  }

  Future<PdfExportRecord> exportPdf(
    String docId,
    PdfExportOptions options,
  ) async {
    final doc = findDocument(docId);
    if (doc == null) {
      throw StateError('Document not found.');
    }
    final exportId = _newId();
    final dir = await _store.pdfDir();
    final result = await PdfService.buildPdf(
      exportId: exportId,
      document: doc,
      outputDir: dir,
      options: options,
    );
    final record = PdfExportRecord(
      id: exportId,
      documentId: doc.id,
      documentTitle: doc.title,
      fileName: result.fileName,
      internalPath: result.internalPath,
      savedLocation: result.savedLocation,
      publicUri: result.publicUri,
      bytes: result.bytes,
      pageCount: result.pageCount,
      pagePreset: options.pagePreset,
      qualityPreset: options.qualityPreset,
      createdAt: DateTime.now(),
    );
    _exports = [record, ..._exports];
    _replaceDocument(
      doc.copyWith(
        lastPdfPath: result.internalPath,
        updatedAt: DateTime.now(),
      ),
    );
    await _persistAll();
    return record;
  }

  Future<String?> saveExportToDownloadsAgain(String exportId) async {
    final record = _exports.where((e) => e.id == exportId).firstOrNull;
    if (record == null) return null;
    final file = File(record.internalPath);
    if (!await file.exists()) return null;
    final bytes = await file.readAsBytes();
    final saved = await PdfService.saveBytesToDownloads(bytes, record.fileName);
    if (saved == null) return null;
    _exports = [
      for (final e in _exports)
        if (e.id == exportId)
          PdfExportRecord(
            id: e.id,
            documentId: e.documentId,
            documentTitle: e.documentTitle,
            fileName: e.fileName,
            internalPath: e.internalPath,
            savedLocation: saved.displayPath,
            publicUri: saved.uri,
            bytes: e.bytes,
            pageCount: e.pageCount,
            pagePreset: e.pagePreset,
            qualityPreset: e.qualityPreset,
            createdAt: e.createdAt,
          )
        else
          e,
    ];
    await _persistExports();
    return saved.displayPath;
  }

  Future<void> deleteExport(String exportId) async {
    final record = _exports.where((e) => e.id == exportId).firstOrNull;
    if (record == null) return;
    _exports = _exports.where((e) => e.id != exportId).toList();
    await _store.deleteExportRecordFiles(record);
    await _persistExports();
  }

  Future<void> clearCache() async {
    for (final doc in _documents) {
      for (final p in doc.pages) {
        await _evictImage(p.restoredPath);
        await _evictImage(p.thumbnailPath);
      }
    }
    await _store.clearGeneratedCache(_documents);
    _documents = _documents
        .map((d) => d.copyWith(
              pages: d.pages
                  .map((p) => p.copyWith(status: PageStatus.queued))
                  .toList(),
            ))
        .toList();
    await _persist();
    for (final doc in _documents) {
      _processDocumentPages(doc.id);
    }
  }

  /// Memory-safe two-stage batch processing:
  /// 1. Measure pages one at a time so only a single full raster sits in RAM.
  /// 2. Compute multi-page `register(analyses, sizes)` across lightweight metadata.
  /// 3. Render pages one at a time, streaming each ready page straight to UI.
  Future<void> _processDocumentPages(String docId) async {
    final doc = findDocument(docId);
    if (doc == null || doc.pages.isEmpty) return;

    final pageIds = doc.pages.map((p) => p.id).toList();
    _replaceDocument(
      doc.copyWith(
        pages: doc.pages
            .map((p) => p.copyWith(status: PageStatus.analyzing, clearError: true))
            .toList(),
      ),
    );
    notifyListeners();

    Map<int, Registration> regs = const {};
    final needsAutoRegistration = doc.matchMargins &&
        doc.pages.length > 1 &&
        doc.pages.any((p) => p.enhanceMode == EnhanceMode.paperoAuto);
    if (needsAutoRegistration) {
      final analyses = <int, Analysis>{};
      final sizes = <PageSize>[];
      for (var i = 0; i < pageIds.length; i++) {
        final current = findDocument(docId);
        final page = current?.pages.where((p) => p.id == pageIds[i]).firstOrNull;
        if (page == null) continue;
        try {
          final measured = await ProcessingService.measurePageFile(
            originalPath: page.originalPath,
            rotationQuarterTurns: page.rotationQuarterTurns,
            cropCorners: page.cropCorners,
          );
          analyses[i] = measured.analysis;
          sizes.add(measured.size);
        } catch (_) {
          // Individual decode error handled during render stage.
          sizes.add(const PageSize(1000, 1400));
        }
      }
      if (analyses.isNotEmpty) {
        regs = register(analyses, sizes);
      }
    }

    await _runBounded([
      for (var i = 0; i < pageIds.length; i++)
        () => _processSinglePage(
              docId,
              pageIds[i],
              registration: regs[i],
            ),
    ]);
  }

  Future<void> _processSinglePage(
    String docId,
    String pageId, {
    Registration? registration,
  }) async {
    final doc = findDocument(docId);
    if (doc == null) return;
    final page = doc.pages.where((p) => p.id == pageId).firstOrNull;
    if (page == null) return;

    final token = (_pageJobToken[pageId] ?? 0) + 1;
    _pageJobToken[pageId] = token;
    final oldRestored = page.restoredPath;
    final oldThumb = page.thumbnailPath;
    final nextRev = page.renderRevision + 1;

    try {
      final out = await _store.outputPaths(docId, pageId, nextRev);
      final result = await ProcessingService.processPage(
        originalPath: page.originalPath,
        restoredPath: out.restoredPath,
        thumbnailPath: out.thumbnailPath,
        adjustments: page.adjustments,
        override: page.override,
        rotationQuarterTurns: page.rotationQuarterTurns,
        enhanceMode: page.enhanceMode,
        cropCorners: page.cropCorners,
        registration: registration,
      );

      // Discard stale result if a newer adjustment job started while this ran.
      if (_pageJobToken[pageId] != token) {
        try {
          await File(out.restoredPath).delete();
          await File(out.thumbnailPath).delete();
        } catch (_) {}
        return;
      }

      await _evictImage(oldRestored);
      await _evictImage(oldThumb);

      final current = findDocument(docId);
      if (current == null) return;
      final pages = current.pages.map((p) {
        if (p.id != pageId) return p;
        return p.copyWith(
          restoredPath: result.restoredPath,
          thumbnailPath: result.thumbnailPath,
          diagnostics: result.diagnostics,
          renderRevision: nextRev,
          status: PageStatus.ready,
          clearError: true,
        );
      }).toList();
      _replaceDocument(current.copyWith(pages: pages, updatedAt: DateTime.now()));
      await _persist();

      await _store.cleanupOldPageOutputs(
        docId,
        pageId,
        keepRestored: result.restoredPath,
        keepThumb: result.thumbnailPath,
      );
    } catch (e) {
      if (_pageJobToken[pageId] != token) return;
      final current = findDocument(docId);
      if (current == null) return;
      final pages = current.pages.map((p) {
        if (p.id != pageId) return p;
        return p.copyWith(
          status: PageStatus.error,
          errorMessage: e.toString(),
        );
      }).toList();
      _replaceDocument(current.copyWith(pages: pages));
      notifyListeners();
    }
  }

  void _replaceDocument(ScanDocument updated) {
    _documents = [
      for (final d in _documents)
        if (d.id == updated.id) updated else d,
    ];
  }

  Future<void> _persist() async {
    await _store.saveDocuments(_documents);
    _storageBytes = await _store.storageBytes();
    notifyListeners();
  }

  Future<void> _persistExports() async {
    await _store.saveExports(_exports);
    _storageBytes = await _store.storageBytes();
    notifyListeners();
  }

  Future<void> _persistAll() async {
    await _store.saveDocuments(_documents);
    await _store.saveExports(_exports);
    _storageBytes = await _store.storageBytes();
    notifyListeners();
  }

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static bool fileExistsSync(String? path) =>
      path != null && File(path).existsSync();
}
