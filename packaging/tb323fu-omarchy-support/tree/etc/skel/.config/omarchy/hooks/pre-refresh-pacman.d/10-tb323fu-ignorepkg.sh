#!/bin/bash
# SPDX-License-Identifier: MIT
# Re-apply TB323FU IgnorePkg protection after `omarchy refresh pacman` rewrites /etc/pacman.conf.
set -euo pipefail

CONF="${TB323FU_PACMAN_CONF:-/etc/pacman.conf}"
IGNORE_LINE="IgnorePkg = linux-aarch64 mkinitcpio tb323fu-platform tb323fu-helper tb323fu-settings tb323fu-omarchy-support"

[ -f "$CONF" ] || exit 0

if [ "${TB323FU_NO_SUDO:-0}" = "1" ]; then
  SUDO=()
else
  SUDO=(sudo)
fi

if grep -qE '^IgnorePkg[[:space:]]*=' "$CONF"; then
  if grep -qxF "$IGNORE_LINE" "$CONF"; then
    exit 0
  fi
  "${SUDO[@]}" sed -i "s|^IgnorePkg[[:space:]]*=.*|$IGNORE_LINE|" "$CONF"
else
  "${SUDO[@]}" sed -i "0,/^\[options\]$/s||[options]\n$IGNORE_LINE|" "$CONF"
fi
