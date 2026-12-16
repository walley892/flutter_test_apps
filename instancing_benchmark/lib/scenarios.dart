import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// The benchmark scenarios.
///
/// All shapes are anti-aliased with no mask filter or perspective, which makes
/// them eligible for Impeller's UberSDF path (`--impeller-use-sdfs`). Solid
/// colors with a pipeline blend mode are additionally eligible for instanced
/// batching (`--impeller-sdf-instancing`).
enum Scenario {
  circles('Filled circles (best case for batching).'),
  rects('Filled axis-aligned rects.'),
  roundRects('Filled rrects with circular corners.'),
  stroked('Stroked circles, rects and rrects.'),
  mixed('Rotated circles/rects/rrects/ovals/RSEs/lines.'),
  widgets('Grid of DecoratedBox widgets (rounded, colored).'),
  gradientInterleaved(
    'Every other shape uses a gradient:\nbatches never exceed 1 (regression check).',
  ),
  blendInterleaved(
    'Alternating srcOver/dstOver blend:\nbatches never exceed 1 (regression check).',
  );

  const Scenario(this.description);

  final String description;
}

/// Shows [scenario] with [shapeCount] shapes, animated by [time] (seconds).
class ScenarioView extends StatelessWidget {
  const ScenarioView({
    super.key,
    required this.scenario,
    required this.shapeCount,
    required this.time,
  });

  final Scenario scenario;
  final int shapeCount;
  final ValueListenable<double> time;

  @override
  Widget build(BuildContext context) {
    if (scenario == Scenario.widgets) {
      return _WidgetGrid(count: shapeCount, time: time);
    }
    return CustomPaint(
      size: Size.infinite,
      painter: _ShapesPainter(
        scenario: scenario,
        shapes: _ShapeData.get(shapeCount),
        time: time,
      ),
    );
  }
}

/// Deterministic per-shape random data, shared by all painter scenarios.
class _ShapeData {
  _ShapeData._(this.count) {
    final math.Random random = math.Random(42);
    for (int i = 0; i < count; i++) {
      x[i] = random.nextDouble();
      y[i] = random.nextDouble();
      size[i] = 4 + random.nextDouble() * 12;
      phase[i] = random.nextDouble() * math.pi * 2;
      speed[i] = 0.5 + random.nextDouble() * 1.5;
      paletteIndex[i] = random.nextInt(_kPaletteSize);
    }
  }

  static _ShapeData? _cached;

  static _ShapeData get(int count) {
    final _ShapeData? cached = _cached;
    if (cached != null && cached.count == count) {
      return cached;
    }
    return _cached = _ShapeData._(count);
  }

  final int count;

  /// Normalized [0, 1) base position.
  late final Float32List x = Float32List(count);
  late final Float32List y = Float32List(count);

  /// Logical-pixel size (radius / half extent).
  late final Float32List size = Float32List(count);
  late final Float32List phase = Float32List(count);
  late final Float32List speed = Float32List(count);
  late final Uint8List paletteIndex = Uint8List(count);
}

const int _kPaletteSize = 64;

Color _paletteColor(int i) {
  final double hue = 360.0 * i / _kPaletteSize;
  return HSVColor.fromAHSV(0.85, hue, 0.7, 0.95).toColor();
}

final List<Paint> _fillPaints = List<Paint>.generate(
  _kPaletteSize,
  (int i) => Paint()..color = _paletteColor(i),
);

final List<Paint> _strokePaints = List<Paint>.generate(
  _kPaletteSize,
  (int i) => Paint()
    ..color = _paletteColor(i)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5 + (i % 4),
);

final List<Paint> _linePaints = List<Paint>.generate(
  _kPaletteSize,
  (int i) => Paint()
    ..color = _paletteColor(i)
    ..strokeWidth = 2
    ..strokeCap = StrokeCap.round,
);

final List<Paint> _gradientPaints = List<Paint>.generate(
  _kPaletteSize,
  (int i) => Paint()
    ..shader = ui.Gradient.linear(
      Offset.zero,
      const Offset(400, 400),
      <Color>[_paletteColor(i), _paletteColor((i + 16) % _kPaletteSize)],
      null,
      TileMode.mirror,
    ),
);

final List<Paint> _dstOverPaints = List<Paint>.generate(
  _kPaletteSize,
  (int i) => Paint()
    ..color = _paletteColor(i)
    ..blendMode = BlendMode.dstOver,
);

class _ShapesPainter extends CustomPainter {
  _ShapesPainter({
    required this.scenario,
    required this.shapes,
    required this.time,
  }) : super(repaint: time);

  final Scenario scenario;
  final _ShapeData shapes;
  final ValueListenable<double> time;

  @override
  void paint(Canvas canvas, Size size) {
    final double t = time.value;
    final double w = size.width;
    final double h = size.height;
    final _ShapeData s = shapes;
    for (int i = 0; i < s.count; i++) {
      final double angle = t * s.speed[i] + s.phase[i];
      final double cx = s.x[i] * w + math.sin(angle) * 20;
      final double cy = s.y[i] * h + math.cos(angle) * 20;
      final double r = s.size[i];
      final int p = s.paletteIndex[i];
      switch (scenario) {
        case Scenario.circles:
          canvas.drawCircle(Offset(cx, cy), r, _fillPaints[p]);
        case Scenario.rects:
          canvas.drawRect(
            Rect.fromLTRB(cx - r, cy - r, cx + r, cy + r),
            _fillPaints[p],
          );
        case Scenario.roundRects:
          canvas.drawRRect(
            RRect.fromLTRBR(
              cx - r,
              cy - r * 0.7,
              cx + r,
              cy + r * 0.7,
              Radius.circular(r * 0.3),
            ),
            _fillPaints[p],
          );
        case Scenario.stroked:
          final Paint paint = _strokePaints[p];
          switch (i % 3) {
            case 0:
              canvas.drawCircle(Offset(cx, cy), r, paint);
            case 1:
              canvas.drawRect(
                Rect.fromLTRB(cx - r, cy - r, cx + r, cy + r),
                paint,
              );
            case _:
              canvas.drawRRect(
                RRect.fromLTRBR(
                  cx - r,
                  cy - r,
                  cx + r,
                  cy + r,
                  Radius.circular(r * 0.4),
                ),
                paint,
              );
          }
        case Scenario.mixed:
          canvas.save();
          canvas.translate(cx, cy);
          canvas.rotate(angle);
          final int kind = i % 6;
          _drawMixedShape(
            canvas,
            kind,
            r,
            kind == 5 ? _linePaints[p] : _fillPaints[p],
          );
          canvas.restore();
        case Scenario.gradientInterleaved:
          canvas.drawRRect(
            RRect.fromLTRBR(
              cx - r,
              cy - r,
              cx + r,
              cy + r,
              Radius.circular(r * 0.3),
            ),
            i.isEven ? _fillPaints[p] : _gradientPaints[p],
          );
        case Scenario.blendInterleaved:
          canvas.drawRRect(
            RRect.fromLTRBR(
              cx - r,
              cy - r,
              cx + r,
              cy + r,
              Radius.circular(r * 0.3),
            ),
            i.isEven ? _fillPaints[p] : _dstOverPaints[p],
          );
        case Scenario.widgets:
          assert(false, 'Handled by _WidgetGrid');
      }
    }
  }

  void _drawMixedShape(Canvas canvas, int kind, double r, Paint paint) {
    switch (kind) {
      case 0:
        canvas.drawCircle(Offset.zero, r, paint);
      case 1:
        canvas.drawRect(Rect.fromLTRB(-r, -r * 0.6, r, r * 0.6), paint);
      case 2:
        canvas.drawRRect(
          RRect.fromLTRBR(-r, -r * 0.6, r, r * 0.6, Radius.circular(r * 0.3)),
          paint,
        );
      case 3:
        canvas.drawOval(Rect.fromLTRB(-r, -r * 0.5, r, r * 0.5), paint);
      case 4:
        canvas.drawRSuperellipse(
          RSuperellipse.fromLTRBR(-r, -r, r, r, Radius.circular(r * 0.5)),
          paint,
        );
      case _:
        // Lines are drawn as SDF rects.
        canvas.drawLine(Offset(-r, 0), Offset(r, 0), paint);
    }
  }

  @override
  bool shouldRepaint(_ShapesPainter oldDelegate) =>
      oldDelegate.scenario != scenario || oldDelegate.shapes != shapes;
}

/// A realistic widget-based scene: a grid of rounded, colored boxes that
/// scrolls with [time]. Each box paints a single rrect.
class _WidgetGrid extends StatelessWidget {
  const _WidgetGrid({required this.count, required this.time});

  final int count;
  final ValueListenable<double> time;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double area = constraints.maxWidth * constraints.maxHeight;
        final double cell = math.max(4.0, math.sqrt(area / count));
        final int columns = math.max(1, (constraints.maxWidth / cell).floor());
        final int rows = (count / columns).ceil();
        final Widget grid = Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (int row = 0; row < rows; row++)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  for (int col = 0; col < columns; col++)
                    if (row * columns + col < count)
                      Padding(
                        padding: EdgeInsets.all(cell * 0.1),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: _paletteColor(
                              (row * 7 + col * 3) % _kPaletteSize,
                            ),
                            borderRadius: BorderRadius.circular(cell * 0.2),
                          ),
                          child: SizedBox.square(dimension: cell * 0.8),
                        ),
                      ),
                ],
              ),
          ],
        );
        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            maxWidth: double.infinity,
            maxHeight: double.infinity,
            child: ValueListenableBuilder<double>(
              valueListenable: time,
              // The grid's display list is reused; only the transform changes.
              // Impeller still re-encodes every draw each frame.
              child: RepaintBoundary(child: grid),
              builder: (BuildContext context, double t, Widget? child) {
                return Transform.translate(
                  offset: Offset(math.sin(t) * 10, math.cos(t) * 10),
                  child: child,
                );
              },
            ),
          ),
        );
      },
    );
  }
}
