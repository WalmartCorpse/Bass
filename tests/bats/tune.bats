#!/usr/bin/env bats
# bass tune (lib/tune.sh, bass-framestats --tune): a queue of bench sessions,
# one setting per session; a variant that clearly beats the baseline is kept
# through `bass game set`, everything else stays as it was.
load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  FS="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-framestats"
  export HOME=/home/tester XDG_RUNTIME_DIR=/run/user/1000
  unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME
  export BASS_DISPLAY_HELPER="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-display"
  # kscreen-good.json: the game screen at 200 Hz, so refresh - 10 = 190
  export KSCREEN_JSON="$BASS_REPO_DIR/tests/stubs/fixtures/kscreen-good.json"
  STATE="$BASS_ROOT/home/tester/.local/state/bass/tune"
  TUNE="$BASS_ROOT/home/tester/.local/share/bass/bench/292030/tune"
  PROFILE="$BASS_ROOT/home/tester/.config/bass/games/292030.conf"
  STEAM="$BASS_ROOT/home/tester/.local/share/Steam"
  mkdir -p "$STEAM/steamapps"
  # 292030 is not on the competitive list (570, Dota 2, is)
  printf '"AppState"\n{\n\t"appid"\t\t"292030"\n\t"name"\t\t"The Witcher 3"\n}\n' >"$STEAM/steamapps/appmanifest_292030.acf"
  printf '"AppState"\n{\n\t"appid"\t\t"570"\n\t"name"\t\t"Dota 2"\n}\n' >"$STEAM/steamapps/appmanifest_570.acf"
  install -Dm644 "$BASS_REPO_DIR/packages/bass-settings/games/competitive.list" "$BASS_ROOT/usr/share/bass/games/competitive.list"
  # both games start through Bass (the launch option) and have a profile, as
  # Find best settings needs; PROFILE0 is The Witcher 3's as tune found it
  export BASS_STEAM_EDIT="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-steam-edit"
  through 292030 570
  "$BASS" game set 292030 boost=1 >/dev/null
  "$BASS" game set 570 boost=1 >/dev/null
  PROFILE0="$BASS_ROOT/profile0"
  cp "$PROFILE" "$PROFILE0"
  NRUN=0
  unset SteamAppId SteamGameId MANGOHUD_CONFIG STEAM_COMPAT_TOOL_PATHS PROTON_NO_NTSYNC
  GAME="$BASS_REPO_DIR/packages/bass-cli/bin/bass-game"
  RUN="$BASS_ROOT/run/user/1000/bass/game-run"
  # a fake game (as in bench.bats): logs its arguments and environment; with
  # FAKEGAME_LOG=<ms of the slow frames> it writes a 60 s MangoHud log where
  # MANGOHUD_CONFIG's output_folder says, and copies its run record
  mkdir -p "$BASS_ROOT/bin"
  cat >"$BASS_ROOT/bin/fakegame" <<SH
#!/usr/bin/env bash
printf 'fakegame %s\n' "\$*" >>"$BASS_TEST_LOG"
env | grep -E '^(MANGOHUD_CONFIG|PROTON_NO_NTSYNC|DISABLE_LSFGVK|LSFGVK_|DXVK_NVAPI)' | sort >"$BASS_ROOT/game-env"
cat "$RUN/\$PPID" >"$BASS_ROOT/game-record" 2>/dev/null
if [ -n "\${FAKEGAME_LOG:-}" ]; then
  out="\$(printf '%s\n' "\$MANGOHUD_CONFIG" | tr ',' '\n' | sed -n 's/^output_folder=//p')"
  mkdir -p "$BASS_ROOT\$out"
  "$BASS_REPO_DIR/tests/bats/benchcsv.sh" "\$FAKEGAME_LOG" "\${FAKEGAME_FRAMES:-11800}" >"$BASS_ROOT\$out/fakegame_\$\$.csv"
fi
exit 0
SH
  chmod +x "$BASS_ROOT/bin/fakegame"
  export PATH="$BASS_ROOT/bin:$PATH"
  SLEEPER=""
}
teardown() {
  [ -z "$SLEEPER" ] || kill "$SLEEPER" 2>/dev/null || true
  teardown_bass_env
}

# through <appid>...: Steam's localconfig.vdf (one user) with the launch
# option bass-game %command% for exactly these games
through() {
  local a apps=""
  for a in "$@"; do apps+="\t\t\t\t\t\"$a\"\n\t\t\t\t\t{\n\t\t\t\t\t\t\"LaunchOptions\"\t\t\"bass-game %%command%%\"\n\t\t\t\t\t}\n"; done
  mkdir -p "$STEAM/userdata/123/config"
  # shellcheck disable=SC2059
  printf "\"UserLocalConfigStore\"\n{\n\t\"Software\"\n\t{\n\t\t\"Valve\"\n\t\t{\n\t\t\t\"Steam\"\n\t\t\t{\n\t\t\t\t\"apps\"\n\t\t\t\t{\n$apps\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n" \
    >"$STEAM/userdata/123/config/localconfig.vdf"
}

# untouched: The Witcher 3's profile is as tune found it
untouched() { cmp -s "$PROFILE" "$PROFILE0"; }

# play [<slow ms>]: one play of The Witcher 3 through bass-game; with a slow
# frame time it leaves a full 60 s log (1% low = 1000 / ms)
play() {
  : >"$BASS_ROOT/game-record"
  if [ -n "${1:-}" ]; then
    FAKEGAME_LOG="$1" SteamAppId=292030 "$GAME" fakegame -x
  else
    SteamAppId=292030 "$GAME" fakegame -x
  fi
}

# step <label>: move the running tune's step (as earlier steps would)
step() { sed -i "s/^STEP=.*/STEP=$1/" "$STATE/292030"; }

# hold <lock file> <then>: hold a flock on the file in the background for a
# second, run the shell code <then> (while still holding it), let go. Waits
# until the lock is held.
hold() {
  mkdir -p "${1%/*}"
  rm -f "$BASS_ROOT/held"
  flock "$1" bash -c 'touch "$1/held"; sleep 1; eval "$2"' _ "$BASS_ROOT" "$2" &
  HOLDER=$!
  for _ in $(seq 50); do [ -e "$BASS_ROOT/held" ] && break; sleep 0.05; done
}

# lib: source the libraries, then run the given bash code
lib() {
  bash -c 'for f in common game game-run bench tune; do source "$1/packages/bass-cli/lib/$f.sh" || exit 99; done
    eval "$2"' _ "$BASS_REPO_DIR" "$1"
}

# st <KEY>: the value in the tune state file of 292030
st() { sed -n "s/^$1=//p" "$STATE/292030"; }

# trun <label> <low_1> [<avg>] [<low_01>]: one saved tune run of 292030 (as
# Task 7's save leaves it), then _tune_advance, as the teardown calls it
trun() {
  NRUN=$((NRUN + 1))
  mkdir -p "$TUNE"
  printf '{"avg_fps":%s,"low_1_fps":%s,"low_01_fps":%s,"spikes":2,"start":%s,"tune_step":"%s"}\n' \
    "${3:-150}" "$2" "${4:-60}" "$((1766400000 + NRUN * 600))" "$1" >"$TUNE/20261223-1$(printf %05d "$NRUN")-4242.json"
  lib "_tune_advance 292030"
}

# notified: the notify-send lines (they are sent in the background)
notified() {
  for _ in $(seq 30); do grep -q '^notify-send' "$BASS_TEST_LOG" && break; sleep 0.1; done
  sleep 0.2
  grep '^notify-send' "$BASS_TEST_LOG" | sed 's/^notify-send --app-name=Bass --icon=bass-game Bass //' || true
}

@test "tune writes the queue for a default profile" {
  run "$BASS" tune 292030
  [ "$status" -eq 0 ]
  [ "$output" = "Play this game normally the next few times. Bass changes one setting per session and keeps only what clearly helps. (18 plays)" ]
  [ "$(st STEPS)" = "base sched gpu_lock ntsync cap_auto cap_r10" ]
  [ "$(st VAL_sched)" = off ]
  [ "$(st VAL_gpu_lock)" = on ]
  [ "$(st VAL_ntsync)" = 0 ]
  [ "$(st VAL_cap_auto)" = auto ]
  [ "$(st VAL_cap_r10)" = 190 ]
  [ "$(st STEP)" = base ]
  [ "$(st BASE)" = base ]
  [ "$(st ORIG_SCHED)" = auto ]
  [ "$(st ORIG_GPU_LOCK)" = auto ]
  [ "$(st ORIG_NTSYNC)" = 1 ]
  [ "$(st ORIG_FPS_CAP)" = off ]
  [[ "$(st STARTED)" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]
  # tune never writes the profile when it starts
  untouched
}

@test "tune empties the game's old tune runs when it starts" {
  mkdir -p "$TUNE"
  echo '{}' >"$TUNE/old.json"
  run "$BASS" tune 292030
  [ "$status" -eq 0 ]
  [ ! -e "$TUNE/old.json" ]
}

@test "BOOST=0 leaves out the scheduler and GPU clocks steps" {
  "$BASS" game set 292030 boost=0 fps_cap=auto >/dev/null
  run "$BASS" tune 292030
  [ "$status" -eq 0 ]
  [ "$(st STEPS)" = "base ntsync cap_off cap_r10" ]
  [ "$(st VAL_cap_off)" = off ]
  [[ "$output" == *"(12 plays)" ]]
}

@test "refresh rate unreadable: no refresh-10 step" {
  export KSCREEN_JSON="$BASS_ROOT/nothing.json"
  run "$BASS" tune 292030
  [ "$status" -eq 0 ]
  [ "$(st STEPS)" = "base sched gpu_lock ntsync cap_auto" ]
  ! grep -q '^VAL_cap_r10=' "$STATE/292030"
}

@test "a competitive game's GPU lock flips the other way; NTSync off is tried on" {
  "$BASS" game set 570 ntsync=0 >/dev/null
  run "$BASS" tune 570
  [ "$status" -eq 0 ]
  [ "$(sed -n 's/^VAL_gpu_lock=//p' "$STATE/570")" = off ]
  [ "$(sed -n 's/^VAL_ntsync=//p' "$STATE/570")" = 1 ]
}

@test "tune refuses while Measure is pending; bench refuses while tune runs" {
  "$BASS" bench 292030 >/dev/null
  run "$BASS" tune 292030
  [ "$status" -eq 1 ]
  [[ "$output" == *"Bass is still measuring The Witcher 3 (3 runs to go). Find best settings can start after that."* ]]
  [ ! -e "$STATE/292030" ]
  "$BASS" bench clear 292030 >/dev/null
  "$BASS" tune 292030 >/dev/null
  run "$BASS" bench 292030
  [ "$status" -eq 1 ]
  [[ "$output" == *"Bass is finding the best settings for The Witcher 3; Measure can start after that (or stop it: bass tune cancel 292030)."* ]]
  [ ! -e "$BASS_ROOT/home/tester/.local/state/bass/bench/292030.want" ]
  # clearing the saved runs would wipe the tune runs too
  trun base 100
  run "$BASS" bench clear 292030
  [ "$status" -eq 1 ]
  [[ "$output" == *"Bass is finding the best settings for The Witcher 3; Measure can start after that (or stop it: bass tune cancel 292030)."* ]]
  [ -n "$(ls "$TUNE")" ]
}

@test "tune twice says it is already running, exit 0, queue unchanged" {
  "$BASS" tune 292030 >/dev/null
  trun base 100
  cp "$STATE/292030" "$BASS_ROOT/before"
  run "$BASS" tune 292030
  [ "$status" -eq 0 ]
  [ "$output" = "Bass is already finding the best settings for The Witcher 3 (17 plays to go)." ]
  cmp "$STATE/292030" "$BASS_ROOT/before"
  [ -n "$(ls "$TUNE")" ]
}

@test "tune refuses a game without a profile, or one that doesn't start through Bass" {
  "$BASS" game reset 292030 >/dev/null
  run "$BASS" tune 292030
  [ "$status" -eq 1 ]
  [[ "$output" == *"The Witcher 3 has no Bass settings yet. Press 'Save for this game' first (or: bass game set 292030 <key>=<value>)."* ]]
  [ ! -e "$STATE/292030" ]
  "$BASS" game set 292030 boost=1 >/dev/null
  through 570
  run "$BASS" tune 292030
  [ "$status" -eq 1 ]
  [[ "$output" == *"This game doesn't start through Bass yet. Press 'Use these settings in Steam' first, or nothing gets measured. (Or: bass game add 292030, with Steam closed.)"* ]]
  [ ! -e "$STATE/292030" ]
  through 292030
  run "$BASS" tune 292030
  [ "$status" -eq 0 ]
  [ -e "$STATE/292030" ]
}

@test "a new tune clears the last one's result: start, then stop, shows no old Kept: text" {
  mkdir -p "$STATE"
  printf 'DATE=2026-12-20\nTEXT=Kept: gaming scheduler off (1%% low +12%%). Unchanged: NTSync, FPS cap.\n' >"$STATE/292030.done"
  "$BASS" tune 292030 >/dev/null
  [ ! -e "$STATE/292030.done" ]
  "$BASS" tune cancel 292030 >/dev/null
  run "$BASS" tune status
  [ "$status" -eq 0 ]
  [ "$output" = "Bass is not finding settings for any game." ]
  run "$BASS" tune status --json
  [ "$output" = '{"games":[]}' ]
}

@test "bad app ids are usage errors" {
  run "$BASS" tune abc
  [ "$status" -eq 2 ]
  run "$BASS" tune
  [ "$status" -eq 2 ]
  run "$BASS" tune cancel
  [ "$status" -eq 2 ]
}

@test "judge: tune groups by tune_step and follows the noise rule" {
  local d="$BASS_ROOT/j" i=0 v
  mkdir -p "$d"
  w() { i=$((i + 1)); printf '{"avg_fps":%s,"low_1_fps":%s,"low_01_fps":%s,"spikes":0,"start":%s,"tune_step":"%s"}\n' "$3" "$2" "$4" "$i" "$1" >"$d/r$i.json"; }
  w base 100 150 60
  w base 100 150 60
  run python3 -I "$FS" --tune "$d" base sched
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.verdict, .by, .pct, .veto]' <<<"$output")" = '["need_runs",null,null,false]' ]
  w base 101 150 60
  for v in 112 113 112; do w sched "$v" 150 60; done
  run python3 -I "$FS" --tune "$d" base sched
  [ "$(jq -c '[.verdict, .by, .pct, .veto]' <<<"$output")" = '["better","low_1",12,false]' ]
  run python3 -I "$FS" --tune "$d" sched base
  [ "$(jq -c '[.verdict, .by, .pct]' <<<"$output")" = '["worse","low_1",-11]' ]
  # a damaged run file is skipped, never a traceback
  echo 'not json' >"$d/bad.json"
  run python3 -I "$FS" --tune "$d" base sched
  [ "$status" -eq 0 ]
  [[ "$output" != *Traceback* ]]
  run python3 -I "$FS" --tune "$d"
  [ "$status" -eq 2 ]
}

@test "judge: better on 1% low beyond spread: kept, written through bass game set, baseline moves" {
  "$BASS" tune 292030 >/dev/null
  trun base 100
  trun base 100
  trun base 101
  [ "$(st STEP)" = sched ]
  untouched
  trun sched 112
  trun sched 113
  untouched
  trun sched 112
  grep -qx 'SCHED=off' "$PROFILE"
  [ "$(st BASE)" = sched ]
  [ "$(st RESULT_sched)" = "kept 12 low_1" ]
  [ "$(st STEP)" = gpu_lock ]
  # nothing else in the profile changed
  grep -qx 'GPU_LOCK=auto' "$PROFILE"
  grep -qx 'NTSYNC=1' "$PROFILE"
  grep -qx 'FPS_CAP=off' "$PROFILE"
  grep -qx 'TUNED=' "$PROFILE"
}

@test "judge: 1% low inside spread, average clearly up: kept (average +N%)" {
  "$BASS" tune 292030 >/dev/null
  trun base 100 150
  trun base 105 150
  trun base 100 150
  trun sched 102 160
  trun sched 103 160
  trun sched 102 160
  [ "$(st RESULT_sched)" = "kept 7 avg" ]
  grep -qx 'SCHED=off' "$PROFILE"
  run "$BASS" tune status --json
  [ "$(jq -r '.games[0].kept[0]' <<<"$output")" = "gaming scheduler off (average +7%)" ]
}

@test "judge: a worse 0.1% low vetoes a 1% low win" {
  "$BASS" tune 292030 >/dev/null
  trun base 100 150 80
  trun base 100 150 80
  trun base 100 150 80
  trun sched 112 150 70
  trun sched 112 150 70
  trun sched 112 150 70
  [ "$(st RESULT_sched)" = unchanged ]
  [ "$(st BASE)" = base ]
  untouched
}

@test "a losing step writes nothing and the next step is tested" {
  "$BASS" tune 292030 >/dev/null
  trun base 100
  trun base 100
  trun base 100
  trun sched 90
  trun sched 90
  trun sched 90
  [ "$(st RESULT_sched)" = unchanged ]
  [ "$(st BASE)" = base ]
  [ "$(st STEP)" = gpu_lock ]
  untouched
  [[ "$(notified)" == *"Find best settings for The Witcher 3: 12 more plays to go."* ]]
}

@test "after each play the owner hears how many plays are left" {
  "$BASS" tune 292030 >/dev/null
  trun base 100
  [ "$(notified)" = "Find best settings for The Witcher 3: 17 more plays to go." ]
}

@test "the FPS cap step keeps the best of its variants" {
  "$BASS" game set 292030 boost=0 >/dev/null
  cp "$PROFILE" "$BASS_ROOT/orig"
  "$BASS" tune 292030 >/dev/null
  [ "$(st STEPS)" = "base ntsync cap_auto cap_r10" ]
  for _ in 1 2 3; do trun base 100; done
  for _ in 1 2 3; do trun ntsync 100; done
  [ "$(st RESULT_ntsync)" = unchanged ]
  [ "$(st STEP)" = cap_auto ]
  [ "$(st CAP_BASE)" = base ]
  for _ in 1 2 3; do trun cap_auto 106; done
  # a cap winner is only a candidate until the last cap step
  cmp "$PROFILE" "$BASS_ROOT/orig"
  [ "$(st BASE)" = base ]
  [ "$(st STEP)" = cap_r10 ]
  for _ in 1 2 3; do trun cap_r10 112; done
  grep -qx 'FPS_CAP=190' "$PROFILE"
  grep -qx 'NTSYNC=1' "$PROFILE"
  [ ! -e "$STATE/292030" ]
  grep -qx 'TEXT=Kept: FPS cap 190 (1% low +12%). Unchanged: gaming scheduler, steady GPU clocks, NTSync.' "$STATE/292030.done"
}

@test "the FPS cap: with equal 1% low gains the higher average wins" {
  "$BASS" game set 292030 boost=0 >/dev/null
  "$BASS" tune 292030 >/dev/null
  for _ in 1 2 3; do trun base 100 150; done
  for _ in 1 2 3; do trun ntsync 100 150; done
  for _ in 1 2 3; do trun cap_auto 110 140; done
  for _ in 1 2 3; do trun cap_r10 110 145; done
  grep -qx 'FPS_CAP=190' "$PROFILE"
}

@test "finish: TUNED written, finished message exact, queue removed, .done kept" {
  "$BASS" tune 292030 >/dev/null
  for _ in 1 2 3; do trun base 100; done
  trun sched 112
  trun sched 113
  trun sched 112
  for _ in 1 2 3; do trun gpu_lock 112; done
  for _ in 1 2 3; do trun ntsync 112; done
  for _ in 1 2 3; do trun cap_auto 112; done
  : >"$BASS_TEST_LOG"
  for _ in 1 2 3; do trun cap_r10 110; done
  [ ! -e "$STATE/292030" ]
  grep -qx 'SCHED=off' "$PROFILE"
  grep -qx 'GPU_LOCK=auto' "$PROFILE"
  grep -qx 'FPS_CAP=off' "$PROFILE"
  grep -qx "TUNED=$(date +%F)" "$PROFILE"
  grep -qx "DATE=$(date +%F)" "$STATE/292030.done"
  grep -qx 'TEXT=Kept: gaming scheduler off (1% low +12%). Unchanged: steady GPU clocks, NTSync, FPS cap.' "$STATE/292030.done"
  [[ "$(notified)" == *"Find best settings for The Witcher 3 is done. Kept: gaming scheduler off (1% low +12%). Unchanged: steady GPU clocks, NTSync, FPS cap."* ]]
  run "$BASS" tune status
  [ "$status" -eq 0 ]
  [[ "$output" == *"The Witcher 3: Kept: gaming scheduler off (1% low +12%)."* ]]
}

@test "finish with nothing kept, and with everything kept" {
  "$BASS" game set 292030 boost=0 >/dev/null
  "$BASS" tune 292030 >/dev/null
  for l in base base base ntsync ntsync ntsync cap_auto cap_auto cap_auto cap_r10 cap_r10 cap_r10; do trun "$l" 100; done
  grep -qx 'TEXT=Kept: nothing (your settings were already the best). Unchanged: gaming scheduler, steady GPU clocks, NTSync, FPS cap.' "$STATE/292030.done"
  # everything: Boost on, every step wins in turn
  "$BASS" game reset 292030 >/dev/null
  "$BASS" game set 292030 boost=1 >/dev/null
  "$BASS" tune 292030 >/dev/null
  for _ in 1 2 3; do trun base 100; done
  for _ in 1 2 3; do trun sched 110; done
  for _ in 1 2 3; do trun gpu_lock 121; done
  for _ in 1 2 3; do trun ntsync 133; done
  for _ in 1 2 3; do trun cap_auto 146; done
  for _ in 1 2 3; do trun cap_r10 140; done
  grep -qx 'TEXT=Kept: gaming scheduler off (1% low +10%), steady GPU clocks on (1% low +10%), NTSync off (1% low +10%), FPS cap automatic (1% low +10%).' "$STATE/292030.done"
  grep -qx 'GPU_LOCK=on' "$PROFILE"
  grep -qx 'NTSYNC=0' "$PROFILE"
  grep -qx 'FPS_CAP=auto' "$PROFILE"
}

@test "a winner is not written when the owner changed that setting during tune" {
  "$BASS" tune 292030 >/dev/null
  for _ in 1 2 3; do trun base 100; done
  trun sched 112
  "$BASS" game set 292030 sched=on >/dev/null
  trun sched 113
  trun sched 112
  grep -qx 'SCHED=on' "$PROFILE"
  [ "$(st RESULT_sched)" = unchanged ]
  [ "$(st BASE)" = base ]
  [ "$(st STEP)" = gpu_lock ]
}

@test "a step judged without a baseline (runs gone) counts as unchanged" {
  "$BASS" tune 292030 >/dev/null
  for _ in 1 2 3; do trun base 100; done
  rm -f "$TUNE"/*.json
  for _ in 1 2 3; do trun sched 120; done
  [ "$(st RESULT_sched)" = unchanged ]
  untouched
}

@test "cancel removes the queue; kept settings stay" {
  "$BASS" tune 292030 >/dev/null
  for _ in 1 2 3; do trun base 100; done
  for _ in 1 2 3; do trun sched 112; done
  run "$BASS" tune cancel 292030
  [ "$status" -eq 0 ]
  [ "$output" = "Stopped finding best settings for The Witcher 3. Settings Bass already kept stay." ]
  [ ! -e "$STATE/292030" ]
  grep -qx 'SCHED=off' "$PROFILE"
  run "$BASS" tune cancel 292030
  [ "$status" -eq 0 ]
  [ "$output" = "Bass is not finding settings for game 292030." ]
  # a run saved after the cancel changes nothing
  trun gpu_lock 130
  [ ! -e "$STATE/292030" ]
  grep -qx 'GPU_LOCK=auto' "$PROFILE"
  # Measure can start again
  run "$BASS" bench 292030
  [ "$status" -eq 0 ]
}

@test "status --json lists running and done games with plays_left" {
  run "$BASS" tune status --json
  [ "$status" -eq 0 ]
  [ "$output" = '{"games":[]}' ]
  "$BASS" tune 292030 >/dev/null
  for _ in 1 2 3; do trun base 100; done
  for _ in 1 2 3; do trun sched 112; done
  trun gpu_lock 112
  printf 'DATE=2026-12-20\nTEXT=Kept: nothing (your settings were already the best). Unchanged: NTSync, FPS cap.\n' >"$STATE/570.done"
  run "$BASS" tune status --json
  [ "$status" -eq 0 ]
  [ "$(jq -c '.games | map(.appid)' <<<"$output")" = '["292030","570"]' ]
  [ "$(jq -c '.games[0] | [.name, .state, .step, .testing, .plays_left, .kept, .text]' <<<"$output")" = \
    '["The Witcher 3","running","gpu_lock","steady GPU clocks",11,["gaming scheduler off (1% low +12%)"],"Testing steady GPU clocks: 11 more plays."]' ]
  [ "$(jq -c '.games[1] | [.name, .state, .date, .text]' <<<"$output")" = \
    '["Dota 2","done","2026-12-20","Kept: nothing (your settings were already the best). Unchanged: NTSync, FPS cap."]' ]
  run "$BASS" tune status
  [ "$status" -eq 0 ]
  [[ "$output" == *"The Witcher 3: Testing steady GPU clocks: 11 more plays."* ]]
  [[ "$output" == *"Dota 2: Kept: nothing"* ]]
}

@test "status: one play left says play, not plays" {
  "$BASS" game set 292030 boost=0 >/dev/null
  "$BASS" tune 292030 >/dev/null
  for l in base base base ntsync ntsync ntsync cap_auto cap_auto cap_auto cap_r10 cap_r10; do trun "$l" 100; done
  run "$BASS" tune status --json
  [ "$(jq -r '.games[0].text' <<<"$output")" = "Testing FPS cap: 1 more play." ]
  [ "$(jq -r '.games[0].testing' <<<"$output")" = "FPS cap" ]
}

@test "completion knows tune; tune.sh passes shellcheck" {
  local c="$BASS_REPO_DIR/packages/bass-cli/completion/_bass"
  grep -qE '^modules=\(.*\btune\b' "$c"
  grep -qF 'tune "cancel status"' "$c"
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/tune.sh" "$BASS_REPO_DIR/packages/bass-cli/lib/bench.sh"
}

# --- Task 7: tune sessions through bass-game ---

@test "a tune session applies the step's setting for that launch only" {
  "$BASS" tune 292030 >/dev/null
  step ntsync
  run play
  [ "$status" -eq 0 ]
  grep -qx 'PROTON_NO_NTSYNC=1' "$BASS_ROOT/game-env"
  grep -qx 'TUNE_STEP=ntsync' "$BASS_ROOT/game-record"
  # the profile was never written
  untouched
  # base: the settings as they are
  step base
  run play
  ! grep -q PROTON_NO_NTSYNC "$BASS_ROOT/game-env" || false
  grep -qx 'TUNE_STEP=base' "$BASS_ROOT/game-record"
  # an FPS cap step: the cap for this launch through MangoHud
  step cap_r10
  run play
  grep -q '^MANGOHUD_CONFIG=no_display,fps_limit=190,autostart_log=20,log_duration=60,output_folder=' "$BASS_ROOT/game-env"
  untouched
  # no tune: nothing measured, nothing applied
  "$BASS" tune cancel 292030 >/dev/null
  run play
  ! grep -q 'MANGOHUD_CONFIG\|PROTON_NO_NTSYNC' "$BASS_ROOT/game-env" || false
  ! grep -q TUNE_STEP "$BASS_ROOT/game-record" || false
}

@test "a tune session is measured: run saved under tune/ with tune_step, bench count untouched, no \"Measured\" notification" {
  "$BASS" tune 292030 >/dev/null
  run play 9
  [ "$status" -eq 0 ]
  grep -q '^MANGOHUD_CONFIG=no_display,autostart_log=20,log_duration=60,output_folder=/home/tester/.local/share/bass/bench/292030/incoming$' "$BASS_ROOT/game-env"
  j="$(find "$TUNE" -name '*.json')"
  [ "$(printf '%s\n' "$j" | wc -l)" -eq 1 ]
  [ -f "${j%.json}.csv" ]
  jq -e '.tune_step == "base" and .low_1_fps == 111.1 and .settings.NTSYNC == "1"' "$j"
  [ ! -e "$BASS_ROOT/home/tester/.local/share/bass/bench/292030/runs" ]
  [ ! -e "$BASS_ROOT/home/tester/.local/state/bass/bench/292030.want" ]
  [ -z "$(ls -A "$BASS_ROOT/home/tester/.local/share/bass/bench/292030/incoming")" ]
  n="$(notified)"
  [[ "$n" == *"Find best settings for The Witcher 3: 17 more plays to go."* ]]
  [[ "$n" != *Measured* ]]
  # the detective watched it
  [ -n "$(ls "$BASS_ROOT/home/tester/.local/state/bass/detective/292030")" ]
}

@test "a short tune session counts for nothing; the same step runs next time" {
  "$BASS" tune 292030 >/dev/null
  step sched
  cp "$STATE/292030" "$BASS_ROOT/before"
  # quit at the menu: no log
  run play
  [ "$status" -eq 0 ]
  grep -qx 'TUNE_STEP=sched' "$BASS_ROOT/game-record"
  # quit during the 60 s: a short log
  FAKEGAME_FRAMES=3000 run play 9
  [ -z "$(find "$TUNE" -name '*.json' 2>/dev/null)" ]
  cmp "$STATE/292030" "$BASS_ROOT/before"
  untouched
  # a killed bass-game: the watcher's teardown finds no saved run either
  mkdir -p "$RUN"
  printf '%s\n' APPID=292030 "BENCH_START=$(($(date +%s) - 30))" 'BENCH_SNAP={}' TUNE_STEP=sched >"$RUN/4343"
  run lib 'bass_game_teardown 4343'
  cmp "$STATE/292030" "$BASS_ROOT/before"
  # the next play runs the same step
  run play
  grep -qx 'TUNE_STEP=sched' "$BASS_ROOT/game-record"
  ! notified | grep -q 'Find best settings' || false
}

@test "no tune step while another copy of the game is measuring" {
  "$BASS" tune 292030 >/dev/null
  step ntsync
  sleep 30 &
  SLEEPER=$!
  mkdir -p "$RUN"
  printf '%s\n' APPID=292030 "BENCH_START=$(date +%s)" 'BENCH_SNAP={}' TUNE_STEP=ntsync >"$RUN/$SLEEPER"
  run play 9
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  ! grep -q 'MANGOHUD_CONFIG\|PROTON_NO_NTSYNC' "$BASS_ROOT/game-env" || false
  ! grep -q TUNE_STEP "$BASS_ROOT/game-record" || false
  [ -z "$(find "$TUNE" -name '*.json' 2>/dev/null)" ]
  # the other copy's log in incoming/ is left alone
  rm -f "$RUN/$SLEEPER"
  run play 9
  grep -qx 'TUNE_STEP=ntsync' "$BASS_ROOT/game-record"
}

@test "Boost already on (by hand or another game): the whole tune step waits, base included" {
  "$BASS" tune 292030 >/dev/null
  cp "$STATE/292030" "$BASS_ROOT/before"
  mkdir -p "$BASS_ROOT/run/bass"
  echo on >"$BASS_ROOT/run/bass/boost"
  # a base run with Boost on by hand: the game starts, nothing measured
  run play 9
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  ! grep -q MANGOHUD_CONFIG "$BASS_ROOT/game-env" || false
  ! grep -q TUNE_STEP "$BASS_ROOT/game-record" || false
  [ -z "$(find "$TUNE" -name '*.json' 2>/dev/null)" ]
  [ "$(st STEP)" = base ]
  [ "$(st SKIP_BOOST)" = 1 ]
  run "$BASS" tune status --json
  [ "$(jq '.games[0].skipped_boost' <<<"$output")" = 1 ]
  # every kind of step waits alike
  for l in sched gpu_lock ntsync cap_auto; do
    step "$l"
    run play 9
    ! grep -q TUNE_STEP "$BASS_ROOT/game-record" || false
  done
  [ -z "$(find "$TUNE" -name '*.json' 2>/dev/null)" ]
  [ "$(st SKIP_BOOST)" = 5 ]
}

@test "the third Boost skip in a row tells the owner once; a counted run resets it" {
  local msg="Find best settings is waiting: Boost was already on, so Bass couldn't test fairly. Turn Boost off before you start the game."
  "$BASS" tune 292030 >/dev/null
  mkdir -p "$BASS_ROOT/run/bass"
  echo on >"$BASS_ROOT/run/bass/boost"
  play >/dev/null 2>&1
  play >/dev/null 2>&1
  sleep 0.5
  ! grep -q '^notify-send' "$BASS_TEST_LOG" || false
  play >/dev/null 2>&1
  [ "$(notified)" = "$msg" ]
  : >"$BASS_TEST_LOG"
  play >/dev/null 2>&1
  sleep 0.5
  ! grep -q '^notify-send' "$BASS_TEST_LOG" || false
  [ "$(st SKIP_BOOST)" = 4 ]
  # Boost off: a counted run resets the count
  rm -f "$BASS_ROOT/run/bass/boost"
  play 9 >/dev/null 2>&1
  [ "$(st SKIP_BOOST)" = 0 ]
  run "$BASS" tune status --json
  [ "$(jq '.games[0].skipped_boost' <<<"$output")" = 0 ]
  # after the reset, the third skip in a row tells again
  echo on >"$BASS_ROOT/run/bass/boost"
  : >"$BASS_TEST_LOG"
  for _ in 1 2 3; do play >/dev/null 2>&1; done
  [ "$(notified)" = "$msg" ]
}

@test "Boost turned off during tune: the scheduler and GPU clocks steps count as unchanged, the next step runs at once" {
  "$BASS" tune 292030 >/dev/null
  for _ in 1 2 3; do trun base 100; done
  [ "$(st STEP)" = sched ]
  "$BASS" game set 292030 boost=0 >/dev/null
  : >"$BASS_TEST_LOG"
  run play 9
  [ "$status" -eq 0 ]
  # this very launch tests NTSync
  grep -qx 'TUNE_STEP=ntsync' "$BASS_ROOT/game-record"
  grep -qx 'PROTON_NO_NTSYNC=1' "$BASS_ROOT/game-env"
  [ "$(st RESULT_sched)" = unchanged ]
  [ "$(st RESULT_gpu_lock)" = unchanged ]
  [ "$(st STEP)" = ntsync ]
  [ "$(find "$TUNE" -name '*.json' | wc -l)" -eq 4 ]
  [[ "$(notified)" == *"Find best settings for The Witcher 3: 8 more plays to go."* ]]
  # from the GPU clocks step alike; a step already judged keeps its result
  "$BASS" tune cancel 292030 >/dev/null
  "$BASS" game set 292030 boost=1 >/dev/null
  "$BASS" tune 292030 >/dev/null
  for _ in 1 2 3; do trun base 100; done
  for _ in 1 2 3; do trun sched 112; done
  [ "$(st STEP)" = gpu_lock ]
  "$BASS" game set 292030 boost=0 >/dev/null
  run play 9
  grep -qx 'TUNE_STEP=ntsync' "$BASS_ROOT/game-record"
  [ "$(st RESULT_sched)" = "kept 12 low_1" ]
  [ "$(st RESULT_gpu_lock)" = unchanged ]
  [ "$(st STEP)" = ntsync ]
}

@test "a tune play where Boost could not turn on is dropped: not saved, not counted" {
  "$BASS" tune 292030 >/dev/null
  # bass boost on fails (a lock timeout or an error)
  cat >"$BASS_ROOT/bin/bass" <<SH
#!/usr/bin/env bash
printf 'bass %s\n' "\$*" >>"$BASS_TEST_LOG"
[ "\$1 \${2:-}" != "boost on" ]
SH
  chmod +x "$BASS_ROOT/bin/bass"
  cp "$STATE/292030" "$BASS_ROOT/before"
  run play 9
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  [[ "$output" == *"bass-game: could not turn on Bass Boost; starting the game anyway"* ]]
  grep -qx 'BOOST_FAILED=1' "$BASS_ROOT/game-record"
  [ -z "$(find "$TUNE" -name '*.json' 2>/dev/null)" ]
  [ -z "$(ls -A "$BASS_ROOT/home/tester/.local/share/bass/bench/292030/incoming")" ]
  cmp "$STATE/292030" "$BASS_ROOT/before"
  # the tune hook drops such a run even if it was saved
  mkdir -p "$RUN" "$TUNE"
  start=$(($(date +%s) - 200))
  printf '%s\n' APPID=292030 "BENCH_START=$start" 'BENCH_SNAP={}' TUNE_STEP=base "TUNE_ID=$(st ID)" BOOST_FAILED=1 >"$RUN/7171"
  printf '{"avg_fps":150,"low_1_fps":100,"low_01_fps":60,"spikes":2,"start":%s,"tune_step":"base"}\n' "$start" \
    >"$TUNE/$(lib "bass_run_stamp $start 7171").json"
  run lib '_tune_teardown 7171'
  cmp "$STATE/292030" "$BASS_ROOT/before"
  rm -f "$TUNE"/*.json
  # Boost works again: the play counts
  rm "$BASS_ROOT/bin/bass"
  run play 9
  ! grep -q BOOST_FAILED "$BASS_ROOT/game-record" || false
  [ "$(find "$TUNE" -name '*.json' | wc -l)" -eq 1 ]
}

@test "the third run of a step through bass-game judges it" {
  "$BASS" tune 292030 >/dev/null
  for _ in 1 2 3; do play 9 >/dev/null 2>&1; done
  [ "$(st STEP)" = sched ]
  untouched
  play 8 >/dev/null 2>&1
  play 8 >/dev/null 2>&1
  untouched
  [ "$(st STEP)" = sched ]
  play 8 >/dev/null 2>&1
  grep -qx 'SCHED=off' "$PROFILE"
  # 1% low 111.1 -> 125 FPS: +12.5%, beyond the 1% floor (identical runs)
  [ "$(st RESULT_sched)" = "kept 13 low_1" ]
  [ "$(st STEP)" = gpu_lock ]
  [ "$(find "$TUNE" -name '*.json' | wc -l)" -eq 6 ]
}

@test "the teardown hook judges only the step in progress" {
  "$BASS" tune 292030 >/dev/null
  for _ in 1 2 3; do play 9 >/dev/null 2>&1; done
  [ "$(st STEP)" = sched ]
  cp "$STATE/292030" "$BASS_ROOT/before"
  # a base run saved after base was judged (a copy that started before)
  mkdir -p "$RUN" "$BASS_ROOT/home/tester/.local/share/bass/bench/292030/incoming"
  start=$(($(date +%s) - 200))
  printf '%s\n' APPID=292030 "BENCH_START=$start" 'BENCH_SNAP={}' TUNE_STEP=base "TUNE_ID=$(st ID)" >"$RUN/5151"
  "$BASS_REPO_DIR/tests/bats/benchcsv.sh" 9 >"$BASS_ROOT/home/tester/.local/share/bass/bench/292030/incoming/x.csv"
  run lib '_bench_teardown 5151; _tune_teardown 5151'
  [ -f "$TUNE/$(lib "bass_run_stamp $start 5151").json" ]
  cmp "$STATE/292030" "$BASS_ROOT/before"
  # the hooks are registered in order: bench's save, then tune's judge
  run lib 'echo "${BASS_TEARDOWN_HOOKS[*]}"'
  [[ " $output " == *" _bench_teardown _tune_teardown "* ]]
}

@test "Measure and tune exclude each other under one lock (no race)" {
  local lock="$STATE/.292030.lock" want="$BASS_ROOT/home/tester/.local/state/bass/bench/292030.want"
  # a tune starting right now (it holds the lock and writes its queue): Measure waits, then refuses
  hold "$lock" "mkdir -p '$STATE'; echo STEP=base >'$STATE/292030'"
  run "$BASS" bench 292030
  wait "$HOLDER"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Bass is finding the best settings for The Witcher 3"* ]]
  [ ! -e "$want" ]
  rm -f "$STATE/292030"
  # a Measure being armed right now (under the same lock): tune waits, then refuses
  hold "$lock" "mkdir -p '${want%/*}'; echo 3 >'$want'"
  run "$BASS" tune 292030
  wait "$HOLDER"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Bass is still measuring The Witcher 3"* ]]
  [ ! -e "$STATE/292030" ]
}

@test "a new tune empties tune/ only after a save in progress is done" {
  local d="$BASS_ROOT/home/tester/.local/share/bass/bench/292030"
  mkdir -p "$TUNE"
  echo '{}' >"$TUNE/old.json"
  # a save in progress holds bench's lock and writes one more run
  hold "$d/.lock" "mkdir -p '$TUNE'; echo '{}' >'$TUNE/late.json'"
  run "$BASS" tune 292030
  wait "$HOLDER"
  [ "$status" -eq 0 ]
  [ ! -e "$TUNE/old.json" ]
  [ ! -e "$TUNE/late.json" ]
}

@test "a tune step that cannot be recorded is not measured at all (never a Measure)" {
  local lib="$BASS_ROOT/lib" f
  mkdir -p "$lib"
  for f in "$BASS_REPO_DIR"/packages/bass-cli/lib/*.sh; do ln -s "$f" "$lib/"; done
  ln -s "$BASS_REPO_DIR/packages/bass-cli/libexec" "$BASS_ROOT/libexec"
  # game-run.sh whose record refuses the TUNE_STEP write only
  rm "$lib/game-run.sh"
  {
    cat "$BASS_REPO_DIR/packages/bass-cli/lib/game-run.sh"
    echo 'eval "_real_$(declare -f bass_run_record)"'
    echo 'bass_run_record() { [[ "${2:-}" == TUNE_STEP=* ]] && return 1; _real_bass_run_record "$@"; }'
  } >"$lib/game-run.sh"
  "$BASS" tune 292030 >/dev/null
  step ntsync
  BASS_LIB="$lib" FAKEGAME_LOG=9 SteamAppId=292030 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  [[ "$output" == *"bass-game: could not record the tune step; starting without it"* ]]
  ! grep -q 'BENCH_START\|TUNE_STEP' "$BASS_ROOT/game-record" || false
  # nothing saved anywhere, no Measure notification, the step unchanged
  [ -z "$(find "$BASS_ROOT/home/tester/.local/share/bass/bench/292030" -name '*.json' 2>/dev/null)" ]
  ! grep -q 'Measured' "$BASS_TEST_LOG" || false
  [ "$(st STEP)" = ntsync ]
}

@test "a play that cannot be measured gets no variant" {
  "$BASS" tune 292030 >/dev/null
  step ntsync
  # the bench folder cannot be made
  mkdir -p "$BASS_ROOT/home/tester/.local/share/bass"
  rm -rf "$BASS_ROOT/home/tester/.local/share/bass/bench"
  : >"$BASS_ROOT/home/tester/.local/share/bass/bench"
  run play 9
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  [[ "$output" == *"bass-game: could not prepare the bench; starting without it"* ]]
  ! grep -q 'PROTON_NO_NTSYNC\|MANGOHUD_CONFIG' "$BASS_ROOT/game-env" || false
  ! grep -q TUNE_STEP "$BASS_ROOT/game-record" || false
}

@test "a run started under a cancelled tune never counts in a new one" {
  local d="$BASS_ROOT/home/tester/.local/share/bass/bench/292030" start
  "$BASS" tune 292030 >/dev/null
  old="$(st ID)"
  [ -n "$old" ]
  # a copy started under the first tune is still playing ...
  mkdir -p "$RUN" "$d/incoming"
  start=$(($(date +%s) - 200))
  printf '%s\n' APPID=292030 TUNE_STEP=base "TUNE_ID=$old" "BENCH_START=$start" 'BENCH_SNAP={}' >"$RUN/6161"
  "$BASS_REPO_DIR/tests/bats/benchcsv.sh" 9 >"$d/incoming/x.csv"
  # ... while the owner cancels and starts again
  "$BASS" tune cancel 292030 >/dev/null
  "$BASS" tune 292030 >/dev/null
  [ "$(st ID)" != "$old" ]
  cp "$STATE/292030" "$BASS_ROOT/before"
  run lib 'bass_game_teardown 6161'
  [ -z "$(find "$TUNE" -name '*.json' 2>/dev/null)" ]
  [ -z "$(ls -A "$d/incoming")" ]
  cmp "$STATE/292030" "$BASS_ROOT/before"
  # a run of the tune that runs now counts
  printf '%s\n' APPID=292030 TUNE_STEP=base "TUNE_ID=$(st ID)" "BENCH_START=$start" 'BENCH_SNAP={}' >"$RUN/6162"
  "$BASS_REPO_DIR/tests/bats/benchcsv.sh" 9 >"$d/incoming/y.csv"
  run lib 'bass_game_teardown 6162'
  [ "$(find "$TUNE" -name '*.json' | wc -l)" -eq 1 ]
}

@test "a judged step resets the Boost skips (unchanged and need_runs write the state)" {
  "$BASS" tune 292030 >/dev/null
  for _ in 1 2 3; do trun base 100; done
  trun sched 90
  trun sched 90
  echo SKIP_BOOST=2 >>"$STATE/292030"
  trun sched 90
  [ "$(st RESULT_sched)" = unchanged ]
  [ "$(st SKIP_BOOST)" = 0 ]
  # judged without a baseline (need_runs): unchanged, reset too
  rm -f "$TUNE"/*.json
  trun gpu_lock 120
  trun gpu_lock 120
  sed -i 's/^SKIP_BOOST=.*/SKIP_BOOST=2/' "$STATE/292030"
  trun gpu_lock 120
  [ "$(st RESULT_gpu_lock)" = unchanged ]
  [ "$(st SKIP_BOOST)" = 0 ]
}
