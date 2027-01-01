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

# ---- wireless VR -----------------------------------------------------------------

@test "VR on opens only the home network, off takes back exactly that" {
  echo "1 --quiet --query-rich-rule*" >"$FX/firewall-cmd.rc"
  echo "3 is-active --quiet avahi-daemon.service" >"$FX/systemctl.rc"
  "$ROOTTOOL" vr-on
  [ "$(grep -c -- '--add-rich-rule' "$BASS_TEST_LOG")" -eq 9 ]
  grep -qxF 'firewall-cmd --quiet --add-rich-rule=rule family=ipv4 source address=192.168.0.0/16 port port=9757 protocol=udp accept' "$BASS_TEST_LOG"
  ! grep -q -- '--permanent' "$BASS_TEST_LOG" || false
  ! grep '^systemctl' "$BASS_TEST_LOG" | grep -q enable || false
  assert_called "systemctl start avahi-daemon.service"
  "$ROOTTOOL" vr-on # again: nothing twice
  [ "$(grep -c -- '--add-rich-rule' "$BASS_TEST_LOG")" -eq 9 ]
  "$ROOTTOOL" vr-off
  diff <(sed -n 's/.*--add-rich-rule=//p' "$BASS_TEST_LOG") <(sed -n 's/.*--remove-rich-rule=//p' "$BASS_TEST_LOG")
  assert_called "systemctl stop avahi-daemon.socket avahi-daemon.service"
  [ ! -e "$BASS_ROOT/run/bass/vr" ]
}

@test "VR on leaves the owner's own rules and a running avahi alone" {
  "$ROOTTOOL" vr-on # every rule is there already, avahi runs
  "$ROOTTOOL" vr-off
  ! grep -q -- '--remove-rich-rule\|systemctl st' "$BASS_TEST_LOG" || false
}

@test "VR on that the firewall refuses leaves nothing open" {
  printf '1 --quiet --query-rich-rule*\n1 --quiet --add-rich-rule*10.0.0.0*\n' >"$FX/firewall-cmd.rc"
  run "$ROOTTOOL" vr-on
  [ "$status" -eq 1 ]
  [ ! -e "$BASS_ROOT/run/bass/vr" ]
  [ "$(grep -c -- '--remove-rich-rule' "$BASS_TEST_LOG")" -eq 4 ]
}

@test "bass vr: setup comes first" {
  ln -s "$BASS_REPO_DIR/tests/stubs/systemctl" "$BASS_ROOT/bin/flatpak"
  echo "1 info*" >"$FX/flatpak.rc"
  run "$BASS" vr on
  [ "$status" -eq 1 ]
  [[ "$output" == *"bass vr setup"* ]]
  run "$BASS" vr setup
  assert_called "flatpak install -y --system flathub io.github.wivrn.wivrn"
}

@test "bass vr on starts WiVRn, and its window closing turns it off" {
  ln -s "$BASS_REPO_DIR/tests/stubs/systemctl" "$BASS_ROOT/bin/flatpak"
  run "$BASS" vr on
  [ "$status" -eq 0 ]
  assert_called "systemd-run --user --quiet --collect --unit=bass-vr -p ExecStopPost=/usr/bin/bass vr off -- flatpak run io.github.wivrn.wivrn"
  [ "$("$BASS" vr status)" = "Wireless VR: on" ]
  run "$BASS" vr off
  [ "$("$BASS" vr status)" = "Wireless VR: off" ]
}

@test "a game started in VR may reach WiVRn and gets no HUD" {
  monitors 2
  mkdir -p "$BASS_ROOT/run/bass" "$BASS_ROOT/var/lib/flatpak/app/io.github.wivrn.wivrn"
  echo on >"$BASS_ROOT/run/bass/vr"
  PRESSURE_VESSEL_FILESYSTEMS_RW=/mine run "$GAME" fakegame
  [ "$(val PRESSURE_VESSEL_IMPORT_OPENXR_1_RUNTIMES)" = 1 ]
  [ "$(val PRESSURE_VESSEL_FILESYSTEMS_RW)" = "/mine:/var/lib/flatpak/app/io.github.wivrn.wivrn" ]
  ! grep -q -- '--helper hud' "$BASS_TEST_LOG" || false
}

@test "a game started without VR is told nothing about it" {
  run "$GAME" fakegame
  [ -z "$(val PRESSURE_VESSEL_IMPORT_OPENXR_1_RUNTIMES)" ]
}

@test "packaged: every new program, and avahi, which nothing enables" {
  local c="$BASS_REPO_DIR/packages/bass-cli/PKGBUILD" g="$BASS_REPO_DIR/packages/bass-controlcenter" f
  for f in bass-audio-delay bass-prepare; do
    [ -x "$BASS_REPO_DIR/packages/bass-cli/libexec/$f" ]
    grep -q "/usr/lib/bass/$f\"" "$c"
  done
  [ -x "$g/bass-hud" ] && [ -f "$g/pysrc/bass_cc/hud_layout.js" ]
  grep -q '/usr/bin/bass-hud"' "$g/PKGBUILD"
  grep -qxF "  'avahi'" "$BASS_REPO_DIR/packages/bass-meta/PKGBUILD"
  cd "$BASS_REPO_DIR" && shellcheck -S warning -x packages/bass-cli/lib/{hud,game-audio,prepare,vr}.sh
}
