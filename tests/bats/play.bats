#!/usr/bin/env bats
# What a game start gets from lib/hud.sh, game-audio.sh, prepare.sh and vr.sh,
# and their commands. The programs themselves: tests/python/test_hud.py,
# test_audio_delay.py and test_prepare.py.
# Every test has its own fresh $BASS_ROOT; nothing here deletes files itself.
load helpers

setup() {
  setup_bass_env
  GAME="$BASS_REPO_DIR/packages/bass-cli/bin/bass-game"
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  ROOTTOOL="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root"
  export HOME=/home/tester XDG_RUNTIME_DIR=/run/user/1000
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct"
  unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME SteamAppId SteamGameId MANGOHUD_CONFIG
  unset __GL_SHADER_DISK_CACHE_PATH __GL_SHADER_DISK_CACHE_READ_ONLY_APP_NAME PRESSURE_VESSEL_FILESYSTEMS_RW
  FX="$BASS_ROOT/fixtures"
  export BASS_STUB_FIXTURES="$FX"
  H="$BASS_ROOT/home/tester"
  RUN="$BASS_ROOT/run/user/1000/bass/game-run"
  LIBS="$H/.local/share/Steam/steamapps"
  mkdir -p "$FX" "$BASS_ROOT/bin" "$LIBS" "$H/.config/bass/games" "$BASS_ROOT/usr/share/bass/games"
  printf '"AppState"\n{\n\t"appid"\t\t"570"\n\t"name"\t\t"Dota 2"\n}\n' >"$LIBS/appmanifest_570.acf"
  : >"$H/.config/bass/games/570.conf" # no game-start window
  cat >"$BASS_ROOT/bin/fakegame" <<SH
#!/usr/bin/env bash
env >"$BASS_ROOT/env"
cat "$RUN"/[0-9]* >"$BASS_ROOT/record" 2>/dev/null
ls -d "$H"/.cache/bass/hud/* >"$BASS_ROOT/huddir" 2>/dev/null
exit 0
SH
  # mangohud runs the game here
  printf '#!/bin/sh\necho "mangohud $*" >>"%s"\nexec "$@"\n' "$BASS_TEST_LOG" >"$BASS_ROOT/bin/mangohud"
  chmod +x "$BASS_ROOT/bin/fakegame" "$BASS_ROOT/bin/mangohud"
  export PATH="$BASS_ROOT/bin:$PATH" SteamAppId=570
}
teardown() {
  teardown_bass_env
}
monitors() { # monitors <n>
  local i
  for ((i = 1; i <= $1; i++)); do
    mkdir -p "$BASS_ROOT/sys/class/drm/card1-DP-$i"
    echo connected >"$BASS_ROOT/sys/class/drm/card1-DP-$i/status"
  done
  mkdir -p "$BASS_ROOT/sys/class/drm/card1-HDMI-A-9"
  echo disconnected >"$BASS_ROOT/sys/class/drm/card1-HDMI-A-9/status"
}
val() { sed -n "s/^$1=//p" "$BASS_ROOT/${2:-env}" | tail -n1; }
idle() { echo "3 --user is-active --quiet bass-prepare.service" >"$FX/systemctl.rc"; }

# ---- the HUD ---------------------------------------------------------------

@test "HUD: two monitors: a small frame log of its own, recorded, the helper, and no trace after" {
  monitors 2
  run "$GAME" fakegame
  [ "$status" -eq 0 ]
  assert_called "mangohud fakegame"
  [[ "$(val MANGOHUD_CONFIG)" =~ ^no_display,autostart_log=1,log_interval=20,output_folder=/home/tester/.cache/bass/hud/[0-9]+$ ]]
  [ "$(val HUD_SAMPLED record)" = 1 ]
  [ "$(val HUD_LOG record)" = "$(cat "$BASS_ROOT/huddir")" ]
  grep -q -- '--helper hud [0-9]* 0$' "$BASS_TEST_LOG"
  [ -z "$(ls -A "$H/.cache/bass/hud")" ]
}

@test "HUD: one monitor: the game starts as before" {
  monitors 1
  run "$GAME" fakegame
  ! grep -q '^mangohud\|--helper hud' "$BASS_TEST_LOG" || false
  [ -z "$(val MANGOHUD_CONFIG)" ]
}

@test "HUD: switched off: the game starts as before" {
  monitors 2
  run "$BASS" hud off
  [ "$output" = "Second-monitor HUD: off" ]
  run "$GAME" fakegame
  ! grep -q '^mangohud\|--helper hud' "$BASS_TEST_LOG" || false
}

@test "HUD: an FPS cap and the overlay stay; a stutter log is shared, not doubled" {
  monitors 2
  "$BASS" game set 570 fps_cap=141 mangohud=1 >/dev/null
  run "$GAME" fakegame
  [[ "$(val MANGOHUD_CONFIG)" == read_cfg,fps_limit=141,autostart_log=1,log_interval=20,output_folder=* ]]
  "$BASS" game set 570 stutter=1 >/dev/null
  run "$GAME" fakegame
  [ "$(val MANGOHUD_CONFIG | grep -o output_folder | wc -l)" -eq 1 ]
  [ "$(val HUD_LOG record)" = "$H/.local/share/bass/stutter/570" ]
  [ "$(val HUD_SAMPLED record)" = 0 ]
}

fake_hud() {
  mkdir -p "$RUN"
  printf 'APPID=570\nHUD_LOG=/x/y\nHUD_SAMPLED=1\nHUD_SINCE=77\n' >"$RUN/4242"
  printf '#!/bin/bash\nprintf "<%%s>" "$@" >>"%s/hud"\nsleep "${HUD_SLEEP:-0}"\n' "$BASS_ROOT" >"$BASS_ROOT/bin/fakehud"
  chmod +x "$BASS_ROOT/bin/fakehud"
  export BASS_HUD="$BASS_ROOT/bin/fakehud"
}

@test "HUD helper: the game's name, its log and Discord are passed on" {
  fake_hud
  run "$GAME" --helper hud 4242 0
  [ "$(cat "$BASS_ROOT/hud")" = "<--pid><4242><--log></x/y><--since><77><--sampled><--name=Dota 2><--discord>" ]
}

@test "HUD helper: Discord can be left out, and a second game opens no second HUD" {
  fake_hud
  "$BASS" hud discord off
  HUD_SLEEP=3 "$GAME" --helper hud 4242 0 3>&- &
  for _ in $(seq 50); do [ -s "$BASS_ROOT/hud" ] && break; sleep 0.1; done
  ! grep -q discord "$BASS_ROOT/hud" || false
  run "$GAME" --helper hud 4242 0
  [ "$(grep -o -- '--pid' "$BASS_ROOT/hud" | wc -l)" -eq 1 ]
  wait
}

@test "bass hud status" {
  monitors 1
  run "$BASS" hud status
  [ "$output" = "Second-monitor HUD: on, but only one monitor is connected" ]
  monitors 2
  run "$BASS" hud status --json
  [ "$(jq -c . <<<"$output")" = '{"hud":true,"discord":true,"screens":2,"text":"Second-monitor HUD: on while a game runs, with Discord below it"}' ]
  for a in "" nope "discord maybe"; do
    # shellcheck disable=SC2086
    run "$BASS" hud $a
    [ "$status" -eq 2 ]
  done
}

# ---- sound delay -------------------------------------------------------------

@test "sound delay: on by default" {
  run "$GAME" fakegame
  grep -q -- '--helper audiodelay [0-9]* 0$' "$BASS_TEST_LOG"
}

@test "sound delay: off with the setting" {
  run "$BASS" audio delay normal
  [ "$output" = "Sound delay in games: normal" ]
  [ "$("$BASS" audio delay status --json | jq -r .delay)" = normal ]
  run "$GAME" fakegame
  ! grep -q -- 'audiodelay' "$BASS_TEST_LOG" || false
  run "$BASS" audio delay fast
  [ "$status" -eq 2 ]
}

fake_delay() {
  mkdir -p "$RUN"
  echo APPID=570 >"$RUN/4242"
  printf 'import sys\nopen("%s/ad","w").write(" ".join(sys.argv[1:]))\n' "$BASS_ROOT" >"$BASS_ROOT/ad.py"
  export BASS_AUDIO_DELAY="$BASS_ROOT/ad.py"
  BEST="$H/.local/state/bass/games/570.audio"
}

@test "sound delay: competitive games start lower; a size that crackled is not tried again" {
  fake_delay
  run "$GAME" --helper audiodelay 4242 0
  [ "$(cat "$BASS_ROOT/ad")" = "--pid 4242 --start 256 --best-file $BEST" ]
  echo "570 # Dota 2" >"$BASS_ROOT/usr/share/bass/games/competitive.list"
  run "$GAME" --helper audiodelay 4242 0
  [[ "$(cat "$BASS_ROOT/ad")" == *"--start 128 "* ]]
  echo 512 >"$BEST"
  run "$GAME" --helper audiodelay 4242 0
  [[ "$(cat "$BASS_ROOT/ad")" == *"--start 512 "* ]]
}

@test "sound delay: a game where nothing held is left alone until its settings are reset" {
  fake_delay
  mkdir -p "${BEST%/*}"
  echo 0 >"$BEST"
  run "$GAME" --helper audiodelay 4242 0
  [ "$status" -eq 0 ]
  [ ! -e "$BASS_ROOT/ad" ]
  "$BASS" game reset 570 >/dev/null
  [ ! -e "$BEST" ]
}

# ---- prepared shaders ----------------------------------------------------------

@test "prepared shaders: loaded beside Steam's own, only when they exist" {
  run "$GAME" fakegame
  [ -z "$(val __GL_SHADER_DISK_CACHE_READ_ONLY_APP_NAME)" ] && [ -z "$(val __GL_SHADER_DISK_CACHE_PATH)" ]
  local nv="$LIBS/shadercache/570/nvidiav1"
  mkdir -p "$nv/GLCache/a/b" && : >"$nv/GLCache/a/b/bass_prepared.bin"
  run "$GAME" fakegame
  [ "$(val __GL_SHADER_DISK_CACHE_PATH)" = "$nv" ]
  [ "$(val __GL_SHADER_DISK_CACHE_READ_ONLY_APP_NAME)" = "steam_shader_cache;steamapp_merged_shader_cache;bass_prepared" ]
  # Steam's own list is kept in front
  __GL_SHADER_DISK_CACHE_PATH="$nv/" __GL_SHADER_DISK_CACHE_READ_ONLY_APP_NAME="a;b" run "$GAME" fakegame
  [ "$(val __GL_SHADER_DISK_CACHE_READ_ONLY_APP_NAME)" = "a;b;bass_prepared" ]
  # a folder of the owner's own: hands off
  __GL_SHADER_DISK_CACHE_PATH=/elsewhere run "$GAME" fakegame
  [ "$(val __GL_SHADER_DISK_CACHE_PATH)" = /elsewhere ] && [ -z "$(val __GL_SHADER_DISK_CACHE_READ_ONLY_APP_NAME)" ]
}

@test "bass prepare starts one unit" {
  idle
  run "$BASS" prepare 570
  [ "$status" -eq 0 ]
  [[ "$output" == "Preparing Dota 2."* ]]
  grep -q "^systemd-run --user --quiet --collect --unit=bass-prepare .*--steam $H/.local/share/Steam --cache $LIBS/shadercache/570 --state $H/.local/state/bass/prepare/570.json --run-dir $RUN$" "$BASS_TEST_LOG"
}

@test "bass prepare refuses while the overclocking search runs" {
  idle
  mkdir -p "$BASS_ROOT/var/lib/bass/oc" "$LIBS/shadercache/570"
  : >"$BASS_ROOT/var/lib/bass/oc/active"
  run "$BASS" prepare 570
  [ "$status" -eq 1 ]
  [[ "$output" == *"overclocking is still testing"* ]]
}

@test "bass prepare refuses while a game runs" {
  idle
  mkdir -p "$RUN" && : >"$RUN/$BASHPID"
  run "$BASS" prepare 570
  [ "$status" -eq 1 ]
  [[ "$output" == *"a game is running"* ]]
}

@test "bass prepare refuses while another game is being prepared, and one that is not installed" {
  run "$BASS" prepare 570
  [ "$status" -eq 1 ]
  [[ "$output" == *"already preparing"* ]]
  run "$BASS" prepare 999
  [[ "$output" == *"not installed"* ]]
}

st() { "$BASS" prepare status 570 --json | jq -r '"\(.state) \(.percent) \(.text)"'; }

@test "bass prepare status" {
  export BASS_PREPARE="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-prepare"
  local s="$H/.local/state/bass/prepare/570.json"
  idle
  [ "$(st)" = "none 0 Not prepared." ]
  mkdir -p "${s%/*}"
  echo '{"state":"running","done":30,"total":120,"text":"x"}' >"$s"
  [ "$(st)" = "stopped 25 Stopped." ] # the PC was turned off meanwhile
  : >"$FX/systemctl.rc"
  [ "$(st)" = "running 25 Building shaders: 25 %" ]
  echo '{"state":"ready","done":1,"total":1,"stamp":"old","text":"Ready"}' >"$s"
  [ "$(st)" = "none 100 Not prepared." ] # the files are gone (Clean up)
  mkdir -p "$LIBS/shadercache/570/nvidiav1/GLCache/a/b" && : >"$LIBS/shadercache/570/nvidiav1/GLCache/a/b/bass_prepared.bin"
  [[ "$(st)" == "stale 100 There are new shaders"* ]]
  run "$BASS" prepare status
  [ "$status" -eq 2 ]
}

# ---- VR --------------------------------------------------------------------------

stub() { # stub <name>...: more commands that only log (and read fixtures)
  local n
  for n in "$@"; do ln -s "$BASS_REPO_DIR/tests/stubs/systemctl" "$BASS_ROOT/bin/$n"; done
}
# Tailscale is not running, its interface has no zone, and the ping stabiliser is on
fresh_network() {
  stub nft
  printf '2 --get-zone-of-interface=tailscale0\n' >"$FX/firewall-cmd.rc"
  echo "3 is-active --quiet tailscaled.service" >"$FX/systemctl.rc"
  mkdir -p "$BASS_ROOT/run/bass"
  printf 'NIC=enp4s0\nUP=42000\nDOWN=\n' >"$BASS_ROOT/run/bass/net-shape"
}

@test "VR over Wi-Fi: only Tailscale's interface is let in, the stabiliser goes off, packets get priority" {
  fresh_network
  "$ROOTTOOL" vr-on tailscale
  assert_called "systemctl start tailscaled.service"
  assert_called "firewall-cmd --quiet --zone=bass-vr --change-interface=tailscale0"
  assert_called "tc qdisc del dev enp4s0 root"
  assert_called "nft -f -"
  # nothing for the local network, nothing that stays
  ! grep -q -- '--permanent\|rich-rule\|source\|enable' "$BASS_TEST_LOG" || false
  "$ROOTTOOL" vr-on tailscale # again: nothing twice
  [ "$(grep -c 'change-interface' "$BASS_TEST_LOG")" -eq 1 ]
  "$ROOTTOOL" vr-off
  assert_called "firewall-cmd --quiet --zone=bass-vr --remove-interface=tailscale0"
  assert_called "nft delete table inet bass_vr"
  assert_called "systemctl stop tailscaled.service"
  [ ! -e "$BASS_ROOT/run/bass/vr" ]
}

@test "VR: a running Tailscale keeps running, and the owner's own zone for it is kept" {
  stub nft
  echo home >"$FX/firewall-cmd"
  echo "1 --quiet --zone=home --query-port=*" >"$FX/firewall-cmd.rc"
  "$ROOTTOOL" vr-on tailscale
  assert_called "firewall-cmd --quiet --zone=home --add-port=9757/udp"
  "$ROOTTOOL" vr-off
  assert_called "firewall-cmd --quiet --zone=home --remove-port=9757/udp"
  ! grep -q -- 'interface=tailscale0 \|bass-vr\|systemctl st' "$BASS_TEST_LOG" || false
}

@test "VR: a firewall that refuses leaves nothing behind" {
  fresh_network
  echo "1 --quiet --zone=bass-vr --change-interface*" >>"$FX/firewall-cmd.rc"
  run "$ROOTTOOL" vr-on tailscale
  [ "$status" -eq 1 ]
  [ ! -e "$BASS_ROOT/run/bass/vr" ]
  assert_called "systemctl stop tailscaled.service"
  ! grep -q '^nft -f' "$BASS_TEST_LOG" || false
}

@test "VR with the cable touches no network at all" {
  "$ROOTTOOL" vr-on usb
  "$ROOTTOOL" vr-off
  [ ! -s "$BASS_TEST_LOG" ]
  run "$ROOTTOOL" vr-on lan
  [ "$status" -eq 2 ]
}

@test "VR: the ping stabiliser does not come back with a game's Boost, except with the cable" {
  local L="$H/.local/state/bass"
  mkdir -p "$L" "$BASS_ROOT/run/bass"
  printf 'DOWN_KBIT=900000\nUP_KBIT=45000\nIDLE_MS=8\nLOADED_DOWN_MS=9\nLOADED_UP_MS=90\nDATE=1\nLINK_MBPS=1000\n' >"$L/net-line"
  shape() { bash -c '. "$BASS_LIB/common.sh"; . "$BASS_LIB/net.sh"; bass_net_shape_args | tr "\n" " "'; }
  [[ "$(shape)" == "--shape-up "* ]]
  echo "on usb" >"$BASS_ROOT/run/bass/vr"
  [[ "$(shape)" == "--shape-up "* ]]
  echo "on tailscale" >"$BASS_ROOT/run/bass/vr"
  [ -z "$(shape)" ]
}

@test "bass vr: setup comes first" {
  stub flatpak
  echo "1 info*" >"$FX/flatpak.rc"
  run "$BASS" vr on
  [ "$status" -eq 1 ]
  [[ "$output" == *"bass vr setup"* ]]
}

@test "bass vr on: WiVRn starts, says nothing on the local network, and its window closing turns all off" {
  stub flatpak tailscale nft
  echo 100.101.102.103 >"$FX/tailscale"
  run "$BASS" vr on
  [ "$status" -eq 0 ]
  [ "$output" = "VR: on. In WiVRn in the headset, connect to 100.101.102.103." ]
  assert_called "systemd-run --user --quiet --collect --unit=bass-vr -p ExecStopPost=/usr/bin/bass vr off -- flatpak run io.github.wivrn.wivrn"
  local c="$H/.var/app/io.github.wivrn.wivrn/config/wivrn/config.json"
  [ "$(jq -c . "$c")" = '{"publish-service":null}' ]
  [ "$("$BASS" vr status --json | jq -r .how)" = tailscale ]
  run "$BASS" vr on usb
  [ "$status" -eq 1 ]
  run "$BASS" vr off
  [ "$("$BASS" vr status)" = "VR: off" ]
  # the owner's own settings of WiVRn stay
  echo '{"publish-service":"avahi","port":1}' >"$c"
  "$BASS" vr on usb
  [ "$(jq -c . "$c")" = '{"publish-service":"avahi","port":1}' ]
}

@test "bass vr on: not signed in to Tailscale: says so and undoes everything" {
  stub flatpak tailscale nft
  BASS_VR_SLEEP=0 run "$BASS" vr on
  [ "$status" -eq 1 ]
  [[ "$output" == *"not signed in"* ]]
  [ ! -e "$BASS_ROOT/run/bass/vr" ]
  ! grep -q '^systemd-run' "$BASS_TEST_LOG" || false
}

# a tailscale that knows a Quest, a phone and answers pings from a file
fake_tailscale() {
  cat >"$BASS_ROOT/bin/tailscale" <<SH
#!/bin/bash
echo "tailscale \$*" >>"$BASS_TEST_LOG"
case "\$1" in
  status) cat "$BASS_ROOT/peers" ;;
  ping) cat "$BASS_ROOT/pongs" ;;
esac
SH
  chmod +x "$BASS_ROOT/bin/tailscale"
  mkdir -p "$BASS_ROOT/run/bass"
  echo "on tailscale" >"$BASS_ROOT/run/bass/vr"
  echo '{"Peer":{"a":{"HostName":"samsung","OS":"android","Online":true,"TailscaleIPs":["100.1.1.1"]},
    "b":{"HostName":"Oculus Quest 2","OS":"android","Online":true,"TailscaleIPs":["100.2.2.2","fd7a::1"]},
    "c":{"HostName":"elyndros","OS":"linux","Online":true,"TailscaleIPs":["100.3.3.3"]}}}' >"$BASS_ROOT/peers"
}
pong() { printf 'pong from quest (100.2.2.2) via %s in %s\n' "$1" "$2"; }

@test "bass vr check: direct and even, uneven, and through a relay" {
  fake_tailscale
  { pong 'DERP(ord)' 48ms; pong 192.168.1.9:41641 5ms; pong 192.168.1.9:41641 7ms; } >"$BASS_ROOT/pongs"
  run "$BASS" vr check
  [ "$output" = "Direct: 6 ms, the slowest 7 ms. Good for VR." ]
  grep -q '^tailscale ping .*100.2.2.2$' "$BASS_TEST_LOG"
  { pong 192.168.1.9:41641 9ms; pong 192.168.1.9:41641 140ms; } >"$BASS_ROOT/pongs"
  run "$BASS" vr check
  [[ "$output" == *"Too uneven"* ]]
  { pong 'DERP(ord)' 48ms; pong 'DERP(ord)' 1.1s; } >"$BASS_ROOT/pongs"
  run "$BASS" vr check
  [[ "$output" == "Through the internet (574 ms)"*"USB cable"* ]]
  : >"$BASS_ROOT/pongs"
  run "$BASS" vr check
  [[ "$output" == *"does not answer"* ]]
}

@test "bass vr check: the headset is not there, or VR is off" {
  fake_tailscale
  echo '{"Peer":null}' >"$BASS_ROOT/peers"
  run "$BASS" vr check
  [ "$status" -eq 1 ]
  [[ "$output" == *"not on Tailscale right now"* ]]
  echo "on usb" >"$BASS_ROOT/run/bass/vr"
  run "$BASS" vr check
  [ "$status" -eq 1 ]
}

@test "the packet rule is one nft accepts, and the VR zone opens WiVRn's port and nothing else" {
  local r="$BASS_ROOT/rule" z="$BASS_REPO_DIR/packages/bass-settings/firewalld/zones/bass-vr.xml"
  sed -n "/nft -f - <<'NFT'/,/^NFT/p" "$ROOTTOOL" | sed '1d;$d' >"$r"
  grep -q 'meta mark & 0xff0000 == 0x80000 meta l4proto udp ip dscp set ef' "$r"
  if command -v nft >/dev/null && unshare -n true 2>/dev/null; then unshare -n nft -c -f "$r"; fi
  python3 - "$z" <<'PY'
import sys, xml.etree.ElementTree as e
z = e.parse(sys.argv[1]).getroot()
assert z.get("target") == "DROP"
assert [(c.tag, c.attrib) for c in z if c.tag not in ("short", "description")] == [
    ("port", {"port": "9757", "protocol": p}) for p in ("tcp", "udp")]
PY
}

@test "a game started in VR may reach WiVRn and gets no HUD" {
  monitors 2
  mkdir -p "$BASS_ROOT/run/bass" "$BASS_ROOT/var/lib/flatpak/app/io.github.wivrn.wivrn"
  echo "on usb" >"$BASS_ROOT/run/bass/vr"
  PRESSURE_VESSEL_FILESYSTEMS_RW=/mine run "$GAME" fakegame
  [ "$(val PRESSURE_VESSEL_IMPORT_OPENXR_1_RUNTIMES)" = 1 ]
  [ "$(val PRESSURE_VESSEL_FILESYSTEMS_RW)" = "/mine:/var/lib/flatpak/app/io.github.wivrn.wivrn" ]
  ! grep -q -- '--helper hud' "$BASS_TEST_LOG" || false
}

@test "a game started without VR is told nothing about it" {
  run "$GAME" fakegame
  [ -z "$(val PRESSURE_VESSEL_IMPORT_OPENXR_1_RUNTIMES)" ]
}

@test "packaged: every new program, and what VR needs" {
  local c="$BASS_REPO_DIR/packages/bass-cli/PKGBUILD" g="$BASS_REPO_DIR/packages/bass-controlcenter" f
  for f in bass-audio-delay bass-prepare; do
    [ -x "$BASS_REPO_DIR/packages/bass-cli/libexec/$f" ]
    grep -q "/usr/lib/bass/$f\"" "$c"
  done
  [ -x "$g/bass-hud" ] && [ -f "$g/pysrc/bass_cc/hud_layout.js" ]
  grep -q '/usr/bin/bass-hud"' "$g/PKGBUILD"
  grep -qxF "  'tailscale' 'android-tools' 'android-udev'" "$BASS_REPO_DIR/packages/bass-meta/PKGBUILD"
  cd "$BASS_REPO_DIR" && shellcheck -S warning -x packages/bass-cli/lib/{hud,game-audio,prepare,vr}.sh
}
