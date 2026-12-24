#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Build TB323FU's pure wl_touch popup/selection plugin (tb323fu-touch-popup.so) for Hyprland 0.57.2.
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SRC="${SCRIPT_DIR}/touch-popup/tb323fu-touch-popup.cpp"
OUT="${1:-/usr/lib/tb323fu-omarchy/tb323fu-touch-popup.so}"
TMP_OUT="$(mktemp --suffix=.so)"
trap 'rm -f "$TMP_OUT"' EXIT

if [[ ! -f "$SRC" ]]; then
  echo "Source missing: $SRC" >&2
  exit 1
fi

read -r -a CFLAGS < <(pkg-config --cflags hyprland pixman-1 libdrm)
g++ -shared -fPIC -O2 -std=c++23 -DWLR_USE_UNSTABLE \
  "${CFLAGS[@]}" \
  "$SRC" -o "$TMP_OUT"

install -Dm755 "$TMP_OUT" "$OUT"
echo "Built $OUT"
