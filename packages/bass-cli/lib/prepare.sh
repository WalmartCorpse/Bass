#!/usr/bin/env bash
# bass prepare <appid> | stop | status <appid> [--json] - build a game's
# shaders ahead of time, so the first match stutters less.
# shellcheck shell=bash
#
# The work and the reasons: libexec/bass-prepare. It runs as the user unit
# bass-prepare (one game at a time), goes on when the window that started it
# closes, and stops by itself when a game starts. State per game:
# ~/.local/state/bass/prepare/<appid>.json.
# bass_prepare_env <appid> (for bin/bass-game): let the game load the result.

# shellcheck disable=SC1091
declare -F bass_game_load >/dev/null || . "${BASS_LIB:-/usr/lib/bass}/game.sh" || return 1
# shellcheck disable=SC1091
declare -F bass_game_running >/dev/null || . "${BASS_LIB:-/usr/lib/bass}/game-run.sh" || return 1

_PREPARE_UNIT=bass-prepare

_prepare_tool() { python3 -I "${BASS_PREPARE:-/usr/lib/bass/bass-prepare}" "$@"; }
_prepare_state() { bass_path "${XDG_STATE_HOME:-$HOME/.local/state}/bass/prepare/$1.json"; }

# _prepare_cache <appid>: steamapps/shadercache/<appid> of the library that
# holds the game; 1 if it is not installed.
_prepare_cache() {
  local lib
  while IFS= read -r lib; do
    [[ -f "$lib/appmanifest_$1.acf" ]] && { printf '%s/shadercache/%s\n' "$lib" "$1"; return 0; }
  done < <(_game_libraries)
  return 1
}

# bass_prepare_env <appid>: only for a game with a finished result, and only
# when Steam or the owner did not point the driver somewhere else. The driver
# ignores a list entry whose file does not exist or does not fit.
bass_prepare_env() {
  local c
  c="$(_prepare_cache "$1")" || return 0
  compgen -G "$c/nvidiav1/GLCache/*/*/bass_prepared.bin" >/dev/null || return 0
  [[ -z "${__GL_SHADER_DISK_CACHE_PATH:-}" || "$__GL_SHADER_DISK_CACHE_PATH" -ef "$c/nvidiav1" ]] || return 0
  export __GL_SHADER_DISK_CACHE_PATH="$c/nvidiav1"
  export __GL_SHADER_DISK_CACHE_READ_ONLY_APP_NAME="${__GL_SHADER_DISK_CACHE_READ_ONLY_APP_NAME:-steam_shader_cache;steamapp_merged_shader_cache};bass_prepared"
}

_prepare_running() { systemctl --user is-active --quiet "$_PREPARE_UNIT.service" 2>/dev/null; }

_prepare_start() {
  local id="$1" c root name
  c="$(_prepare_cache "$id")" || bass_die 1 "game $id is not installed."
  name="$(_game_name "$id")"
  bass_game_running && bass_die 1 "a game is running. Prepare works while nobody plays."
  [[ -e "$(bass_path /var/lib/bass/oc/active)" ]] && bass_die 1 "automatic overclocking is still testing this PC. Wait, or stop it: bass oc stop"
  _prepare_running && bass_die 1 "Bass is already preparing a game. Wait, or stop it: bass prepare stop"
  root="$(bass_path "$(_game_steam_root)")"
  systemd-run --user --quiet --collect --unit="$_PREPARE_UNIT" --slice=bass.slice -p Nice=10 -- \
    python3 -I "${BASS_PREPARE:-/usr/lib/bass/bass-prepare}" --steam "$root" --cache "$c" \
    --state "$(_prepare_state "$id")" --run-dir "$(bass_run_dir)" ||
    bass_die 1 "could not start it"
  echo "Preparing ${name:-game $id}. It goes on in the background; see bass prepare status $id"
}

# _prepare_status_json <appid>: state none|running|ready|stale|failed|stopped.
_prepare_status_json() {
  local f c s=none run=false
  f="$(_prepare_state "$1")"
  _prepare_running && run=true
  if c="$(_prepare_cache "$1")"; then
    s="$(_prepare_tool --check --cache "$c" --state "$f" 2>/dev/null)" || s=none
  fi
  jq -n --arg check "$s" --argjson run "$run" --slurpfile d <(cat "$f" 2>/dev/null) '
    ($d[0] // {state: "none"}) as $d |
    (if $d.state == "running" then (if $run then "running" else "stopped" end)
     elif $d.state == "ready" then (if $check == "none" then "none" else $check end)
     else $d.state end) as $s |
    (if ($d.total // 0) > 0 then (100 * ($d.done // 0) / $d.total | floor) else 0 end) as $pct |
    {state: $s, percent: $pct, text:
      (if $s == "running" then "Building shaders: \($pct) %"
       elif $s == "stale" then "There are new shaders to build (after an update, or more plays)."
       elif $s == "stopped" and $d.state == "running" then "Stopped."
       elif $s == "none" and $d.state == "ready" then "Not prepared."
       else ($d.text // "Not prepared.") end)}'
}

bass_prepare_main() {
  local json=0 a st
  local -a args=()
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) args+=("$a") ;;
    esac
  done
  case "${args[0]:-}" in
    stop)
      systemctl --user stop "$_PREPARE_UNIT.service" 2>/dev/null
      echo "Stopped."
      ;;
    status)
      _game_valid_id "${args[1]:-}" || { echo "Usage: bass prepare status <appid> [--json]" >&2; return 2; }
      st="$(_prepare_status_json "$((10#${args[1]}))")" || bass_die 1 "could not read the state"
      if ((json)); then jq -c . <<<"$st"; else jq -r .text <<<"$st"; fi
      ;;
    *)
      if _game_valid_id "${args[0]:-}" && ((${#args[@]} == 1)); then
        _prepare_start "$((10#${args[0]}))"
        return
      fi
      echo "Usage: bass prepare <appid> | stop | status <appid> [--json]   (app ids: bass game list)" >&2
      return 2
      ;;
  esac
}
