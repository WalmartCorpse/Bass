#!/usr/bin/env bash
# bass-game's run record and its one teardown (sourced by bin/bass-game, and
# by modules that need to know whether a game runs: bass_game_running).
# shellcheck shell=bash
#
# Run record: $XDG_RUNTIME_DIR/bass/game-run/<pid>, one per running game,
# named after its bass-game process. KEY=value lines, appended while the game
# starts; for a key written twice the last line counts. Keys: APPID,
# TEAR_GROUP, BENCH_START, BENCH_SNAP (lib/bench.sh), TUNE_STEP (the tune step
# this play tests, lib/tune.sh), DETECTIVE (the stutter
# detective's session folder, lib/game-detective.sh), HELPERS (space-separated
# helper names), SCOPE.
# It lives in the session's runtime dir, so logout or reboot clears it.
#
# Teardown: bass_game_teardown <pid> runs once per game, at the game's exit in
# bass-game and from the systemd-run watcher if bass-game was killed. It
# claims the record by renaming it to <pid>.down, runs the hooks, stops the
# game's helper units and removes the record. Bass Boost is released
# afterwards by bass-game (_gb_release). A teardown holds a lock on the
# record's file (flock; the lock follows the file through the rename), so a
# second call waits for the first and then finds nothing left to do. If the
# one running is killed midway, its lock goes with it and the next call (the
# watcher's) adopts <pid>.down and finishes: after each hook the teardown
# appends DONE=<hook> to the record and a resumed teardown skips those, so
# only the hook that was interrupted can run twice.
#
# Hooks: a module adds a function name to BASS_TEARDOWN_HOOKS when it is
# sourced (BASS_TEARDOWN_HOOKS+=(_my_teardown)); bass-game sources it before
# the game starts and before its watcher mode. Each hook is called as
# `<hook> <pid>`, in the order added, in a subshell without Steam's
# LD_PRELOAD/LD_LIBRARY_PATH, with stdin from /dev/null. It can still read the
# record with bass_run_get <pid> <KEY> (that falls back to the claimed
# <pid>.down). A hook that fails or exits stops neither the other hooks nor
# the teardown. A hook still running after BASS_HOOK_TIMEOUT seconds (default
# 60) is stopped and skipped, so a stuck one never keeps the others or Boost's
# release waiting. Hooks must be idempotent: a hook interrupted by a kill runs
# again when the watcher finishes the teardown.
#
# Helpers: bass_run_helper <name> <pid> <delay> starts a one-shot unit
# bass-game-helper-<pid>-<name> running `bass-game --helper <name> <pid>
# <delay>`, which sleeps <delay> seconds and then, if the game's record still
# exists, runs the function bass_helper_<name> <pid> (defined by the module
# that owns the helper, sourced by bass-game). Teardown stops the helpers
# that are still running.

# Sourcing this file again keeps the hooks registered so far.
declare -p BASS_TEARDOWN_HOOKS >/dev/null 2>&1 || BASS_TEARDOWN_HOOKS=()

# bass_run_dir: print the run record directory.
bass_run_dir() { bass_path "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bass/game-run"; }

# bass_run_record <pid> KEY=value...: append keys to the game's record
# (creating it). 2 on a bad pid, key or value; 1 if it cannot be written, or
# if teardown has already claimed the record (<pid>.down exists): a helper
# writing then must not bring the record back, or the watcher would run every
# hook again.
bass_run_record() {
  local pid="$1" kv d
  shift
  [[ "$pid" =~ ^[0-9]+$ ]] || return 2
  for kv in "$@"; do
    [[ "$kv" =~ ^[A-Z][A-Z0-9_]*= && "$kv" != *$'\n'* ]] || return 2
  done
  d="$(bass_run_dir)"
  # check and append are two steps: a teardown claiming the record between them
  # is not stopped from doing so
  [[ ! -e "$d/$pid.down" ]] || return 1
  mkdir -p "$d" 2>/dev/null || return 1
  printf '%s\n' "$@" >>"$d/$pid" 2>/dev/null || return 1
}

# bass_run_get <pid> <KEY>: print the key's last value from the record (or
# from the claimed <pid>.down while the teardown runs). 1 if not there.
bass_run_get() {
  local d f line v="" found=1
  [[ "$1" =~ ^[0-9]+$ ]] || return 2
  d="$(bass_run_dir)"
  for f in "$d/$1" "$d/$1.down"; do
    # read through the open file, so a record renamed meanwhile still reads
    { while IFS= read -r line || [[ -n "$line" ]]; do
      if [[ "$line" == "$2="* ]]; then
        v="${line#*=}"
        found=0
      fi
    done <"$f"; } 2>/dev/null && break
  done
  ((found == 0)) || return 1
  printf '%s\n' "$v"
}

# bass_run_stamp <epoch> <pid>: print the name one game run's files get,
# <YYYYmmdd-HHMMSS>-<pid> (local time): bench runs, detective sessions.
bass_run_stamp() {
  [[ "$1" =~ ^[0-9]{1,12}$ && "$2" =~ ^[0-9]+$ ]] || return 2
  printf '%s-%s\n' "$(date -d "@$1" +%Y%m%d-%H%M%S 2>/dev/null)" "$2"
}

# bass_keep_newest [--by-name] <n> <dir> <regex> [<skip regex>]: keep the
# newest <n> entries of <dir> whose names match <regex> and not <skip regex>;
# remove the older ones (folders with what they hold). Newest by modification
# time, or with --by-name by the name itself (names that start with a
# bass_run_stamp). Other entries are not touched. 0 also when <dir> is missing.
bass_keep_newest() {
  local fmt='%T@ %f\n' order=-rn keep dir re skip t name i=0
  if [[ "${1:-}" == --by-name ]]; then
    fmt='%f %f\n' order=-r
    shift
  fi
  keep="$1" dir="$2" re="$3" skip="${4:-}"
  [[ "$keep" =~ ^[0-9]+$ ]] || return 2
  [[ -d "$dir" ]] || return 0
  while IFS=' ' read -r t name; do
    [[ -n "$t" && "$name" =~ $re ]] || continue
    [[ -n "$skip" && "$name" =~ $skip ]] && continue
    ((i++ < keep)) || rm -rf -- "${dir:?}/$name"
  done < <(find "$dir" -mindepth 1 -maxdepth 1 -printf "$fmt" 2>/dev/null | LC_ALL=C sort "$order")
  return 0
}

# bass_game_running: 0 if some game runs: a record whose bass-game process is
# still alive (a record left by a killed bass-game whose watcher failed does
# not count). The one definition of "a game runs".
bass_game_running() {
  local f
  for f in "$(bass_run_dir)"/*; do
    [[ "${f##*/}" =~ ^[0-9]+$ && -f "$f" ]] || continue
    kill -0 "${f##*/}" 2>/dev/null && return 0
  done
  return 1
}

# bass_run_helper <name> <pid> <delay>: start the game's helper <name> in its
# own user unit, outside Steam's process tree and libraries, and add it to
# HELPERS. It gets processor time only after the game and everything else has
# had theirs (nice, CPUWeight). 2 on bad arguments; 1 if there is no record or it cannot start.
bass_run_helper() {
  local name="$1" pid="$2" delay="$3" have
  [[ "$name" =~ ^[a-z][a-z0-9]*$ && "$pid" =~ ^[0-9]+$ && "$delay" =~ ^[0-9]+$ ]] || return 2
  [[ -f "$(bass_run_dir)/$pid" ]] || return 1
  env -u LD_PRELOAD -u LD_LIBRARY_PATH systemd-run --user --quiet --collect --nice=10 -p CPUWeight=20 \
    --unit="bass-game-helper-$pid-$name" -- "${BASS_GAME_SELF:-/usr/bin/bass-game}" --helper "$name" "$pid" "$delay" \
    </dev/null >/dev/null 2>&1 || return 1
  have="$(bass_run_get "$pid" HELPERS)"
  bass_run_record "$pid" "HELPERS=${have:+$have }$name"
}

# bass_run_helper_main <name> <pid> <delay>: the helper unit's body
# (`bass-game --helper`). 2 on bad arguments or an unknown helper.
bass_run_helper_main() {
  local name="${1:-}" pid="${2:-}" delay="${3:-}"
  [[ "$name" =~ ^[a-z][a-z0-9]*$ && "$pid" =~ ^[0-9]+$ && "$delay" =~ ^[0-9]+$ ]] || return 2
  declare -F "bass_helper_$name" >/dev/null || return 2
  sleep "$delay"
  [[ -f "$(bass_run_dir)/$pid" ]] || return 0 # the game has ended
  "bass_helper_$name" "$pid"
}

# bass_game_tree_pids <pid>: print the pids of the game started by bass-game
# <pid>, one per line: its scope's cgroup.procs when SCOPE is recorded and
# readable, else the descendants of <pid> by the parent pid in /proc/*/stat.
bass_game_tree_pids() {
  local pid="$1" scope cg f line rest p pp
  local -A kids=()
  local -a todo
  [[ "$pid" =~ ^[0-9]+$ ]] || return 2
  scope="$(bass_run_get "$pid" SCOPE)"
  if [[ -n "$scope" ]] &&
    cg="$(env -u LD_PRELOAD -u LD_LIBRARY_PATH systemctl --user show --property=ControlGroup --value "$scope" 2>/dev/null)" &&
    [[ "$cg" == /* ]] && f="$(bass_path "/sys/fs/cgroup$cg/cgroup.procs")" && [[ -r "$f" ]]; then
    cat "$f"
    return 0
  fi
  for f in "$(bass_path /proc)"/[0-9]*/stat; do
    IFS= read -r line <"$f" 2>/dev/null || continue
    p="${line%% *}"
    rest="${line##*) }" # the command name may hold spaces and parentheses
    read -r _ pp _ <<<"$rest"
    [[ "$p" =~ ^[0-9]+$ && "$pp" =~ ^[0-9]+$ ]] || continue
    kids[$pp]+="$p "
  done
  todo=("$pid")
  while ((${#todo[@]})); do
    p="${todo[0]}"
    todo=("${todo[@]:1}")
    for pp in ${kids[$p]:-}; do
      printf '%s\n' "$pp"
      todo+=("$pp")
    done
  done
}

# _bass_hook_wait <hook> <job pid>: wait for the hook's subshell, at most
# BASS_HOOK_TIMEOUT seconds (a positive integer, else 60). Then TERM to it and
# its children; KILL a second later to what ignored that (the watcher ignores
# TERM while it is being stopped, and its hooks inherit that).
_bass_hook_wait() {
  local h="$1" job="$2" max="${BASS_HOOK_TIMEOUT:-60}" i=0
  local -a tree
  [[ "$max" =~ ^[1-9][0-9]{0,5}$ ]] || max=60
  while kill -0 "$job" 2>/dev/null; do
    if ((i++ >= max * 20)); then
      echo "bass-game: $h took longer than $max s; skipped" >&2
      # listed first: once the subshell is gone they are no longer its
      # children. The subshell goes first, so it cannot run its next command.
      read -r -d '' -a tree < <(ps -o pid= --ppid "$job" 2>/dev/null)
      tree=("$job" "${tree[@]}")
      kill -TERM "${tree[@]}" 2>/dev/null
      for ((i = 0; i < 20; i++)); do
        kill -0 "${tree[@]}" 2>/dev/null || break
        sleep 0.05
      done
      kill -KILL "${tree[@]}" 2>/dev/null
      break
    fi
    sleep 0.05
  done
  wait "$job" 2>/dev/null
  return 0
}

# bass_game_teardown <pid>: the game's one teardown (see the top of this
# file). 0 at once if the record is gone (already torn down, or never made).
bass_game_teardown() {
  local pid="$1" d h helpers n line lockfd="" rc
  local -a units=()
  local -A fin=()
  [[ "$pid" =~ ^[0-9]+$ ]] || return 2
  d="$(bass_run_dir)"
  # lock the record's file (it keeps its lock through the rename); wait for a
  # teardown that is still running, then look again
  { exec {lockfd}<"$d/$pid"; } 2>/dev/null || { exec {lockfd}<"$d/$pid.down"; } 2>/dev/null || return 0
  flock -w 120 "$lockfd" 2>/dev/null
  rc=$?
  if ((rc == 1)); then # timed out: another teardown is still at work
    exec {lockfd}<&-
    return 0
  fi # (no flock at all: go on with the rename alone)
  if mv -T "$d/$pid" "$d/$pid.down" 2>/dev/null; then
    :
  elif [[ -f "$d/$pid.down" ]]; then
    # a teardown killed midway: finish it, skipping the hooks it completed
    while IFS= read -r line || [[ -n "$line" ]]; do
      [[ "$line" =~ ^DONE=([A-Za-z_][A-Za-z0-9_]*)$ ]] && fin[${BASH_REMATCH[1]}]=1
    done <"$d/$pid.down"
  else
    exec {lockfd}<&-
    return 0
  fi
  for h in "${BASS_TEARDOWN_HOOKS[@]}"; do
    [[ "$h" =~ ^[A-Za-z_][A-Za-z0-9_]*$ && -z "${fin[$h]:-}" ]] || continue
    declare -F "$h" >/dev/null || continue
    (
      exec {lockfd}<&-
      unset LD_PRELOAD LD_LIBRARY_PATH
      "$h" "$pid"
    ) </dev/null &
    _bass_hook_wait "$h" "$!"
    printf 'DONE=%s\n' "$h" >>"$d/$pid.down" 2>/dev/null
  done
  helpers="$(bass_run_get "$pid" HELPERS)"
  for n in $helpers; do
    [[ "$n" =~ ^[a-z][a-z0-9]*$ ]] && units+=("bass-game-helper-$pid-$n.service")
  done
  if ((${#units[@]})); then
    env -u LD_PRELOAD -u LD_LIBRARY_PATH systemctl --user stop --no-block "${units[@]}" </dev/null >/dev/null 2>&1 || true
  fi
  rm -f "$d/$pid.down"
  exec {lockfd}<&-
  return 0
}
