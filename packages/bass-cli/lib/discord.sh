#!/usr/bin/env bash
# bass discord status|on|off [--json] - Discord game status ("Playing X").
# shellcheck shell=bash
#
# Vesktop has Discord's rich-presence bridge (arRPC) built in. With it on,
# Vesktop watches running processes and tells Discord which known game runs,
# Proton/Wine games included (it matches the game's .exe name). It runs inside
# Vesktop: no extra service. The switch is the "arRPC" key in
# ~/.config/vesktop/settings.json (Vesktop's "Rich Presence" setting; its
# first-start screen also asks).
#
# Vesktop keeps its settings in memory and writes them back on exit, so this
# refuses to change the file while Vesktop runs. A settings file that is not
# valid JSON is never touched.

# Discord's screen share cannot use NVENC on Linux (Dec 2026); this is the
# honest answer shown in Extras. Whether Vesktop stores a screen-share quality
# setting could not be confirmed from its source, so there is no
# "stream-defaults" command (see the Bass 1.4 Task 11 commit).
_DISCORD_NVENC_TEXT="Discord screen share can't use the graphics card on Linux yet. Bass lets the stream drop frames before your game does. Tip: 720p 30 fps (1080p 30 fps with Nitro). For real streaming use OBS (Extras)."

_discord_settings() {
  bass_path "${XDG_CONFIG_HOME:-$HOME/.config}/vesktop/settings.json"
}

_discord_rpc_on() {
  local f
  f="$(_discord_settings)"
  [[ -f "$f" ]] && jq -e '.arRPC == true' "$f" >/dev/null 2>&1
}

_discord_set() {
  local want="$1" f tmp
  f="$(_discord_settings)"
  if pgrep -u "$(id -u)" -x vesktop >/dev/null 2>&1; then
    bass_die 1 "Vesktop is running. Quit it (tray icon > Quit) and try again, or switch Rich Presence in Vesktop's settings."
  fi
  mkdir -p "${f%/*}" || bass_die 1 "cannot create ${f%/*}"
  if [[ -f "$f" ]]; then
    jq -e 'type == "object"' "$f" >/dev/null 2>&1 ||
      bass_die 1 "$f is not valid JSON; not touching it"
  else
    echo '{}' >"$f"
  fi
  tmp="$(mktemp "$f.XXXXXX")" || bass_die 1 "cannot write next to $f"
  if jq --argjson v "$want" '.arRPC = $v' "$f" >"$tmp" && mv -f "$tmp" "$f"; then
    echo "Discord game status: $([[ "$want" == true ]] && echo on || echo off)"
  else
    rm -f "$tmp"
    bass_die 1 "could not update $f"
  fi
}

bass_discord_main() {
  local action="" json=0 a rpc=false
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) [[ -z "$action" ]] && action="$a" ;;
    esac
  done
  case "$action" in
    on) _discord_set true ;;
    off) _discord_set false ;;
    status)
      _discord_rpc_on && rpc=true
      if ((json)); then
        bass_json rpc "$rpc" nvenc false nvenc_text:str "$_DISCORD_NVENC_TEXT"
      else
        echo "Discord game status: $([[ "$rpc" == true ]] && echo on || echo off)"
        echo "$_DISCORD_NVENC_TEXT"
      fi
      ;;
    *)
      echo "Usage: bass discord status [--json] | on | off" >&2
      return 2
      ;;
  esac
}
