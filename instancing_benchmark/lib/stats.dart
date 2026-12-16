import 'dart:math' as math;
import 'dart:ui' as ui;

/// Collects [ui.FrameTiming]s and summarizes them.
class FrameStats {
  FrameStats({this.maxSamples});

  /// If non-null, only the most recent [maxSamples] frames are kept.
  final int? maxSamples;

  final List<ui.FrameTiming> _timings = <ui.FrameTiming>[];

  int get count => _timings.length;

  void addAll(Iterable<ui.FrameTiming> timings) {
    _timings.addAll(timings);
    final int? max = maxSamples;
    if (max != null && _timings.length > max) {
      _timings.removeRange(0, _timings.length - max);
    }
  }

  void clear() => _timings.clear();

  /// Keeps only frames whose vsync started within [window] of the first
  /// collected frame's vsync.
  void trimToWindow(Duration window) {
    if (_timings.isEmpty) {
      return;
    }
    final int start = _timings.first.timestampInMicroseconds(
      ui.FramePhase.vsyncStart,
    );
    _timings.removeWhere(
      (ui.FrameTiming t) =>
          t.timestampInMicroseconds(ui.FramePhase.vsyncStart) - start >=
          window.inMicroseconds,
    );
  }

  static double _ms(Duration d) => d.inMicroseconds / 1000.0;

  List<double> _sorted(Duration Function(ui.FrameTiming) f) =>
      _timings.map((ui.FrameTiming t) => _ms(f(t))).toList()..sort();

  static double _avg(List<double> v) =>
      v.isEmpty ? 0 : v.reduce((double a, double b) => a + b) / v.length;

  static double _percentile(List<double> sorted, double p) {
    if (sorted.isEmpty) {
      return 0;
    }
    final int i = ((sorted.length - 1) * p).round();
    return sorted[math.min(math.max(i, 0), sorted.length - 1)];
  }

  static double _stddev(List<double> v) {
    if (v.length < 2) {
      return 0;
    }
    final double mean = _avg(v);
    final double sumSq = v.fold(
      0,
      (double s, double x) => s + (x - mean) * (x - mean),
    );
    return math.sqrt(sumSq / (v.length - 1));
  }

  Map<String, Object> toJson() {
    final List<double> raster = _sorted((ui.FrameTiming t) => t.rasterDuration);
    final List<double> build = _sorted((ui.FrameTiming t) => t.buildDuration);
    final List<double> total = _sorted((ui.FrameTiming t) => t.totalSpan);
    return <String, Object>{
      'frames': count,
      'raster_avg_ms': _avg(raster),
      'raster_stddev_ms': _stddev(raster),
      'raster_p50_ms': _percentile(raster, 0.5),
      'raster_p90_ms': _percentile(raster, 0.9),
      'raster_p99_ms': _percentile(raster, 0.99),
      'raster_max_ms': raster.isEmpty ? 0.0 : raster.last,
      'build_avg_ms': _avg(build),
      'build_p90_ms': _percentile(build, 0.9),
      'total_span_avg_ms': _avg(total),
      'total_span_p90_ms': _percentile(total, 0.9),
    };
  }

  String summary() {
    if (_timings.isEmpty) {
      return 'waiting for frame timings...';
    }
    final Map<String, Object> j = toJson();
    String f(String key) => (j[key]! as double).toStringAsFixed(2);
    return 'last $count frames (ms)\n'
        'raster avg ${f('raster_avg_ms')}  p50 ${f('raster_p50_ms')}  '
        'p90 ${f('raster_p90_ms')}  p99 ${f('raster_p99_ms')}\n'
        'build  avg ${f('build_avg_ms')}  p90 ${f('build_p90_ms')}\n'
        'total  avg ${f('total_span_avg_ms')}  p90 ${f('total_span_p90_ms')}';
  }
}
