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
  export HOME=/home/tester XDG_RUNTIME_DIR=/run/user/1000 TZ=UTC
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

# The stutter report's fixtures: a play that started at T0 (10:00:00 UTC).
T0=1798020000

# stutterlog <appid> <seconds> [<at_s>:<ms>]...: the game's STUTTER=1 log of a
# play from T0 (stuttercsv.sh), its time set as MangoHud leaves it (the last
# sample's time). Prints its path.
stutterlog() {
  local id="$1" f
  shift
  f="$STUT/$id/game_2026-12-23_10-00-00.csv"
  mkdir -p "$STUT/$id"
  "$BASS_REPO_DIR/tests/bats/stuttercsv.sh" "$@" >"$f"
  touch -d "@$((T0 + $1))" "$f"
  printf '%s\n' "$f"
}

# session <appid> [<proc every>]: a watcher session that started 5 s before
# T0, as bass_detective_begin makes it (PROC_EVERY left out with "-"). Prints
# its folder.
session() {
  local d="$DET/$1/20261223-095955-4242"
  mkdir -p "$d"
  printf '%s\n' "APPID=$1" PID=4242 "START=$((T0 - 5))" >"$d/session"
  [[ "${2:-2}" == - ]] || printf 'PROC_EVERY=%s\n' "${2:-2}" >>"$d/session"
  printf '%s\n' "$d"
}

# ring <session> <from s> <to s> [<at s>=<json fields>]...: the watcher's
# samples every 0.25 s from T0+from to T0+to: nothing outside, the game the
# top CPU user. Each <json fields> goes into the sample nearest T0+at, which
# is then stamped T0+at exactly.
ring() {
  python3 -I -c '
import json, sys
out, t0, a, b = sys.argv[1], float(sys.argv[2]), float(sys.argv[3]), float(sys.argv[4])
over = {}
for arg in sys.argv[5:]:
    at, _, fields = arg.partition("=")
    over[round(float(at) * 4)] = dict(json.loads(fields), t=round(t0 + float(at), 3))
with open(out + "/ring.0", "w") as f:
    for i in range(round(a * 4), round(b * 4) + 1):
        r = {"t": round(t0 + i / 4, 3), "cpu": 0, "io": 0, "mem": 0, "top": [["Game.exe", 3.5, 1]],
             "fz": 0, "nv": 0, "vk": 0, "tm": []}
        r.update(over.get(i, {}))
        f.write(json.dumps(r, separators=(",", ":")) + "\n")
' "$1" "$T0" "${@:2}"
  # as the watcher leaves it: written last at its last sample
  touch -d "@$((T0 + ${3%.*}))" "$1/ring.0"
}

# plain <log>: the report text of a log no watcher saw
plain() { python3 -I "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-framestats" --text "$1"; }

# gamepid: the pid of the bass-game that just ran (from its watcher unit)
gamepid() { sed -n 's/^systemd-run .*--unit=bass-game-boost-\([0-9]*\) .*/\1/p' "$BASS_TEST_LOG" | tail -n1; }

@test "a bench session starts the detective helper and records DETECTIVE" {
  "$BASS" bench 570
  SteamAppId=570 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  pid="$(gamepid)"
  [ -n "$pid" ]
  assert_called "systemd-run --user --quiet --collect --nice=10 -p CPUWeight=20 --unit=bass-game-helper-$pid-detective -- /usr/bin/bass-game --helper detective $pid 0"
  dir="$(sed -n 's/^DETECTIVE=//p' "$BASS_ROOT/game-record")"
  [[ "$dir" == "$DET/570/"*"-$pid" ]]
  [[ "${dir##*/}" =~ ^[0-9]{8}-[0-9]{6}-[0-9]+$ ]]
  grep -qx 'APPID=570' "$dir/session"
  grep -qx "PID=$pid" "$DET/570/${dir##*/}/session"
  grep -qE '^START=[0-9]+$' "$dir/session"
  # the scan period the watcher uses, for the report's matching
  grep -qx 'PROC_EVERY=2' "$dir/session"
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
  assert_called "systemd-run --user --quiet --collect --nice=10 -p CPUWeight=20 --unit=bass-game-helper-$pid-detective -- /usr/bin/bass-game --helper detective $pid 0"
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
  assert_called "systemd-run --user --quiet --collect --nice=10 -p CPUWeight=20 --unit=bass-game-helper-$pid-detective -- /usr/bin/bass-game --helper detective $pid 0"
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
  # the session's PROC_EVERY wins: the report matches with the same period
  mkdir -p "$DET/570/20261223-120000-4242"
  printf '%s\n' APPID=570 PID=4242 START=1 PROC_EVERY=3 >"$DET/570/20261223-120000-4242/session"
  : >"$BASS_TEST_LOG"
  run "$GAME" --helper detective 4242 0
  assert_called "bass-detective $want --proc-every 3"
  rm -r "$DET/570/20261223-120000-4242"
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

# -- the stutter report (bass game report, bass-framestats --causes) -----------

@test "game report <appid> names the spike's causes from the watcher's notes" {
  log="$(stutterlog 570 30 12:84)"
  ring "$(session 570)" -5 31 '12.25={"io":0.35}' '12.5={"top":[["fossilize_repla",2.6,0],["Game.exe",3,1]],"fz":2.6}'
  run "$BASS" game report 570
  [ "$status" -eq 0 ]
  [ "$output" = "$(plain "$log")
Stutter causes:
  Spike at 10:00:12 (84 ms): disk busy, \`fossilize_replay\` (Steam shader processing) using 3 cores" ]
  run "$BASS" game report 570 --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e --arg log "$log" '.watched == true and .more == 0 and .log == $log and (.causes | length) == 1
    and .causes[0].time == "10:00:12" and .causes[0].ms == 84 and .causes[0].epoch == 1798020012
    and .causes[0].causes == ["disk busy", "`fossilize_replay` (Steam shader processing) using 3 cores"]
    and .causes[0].text == "Spike at 10:00:12 (84 ms): disk busy, `fossilize_replay` (Steam shader processing) using 3 cores"
    and .frames > 5000 and .spikes == 1 and .worst_ms == 84'
  # a path works the same way (any game's sessions)
  run "$BASS" game report "$log" --json
  echo "$output" | jq -e '.watched and .causes[0].causes[0] == "disk busy"'
}

@test "a spike with nothing outside: no outside cause found (likely inside the game)" {
  stutterlog 570 30 12:84 20:60
  # just under every line, a busy program under half a core, and a
  # busy disk more than 0.5 s off the spike: nothing to name
  ring "$(session 570)" -5 31 '11.25={"io":0.9}' '12={"io":0.19,"mem":0.09,"cpu":0.24}' \
    '12.25={"top":[["Game.exe",3,1],["steamwebhelper",0.45,0],["fossilize_repla",0.4,0]],"fz":0.4}' \
    '20.5={"mem":0.1,"cpu":0.25,"fz":0.5,"top":[["fossilize_repla",0.5,0]]}'
  run "$BASS" game report 570
  [ "$status" -eq 0 ]
  [[ "$output" == *"
Stutter causes:
  Spike at 10:00:12 (84 ms): no outside cause found (likely inside the game)
  Spike at 10:00:20 (60 ms): memory nearly full, CPU busy, \`fossilize_replay\` (Steam shader processing) using 1 core" ]]
}

@test "spikes under 1 s apart are one line at the worst frame; the 10 worst listed, then (and N more spikes)" {
  local -a sp=(2:40 2.5:90 3.2:60 5:30 7:31) want=() at
  for at in 9 11 13 15 17 19 21 23 25 27; do sp+=("$at:$((50 + (at - 9) / 2))"); done
  stutterlog 570 30 "${sp[@]}"
  ring "$(session 570)" -5 31
  want=("Spike at 10:00:02 (90 ms): no outside cause found (likely inside the game)")
  for at in 11 13 15 17 19 21 23 25 27; do
    want+=("Spike at 10:00:$at ($((50 + (at - 9) / 2)) ms): no outside cause found (likely inside the game)")
  done
  run "$BASS" game report 570
  [ "$status" -eq 0 ]
  [[ "$output" == *"
Stutter causes:
$(printf '  %s\n' "${want[@]}")
  (and 3 more spikes)" ]]
  run "$BASS" game report 570 --json
  echo "$output" | jq -e '.more == 3 and (.causes | length) == 10 and ([.causes[].epoch] | . == sort)'
}

@test "timers, other programs and shader cache growth are named" {
  stutterlog 570 30 12:84 20:60
  ring "$(session 570)" -5 31 '12.25={"top":[["Game.exe",3,1],["steamwebhelper",1.6,0]]}' \
    '12.5={"tm":["pacman-filesdb-refresh.service"]}' '13={"nv":524288}' '20={"vk":4096}'
  run "$BASS" game report 570
  [ "$status" -eq 0 ]
  [[ "$output" == *"
Stutter causes:
  Spike at 10:00:12 (84 ms): steamwebhelper using 2 cores, the game building shaders (NVIDIA shader cache grew), timer pacman-filesdb-refresh started
  Spike at 10:00:20 (60 ms): the game building DX12 shaders (vkd3d cache grew)" ]]
  # the game itself, at 3.5 cores in every sample, is never named
  [[ "$output" != *"Game.exe"* ]]
}

@test "slow notes count up to one scan period after the spike, the period taken from the session" {
  log="$(stutterlog 570 30 12:84 20:60)"
  d="$(session 570 2)"
  # spike 12: cache growth 1.8 s after (scanned every 2 s), a timer 0.9 s after
  # (looked for once a second). Spike 20: growth 2.3 s and a timer 1.3 s
  # after, DX12 growth 0.6 s before: beyond their periods
  ring "$d" -5 31 '12.9={"tm":["shadow.service"]}' '13.8={"nv":1}' \
    '19.4={"vk":1}' '21.3={"tm":["man-db.service"]}' '22.3={"nv":1}'
  run "$BASS" game report 570
  [[ "$output" == *"
  Spike at 10:00:12 (84 ms): the game building shaders (NVIDIA shader cache grew), timer shadow started
  Spike at 10:00:20 (60 ms): no outside cause found (likely inside the game)" ]]
  # the same notes from a watcher that scanned every 4 s: growth 2.3 s after counts
  sed -i 's/^PROC_EVERY=.*/PROC_EVERY=4/' "$d/session"
  run "$BASS" game report "$log"
  [[ "$output" == *"
  Spike at 10:00:20 (60 ms): the game building shaders (NVIDIA shader cache grew)" ]]
  # a session without PROC_EVERY: the watcher's default, 2
  sed -i '/^PROC_EVERY=/d' "$d/session"
  run "$BASS" game report 570
  [[ "$output" == *"
  Spike at 10:00:12 (84 ms): the game building shaders (NVIDIA shader cache grew), timer shadow started
  Spike at 10:00:20 (60 ms): no outside cause found (likely inside the game)" ]]
}

@test "a program counts up to one process scan after the spike (PROC_EVERY samples), not PROC_EVERY seconds" {
  stutterlog 570 30 12:84 20:60
  # PROC_EVERY=2 at 0.25 s samples: the processes are scanned every 0.5 s
  ring "$(session 570 2)" -5 31 '12.4={"top":[["Game.exe",3,1],["steamwebhelper",1.6,0]]}' \
    '21.2={"top":[["Game.exe",3,1],["kwin_wayland",1.2,0]],"fz":2}'
  run "$BASS" game report 570
  [[ "$output" == *"
  Spike at 10:00:12 (84 ms): steamwebhelper using 2 cores
  Spike at 10:00:20 (60 ms): no outside cause found (likely inside the game)" ]]
}

@test "a long play whose ring kept only its last part: causes from then on, and the spikes before are said unchecked" {
  log="$(stutterlog 570 30 5:90 20:60 25:40)"
  ring "$(session 570)" 10 31 '20={"io":0.5}'
  run "$BASS" game report 570
  [ "$status" -eq 0 ]
  [ "$output" = "$(plain "$log")
Stutter causes:
  Spike at 10:00:20 (60 ms): disk busy
  Spike at 10:00:25 (40 ms): no outside cause found (likely inside the game)
  Spikes before 10:00:10 weren't checked: Bass keeps the last 2 hours of samples." ]
  run "$BASS" game report 570 --json
  echo "$output" | jq -e '.watched and .more == 0 and (.causes | length) == 2
    and .unchecked_before == "10:00:10" and .unchecked_before_epoch == 1798020010'
  # no spike in the checked part
  stutterlog 570 30 5:90 >/dev/null
  run "$BASS" game report 570
  [ "$output" = "$(plain "$log")
Stutter causes: no stutters in the part Bass checked.
  Spikes before 10:00:10 weren't checked: Bass keeps the last 2 hours of samples." ]
  # a whole play: no such line, no such key
  ring "$(session 570)" -5 31
  run "$BASS" game report 570 --json
  echo "$output" | jq -e '.watched and has("unchecked_before") == false'
}

@test "a log no watcher saw keeps the plain report: text unchanged, json watched false" {
  local d="$BASS_ROOT/home/tester/.local/share/bass/mangohud" log
  mkdir -p "$d"
  log="$d/game_2026-12-23_10-00-00.csv"
  "$BASS_REPO_DIR/tests/bats/stuttercsv.sh" 30 12:84 >"$log"
  touch -d "@$((T0 + 30))" "$log"
  run "$BASS" game report
  [ "$status" -eq 0 ]
  [ "$output" = "$(plain "$log")" ]
  run "$BASS" game report --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e --arg log "$log" '.watched == false and .causes == [] and .more == 0 and .log == $log and .spikes == 1'
  # a session that stopped before the play's end (at 15 s) does not count
  ring "$(session 570)" -5 15 '12={"io":0.9}'
  run "$BASS" game report
  [ "$output" = "$(plain "$log")" ]
  run "$BASS" game report --json
  echo "$output" | jq -e '.watched == false'
  # watched, without a spike
  "$BASS_REPO_DIR/tests/bats/stuttercsv.sh" 10 >"$log"
  touch -d "@$((T0 + 10))" "$log"
  run "$BASS" game report
  [ "$output" = "$(plain "$log")
Stutter causes: no stutters in this play." ]
}

@test "report never picks MangoHud's _summary.csv" {
  local d="$BASS_ROOT/home/tester/.local/share/bass/mangohud" b="$BASS_ROOT/home/tester/.local/share/bass/bench/570"
  mkdir -p "$d"
  "$BASS_REPO_DIR/tests/bats/stuttercsv.sh" 10 >"$d/game_2026-12-23_10-00-00.csv"
  printf 'fps,frametime\n100,10\n' >"$d/game_2026-12-23_10-00-00_summary.csv"
  touch -d "@$T0" "$d/game_2026-12-23_10-00-00.csv"
  touch -d "@$((T0 + 1000))" "$d/game_2026-12-23_10-00-00_summary.csv"
  run "$BASS" game report --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.log | endswith("game_2026-12-23_10-00-00.csv")'
  # by app id: the newest log among runs/, tune/ and stutter/, never a summary
  # or a part-saved run
  stutterlog 570 10 >/dev/null
  mkdir -p "$b/runs" "$b/tune"
  "$BASS_REPO_DIR/tests/bats/stuttercsv.sh" 12 >"$b/tune/20261223-100100-1.csv"
  touch -d "@$((T0 + 100))" "$b/tune/20261223-100100-1.csv"
  printf 'fps,frametime\n100,10\n' >"$b/runs/20261223-100200-1_summary.csv"
  printf 'fps,frametime\n100,10\n' >"$b/runs/.20261223-100300-1.csv.part"
  cp "$b/runs/.20261223-100300-1.csv.part" "$STUT/570/game_2026-12-23_10-05-00_summary.csv"
  touch -d "@$((T0 + 1000))" "$b/runs/20261223-100200-1_summary.csv" "$b/runs/.20261223-100300-1.csv.part" \
    "$STUT/570/game_2026-12-23_10-05-00_summary.csv"
  run "$BASS" game report 570 --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e --arg log "$b/tune/20261223-100100-1.csv" '.log == $log'
}

@test "report <appid> without any log: exit 3 and the plain message" {
  run "$BASS" game report 570
  [ "$status" -eq 3 ]
  [ "$output" = 'bass: no log for this game yet: turn on "Find stutter causes" or press Measure, then play it' ]
  mkdir -p "$STUT/570"
  printf 'fps,frametime\n100,10\n' >"$STUT/570/game_summary.csv"
  run "$BASS" game report 0570 --json
  [ "$status" -eq 3 ]
  [[ "$output" == *"no log for this game yet"* ]]
}

@test "a log without the elapsed column or a damaged ring file gives the plain report, never a traceback" {
  local d log
  log="$(stutterlog 570 30 12:84)"
  d="$(session 570)"
  ring "$d" -5 31 '12={"io":0.9}'
  # damaged lines among good ones are skipped
  { printf 'not json\n{"t":"x","io":1}\n[1,2]\n{"t":1798020012.1,"io":"high","top":[["x"],5],"tm":[3]}\n'
    printf '\xff\xfe\x00garbage\n{"t":1798020012.2,"top":"steam","tm":"cron.service","nv":"x"}\n'; } >>"$d/ring.0"
  printf '{"t": 1e999}\n{"t":1798020012.3,"top":[[1,2,3],["steam",1e999,0]]}\n' >"$d/ring.1"
  touch -d "@$((T0 + 31))" "$d/ring.0" "$d/ring.1"
  run "$BASS" game report 570
  [ "$status" -eq 0 ]
  [[ "$output" == *"
  Spike at 10:00:12 (84 ms): disk busy" ]]
  [[ "$output" != *Traceback* ]]
  # nothing readable at all: the plain report
  printf '\xff\xfe{{{\n' >"$d/ring.0"
  touch -d "@$((T0 + 31))" "$d/ring.0"
  run "$BASS" game report 570
  [ "$status" -eq 0 ]
  [ "$output" = "$(plain "$log")" ]
  rm "$d/ring.0" "$d/ring.1"
  mkdir "$d/ring.0"
  printf 'START=x\nPROC_EVERY=9\n\xff\n' >"$d/session"
  run "$BASS" game report 570 --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.watched == false'
  # a log without the elapsed column, watched all along: the plain report
  rm -r "$d/ring.0"
  ring "$d" -5 31 '12={"io":0.9}'
  "$BASS_REPO_DIR/tests/bats/benchcsv.sh" 50 >"$log"
  touch -d "@$((T0 + 30))" "$log"
  run "$BASS" game report 570
  [ "$status" -eq 0 ]
  [ "$output" = "$(plain "$log")" ]
  run "$BASS" game report 570 --json
  echo "$output" | jq -e '.watched == false and .causes == []'
  # an elapsed column with nonsense in it
  sed -i 's/^fps,frametime,cpu_load,gpu_load$/fps,frametime,cpu_load,elapsed/' "$log"
  run "$BASS" game report 570
  [ "$status" -eq 0 ]
  [ "$output" = "$(plain "$log")" ]
  # --causes itself: the JSON with watched false, never a traceback
  run python3 -I "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-framestats" --causes "$log" "$DET"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == {"watched": false, "causes": [], "more": 0}'
  run python3 -I "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-framestats" --causes "$BASS_ROOT/nope.csv" "$DET"
  [ "$status" -eq 3 ]
  [[ "$output" != *Traceback* ]]
}
