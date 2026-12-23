load helpers

# 1.4 Task 5: ping stabiliser. The line is measured once (bass net measure,
# from a user timer); CAKE shapes the line only while Boost is on (a game runs).

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  ROOT="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root"
  SETTINGS="$BASS_REPO_DIR/packages/bass-settings"
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct"
  export XDG_RUNTIME_DIR=/run/user/1000
  export HOME=/home/tester
  unset XDG_STATE_HOME XDG_CONFIG_HOME BASS_BOOST_PAUSE
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  export BASS_NOW=1797552000
  export BASS_NET_SLEEP=0
  LINE="$BASS_ROOT/home/tester/.local/state/bass/net-line"
  REC="$BASS_ROOT/run/bass/net-shape"
}
teardown() {
  local pf="$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid"
  [ -f "$pf" ] && kill "$(cat "$pf")" 2>/dev/null
  rm -rf "$FX"
  teardown_bass_env
}

# wired <name> [speed]: a fake wired NIC with a link, ethtool reports the speed
wired() {
  local d="$BASS_ROOT/sys/class/net/$1"
  mkdir -p "$d/device" "$d/statistics"
  echo 1 >"$d/type"
  echo 1 >"$d/carrier"
  echo 0 >"$d/statistics/rx_bytes"
  echo 0 >"$d/statistics/tx_bytes"
  printf 'Settings for %s:\n\tSpeed: %sMb/s\n' "$1" "${2:-1000}" >"$FX/ethtool"
}
# pings <file> <ms>...: ping output with these round-trip times
pings() {
  local f="$FX/$1" i=1 t
  shift
  : >"$f"
  for t in "$@"; do
    printf '64 bytes from 1.1.1.1: icmp_seq=%s ttl=58 time=%s ms\n' "$i" "$t" >>"$f"
    i=$((i + 1))
  done
}
# a line: 4 x 25 Mb/s down, 20 Mb/s up; idle 11 ms, +38 ms loaded down, +4 ms loaded up
line_fixtures() {
  # real curl -w output: "<http code> <bytes/s> <bytes>" (the stub adds no newline)
  printf '200 3125000 31250000' >"$FX/curl.down"
  printf '200 2500000 25000000' >"$FX/curl.up"
  pings ping.1 10.0 11.2 12.0
  pings ping.2 48.0 49.0 50.1
  pings ping.3 14.0 15.0 16.0
}
# measured <date> <link> [loaded_down] [loaded_up]: a stored measurement
measured() {
  mkdir -p "${LINE%/*}"
  printf 'DOWN_KBIT=100000\nUP_KBIT=20000\nIDLE_MS=11\nLOADED_DOWN_MS=%s\nLOADED_UP_MS=%s\nDATE=%s\nLINK_MBPS=%s\n' \
    "${3:-49}" "${4:-15}" "$1" "$2" >"$LINE"
}
game_runs() {
  mkdir -p "$BASS_ROOT/run/user/1000/bass/game-run"
  echo APPID=730 >"$BASS_ROOT/run/user/1000/bass/game-run/$$"
}
qdisc_fq() { printf 'qdisc fq 0: root refcnt 2 limit 10000p flow_limit 100p\n' >"$FX/tc"; }
shape_args() {
  bash -c '. "$BASS_LIB/common.sh"; . "$BASS_LIB/net.sh"; bass_net_shape_args | tr "\n" " "'
}

# ---- measuring ----------------------------------------------------------------

@test "measure stores the line from stubbed curl/ping" {
  wired enp5s0 1000
  line_fixtures
  run "$BASS" net measure
  [ "$status" -eq 0 ]
  [ "$(cat "$LINE")" = "$(printf 'DOWN_KBIT=100000\nUP_KBIT=20000\nIDLE_MS=11\nLOADED_DOWN_MS=49\nLOADED_UP_MS=15\nDATE=1797552000\nLINK_MBPS=1000')" ]
  [ "$(grep -cxF 'curl -s -o /dev/null --fail --max-time 10 -w %{http_code} %{speed_download} %{size_download}\n https://speed.cloudflare.com/__down?bytes=250000000' "$BASS_TEST_LOG")" -eq 4 ]
  assert_called 'curl -s -o /dev/null --fail --max-time 10 -w %{http_code} %{speed_upload} %{size_upload}\n -T - -X POST https://speed.cloudflare.com/__up'
  assert_called 'ping -n -i 0.2 -c 20 1.1.1.1'
}

@test "plain measure keeps a fresh result; --force measures again" {
  wired enp5s0 1000
  line_fixtures
  measured $((BASS_NOW - 86400)) 1000
  run "$BASS" net measure
  [ "$status" -eq 0 ]
  ! grep -q '^curl' "$BASS_TEST_LOG" || false
  grep -qx "DATE=$((BASS_NOW - 86400))" "$LINE"
  run "$BASS" net measure --force
  [ "$status" -eq 0 ]
  grep -q '^curl' "$BASS_TEST_LOG"
  grep -qx "DATE=$BASS_NOW" "$LINE"
}

@test "measure refuses while a game runs or shaping is active, also with --force" {
  wired enp5s0 1000
  line_fixtures
  game_runs
  run "$BASS" net measure --force
  [ "$status" -ne 0 ]
  [[ "$output" == *"game is running"* ]]
  rm -rf "$BASS_ROOT/run/user/1000/bass/game-run"
  mkdir -p "${REC%/*}"
  printf 'NIC=enp5s0\nUP=\nDOWN=95000\n' >"$REC"
  run "$BASS" net measure
  [ "$status" -ne 0 ]
  [[ "$output" == *"ping stabiliser is on"* ]]
  ! grep -q '^curl' "$BASS_TEST_LOG" || false
  [ ! -e "$LINE" ]
}

@test "a dead game's record does not block measuring" {
  wired enp5s0 1000
  line_fixtures
  mkdir -p "$BASS_ROOT/run/user/1000/bass/game-run"
  echo APPID=730 >"$BASS_ROOT/run/user/1000/bass/game-run/999999999"
  run "$BASS" net measure
  [ "$status" -eq 0 ]
  [ -f "$LINE" ]
}

@test "--auto skips a fresh measurement for the same link speed and re-measures after a link change" {
  wired enp5s0 1000
  line_fixtures
  measured $((BASS_NOW - 30 * 86400)) 1000
  run "$BASS" net measure --auto
  [ "$status" -eq 0 ]
  ! grep -q '^curl\|^ping' "$BASS_TEST_LOG" || false
  wired enp5s0 2500
  run "$BASS" net measure --auto
  [ "$status" -eq 0 ]
  grep -qx 'LINK_MBPS=2500' "$LINE"
  grep -qx "DATE=$BASS_NOW" "$LINE"
}

@test "--auto re-measures a result 90 days old" {
  wired enp5s0 1000
  line_fixtures
  measured $((BASS_NOW - 90 * 86400)) 1000
  run "$BASS" net measure --auto
  [ "$status" -eq 0 ]
  grep -qx "DATE=$BASS_NOW" "$LINE"
}

@test "--auto waits while a game runs and gives up after 10 tries (sleep stubbed via BASS_NET_SLEEP=0)" {
  wired enp5s0 1000
  line_fixtures
  game_runs
  run "$BASS" net measure --auto
  [ "$status" -eq 0 ]
  [[ "$output" == *"try 10 of 10"* ]]
  [[ "$output" != *"try 11"* ]]
  [[ "$output" == *"next boot"* ]]
  ! grep -q '^curl' "$BASS_TEST_LOG" || false
  [ ! -e "$LINE" ]
}

@test "--auto waits while the ping stabiliser is on and while the line is busy" {
  wired enp5s0 1000
  line_fixtures
  mkdir -p "${REC%/*}"
  printf 'NIC=enp5s0\nUP=19000\nDOWN=\n' >"$REC"
  run "$BASS" net measure --auto
  [ "$status" -eq 0 ]
  [[ "$output" == *"try 10 of 10"* ]]
  ! grep -q '^curl' "$BASS_TEST_LOG" || false
  rm -f "$REC"
  # each wait moves the NIC's counter 3 MB on: 2.4 Mb/s over 10 s, too busy
  BIN="$BASS_ROOT/testbin"
  mkdir -p "$BIN"
  cat >"$BIN/sleep" <<SH
#!/usr/bin/env bash
f="$BASS_ROOT/sys/class/net/enp5s0/statistics/rx_bytes"
echo \$((\$(cat "\$f") + 3000000)) >"\$f"
SH
  chmod +x "$BIN/sleep"
  run env PATH="$BIN:$PATH" "$BASS" net measure --auto
  [ "$status" -eq 0 ]
  [[ "$output" == *"try 10 of 10"* ]]
  ! grep -q '^curl' "$BASS_TEST_LOG" || false
}

@test "a failed curl stores nothing" {
  wired enp5s0 1000
  line_fixtures
  measured $((BASS_NOW - 200 * 86400)) 1000
  before="$(cat "$LINE")"
  echo '6 *__down*' >"$FX/curl.rc"
  run "$BASS" net measure
  [ "$status" -ne 0 ]
  [ "$(cat "$LINE")" = "$before" ]
  rm -f "$LINE"
  run "$BASS" net measure
  [ "$status" -ne 0 ]
  [ ! -e "$LINE" ]
}

@test "a curl stopped by --max-time (exit 28) still counts" {
  wired enp5s0 1000
  line_fixtures
  echo '28 *' >"$FX/curl.rc"
  run curl https://speed.cloudflare.com/__down?bytes=1
  [ "$status" -eq 28 ]
  : >"$BASS_TEST_LOG"
  rm -f "$(dirname "$BASS_TEST_LOG")/ping.count"
  run "$BASS" net measure
  [ "$status" -eq 0 ]
  [ "$(grep -c '^curl' "$BASS_TEST_LOG")" -eq 5 ]
  grep -qx 'DOWN_KBIT=100000' "$LINE"
  grep -qx 'UP_KBIT=20000' "$LINE"
}

@test "the 4 parallel downloads are summed, each curl's output on its own" {
  wired enp5s0 1000
  line_fixtures
  printf '200 1250000.000 12500000' >"$FX/curl.down"
  run "$BASS" net measure
  [ "$status" -eq 0 ]
  grep -qx 'DOWN_KBIT=40000' "$LINE"
}

@test "an HTTP error or a non-200 answer (captive portal) stores nothing" {
  wired enp5s0 1000
  line_fixtures
  printf '302 5000 5000000' >"$FX/curl.down"
  run "$BASS" net measure
  [ "$status" -ne 0 ]
  [ ! -e "$LINE" ]
  line_fixtures
  rm -f "$(dirname "$BASS_TEST_LOG")/ping.count"
  printf '503 900 9000000' >"$FX/curl.up"
  echo '22 *__up*' >"$FX/curl.rc"
  run "$BASS" net measure
  [ "$status" -ne 0 ]
  [ ! -e "$LINE" ]
}

@test "an empty curl output file fails the measurement; nothing stored" {
  wired enp5s0 1000
  line_fixtures
  BIN="$BASS_ROOT/testbin"
  mkdir -p "$BIN"
  # one of the 4 downloads exits 0 but writes nothing
  cat >"$BIN/curl" <<SH
#!/usr/bin/env bash
mkdir "$BASS_ROOT/silent" 2>/dev/null && exit 0
exec "$BASS_REPO_DIR/tests/stubs/curl" "\$@"
SH
  chmod +x "$BIN/curl"
  run env PATH="$BIN:$PATH" "$BASS" net measure
  [ "$status" -ne 0 ]
  [[ "$output" == *"download test failed"* ]]
  [ ! -e "$LINE" ]
  # the upload's only curl writes nothing
  : >"$FX/curl.up"
  rm -f "$(dirname "$BASS_TEST_LOG")/ping.count"
  run "$BASS" net measure
  [ "$status" -ne 0 ]
  [[ "$output" == *"upload test failed"* ]]
  [ ! -e "$LINE" ]
}

@test "a 200 answer with almost no data (a captive portal) fails; nothing stored" {
  wired enp5s0 1000
  line_fixtures
  printf '200 3125000 999999' >"$FX/curl.down"
  run "$BASS" net measure
  [ "$status" -ne 0 ]
  [ ! -e "$LINE" ]
  line_fixtures
  rm -f "$(dirname "$BASS_TEST_LOG")/ping.count"
  printf '200 2500000 512' >"$FX/curl.up"
  run "$BASS" net measure
  [ "$status" -ne 0 ]
  [ ! -e "$LINE" ]
  line_fixtures
  rm -f "$(dirname "$BASS_TEST_LOG")/ping.count"
  printf '200 3125000 1000000' >"$FX/curl.down"
  printf '200 2500000 1000000' >"$FX/curl.up"
  run "$BASS" net measure
  [ "$status" -eq 0 ]
}

@test "a game or shaping that starts during the measurement discards it" {
  wired enp5s0 1000
  line_fixtures
  BIN="$BASS_ROOT/testbin"
  mkdir -p "$BIN"
  # the upload's curl: a game starts meanwhile
  cat >"$BIN/curl" <<SH
#!/usr/bin/env bash
case "\$*" in *__up*)
  mkdir -p "$BASS_ROOT/run/user/1000/bass/game-run"
  echo APPID=730 >"$BASS_ROOT/run/user/1000/bass/game-run/$$" ;;
esac
exec "$BASS_REPO_DIR/tests/stubs/curl" "\$@"
SH
  chmod +x "$BIN/curl"
  run env PATH="$BIN:$PATH" "$BASS" net measure
  [ "$status" -ne 0 ]
  [[ "$output" == *"discarded"* ]]
  [ ! -e "$LINE" ]
  rm -rf "$BASS_ROOT/run/user/1000/bass/game-run" "$(dirname "$BASS_TEST_LOG")/ping.count"
  # the same with the ping stabiliser switched on meanwhile
  sed -i 's|mkdir -p .*game-run"|mkdir -p "'"$BASS_ROOT"'/run/bass"|; s|echo APPID=730 >.*;;|echo NIC=enp5s0 >"'"$REC"'" ;;|' "$BIN/curl"
  run env PATH="$BIN:$PATH" "$BASS" net measure --auto
  [ "$status" -eq 0 ]
  [[ "$output" == *"discarded"* ]]
  [ ! -e "$LINE" ]
}

@test "--auto offline: note, exit 0, nothing stored (the timer is not marked failed)" {
  wired enp5s0 1000
  line_fixtures
  : >"$FX/ping.1"
  run "$BASS" net measure --auto
  [ "$status" -eq 0 ]
  [[ "$output" == *"next boot"* ]]
  [ ! -e "$LINE" ]
}

@test "the new stubs: an .rc rule without a glob matches any call" {
  local c
  for c in curl ping tc ip; do
    echo 7 >"$FX/$c.rc"
    run "$c" some args
    [ "$status" -eq 7 ] || { echo "$c exited $status" >&2; return 1; }
  done
}

@test "no ping answer stores nothing" {
  wired enp5s0 1000
  line_fixtures
  : >"$FX/ping.1"
  run "$BASS" net measure
  [ "$status" -ne 0 ]
  [ ! -e "$LINE" ]
}

@test "measure without a wired link: exit 3; --auto: note, exit 0" {
  line_fixtures
  run "$BASS" net measure
  [ "$status" -eq 3 ]
  run "$BASS" net measure --auto
  [ "$status" -eq 0 ]
  [[ "$output" == *"no wired network link"* ]]
  ! grep -q '^curl' "$BASS_TEST_LOG" || false
}

@test "net rejects unknown flags" {
  run "$BASS" net measure --bogus
  [ "$status" -eq 2 ]
  run "$BASS" net shape bogus
  [ "$status" -eq 2 ]
}

# ---- what to shape --------------------------------------------------------------

@test "shape args: +38 ms down and +4 ms up -> --shape-down <95%> only" {
  measured "$BASS_NOW" 1000 49 15
  run shape_args
  [ "$status" -eq 0 ]
  [ "$output" = "--shape-down 95000 " ]
  measured "$BASS_NOW" 1000 20 40
  run shape_args
  [ "$output" = "--shape-up 19000 " ]
}

@test "NET_SHAPE=off/none measured -> no args; NET_SHAPE=on -> both" {
  run shape_args
  [ "$output" = "" ]
  measured "$BASS_NOW" 1000 49 15
  mkdir -p "$BASS_ROOT/home/tester/.config/bass"
  echo NET_SHAPE=off >"$BASS_ROOT/home/tester/.config/bass/bass.conf"
  run shape_args
  [ "$output" = "" ]
  echo NET_SHAPE=on >"$BASS_ROOT/home/tester/.config/bass/bass.conf"
  run shape_args
  [ "$output" = "--shape-up 19000 --shape-down 95000 " ]
}

@test "shape args never send a rate bass-root would refuse" {
  mkdir -p "${LINE%/*}"
  printf 'DOWN_KBIT=900\nUP_KBIT=garbage\nIDLE_MS=11\nLOADED_DOWN_MS=60\nLOADED_UP_MS=60\nDATE=1\nLINK_MBPS=1000\n' >"$LINE"
  run shape_args
  [ "$output" = "" ]
}

@test "net shape status --json and the Ping stabiliser texts" {
  wired enp5s0 1000
  run "$BASS" net shape status --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.mode == "auto" and .measured == false and .line == null and .active == false
    and .wanted == {"up": false, "down": false}'
  [ "$(echo "$output" | jq -r .text)" = "Ping stabiliser: line not measured yet" ]
  measured "$BASS_NOW" 1000 49 15
  run "$BASS" net shape status --json
  echo "$output" | jq -e '.measured == true and .wanted == {"up": false, "down": true}
    and .line == {"down_kbit":100000,"up_kbit":20000,"idle_ms":11,"loaded_down_ms":49,"loaded_up_ms":15,"date":1797552000,"link_mbps":1000}'
  [ "$(echo "$output" | jq -r .text)" = "Ping stabiliser: on while you play (download)" ]
  measured "$BASS_NOW" 1000 12 13
  run "$BASS" net shape status --json
  [ "$(echo "$output" | jq -r .text)" = "Ping stabiliser: not needed (your ping stays low under load)" ]
  mkdir -p "${REC%/*}"
  printf 'NIC=enp5s0\nUP=19000\nDOWN=95000\n' >"$REC"
  run "$BASS" net shape status --json
  echo "$output" | jq -e '.active == true'
  [ "$(echo "$output" | jq -r .text)" = "Ping stabiliser: on now (download and upload)" ]
  mkdir -p "$BASS_ROOT/home/tester/.config/bass"
  echo NET_SHAPE=off >"$BASS_ROOT/home/tester/.config/bass/bass.conf"
  run "$BASS" net shape status --json
  echo "$output" | jq -e '.mode == "off" and .wanted == {"up": false, "down": false}'
  [ "$(echo "$output" | jq -r .text)" = "Ping stabiliser: off" ]
  run "$BASS" net shape status
  [ "${lines[0]}" = "Ping stabiliser: off" ]
}

@test "no wired link: the text says so" {
  measured "$BASS_NOW" 1000 49 15
  run "$BASS" net shape status --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -r .text)" = "Ping stabiliser: No wired network link" ]
  run bash -c '. "$BASS_LIB/common.sh"; . "$BASS_LIB/net.sh"; _net_shape_text'
  [ "$output" = "Ping stabiliser: No wired network link" ]
}

# ---- root: CAKE on and off ------------------------------------------------------------

@test "net-shape-on egress" {
  wired enp5s0
  qdisc_fq
  run "$ROOT" net-shape-on --up 19000
  [ "$status" -eq 0 ]
  assert_called "tc qdisc replace dev enp5s0 root cake bandwidth 19000kbit"
  ! grep -q '^ip link add' "$BASS_TEST_LOG" || false
  [ "$(cat "$REC")" = "$(printf 'NIC=enp5s0\nUP=19000\nDOWN=')" ]
}

@test "net-shape-on ingress" {
  wired enp5s0
  qdisc_fq
  run "$ROOT" net-shape-on --down 95000
  [ "$status" -eq 0 ]
  assert_called "ip link add ifb-bass type ifb"
  assert_called "ip link set ifb-bass up"
  assert_called "tc qdisc add dev enp5s0 handle ffff: ingress"
  assert_called "tc filter add dev enp5s0 parent ffff: matchall action mirred egress redirect dev ifb-bass"
  assert_called "tc qdisc replace dev ifb-bass root cake bandwidth 95000kbit ingress"
  ! grep -q 'root cake bandwidth 95000kbit$' "$BASS_TEST_LOG" || false
  [ "$(cat "$REC")" = "$(printf 'NIC=enp5s0\nUP=\nDOWN=95000')" ]
  # idempotent: a second call while shaping changes nothing
  : >"$BASS_TEST_LOG"
  run "$ROOT" net-shape-on --down 95000
  [ "$status" -eq 0 ]
  ! grep -q '^tc qdisc add\|^ip link add' "$BASS_TEST_LOG" || false
}

@test "a failed ingress step is rolled back and not recorded" {
  wired enp5s0
  qdisc_fq
  echo '2 filter add*' >"$FX/tc.rc"
  run "$ROOT" net-shape-on --down 95000
  [ "$status" -eq 0 ]
  assert_called "tc qdisc del dev enp5s0 ingress"
  assert_called "ip link del ifb-bass"
  [ ! -e "$REC" ]
}

@test "a record that cannot be written rolls the shaping back, exit non-zero" {
  wired enp5s0
  qdisc_fq
  mkdir -p "$REC" # a directory: the record cannot be written
  run "$ROOT" net-shape-on --up 19000
  [ "$status" -ne 0 ]
  assert_called "tc qdisc replace dev enp5s0 root cake bandwidth 19000kbit"
  assert_called "tc qdisc del dev enp5s0 root"
  : >"$BASS_TEST_LOG"
  run "$ROOT" net-shape-on --down 95000
  [ "$status" -ne 0 ]
  assert_called "tc qdisc replace dev ifb-bass root cake bandwidth 95000kbit ingress"
  assert_called "tc qdisc del dev enp5s0 ingress"
  assert_called "ip link del ifb-bass"
  : >"$BASS_TEST_LOG"
  run "$ROOT" boost-on --shape-up 19000
  [ "$status" -ne 0 ]
  assert_called "tc qdisc del dev enp5s0 root"
  [ "$(cat "$BASS_ROOT/run/bass/boost")" = on ]
}

@test "net-shape-off deletes root and ingress qdiscs and ifb-bass, only if recorded" {
  wired enp5s0
  run "$ROOT" net-shape-off
  [ "$status" -eq 0 ]
  [ ! -s "$BASS_TEST_LOG" ]
  mkdir -p "${REC%/*}"
  printf 'NIC=enp5s0\nUP=19000\nDOWN=95000\n' >"$REC"
  run "$ROOT" net-shape-off
  [ "$status" -eq 0 ]
  assert_called "tc qdisc del dev enp5s0 root"
  assert_called "tc qdisc del dev enp5s0 ingress"
  assert_called "ip link del ifb-bass"
  [ ! -e "$REC" ]
  # upload only: the ingress side is not touched
  : >"$BASS_TEST_LOG"
  printf 'NIC=enp5s0\nUP=19000\nDOWN=\n' >"$REC"
  run "$ROOT" net-shape-off
  assert_called "tc qdisc del dev enp5s0 root"
  ! grep -q 'ingress\|ifb-bass' "$BASS_TEST_LOG" || false
  # a record with a bad interface name is not acted on
  : >"$BASS_TEST_LOG"
  printf 'NIC=en p5s0;x\nUP=19000\nDOWN=\n' >"$REC"
  run "$ROOT" net-shape-off
  ! grep -q '^tc' "$BASS_TEST_LOG" || false
  [ ! -e "$REC" ]
}

@test "an owner's own root qdisc (cake) is left alone with a note" {
  wired enp5s0
  printf 'qdisc cake 8001: root refcnt 2 bandwidth 50Mbit diffserv3\n' >"$FX/tc"
  run "$ROOT" net-shape-on --up 19000 --down 95000
  [ "$status" -eq 0 ]
  [[ "$output" == *"its own"* ]]
  ! grep -q '^tc qdisc replace\|^tc qdisc add\|^ip link add' "$BASS_TEST_LOG" || false
  [ ! -e "$REC" ]
  # and boost-off never deletes it
  run "$ROOT" boost-off
  ! grep -q '^tc qdisc del' "$BASS_TEST_LOG" || false
}

@test "an owner's own ingress qdisc: download is left alone" {
  wired enp5s0
  printf 'qdisc mq 0: root\nqdisc ingress ffff: parent ffff:fff1\n' >"$FX/tc"
  run "$ROOT" net-shape-on --down 95000
  [ "$status" -eq 0 ]
  ! grep -q '^tc qdisc add\|^ip link add' "$BASS_TEST_LOG" || false
  [ ! -e "$REC" ]
}

@test "no wired link: note, exit 0" {
  run "$ROOT" net-shape-on --up 19000 --down 95000
  [ "$status" -eq 0 ]
  [[ "$output" == *"no wired network link"* ]]
  ! grep -q '^tc\|^ip' "$BASS_TEST_LOG" || false
  [ ! -e "$REC" ]
}

@test "kbit values outside 1000..10000000 are refused by bass-root (exit 2)" {
  wired enp5s0
  qdisc_fq
  for a in "--up 999" "--down 10000001" "--up abc" "--up 01000" "--up" "--down -5" "--sideways 5000" "extra"; do
    # shellcheck disable=SC2086
    run "$ROOT" net-shape-on $a
    [ "$status" -eq 2 ] || { echo "accepted: $a" >&2; return 1; }
  done
  run "$ROOT" net-shape-on --up 1000 --down 10000000
  [ "$status" -eq 0 ]
  run "$ROOT" net-shape-off extra
  [ "$status" -eq 2 ]
  : >"$BASS_TEST_LOG"
  run "$ROOT" boost-on --shape-up 5
  [ "$status" -eq 2 ]
  run "$ROOT" boost-on --sched --shape-down
  [ "$status" -eq 2 ]
  [ ! -s "$BASS_TEST_LOG" ]
  [ ! -e "$BASS_ROOT/run/bass/boost" ]
}

@test "boost-on shapes after the GPU lock; boost-off unshapes before it" {
  wired enp5s0
  qdisc_fq
  echo 2505 >"$FX/nvidia-smi"
  run "$ROOT" boost-on --gpu-lock --shape-up 19000
  [ "$status" -eq 0 ]
  g="$(grep -n -m1 'nvidia-smi -lgc' "$BASS_TEST_LOG" | cut -d: -f1)"
  s="$(grep -n -m1 'root cake bandwidth 19000kbit' "$BASS_TEST_LOG" | cut -d: -f1)"
  [ -n "$g" ] && [ -n "$s" ] && [ "$g" -lt "$s" ]
  : >"$BASS_TEST_LOG"
  run "$ROOT" boost-off
  s="$(grep -n -m1 'tc qdisc del dev enp5s0 root' "$BASS_TEST_LOG" | cut -d: -f1)"
  g="$(grep -n -m1 'nvidia-smi -rgc' "$BASS_TEST_LOG" | cut -d: -f1)"
  [ -n "$g" ] && [ -n "$s" ] && [ "$s" -lt "$g" ]
  [ ! -e "$REC" ]
}

@test "boost by hand adds the shape args" {
  wired enp5s0
  qdisc_fq
  measured "$BASS_NOW" 1000 49 15
  run "$BASS" boost on
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root boost-on --sched --gpu-lock --shape-down 95000 --fans"
  assert_called "tc qdisc replace dev ifb-bass root cake bandwidth 95000kbit ingress"
  "$BASS" boost off
  assert_called "ip link del ifb-bass"
  # a game's Boost gets them too
  : >"$BASS_TEST_LOG"
  run "$BASS" boost on --game
  assert_called "pkexec-direct /usr/lib/bass/bass-root boost-on --game --shape-down 95000 --fans"
}

# ---- units, packaging, completion ------------------------------------------------------

@test "timer: OnBootSec=10min, WantedBy=timers.target, enabled by user preset; service Type=oneshot ExecStart=/usr/bin/bass net measure --auto" {
  local t="$SETTINGS/systemd-user/bass-net-measure.timer" s="$SETTINGS/systemd-user/bass-net-measure.service"
  grep -qx 'OnBootSec=10min' "$t"
  grep -qx 'WantedBy=timers.target' "$t"
  [ "$(grep -c '^WantedBy=' "$t")" -eq 1 ]
  ! grep -q '^WantedBy=\|^\[Install\]' "$s" || false
  grep -qx 'Type=oneshot' "$s"
  grep -qx 'ExecStart=/usr/bin/bass net measure --auto' "$s"
  grep -qx 'enable bass-net-measure.timer' "$SETTINGS/systemd/81-bass-settings-user.preset"
  grep -qx 'systemd-user/bass-net-measure.timer /usr/lib/systemd/user/bass-net-measure.timer 644' "$SETTINGS/files.manifest"
  grep -qx 'systemd-user/bass-net-measure.service /usr/lib/systemd/user/bass-net-measure.service 644' "$SETTINGS/files.manifest"
}

@test "bass-settings.install presets the measure timer on install and on the upgrade from before 1.3.5" {
  local i="$SETTINGS/bass-settings.install"
  sed -n '/^post_install()/,/^}/p' "$i" | grep -q 'systemctl --global preset .*bass-net-measure.timer'
  sed -n '/^post_upgrade()/,/^}/p' "$i" | grep -A2 'vercmp "${2:-0}" 1.3.5' | grep -q 'systemctl --global preset bass-net-measure.timer'
  bash -n "$i"
}

@test "the measure timer is preset once: upgrades from 1.3.5/1.3.6 (which preset it already) and later leave it alone" {
  vercmp() { python3 -c 'import sys; a,b=[tuple(map(int,x.split("-")[0].split("."))) for x in sys.argv[1:]]; print((a>b)-(a<b))' "$1" "$2"; }
  # shellcheck disable=SC1091
  . "$SETTINGS/bass-settings.install"
  post_upgrade 1.4-1 1.3-1
  assert_called "systemctl --global preset bass-net-measure.timer"
  local from
  for from in 1.3.5-1 1.3.6-1 1.4-1; do
    : >"$BASS_TEST_LOG"
    post_upgrade 1.4.1-1 "$from"
    ! grep -q 'preset bass-net-measure' "$BASS_TEST_LOG" || { echo "preset again from $from" >&2; return 1; }
  done
}

@test "the measure timer never runs on the live ISO (it would download about 1 GB there)" {
  local t="$SETTINGS/systemd-user/bass-net-measure.timer" e n=0
  # in [Unit], before [Timer]
  sed -n '/^\[Unit\]/,/^\[Timer\]/p' "$t" | grep -qx 'ConditionKernelCommandLine=!archisobasedir'
  # every live ISO boot entry has archisobasedir= on its command line
  for e in "$BASS_REPO_DIR"/iso/efiboot/loader/entries/*.conf; do
    grep -q '^options .*\barchisobasedir=' "$e" || { echo "no archisobasedir in $e" >&2; return 1; }
    n=$((n + 1))
  done
  [ "$n" -ge 1 ]
  # and the ISO boots only through those entries
  grep -qx "bootmodes=('uefi.systemd-boot')" "$BASS_REPO_DIR/iso/profiledef.sh"
}

@test "zsh completion knows net measure and net shape" {
  local c="$BASS_REPO_DIR/packages/bass-cli/completion/_bass"
  grep -qE 'net "[^"]*\bmeasure\b[^"]*"' "$c"
  grep -qE 'net "[^"]*\bshape\b[^"]*"' "$c"
  grep -qF '"net shape" "status"' "$c"
  grep -qF '"net measure" "--force --auto"' "$c"
}

@test "net.sh records the endpoint and the data cost" {
  local n="$BASS_REPO_DIR/packages/bass-cli/lib/net.sh"
  grep -q 'speed.cloudflare.com' "$n"
  grep -q '1.5 GB' "$n"
}

@test "net.sh, bass-root, boost.sh and the new stubs pass shellcheck" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/net.sh" "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root" \
    "$BASS_REPO_DIR/packages/bass-cli/lib/boost.sh" "$BASS_REPO_DIR"/tests/stubs/{tc,ip,curl,ping}
}
