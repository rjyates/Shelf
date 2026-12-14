import 'dart:convert';
import 'dart:math' as math;

/// Active ink chrome tool while ink mode is on.
enum InkDrawTool { pen, eraser, select }

/// One sample along a freehand stroke (normalized 0–1 page coords).
class InkPoint {
  const InkPoint({
    required this.x,
    required this.y,
    required this.pressure,
    this.tilt = 0,
    this.orientation = 0,
    this.timeMs,
  });

  final double x;
  final double y;
  final double pressure;

  /// Stylus tilt from screen normal (radians; 0 = upright).
  final double tilt;

  /// Stylus azimuth / orientation (radians).
  final double orientation;

  /// Sample time in milliseconds (stroke-local; used for speed).
  final int? timeMs;

  Map<String, dynamic> toJson() => {
    'x': x,
    'y': y,
    'p': pressure,
    if (tilt != 0) 't': tilt,
    if (orientation != 0) 'o': orientation,
    if (timeMs != null) 'ms': timeMs,
  };

  static InkPoint? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final x = (raw['x'] as num?)?.toDouble();
    final y = (raw['y'] as num?)?.toDouble();
    if (x == null || y == null) return null;
    return InkPoint(
      x: x.clamp(0.0, 1.0),
      y: y.clamp(0.0, 1.0),
      pressure: ((raw['p'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0),
      // Legacy JSON used `t` for tilt; timestamps live in `ms`.
      tilt: (raw['t'] as num?)?.toDouble() ?? 0,
      orientation: (raw['o'] as num?)?.toDouble() ?? 0,
      timeMs: (raw['ms'] as num?)?.toInt(),
    );
  }
}

/// Freehand ink stroke anchored to a Shelf location CFI / percentage.
class InkStroke {
  InkStroke({
    required this.points,
    this.color = '#111111',
    this.width = 2,
    this.tool = 'stylus',
    this.cfi,
    this.percentage,
    this.annotationId,
  });

  final List<InkPoint> points;
  final String color;
  final double width;

  /// `stylus` or `eraser` (inverted stylus / UI eraser).
  final String tool;
  final String? cfi;
  final double? percentage;

  /// Server annotation id when loaded or after create (not in note JSON).
  final int? annotationId;

  bool get isEmpty => points.length < 2;

  Map<String, dynamic> toJson() => {
    'v': 1,
    'tool': tool,
    'color': color,
    'width': width,
    if (cfi != null) 'cfi': cfi,
    if (percentage != null) 'percentage': percentage,
    'points': [for (final p in points) p.toJson()],
  };

  String encode() => jsonEncode(toJson());

  static InkStroke? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      return fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  static InkStroke? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final points = <InkPoint>[];
    final list = raw['points'];
    if (list is List) {
      for (final item in list) {
        final point = InkPoint.fromJson(item);
        if (point != null) points.add(point);
      }
    }
    if (points.length < 2) return null;
    return InkStroke(
      points: points,
      color: (raw['color'] as String?) ?? '#111111',
      width: (raw['width'] as num?)?.toDouble() ?? 2,
      tool: (raw['tool'] as String?) ?? 'stylus',
      cfi: raw['cfi'] as String?,
      percentage: (raw['percentage'] as num?)?.toDouble(),
    );
  }

  /// Normalize local pixels into 0–1 coords for the overlay size.
  static InkPoint pointFromLocal({
    required double dx,
    required double dy,
    required double width,
    required double height,
    required double pressure,
    double tilt = 0,
    double orientation = 0,
    int? timeMs,
  }) {
    final w = width <= 0 ? 1.0 : width;
    final h = height <= 0 ? 1.0 : height;
    return InkPoint(
      x: (dx / w).clamp(0.0, 1.0),
      y: (dy / h).clamp(0.0, 1.0),
      pressure: pressure.clamp(0.0, 1.0),
      tilt: tilt,
      orientation: orientation,
      timeMs: timeMs,
    );
  }
}

/// Annotation rows with style `ink` carry stroke JSON in [note].
List<InkStroke> inkStrokesFromAnnotations(Iterable<Map<String, dynamic>> rows) {
  final out = <InkStroke>[];
  for (final row in rows) {
    if (row['style'] != 'ink') continue;
    final stroke = InkStroke.decode(row['note'] as String?);
    if (stroke == null) continue;
    final id = row['id'];
    out.add(
      InkStroke(
        points: stroke.points,
        color: stroke.color,
        width: stroke.width,
        tool: stroke.tool,
        cfi: stroke.cfi,
        percentage: stroke.percentage,
        annotationId: id is num ? id.toInt() : null,
      ),
    );
  }
  return out;
}

/// Strokes for the open page: matching CFI, or unanchored strokes.
///
/// shortcut: reflowable EPUB CFIs are brittle across layout changes; upgrade
/// when fixed-layout/PDF ink lands with stable page ids.
List<InkStroke> inkStrokesForPage(List<InkStroke> strokes, String? pageCfi) {
  if (pageCfi == null || pageCfi.isEmpty) {
    return [
      for (final s in strokes)
        if (s.cfi == null) s,
    ];
  }
  return [
    for (final s in strokes)
      if (s.cfi == null || s.cfi == pageCfi) s,
  ];
}

bool isStylusPointerKind(String kindName) =>
    kindName == 'stylus' || kindName == 'invertedStylus';

/// Distance from [x],[y] (0–1) to the nearest polyline segment.
double inkStrokeDistance(InkStroke stroke, double x, double y) {
  if (stroke.points.length < 2) return double.infinity;
  var best = double.infinity;
  for (var i = 1; i < stroke.points.length; i++) {
    final a = stroke.points[i - 1];
    final b = stroke.points[i];
    best = math.min(best, _pointToSegmentDistance(x, y, a.x, a.y, b.x, b.y));
  }
  return best;
}

/// Nearest stroke within [threshold] (normalized page units), or null.
InkStroke? hitTestInkStroke(
  Iterable<InkStroke> strokes,
  double x,
  double y, {
  double threshold = 0.03,
}) {
  InkStroke? best;
  var bestDist = threshold;
  for (final stroke in strokes) {
    if (stroke.tool == 'eraser') continue;
    final d = inkStrokeDistance(stroke, x, y);
    if (d <= bestDist) {
      bestDist = d;
      best = stroke;
    }
  }
  return best;
}

double _pointToSegmentDistance(
  double px,
  double py,
  double x1,
  double y1,
  double x2,
  double y2,
) {
  final dx = x2 - x1;
  final dy = y2 - y1;
  if (dx == 0 && dy == 0) {
    return math.sqrt((px - x1) * (px - x1) + (py - y1) * (py - y1));
  }
  final t = (((px - x1) * dx + (py - y1) * dy) / (dx * dx + dy * dy)).clamp(
    0.0,
    1.0,
  );
  final qx = x1 + t * dx;
  final qy = y1 + t * dy;
  return math.sqrt((px - qx) * (px - qx) + (py - qy) * (py - qy));
}
