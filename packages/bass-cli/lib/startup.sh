#!/usr/bin/env bash
# bass startup list [--json] | on <app> | off <app> - apps that start at login.
# shellcheck shell=bash
#
# Spec "Startup the owner's way", kept small: Bass starts only GoXLR Utility
# by default (the GoXLR needs its daemon to restore the profile). Steam,
# Vesktop and EasyEffects are one command (or one Control Center click) away,
# each started minimized:
#   steam        steam -silent                          (tray only)
#   vesktop      vesktop --start-minimized              (tray only)
#   easyeffects  easyeffects --service-mode --hide-window (loads its presets)
#   goxlr        goxlr-daemon (system entry /etc/xdg/autostart/goxlr-utility.desktop)
# on/off write or remove ~/.config/autostart/bass-<app>.desktop. GoXLR is
# switched off with a user copy of its entry that has Hidden=true (the XDG way
# to turn off a system autostart entry) and back on by removing that copy.
# KDE's own "Autostart" settings page shows and edits the same files.

BASS_STARTUP_APPS=(steam vesktop easyeffects goxlr)

_startup_dir() {
  bass_path "${XDG_CONFIG_HOME:-$HOME/.config}/autostart"
}

# _startup_exec <app>: command line for a Bass entry.
_startup_exec() {
  case "$1" in
    steam) echo "steam -silent" ;;
    vesktop) echo "vesktop --start-minimized" ;;
    easyeffects) echo "easyeffects --service-mode --hide-window" ;;
  esac
}

_startup_name() {
  case "$1" in
    steam) echo Steam ;;
    vesktop) echo "Discord (Vesktop)" ;;
    easyeffects) echo EasyEffects ;;
    goxlr) echo "GoXLR Utility" ;;
  esac
}

_startup_is_on() {
  local d
  d="$(_startup_dir)"
  if [[ "$1" == goxlr ]]; then
    ! grep -qx 'Hidden=true' "$d/goxlr-utility.desktop" 2>/dev/null
  else
    [[ -f "$d/bass-$1.desktop" ]]
  fi
}

_startup_known() {
  local a
  for a in "${BASS_STARTUP_APPS[@]}"; do
    [[ "$a" == "$1" ]] && return 0
  done
  return 1
}

_startup_set() {
  local app="$1" on="$2" d
  _startup_known "$app" || {
    echo "bass startup: unknown app '$app' (one of: ${BASS_STARTUP_APPS[*]})" >&2
    return 2
  }
  d="$(_startup_dir)"
  mkdir -p "$d" || bass_die 1 "cannot create $d"
  if [[ "$app" == goxlr ]]; then
    if ((on)); then
      rm -f "$d/goxlr-utility.desktop"
    else
      printf '[Desktop Entry]\nType=Application\nName=GoXLR Utility\nExec=goxlr-daemon\nHidden=true\n' \
        >"$d/goxlr-utility.desktop"
    fi
  elif ((on)); then
    printf '[Desktop Entry]\nType=Application\nName=%s\nComment=Started by Bass at login (bass startup off %s)\nExec=%s\nTerminal=false\nX-KDE-autostart-after=panel\n' \
      "$(_startup_name "$app")" "$app" "$(_startup_exec "$app")" >"$d/bass-$app.desktop"
  else
    rm -f "$d/bass-$app.desktop"
  fi
  echo "$(_startup_name "$app") at login: $( ((on)) && echo on || echo off)"
}

_startup_list() {
  local json="$1" a out="" on
  for a in "${BASS_STARTUP_APPS[@]}"; do
    on=false
    _startup_is_on "$a" && on=true
    if ((json)); then
      out+="${out:+,}{\"name\":\"$a\",\"label\":$(jq -Rn --arg l "$(_startup_name "$a")" '$l'),\"on\":$on}"
    else
      printf '%-12s %s\n' "$a" "$([[ "$on" == true ]] && echo on || echo off)"
    fi
  done
  ((json)) && printf '{"apps":[%s]}\n' "$out"
  return 0
}

bass_startup_main() {
  local json=0 a
  local -a args=()
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) args+=("$a") ;;
    esac
  done
  case "${args[0]:-}" in
    list) _startup_list "$json" ;;
    on) _startup_set "${args[1]:-}" 1 ;;
    off) _startup_set "${args[1]:-}" 0 ;;
    *)
      echo "Usage: bass startup list [--json] | on <app> | off <app>   (apps: ${BASS_STARTUP_APPS[*]})" >&2
      return 2
      ;;
  esac
}
