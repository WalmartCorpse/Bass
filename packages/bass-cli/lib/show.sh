#!/usr/bin/env bash
# bass show on|off|status [--json] - Show Mode: prepare the PC for grandMA3
# programming.
# shellcheck shell=bash
#
# On: no sleep, no screen blanking / screen saver, performance power profile,
# notifications silenced. Off restores all of it. Work is split like Bass Boost
# (lib/boost.sh) by who can reach what:
#
#  Root half (bass-root show-on / show-off, via pkexec):
#   - Power profile: shares boost's powerprofilesctl code (_profile_performance
#     and _profile_release in bass-root). If Bass Boost is on, show off leaves
#     the profile alone, and boost off leaves it alone while Show Mode is on.
#   - State: /run/bass/show (tmpfs, so a reboot comes back "off").
#
#  User half (this file): ONE holder process, a process group of its own, PID in
#  $XDG_RUNTIME_DIR/bass/show-holder (runtime dir: gone after reboot/logout):
#
#    systemd-inhibit --what=sleep:idle --who=Bass --why="Show Mode" --mode=block \
#      kde-inhibit --power --screenSaver  bass-show-hold
#
#   - systemd-inhibit takes a logind "sleep" + "idle" block inhibitor for as long
#     as it lives: no suspend, no logind idle action. Used because it is the
#     documented, stable CLI for holding one.
#   - Whether KDE PowerDevil / kscreenlocker honour a logind *idle* inhibitor
#     for screen dimming and locking is not something we could verify without
#     the real desktop, so KDE is asked directly as well: kde-inhibit (from
#     kde-cli-tools, part of Plasma) holds org.freedesktop.PowerManagement.Inhibit
#     (--power: no sleep, no dimming/DPMS) and org.freedesktop.ScreenSaver.Inhibit
#     (--screenSaver: no idle lock, no screen saver) while its child runs.
#     Release-check item: confirm the screen stays on with Show Mode on.
#   - Do Not Disturb: the child of kde-inhibit is libexec/bass-show-hold, which
#     calls org.freedesktop.Notifications.Inhibit (implemented by Plasma's
#     notification server) and sleeps. That inhibition is tied to the bus
#     connection of a live process, so it cannot outlive Show Mode, unlike
#     writing plasmanotifyrc, which persists and would need crash cleanup.
#     (kde-inhibit has no notifications switch we can rely on; a plain `gdbus
#     call` would drop the inhibition the moment it exits.)
#   - Off: SIGTERM to the whole group (systemd-inhibit's children are not
#     killed with it), only if /proc says the PID is still systemd-inhibit.
#
# Every mechanism is idempotent and skipped with a note if its tool is missing.

# Bass event sounds (bass_sound_play; a missing sound.sh only means no sound).
# shellcheck source=packages/bass-cli/lib/sound.sh
. "${BASS_LIB:-/usr/lib/bass}/sound.sh" 2>/dev/null || bass_sound_play() { :; }

# bass_show_is_on: exit 0 only if Show Mode is really on: the root state says on
# AND this session's holder is alive. /run/bass/show survives a logout (only a
# reboot clears it) while the holder lives in the user runtime dir, so state
# without a holder is stale: nothing is inhibiting, so it counts as off.
# `show on` then re-establishes the holder and `show off` cleans the root state.
bass_show_is_on() {
  [[ "$(bass_state_get show)" == "on" ]] &&
    _show_holder_alive "$(_show_rt)/show-holder"
}

_show_note() { echo "bass show: $*" >&2; }

_show_rt() {
  bass_path "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bass"
}

# _show_holder_alive <pidfile>: 0 if it names a live systemd-inhibit process.
_show_holder_alive() {
  local pid
  [[ -f "$1" ]] || return 1
  pid="$(cat "$1")"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  [[ "$(cat "/proc/$pid/comm" 2>/dev/null)" == "systemd-inhibit" ]]
}

_show_holder_on() {
  local rt pf hold cmd _
  rt="$(_show_rt)"
  pf="$rt/show-holder"
  if ! command -v systemd-inhibit >/dev/null 2>&1; then
    _show_note "systemd-inhibit not found, skipping sleep and screen blanking"
    return 0
  fi
  _show_holder_alive "$pf" && return 0
  mkdir -p "$rt"
  hold="${BASS_LIBEXEC:-/usr/lib/bass}/bass-show-hold"
  cmd=()
  if command -v kde-inhibit >/dev/null 2>&1; then
    cmd+=(kde-inhibit --power --screenSaver)
  else
    _show_note "kde-inhibit not found, skipping the KDE screen saver inhibit"
  fi
  if [[ -x "$hold" ]]; then
    cmd+=("$hold")
  else
    _show_note "$hold not found, skipping Do Not Disturb"
    cmd+=(sleep infinity)
  fi
  nohup setsid systemd-inhibit --what=sleep:idle --who=Bass --why="Show Mode" \
    --mode=block "${cmd[@]}" >/dev/null 2>&1 3>&- &
  printf '%s\n' "$!" >"$pf"
  disown 2>/dev/null || true
  # The forked shell becomes systemd-inhibit via exec; wait (max 2 s) until it
  # has, so an immediate second `show on` or `show off` sees a live holder.
  for _ in $(seq 1 40); do
    _show_holder_alive "$pf" && return 0
    sleep 0.05
  done
  _show_note "the sleep inhibitor did not start"
  rm -f "$pf"
}

_show_holder_off() {
  local pf pid
  pf="$(_show_rt)/show-holder"
  if _show_holder_alive "$pf"; then
    pid="$(cat "$pf")"
    # The holder is a group leader (setsid): signal the group so the
    # kde-inhibit and bass-show-hold children go with it.
    kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
  fi
  rm -f "$pf"
}

_show_on() {
  # Already fully on (root state and live holder): nothing to do, no pkexec.
  if bass_show_is_on; then
    echo "Show Mode: on"
    return 0
  fi
  # Privileged half first: if auth is refused nothing user-side is touched.
  local power
  power="$(bass_conf_get SHOW_POWER | tail -n1)"
  if [[ "$power" == balanced ]]; then
    bass_root show-on balanced || bass_die 1 "could not enable Show Mode (privileged step failed)"
  else
    bass_root show-on || bass_die 1 "could not enable Show Mode (privileged step failed)"
  fi
  _show_holder_on
  bass_sound_play bass-show-mode
  echo "Show Mode: on"
}

_show_off() {
  local rc=0
  bass_root show-off || rc=1
  _show_holder_off
  if ((rc)); then
    bass_die 1 "privileged part of Show Mode off failed"
  fi
  echo "Show Mode: off"
}

bass_show_main() {
  local action="" json=0 a
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) [[ -z "$action" ]] && action="$a" ;;
    esac
  done
  case "$action" in
    on) _show_on ;;
    off) _show_off ;;
    power)
      # Show Mode's power profile: performance (default, Performance fans)
      # or balanced (quieter fans while programming).
      local p
      for p in "$@"; do [[ "$p" == performance || "$p" == balanced ]] && break; p=""; done
      [[ -n "$p" ]] || { echo "Usage: bass show power performance|balanced" >&2; return 2; }
      bass_conf_set SHOW_POWER "$p" || bass_die 1 "could not save the setting"
      echo "Show Mode power profile: $p (used the next time Show Mode turns on)"
      ;;
    status)
      local on=false pw
      bass_show_is_on && on=true
      pw="$(bass_conf_get SHOW_POWER | tail -n1)"
      [[ "$pw" == balanced ]] || pw=performance
      if ((json)); then
        bass_json show "$on" power "$pw"
      else
        echo "Show Mode: $([[ "$on" == true ]] && echo on || echo off)"
      fi
      ;;
    *)
      echo "Usage: bass show on|off|status [--json] | power performance|balanced" >&2
      return 2
      ;;
  esac
}
