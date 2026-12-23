#!/usr/bin/env bash
# bass boost on [--game [--sched] [--gpu-lock]]|off|toggle|status [--json] - Bass Boost, one toggle for max gaming perf.
# shellcheck shell=bash
#
# Design (spec: "Bass Boost"). Work is split by who can reach what:
#
#  Root half (one pkexec call: bass-root boost-on [flags] / boost-off). In
#  this order, and in exact reverse on off (each item undoes only what its
#  /run/bass record says Bass did; see libexec/bass-root):
#   - Power profile: powerprofilesctl set performance / balanced. This is what
#     moves the CPU governor to performance on CachyOS (power-profiles-daemon).
#     Given back last on off.
#   - System timers (snapper, fstrim, man-db, ...): stopped if active, record
#     /run/bass/boost-paused-system.
#   - --sched: the gaming CPU scheduler, scx_lavd --performance as the
#     transient unit bass-scx (record /run/bass/sched), never over a
#     scheduler someone else runs.
#   - --gpu-lock: the GPU graphics clock locked to its highest supported value
#     with `nvidia-smi -lgc <max>,<max>` (record /run/bass/boost-nvidia).
#   - --shape-up/--shape-down <kbit>: the ping stabiliser, CAKE on the wired
#     NIC (record /run/bass/net-shape; lib/net.sh says what and why).
#   - State: /run/bass/boost (tmpfs, so a reboot or crash comes back "off").
#  Who chooses the flags: `bass boost on --game [--sched] [--gpu-lock]` comes
#  from bin/bass-game with the game's own wishes (bass_game_boost_flags in
#  game.sh); Boost by hand (`bass boost on` or `toggle` without --game) means
#  --sched --gpu-lock. _boost_root_args prints the flag list; both ways add
#  the shaping flags from the line measurement (bass_net_shape_args in
#  net.sh) and --fans unless bass.conf FAN_GAME=off (_fan_game_mode in
#  fan.sh; the game fan profile).
#  `on` and `off` take one shared blocking lock ($XDG_RUNTIME_DIR/bass/
#  boost.lock), so an `off` waits for an `on` that is still running: after
#  bass-game is killed, an orphaned `boost on` cannot finish after the
#  watcher's `boost off` and leave Boost on.
#
#  User half (this file, runs in the user's session; root can't reach it):
#   - GameMode "system hold": `gamemoded -r` registers only the calling process
#     and drops when that process exits, so it cannot hold GameMode on. We run
#     a holder instead: `gamemoderun sleep infinity` (gamemoderun execs sleep
#     with libgamemodeauto preloaded, which registers it with gamemoded). Its
#     PID is kept in $XDG_RUNTIME_DIR/bass/boost-gamemode.pid and killed on
#     off, only if /proc says that PID is still a `sleep`.
#   - Paused units: user units in BOOST_PAUSE (default: _BOOST_PAUSE_DEFAULT) are
#     stopped with `systemctl --user stop` if active. Those actually stopped
#     are recorded in $XDG_RUNTIME_DIR/bass/boost-paused; off restarts only
#     those, so off with no record is a clean no-op restore.
#   - KDE effect reduction: set AnimationDurationFactor=0 in kdeglobals
#     (instant animations; works on Wayland) and tell KWin to reconfigure via
#     qdbus6. kdeglobals is persistent, so the previous value is saved
#     persistently too, in ${XDG_STATE_HOME:-~/.local/state}/bass/boost-kde-prev,
#     and restored on off (or the key deleted if it was unset). After a crash or
#     reboot `bass boost restore-session` (run at login by the user unit
#     bass-boost-restore.service) restores it when boost is off. A later
#     `boost on` never overwrites an existing prev file (so never records 0).
#   - Power profile persistence: power-profiles-daemon keeps the profile across
#     reboots, so the root half leaves /var/lib/bass/boost-profile-set and the
#     boot oneshot bass-boost-reset.service (bass-root boost-reset) sets
#     balanced when that marker exists and boost is not on.
#
# Every mechanism is idempotent and skipped with a note if its tool is
# missing. bass_boost_is_on is safe to call from other modules that source
# this file.

# Bass event sounds (bass_sound_play; a missing sound.sh only means no sound).
# shellcheck source=packages/bass-cli/lib/sound.sh
. "${BASS_LIB:-/usr/lib/bass}/sound.sh" 2>/dev/null || bass_sound_play() { :; }
# The ping stabiliser's flags (bass_net_shape_args; without net.sh: none).
# shellcheck source=packages/bass-cli/lib/net.sh
. "${BASS_LIB:-/usr/lib/bass}/net.sh" 2>/dev/null || bass_net_shape_args() { :; }
# The game fan profile setting (_fan_game_mode; without fan.sh: off).
# shellcheck source=packages/bass-cli/lib/fan.sh
. "${BASS_LIB:-/usr/lib/bass}/fan.sh" 2>/dev/null || _fan_game_mode() { echo off; }

# bass_boost_is_on: exit 0 if Bass Boost is on, 1 otherwise.
bass_boost_is_on() {
  [[ "$(bass_state_get boost)" == "on" ]]
}

_boost_note() { echo "bass boost: $*" >&2; }

# _boost_rt: user runtime dir for boost files.
_boost_rt() {
  bass_path "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bass"
}

# _boost_kde_prev: persistent file holding the pre-boost animation value.
_boost_kde_prev() {
  bass_path "${XDG_STATE_HOME:-$HOME/.local/state}/bass/boost-kde-prev"
}

# The default BOOST_PAUSE (1.4): backups, Bass's reminders and Baloo's file
# indexer (the user unit kde-baloo.service; stopping the unit works where
# `balooctl6 suspend` is known to fail while indexing, KDE bug 443693).
_BOOST_PAUSE_DEFAULT="bass-backup.timer bass-update-reminder.timer bass-clean-reminder.timer kde-baloo.service"

_boost_pause_list() {
  local l="${BASS_BOOST_PAUSE:-}"
  [[ -n "$l" ]] || l="$(bass_conf_get BOOST_PAUSE)"
  printf '%s\n' "${l:-$_BOOST_PAUSE_DEFAULT}"
}

_boost_pause_on() {
  local rt u list
  rt="$(_boost_rt)"
  mkdir -p "$rt"
  if ! command -v systemctl >/dev/null 2>&1; then
    _boost_note "systemctl not found, skipping paused units"
    return 0
  fi
  read -r -a list <<<"$(_boost_pause_list)"
  for u in "${list[@]}"; do
    [[ "$u" =~ ^[A-Za-z0-9][A-Za-z0-9@:._-]*$ ]] || continue
    if systemctl --user is-active --quiet "$u"; then
      systemctl --user stop "$u" || continue
      grep -qxF -- "$u" "$rt/boost-paused" 2>/dev/null ||
        printf '%s\n' "$u" >>"$rt/boost-paused"
    fi
  done
}

_boost_pause_off() {
  local rt u
  rt="$(_boost_rt)"
  [[ -f "$rt/boost-paused" ]] || return 0
  while IFS= read -r u; do
    [[ "$u" =~ ^[A-Za-z0-9][A-Za-z0-9@:._-]*$ ]] || continue
    if command -v systemctl >/dev/null 2>&1; then
      systemctl --user start "$u" || _boost_note "could not restart $u"
    fi
  done <"$rt/boost-paused"
  rm -f "$rt/boost-paused"
}

# _boost_holder_alive <pidfile>: 0 if it names a live `sleep` process.
_boost_holder_alive() {
  local pid
  [[ -f "$1" ]] || return 1
  pid="$(cat "$1")"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  [[ "$(cat "/proc/$pid/comm" 2>/dev/null)" == "sleep" ]]
}

_boost_gamemode_on() {
  local rt pf
  rt="$(_boost_rt)"
  pf="$rt/boost-gamemode.pid"
  if ! command -v gamemoderun >/dev/null 2>&1; then
    _boost_note "gamemoderun not found, skipping GameMode"
    return 0
  fi
  _boost_holder_alive "$pf" && return 0
  mkdir -p "$rt"
  nohup gamemoderun sleep infinity >/dev/null 2>&1 &
  printf '%s\n' "$!" >"$pf"
  disown 2>/dev/null || true
}

_boost_gamemode_off() {
  local pf
  pf="$(_boost_rt)/boost-gamemode.pid"
  if _boost_holder_alive "$pf"; then
    kill "$(cat "$pf")" 2>/dev/null || true
  fi
  rm -f "$pf"
}

_boost_kde_on() {
  local pf prev
  pf="$(_boost_kde_prev)"
  if ! command -v kwriteconfig6 >/dev/null 2>&1; then
    _boost_note "kwriteconfig6 not found, skipping KDE effects"
    return 0
  fi
  mkdir -p "${pf%/*}"
  if [[ ! -f "$pf" ]]; then
    prev=""
    if command -v kreadconfig6 >/dev/null 2>&1; then
      prev="$(kreadconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor)"
    fi
    printf '%s\n' "${prev:-unset}" >"$pf"
  fi
  kwriteconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor 0
  _boost_kde_reload
}

_boost_kde_off() {
  local pf prev
  pf="$(_boost_kde_prev)"
  [[ -f "$pf" ]] || return 0
  prev="$(cat "$pf")"
  if command -v kwriteconfig6 >/dev/null 2>&1; then
    if [[ "$prev" == "unset" ]]; then
      kwriteconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor --delete
    else
      kwriteconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor "$prev"
    fi
    _boost_kde_reload
  fi
  rm -f "$pf"
}

# _boost_tearing_cleanup: remove every [bass-tearing-*] group (lib/
# game-tearing.sh) when no game runs (bass_game_running, lib/game-run.sh: a
# dead game's record does not count). In a subshell; never fails.
_boost_tearing_cleanup() {
  (
    # shellcheck source=packages/bass-cli/lib/game-run.sh
    . "${BASS_LIB:-/usr/lib/bass}/game-run.sh" 2>/dev/null || exit 0
    # shellcheck source=packages/bass-cli/lib/game-tearing.sh
    . "${BASS_LIB:-/usr/lib/bass}/game-tearing.sh" 2>/dev/null || exit 0
    bass_game_running && exit 0
    _tear_rule_remove_all || _boost_note "could not remove old tearing rules from kwinrulesrc"
  ) </dev/null
  return 0
}

_boost_kde_reload() {
  if command -v qdbus6 >/dev/null 2>&1; then
    qdbus6 org.kde.KWin /KWin reconfigure >/dev/null 2>&1 || true
  fi
}

# _boost_fully_on: Boost state is on AND this session's GameMode holder lives
# (when GameMode is installed). /run/bass/boost survives a logout, the holder
# does not; state without a holder is repaired by a full `boost on`.
_boost_fully_on() {
  bass_boost_is_on || return 1
  command -v gamemoderun >/dev/null 2>&1 || return 0
  _boost_holder_alive "$(_boost_rt)/boost-gamemode.pid"
}

# What this Boost wants from the root half. Boost by hand wants everything;
# a game's Boost (--game) only what the game asked for.
_BOOST_SCHED=1
_BOOST_GPU_LOCK=1
_BOOST_GAME=0

# _boost_root_args: print the bass-root boost-on flags, one word per line.
_boost_root_args() {
  ((_BOOST_GAME)) && echo --game
  ((_BOOST_SCHED)) && echo --sched
  ((_BOOST_GPU_LOCK)) && echo --gpu-lock
  bass_net_shape_args
  [[ "$(_fan_game_mode)" == off ]] || echo --fans
  return 0
}

# _boost_locked <fn> [args]: run <fn> under the shared Boost lock (blocking;
# with _boost_wait=<seconds> set, give up after that and return 1, <fn> not run).
# <fn> runs in a subshell without the lock's fd, so nothing it leaves running
# (the GameMode holder) keeps the lock; the lock is held until <fn> is done.
# Without flock it just runs.
_boost_locked() {
  local rt fd="" rc=0
  rt="$(_boost_rt)"
  if command -v flock >/dev/null 2>&1 && mkdir -p "$rt" && exec {fd}>"$rt/boost.lock"; then
    if [[ -n "${_boost_wait:-}" ]]; then
      flock -E 75 -w "$_boost_wait" "$fd" || rc=$?
      if ((rc == 75)); then
        exec {fd}>&-
        _boost_note "another Boost change is still running; Boost was not turned on"
        return 1
      fi
      ((rc == 0)) || _boost_note "could not take the Boost lock, going on without it"
      rc=0
    else
      flock "$fd" || _boost_note "could not take the Boost lock, going on without it"
    fi
    ("$@") {fd}>&- || rc=$?
    exec {fd}>&-
    return "$rc"
  fi
  ("$@") || rc=$?
  return "$rc"
}

# Turning on waits at most BASS_BOOST_LOCK_WAIT seconds (default 30): bass-game
# runs it before the game starts. Turning off waits however long, so an undo is
# never lost.
_boost_on() {
  local _boost_wait="${BASS_BOOST_LOCK_WAIT:-30}"
  [[ "$_boost_wait" =~ ^[0-9]{1,4}$ ]] || _boost_wait=30
  _boost_locked _boost_on_locked
}
_boost_off() {
  local _boost_wait=""
  _boost_locked _boost_off_locked
}

_boost_on_locked() {
  local args=()
  # Already fully on: nothing to do, no pkexec, no sound (like Show Mode).
  # A second game changes nothing either: the first one's choices stay.
  if _boost_fully_on; then
    echo "Bass Boost: on"
    return 0
  fi
  mapfile -t args < <(_boost_root_args)
  # Privileged half first: if auth is refused nothing user-side is touched.
  bass_root boost-on "${args[@]}" || bass_die 1 "could not enable Bass Boost (privileged step failed)"
  _boost_pause_on
  _boost_gamemode_on
  _boost_kde_on
  bass_sound_play bass-boost-on
  echo "Bass Boost: on"
}

_boost_off_locked() {
  local rc=0
  bass_root boost-off || rc=1
  _boost_kde_off
  _boost_gamemode_off
  _boost_pause_off
  if ((rc)); then
    bass_die 1 "privileged part of Bass Boost off failed"
  fi
  bass_sound_play bass-boost-off
  echo "Bass Boost: off"
}

# _boost_toggle: Boost by hand (the Meta+Shift+B shortcut and the panel
# button, both org.bass.boost-toggle.desktop): flip it, show Plasma's OSD; the
# on/off sound comes from _boost_on/_boost_off. A press while another toggle
# is still working (pkexec, KWin) does nothing, so a double press cannot flip
# twice or run on and off at once ($XDG_RUNTIME_DIR/bass/toggle.lock).
# A hand choice that worked wins over a game's automatic Boost: the game no
# longer switches it off when it exits (bin/bass-game's game-boost.owned
# marker is dropped); a failed toggle leaves the marker alone.
_boost_toggle() {
  local rc=0 rt lockfd=""
  rt="$(_boost_rt)"
  mkdir -p "$rt" || return 1
  if command -v flock >/dev/null 2>&1; then
    exec {lockfd}>"$rt/toggle.lock" || return 1
    flock -n "$lockfd" || return 0
  fi
  if bass_boost_is_on; then
    (_boost_off) {lockfd}>&- || rc=$?
    if ((rc)); then
      bass_osd bass-boost-on "Bass Boost couldn't turn off"
    else
      bass_osd bass-boost-off "Bass Boost off"
    fi
  else
    (_boost_on) {lockfd}>&- || rc=$? # the GameMode holder must not keep the lock
    if ((rc)); then
      bass_osd bass-boost-off "Bass Boost couldn't turn on"
    else
      bass_osd bass-boost-on "Bass Boost on"
    fi
  fi
  ((rc)) || rm -f "$rt/game-boost.owned"
  return "$rc"
}

# _boost_key: the Boost key (Meta+Shift+B by default): the one set in System
# Settings > Shortcuts, else the shipped kglobalaccel file's, else "none".
_boost_key() {
  local k="" f
  k="$(kreadconfig6 --file kglobalshortcutsrc --group services --group org.bass.boost-toggle.desktop \
    --key _launch 2>/dev/null)"
  if [[ -z "$k" ]]; then
    f="$(bass_path /usr/share/kglobalaccel/org.bass.boost-toggle.desktop)"
    [[ -f "$f" ]] && k="$(sed -n 's/^X-KDE-Shortcuts=//p' "$f" | head -n1)"
  fi
  printf '%s\n' "${k:-none}"
}

# _boost_game_running: 0 if a game runs (bass_game_running, lib/game-run.sh).
# Without game-run.sh Bass cannot tell, so it counts as running.
_boost_game_running() {
  (
    # shellcheck source=packages/bass-cli/lib/game-run.sh
    . "${BASS_LIB:-/usr/lib/bass}/game-run.sh" 2>/dev/null || exit 0
    bass_game_running
  ) </dev/null
}

# _boost_restore_session: login-time cleanup (the user unit
# bass-boost-restore.service), in an active session.
#  - A game's Boost left on: the game's session ended (log out, session
#    crash) before its teardown could run root boost-off (polkit allows it
#    only from an active session), and the runtime dir with the game's
#    .owned marker is gone, so no later game would turn it off. When
#    /run/bass/boost-by says a game turned it on and no game runs, a full
#    `boost off` undoes every record now. Boost by hand stays on.
#  - Boost off: KDE animations left reduced and tearing rules of games that
#    are gone (after a crash or reboot) are put back.
_boost_restore_session() {
  local rc=0
  if bass_boost_is_on; then
    [[ "$(bass_state_get boost-by)" == game ]] || return 0
    _boost_game_running && return 0
    _boost_note "a game's Boost was left on after the last session; turning it off"
    BASS_SOUND_QUIET=1 _boost_off >/dev/null || rc=1
    bass_boost_is_on && return 1
  fi
  _boost_kde_off
  _boost_tearing_cleanup
  return "$rc"
}

# _boost_restore_hear: the same login unit brings the 7.1 sound up to date
# after an upgrade (bass_hear_login). Best effort, in a subshell: nothing in
# it can stop or fail the Boost cleanup.
_boost_restore_hear() {
  (
    # shellcheck source=packages/bass-cli/lib/audio-hear.sh
    . "${BASS_LIB:-/usr/lib/bass}/audio-hear.sh" && bass_hear_login
  ) || true
}

bass_boost_main() {
  local action="" json=0 game=0 sched=0 gpu=0 a
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      --game) game=1 ;;
      --sched) sched=1 ;;
      --gpu-lock) gpu=1 ;;
      -*) action=bad ;;
      *) [[ -z "$action" ]] && action="$a" ;;
    esac
  done
  # A game's Boost: only what the game asked for. By hand: everything.
  if ((game)); then
    _BOOST_GAME=1
    _BOOST_SCHED=$sched
    _BOOST_GPU_LOCK=$gpu
  fi
  case "$action" in
    on) _boost_on ;;
    off) _boost_off ;;
    toggle) _boost_toggle ;;
    restore-session)
      local rc=0
      _boost_restore_session || rc=$?
      _boost_restore_hear
      return "$rc"
      ;;
    status)
      local on=false
      bass_boost_is_on && on=true
      if ((json)); then
        bass_json boost "$on" key:str "$(_boost_key)"
      elif [[ "$on" == true ]]; then
        echo "Bass Boost: on"
      else
        echo "Bass Boost: off"
      fi
      ;;
    *)
      echo "Usage: bass boost on [--game [--sched] [--gpu-lock]]|off|toggle|status|restore-session [--json]" >&2
      return 2
      ;;
  esac
}
