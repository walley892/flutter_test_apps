# Runbook: benchmarking Impeller SDF instancing

Instructions for an agent (or a person) to reproduce the A/B benchmark of
`--impeller-sdf-instancing`, the same way it was run originally. For what the
app measures and how it works, see [README.md](README.md).

## What's being compared

| Config | Engine switches |
|---|---|
| `baseline` | `enable-impeller=true impeller-use-sdfs=true` |
| `instancing` | `enable-impeller=true impeller-use-sdfs=true impeller-sdf-instancing` |

Both configs use the same app build and the same engine build. The switches
are passed at launch through the `FLUTTER_ENGINE_SWITCHES` /
`FLUTTER_ENGINE_SWITCH_<n>` environment variables. The scripts handle this.

## Prerequisites

- A Flutter checkout (default `~/flutter`; override with `FLUTTER_ROOT`) on the
  branch under test. The original runs used branch `sdf-batch-stats`, commit
  `93e4aa21526`. Confirm with `git -C ~/flutter log -1 --oneline`.
- **macOS**, or **Windows with Git Bash**. On Windows, run every command below
  from Git Bash, not PowerShell or cmd.
- A **profile** host engine built from that checkout, on the same machine:
  - macOS: `cd ~/flutter/engine/src/flutter && ./bin/et build -c host_profile_arm64`
  - Windows x64: `cd ~/flutter/engine/src/flutter && ./bin/et build -c host_profile`
  - Windows on ARM: `... ./bin/et build -c host_profile_arm64`

  The engine build needs depot_tools on `PATH` and network access. Builds took
  about 10 minutes on an Apple Silicon Mac. Don't use debug engines (their
  numbers aren't representative) or release engines (they ignore the switch
  variables).
- Check that the engine contains the instancing switch:
  - macOS: `strings ~/flutter/engine/src/out/host_profile_arm64/FlutterMacOS.framework/Versions/A/FlutterMacOS | grep impeller-sdf-instancing`
  - Windows: `grep -c impeller-sdf-instancing ~/flutter/engine/src/out/host_profile/flutter_windows.dll`

  No match means the engine predates the change. Rebuild it.

## Running

All commands run from the app directory (`~/flutter_test_apps/instancing_benchmark`).

```sh
# 1. Full A/B: builds the app against the local engine, then runs all
#    8 scenarios x 2 configs x 3 runs at 5000 shapes (about 8 minutes).
tool/run_benchmark.sh

# 2. Shape-count sweep for one scenario (circles, 1k-20k in 1k steps took
#    about 18 minutes). Reuses the app build from step 1.
SKIP_BUILD=1 tool/sweep.sh circles 1000 20000 1000
```

Useful variables: `RUNS`, `LOCAL_ENGINE` (picked automatically from the host
CPU), `INSTANCING_BENCH_COUNT`, `INSTANCING_BENCH_SCENARIOS` (comma-separated),
`INSTANCING_BENCH_WARMUP_MS`, `INSTANCING_BENCH_MEASURE_MS`.

Results go to `results/<timestamp>/`, or `results/sweep-<scenario>-<timestamp>/`
for sweeps: per-config `*.jsonl` files, one log per process, and `summary.txt`.
Sweeps also write `summary.csv`.

For visual inspection, open the two configs side by side with
`tool/launch.sh both 20000 circles`.

## Rules learned the hard way

- **Run one scenario per process.** The scripts already do this. When all
  scenarios ran in one long process, the later ones measured up to 3x slower
  than in isolation, in both configs, and that hid the real difference.
- **Keep the machine undisturbed.** Don't let the window get covered and don't
  let the display sleep. Either one produces corrupt runs: a maximum raster
  time of minutes in a 10-second process, a collapsed frame rate, and a wildly
  wrong average with a normal p90. Find them with:

  ```sh
  python3 - results/<dir> <<'EOF'
  import json, glob, sys
  for f in glob.glob(sys.argv[1] + '/**/*.jsonl', recursive=True):
      for l in open(f):
          j = json.loads(l)
          if j['raster_max_ms'] > 50:
              print(f, j['scenario'], j['shapes'], j['raster_max_ms'], j['fps'])
  EOF
  ```

  For a sweep, move the bad `count-<n>` directory aside, rerun just that count
  with `SKIP_BUILD=1 RUNS=3 OUT=<sweep-dir>/count-<n> INSTANCING_BENCH_SCENARIOS=<scenario> INSTANCING_BENCH_COUNT=<n> tool/run_benchmark.sh`,
  then regenerate the summary with `dart tool/sweep_summary.dart <sweep-dir>`.
  A baseline frame rate below 120 at high counts is real, not corruption. Its
  maximum raster time stays in the tens of milliseconds.
- **Don't use `flutter run` for measurements.** It overwrites the switch
  variables, so instancing can't be turned on that way.
- **Check the logs show the right backend.** On macOS, each process log should
  contain `rendering backend (MetalSDF)`. The script warns if it doesn't. On
  Windows (`OpenGLESSDF`), the log line may not be captured, so the script
  only warns when a line with the wrong backend appears.

## Reading results

- The main metric is **raster time** (`raster_avg_ms`, `raster_p90_ms`), which
  is CPU time on the raster thread. Frame rate only shows a difference once
  baseline raster time passes the frame budget (8.33 ms at 120 Hz). On macOS
  that was at about 14k circles.
- **Build time** (UI thread) also changes between configs, even though the
  Dart code is identical. That's most likely the CPU running at a lower clock
  under lighter load, not a real cost. The difference disappears at high
  counts.
- Expect `gradientInterleaved` and `blendInterleaved` to match baseline. They
  can't batch, so they exist to catch regressions.

## Reference results (macOS, Apple Silicon, 120 Hz, 800x600 at 2x)

At 5000 shapes, instancing cut raster time by 22–28% in the six batchable
scenarios. The two worst-case scenarios came out within −1% to −5%. In the
circles sweep, the saving grew from about 20% at 1k to about 55% from 10k up.
At 20k circles, baseline ran at 80 fps and instancing at 120 fps. Windows
results aren't comparable to these: ANGLE adds cost to every draw call.

## Windows notes (not yet run on Windows)

- On macOS, results come from the app's stdout. The App Sandbox stops the app
  from writing into the project directory. On Windows, the app writes results
  itself to the file named by `INSTANCING_BENCH_OUTPUT`, because a Windows GUI
  app's stdout can't be reliably redirected. If a run writes no results, the
  script stops and points to the log.
- In automated mode, the app exits with an error rather than hanging: code 1
  on any failure, such as a failed file write, and code 2 from a watchdog if
  the run takes far longer than expected. Look for `INSTANCING_BENCH_ERROR`
  in the process log.
- Instancing on Windows needs ANGLE to give the engine an OpenGL ES 3.0
  context. If it falls back to ES 2.0, the switch silently does nothing, and
  both configs measure the same. If every scenario shows about 0% change,
  suspect this first.
- The Windows runner window is set to 800x600 logical pixels to match macOS.
  Results still depend on the display's scale factor and refresh rate.
