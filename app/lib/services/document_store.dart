import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../models/scan_document.dart';

class DocumentStore {
  Directory? _root;

  Future<Directory> get root async {
    if (_root != null) return _root!;
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/papero_library');
    if (!await dir.exists()) await dir.create(recursive: true);
    _root = dir;
    return dir;
  }

  Future<Directory> documentDir(String docId) async {
    final base = await root;
    final dir = Directory('${base.path}/$docId');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<Directory> pdfDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/papero_pdfs');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<File> _indexFile() async {
    final base = await root;
    return File('${base.path}/index.json');
  }

  Future<File> _exportsFile() async {
    final base = await root;
    return File('${base.path}/exports.json');
  }

  Future<List<ScanDocument>> loadDocuments() async {
    final file = await _indexFile();
    if (!await file.exists()) return [];
    try {
      final raw = await file.readAsString();
      final list = jsonDecode(raw) as List<dynamic>;
      final docs = list
          .map((e) => ScanDocument.fromJson(e as Map<String, dynamic>))
          .toList();
      docs.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return docs;
    } catch (_) {
      return [];
    }
  }

  Future<void> saveDocuments(List<ScanDocument> documents) async {
    final file = await _indexFile();
    final encoded = jsonEncode(documents.map((d) => d.toJson()).toList());
    await file.writeAsString(encoded, flush: true);
  }

  Future<List<PdfExportRecord>> loadExports() async {
    final file = await _exportsFile();
    if (!await file.exists()) return [];
    try {
      final raw = await file.readAsString();
      final list = jsonDecode(raw) as List<dynamic>;
      final records = list
          .map((e) => PdfExportRecord.fromJson(e as Map<String, dynamic>))
          .where((r) => File(r.internalPath).existsSync())
          .toList();
      records.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return records;
    } catch (_) {
      return [];
    }
  }

  Future<void> saveExports(List<PdfExportRecord> exports) async {
    final file = await _exportsFile();
    final encoded = jsonEncode(exports.map((e) => e.toJson()).toList());
    await file.writeAsString(encoded, flush: true);
  }

  Future<void> deleteExportRecordFiles(PdfExportRecord record) async {
    final file = File(record.internalPath);
    if (await file.exists()) {
      try {
        await file.delete();
      } catch (_) {}
    }
    final rootPdfDir = await pdfDir();
    final parent = file.parent;
    final segments = parent.uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (parent.path != rootPdfDir.path &&
        segments.isNotEmpty &&
        segments.last == record.id &&
        await parent.exists()) {
      try {
        await parent.delete(recursive: true);
      } catch (_) {}
    }
  }

  Future<String> copyPageFile(
      String docId, String pageId, String sourcePath) async {
    final dir = await documentDir(docId);
    final ext = _extension(sourcePath);
    final target = File('${dir.path}/${pageId}_orig$ext');
    await File(sourcePath).copy(target.path);
    return target.path;
  }

  Future<String> copyAssetFile(
      String docId, String pageId, String assetPath) async {
    final dir = await documentDir(docId);
    final ext = _extension(assetPath);
    final target = File('${dir.path}/${pageId}_orig$ext');
    final bytes = await rootBundle.load(assetPath);
    await target.writeAsBytes(bytes.buffer.asUint8List(), flush: true);
    return target.path;
  }

  Future<({String restoredPath, String thumbnailPath})> outputPaths(
    String docId,
    String pageId,
    int revision,
  ) async {
    final dir = await documentDir(docId);
    return (
      restoredPath: '${dir.path}/${pageId}_restored_v$revision.jpg',
      thumbnailPath: '${dir.path}/${pageId}_thumb_v$revision.jpg',
    );
  }

  Future<void> cleanupOldPageOutputs(
    String docId,
    String pageId, {
    required String keepRestored,
    required String keepThumb,
  }) async {
    final dir = await documentDir(docId);
    if (!await dir.exists()) return;
    final restoredPrefix = '${pageId}_restored';
    final thumbPrefix = '${pageId}_thumb';
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.last;
      if ((name.startsWith(restoredPrefix) || name.startsWith(thumbPrefix)) &&
          entity.path != keepRestored &&
          entity.path != keepThumb) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> deletePageFiles(String docId, String pageId) async {
    final dir = await documentDir(docId);
    if (!await dir.exists()) return;
    final prefix = '${pageId}_';
    await for (final entity in dir.list()) {
      if (entity is File && entity.uri.pathSegments.last.startsWith(prefix)) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> deleteDocumentFiles(String docId) async {
    final base = await root;
    final dir = Directory('${base.path}/$docId');
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  Future<int> storageBytes() async {
    var total = 0;
    final base = await root;
    if (await base.exists()) {
      await for (final entity in base.list(recursive: true)) {
        if (entity is File) total += await entity.length();
      }
    }
    final pdfs = await pdfDir();
    if (await pdfs.exists()) {
      await for (final entity in pdfs.list(recursive: true)) {
        if (entity is File) total += await entity.length();
      }
    }
    return total;
  }

  Future<void> clearGeneratedCache(List<ScanDocument> documents) async {
    for (final doc in documents) {
      final dir = await documentDir(doc.id);
      if (!await dir.exists()) continue;
      await for (final entity in dir.list()) {
        if (entity is File) {
          final name = entity.uri.pathSegments.last;
          if (name.contains('_restored') || name.contains('_thumb')) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }
    }
  }

  String _extension(String path) {
    final dot = path.lastIndexOf('.');
    if (dot < 0 || dot < path.length - 6) return '.jpg';
    return path.substring(dot).toLowerCase();
  }
}
