#!/usr/bin/env bats
# Allow tearing per game (lib/game-tearing.sh, bin/bass-game, bass boost
# restore-session): a KWin rule group [bass-tearing-<appid>] in the owner's
# ~/.config/kwinrulesrc only while the game runs.
load helpers

setup() {
  setup_bass_env
  GAME="$BASS_REPO_DIR/packages/bass-cli/bin/bass-game"
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  export HOME=/home/tester XDG_RUNTIME_DIR=/run/user/1000
  unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME SteamAppId SteamGameId DRM_INFO_JSON
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  RUN="$BASS_ROOT/run/user/1000/bass/game-run"
  RULES="$BASS_ROOT/home/tester/.config/kwinrulesrc"
  STATE="$BASS_ROOT/home/tester/.local/state/bass/games"
  mkdir -p "$BASS_ROOT/bin" "${RULES%/*}"
  # the owner's own rules: never touched
  cat >"$RULES" <<'EOF'
[General]
count=1
rules=1b2c

[1b2c]
Description=My browser on screen 2
wmclass=firefox
wmclassmatch=1
screen=1
screenrule=3
EOF
  cp "$RULES" "$BASS_ROOT/owner-rules"
  # a fake game: logs its arguments, copies the rules file and its run record
  cat >"$BASS_ROOT/bin/fakegame" <<SH
#!/usr/bin/env bash
printf 'fakegame %s\n' "\$*" >>"$BASS_TEST_LOG"
cp "$RULES" "$BASS_ROOT/rules-during" 2>/dev/null
cat "$RUN"/* >"$BASS_ROOT/record-during" 2>/dev/null
exit 0
SH
  # Steam's Proton as the game command sees it: <tool dir>/proton
  mkdir -p "$BASS_ROOT/steam/Proton - Experimental"
  cp "$BASS_ROOT/bin/fakegame" "$BASS_ROOT/steam/Proton - Experimental/proton"
  PROTON="$BASS_ROOT/steam/Proton - Experimental/proton"
  # a game that runs until the test touches stop-<name>
  cat >"$BASS_ROOT/bin/waitgame" <<SH
#!/usr/bin/env bash
while [ -d "$BASS_ROOT" ] && [ ! -e "$BASS_ROOT/stop-\$1" ]; do sleep 0.1; done
SH
  chmod +x "$BASS_ROOT/bin/fakegame" "$BASS_ROOT/bin/waitgame" "$PROTON"
  export PATH="$BASS_ROOT/bin:$PATH"
}
teardown() {
  [ -n "${LIVE:-}" ] && kill "$LIVE" 2>/dev/null
  rm -rf "$FX"
  teardown_bass_env
}

# lib: source the libraries bass-game uses, then run the given bash code
lib() {
  bash -c 'for f in common game game-run game-tearing; do source "$1/packages/bass-cli/lib/$f.sh" || exit 99; done
    eval "$2"' _ "$BASS_REPO_DIR" "$1"
}

# group <file> <name>: print the group's lines (header to the next header)
group() { awk -v h="[$2]" '$0 == h {p = 1; print; next} /^\[/ {p = 0} p && NF' "$1"; }

# winclass <appid> <class>: Bass learned the game's window class
winclass() { mkdir -p "$STATE"; echo "WINCLASS=$2" >"$STATE/$1.auto"; }

expected_group() {
  printf '%s\n' "[bass-tearing-$1]" "Description=Bass: allow tearing" "wmclass=$2" "wmclassmatch=1" \
    "tearing=true" "tearingrule=2"
}

# game_pid: bass-game's own pid, from its watcher unit name
game_pid() { grep -o 'bass-game-boost-[0-9]*' "$BASS_TEST_LOG" | head -1 | sed 's/.*-//'; }

@test "TEARING on: the rule group is written before the game starts and removed at exit, the owner's other rules untouched" {
  "$BASS" game set 730 tearing=on
  winclass 730 cs2
  SteamAppId=730 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  [ "$(group "$BASS_ROOT/rules-during" bass-tearing-730)" = "$(expected_group 730 cs2)" ]
  [ "$(group "$BASS_ROOT/rules-during" 1b2c)" = "$(group "$BASS_ROOT/owner-rules" 1b2c)" ]
  grep -qx 'TEAR_GROUP=bass-tearing-730' "$BASS_ROOT/record-during"
  # KWin is told before the game and again after the group is gone
  [ "$(grep -E '^(qdbus6 org.kde.KWin /KWin reconfigure|fakegame)' "$BASS_TEST_LOG" | tr '\n' '|')" = \
    "qdbus6 org.kde.KWin /KWin reconfigure|fakegame -x|qdbus6 org.kde.KWin /KWin reconfigure|" ]
  # after: the owner's file exactly as it was, nothing left beside it
  cmp "$RULES" "$BASS_ROOT/owner-rules"
  [ -z "$(find "${RULES%/*}" -maxdepth 1 -name '.kwinrulesrc*')" ]
  # a known class: no learning helper
  ! grep -q 'helper-[0-9]*-winclass' "$BASS_TEST_LOG" || false
}

@test "TEARING off, or auto for a game off the competitive list: no rule" {
  "$BASS" game set 730 tearing=off
  winclass 730 cs2
  SteamAppId=730 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  ! grep -q bass-tearing "$BASS_ROOT/rules-during" || false
  ! grep -q '^qdbus6' "$BASS_TEST_LOG" || false
  winclass 570 dota2
  SteamAppId=570 run "$GAME" fakegame
  ! grep -q bass-tearing "$BASS_ROOT/rules-during" || false
  # auto for a game on the competitive list: on
  mkdir -p "$BASS_ROOT/usr/share/bass/games"
  echo 570 >"$BASS_ROOT/usr/share/bass/games/competitive.list"
  SteamAppId=570 run "$GAME" fakegame
  [ "$(group "$BASS_ROOT/rules-during" bass-tearing-570)" = "$(expected_group 570 dota2)" ]
}

@test "a Proton game without WINCLASS uses steam_app_<appid>" {
  "$BASS" game set 1422450 tearing=on
  SteamAppId=1422450 run "$GAME" "$PROTON" waitforexitandrun game.exe
  [ "$status" -eq 0 ]
  assert_called "fakegame waitforexitandrun game.exe"
  [ "$(group "$BASS_ROOT/rules-during" bass-tearing-1422450)" = "$(expected_group 1422450 steam_app_1422450)" ]
  cmp "$RULES" "$BASS_ROOT/owner-rules"
  ! grep -q 'helper-[0-9]*-winclass' "$BASS_TEST_LOG" || false
}

@test "a native game without WINCLASS gets no rule but starts the winclass helper" {
  "$BASS" game set 730 tearing=on
  SteamAppId=730 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  assert_called "fakegame "
  ! grep -q bass-tearing "$BASS_ROOT/rules-during" || false
  ! grep -q '^TEAR_GROUP=' "$BASS_ROOT/record-during" || false
  local pid
  pid="$(game_pid)"
  [[ "$pid" =~ ^[0-9]+$ ]]
  assert_called "systemd-run --user --quiet --collect --nice=10 -p CPUWeight=20 --unit=bass-game-helper-$pid-winclass -- /usr/bin/bass-game --helper winclass $pid 60"
  # the helper starts after the game was started
  [ "$(grep -n -- "--unit=bass-game-730-$pid " "$BASS_TEST_LOG" | cut -d: -f1)" -lt \
    "$(grep -n "^systemd-run .*helper-$pid-winclass" "$BASS_TEST_LOG" | cut -d: -f1)" ]
  cmp "$RULES" "$BASS_ROOT/owner-rules"
}

@test "winclass helper: a one-shot KWin script with a unique token; the class from the journal goes to WINCLASS" {
  local p
  for p in 100 101 102; do mkdir -p "$BASS_ROOT/proc/$p"; done
  echo '100 (bass-game) S 1 100' >"$BASS_ROOT/proc/100/stat"
  echo '101 (cs2.sh) S 100 100' >"$BASS_ROOT/proc/101/stat"
  echo '102 (cs2) S 101 100' >"$BASS_ROOT/proc/102/stat"
  mkdir -p "$RUN"
  echo APPID=730 >"$RUN/100"
  # KWin: loadScript answers a script id and keeps a copy of the script
  cat >"$BASS_ROOT/bin/qdbus6" <<SH
#!/usr/bin/env bash
printf 'qdbus6 %s\n' "\$*" >>"$BASS_TEST_LOG"
case "\$3" in
  org.kde.kwin.Scripting.loadScript) cp "\$4" "$BASS_ROOT/script.js"; echo 7 ;;
esac
SH
  # the journal: KWin's line for this script's token, plus an older run's line
  cat >"$BASS_ROOT/bin/journalctl" <<SH
#!/usr/bin/env bash
printf 'journalctl %s\n' "\$*" >>"$BASS_TEST_LOG"
tok="\$(grep -o 'bass-winclass:[0-9a-f]*:' "$BASS_ROOT/script.js" | head -1)"
echo "js: bass-winclass:0123456789abcdef:stale"
echo "js: \${tok}cs2"
SH
  chmod +x "$BASS_ROOT/bin/qdbus6" "$BASS_ROOT/bin/journalctl"
  run "$GAME" --helper winclass 100 0
  [ "$status" -eq 0 ]
  # the script: the game's pids, windows of those pids print the token and class
  grep -q '\[101, *102\]' "$BASS_ROOT/script.js"
  grep -q 'workspace.windowList()' "$BASS_ROOT/script.js"
  grep -q 'resourceClass' "$BASS_ROOT/script.js"
  local tok
  tok="$(grep -o 'bass-winclass:[0-9a-f]*:' "$BASS_ROOT/script.js" | head -1 | cut -d: -f2)"
  [ "${#tok}" -ge 16 ]
  grep -Eq "^qdbus6 org.kde.KWin /Scripting org.kde.kwin.Scripting.loadScript [^ ]+\.js bass-winclass-$tok\$" "$BASS_TEST_LOG"
  assert_called "qdbus6 org.kde.KWin /Scripting/Script7 org.kde.kwin.Script.run"
  assert_called "qdbus6 org.kde.KWin /Scripting org.kde.kwin.Scripting.unloadScript bass-winclass-$tok"
  grep -Eq '^journalctl --user -u plasma-kwin_wayland.service -o cat --since [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]{8}$' "$BASS_TEST_LOG"
  [ "$(cat "$STATE/730.auto")" = "WINCLASS=cs2" ]
  # the script file is gone
  [ -z "$(find "$BASS_ROOT/run" -name '*.js')" ]
  # a second run gets a new token, and a known class makes it do nothing
  : >"$BASS_TEST_LOG"
  run "$GAME" --helper winclass 100 0
  [ "$status" -eq 0 ]
  ! grep -q loadScript "$BASS_TEST_LOG" || false
}

@test "winclass helper: KWin refusing the script stores nothing and unloads it" {
  mkdir -p "$BASS_ROOT/proc/100" "$BASS_ROOT/proc/101" "$RUN"
  echo '100 (bass-game) S 1 100' >"$BASS_ROOT/proc/100/stat"
  echo '101 (cs2) S 100 100' >"$BASS_ROOT/proc/101/stat"
  echo APPID=730 >"$RUN/100"
  echo -- -1 >"$FX/qdbus6"
  run "$GAME" --helper winclass 100 0
  [ "$status" -ne 0 ]
  ! grep -q 'Script.run' "$BASS_TEST_LOG" || false
  grep -q 'unloadScript bass-winclass-' "$BASS_TEST_LOG"
  [ ! -e "$STATE/730.auto" ]
  [ -z "$(find "$BASS_ROOT/run" -name '*.js')" ]
}

@test "the winclass helper unloads its KWin script and removes it when stopped midway" {
  mkdir -p "$BASS_ROOT/proc/100" "$BASS_ROOT/proc/101" "$RUN"
  echo '100 (bass-game) S 1 100' >"$BASS_ROOT/proc/100/stat"
  echo '101 (cs2) S 100 100' >"$BASS_ROOT/proc/101/stat"
  echo APPID=730 >"$RUN/100"
  echo 7 >"$FX/qdbus6"
  "$GAME" --helper winclass 100 0 3>&- >/dev/null 2>&1 & local pid=$!
  for _ in $(seq 100); do grep -q '^journalctl' "$BASS_TEST_LOG" && break; sleep 0.05; done
  grep -q '^journalctl' "$BASS_TEST_LOG"
  [ -n "$(find "$BASS_ROOT/run" -name 'winclass-*.js')" ]
  kill -TERM "$pid"
  local rc=0
  wait "$pid" || rc=$?
  [ "$rc" -eq 143 ]
  [ "$(grep -c '^qdbus6 org.kde.KWin /Scripting org.kde.kwin.Scripting.unloadScript bass-winclass-' "$BASS_TEST_LOG")" -eq 1 ]
  [ -z "$(find "$BASS_ROOT/run" -name '*.js')" ]
}

@test "two games: each removes only its own group" {
  "$BASS" game set 730 tearing=on
  "$BASS" game set 570 tearing=on
  winclass 730 cs2
  winclass 570 dota2
  SteamAppId=730 "$GAME" waitgame a 3>&- & local p1=$!
  SteamAppId=570 "$GAME" waitgame b 3>&- & local p2=$!
  LIVE="$p1 $p2"
  for _ in $(seq 100); do
    [ -n "$(group "$RULES" bass-tearing-730)" ] && [ -n "$(group "$RULES" bass-tearing-570)" ] && break
    sleep 0.1
  done
  [ "$(group "$RULES" bass-tearing-730)" = "$(expected_group 730 cs2)" ]
  [ "$(group "$RULES" bass-tearing-570)" = "$(expected_group 570 dota2)" ]
  touch "$BASS_ROOT/stop-a"
  wait "$p1"
  [ -z "$(group "$RULES" bass-tearing-730)" ]
  [ "$(group "$RULES" bass-tearing-570)" = "$(expected_group 570 dota2)" ]
  [ "$(group "$RULES" 1b2c)" = "$(group "$BASS_ROOT/owner-rules" 1b2c)" ]
  touch "$BASS_ROOT/stop-b"
  wait "$p2"
  LIVE=""
  cmp "$RULES" "$BASS_ROOT/owner-rules"
}

@test "rule edits are serialised: parallel adds lose nothing, removes leave the rest" {
  run lib 'for i in 1 2 3 4 5 6 7 8; do _tear_rule_add "10$i" "game$i" & done; wait'
  [ "$status" -eq 0 ]
  local i
  for i in 1 2 3 4 5 6 7 8; do
    [ "$(group "$RULES" "bass-tearing-10$i")" = "$(expected_group "10$i" "game$i")" ]
  done
  [ -e "$BASS_ROOT/run/user/1000/bass/kwinrules.lock" ]
  run lib 'for i in 1 3 5 7; do _tear_rule_remove "10$i" & done; wait'
  for i in 2 4 6 8; do [ -n "$(group "$RULES" "bass-tearing-10$i")" ]; done
  for i in 1 3 5 7; do [ -z "$(group "$RULES" "bass-tearing-10$i")" ]; done
  [ "$(group "$RULES" 1b2c)" = "$(group "$BASS_ROOT/owner-rules" 1b2c)" ]
  # adding the same game twice keeps one group; removing a missing one changes nothing
  run lib '_tear_rule_add 102 game2 && _tear_rule_add 102 other'
  [ "$(grep -c '^\[bass-tearing-102\]$' "$RULES")" -eq 1 ]
  [ "$(group "$RULES" bass-tearing-102)" = "$(expected_group 102 other)" ]
  : >"$BASS_TEST_LOG"
  run lib '_tear_rule_remove 999'
  [ "$status" -eq 0 ]
  ! grep -q reconfigure "$BASS_TEST_LOG" || false
  # bad input is refused
  run lib '_tear_rule_add 12x cs2'
  [ "$status" -eq 2 ]
  run lib '_tear_rule_add 12 "a b"'
  [ "$status" -eq 2 ]
}

@test "no kwinrulesrc yet: the rule creates it, and removing leaves an empty file" {
  rm -f "$RULES"
  rmdir "${RULES%/*}"
  run lib '_tear_rule_add 730 cs2'
  [ "$status" -eq 0 ]
  [ "$(cat "$RULES")" = "$(expected_group 730 cs2)" ]
  run lib '_tear_rule_remove 730'
  [ "$status" -eq 0 ]
  ! grep -q . "$RULES" || false
}

@test "drm_info: async flips -> yes; without -> no; cached for the boot" {
  run lib 'bass_tearing_supported'
  [ "$status" -eq 0 ]
  [ "$output" = yes ]
  assert_called "drm_info -j"
  [ "$(cat "$BASS_ROOT/run/user/1000/bass/tearing-supported")" = yes ]
  # cached: drm_info is not asked again
  : >"$BASS_TEST_LOG"
  DRM_INFO_JSON="$BASS_REPO_DIR/tests/stubs/fixtures/drm_info-noasync.json" run lib 'bass_tearing_supported'
  [ "$output" = yes ]
  ! grep -q drm_info "$BASS_TEST_LOG" || false
  rm -f "$BASS_ROOT/run/user/1000/bass/tearing-supported"
  DRM_INFO_JSON="$BASS_REPO_DIR/tests/stubs/fixtures/drm_info-noasync.json" run lib 'bass_tearing_supported'
  [ "$output" = no ]
  # drm_info failing or printing nonsense: unknown (and asked again next time)
  rm -f "$BASS_ROOT/run/user/1000/bass/tearing-supported"
  echo '1 *' >"$FX/drm_info.rc"
  run lib 'bass_tearing_supported'
  [ "$output" = unknown ]
  [ ! -e "$BASS_ROOT/run/user/1000/bass/tearing-supported" ]
  rm -f "$FX/drm_info.rc"
  echo '{"x":' >"$FX/bad.json"
  DRM_INFO_JSON="$FX/bad.json" run lib 'bass_tearing_supported'
  [ "$output" = unknown ]
}

@test "driver without async flips -> no rule, speed status says not supported" {
  export DRM_INFO_JSON="$BASS_REPO_DIR/tests/stubs/fixtures/drm_info-noasync.json"
  "$BASS" game set 730 tearing=on
  winclass 730 cs2
  SteamAppId=730 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  assert_called "fakegame "
  [[ "$output" == *"bass-game: tearing isn't supported by the graphics driver yet; starting without it"* ]]
  ! grep -q bass-tearing "$BASS_ROOT/rules-during" || false
  ! grep -q reconfigure "$BASS_TEST_LOG" || false
  ! grep -q 'helper-[0-9]*-winclass' "$BASS_TEST_LOG" || false
  # what the Speed page reads
  run lib 'bass_tearing_supported'
  [ "$output" = no ]
  # and the Speed page says it
  run "$BASS" speed status --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.tearing_supported == "no"'
  echo "$output" | jq -e '.items[] | select(.id == "tearing") | .on == false and .text == "Tearing isn'"'"'t supported by the graphics driver yet"'
}

@test "drm_info missing -> unknown, rule written" {
  local nodrm="$BASS_ROOT/stubs-nodrm" f
  mkdir -p "$nodrm"
  for f in "$BASS_REPO_DIR"/tests/stubs/*; do
    [ "${f##*/}" = drm_info ] || ln -s "$f" "$nodrm/"
  done
  export PATH="$BASS_ROOT/bin:$nodrm:${PATH//$BASS_REPO_DIR\/tests\/stubs:/}"
  ! command -v drm_info || false
  run lib 'bass_tearing_supported'
  [ "$output" = unknown ]
  "$BASS" game set 730 tearing=on
  winclass 730 cs2
  SteamAppId=730 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  [[ "$output" != *"tearing"* ]]
  [ "$(group "$BASS_ROOT/rules-during" bass-tearing-730)" = "$(expected_group 730 cs2)" ]
  cmp "$RULES" "$BASS_ROOT/owner-rules"
}

@test "a rule file that cannot be written: the game still starts, with a note" {
  "$BASS" game set 730 tearing=on
  winclass 730 cs2
  # a folder where the file should be: nothing can read or replace it
  rm -f "$RULES"
  mkdir "$RULES"
  SteamAppId=730 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  [ -d "$RULES" ] && [ -z "$(ls -A "$RULES")" ]
  assert_called "fakegame "
  [[ "$output" == *"bass-game: could not add the tearing rule; starting without it"* ]]
}

@test "restore-session removes stale [bass-tearing-*] groups" {
  {
    echo
    expected_group 730 cs2
    echo
    expected_group 570 dota2
  } >>"$RULES"
  # a game still running keeps its rules
  mkdir -p "$RUN"
  sleep 30 & LIVE=$!
  echo APPID=730 >"$RUN/$LIVE"
  run "$BASS" boost restore-session
  [ "$status" -eq 0 ]
  [ -n "$(group "$RULES" bass-tearing-730)" ]
  # no live game (a dead game's record does not count): all of Bass's groups go
  kill "$LIVE"; wait "$LIVE" 2>/dev/null || true
  run "$BASS" boost restore-session
  [ "$status" -eq 0 ]
  cmp "$RULES" "$BASS_ROOT/owner-rules"
  assert_called "qdbus6 org.kde.KWin /KWin reconfigure"
  # Boost on: restore-session does nothing
  expected_group 730 cs2 >>"$RULES"
  mkdir -p "$BASS_ROOT/run/bass"; echo on >"$BASS_ROOT/run/bass/boost"
  run "$BASS" boost restore-session
  [ -n "$(group "$RULES" bass-tearing-730)" ]
}

@test "kill -9 of bass-game: the watcher removes the group" {
  "$BASS" game set 730 tearing=on
  winclass 730 cs2
  SteamAppId=730 "$GAME" waitgame a 3>&- & local pid=$!
  for _ in $(seq 100); do [ -n "$(group "$RULES" bass-tearing-730)" ] && break; sleep 0.1; done
  [ -n "$(group "$RULES" bass-tearing-730)" ]
  kill -9 "$pid"; wait "$pid" 2>/dev/null || true
  touch "$BASS_ROOT/stop-a"
  [ -n "$(group "$RULES" bass-tearing-730)" ]
  run "$GAME" --watch "$pid"
  [ "$status" -eq 0 ]
  cmp "$RULES" "$BASS_ROOT/owner-rules"
  [ ! -e "$RUN/$pid" ] && [ ! -e "$RUN/$pid.down" ]
  # run again (a hook may run twice after a kill): nothing changes
  printf 'APPID=730\nTEAR_GROUP=bass-tearing-730\n' >"$RUN/$pid.down"
  run lib "_tear_rule_teardown $pid"
  [ "$status" -eq 0 ]
  cmp "$RULES" "$BASS_ROOT/owner-rules"
}

@test "the teardown hook keeps a group another live game of the same app id still uses" {
  run lib '_tear_rule_add 730 cs2'
  mkdir -p "$RUN"
  sleep 30 & LIVE=$!
  printf 'APPID=730\nTEAR_GROUP=bass-tearing-730\n' >"$RUN/$LIVE"
  printf 'APPID=730\nTEAR_GROUP=bass-tearing-730\n' >"$RUN/4242.down"
  run lib '_tear_rule_teardown 4242'
  [ -n "$(group "$RULES" bass-tearing-730)" ]
  kill "$LIVE"; wait "$LIVE" 2>/dev/null || true
  run lib '_tear_rule_teardown 4242'
  cmp "$RULES" "$BASS_ROOT/owner-rules"
}

@test "game-tearing.sh missing: the game still starts" {
  local lib="$BASS_ROOT/testlib" f
  mkdir -p "$lib"
  for f in "$BASS_REPO_DIR"/packages/bass-cli/lib/*.sh; do [ "${f##*/}" = game-tearing.sh ] || ln -s "$f" "$lib/"; done
  "$BASS" game set 730 tearing=on
  winclass 730 cs2
  SteamAppId=730 BASS_LIB="$lib" run "$GAME" fakegame -z
  [ "$status" -eq 0 ]
  assert_called "fakegame -z"
  cmp "$RULES" "$BASS_ROOT/owner-rules"
}

@test "bass-meta does not depend on drm_info (not in the Arch/CachyOS repos; without it the check says unknown, which allows tearing)" {
  deps=$(sed 's/#.*$//' "$BASS_REPO_DIR/packages/bass-meta/PKGBUILD" | awk '/^depends=\(/{b=1} b{print} b&&/\)/{exit}')
  [[ "$deps" != *"'drm_info'"* ]]
}

@test "the drm_info stub and its fixtures are documented" {
  grep -q '`drm_info`' "$BASS_REPO_DIR/tests/stubs/README.md"
  grep -q 'DRM_INFO_JSON' "$BASS_REPO_DIR/tests/stubs/README.md"
}

@test "game-tearing.sh passes shellcheck" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/game-tearing.sh" "$GAME" \
    "$BASS_REPO_DIR/packages/bass-cli/lib/boost.sh" "$BASS_REPO_DIR/tests/stubs/drm_info"
}
