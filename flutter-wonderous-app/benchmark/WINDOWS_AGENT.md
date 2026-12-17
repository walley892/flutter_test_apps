# Windows benchmark instructions (for an agent)

You're measuring whether Impeller's instanced SDF batching
(`--impeller-sdf-instancing`) makes Wonderous render faster on Windows. Follow
these steps in order, stop where it says to stop, and finish with the report
described at the end.

**Don't change engine source code.** Small fixes to the benchmark scripts or
app are fine if something Windows-specific breaks, but list every change in
your report.

## What's already set up

The machine has already been prepared. You can rely on:

- **Git Bash.** Run every command in this document from Git Bash, in this
  app's root folder.
- **A Flutter checkout** on branch `sdf-batch-stats`, commit
  `93e4aa215268f492b8a71802a4d2972cf6246c57`.
- **A profile engine** built from that checkout:
  `engine/src/out/host_profile`, or `host_profile_arm64` on Windows on ARM.

## How the test works

The app is built once against the local engine. It's then launched directly,
once per measurement, in one of two configs:

| Config | Engine switches |
|---|---|
| `baseline` | `enable-impeller=true impeller-use-sdfs=true` |
| `instancing` | `enable-impeller=true impeller-use-sdfs=true impeller-sdf-instancing` |

The switches are passed through the `FLUTTER_ENGINE_SWITCHES` /
`FLUTTER_ENGINE_SWITCH_<n>` environment variables. `benchmark/run_benchmark.sh`
handles this. Don't use `flutter run`: it overwrites those variables.

In benchmark mode (`lib/benchmark/wonders_benchmark.dart`), the app opens one
screen and scrolls it continuously. The scroll position depends only on
elapsed time, so both configs show the same frames. The app records frame
timings, writes one JSON result and exits. There are 5 scenarios: `home`,
`editorial`, `events`, `timeline` and `collection`. The main metric is
**raster time**, the per-frame CPU time on the raster thread.

## Step 1: Check the setup

```sh
export FLUTTER_ROOT=/c/path/to/flutter   # the Flutter checkout
git -C "$FLUTTER_ROOT" log -1 --format=%H
grep -c impeller-sdf-instancing "$FLUTTER_ROOT/engine/src/out/host_profile/flutter_windows.dll"
"$FLUTTER_ROOT/bin/flutter" --version
"$FLUTTER_ROOT/bin/flutter" pub get
```

- The commit must be `93e4aa215268f492b8a71802a4d2972cf6246c57`.
- The `grep` must print 1 or more. If it prints 0, or the file doesn't exist,
  the engine build is missing or from the wrong commit.
- On Windows on ARM, use `host_profile_arm64` in the path, and
  `export LOCAL_ENGINE=host_profile_arm64` before the next steps. The scripts
  pick this automatically, but set it explicitly anyway.

If any check fails, **stop and report.**

## Step 2: Smoke test

```sh
RUNS=1 WONDERS_BENCH_WARMUP_MS=2000 WONDERS_BENCH_MEASURE_MS=3000 benchmark/run_benchmark.sh
```

This builds the app against the local engine and runs each scenario once per
config (10 launches, a few minutes including the build). Check that:

- The script ends by printing a comparison table with all 5 scenarios.
- `benchmark/results/<timestamp>/baseline.jsonl` and `instancing.jsonl`
  each have 5 lines.
- Each result line's `scroll_target` field is set. For `home` it says
  `horizontal carousel`. For the others it shows a scroll extent of more
  than 0.

If a run fails, the script stops and names the log file. The app exits with
code 1 on errors and code 2 if its watchdog fires. Errors start with
`WONDERS_BENCH_ERROR`, but on Windows the app's console output may not reach
the log. If the log is empty, run that one launch by hand from PowerShell to
see what happens:

```powershell
$env:FLUTTER_ENGINE_SWITCHES = "2"
$env:FLUTTER_ENGINE_SWITCH_1 = "enable-impeller=true"
$env:FLUTTER_ENGINE_SWITCH_2 = "impeller-use-sdfs=true"
$env:WONDERS_BENCH_SCENARIO = "home"
$env:WONDERS_BENCH_OUTPUT = "$PWD\manual.jsonl"
.\build\windows\x64\runner\Profile\flutter_wonders_app.exe
```

If you can't get the smoke test to pass, **stop and report.**

## Step 3: Full run

```sh
SKIP_BUILD=1 benchmark/run_benchmark.sh
```

This runs 5 scenarios × 2 configs × 3 runs, about 30 launches, each in a
fresh process. It takes about 10 minutes. The summary is printed and saved to
`benchmark/results/<timestamp>/summary.txt`.

**Don't interact with the machine or cover the app window while it runs.** A
covered window produces corrupt runs.

If the summary lists **suspect runs** (a frame "lasting" over a second), rerun
just those scenarios into a new folder, e.g.
`SKIP_BUILD=1 SCENARIOS=timeline benchmark/run_benchmark.sh`. Report both the
original and the rerun. Don't edit or delete result files.

## Step 4: Report back

Reply with the following.

1. **Environment:**
   - Windows version.
   - CPU, GPU(s) and GPU driver version.
   - Display refresh rate and scale factor.
   - The `logical_size` and `device_pixel_ratio` from any result line.
   - The engine config used (`host_profile` or `host_profile_arm64`).
   - Whether any log contains a `rendering backend (...)` line, and what it
     says. The expected backend is `OpenGLESSDF`.
2. **Step 2 result:** pass or fail, and the `scroll_target` of each scenario.
3. **Step 3 result:** the full contents of `summary.txt`, plus any suspect
   runs and reruns.
4. **Problems and changes:** every error you hit and how you got past it,
   and every change you made to scripts or app code, as a diff if possible.
5. **Attachments, if you can:** a zip of `benchmark/results/`, with all
   `*.jsonl`, `*.log` and `summary.txt` files.

Report numbers exactly as printed. Don't round or average them yourself.

When interpreting the results, keep in mind:

- **Instancing can't be confirmed from this app alone.** On Windows,
  instancing only turns on when ANGLE (OpenGL ES running on Direct3D)
  provides an OpenGL ES 3.0 context. If it doesn't, the switch silently does
  nothing. So if every scenario changes by about 0%, say so explicitly in the
  report. It may mean instancing wasn't active rather than that it had no
  effect.
- **Expect small numbers.** On macOS, Wonderous's raster times were under
  1 ms per frame, so differences are small in absolute terms and close to
  run-to-run noise.
