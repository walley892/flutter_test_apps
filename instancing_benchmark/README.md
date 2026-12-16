# instancing_benchmark

Benchmarks the Impeller change on branch `sdf-batch-stats` ("instancing test"),
which batches consecutive solid-color UberSDF draws into one instanced draw
call. The batching is behind the `--impeller-sdf-instancing` engine switch and
only applies when SDF rendering (`--impeller-use-sdfs`) is also on.

Each scenario repaints thousands of SDF-eligible shapes every frame and records
`FrameTiming`s. Compare **raster** times with and without the switch. Build
times should stay about the same, since the Dart side doesn't change.

| Scenario              | What it measures                                                      |
| --------------------- | --------------------------------------------------------------------- |
| `circles`             | Filled circles: the best case for batching                            |
| `rects`               | Filled axis-aligned rects                                             |
| `roundRects`          | Filled rrects with circular corners                                   |
| `stroked`             | Stroked circles, rects, and rrects                                    |
| `mixed`               | Per-shape rotation; circles, rects, rrects, ovals, RSEs, and lines    |
| `widgets`             | A grid of `DecoratedBox`es with a border radius (a realistic UI)      |
| `gradientInterleaved` | Every other shape has a gradient, so batches hold 1 shape (worst case)  |
| `blendInterleaved`    | Blend mode alternates srcOver/dstOver, so batches hold 1 shape (worst case) |

The two interleaved scenarios check for regressions: they should match the
baseline, not run slower.

## Running the A/B comparison (macOS or Windows)

> [!TIP]
> [RUNBOOK.md](RUNBOOK.md) has step-by-step instructions, including how to
> spot and rerun corrupt runs.

macOS and Windows both turn Impeller and SDFs on by default. Both also read
engine switches from the `FLUTTER_ENGINE_SWITCHES` and
`FLUTTER_ENGINE_SWITCH_<n>` environment variables in debug and profile
builds, so you only need one app build for both configurations. The scripts
are bash; on Windows, run them from Git Bash.

1. Build a profile host engine from this branch, on the machine you'll
   benchmark on:

   ```sh
   cd ~/flutter/engine/src/flutter
   ./bin/et build -c host_profile_arm64   # macOS (Apple Silicon), Windows on ARM
   ./bin/et build -c host_profile         # Windows x64
   ```

2. Run the comparison (by default, 3 interleaved runs of each configuration):

   ```sh
   cd ~/flutter_test_apps/instancing_benchmark
   tool/run_benchmark.sh
   ```

   Each scenario runs in a fresh app process, alternating between the two
   configs. When all scenarios ran in one long process, the later ones were
   measured up to 3x slower than in isolation, in both configs. That swamped
   the difference being measured. The raw logs, the per-config `*.jsonl`
   files, and `summary.txt` go into `results/<timestamp>/`.

Optional settings (environment variables):

```sh
LOCAL_ENGINE=host_profile_arm64   # engine build under engine/src/out
                                  # (default: picked from the host CPU)
RUNS=5                            # runs per configuration
SKIP_BUILD=1                      # reuse the last app build
INSTANCING_BENCH_COUNT=20000      # shapes per scenario (default 5000)
INSTANCING_BENCH_SCENARIOS=circles,mixed,widgets
INSTANCING_BENCH_WARMUP_MS=2000
INSTANCING_BENCH_MEASURE_MS=5000
```

To compare two result files yourself:

```sh
dart tool/compare.dart results/<ts>/baseline.jsonl results/<ts>/instancing.jsonl
```

To sweep over shape counts for one scenario (writes `summary.txt` and
`summary.csv`):

```sh
SKIP_BUILD=1 tool/sweep.sh circles 1000 20000 1000   # scenario start end step
```

Results with impossible values (a maximum raster time of minutes, or a
collapsed frame rate) come from the window being covered or the display
sleeping during a run. Rerun those counts.

## Interactive use

With the app built (by `tool/run_benchmark.sh`), launch interactive windows:

```sh
tool/launch.sh both 20000 circles        # one window per config, side by side
tool/launch.sh instancing 5000 mixed     # or a single config
```

Each window's overlay shows its config label, lets you switch scenarios and
shape counts, and shows live raster, build, and total frame times. Both
windows open in the same spot, so drag one aside. They also share the CPU and
GPU, so for absolute numbers, look at one config at a time.

> [!NOTE]
> `flutter run` overwrites `FLUTTER_ENGINE_SWITCHES` for desktop apps, so you
> can't turn on instancing with it. That's why `launch.sh` starts the app
> binary directly.

## Limitations

- Android and iOS can't toggle instancing yet. Android's `FlutterEngineFlags`
  allowlist and iOS's `FlutterDartProject` (`FLTEnableSDFs`) only connect
  `--impeller-use-sdfs`, not `--impeller-sdf-instancing`. You can run the app
  on those platforms, but there's nothing to compare until that switch is
  hooked up.
- `FrameTiming.rasterDuration` is CPU time on the raster thread: recording
  the display list into Impeller and encoding commands. It doesn't include GPU
  execution time. This is the cost that instancing mainly cuts, through fewer
  draw calls and less per-draw setup. For GPU time, capture a trace or use
  Xcode's Metal tools.
- Windows support hasn't been run on Windows yet. Instancing there needs ANGLE
  to give the engine an OpenGL ES 3.0 context. On an ES 2.0 fallback, the
  switch silently does nothing (see [RUNBOOK.md](RUNBOOK.md)).
