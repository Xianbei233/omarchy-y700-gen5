#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Read-only preflight check for building and installing Omarchy 4.6.2 on TB323FU.
# Usage:
#   ./tools/check-tablet.sh --host-only
#   ./tools/check-tablet.sh [--allow-untested-fw]
set -euo pipefail

HOST_ONLY=0
ALLOW_UNTESTED_FW=0
MIN_FREE_GB=${MIN_FREE_GB:-30}
WORK_DIR=${WORK_DIR:-$HOME}

for arg in "$@"; do
  case "$arg" in
    --host-only) HOST_ONLY=1 ;;
    --allow-untested-fw) ALLOW_UNTESTED_FW=1 ;;
    -h|--help)
      sed -n '2,6p' "$0"
      exit 0
      ;;
    *)
      echo "未知参数: $arg" >&2
      exit 2
      ;;
  esac
done

fail=0
ok()   { printf '[OK]   %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*"; }
err()  { printf '[FAIL] %s\n' "$*" >&2; fail=1; }

echo "=== 1. 宿主机环境检查 ==="
host_arch=$(uname -m)
if [ "$host_arch" = "aarch64" ]; then
  ok "本机架构为 aarch64，无需 qemu-user"
else
  binfmt=/proc/sys/fs/binfmt_misc/qemu-aarch64
  if [ -r "$binfmt" ] && grep -qx enabled "$binfmt" && grep -q '^flags:.*F' "$binfmt"; then
    ok "qemu-aarch64 binfmt 已启用（含 F 标志）"
  else
    err "缺少已启用且带 F 标志的 qemu-aarch64 binfmt（需安装 qemu-user-static-binfmt）"
  fi
fi

for tool in bsdtar mkfs.ext4 parted makepkg curl gpg python3; do
  if command -v "$tool" >/dev/null 2>&1; then
    ok "已找到工具: $tool ($(command -v "$tool"))"
  else
    err "缺少工具: $tool"
  fi
done

free_gb=$(df -BG --output=avail "$WORK_DIR" 2>/dev/null | tail -n 1 | tr -dc '0-9')
if [ -n "$free_gb" ]; then
  if [ "$free_gb" -ge "$MIN_FREE_GB" ]; then
    ok "磁盘可用空间: ${free_gb} GB (>= ${MIN_FREE_GB} GB)"
  else
    err "磁盘可用空间不足: ${free_gb} GB (< ${MIN_FREE_GB} GB)"
  fi
else
  warn "无法读取 $WORK_DIR 的可用空间"
fi

if [ -r /usr/share/pacman/keyrings/omarchy.gpg ]; then
  ok "已找到宿主机 Omarchy GPG 公钥: /usr/share/pacman/keyrings/omarchy.gpg"
else
  warn "未找到 /usr/share/pacman/keyrings/omarchy.gpg，构建 rootfs 时需传入 --omarchy-gpg"
fi

if [ "$HOST_ONLY" = 1 ]; then
  echo "=== 仅宿主机检查完成 ==="
  exit "$fail"
fi

echo "=== 2. 平板只读检查 (ADB) ==="
if ! command -v adb >/dev/null 2>&1; then
  err "未找到 adb 命令"
  exit "$fail"
fi

# Note: do not kill an existing adb server owned by the user; warn if LTBox is running.
if pgrep -x ltbox >/dev/null 2>&1; then
  warn "检测到 LTBox 正在运行，若 ADB 无响应请先关闭 LTBox 避免抢占 USB 接口"
fi

serial_opt=()
if [ -n "${ANDROID_SERIAL:-}" ]; then
  serial_opt=(-s "$ANDROID_SERIAL")
fi

adb_out=$(adb "${serial_opt[@]}" devices 2>/dev/null | awk 'NR>1 && NF>=2 {print $1, $2}')
if [ -z "$adb_out" ]; then
  err "未检测到 ADB 设备（请确认已开启 USB 调试且数据线直连）"
  exit "$fail"
fi
state=$(printf '%s\n' "$adb_out" | head -n 1 | awk '{print $2}')
if [ "$state" != "device" ]; then
  err "ADB 设备状态异常: $state（请解锁屏幕并允许 USB 调试）"
  exit "$fail"
fi

model=$(adb "${serial_opt[@]}" shell getprop ro.product.model | tr -d '\r')
fw=$(adb "${serial_opt[@]}" shell getprop ro.build.display.id | tr -d '\r')
slot=$(adb "${serial_opt[@]}" shell getprop ro.boot.slot_suffix | tr -d '\r')
vb=$(adb "${serial_opt[@]}" shell getprop ro.boot.verifiedbootstate | tr -d '\r')
locked=$(adb "${serial_opt[@]}" shell getprop ro.boot.flash.locked | tr -d '\r')
bat=$(adb "${serial_opt[@]}" shell dumpsys battery | sed -n 's/^ *level: //p' | head -n 1 | tr -d '\r')

printf '  机型: %s\n  固件: %s\n  槽位: %s\n  BL 锁定: %s  Verified Boot: %s\n  电量: %s%%\n' \
  "$model" "$fw" "$slot" "$locked" "$vb" "${bat:-?}"

case "$model" in
  *TB323FU*) ok "机型校验通过: $model" ;;
  *) err "机型不是 TB323FU: $model" ;;
esac

# Check verified firmware list from tb323fu-linux docs/firmware-updates.md.
case "$fw" in
  *18.0.10.084*|*18.0.12.104*|*18.0.12.187*|*2.0.10.026*|*2.0.12.043*|*2.0.12.088*)
    ok "固件在 tb323fu-linux 已验证兼容列表内: $fw"
    ;;
  *18.5.*|*2.5.*|*_A17_*)
    err "检测到 Android 17 / 18.5 / 2.5 固件 ($fw)：原厂 ABL 不加载 efisp，严禁走免解 GBL/Linux 路径！"
    ;;
  *)
    if [ "$ALLOW_UNTESTED_FW" = 1 ]; then
      warn "固件未在已验证列表内，已按 --allow-untested-fw 继续: $fw"
    else
      err "固件未在 tb323fu-linux 已验证列表内: $fw（确认风险后可加 --allow-untested-fw）"
    fi
    ;;
esac

# Critical slot gate matching upstream tb323fu-linux install.sh and back-to-android.
if [ "$slot" = "_a" ]; then
  ok "活跃槽位为 _a，符合 tb323fu-linux 双系统约定"
else
  err "活跃槽位为 '${slot:-unknown}'！上游 tb323fu-linux install.sh 与 back-to-android 强依赖槽位 _a；动 boot_a/boot_b 前必须先确认并解决槽位状态"
fi

if [ -n "$bat" ] && [ "$bat" -lt 50 ]; then
  warn "电量低于 50% (${bat}%)，刷写前建议先充电"
fi

# Read-only root check (no writes).
root_id=$(adb "${serial_opt[@]}" shell "su -c id" 2>/dev/null | tr -d '\r' || true)
case "$root_id" in
  uid=0*) ok "ADB Shell 已获得 Root 授权" ;;
  *) warn "ADB Shell 尚未获得 KernelSU Root 授权（如尚未完成 LTBox 免解 Root，请先备份并完成 Root）" ;;
esac

if [ "$fail" != 0 ]; then
  echo "=== 预检未通过（只读检查，未做任何修改）===" >&2
else
  echo "=== 预检通过 ==="
fi
exit "$fail"
