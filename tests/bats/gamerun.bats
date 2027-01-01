#!/usr/bin/env bats
# bass-game's run record and its one teardown (lib/game-run.sh, bin/bass-game).
load helpers

setup() {
  setup_bass_env
  GAME="$BASS_REPO_DIR/packages/bass-cli/bin/bass-game"
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  export HOME=/home/tester XDG_RUNTIME_DIR=/run/user/1000
  unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME SteamAppId SteamGameId
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  RUN="$BASS_ROOT/run/user/1000/bass/game-run"
  GB="$BASS_ROOT/run/user/1000/bass/game-boost"
  mkdir -p "$BASS_ROOT/bin"
  # a fake game: logs its arguments and copies its run record while it runs
  cat >"$BASS_ROOT/bin/fakegame" <<SH
#!/usr/bin/env bash
printf 'fakegame %s\n' "\$*" >>"$BASS_TEST_LOG"
cat "$RUN"/* >"$BASS_ROOT/record-during" 2>/dev/null
ls "$RUN" >"$BASS_ROOT/pid-during" 2>/dev/null
exit \${FAKEGAME_RC:-0}
SH
  # a game that runs until the test touches stop-<name>
  cat >"$BASS_ROOT/bin/waitgame" <<SH
#!/usr/bin/env bash
while [ -d "$BASS_ROOT" ] && [ ! -e "$BASS_ROOT/stop-\$1" ]; do sleep 0.1; done
SH
  chmod +x "$BASS_ROOT/bin/fakegame" "$BASS_ROOT/bin/waitgame"
  export PATH="$BASS_ROOT/bin:$PATH"
}
teardown() {
  [ -n "${LIVE:-}" ] && kill "$LIVE" 2>/dev/null
  rm -rf "$FX"
  teardown_bass_env
}

# use_test_hook: bass-game sources a game-run.sh that adds a teardown hook
# logging "hook <pid> APPID=<value read from the record>".
use_test_hook() {
  local lib="$BASS_ROOT/testlib" f
  mkdir -p "$lib"
  for f in "$BASS_REPO_DIR"/packages/bass-cli/lib/*.sh; do ln -s "$f" "$lib/"; done
  rm -f "$lib/game-run.sh"
  cat >"$lib/game-run.sh" <<SH
. "$BASS_REPO_DIR/packages/bass-cli/lib/game-run.sh"
_test_hook() { printf 'hook %s APPID=%s\n' "\$1" "\$(bass_run_get "\$1" APPID)" >>"$BASS_TEST_LOG"; }
BASS_TEARDOWN_HOOKS+=(_test_hook)
SH
  export BASS_LIB="$lib"
}

# lib: source common.sh and game-run.sh, then run the given bash code
lib() {
  bash -c 'source "$1/packages/bass-cli/lib/common.sh" && source "$1/packages/bass-cli/lib/game-run.sh" || exit 99
    eval "$2"' _ "$BASS_REPO_DIR" "$1"
}

@test "bass_run_dir is the session's runtime dir" {
  run lib 'bass_run_dir'
  [ "$status" -eq 0 ]
  [ "$output" = "$RUN" ]
}

@test "bass_run_record appends keys; bass_run_get reads the last value" {
  run lib 'bass_run_record 4242 APPID=570 SCOPE=x.scope && bass_run_record 4242 SCOPE=y.scope && bass_run_get 4242 APPID && bass_run_get 4242 SCOPE'
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf '570\ny.scope')" ]
  run lib 'bass_run_get 4242 NOPE'
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  run lib 'bass_run_get 99999 APPID'
  [ "$status" -eq 1 ]
}

@test "bass_run_record refuses bad pids, keys and values" {
  run lib 'bass_run_record abc APPID=1'
  [ "$status" -eq 2 ]
  run lib 'bass_run_record 1 lower=1'
  [ "$status" -eq 2 ]
  run lib "bass_run_record 1 \$'APPID=1\nX=2'"
  [ "$status" -eq 2 ]
  [ ! -e "$RUN/1" ]
}

@test "teardown claims the record, runs each hook once, and a hook still reads the record's keys" {
  run lib '
    h1() { echo "h1 $1 $(bass_run_get "$1" APPID) $(bass_run_get "$1" TEAR_GROUP)" >>"$BASS_TEST_LOG"; }
    h2() { echo "h2 $1 $(bass_run_get "$1" BENCH_START)" >>"$BASS_TEST_LOG"; }
    BASS_TEARDOWN_HOOKS+=(h1 h2)
    bass_run_record 4242 APPID=570 TEAR_GROUP=bass-tearing-570 BENCH_START=1700000000
    bass_game_teardown 4242 && bass_game_teardown 4242'
  [ "$status" -eq 0 ]
  [ "$(grep -E '^h[12] ' "$BASS_TEST_LOG" | tr '\n' '|')" = "h1 4242 570 bass-tearing-570|h2 4242 1700000000|" ]
  [ ! -e "$RUN/4242" ]
  [ ! -e "$RUN/4242.down" ]
}

@test "a hook that hangs is stopped after BASS_HOOK_TIMEOUT; the next hooks and Boost release still run" {
  local start=$SECONDS
  BASS_HOOK_TIMEOUT=1 run lib '
    hang() { sleep 30; echo late >>"$BASS_TEST_LOG"; }
    next() { echo next >>"$BASS_TEST_LOG"; }
    BASS_TEARDOWN_HOOKS+=(hang next)
    bass_run_record 4242 APPID=570 && bass_game_teardown 4242; echo "rc=$?"'
  [ "$((SECONDS - start))" -lt 10 ]
  [[ "$output" == "bass-game: hang took longer than 1 s; skipped"*"rc=0" ]]
  assert_called next
  ! grep -qx late "$BASS_TEST_LOG" || false
  [ ! -e "$RUN/4242.down" ]
  # through bass-game: the game's Boost still goes off
  use_test_hook
  cat >>"$BASS_LIB/game-run.sh" <<SH
_hang_hook() { sleep 30; }
BASS_TEARDOWN_HOOKS=(_hang_hook _test_hook)
SH
  : >"$BASS_TEST_LOG"
  start=$SECONDS
  SteamAppId=570 BASS_HOOK_TIMEOUT=1 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  [ "$((SECONDS - start))" -lt 10 ]
  grep -q '^hook [0-9]* APPID=570$' "$BASS_TEST_LOG"
  assert_called "bass boost off"
}

@test "a hung hook is stopped even where TERM is ignored (the watcher while it is being stopped)" {
  local start=$SECONDS
  BASS_HOOK_TIMEOUT=1 run lib '
    trap "" TERM HUP
    hang() { sleep 30; }
    BASS_TEARDOWN_HOOKS+=(hang)
    bass_run_record 4242 APPID=570 && bass_game_teardown 4242 2>/dev/null; echo "rc=$?"'
  [ "$((SECONDS - start))" -lt 10 ] # a surviving sleep would hold run open
  [ "$output" = "rc=0" ]
}

@test "a BASS_HOOK_TIMEOUT that is not a positive number means 60" {
  local v
  for v in 0 abc; do
    BASS_HOOK_TIMEOUT=$v run lib 'h() { sleep 1.3; echo done >>"$BASS_TEST_LOG"; }; BASS_TEARDOWN_HOOKS+=(h)
      bass_run_record 4242 APPID=1 && bass_game_teardown 4242'
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
  [ "$(grep -cx done "$BASS_TEST_LOG")" -eq 2 ]
}

@test "teardown without a record returns 0 and runs no hook" {
  run lib 'h() { echo hook >>"$BASS_TEST_LOG"; }; BASS_TEARDOWN_HOOKS+=(h); bass_game_teardown 4242; echo "rc=$?"'
  [ "$output" = "rc=0" ]
  ! grep -q '^hook' "$BASS_TEST_LOG" || false
}

@test "a failing hook neither stops the others nor the teardown, and hooks run without Steam's preload" {
  run lib '
    bad() { exit 3; }
    good() { echo "good LD_PRELOAD=${LD_PRELOAD:-} $(env | grep -c "^LD_LIBRARY_PATH=")" >>"$BASS_TEST_LOG"; }
    BASS_TEARDOWN_HOOKS+=(bad good)
    bass_run_record 4242 APPID=570
    LD_PRELOAD=/x/gameoverlayrenderer.so LD_LIBRARY_PATH=/x/steam-runtime bass_game_teardown 4242 2>/dev/null; echo "rc=$?"'
  [ "$output" = "rc=0" ]
  assert_called "good LD_PRELOAD= 0"
  [ ! -e "$RUN/4242.down" ]
}

@test "teardown runs once when the game's exit and the watcher race" {
  run lib '
    h() { echo hook >>"$BASS_TEST_LOG"; sleep 0.3; }
    BASS_TEARDOWN_HOOKS+=(h)
    bass_run_record 4242 APPID=570
    bass_game_teardown 4242 & bass_game_teardown 4242 & bass_game_teardown 4242 & wait'
  [ "$status" -eq 0 ]
  [ "$(grep -c '^hook$' "$BASS_TEST_LOG")" -eq 1 ]
}

@test "sourcing game-run.sh again keeps the hooks registered so far" {
  run lib 'h() { echo hook >>"$BASS_TEST_LOG"; }; BASS_TEARDOWN_HOOKS+=(h)
    source "$1/packages/bass-cli/lib/game-run.sh"
    echo "${BASS_TEARDOWN_HOOKS[*]}"; bass_run_record 4242 APPID=1 && bass_game_teardown 4242'
  [ "$status" -eq 0 ]
  [ "$output" = "h" ]
  assert_called "hook"
}

@test "a hook that is not defined is skipped" {
  run lib 'h() { echo hook >>"$BASS_TEST_LOG"; }; BASS_TEARDOWN_HOOKS+=(_no_such_hook h)
    bass_run_record 4242 APPID=1 && bass_game_teardown 4242 2>&1; echo "rc=$?"'
  [ "$output" = "rc=0" ]
  assert_called "hook"
}

@test "a teardown killed midway is finished by the next call; finished hooks are skipped" {
  # a record as a killed teardown leaves it: claimed, the first hook done
  mkdir -p "$RUN"
  printf 'APPID=570\nDONE=h1\n' >"$RUN/4242.down"
  run lib 'h1() { echo h1 >>"$BASS_TEST_LOG"; }; h2() { echo "h2 $(bass_run_get "$1" APPID)" >>"$BASS_TEST_LOG"; }
    BASS_TEARDOWN_HOOKS+=(h1 h2); bass_game_teardown 4242 && bass_game_teardown 4242'
  [ "$status" -eq 0 ]
  [ "$(grep -E '^h[12]' "$BASS_TEST_LOG" | tr '\n' '|')" = "h2 570|" ]
  [ ! -e "$RUN/4242.down" ]
}

@test "teardown stops the helper units in HELPERS" {
  run lib 'bass_run_record 4242 APPID=570 && bass_run_helper ntsync 4242 30 && bass_run_helper winclass 4242 60 &&
    bass_run_get 4242 HELPERS && bass_game_teardown 4242'
  [ "$status" -eq 0 ]
  [ "$output" = "ntsync winclass" ]
  assert_called "systemd-run --user --quiet --collect --nice=10 -p CPUWeight=20 --unit=bass-game-helper-4242-ntsync -- /usr/bin/bass-game --helper ntsync 4242 30"
  assert_called "systemd-run --user --quiet --collect --nice=10 -p CPUWeight=20 --unit=bass-game-helper-4242-winclass -- /usr/bin/bass-game --helper winclass 4242 60"
  assert_called "systemctl --user stop --no-block bass-game-helper-4242-ntsync.service bass-game-helper-4242-winclass.service"
}

@test "bass_run_helper refuses bad names and needs the record; a failing systemd-run records nothing" {
  run lib 'bass_run_helper ntsync 4242 30'
  [ "$status" -ne 0 ]
  run lib 'bass_run_record 4242 APPID=1; bass_run_helper "Bad-Name" 4242 30'
  [ "$status" -eq 2 ]
  run lib 'bass_run_helper ntsync 4242 soon'
  [ "$status" -eq 2 ]
  echo '1 *' >"$FX/systemd-run.rc"
  run lib 'bass_run_helper ntsync 4242 30'
  [ "$status" -ne 0 ]
  run lib 'bass_run_get 4242 HELPERS'
  [ "$status" -eq 1 ]
}

@test "bass-game --helper <name> <pid> <delay>: sleeps, then runs bass_helper_<name> while the game's record exists" {
  use_test_hook
  cat >>"$BASS_LIB/game-run.sh" <<SH
bass_helper_probe() { echo "probe \$1 \$(bass_run_get "\$1" APPID)" >>"$BASS_TEST_LOG"; }
SH
  mkdir -p "$RUN"
  echo APPID=570 >"$RUN/4242"
  run "$GAME" --helper probe 4242 0
  [ "$status" -eq 0 ]
  assert_called "probe 4242 570"
  # game gone: the helper does nothing
  rm -f "$RUN/4242"
  : >"$BASS_TEST_LOG"
  run "$GAME" --helper probe 4242 0
  [ "$status" -eq 0 ]
  ! grep -q '^probe' "$BASS_TEST_LOG" || false
  # unknown helper or bad arguments
  echo APPID=570 >"$RUN/4242"
  run "$GAME" --helper nosuch 4242 0
  [ "$status" -eq 2 ]
  run "$GAME" --helper probe x 0
  [ "$status" -eq 2 ]
  run "$GAME" --helper probe 4242
  [ "$status" -eq 2 ]
}

@test "bass_game_running: only a record whose pid still runs counts" {
  mkdir -p "$RUN"
  sleep 30 & LIVE=$!
  true & local dead=$!
  wait "$dead"
  echo APPID=1 >"$RUN/$dead"
  run lib 'bass_game_running'
  [ "$status" -eq 1 ]
  echo APPID=1 >"$RUN/$LIVE.down"
  run lib 'bass_game_running'
  [ "$status" -eq 1 ]
  echo APPID=1 >"$RUN/$LIVE"
  run lib 'bass_game_running'
  [ "$status" -eq 0 ]
  rm -rf "$RUN"
  run lib 'bass_game_running'
  [ "$status" -eq 1 ]
}

@test "bass_game_tree_pids: the descendants of the pid from /proc stat" {
  local p
  for p in 100 101 102 103 200; do mkdir -p "$BASS_ROOT/proc/$p"; done
  echo '100 (bass-game) S 1 100' >"$BASS_ROOT/proc/100/stat"
  echo '101 (wine (x) ) S 100 100' >"$BASS_ROOT/proc/101/stat"
  echo '102 (game.exe) S 101 100' >"$BASS_ROOT/proc/102/stat"
  echo '103 (wineserver) S 102 100' >"$BASS_ROOT/proc/103/stat"
  echo '200 (other) S 1 200' >"$BASS_ROOT/proc/200/stat"
  run lib 'bass_game_tree_pids 100 | sort -n | tr "\n" " "'
  [ "$status" -eq 0 ]
  [ "$output" = "101 102 103 " ]
}

@test "bass_game_tree_pids: the game's scope cgroup when SCOPE is recorded and readable" {
  local p cg=/user.slice/user-1000.slice/user@1000.service/bass.slice/bass-game.slice/bass-game-570-100.scope
  for p in 100 101; do mkdir -p "$BASS_ROOT/proc/$p"; done
  echo '100 (bass-game) S 1 100' >"$BASS_ROOT/proc/100/stat"
  echo '101 (game) S 100 100' >"$BASS_ROOT/proc/101/stat"
  echo "$cg" >"$FX/systemctl"
  mkdir -p "$BASS_ROOT/sys/fs/cgroup$cg"
  printf '101\n555\n' >"$BASS_ROOT/sys/fs/cgroup$cg/cgroup.procs"
  run lib 'bass_run_record 100 APPID=570 SCOPE=bass-game-570-100.scope && bass_game_tree_pids 100 | tr "\n" " "'
  [ "$status" -eq 0 ]
  [ "$output" = "101 555 " ]
  assert_called "systemctl --user show --property=ControlGroup --value bass-game-570-100.scope"
  # unreadable cgroup: back to /proc
  rm -rf "$BASS_ROOT/sys"
  run lib 'bass_game_tree_pids 100 | tr "\n" " "'
  [ "$output" = "101 " ]
}

@test "bass-game never execs: BOOST=0 still waits and tears down" {
  use_test_hook
  "$BASS" game set 570 boost=0
  SteamAppId=570 FAKEGAME_RC=7 run "$GAME" fakegame -x
  [ "$status" -eq 7 ]
  assert_called "fakegame -x"
  grep -qx 'APPID=570' "$BASS_ROOT/record-during"
  [ -z "$(ls -A "$RUN" 2>/dev/null)" ]
  grep -q '^hook [0-9]* APPID=570$' "$BASS_TEST_LOG"
  ! grep -q '^bass boost' "$BASS_TEST_LOG" || false
}

@test "once teardown has claimed the record, nothing (not even a hook) can write it back" {
  mkdir -p "$RUN"
  echo APPID=570 >"$RUN/4242.down"
  run lib 'bass_run_record 4242 SCOPE=late.scope'
  [ "$status" -eq 1 ]
  [ ! -e "$RUN/4242" ]
  # a helper that writes during teardown therefore cannot bring the record back
  run lib 'h() { bass_run_record "$1" HELPERS=late; }; BASS_TEARDOWN_HOOKS+=(h)
    bass_run_record 4243 APPID=1 && bass_game_teardown 4243; [ ! -e "$1/4243" ]' _ "$RUN"
  [ "$status" -eq 0 ]
  [ ! -e "$RUN/4243" ] && [ ! -e "$RUN/4243.down" ]
}

@test "the game runs in bass-game.slice through a scope (probe first), recorded as SCOPE" {
  SteamAppId=730 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "systemd-run --user --scope --quiet --slice=bass-game.slice -- true"
  grep -Eq '^systemd-run --user --scope --quiet --slice=bass-game.slice --unit=bass-game-730-[0-9]+ -- bash -c .* bass-game-scope [^ ]*/[0-9]+\.started fakegame -x$' "$BASS_TEST_LOG"
  assert_called "fakegame -x"
  [ "$(grep -n -E '^systemd-run .*-- true$' "$BASS_TEST_LOG" | head -1 | cut -d: -f1)" -lt "$(grep -n -E '^systemd-run .*--unit=bass-game-730-' "$BASS_TEST_LOG" | head -1 | cut -d: -f1)" ]
  grep -Eqx 'SCOPE=bass-game-730-[0-9]+\.scope' "$BASS_ROOT/record-during"
  # the game's exit code still comes through the scope
  SteamAppId=730 FAKEGAME_RC=5 run "$GAME" fakegame
  [ "$status" -eq 5 ]
}

@test "PRIORITY=0 runs the game plainly" {
  "$BASS" game set 730 priority=0
  SteamAppId=730 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  ! grep -q -- '--scope' "$BASS_TEST_LOG" || false
  ! grep -q '^SCOPE=' "$BASS_ROOT/record-during" || false
}

@test "a failing scope probe starts the game plainly with a note" {
  echo '1 *--scope*true' >"$FX/systemd-run.rc"
  SteamAppId=730 FAKEGAME_RC=4 run "$GAME" fakegame -x
  [ "$status" -eq 4 ]
  assert_called "fakegame -x"
  [[ "$output" == *"bass-game: could not start the game in its priority group; starting without it"* ]]
  ! grep -q -- '--unit=bass-game-730' "$BASS_TEST_LOG" || false
  ! grep -q '^SCOPE=' "$BASS_ROOT/record-during" || false
}

@test "slices ship with CPUWeight=1000, are in files.manifest, and nothing enables them" {
  local s d="$BASS_REPO_DIR/packages/bass-settings"
  for s in bass.slice bass-game.slice; do
    grep -qx 'CPUWeight=1000' "$d/systemd-user/$s"
    grep -qx '\[Slice\]' "$d/systemd-user/$s"
    ! grep -q 'Install\|WantedBy' "$d/systemd-user/$s" || false
    grep -qx "systemd-user/$s /usr/lib/systemd/user/$s 644" "$d/files.manifest"
    ! grep -q "$s" "$d/systemd/81-bass-settings-user.preset" || false
    ! grep -q "$s" "$d/bass-settings.install" || false
  done
}

# ntsync_tree <pid>: a fake game tree 100 -> 101 -> 102 under BASS_ROOT/proc
ntsync_tree() {
  local p
  for p in 100 101 102; do mkdir -p "$BASS_ROOT/proc/$p/fd"; done
  echo '100 (bass-game) S 1 100' >"$BASS_ROOT/proc/100/stat"
  echo '101 (wine) S 100 100' >"$BASS_ROOT/proc/101/stat"
  echo '102 (game.exe) S 101 100' >"$BASS_ROOT/proc/102/stat"
  mkdir -p "$RUN"
  echo APPID=730 >"$RUN/100"
}

@test "ntsync helper: a process in the tree with /dev/ntsync open -> in use" {
  ntsync_tree
  ln -s /dev/null "$BASS_ROOT/proc/101/fd/3"
  ln -s /dev/ntsync "$BASS_ROOT/proc/102/fd/7"
  run "$GAME" --helper ntsync 100 0
  [ "$status" -eq 0 ]
  local f="$BASS_ROOT/home/tester/.local/state/bass/games/730.last"
  [ "$(sed -n 1p "$f")" = "NTSYNC=in use" ]
  [[ "$(sed -n 2p "$f")" =~ ^DATE=[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]
  [ "$(wc -l <"$f")" -eq 2 ]
  # run again (an idempotent helper): same file
  run "$GAME" --helper ntsync 100 0
  [ "$(grep -c '^NTSYNC=' "$f")" -eq 1 ]
  run "$BASS" game show 730
  [[ "$output" == *"ntsync_last"*"in use"* ]]
}

@test "ntsync helper: no /dev/ntsync fd -> not in use" {
  ntsync_tree
  ln -s /dev/null "$BASS_ROOT/proc/101/fd/3"
  ln -s /dev/ntsync-not "$BASS_ROOT/proc/102/fd/4"
  run "$GAME" --helper ntsync 100 0
  [ "$status" -eq 0 ]
  grep -qx 'NTSYNC=not in use' "$BASS_ROOT/home/tester/.local/state/bass/games/730.last"
}

@test "ntsync helper: no game tree or no app id writes nothing" {
  ntsync_tree
  rm -rf "$BASS_ROOT/proc/101" "$BASS_ROOT/proc/102"
  run "$GAME" --helper ntsync 100 0
  [ "$status" -eq 0 ]
  [ ! -e "$BASS_ROOT/home/tester/.local/state/bass/games/730.last" ]
  ntsync_tree
  echo APPID=0 >"$RUN/100"
  ln -s /dev/ntsync "$BASS_ROOT/proc/102/fd/7"
  run "$GAME" --helper ntsync 100 0
  [ -z "$(ls -A "$BASS_ROOT/home/tester/.local/state/bass/games" 2>/dev/null)" ]
}

@test "bass-game starts the ntsync helper 30 s after the game starts, for a game with an app id" {
  SteamAppId=730 run "$GAME" fakegame
  local pid
  pid="$(grep -x '[0-9]*' "$BASS_ROOT/pid-during")" # bass-game's pid names its record
  [[ "$pid" =~ ^[0-9]+$ ]]
  grep -qx "systemd-run --user --quiet --collect --nice=10 -p CPUWeight=20 --unit=bass-game-helper-$pid-ntsync -- /usr/bin/bass-game --helper ntsync $pid 30" "$BASS_TEST_LOG"
  # no app id (or 0): no helper
  : >"$BASS_TEST_LOG"
  run "$GAME" fakegame
  ! grep -q -- '--helper ntsync' "$BASS_TEST_LOG" || false
  SteamAppId=0 run "$GAME" fakegame
  ! grep -q -- '--helper ntsync' "$BASS_TEST_LOG" || false
}

@test "the scope launch failing after a good probe starts the game plainly with a note" {
  echo '1 *--unit=*' >"$FX/systemd-run.rc"
  SteamAppId=730 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  [[ "$output" == *"bass-game: game priority; starting without it"* ]]
  [ "$(grep -c '^fakegame -x$' "$BASS_TEST_LOG")" -eq 1 ]
  [ -z "$(ls "$RUN" 2>/dev/null | grep started)" ]
  # a game that fails still gives its exit code
  SteamAppId=730 FAKEGAME_RC=6 run "$GAME" fakegame
  [ "$status" -eq 6 ]
}

@test "TERM during scope startup stops bass-game and never starts the game" {
  # a systemd-run that hangs on the scope launch (the marker is never touched)
  cat >"$BASS_ROOT/bin/systemd-run" <<SH
#!/usr/bin/env bash
case "\$*" in
  *--unit=bass-game-730-*) echo scope-hangs >>"$BASS_TEST_LOG"; exec sleep 30 ;;
esac
exec "$BASS_REPO_DIR/tests/stubs/systemd-run" "\$@"
SH
  chmod +x "$BASS_ROOT/bin/systemd-run"
  SteamAppId=730 "$GAME" fakegame -x 3>&- >/dev/null 2>&1 & local pid=$!
  for _ in $(seq 50); do grep -q '^scope-hangs' "$BASS_TEST_LOG" && break; sleep 0.1; done
  grep -q '^scope-hangs' "$BASS_TEST_LOG"
  kill -TERM "$pid"
  local rc=0
  wait "$pid" || rc=$?
  [ "$rc" -eq 143 ]
  ! grep -q '^fakegame' "$BASS_TEST_LOG" || false
  [ -z "$(ls "$RUN" 2>/dev/null)" ]
}

@test "a marker that cannot be written starts the game exactly once, plainly" {
  # the marker path is a dangling symlink, so the wrapper's touch fails
  cat >"$BASS_ROOT/bin/systemd-run" <<SH
#!/usr/bin/env bash
case "\$*" in
  *--unit=bass-game-730-*)
    for a in "\$@"; do case "\$a" in *.started) ln -s /nonexistent/dir/x "\$a" ;; esac; done ;;
esac
exec "$BASS_REPO_DIR/tests/stubs/systemd-run" "\$@"
SH
  chmod +x "$BASS_ROOT/bin/systemd-run"
  SteamAppId=730 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  [[ "$output" == *"bass-game: game priority; starting without it"* ]]
  [ "$(grep -c '^fakegame -x$' "$BASS_TEST_LOG")" -eq 1 ]
  [ -z "$(ls -A "$RUN" 2>/dev/null | grep started)" ]
}

@test "a game argument with spaces and quotes arrives intact through the scope wrapper and the plain fallback" {
  local arg="a b \"c\" 'd' \$e"
  SteamAppId=730 run "$GAME" fakegame "$arg"
  [ "$status" -eq 0 ]
  assert_called "fakegame $arg"
  : >"$BASS_TEST_LOG"
  echo '1 *--unit=*' >"$FX/systemd-run.rc"
  SteamAppId=730 run "$GAME" fakegame "$arg"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^fakegame' "$BASS_TEST_LOG")" -eq 1 ]
  assert_called "fakegame $arg"
}

@test "a game that exits non-zero inside the scope is not started a second time" {
  SteamAppId=730 FAKEGAME_RC=3 run "$GAME" fakegame -x
  [ "$status" -eq 3 ]
  [ "$(grep -c '^fakegame -x$' "$BASS_TEST_LOG")" -eq 1 ]
  [[ "$output" != *"starting without it"* ]]
  [ -z "$(ls "$RUN" 2>/dev/null | grep started)" ]
}

@test "bass-game: a Boost game also tears down at exit, then Boost goes off" {
  use_test_hook
  SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  # no competitive list installed here: the scheduler only, no GPU lock (1.4)
  [ "$(grep -E '^(bass boost|fakegame|hook)' "$BASS_TEST_LOG" | sed 's/^hook [0-9]*/hook/' | tr '\n' '|')" = \
    "bass boost on --game --sched|fakegame |hook APPID=570|bass boost off|" ]
}

@test "a watcher is started for every game, not only Boost games" {
  "$BASS" game set 570 boost=0
  SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  grep -q '^systemd-run --user --quiet --collect --unit=bass-game-boost-[0-9]* /usr/bin/bass-game --watch [0-9]*$' "$BASS_TEST_LOG"
  # Boost already on by hand: no Boost for the game, still a watcher
  : >"$BASS_TEST_LOG"
  mkdir -p "$BASS_ROOT/run/bass"; echo on >"$BASS_ROOT/run/bass/boost"
  SteamAppId=1 run "$GAME" fakegame
  grep -q '^systemd-run --user --quiet --collect --unit=bass-game-boost-[0-9]* /usr/bin/bass-game --watch [0-9]*$' "$BASS_TEST_LOG"
}

@test "the watcher runs the full teardown when bass-game is killed" {
  use_test_hook
  SteamAppId=570 "$GAME" waitgame a 3>&- & local pid=$!
  for _ in $(seq 50); do [ -e "$RUN/$pid" ] && grep -q 'bass boost on' "$BASS_TEST_LOG" && break; sleep 0.1; done
  [ -e "$RUN/$pid" ]
  kill -9 "$pid"; wait "$pid" 2>/dev/null || true
  touch "$BASS_ROOT/stop-a"
  run "$GAME" --watch "$pid"
  [ "$status" -eq 0 ]
  assert_called "hook $pid APPID=570"
  assert_called "bass boost off"
  [ ! -e "$RUN/$pid" ] && [ ! -e "$RUN/$pid.down" ]
  [ ! -e "$GB.owned" ]
}

@test "the watcher finishes a teardown that a kill interrupted" {
  use_test_hook
  # the first hook kills its own bass-game (once), mid-teardown
  cat >>"$BASS_LIB/game-run.sh" <<SH
_kill_hook() {
  echo "kill-hook \$1" >>"$BASS_TEST_LOG"
  [ -e "$BASS_ROOT/killed" ] && return 0
  : >"$BASS_ROOT/killed"
  kill -9 "\$1"
}
_after_hook() { echo "after-hook \$1 \$(bass_run_get "\$1" APPID)" >>"$BASS_TEST_LOG"; }
BASS_TEARDOWN_HOOKS=(_kill_hook _after_hook)
SH
  SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 137 ]
  local pid
  pid="$(sed -n 's/^kill-hook //p' "$BASS_TEST_LOG")"
  [ -n "$pid" ] && [ -e "$RUN/$pid.down" ]
  ! grep -q '^after-hook' "$BASS_TEST_LOG" || false
  run "$GAME" --watch "$pid"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^after-hook' "$BASS_TEST_LOG")" -eq 1 ]
  assert_called "after-hook $pid 570"
  [ "$(grep -c '^kill-hook' "$BASS_TEST_LOG")" -eq 2 ] # only the interrupted hook ran twice
  [ ! -e "$RUN/$pid.down" ]
  assert_called "bass boost off"
}

@test "a kill during bass boost on: the watcher was already started and turns Boost off" {
  # a bass that hangs in "boost on" until the test lets it go
  cat >"$BASS_ROOT/bin/bass" <<SH
#!/usr/bin/env bash
printf 'bass %s\n' "\$*" >>"$BASS_TEST_LOG"
if [ "\$2" = on ]; then
  while [ -d "$BASS_ROOT" ] && [ ! -e "$BASS_ROOT/stop-boost" ]; do sleep 0.1; done
fi
exit 0
SH
  chmod +x "$BASS_ROOT/bin/bass"
  SteamAppId=570 "$GAME" fakegame 3>&- & local pid=$!
  for _ in $(seq 50); do grep -q '^bass boost on' "$BASS_TEST_LOG" && break; sleep 0.1; done
  grep -q '^bass boost on' "$BASS_TEST_LOG"
  kill -9 "$pid"; wait "$pid" 2>/dev/null || true
  touch "$BASS_ROOT/stop-boost"
  # the watcher unit was asked for before boost on
  [ "$(grep -E '^(systemd-run .*--watch|bass boost on)' "$BASS_TEST_LOG" | sed 's/ .*--watch.*/ watch/' | tr '\n' '|')" = "systemd-run watch|bass boost on --game --sched|" ]
  ! grep -q '^fakegame' "$BASS_TEST_LOG" || false
  run "$GAME" --watch "$pid"
  [ "$status" -eq 0 ]
  assert_called "bass boost off"
  [ ! -e "$GB.owned" ]
  [ ! -e "$RUN/$pid" ]
}

@test "a stopped watcher (TERM or HUP, as at logout) still runs the teardown and releases Boost" {
  use_test_hook
  local sig
  for sig in TERM HUP; do
    : >"$BASS_TEST_LOG"
    rm -f "$BASS_ROOT/stop-t"
    SteamAppId=570 "$GAME" waitgame t 3>&- & local pid=$!
    for _ in $(seq 50); do [ -e "$RUN/$pid" ] && grep -q 'bass boost on' "$BASS_TEST_LOG" && break; sleep 0.1; done
    [ -e "$GB.owned" ]
    BASS_GAME_WATCH_POLL=0.05 "$GAME" --watch "$pid" 3>&- & local w=$!
    sleep 0.3
    kill -"$sig" "$w"
    wait "$w" || true
    assert_called "hook $pid APPID=570"
    assert_called "bass boost off"
    [ ! -e "$GB.owned" ]
    touch "$BASS_ROOT/stop-t"
    wait "$pid" || true
    # the game's own exit after that does not run the teardown again
    [ "$(grep -c "^hook $pid " "$BASS_TEST_LOG")" -eq 1 ]
    [ "$(grep -c '^bass boost off' "$BASS_TEST_LOG")" -eq 1 ]
  done
}

@test "teardown runs once: normal exit and watcher at the same time" {
  use_test_hook
  SteamAppId=570 "$GAME" waitgame b 3>&- & local pid=$!
  for _ in $(seq 50); do [ -e "$RUN/$pid" ] && break; sleep 0.1; done
  BASS_GAME_WATCH_POLL=0.05 "$GAME" --watch "$pid" 3>&- & local w=$!
  touch "$BASS_ROOT/stop-b"
  wait "$pid"
  wait "$w"
  [ "$(grep -c "^hook $pid " "$BASS_TEST_LOG")" -eq 1 ]
  [ "$(grep -c '^bass boost off' "$BASS_TEST_LOG")" -eq 1 ]
}

@test "a failing record dir never stops the game" {
  mkdir -p "$BASS_ROOT/run/user/1000"
  : >"$BASS_ROOT/run/user/1000/bass" # a file where the dir should be
  SteamAppId=570 FAKEGAME_RC=3 run "$GAME" fakegame -y
  [ "$status" -eq 3 ]
  assert_called "fakegame -y"
  [[ "$output" == *"bass-game: could not write the game's run record; starting without it"* ]]
  [[ "$output" == *"bass-game: could not mark the game for Bass Boost; starting without it"* ]]
  ! grep -q '^bass boost on' "$BASS_TEST_LOG" || false
}

@test "game-run.sh missing: the game still starts" {
  local lib="$BASS_ROOT/testlib" f
  mkdir -p "$lib"
  for f in "$BASS_REPO_DIR"/packages/bass-cli/lib/*.sh; do [ "${f##*/}" = game-run.sh ] || ln -s "$f" "$lib/"; done
  SteamAppId=570 BASS_LIB="$lib" FAKEGAME_RC=4 run "$GAME" fakegame -z
  [ "$status" -eq 4 ]
  assert_called "fakegame -z"
}

@test "game-run.sh passes shellcheck" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/game-run.sh" "$GAME"
}
