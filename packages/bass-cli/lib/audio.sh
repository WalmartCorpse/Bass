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

_AUDIO_LOW_QUANTUM=128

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
    *)
      echo "Usage: bass audio status [--json] | buffers low|safe" >&2
      return 2
      ;;
  esac
}
