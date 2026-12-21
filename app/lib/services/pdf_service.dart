import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/scan_document.dart';

class PdfExportOptions {
  final String fileName;
  final PdfPagePreset pagePreset;
  final PdfQualityPreset qualityPreset;
  final double marginPoints;
  final bool useRestored;

  const PdfExportOptions({
    required this.fileName,
    this.pagePreset = PdfPagePreset.autoMatch,
    this.qualityPreset = PdfQualityPreset.balanced,
    this.marginPoints = 0,
    this.useRestored = true,
  });

  int get jpegQuality => switch (qualityPreset) {
        PdfQualityPreset.compact => 72,
        PdfQualityPreset.balanced => 86,
        PdfQualityPreset.high => 95,
      };

  int get maxEdge => switch (qualityPreset) {
        PdfQualityPreset.compact => 1400,
        PdfQualityPreset.balanced => 1900,
        PdfQualityPreset.high => 2600,
      };
}

class PdfService {
  static Future<({String path, int bytes})> buildPdf({
    required ScanDocument document,
    required Directory outputDir,
    required PdfExportOptions options,
  }) async {
    final pdf = pw.Document(
      title: options.fileName,
      creator: 'Papero Scan (Offline)',
    );

    for (final page in document.pages) {
      final path = (options.useRestored && page.restoredPath != null)
          ? page.restoredPath!
          : page.originalPath;
      final file = File(path);
      if (!await file.exists()) continue;

      final rawBytes = await file.readAsBytes();
      final prepared = _prepareBytes(rawBytes, options);
      final image = pw.MemoryImage(prepared.bytes);

      final format = _pageFormat(
        options.pagePreset,
        prepared.width,
        prepared.height,
      );

      pdf.addPage(
        pw.Page(
          pageFormat: format,
          margin: pw.EdgeInsets.all(options.marginPoints),
          build: (_) => pw.Center(
            child: pw.Image(image, fit: pw.BoxFit.contain),
          ),
        ),
      );
    }

    final safeName = _sanitizeFileName(options.fileName);
    final outputFile = File('${outputDir.path}/$safeName.pdf');
    final bytes = await pdf.save();
    await outputFile.writeAsBytes(bytes, flush: true);
    return (path: outputFile.path, bytes: bytes.length);
  }

  static ({Uint8List bytes, int width, int height}) _prepareBytes(
    Uint8List rawBytes,
    PdfExportOptions options,
  ) {
    final decoded = img.decodeImage(rawBytes);
    if (decoded == null) {
      return (bytes: rawBytes, width: 612, height: 792);
    }
    var working = decoded;
    final longest =
        working.width > working.height ? working.width : working.height;
    if (longest > options.maxEdge) {
      final scale = options.maxEdge / longest;
      working = img.copyResize(
        working,
        width: (working.width * scale).round(),
        height: (working.height * scale).round(),
        interpolation: img.Interpolation.average,
      );
    }
    final jpg = img.encodeJpg(working, quality: options.jpegQuality);
    return (bytes: jpg, width: working.width, height: working.height);
  }

  static PdfPageFormat _pageFormat(
    PdfPagePreset preset,
    int width,
    int height,
  ) {
    switch (preset) {
      case PdfPagePreset.a4:
        return width > height ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;
      case PdfPagePreset.letter:
        return width > height
            ? PdfPageFormat.letter.landscape
            : PdfPageFormat.letter;
      case PdfPagePreset.autoMatch:
        final longest = width > height ? width : height;
        final scale = 792.0 / longest;
        return PdfPageFormat(width * scale, height * scale);
    }
  }

  static String _sanitizeFileName(String name) {
    final trimmed = name.trim().isEmpty ? 'Papero Scan' : name.trim();
    return trimmed
        .replaceAll(RegExp(r'[^\w\s-]'), '')
        .replaceAll(RegExp(r'\s+'), '_')
        .toLowerCase();
  }
}
