#!/usr/bin/env bash
# bass fastest on|off|status|restore-session [--json] - the screen and desktop
# half of Fastest mode (lowest input lag, for shooters).
# shellcheck shell=bash
#
# bin/bass-game runs `on` before a game whose profile wants Fastest mode
# (FASTEST, see lib/game.sh) and `off` after the last such game; it also sets
# the game's own half (no V-Sync, at most one queued frame) as environment.
#
#  on    - game screen to the highest refresh rate it has at its current
#          resolution, if it runs lower (KDE can start a 200 Hz screen at 60).
#          It stays there afterwards: it is the right setting anyway.
#        - tearing allowed for fullscreen games: KWin's AllowTearing (kwinrc,
#          Compositing). KWin's default is already on, so this only changes
#          anything when it was switched off in System Settings; then the old
#          value is remembered in ~/.local/state/bass/fastest-tearing-prev.
#          KWin still only tears for a fullscreen game that asks for it, and
#          keeps adaptive sync inside the screen's range.
#  off   - puts that tearing switch back (nothing to do without the file)
#  restore-session - the same at login, after a crash or power cut
#
# Animations are Bass Boost's job (lib/boost.sh). Every step is skipped with a
# note if its tool is missing: a game must start regardless.

_fastest_note() { echo "bass fastest: $*" >&2; }
_fastest_prev() { bass_path "${XDG_STATE_HOME:-$HOME/.local/state}/bass/fastest-tearing-prev"; }
_fastest_helper() { "${BASS_DISPLAY_HELPER:-/usr/lib/bass/bass-display}" "$@"; }

# _fastest_screen: the game screen to its highest refresh rate.
_fastest_screen() {
  local j args=()
  if ! command -v kscreen-doctor >/dev/null 2>&1 || ! j="$(kscreen-doctor -j 2>/dev/null)" || [[ -z "$j" ]]; then
    _fastest_note "cannot read the screens, leaving the refresh rate as it is"
    return 0
  fi
  mapfile -t args < <(_fastest_helper fastest <<<"$j" 2>/dev/null)
  ((${#args[@]})) || return 0
  kscreen-doctor "${args[@]}" >/dev/null 2>&1 || _fastest_note "could not raise the refresh rate (${args[*]})"
  return 0
}

# _fastest_tearing_value: KWin's AllowTearing as written in kwinrc ("" = default, on).
_fastest_tearing_value() {
  command -v kreadconfig6 >/dev/null 2>&1 || return 0
  kreadconfig6 --file kwinrc --group Compositing --key AllowTearing 2>/dev/null
}

# _fastest_tearing_allowed: 0 unless the switch is off (KConfig's false words).
_fastest_tearing_allowed() {
  local v
  v="$(_fastest_tearing_value)"
  [[ ! "${v,,}" =~ ^(false|0|no|off)$ ]]
}

_fastest_tearing_set() {
  kwriteconfig6 --file kwinrc --group Compositing --key AllowTearing "$1" || return 1
  if command -v qdbus6 >/dev/null 2>&1; then
    qdbus6 org.kde.KWin /KWin reconfigure >/dev/null 2>&1 || true
  fi
}

_fastest_on() {
  local pf
  _fastest_screen
  if ! _fastest_tearing_allowed; then
    pf="$(_fastest_prev)"
    if ! command -v kwriteconfig6 >/dev/null 2>&1; then
      _fastest_note "kwriteconfig6 not found, leaving tearing off"
    elif mkdir -p "${pf%/*}" && echo false >"$pf"; then # remembered first, then changed
      _fastest_tearing_set true || { rm -f "$pf"; _fastest_note "could not allow tearing"; }
    fi
  fi
  echo "Fastest mode: on"
}

_fastest_off() {
  local pf
  pf="$(_fastest_prev)"
  if [[ -f "$pf" ]]; then
    _fastest_tearing_set false || bass_die 1 "bass fastest: could not switch tearing back off"
    rm -f "$pf"
  fi
}

_fastest_status() {
  local json="$1" tearing=false hz=0 best=0 j out
  _fastest_tearing_allowed && tearing=true
  if j="$(kscreen-doctor -j 2>/dev/null)" && out="$(_fastest_helper hz <<<"$j" 2>/dev/null)"; then
    read -r hz best <<<"$out"
  fi
  if ((json)); then
    printf '{"hz":%d,"best_hz":%d,"tearing":%s}\n' "$hz" "$best" "$tearing"
    return 0
  fi
  if ((hz)); then echo "Game screen: $hz Hz (highest: $best Hz)"; else echo "Game screen: unknown"; fi
  if [[ "$tearing" == true ]]; then echo "Tearing for fullscreen games: allowed"; else
    echo "Tearing for fullscreen games: off (Fastest mode allows it while a game runs)"
  fi
}

bass_fastest_main() {
  local json=0 action="" a
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) [[ -z "$action" ]] && action="$a" ;;
    esac
  done
  case "$action" in
    on) _fastest_on ;;
    off) _fastest_off && echo "Fastest mode: off" ;;
    restore-session) _fastest_off ;;
    status) _fastest_status "$json" ;;
    *) echo "Usage: bass fastest on|off|status|restore-session [--json]" >&2; return 2 ;;
  esac
}
