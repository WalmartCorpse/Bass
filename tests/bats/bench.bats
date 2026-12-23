#!/usr/bin/env bats
# bass bench (lib/bench.sh, libexec/bass-framestats, bin/bass-game): a pending
# bench wraps the game in MangoHud logging 60 s from 20 s in; the teardown
# saves the run with its settings snapshot; `bench show` compares the newest
# settings group with the one before, with the noise rule.
load helpers

setup() {
  setup_bass_env
  GAME="$BASS_REPO_DIR/packages/bass-cli/bin/bass-game"
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  FS="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-framestats"
  export HOME=/home/tester XDG_RUNTIME_DIR=/run/user/1000
  unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME SteamAppId SteamGameId MANGOHUD_CONFIG STEAM_COMPAT_TOOL_PATHS
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  WANT="$BASS_ROOT/home/tester/.local/state/bass/bench"
  DATA="$BASS_ROOT/home/tester/.local/share/bass/bench"
  RUN="$BASS_ROOT/run/user/1000/bass/game-run"
  STEAM="$BASS_ROOT/home/tester/.local/share/Steam"
  mkdir -p "$STEAM/steamapps" "$BASS_ROOT/bin" "$BASS_ROOT/sys/module/nvidia"
  printf '"AppState"\n{\n\t"appid"\t\t"570"\n\t"name"\t\t"Dota 2"\n}\n' >"$STEAM/steamapps/appmanifest_570.acf"
  echo 595.12 >"$BASS_ROOT/sys/module/nvidia/version"
  # a fake game: logs its arguments and environment; with FAKEGAME_LOG=<ms of
  # the slow frames> it writes a 60 s MangoHud log where MANGOHUD_CONFIG's
  # output_folder says (as MangoHud would)
  cat >"$BASS_ROOT/bin/fakegame" <<SH
#!/usr/bin/env bash
printf 'fakegame %s\n' "\$*" >>"$BASS_TEST_LOG"
env | grep -E '^(MANGOHUD_CONFIG|DISABLE_LSFGVK|LSFGVK_|DXVK_NVAPI|PROTON_ENABLE_NGX)' | sort >"$BASS_ROOT/game-env"
if [ -n "\${FAKEGAME_LOG:-}" ]; then
  out="\$(printf '%s\n' "\$MANGOHUD_CONFIG" | tr ',' '\n' | sed -n 's/^output_folder=//p')"
  mkdir -p "$BASS_ROOT\$out"
  "$BASS_REPO_DIR/tests/bats/benchcsv.sh" "\$FAKEGAME_LOG" "\${FAKEGAME_FRAMES:-11800}" >"$BASS_ROOT\$out/fakegame_2026-12-18_10-00-00.csv"
fi
exit 0
SH
  chmod +x "$BASS_ROOT/bin/fakegame"
  export PATH="$BASS_ROOT/bin:$PATH"
}
teardown() {
  rm -rf "$FX"
  teardown_bass_env
}

# csv <slow ms> [<fast frames>]: a MangoHud log: <fast frames> at 5 ms, then
# 200 frames at <slow ms> (so the 1% low is 1000/<slow ms>)
csv() { "$BASS_REPO_DIR/tests/bats/benchcsv.sh" "$@"; }

# lib: source the libraries bass-game uses, then run the given bash code
lib() {
  bash -c 'for f in common game game-run bench; do source "$1/packages/bass-cli/lib/$f.sh" || exit 99; done
    eval "$2"' _ "$BASS_REPO_DIR" "$1"
}

# fake_run <pid> <low_1 fps> <settings json> [<fast frames>]: one finished
# bench run of Dota 2 as bass-game leaves it (run record, MangoHud log in
# incoming/), then its teardown hook
fake_run() {
  local pid="$1" low="$2" snap="$3" start
  start=$(($(date +%s) - 1000 + pid % 1000))
  mkdir -p "$RUN" "$DATA/570/incoming"
  printf '%s\n' APPID=570 "BENCH_START=$start" "BENCH_SNAP=$snap" >"$RUN/$pid"
  csv "$(awk -v l="$low" 'BEGIN { printf "%.6f", 1000 / l }')" "${4:-11800}" >"$DATA/570/incoming/dota2_$pid.csv"
  lib "_bench_teardown $pid"
  rm -f "$RUN/$pid"
}

# notified: the notify-send lines (they are sent in the background)
notified() {
  for _ in $(seq 30); do grep -q '^notify-send' "$BASS_TEST_LOG" && break; sleep 0.1; done
  grep '^notify-send' "$BASS_TEST_LOG" || true
}

@test "bench arms 3 runs by default, --runs 1..10" {
  run "$BASS" bench 570
  [ "$status" -eq 0 ]
  [ "$(cat "$WANT/570.want")" = 3 ]
  [[ "$output" == *"the same map or route each time"* ]]
  run "$BASS" bench 570 --runs 5
  [ "$status" -eq 0 ]
  [ "$(cat "$WANT/570.want")" = 5 ]
  run "$BASS" bench 570 --runs 10
  [ "$status" -eq 0 ]
  [ "$(cat "$WANT/570.want")" = 10 ]
  for n in 0 11 x -1 ''; do
    run "$BASS" bench 570 --runs "$n"
    [ "$status" -eq 2 ]
  done
  [ "$(cat "$WANT/570.want")" = 10 ]
  run "$BASS" bench abc
  [ "$status" -eq 2 ]
  run "$BASS" bench 0
  [ "$status" -eq 2 ]
  # BENCH_RUNS in bass.conf is the default (1..10; anything else: 3)
  mkdir -p "$BASS_ROOT/home/tester/.config/bass"
  echo BENCH_RUNS=5 >"$BASS_ROOT/home/tester/.config/bass/bass.conf"
  run "$BASS" bench 570
  [ "$(cat "$WANT/570.want")" = 5 ]
  echo BENCH_RUNS=50 >"$BASS_ROOT/home/tester/.config/bass/bass.conf"
  run "$BASS" bench 570
  [ "$(cat "$WANT/570.want")" = 3 ]
  run "$BASS" bench show 570 --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.appid == "570" and .pending == 3 and .before == null and .after == null and .verdict == "need_runs"'
  run "$BASS" bench clear 570
  [ "$status" -eq 0 ]
  [ ! -e "$WANT/570.want" ]
  run "$BASS" bench show 570 --json
  echo "$output" | jq -e '.pending == 0'
}

@test "a pending bench wraps the game in MangoHud with the log options and no_display; MANGOHUD=1 keeps read_cfg; an FPS cap is kept" {
  local opts="autostart_log=20,log_duration=60,output_folder=/home/tester/.local/share/bass/bench/570/incoming"
  run lib 'bass_bench_mangohud_opts 570'
  [ "$status" -eq 0 ]
  [ "$output" = "$opts" ]
  "$BASS" bench 570
  SteamAppId=570 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "mangohud fakegame -x"
  grep -qx "MANGOHUD_CONFIG=no_display,$opts" "$BASS_ROOT/game-env"
  [ -d "$DATA/570/incoming" ]
  # bench never turns frame generation or the DLSS override on
  grep -qx 'DISABLE_LSFGVK=1' "$BASS_ROOT/game-env"
  ! grep -q 'LSFGVK_ENV\|DXVK_NVAPI_DRS\|PROTON_ENABLE_NGX' "$BASS_ROOT/game-env" || false
  # the overlay on: its config file stays read
  "$BASS" game set 570 mangohud=1
  SteamAppId=570 run "$GAME" fakegame
  grep -qx "MANGOHUD_CONFIG=read_cfg,$opts" "$BASS_ROOT/game-env"
  # an FPS cap stays
  "$BASS" game set 570 mangohud=0 fps_cap=144
  SteamAppId=570 run "$GAME" fakegame
  grep -qx "MANGOHUD_CONFIG=no_display,fps_limit=144,$opts" "$BASS_ROOT/game-env"
  # a launch option's MANGOHUD_CONFIG stays, the bench options after it
  "$BASS" game set 570 fps_cap=off
  MANGOHUD_CONFIG=fps_metrics=1 SteamAppId=570 run "$GAME" fakegame
  grep -qx "MANGOHUD_CONFIG=fps_metrics=1,$opts" "$BASS_ROOT/game-env"
  # no log came: still 3 to go
  [ "$(cat "$WANT/570.want")" = 3 ]
}

@test "no bench pending -> no MangoHud wrap added" {
  SteamAppId=570 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  ! grep -q '^mangohud' "$BASS_TEST_LOG" || false
  ! grep -q MANGOHUD_CONFIG "$BASS_ROOT/game-env" || false
  [ ! -e "$DATA" ]
  # a run without a bench leaves no bench keys in the record
  run lib 'bass_bench_pending 570'
  [ "$status" -ne 0 ]
}

@test "teardown moves the new log into runs/ with its settings snapshot, counts down, notifies \"Measured\"" {
  "$BASS" bench 570
  "$BASS" game set 570 sched=off
  FAKEGAME_LOG=9 SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  [ "$(cat "$WANT/570.want")" = 2 ]
  [ -z "$(ls -A "$DATA/570/incoming")" ]
  [ "$(find "$DATA/570/runs" -name '*.csv' | wc -l)" -eq 1 ]
  j="$(find "$DATA/570/runs" -name '*.json')"
  [ "$(printf '%s\n' "$j" | wc -l)" -eq 1 ]
  cmp "${j%.json}.csv" <(csv 9)
  jq -e '.frames == 12000 and .low_1_fps == 111.1 and (.date | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$"))' "$j"
  jq -e '.settings.SCHED == "off" and .settings.GE_SCHED == "0" and .settings.FPS_CAP == "off"
    and .settings.FRAMEGEN == "0" and (.settings | has("NAME") | not)
    and .settings.kernel == "'"$(uname -r)"'" and .settings.nvidia == "595.12" and .settings.proton == "native"' "$j"
  [[ "$(notified)" == "notify-send --app-name=Bass --icon=bass-game Bass Measured Dota 2: 2 more runs to go"* ]]
  # a Proton game: the tool's version name
  mkdir -p "$BASS_ROOT/steam/GE-Proton10-4"
  printf '1765000000 GE-Proton10-4\n' >"$BASS_ROOT/steam/GE-Proton10-4/version"
  printf '"manifest"\n{\n  "require_tool_appid" "1628350"\n}\n' >"$BASS_ROOT/steam/GE-Proton10-4/toolmanifest.vdf"
  cp "$BASS_ROOT/bin/fakegame" "$BASS_ROOT/steam/GE-Proton10-4/proton"
  : >"$BASS_TEST_LOG"
  STEAM_COMPAT_TOOL_PATHS="$BASS_ROOT/steam/GE-Proton10-4" FAKEGAME_LOG=9 SteamAppId=570 \
    run "$GAME" "$BASS_ROOT/steam/GE-Proton10-4/proton" waitforexitandrun game.exe
  [ "$status" -eq 0 ]
  [ "$(cat "$WANT/570.want")" = 1 ]
  [ "$(find "$DATA/570/runs" -name '*.json' -exec jq -r .settings.proton {} + | sort | tr '\n' ' ')" = "GE-Proton10-4 native " ]
  # the last one: the request is done
  : >"$BASS_TEST_LOG"
  FAKEGAME_LOG=9 SteamAppId=570 run "$GAME" fakegame
  [ ! -e "$WANT/570.want" ]
  [[ "$(notified)" == *"Bass Measured Dota 2"* ]]
  # nothing pending any more: no wrap
  : >"$BASS_TEST_LOG"
  SteamAppId=570 run "$GAME" fakegame
  ! grep -q '^mangohud' "$BASS_TEST_LOG" || false
  [ "$(find "$DATA/570/runs" -name '*.json' | wc -l)" -eq 3 ]
}

@test "the bench settings snapshot leaves out STUTTER and TUNED" {
  run lib 'bass_game_load 570; G_STUTTER=1 G_TUNED=2026-12-23; bass_game_resolve 570; bass_bench_snapshot /x/GE'
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq 'has("STUTTER") or has("TUNED") or has("NAME")')" = false ]
  [ "$(echo "$output" | jq -r .FPS_CAP)" = off ]
}

@test "no log (game quit before 80 s) -> nothing saved, count unchanged" {
  "$BASS" bench 570
  SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  [ "$(cat "$WANT/570.want")" = 3 ]
  [ -z "$(find "$DATA/570" -name '*.json')" ]
  ! grep -q '^notify-send' "$BASS_TEST_LOG" || false
  # a log shorter than 55 s (quit during the 60 s) is dropped, not saved
  FAKEGAME_LOG=9 FAKEGAME_FRAMES=8000 SteamAppId=570 run "$GAME" fakegame
  [ "$(cat "$WANT/570.want")" = 3 ]
  [ -z "$(find "$DATA/570" -name '*.json')" ]
  [ -z "$(ls -A "$DATA/570/incoming")" ]
}

@test "Proton retry: only the newest log with 55 s of frames is saved, the rest deleted (F25)" {
  "$BASS" bench 570
  mkdir -p "$RUN" "$DATA/570/incoming"
  printf '%s\n' APPID=570 "BENCH_START=$(($(date +%s) - 300))" 'BENCH_SNAP={"SCHED":"auto"}' >"$RUN/4242"
  csv 9 >"$DATA/570/incoming/a_full_older.csv"
  touch -d '-100 seconds' "$DATA/570/incoming/a_full_older.csv"
  csv 10 >"$DATA/570/incoming/b_full_newer.csv"
  touch -d '-50 seconds' "$DATA/570/incoming/b_full_newer.csv"
  csv 8 3000 >"$DATA/570/incoming/c_short_newest.csv"
  echo 'summary' >"$DATA/570/incoming/c_short_newest_summary.csv"
  # a log from before this game started is not this run's
  csv 7 >"$DATA/570/incoming/z_stale.csv"
  touch -d '-1000 seconds' "$DATA/570/incoming/z_stale.csv"
  run lib '_bench_teardown 4242; _bench_teardown 4242'
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$DATA/570/incoming")" ]
  j="$(find "$DATA/570/runs" -name '*.json')"
  [ "$(printf '%s\n' "$j" | wc -l)" -eq 1 ]
  jq -e '.low_1_fps == 100 and .settings.SCHED == "auto"' "$j"
  # the hook ran twice (resumed teardown): counted once
  [ "$(cat "$WANT/570.want")" = 2 ]
}

@test "Proton retry through bass-game: the retry's full log is saved with the retry's Proton" {
  export BASS_PF_WINDOW=2
  local slr="$STEAM/steamapps/common/SteamLinuxRuntime_sniper" t name ts
  mkdir -p "$slr"
  printf '#!/usr/bin/env bash\nwhile [ "$#" -gt 0 ] && [ "$1" != -- ]; do shift; done\nshift\nexec "$@"\n' >"$slr/_v2-entry-point"
  chmod +x "$slr/_v2-entry-point"
  # GE crashes at once after a short log; Proton - Experimental plays a full one
  for t in "GE-Proton10-25:1765000000:GE-Proton10-25:1 3000" "Proton - Experimental:1765500000:experimental-10.0-20261201:0 11800"; do
    IFS=: read -r name ts ver rcframes <<<"$t"
    if [[ "$name" == GE-* ]]; then d="$STEAM/compatibilitytools.d/$name"; else d="$STEAM/steamapps/common/$name"; fi
    mkdir -p "$d"
    printf '%s %s\n' "$ts" "$ver" >"$d/version"
    printf '"manifest"\n{\n  "require_tool_appid" "1628350"\n}\n' >"$d/toolmanifest.vdf"
    cat >"$d/proton" <<SH
#!/usr/bin/env bash
echo "proton $name" >>"$BASS_TEST_LOG"
out="\$(printf '%s\n' "\$MANGOHUD_CONFIG" | tr ',' '\n' | sed -n 's/^output_folder=//p')"
mkdir -p "$BASS_ROOT\$out"
"$BASS_REPO_DIR/tests/bats/benchcsv.sh" 9 ${rcframes#* } >"$BASS_ROOT\$out/game_\$RANDOM.csv"
exit ${rcframes%% *}
SH
    chmod +x "$d/proton"
  done
  "$BASS" bench 570
  ge="$STEAM/compatibilitytools.d/GE-Proton10-25"
  SteamAppId=570 STEAM_COMPAT_TOOL_PATHS="$ge:$slr" run "$GAME" \
    "$slr/_v2-entry-point" --verb=waitforexitandrun -- "$ge/proton" waitforexitandrun game.exe
  [ "$status" -eq 0 ]
  assert_called "proton GE-Proton10-25"
  assert_called "proton Proton - Experimental"
  [ -z "$(ls -A "$DATA/570/incoming")" ]
  j="$(find "$DATA/570/runs" -name '*.json')"
  [ "$(printf '%s\n' "$j" | wc -l)" -eq 1 ]
  jq -e '.frames == 12000 and .settings.proton == "experimental-10.0-20261201"' "$j"
  [ "$(cat "$WANT/570.want")" = 2 ]
}

@test "verdict: better beyond spread" {
  local a='{"SCHED":"off"}' b='{"SCHED":"on"}'
  "$BASS" bench 570 --runs 6
  fake_run 101 98 "$a"
  fake_run 102 100 "$a"
  fake_run 103 102 "$a"
  fake_run 104 110 "$b"
  fake_run 105 112 "$b"
  fake_run 106 114 "$b"
  [ ! -e "$WANT/570.want" ]
  run "$BASS" bench show 570 --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.verdict == "better" and .text == "Better: 1% low +12% (beyond the usual ±4% between runs)"'
  echo "$output" | jq -e '.pending == 0 and .before.runs == 3 and .after.runs == 3
    and .before.low_1_fps == 100 and .after.low_1_fps == 112 and .before.spread_pct == 4
    and .before.settings.SCHED == "off" and .after.settings.SCHED == "on"
    and (.after | has("avg_fps") and has("low_01_fps") and has("spikes") and has("date"))'
  run "$BASS" bench show 570
  [ "$status" -eq 0 ]
  [[ "$output" == *"Better: 1% low +12% (beyond the usual ±4% between runs)"* ]]
  [[ "$output" == *Before* && "$output" == *After* && "$output" == *"1% low"* ]]
  # worse: the other way round (ASCII minus)
  fake_run 107 98 "$a"
  fake_run 108 100 "$a"
  fake_run 109 102 "$a"
  run "$BASS" bench show 570 --json
  # after = the newest group (SCHED off: now 6 runs), before = SCHED on
  echo "$output" | jq -e '.verdict == "worse" and .after.runs == 6 and .before.runs == 3'
  echo "$output" | jq -r .text | grep -qx 'Worse: 1% low -11% (beyond the usual ±4% between runs)'
}

@test "inside spread -> No clear difference" {
  local a='{"SCHED":"off"}' b='{"SCHED":"on"}'
  fake_run 201 98 "$a"
  fake_run 202 100 "$a"
  fake_run 203 102 "$a"
  fake_run 204 99 "$b"
  fake_run 205 101 "$b"
  fake_run 206 103 "$b"
  run "$BASS" bench show 570 --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.verdict == "none" and .text == "No clear difference"'
}

@test "two runs only -> Needs 3 runs of each to judge" {
  local a='{"SCHED":"off"}' b='{"SCHED":"on"}'
  fake_run 301 98 "$a"
  fake_run 302 100 "$a"
  fake_run 303 102 "$a"
  fake_run 304 130 "$b"
  fake_run 305 132 "$b"
  run "$BASS" bench show 570 --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.verdict == "need_runs" and .text == "Needs 3 runs of each to judge" and .after.runs == 2'
  # one group only
  run "$BASS" bench clear 570
  [ ! -e "$DATA/570" ]
  fake_run 306 98 "$a"
  fake_run 307 98 "$a"
  fake_run 308 98 "$a"
  run "$BASS" bench show 570 --json
  echo "$output" | jq -e '.verdict == "need_runs" and .before == null and .after.runs == 3'
}

@test "game report output unchanged after the move to bass-framestats" {
  local d="$BASS_ROOT/home/tester/.local/share/bass/mangohud"
  mkdir -p "$d"
  {
    echo "os,cpu,gpu,ram,kernel,driver,cpuscheduler"
    echo "Bass,5700X,4070,32,7.3,595,bore"
    echo "fps,frametime,cpu_load,gpu_load"
    for i in $(seq 1 990); do echo "100,10.0,50,90"; done
    for i in $(seq 1 10); do echo "20,50.0,50,90"; done
  } >"$d/game_2026.csv"
  run "$BASS" game report --json
  [ "$status" -eq 0 ]
  # the six numbers as before; the stutter report's keys beside them (no watcher saw this log)
  echo "$output" | jq -e --arg log "$d/game_2026.csv" '{frames, avg_fps, low_1_fps, low_01_fps, spikes, worst_ms}
    == {"frames": 1000, "avg_fps": 96.2, "low_1_fps": 20.0, "low_01_fps": 20.0, "spikes": 10, "worst_ms": 50.0}
    and .watched == false and .causes == [] and .more == 0 and .log == $log'
  run "$FS" "$d/game_2026.csv"
  [ "$output" = '{"frames": 1000, "avg_fps": 96.2, "low_1_fps": 20.0, "low_01_fps": 20.0, "spikes": 10, "worst_ms": 50.0}' ]
  run "$BASS" game report
  [ "$status" -eq 0 ]
  [ "$output" = "Frames: 1000
Average: 96.2 FPS
1% low: 20.0 FPS   0.1% low: 20.0 FPS
Stutters (frames over twice the usual time): 10   worst frame: 50.0 ms" ]
  printf 'fps,frametime\n100,10\n' >"$d/game_2027.csv"
  run "$BASS" game report
  [ "$status" -eq 3 ]
  [[ "$output" == *"the log has too few frames to report"* ]]
  # the game.sh heredoc is gone; the helper is installed
  ! grep -q "python3 - " "$BASS_REPO_DIR/packages/bass-cli/lib/game.sh" || false
  grep -qF 'libexec/bass-framestats" "$pkgdir/usr/lib/bass/bass-framestats"' "$BASS_REPO_DIR/packages/bass-cli/PKGBUILD"
}

@test "the saved run keeps the log's time, so causes still match after the move" {
  local t0 start pid=4321 det saved
  export TZ=UTC
  t0=$(($(date +%s) - 300))
  start=$((t0 - 5))
  mkdir -p "$RUN" "$DATA/570/incoming"
  printf '%s\n' APPID=570 "BENCH_START=$start" 'BENCH_SNAP={"SCHED":"off"}' >"$RUN/$pid"
  "$BASS_REPO_DIR/tests/bats/stuttercsv.sh" 60 30:84 >"$DATA/570/incoming/dota2.csv"
  touch -d "@$((t0 + 60))" "$DATA/570/incoming/dota2.csv"
  # the watcher's notes of that play: the disk busy at the spike
  det="$BASS_ROOT/home/tester/.local/state/bass/detective/570/$(date -d "@$start" +%Y%m%d-%H%M%S)-$pid"
  mkdir -p "$det"
  printf '%s\n' APPID=570 "PID=$pid" "START=$start" PROC_EVERY=2 >"$det/session"
  python3 -I -c '
import json, sys
t0 = int(sys.argv[2])
with open(sys.argv[1] + "/ring.0", "w") as f:
    for i in range(-20, 61 * 4):
        f.write(json.dumps({"t": t0 + i / 4, "cpu": 0, "io": 0.5 if i == 30 * 4 else 0, "mem": 0, "top": [],
                            "fz": 0, "nv": 0, "vk": 0, "tm": []}) + "\n")
' "$det" "$t0"
  lib "_bench_teardown $pid"
  rm -f "$RUN/$pid"
  saved="$(ls "$DATA/570/runs/"*.csv)"
  [ "$(stat -c %Y "$saved")" -eq $((t0 + 60)) ]
  run "$BASS" game report 570 --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e --arg log "$saved" --arg at "$(date -d "@$((t0 + 30))" +%T)" \
    '.log == $log and .watched and .causes[0].time == $at and .causes[0].causes == ["disk busy"]'
}

@test "a broken bench never stops the game" {
  "$BASS" bench 570
  # the bench folder cannot be made: the game starts without the bench
  mkdir -p "$BASS_ROOT/home/tester/.local/share/bass"
  : >"$BASS_ROOT/home/tester/.local/share/bass/bench"
  SteamAppId=570 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  [[ "$output" == *"bass-game: could not prepare the bench; starting without it"* ]]
  ! grep -q '^mangohud' "$BASS_TEST_LOG" || false
  rm -f "$BASS_ROOT/home/tester/.local/share/bass/bench"
  # bench.sh missing: the game starts as before
  mkdir -p "$BASS_ROOT/lib"
  for f in "$BASS_REPO_DIR"/packages/bass-cli/lib/*.sh; do ln -s "$f" "$BASS_ROOT/lib/"; done
  rm "$BASS_ROOT/lib/bench.sh"
  : >"$BASS_TEST_LOG"
  BASS_LIB="$BASS_ROOT/lib" SteamAppId=570 run "$GAME" fakegame -y
  [ "$status" -eq 0 ]
  assert_called "fakegame -y"
}

@test "completion knows bench; bench.sh passes shellcheck" {
  local c="$BASS_REPO_DIR/packages/bass-cli/completion/_bass"
  grep -qE '^modules=\(.*\bbench\b' "$c"
  grep -qF 'bench "show clear"' "$c"
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/bench.sh" "$BASS_REPO_DIR/packages/bass-cli/lib/game.sh" "$GAME"
}

@test "a malformed log gets a plain message and exit 3, never a traceback" {
  local d="$BASS_ROOT/logs"
  mkdir -p "$d"
  head -c 4096 /dev/urandom >"$d/garbage.csv"
  run "$BASS" game report "$d/garbage.csv"
  [ "$status" -eq 3 ]
  [[ "$output" != *Traceback* && "$output" == "bass game: "* ]]
  # a field larger than the csv module's limit (128 KiB)
  { echo "fps,frametime"; printf '100,'; head -c 200000 /dev/zero | tr '\0' 'x'; echo; } >"$d/big.csv"
  run "$BASS" game report "$d/big.csv"
  [ "$status" -eq 3 ]
  [[ "$output" != *Traceback* && "$output" == "bass game: the log could not be read"* ]]
  # unreadable (a folder): the helper says so plainly too
  run python3 -I "$FS" "$d"
  [ "$status" -eq 3 ]
  [[ "$output" != *Traceback* && "$output" == "bass game: the log could not be read"* ]]
  # bench skips such a log: nothing saved, count unchanged
  "$BASS" bench 570
  mkdir -p "$RUN" "$DATA/570/incoming"
  printf '%s\n' APPID=570 "BENCH_START=$(($(date +%s) - 300))" 'BENCH_SNAP={}' >"$RUN/4343"
  cp "$d/big.csv" "$DATA/570/incoming/x.csv"
  run lib '_bench_teardown 4343'
  [ "$status" -eq 0 ]
  [ -z "$(find "$DATA/570" -name '*.json')" ]
  [ "$(cat "$WANT/570.want")" = 3 ]
}

@test "capped runs (spread 0): the noise floor is ±1%" {
  local a='{"FPS_CAP":"auto","SCHED":"off"}' b='{"FPS_CAP":"auto","SCHED":"on"}'
  fake_run 401 100 "$a"
  fake_run 402 100 "$a"
  fake_run 403 100 "$a"
  fake_run 404 100.4 "$b"
  fake_run 405 100.4 "$b"
  fake_run 406 100.4 "$b"
  run "$BASS" bench show 570 --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.before.spread_pct == 0 and .verdict == "none" and .text == "No clear difference"'
  run "$BASS" bench clear 570
  fake_run 411 100 "$a"
  fake_run 412 100 "$a"
  fake_run 413 100 "$a"
  fake_run 414 103 "$b"
  fake_run 415 103 "$b"
  fake_run 416 103 "$b"
  run "$BASS" bench show 570 --json
  echo "$output" | jq -e '.verdict == "better" and .text == "Better: 1% low +3% (beyond the usual ±1% between runs)"'
}

@test "show and clear: extra arguments are usage errors; clear says when there was nothing" {
  run "$BASS" bench show 570 571
  [ "$status" -eq 2 ]
  [[ "$output" == *Usage* ]]
  run "$BASS" bench clear 570 x
  [ "$status" -eq 2 ]
  [[ "$output" == *Usage* ]]
  run "$BASS" bench clear 570
  [ "$status" -eq 0 ]
  [ "$output" = "Nothing to clear for game 570" ]
  "$BASS" bench 570
  run "$BASS" bench clear 570
  [ "$status" -eq 0 ]
  [ "$output" = "Bench cleared for game 570" ]
  [ ! -e "$WANT/570.want" ]
}

@test "a count that cannot be written is not reported as a new count" {
  "$BASS" bench 570
  mkdir -p "$RUN" "$DATA/570/incoming"
  printf '%s\n' APPID=570 "BENCH_START=$(($(date +%s) - 300))" 'BENCH_SNAP={}' >"$RUN/4444"
  csv 9 >"$DATA/570/incoming/x.csv"
  run lib '_bench_want_set() { return 1; }; _bench_teardown 4444'
  [ -n "$(find "$DATA/570/runs" -name '*.json')" ]
  n="$(notified)"
  [[ "$n" == *"Measured Dota 2"* && "$n" == *"could not update"* && "$n" != *"to go"* ]]
}

@test "the save leaves no csv without its json (a kill can leave only the json, then a rerun finishes)" {
  "$BASS" bench 570
  mkdir -p "$RUN" "$DATA/570/incoming"
  printf '%s\n' APPID=570 "BENCH_START=$(($(date +%s) - 300))" 'BENCH_SNAP={}' >"$RUN/4545"
  csv 9 >"$DATA/570/incoming/x.csv"
  # the run's json is in place but the log was never taken out of incoming/
  run lib '_bench_teardown 4545'
  j="$(find "$DATA/570/runs" -name '*.json')"
  cp "${j%.json}.csv" "$DATA/570/incoming/x.csv"
  rm "$DATA/570/runs/.$(basename "${j%.json}").counted"
  echo 3 >"$WANT/570.want"
  run lib '_bench_teardown 4545'
  [ -z "$(ls -A "$DATA/570/incoming")" ]
  [ "$(find "$DATA/570/runs" -name '*.json' | wc -l)" -eq 1 ]
  [ "$(cat "$WANT/570.want")" = 2 ]
}

# list <line>...: the built-in benchmarks table under BASS_ROOT
list() {
  mkdir -p "$BASS_ROOT/usr/share/bass/games"
  printf '%s\n' '# test table' "$@" >"$BASS_ROOT/usr/share/bass/games/benchmarks.list"
}

@test "a listed game runs its built-in benchmark: arguments and the list's log window; unlisted games play 60 s" {
  printf '"AppState"\n{\n\t"appid"\t\t"292030"\n\t"name"\t\t"The Witcher 3"\n}\n' >"$STEAM/steamapps/appmanifest_292030.acf"
  list '292030 5 90 -benchmark -quit  # Test game: https://example.org/bench' \
    '440 5 30 -short  # too short: never used' \
    'x 1 90 -bad  # not an app id'
  run lib 'bass_bench_builtin 292030'
  [ "$status" -eq 0 ]
  [ "$output" = "5 90 -benchmark -quit" ]
  run lib 'bass_bench_builtin 440'
  [ "$status" -eq 1 ]
  run lib 'bass_bench_builtin 570'
  [ "$status" -eq 1 ]
  run lib 'bass_bench_mangohud_opts 292030 5 90'
  [ "$output" = "autostart_log=5,log_duration=90,output_folder=/home/tester/.local/share/bass/bench/292030/incoming" ]
  run "$BASS" bench 292030
  [ "$status" -eq 0 ]
  [ "$output" = "Bench ready: play The Witcher 3 3 times, the same map or route each time. Bass measures 90 s of each, starting 5 s in. This game runs its own benchmark: just start it each time." ]
  SteamAppId=292030 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "mangohud fakegame -x -benchmark -quit"
  grep -qx "MANGOHUD_CONFIG=no_display,autostart_log=5,log_duration=90,output_folder=/home/tester/.local/share/bass/bench/292030/incoming" "$BASS_ROOT/game-env"
  # a listed game that is not measured plays as always
  "$BASS" bench clear 292030 >/dev/null
  : >"$BASS_TEST_LOG"
  SteamAppId=292030 run "$GAME" fakegame -x
  assert_called "fakegame -x"
  # unlisted: 60 s from 20 s in, no arguments added
  run "$BASS" bench 570
  [[ "$output" != *"own benchmark"* ]]
  : >"$BASS_TEST_LOG"
  SteamAppId=570 run "$GAME" fakegame -x
  assert_called "mangohud fakegame -x"
  grep -qx "MANGOHUD_CONFIG=no_display,autostart_log=20,log_duration=60,output_folder=/home/tester/.local/share/bass/bench/570/incoming" "$BASS_ROOT/game-env"
  # no table at all: the same
  rm -f "$BASS_ROOT/usr/share/bass/games/benchmarks.list"
  run lib 'bass_bench_builtin 292030'
  [ "$status" -eq 1 ]
}

@test "benchmarks.list ships in bass-settings; every entry has a source URL and at least 60 s" {
  local f="$BASS_REPO_DIR/packages/bass-settings/games/benchmarks.list" line n=0
  [ -f "$f" ]
  grep -qx 'games/benchmarks.list /usr/share/bass/games/benchmarks.list 644' "$BASS_REPO_DIR/packages/bass-settings/files.manifest"
  # a table with no entries (only its header) is allowed: only confirmed
  # benchmarks go in, and the fixture-list test above covers the behaviour
  while IFS= read -r line || [ -n "$line" ]; do
    [[ -z "$line" || "$line" == \#* ]] && continue
    [[ "$line" =~ ^[0-9]+\ [0-9]+\ ([0-9]+)\ [^#]+\ \ #\ [^:]+:\ https?://[^[:space:]]+$ ]]
    ((BASH_REMATCH[1] >= 60))
    n=$((n + 1))
  done <"$f"
  echo "entries: $n"
}
