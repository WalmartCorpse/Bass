#!/usr/bin/env bash
# The stutter detective's watcher, bass-game's side (sourced by bin/bass-game
# and lib/game.sh). The watcher itself is libexec/bass-detective.
# shellcheck shell=bash
#
# It runs while a measured game runs: a bench or tune session, or a game whose
# profile has STUTTER=1 (that also logs the whole session with MangoHud, see
# bass_stutter_mangohud_opts). bass-game makes the session folder
# (bass_detective_begin, recorded as DETECTIVE in the run record) and starts
# the helper unit `bass-game --helper detective <pid> 0`, which runs
# bass_helper_detective: the teardown stops it with the game, and it also ends
# by itself once bass-game's pid is gone. It never reads game memory and never
# touches the game.
#
# Storage: ~/.local/state/bass/detective/<appid>/<YYYYmmdd-HHMMSS>-<pid>/
# holds `session` (APPID= PID= START=) and the ring segments ring.0 and ring.1
# (bass-detective). The newest 10 sessions per game are kept. STUTTER=1 logs
# go to ~/.local/share/bass/stutter/<appid>/ (the newest 10 per game kept).
# Overhead knob: DETECTIVE_PROC_EVERY=1..4 in bass.conf (default 2: the
# process scan every 2nd sample, the cache scan every 2 s).

# bass_detective_path: the watcher program. BASS_DETECTIVE overrides it;
# installed beside the libraries; from the source tree ../libexec/ next to lib/.
bass_detective_path() {
  if [[ -n "${BASS_DETECTIVE:-}" ]]; then
    printf '%s\n' "$BASS_DETECTIVE"
  elif [[ -f "$BASS_LIB/bass-detective" ]]; then
    printf '%s\n' "$BASS_LIB/bass-detective"
  else
    printf '%s\n' "$BASS_LIB/../libexec/bass-detective"
  fi
}

# bass_detective_dir <appid>: the game's detective sessions folder.
bass_detective_dir() {
  bass_path "${XDG_STATE_HOME:-$HOME/.local/state}/bass/detective/$1"
}

# _detective_id <appid>: the app id without leading zeros; 2 for anything but
# a Steam app id (0, a non-Steam shortcut, is never watched).
_detective_id() {
  [[ "${1:-}" =~ ^[0-9]{1,10}$ ]] && ((10#$1 > 0)) || return 2
  printf '%s\n' "$((10#$1))"
}

# bass_detective_begin <pid> <appid>: keep the newest 9 sessions of the game,
# make this run's session folder with its `session` file and record it as
# DETECTIVE. 1 if that cannot be done.
bass_detective_begin() {
  local pid="$1" id d start s
  [[ "$pid" =~ ^[0-9]+$ ]] || return 2
  id="$(_detective_id "${2:-}")" || return 2
  d="$(bass_detective_dir "$id")"
  # by the name's stamp: a session's folder time changes when ring.1 is made
  bass_keep_newest --by-name 9 "$d" '^[0-9]{8}-[0-9]{6}-[0-9]+$'
  start="$(date +%s)"
  s="$d/$(bass_run_stamp "$start" "$pid")" || return 1
  mkdir -p "$s" 2>/dev/null || return 1
  printf '%s\n' "APPID=$id" "PID=$pid" "START=$start" 2>/dev/null >"$s/session" || return 1
  bass_run_record "$pid" "DETECTIVE=$s"
}

# _detective_proc_every: DETECTIVE_PROC_EVERY from bass.conf if 1-4, else 2.
_detective_proc_every() {
  local v
  v="$(bass_conf_get DETECTIVE_PROC_EVERY | tail -n1)"
  if [[ "$v" =~ ^[1-4]$ ]]; then
    printf '%s\n' "$v"
  else
    echo 2
  fi
}

# bass_helper_detective <pid>: the helper unit's body. Runs the watcher on the
# recorded session folder with the game's shader cache folders: NVIDIA's own
# cache, Steam's per-game NVIDIA cache in every library, and Bass's vkd3d
# cache (bin/bass-game). 1 without a recorded session.
bass_helper_detective() {
  local pid="$1" id dir lib
  local -a args=()
  id="$(bass_run_get "$pid" APPID)" && id="$(_detective_id "$id")" || return 1
  dir="$(bass_run_get "$pid" DETECTIVE)" && [[ -n "$dir" ]] || return 1
  args=(--pid "$pid" --out "$dir" --nv "$(bass_path "${XDG_CACHE_HOME:-$HOME/.cache}/nvidia")")
  while IFS= read -r lib; do
    [[ -n "$lib" ]] && args+=(--nv "$lib/shadercache/$id/nvidiav1")
  done < <(_game_libraries)
  args+=(--vk "$(bass_path "$HOME/.cache/bass/vkd3d/$id")" --proc-every "$(_detective_proc_every)")
  exec python3 -I "$(bass_detective_path)" "${args[@]}"
}

# bass_stutter_mangohud_opts <appid>: make the game's stutter log folder, keep
# its newest 9 logs (and their summaries) and print the MangoHud options for a
# log of the whole session. 1 if the folder cannot be made.
bass_stutter_mangohud_opts() {
  local id out d f
  id="$(_detective_id "${1:-}")" || return 2
  out="${XDG_DATA_HOME:-$HOME/.local/share}/bass/stutter/$id"
  # a comma would split MangoHud's option list
  [[ "$out" != *,* ]] || return 1
  d="$(bass_path "$out")"
  mkdir -p "$d" 2>/dev/null || return 1
  bass_keep_newest 9 "$d" '\.csv$' '_summary\.csv$'
  for f in "$d"/*_summary.csv; do
    [[ -e "$f" && ! -e "${f%_summary.csv}.csv" ]] && rm -f -- "$f"
  done
  printf 'autostart_log=1,output_folder=%s\n' "$out"
}
