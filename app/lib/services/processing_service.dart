import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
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

class _CachedWorkingPage {
  final String key;
  final Uint8List rgbaBytes;
  final int width;
  final int height;
  final bool cropped;
  Analysis? phoneAnalysis;
  Analysis? fullAnalysis;

  _CachedWorkingPage({
    required this.key,
    required this.rgbaBytes,
    required this.width,
    required this.height,
    required this.cropped,
  });
}

Raster _imageToRasterCapped(img.Image image, int maxEdge) {
  final srcW = image.width;
  final srcH = image.height;
  final longest = math.max(srcW, srcH);
  final outW = longest > maxEdge ? math.max(1, (srcW * maxEdge / longest).round()) : srcW;
  final outH = longest > maxEdge ? math.max(1, (srcH * maxEdge / longest).round()) : srcH;

  final rgb = image.getBytes(order: img.ChannelOrder.rgb);
  final srcStride = srcW * 3;
  final bytes = Uint8ClampedList(outW * outH * 4);

  if (outW == srcW && outH == srcH) {
    var s = 0;
    var d = 0;
    final count = srcW * srcH;
    for (var i = 0; i < count; i++) {
      bytes[d++] = rgb[s++];
      bytes[d++] = rgb[s++];
      bytes[d++] = rgb[s++];
      bytes[d++] = 255;
    }
    return Raster(width: outW, height: outH, data: bytes);
  }

  final scaleX = srcW / outW;
  final scaleY = srcH / outH;
  final useBox = scaleX >= 1.8 && scaleY >= 1.8;
  var d = 0;

  if (useBox) {
    for (var y = 0; y < outH; y++) {
      final y0 = (y * scaleY).floor();
      final y1 = math.min(srcH, math.max(y0 + 1, ((y + 1) * scaleY).floor()));
      for (var x = 0; x < outW; x++) {
        final x0 = (x * scaleX).floor();
        final x1 = math.min(srcW, math.max(x0 + 1, ((x + 1) * scaleX).floor()));
        var r = 0, g = 0, b = 0, count = 0;
        for (var sy = y0; sy < y1; sy++) {
          var s = sy * srcStride + x0 * 3;
          for (var sx = x0; sx < x1; sx++) {
            r += rgb[s];
            g += rgb[s + 1];
            b += rgb[s + 2];
            s += 3;
            count++;
          }
        }
        bytes[d++] = r ~/ count;
        bytes[d++] = g ~/ count;
        bytes[d++] = b ~/ count;
        bytes[d++] = 255;
      }
    }
  } else {
    final maxX = (srcW - 1.001).toDouble();
    final maxY = (srcH - 1.001).toDouble();
    for (var y = 0; y < outH; y++) {
      var fy = (y + 0.5) * scaleY - 0.5;
      if (fy < 0) {
        fy = 0;
      } else if (fy > maxY) {
        fy = maxY;
      }
      final iy = fy.toInt();
      final ft = ((fy - iy) * 256.0 + 0.5).toInt();
      final imt = 256 - ft;
      final row0 = iy * srcStride;
      final row1 = row0 + srcStride;
      for (var x = 0; x < outW; x++) {
        var fx = (x + 0.5) * scaleX - 0.5;
        if (fx < 0) {
          fx = 0;
        } else if (fx > maxX) {
          fx = maxX;
        }
        final ix = fx.toInt();
        final fu = ((fx - ix) * 256.0 + 0.5).toInt();
        final imu = 256 - fu;
        final w00 = imu * imt;
        final w10 = fu * imt;
        final w01 = imu * ft;
        final w11 = fu * ft;
        final c0 = ix * 3;
        final p00 = row0 + c0;
        final p10 = p00 + 3;
        final p01 = row1 + c0;
        final p11 = p01 + 3;
        bytes[d++] = (rgb[p00] * w00 +
                rgb[p10] * w10 +
                rgb[p01] * w01 +
                rgb[p11] * w11 +
                32768) >>
            16;
        bytes[d++] = (rgb[p00 + 1] * w00 +
                rgb[p10 + 1] * w10 +
                rgb[p01 + 1] * w01 +
                rgb[p11 + 1] * w11 +
                32768) >>
            16;
        bytes[d++] = (rgb[p00 + 2] * w00 +
                rgb[p10 + 2] * w10 +
                rgb[p01 + 2] * w01 +
                rgb[p11 + 2] * w11 +
                32768) >>
            16;
        bytes[d++] = 255;
      }
    }
  }

  return Raster(width: outW, height: outH, data: bytes);
}

img.Image _rasterToImage(Raster raster) {
  final copy = Uint8List.fromList(raster.data);
  return img.Image.fromBytes(
    width: raster.width,
    height: raster.height,
    bytes: copy.buffer,
    numChannels: 4,
    order: img.ChannelOrder.rgba,
  );
}

img.Image _applyQuarterTurns(img.Image image, int quarterTurns) {
  final turns = ((quarterTurns % 4) + 4) % 4;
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
    interpolation: img.Interpolation.linear,
  );
}

Raster _applyAutoOrManualCrop(
  Raster raster,
  List<Point>? cropCorners,
  int maxEdge, {
  bool autoCrop = true,
}) {
  var corners = cropCorners != null && cropCorners.length == 4 ? cropCorners : null;
  if (corners == null && autoCrop) {
    corners = detectDocumentCorners(raster);
  }
  if (corners == null || isFullFrameQuad(corners)) {
    return raster;
  }
  return warpQuad(raster, corners, maxEdge: maxEdge);
}

({Raster raster, bool cropped}) _cropWithFlag(
  Raster raster,
  List<Point>? cropCorners,
  int maxEdge, {
  bool autoCrop = true,
}) {
  var corners = cropCorners != null && cropCorners.length == 4 ? cropCorners : null;
  if (corners == null && autoCrop) {
    corners = detectDocumentCorners(raster);
  }
  if (corners != null && isFullFrameQuad(corners)) {
    // Explicit "No crop" from the crop screen.
    return (raster: raster, cropped: false);
  }
  if (corners != null) {
    return (raster: warpQuad(raster, corners, maxEdge: maxEdge), cropped: true);
  }
  return (raster: raster, cropped: false);
}

/// Decodes, orients, and caps an image using pure Dart (fallback when native
/// Android BitmapFactory channel is unavailable).
Future<Raster> _decodeOrientedRasterDart(
  String originalPath,
  int rotationQuarterTurns,
  int maxEdge,
) async {
  final decoded = await _decodeOriented(originalPath, rotationQuarterTurns);
  return _imageToRasterCapped(decoded, maxEdge);
}

Future<img.Image> _decodeOriented(String path, int rotationQuarterTurns) async {
  final rawBytes = await File(path).readAsBytes();
  final isJpeg = rawBytes.length >= 2 && rawBytes[0] == 0xFF && rawBytes[1] == 0xD8;
  var decoded = isJpeg ? img.decodeJpg(rawBytes) : img.decodeImage(rawBytes);
  if (decoded == null) {
    throw const FormatException('Could not decode this image file.');
  }
  decoded = img.bakeOrientation(decoded);
  return _applyQuarterTurns(decoded, rotationQuarterTurns);
}

String _cropSignature(List<Point>? cropCorners) {
  if (cropCorners == null || cropCorners.length != 4) return 'auto';
  return cropCorners
      .map((p) => '${p.x.toStringAsFixed(4)},${p.y.toStringAsFixed(4)}')
      .join(';');
}

class ProcessingService {
  static const int maxWorkingEdge = 1900;
  static const int _thumbMaxEdge = 480;
  static const int _restoredQuality = 92;
  static const int _thumbQuality = 82;
  static const MethodChannel _channel =
      MethodChannel('dev.papero.papero_scan/storage');

  static _CachedWorkingPage? _cachedPage;

  static Future<({int width, int height})?> _nativeReadOrientedSize(
    String path,
    int turns,
  ) async {
    if (!Platform.isAndroid) return null;
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'readOrientedSize',
        {
          'path': path,
          'rotationQuarterTurns': turns,
        },
      );
      if (result == null) return null;
      final w = (result['width'] as num?)?.toInt();
      final h = (result['height'] as num?)?.toInt();
      if (w == null || h == null || w <= 0 || h <= 0) return null;
      return (width: w, height: h);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static Future<({Uint8List rgba, int width, int height})?>
      _nativeDecodeOrientedRgba(
    String path,
    int turns,
    int maxEdge,
  ) async {
    if (!Platform.isAndroid) return null;
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'decodeOrientedRgba',
        {
          'path': path,
          'rotationQuarterTurns': turns,
          'maxEdge': maxEdge,
        },
      );
      if (result == null) return null;
      final rgba = result['rgba'] as Uint8List?;
      final w = (result['width'] as num?)?.toInt();
      final h = (result['height'] as num?)?.toInt();
      if (rgba == null || w == null || h == null || w <= 0 || h <= 0) {
        return null;
      }
      return (rgba: rgba, width: w, height: h);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static Future<bool> _nativeEncodeRgbaPair({
    required Uint8List rgba,
    required int width,
    required int height,
    required String restoredPath,
    required String thumbnailPath,
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'encodeRgbaPair',
        {
          'rgba': rgba,
          'width': width,
          'height': height,
          'restoredPath': restoredPath,
          'restoredQuality': _restoredQuality,
          'thumbnailPath': thumbnailPath,
          'thumbMaxEdge': _thumbMaxEdge,
          'thumbQuality': _thumbQuality,
        },
      );
      return ok == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Reads an image's EXIF-oriented, user-rotated dimensions on a background
  /// thread/isolate so the crop UI always matches the displayed orientation.
  static Future<({int width, int height})?> readOrientedSize({
    required String originalPath,
    required int rotationQuarterTurns,
  }) async {
    final native = await _nativeReadOrientedSize(
      originalPath,
      rotationQuarterTurns,
    );
    if (native != null) return native;

    return Isolate.run(() async {
      final decoded = await _decodeOriented(originalPath, rotationQuarterTurns);
      return (width: decoded.width, height: decoded.height);
    });
  }

  /// Finds the page boundary in a photo (after EXIF + user rotation) and
  /// returns normalized `[tl, tr, br, bl]` corners, or `null` if none found.
  /// Used to pre-place the handles in the crop screen.
  static Future<List<Point>?> detectCorners({
    required String originalPath,
    required int rotationQuarterTurns,
  }) async {
    final native = await _nativeDecodeOrientedRgba(
      originalPath,
      rotationQuarterTurns,
      1024,
    );
    if (native != null) {
      final ttd = TransferableTypedData.fromList([native.rgba]);
      final w = native.width;
      final h = native.height;
      return Isolate.run(() {
        final bytes = ttd.materialize().asUint8List();
        final raster = Raster(
          width: w,
          height: h,
          data: Uint8ClampedList.view(bytes.buffer, bytes.offsetInBytes, bytes.length),
        );
        return detectDocumentCorners(raster);
      });
    }

    return Isolate.run(() async {
      final raster = await _decodeOrientedRasterDart(
        originalPath,
        rotationQuarterTurns,
        1024,
      );
      return detectDocumentCorners(raster);
    });
  }

  static Future<_CachedWorkingPage> _loadOrCropWorkingPage({
    required String originalPath,
    required int rotationQuarterTurns,
    required List<Point>? cropCorners,
  }) async {
    final key = '$originalPath|$rotationQuarterTurns|${_cropSignature(cropCorners)}';
    final cached = _cachedPage;
    if (cached != null && cached.key == key) {
      return cached;
    }

    final native = await _nativeDecodeOrientedRgba(
      originalPath,
      rotationQuarterTurns,
      maxWorkingEdge,
    );

    final ({Uint8List rgba, int width, int height, bool cropped}) croppedData;
    if (native != null) {
      final ttd = TransferableTypedData.fromList([native.rgba]);
      final w = native.width;
      final h = native.height;
      final corners = cropCorners != null ? List<Point>.from(cropCorners) : null;
      croppedData = await Isolate.run(() {
        final bytes = ttd.materialize().asUint8List();
        final src = Raster(
          width: w,
          height: h,
          data: Uint8ClampedList.view(bytes.buffer, bytes.offsetInBytes, bytes.length),
        );
        final (:raster, :cropped) = _cropWithFlag(src, corners, maxWorkingEdge);
        final outBytes = Uint8List.view(
          raster.data.buffer,
          raster.data.offsetInBytes,
          raster.data.lengthInBytes,
        );
        final outTtd = TransferableTypedData.fromList([outBytes]);
        return (
          ttd: outTtd,
          width: raster.width,
          height: raster.height,
          cropped: cropped,
        );
      }).then((r) => (
            rgba: r.ttd.materialize().asUint8List(),
            width: r.width,
            height: r.height,
            cropped: r.cropped,
          ));
    } else {
      final corners = cropCorners != null ? List<Point>.from(cropCorners) : null;
      croppedData = await Isolate.run(() async {
        final src = await _decodeOrientedRasterDart(
          originalPath,
          rotationQuarterTurns,
          maxWorkingEdge,
        );
        final (:raster, :cropped) = _cropWithFlag(src, corners, maxWorkingEdge);
        final outBytes = Uint8List.view(
          raster.data.buffer,
          raster.data.offsetInBytes,
          raster.data.lengthInBytes,
        );
        final outTtd = TransferableTypedData.fromList([outBytes]);
        return (
          ttd: outTtd,
          width: raster.width,
          height: raster.height,
          cropped: cropped,
        );
      }).then((r) => (
            rgba: r.ttd.materialize().asUint8List(),
            width: r.width,
            height: r.height,
            cropped: r.cropped,
          ));
    }

    final entry = _CachedWorkingPage(
      key: key,
      rgbaBytes: croppedData.rgba,
      width: croppedData.width,
      height: croppedData.height,
      cropped: croppedData.cropped,
    );
    _cachedPage = entry;
    return entry;
  }

  /// Stage 1 of memory-safe batch processing: measures a single page on a
  /// downscaled copy inside an isolate and returns only its compact [Analysis]
  /// and [PageSize], freeing the full pixel buffer immediately.
  static Future<({Analysis analysis, PageSize size})> measurePageFile({
    required String originalPath,
    required int rotationQuarterTurns,
    List<Point>? cropCorners,
  }) async {
    final native = await _nativeDecodeOrientedRgba(
      originalPath,
      rotationQuarterTurns,
      maxWorkingEdge,
    );
    if (native != null) {
      final ttd = TransferableTypedData.fromList([native.rgba]);
      final w = native.width;
      final h = native.height;
      final corners = cropCorners != null ? List<Point>.from(cropCorners) : null;
      return Isolate.run(() {
        final bytes = ttd.materialize().asUint8List();
        final src = Raster(
          width: w,
          height: h,
          data: Uint8ClampedList.view(bytes.buffer, bytes.offsetInBytes, bytes.length),
        );
        final raster = _applyAutoOrManualCrop(src, corners, maxWorkingEdge);
        final analysis = analyzePage(raster);
        return (
          analysis: analysis,
          size: PageSize(raster.width.toDouble(), raster.height.toDouble()),
        );
      });
    }

    final corners = cropCorners != null ? List<Point>.from(cropCorners) : null;
    return Isolate.run(() async {
      final src = await _decodeOrientedRasterDart(
        originalPath,
        rotationQuarterTurns,
        maxWorkingEdge,
      );
      final raster = _applyAutoOrManualCrop(src, corners, maxWorkingEdge);
      final analysis = analyzePage(raster);
      return (
        analysis: analysis,
        size: PageSize(raster.width.toDouble(), raster.height.toDouble()),
      );
    });
  }

  /// Renders a single page through the unified pure-Dart engine pipeline in a
  /// background isolate, reusing cached post-crop pixels and native Android
  /// BitmapFactory decode/encode when available.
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
  }) async {
    final entry = await _loadOrCropWorkingPage(
      originalPath: originalPath,
      rotationQuarterTurns: rotationQuarterTurns,
      cropCorners: cropCorners,
    );

    final isPhoneMode = enhanceMode != EnhanceMode.paperoAuto;
    final cachedAnalysis =
        isPhoneMode ? entry.phoneAnalysis : entry.fullAnalysis;
    final sourceTtd = TransferableTypedData.fromList([entry.rgbaBytes]);
    final width = entry.width;
    final height = entry.height;
    final hasCrop = entry.cropped;

    final isolateResult = await Isolate.run(() async {
      final bytes = sourceTtd.materialize().asUint8List();
      final raster = Raster(
        width: width,
        height: height,
        data: Uint8ClampedList.view(
          bytes.buffer,
          bytes.offsetInBytes,
          bytes.lengthInBytes,
        ),
      );

      final analysis = cachedAnalysis ??
          (isPhoneMode
              ? analyzePhonePage(raster, alreadyCropped: hasCrop)
              : analyzePage(raster));
      final effectiveReg =
          registration ?? (isPhoneMode ? null : register({0: analysis})[0]);
      final result = runEnginePipelineWithInfo(
        source: raster,
        analysis: analysis,
        adjustments: adjustments,
        override: override,
        registration: effectiveReg,
        enhanceMode: enhanceMode,
        manualCropApplied: hasCrop,
      );

      final outBytes = Uint8List.view(
        result.raster.data.buffer,
        result.raster.data.offsetInBytes,
        result.raster.data.lengthInBytes,
      );
      final outTtd = TransferableTypedData.fromList([outBytes]);

      return (
        analysis: analysis,
        deblurred: result.deblurred,
        outWidth: result.raster.width,
        outHeight: result.raster.height,
        outTtd: outTtd,
      );
    });

    if (isPhoneMode) {
      entry.phoneAnalysis ??= isolateResult.analysis;
    } else {
      entry.fullAnalysis ??= isolateResult.analysis;
    }

    final outRgba = isolateResult.outTtd.materialize().asUint8List();
    final encodedNative = await _nativeEncodeRgbaPair(
      rgba: outRgba,
      width: isolateResult.outWidth,
      height: isolateResult.outHeight,
      restoredPath: restoredPath,
      thumbnailPath: thumbnailPath,
    );

    if (!encodedNative) {
      final encodeTtd = TransferableTypedData.fromList([outRgba]);
      final outW = isolateResult.outWidth;
      final outH = isolateResult.outHeight;
      await Isolate.run(() async {
        final bytes = encodeTtd.materialize().asUint8List();
        final restored = Raster(
          width: outW,
          height: outH,
          data: Uint8ClampedList.view(
            bytes.buffer,
            bytes.offsetInBytes,
            bytes.lengthInBytes,
          ),
        );
        final restoredImage = _rasterToImage(restored);
        final restoredBytes =
            img.encodeJpg(restoredImage, quality: _restoredQuality);
        await File(restoredPath).writeAsBytes(restoredBytes, flush: true);

        final thumbImage = _capLongEdge(restoredImage, _thumbMaxEdge);
        final thumbBytes = img.encodeJpg(thumbImage, quality: _thumbQuality);
        await File(thumbnailPath).writeAsBytes(thumbBytes, flush: true);
      });
    }

    return ProcessedPageResult(
      diagnostics: PageDiagnostics.fromAnalysis(
        isolateResult.analysis,
        width,
        height,
        enhanceMode: enhanceMode,
        cropApplied: hasCrop,
        deblurred: isolateResult.deblurred,
      ),
      restoredPath: restoredPath,
      thumbnailPath: thumbnailPath,
    );
  }
}
