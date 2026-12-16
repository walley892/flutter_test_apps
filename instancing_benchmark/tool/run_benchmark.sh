#!/usr/bin/env bash
# Builds the app against a local engine and runs each scenario with and
# without `--impeller-sdf-instancing`, then prints a comparison.
#
# Runs on macOS and on Windows (from Git Bash). Both platforms turn Impeller and
# SDF rendering on by default, so the only difference between the two configs
# is the instancing switch. Engine switches are passed through the
# FLUTTER_ENGINE_SWITCHES/FLUTTER_ENGINE_SWITCH_<n> environment variables,
# which the desktop embedders read in debug and profile builds. (`flutter run`
# overwrites these variables, so the app binary is launched directly instead.)
#
# Environment:
#   FLUTTER_ROOT     Flutter checkout with the engine changes (default: ~/flutter)
#   LOCAL_ENGINE     Engine build in $FLUTTER_ROOT/engine/src/out (default:
#                    host_profile_arm64 or host_profile, for the host CPU)
#   RUNS             Runs per configuration, interleaved (default: 3)
#   SKIP_BUILD=1     Reuse the previously built app.
#   OUT              Results directory (default: results/<timestamp>)
#   INSTANCING_BENCH_COUNT       Shapes per scenario (default: 5000)
#   INSTANCING_BENCH_SCENARIOS   Comma-separated scenario names (default: all)
#   INSTANCING_BENCH_WARMUP_MS   Warm-up per scenario (default: 2000)
#   INSTANCING_BENCH_MEASURE_MS  Measurement window per scenario (default: 5000)

set -euo pipefail

cd "$(dirname "$0")/.."

FLUTTER_ROOT="${FLUTTER_ROOT:-$HOME/flutter}"
RUNS="${RUNS:-3}"
# shellcheck source=platform.sh
source tool/platform.sh

if [[ "$MODE" == debug ]]; then
  echo "WARNING: $LOCAL_ENGINE is a debug engine; numbers will not be" \
    "representative. Use a profile engine for real measurements." >&2
fi

if [[ "${SKIP_BUILD:-0}" != 1 ]]; then
  build_app
fi

if [[ ! -x "$APP" ]]; then
  echo "App binary not found at $APP" >&2
  exit 1
fi

OUT="${OUT:-results/$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$OUT"
echo "Writing results to $OUT ($PLATFORM, $LOCAL_ENGINE)"

# run_config <label> <run> [engine switches without leading dashes...]
#
# Appends one JSON line per scenario to $OUT/<label>.jsonl.
#   - macOS: the lines are taken from the app's stdout. (The app runs in the
#     macOS App Sandbox, so it can't write into the project directory.)
#   - Windows: the app appends the lines to the file itself
#     (INSTANCING_BENCH_OUTPUT), since a Windows GUI app's stdout can't be
#     reliably captured.
PREFIX='INSTANCING_BENCH_RESULT '
run_config() {
  local label="$1" run="$2"
  shift 2
  local results="$OUT/$label.jsonl"
  local log="$OUT/$label-$run.log"
  local before=0
  if [[ -f "$results" ]]; then
    before=$(wc -l < "$results")
  fi
  local -a envs=(
    "FLUTTER_ENGINE_SWITCHES=$#"
    "INSTANCING_BENCH_AUTO=1"
    "INSTANCING_BENCH_LABEL=$label"
  )
  if [[ "$PLATFORM" == windows ]]; then
    envs+=("INSTANCING_BENCH_OUTPUT=$(native_path "$results")")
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
  if [[ -f "$results" ]]; then
    after=$(wc -l < "$results")
  fi
  if (( after <= before )); then
    echo "No results were written by this run; see $log" >&2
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

# Each scenario runs in a fresh process: in one long-lived process, later
# scenarios were measured up to 3x slower than in isolation regardless of the
# configuration (CPU scheduling/thermal effects), which swamps the A/B delta.
ALL_SCENARIOS="circles,rects,roundRects,stroked,mixed,widgets,gradientInterleaved,blendInterleaved"
IFS=',' read -r -a SCENARIOS <<< "${INSTANCING_BENCH_SCENARIOS:-$ALL_SCENARIOS}"

for run in $(seq 1 "$RUNS"); do
  for scenario in "${SCENARIOS[@]}"; do
    export INSTANCING_BENCH_SCENARIOS="$scenario"
    # Alternate the order to spread out thermal and warm-cache effects.
    if (( run % 2 == 1 )); then
      run_config baseline "$run-$scenario" "${BASELINE[@]}"
      run_config instancing "$run-$scenario" "${INSTANCING[@]}"
    else
      run_config instancing "$run-$scenario" "${INSTANCING[@]}"
      run_config baseline "$run-$scenario" "${BASELINE[@]}"
    fi
  done
done

"$DART" tool/compare.dart "$OUT/baseline.jsonl" "$OUT/instancing.jsonl" \
  | tee "$OUT/summary.txt"
