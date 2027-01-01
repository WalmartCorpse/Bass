#!/usr/bin/env bash
# bass audio status|buffers [--json] - GoXLR detection and PipeWire buffer presets.
# shellcheck shell=bash
#
#  status   goxlr: connected | not connected (a sink named *GoXLRMini* exists in
#           `pactl list short sinks`); rate: PipeWire clock.rate (48000 if
#           unknown); buffers: low when clock.force-quantum is 128, else safe.
#           Always exits 0: an unplugged GoXLR is not an error (audio keeps
#           working on the default output, see the WirePlumber routing rules).
#  buffers  low  -> pw-metadata -n settings 0 clock.force-quantum 128
#           safe -> pw-metadata -n settings 0 clock.force-quantum 0
#                   (0 = no forced value, back to the 1024 default)
#           The setting lives in PipeWire's runtime metadata, so a reboot or a
#           PipeWire restart returns to safe. No privileges needed.
#  mic      Extra mic options, both layers opt-in (nothing runs until used):
#           list           Bass EasyEffects input presets + Bass GoXLR mic profiles
#           apply <name>   load a Bass-Mic-* EasyEffects input preset (starts
#                          EasyEffects in service mode if it is not running).
#                          Apps then pick "Easy Effects Source" as their mic.
#           off            load Bass-Mic-Off (empty input chain; an input-only
#                          name, so the output effects are left alone)
#           goxlr <name>   copy Bass mic profiles into GoXLR Utility's folder
#                          (never overwriting) and load <name> on the GoXLR's
#                          own DSP (zero CPU, zero latency).

_AUDIO_LOW_QUANTUM=128

# hear-better audio (bass audio hear ...)
# shellcheck source=packages/bass-cli/lib/audio-hear.sh
. "${BASS_LIB:-/usr/lib/bass}/audio-hear.sh"

# _audio_goxlr_connected: exit 0 if a GoXLR Mini sink is present.
_audio_goxlr_connected() {
  command -v pactl >/dev/null 2>&1 || return 1
  pactl list short sinks 2>/dev/null | grep -q 'TC-Helicon_GoXLRMini'
}

# _audio_setting <key>: print the current value from PipeWire's settings
# metadata, empty if unavailable.
_audio_setting() {
  command -v pw-metadata >/dev/null 2>&1 || return 0
  pw-metadata -n settings 2>/dev/null |
    sed -n "s/.*key:'${1//./[.]}' value:'\\([^']*\\)'.*/\\1/p" | tail -n1
  return 0
}

_audio_status() {
  local json="$1" goxlr="not connected" rate quantum buffers=safe
  _audio_goxlr_connected && goxlr="connected"
  rate="$(_audio_setting clock.rate)"
  [[ "$rate" =~ ^[0-9]+$ ]] || rate=48000
  quantum="$(_audio_setting clock.force-quantum)"
  [[ "$quantum" == "$_AUDIO_LOW_QUANTUM" ]] && buffers=low
  if ((json)); then
    bass_json goxlr "$goxlr" rate "$rate" buffers "$buffers"
  else
    echo "GoXLR: $goxlr"
    echo "Sample rate: $rate Hz"
    echo "Buffers: $buffers"
  fi
}

_audio_buffers() {
  local preset="$1" json="$2" q
  case "$preset" in
    low) q="$_AUDIO_LOW_QUANTUM" ;;
    safe) q=0 ;;
    *)
      echo "Usage: bass audio buffers low|safe" >&2
      return 2
      ;;
  esac
  command -v pw-metadata >/dev/null 2>&1 || bass_die 3 "PipeWire tools (pw-metadata) not found"
  pw-metadata -n settings 0 clock.force-quantum "$q" >/dev/null ||
    bass_die 1 "could not change the PipeWire buffer size (is PipeWire running?)"
  if ((json)); then
    bass_json buffers "$preset"
  else
    echo "Buffers: $preset"
  fi
}

# delay: less sound delay while a game runs (lib/game-audio.sh), bass.conf
# AUDIO_DELAY=low|normal. Everyday sound outside games never changes.
_audio_delay() {
  local v
  case "$1" in
    low | normal) bass_conf_set AUDIO_DELAY "$1" || bass_die 1 "could not save the setting" ;;
    status) ;;
    *)
      echo "Usage: bass audio delay low|normal|status [--json]" >&2
      return 2
      ;;
  esac
  v="$(bass_conf_choice AUDIO_DELAY low low normal)"
  if (($2)); then
    bass_json delay "$v"
  elif [[ "$v" == low ]]; then
    echo "Sound delay in games: low (from the next game start)"
  else
    echo "Sound delay in games: normal"
  fi
}

_AUDIO_EE_SYS="/usr/share/easyeffects/input"
_AUDIO_GOXLR_SYS="/usr/share/bass/goxlr/mic-profiles"

_audio_goxlr_user_dir() {
  bass_path "${XDG_DATA_HOME:-$HOME/.local/share}/goxlr-utility/mic-profiles"
}

# _audio_names <dir> <suffix>: print file stems in <dir> ending in <suffix>.
_audio_names() {
  local f
  for f in "$(bass_path "$1")"/*"$2"; do
    [[ -f "$f" ]] || continue
    f="${f##*/}"
    printf '%s\n' "${f%"$2"}"
  done
}

_audio_mic_list() {
  local json="$1" ee gx
  ee="$(_audio_names "$_AUDIO_EE_SYS" .json | grep '^Bass-Mic-' || true)"
  gx="$(_audio_names "$_AUDIO_GOXLR_SYS" .goxlrMicProfile)"
  if ((json)); then
    printf '{"easyeffects":%s,"goxlr":%s}\n' \
      "$(printf '%s\n' "$ee" | jq -R -s -c 'split("\n") | map(select(length > 0))')" \
      "$(printf '%s\n' "$gx" | jq -R -s -c 'split("\n") | map(select(length > 0))')"
  else
    echo "EasyEffects (software, apps use \"Easy Effects Source\"):"
    printf '  %s\n' "${ee//$'\n'/$'\n'  }"
    echo "GoXLR mic profiles (hardware DSP):"
    printf '  %s\n' "${gx//$'\n'/$'\n'  }"
  fi
}

# _audio_ee_load <preset>: load an EasyEffects preset, starting the service.
_audio_ee_load() {
  command -v easyeffects >/dev/null 2>&1 || bass_die 3 "EasyEffects is not installed"
  if ! pgrep -u "$(id -u)" -x easyeffects >/dev/null 2>&1; then
    nohup easyeffects --service-mode --hide-window >/dev/null 2>&1 &
    disown 2>/dev/null || true
    sleep "${BASS_EE_START_WAIT:-2}"
  fi
  easyeffects -l "$1" >/dev/null || bass_die 1 "EasyEffects could not load preset $1"
}

_audio_mic_apply() {
  local name="$1"
  [[ "$name" =~ ^Bass-Mic-[A-Za-z0-9-]+$ ]] || {
    echo "Usage: bass audio mic apply Bass-Mic-<name> (see: bass audio mic list)" >&2
    return 2
  }
  [[ -f "$(bass_path "$_AUDIO_EE_SYS/$name.json")" ]] || bass_die 2 "no such preset: $name"
  _audio_ee_load "$name"
  echo "Mic preset: $name (pick \"Easy Effects Source\" as the mic in your app)"
}

_audio_mic_goxlr() {
  local name="$1" src dst f
  [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9-]*$ ]] || {
    echo "Usage: bass audio mic goxlr <profile> (see: bass audio mic list)" >&2
    return 2
  }
  src="$(bass_path "$_AUDIO_GOXLR_SYS")"
  [[ -f "$src/$name.goxlrMicProfile" ]] || bass_die 2 "no such Bass GoXLR mic profile: $name"
  command -v goxlr-client >/dev/null 2>&1 || bass_die 3 "GoXLR Utility is not installed"
  dst="$(_audio_goxlr_user_dir)"
  mkdir -p "$dst" || bass_die 1 "cannot create $dst"
  for f in "$src"/*.goxlrMicProfile; do
    [[ -e "$dst/${f##*/}" ]] || cp -- "$f" "$dst/"
  done
  goxlr-client profiles microphone load "$name" >/dev/null 2>&1 ||
    bass_die 3 "GoXLR not reachable (is it plugged in and GoXLR Utility running?)"
  echo "GoXLR mic profile: $name"
}

_audio_mic() {
  local json="$1"
  shift
  case "${1:-}" in
    list) _audio_mic_list "$json" ;;
    apply) _audio_mic_apply "${2:-}" ;;
    off)
      _audio_ee_load Bass-Mic-Off
      echo "Mic preset: off (Bass-Mic-Off)"
      ;;
    goxlr) _audio_mic_goxlr "${2:-}" ;;
    *)
      echo "Usage: bass audio mic list [--json] | apply <preset> | off | goxlr <profile>" >&2
      return 2
      ;;
  esac
}

bass_audio_main() {
  local json=0 a
  local -a args=()
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) args+=("$a") ;;
    esac
  done
  case "${args[0]:-}" in
    status) _audio_status "$json" ;;
    buffers) _audio_buffers "${args[1]:-}" "$json" ;;
    mic) _audio_mic "$json" "${args[@]:1}" ;;
    hear) _audio_hear "$json" "${args[@]:1}" ;;
    delay) _audio_delay "${args[1]:-}" "$json" ;;
    *)
      echo "Usage: bass audio status [--json] | buffers low|safe | mic ... | hear on|off|status | delay low|normal|status" >&2
      return 2
      ;;
  esac
}
