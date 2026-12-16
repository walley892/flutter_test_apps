#!/usr/bin/env bash
# Launches the already-built profile app interactively, with or without
# instancing, for visual inspection. Runs on macOS and on Windows (Git Bash).
#
# Usage: tool/launch.sh <baseline|instancing|both> [count] [scenario]
#   e.g. tool/launch.sh both 20000 circles
#
# "both" starts one window per config. They share the CPU and GPU, so read
# absolute numbers from one window at a time (or close the other window).
# Build the app first with tool/run_benchmark.sh.

set -euo pipefail

cd "$(dirname "$0")/.."

FLUTTER_ROOT="${FLUTTER_ROOT:-$HOME/flutter}"
# shellcheck source=platform.sh
source tool/platform.sh

CONFIG="${1:-both}"
COUNT="${2:-5000}"
SCENARIO="${3:-circles}"

if [[ ! -x "$APP" ]]; then
  echo "App not built at $APP; run tool/run_benchmark.sh first." >&2
  exit 1
fi

launch() {
  local label="$1"
  shift
  local -a envs=(
    "FLUTTER_ENGINE_SWITCHES=$#"
    "INSTANCING_BENCH_LABEL=$label"
    "INSTANCING_BENCH_COUNT=$COUNT"
    "INSTANCING_BENCH_SCENARIOS=$SCENARIO"
  )
  local i=1
  for s in "$@"; do
    envs+=("FLUTTER_ENGINE_SWITCH_$i=$s")
    i=$((i + 1))
  done
  env "${envs[@]}" "$APP" > /dev/null 2>&1 &
}

case "$CONFIG" in
  baseline)
    launch baseline enable-impeller=true impeller-use-sdfs=true
    ;;
  instancing)
    launch instancing enable-impeller=true impeller-use-sdfs=true \
      impeller-sdf-instancing
    ;;
  both)
    launch baseline enable-impeller=true impeller-use-sdfs=true
    launch instancing enable-impeller=true impeller-use-sdfs=true \
      impeller-sdf-instancing
    ;;
  *)
    echo "Usage: tool/launch.sh <baseline|instancing|both> [count] [scenario]" >&2
    exit 64
    ;;
esac

echo "Launched $CONFIG ($COUNT x $SCENARIO). Windows open at the same spot;"
echo "drag one aside to compare. Close the windows to quit."
