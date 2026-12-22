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

Future<Raster> _decodeWorkingRaster(
  String originalPath,
  int rotationQuarterTurns,
  List<Point>? cropCorners,
  int maxEdge,
) async {
  final rawBytes = await File(originalPath).readAsBytes();
  var decoded = img.decodeImage(rawBytes);
  if (decoded == null) {
    throw const FormatException('Could not decode this image file.');
  }
  decoded = img.bakeOrientation(decoded);
  decoded = _applyQuarterTurns(decoded, rotationQuarterTurns);
  decoded = _capLongEdge(decoded, maxEdge);

  var raster = _imageToRaster(decoded);
  if (cropCorners != null && cropCorners.length == 4) {
    raster = warpQuad(raster, cropCorners, maxEdge: maxEdge);
  }
  return raster;
}

class ProcessingService {
  static const int maxWorkingEdge = 2048;

  /// Stage 1 of memory-safe batch processing: measures a single page on a
  /// downscaled copy inside an isolate and returns only its compact [Analysis]
  /// and [PageSize], freeing the full pixel buffer immediately.
  static Future<({Analysis analysis, PageSize size})> measurePageFile({
    required String originalPath,
    required int rotationQuarterTurns,
    List<Point>? cropCorners,
  }) {
    return Isolate.run(() async {
      final raster = await _decodeWorkingRaster(
        originalPath,
        rotationQuarterTurns,
        cropCorners,
        maxWorkingEdge,
      );
      final analysis = analyzePage(raster);
      return (
        analysis: analysis,
        size: PageSize(raster.width.toDouble(), raster.height.toDouble()),
      );
    });
  }

  /// Renders a single page through the unified pure-Dart engine pipeline in a
  /// background isolate, optionally using precomputed [registration] for
  /// consistent multi-page margins.
  static Future<ProcessedPageResult> processPage({
    required String originalPath,
    required String restoredPath,
    required String thumbnailPath,
    required Adjustments adjustments,
    required PageOverride override,
    required int rotationQuarterTurns,
    EnhanceMode enhanceMode = EnhanceMode.enhancedColor,
    List<Point>? cropCorners,
    Registration? registration,
  }) {
    return Isolate.run(() async {
      final hasCrop = cropCorners != null && cropCorners.length == 4;
      final raster = await _decodeWorkingRaster(
        originalPath,
        rotationQuarterTurns,
        cropCorners,
        maxWorkingEdge,
      );

      final analysis = analyzePage(raster);
      final effectiveReg = registration ?? register({0: analysis})[0];
      final restored = runEnginePipeline(
        source: raster,
        analysis: analysis,
        adjustments: adjustments,
        override: override,
        registration: effectiveReg,
        enhanceMode: enhanceMode,
        manualCropApplied: hasCrop,
      );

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
          enhanceMode: enhanceMode,
          cropApplied: hasCrop,
        ),
        restoredPath: restoredPath,
        thumbnailPath: thumbnailPath,
      );
    });
  }
}
