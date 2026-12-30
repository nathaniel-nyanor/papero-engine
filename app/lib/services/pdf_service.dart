import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/services.dart';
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
  static const MethodChannel _storageChannel =
      MethodChannel('dev.papero.papero_scan/storage');

  /// Preserves the user's exact casing, spaces, and punctuation while removing
  /// only characters disallowed in Android/FAT32/Windows/POSIX file names.
  static String formatPdfFileName(String rawName) {
    var cleaned = rawName.trim();
    if (cleaned.isEmpty) {
      return 'Papero Scan.pdf';
    }
    cleaned = cleaned.replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), '');
    cleaned = cleaned.replaceAll(RegExp(r'[/\\]+'), '-');
    cleaned = cleaned.replaceAll(RegExp(r'[:*?"<>|\x00-\x1F\x7F]'), '');
    cleaned = cleaned.replaceAll(RegExp(r'\s+'), ' ');
    cleaned = cleaned.replaceAll(RegExp(r'^[\s]+'), '');
    cleaned = cleaned.replaceAll(RegExp(r'[\s.]+$'), '');
    if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
      return 'Papero Scan.pdf';
    }
    return '$cleaned.pdf';
  }

  /// Fast header-only JPEG dimension reader (returns null for non-JPEG or
  /// malformed streams). Reads EXIF orientation tag `0x0112` when present so
  /// callers know whether width/height need to be swapped.
  static ({int width, int height})? tryReadJpegSize(Uint8List bytes) {
    if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
      return null;
    }
    var offset = 2;
    var swapDims = false;
    while (offset + 3 < bytes.length) {
      while (offset < bytes.length && bytes[offset] != 0xFF) {
        offset++;
      }
      while (offset < bytes.length && bytes[offset] == 0xFF) {
        offset++;
      }
      if (offset >= bytes.length) break;
      final marker = bytes[offset++];
      if (marker == 0xD8 || marker == 0xD9 || (marker >= 0xD0 && marker <= 0xD7)) {
        continue;
      }
      if (marker == 0xDA) break; // Start of Scan
      if (offset + 1 >= bytes.length) break;
      final segLen = (bytes[offset] << 8) | bytes[offset + 1];
      if (segLen < 2 || offset + segLen > bytes.length) break;

      if (marker == 0xE1 && segLen >= 14) {
        final exifStart = offset + 2;
        if (bytes[exifStart] == 0x45 && // E
            bytes[exifStart + 1] == 0x78 && // x
            bytes[exifStart + 2] == 0x69 && // i
            bytes[exifStart + 3] == 0x66 && // f
            bytes[exifStart + 4] == 0 &&
            bytes[exifStart + 5] == 0) {
          final orient = _readExifOrientation(bytes, exifStart + 6, offset + segLen);
          if (orient != null && orient >= 5 && orient <= 8) {
            swapDims = true;
          }
        }
      } else if ((marker >= 0xC0 && marker <= 0xC3) ||
          (marker >= 0xC5 && marker <= 0xC7) ||
          (marker >= 0xC9 && marker <= 0xCB) ||
          (marker >= 0xCD && marker <= 0xCF)) {
        if (segLen < 7) return null;
        final height = (bytes[offset + 3] << 8) | bytes[offset + 4];
        final width = (bytes[offset + 5] << 8) | bytes[offset + 6];
        if (width <= 0 || height <= 0) return null;
        return swapDims ? (width: height, height: width) : (width: width, height: height);
      }
      offset += segLen;
    }
    return null;
  }

  static int? _readExifOrientation(Uint8List bytes, int tiffStart, int limit) {
    if (tiffStart + 8 > limit) return null;
    final littleEndian =
        bytes[tiffStart] == 0x49 && bytes[tiffStart + 1] == 0x49;
    final bigEndian =
        bytes[tiffStart] == 0x4D && bytes[tiffStart + 1] == 0x4D;
    if (!littleEndian && !bigEndian) return null;

    int readU16(int pos) => littleEndian
        ? (bytes[pos] | (bytes[pos + 1] << 8))
        : ((bytes[pos] << 8) | bytes[pos + 1]);
    int readU32(int pos) => littleEndian
        ? (bytes[pos] |
            (bytes[pos + 1] << 8) |
            (bytes[pos + 2] << 16) |
            (bytes[pos + 3] << 24))
        : ((bytes[pos] << 24) |
            (bytes[pos + 1] << 16) |
            (bytes[pos + 2] << 8) |
            bytes[pos + 3]);

    final ifdOffset = readU32(tiffStart + 4);
    final dirStart = tiffStart + ifdOffset;
    if (dirStart + 2 > limit) return null;
    final count = readU16(dirStart);
    for (var i = 0; i < count; i++) {
      final entry = dirStart + 2 + i * 12;
      if (entry + 12 > limit) break;
      final tag = readU16(entry);
      if (tag == 0x0112) {
        return readU16(entry + 8);
      }
    }
    return null;
  }

  static Future<({
    String internalPath,
    String savedLocation,
    String? publicUri,
    String fileName,
    int bytes,
    int pageCount,
  })> buildPdf({
    required String exportId,
    required ScanDocument document,
    required Directory outputDir,
    required PdfExportOptions options,
  }) async {
    final fileName = formatPdfFileName(options.fileName);
    final displayTitle =
        fileName.replaceFirst(RegExp(r'\.pdf$', caseSensitive: false), '');
    final exportDir = Directory('${outputDir.path}/$exportId');
    if (!await exportDir.exists()) {
      await exportDir.create(recursive: true);
    }
    final outputPath = '${exportDir.path}/$fileName';

    final pageInputs = <({String path, bool usingRestored, int turns})>[];
    for (final page in document.pages) {
      final usingRestored = options.useRestored &&
          page.restoredPath != null &&
          File(page.restoredPath!).existsSync();
      final path = usingRestored ? page.restoredPath! : page.originalPath;
      if (!File(path).existsSync()) continue;
      pageInputs.add((
        path: path,
        usingRestored: usingRestored,
        turns: usingRestored ? 0 : page.rotationQuarterTurns,
      ));
    }

    final pagePreset = options.pagePreset;
    final qualityPreset = options.qualityPreset;
    final marginPoints = options.marginPoints;
    final maxEdge = options.maxEdge;
    final jpegQuality = options.jpegQuality;

    final built = await Isolate.run(() async {
      final pdf = pw.Document(
        title: displayTitle,
        creator: 'Papero Scan (Offline)',
      );
      var addedPages = 0;

      for (final input in pageInputs) {
        final file = File(input.path);
        if (!await file.exists()) continue;
        final rawBytes = await file.readAsBytes();

        Uint8List embedBytes;
        int width;
        int height;

        final fastSize = (input.usingRestored &&
                input.turns % 4 == 0 &&
                qualityPreset != PdfQualityPreset.compact)
            ? tryReadJpegSize(rawBytes)
            : null;
        if (fastSize != null &&
            math.max(fastSize.width, fastSize.height) <= maxEdge) {
          embedBytes = rawBytes;
          width = fastSize.width;
          height = fastSize.height;
        } else {
          final prepared = _prepareBytes(
            rawBytes,
            maxEdge: maxEdge,
            jpegQuality: jpegQuality,
            bakeRotationQuarterTurns: input.turns,
          );
          embedBytes = prepared.bytes;
          width = prepared.width;
          height = prepared.height;
        }

        final image = pw.MemoryImage(embedBytes);
        final format = _pageFormat(pagePreset, width, height);
        pdf.addPage(
          pw.Page(
            pageFormat: format,
            margin: pw.EdgeInsets.all(marginPoints),
            build: (_) => pw.Center(
              child: pw.Image(image, fit: pw.BoxFit.contain),
            ),
          ),
        );
        addedPages++;
      }

      final bytes = await pdf.save();
      await File(outputPath).writeAsBytes(bytes, flush: true);
      return (bytes: bytes, pageCount: addedPages);
    });

    final publicSave = await saveBytesToDownloads(built.bytes, fileName);
    final savedLocation = publicSave?.displayPath ?? outputPath;

    return (
      internalPath: outputPath,
      savedLocation: savedLocation,
      publicUri: publicSave?.uri,
      fileName: fileName,
      bytes: built.bytes.length,
      pageCount: built.pageCount,
    );
  }

  /// Copies a PDF byte payload into Android's public `Downloads/Papero/` folder
  /// via the native MediaStore channel. Returns null on non-Android platforms
  /// or if the platform channel is unavailable (e.g., tests).
  static Future<({String displayPath, String? uri})?> saveBytesToDownloads(
    Uint8List bytes,
    String fileName,
  ) async {
    if (!Platform.isAndroid) return null;
    try {
      final result = await _storageChannel.invokeMapMethod<String, dynamic>(
        'savePdfToDownloads',
        {
          'bytes': bytes,
          'fileName': fileName,
        },
      );
      if (result == null) return null;
      final displayPath = result['displayPath'] as String?;
      if (displayPath == null || displayPath.isEmpty) return null;
      return (displayPath: displayPath, uri: result['uri'] as String?);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }

  static ({Uint8List bytes, int width, int height}) _prepareBytes(
    Uint8List rawBytes, {
    required int maxEdge,
    required int jpegQuality,
    int bakeRotationQuarterTurns = 0,
  }) {
    final isJpeg =
        rawBytes.length >= 2 && rawBytes[0] == 0xFF && rawBytes[1] == 0xD8;
    final decoded =
        isJpeg ? img.decodeJpg(rawBytes) : img.decodeImage(rawBytes);
    if (decoded == null) {
      return (bytes: rawBytes, width: 612, height: 792);
    }
    var working = img.bakeOrientation(decoded);
    final turns = bakeRotationQuarterTurns % 4;
    if (turns != 0) {
      working = img.copyRotate(working, angle: turns * 90);
    }
    final longest = math.max(working.width, working.height);
    if (longest > maxEdge) {
      final scale = maxEdge / longest;
      working = img.copyResize(
        working,
        width: math.max(1, (working.width * scale).round()),
        height: math.max(1, (working.height * scale).round()),
        interpolation: img.Interpolation.linear,
      );
    }
    final jpg = img.encodeJpg(working, quality: jpegQuality);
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
}
