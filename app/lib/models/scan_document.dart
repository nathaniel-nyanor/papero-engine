import '../engine/engine.dart';

enum PageStatus {
  queued,
  analyzing,
  restoring,
  ready,
  error,
}

enum PdfPagePreset {
  autoMatch,
  a4,
  letter,
}

enum PdfQualityPreset {
  compact,
  balanced,
  high,
}

class PageDiagnostics {
  final double angle;
  final double shift;
  final double unrotatedShift;
  final bool review;
  final bool isPhotoCapture;
  final bool hasFrame;
  final bool isRuled;
  final bool hasShadows;
  final bool hasBleed;
  final double bleedAmount;
  final int paperR;
  final int paperG;
  final int paperB;
  final double aspect;
  final int originalWidth;
  final int originalHeight;
  final bool paperoApplied;
  final EnhanceMode enhanceMode;
  final bool cropApplied;

  const PageDiagnostics({
    required this.angle,
    required this.shift,
    required this.unrotatedShift,
    required this.review,
    required this.isPhotoCapture,
    required this.hasFrame,
    required this.isRuled,
    required this.hasShadows,
    required this.hasBleed,
    required this.bleedAmount,
    required this.paperR,
    required this.paperG,
    required this.paperB,
    required this.aspect,
    required this.originalWidth,
    required this.originalHeight,
    this.paperoApplied = true,
    this.enhanceMode = EnhanceMode.paperoAuto,
    this.cropApplied = false,
  });

  factory PageDiagnostics.fromAnalysis(
    Analysis a,
    int width,
    int height, {
    EnhanceMode enhanceMode = EnhanceMode.paperoAuto,
    bool cropApplied = false,
  }) {
    final stock = a.stock;
    final hasFrame = stock != null &&
        (stock.frame.top > 0 ||
            stock.frame.bottom < 1 ||
            stock.frame.left > 0 ||
            stock.frame.right < 1);
    final hasShadows = stock != null &&
        (stock.folds[0] != null || stock.folds[1] != null || hasFrame);
    final bleed = a.ink?.bleed ?? 0;
    return PageDiagnostics(
      angle: a.angle,
      shift: a.shift,
      unrotatedShift: a.unrotatedShift,
      review: a.review,
      isPhotoCapture: a.capture != null,
      hasFrame: hasFrame,
      isRuled: a.ruled,
      hasShadows: hasShadows,
      hasBleed: bleed > 0.08,
      bleedAmount: bleed,
      paperR: a.paper[0],
      paperG: a.paper[1],
      paperB: a.paper[2],
      aspect: a.aspect,
      originalWidth: width,
      originalHeight: height,
      paperoApplied: stock != null,
      enhanceMode: enhanceMode,
      cropApplied: cropApplied,
    );
  }

  /// Plain-language summary explaining what actually ran on this page.
  String get summary {
    final notes = <String>[];
    if (cropApplied) notes.add('Perspective cropped');
    if (enhanceMode != EnhanceMode.paperoAuto) {
      notes.add('${enhanceMode.label} scan filter');
      notes.add('Shadows flattened');
    } else if (!paperoApplied) {
      notes.add('Auto-detect skipped (no clean edges)');
    } else {
      if (isPhotoCapture) {
        notes.add('Perspective corrected');
      } else if (angle.abs() >= 0.05) {
        final dir = angle > 0 ? 'clockwise' : 'counter-clockwise';
        notes.add('Levelled ${angle.abs().toStringAsFixed(1)}° ($dir)');
      } else {
        notes.add('Already level');
      }
      if (hasShadows) notes.add('Shadows softened');
      if (hasBleed) notes.add('Show-through reduced');
      if (isRuled) notes.add('Ruled frame detected');
    }
    return notes.join(' · ');
  }

  /// True when Papero Auto could not detect the paper and no enhancer ran.
  bool get autoSkipped =>
      enhanceMode == EnhanceMode.paperoAuto && !paperoApplied && !cropApplied;

  /// Plain-language reason why a page may deserve a quick human check.
  String? get reviewReason {
    if (autoSkipped) {
      return 'Papero Auto skipped this photo because clean page edges were not found (e.g. sideways, folded, or cropped). Try rotating, switching to Color / B&W, or using Crop & Dewarp.';
    }
    if (!review || enhanceMode != EnhanceMode.paperoAuto) return null;
    if (angle.abs() > 3) {
      return 'Large tilt (${angle.toStringAsFixed(1)}°) detected. Verify the page looks level before exporting.';
    }
    if (shift.abs() > 12) {
      return 'Content sits far off-center. Check that margins did not clip any edge text.';
    }
    if (!hasFrame && !isPhotoCapture && angle == 0) {
      return 'Few page-edge clues were found. Best on a flat page with clear margins.';
    }
    return 'Check edges and alignment carefully before finalizing your PDF.';
  }

  Map<String, dynamic> toJson() => {
        'angle': angle,
        'shift': shift,
        'unrotatedShift': unrotatedShift,
        'review': review,
        'isPhotoCapture': isPhotoCapture,
        'hasFrame': hasFrame,
        'isRuled': isRuled,
        'hasShadows': hasShadows,
        'hasBleed': hasBleed,
        'bleedAmount': bleedAmount,
        'paperR': paperR,
        'paperG': paperG,
        'paperB': paperB,
        'aspect': aspect,
        'originalWidth': originalWidth,
        'originalHeight': originalHeight,
        'paperoApplied': paperoApplied,
        'enhanceMode': enhanceMode.index,
        'cropApplied': cropApplied,
      };

  factory PageDiagnostics.fromJson(Map<String, dynamic> json) =>
      PageDiagnostics(
        angle: (json['angle'] as num?)?.toDouble() ?? 0,
        shift: (json['shift'] as num?)?.toDouble() ?? 0,
        unrotatedShift: (json['unrotatedShift'] as num?)?.toDouble() ?? 0,
        review: json['review'] as bool? ?? false,
        isPhotoCapture: json['isPhotoCapture'] as bool? ?? false,
        hasFrame: json['hasFrame'] as bool? ?? false,
        isRuled: json['isRuled'] as bool? ?? false,
        hasShadows: json['hasShadows'] as bool? ?? false,
        hasBleed: json['hasBleed'] as bool? ?? false,
        bleedAmount: (json['bleedAmount'] as num?)?.toDouble() ?? 0,
        paperR: json['paperR'] as int? ?? 250,
        paperG: json['paperG'] as int? ?? 250,
        paperB: json['paperB'] as int? ?? 250,
        aspect: (json['aspect'] as num?)?.toDouble() ?? 0.75,
        originalWidth: json['originalWidth'] as int? ?? 1000,
        originalHeight: json['originalHeight'] as int? ?? 1400,
        paperoApplied: json['paperoApplied'] as bool? ?? true,
        enhanceMode: EnhanceMode.values[
            ((json['enhanceMode'] as int?) ?? 0)
                .clamp(0, EnhanceMode.values.length - 1)],
        cropApplied: json['cropApplied'] as bool? ?? false,
      );
}

class ScanPage {
  final String id;
  final String originalPath;
  final String? restoredPath;
  final String? thumbnailPath;
  final Adjustments adjustments;
  final PageOverride override;
  final PageDiagnostics? diagnostics;
  final PageStatus status;
  final String? errorMessage;
  final int rotationQuarterTurns;
  final EnhanceMode enhanceMode;
  final List<Point>? cropCorners;

  const ScanPage({
    required this.id,
    required this.originalPath,
    this.restoredPath,
    this.thumbnailPath,
    this.adjustments = defaultAdjustments,
    this.override = const PageOverride(),
    this.diagnostics,
    this.status = PageStatus.queued,
    this.errorMessage,
    this.rotationQuarterTurns = 0,
    this.enhanceMode = EnhanceMode.enhancedColor,
    this.cropCorners,
  });

  ScanPage copyWith({
    String? originalPath,
    String? restoredPath,
    String? thumbnailPath,
    Adjustments? adjustments,
    PageOverride? override,
    PageDiagnostics? diagnostics,
    PageStatus? status,
    String? errorMessage,
    bool clearError = false,
    int? rotationQuarterTurns,
    EnhanceMode? enhanceMode,
    List<Point>? cropCorners,
    bool clearCrop = false,
  }) =>
      ScanPage(
        id: id,
        originalPath: originalPath ?? this.originalPath,
        restoredPath: restoredPath ?? this.restoredPath,
        thumbnailPath: thumbnailPath ?? this.thumbnailPath,
        adjustments: adjustments ?? this.adjustments,
        override: override ?? this.override,
        diagnostics: diagnostics ?? this.diagnostics,
        status: status ?? this.status,
        errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
        rotationQuarterTurns: rotationQuarterTurns ?? this.rotationQuarterTurns,
        enhanceMode: enhanceMode ?? this.enhanceMode,
        cropCorners: clearCrop ? null : (cropCorners ?? this.cropCorners),
      );

  String get statusLabel => switch (status) {
        PageStatus.queued => 'Queued for processing',
        PageStatus.analyzing => 'Measuring paper & alignment…',
        PageStatus.restoring => 'Enhancing & flattening shadows…',
        PageStatus.ready => diagnostics?.autoSkipped == true
            ? 'Auto skipped · Needs review'
            : (diagnostics?.review == true &&
                    enhanceMode == EnhanceMode.paperoAuto
                ? 'Ready · Review recommended'
                : 'Ready'),
        PageStatus.error => errorMessage ?? 'Processing failed',
      };

  Map<String, dynamic> toJson() => {
        'id': id,
        'originalPath': originalPath,
        'restoredPath': restoredPath,
        'thumbnailPath': thumbnailPath,
        'adjustments': adjustments.toJson(),
        'override': override.toJson(),
        'diagnostics': diagnostics?.toJson(),
        'status': status == PageStatus.ready ? 'ready' : 'queued',
        'rotationQuarterTurns': rotationQuarterTurns,
        'enhanceMode': enhanceMode.index,
        if (cropCorners != null)
          'cropCorners':
              cropCorners!.map((p) => {'x': p.x, 'y': p.y}).toList(),
      };

  factory ScanPage.fromJson(Map<String, dynamic> json) => ScanPage(
        id: json['id'] as String,
        originalPath: json['originalPath'] as String,
        restoredPath: json['restoredPath'] as String?,
        thumbnailPath: json['thumbnailPath'] as String?,
        adjustments: json['adjustments'] != null
            ? Adjustments.fromJson(json['adjustments'] as Map<String, dynamic>)
            : defaultAdjustments,
        override: json['override'] != null
            ? PageOverride.fromJson(json['override'] as Map<String, dynamic>)
            : const PageOverride(),
        diagnostics: json['diagnostics'] != null
            ? PageDiagnostics.fromJson(
                json['diagnostics'] as Map<String, dynamic>,
              )
            : null,
        status: json['status'] == 'ready' && json['restoredPath'] != null
            ? PageStatus.ready
            : PageStatus.queued,
        rotationQuarterTurns: json['rotationQuarterTurns'] as int? ?? 0,
        enhanceMode: EnhanceMode.values[
            ((json['enhanceMode'] as int?) ?? 1)
                .clamp(0, EnhanceMode.values.length - 1)],
        cropCorners: (json['cropCorners'] as List<dynamic>?)
            ?.map((e) => Point(
                  ((e as Map<String, dynamic>)['x'] as num).toDouble(),
                  (e['y'] as num).toDouble(),
                ))
            .toList(),
      );
}

class ScanDocument {
  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<ScanPage> pages;
  final String? lastPdfPath;
  final bool matchMargins;

  const ScanDocument({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    required this.pages,
    this.lastPdfPath,
    this.matchMargins = true,
  });

  int get reviewCount =>
      pages.where((p) => p.diagnostics?.review == true).length;
  int get processingCount => pages
      .where((p) =>
          p.status == PageStatus.queued ||
          p.status == PageStatus.analyzing ||
          p.status == PageStatus.restoring)
      .length;
  bool get isReady => pages.isNotEmpty && processingCount == 0;

  ScanDocument copyWith({
    String? title,
    DateTime? updatedAt,
    List<ScanPage>? pages,
    String? lastPdfPath,
    bool? matchMargins,
  }) =>
      ScanDocument(
        id: id,
        title: title ?? this.title,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        pages: pages ?? this.pages,
        lastPdfPath: lastPdfPath ?? this.lastPdfPath,
        matchMargins: matchMargins ?? this.matchMargins,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'pages': pages.map((p) => p.toJson()).toList(),
        'lastPdfPath': lastPdfPath,
        'matchMargins': matchMargins,
      };

  factory ScanDocument.fromJson(Map<String, dynamic> json) => ScanDocument(
        id: json['id'] as String,
        title: json['title'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
        updatedAt: DateTime.parse(json['updatedAt'] as String),
        pages: (json['pages'] as List<dynamic>)
            .map((e) => ScanPage.fromJson(e as Map<String, dynamic>))
            .toList(),
        lastPdfPath: json['lastPdfPath'] as String?,
        matchMargins: json['matchMargins'] as bool? ?? true,
      );
}
