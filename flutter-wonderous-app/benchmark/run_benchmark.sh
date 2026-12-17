#!/usr/bin/env bash
# A/B benchmark of `--impeller-sdf-instancing` on Wonderous screens.
#
# Builds the app (profile) against a local engine, then runs each scenario in
# a fresh process, alternating between the baseline and instancing configs,
# and prints a comparison. Runs on macOS and on Windows (from Git Bash).
#
# Both platforms turn Impeller and SDF rendering on by default, so the only
# difference between the configs is the instancing switch. Engine switches are
# passed through FLUTTER_ENGINE_SWITCHES/FLUTTER_ENGINE_SWITCH_<n>, which the
# desktop embedders read in profile builds. (`flutter run` overwrites these, so
# the app binary is launched directly.)
#
# Environment:
#   FLUTTER_ROOT      Flutter checkout with the engine change (default: ~/flutter)
#   LOCAL_ENGINE      Engine build under $FLUTTER_ROOT/engine/src/out
#                     (default: host_profile_arm64 or host_profile, for the host CPU)
#   RUNS              Runs per config per scenario, interleaved (default: 3)
#   SCENARIOS         Comma-separated (default: home,editorial,events,timeline,collection)
#   SKIP_BUILD=1      Reuse the previous app build.
#   OUT               Results directory (default: benchmark/results/<timestamp>)
#   WONDERS_BENCH_WONDER, WONDERS_BENCH_WARMUP_MS, WONDERS_BENCH_MEASURE_MS,
#   WONDERS_BENCH_WINDOW   passed through to the app (see
#                          lib/benchmark/wonders_benchmark.dart)

set -euo pipefail

cd "$(dirname "$0")/.."

FLUTTER_ROOT="${FLUTTER_ROOT:-$HOME/flutter}"
RUNS="${RUNS:-3}"
# shellcheck source=platform.sh
source benchmark/platform.sh

if [[ "${SKIP_BUILD:-0}" != 1 ]]; then
  build_app
fi
if [[ ! -x "$APP" ]]; then
  echo "App binary not found at $APP" >&2
  exit 1
fi

OUT="${OUT:-benchmark/results/$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$OUT"
echo "Writing results to $OUT ($PLATFORM, $LOCAL_ENGINE)"

PREFIX='WONDERS_BENCH_RESULT '

# run_config <label> <run-id> <scenario> [engine switches without leading dashes...]
#
# Appends one JSON line to $OUT/<label>.jsonl.
#   - macOS: taken from the app's stdout (the App Sandbox stops the app from
#     writing into the project directory).
#   - Windows: the app appends it itself (WONDERS_BENCH_OUTPUT), since a
#     Windows GUI app's stdout can't be reliably captured.
run_config() {
  local label="$1" run="$2" scenario="$3"
  shift 3
  local results="$OUT/$label.jsonl"
  local log="$OUT/$label-$run.log"
  local before=0
  [[ -f "$results" ]] && before=$(wc -l < "$results")
  local -a envs=(
    "FLUTTER_ENGINE_SWITCHES=$#"
    "WONDERS_BENCH_SCENARIO=$scenario"
    "WONDERS_BENCH_LABEL=$label"
  )
  if [[ "$PLATFORM" == windows ]]; then
    envs+=("WONDERS_BENCH_OUTPUT=$(native_path "$results")")
  fi
  local i=1
  for s in "$@"; do
    envs+=("FLUTTER_ENGINE_SWITCH_$i=$s")
    i=$((i + 1))
  done
  echo "== $label ($run): $*"
  env "${envs[@]}" "$APP" > "$log" 2>&1 || {
    echo "App exited with an error; see $log" >&2
    exit 1
  }
  if [[ "$PLATFORM" != windows ]]; then
    { grep "$PREFIX" "$log" || true; } | sed "s/^.*$PREFIX//" >> "$results"
  fi
  local after=0
  [[ -f "$results" ]] && after=$(wc -l < "$results")
  if (( after <= before )); then
    echo "No result was written by this run; see $log" >&2
    exit 1
  fi
  if grep -q -i "rendering backend" "$log"; then
    if ! grep -q -i "$BACKEND_LOG" "$log"; then
      echo "WARNING: expected '$BACKEND_LOG' in $log:" >&2
      grep -i "rendering backend" "$log" >&2
    fi
  elif [[ "$PLATFORM" == macos ]]; then
    echo "WARNING: no rendering backend line in $log" >&2
  fi
}

BASELINE=(enable-impeller=true impeller-use-sdfs=true)
INSTANCING=(enable-impeller=true impeller-use-sdfs=true impeller-sdf-instancing)

IFS=',' read -r -a SCENARIO_LIST <<< "${SCENARIOS:-home,editorial,events,timeline,collection}"

for run in $(seq 1 "$RUNS"); do
  for scenario in "${SCENARIO_LIST[@]}"; do
    # Fresh process per scenario; alternate the order between runs.
    if (( run % 2 == 1 )); then
      run_config baseline "$run-$scenario" "$scenario" "${BASELINE[@]}"
      run_config instancing "$run-$scenario" "$scenario" "${INSTANCING[@]}"
    else
      run_config instancing "$run-$scenario" "$scenario" "${INSTANCING[@]}"
      run_config baseline "$run-$scenario" "$scenario" "${BASELINE[@]}"
    fi
  done
done

"$DART" benchmark/compare.dart "$OUT/baseline.jsonl" "$OUT/instancing.jsonl" \
  | tee "$OUT/summary.txt"
