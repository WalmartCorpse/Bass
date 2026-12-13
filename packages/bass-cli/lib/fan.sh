#!/usr/bin/env bash
# bass fan on|off|status [--json] - fan control (spec: "Fan control").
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
#  status  {"control":bool,"daemon":bool,"driver":bool}
#       control = daemon enabled at boot, daemon = running now,
#       driver = it87 loaded.

_fan_status() {
  local json="$1" control=false daemon=false driver=false
  if command -v systemctl >/dev/null 2>&1; then
    systemctl is-enabled --quiet coolercontrold.service 2>/dev/null && control=true
    systemctl is-active --quiet coolercontrold.service 2>/dev/null && daemon=true
  fi
  [[ -d "$(bass_path /sys/module/it87)" ]] && driver=true
  if ((json)); then
    bass_json control "$control" daemon "$daemon" driver "$driver"
  else
    if [[ "$control" == true ]]; then
      echo "Fan control: CoolerControl (daemon $([[ "$daemon" == true ]] && echo running || echo stopped))"
    else
      echo "Fan control: BIOS curves (bass fan on to use CoolerControl)"
    fi
    echo "Motherboard fan driver (it87): $([[ "$driver" == true ]] && echo loaded || echo not loaded)"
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
      ;;
    off)
      bass_root fan-off || bass_die 1 "could not turn off fan control"
      echo "Fan control: off (BIOS fan curves)."
      ;;
    status) _fan_status "$json" ;;
    *)
      echo "Usage: bass fan on|off|status [--json]" >&2
      return 2
      ;;
  esac
}
