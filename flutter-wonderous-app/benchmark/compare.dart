// Compares baseline and instancing results from benchmark/run_benchmark.sh.
//
// Usage: dart benchmark/compare.dart <baseline.jsonl> <instancing.jsonl>
//
// Results from multiple runs of the same scenario are averaged. Runs that look
// corrupt (a frame "lasting" over a second, which happens when the window is
// covered or the display sleeps) are listed so they can be rerun.

import 'dart:convert';
import 'dart:io';

const List<String> _metrics = <String>[
  'raster_avg_ms',
  'raster_p90_ms',
  'build_avg_ms',
  'fps',
];

void main(List<String> args) {
  if (args.length != 2) {
    stderr.writeln('Usage: dart benchmark/compare.dart <baseline.jsonl> <instancing.jsonl>');
    exit(64);
  }
  final Map<String, List<Map<String, Object?>>> base = _load(args[0]);
  final Map<String, List<Map<String, Object?>>> inst = _load(args[1]);

  stdout.writeln('Instancing vs baseline; means across runs. Negative raster change = faster.\n');
  final StringBuffer header = StringBuffer('scenario'.padRight(12));
  for (final String m in _metrics) {
    header.write('  ${m.padLeft(28)}');
  }
  stdout.writeln(header);

  for (final String scenario in base.keys) {
    final List<Map<String, Object?>>? i = inst[scenario];
    if (i == null) continue;
    final List<Map<String, Object?>> b = base[scenario]!;
    final StringBuffer row = StringBuffer(scenario.padRight(12));
    for (final String m in _metrics) {
      final double bv = _mean(b, m);
      final double iv = _mean(i, m);
      final double change = bv == 0 ? 0 : (iv - bv) / bv * 100;
      row.write(
        '  ${'${bv.toStringAsFixed(2)} -> ${iv.toStringAsFixed(2)} '
                '(${change >= 0 ? '+' : ''}${change.toStringAsFixed(1)}%)'}'
            .padLeft(30),
      );
    }
    stdout.writeln('$row   [runs: ${b.length}/${i.length}]');
  }

  final List<String> suspect = <String>[
    for (final MapEntry<String, List<Map<String, Object?>>> e in <MapEntry<String, List<Map<String, Object?>>>>[
      ...base.entries,
      ...inst.entries,
    ])
      for (final Map<String, Object?> r in e.value)
        if ((r['raster_max_ms']! as num) > 1000)
          '${r['label']} ${r['scenario']}: raster_max_ms ${r['raster_max_ms']}, fps ${r['fps']}',
  ];
  if (suspect.isNotEmpty) {
    stdout.writeln('\nSuspect runs (rerun these; the window was probably covered or the display slept):');
    suspect.forEach(stdout.writeln);
  }
}

Map<String, List<Map<String, Object?>>> _load(String path) {
  final Map<String, List<Map<String, Object?>>> byScenario = <String, List<Map<String, Object?>>>{};
  for (final String line in File(path).readAsLinesSync()) {
    if (line.trim().isEmpty) continue;
    final Map<String, Object?> json = jsonDecode(line) as Map<String, Object?>;
    byScenario.putIfAbsent(json['scenario']! as String, () => <Map<String, Object?>>[]).add(json);
  }
  if (byScenario.isEmpty) {
    stderr.writeln('No results in $path');
    exit(1);
  }
  return byScenario;
}

double _mean(List<Map<String, Object?>> runs, String metric) =>
    runs.map((Map<String, Object?> r) => (r[metric]! as num).toDouble()).reduce((double a, double b) => a + b) /
    runs.length;
