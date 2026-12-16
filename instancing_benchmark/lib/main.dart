// A small benchmark for Impeller's instanced UberSDF batching
// (`--impeller-use-sdfs --impeller-sdf-instancing`).
//
// Each scenario repaints many solid-color, SDF-eligible shapes every frame and
// records `FrameTiming`s. Run the same build with and without the instancing
// engine switch and compare the raster times (see `tool/run_benchmark.sh`).
//
// Interactive mode: pick a scenario and a shape count; live stats are shown in
// the overlay.
//
// Automated mode: set the environment variable `INSTANCING_BENCH_AUTO=1` (or
// pass `--auto` as a Dart entrypoint argument). Every scenario is run in turn,
// one line per scenario is printed with the prefix `INSTANCING_BENCH_RESULT `
// followed by JSON, and the app exits. If `INSTANCING_BENCH_OUTPUT` is set,
// the JSON lines (without the prefix) are also appended to that file. Use the
// file on Windows, where a GUI app's stdout can't be reliably redirected.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'scenarios.dart';
import 'stats.dart';

/// Prefix of the machine-readable result lines printed in automated mode.
const String kResultPrefix = 'INSTANCING_BENCH_RESULT ';

const List<int> kShapeCounts = <int>[
  100,
  500,
  1000,
  2000,
  5000,
  10000,
  20000,
  50000,
];

class BenchConfig {
  const BenchConfig({
    required this.auto,
    required this.shapeCount,
    required this.warmup,
    required this.measure,
    required this.scenarios,
    required this.label,
    required this.outputPath,
  });

  /// Reads `--name=value` Dart entrypoint arguments, falling back to
  /// `INSTANCING_BENCH_NAME` environment variables.
  factory BenchConfig.fromEnvironment(List<String> args) {
    final Map<String, String> env = Platform.environment;
    String? value(String name) {
      final String argPrefix = '--${name.toLowerCase().replaceAll('_', '-')}=';
      for (final String arg in args) {
        if (arg.startsWith(argPrefix)) {
          return arg.substring(argPrefix.length);
        }
      }
      return env['INSTANCING_BENCH_$name'];
    }

    final List<Scenario> scenarios = switch (value('SCENARIOS')) {
      null || '' => Scenario.values,
      final String names =>
        names
            .split(',')
            .map((String n) => Scenario.values.byName(n.trim()))
            .toList(),
    };

    return BenchConfig(
      auto: args.contains('--auto') || value('AUTO') == '1',
      shapeCount: int.tryParse(value('COUNT') ?? '') ?? 5000,
      warmup: Duration(
        milliseconds: int.tryParse(value('WARMUP_MS') ?? '') ?? 2000,
      ),
      measure: Duration(
        milliseconds: int.tryParse(value('MEASURE_MS') ?? '') ?? 5000,
      ),
      scenarios: scenarios,
      label: value('LABEL') ?? '',
      outputPath: switch (value('OUTPUT')) {
        null || '' => null,
        final String path => path,
      },
    );
  }

  final bool auto;
  final int shapeCount;
  final Duration warmup;
  final Duration measure;
  final List<Scenario> scenarios;

  /// Free-form label echoed into the results (e.g. "baseline").
  final String label;

  /// If non-null, result JSON lines are appended to this file.
  final String? outputPath;
}

void main(List<String> args) {
  runApp(BenchmarkApp(config: BenchConfig.fromEnvironment(args)));
}

class BenchmarkApp extends StatelessWidget {
  const BenchmarkApp({super.key, required this.config});

  final BenchConfig config;

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      color: const Color(0xFF000000),
      debugShowCheckedModeBanner: false,
      builder: (BuildContext context, Widget? child) =>
          BenchmarkPage(config: config),
    );
  }
}

class BenchmarkPage extends StatefulWidget {
  const BenchmarkPage({super.key, required this.config});

  final BenchConfig config;

  @override
  State<BenchmarkPage> createState() => _BenchmarkPageState();
}

class _BenchmarkPageState extends State<BenchmarkPage>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final ValueNotifier<double> _time = ValueNotifier<double>(0);

  late Scenario _scenario = widget.config.scenarios.first;
  late int _shapeCount = widget.config.shapeCount;

  /// Timings for the live overlay (rolling window).
  final FrameStats _live = FrameStats(maxSamples: 240);

  /// Timings for the current measured run, or null when not measuring.
  FrameStats? _measuring;

  bool _running = false;
  final List<Map<String, Object?>> _results = <Map<String, Object?>>[];

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((Duration elapsed) {
      _time.value = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    })..start();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    if (widget.config.auto) {
      // Watchdog: in automated mode, never hang the calling script. Allow the
      // expected run time plus a generous margin.
      final BenchConfig c = widget.config;
      final Duration perScenario =
          c.warmup + c.measure + const Duration(milliseconds: 1500);
      Timer(perScenario * c.scenarios.length + const Duration(seconds: 60), () {
        // ignore: avoid_print
        print('INSTANCING_BENCH_ERROR watchdog timeout');
        exit(2);
      });
      SchedulerBinding.instance.addPostFrameCallback(
        (_) => _runAll(exitWhenDone: true),
      );
    }
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  void _onTimings(List<ui.FrameTiming> timings) {
    _live.addAll(timings);
    _measuring?.addAll(timings);
    if (mounted) {
      // Refresh the overlay text (timings are reported in batches, ~1/s in
      // profile mode, so this does not add a rebuild per frame).
      setState(() {});
    }
  }

  void _setScenario(Scenario scenario) {
    setState(() {
      _scenario = scenario;
      _live.clear();
    });
  }

  void _setShapeCount(int count) {
    setState(() {
      _shapeCount = count;
      _live.clear();
    });
  }

  Future<void> _runAll({required bool exitWhenDone}) async {
    if (_running) {
      return;
    }
    setState(() {
      _running = true;
      _results.clear();
    });
    int exitCode = 0;
    try {
      for (final Scenario scenario in widget.config.scenarios) {
        _setScenario(scenario);
        final Map<String, Object?> result = await _measureCurrent();
        setState(() => _results.add(result));
        // Use print (not debugPrint) so the line is never throttled or
        // dropped.
        // ignore: avoid_print
        print('$kResultPrefix${jsonEncode(result)}');
        final String? outputPath = widget.config.outputPath;
        if (outputPath != null) {
          File(outputPath).writeAsStringSync(
            '${jsonEncode(result)}\n',
            mode: FileMode.append,
            flush: true,
          );
        }
      }
    } catch (error, stack) {
      // In automated mode, a failure must still end the process, or the
      // calling script would wait forever.
      // ignore: avoid_print
      print('INSTANCING_BENCH_ERROR $error\n$stack');
      exitCode = 1;
      if (!exitWhenDone) {
        rethrow;
      }
    } finally {
      if (mounted) {
        setState(() => _running = false);
      }
    }
    if (exitWhenDone) {
      // Give stdout a moment to flush.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      exit(exitCode);
    }
  }

  Future<Map<String, Object?>> _measureCurrent() async {
    final Size size = MediaQuery.sizeOf(context);
    final double dpr = MediaQuery.devicePixelRatioOf(context);
    // Warm up: shader/pipeline compilation, buffer pools, etc.
    await Future<void>.delayed(widget.config.warmup);
    final FrameStats stats = FrameStats();
    _measuring = stats;
    // FrameTimings arrive in batches (about once a second in profile mode), so
    // collect for a bit longer than the window and then trim to frames that
    // started within `measure` of the first collected frame.
    await Future<void>.delayed(
      widget.config.measure + const Duration(milliseconds: 1500),
    );
    _measuring = null;
    stats.trimToWindow(widget.config.measure);
    return <String, Object?>{
      'label': widget.config.label,
      'scenario': _scenario.name,
      'shapes': _shapeCount,
      'logical_size': <double>[size.width, size.height],
      'device_pixel_ratio': dpr,
      'measure_ms': widget.config.measure.inMilliseconds,
      'fps':
          stats.count /
          (widget.config.measure.inMicroseconds /
              Duration.microsecondsPerSecond),
      ...stats.toJson(),
    };
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF101010),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          RepaintBoundary(
            child: ScenarioView(
              scenario: _scenario,
              shapeCount: _shapeCount,
              time: _time,
            ),
          ),
          Positioned(left: 8, top: 8, child: _buildOverlay()),
        ],
      ),
    );
  }

  Widget _buildOverlay() {
    final int countIndex = kShapeCounts.indexOf(_shapeCount);
    final bool enabled = !_running;
    return DecoratedBox(
      decoration: const BoxDecoration(color: Color(0xE0000000)),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: DefaultTextStyle(
          style: const TextStyle(
            fontFamily: 'Menlo',
            fontSize: 12,
            color: Color(0xFFFFFFFF),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (widget.config.label.isNotEmpty)
                Text(
                  widget.config.label,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFFFFD54F),
                  ),
                ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _Button(
                    label: '<',
                    onTap: enabled
                        ? () => _setScenario(
                            Scenario.values[(_scenario.index - 1) %
                                Scenario.values.length],
                          )
                        : null,
                  ),
                  SizedBox(
                    width: 170,
                    child: Text(_scenario.name, textAlign: TextAlign.center),
                  ),
                  _Button(
                    label: '>',
                    onTap: enabled
                        ? () => _setScenario(
                            Scenario.values[(_scenario.index + 1) %
                                Scenario.values.length],
                          )
                        : null,
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _Button(
                    label: '-',
                    onTap: enabled && countIndex != 0
                        ? () => _setShapeCount(
                            countIndex < 0
                                ? kShapeCounts.first
                                : kShapeCounts[countIndex - 1],
                          )
                        : null,
                  ),
                  SizedBox(
                    width: 170,
                    child: Text(
                      '$_shapeCount shapes',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  _Button(
                    label: '+',
                    onTap: enabled && countIndex != kShapeCounts.length - 1
                        ? () => _setShapeCount(
                            countIndex < 0
                                ? kShapeCounts.last
                                : kShapeCounts[countIndex + 1],
                          )
                        : null,
                  ),
                ],
              ),
              Text(_scenario.description),
              const SizedBox(height: 4),
              Text(_live.summary()),
              const SizedBox(height: 4),
              _Button(
                label: _running
                    ? 'Running ${_scenario.name}...'
                    : 'Run all scenarios',
                onTap: enabled ? () => _runAll(exitWhenDone: false) : null,
              ),
              for (final Map<String, Object?> r in _results)
                Text(
                  '${(r['scenario']! as String).padRight(20)}'
                  'raster avg ${(r['raster_avg_ms']! as num).toStringAsFixed(2)}'
                  '  p90 ${(r['raster_p90_ms']! as num).toStringAsFixed(2)} ms',
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Button extends StatelessWidget {
  const _Button({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.all(2),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        color: onTap == null
            ? const Color(0xFF333333)
            : const Color(0xFF1E5AA8),
        child: Text(label),
      ),
    );
  }
}
