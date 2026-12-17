# Platform-specific settings shared by benchmark/*.sh. Source it after
# `cd`-ing to the project root and setting FLUTTER_ROOT (and optionally
# LOCAL_ENGINE).
#
# Supports macOS and Windows (under Git Bash). Defines:
#   PLATFORM        macos | windows
#   LOCAL_ENGINE    default engine build for the host, if not already set
#   FLUTTER, DART   the Flutter checkout's flutter/dart commands
#   APP             path to the built app binary
#   BACKEND_LOG     substring the engine logs when Impeller SDFs are active
#   build_app       builds the app (profile) against $LOCAL_ENGINE
#   native_path     converts a project-relative path to an absolute path the
#                   app understands

# shellcheck shell=bash

case "$(uname -s)" in
  Darwin) PLATFORM=macos ;;
  MINGW* | MSYS* | CYGWIN*) PLATFORM=windows ;;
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
    [[ "$(uname -m)" == arm64 ]] && LOCAL_ENGINE=host_profile_arm64 || LOCAL_ENGINE=host_profile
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
  *profile*) ;;
  *)
    echo "LOCAL_ENGINE must be a profile build (got $LOCAL_ENGINE): debug numbers" \
      "aren't representative and release builds ignore engine switches." >&2
    exit 1
    ;;
esac

if [[ "$PLATFORM" == macos ]]; then
  APP="build/macos/Build/Products/Profile/Wonderous.app/Contents/MacOS/Wonderous"
  BACKEND_LOG="rendering backend (MetalSDF)"
else
  if [[ "$LOCAL_ENGINE" == *arm64* ]]; then WIN_ARCH=arm64; else WIN_ARCH=x64; fi
  APP="build/windows/$WIN_ARCH/runner/Profile/flutter_wonders_app.exe"
  BACKEND_LOG="rendering backend (OpenGLESSDF)"
fi

build_app() {
  local src_path="$FLUTTER_ROOT/engine/src"
  if [[ "$PLATFORM" == windows ]]; then
    src_path="$(cygpath -m "$src_path")"
  fi
  "$FLUTTER" build "$PLATFORM" --profile \
    --local-engine-src-path="$src_path" \
    --local-engine="$LOCAL_ENGINE" \
    --local-engine-host="$LOCAL_ENGINE"
}
