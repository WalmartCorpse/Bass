#!/usr/bin/env bash
# bass bench <appid> [--runs N] | show <appid> [--json] | clear <appid> -
# measure a game while the owner plays it ("play 60 s"), before and after a
# change of settings.
# shellcheck shell=bash
#
# Arm: `bass bench <appid> [--runs N]` writes the number of runs still wanted
# (N 1-10; default BENCH_RUNS in bass.conf, else 3) to
# ~/.local/state/bass/bench/<appid>.want. It refuses (and so does `bench
# clear`) while `bass tune` runs for the game (lib/tune.sh). Sourced by bin/bass-game, which
# then (bass_bench_pending) wraps the game in MangoHud with
# bass_bench_mangohud_opts: logging starts 20 s in and lasts 60 s, into
# ~/.local/share/bass/bench/<appid>/incoming. no_display stays (no overlay
# unless MANGOHUD=1, whose config file stays read: read_cfg); an FPS cap
# stays. bass_bench_begin records BENCH_START (once) and BENCH_SNAP (the
# settings in effect; again after a Proton retry, last one counts) in the
# game's run record (lib/game-run.sh).
#
# Save: the teardown hook _bench_teardown <pid> takes this run's logs (in
# incoming/, written since BENCH_START; MangoHud's *_summary.csv is never a
# run), keeps only the newest one with at least 55 s of frames (a Proton retry
# can leave the crashed run's short log beside it) and deletes the rest. The
# kept log goes to ~/.local/share/bass/bench/<appid>/runs/<stamp>.csv, its
# numbers (libexec/bass-framestats --bench) plus "date", "start" and
# "settings" to <stamp>.json. Then the count goes down by one (the .want file
# goes at 0) and a "Measured" notification tells the owner. A game that ends
# before 80 s leaves no full log: nothing is saved, the count stays.
# Idempotent (a teardown resumed after a kill may run the hook twice): the
# stamp comes from BENCH_START and the pid, and a .<stamp>.counted marker,
# written before the count goes down, makes the count go down once at most.
#
# Settings snapshot: the profile keys in effect, after the game-start window's
# choices: BASS_GAME_KEYS without those in _BENCH_SNAP_SKIP (NAME, STUTTER,
# TUNED), so MANGOHUD counts and turning the overlay on starts a new group.
# Then GE_SCHED, GE_GPU_LOCK, GE_TEARING,
# kernel (uname -r), nvidia (/sys/module/nvidia/version, null without it) and
# proton (the Proton tool's version name, or "native"). All values strings.
#
# Show: a group is the runs whose settings snapshot is equal. After = the
# newest group, Before = the one before it (bass-framestats --compare has the
# noise rule and the verdict texts).
#
# Bench never changes a setting: frame generation and the DLSS override stay
# as the profile has them.

# shellcheck disable=SC1091
declare -F bass_game_load >/dev/null || . "$BASS_LIB/game.sh" || return 1

# The teardown hook (lib/game-run.sh), added once even if sourced again.
declare -p BASS_TEARDOWN_HOOKS >/dev/null 2>&1 || BASS_TEARDOWN_HOOKS=()
[[ " ${BASS_TEARDOWN_HOOKS[*]} " == *" _bench_teardown "* ]] || BASS_TEARDOWN_HOOKS+=(_bench_teardown)

# profile keys that do not count as a change of settings
_BENCH_SNAP_SKIP=(NAME STUTTER TUNED)

# Paths as the game sees them (no BASS_ROOT); bass_path for our own use.
_bench_home_data() { printf '%s/bass/bench/%s\n' "${XDG_DATA_HOME:-$HOME/.local/share}" "$1"; }
_bench_data() { bass_path "$(_bench_home_data "$1")"; }
_bench_statedir() { bass_path "${XDG_STATE_HOME:-$HOME/.local/state}/bass/bench"; }
_bench_wantfile() { printf '%s/%s.want\n' "$(_bench_statedir)" "$1"; }

# _bench_tune_statefile <appid>: bass tune's queue for the game (lib/tune.sh);
# it exists while tune runs. Tune and Measure exclude each other: Measure and
# `bench clear` (which would wipe the tune runs) refuse while it exists.
_bench_tune_statefile() { bass_path "${XDG_STATE_HOME:-$HOME/.local/state}/bass/tune/$1"; }

# _bench_tune_refuse <appid>: exit 1 with the plain refusal while tune runs.
_bench_tune_refuse() {
  local name
  [[ -e "$(_bench_tune_statefile "$1")" ]] || return 0
  name="$(_game_name "$1")"
  bass_die 1 "Bass is finding the best settings for ${name:-game $1}; Measure can start after that (or stop it: bass tune cancel $1)."
}

# _bench_id <appid>: print the app id without leading zeros; 2 if it is not
# a Steam app id (0 is a non-Steam shortcut: nothing to compare it by).
_bench_id() {
  _game_valid_id "${1:-}" && ((10#$1 > 0)) || return 2
  printf '%s\n' "$((10#$1))"
}

# _bench_want <appid>: print the runs still wanted (0 if none).
_bench_want() {
  local n=""
  { read -r n <"$(_bench_wantfile "$1")"; } 2>/dev/null
  if [[ "$n" =~ ^[0-9]{1,2}$ ]] && ((10#$n > 0)); then
    printf '%s\n' "$((10#$n))"
  else
    echo 0
  fi
}

# _bench_want_set <appid> <n>: write the count (atomically); 0 removes it.
_bench_want_set() {
  local f
  f="$(_bench_wantfile "$1")"
  if (($2 <= 0)); then
    rm -f "$f"
    return 0
  fi
  mkdir -p "${f%/*}" 2>/dev/null || return 1
  printf '%s\n' "$2" >"$f.tmp.$$" 2>/dev/null && mv -f "$f.tmp.$$" "$f" 2>/dev/null && return 0
  rm -f "$f.tmp.$$"
  return 1
}

# _bench_default_runs: BENCH_RUNS from bass.conf if 1-10, else 3.
_bench_default_runs() {
  local v
  v="$(bass_conf_get BENCH_RUNS | tail -n1)"
  if [[ "$v" =~ ^[0-9]{1,2}$ ]] && ((10#$v >= 1 && 10#$v <= 10)); then
    printf '%s\n' "$((10#$v))"
  else
    echo 3
  fi
}

# bass_bench_pending <appid>: 0 when runs are still wanted for the game.
bass_bench_pending() {
  local id
  id="$(_bench_id "${1:-}")" || return 2
  (($(_bench_want "$id") > 0))
}

# bass_bench_mangohud_opts <appid>: make the game's incoming/ folder and print
# the MangoHud options for one bench run. 1 if the folder cannot be made.
bass_bench_mangohud_opts() {
  local id out
  id="$(_bench_id "${1:-}")" || return 2
  out="$(_bench_home_data "$id")/incoming"
  # a comma would split MangoHud's option list
  [[ "$out" != *,* ]] || return 1
  mkdir -p "$(bass_path "$out")" 2>/dev/null || return 1
  printf 'autostart_log=20,log_duration=60,output_folder=%s\n' "$out"
}

# bass_bench_snapshot [<proton tool dir>]: print the settings in effect as one
# line of JSON. Called by bass-game after bass_game_load, the window's choices
# and bass_game_resolve (it reads G_* and GE_*). Without a tool dir, a
# <dir>/proton element of the caller's `cmd` array names it.
# shellcheck disable=SC2154  # cmd is bass-game's
bass_bench_snapshot() {
  local tool="${1:-}" a k proton=native nv=""
  local -a args=()
  if [[ -z "$tool" ]]; then
    for a in "${cmd[@]}"; do
      [[ "$a" == */proton ]] && { tool="${a%/proton}"; break; }
    done
  fi
  if [[ -n "$tool" ]]; then
    proton="${tool##*/}"
    if { read -r _ a <"$tool/version"; } 2>/dev/null && [[ -n "$a" ]]; then proton="$a"; fi
  fi
  { read -r nv <"$(bass_path /sys/module/nvidia/version)"; } 2>/dev/null
  for k in "${BASS_GAME_KEYS[@]}"; do
    [[ " ${_BENCH_SNAP_SKIP[*]} " == *" $k "* ]] && continue
    a="G_$k"
    args+=(--arg "$k" "${!a-}")
  done
  for k in GE_SCHED GE_GPU_LOCK GE_TEARING; do
    args+=(--arg "$k" "${!k-}")
  done
  jq -cn "${args[@]}" --arg kernel "$(uname -r 2>/dev/null)" --arg nvidia "$nv" --arg proton "$proton" \
    '$ARGS.named | .nvidia |= (if . == "" then null else . end)'
}

# bass_bench_begin <pid> <appid> [<proton tool dir>]: record this run in the
# game's record: BENCH_START (the first time only, so a Proton retry keeps the
# stamp) and BENCH_SNAP. 1 if it cannot be recorded.
bass_bench_begin() {
  local pid="$1" id snap
  id="$(_bench_id "${2:-}")" || return 2
  snap="$(bass_bench_snapshot "${3:-}")" && [[ -n "$snap" ]] || return 1
  if ! bass_run_get "$pid" BENCH_START >/dev/null 2>&1; then
    bass_run_record "$pid" "BENCH_START=$(date +%s)" || return 1
  fi
  bass_run_record "$pid" "BENCH_SNAP=$snap"
}

# _bench_notify <text>: tell the owner, in the background (never waited for),
# without Steam's libraries.
_bench_notify() {
  (env -u LD_PRELOAD -u LD_LIBRARY_PATH timeout 10 notify-send --app-name=Bass --icon=bass-game \
    Bass "$1" </dev/null >/dev/null 2>&1 3>&- &)
}

# _bench_others_logging <pid> <appid>: 0 if another running game of the same
# app id is benching (its logs in incoming/ are not ours to judge).
_bench_others_logging() {
  local f o
  for f in "$(bass_run_dir)"/*; do
    o="${f##*/}"
    [[ "$o" =~ ^[0-9]+$ && "$o" != "$1" && -f "$f" ]] || continue
    kill -0 "$o" 2>/dev/null || continue
    [[ "$(bass_run_get "$o" APPID)" == "$2" ]] && bass_run_get "$o" BENCH_START >/dev/null && return 0
  done
  return 1
}

# _bench_save <pid> <appid> <start> <snap> <data dir>: under the lock. Save
# the newest full log of this run (if the run is not saved yet), delete the
# rest, count down once.
_bench_save() {
  local pid="$1" id="$2" start="$3" snap="$4" d="$5" stamp f s left name fs
  local -a logs=()
  stamp="$(bass_run_stamp "$start" "$pid")" || return 1
  fs="$(bass_framestats_path)"
  if [[ -d "$d/incoming" ]]; then
    # this run's logs, newest first
    mapfile -t logs < <(find "$d/incoming" -maxdepth 1 -type f -name '*.csv' -newermt "@$((start - 1))" \
      -printf '%T@ %p\n' 2>/dev/null | sort -rn | cut -d' ' -f2-)
    # save the newest full one, unless this run is saved already. Copied in
    # (csv, then json, which marks the run saved), removed from incoming/
    # below: a kill at any point leaves the log in incoming/ for the rerun,
    # never a csv without its json. cp -p keeps the log's time: its start on
    # the wall clock (for the stutter report) is the mtime - its last elapsed.
    if [[ ! -e "$d/runs/$stamp.json" ]]; then
      for f in "${logs[@]}"; do
        [[ "$f" == *_summary.csv ]] && continue
        s="$(python3 -I "$fs" --bench "$f" 2>/dev/null)" || continue
        jq -e '.seconds >= 55' <<<"$s" >/dev/null 2>&1 || continue
        mkdir -p "$d/runs" 2>/dev/null || return 1
        if ! { jq -c --arg date "$(date -d "@$start" +%F)" --argjson start "$start" --argjson settings "$snap" \
          '. + {date: $date, start: $start, settings: $settings}' <<<"$s" >"$d/runs/.$stamp.json.part" 2>/dev/null &&
          cp -fp -- "$f" "$d/runs/.$stamp.csv.part" 2>/dev/null &&
          mv -f "$d/runs/.$stamp.csv.part" "$d/runs/$stamp.csv" 2>/dev/null &&
          mv -f "$d/runs/.$stamp.json.part" "$d/runs/$stamp.json" 2>/dev/null; }; then
          rm -f "$d/runs/.$stamp.json.part" "$d/runs/.$stamp.csv.part"
          return 1
        fi
        break
      done
    fi
    # this run's logs go (the saved one, short ones, summaries)
    for f in "${logs[@]}"; do rm -f "$f"; done
    # logs from before this run: left by a run whose teardown never came
    if ! _bench_others_logging "$pid" "$id"; then
      find "$d/incoming" -maxdepth 1 -type f -name '*.csv' -delete 2>/dev/null
    fi
  fi
  [[ -e "$d/runs/$stamp.json" && ! -e "$d/runs/.$stamp.counted" ]] || return 0
  # marker first: a kill in between asks for one run too many, never one too few
  : >"$d/runs/.$stamp.counted" 2>/dev/null || return 1
  left=$(($(_bench_want "$id") - 1))
  ((left >= 0)) || left=0
  name="$(_game_name "$id" 2>/dev/null)"
  [[ -n "$name" ]] || name="the game"
  if ! _bench_want_set "$id" "$left"; then
    _bench_notify "Measured $name, but Bass could not update how many runs are left."
    return 1
  elif ((left > 0)); then
    _bench_notify "Measured $name: $left more run$( ((left == 1)) || echo s) to go. Play the same map or route each time."
  else
    _bench_notify "Measured $name: all runs done. The results are in Control Center > Games."
  fi
}

# _bench_teardown <pid>: the teardown hook. Saves the game's bench run, counts
# down, notifies. Does nothing for a game that was not benched.
_bench_teardown() {
  local pid="$1" id start snap d fd rc
  id="$(bass_run_get "$pid" APPID)" || return 0
  id="$(_bench_id "$id")" || return 0
  start="$(bass_run_get "$pid" BENCH_START)" || return 0
  [[ "$start" =~ ^[0-9]{1,12}$ ]] || return 0
  snap="$(bass_run_get "$pid" BENCH_SNAP)" || snap='{}'
  jq -e 'type == "object"' <<<"$snap" >/dev/null 2>&1 || snap='{}'
  d="$(_bench_data "$id")"
  [[ -d "$d" ]] || return 0
  { exec {fd}>>"$d/.lock"; } 2>/dev/null || return 1
  flock -w 30 "$fd" 2>/dev/null || { exec {fd}>&-; return 1; }
  _bench_save "$pid" "$id" "$start" "$snap" "$d"
  rc=$?
  exec {fd}>&-
  return "$rc"
}

# _bench_arm <appid> [--runs N]
_bench_arm() {
  local id="" n="" nset=0 name
  while (($#)); do
    case "$1" in
      --runs)
        (($# >= 2)) || bass_die 2 "--runs needs a number from 1 to 10"
        n="$2"
        nset=1
        shift 2
        ;;
      *)
        [[ -z "$id" ]] || bass_die 2 "usage: bass bench <appid> [--runs N]"
        id="$1"
        shift
        ;;
    esac
  done
  id="$(_bench_id "$id")" || bass_die 2 "not a Steam app id: ${id:-none given}"
  ((nset)) || n="$(_bench_default_runs)"
  if ! [[ "$n" =~ ^[0-9]{1,2}$ ]] || ((10#$n < 1 || 10#$n > 10)); then
    bass_die 2 "--runs needs a number from 1 to 10"
  fi
  n=$((10#$n))
  _bench_tune_refuse "$id"
  _bench_want_set "$id" "$n" || bass_die 1 "could not save the bench request"
  name="$(_game_name "$id")"
  echo "Bench ready: play ${name:-game $id} $n time$( ((n == 1)) || echo s), the same map or route each time. Bass measures 60 s of each, starting 20 s in."
}

# _bench_show <appid> <json>
_bench_show() {
  local id j pending
  id="$(_bench_id "${1:-}")" || bass_die 2 "usage: bass bench show <appid> [--json]"
  pending="$(_bench_want "$id")"
  j="$(python3 -I "$(bass_framestats_path)" --compare "$(_bench_data "$id")/runs")" || bass_die 1 "could not read the saved runs"
  j="$(jq -c --arg appid "$id" --argjson pending "$pending" '{appid: $appid, pending: $pending} + .' <<<"$j")" ||
    bass_die 1 "could not read the saved runs"
  if [[ "$2" == 1 ]]; then
    printf '%s\n' "$j"
    return 0
  fi
  jq -r '
    def day: if (. // "") == "" then "" else (strptime("%Y-%m-%d") | strftime("%d %b")) end;
    def col(g; f): if g == null then "-" else (g | f | tostring) end;
    def pad(n): tostring | . + (" " * ([n - length, 1] | max));
    (if .pending > 0 then "Still to play: \(.pending) run\(if .pending == 1 then "" else "s" end)\n" else "" end)
    + ("" | pad(10)) + ("Before" + (if .before then " (\(.before.date | day))" else "" end) | pad(18))
      + "After" + (if .after then " (\(.after.date | day))" else "" end) + "\n"
    + ("Average" | pad(10)) + (col(.before; "\(.avg_fps) FPS") | pad(18)) + col(.after; "\(.avg_fps) FPS") + "\n"
    + ("1% low" | pad(10)) + (col(.before; .low_1_fps) | pad(18)) + col(.after; .low_1_fps) + "\n"
    + ("0.1% low" | pad(10)) + (col(.before; .low_01_fps) | pad(18)) + col(.after; .low_01_fps) + "\n"
    + ("Spikes" | pad(10)) + (col(.before; .spikes) | pad(18)) + col(.after; .spikes) + "\n"
    + ("Runs" | pad(10)) + (col(.before; .runs) | pad(18)) + col(.after; .runs) + "\n"
    + "Verdict: \(.text)"' <<<"$j"
}

# _bench_clear <appid>: forget the request and every saved run of the game.
# Under the teardown's lock, so a game saving a run right now finishes first.
_bench_clear() {
  local id d fd=""
  id="$(_bench_id "${1:-}")" || bass_die 2 "usage: bass bench clear <appid>"
  _bench_tune_refuse "$id"
  d="$(_bench_data "$id")"
  if [[ ! -e "$(_bench_wantfile "$id")" && ! -e "$d" ]]; then
    echo "Nothing to clear for game $id"
    return 0
  fi
  if [[ -d "$d" ]]; then
    { exec {fd}>>"$d/.lock"; } 2>/dev/null || bass_die 1 "could not remove the saved runs"
    flock -w 30 "$fd" 2>/dev/null || bass_die 1 "a game is saving a run right now; try again in a moment"
  fi
  _bench_want_set "$id" 0 || bass_die 1 "could not remove the bench request"
  rm -rf "$d" || bass_die 1 "could not remove the saved runs"
  [[ -n "$fd" ]] && exec {fd}>&-
  echo "Bench cleared for game $id"
}

_bench_usage() {
  cat >&2 <<'USAGE'
Usage: bass bench <appid> [--runs N]     (measure the next N plays, 1-10; default 3)
       bass bench show <appid> [--json]  (before and after, with the verdict)
       bass bench clear <appid>          (forget the request and the saved runs)
USAGE
  return 2
}

bass_bench_main() {
  local json=0 a
  local -a args=()
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) args+=("$a") ;;
    esac
  done
  case "${args[0]:-}" in
    show)
      ((${#args[@]} == 2)) || { _bench_usage; return 2; }
      _bench_show "${args[1]}" "$json"
      ;;
    clear)
      ((${#args[@]} == 2)) || { _bench_usage; return 2; }
      _bench_clear "${args[1]}"
      ;;
    "" | -h | --help) _bench_usage ;;
    *) _bench_arm "${args[@]}" ;;
  esac
}
