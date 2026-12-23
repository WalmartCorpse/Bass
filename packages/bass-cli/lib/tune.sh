#!/usr/bin/env bash
# bass tune <appid> | cancel <appid> | status [--json] - find a game's best
# speed settings by itself, one setting per play (1.5).
# shellcheck shell=bash
#
# Tune is a queue of bench sessions. Each step is played 3 times (saved runs,
# as bench measures them, in ~/.local/share/bass/bench/<appid>/tune/, each
# with its "tune_step" label). bass-game applies the step's value for that
# launch only, in memory (Task 7); the profile is written only for a winner,
# through `bass game set`, and TUNED=<date> at the end. A losing step, a crash
# or a cancel never needs a restore: the setting is still what it was.
# Tune changes only SCHED GPU_LOCK NTSYNC FPS_CAP, never frame generation,
# the DLSS override or TEARING.
#
# Queue (fixed when tune starts): base (the current settings), sched,
# gpu_lock, ntsync, then the FPS cap variants among off / auto / refresh-10
# that differ from the current value (labels cap_off cap_auto cap_r10).
# sched and gpu_lock are left out with BOOST=0 (they come only through
# Boost; Boost turned off during tune: they count as unchanged when their
# turn comes, bass_tune_step); cap_r10 when the refresh rate can't be read
# or the value would be below 30 (refresh - 10 = `bass-display cap` - 7). sched and gpu_lock flip the
# effective GE_* value (on <-> off), ntsync flips NTSYNC, cap_* set
# off|auto|<n>.
#
# Judge (_tune_advance, after each saved tune run): at 3 runs of the step, a
# variant is judged against BASE (bass-framestats --tune: the bench noise
# rule). A winner is better and not vetoed; it is written only if the
# profile, read again, still has the value tune started with (ORIG_<KEY>):
# the owner's own change wins. Then BASE moves to it. need_runs (the baseline's
# runs are gone) counts as unchanged. The FPS cap variants are each judged
# against CAP_BASE (BASE when the cap steps begin) and are only candidates;
# after the last cap step the best one (highest 1% low gain, then highest
# average gain) is written. Cancel ends the step in progress; settings tune
# already kept stay.
#
# State: ~/.local/state/bass/tune/<appid> (bench.sh _bench_tune_statefile),
# KEY=value lines, written atomically under flock on .<appid>.lock beside it:
# STARTED ORIG_SCHED ORIG_GPU_LOCK ORIG_NTSYNC ORIG_FPS_CAP STEPS VAL_<label>
# ID (this tune's own id: a run is saved and judged only for the tune it
# was started under, TUNE_ID in the run record) STEP BASE CAP_BASE SKIP_BOOST (plays in a row skipped because Boost was
# already on) CAND_<cap label> (a cap winner: "<1% low %> <average %>
# <pct> <by>") RESULT_<label> ("kept <pct> low_1|avg" or "unchanged").
# Finished: <appid>.done (DATE= TEXT=) stays for `status` until the next
# tune starts; the state goes. `bass tune <appid>` needs the game's profile
# and its Steam launch option (bass-game %command%).
# Tune and Measure exclude each other: `bass tune` refuses while a Measure is
# pending, `bass bench <appid>` and `bass bench clear` while tune runs. Each
# checks and writes under the game's tune lock (bench.sh
# _bench_tune_lockfile), so neither slips in between the other's check and
# write. Lock order: the tune lock first, then bench's .lock.
#
# Sessions (bin/bass-game, which sources this after bench.sh):
# bass_tune_step says whether this launch is a tune step, bass_tune_apply sets
# the step's value in memory (after the game-start window's choices, before
# bass_game_resolve), the session is measured as a bench run (bench=1) and
# TUNE_STEP=<label> goes into the run record. bench's hook saves the run to
# tune/; the tune hook _tune_teardown (after it) judges through
# _tune_advance. A session that ends early saves no run and counts for
# nothing: the same step runs next time. A bass-game killed after a full log
# still counts (the watcher runs both hooks).
#
# status --json: {"games":[{"appid","name","state":"running","step",
#   "testing","plays_left","skipped_boost","kept":[...],"text"} | {"appid","name",
#   "state":"done","date","text"}]}, running games first. Always exit 0.

# shellcheck disable=SC1091
declare -F _bench_tune_statefile >/dev/null || . "$BASS_LIB/bench.sh" || return 1

# The teardown hook (lib/game-run.sh), after bench's (it saves the run first),
# added once even if sourced again.
declare -p BASS_TEARDOWN_HOOKS >/dev/null 2>&1 || BASS_TEARDOWN_HOOKS=()
[[ " ${BASS_TEARDOWN_HOOKS[*]} " == *" _tune_teardown "* ]] || BASS_TEARDOWN_HOOKS+=(_tune_teardown)

_TUNE_RUNS=3
declare -gA _TUNE=()

_tune_lockfile() { _bench_tune_lockfile "$1"; }
_tune_donefile() { printf '%s.done\n' "$(_bench_tune_statefile "$1")"; }

# _tune_lock <appid>: take the game's tune lock (waits up to 30 s) on
# _TUNE_FD; _tune_unlock lets it go.
_tune_lock() {
  local f
  f="$(_tune_lockfile "$1")"
  mkdir -p "${f%/*}" 2>/dev/null || return 1
  { exec {_TUNE_FD}>>"$f"; } 2>/dev/null || return 1
  flock -w 30 "$_TUNE_FD" 2>/dev/null || { _tune_unlock; return 1; }
}
_tune_unlock() {
  [[ -n "${_TUNE_FD:-}" ]] && exec {_TUNE_FD}>&-
  _TUNE_FD=""
}

# _tune_read <appid>: the state into _TUNE (parsed, never sourced). 1 if none.
_tune_read() {
  local line
  _TUNE=()
  [[ -f "$(_bench_tune_statefile "$1")" ]] || return 1
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^([A-Za-z0-9_]+)=(.*)$ ]] && _TUNE[${BASH_REMATCH[1]}]="${BASH_REMATCH[2]}"
  done <"$(_bench_tune_statefile "$1")"
  return 0
}

# _tune_write <appid>: _TUNE to the state file, atomically, in a fixed order.
_tune_write() {
  local f k l
  local -a keys=(STARTED ORIG_SCHED ORIG_GPU_LOCK ORIG_NTSYNC ORIG_FPS_CAP STEPS)
  for l in ${_TUNE[STEPS]:-}; do keys+=("VAL_$l"); done
  keys+=(ID STEP BASE CAP_BASE SKIP_BOOST)
  for l in ${_TUNE[STEPS]:-}; do keys+=("CAND_$l"); done
  for l in ${_TUNE[STEPS]:-}; do keys+=("RESULT_$l"); done
  f="$(_bench_tune_statefile "$1")"
  mkdir -p "${f%/*}" 2>/dev/null || return 1
  {
    for k in "${keys[@]}"; do
      [[ -z "${_TUNE[$k]+set}" ]] || printf '%s=%s\n' "$k" "${_TUNE[$k]}"
    done
  } >"$f.tmp.$$" 2>/dev/null && mv -f "$f.tmp.$$" "$f" 2>/dev/null && return 0
  rm -f "$f.tmp.$$"
  return 1
}

# _tune_key <label>: the profile key a step changes.
_tune_key() {
  case "$1" in
    sched) echo SCHED ;;
    gpu_lock) echo GPU_LOCK ;;
    ntsync) echo NTSYNC ;;
    cap_*) echo FPS_CAP ;;
    *) return 1 ;;
  esac
}

# _tune_testing <label>: what a step tests, in plain words.
_tune_testing() {
  case "$1" in
    base) echo "your current settings" ;;
    sched) echo "gaming scheduler" ;;
    gpu_lock) echo "steady GPU clocks" ;;
    ntsync) echo "NTSync" ;;
    cap_*) echo "FPS cap" ;;
  esac
}

# _tune_item <label> <value>: a kept setting, in plain words.
_tune_item() {
  local v="$2"
  case "$1" in
    ntsync) if [[ "$v" == 1 ]]; then v=on; else v=off; fi ;;
    cap_*) [[ "$v" != auto ]] || v=automatic ;;
  esac
  printf '%s %s\n' "$(_tune_testing "$1")" "$v"
}

# _tune_name <appid>: the game's name, else "game <appid>".
_tune_name() {
  local n
  n="$(_game_name "$1" 2>/dev/null)"
  printf '%s\n' "${n:-game $1}"
}

# _tune_plural <n> <word>: "1 play", "3 plays"; with a third word between
# (more): "1 more play".
_tune_plural() { printf '%s %s%s%s\n' "$1" "${3:+$3 }" "$2" "$( (($1 == 1)) || echo s)"; }

# _tune_runs <appid> <label>: the saved tune runs of a step.
_tune_runs() {
  local f n=0
  for f in "$(_bench_data "$1")/tune"/*.json; do
    [[ -f "$f" ]] || continue
    jq -e --arg s "$2" '.tune_step == $s and ([.avg_fps, .low_1_fps, .low_01_fps, .spikes] | all(type == "number"))' \
      "$f" >/dev/null 2>&1 && n=$((n + 1))
  done
  echo "$n"
}

# _tune_plays_left <appid>: (3 - runs of STEP) + 3 x (steps after STEP), from _TUNE.
_tune_plays_left() {
  local l after=0 seen=0 runs
  for l in ${_TUNE[STEPS]:-}; do
    if ((seen)); then after=$((after + 1)); fi
    [[ "$l" == "${_TUNE[STEP]:-}" ]] && seen=1
  done
  runs="$(_tune_runs "$1" "${_TUNE[STEP]:-}")"
  ((runs <= _TUNE_RUNS)) || runs=$_TUNE_RUNS
  echo $((_TUNE_RUNS - runs + _TUNE_RUNS * after))
}

# _tune_refresh_cap: the FPS cap `auto` gives (refresh - 3); 1 if unreadable.
_tune_refresh_cap() {
  local j c
  j="$(kscreen-doctor -j 2>/dev/null)" &&
    c="$("${BASS_DISPLAY_HELPER:-/usr/lib/bass/bass-display}" cap <<<"$j" 2>/dev/null)" &&
    [[ "$c" =~ ^[0-9]{1,4}$ ]] || return 1
  echo "$c"
}

# _tune_start <appid>
_tune_start() {
  local id name n c v l d bfd=""
  local -a steps=(base)
  id="$(_bench_id "${1:-}")" || { _tune_usage; return 2; }
  name="$(_tune_name "$id")"
  # what gets tuned: the saved settings of a game that starts through Bass
  # (the Control Center checks the same before it asks)
  [[ -n "$(_game_profile_file "$id")" ]] ||
    bass_die 1 "$name has no Bass settings yet. Press 'Save for this game' first (or: bass game set $id <key>=<value>)."
  [[ "$(_game_through)" == *" $id "* ]] ||
    bass_die 1 "This game doesn't start through Bass yet. Press 'Use these settings in Steam' first, or nothing gets measured. (Or: bass game add $id, with Steam closed.)"
  # under the lock that arming a Measure holds too (bench.sh _bench_arm)
  _tune_lock "$id" || bass_die 1 "could not start finding the best settings; try again in a moment"
  n="$(_bench_want "$id")"
  if ((n > 0)); then
    bass_die 1 "Bass is still measuring $name ($(_tune_plural "$n" run) to go). Find best settings can start after that."
  fi
  if _tune_read "$id"; then
    echo "Bass is already finding the best settings for $name ($(_tune_plural "$(_tune_plays_left "$id")" play) to go)."
    _tune_unlock
    return 0
  fi
  bass_game_load "$id"
  bass_game_resolve "$id"
  _TUNE=([STARTED]="$(date +%F)" [ORIG_SCHED]="$G_SCHED" [ORIG_GPU_LOCK]="$G_GPU_LOCK"
    [ORIG_NTSYNC]="$G_NTSYNC" [ORIG_FPS_CAP]="$G_FPS_CAP" [ID]="$(date +%s)-$$-$RANDOM" [STEP]=base [BASE]=base)
  if [[ "$G_BOOST" == 1 ]]; then
    steps+=(sched gpu_lock)
    if [[ "$GE_SCHED" == 1 ]]; then _TUNE[VAL_sched]=off; else _TUNE[VAL_sched]=on; fi
    if [[ "$GE_GPU_LOCK" == 1 ]]; then _TUNE[VAL_gpu_lock]=off; else _TUNE[VAL_gpu_lock]=on; fi
  fi
  steps+=(ntsync)
  if [[ "$G_NTSYNC" == 1 ]]; then _TUNE[VAL_ntsync]=0; else _TUNE[VAL_ntsync]=1; fi
  for l in off auto r10; do
    v="$l"
    if [[ "$l" == r10 ]]; then
      c="$(_tune_refresh_cap)" || continue
      v=$((c - 7))
      _game_check FPS_CAP "$v" 2>/dev/null || continue
    fi
    [[ "$v" != "$G_FPS_CAP" ]] || continue
    steps+=("cap_$l")
    _TUNE[VAL_cap_$l]="$v"
  done
  _TUNE[STEPS]="${steps[*]}"
  # old tune runs go, under bench's lock: a run being saved right now is
  # finished first, so it cannot land in the new tune
  d="$(_bench_data "$id")"
  if [[ -d "$d" ]]; then
    { exec {bfd}>>"$d/.lock"; } 2>/dev/null || bass_die 1 "could not start finding the best settings"
    flock -w 30 "$bfd" 2>/dev/null || bass_die 1 "a game is saving a run right now; try again in a moment"
  fi
  rm -rf -- "$d/tune" 2>/dev/null
  if [[ -e "$d/tune" ]] || ! _tune_write "$id"; then
    bass_die 1 "could not start finding the best settings"
  fi
  # the last tune's result goes: after a Stop, status never shows it
  rm -f "$(_tune_donefile "$id")"
  [[ -z "$bfd" ]] || exec {bfd}>&-
  _tune_unlock
  echo "Play this game normally the next few times. Bass changes one setting per session and keeps only what clearly helps. ($(_tune_plural $((${#steps[@]} * _TUNE_RUNS)) play))"
}

# _tune_cancel <appid>
_tune_cancel() {
  local id
  id="$(_bench_id "${1:-}")" || { _tune_usage; return 2; }
  if [[ ! -e "$(_bench_tune_statefile "$id")" ]]; then
    echo "Bass is not finding settings for game $id."
    return 0
  fi
  _tune_lock "$id" || bass_die 1 "a game is saving a run right now; try again in a moment"
  rm -f "$(_bench_tune_statefile "$id")" || bass_die 1 "could not stop finding the best settings"
  _tune_unlock
  echo "Stopped finding best settings for $(_tune_name "$id"). Settings Bass already kept stay."
}

# _tune_judge <appid> <label A> <label B>: bass-framestats --tune's JSON.
_tune_judge() {
  python3 -I "$(bass_framestats_path)" --tune "$(_bench_data "$1")/tune" "$2" "$3" 2>/dev/null
}

# _tune_keep <appid> <label>: write a winner's value, unless the owner
# changed that setting since tune started. 1 if nothing was written. A value
# already in the profile (a run of this hook cut short after the write) counts
# as kept.
_tune_keep() {
  local key val cur
  key="$(_tune_key "$2")" || return 1
  val="${_TUNE[VAL_$2]:-}"
  [[ -n "$val" ]] || return 1
  cur="$(bass_game_load "$1" && v="G_$key" && printf '%s' "${!v}")" || return 1
  [[ "$cur" == "$val" ]] && return 0
  [[ "$cur" == "${_TUNE[ORIG_$key]:-}" ]] || return 1
  (_game_set "$1" "$key=$val") >/dev/null
}

# _tune_pick_cap <appid>: after the last cap step, keep the best cap winner.
_tune_pick_cap() {
  local l best low avg pct by
  local -a cand=()
  for l in ${_TUNE[STEPS]}; do
    [[ "$l" == cap_* ]] || continue
    _TUNE[RESULT_$l]=unchanged
    [[ -n "${_TUNE[CAND_$l]:-}" ]] || continue
    read -r low avg _ <<<"${_TUNE[CAND_$l]}"
    cand+=("$low $avg $l")
  done
  ((${#cand[@]})) || return 0
  best="$(printf '%s\n' "${cand[@]}" | LC_ALL=C sort -k1,1gr -k2,2gr | head -n1 | cut -d' ' -f3)"
  _tune_keep "$1" "$best" || return 0
  read -r _ _ pct by <<<"${_TUNE[CAND_$best]}"
  _TUNE[RESULT_$best]="kept $pct $by"
  _TUNE[BASE]="$best"
}

# _tune_kept_items: the kept settings so far, one per line, from _TUNE.
_tune_kept_items() {
  local l pct by
  for l in ${_TUNE[STEPS]}; do
    [[ "${_TUNE[RESULT_$l]:-}" == kept\ * ]] || continue
    read -r _ pct by <<<"${_TUNE[RESULT_$l]}"
    if [[ "$by" == avg ]]; then by=average; else by="1% low"; fi
    printf '%s (%s %+d%%)\n' "$(_tune_item "$l" "${_TUNE[VAL_$l]}")" "$by" "$pct"
  done
}

# _tune_text: the finished message's text, from _TUNE. Unchanged: each of the
# four settings not kept (a step left out counts too), "FPS cap" once.
_tune_text() {
  local l r
  local -a kept=() unch=()
  mapfile -t kept < <(_tune_kept_items)
  for l in sched gpu_lock ntsync cap_; do
    r="$(_tune_key "$l")"
    [[ " $(_tune_kept_keys) " == *" $r "* ]] || unch+=("$(_tune_testing "$l")")
  done
  if ((${#kept[@]})); then
    r="Kept: $(_tune_join "${kept[@]}")."
  else
    r="Kept: nothing (your settings were already the best)."
  fi
  ((${#unch[@]} == 0)) || r+=" Unchanged: $(_tune_join "${unch[@]}")."
  printf '%s\n' "$r"
}

# _tune_kept_keys: the profile keys tune kept, on one line, from _TUNE.
_tune_kept_keys() {
  local l out=""
  for l in ${_TUNE[STEPS]}; do
    [[ "${_TUNE[RESULT_$l]:-}" == kept\ * ]] && out+="$(_tune_key "$l") "
  done
  printf '%s\n' "$out"
}

# _tune_join <item>...: joined with ", ".
_tune_join() {
  local out="$1"
  shift
  while (($#)); do out+=", $1"; shift; done
  printf '%s\n' "$out"
}

# _tune_finish <appid> <name>: TUNED=<date>, the .done file, the state goes.
_tune_finish() {
  local id="$1" text f
  (_game_set "$id" "TUNED=$(date +%F)") >/dev/null
  text="$(_tune_text)"
  f="$(_tune_donefile "$id")"
  if ! { printf 'DATE=%s\nTEXT=%s\n' "$(date +%F)" "$text" >"$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"; } 2>/dev/null; then
    rm -f "$f.tmp.$$"
  fi
  rm -f "$(_bench_tune_statefile "$id")" || return 1
  _bench_notify "Find best settings for $2 is done. $text"
}

# _tune_advance_locked <appid> [<step>]: _tune_advance's work, under the lock.
_tune_advance_locked() {
  local id="$1" step name j
  _tune_read "$id" || return 0
  step="${_TUNE[STEP]:-}"
  # a run of a step that is no longer in progress changes nothing
  [[ -z "${2:-}" || "$2" == "$step" ]] || return 0
  [[ " ${_TUNE[STEPS]:-} " == *" $step "* ]] || return 1
  name="$(_tune_name "$id")"
  # a counted run: the Boost skips in a row start again from 0
  _TUNE[SKIP_BOOST]=0
  if (($(_tune_runs "$id" "$step") < _TUNE_RUNS)); then
    _tune_write "$id" || return 1
    _bench_notify "Find best settings for $name: $(_tune_plural "$(_tune_plays_left "$id")" play more) to go."
    return 0
  fi
  case "$step" in
    base) ;;
    cap_*)
      j="$(_tune_judge "$id" "${_TUNE[CAP_BASE]:-${_TUNE[BASE]}}" "$step")"
      if jq -e '.verdict == "better" and (.veto | not)' <<<"$j" >/dev/null 2>&1; then
        _TUNE[CAND_$step]="$(jq -r '"\(.low_1_pct) \(.avg_pct) \(.pct) \(.by)"' <<<"$j")"
      fi
      ;;
    *)
      j="$(_tune_judge "$id" "${_TUNE[BASE]}" "$step")"
      _TUNE[RESULT_$step]=unchanged
      if jq -e '.verdict == "better" and (.veto | not)' <<<"$j" >/dev/null 2>&1 && _tune_keep "$id" "$step"; then
        _TUNE[RESULT_$step]="kept $(jq -r '"\(.pct) \(.by)"' <<<"$j")"
        _TUNE[BASE]="$step"
      fi
      ;;
  esac
  _tune_move_on "$id" "$step" "$name"
  case $? in
    0) _bench_notify "Find best settings for $name: $(_tune_plural "$(_tune_plays_left "$id")" play more) to go." ;;
    3) return 0 ;;
    *) return 1 ;;
  esac
}

# _tune_move_on <appid> <step> <name>: in _TUNE, move STEP past <step> (the
# best cap winner is kept when the cap steps end, CAP_BASE is set when they
# begin) and write the state; 3 when <step> was the last: the tune finished.
# 1 if the state could not be written.
_tune_move_on() {
  local id="$1" step="$2" next="" l seen=0
  for l in ${_TUNE[STEPS]}; do
    if ((seen)); then next="$l"; break; fi
    [[ "$l" == "$step" ]] && seen=1
  done
  # the cap steps end: the best cap winner is kept
  [[ "$step" != cap_* || "$next" == cap_* ]] || _tune_pick_cap "$id"
  if [[ -z "$next" ]]; then
    _tune_finish "$id" "$3" || return 1
    return 3
  fi
  _TUNE[STEP]="$next"
  [[ "$next" != cap_* || -n "${_TUNE[CAP_BASE]:-}" ]] || _TUNE[CAP_BASE]="${_TUNE[BASE]}"
  _tune_write "$id" || return 1
}

# _tune_advance <appid> [<step>]: called after a saved tune run (the tune
# teardown hook). Takes the game's tune lock itself. With a step: nothing
# unless it is still the step in progress. Counts the runs of STEP; at 3 it
# judges the step and moves on, or finishes after the last one.
_tune_advance() {
  local id rc
  id="$(_bench_id "${1:-}")" || return 2
  [[ -e "$(_bench_tune_statefile "$id")" ]] || return 0
  _tune_lock "$id" || return 1
  _tune_advance_locked "$id" "${2:-}"
  rc=$?
  _tune_unlock
  return "$rc"
}

# bass_tune_step <appid> <bass-game pid>: print "<step> <tune id>" (the step
# this launch tests, the tune's ID for TUNE_ID) and return 0 only when a tune runs for the game, no Measure is pending and
# no other running copy of the game is measuring. While Boost is already on
# before this launch (by hand, or another game's) no step runs at all, so
# every counted run shares one Boost state; such a skip is counted
# (_tune_skip_boost). The scheduler and GPU clocks steps need Boost on in the
# profile (their value only comes through this game turning Boost on): with
# Boost off they count as unchanged and the next step runs in this launch
# (_tune_skip_no_boost). 1 otherwise.
bass_tune_step() {
  local id step
  id="$(_bench_id "${1:-}")" || return 2
  [[ "${2:-}" =~ ^[0-9]+$ ]] || return 2
  _tune_read "$id" || return 1
  step="${_TUNE[STEP]:-}"
  [[ -n "$step" && " ${_TUNE[STEPS]:-} " == *" $step "* ]] || return 1
  [[ "$step" == base || -n "${_TUNE[VAL_$step]:-}" ]] || return 1
  (($(_bench_want "$id") == 0)) || return 1
  ! _bench_others_logging "$2" "$id" || return 1
  if [[ "$(bass_state_get boost)" == on ]]; then
    _tune_skip_boost "$id"
    return 1
  fi
  while [[ "$step" == sched || "$step" == gpu_lock ]] && ! (bass_game_load "$id" && [[ "$G_BOOST" == 1 ]]); do
    _tune_skip_no_boost "$id" "$step" || return 1
    step="${_TUNE[STEP]:-}"
    [[ -n "$step" && " ${_TUNE[STEPS]:-} " == *" $step "* ]] || return 1
    [[ "$step" == base || -n "${_TUNE[VAL_$step]:-}" ]] || return 1
  done
  printf '%s %s\n' "$step" "${_TUNE[ID]:-}"
}

# _tune_skip_no_boost <appid> <step>: the profile has Boost off, so the
# scheduler or GPU clocks step can't be tested: it counts as unchanged and
# STEP moves on, under the tune lock (waits at most 2 s: the game is
# starting). _TUNE is the state read again under the lock (a step another
# launch moved on meanwhile is left as it is). 1 if the lock, the state or the
# write failed, or the tune finished.
_tune_skip_no_boost() {
  local f fd rc=1
  f="$(_tune_lockfile "$1")"
  { exec {fd}>>"$f"; } 2>/dev/null || return 1
  if flock -w 2 "$fd" 2>/dev/null && _tune_read "$1"; then
    rc=0
    if [[ "${_TUNE[STEP]:-}" == "$2" ]]; then
      _TUNE[RESULT_$2]=unchanged
      _tune_move_on "$1" "$2" "$(_tune_name "$1")" || rc=1
    fi
  fi
  exec {fd}>&-
  return "$rc"
}

# _tune_skip_boost <appid>: count a play skipped because Boost was already
# on; the 3rd in a row tells the owner (once, until a counted run resets the
# count). Waits at most 2 s for the tune lock (the game is starting); without
# it, the skip goes uncounted.
_tune_skip_boost() {
  local f fd n
  f="$(_tune_lockfile "$1")"
  { exec {fd}>>"$f"; } 2>/dev/null || return 0
  if flock -w 2 "$fd" 2>/dev/null && _tune_read "$1"; then
    n="${_TUNE[SKIP_BOOST]:-0}"
    [[ "$n" =~ ^[0-9]{1,6}$ ]] || n=0
    _TUNE[SKIP_BOOST]=$((10#$n + 1))
    if _tune_write "$1" && ((_TUNE[SKIP_BOOST] == 3)); then
      _bench_notify "Find best settings is waiting: Boost was already on, so Bass couldn't test fairly. Turn Boost off before you start the game."
    fi
  fi
  exec {fd}>&-
  return 0
}

# bass_tune_apply <appid> <label>: set G_<KEY> to the step's value, for this
# launch only (nothing is written). A no-op for base. 1 if the value is
# missing or not valid (then nothing is set).
bass_tune_apply() {
  local id key val
  id="$(_bench_id "${1:-}")" || return 2
  [[ "${2:-}" != base ]] || return 0
  key="$(_tune_key "${2:-}")" || return 1
  _tune_read "$id" || return 1
  val="${_TUNE[VAL_$2]:-}"
  [[ -n "$val" ]] && _game_check "$key" "$val" 2>/dev/null || return 1
  printf -v "G_$key" '%s' "$val"
}

# _tune_teardown <pid>: the teardown hook. When this run was a step of the
# tune still running (TUNE_ID = its ID) and bench's hook saved it
# (tune/<stamp>.json with that tune_step), judge
# through _tune_advance (not holding the tune lock: it takes it). Otherwise
# nothing: a short session, or one whose Boost failed (BOOST_FAILED=1),
# counts for nothing. Idempotent: _tune_advance acts
# only while the run's step is still the one in progress.
_tune_teardown() {
  local pid="$1" id step start stamp f
  id="$(bass_run_get "$pid" APPID)" || return 0
  id="$(_bench_id "$id")" || return 0
  step="$(bass_run_get "$pid" TUNE_STEP)" || return 0
  [[ "$step" =~ ^[a-z][a-z0-9_]{0,15}$ ]] || return 0
  start="$(bass_run_get "$pid" BENCH_START)" || return 0
  stamp="$(bass_run_stamp "$start" "$pid")" || return 0
  f="$(_bench_data "$id")/tune/$stamp.json"
  [[ -f "$f" ]] && jq -e --arg s "$step" '.tune_step == $s' "$f" >/dev/null 2>&1 || return 0
  [[ "$(bass_run_get "$pid" TUNE_ID)" == "$(_bench_tune_id "$id")" ]] || return 0
  # Boost failed for this play: it ran in another setup, so it never counts
  [[ "$(bass_run_get "$pid" BOOST_FAILED 2>/dev/null)" != 1 ]] || return 0
  _tune_advance "$id" "$step"
}

# _tune_status <json>
_tune_status() {
  local d f id name text j left testing date line skipped
  local -a run=() fin=() games=()
  d="$(_bench_tune_statefile 0)"
  for f in "${d%/*}"/*; do
    id="${f##*/}"
    if [[ "$id" =~ ^[0-9]+$ && -f "$f" ]]; then
      run+=("$id")
    elif [[ "$id" =~ ^([0-9]+)\.done$ && -f "$f" ]]; then
      id="${BASH_REMATCH[1]}"
      [[ -e "$(_bench_tune_statefile "$id")" ]] || fin+=("$id")
    fi
  done
  mapfile -t run < <(((${#run[@]})) && printf '%s\n' "${run[@]}" | sort -n)
  mapfile -t fin < <(((${#fin[@]})) && printf '%s\n' "${fin[@]}" | sort -n)
  for id in "${run[@]}"; do
    _tune_read "$id" || continue
    name="$(_tune_name "$id")"
    left="$(_tune_plays_left "$id")"
    testing="$(_tune_testing "${_TUNE[STEP]:-}")"
    text="Testing $testing: $(_tune_plural "$left" play more)."
    skipped="${_TUNE[SKIP_BOOST]:-0}"
    [[ "$skipped" =~ ^[0-9]{1,6}$ ]] || skipped=0
    j="$(_tune_kept_items | jq -cR --arg appid "$id" --arg name "$name" --arg step "${_TUNE[STEP]:-}" \
      --arg testing "$testing" --argjson left "$left" --arg text "$text" --argjson skipped "$((10#$skipped))" -s \
      '{appid: $appid, name: $name, state: "running", step: $step, testing: $testing, plays_left: $left,
        skipped_boost: $skipped, kept: (split("\n") | map(select(. != ""))), text: $text}')" && games+=("$j")
  done
  for id in "${fin[@]}"; do
    date="" text=""
    while IFS= read -r line || [[ -n "$line" ]]; do
      case "$line" in
        DATE=*) date="${line#DATE=}" ;;
        TEXT=*) text="${line#TEXT=}" ;;
      esac
    done <"$(_tune_donefile "$id")"
    j="$(jq -cn --arg appid "$id" --arg name "$(_tune_name "$id")" --arg date "$date" --arg text "$text" \
      '{appid: $appid, name: $name, state: "done", date: $date, text: $text}')" && games+=("$j")
  done
  j="$( ((${#games[@]})) && printf '%s\n' "${games[@]}" | jq -cs '{games: .}')" || j='{"games":[]}'
  if [[ "$1" == 1 ]]; then
    printf '%s\n' "$j"
  elif ((${#games[@]})); then
    jq -r '.games[] | "\(.name): \(.text)"' <<<"$j"
  else
    echo "Bass is not finding settings for any game."
  fi
  return 0
}

_tune_usage() {
  cat >&2 <<'USAGE'
Usage: bass tune <appid>              (find the game's best speed settings over the next plays)
       bass tune cancel <appid>       (stop; settings Bass already kept stay)
       bass tune status [--json]
USAGE
  return 2
}

bass_tune_main() {
  local json=0 a
  local -a args=()
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) args+=("$a") ;;
    esac
  done
  case "${args[0]:-}" in
    cancel)
      ((${#args[@]} == 2)) || { _tune_usage; return 2; }
      _tune_cancel "${args[1]}"
      ;;
    status)
      ((${#args[@]} == 1)) || { _tune_usage; return 2; }
      _tune_status "$json"
      ;;
    "" | -h | --help) _tune_usage ;;
    *)
      ((${#args[@]} == 1)) || { _tune_usage; return 2; }
      _tune_start "${args[0]}"
      ;;
  esac
}
