#!/bin/sh
# SPDX-License-Identifier: MIT
# Adapted from omamobile/omamobile (omamobile.quicksettings/tile-action.sh) for TB323FU.
# tile-action.sh TILE on|off
set -u

state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/tb323fu"
tile=${1:-}
want=${2:-}
case $want in on | off) ;; *) echo "usage: tile-action.sh TILE on|off" >&2; exit 2 ;; esac

case $tile in
  airplane)
    restore="$state_dir/airplane-restore"
    if [ "$want" = on ]; then
      mkdir -p "$state_dir"
      rfkill -rn -o TYPE,SOFT | awk '($1 == "wlan" || $1 == "bluetooth" || $1 == "wwan") && $2 == "unblocked" { print $1 }' \
        | sort -u >"$restore"
      for type in wlan bluetooth wwan; do rfkill block "$type" 2>/dev/null; done
    else
      types=$(cat "$restore" 2>/dev/null)
      [ -n "$types" ] || types="wlan bluetooth"
      for type in $types; do rfkill unblock "$type" 2>/dev/null; done
      rm -f "$restore"
    fi
    exit 0
    ;;
  hotspot)
    if [ "$want" = on ]; then
      nmcli radio wifi on
      exec nmcli device wifi hotspot con-name Hotspot
    else
      exec nmcli connection down Hotspot
    fi
    ;;
  battery-saver)
    if command -v powerprofilesctl >/dev/null 2>&1 && powerprofilesctl get >/dev/null 2>&1; then
      if [ "$want" = on ]; then
        exec omarchy-powerprofiles-set autodetect power-saver
      else
        exec omarchy-powerprofiles-set autodetect balanced
      fi
    elif command -v tb323fu-ctl >/dev/null 2>&1; then
      if [ "$want" = on ]; then
        exec tb323fu-ctl gpu profile power-saver
      else
        exec tb323fu-ctl gpu profile balanced
      fi
    fi
    exit 1
    ;;
  dark-theme)
    mkdir -p "$state_dir"
    current=$(head -n1 "$HOME/.local/state/omarchy/current/theme.name" 2>/dev/null)
    mode=$(omarchy-theme-color mode 2>/dev/null)
    [ -n "$current" ] && [ -n "$mode" ] && printf '%s\n' "$current" >"$state_dir/theme-$mode"
    if [ "$want" = on ]; then
      target=$(head -n1 "$state_dir/theme-dark" 2>/dev/null)
      [ -n "$target" ] || target=tokyo-night
    else
      target=$(head -n1 "$state_dir/theme-light" 2>/dev/null)
      [ -n "$target" ] || target=catppuccin-latte
    fi
    [ "$target" = "$current" ] && exit 0
    exec omarchy-theme-set "$target"
    ;;
  night-light)
    on=$(omarchy-toggle-nightlight --status 2>/dev/null | grep -c '"enabled":true')
    if { [ "$want" = on ] && [ "$on" = 0 ]; } || { [ "$want" = off ] && [ "$on" != 0 ]; }; then
      exec omarchy-toggle-nightlight
    fi
    exit 0
    ;;
  stay-awake)
    if [ "$want" = on ]; then exec omarchy-toggle-idle stay-awake; else exec omarchy-toggle-idle allow-idle; fi
    ;;
  torch)
    exec tb323fu-ctl torch "$want"
    ;;
  bypass-charge)
    exec tb323fu-ctl bypass "$want"
    ;;
  trackpad)
    is_on=off
    pgrep -f 'tb323fu-omarchy/trackpad/shell.qml' >/dev/null 2>&1 && is_on=on
    if [ "$want" != "$is_on" ]; then
      exec /usr/bin/tb323fu-trackpad-toggle
    fi
    exit 0
    ;;
  refresh-rate)
    exec /usr/bin/tb323fu-refresh-cycle
    ;;
  camera)
    exec /usr/bin/tb323fu-camera-toggle "$want"
    ;;
  *)
    echo "tile-action.sh: unknown tile $tile" >&2
    exit 2
    ;;
esac
