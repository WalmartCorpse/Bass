#!/usr/bin/env bats
# The stutter detective's watcher (lib/game-detective.sh, libexec/bass-detective,
# bin/bass-game): a game-scoped helper unit that samples while a measured game
# runs (bench, tune, or STUTTER=1); STUTTER=1 also logs the whole session
# with MangoHud.
load helpers

setup() {
  setup_bass_env
  GAME="$BASS_REPO_DIR/packages/bass-cli/bin/bass-game"
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  export HOME=/home/tester XDG_RUNTIME_DIR=/run/user/1000
  unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME SteamAppId SteamGameId MANGOHUD_CONFIG \
    STEAM_COMPAT_TOOL_PATHS BASS_DETECTIVE
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  DET="$BASS_ROOT/home/tester/.local/state/bass/detective"
  STUT="$BASS_ROOT/home/tester/.local/share/bass/stutter"
  RUN="$BASS_ROOT/run/user/1000/bass/game-run"
  STEAM="$BASS_ROOT/home/tester/.local/share/Steam"
  mkdir -p "$STEAM/steamapps" "$BASS_ROOT/bin"
  printf '"AppState"\n{\n\t"appid"\t\t"570"\n\t"name"\t\t"Dota 2"\n}\n' >"$STEAM/steamapps/appmanifest_570.acf"
  # a fake game: logs its arguments, its MangoHud options and the run record
  cat >"$BASS_ROOT/bin/fakegame" <<SH
#!/usr/bin/env bash
printf 'fakegame %s\n' "\$*" >>"$BASS_TEST_LOG"
env | grep -E '^MANGOHUD_CONFIG=' >"$BASS_ROOT/game-env"
cat "$RUN"/[0-9]* >"$BASS_ROOT/game-record" 2>/dev/null
exit 0
SH
  chmod +x "$BASS_ROOT/bin/fakegame"
  export PATH="$BASS_ROOT/bin:$PATH"
}
teardown() {
  rm -rf "$FX"
  teardown_bass_env
}

# lib: source the libraries bass-game uses for the detective, then run the code
lib() {
  bash -c 'for f in common game game-run game-detective; do source "$1/packages/bass-cli/lib/$f.sh" || exit 99; done
    eval "$2"' _ "$BASS_REPO_DIR" "$1"
}

# gamepid: the pid of the bass-game that just ran (from its watcher unit)
gamepid() { sed -n 's/^systemd-run .*--unit=bass-game-boost-\([0-9]*\) .*/\1/p' "$BASS_TEST_LOG" | tail -n1; }

@test "a bench session starts the detective helper and records DETECTIVE" {
  "$BASS" bench 570
  SteamAppId=570 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  pid="$(gamepid)"
  [ -n "$pid" ]
  assert_called "systemd-run --user --quiet --collect --unit=bass-game-helper-$pid-detective -- /usr/bin/bass-game --helper detective $pid 0"
  dir="$(sed -n 's/^DETECTIVE=//p' "$BASS_ROOT/game-record")"
  [[ "$dir" == "$DET/570/"*"-$pid" ]]
  [[ "${dir##*/}" =~ ^[0-9]{8}-[0-9]{6}-[0-9]+$ ]]
  grep -qx 'APPID=570' "$dir/session"
  grep -qx "PID=$pid" "$DET/570/${dir##*/}/session"
  grep -qE '^START=[0-9]+$' "$dir/session"
  # the helper unit is stopped with the game
  grep -q "^systemctl --user stop --no-block .*bass-game-helper-$pid-detective.service" "$BASS_TEST_LOG"
}

@test "STUTTER=1 logs the whole session to stutter/<appid> with autostart_log=1 and no log_duration; the detective starts" {
  "$BASS" game set 570 stutter=1
  SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
  assert_called "mangohud fakegame"
  grep -qx 'MANGOHUD_CONFIG=no_display,autostart_log=1,output_folder=/home/tester/.local/share/bass/stutter/570' \
    "$BASS_ROOT/game-env"
  ! grep -q log_duration "$BASS_ROOT/game-env" || false
  [ -d "$STUT/570" ]
  pid="$(gamepid)"
  assert_called "systemd-run --user --quiet --collect --unit=bass-game-helper-$pid-detective -- /usr/bin/bass-game --helper detective $pid 0"
  [ -f "$DET/570/$(ls "$DET/570")/session" ]
  # MANGOHUD=1: the overlay's config file stays read
  "$BASS" game set 570 mangohud=1
  SteamAppId=570 run "$GAME" fakegame
  grep -qx 'MANGOHUD_CONFIG=read_cfg,autostart_log=1,output_folder=/home/tester/.local/share/bass/stutter/570' \
    "$BASS_ROOT/game-env"
}

@test "no bench and STUTTER=0: no detective and no log" {
  SteamAppId=570 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  ! grep -q -- '-detective' "$BASS_TEST_LOG" || false
  ! grep -q '^mangohud' "$BASS_TEST_LOG" || false
  ! grep -q MANGOHUD_CONFIG "$BASS_ROOT/game-env" || false
  ! grep -q DETECTIVE "$BASS_ROOT/game-record" || false
  [ ! -e "$DET" ]
  [ ! -e "$STUT" ]
  # a non-Steam shortcut (app id 0) with STUTTER=1 is never watched either
  "$BASS" game set 0 stutter=1
  : >"$BASS_TEST_LOG"
  SteamAppId=0 run "$GAME" fakegame -y
  [ "$status" -eq 0 ]
  assert_called "fakegame -y"
  ! grep -q -- '-detective' "$BASS_TEST_LOG" || false
  [ ! -e "$STUT" ]
}

@test "bench pending and STUTTER=1: one MangoHud log with the bench options" {
  "$BASS" game set 570 stutter=1
  "$BASS" bench 570
  SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  grep -qx 'MANGOHUD_CONFIG=no_display,autostart_log=20,log_duration=60,output_folder=/home/tester/.local/share/bass/bench/570/incoming' \
    "$BASS_ROOT/game-env"
  [ ! -e "$STUT" ]
  [ "$(grep -c '^mangohud' "$BASS_TEST_LOG")" -eq 1 ]
  pid="$(gamepid)"
  assert_called "systemd-run --user --quiet --collect --unit=bass-game-helper-$pid-detective -- /usr/bin/bass-game --helper detective $pid 0"
}

@test "the detective helper passes the game's cache folders and DETECTIVE_PROC_EVERY (default and bad value: 2)" {
  # a second Steam library
  mkdir -p "$BASS_ROOT/games/steamapps"
  printf '"libraryfolders"\n{\n\t"0"\n\t{\n\t\t"path"\t\t"/home/tester/.local/share/Steam"\n\t}\n\t"1"\n\t{\n\t\t"path"\t\t"/games"\n\t}\n}\n' \
    >"$STEAM/steamapps/libraryfolders.vdf"
  # a fake bass-detective (run by python3 -I): logs its arguments
  cat >"$BASS_ROOT/fake-detective" <<PY
import sys
with open("$BASS_TEST_LOG", "a") as f:
    f.write("bass-detective " + " ".join(sys.argv[1:]) + "\n")
PY
  export BASS_DETECTIVE="$BASS_ROOT/fake-detective"
  mkdir -p "$RUN" "$BASS_ROOT/home/tester/.config/bass"
  printf '%s\n' APPID=570 "DETECTIVE=$DET/570/20261223-120000-4242" >"$RUN/4242"
  local want="--pid 4242 --out $DET/570/20261223-120000-4242 --nv $BASS_ROOT/home/tester/.cache/nvidia"
  want+=" --nv $STEAM/steamapps/shadercache/570/nvidiav1 --nv $BASS_ROOT/games/steamapps/shadercache/570/nvidiav1"
  want+=" --vk $BASS_ROOT/home/tester/.cache/bass/vkd3d/570"
  for v in 3:3 2:2 4:4 1:1 9:2 0:2 x:2 '':2; do
    printf 'DETECTIVE_PROC_EVERY=%s\n' "${v%%:*}" >"$BASS_ROOT/home/tester/.config/bass/bass.conf"
    : >"$BASS_TEST_LOG"
    run "$GAME" --helper detective 4242 0
    [ "$status" -eq 0 ]
    assert_called "bass-detective $want --proc-every ${v#*:}"
  done
  # no setting at all: 2
  rm "$BASS_ROOT/home/tester/.config/bass/bass.conf"
  : >"$BASS_TEST_LOG"
  run "$GAME" --helper detective 4242 0
  assert_called "bass-detective $want --proc-every 2"
  # no session folder recorded: nothing runs
  printf '%s\n' APPID=570 >"$RUN/4242"
  : >"$BASS_TEST_LOG"
  run "$GAME" --helper detective 4242 0
  [ "$status" -ne 0 ]
  ! grep -q '^bass-detective' "$BASS_TEST_LOG" || false
}

@test "only the newest 10 sessions and stutter logs per game are kept" {
  local i
  mkdir -p "$DET/570" "$STUT/570" "$RUN"
  for i in $(seq 10 21); do
    mkdir "$DET/570/202612$i-120000-1$i"
    touch -d "2026-12-$i 12:00" "$DET/570/202612$i-120000-1$i"
    touch -d "2026-12-$i 12:00" "$STUT/570/game_2026-12-${i}_12-00-00.csv" "$STUT/570/game_2026-12-${i}_12-00-00_summary.csv"
  done
  # another game's sessions are not touched
  mkdir -p "$DET/730/20261201-120000-1"
  printf 'APPID=570\n' >"$RUN/4242"
  run lib 'bass_detective_begin 4242 570'
  [ "$status" -eq 0 ]
  [ "$(ls "$DET/570" | wc -l)" -eq 10 ]
  for i in 10 11 12; do [ ! -e "$DET/570/202612$i-120000-1$i" ]; done
  for i in $(seq 13 21); do [ -d "$DET/570/202612$i-120000-1$i" ]; done
  [ -d "$DET/730/20261201-120000-1" ]
  # sessions go by their name's stamp, not the folder's time (ring.1, made
  # an hour in, makes an old session's folder look new)
  touch -d "2026-12-30 12:00" "$DET/570/20261213-120000-113"
  run lib 'bass_detective_begin 4243 570'
  [ "$status" -eq 0 ]
  [ "$(ls "$DET/570" | wc -l)" -eq 10 ]
  [ ! -e "$DET/570/20261213-120000-113" ]
  [ -d "$DET/570/20261214-120000-114" ]
  run lib 'bass_stutter_mangohud_opts 570'
  [ "$status" -eq 0 ]
  [ "$output" = "autostart_log=1,output_folder=/home/tester/.local/share/bass/stutter/570" ]
  # 9 logs left for the new one to make 10; summaries go with their logs
  [ "$(ls "$STUT/570" | grep -vc _summary)" -eq 9 ]
  [ "$(ls "$STUT/570" | grep -c _summary)" -eq 9 ]
  for i in 10 11 12; do [ ! -e "$STUT/570/game_2026-12-${i}_12-00-00.csv" ]; done
  [ -e "$STUT/570/game_2026-12-13_12-00-00_summary.csv" ]
}

@test "MangoHud options come from one place" {
  local b="autostart_log=20,log_duration=60,output_folder=/home/tester/.local/share/bass/bench/570/incoming"
  "$BASS" game set 570 fps_cap=197
  "$BASS" bench 570
  SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  grep -qx "MANGOHUD_CONFIG=no_display,fps_limit=197,$b" "$BASS_ROOT/game-env"
  "$BASS" game set 570 mangohud=1
  SteamAppId=570 run "$GAME" fakegame
  grep -qx "MANGOHUD_CONFIG=read_cfg,fps_limit=197,$b" "$BASS_ROOT/game-env"
  # one place in bass-game starts the option list
  [ "$(grep -c 'no_display,' "$GAME")" -eq 1 ]
  [ "$(grep -c 'read_cfg,' "$GAME")" -eq 1 ]
}

@test "a missing bass-detective never stops the game" {
  "$BASS" game set 570 stutter=1
  BASS_DETECTIVE="$BASS_ROOT/nope" SteamAppId=570 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  [[ "$output" == *"bass-game: the stutter detective isn't installed; starting without it"* ]]
  ! grep -q -- '-detective' "$BASS_TEST_LOG" || false
  # the helper itself, with the file gone: ends at once, no game harm
  mkdir -p "$RUN"
  printf '%s\n' APPID=570 "DETECTIVE=$DET/570/x" >"$RUN/4242"
  BASS_DETECTIVE="$BASS_ROOT/nope" run timeout 20 "$GAME" --helper detective 4242 0
  [ "$status" -ne 0 ]
  [ "$status" -ne 124 ]
  rm -f "$RUN/4242"
  # game-detective.sh missing: the game starts, unwatched, with a note
  mkdir -p "$BASS_ROOT/lib"
  for f in "$BASS_REPO_DIR"/packages/bass-cli/lib/*.sh; do ln -s "$f" "$BASS_ROOT/lib/"; done
  rm "$BASS_ROOT/lib/game-detective.sh"
  : >"$BASS_TEST_LOG"
  BASS_LIB="$BASS_ROOT/lib" SteamAppId=570 run "$GAME" fakegame -y
  [ "$status" -eq 0 ]
  assert_called "fakegame -y"
  [[ "$output" == *"bass-game: the stutter detective isn't installed; starting without it"* ]]
  ! grep -q -- '-detective' "$BASS_TEST_LOG" || false
  # the session folder cannot be made: a note, the game starts
  mkdir -p "$BASS_ROOT/home/tester/.local/state/bass"
  : >"$DET"
  : >"$BASS_TEST_LOG"
  SteamAppId=570 run "$GAME" fakegame -z
  [ "$status" -eq 0 ]
  assert_called "fakegame -z"
  [[ "$output" == *"bass-game: could not prepare the stutter detective; starting without it"* ]]
  ! grep -q -- '-detective' "$BASS_TEST_LOG" || false
}

@test "game-detective.sh and bass-game pass shellcheck; the package installs bass-detective" {
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/game-detective.sh" "$GAME"
  grep -qF 'install -Dm755 "$src/libexec/bass-detective" "$pkgdir/usr/lib/bass/bass-detective"' \
    "$BASS_REPO_DIR/packages/bass-cli/PKGBUILD"
  head -n1 "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-detective" | grep -qx '#!/usr/bin/python3 -I'
}
