# SPDX-License-Identifier: MIT
# Custom distribution module for joonhoekim/tb323fu-linux tools/install/install.sh.
# Usage:
#   set -gx DISTRO /path/to/omarchy-y700-gen5/tools/tb323fu-distro-omarchy.sh
#   /path/to/tb323fu-linux/tools/install/install.sh

DISTRO_TITLE="Omarchy 4.6.2 (TB323FU Tablet)"
DISTRO_STATUS=custom
DISTRO_MINUTES="15-35 min (Hyprland + Quickshell)"
IMG_SIZE=28G

OMARCHY_Y700_REPO="${OMARCHY_Y700_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

distro_about() {
  cat <<'EOF2'
Builds Omarchy 4.6.2 (Arch Linux ARM aarch64 + Hyprland 0.57.2 + Quickshell) for the
TB323FU using official Omarchy aarch64 mirrors, tb323fu-linux platform/helper packages,
and the tb323fu-omarchy-support tablet adaptation package (autorotate, Wayland overlay Fcitx5 OSK,
refresh rate cycle, Chrome wrapper, and Quickshell tablet controls widget).
EOF2
}

distro_build() { # $1=MNT $2=USER
  local mnt="$1"
  local user="$2"
  local support_pkg="${OMARCHY_SUPPORT_PKG:-}"
  if [ -z "$support_pkg" ]; then
    support_pkg=$(ls -1t "$OMARCHY_Y700_REPO"/build/pkgs/tb323fu-omarchy-support-*.pkg.tar.* 2>/dev/null | head -n 1 || true)
  fi
  local extra_args=()
  [ -n "${OMARCHY_PROFILE:-}" ] && extra_args+=(--profile "$OMARCHY_PROFILE")
  [ -n "${HEXAGONRPCD_FROM:-}" ] && extra_args+=(--hexagonrpcd-from "$HEXAGONRPCD_FROM")
  [ -n "${TB323FU_PKGS:-}" ] && extra_args+=(--tb323fu-pkgs "$TB323FU_PKGS")
  [ -n "$support_pkg" ] && extra_args+=(--support-pkg "$support_pkg")

  run_builder "$OMARCHY_Y700_REPO/tools/build-omarchy-rootfs.sh" "$mnt" \
    --target "$mnt" \
    --partlabel "$ROOT_PARTLABEL" \
    --user "$user" \
    --firmware-from "$FW" \
    --config-from "$WORK/config" \
    --debs-from "$WORK/debs" \
    "${extra_args[@]}"
}
