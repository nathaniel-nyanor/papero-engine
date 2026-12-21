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
  bool _loading = true;
  ThemeMode _themeMode = ThemeMode.light;
  Adjustments _defaultOptions = defaultAdjustments;
  PdfPagePreset _defaultPdfPreset = PdfPagePreset.autoMatch;
  PdfQualityPreset _defaultQualityPreset = PdfQualityPreset.balanced;
  int _storageBytes = 0;

  List<ScanDocument> get documents => List.unmodifiable(_documents);
  bool get loading => _loading;
  ThemeMode get themeMode => _themeMode;
  Adjustments get defaultOptions => _defaultOptions;
  PdfPagePreset get defaultPdfPreset => _defaultPdfPreset;
  PdfQualityPreset get defaultQualityPreset => _defaultQualityPreset;
  int get storageBytes => _storageBytes;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final modeIndex = prefs.getInt('theme_mode') ?? 1; // Default minimal Light
    _themeMode = ThemeMode.values[modeIndex.clamp(0, ThemeMode.values.length - 1)];
    _defaultPdfPreset = PdfPagePreset
        .values[(prefs.getInt('pdf_preset') ?? 0).clamp(0, PdfPagePreset.values.length - 1)];
    _defaultQualityPreset = PdfQualityPreset.values[
        (prefs.getInt('pdf_quality') ?? 1).clamp(0, PdfQualityPreset.values.length - 1)];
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
    );

    _documents = await _store.loadDocuments();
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

  String _newId() => DateTime.now().microsecondsSinceEpoch.toString();

  String _suggestedTitle() {
    final now = DateTime.now();
    final month = now.month.toString().padLeft(2, '0');
    final day = now.day.toString().padLeft(2, '0');
    final count = _documents.length + 1;
    return 'Scan $count · $month/$day';
  }

  Future<ScanDocument> createDocumentFromFiles(
    List<String> filePaths, {
    String? title,
  }) async {
    final docId = _newId();
    final now = DateTime.now();
    final pages = <ScanPage>[];
    for (var i = 0; i < filePaths.length; i++) {
      final pageId = '${docId}_p$i';
      final copied = await _store.copyPageFile(docId, pageId, filePaths[i]);
      pages.add(
        ScanPage(
          id: pageId,
          originalPath: copied,
          adjustments: _defaultOptions,
          status: PageStatus.queued,
        ),
      );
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
    // Kick off offline processing in background isolates.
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
      final pageId = '${docId}_s$i';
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

  Future<void> addPagesToDocument(String docId, List<String> filePaths) async {
    final doc = findDocument(docId);
    if (doc == null || filePaths.isEmpty) return;
    final newPages = <ScanPage>[];
    for (var i = 0; i < filePaths.length; i++) {
      final pageId = '${_newId()}_$i';
      final copied = await _store.copyPageFile(docId, pageId, filePaths[i]);
      newPages.add(
        ScanPage(
          id: pageId,
          originalPath: copied,
          adjustments: _defaultOptions,
          status: PageStatus.queued,
        ),
      );
    }
    _replaceDocument(
      doc.copyWith(
        pages: [...doc.pages, ...newPages],
        updatedAt: DateTime.now(),
      ),
    );
    await _persist();
    await _processDocumentPages(docId);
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
    final moved = pages.removeAt(oldIndex);
    pages.insert(newIndex, moved);
    _replaceDocument(doc.copyWith(pages: pages, updatedAt: DateTime.now()));
    await _persist();
  }

  Future<void> deletePage(String docId, String pageId) async {
    final doc = findDocument(docId);
    if (doc == null) return;
    final pages = doc.pages.where((p) => p.id != pageId).toList();
    _replaceDocument(doc.copyWith(pages: pages, updatedAt: DateTime.now()));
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

  Future<({String path, int bytes})> exportPdf(
    String docId,
    PdfExportOptions options,
  ) async {
    final doc = findDocument(docId);
    if (doc == null) {
      throw StateError('Document not found.');
    }
    final dir = await _store.pdfDir();
    final result = await PdfService.buildPdf(
      document: doc,
      outputDir: dir,
      options: options,
    );
    _replaceDocument(
      doc.copyWith(lastPdfPath: result.path, updatedAt: DateTime.now()),
    );
    await _persist();
    return result;
  }

  Future<void> clearCache() async {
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

  Future<void> _processDocumentPages(String docId) async {
    final doc = findDocument(docId);
    if (doc == null || doc.pages.isEmpty) return;

    // Mark pages as analyzing so implicit state is immediately clear.
    _replaceDocument(
      doc.copyWith(
        pages: doc.pages
            .map((p) => p.copyWith(status: PageStatus.analyzing, clearError: true))
            .toList(),
      ),
    );
    notifyListeners();

    if (doc.matchMargins && doc.pages.length > 1) {
      try {
        final items = <({
          String originalPath,
          String restoredPath,
          String thumbnailPath,
          Adjustments adjustments,
          PageOverride override,
          int rotationQuarterTurns,
          EnhanceMode enhanceMode,
          List<Point>? cropCorners,
        })>[];
        for (final page in doc.pages) {
          final out = await _store.outputPaths(doc.id, page.id);
          items.add((
            originalPath: page.originalPath,
            restoredPath: out.restoredPath,
            thumbnailPath: out.thumbnailPath,
            adjustments: page.adjustments,
            override: page.override,
            rotationQuarterTurns: page.rotationQuarterTurns,
            enhanceMode: page.enhanceMode,
            cropCorners: page.cropCorners,
          ));
        }
        final results = await ProcessingService.processBatch(items: items);
        final current = findDocument(docId);
        if (current == null) return;
        final updated = <ScanPage>[];
        for (var i = 0; i < current.pages.length; i++) {
          final p = current.pages[i];
          if (i < results.length) {
            final r = results[i];
            updated.add(p.copyWith(
              restoredPath: r.restoredPath,
              thumbnailPath: r.thumbnailPath,
              diagnostics: r.diagnostics,
              status: PageStatus.ready,
              clearError: true,
            ));
          } else {
            updated.add(p);
          }
        }
        _replaceDocument(current.copyWith(pages: updated, updatedAt: DateTime.now()));
        await _persist();
        return;
      } catch (_) {
        // Fall through to individual page processing so one bad image never blocks the rest.
      }
    }

    for (final page in doc.pages) {
      await _processSinglePage(docId, page.id);
    }
  }

  Future<void> _processSinglePage(String docId, String pageId) async {
    final doc = findDocument(docId);
    if (doc == null) return;
    final page = doc.pages.where((p) => p.id == pageId).firstOrNull;
    if (page == null) return;

    try {
      final out = await _store.outputPaths(docId, pageId);
      final result = await ProcessingService.processPage(
        originalPath: page.originalPath,
        restoredPath: out.restoredPath,
        thumbnailPath: out.thumbnailPath,
        adjustments: page.adjustments,
        override: page.override,
        rotationQuarterTurns: page.rotationQuarterTurns,
        enhanceMode: page.enhanceMode,
        cropCorners: page.cropCorners,
      );
      final current = findDocument(docId);
      if (current == null) return;
      final pages = current.pages.map((p) {
        if (p.id != pageId) return p;
        return p.copyWith(
          restoredPath: result.restoredPath,
          thumbnailPath: result.thumbnailPath,
          diagnostics: result.diagnostics,
          status: PageStatus.ready,
          clearError: true,
        );
      }).toList();
      _replaceDocument(current.copyWith(pages: pages, updatedAt: DateTime.now()));
      await _persist();
    } catch (e) {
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

  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static bool fileExistsSync(String? path) =>
      path != null && File(path).existsSync();
}
