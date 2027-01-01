#!/usr/bin/env bash
# bass vr setup | on | off | status [--json] - wireless PC VR (Quest 2).
# shellcheck shell=bash
#
# WiVRn streams to the headset over Wi-Fi. Bass uses its Flatpak from Flathub:
# it is built by WiVRn itself and has the two SteamVR stand-ins (xrizer,
# OpenComposite) inside, so SteamVR is not needed.
#  setup  installs that Flatpak (asks for the password once)
#  on     bass-root vr-on (the home network may reach WiVRn, and the headset
#         finds the PC by name), then WiVRn's window as the user unit bass-vr
#  off    closes it; bass-root vr-off undoes exactly what vr-on did. Closing
#         WiVRn's window does the same (the unit's ExecStopPost).
# While it runs, bin/bass-game gives every game what WiVRn asks for as a Steam
# launch option (bass_vr_env; WiVRn server/main.cpp steam_command), and leaves
# out the second-monitor HUD.

_VR_APP=io.github.wivrn.wivrn
_VR_UNIT=bass-vr

_vr_installed() { command -v flatpak >/dev/null 2>&1 && flatpak info "$_VR_APP" >/dev/null 2>&1; }
# bass_vr_running: vr-on's record is there (no program is started to ask: every
# game start runs this).
bass_vr_running() { [[ -f "$(bass_path /run/bass)/vr" ]]; }

# bass_vr_env: let a game's container reach WiVRn. Its files are added to
# whatever the launch options already share.
bass_vr_env() {
  local d
  export PRESSURE_VESSEL_IMPORT_OPENXR_1_RUNTIMES=1
  d="/var/lib/flatpak/app/$_VR_APP"
  [[ -d "$(bass_path "$d")" ]] || return 0 # a per-user install is in the home folder, which is shared
  export PRESSURE_VESSEL_FILESYSTEMS_RW="${PRESSURE_VESSEL_FILESYSTEMS_RW:+$PRESSURE_VESSEL_FILESYSTEMS_RW:}$d"
}

_vr_setup() {
  command -v flatpak >/dev/null 2>&1 || bass_die 3 "Flatpak is not installed"
  if ! _vr_installed; then
    echo "Installing WiVRn (about 1 GB with what it needs)..."
    flatpak install -y --system flathub "$_VR_APP" || bass_die 1 "could not install WiVRn (is the internet connected?)"
  fi
  cat <<'TEXT'
WiVRn is installed on the PC. Now the headset, once:
  1. In the Quest, open the Meta store, search for WiVRn and install it.
  2. On the PC: bass vr on (or Control Center > Extras > Wireless VR).
  3. In the Quest, open WiVRn, pick this PC and type the number the PC shows.
Then start a VR game from the headset's list, or from Steam.
TEXT
}

_vr_on() {
  _vr_installed || bass_die 1 "set it up first: bass vr setup"
  if bass_vr_running; then
    echo "Wireless VR: on"
    return 0
  fi
  bass_root vr-on || bass_die 1 "could not open the home network for the headset"
  if ! systemd-run --user --quiet --collect --unit="$_VR_UNIT" -p "ExecStopPost=/usr/bin/bass vr off" -- \
    flatpak run "$_VR_APP"; then
    bass_root vr-off
    bass_die 1 "could not start WiVRn"
  fi
  echo "Wireless VR: on. Open WiVRn in the headset."
}

_vr_off() {
  systemctl --user stop --no-block "$_VR_UNIT.service" 2>/dev/null
  bass_root vr-off || bass_die 1 "could not close the home network again; a restart does"
  echo "Wireless VR: off"
}

bass_vr_main() {
  local json=0 a action="" inst=false run=false text
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) if [[ -z "$action" ]]; then action="$a"; else action=bad; fi ;;
    esac
  done
  case "$action" in
    setup) _vr_setup ;;
    on) _vr_on ;;
    off) _vr_off ;;
    status)
      _vr_installed && inst=true
      bass_vr_running && run=true
      if [[ "$run" == true ]]; then text="Wireless VR: on"
      elif [[ "$inst" == true ]]; then text="Wireless VR: off"
      else text="Wireless VR: not set up"
      fi
      if ((json)); then bass_json installed "$inst" on "$run" text "$text"; else echo "$text"; fi
      ;;
    *)
      echo "Usage: bass vr setup | on | off | status [--json]" >&2
      return 2
      ;;
  esac
}
