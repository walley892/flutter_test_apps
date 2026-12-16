// Summarizes a directory written by tool/sweep.sh.
//
// Usage: dart tool/sweep_summary.dart <sweep-dir>
//
// Prints one row per shape count (averaged across runs) and writes
// `summary.csv` into the sweep directory.

import 'dart:convert';
import 'dart:io';

const List<String> _metrics = <String>[
  'raster_avg_ms',
  'raster_p90_ms',
  'build_avg_ms',
  'fps',
];

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln('Usage: dart tool/sweep_summary.dart <sweep-dir>');
    exit(64);
  }
  final Directory dir = Directory(args.first);
  final List<Directory> countDirs =
      dir
          .listSync()
          .whereType<Directory>()
          .where((Directory d) => _countOf(d) != null)
          .toList()
        ..sort(
          (Directory a, Directory b) => _countOf(a)!.compareTo(_countOf(b)!),
        );

  final List<String> csv = <String>[
    <String>[
      'shapes',
      for (final String m in _metrics) ...<String>[
        'baseline_$m',
        'instancing_$m',
      ],
    ].join(','),
  ];

  stdout.writeln(
    '${'shapes'.padLeft(6)}  '
    '${'raster avg ms (base -> inst, change)'.padRight(30)}  '
    '${'raster p90 ms'.padRight(26)}  '
    '${'build avg ms'.padRight(14)}  '
    'fps',
  );
  for (final Directory d in countDirs) {
    final Map<String, double> base = _means(File('${d.path}/baseline.jsonl'));
    final Map<String, double> inst = _means(File('${d.path}/instancing.jsonl'));
    if (base.isEmpty || inst.isEmpty) {
      continue;
    }
    String delta(String m) {
      final double b = base[m]!;
      final double i = inst[m]!;
      final double change = b == 0 ? 0 : (i - b) / b * 100;
      return '${b.toStringAsFixed(2)} -> ${i.toStringAsFixed(2)} '
          '(${change >= 0 ? '+' : ''}${change.toStringAsFixed(1)}%)';
    }

    String pair(String m, int digits) =>
        '${base[m]!.toStringAsFixed(digits)} -> ${inst[m]!.toStringAsFixed(digits)}';

    stdout.writeln(
      '${'${_countOf(d)}'.padLeft(6)}  '
      '${delta('raster_avg_ms').padRight(30)}  '
      '${delta('raster_p90_ms').padRight(26)}  '
      '${pair('build_avg_ms', 2).padRight(14)}  '
      '${pair('fps', 1)}',
    );
    csv.add(
      <Object>[
        _countOf(d)!,
        for (final String m in _metrics) ...<double>[base[m]!, inst[m]!],
      ].join(','),
    );
  }
  File('${dir.path}/summary.csv').writeAsStringSync('${csv.join('\n')}\n');
}

int? _countOf(Directory d) {
  final String name = d.uri.pathSegments.where((String s) => s.isNotEmpty).last;
  if (!name.startsWith('count-')) {
    return null;
  }
  return int.tryParse(name.substring('count-'.length));
}

Map<String, double> _means(File file) {
  if (!file.existsSync()) {
    return <String, double>{};
  }
  final List<Map<String, Object?>> runs = file
      .readAsLinesSync()
      .where((String l) => l.trim().isNotEmpty)
      .map((String l) => jsonDecode(l) as Map<String, Object?>)
      .toList();
  if (runs.isEmpty) {
    return <String, double>{};
  }
  return <String, double>{
    for (final String m in _metrics)
      m:
          runs
              .map((Map<String, Object?> r) => (r[m]! as num).toDouble())
              .reduce((double a, double b) => a + b) /
          runs.length,
  };
}
