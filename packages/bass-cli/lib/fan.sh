#!/usr/bin/env bash
# bass fan on|off|link|status [--json] - fan control (spec: "Fan control").
# shellcheck shell=bash
#
# Off by default, so nothing runs in the background: the BIOS fan curves
# (Gigabyte Smart Fan) control the fans, exactly as without an OS.
#
#  on   (bass-root fan-on) loads the it87 driver now and at boot
#       (/etc/modules-load.d/bass-it87.conf; options in
#       /usr/lib/modprobe.d/bass-it87.conf) and enables CoolerControl's daemon
#       (coolercontrold.service). Then open CoolerControl to make fan curves;
#       it shows CPU/GPU temperatures and fan speeds and also drives the
#       RTX 4070's fans. Suggested modes: Quiet, Balanced, Performance.
#  off  (bass-root fan-off) disables the daemon and the driver autoload. When
#       coolercontrold stops, the fans go back to BIOS control.
#  link (bass-root fan-link) makes Bass Boost switch the fan curves. Bass Boost
#       and Show Mode set the "performance" power profile and Bass Boost off
#       sets "balanced"; CoolerControl switches to the Mode mapped to the
#       active power profile. link maps the Modes named Performance, Balanced
#       and Quiet (made in CoolerControl, with your curves) to the profiles
#       performance, balanced and power-saver. No extra Bass process: the
#       switch happens inside coolercontrold. CoolerControl holds the
#       Performance curve 10 s after Boost ends so the PC can shed heat.
#  status  {"control":bool,"daemon":bool,"driver":bool,"boost_link":bool,
#           "game":"ready|coolercontrol|off|failed","game_reason":"..."}
#       control = daemon enabled at boot, daemon = running now,
#       driver = it87 loaded, boost_link = a Mode is mapped to "performance",
#       game = the game fan profile (below), game_reason = why it failed
#       last time (from /run/bass/fan-game-failed; "" otherwise).
#
# Game fan profile (1.4 item 14). The IT8688E's own automatic curve cannot be
# changed from Linux (it87: automatic "Smart Guardian" control is only
# implemented for older chips), so while a game runs Bass Boost starts a small
# root loop as the transient unit bass-fan-game (bass-root fan-game-on,
# libexec/bass-fan-game). It drives the case fan headers with the curve in
# _fan_duty and, on any stop (normal, crash, kill, the loop dying), its
# ExecStopPost writes the saved pwmN_enable values back: the BIOS curve. A
# reboot needs nothing (transient unit, /run; the BIOS re-initialises the chip
# at POST). Skipped entirely while coolercontrold is active; a header that is
# not on the BIOS curve (pwmN_enable < 2: someone else's manual control, or
# full speed) is never taken. bass.conf FAN_GAME=auto|off.

# CPU_FAN header of the B550I AORUS PRO AX: it stays on the BIOS curve.
BASS_FAN_CPU_HEADER=1 # expected fan1; confirm with D14 (docs/RELEASE-CHECKS.md)
# FAN_GAME default. If D14 fails on the PC, change this one line to off.
BASS_FAN_GAME_DEFAULT=auto
# Curve: BASS_FAN_MIN_PCT up to BASS_FAN_LOW_C, linear to 100% at BASS_FAN_HIGH_C.
BASS_FAN_MIN_PCT=40
BASS_FAN_LOW_C=45
BASS_FAN_HIGH_C=75
# The loop's record and failure note (root).
_FAN_GAME_DIR=/run/bass/fan-game
_FAN_GAME_FAILED=/run/bass/fan-game-failed

# _fan_game_mode: auto|off (bass.conf FAN_GAME).
_fan_game_mode() {
  bass_conf_choice FAN_GAME "$BASS_FAN_GAME_DEFAULT" auto off
}

# _fan_duty <temp_c> <prev_pct> <floor_pct>: the duty (percent) for one step.
# 40% up to 45 °C, linear to 100% at 75 °C; it never drops more than 10
# points below the previous step, never goes below <floor_pct> (what the
# header ran at when the game started) and never below BASS_FAN_MIN_PCT.
_fan_duty() {
  local t="$1" prev="$2" floor="$3" pct
  if ((t <= BASS_FAN_LOW_C)); then
    pct=$BASS_FAN_MIN_PCT
  elif ((t >= BASS_FAN_HIGH_C)); then
    pct=100
  else
    pct=$((BASS_FAN_MIN_PCT + (t - BASS_FAN_LOW_C) * (100 - BASS_FAN_MIN_PCT) / (BASS_FAN_HIGH_C - BASS_FAN_LOW_C)))
  fi
  ((pct < prev - 10)) && pct=$((prev - 10))
  ((pct < floor)) && pct=$floor
  ((pct < BASS_FAN_MIN_PCT)) && pct=$BASS_FAN_MIN_PCT
  ((pct > 100)) && pct=100
  echo "$pct"
}

# _fan_hwmon <name>: path of the first hwmon whose name file says <name>.
_fan_hwmon() {
  local h n
  for h in "$(bass_path /sys/class/hwmon)"/hwmon*; do
    [[ -r "$h/name" ]] || continue
    IFS= read -r n <"$h/name" || [[ -n "$n" ]] || continue
    [[ "$n" == "$1" ]] && { echo "$h"; return 0; }
  done
  return 1
}

# _fan_it8688: path of the IT8688E hwmon (it87 driver).
_fan_it8688() { _fan_hwmon it8688; }

# _fan_read_int <file>: print its value if it is a plain (signed) integer.
_fan_read_int() {
  local v
  [[ -r "$1" ]] || return 1
  IFS= read -r v <"$1" || [[ -n "$v" ]] || return 1
  [[ "$v" =~ ^-?[0-9]+$ ]] || return 1
  echo "$v"
}

# _fan_game_temp <it8688 path>: the hottest of CPU Tctl (k10temp temp1_input)
# and every sane it8688 temp*_input (0 < T < 110 °C), in whole °C. Fails
# when no sane value can be read.
_fan_game_temp() {
  local k f v max=""
  if k="$(_fan_hwmon k10temp)"; then
    set -- "$k/temp1_input" "$1"/temp*_input
  else
    set -- "$1"/temp*_input
  fi
  for f in "$@"; do
    v="$(_fan_read_int "$f")" || continue
    ((v > 0 && v < 110000)) || continue
    if [[ -z "$max" ]] || ((v > max)); then max=$v; fi
  done
  [[ -n "$max" ]] || return 1
  echo $(((max + 500) / 1000))
}

# _fan_game_headers <it8688 path>: the headers Bass may drive, one line,
# space-separated: every pwmN whose fanN_input reads above 0 rpm and whose
# pwmN_enable is a BIOS automatic mode (>= 2), except BASS_FAN_CPU_HEADER.
_fan_game_headers() {
  local p n e rpm out=()
  for p in "$1"/pwm[0-9]; do
    n="${p##*pwm}"
    ((n == BASS_FAN_CPU_HEADER)) && continue
    e="$(_fan_read_int "$1/pwm${n}_enable")" || continue
    ((e >= 2)) || continue
    rpm="$(_fan_read_int "$1/fan${n}_input")" || continue
    ((rpm > 0)) || continue
    out+=("$n")
  done
  echo "${out[*]}"
}

# _fan_game_note_failed <reason>: keep a one-line reason for status (root).
_fan_game_note_failed() {
  local f
  f="$(bass_path "$_FAN_GAME_FAILED")"
  { mkdir -p "${f%/*}" && printf '%s\n' "$1" >"$f"; } 2>/dev/null || true
}

# _fan_game_restore: write each saved pwmN_enable back (the BIOS curve) and
# drop that saved value, so a second restore never touches the chip again.
# Only values 2-9 (automatic modes, the only ones fan-game-on takes) are
# written. If the it8688 hwmon is gone (it87 unloaded mid-game, e.g. by
# `bass fan off`), it87 is loaded again first (and marked it87-loaded when it
# was not loaded, so fan-game-off unloads it). Non-zero if anything could not
# be handed back; the saved values that were not written stay for a retry.
_fan_game_restore() {
  local d it f n v rc=0 had=0
  d="$(bass_path "$_FAN_GAME_DIR")"
  [[ -d "$d" ]] || return 0
  set -- "$d"/enable.[0-9]
  [[ -e "$1" ]] || return 0
  if ! it="$(_fan_it8688)"; then
    [[ -d "$(bass_path /sys/module/it87)" ]] && had=1
    modprobe it87 2>/dev/null || true
    it="$(_fan_it8688)" || return 1
    ((had)) || : >"$d/it87-loaded" 2>/dev/null || true
  fi
  for f in "$@"; do
    n="${f##*.}"
    ((n == BASS_FAN_CPU_HEADER)) && { rm -f "$f"; continue; }
    v="$(_fan_read_int "$f")" || { rc=1; continue; }
    [[ "$v" =~ ^[2-9]$ ]] || { rc=1; continue; }
    if echo "$v" >"$it/pwm${n}_enable"; then
      rm -f "$f"
    else
      rc=1
    fi
  done
  return "$rc"
}

# _fan_game_state: print "<game> <reason>" for status (reason may be empty).
_fan_game_state() {
  local f r=""
  if [[ "$(_fan_game_mode)" == off ]]; then
    echo off
  elif command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet coolercontrold.service 2>/dev/null; then
    echo coolercontrol
  elif f="$(bass_path "$_FAN_GAME_FAILED")" && [[ -f "$f" ]]; then
    IFS= read -r r <"$f" || true
    echo "failed $r"
  else
    echo ready
  fi
}

# _fan_game_text <game>: the owner's line for the game fan profile.
_fan_game_text() {
  case "$1" in
    ready) echo "Fans: case fans ramp earlier while you play" ;;
    coolercontrol) echo "Fans: CoolerControl decides (bass fan link)" ;;
    off) echo "Fans: BIOS curve (Bass fan profile switched off)" ;;
    timeout) echo "Fans: not known right now (the fan check did not answer in time)" ;;
    *) echo "Fans: BIOS curve (fan check failed)" ;;
  esac
}

# _fan_boost_linked: 0 if CoolerControl maps a Mode to the performance profile.
_fan_boost_linked() {
  local conf
  conf="$(bass_path /etc/coolercontrol/config.toml)"
  [[ -r "$conf" ]] || return 1
  awk '/^[[:space:]]*\[/ { s = ($0 ~ /^[[:space:]]*\[power_profile_modes\]/) }
       s && /^[[:space:]]*"?performance"?[[:space:]]*=[[:space:]]*"[^"]+"/ { found = 1 }
       END { exit !found }' "$conf"
}

_fan_status() {
  local json="$1" control=false daemon=false driver=false link=false game reason=""
  if command -v systemctl >/dev/null 2>&1; then
    systemctl is-enabled --quiet coolercontrold.service 2>/dev/null && control=true
    systemctl is-active --quiet coolercontrold.service 2>/dev/null && daemon=true
  fi
  [[ -d "$(bass_path /sys/module/it87)" ]] && driver=true
  _fan_boost_linked && link=true
  game="$(_fan_game_state)"
  [[ "$game" == "failed "* ]] && reason="${game#failed }"
  game="${game%% *}"
  if ((json)); then
    bass_json control "$control" daemon "$daemon" driver "$driver" boost_link "$link" \
      game:str "$game" game_reason:str "$reason"
  else
    _fan_game_text "$game"
    [[ -n "$reason" ]] && echo "  ($reason)"
    if [[ "$control" == true ]]; then
      echo "Fan control: CoolerControl (daemon $([[ "$daemon" == true ]] && echo running || echo stopped))"
    else
      echo "Fan control: BIOS curves (bass fan on to use CoolerControl)"
    fi
    echo "Motherboard fan driver (it87): $([[ "$driver" == true ]] && echo loaded || echo not loaded)"
    if [[ "$link" == true ]]; then
      echo "Bass Boost switches the fans to your Performance curve."
    else
      echo "Bass Boost does not change the fan curve yet (make a Performance Mode in CoolerControl, then: bass fan link)."
    fi
  fi
}

bass_fan_main() {
  local action="" json=0 a
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) [[ -z "$action" ]] && action="$a" ;;
    esac
  done
  case "$action" in
    on)
      bass_root fan-on || bass_die 1 "could not turn on fan control"
      echo "Fan control: on. Open CoolerControl to set your fan curves."
      echo "Then make Modes named Quiet, Balanced and Performance and run: bass fan link"
      ;;
    link)
      bass_root fan-link
      case $? in
        0) echo "Fan curves linked: Bass Boost uses Performance, normal use Balanced, power saver Quiet." ;;
        3) bass_die 3 "make a Mode named Performance in CoolerControl first (Modes page), then run bass fan link again" ;;
        *) bass_die 1 "could not link the fan Modes" ;;
      esac
      ;;
    off)
      bass_root fan-off || bass_die 1 "could not turn off fan control"
      echo "Fan control: off (BIOS fan curves)."
      ;;
    status) _fan_status "$json" ;;
    *)
      echo "Usage: bass fan on|off|link|status [--json]" >&2
      return 2
      ;;
  esac
}
