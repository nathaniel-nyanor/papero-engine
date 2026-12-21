import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../engine/engine.dart';
import '../models/scan_document.dart';

class ProcessedPageResult {
  final PageDiagnostics diagnostics;
  final String restoredPath;
  final String thumbnailPath;

  const ProcessedPageResult({
    required this.diagnostics,
    required this.restoredPath,
    required this.thumbnailPath,
  });
}

Raster _imageToRaster(img.Image image) {
  final rgba = image.convert(numChannels: 4);
  final w = rgba.width;
  final h = rgba.height;
  final bytes = Uint8ClampedList(w * h * 4);
  var i = 0;
  for (final pixel in rgba) {
    bytes[i++] = pixel.r.toInt();
    bytes[i++] = pixel.g.toInt();
    bytes[i++] = pixel.b.toInt();
    bytes[i++] = 255;
  }
  return Raster(width: w, height: h, data: bytes);
}

img.Image _rasterToImage(Raster raster) {
  final out = img.Image(width: raster.width, height: raster.height);
  final data = raster.data;
  var i = 0;
  for (var y = 0; y < raster.height; y++) {
    for (var x = 0; x < raster.width; x++) {
      out.setPixelRgb(x, y, data[i], data[i + 1], data[i + 2]);
      i += 4;
    }
  }
  return out;
}

img.Image _applyQuarterTurns(img.Image image, int quarterTurns) {
  final turns = quarterTurns % 4;
  if (turns == 0) return image;
  return img.copyRotate(image, angle: turns * 90);
}

img.Image _capLongEdge(img.Image image, int maxEdge) {
  final longest = math.max(image.width, image.height);
  if (longest <= maxEdge) return image;
  final scale = maxEdge / longest;
  return img.copyResize(
    image,
    width: math.max(1, (image.width * scale).round()),
    height: math.max(1, (image.height * scale).round()),
    interpolation: img.Interpolation.average,
  );
}

class ProcessingService {
  static const int maxWorkingEdge = 2048;

  /// Runs the full pure-Dart Papero Engine inside a background isolate so the
  /// UI remains responsive while restoring scans offline.
  static Future<ProcessedPageResult> processPage({
    required String originalPath,
    required String restoredPath,
    required String thumbnailPath,
    required Adjustments adjustments,
    required PageOverride override,
    required int rotationQuarterTurns,
  }) {
    return Isolate.run(() async {
      final rawBytes = await File(originalPath).readAsBytes();
      var decoded = img.decodeImage(rawBytes);
      if (decoded == null) {
        throw const FormatException('Could not decode this image file.');
      }
      decoded = img.bakeOrientation(decoded);
      decoded = _applyQuarterTurns(decoded, rotationQuarterTurns);
      decoded = _capLongEdge(decoded, maxWorkingEdge);

      final raster = _imageToRaster(decoded);
      final analysis = analyzePage(raster);
      final regs = register({0: analysis});
      final restored = restore(raster, analysis, adjustments, override, regs[0]);

      final restoredImage = _rasterToImage(restored);
      final restoredBytes = img.encodeJpg(restoredImage, quality: 92);
      await File(restoredPath).writeAsBytes(restoredBytes, flush: true);

      final thumbImage = _capLongEdge(restoredImage, 480);
      final thumbBytes = img.encodeJpg(thumbImage, quality: 82);
      await File(thumbnailPath).writeAsBytes(thumbBytes, flush: true);

      return ProcessedPageResult(
        diagnostics: PageDiagnostics.fromAnalysis(
          analysis,
          raster.width,
          raster.height,
        ),
        restoredPath: restoredPath,
        thumbnailPath: thumbnailPath,
      );
    });
  }

  /// Processes a batch of pages together using Papero's multi-page `register`
  /// so recurring page layouts share consistent margins and scale.
  static Future<List<ProcessedPageResult>> processBatch({
    required List<({
      String originalPath,
      String restoredPath,
      String thumbnailPath,
      Adjustments adjustments,
      PageOverride override,
      int rotationQuarterTurns,
    })> items,
  }) {
    return Isolate.run(() async {
      final rasters = <Raster>[];
      final analyses = <int, Analysis>{};
      final sizes = <PageSize>[];

      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        final rawBytes = await File(item.originalPath).readAsBytes();
        var decoded = img.decodeImage(rawBytes);
        if (decoded == null) {
          throw FormatException('Could not decode page ${i + 1}.');
        }
        decoded = img.bakeOrientation(decoded);
        decoded = _applyQuarterTurns(decoded, item.rotationQuarterTurns);
        decoded = _capLongEdge(decoded, maxWorkingEdge);

        final raster = _imageToRaster(decoded);
        rasters.add(raster);
        analyses[i] = analyzePage(raster);
        sizes.add(PageSize(raster.width.toDouble(), raster.height.toDouble()));
      }

      final regs = register(analyses, sizes);
      final results = <ProcessedPageResult>[];

      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        final raster = rasters[i];
        final analysis = analyses[i]!;
        final restored =
            restore(raster, analysis, item.adjustments, item.override, regs[i]);

        final restoredImage = _rasterToImage(restored);
        final restoredBytes = img.encodeJpg(restoredImage, quality: 92);
        await File(item.restoredPath).writeAsBytes(restoredBytes, flush: true);

        final thumbImage = _capLongEdge(restoredImage, 480);
        final thumbBytes = img.encodeJpg(thumbImage, quality: 82);
        await File(item.thumbnailPath).writeAsBytes(thumbBytes, flush: true);

        results.add(ProcessedPageResult(
          diagnostics: PageDiagnostics.fromAnalysis(
            analysis,
            raster.width,
            raster.height,
          ),
          restoredPath: item.restoredPath,
          thumbnailPath: item.thumbnailPath,
        ));
      }

      return results;
    });
  }
}
