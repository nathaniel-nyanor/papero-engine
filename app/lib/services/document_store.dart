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
      String docId, String pageId) async {
    final dir = await documentDir(docId);
    return (
      restoredPath: '${dir.path}/${pageId}_restored.jpg',
      thumbnailPath: '${dir.path}/${pageId}_thumb.jpg',
    );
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
        if (entity is File &&
            (entity.path.endsWith('_restored.jpg') ||
                entity.path.endsWith('_thumb.jpg'))) {
          await entity.delete();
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
