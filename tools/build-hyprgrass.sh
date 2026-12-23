#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Build pinned hyprgrass-0.57 (horriblename/hyprgrass + WayfireWM/wf-touch)
# for Hyprland 0.57.2 on TB323FU. Does NOT build or load hypr-osk.
set -euo pipefail

HYPRGRASS_COMMIT="8ca1af717d5b4ea1215a781df52bcef02d7b15e6"
WF_TOUCH_COMMIT="8974eb0f6a65464b63dd03b842795cb441fb6403"
SRC_DIR=""
OUTPUT="/usr/lib/tb323fu-omarchy/hyprgrass.so"
BUILD_ROOT=""

usage() {
  cat <<'EOF'
Usage: build-hyprgrass.sh [--source <dir>] [--output <path>]

Options:
  --source <dir>   Use an already-extracted hyprgrass-0.57 source tree
                   (must contain subprojects/wf-touch).
  --output <path>  Destination shared module path
                   (default: /usr/lib/tb323fu-omarchy/hyprgrass.so).
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --source)
      SRC_DIR="$2"
      shift 2
      ;;
    --output)
      OUTPUT="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

for tool in meson ninja pkg-config; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "Missing required build tool: $tool (install: sudo pacman -S meson ninja glm)" >&2
    exit 1
  fi
done

cleanup() {
  if [[ -n "$BUILD_ROOT" && -d "$BUILD_ROOT" ]]; then
    rm -rf "$BUILD_ROOT"
  fi
}
trap cleanup EXIT

BUILD_ROOT="$(mktemp -d /tmp/build-hyprgrass.XXXXXX)"

if [[ -z "$SRC_DIR" ]]; then
  SRC_DIR="$BUILD_ROOT/hyprgrass"
  mkdir -p "$SRC_DIR/subprojects/wf-touch"
  echo "Fetching horriblename/hyprgrass @ $HYPRGRASS_COMMIT ..."
  curl -fsSL "https://github.com/horriblename/hyprgrass/archive/${HYPRGRASS_COMMIT}.tar.gz" \
    | tar -xz -C "$SRC_DIR" --strip-components=1
  echo "Fetching WayfireWM/wf-touch @ $WF_TOUCH_COMMIT ..."
  curl -fsSL "https://github.com/WayfireWM/wf-touch/archive/${WF_TOUCH_COMMIT}.tar.gz" \
    | tar -xz -C "$SRC_DIR/subprojects/wf-touch" --strip-components=1
fi

if [[ ! -f "$SRC_DIR/meson.build" || ! -f "$SRC_DIR/subprojects/wf-touch/meson.build" ]]; then
  echo "Invalid source directory (missing meson.build or subprojects/wf-touch/meson.build): $SRC_DIR" >&2
  exit 1
fi

# Arch Linux ARM's header-only glm package omits glm.pc; provide a temporary shim if needed.
EXTRA_PKG_CONFIG_PATH="${PKG_CONFIG_PATH:-}"
if ! pkg-config --exists glm && [[ -f /usr/include/glm/glm.hpp ]]; then
  mkdir -p "$BUILD_ROOT/pkgconfig"
  cat >"$BUILD_ROOT/pkgconfig/glm.pc" <<'EOF'
prefix=/usr
includedir=${prefix}/include

Name: glm
Description: OpenGL Mathematics (header-only shim)
Version: 1.0
Cflags: -I${includedir}
EOF
  EXTRA_PKG_CONFIG_PATH="$BUILD_ROOT/pkgconfig${EXTRA_PKG_CONFIG_PATH:+:$EXTRA_PKG_CONFIG_PATH}"
fi

echo "Configuring and compiling hyprgrass-0.57 ..."
PKG_CONFIG_PATH="$EXTRA_PKG_CONFIG_PATH" meson setup "$BUILD_ROOT/build" "$SRC_DIR" --buildtype=release -Dhyprgrass=true
meson compile -C "$BUILD_ROOT/build"

SO_PATH=""
for candidate in "$BUILD_ROOT/build/src/libhyprgrass.so" "$BUILD_ROOT/build/src/hyprgrass.so"; do
  if [[ -f "$candidate" ]]; then
    SO_PATH="$candidate"
    break
  fi
done
if [[ -z "$SO_PATH" ]]; then
  echo "Failed to locate compiled hyprgrass shared object under $BUILD_ROOT/build/src" >&2
  exit 1
fi

if [[ -w "$(dirname "$OUTPUT")" ]] || [[ ! -e "$(dirname "$OUTPUT")" && -w "$(dirname "$(dirname "$OUTPUT")")" ]]; then
  install -Dm755 "$SO_PATH" "$OUTPUT"
else
  sudo install -Dm755 "$SO_PATH" "$OUTPUT"
fi

echo "Installed hyprgrass plugin to $OUTPUT"
