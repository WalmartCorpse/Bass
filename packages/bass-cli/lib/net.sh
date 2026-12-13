#!/usr/bin/env bash
# bass net status [--json] - wired link speed, EEE and DNS.
# shellcheck shell=bash
#
#  status  iface      first wired NIC with a link: /sys/class/net/<if>/device
#                     exists, no wireless/ or phy80211, type 1 (ethernet),
#                     carrier 1. None: exit 3; with --json stdout is
#                     {"available":false,"reason":"no wired network link"}.
#          speed_mbps from `ethtool <if>` (null when unknown)
#          speed_ok   true at 1000 Mb/s or more; only below 1000 warns
#          eee        true if `ethtool --show-eee <if>` says "EEE status: enabled"
#          dns, dot   resolved's global DNS servers / DNSOverTLS (resolvectl)
#  The Bass defaults themselves are static files in bass-settings.

_NET_MIN_MBPS=1000

# _net_wired_iface: print the first wired NIC that has a link, exit 1 if none.
_net_wired_iface() {
  local d name
  for d in "$(bass_path /sys/class/net)"/*/; do
    [[ -d "$d" ]] || continue
    d="${d%/}"
    name="${d##*/}"
    [[ -e "$d/device" && ! -e "$d/wireless" && ! -e "$d/phy80211" ]] || continue
    [[ "$(cat "$d/type" 2>/dev/null)" == 1 ]] || continue
    [[ "$(cat "$d/carrier" 2>/dev/null)" == 1 ]] || continue
    echo "$name"
    return 0
  done
  return 1
}

_net_speed() { # <iface>: print Mb/s or "null"
  local s=""
  command -v ethtool >/dev/null 2>&1 &&
    s="$(ethtool "$1" 2>/dev/null | sed -n 's/^[[:space:]]*Speed:[[:space:]]*\([0-9][0-9]*\)Mb\/s.*/\1/p' | head -n1)"
  echo "${s:-null}"
}

_net_eee() { # <iface>: print true|false
  command -v ethtool >/dev/null 2>&1 || { echo false; return 0; }
  if ethtool --show-eee "$1" 2>/dev/null | grep -qE '^[[:space:]]*EEE status:[[:space:]]*enabled'; then
    echo true
  else
    echo false
  fi
}

# _net_global <verb>: the "Global:" line of `resolvectl <verb>`, without the label
_net_global() {
  command -v resolvectl >/dev/null 2>&1 || return 0
  resolvectl "$1" 2>/dev/null | sed -n 's/^Global:[[:space:]]*//p' | head -n1
  return 0
}

_net_status() {
  local json="$1" iface speed ok=false eee dns_line dot=false dns_json="" s
  if ! iface="$(_net_wired_iface)"; then
    # unavailable is not an error: --json still prints one object
    if ((json)); then
      bass_json available false reason "no wired network link"
      exit 3
    fi
    bass_die 3 "no wired network link"
  fi
  speed="$(_net_speed "$iface")"
  [[ "$speed" =~ ^[0-9]+$ ]] && ((speed >= _NET_MIN_MBPS)) && ok=true
  eee="$(_net_eee "$iface")"
  dns_line="$(_net_global dns)"
  case "$(_net_global dnsovertls)" in yes | opportunistic) dot=true ;; esac
  if ((json)); then
    for s in $dns_line; do
      dns_json+="${dns_json:+,}$(_bass_json_str "$s")"
    done
    printf '{"iface":%s,"speed_mbps":%s,"speed_ok":%s,"eee":%s,"dns":[%s],"dot":%s}\n' \
      "$(_bass_json_str "$iface")" "$speed" "$ok" "$eee" "$dns_json" "$dot"
  else
    printf 'Interface: %s\n' "$iface"
    if [[ "$speed" == null ]]; then
      echo "Speed:     unknown"
    elif [[ "$ok" == true ]]; then
      printf 'Speed:     %s Mb/s\n' "$speed"
    else
      printf 'Speed:     %s Mb/s (below %s Mb/s: check the cable and the router port)\n' "$speed" "$_NET_MIN_MBPS"
    fi
    printf 'EEE:       %s\nDNS:       %s\nDNS over TLS: %s\n' "$eee" "${dns_line:-none}" "$dot"
  fi
}

bass_net_main() {
  local action="" json=0 a
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      *) [[ -z "$action" ]] && action="$a" ;;
    esac
  done
  case "$action" in
    status) _net_status "$json" ;;
    *)
      echo "Usage: bass net status [--json]" >&2
      return 2
      ;;
  esac
}
