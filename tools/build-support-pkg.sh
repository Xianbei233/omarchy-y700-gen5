#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Build the arch=('any') tb323fu-omarchy-support package into build/pkgs/.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PKG_DIR="$REPO_ROOT/packaging/tb323fu-omarchy-support"
OUT_DIR="$REPO_ROOT/build/pkgs"
BUILD_ROOT="$REPO_ROOT/build/makepkg/tb323fu-omarchy-support"

mkdir -p "$OUT_DIR" "$BUILD_ROOT/src" "$BUILD_ROOT/pkg"

# Build on the host with --nodeps: target runtime dependencies (e.g. gtk4-layer-shell,
# wtype, iio-sensor-proxy) are resolved inside the aarch64 rootfs during pacman -U.
(
  cd "$PKG_DIR"
  PKGDEST="$OUT_DIR" \
  SRCDEST="$BUILD_ROOT" \
  BUILDDIR="$BUILD_ROOT" \
  makepkg -f --clean --nodeps --noconfirm
)

ls -lh "$OUT_DIR"/tb323fu-omarchy-support-*.pkg.tar.*
