#!/usr/bin/env bash
# Runs tool/run_benchmark.sh for a range of shape counts and prints one row per
# count. Runs on macOS and on Windows (Git Bash).
#
# Usage: tool/sweep.sh [scenario] [start] [end] [step]
#   defaults: circles 1000 20000 1000
#
# Honors the same environment variables as run_benchmark.sh (RUNS,
# LOCAL_ENGINE, SKIP_BUILD, INSTANCING_BENCH_WARMUP_MS, ...). The app is built
# once, before the first count.

set -euo pipefail

cd "$(dirname "$0")/.."

SCENARIO="${1:-circles}"
START="${2:-1000}"
END="${3:-20000}"
STEP="${4:-1000}"
FLUTTER_ROOT="${FLUTTER_ROOT:-$HOME/flutter}"

SWEEP_OUT="results/sweep-$SCENARIO-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$SWEEP_OUT"
echo "Writing sweep results to $SWEEP_OUT"

skip_build="${SKIP_BUILD:-0}"
for count in $(seq "$START" "$STEP" "$END"); do
  echo "### $SCENARIO x $count"
  SKIP_BUILD="$skip_build" \
    OUT="$SWEEP_OUT/count-$count" \
    INSTANCING_BENCH_SCENARIOS="$SCENARIO" \
    INSTANCING_BENCH_COUNT="$count" \
    tool/run_benchmark.sh > "$SWEEP_OUT/count-$count.txt" 2>&1 || {
      echo "Run failed; see $SWEEP_OUT/count-$count.txt" >&2
      exit 1
    }
  skip_build=1
done

"$FLUTTER_ROOT/bin/dart" tool/sweep_summary.dart "$SWEEP_OUT" \
  | tee "$SWEEP_OUT/summary.txt"
