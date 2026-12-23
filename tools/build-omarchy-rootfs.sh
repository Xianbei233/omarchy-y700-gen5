#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Build an Omarchy 4.6.2 (Arch Linux ARM aarch64) rootfs for Lenovo Legion Y700 Gen 5 (TB323FU).
#
# Combines:
#   - tb323fu-linux/rootfs/arch/build-rootfs.sh (TB323FU firmware, platform, helper, safety masks)
#   - omarchy-oppo-pad-4-pro/tools/lib/omarchy-rootfs.sh (Omarchy aarch64 repo, zh-CN/cn, greetd)
#
# Usage (must run as root):
#   sudo ./tools/build-omarchy-rootfs.sh \
#     --target /mnt/omarchy-root \
#     --user <username> \
#     --firmware-from /path/to/vendor-fw \
#     [--debs-from /path/to/helper-debs | --tb323fu-pkgs /path/to/arch-pkgs] \
#     [--support-pkg /path/to/tb323fu-omarchy-support-*.pkg.tar.zst] \
#     [--hexagonrpcd-from /path/to/debian-root | --hexagonrpcd-deb a.deb ...] \
#     [--profile core|full] [--image out.img --size 24G] [--dry-run]
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SOURCE_JSON="$REPO_ROOT/packaging/omarchy-desktop/source.json"

TARGET=""
IMAGE_PATH=""
IMAGE_SIZE="24G"
ROOT_PARTLABEL="tb323fu-omarchy"
HOSTNAME_NEW="tb323fu-omarchy"
USERNAME="omarchy"
PASSWORD=""
PROFILE="core"
REGION="global"
TIMEZONE="Asia/Shanghai"
OMARCHY_GPG="/usr/share/pacman/keyrings/omarchy.gpg"
TARBALL_CACHE="$REPO_ROOT/cache/archlinuxarm"
PACMAN_CACHE=""
FIRMWARE_FROM=""
MODULES_FROM=""
CONFIG_FROM=""
DEBS_FROM=""
TB323FU_PKGS=""
SUPPORT_PKG=""
HEXAGONRPCD_FROM=""
HEXAGONRPCD_DEBS=()
DRY_RUN=0

usage() {
  sed -n '2,18p' "$0"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --target) TARGET="$2"; shift 2 ;;
    --image) IMAGE_PATH="$2"; shift 2 ;;
    --size) IMAGE_SIZE="$2"; shift 2 ;;
    --partlabel) ROOT_PARTLABEL="$2"; shift 2 ;;
    --hostname) HOSTNAME_NEW="$2"; shift 2 ;;
    --user) USERNAME="$2"; shift 2 ;;
    --password) PASSWORD="$2"; shift 2 ;;
    --profile) PROFILE="$2"; shift 2 ;;
    --region) REGION="$2"; shift 2 ;;
    --timezone) TIMEZONE="$2"; shift 2 ;;
    --omarchy-gpg) OMARCHY_GPG="$2"; shift 2 ;;
    --tarball-cache) TARBALL_CACHE="$2"; shift 2 ;;
    --pacman-cache) PACMAN_CACHE="$2"; shift 2 ;;
    --firmware-from) FIRMWARE_FROM="$2"; shift 2 ;;
    --modules-from) MODULES_FROM="$2"; shift 2 ;;
    --config-from) CONFIG_FROM="$2"; shift 2 ;;
    --debs-from) DEBS_FROM="$2"; shift 2 ;;
    --tb323fu-pkgs) TB323FU_PKGS="$2"; shift 2 ;;
    --support-pkg) SUPPORT_PKG="$2"; shift 2 ;;
    --hexagonrpcd-from) HEXAGONRPCD_FROM="$2"; shift 2 ;;
    --hexagonrpcd-deb) HEXAGONRPCD_DEBS+=("$2"); shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[ -n "$TARGET" ] || { echo "必须指定 --target DIR（已挂载空目录，或配合 --image 的挂载点）" >&2; exit 2; }
case "$PROFILE" in core|full) ;; *) echo "--profile 仅支持 core 或 full" >&2; exit 2 ;; esac
case "$REGION" in global|cn) ;; *) echo "--region 仅支持 global 或 cn" >&2; exit 2 ;; esac
[ -r "$SOURCE_JSON" ] || { echo "缺少 $SOURCE_JSON" >&2; exit 1; }

# Parse source.json
readarray -t OMARCHY_SERVERS < <(python3 -c 'import json,sys; [print(x) for x in json.load(open(sys.argv[1]))["omarchy_servers"]]' "$SOURCE_JSON")
readarray -t PACMAN_MIRRORS < <(python3 -c 'import json,sys; [print(x) for x in json.load(open(sys.argv[1]))["pacman_mirrors"]]' "$SOURCE_JSON")
IGNORE_PKGS=$(python3 -c 'import json,sys; print(" ".join(json.load(open(sys.argv[1]))["ignore_packages"]))' "$SOURCE_JSON")
ALARM_KEY=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["rootfs_tarball"]["alarm_gpg_key"])' "$SOURCE_JSON")
TARBALL_URL=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["rootfs_tarball"]["url"])' "$SOURCE_JSON")
TARBALL_FILE=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["rootfs_tarball"]["file"])' "$SOURCE_JSON")
PACKAGES=$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
pkgs = list(d["core_packages"])
if sys.argv[2] == "full":
    pkgs.extend(d.get("extra_packages", []))
excl = set(d.get("excluded_packages", []))
pkgs = [p for p in dict.fromkeys(pkgs) if p not in excl]
print(" ".join(pkgs))
' "$SOURCE_JSON" "$PROFILE")

if [ -z "$SUPPORT_PKG" ]; then
  SUPPORT_PKG=$(ls -1t "$REPO_ROOT"/build/pkgs/tb323fu-omarchy-support-*.pkg.tar.* 2>/dev/null | head -n 1 || true)
fi

if [ "$DRY_RUN" = 1 ]; then
  echo "[dry-run] target=$TARGET partlabel=$ROOT_PARTLABEL profile=$PROFILE region=$REGION user=$USERNAME"
  echo "[dry-run] omarchy_servers=${OMARCHY_SERVERS[*]}"
  echo "[dry-run] pacman_mirrors=${PACMAN_MIRRORS[*]}"
  echo "[dry-run] ignore_pkgs=$IGNORE_PKGS"
  echo "[dry-run] package_count=$(wc -w <<<"$PACKAGES")"
  echo "[dry-run] support_pkg=${SUPPORT_PKG:-<missing>}"
  echo "[dry-run] firmware_from=${FIRMWARE_FROM:-<unset>}"
  echo "[dry-run] debs_from=${DEBS_FROM:-<unset>} tb323fu_pkgs=${TB323FU_PKGS:-<unset>}"
  echo "[dry-run] hexagonrpcd_from=${HEXAGONRPCD_FROM:-<unset>} hexagonrpcd_debs=${HEXAGONRPCD_DEBS[*]:-<none>}"
  exit 0
fi

[ "$(id -u)" -eq 0 ] || { echo "请使用 root/sudo 运行此脚本" >&2; exit 1; }
[ -n "$FIRMWARE_FROM" ] && [ -d "$FIRMWARE_FROM" ] || { echo "必须指定有效的 --firmware-from DIR" >&2; exit 2; }
[ -n "$SUPPORT_PKG" ] && [ -f "$SUPPORT_PKG" ] || { echo "未找到 tb323fu-omarchy-support 包，请先运行 ./tools/build-support-pkg.sh 或传入 --support-pkg" >&2; exit 1; }

case "$(uname -m)" in
  aarch64) ;;
  *)
    b=/proc/sys/fs/binfmt_misc/qemu-aarch64
    { grep -qx enabled "$b" && grep -q '^flags:.*F' "$b"; } 2>/dev/null || {
      echo "需要带 F 标志的 qemu-aarch64 binfmt" >&2
      exit 1
    }
    ;;
esac

mounted_image=0
mounted_bind=0
mounted_cache=0
mounted_proc=0
mounted_sys=0
mounted_dev=0
mounted_run=0
loop_dev=""

kill_chroot_daemons() {
  if [ -x "$TARGET/usr/bin/gpgconf" ]; then
    chroot "$TARGET" /usr/bin/gpgconf --homedir /etc/pacman.d/gnupg --kill all >/dev/null 2>&1 || true
  fi
  local target_real pids=() pid
  target_real="$(readlink -f "$TARGET")"
  for proc_root in /proc/[0-9]*/root; do
    [ -L "$proc_root" ] || continue
    if [ "$(readlink -f "$proc_root" 2>/dev/null || true)" = "$target_real" ]; then
      pid="${proc_root#/proc/}"
      pid="${pid%/root}"
      kill -TERM "$pid" 2>/dev/null || true
      pids+=("$pid")
    fi
  done
  if [ "${#pids[@]}" -gt 0 ]; then
    sleep 0.5
    for pid in "${pids[@]}"; do
      kill -0 "$pid" 2>/dev/null && kill -KILL "$pid" 2>/dev/null || true
    done
    sleep 0.5
  fi
  rm -f "$TARGET"/etc/pacman.d/gnupg/S.*
}

cleanup() {
  local st=$?
  if [ "$mounted_proc" = 1 ] || [ "$mounted_dev" = 1 ]; then
    kill_chroot_daemons
  fi
  [ "$mounted_cache" = 1 ] && umount -l "$TARGET/var/cache/pacman/pkg" 2>/dev/null || true
  [ "$mounted_run" = 1 ] && umount -R "$TARGET/run" 2>/dev/null || true
  [ "$mounted_dev" = 1 ] && umount -R "$TARGET/dev" 2>/dev/null || true
  [ "$mounted_sys" = 1 ] && umount -R "$TARGET/sys" 2>/dev/null || true
  [ "$mounted_proc" = 1 ] && umount -R "$TARGET/proc" 2>/dev/null || true
  if [ -e "$TARGET/etc/resolv.conf.alarm" ]; then
    mv -f "$TARGET/etc/resolv.conf.alarm" "$TARGET/etc/resolv.conf" || true
  fi
  if [ -e "$TARGET/etc/pacman.conf" ]; then
    sed -i '/^# tb323fu-build: off while building$/,+1d' "$TARGET/etc/pacman.conf" || true
  fi
  sync
  if [ "$mounted_image" = 1 ]; then
    local i umount_ok=0
    for i in 1 2 3 4 5; do
      if umount "$TARGET"; then
        umount_ok=1
        break
      fi
      sleep 1
    done
    if [ "$umount_ok" != 1 ]; then
      echo "警告: 无法卸载 $TARGET（可能仍被占用）" >&2
      [ "$st" -eq 0 ] && st=1
    fi
  fi
  if [ "$mounted_bind" = 1 ]; then
    umount "$TARGET" || echo "警告: 无法卸载 private bind $TARGET" >&2
  fi
  if [ -n "$loop_dev" ]; then
    losetup -d "$loop_dev" || echo "警告: 无法释放 $loop_dev" >&2
  fi
  exit "$st"
}
trap cleanup EXIT

if [ -n "$IMAGE_PATH" ]; then
  mkdir -p "$(dirname "$IMAGE_PATH")" "$TARGET"
  truncate -s "$IMAGE_SIZE" "$IMAGE_PATH"
  mkfs.ext4 -F -L "$ROOT_PARTLABEL" "$IMAGE_PATH"
  mount --bind "$TARGET" "$TARGET" && mount --make-private "$TARGET" && mounted_bind=1
  loop_dev=$(losetup --find --show "$IMAGE_PATH")
  mount "$loop_dev" "$TARGET"
  mounted_image=1
else
  mountpoint -q "$TARGET" || { echo "$TARGET 不是挂载点；如需构建镜像文件请配合 --image" >&2; exit 2; }
fi

# 1. Extract Arch Linux ARM base tarball (md5 + GPG verified)
if [ ! -x "$TARGET/usr/bin/pacman" ]; then
  mkdir -p "$TARBALL_CACHE"
  tb="$TARBALL_CACHE/$TARBALL_FILE"
  for s in "" .md5 .sig; do
    if [ ! -f "$tb$s" ]; then
      curl -fsSL -o "$tb$s" "$TARBALL_URL$s"
    fi
  done
  (cd "$TARBALL_CACHE" && sed "s|  .*|  $TARBALL_FILE|" "$TARBALL_FILE.md5" | md5sum -c -)
  gnupg_tmp=$(mktemp -d)
  chmod 700 "$gnupg_tmp"
  GNUPGHOME="$gnupg_tmp" gpg --batch --keyserver hkps://keyserver.ubuntu.com --recv-keys "$ALARM_KEY" \
    || curl -fsSL "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x$ALARM_KEY" \
      | GNUPGHOME="$gnupg_tmp" gpg --batch --import
  GNUPGHOME="$gnupg_tmp" gpg --batch --verify "$tb.sig" "$tb"
  rm -rf "$gnupg_tmp"
  bsdtar --exclude='./dev/*' --exclude='dev/*' -xpf "$tb" -C "$TARGET"
  mkdir -p "$TARGET/dev" "$TARGET/proc" "$TARGET/sys" "$TARGET/run" "$TARGET/tmp"
  chmod 1777 "$TARGET/tmp"
fi

# 2. Configure pacman repositories (Omarchy first, ALARM mirrors, IgnorePkg protection)
mkdir -p "$TARGET/etc/pacman.d"
: > "$TARGET/etc/pacman.d/mirrorlist"
for m in "${PACMAN_MIRRORS[@]}"; do
  printf 'Server = %s\n' "$m" >> "$TARGET/etc/pacman.d/mirrorlist"
done

cat > "$TARGET/etc/pacman.conf" <<EOF
[options]
HoldPkg     = pacman glibc
Architecture = aarch64
Color
CheckSpace
ParallelDownloads = 8
SigLevel    = Required DatabaseOptional
LocalFileSigLevel = Optional
IgnorePkg   = $IGNORE_PKGS

[omarchy]
$(for s in "${OMARCHY_SERVERS[@]}"; do printf 'Server = %s\n' "$s"; done)

[core]
Include = /etc/pacman.d/mirrorlist

[extra]
Include = /etc/pacman.d/mirrorlist

[alarm]
Include = /etc/pacman.d/mirrorlist

[aur]
Include = /etc/pacman.d/mirrorlist
EOF

if [ "$(uname -m)" != "aarch64" ]; then
  sed -i 's/^\[options\]$/&\n# tb323fu-build: off while building\nDisableSandbox/' "$TARGET/etc/pacman.conf"
  sed -i 's/^CheckSpace/#CheckSpace/' "$TARGET/etc/pacman.conf"
fi

[ -e "$TARGET/etc/resolv.conf.alarm" ] || mv "$TARGET/etc/resolv.conf" "$TARGET/etc/resolv.conf.alarm"
cp -L /etc/resolv.conf "$TARGET/etc/resolv.conf"
if [ -f /etc/ssl/certs/ca-certificates.crt ]; then
  mkdir -p "$TARGET/etc/ssl/certs"
  cp -f /etc/ssl/certs/ca-certificates.crt "$TARGET/etc/ssl/certs/ca-certificates.crt"
fi
[ -f "$OMARCHY_GPG" ] && cp -f "$OMARCHY_GPG" "$TARGET/tmp/omarchy.gpg"

mount -t proc proc "$TARGET/proc" && mounted_proc=1
mount --rbind /sys "$TARGET/sys" && mount --make-rslave "$TARGET/sys" && mounted_sys=1
mount --rbind /dev "$TARGET/dev" && mount --make-rslave "$TARGET/dev" && mounted_dev=1
mount -t tmpfs tmpfs "$TARGET/run" && mounted_run=1
if [ -n "$PACMAN_CACHE" ]; then
  mkdir -p "$PACMAN_CACHE" "$TARGET/var/cache/pacman/pkg"
  mount --bind "$PACMAN_CACHE" "$TARGET/var/cache/pacman/pkg" && mounted_cache=1
fi

run_in_root() {
  QEMU_CPU=max,pauth-impdef=on chroot "$TARGET" /usr/bin/env -i \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/bin:/bin \
    HOME=/root TERM=xterm LC_ALL=C.UTF-8 \
    ${http_proxy:+http_proxy="$http_proxy"} \
    ${https_proxy:+https_proxy="$https_proxy"} \
    ${HTTP_PROXY:+HTTP_PROXY="$HTTP_PROXY"} \
    ${HTTPS_PROXY:+HTTPS_PROXY="$HTTPS_PROXY"} \
    ${no_proxy:+no_proxy="$no_proxy"} \
    ${NO_PROXY:+NO_PROXY="$NO_PROXY"} \
    TB323FU_USER="$USERNAME" \
    TB323FU_PASS="$PASSWORD" \
    TB323FU_HOST="$HOSTNAME_NEW" \
    TB323FU_PACKAGES="$PACKAGES" \
    /bin/bash -euo pipefail -c "$1"
}

# 3. Keyrings, drop stock linux-aarch64/mkinitcpio, install Omarchy 4.6.2
run_in_root '
  pacman-key --init
  pacman-key --populate archlinuxarm
  if [ -f /tmp/omarchy.gpg ]; then
    pacman-key --add /tmp/omarchy.gpg
    for fp in $(gpg --homedir /etc/pacman.d/gnupg --with-colons --import-options show-only --import /tmp/omarchy.gpg 2>/dev/null | awk -F: "/^fpr:/{print \$10; exit}"); do
      pacman-key --lsign-key "$fp"
    done
    rm -f /tmp/omarchy.gpg
  fi
  pacman -Rdd --noconfirm linux-aarch64 mkinitcpio mkinitcpio-busybox 2>/dev/null || true
  pacman -Sy --noconfirm archlinuxarm-keyring omarchy-keyring
  pacman-key --populate archlinuxarm omarchy
  pacman -Su --noconfirm
  pacman -S --needed --noconfirm $TB323FU_PACKAGES
'

# 4. Copy device firmware & optional kernel modules (default: shared modules from boot_a)
if [ -n "$MODULES_FROM" ] && [ -d "$MODULES_FROM" ]; then
  k=$(basename "$MODULES_FROM")
  mkdir -p "$TARGET/usr/lib/modules"
  cp -a "$MODULES_FROM" "$TARGET/usr/lib/modules/"
  run_in_root "depmod '$k'"
fi

fw=$(cd "$FIRMWARE_FROM" && ls -d ath12k qcom qca novatek aw882xx_acf.bin 2>/dev/null || true)
[ -n "$fw" ] || { echo "FIRMWARE_FROM ($FIRMWARE_FROM) 中缺少 qcom/ath12k 等 TB323FU 固件" >&2; exit 1; }
mkdir -p "$TARGET/usr/lib/firmware"
(cd "$FIRMWARE_FROM" && tar cf - $fw) | tar xpf - -C "$TARGET/usr/lib/firmware"
chown -R 0:0 "$TARGET/usr/lib/firmware"

# 5. Copy per-device /etc/tb323fu configuration files when provided
mkdir -p "$TARGET/etc/tb323fu"
if [ -n "$CONFIG_FROM" ] && [ -d "$CONFIG_FROM" ]; then
  for f in bt-address android-boot.sha256 audio.conf emergency-key.conf; do
    [ -e "$CONFIG_FROM/$f" ] && cp -a "$CONFIG_FROM/$f" "$TARGET/etc/tb323fu/"
  done
fi
if [ ! -f "$TARGET/etc/tb323fu/helper.toml" ]; then
  cat > "$TARGET/etc/tb323fu/helper.toml" <<'TOML'
[ledring]
mode = "off"
charge_override = false
TOML
fi
chown -R 0:0 "$TARGET/etc/tb323fu"

# 6. Install optional hexagonrpcd (SSC sensors) from Debian rootfs or .deb files
if [ -n "$HEXAGONRPCD_FROM" ] && [ -d "$HEXAGONRPCD_FROM" ]; then
  H="$HEXAGONRPCD_FROM"
  for f in usr/bin/hexagonrpcd usr/libexec/hexagonrpc usr/lib/systemd/system/hexagonrpcd.service \
           usr/lib/systemd/system/hexagonrpcd-*.service usr/lib/udev/rules.d/60-hexagonrpcd.rules; do
    for g in "$H"/$f; do
      [ -e "$g" ] || continue
      mkdir -p "$TARGET/$(dirname "${g#$H/}")"
      cp -a "$g" "$TARGET/${g#$H/}"
    done
  done
  for l in "$H"/usr/lib/*/libhexagonrpc* "$H"/usr/lib/libhexagonrpc*; do
    [ -e "$l" ] && cp -a "$l" "$TARGET/usr/lib/"
  done
  mkdir -p "$TARGET/etc/sysusers.d"
  printf 'u fastrpc - "FastRPC (Hexagon DSP sensors)" /var/lib/fastrpc\n' > "$TARGET/etc/sysusers.d/hexagonrpcd.conf"
  run_in_root 'systemd-sysusers && systemctl enable hexagonrpcd.service'
elif [ "${#HEXAGONRPCD_DEBS[@]}" -gt 0 ]; then
  for deb in "${HEXAGONRPCD_DEBS[@]}"; do
    [ -f "$deb" ] || { echo "找不到 hexagonrpcd deb: $deb" >&2; exit 1; }
    x=$(mktemp -d)
    bsdtar -xOf "$deb" 'data.tar*' | bsdtar -xpf - -C "$x"
    [ -d "$x/usr" ] && tar -C "$x" -cf - usr | tar -C "$TARGET" -xpf - --keep-directory-symlink
    [ -d "$x/lib" ] && tar -C "$x" -cf - lib | tar -C "$TARGET" -xpf - --keep-directory-symlink
    for l in "$x"/usr/lib/aarch64-linux-gnu/libhexagonrpc*; do
      [ -e "$l" ] && cp -a "$l" "$TARGET/usr/lib/"
    done
    rm -rf "$x"
  done
  mkdir -p "$TARGET/etc/sysusers.d"
  printf 'u fastrpc - "FastRPC (Hexagon DSP sensors)" /var/lib/fastrpc\n' > "$TARGET/etc/sysusers.d/hexagonrpcd.conf"
  run_in_root 'systemd-sysusers && systemctl enable hexagonrpcd.service'
fi

# 7. Install tb323fu-platform / helper / settings (from Arch pkgs or upstream helper-v* .deb)
if [ -n "$TB323FU_PKGS" ] && [ -d "$TB323FU_PKGS" ]; then
  mkdir -p "$TARGET/tmp/tb323fu-pkgs"
  cp -a "$TB323FU_PKGS"/tb323fu-*.pkg.tar.* "$TARGET/tmp/tb323fu-pkgs/"
  run_in_root 'pacman -U --noconfirm --needed /tmp/tb323fu-pkgs/*.pkg.tar.* && rm -rf /tmp/tb323fu-pkgs'
elif [ -n "$DEBS_FROM" ] && [ -d "$DEBS_FROM" ]; then
  for d in "$DEBS_FROM"/tb323fu-*.deb; do
    [ -f "$d" ] || continue
    case "${d##*/}" in
      tb323fu-helper-gnome_*|tb323fu-libcamera_*) continue ;;
    esac
    x=$(mktemp -d)
    bsdtar -xOf "$d" 'data.tar*' | bsdtar -xpf - -C "$x"
    [ -d "$x/usr" ] && tar -C "$x" -cf - usr | tar -C "$TARGET" -xpf - --keep-directory-symlink
    [ -d "$x/etc" ] && tar -C "$x" -cf - etc | tar -C "$TARGET" -xpf - --keep-directory-symlink --skip-old-files
    rm -rf "$x"
  done
fi

# 8. Install tb323fu-omarchy-support package
cp -f "$SUPPORT_PKG" "$TARGET/tmp/$(basename "$SUPPORT_PKG")"
run_in_root "pacman -U --noconfirm /tmp/'$(basename "$SUPPORT_PKG")' && rm -f /tmp/'$(basename "$SUPPORT_PKG")'"

# 9. System locale, timezone, fstab, Omarchy zh-CN/cn provisioning, greetd autologin
echo "PARTLABEL=$ROOT_PARTLABEL / ext4 defaults,noatime 0 1" > "$TARGET/etc/fstab"
echo "$HOSTNAME_NEW" > "$TARGET/etc/hostname"
printf '127.0.0.1 localhost\n::1 localhost\n127.0.1.1 %s\n' "$HOSTNAME_NEW" > "$TARGET/etc/hosts"
mkdir -p "$TARGET/etc/omarchy"
printf 'zh-CN\n' > "$TARGET/etc/omarchy/language"
printf '%s\n' "$REGION" > "$TARGET/etc/omarchy/region"
ln -sf "/usr/share/zoneinfo/$TIMEZONE" "$TARGET/etc/localtime"

run_in_root '
  sed -i -e "s/^#en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/" -e "s/^#zh_CN.UTF-8 UTF-8/zh_CN.UTF-8 UTF-8/" /etc/locale.gen
  locale-gen
  printf "LANG=en_US.UTF-8\n" > /etc/locale.conf

  for grp in wheel video audio input render seat; do
    getent group "$grp" >/dev/null 2>&1 || groupadd -r "$grp"
  done
  id alarm >/dev/null 2>&1 && userdel -r alarm 2>/dev/null || true
  if ! id -u "$TB323FU_USER" >/dev/null 2>&1; then
    useradd -m -G wheel,video,audio,input,render,seat -s /usr/bin/fish "$TB323FU_USER"
  else
    usermod -aG wheel,video,audio,input,render,seat "$TB323FU_USER"
  fi
  printf "%%wheel ALL=(ALL:ALL) ALL\n" > /etc/sudoers.d/10-wheel
  chmod 440 /etc/sudoers.d/10-wheel
  if [ -n "$TB323FU_PASS" ]; then
    printf "%s:%s\n" "$TB323FU_USER" "$TB323FU_PASS" | chpasswd
  fi
  passwd -l root >/dev/null 2>&1 || true

  if [ -d /etc/skel ]; then
    cp -an /etc/skel/. "/home/$TB323FU_USER/" || true
  fi
  chown -R "$TB323FU_USER:$TB323FU_USER" "/home/$TB323FU_USER"

  # Run official Omarchy first-install user provisioning (zh-CN, cn mirrors, fcitx5, theme)
  if command -v omarchy-provision-user >/dev/null 2>&1; then
    su -s /bin/bash - "$TB323FU_USER" -c "OMARCHY_SETUP_CONTEXT=iso-chroot OMARCHY_PATH=/usr/share/omarchy PATH=/usr/share/omarchy/bin:/usr/local/bin:/usr/bin:/bin omarchy-provision-user --first-install"
  fi

  # Keep TB323FU IgnorePkg protection across future `omarchy refresh pacman` runs
  if [ -f /etc/skel/.config/omarchy/hooks/pre-refresh-pacman.d/10-tb323fu-ignorepkg.sh ]; then
    mkdir -p "/home/$TB323FU_USER/.config/omarchy/hooks/pre-refresh-pacman.d"
    cp -f /etc/skel/.config/omarchy/hooks/pre-refresh-pacman.d/10-tb323fu-ignorepkg.sh \
      "/home/$TB323FU_USER/.config/omarchy/hooks/pre-refresh-pacman.d/10-tb323fu-ignorepkg.sh"
    chmod 0755 "/home/$TB323FU_USER/.config/omarchy/hooks/pre-refresh-pacman.d/10-tb323fu-ignorepkg.sh"
  fi

  # Wire TB323FU tablet Hyprland Lua config non-invasively
  for hfile in /etc/skel/.config/hypr/hyprland.lua "/home/$TB323FU_USER/.config/hypr/hyprland.lua"; do
    if [ -f "$hfile" ] && ! grep -q "tb323fu-omarchy/hypr-tablet.lua" "$hfile"; then
      printf "\n-- TB323FU tablet defaults\ndofile(\"/usr/share/tb323fu-omarchy/hypr-tablet.lua\")\n" >> "$hfile"
    fi
  done

  # Copy Omarchy Quickshell tablet controls widget as a real directory (avoids symlink scan warnings)
  for pdir in /etc/skel/.config/omarchy/plugins "/home/$TB323FU_USER/.config/omarchy/plugins"; do
    mkdir -p "$pdir"
    rm -rf "$pdir/tb323fu.tablet-controls"
    cp -a /usr/share/tb323fu-omarchy/plugins/tb323fu.tablet-controls "$pdir/tb323fu.tablet-controls"
  done

  # Ensure shell.json enables tb323fu.tablet-controls and disables Omarchy idle lock trap
  for sjson in /etc/skel/.config/omarchy/shell.json "/home/$TB323FU_USER/.config/omarchy/shell.json"; do
    [ -f "$sjson" ] || continue
    python3 - "$sjson" <<PY
import json, sys
p = sys.argv[1]
data = json.load(open(p, encoding="utf-8"))
data["idle"] = {"screensaver": 0, "lock": 0}
bar = data.setdefault("bar", {}).setdefault("layout", {})
right = bar.setdefault("right", [])
if not any(isinstance(e, dict) and e.get("id") == "tb323fu.tablet-controls" for e in right):
    idx = next((i for i, e in enumerate(right) if isinstance(e, dict) and e.get("id") == "omarchy.power"), len(right))
    right.insert(idx, {"id": "tb323fu.tablet-controls"})
plugins = data.setdefault("plugins", [])
if not any(isinstance(e, dict) and e.get("id") == "tb323fu.tablet-controls" for e in plugins):
    plugins.append({"id": "tb323fu.tablet-controls"})
with open(p, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2, ensure_ascii=False)
    fh.write("\n")
PY
  done

  # Seed fcitx5 profile with English + Chinese Pinyin and PreferKeyEvent=False so
  # tb323fu-fcitx5-osk commits shifted letters/symbols cleanly under waylandim v2.
  for fdir in /etc/skel/.config/fcitx5 "/home/$TB323FU_USER/.config/fcitx5"; do
    mkdir -p "$fdir/conf"
    cat > "$fdir/profile" <<PROF
[Groups/0]
Name=Default
Default Layout=us
DefaultIM=pinyin

[Groups/0/Items/0]
Name=keyboard-us
Layout=

[Groups/0/Items/1]
Name=pinyin
Layout=

[GroupOrder]
0=Default
PROF
    printf "PreferKeyEvent=False\n" > "$fdir/conf/waylandim.conf"
  done

  # Route Google Chrome desktop launcher through tb323fu-google-chrome wrapper
  if [ -f /usr/share/applications/google-chrome.desktop ] && [ -x /usr/bin/tb323fu-google-chrome ]; then
    for appdir in /etc/skel/.local/share/applications "/home/$TB323FU_USER/.local/share/applications"; do
      mkdir -p "$appdir"
      sed "s|^Exec=/usr/bin/google-chrome-stable|Exec=/usr/bin/tb323fu-google-chrome|g" \
        /usr/share/applications/google-chrome.desktop > "$appdir/google-chrome.desktop"
      update-desktop-database "$appdir" 2>/dev/null || true
    done
  fi
  chown -R "$TB323FU_USER:$TB323FU_USER" "/home/$TB323FU_USER"

  # Passwordless tablet autologin via greetd
  if command -v omarchy-system-login >/dev/null 2>&1; then
    omarchy-system-login "$TB323FU_USER" --autologin
  fi

  # Enable core desktop + TB323FU hardware services (including safety-critical speaker protection!)
  systemctl enable \
    greetd.service seatd.service NetworkManager.service systemd-networkd.service bluetooth.service \
    chronyd.service sshd.service \
    tb323fu-gen-ids.service tb323fu-btaddr.service tb323fu-dsp.service \
    tb323fu-audio.service tb323fu-usb-port.service tb323fu-emergency-key.service \
    tb323fu-kernel-confirm.service tb323fu-zram.service tb323fu-helperd.service
  [ -f /usr/lib/systemd/system/hexagonrpcd.service ] && systemctl enable hexagonrpcd.service
  systemctl --global enable tb323fu-speaker-gain.service
  # Avoid keyboardless ext-session-lock traps on sleep/resume (user can still lock manually)
  systemctl --global mask omarchy-sleep-lock.service 2>/dev/null || true

  # Safety masks: rmtfs -s starts the modem and can reset the SoC; disable conflicting units
  systemctl mask \
    rmtfs.service tqftpserv.service bootmac-bluetooth.service \
    omarchy-shutdown-ramfs.service omarchy-provision-owner.service \
    NetworkManager-wait-online.service systemd-networkd-wait-online.service
  systemctl disable \
    systemd-timesyncd.service systemd-networkd-wait-online.service 2>/dev/null || true

  chmod 0755 /etc/pacman.d/gnupg
'

if [ "$mounted_cache" = 1 ]; then
  umount "$TARGET/var/cache/pacman/pkg"
  mounted_cache=0
fi
sed -i 's/^#CheckSpace/CheckSpace/' "$TARGET/etc/pacman.conf" || true
: > "$TARGET/etc/machine-id"
sync
echo "完成: Omarchy 4.6.2 TB323FU rootfs 已构建至 $TARGET ($(du -sh "$TARGET" 2>/dev/null | cut -f1))"
