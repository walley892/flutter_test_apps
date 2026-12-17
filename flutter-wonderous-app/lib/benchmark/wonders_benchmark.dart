// Benchmark mode for measuring Impeller's instanced UberSDF batching
// (`--impeller-sdf-instancing`) on real Wonderous screens.
//
// Off unless the environment variable `WONDERS_BENCH_SCENARIO` is set. When
// it is, the app navigates to that scenario's screen, continuously scrolls the
// screen's main scroll view (the position is a function of elapsed time, so
// every run shows the same content at the same moments), records
// `FrameTiming`s, reports one JSON result and exits.
//
// Environment variables:
//   WONDERS_BENCH_SCENARIO    home | editorial | events | timeline | collection
//   WONDERS_BENCH_LABEL       free-form label echoed into the result
//   WONDERS_BENCH_WONDER      wonder to show (default: colosseum)
//   WONDERS_BENCH_WARMUP_MS   warm-up before measuring (default: 3000)
//   WONDERS_BENCH_MEASURE_MS  measurement window (default: 10000)
//   WONDERS_BENCH_WINDOW      macOS only: window size in logical pixels, WxH
//                             (default: 1000x700; on Windows the runner sets
//                             1000x700, see windows/runner/main.cpp)
//   WONDERS_BENCH_OUTPUT      if set, the JSON line is also appended to this
//                             file (needed on Windows, where a GUI app's
//                             stdout can't be reliably captured)
//
// The result is printed as a single line prefixed with `WONDERS_BENCH_RESULT `.
// Exit codes: 0 success, 1 error, 2 watchdog timeout.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:desktop_window/desktop_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:wonders/logic/data/wonder_type.dart';
import 'package:wonders/router.dart';

const String kWondersBenchResultPrefix = 'WONDERS_BENCH_RESULT ';

enum WondersBenchScenario {
  /// Swipes through the wonders carousel on the home screen.
  home,

  /// Scrolls a wonder's editorial (article) tab.
  editorial,

  /// Scrolls a wonder's events tab.
  events,

  /// Scrolls the global timeline.
  timeline,

  /// Scrolls the collectibles grid.
  collection,
}

class WondersBenchConfig {
  WondersBenchConfig({
    required this.scenario,
    required this.label,
    required this.wonder,
    required this.warmup,
    required this.measure,
    required this.windowSize,
    required this.outputPath,
  });

  /// Returns null (benchmark mode off) unless WONDERS_BENCH_SCENARIO is set.
  static WondersBenchConfig? fromEnvironment() {
    if (kIsWeb) return null;
    final Map<String, String> env = Platform.environment;
    final String? scenarioName = env['WONDERS_BENCH_SCENARIO'];
    if (scenarioName == null || scenarioName.isEmpty) return null;
    final List<String> size = (env['WONDERS_BENCH_WINDOW'] ?? '1000x700').split('x');
    return WondersBenchConfig(
      scenario: WondersBenchScenario.values.byName(scenarioName),
      label: env['WONDERS_BENCH_LABEL'] ?? '',
      wonder: WonderType.values.byName(env['WONDERS_BENCH_WONDER'] ?? 'colosseum'),
      warmup: Duration(milliseconds: int.tryParse(env['WONDERS_BENCH_WARMUP_MS'] ?? '') ?? 3000),
      measure: Duration(milliseconds: int.tryParse(env['WONDERS_BENCH_MEASURE_MS'] ?? '') ?? 10000),
      windowSize: ui.Size(double.parse(size[0]), double.parse(size[1])),
      outputPath: switch (env['WONDERS_BENCH_OUTPUT']) {
        null || '' => null,
        final String path => path,
      },
    );
  }

  final WondersBenchScenario scenario;
  final String label;
  final WonderType wonder;
  final Duration warmup;
  final Duration measure;
  final ui.Size windowSize;
  final String? outputPath;

  String get route => switch (scenario) {
    WondersBenchScenario.home => '/home',
    WondersBenchScenario.editorial => '/home/wonder/${wonder.name}?t=0',
    WondersBenchScenario.events => '/home/wonder/${wonder.name}?t=3',
    WondersBenchScenario.timeline => '/home/timeline?type=${wonder.name}',
    WondersBenchScenario.collection => '/home/collection',
  };
}

/// Runs the benchmark if benchmark mode is on. Call after app bootstrap.
Future<void> maybeRunWondersBenchmark() async {
  final WondersBenchConfig? config;
  try {
    config = WondersBenchConfig.fromEnvironment();
  } catch (e) {
    _fail('bad configuration: $e');
  }
  if (config == null) return;

  // Never hang the calling script.
  Timer(config.warmup + config.measure + const Duration(seconds: 60), () {
    _log('WONDERS_BENCH_ERROR watchdog timeout');
    exit(2);
  });

  try {
    // On Windows, desktop_window resizes GetActiveWindow() in physical
    // pixels, which is unreliable; the Windows runner sets the size instead.
    if (Platform.isMacOS) {
      await DesktopWindow.setWindowSize(config.windowSize);
    }
    appRouter.go(config.route);
    final _ScrollDriver driver = await _ScrollDriver.start(config.scenario);
    await Future<void>.delayed(config.warmup);

    final _FrameStats stats = _FrameStats();
    void onTimings(List<ui.FrameTiming> timings) => stats.addAll(timings);
    SchedulerBinding.instance.addTimingsCallback(onTimings);
    // FrameTimings are reported in batches, so collect for longer than the
    // window and trim afterwards.
    await Future<void>.delayed(config.measure + const Duration(milliseconds: 1500));
    SchedulerBinding.instance.removeTimingsCallback(onTimings);
    stats.trimToWindow(config.measure);
    driver.stop();

    final ui.FlutterView view = WidgetsBinding.instance.platformDispatcher.views.first;
    final ui.Size logical = view.physicalSize / view.devicePixelRatio;
    final Map<String, Object?> result = <String, Object?>{
      'label': config.label,
      'scenario': config.scenario.name,
      'wonder': config.wonder.name,
      'logical_size': <double>[logical.width, logical.height],
      'device_pixel_ratio': view.devicePixelRatio,
      'measure_ms': config.measure.inMilliseconds,
      'fps': stats.count / (config.measure.inMicroseconds / Duration.microsecondsPerSecond),
      'scroll_target': driver.description,
      ...stats.toJson(),
    };
    final String json = jsonEncode(result);
    _log('$kWondersBenchResultPrefix$json');
    final String? outputPath = config.outputPath;
    if (outputPath != null) {
      File(outputPath).writeAsStringSync('$json\n', mode: FileMode.append, flush: true);
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    exit(0);
  } catch (e, stack) {
    _fail('$e\n$stack');
  }
}

Never _fail(String message) {
  _log('WONDERS_BENCH_ERROR $message');
  exit(1);
}

// Uses print (not debugPrint) so lines are never throttled or dropped.
// ignore: avoid_print
void _log(String message) => print(message);

/// How a scenario's main scroll view is found and moved.
enum _ScrollMode {
  /// The home carousel: the widest horizontal scroll view (infinite extent),
  /// moved forward one page every [_ScrollDriver._secondsPerPage].
  carousel,

  /// The vertical scroll view with the largest finite extent. Vertical only,
  /// so a TabBarView (horizontal) is never picked.
  vertical,

  /// The scroll view with the largest finite extent on either axis. The
  /// collection grid scrolls vertically in portrait windows and horizontally
  /// in landscape ones.
  anyAxis,
}

/// Moves the current screen's main scroll view every frame, as a function of
/// elapsed time.
class _ScrollDriver {
  _ScrollDriver._(this._position, this.description, this._mode) : _start0 = _position.pixels;

  /// Waits for the scenario's screen to build, then starts scrolling its main
  /// scroll view (see [_ScrollMode]).
  static Future<_ScrollDriver> start(WondersBenchScenario scenario) async {
    final _ScrollMode mode = switch (scenario) {
      WondersBenchScenario.home => _ScrollMode.carousel,
      WondersBenchScenario.collection => _ScrollMode.anyAxis,
      _ => _ScrollMode.vertical,
    };
    final Stopwatch waited = Stopwatch()..start();
    while (true) {
      // Let route transitions and lazy builds finish.
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final ScrollPosition? position = _findMainScrollPosition(mode);
      if (position != null && waited.elapsed > const Duration(seconds: 1)) {
        final String description = mode == _ScrollMode.carousel
            ? 'horizontal carousel, viewport ${position.viewportDimension.toStringAsFixed(0)}'
            : '${position.axis.name}, extent ${position.maxScrollExtent.toStringAsFixed(0)}';
        _log('WONDERS_BENCH scroll target: $description');
        return _ScrollDriver._(position, description, mode).._start();
      }
      if (waited.elapsed > const Duration(seconds: 15)) {
        throw StateError('No scroll view found for ${scenario.name} (mode ${mode.name})');
      }
    }
  }

  final ScrollPosition _position;
  final String description;
  final _ScrollMode _mode;
  final double _start0;
  Ticker? _ticker;

  /// Carousel: one wonder per 2.5 s, always forward (the carousel is
  /// infinite). Others: back and forth over the scroll extent at 600 logical
  /// px/s.
  static const double _speed = 600;
  static const double _secondsPerPage = 2.5;

  void _start() {
    _ticker = Ticker((Duration elapsed) {
      if (!_position.hasContentDimensions) return;
      final double t = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
      final double target;
      if (_mode == _ScrollMode.carousel) {
        target = _start0 + t * _position.viewportDimension / _secondsPerPage;
      } else {
        final double extent = _position.maxScrollExtent;
        if (extent <= 0) return;
        final double distance = (t * _speed) % (2 * extent);
        target = distance <= extent ? distance : 2 * extent - distance;
      }
      _position.jumpTo(target);
    })..start();
  }

  void stop() => _ticker?.dispose();

  static ScrollPosition? _findMainScrollPosition(_ScrollMode mode) {
    ScrollPosition? best;
    void visit(Element element) {
      if (element is StatefulElement && element.state is ScrollableState) {
        final ScrollPosition position = (element.state as ScrollableState).position;
        final RenderObject? renderObject = element.renderObject;
        final bool visible = renderObject is RenderBox && renderObject.attached && renderObject.hasSize;
        if (visible && position.hasContentDimensions) {
          switch (mode) {
            case _ScrollMode.carousel:
              if (position.axis == Axis.horizontal &&
                  (best == null || position.viewportDimension > best!.viewportDimension)) {
                best = position;
              }
            case _ScrollMode.vertical:
            case _ScrollMode.anyAxis:
              final bool axisOk = mode == _ScrollMode.anyAxis || position.axis == Axis.vertical;
              if (axisOk &&
                  position.maxScrollExtent.isFinite &&
                  position.maxScrollExtent > 0 &&
                  (best == null || position.maxScrollExtent > best!.maxScrollExtent)) {
                best = position;
              }
          }
        }
      }
      element.visitChildElements(visit);
    }

    WidgetsBinding.instance.rootElement?.visitChildElements(visit);
    return best;
  }
}

/// Collects [ui.FrameTiming]s and summarizes them.
class _FrameStats {
  final List<ui.FrameTiming> _timings = <ui.FrameTiming>[];

  int get count => _timings.length;

  void addAll(Iterable<ui.FrameTiming> timings) => _timings.addAll(timings);

  /// Keeps only frames whose vsync started within [window] of the first
  /// collected frame's vsync.
  void trimToWindow(Duration window) {
    if (_timings.isEmpty) return;
    final int start = _timings.first.timestampInMicroseconds(ui.FramePhase.vsyncStart);
    _timings.removeWhere(
      (ui.FrameTiming t) => t.timestampInMicroseconds(ui.FramePhase.vsyncStart) - start >= window.inMicroseconds,
    );
  }

  static double _ms(Duration d) => d.inMicroseconds / 1000.0;

  List<double> _sorted(Duration Function(ui.FrameTiming) f) =>
      _timings.map((ui.FrameTiming t) => _ms(f(t))).toList()..sort();

  static double _avg(List<double> v) => v.isEmpty ? 0 : v.reduce((double a, double b) => a + b) / v.length;

  static double _percentile(List<double> sorted, double p) {
    if (sorted.isEmpty) return 0;
    final int i = ((sorted.length - 1) * p).round();
    return sorted[math.min(math.max(i, 0), sorted.length - 1)];
  }

  Map<String, Object> toJson() {
    final List<double> raster = _sorted((ui.FrameTiming t) => t.rasterDuration);
    final List<double> build = _sorted((ui.FrameTiming t) => t.buildDuration);
    final List<double> total = _sorted((ui.FrameTiming t) => t.totalSpan);
    return <String, Object>{
      'frames': count,
      'raster_avg_ms': _avg(raster),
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
}
