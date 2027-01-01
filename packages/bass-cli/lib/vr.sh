#!/usr/bin/env bash
# bass vr setup | on [usb] | off | check | status [--json] - PC VR (Quest 2).
# shellcheck shell=bash
#
# WiVRn streams to the headset. Bass uses its Flatpak from Flathub: it is
# built by WiVRn itself and has the two SteamVR stand-ins (xrizer,
# OpenComposite) inside, so SteamVR is not needed.
#  setup   installs that Flatpak and signs this PC in to Tailscale
#  on      over Wi-Fi, through Tailscale: bass-root vr-on tailscale (firewall
#          for the owner's own devices only, packet priority), then WiVRn's
#          window as the user unit bass-vr. The headset connects to this PC's
#          Tailscale address; WiVRn announces nothing on the local network
#  on usb  over the cable: WiVRn's window does it all with adb
#  off     closes it; bass-root vr-off undoes exactly what vr-on did. Closing
#          WiVRn's window does the same (the unit's ExecStopPost)
#  check   ten Tailscale pings to the headset: direct or through a relay
#          server on the internet, how long, how even
# While it runs, bin/bass-game gives every game what WiVRn asks for as a Steam
# launch option (bass_vr_env; WiVRn server/main.cpp steam_command), and leaves
# out the second-monitor HUD.

_VR_APP=io.github.wivrn.wivrn
_VR_UNIT=bass-vr

_vr_installed() { command -v flatpak >/dev/null 2>&1 && flatpak info "$_VR_APP" >/dev/null 2>&1; }
_vr_record() { printf '%s/vr\n' "$(bass_path /run/bass)"; }
# _vr_how: tailscale | usb while VR is on, else nothing.
_vr_how() { sed -n 's/^on \(tailscale\|usb\)$/\1/p' "$(_vr_record)" 2>/dev/null | head -n1; }
# bass_vr_running: vr-on's record is there (no program is started to ask: every
# game start runs this).
bass_vr_running() { [[ -f "$(_vr_record)" ]]; }
# _vr_address: this PC's Tailscale address; 1 when it is not signed in.
_vr_address() { tailscale ip -4 2>/dev/null | grep -m1 -E '^100\.[0-9.]+$'; }

# bass_vr_env: let a game's container reach WiVRn. Its files are added to
# whatever the launch options already share.
bass_vr_env() {
  local d
  export PRESSURE_VESSEL_IMPORT_OPENXR_1_RUNTIMES=1
  d="/var/lib/flatpak/app/$_VR_APP"
  [[ -d "$(bass_path "$d")" ]] || return 0 # a per-user install is in the home folder, which is shared
  export PRESSURE_VESSEL_FILESYSTEMS_RW="${PRESSURE_VESSEL_FILESYSTEMS_RW:+$PRESSURE_VESSEL_FILESYSTEMS_RW:}$d"
}

# _vr_quiet: "publish-service": null in WiVRn's settings, unless the owner set
# it: no name on the local network (and no need for avahi). Other settings and
# a file that is not JSON are left as they are.
_vr_quiet() {
  local f tmp
  f="$(bass_path "$HOME/.var/app/$_VR_APP/config/wivrn/config.json")"
  mkdir -p "${f%/*}" || return 1
  [[ -s "$f" ]] || echo '{}' >"$f"
  jq -e 'type == "object" and (has("publish-service") | not)' "$f" >/dev/null 2>&1 || return 0
  tmp="$(mktemp "$f.XXXXXX")" || return 1
  if jq '. + {"publish-service": null}' "$f" >"$tmp" && mv -f "$tmp" "$f"; then return 0; fi
  rm -f "$tmp"
  return 1
}

_vr_setup() {
  command -v flatpak >/dev/null 2>&1 || bass_die 3 "Flatpak is not installed"
  if ! _vr_installed; then
    echo "Installing WiVRn (about 1 GB with what it needs)..."
    flatpak install -y --system flathub "$_VR_APP" || bass_die 1 "could not install WiVRn (is the internet connected?)"
  fi
  if command -v tailscale >/dev/null 2>&1; then
    systemctl is-active --quiet tailscaled.service || sudo systemctl start tailscaled.service
    if ! _vr_address >/dev/null; then
      echo "Sign this PC in to Tailscale: open the link that appears."
      sudo tailscale up || echo "Not signed in. VR with the USB cable works without it." >&2
    fi
  fi
  cat <<'TEXT'
The PC is ready. In the headset, once:
  1. Install WiVRn from the Meta store.
  2. For Wi-Fi: install Tailscale and sign in with the same account (how: the
     Bass guide, docs/INSTALL.md, "VR (Quest 2)"). The USB cable needs no Tailscale.
Then Control Center > Extras > VR, or: bass vr on      (Wi-Fi)
                                       bass vr on usb  (cable)
TEXT
}

_vr_on() {
  local how="$1" addr="" i
  _vr_installed || bass_die 1 "set it up first: bass vr setup"
  if bass_vr_running; then
    [[ "$(_vr_how)" == "$how" ]] || bass_die 1 "VR is already on the other way. Turn it off first: bass vr off"
    _vr_status 0
    return 0
  fi
  if [[ "$how" == tailscale ]]; then
    command -v tailscale >/dev/null 2>&1 || bass_die 3 "Tailscale is not installed; use the cable: bass vr on usb"
  fi
  bass_root vr-on "$how" || bass_die 1 "could not get the network ready for the headset"
  if [[ "$how" == tailscale ]]; then
    for ((i = 0; i < 10; i++)); do # just started, it takes a moment
      addr="$(_vr_address)" && break
      sleep "${BASS_VR_SLEEP:-1}"
    done
    if [[ -z "$addr" ]]; then
      bass_root vr-off
      bass_die 1 "this PC is not signed in to Tailscale: bass vr setup"
    fi
  fi
  _vr_quiet || echo "bass vr: could not write WiVRn's settings; going on" >&2
  if ! systemd-run --user --quiet --collect --unit="$_VR_UNIT" -p "ExecStopPost=/usr/bin/bass vr off" -- \
    flatpak run "$_VR_APP"; then
    bass_root vr-off
    bass_die 1 "could not start WiVRn"
  fi
  _vr_status 0
}

_vr_off() {
  systemctl --user stop --no-block "$_VR_UNIT.service" 2>/dev/null
  bass_root vr-off || bass_die 1 "could not undo the network settings; a restart does"
  echo "VR: off"
}

# _vr_headset: the headset's Tailscale address: an online Android device whose
# name says Quest (or Oculus), else the only online Android device.
_vr_headset() {
  tailscale status --json 2>/dev/null | jq -r '
    [.Peer // {} | .[] | select(.Online and ((.OS // "") | ascii_downcase) == "android")] as $a |
    ([$a[] | select((.HostName // "") + " " + (.DNSName // "") | test("quest|oculus"; "i"))]) as $q |
    (if ($q | length) > 0 then $q[0] elif ($a | length) == 1 then $a[0] else empty end) |
    [.TailscaleIPs[]? | select(startswith("100."))][0] // empty'
}

_vr_check() {
  local ip out
  [[ "$(_vr_how)" == tailscale ]] || bass_die 1 "turn on VR over Wi-Fi first: bass vr on"
  ip="$(_vr_headset)"
  [[ -n "$ip" ]] || bass_die 1 "the headset is not on Tailscale right now. Put it on, and open Tailscale in it."
  out="$(timeout 60 tailscale ping --until-direct=false --c 10 --timeout 3s "$ip" 2>/dev/null)"
  # "pong from quest (100.1.2.3) via 192.168.1.9:41641 in 5ms" or "via DERP(ord)"
  awk '
    /^pong from / {
      n++; ms = $NF; u = ms; sub(/[0-9.]+/, "", u); ms += 0
      if (u == "s") ms *= 1000
      else if (u ~ /^(µs|us)$/) ms /= 1000
      relay = ($0 ~ /via (DERP|peer-relay)\(/)   # the last ones count: it starts on a relay
      if (relay) { far++; sum = 0; k = 0; worst = 0 } else { sum += ms; k++; if (ms > worst) worst = ms }
      if (relay) { rs += ms }
    }
    END {
      if (!n) { print "The headset does not answer. Is it awake?"; exit }
      if (!k) {
        printf "Through the internet (%d ms): this Wi-Fi keeps your devices apart, so wireless VR will not be playable here. Use the USB cable, or a router of your own.\n", rs / far
        exit
      }
      avg = sum / k
      if (avg <= 10 && worst <= 30) v = "Good for VR."
      else if (avg <= 20 && worst <= 60) v = "Playable; lower the bitrate in WiVRn if it stutters."
      else v = "Too uneven for good VR right now: the Wi-Fi is busy or weak. Use the USB cable, or try nearer the router."
      printf "Direct: %.0f ms, the slowest %.0f ms. %s\n", avg, worst, v
    }' <<<"$out"
}

_vr_status() {
  local inst=false run=false how text addr=""
  _vr_installed && inst=true
  how="$(_vr_how)"
  if bass_vr_running; then
    run=true
    if [[ "$how" == usb ]]; then
      text="VR: on, with the USB cable. Plug the headset in and connect it in WiVRn's window."
    else
      addr="$(_vr_address)"
      text="VR: on. In WiVRn in the headset, connect to ${addr:-the Tailscale address of this PC}."
    fi
  elif [[ "$inst" == true ]]; then text="VR: off"
  else text="VR: not set up"
  fi
  if (($1)); then
    bass_json installed "$inst" on "$run" how:str "$how" text:str "$text"
  else
    echo "$text"
  fi
}

bass_vr_main() {
  local json=0 a
  local -a args=()
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) args+=("$a") ;;
    esac
  done
  case "${args[0]:-}" in
    setup) _vr_setup ;;
    on)
      case "${args[1]:-wifi}" in
        wifi) _vr_on tailscale ;;
        usb) _vr_on usb ;;
        *) echo "Usage: bass vr on [usb]" >&2; return 2 ;;
      esac
      ;;
    off) _vr_off ;;
    check) _vr_check ;;
    status) _vr_status "$json" ;;
    *)
      echo "Usage: bass vr setup | on [usb] | off | check | status [--json]" >&2
      return 2
      ;;
  esac
}
