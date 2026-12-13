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
#  status  {"control":bool,"daemon":bool,"driver":bool,"boost_link":bool}
#       control = daemon enabled at boot, daemon = running now,
#       driver = it87 loaded, boost_link = a Mode is mapped to "performance".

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
  local json="$1" control=false daemon=false driver=false link=false
  if command -v systemctl >/dev/null 2>&1; then
    systemctl is-enabled --quiet coolercontrold.service 2>/dev/null && control=true
    systemctl is-active --quiet coolercontrold.service 2>/dev/null && daemon=true
  fi
  [[ -d "$(bass_path /sys/module/it87)" ]] && driver=true
  _fan_boost_linked && link=true
  if ((json)); then
    bass_json control "$control" daemon "$daemon" driver "$driver" boost_link "$link"
  else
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
