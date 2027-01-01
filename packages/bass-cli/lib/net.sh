#!/usr/bin/env bash
# bass net status|measure|shape [--json] - wired link speed, EEE and DNS; the
# ping stabiliser's line measurement and what it would shape.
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
#
# Ping stabiliser (1.4). Shaping the line just under its real speed with CAKE
# keeps the router's buffer empty, so ping stays low while something else
# downloads or uploads. Bass measures the line once and shapes only while
# Bass Boost is on (a game runs): bass-root net-shape-on/-off, called from
# boost-on/boost-off with --shape-up/--shape-down <kbit> (see lib/boost.sh).
#
#  measure [--force] [--auto]   stores ~/.local/state/bass/net-line (KEY=value:
#          DOWN_KBIT UP_KBIT IDLE_MS LOADED_DOWN_MS LOADED_UP_MS DATE LINK_MBPS;
#          DATE in unix seconds, LINK_MBPS "unknown" when ethtool cannot tell).
#          A result is fresh when it is under 90 days old and LINK_MBPS is the
#          link speed now.
#          plain    measures now; keeps a fresh result (says so, exit 0). Refuses
#                   (exit 1) while a game runs or the ping stabiliser is on, so
#                   it never records a shaped line. No wired link: exit 3.
#          --force  also measures when a fresh result exists (the Network
#                   page's "Measure again"); same refusals.
#          --auto   the boot timer (bass-net-measure.timer): exit 0 at once on
#                   a fresh result or no wired link; else wait for a quiet line
#                   (no game running, no shaping, under 2 Mb/s on the NIC for
#                   10 s), up to 10 tries 60 s apart, then give up until the
#                   next boot. Always exit 0 when it gives up.
#          Endpoint: Cloudflare's speed test (Bass's DNS goes there already).
#            download: 4 parallel `curl` of https://speed.cloudflare.com/__down?bytes=250000000
#            upload:   `curl -T - -X POST` to https://speed.cloudflare.com/__up,
#                      streamed from /dev/zero (no 250 MB buffer in memory;
#                      the PC check D14 confirms Cloudflare accepts it)
#            each 10 s at most (--max-time 10; curl's exit 28 then is normal),
#            with --fail and `-w '%{http_code} %{speed_...} %{size_...}\n'`:
#            a curl counts only with HTTP 200 and at least 1,000,000 bytes
#            moved (an error, or a captive portal's small 200 page, is a
#            failed run), and every curl must have written its line; the rate
#            is the sum of each curl's own average speed.
#            ping:     `ping -n -i 0.2` to 1.1.1.1, the median round trip,
#                      idle (20 pings) and during each load.
#          Data cost: about 1-1.5 GB, once (re-measured only after 90 days or
#          a link speed change). Nothing about the owner is sent.
#          A failed curl, no ping answer or a zero rate stores nothing (exit 1;
#          --auto: a note and exit 0, so an offline boot does not fail the
#          timer). A game or shaping that started during the run discards it.
#  shape status [--json]   {"mode","measured","line","wanted","active","text"}
#          mode     NET_SHAPE in bass.conf: auto (default) | on | off
#          line     the stored measurement ({"down_kbit","up_kbit","idle_ms",
#                   "loaded_down_ms","loaded_up_ms","date","link_mbps"}) or null
#          wanted   {"up","down"}: what Boost would shape (bass_net_shape_args)
#          active   true while /run/bass/net-shape exists (shaping now)
#          text     _net_shape_text, the one "Ping stabiliser: ..." sentence
#  bass_net_shape_args  (for boost.sh) one word per line: --shape-up <kbit>
#          and/or --shape-down <kbit>, 95% of the measured rate. auto: only
#          directions whose loaded ping is more than 15 ms over idle; on: both;
#          off or no measurement: nothing. A rate outside bass-root's
#          1000..10000000 kbit is never sent.
#  Tests: BASS_NOW (unix seconds) stands in for the clock, BASS_NET_SLEEP for
#  every wait's length.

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

# --- ping stabiliser ---------------------------------------------------------

_NET_DOWN_URL='https://speed.cloudflare.com/__down?bytes=250000000'
_NET_UP_URL='https://speed.cloudflare.com/__up'
_NET_UP_BYTES=250000000
_NET_PING_HOST=1.1.1.1
_NET_FRESH_DAYS=90
_NET_BLOAT_MS=15     # loaded - idle above this: that direction needs shaping
_NET_BUSY_BPS=2000000 # the line counts as quiet below 2 Mb/s
_NET_TRIES=10
# the same bounds as bass-root's _kbit_ok (--shape-up/--shape-down): change both
_NET_KBIT_MIN=1000
_NET_KBIT_MAX=10000000

_net_note() { echo "bass net: $*" >&2; }

_net_now() {
  local n="${BASS_NOW:-}"
  [[ "$n" =~ ^[0-9]+$ ]] || n="$(date +%s)"
  echo "$n"
}

# _net_sleep <seconds>: wait (BASS_NET_SLEEP replaces the length in tests).
_net_sleep() { sleep "${BASS_NET_SLEEP:-$1}"; }

_net_line_file() { bass_path "${XDG_STATE_HOME:-$HOME/.local/state}/bass/net-line"; }
_net_shape_record() { bass_path /run/bass/net-shape; }
_net_shape_active() { [[ -f "$(_net_shape_record)" ]]; }

# _net_kv <file> <KEY>: print the key's last value in a KEY=value file.
_net_kv() {
  local line v=""
  [[ -f "$1" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" == "$2="* ]] && v="${line#*=}"
  done <"$1"
  printf '%s\n' "$v"
}

_net_line_get() { _net_kv "$(_net_line_file)" "$1"; }

# _net_line_measured: 0 if a complete measurement is stored.
_net_line_measured() {
  local k
  for k in DOWN_KBIT UP_KBIT IDLE_MS LOADED_DOWN_MS LOADED_UP_MS DATE; do
    [[ "$(_net_line_get "$k")" =~ ^[0-9]+$ ]] || return 1
  done
}

# _net_line_fresh <link speed now>: 0 if the measurement is under 90 days old
# and was taken at this link speed.
_net_line_fresh() {
  local date
  _net_line_measured || return 1
  date="$(_net_line_get DATE)"
  (($(_net_now) - date < _NET_FRESH_DAYS * 86400)) || return 1
  [[ "$(_net_line_get LINK_MBPS)" == "$(_net_link_word "$1")" ]]
}

# _net_link_word <speed>: the LINK_MBPS value for a speed from _net_speed.
_net_link_word() {
  if [[ "$1" =~ ^[0-9]+$ ]]; then echo "$1"; else echo unknown; fi
}

# _net_median <file>: the median "time=" of ping output, rounded to whole ms.
_net_median() {
  grep -o 'time=[0-9.]*' "$1" 2>/dev/null | cut -d= -f2 | sort -n | awk '
    { a[NR] = $1 }
    END {
      if (NR == 0) exit 1
      m = (NR % 2) ? a[(NR + 1) / 2] : (a[NR / 2] + a[NR / 2 + 1]) / 2
      printf "%d\n", m + 0.5
    }'
}

# _net_load <dir> <down|up>: run that load with a ping beside it; print
# "<kbit> <median ms>". 1 if a curl failed, the rate is 0 or ping got no answer.
_net_load() {
  local d="$1" dir="$2" i rc ok=1 pids=() pingpid kbit ms want=1
  ping -n -i 0.2 -w 10 "$_NET_PING_HOST" >"$d/ping.$dir" 2>/dev/null &
  pingpid=$!
  if [[ "$dir" == down ]]; then
    want=4
    for i in 1 2 3 4; do
      curl -s -o /dev/null --fail --max-time 10 -w '%{http_code} %{speed_download} %{size_download}\n' "$_NET_DOWN_URL" >"$d/curl.$dir.$i" 2>/dev/null &
      pids+=("$!")
    done
  else
    # streamed (-T -), not --data-binary @- (which reads it all into memory)
    head -c "$_NET_UP_BYTES" /dev/zero 2>/dev/null |
      curl -s -o /dev/null --fail --max-time 10 -w '%{http_code} %{speed_upload} %{size_upload}\n' -T - -X POST "$_NET_UP_URL" >"$d/curl.$dir.1" 2>/dev/null &
    pids+=("$!")
  fi
  for i in "${pids[@]}"; do
    rc=0
    wait "$i" || rc=$?
    ((rc == 0 || rc == 28)) || ok=0 # 28: stopped by --max-time, as planned
  done
  # the load is over: stop the ping (SIGINT makes ping print what it has)
  kill -INT "$pingpid" 2>/dev/null
  wait "$pingpid" 2>/dev/null
  ((ok)) || return 1
  # each curl's file on its own: one "<http code> <bytes/s> <bytes>" line,
  # code 200, at least 1,000,000 bytes; an empty file is a missing line
  kbit="$(awk -v want="$want" '
    FNR == 1 { n++; if (NF == 3 && $1 == 200 && $2 ~ /^[0-9]+(\.[0-9]+)?$/ && $3 >= 1000000) s += $2; else bad = 1 }
    FNR > 1 { bad = 1 }
    END { if (bad || n != want || s <= 0) exit 1; printf "%d\n", s * 8 / 1000 }' "$d"/curl."$dir".* 2>/dev/null)" || return 1
  ms="$(_net_median "$d/ping.$dir")" || return 1
  echo "$kbit $ms"
}

# _net_run <link speed>: measure and store the line; 1 (nothing stored) on failure.
_net_run() {
  local link d idle down ldown up lup out f tmp
  link="$(_net_link_word "$1")"
  d="$(mktemp -d)" || return 1
  ping -n -i 0.2 -c 20 "$_NET_PING_HOST" >"$d/idle" 2>/dev/null
  if ! idle="$(_net_median "$d/idle")"; then
    rm -rf "$d"
    _net_note "no answer from $_NET_PING_HOST; nothing stored"
    return 1
  fi
  if ! out="$(_net_load "$d" down)"; then
    rm -rf "$d"
    _net_note "the download test failed; nothing stored"
    return 1
  fi
  read -r down ldown <<<"$out"
  if ! out="$(_net_load "$d" up)"; then
    rm -rf "$d"
    _net_note "the upload test failed; nothing stored"
    return 1
  fi
  read -r up lup <<<"$out"
  rm -rf "$d"
  # honest only if nothing else used the line meanwhile
  if bass_game_running || _net_shape_active; then
    _net_note "a game or the ping stabiliser started during the measurement; result discarded"
    return 1
  fi
  f="$(_net_line_file)"
  mkdir -p "${f%/*}" || return 1
  tmp="$f.tmp.$$"
  if ! printf 'DOWN_KBIT=%s\nUP_KBIT=%s\nIDLE_MS=%s\nLOADED_DOWN_MS=%s\nLOADED_UP_MS=%s\nDATE=%s\nLINK_MBPS=%s\n' \
    "$down" "$up" "$idle" "$ldown" "$lup" "$(_net_now)" "$link" >"$tmp" || ! mv -f "$tmp" "$f"; then
    rm -f "$tmp"
    return 1
  fi
  printf 'Line measured: download %s Mb/s, upload %s Mb/s; ping %s ms idle, %s ms while downloading, %s ms while uploading\n' \
    "$((down / 1000))" "$((up / 1000))" "$idle" "$ldown" "$lup"
}

# _net_nic_bytes <iface>: rx + tx byte counters of the NIC (0 if unreadable).
_net_nic_bytes() {
  local s rx tx
  s="$(bass_path /sys/class/net)/$1/statistics"
  rx="$(cat "$s/rx_bytes" 2>/dev/null)"
  tx="$(cat "$s/tx_bytes" 2>/dev/null)"
  [[ "$rx" =~ ^[0-9]+$ ]] || rx=0
  [[ "$tx" =~ ^[0-9]+$ ]] || tx=0
  echo $((rx + tx))
}

# _net_busy <iface>: print why the line is not quiet and return 0; return 1
# when it is quiet (no game, no shaping, under 2 Mb/s for 10 s).
_net_busy() {
  local a b
  if bass_game_running; then
    echo "a game is running"
    return 0
  fi
  if _net_shape_active; then
    echo "the ping stabiliser is on"
    return 0
  fi
  a="$(_net_nic_bytes "$1")"
  _net_sleep 10
  b="$(_net_nic_bytes "$1")"
  if (((b - a) * 8 / 10 >= _NET_BUSY_BPS)); then
    echo "the network is busy"
    return 0
  fi
  return 1
}

# _net_measure <force> <auto>
_net_measure() {
  local force="$1" auto="$2" iface speed try reason quiet=0 rt lockfd=""
  # shellcheck source=packages/bass-cli/lib/game-run.sh
  . "${BASS_LIB:-/usr/lib/bass}/game-run.sh" || return 1
  if ! iface="$(_net_wired_iface)"; then
    if ((auto)); then
      _net_note "no wired network link; trying again next boot"
      return 0
    fi
    bass_die 3 "no wired network link"
  fi
  speed="$(_net_speed "$iface")"
  if ((!force)) && _net_line_fresh "$speed"; then
    ((auto)) || echo "The line was measured recently; 'bass net measure --force' measures it again."
    return 0
  fi
  if ((auto)); then
    for ((try = 1; try <= _NET_TRIES; try++)); do
      if reason="$(_net_busy "$iface")"; then
        _net_note "waiting: $reason (try $try of $_NET_TRIES)"
        ((try < _NET_TRIES)) && _net_sleep 60
      else
        quiet=1
        break
      fi
    done
    if ((!quiet)); then
      _net_note "the line never went quiet; trying again next boot"
      return 0
    fi
  else
    bass_game_running && bass_die 1 "a game is running; measure the line after it ends"
    _net_shape_active && bass_die 1 "the ping stabiliser is on (Bass Boost); measure the line after it is off"
  fi
  # one measurement at a time (the boot timer and the Network page)
  rt="$(bass_path "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bass")"
  if command -v flock >/dev/null 2>&1 && mkdir -p "$rt" && exec {lockfd}>"$rt/net-measure.lock"; then
    if ! flock -n "$lockfd"; then
      ((auto)) && { _net_note "a measurement is already running"; return 0; }
      bass_die 1 "a measurement is already running"
    fi
  fi
  if ! _net_run "$speed"; then
    # the boot timer: offline or busy is no failure; it tries next boot
    ((auto)) && { _net_note "no measurement stored; trying again next boot"; return 0; }
    return 1
  fi
}

_net_shape_mode() { bass_conf_choice NET_SHAPE auto auto on off; }

# _net_rate <UP_KBIT|DOWN_KBIT>: 95% of the measured rate, if bass-root takes it.
_net_rate() {
  local k
  k="$(_net_line_get "$1")"
  [[ "$k" =~ ^[0-9]+$ ]] || return 1
  k=$((k * 95 / 100))
  ((k >= _NET_KBIT_MIN && k <= _NET_KBIT_MAX)) || return 1
  echo "$k"
}

# _net_shape_wanted: print "<up 0|1> <down 0|1>": what Boost would shape now.
_net_shape_wanted() {
  local mode up=0 down=0 idle
  mode="$(_net_shape_mode)"
  if [[ "$mode" != off ]] && _net_line_measured; then
    idle="$(_net_line_get IDLE_MS)"
    if [[ "$mode" == on ]] || (($(_net_line_get LOADED_UP_MS) - idle > _NET_BLOAT_MS)); then
      _net_rate UP_KBIT >/dev/null && up=1
    fi
    if [[ "$mode" == on ]] || (($(_net_line_get LOADED_DOWN_MS) - idle > _NET_BLOAT_MS)); then
      _net_rate DOWN_KBIT >/dev/null && down=1
    fi
  fi
  echo "$up $down"
}

# bass_net_shape_args: the bass-root boost-on shaping flags, one word per line.
bass_net_shape_args() {
  local up down
  # wireless VR: the picture for the headset leaves through the same port, and
  # must not be held to the internet's upload rate (bass-root vr-on)
  grep -qs '^on tailscale$' "$(bass_path /run/bass)/vr" && return 0
  read -r up down <<<"$(_net_shape_wanted)"
  ((up)) && printf '%s\n' --shape-up "$(_net_rate UP_KBIT)"
  ((down)) && printf '%s\n' --shape-down "$(_net_rate DOWN_KBIT)"
  return 0
}

# _net_dirs <up 0|1> <down 0|1>: "download", "upload" or "download and upload".
_net_dirs() {
  if (($1 && $2)); then
    echo "download and upload"
  elif (($2)); then
    echo download
  else
    echo upload
  fi
}

# _net_shape_text: the one "Ping stabiliser: ..." sentence (the Network page
# and bass speed show it). No arguments; it reads the state itself.
_net_shape_text() {
  local up=0 down=0 rec
  if [[ "$(_net_shape_mode)" == off ]]; then
    echo "Ping stabiliser: off"
  elif ! _net_wired_iface >/dev/null; then
    echo "Ping stabiliser: No wired network link"
  elif _net_shape_active; then
    rec="$(_net_shape_record)"
    [[ -n "$(_net_kv "$rec" UP)" ]] && up=1
    [[ -n "$(_net_kv "$rec" DOWN)" ]] && down=1
    if ((up || down)); then
      echo "Ping stabiliser: on now ($(_net_dirs "$up" "$down"))"
    else
      echo "Ping stabiliser: on now"
    fi
  elif ! _net_line_measured; then
    echo "Ping stabiliser: line not measured yet"
  else
    read -r up down <<<"$(_net_shape_wanted)"
    if ((up || down)); then
      echo "Ping stabiliser: on while you play ($(_net_dirs "$up" "$down"))"
    else
      echo "Ping stabiliser: not needed (your ping stays low under load)"
    fi
  fi
}

_net_shape_status() {
  local json="$1" mode measured=false line=null up down wu=false wd=false active=false text link d
  mode="$(_net_shape_mode)"
  read -r up down <<<"$(_net_shape_wanted)"
  ((up)) && wu=true
  ((down)) && wd=true
  _net_shape_active && active=true
  text="$(_net_shape_text)"
  if _net_line_measured; then
    measured=true
    link="$(_net_line_get LINK_MBPS)"
    [[ "$link" =~ ^[0-9]+$ ]] || link=null
    line="$(printf '{"down_kbit":%s,"up_kbit":%s,"idle_ms":%s,"loaded_down_ms":%s,"loaded_up_ms":%s,"date":%s,"link_mbps":%s}' \
      "$(_net_line_get DOWN_KBIT)" "$(_net_line_get UP_KBIT)" "$(_net_line_get IDLE_MS)" \
      "$(_net_line_get LOADED_DOWN_MS)" "$(_net_line_get LOADED_UP_MS)" "$(_net_line_get DATE)" "$link")"
  fi
  if ((json)); then
    printf '{"mode":%s,"measured":%s,"line":%s,"wanted":{"up":%s,"down":%s},"active":%s,"text":%s}\n' \
      "$(_bass_json_str "$mode")" "$measured" "$line" "$wu" "$wd" "$active" "$(_bass_json_str "$text")"
    return 0
  fi
  echo "$text"
  printf 'Setting:  %s\n' "$mode"
  if [[ "$measured" == true ]]; then
    d="$(date -d "@$(_net_line_get DATE)" +%F 2>/dev/null)"
    printf 'Measured: %s: download %s Mb/s, upload %s Mb/s; ping %s ms idle, %s ms while downloading, %s ms while uploading\n' \
      "${d:-unknown date}" "$(($(_net_line_get DOWN_KBIT) / 1000))" "$(($(_net_line_get UP_KBIT) / 1000))" \
      "$(_net_line_get IDLE_MS)" "$(_net_line_get LOADED_DOWN_MS)" "$(_net_line_get LOADED_UP_MS)"
  else
    echo "Measured: not yet"
  fi
}

_net_usage() {
  echo "Usage: bass net status [--json] | measure [--force] [--auto] | shape status [--json]" >&2
  return 2
}

bass_net_main() {
  local action="" sub="" json=0 force=0 auto=0 bad=0 a
  for a in "$@"; do
    case "$a" in
      --json) json=1 ;;
      --force) force=1 ;;
      --auto) auto=1 ;;
      -*) bad=1 ;;
      *)
        if [[ -z "$action" ]]; then
          action="$a"
        elif [[ -z "$sub" ]]; then
          sub="$a"
        else
          bad=1
        fi
        ;;
    esac
  done
  ((bad)) && { _net_usage; return 2; }
  case "$action" in
    status) _net_status "$json" ;;
    measure)
      [[ -z "$sub" ]] || { _net_usage; return 2; }
      _net_measure "$force" "$auto"
      ;;
    shape)
      [[ "$sub" == status ]] || { _net_usage; return 2; }
      _net_shape_status "$json"
      ;;
    *)
      _net_usage
      return 2
      ;;
  esac
}
