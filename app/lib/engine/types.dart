import 'dart:typed_data';

class Raster {
  final int width;
  final int height;
  final Uint8ClampedList data;

  const Raster({
    required this.width,
    required this.height,
    required this.data,
  });

  Raster clone() => Raster(
        width: width,
        height: height,
        data: Uint8ClampedList.fromList(data),
      );
}

class Region {
  final double x;
  final double y;
  final double pageWidth;
  final double pageHeight;

  const Region({
    required this.x,
    required this.y,
    required this.pageWidth,
    required this.pageHeight,
  });
}

class Bounds {
  double left;
  double top;
  double right;
  double bottom;

  Bounds({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  Bounds copyWith({double? left, double? top, double? right, double? bottom}) =>
      Bounds(
        left: left ?? this.left,
        top: top ?? this.top,
        right: right ?? this.right,
        bottom: bottom ?? this.bottom,
      );

  Map<String, dynamic> toJson() => {
        'left': left,
        'top': top,
        'right': right,
        'bottom': bottom,
      };

  factory Bounds.fromJson(Map<String, dynamic> json) => Bounds(
        left: (json['left'] as num).toDouble(),
        top: (json['top'] as num).toDouble(),
        right: (json['right'] as num).toDouble(),
        bottom: (json['bottom'] as num).toDouble(),
      );
}

class Point {
  final double x;
  final double y;

  const Point(this.x, this.y);
}

typedef Corners = List<Point>; // Always length 4: [tl, tr, br, bl]
typedef RGB = List<int>; // Always length 3: [r, g, b]

class Tone {
  final double contrast;
  final double deyellow;
  final double sharpen;
  final double brightness;
  final bool showThrough;

  const Tone({
    this.contrast = 0,
    this.deyellow = 0,
    this.sharpen = 20,
    this.brightness = 0,
    this.showThrough = true,
  });
}

class Ink {
  final double black;
  final double bleed;
  final double pigment;

  const Ink({
    required this.black,
    required this.bleed,
    required this.pigment,
  });
}

class Paper {
  final RGB color;
  final double grain;
  final Bounds frame;
  final Bounds? rim;
  final Uint8List field;
  final List<Uint8List?> folds; // Always length 2: [left, right]

  const Paper({
    required this.color,
    required this.grain,
    required this.frame,
    this.rim,
    required this.field,
    required this.folds,
  });
}

class Capture {
  final double aspect;
  final double scale;
  final Bounds frame;

  const Capture({
    required this.aspect,
    required this.scale,
    required this.frame,
  });
}

class Sheet {
  final Corners corners;
  final Bounds box;
  final double angle;
  final Capture capture;

  const Sheet({
    required this.corners,
    required this.box,
    required this.angle,
    required this.capture,
  });
}

class Analysis {
  final double angle;
  final double shift;
  final double unrotatedShift;
  final bool review;
  final RGB paper;
  final Paper? stock;
  final Ink? ink;
  final Bounds? print;
  final Bounds? box;
  final bool ruled;
  final Capture? capture;
  final Corners? corners;
  final double aspect;
  final bool likelySideways;

  const Analysis({
    required this.angle,
    required this.shift,
    required this.unrotatedShift,
    required this.review,
    required this.paper,
    required this.stock,
    this.ink,
    this.print,
    this.box,
    this.ruled = false,
    this.capture,
    this.corners,
    required this.aspect,
    this.likelySideways = false,
  });
}

class Adjustments extends Tone {
  final bool straighten;
  final bool center;
  final bool match;
  final bool clean;
  final double strength;

  const Adjustments({
    this.straighten = true,
    this.center = true,
    this.match = true,
    this.clean = true,
    this.strength = 100,
    super.showThrough = true,
    super.sharpen = 20,
    super.contrast = 0,
    super.deyellow = 0,
    super.brightness = 0,
  });

  Adjustments copyWith({
    bool? straighten,
    bool? center,
    bool? match,
    bool? clean,
    double? strength,
    bool? showThrough,
    double? sharpen,
    double? contrast,
    double? deyellow,
    double? brightness,
  }) =>
      Adjustments(
        straighten: straighten ?? this.straighten,
        center: center ?? this.center,
        match: match ?? this.match,
        clean: clean ?? this.clean,
        strength: strength ?? this.strength,
        showThrough: showThrough ?? this.showThrough,
        sharpen: sharpen ?? this.sharpen,
        contrast: contrast ?? this.contrast,
        deyellow: deyellow ?? this.deyellow,
        brightness: brightness ?? this.brightness,
      );

  Map<String, dynamic> toJson() => {
        'straighten': straighten,
        'center': center,
        'match': match,
        'clean': clean,
        'strength': strength,
        'showThrough': showThrough,
        'sharpen': sharpen,
        'contrast': contrast,
        'deyellow': deyellow,
        'brightness': brightness,
      };

  factory Adjustments.fromJson(Map<String, dynamic> json) => Adjustments(
        straighten: json['straighten'] as bool? ?? true,
        center: json['center'] as bool? ?? true,
        match: json['match'] as bool? ?? true,
        clean: json['clean'] as bool? ?? true,
        strength: (json['strength'] as num?)?.toDouble() ?? 100,
        showThrough: json['showThrough'] as bool? ?? true,
        sharpen: (json['sharpen'] as num?)?.toDouble() ?? 20,
        contrast: (json['contrast'] as num?)?.toDouble() ?? 0,
        deyellow: (json['deyellow'] as num?)?.toDouble() ?? 0,
        brightness: (json['brightness'] as num?)?.toDouble() ?? 0,
      );
}

class PageOverride {
  final double? angle;
  final double? shift;

  const PageOverride({this.angle, this.shift});

  bool get isEmpty => angle == null && shift == null;

  PageOverride copyWith({
    double? angle,
    double? shift,
    bool clearAngle = false,
    bool clearShift = false,
  }) =>
      PageOverride(
        angle: clearAngle ? null : (angle ?? this.angle),
        shift: clearShift ? null : (shift ?? this.shift),
      );

  Map<String, dynamic> toJson() => {
        if (angle != null) 'angle': angle,
        if (shift != null) 'shift': shift,
      };

  factory PageOverride.fromJson(Map<String, dynamic> json) => PageOverride(
        angle: (json['angle'] as num?)?.toDouble(),
        shift: (json['shift'] as num?)?.toDouble(),
      );
}

class PageSize {
  final double width;
  final double height;

  const PageSize(this.width, this.height);
}

class Registration {
  final double width;
  final double height;
  final double offset;
  final PageSize? size;
  final bool photo;

  const Registration({
    required this.width,
    required this.height,
    required this.offset,
    this.size,
    this.photo = false,
  });
}

class Geometry {
  final int width;
  final int height;
  final double sx;
  final double sy;
  final double dx;
  final double dy;
  final double angle;

  const Geometry({
    required this.width,
    required this.height,
    required this.sx,
    required this.sy,
    required this.dx,
    required this.dy,
    required this.angle,
  });
}

class Filter {
  final Tone tone;
  final Geometry? geometry;
  final double cleanup;

  const Filter({
    required this.tone,
    this.geometry,
    this.cleanup = 0,
  });
}

double round2(double v) => double.parse(v.toStringAsFixed(2));
