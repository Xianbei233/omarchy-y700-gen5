#!/bin/sh
# SPDX-License-Identifier: MIT
# Adapted from omamobile/omamobile (omamobile.quicksettings/tile-state.sh) for TB323FU.
# Read-only pass printing key=value lines for TilesModel.parseProbe.

t() { timeout 3 "$@" 2>/dev/null; }
have() { command -v "$1" >/dev/null 2>&1; }

# airplane
if have rfkill; then
  t rfkill -rn -o TYPE,SOFT | awk '
    $1 == "wlan" || $1 == "bluetooth" || $1 == "wwan" { n++; if ($2 == "blocked") b++ }
    END { print "airplane=" (n == 0 ? "none" : (b == n ? "on" : "off")) }'
else
  echo "airplane=none"
fi

# hotspot
if have nmcli; then
  if t nmcli -t -f NAME connection show --active | grep -cx Hotspot >/dev/null; then
    echo "hotspot=on"
  else
    echo "hotspot=off"
  fi
else
  echo "hotspot=none"
fi

# powerprofile (prefer powerprofilesctl, fall back to tb323fu-ctl Gpu.Profile)
profile=$(have powerprofilesctl && t powerprofilesctl get)
if [ -n "$profile" ]; then
  echo "powerprofile=$profile"
fi

# theme
if have omarchy-theme-color; then
  echo "theme_mode=$(t omarchy-theme-color mode)"
fi
name_file="$HOME/.local/state/omarchy/current/theme.name"
[ -r "$name_file" ] && echo "theme_name=$(head -n1 "$name_file")"

# nightlight
if have hyprsunset && have omarchy-toggle-nightlight; then
  case $(t omarchy-toggle-nightlight --status) in
    *'"enabled":true'*) echo "nightlight=on" ;;
    *) echo "nightlight=off" ;;
  esac
else
  echo "nightlight=none"
fi

# stayawake
if [ -e "$HOME/.local/state/omarchy/indicators/stay-awake" ]; then
  echo "stayawake=on"
else
  echo "stayawake=off"
fi

# trackpad overlay
if pgrep -f 'tb323fu-omarchy/trackpad/shell.qml' >/dev/null 2>&1; then
  echo "trackpad=on"
else
  echo "trackpad=off"
fi

# camera (WirePlumber libcamera monitor; off by default to save ~300-440 mW)
if have tb323fu-camera-toggle; then
  cam_st=$(t tb323fu-camera-toggle status)
  case "$cam_st" in
    on|off) echo "camera=$cam_st" ;;
    *) echo "camera=on" ;;
  esac
else
  cam_conf="${XDG_CONFIG_HOME:-$HOME/.config}/wireplumber/wireplumber.conf.d/90-tb323fu-disable-libcamera.conf"
  if [ -f "$cam_conf" ] && grep -Eq 'monitor\.libcamera[[:space:]]*=[[:space:]]*disabled' "$cam_conf"; then
    echo "camera=off"
  else
    echo "camera=on"
  fi
fi

# TB323FU helperd status (torch, bypass charging, optional powerprofile fallback)
if have tb323fu-ctl && have python3; then
  HAS_PP="${profile:+1}" t tb323fu-ctl --json status | python3 -I -c '
import json, os, sys
try:
    data = json.load(sys.stdin)
except Exception:
    print("torch=none")
    print("bypass=none")
    if not os.environ.get("HAS_PP"):
        print("powerprofile=none")
    sys.exit(0)
torch = (data.get("Torch") or {}).get("On")
bypass = (data.get("Battery") or {}).get("Bypass")
print("torch=" + ("on" if torch is True else "off" if torch is False else "none"))
print("bypass=" + ("on" if bypass is True else "off" if bypass is False else "none"))
if not os.environ.get("HAS_PP"):
    gpu_profile = str((data.get("Gpu") or {}).get("Profile") or "").strip()
    print("powerprofile=" + (gpu_profile if gpu_profile else "none"))
'
else
  echo "torch=none"
  echo "bypass=none"
  if [ -z "$profile" ]; then
    echo "powerprofile=none"
  fi
fi

# refresh_hz of internal panel
if have hyprctl && have python3; then
  t hyprctl -j monitors | python3 -I -c '
import json, sys
try:
    mons = json.load(sys.stdin)
except Exception:
    print("refresh_hz=none")
    sys.exit(0)
chosen = None
for m in mons:
    if str(m.get("name", "")).startswith(("DSI-", "eDP-", "LVDS-")):
        chosen = m
        break
if chosen is None and mons:
    chosen = mons[0]
hz = (chosen or {}).get("refreshRate")
if isinstance(hz, (int, float)) and hz > 0:
    print(f"refresh_hz={int(round(hz))}")
else:
    print("refresh_hz=none")
'
else
  echo "refresh_hz=none"
fi
