// Compares two sets of benchmark results.
//
// Usage: dart tool/compare.dart <baseline.jsonl> <candidate.jsonl>
//
// Each file holds one JSON object per line, as printed by the app after the
// `INSTANCING_BENCH_RESULT ` prefix. Results from multiple runs of the same
// scenario are averaged.

import 'dart:convert';
import 'dart:io';

const List<String> _metrics = <String>[
  'raster_avg_ms',
  'raster_p90_ms',
  'raster_p99_ms',
  'fps',
];

void main(List<String> args) {
  if (args.length != 2) {
    stderr.writeln(
      'Usage: dart tool/compare.dart <baseline.jsonl> <candidate.jsonl>',
    );
    exit(64);
  }
  final Map<String, List<Map<String, Object?>>> base = _load(args[0]);
  final Map<String, List<Map<String, Object?>>> cand = _load(args[1]);

  final String baseName = _labelOf(base, args[0]);
  final String candName = _labelOf(cand, args[1]);
  stdout.writeln('Comparing $candName against $baseName.');
  stdout.writeln(
    'Values are means across runs; change < 0 is faster for raster times.\n',
  );

  final StringBuffer header = StringBuffer('scenario'.padRight(22));
  header.write('shapes'.padLeft(7));
  for (final String m in _metrics) {
    header.write('  ${m.padLeft(26)}');
  }
  stdout.writeln(header);

  for (final String scenario in base.keys) {
    final List<Map<String, Object?>>? c = cand[scenario];
    if (c == null) {
      continue;
    }
    final List<Map<String, Object?>> b = base[scenario]!;
    final StringBuffer row = StringBuffer(scenario.padRight(22));
    row.write('${b.first['shapes']}'.padLeft(7));
    for (final String m in _metrics) {
      final double bv = _mean(b, m);
      final double cv = _mean(c, m);
      final double change = bv == 0 ? 0 : (cv - bv) / bv * 100;
      final String sign = change >= 0 ? '+' : '';
      row.write(
        '  ${'${bv.toStringAsFixed(2)} -> ${cv.toStringAsFixed(2)} '
                '($sign${change.toStringAsFixed(1)}%)'}'
            .padLeft(28),
      );
    }
    stdout.writeln(row);
  }
  stdout.writeln(
    '\nRuns: ${base.values.first.length} $baseName, '
    '${cand.values.first.length} $candName.',
  );
}

Map<String, List<Map<String, Object?>>> _load(String path) {
  final Map<String, List<Map<String, Object?>>> byScenario =
      <String, List<Map<String, Object?>>>{};
  for (final String line in File(path).readAsLinesSync()) {
    if (line.trim().isEmpty) {
      continue;
    }
    final Map<String, Object?> json = jsonDecode(line) as Map<String, Object?>;
    byScenario
        .putIfAbsent(
          json['scenario']! as String,
          () => <Map<String, Object?>>[],
        )
        .add(json);
  }
  if (byScenario.isEmpty) {
    stderr.writeln('No results in $path');
    exit(1);
  }
  return byScenario;
}

String _labelOf(Map<String, List<Map<String, Object?>>> results, String path) {
  final Object? label = results.values.first.first['label'];
  return label is String && label.isNotEmpty ? label : path;
}

double _mean(List<Map<String, Object?>> runs, String metric) {
  double sum = 0;
  for (final Map<String, Object?> r in runs) {
    sum += (r[metric]! as num).toDouble();
  }
  return sum / runs.length;
}
