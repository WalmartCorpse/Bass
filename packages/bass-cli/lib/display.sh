#!/usr/bin/env bash
# bass display status|best|cap [--json] - get the most out of the screens.
# shellcheck shell=bash
#
#  status  each screen: resolution, refresh rate, adaptive sync (VRR), primary,
#          scale and colour range, with plain-words fixes (libexec/bass-display)
#  best    native resolution at the highest refresh rate, adaptive sync on
#          automatic, ultrawide as the primary screen: one kscreen-doctor call
#          (same as System Settings > Display; change it back there any time)
#  cap     the FPS cap game profiles use with FPS_CAP=auto (refresh - 3)
# Runs as the user in the Plasma session; nothing stays running.

_display_helper() { "${BASS_DISPLAY_HELPER:-/usr/lib/bass/bass-display}" "$@"; }

# _display_json: kscreen-doctor -j, or exit 3 when there is no desktop.
_display_json() {
  local j
  command -v kscreen-doctor >/dev/null 2>&1 || bass_die 3 "bass display: kscreen-doctor not found (needs the Plasma desktop)"
  j="$(kscreen-doctor -j 2>/dev/null)" && [[ -n "$j" ]] ||
    bass_die 3 "bass display: cannot read the screens (run this inside the desktop session)"
  printf '%s\n' "$j"
}

_display_best() {
  local j args=()
  j="$(_display_json)" || exit $?
  mapfile -t args < <(_display_helper plan <<<"$j")
  if ((${#args[@]} == 0)); then
    echo "Screens are already at their best settings."
    return 0
  fi
  kscreen-doctor "${args[@]}" >/dev/null 2>&1 || bass_die 1 "bass display: could not change the screens (kscreen-doctor ${args[*]})"
  echo "Changed: ${args[*]}"
  j="$(_display_json)" || exit $?
  _display_helper status <<<"$j"
}

bass_display_main() {
  local json=0 action="" a j
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) [[ -z "$action" ]] && action="$a" ;;
    esac
  done
  case "$action" in
    status)
      j="$(_display_json)" || exit $?
      if ((json)); then _display_helper status --json <<<"$j"; else _display_helper status <<<"$j"; fi
      ;;
    best) _display_best ;;
    cap)
      j="$(_display_json)" || exit $?
      _display_helper cap <<<"$j"
      ;;
    *) echo "Usage: bass display status|best|cap [--json]" >&2; return 2 ;;
  esac
}
