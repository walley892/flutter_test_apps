# Platform-specific settings shared by the tool/*.sh scripts. Source it after
# `cd`-ing to the project root and setting FLUTTER_ROOT, LOCAL_ENGINE (optional)
# and MODE (debug|profile; optional).
#
# Supports macOS and Windows (under Git Bash / MSYS2). Defines:
#   PLATFORM        macos | windows
#   LOCAL_ENGINE    default engine build for the platform, if not already set
#   FLUTTER, DART   commands to run the Flutter checkout's flutter/dart
#   APP             path to the built app binary
#   BACKEND_LOG     substring the engine logs when Impeller SDFs are active
#   build_app       builds the app against $LOCAL_ENGINE in $MODE
#   native_path     converts a project-relative path to an absolute path the
#                   app and the flutter tool understand

# shellcheck shell=bash

case "$(uname -s)" in
  Darwin)
    PLATFORM=macos
    ;;
  MINGW* | MSYS* | CYGWIN*)
    PLATFORM=windows
    ;;
  *)
    echo "Unsupported platform: $(uname -s) (supported: macOS, Windows/Git Bash)" >&2
    exit 1
    ;;
esac

FLUTTER="$FLUTTER_ROOT/bin/flutter"
DART="$FLUTTER_ROOT/bin/dart"

native_path() {
  if [[ "$PLATFORM" == windows ]]; then
    cygpath -m "$PWD/$1"
  else
    echo "$PWD/$1"
  fi
}

if [[ -z "${LOCAL_ENGINE:-}" ]]; then
  if [[ "$PLATFORM" == macos ]]; then
    if [[ "$(uname -m)" == arm64 ]]; then
      LOCAL_ENGINE=host_profile_arm64
    else
      LOCAL_ENGINE=host_profile
    fi
  else
    # Git Bash may itself run emulated on Windows on ARM, so ask Windows.
    if [[ "${PROCESSOR_ARCHITECTURE:-}" == ARM64 || "${PROCESSOR_ARCHITEW6432:-}" == ARM64 ]]; then
      LOCAL_ENGINE=host_profile_arm64
    else
      LOCAL_ENGINE=host_profile
    fi
  fi
fi

case "$LOCAL_ENGINE" in
  *release*)
    echo "Release builds ignore FLUTTER_ENGINE_SWITCHES; use a profile engine." >&2
    exit 1
    ;;
  *debug*)
    MODE="${MODE:-debug}"
    ;;
  *)
    MODE="${MODE:-profile}"
    ;;
esac
if [[ "$MODE" == debug ]]; then
  PRODUCTS=Debug
else
  PRODUCTS=Profile
fi

if [[ "$PLATFORM" == macos ]]; then
  APP="build/macos/Build/Products/$PRODUCTS/instancing_benchmark.app/Contents/MacOS/instancing_benchmark"
  BACKEND_LOG="rendering backend (MetalSDF)"
else
  if [[ "$LOCAL_ENGINE" == *arm64* ]]; then
    WIN_ARCH=arm64
  else
    WIN_ARCH=x64
  fi
  APP="build/windows/$WIN_ARCH/runner/$PRODUCTS/instancing_benchmark.exe"
  BACKEND_LOG="rendering backend (OpenGLESSDF)"
fi

build_app() {
  local src_path="$FLUTTER_ROOT/engine/src"
  if [[ "$PLATFORM" == windows ]]; then
    src_path="$(cygpath -m "$src_path")"
  fi
  "$FLUTTER" build "$PLATFORM" "--$MODE" \
    --local-engine-src-path="$src_path" \
    --local-engine="$LOCAL_ENGINE" \
    --local-engine-host="$LOCAL_ENGINE"
}
