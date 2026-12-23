load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  GAME="$BASS_REPO_DIR/packages/bass-cli/bin/bass-game"
  export BASS_STEAM_EDIT="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-steam-edit"
  export HOME=/home/tester
  unset XDG_CONFIG_HOME XDG_DATA_HOME SteamAppId SteamGameId
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  STEAM="$BASS_ROOT/home/tester/.local/share/Steam"
  mkdir -p "$STEAM/steamapps" "$STEAM/config" "$STEAM/userdata/123/config"
  printf '"AppState"\n{\n\t"appid"\t\t"1422450"\n\t"name"\t\t"Deadlock"\n}\n' >"$STEAM/steamapps/appmanifest_1422450.acf"
  printf '"AppState"\n{\n\t"appid"\t\t"570"\n\t"name"\t\t"Dota 2"\n}\n' >"$STEAM/steamapps/appmanifest_570.acf"
  cp "$BASS_REPO_DIR/tests/stubs/fixtures/steam-config.vdf" "$STEAM/config/config.vdf"
  printf '"UserLocalConfigStore"\n{\n\t"Software"\n\t{\n\t\t"Valve"\n\t\t{\n\t\t\t"Steam"\n\t\t\t{\n\t\t\t\t"apps"\n\t\t\t\t{\n\t\t\t\t\t"570"\n\t\t\t\t\t{\n\t\t\t\t\t\t"LaunchOptions"\t\t"-novid"\n\t\t\t\t\t}\n\t\t\t\t}\n\t\t\t}\n\t\t}\n\t}\n}\n' \
    >"$STEAM/userdata/123/config/localconfig.vdf"
  # Bass's Deadlock default, installed like the package does
  install -Dm644 "$BASS_REPO_DIR/packages/bass-settings/games/1422450.conf" "$BASS_ROOT/usr/share/bass/games/1422450.conf"
  install -Dm644 "$BASS_REPO_DIR/packages/bass-settings/games/competitive.list" "$BASS_ROOT/usr/share/bass/games/competitive.list"
  mkdir -p "$BASS_ROOT/proc/sys/kernel/random"
  echo 11111111-aaaa >"$BASS_ROOT/proc/sys/kernel/random/boot_id"
  # a fake game: records its arguments and the environment bass-game set
  mkdir -p "$BASS_ROOT/bin"
  cat >"$BASS_ROOT/bin/fakegame" <<SH
#!/usr/bin/env bash
printf 'fakegame %s\n' "\$*" >>"$BASS_TEST_LOG"
env | grep -E '^(PROTON_|DISABLE_LSFGVK|LSFGVK_|DXVK_NVAPI|PULSE_SINK|PULSE_PROP|MANGOHUD_CONFIG|__GL_SHADER|VKD3D_|PROTON_NO_NTSYNC)' | sort >"$BASS_ROOT/game-env"
exit \${FAKEGAME_RC:-0}
SH
  chmod +x "$BASS_ROOT/bin/fakegame"
  export PATH="$BASS_ROOT/bin:$PATH"
}
teardown() {
  rm -rf "$FX"
  teardown_bass_env
}

@test "game list finds installed Steam games and marks Bass profiles" {
  run "$BASS" game list --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '[.games[] | {appid, profile}] | sort_by(.appid) == [{"appid":"1422450","profile":true},{"appid":"570","profile":false}]'
  echo "$output" | jq -e '[.games[].name] | index("Deadlock") != null'
}

@test "game list hides Steam tools" {
  for pair in '228980:Steamworks Common Redistributables' '1493710:Proton Experimental' '1628350:Steam Linux Runtime 3.0 (sniper)' '1070560:Steam Linux Runtime 1.0 (scout)' '2348590:Proton 9.0'; do
    printf '"AppState"\n{\n\t"appid"\t\t"%s"\n\t"name"\t\t"%s"\n}\n' "${pair%%:*}" "${pair#*:}" >"$STEAM/steamapps/appmanifest_${pair%%:*}.acf"
  done
  run "$BASS" game list --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '[.games[].appid] | sort == ["1422450","570"]'
  run "$BASS" game list
  [ "$status" -eq 0 ]
  [[ "$output" == *Deadlock* && "$output" != *Proton* && "$output" != *Runtime* && "$output" != *Redistributables* ]]
}

@test "_game_is_tool knows the Steam tools by appid and name" {
  run bash -c 'source "$1/packages/bass-cli/lib/common.sh"; source "$1/packages/bass-cli/lib/game.sh"
    _game_is_tool 228980 x && _game_is_tool 1070560 x && _game_is_tool 1391110 x && _game_is_tool 1628350 x && _game_is_tool 1493710 x &&
    _game_is_tool 99 "Proton 9.0" && _game_is_tool 98 "Steam Linux Runtime 3.0" &&
    ! _game_is_tool 570 "Dota 2" && ! _game_is_tool 97 "My Proton Game"' _ "$BASS_REPO_DIR"
  [ "$status" -eq 0 ]
}

@test "bass-game with no profile runs the game unchanged, with NVAPI, frame generation off and Boost on" {
  SteamAppId=570 run "$GAME" fakegame -foo
  [ "$status" -eq 0 ]
  assert_called "fakegame -foo"
  grep -qx 'PROTON_ENABLE_NVAPI=1' "$BASS_ROOT/game-env"
  grep -qx 'DISABLE_LSFGVK=1' "$BASS_ROOT/game-env"
  ! grep -q 'LSFGVK_ENV\|DXVK_NVAPI_DRS\|MANGOHUD_CONFIG' "$BASS_ROOT/game-env" || false
  ! grep -q '^kscreen-doctor\|^mangohud' "$BASS_TEST_LOG" || false
  # Boost is on by default for every game that starts through Bass (1.3)
  # Dota 2 is on the competitive list: scheduler and GPU lock (1.4)
  [ "$(grep -E '^(bass boost|fakegame)' "$BASS_TEST_LOG" | tr '\n' '|')" = "bass boost on --game --sched --gpu-lock|fakegame -foo|bass boost off|" ]
}

@test "frame generation and the DLSS override are never on unless the game's profile says so" {
  "$BASS" game set 570 args=-dx11 mangohud=0
  SteamAppId=570 run "$GAME" fakegame
  grep -qx 'DISABLE_LSFGVK=1' "$BASS_ROOT/game-env"
  ! grep -q 'DXVK_NVAPI_DRS\|PROTON_ENABLE_NGX_UPDATER' "$BASS_ROOT/game-env" || false
  # Bass's own default profiles never turn them on either
  ! grep -qE '^(FRAMEGEN|DLSS)=1' "$BASS_REPO_DIR"/packages/bass-settings/games/*.conf
}

@test "profile: extra args (DX11), MangoHud and ultrawide gamescope wrap the game" {
  run "$BASS" game set 570 args="-dx11 -high" mangohud=1 ultrawide=center
  [ "$status" -eq 0 ]
  SteamAppId=570 run "$GAME" fakegame -novid
  assert_called "gamescope -W 2560 -H 1080 -w 1920 -h 1080 -S fit -f -- mangohud fakegame -novid -dx11 -high"
  "$BASS" game set 570 ultrawide=native mangohud=0
  : >"$BASS_TEST_LOG"
  SteamAppId=570 run "$GAME" fakegame
  assert_called "gamescope -W 2560 -H 1080 -w 2560 -h 1080 -f -- fakegame -dx11 -high"
}

@test "frame generation uses Lossless Scaling's DLL from the Steam library" {
  mkdir -p "$STEAM/steamapps/common/Lossless Scaling"
  : >"$STEAM/steamapps/common/Lossless Scaling/Lossless.dll"
  "$BASS" game set 570 framegen=1 framegen_mult=3
  SteamAppId=570 run "$GAME" fakegame
  grep -qx 'LSFGVK_ENV=1' "$BASS_ROOT/game-env"
  grep -qx 'LSFGVK_MULTIPLIER=3' "$BASS_ROOT/game-env"
  grep -qx 'LSFGVK_DLL_PATH=/home/tester/.local/share/Steam/steamapps/common/Lossless Scaling/Lossless.dll' "$BASS_ROOT/game-env"
  ! grep -q 'DISABLE_LSFGVK' "$BASS_ROOT/game-env"
}

@test "frame generation without Lossless Scaling starts the game without it" {
  "$BASS" game set 570 framegen=1
  SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  grep -qx 'DISABLE_LSFGVK=1' "$BASS_ROOT/game-env"
  [[ "$output" == *"needs Lossless Scaling"* ]]
}

@test "DLSS override sets the dlss-swapper variables" {
  run "$BASS" game set 570 dlss=1
  [[ "$output" == *"anti-cheat"* ]]
  SteamAppId=570 run "$GAME" fakegame
  grep -qx 'PROTON_ENABLE_NGX_UPDATER=1' "$BASS_ROOT/game-env"
  grep -qx 'DXVK_NVAPI_DRS_NGX_DLSS_SR_OVERRIDE=on' "$BASS_ROOT/game-env"
  grep -qx 'DXVK_NVAPI_DRS_NGX_DLSS_SR_OVERRIDE_RENDER_PRESET_SELECTION=render_preset_latest' "$BASS_ROOT/game-env"
}

@test "per-game Boost: on for the game, off when it exits, even when it crashes" {
  SteamAppId=1422450 FAKEGAME_RC=7 run "$GAME" fakegame
  [ "$status" -eq 7 ]
  [ "$(grep -E '^(bass boost|fakegame)' "$BASS_TEST_LOG" | tr '\n' '|')" = "bass boost on --game --sched --gpu-lock|fakegame |bass boost off|" ]
}

@test "per-game Boost leaves Boost on if it was already on" {
  mkdir -p "$BASS_ROOT/run/bass"
  echo on >"$BASS_ROOT/run/bass/boost"
  SteamAppId=1422450 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  ! grep -q '^bass boost' "$BASS_TEST_LOG"
}

@test "per-game Boost is switched off when Steam stops the game" {
  cat >"$BASS_ROOT/bin/slowgame" <<SH
#!/usr/bin/env bash
trap 'echo "slowgame stopped" >>"$BASS_TEST_LOG"; exit 143' TERM
sleep 30 & wait
SH
  chmod +x "$BASS_ROOT/bin/slowgame"
  SteamAppId=1422450 "$GAME" slowgame &
  local pid=$!
  for _ in $(seq 50); do grep -q 'bass boost on' "$BASS_TEST_LOG" && break; sleep 0.1; done
  sleep 0.3
  kill -TERM "$pid"
  wait "$pid" || true
  grep -q 'slowgame stopped' "$BASS_TEST_LOG"
  grep -q '^bass boost off' "$BASS_TEST_LOG"
}

@test "game set validates keys and values; reset returns to defaults" {
  run "$BASS" game set 570 ultrawide=huge
  [ "$status" -eq 2 ]
  run "$BASS" game set 570 'args=-x;rm -rf /'
  [ "$status" -eq 2 ]
  run "$BASS" game set 570 evil=1
  [ "$status" -eq 2 ]
  run "$BASS" game set ../570 boost=1
  [ "$status" -eq 2 ]
  "$BASS" game set 570 boost=1
  run "$BASS" game show 570 --json
  echo "$output" | jq -e '.boost == "1" and .name == "Dota 2"'
  "$BASS" game set 570 boost=0
  run "$BASS" game show 570 --json
  echo "$output" | jq -e '.boost == "0"'
  "$BASS" game reset 570
  run "$BASS" game show 570 --json
  echo "$output" | jq -e '.boost == "1"'
}

@test "1.5 keys: stutter defaults to 0, tuned to empty; bad values refused" {
  run "$BASS" game show 570 --json
  echo "$output" | jq -e '.stutter == "0" and .tuned == ""'
  run "$BASS" game set 570 stutter=2
  [ "$status" -eq 2 ]
  run "$BASS" game set 570 tuned=yesterday
  [ "$status" -eq 2 ]
  "$BASS" game set 570 stutter=1 tuned=2026-12-23
  run "$BASS" game show 570 --json
  echo "$output" | jq -e '.stutter == "1" and .tuned == "2026-12-23"'
}

@test "a profile file is parsed, never run as code" {
  mkdir -p "$BASS_ROOT/home/tester/.config/bass/games"
  printf 'ARGS=$(touch %s/pwned)\nBOOST=0;touch %s/pwned2\nMANGOHUD=1\n' "$BASS_ROOT" "$BASS_ROOT" \
    >"$BASS_ROOT/home/tester/.config/bass/games/570.conf"
  SteamAppId=570 run "$GAME" fakegame
  [ ! -e "$BASS_ROOT/pwned" ] && [ ! -e "$BASS_ROOT/pwned2" ]
  # the bad BOOST line is skipped, so Boost keeps its default (on)
  assert_called "bass boost on --game --sched --gpu-lock"
  assert_called "mangohud fakegame"
}

@test "game add puts bass-game into Steam's launch options, keeping the user's own" {
  run "$BASS" game add 570
  [ "$status" -eq 0 ]
  run "$BASS_STEAM_EDIT" launch-get "$STEAM/userdata/123/config/localconfig.vdf" 570
  [ "$output" = "bass-game %command% -novid" ]
  run "$BASS" game add 1422450
  run "$BASS_STEAM_EDIT" launch-get "$STEAM/userdata/123/config/localconfig.vdf" 1422450
  [ "$output" = "bass-game %command%" ]
  [ -f "$STEAM/userdata/123/config/localconfig.vdf.bass-backup" ]
  run "$BASS" game remove 1422450
  run "$BASS_STEAM_EDIT" launch-get "$STEAM/userdata/123/config/localconfig.vdf" 1422450
  [ "$output" = "" ]
}

@test "game add and proton refuse while Steam runs and leave Steam's files alone" {
  echo steam >"$FX/pgrep.running"
  cp "$STEAM/userdata/123/config/localconfig.vdf" "$BASS_ROOT/before"
  run "$BASS" game add 570
  [ "$status" -eq 1 ]
  [[ "$output" == *"Steam is running"* ]]
  cmp "$BASS_ROOT/before" "$STEAM/userdata/123/config/localconfig.vdf"
  "$BASS" game set 570 proton=GE-Proton11-18
  run "$BASS" game proton 570
  [ "$status" -eq 1 ]
}

@test "game proton sets and clears the per-game compatibility tool" {
  "$BASS" game set 570 proton=GE-Proton11-18
  run "$BASS" game proton 570
  [ "$status" -eq 0 ]
  grep -A3 '"570"' "$STEAM/config/config.vdf" | grep -q '"name"[[:space:]]*"GE-Proton11-18"'
  "$BASS" game set 570 proton=
  run "$BASS" game proton 570
  ! grep -q '"570"' "$STEAM/config/config.vdf"
}

@test "steam edit leaves an unfamiliar file untouched" {
  echo 'not a vdf' >"$BASS_ROOT/x.vdf"
  run "$BASS_STEAM_EDIT" launch-add "$BASS_ROOT/x.vdf" 570
  [ "$status" -eq 3 ]
  [ "$(cat "$BASS_ROOT/x.vdf")" = 'not a vdf' ]
}

@test "stutter report from a MangoHud log" {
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
  echo "$output" | jq -e '.frames == 1000 and .spikes == 10 and .worst_ms == 50 and .low_01_fps == 20 and .avg_fps > 90'
}

@test "report without a log says how to make one (exit 3)" {
  run "$BASS" game report
  [ "$status" -eq 3 ]
  [[ "$output" == *"Shift_L+F2"* ]]
  grep -qx 'output_folder=~/.local/share/bass/mangohud' "$BASS_REPO_DIR/packages/bass-settings/mangohud/MangoHud.conf"
}

@test "game helper scripts pass shellcheck" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/game.sh" "$GAME"
}

@test "game add keeps leading VAR=value launch settings as environment (bass-game goes before %command%)" {
  sed -i 's/"-novid"/"PROTON_LOG=1 %command% -console"/' "$STEAM/userdata/123/config/localconfig.vdf"
  run "$BASS" game add 570
  [ "$status" -eq 0 ]
  run "$BASS_STEAM_EDIT" launch-get "$STEAM/userdata/123/config/localconfig.vdf" 570
  [ "$output" = "PROTON_LOG=1 bass-game %command% -console" ]
  run "$BASS" game add 570
  run "$BASS_STEAM_EDIT" launch-get "$STEAM/userdata/123/config/localconfig.vdf" 570
  [ "$output" = "PROTON_LOG=1 bass-game %command% -console" ]
  run "$BASS" game remove 570
  run "$BASS_STEAM_EDIT" launch-get "$STEAM/userdata/123/config/localconfig.vdf" 570
  [ "$output" = "PROTON_LOG=1 %command% -console" ]
}

@test "steam edit finds Steam's sections whatever their case (valve/Valve, Apps/apps)" {
  sed -i 's/"Valve"/"valve"/; s/"apps"/"Apps"/' "$STEAM/userdata/123/config/localconfig.vdf"
  run "$BASS" game add 570
  [ "$status" -eq 0 ]
  run "$BASS_STEAM_EDIT" launch-get "$STEAM/userdata/123/config/localconfig.vdf" 570
  [ "$output" = "bass-game %command% -novid" ]
}

@test "two Boost games: the first to quit does not switch Boost off under the second" {
  export XDG_RUNTIME_DIR=/run/user/1000
  cat >"$BASS_ROOT/bin/waitgame" <<SH
#!/usr/bin/env bash
while [ ! -e "$BASS_ROOT/stop-\$1" ]; do sleep 0.1; done
SH
  chmod +x "$BASS_ROOT/bin/waitgame"
  # the bass stub does not keep state: make "boost on" visible to bass_boost_is_on
  mkdir -p "$FX"; printf '#!/usr/bin/env bash\nprintf "bass %%s\\n" "$*" >>"%s"\nmkdir -p "%s/run/bass"\n[ "$2" = on ] && echo on >"%s/run/bass/boost"\n[ "$2" = off ] && rm -f "%s/run/bass/boost"\nexit 0\n' \
    "$BASS_TEST_LOG" "$BASS_ROOT" "$BASS_ROOT" "$BASS_ROOT" >"$BASS_ROOT/bin/bass"
  chmod +x "$BASS_ROOT/bin/bass"
  SteamAppId=1422450 "$GAME" waitgame a & local p1=$!
  for _ in $(seq 50); do [ -e "$BASS_ROOT/run/bass/boost" ] && break; sleep 0.1; done
  SteamAppId=1422450 "$GAME" waitgame b & local p2=$!
  sleep 0.5
  touch "$BASS_ROOT/stop-a"; wait "$p1"
  ! grep -q 'bass boost off' "$BASS_TEST_LOG" || false
  touch "$BASS_ROOT/stop-b"; wait "$p2"
  [ "$(grep -c 'bass boost on' "$BASS_TEST_LOG")" -eq 1 ]
  [ "$(grep -c 'bass boost off' "$BASS_TEST_LOG")" -eq 1 ]
}

@test "a watcher outside Steam turns Boost off if bass-game itself is killed" {
  export XDG_RUNTIME_DIR=/run/user/1000
  mkdir -p "$BASS_ROOT/run/user/1000/bass/game-boost"
  : >"$BASS_ROOT/run/user/1000/bass/game-boost.owned"
  sleep 30 & local dead=$!
  : >"$BASS_ROOT/run/user/1000/bass/game-boost/$dead"
  kill "$dead"; wait "$dead" 2>/dev/null || true
  run "$GAME" --watch "$dead"
  [ "$status" -eq 0 ]
  assert_called "bass boost off"
  [ ! -e "$BASS_ROOT/run/user/1000/bass/game-boost.owned" ]
  # and the wrapper starts that watcher with systemd-run
  SteamAppId=1422450 run "$GAME" fakegame
  grep -q '^systemd-run --user --quiet --collect --unit=bass-game-boost-[0-9]* /usr/bin/bass-game --watch [0-9]*$' "$BASS_TEST_LOG"
}

@test "bass-game VAR=1 %command% takes the setting as environment" {
  SteamAppId=570 run "$GAME" PROTON_LOG=1 fakegame -x
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  grep -qx 'PROTON_LOG=1' "$BASS_ROOT/game-env"
}

@test "game add also applies the profile's Proton version" {
  "$BASS" game set 570 proton=GE-Proton11-18
  run "$BASS" game add 570
  [ "$status" -eq 0 ]
  grep -A3 '"570"' "$STEAM/config/config.vdf" | grep -q '"name"[[:space:]]*"GE-Proton11-18"'
}

@test "FPS cap auto: game screen refresh minus 3 via MangoHud's limiter, overlay stays hidden" {
  "$BASS" game set 570 fps_cap=auto
  export BASS_DISPLAY_HELPER="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-display"
  KSCREEN_JSON="$BASS_REPO_DIR/tests/stubs/fixtures/kscreen-good.json" SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  assert_called "mangohud fakegame"
  grep -qx 'MANGOHUD_CONFIG=no_display,fps_limit=197' "$BASS_ROOT/game-env"
}

@test "FPS cap with the overlay on keeps the MangoHud config file and wraps once" {
  "$BASS" game set 570 fps_cap=auto mangohud=1
  export BASS_DISPLAY_HELPER="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-display"
  KSCREEN_JSON="$BASS_REPO_DIR/tests/stubs/fixtures/kscreen-hdmi-novrr.json" SteamAppId=570 run "$GAME" fakegame
  assert_called "mangohud fakegame"
  grep -qx 'MANGOHUD_CONFIG=read_cfg,fps_limit=177' "$BASS_ROOT/game-env"
  [ "$(grep -c '^mangohud' "$BASS_TEST_LOG")" -eq 1 ]
}

@test "FPS cap: a fixed number needs no screen check; the user's own MangoHud settings are kept" {
  "$BASS" game set 570 fps_cap=141 mangohud=1
  SteamAppId=570 run "$GAME" MANGOHUD_CONFIG=position=top-right fakegame
  grep -qx 'MANGOHUD_CONFIG=position=top-right,fps_limit=141' "$BASS_ROOT/game-env"
  ! grep -q '^kscreen-doctor' "$BASS_TEST_LOG"
}

@test "FPS cap auto without readable screens starts the game uncapped" {
  "$BASS" game set 570 fps_cap=auto
  echo "1 -j" >"$FX/kscreen-doctor.rc"
  export BASS_DISPLAY_HELPER="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-display"
  SteamAppId=570 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  ! grep -q 'MANGOHUD_CONFIG' "$BASS_ROOT/game-env" || false
  [[ "$output" == *"FPS cap"* ]]
}

@test "FPS cap values are checked; Deadlock's Bass default is auto" {
  for v in 10 1001 abc 60fps ''; do
    run "$BASS" game set 570 fps_cap="$v"
    [ "$status" -eq 2 ]
  done
  for v in off auto 30 141 1000; do
    run "$BASS" game set 570 fps_cap="$v"
    [ "$status" -eq 0 ]
  done
  run "$BASS" game show 1422450 --json
  echo "$output" | jq -e '.fps_cap == "auto"'
  run "$BASS" game show 570 --json
  echo "$output" | jq -e '.fps_cap == "1000"'
  "$BASS" game reset 570
  run "$BASS" game show 570 --json
  echo "$output" | jq -e '.fps_cap == "off"'
}

# ---- 1.3: per-game sound, automatic Boost, add --all ---------------------------

# hear_on: hear-better on with the 1.3 game sinks live (pactl lists them).
hear_on() {
  mkdir -p "$BASS_ROOT/home/tester/.config/pipewire/pipewire.conf.d"
  : >"$BASS_ROOT/home/tester/.config/pipewire/pipewire.conf.d/60-bass-hear.conf"
  sinks_live bass_hear_game bass_hear_game_comp bass_hear_game_stereo bass_hear_chat
}
sinks_live() {
  local n i=50
  : >"$FX/pactl"
  for n in "$@"; do printf '%s\t%s\tPipeWire\tfloat32le 2ch 48000Hz\tSUSPENDED\n' $((i++)) "$n" >>"$FX/pactl"; done
}
add_game() {
  printf '"AppState"\n{\n\t"appid"\t\t"%s"\n\t"name"\t\t"%s"\n}\n' "$1" "$2" >"$STEAM/steamapps/appmanifest_$1.acf"
}
launch_of() { "$BASS_STEAM_EDIT" launch-get "$STEAM/userdata/123/config/localconfig.vdf" "$1"; }
# wait_called "<line>": for calls made in the background; poll briefly.
wait_called() {
  local i
  for i in $(seq 1 40); do
    grep -qxF -- "$1" "$BASS_TEST_LOG" && return 0
    sleep 0.05
  done
  assert_called "$1"
}

@test "new profile keys default to 7.1 on, sound auto, Boost on" {
  run "$BASS" game show 292030 --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.surround == "1" and .sound == "auto" and .boost == "1"'
  # Bass's own Deadlock default says nothing about sound: the defaults hold
  run "$BASS" game show 1422450 --json
  echo "$output" | jq -e '.surround == "1" and .sound == "auto" and .boost == "1"'
}

@test "surround and sound values are checked" {
  for kv in surround=2 surround=on surround= sound=loud sound=Competitive sound=; do
    run "$BASS" game set 570 "$kv"
    [ "$status" -eq 2 ]
  done
  for kv in surround=0 surround=1 sound=auto sound=competitive sound=full; do
    run "$BASS" game set 570 "$kv"
    [ "$status" -eq 0 ]
  done
  run "$BASS" game show 570 --json
  echo "$output" | jq -e '.surround == "1" and .sound == "full"'
  # a bad value in a profile file is skipped: the default holds
  printf 'SURROUND=yes\nSOUND=loud\n' >"$BASS_ROOT/home/tester/.config/bass/games/570.conf"
  run "$BASS" game show 570 --json
  echo "$output" | jq -e '.surround == "1" and .sound == "auto"'
}

@test "the competitive list decides auto: bass_game_is_competitive" {
  run bash -c 'source "$1/packages/bass-cli/lib/common.sh"; source "$1/packages/bass-cli/lib/game.sh"
    bass_game_is_competitive 730 && bass_game_is_competitive 570 && bass_game_is_competitive 1422450 &&
    ! bass_game_is_competitive 292030 && ! bass_game_is_competitive 73 && ! bass_game_is_competitive 7300 &&
    ! bass_game_is_competitive "" && ! bass_game_is_competitive "730 # x"' _ "$BASS_REPO_DIR"
  [ "$status" -eq 0 ]
  rm "$BASS_ROOT/usr/share/bass/games/competitive.list"
  run bash -c 'source "$1/packages/bass-cli/lib/common.sh"; source "$1/packages/bass-cli/lib/game.sh"
    bass_game_is_competitive 730' _ "$BASS_REPO_DIR"
  [ "$status" -eq 1 ]
}

@test "game sound prints the routing decision: none while hear-better is off" {
  run "$BASS" game sound 730
  [ "$status" -eq 0 ]
  [ "$output" = none ]
  hear_on
  run "$BASS" game sound 730
  [ "$output" = comp ]
  run "$BASS" game sound 292030
  [ "$output" = surround ]
  "$BASS" game set 292030 surround=0
  run "$BASS" game sound 292030
  [ "$output" = stereo ]
  "$BASS" game set 730 sound=full
  run "$BASS" game sound 730
  [ "$output" = surround ]
  "$BASS" game set 292030 surround=1 sound=competitive
  run "$BASS" game sound 292030
  [ "$output" = comp ]
  # 7.1 off wins over competitive tuning (the stereo sink has no tuning)
  "$BASS" game set 730 sound=competitive surround=0
  run "$BASS" game sound 730
  [ "$output" = stereo ]
  run "$BASS" game sound ../730
  [ "$status" -eq 2 ]
}

@test "hear-better on: a competitive game (CS2) goes to the competitive sink" {
  hear_on
  SteamAppId=730 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  grep -qx 'PULSE_PROP=bass.game.sound=comp' "$BASS_ROOT/game-env"
  grep -qx 'PULSE_SINK=bass_hear_game_comp' "$BASS_ROOT/game-env"
}

@test "hear-better on: a game not on the list gets the full 7.1" {
  hear_on
  SteamAppId=292030 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  grep -qx 'PULSE_PROP=bass.game.sound=surround' "$BASS_ROOT/game-env"
  grep -qx 'PULSE_SINK=bass_hear_game' "$BASS_ROOT/game-env"
}

@test "hear-better on: SURROUND=0 plays stereo, SOUND=full on CS2 plays the full 7.1" {
  hear_on
  "$BASS" game set 292030 surround=0
  SteamAppId=292030 run "$GAME" fakegame
  grep -qx 'PULSE_PROP=bass.game.sound=stereo' "$BASS_ROOT/game-env"
  grep -qx 'PULSE_SINK=bass_hear_game_stereo' "$BASS_ROOT/game-env"
  "$BASS" game set 730 sound=full
  SteamAppId=730 run "$GAME" fakegame
  grep -qx 'PULSE_PROP=bass.game.sound=surround' "$BASS_ROOT/game-env"
  grep -qx 'PULSE_SINK=bass_hear_game' "$BASS_ROOT/game-env"
}

@test "hear-better off: no routing variables, and one notice per boot" {
  export XDG_RUNTIME_DIR=/run/user/1000
  SteamAppId=730 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  if grep -q '^PULSE_' "$BASS_ROOT/game-env"; then cat "$BASS_ROOT/game-env" >&2; return 1; fi
  wait_called "notify-send --app-name=Bass --icon=bass-hear Bass 7.1 isn't set up yet: Control Center > Sound > Set up 7.1"
  # a second game in the same boot: no second notice
  SteamAppId=292030 run "$GAME" fakegame
  sleep 0.3
  [ "$(grep -c '^notify-send' "$BASS_TEST_LOG")" -eq 1 ]
  # next boot: one notice again
  echo 22222222-bbbb >"$BASS_ROOT/proc/sys/kernel/random/boot_id"
  SteamAppId=292030 run "$GAME" fakegame
  for _ in $(seq 40); do [ "$(grep -c '^notify-send' "$BASS_TEST_LOG")" -eq 2 ] && break; sleep 0.05; done
  [ "$(grep -c '^notify-send' "$BASS_TEST_LOG")" -eq 2 ]
}

@test "the hear-better notice never stops a game (no boot id, failing notify-send)" {
  rm "$BASS_ROOT/proc/sys/kernel/random/boot_id"
  echo "1 *" >"$FX/notify-send.rc"
  SteamAppId=730 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
}

@test "game list --json says which games start through Bass" {
  run "$BASS" game list --json
  echo "$output" | jq -e '[.games[] | {appid, through_bass}] | sort_by(.appid) == [{"appid":"1422450","through_bass":false},{"appid":"570","through_bass":false}]'
  "$BASS" game add 570
  run "$BASS" game list --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '[.games[] | {appid, through_bass}] | sort_by(.appid) == [{"appid":"1422450","through_bass":false},{"appid":"570","through_bass":true}]'
}

@test "game add --all puts every installed game through Bass, skips Steam tools, keeps launch options" {
  add_game 292030 "The Witcher 3: Wild Hunt"
  add_game 1493710 "Proton Experimental"
  add_game 1628350 "Steam Linux Runtime 3.0 (sniper)"
  add_game 2348590 "Proton 9.0"
  add_game 228980 "Steamworks Common Redistributables"
  run "$BASS" game add --all
  [ "$status" -eq 0 ]
  [ "$(launch_of 570)" = "bass-game %command% -novid" ]
  [ "$(launch_of 1422450)" = "bass-game %command%" ]
  [ "$(launch_of 292030)" = "bass-game %command%" ]
  for t in 1493710 1628350 2348590 228980; do
    [ "$(launch_of "$t")" = "" ] || { echo "tool $t was given the launch option" >&2; return 1; }
  done
  [[ "$output" == *"3 games"* ]]
  run "$BASS" game list --json
  echo "$output" | jq -e '[.games[].through_bass] | all'
}

@test "game add --all is idempotent and leaves the file alone the second time" {
  "$BASS" game add 570
  run "$BASS" game add --all
  [ "$status" -eq 0 ]
  [[ "$output" == *"1 game "* ]]
  [ "$(launch_of 570)" = "bass-game %command% -novid" ]
  cp "$STEAM/userdata/123/config/localconfig.vdf" "$BASS_ROOT/before"
  run "$BASS" game add --all
  [ "$status" -eq 0 ]
  [[ "$output" == *"already"* ]]
  cmp "$BASS_ROOT/before" "$STEAM/userdata/123/config/localconfig.vdf"
}

@test "game add --all refuses while Steam runs and changes nothing" {
  echo steam >"$FX/pgrep.running"
  cp "$STEAM/userdata/123/config/localconfig.vdf" "$BASS_ROOT/before"
  run "$BASS" game add --all
  [ "$status" -eq 4 ]
  [[ "$output" == *"Steam is running"* ]]
  cmp "$BASS_ROOT/before" "$STEAM/userdata/123/config/localconfig.vdf"
}

@test "game add --all exit codes: 3 Steam not set up, 4 Steam running, 1 a file that cannot be changed" {
  # 1: the backup cannot be written (Steam is closed): nothing changed
  printf '#!/usr/bin/env bash\ncase "$*" in *bass-backup-addall*) exit 1;; esac\nexec /usr/bin/cp "$@"\n' >"$BASS_ROOT/bin/cp"
  chmod +x "$BASS_ROOT/bin/cp"
  run "$BASS" game add --all
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not back up"* ]]
  rm "$BASS_ROOT/bin/cp"
  # 3: no Steam at all
  mv "$STEAM/steamapps" "$STEAM/steamapps.gone"
  run "$BASS" game add --all
  [ "$status" -eq 3 ]
  [[ "$output" == *"not set up"* ]]
}

@test "game add --all covers every Steam user and applies a profile's Proton version" {
  mkdir -p "$STEAM/userdata/456/config"
  cp "$STEAM/userdata/123/config/localconfig.vdf" "$STEAM/userdata/456/config/localconfig.vdf"
  "$BASS" game set 570 proton=GE-Proton11-18
  run "$BASS" game add --all
  [ "$status" -eq 0 ]
  for u in 123 456; do
    [ "$("$BASS_STEAM_EDIT" launch-get "$STEAM/userdata/$u/config/localconfig.vdf" 1422450)" = "bass-game %command%" ]
  done
  grep -A3 '"570"' "$STEAM/config/config.vdf" | grep -q '"name"[[:space:]]*"GE-Proton11-18"'
}

@test "steam edit launch-bass lists the apps that start through Bass" {
  run "$BASS_STEAM_EDIT" launch-bass "$STEAM/userdata/123/config/localconfig.vdf"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
  "$BASS" game add 570
  "$BASS" game add 1422450
  run "$BASS_STEAM_EDIT" launch-bass "$STEAM/userdata/123/config/localconfig.vdf"
  [ "$(sort <<<"$output" | tr '\n' ' ')" = "1422450 570 " ]
  echo 'not a vdf' >"$BASS_ROOT/x.vdf"
  run "$BASS_STEAM_EDIT" launch-bass "$BASS_ROOT/x.vdf"
  [ "$status" -eq 3 ]
}

@test "GAME_PROMPT in bass.conf: on by default, bass game prompt on|off" {
  run "$BASS" game prompt
  [ "$status" -eq 0 ]
  [ "$output" = on ]
  run bash -c 'source "$1/packages/bass-cli/lib/common.sh"; source "$1/packages/bass-cli/lib/game.sh"; bass_game_prompt_on' _ "$BASS_REPO_DIR"
  [ "$status" -eq 0 ]
  run "$BASS" game prompt off
  [ "$status" -eq 0 ]
  grep -qx 'GAME_PROMPT=off' "$BASS_ROOT/home/tester/.config/bass/bass.conf"
  run bash -c 'source "$1/packages/bass-cli/lib/common.sh"; source "$1/packages/bass-cli/lib/game.sh"; bass_game_prompt_on' _ "$BASS_REPO_DIR"
  [ "$status" -eq 1 ]
  run "$BASS" game prompt maybe
  [ "$status" -eq 2 ]
  run "$BASS" game prompt on
  [ "$("$BASS" game prompt)" = on ]
}

# ---- fix round 1 ------------------------------------------------------------------

@test "a launch option that already runs bass-game with settings is never wrapped twice" {
  sed -i 's/"-novid"/"bass-game PROTON_LOG=1 %command%"/' "$STEAM/userdata/123/config/localconfig.vdf"
  run "$BASS" game add 570
  [ "$status" -eq 0 ]
  [ "$(launch_of 570)" = "bass-game PROTON_LOG=1 %command%" ]
  run "$BASS" game list --json
  echo "$output" | jq -e '.games[] | select(.appid == "570") | .through_bass == true'
  run "$BASS" game add --all
  [ "$status" -eq 0 ]
  [ "$(launch_of 570)" = "bass-game PROTON_LOG=1 %command%" ]
  [ "$(launch_of 1422450)" = "bass-game %command%" ]
  [[ "$output" == *"1 game "* ]]
  # a full path counts too; a word that only contains bass-game does not
  sed -i 's|"bass-game PROTON_LOG=1 %command%"|"/usr/bin/bass-game %command% -x"|' "$STEAM/userdata/123/config/localconfig.vdf"
  run "$BASS" game add 570
  [ "$(launch_of 570)" = "/usr/bin/bass-game %command% -x" ]
  run "$BASS_STEAM_EDIT" launch-bass "$STEAM/userdata/123/config/localconfig.vdf"
  [ "$(sort <<<"$output" | tr '\n' ' ')" = "1422450 570 " ]
  # remove takes any form out again
  run "$BASS" game remove 570
  [ "$(launch_of 570)" = "%command% -x" ]
  sed -i 's|"%command% -x"|"bass-game PROTON_LOG=1 %command%"|' "$STEAM/userdata/123/config/localconfig.vdf"
  run "$BASS" game remove 570
  [ "$(launch_of 570)" = "PROTON_LOG=1 %command%" ]
  sed -i 's|"PROTON_LOG=1 %command%"|"not-bass-game %command%"|' "$STEAM/userdata/123/config/localconfig.vdf"
  run "$BASS" game add 570
  [ "$(launch_of 570)" = "not-bass-game bass-game %command%" ]
}

@test "1.3 game sinks not live yet (1.2 sound still running): bass-game routes like 1.2, no property" {
  hear_on
  sinks_live bass_hear_game bass_hear_chat
  SteamAppId=730 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  grep -qx 'PULSE_SINK=bass_hear_game' "$BASS_ROOT/game-env"
  ! grep -q '^PULSE_PROP=' "$BASS_ROOT/game-env" || false
  assert_called "pactl list short sinks"
  # no sound server answering: the same
  echo '1 *' >"$FX/pactl.rc"
  SteamAppId=730 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  grep -qx 'PULSE_SINK=bass_hear_game' "$BASS_ROOT/game-env"
  ! grep -q '^PULSE_PROP=' "$BASS_ROOT/game-env" || false
}

@test "bass-game updates 1.2 hear-better drop-ins before routing, without restarting sound" {
  hear_on
  install -Dm644 /dev/null "$BASS_ROOT/usr/share/libmysofa/MIT_KEMAR_normal_pinna.sofa"
  pw="$BASS_ROOT/home/tester/.config/pipewire/pipewire.conf.d/60-bass-hear.conf"
  printf '# 1.2\n{ type = sofa label = spatializer name = spFL }\n' >"$pw"
  sinks_live bass_hear_game bass_hear_chat
  SteamAppId=730 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  grep -q bass_hear_game_comp "$pw"
  grep -q 'bass.game.sound = "comp"' "$BASS_ROOT/home/tester/.config/pipewire/pipewire-pulse.conf.d/60-bass-hear.conf"
  ! grep -q '^systemctl.*restart' "$BASS_TEST_LOG" || false
  grep -qx 'PULSE_SINK=bass_hear_game' "$BASS_ROOT/game-env"
}

@test "a failing hear-better update never stops the game" {
  hear_on
  install -Dm644 /dev/null "$BASS_ROOT/usr/share/libmysofa/MIT_KEMAR_normal_pinna.sofa"
  printf '# 1.2\n{ type = sofa label = spatializer name = spFL }\n' \
    >"$BASS_ROOT/home/tester/.config/pipewire/pipewire.conf.d/60-bass-hear.conf"
  : >"$BASS_ROOT/home/tester/.config/pipewire/pipewire-pulse.conf.d"   # a file: mkdir fails
  SteamAppId=730 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  grep -q '^fakegame' "$BASS_TEST_LOG"
  grep -qx 'PULSE_SINK=bass_hear_game_comp' "$BASS_ROOT/game-env"
}

@test "hear-better routing keeps a PULSE_PROP the launch option already set" {
  hear_on
  SteamAppId=730 run "$GAME" PULSE_PROP=media.role=game fakegame
  [ "$status" -eq 0 ]
  grep -qx 'PULSE_PROP=media.role=game bass.game.sound=comp' "$BASS_ROOT/game-env"
}

@test "game add --all keeps a copy of each Steam user's file from before the run" {
  cp "$STEAM/userdata/123/config/localconfig.vdf" "$BASS_ROOT/before"
  run "$BASS" game add --all
  [ "$status" -eq 0 ]
  cmp "$BASS_ROOT/before" "$STEAM/userdata/123/config/localconfig.vdf.bass-backup-addall"
  # each run refreshes it
  "$BASS" game remove 570
  cp "$STEAM/userdata/123/config/localconfig.vdf" "$BASS_ROOT/before2"
  run "$BASS" game add --all
  cmp "$BASS_ROOT/before2" "$STEAM/userdata/123/config/localconfig.vdf.bass-backup-addall"
}

pre13_profile() { # a profile as 1.2's `bass game set` wrote it: every key, BOOST=0 by default
  mkdir -p "$BASS_ROOT/home/tester/.config/bass/games"
  printf '# Bass game profile\nNAME=%s\nARGS=\nULTRAWIDE=off\nMANGOHUD=1\nBOOST=0\nFRAMEGEN=0\nFRAMEGEN_MULT=2\nDLSS=0\nFPS_CAP=off\nPROTON=\n' "$2" \
    >"$BASS_ROOT/home/tester/.config/bass/games/$1.conf"
}

@test "1.3 migration: profiles written before 1.3 get Boost on, once" {
  pre13_profile 570 "Dota 2"
  pre13_profile 292030 "The Witcher 3"
  run "$BASS" game show 570 --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.boost == "1" and .mangohud == "1"'
  grep -qx 'BOOST=1' "$BASS_ROOT/home/tester/.config/bass/games/292030.conf"
  grep -qx 'MANGOHUD=1' "$BASS_ROOT/home/tester/.config/bass/games/292030.conf"
  [ -f "$BASS_ROOT/home/tester/.local/state/bass/game-boost-migrated" ]
  # Bass's own defaults are not the owner's profiles: untouched
  cmp "$BASS_REPO_DIR/packages/bass-settings/games/1422450.conf" "$BASS_ROOT/usr/share/bass/games/1422450.conf"
  # a choice made after the migration stays
  "$BASS" game set 570 boost=0
  run "$BASS" game show 570 --json
  echo "$output" | jq -e '.boost == "0"'
  SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  if grep -q '^bass boost' "$BASS_TEST_LOG"; then cat "$BASS_TEST_LOG" >&2; return 1; fi
}

@test "1.3 migration also runs from bass-game, before the game reads its profile" {
  pre13_profile 570 "Dota 2"
  SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  assert_called "bass boost on --game --sched --gpu-lock"
  [ -f "$BASS_ROOT/home/tester/.local/state/bass/game-boost-migrated" ]
}

@test "1.3 migration: the first command of 1.3 may itself set Boost off" {
  pre13_profile 570 "Dota 2"
  "$BASS" game set 570 boost=0
  run "$BASS" game show 570 --json
  echo "$output" | jq -e '.boost == "0"'
}

# ---- 1.3: the game-start window --------------------------------------------------

# fake_window '<bash body>': a stand-in for /usr/bin/bass-game-start that logs
# its call and whether Steam's libraries reached it, then runs the body.
fake_window() {
  cat >"$BASS_GAME_START" <<SH
#!/usr/bin/env bash
printf 'bass-game-start %s preload=%s libpath=%s\n' "\$*" "\${LD_PRELOAD-unset}" "\${LD_LIBRARY_PATH-unset}" >>"$BASS_TEST_LOG"
$1
SH
  chmod +x "$BASS_GAME_START"
}
user_profile() { [ -f "$BASS_ROOT/home/tester/.config/bass/games/$1.conf" ]; }

@test "game show --json says whether the game is on the competitive list" {
  run "$BASS" game show 1422450 --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.competitive == true and .name == "Deadlock"'
  run "$BASS" game show 292030 --json
  echo "$output" | jq -e '.competitive == false'
}

@test "the game-start window opens on a game's first start through Bass, without Steam's libraries, before the game and its sound" {
  export XDG_RUNTIME_DIR=/run/user/1000
  BR="$BASS_REPO_DIR/packages/bass-branding"
  install -Dm644 "$BR/sounds/Bass/stereo/bass-game-start.oga" "$BASS_ROOT/usr/share/sounds/Bass/stereo/bass-game-start.oga"
  fake_window 'exit 0'
  LD_PRELOAD=/steam/overlay.so LD_LIBRARY_PATH=/steam/runtime SteamAppId=570 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "bass-game-start 570 preload=unset libpath=unset"
  wait_called "pw-play $BASS_ROOT/usr/share/sounds/Bass/stereo/bass-game-start.oga"
  order="$(grep -E '^(bass-game-start|pw-play|bass boost on|fakegame)' "$BASS_TEST_LOG" | cut -d' ' -f1 | tr '\n' ' ')"
  [[ "$order" == "bass-game-start "* ]] || { echo "$order" >&2; return 1; }
  assert_called "fakegame -x"
  # Bass's own default profile is not the owner's: the window opens for it too
  : >"$BASS_TEST_LOG"
  SteamAppId=1422450 run "$GAME" fakegame
  assert_called "bass-game-start 1422450 preload=unset libpath=unset"
}

@test "no game-start window with a profile of the owner's, with GAME_PROMPT=off or without an app id" {
  fake_window 'exit 0'
  "$BASS" game set 570 mangohud=0
  SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  "$BASS" game prompt off
  SteamAppId=292030 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  "$BASS" game prompt on
  run "$GAME" fakegame
  [ "$status" -eq 0 ]
  SteamAppId=../1 run "$GAME" fakegame
  if grep -q '^bass-game-start' "$BASS_TEST_LOG"; then cat "$BASS_TEST_LOG" >&2; return 1; fi
  [ "$(grep -c '^fakegame' "$BASS_TEST_LOG")" -eq 4 ]
}

@test "the window's choices (KEY=VALUE on stdout) apply to this launch only" {
  hear_on
  fake_window 'printf "SURROUND=0\nSOUND=full\nMANGOHUD=1\nFPS_CAP=141\n"'
  SteamAppId=730 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "mangohud fakegame -x"
  grep -qx 'PULSE_SINK=bass_hear_game_stereo' "$BASS_ROOT/game-env"
  grep -qx 'MANGOHUD_CONFIG=read_cfg,fps_limit=141' "$BASS_ROOT/game-env"
  fake_window 'printf "SURROUND=1\nSOUND=full\nULTRAWIDE=center\n"'
  SteamAppId=730 run "$GAME" fakegame -y
  assert_called "gamescope -W 2560 -H 1080 -w 1920 -h 1080 -S fit -f -- fakegame -y"
  ! user_profile 730 || false
  # nothing remembered: the next start asks again; without the window, the defaults
  fake_window 'exit 0'
  : >"$BASS_TEST_LOG"
  SteamAppId=730 run "$GAME" fakegame -z
  assert_called "bass-game-start 730 preload=unset libpath=unset"
  grep -qx 'PULSE_SINK=bass_hear_game_comp' "$BASS_ROOT/game-env"
  assert_called "fakegame -z"
}

@test "Remember: the window writes the profile with bass game set and this very launch reads it" {
  fake_window "\"$BASS\" game set 570 mangohud=1 ultrawide=native >/dev/null"
  SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  assert_called "gamescope -W 2560 -H 1080 -w 2560 -h 1080 -f -- mangohud fakegame"
  user_profile 570
  # the window never shows again for that game
  : >"$BASS_TEST_LOG"
  SteamAppId=570 run "$GAME" fakegame
  ! grep -q '^bass-game-start' "$BASS_TEST_LOG"
}

@test "the window cannot turn on frame generation for a competitive game, nor anything it does not show" {
  fake_window 'printf "FRAMEGEN=1\nDLSS=1\nARGS=-evil\nBOOST=0\nULTRAWIDE=huge\nFPS_CAP=5\nNAME=x\nrm -rf /\n MANGOHUD=1\n"'
  SteamAppId=730 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  grep -qx 'DISABLE_LSFGVK=1' "$BASS_ROOT/game-env"
  ! grep -q 'DXVK_NVAPI_DRS\|MANGOHUD_CONFIG' "$BASS_ROOT/game-env" || false
  ! grep -q '^gamescope\|^mangohud' "$BASS_TEST_LOG" || false
  assert_called "bass boost on --game --sched --gpu-lock"
}

@test "frame generation from the window only counts when the saved profile turns it on" {
  mkdir -p "$STEAM/steamapps/common/Lossless Scaling"
  : >"$STEAM/steamapps/common/Lossless Scaling/Lossless.dll"
  # a this-launch-only FRAMEGEN=1 (nothing saved): ignored, even off the competitive list
  fake_window 'printf "FRAMEGEN=1\nMANGOHUD=1\n"'
  SteamAppId=292030 run "$GAME" fakegame -a
  [ "$status" -eq 0 ]
  assert_called "mangohud fakegame -a"
  grep -qx 'DISABLE_LSFGVK=1' "$BASS_ROOT/game-env"
  ! grep -q '^LSFGVK_' "$BASS_ROOT/game-env" || false
  ! user_profile 292030 || false
  # Remember saved it: the saved profile backs it, so it applies to this launch
  fake_window "\"$BASS\" game set 292030 framegen=1 >/dev/null 2>&1; printf 'FRAMEGEN=1\n'"
  SteamAppId=292030 run "$GAME" fakegame -b
  [ "$status" -eq 0 ]
  grep -qx 'LSFGVK_ENV=1' "$BASS_ROOT/game-env"
  # and the window may always turn it off for a launch
  "$BASS" game reset 292030
  install -Dm644 /dev/stdin "$BASS_ROOT/usr/share/bass/games/292030.conf" <<<'FRAMEGEN=1'
  fake_window 'printf "FRAMEGEN=0\n"'
  SteamAppId=292030 run "$GAME" fakegame -c
  grep -qx 'DISABLE_LSFGVK=1' "$BASS_ROOT/game-env"
}

@test "a failing, crashing or missing window starts the game with the profile defaults" {
  hear_on
  fake_window 'printf "MANGOHUD=1\nSURROUND=0\n"; exit 1'
  SteamAppId=730 run "$GAME" fakegame -a
  [ "$status" -eq 0 ]
  assert_called "fakegame -a"
  grep -qx 'PULSE_SINK=bass_hear_game_comp' "$BASS_ROOT/game-env"
  ! grep -q '^mangohud' "$BASS_TEST_LOG" || false
  fake_window 'printf "MANGOHUD=1\n"; kill -SEGV $$'
  SteamAppId=730 run "$GAME" fakegame -b
  [ "$status" -eq 0 ]
  assert_called "fakegame -b"
  ! grep -q '^mangohud' "$BASS_TEST_LOG" || false
  rm "$BASS_GAME_START"
  SteamAppId=730 run "$GAME" fakegame -c
  [ "$status" -eq 0 ]
  assert_called "fakegame -c"
  echo 'not a program' >"$BASS_GAME_START"
  SteamAppId=730 run "$GAME" fakegame -d
  [ "$status" -eq 0 ]
  assert_called "fakegame -d"
}

@test "a hung window can never keep the game from starting (hard outer timeout)" {
  export BASS_GAME_START_TIMEOUT=1
  # ignores SIGTERM, and leaves a child holding its stdout open
  fake_window "sleep 30 2>/dev/null & echo \$! >\"$BASS_ROOT/child\"; trap '' TERM; echo MANGOHUD=1; while :; do sleep 0.1; done"
  start=$SECONDS
  SteamAppId=730 run "$GAME" fakegame -x
  took=$((SECONDS - start))
  kill "$(cat "$BASS_ROOT/child")" 2>/dev/null || true
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  ! grep -q '^mangohud' "$BASS_TEST_LOG" || false
  [ "$took" -le 9 ] || { echo "took $took s" >&2; return 1; }
}

@test "bass boost on and off run without Steam's LD_PRELOAD / LD_LIBRARY_PATH" {
  printf '#!/usr/bin/env bash\nprintf "bass %%s preload=%%s libpath=%%s\\n" "$*" "${LD_PRELOAD-unset}" "${LD_LIBRARY_PATH-unset}" >>"%s"\nmkdir -p "%s/run/bass"\n[ "$2" = on ] && echo on >"%s/run/bass/boost"\n[ "$2" = off ] && rm -f "%s/run/bass/boost"\nexit 0\n' \
    "$BASS_TEST_LOG" "$BASS_ROOT" "$BASS_ROOT" "$BASS_ROOT" >"$BASS_ROOT/bin/bass"
  chmod +x "$BASS_ROOT/bin/bass"
  LD_PRELOAD=/steam/overlay.so LD_LIBRARY_PATH=/steam/runtime SteamAppId=570 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  grep -qx 'bass boost on --game --sched --gpu-lock preload=unset libpath=unset' "$BASS_TEST_LOG"
  grep -qx 'bass boost off preload=unset libpath=unset' "$BASS_TEST_LOG"
}

@test "bass-game runs the window under a 120 s outer timeout by default" {
  grep -q 'BASS_GAME_START_TIMEOUT:-120}' "$GAME"
  grep -q 'env -u LD_PRELOAD -u LD_LIBRARY_PATH' "$GAME"
}

@test "the bass-game-start command ships with the Control Center and runs bass_cc.gamestart" {
  CC="$BASS_REPO_DIR/packages/bass-controlcenter"
  # isolated (python -I): the window never imports from the game's environment or folder
  [ "$(head -n1 "$CC/bass-game-start")" = "#!/usr/bin/python3 -I" ]
  grep -q 'install -Dm755 "$src/bass-game-start" "$pkgdir/usr/bin/bass-game-start"' "$CC/PKGBUILD"
  grep -q '"$pkgdir/usr/share/applications/org.bass.gamestart.desktop"' "$CC/PKGBUILD"
  grep -qx 'Icon=bass-game' "$CC/org.bass.gamestart.desktop"
  grep -qx 'NoDisplay=true' "$CC/org.bass.gamestart.desktop"
  [ -x "$CC/bass-game-start" ]
  # bad arguments: exit 2 at once, no window (bass-game then plays with the defaults)
  run env PYTHONPATH="$CC/pysrc" QT_QPA_PLATFORM=offscreen python3 "$CC/bass-game-start"
  [ "$status" -eq 2 ]
  [[ "$output" == *usage* ]]
}

@test "no game-start window for app id 0 (a non-Steam shortcut)" {
  fake_window 'exit 0'
  SteamAppId=0 SteamGameId=12345678901 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  SteamAppId=000 run "$GAME" fakegame -y
  assert_called "fakegame -y"
  if grep -q '^bass-game-start' "$BASS_TEST_LOG"; then cat "$BASS_TEST_LOG" >&2; return 1; fi
}

@test "the window's temporary output lives in the session's runtime dir and is removed" {
  export XDG_RUNTIME_DIR="$BASS_ROOT/run"
  mkdir -p "$XDG_RUNTIME_DIR"
  fake_window 'ls "$XDG_RUNTIME_DIR" >>"$BASS_TEST_LOG"; echo MANGOHUD=1'
  SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  grep -q '^bass-game-start\.' "$BASS_TEST_LOG"
  [ -z "$(ls "$XDG_RUNTIME_DIR" | grep '^bass-game-start' || true)" ]
}

# ---- 1.4: per-game speed keys, Bass-written keys, bass.conf choices -----------

@test "1.4 profile keys default to auto/auto/auto/1/1" {
  run "$BASS" game show 292030 --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.sched == "auto" and .gpu_lock == "auto" and .tearing == "auto" and .ntsync == "1" and .priority == "1"'
  echo "$output" | jq -e '.proton_run == "" and .winclass == "" and .ntsync_last == ""'
  echo "$output" | jq -e '.effective == {"sched":true,"gpu_lock":false,"tearing":false}'
}

@test "1.4 key values are checked" {
  local long
  long="$(printf 'x%.0s' $(seq 1 65))"
  for kv in sched=yes gpu_lock=1 tearing=Auto ntsync=2 priority=on ntsync= winclass="a b" winclass= proton_run="$long"; do
    run "$BASS" game set 570 "$kv"
    [ "$status" -eq 2 ]
  done
  for kv in sched=on sched=off sched=auto gpu_lock=off tearing=on ntsync=0 priority=0 winclass=Overwatch.exe proton_run=GE-Proton11-18; do
    run "$BASS" game set 570 "$kv"
    [ "$status" -eq 0 ]
  done
}

@test "auto follows the competitive list" {
  run bash -c 'source "$1/packages/bass-cli/lib/common.sh"; source "$1/packages/bass-cli/lib/game.sh"
    bass_game_load 730; bass_game_resolve 730; echo "$GE_SCHED $GE_GPU_LOCK $GE_TEARING"
    bass_game_load 1245620; bass_game_resolve 1245620; echo "$GE_SCHED $GE_GPU_LOCK $GE_TEARING"' _ "$BASS_REPO_DIR"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "1 1 1" ]
  [ "${lines[1]}" = "1 0 0" ]
  "$BASS" game set 730 gpu_lock=off sched=on
  "$BASS" game set 1245620 tearing=on
  run bash -c 'source "$1/packages/bass-cli/lib/common.sh"; source "$1/packages/bass-cli/lib/game.sh"
    bass_game_load 730; bass_game_resolve 730; echo "$GE_SCHED $GE_GPU_LOCK $GE_TEARING"
    bass_game_load 1245620; bass_game_resolve 1245620; echo "$GE_SCHED $GE_GPU_LOCK $GE_TEARING"' _ "$BASS_REPO_DIR"
  [ "${lines[0]}" = "1 0 1" ]
  [ "${lines[1]}" = "1 0 1" ]
}

@test "show --json says what auto resolves to" {
  run "$BASS" game show 730 --json
  echo "$output" | jq -e '.effective == {"sched":true,"gpu_lock":true,"tearing":true}'
  "$BASS" game set 730 gpu_lock=off
  run "$BASS" game show 730 --json
  echo "$output" | jq -e '.effective == {"sched":true,"gpu_lock":false,"tearing":true}'
}

@test "BOOST=0: the scheduler and GPU lock are off too (both go through Boost)" {
  "$BASS" game set 730 boost=0
  run "$BASS" game show 730 --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.effective == {"sched":false,"gpu_lock":false,"tearing":true}'
  "$BASS" game set 730 sched=on gpu_lock=on
  run "$BASS" game show 730 --json
  echo "$output" | jq -e '.effective == {"sched":false,"gpu_lock":false,"tearing":true}'
}

@test "bass-game passes the game's scheduler and GPU-lock wishes to bass boost on" {
  # 292030 is not on the competitive list: scheduler on, GPU lock off
  SteamAppId=292030 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  assert_called "bass boost on --game --sched"
  "$BASS" game set 292030 sched=off
  : >"$BASS_TEST_LOG"
  SteamAppId=292030 run "$GAME" fakegame
  assert_called "bass boost on --game"
  "$BASS" game set 292030 gpu_lock=on
  : >"$BASS_TEST_LOG"
  SteamAppId=292030 run "$GAME" fakegame
  assert_called "bass boost on --game --gpu-lock"
}

@test "bass-game skips Boost with a note when it cannot mark Boost as the game's own" {
  export XDG_RUNTIME_DIR=/run/user/1000
  # a directory where the .owned file goes: it cannot be written
  mkdir -p "$BASS_ROOT/run/user/1000/bass/game-boost.owned"
  SteamAppId=570 run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  ! grep -q '^bass boost' "$BASS_TEST_LOG" || false
  [[ "$output" == *"bass-game: Bass Boost; starting without it"* ]]
}

@test "PROTON_RUN and WINCLASS go to the state file, not the profile" {
  run "$BASS" game set 730 proton_run=GE-Proton11-18 winclass=cs2
  [ "$status" -eq 0 ]
  [ ! -e "$BASS_ROOT/home/tester/.config/bass/games/730.conf" ]
  grep -qx 'PROTON_RUN=GE-Proton11-18' "$BASS_ROOT/home/tester/.local/state/bass/games/730.auto"
  run "$BASS" game show 730 --json
  echo "$output" | jq -e '.proton_run == "GE-Proton11-18" and .winclass == "cs2"'
}

@test "game-start window still opens after Bass wrote PROTON_RUN" {
  run bash -c 'source "$1/packages/bass-cli/lib/common.sh"; source "$1/packages/bass-cli/lib/game.sh"
    bass_game_auto_set 292030 PROTON_RUN GE-Proton11-18 && [[ -z "$(_game_profile_file 292030)" ]] &&
    bass_game_load 292030 && [[ "$G_PROTON_RUN" == GE-Proton11-18 ]]' _ "$BASS_REPO_DIR"
  [ "$status" -eq 0 ]
}

@test "bass_game_auto_set removes a key on an empty value" {
  run bash -c 'source "$1/packages/bass-cli/lib/common.sh"; source "$1/packages/bass-cli/lib/game.sh"
    bass_game_auto_set 292030 PROTON_RUN GE-Proton11-18 && bass_game_auto_set 292030 WINCLASS cs2 &&
    bass_game_auto_set 292030 PROTON_RUN "" && bass_game_load 292030 &&
    [[ -z "$G_PROTON_RUN" && "$G_WINCLASS" == cs2 ]] &&
    bass_game_auto_set 292030 WINCLASS "" && [[ ! -e "$(bass_path "$HOME/.local/state/bass/games/292030.auto")" ]]' _ "$BASS_REPO_DIR"
  [ "$status" -eq 0 ]
}

@test "changing PROTON clears PROTON_RUN; saving the same PROTON keeps it" {
  "$BASS" game set 730 proton="GE-Proton9-1" proton_run=GE-Proton11-18
  "$BASS" game set 730 proton="GE-Proton9-1" args=-novid
  run "$BASS" game show 730 --json
  echo "$output" | jq -e '.proton_run == "GE-Proton11-18"'
  "$BASS" game set 730 proton="Proton-Experimental"
  run "$BASS" game show 730 --json
  echo "$output" | jq -e '.proton_run == "" and .proton == "Proton-Experimental"'
  # given together with a new PROTON, PROTON_RUN is kept
  "$BASS" game set 730 proton="GE-Proton9-2" proton_run=GE-Proton11-18
  run "$BASS" game show 730 --json
  echo "$output" | jq -e '.proton_run == "GE-Proton11-18"'
}

@test "reset drops PROTON_RUN, keeps WINCLASS" {
  "$BASS" game set 730 sched=off proton_run=GE-Proton11-18 winclass=cs2
  run "$BASS" game reset 730
  [ "$status" -eq 0 ]
  run "$BASS" game show 730 --json
  echo "$output" | jq -e '.proton_run == "" and .winclass == "cs2" and .sched == "auto"'
}

@test "game show prints (none) for the NTSync result when there is no .last file" {
  run "$BASS" game show 731
  [ "$status" -eq 0 ]
  [[ "$output" =~ ntsync_last\ +\(none\) ]]
}

@test "ntsync_last reads the .last file the game run writes" {
  local d="$BASS_ROOT/home/tester/.local/state/bass/games"
  mkdir -p "$d"
  printf 'NTSYNC=in use\nDATE=2026-12-18\n' >"$d/730.last"
  run "$BASS" game show 730 --json
  echo "$output" | jq -e '.ntsync_last == "in use"'
  printf 'DATE=2026-12-18\nNTSYNC=not in use\n' >"$d/730.last"
  run "$BASS" game show 730 --json
  echo "$output" | jq -e '.ntsync_last == "not in use"'
  printf 'NTSYNC=maybe\n' >"$d/730.last"
  run "$BASS" game show 730 --json
  echo "$output" | jq -e '.ntsync_last == ""'
  run bash -c 'source "$1/packages/bass-cli/lib/common.sh"; source "$1/packages/bass-cli/lib/game.sh"; _game_lastfile 730' _ "$BASS_REPO_DIR"
  [[ "$output" == */home/tester/.local/state/bass/games/730.last ]]
}

@test "bass_conf_choice falls back on bad values" {
  local c="$BASS_ROOT/home/tester/.config/bass"
  mkdir -p "$c"
  run bash -c 'source "$1/packages/bass-cli/lib/common.sh"
    bass_conf_choice NET_SHAPE auto auto on off' _ "$BASS_REPO_DIR"
  [ "$output" = auto ]
  printf 'NET_SHAPE=on\n' >"$c/bass.conf"
  run bash -c 'source "$1/packages/bass-cli/lib/common.sh"; bass_conf_choice NET_SHAPE auto auto on off' _ "$BASS_REPO_DIR"
  [ "$output" = on ]
  printf 'NET_SHAPE=on\nNET_SHAPE=bogus\n' >"$c/bass.conf"
  run bash -c 'source "$1/packages/bass-cli/lib/common.sh"; bass_conf_choice NET_SHAPE auto auto on off' _ "$BASS_REPO_DIR"
  [ "$output" = on ]
  printf 'NET_SHAPE=bogus\n' >"$c/bass.conf"
  run bash -c 'source "$1/packages/bass-cli/lib/common.sh"; bass_conf_choice NET_SHAPE auto auto on off' _ "$BASS_REPO_DIR"
  [ "$output" = auto ]
}

@test "NVIDIA cache variables are added only when missing" {
  ( unset __GL_SHADER_DISK_CACHE_SIZE __GL_SHADER_DISK_CACHE_SKIP_CLEANUP; SteamAppId=570 "$GAME" fakegame )
  grep -qx '__GL_SHADER_DISK_CACHE_SIZE=12884901888' "$BASS_ROOT/game-env"
  grep -qx '__GL_SHADER_DISK_CACHE_SKIP_CLEANUP=1' "$BASS_ROOT/game-env"
  # a launch-option value (or one Steam's environment already has) is kept
  ( unset __GL_SHADER_DISK_CACHE_SIZE; __GL_SHADER_DISK_CACHE_SKIP_CLEANUP=0 SteamAppId=570 "$GAME" __GL_SHADER_DISK_CACHE_SIZE=1000 fakegame )
  grep -qx '__GL_SHADER_DISK_CACHE_SIZE=1000' "$BASS_ROOT/game-env"
  grep -qx '__GL_SHADER_DISK_CACHE_SKIP_CLEANUP=0' "$BASS_ROOT/game-env"
}

@test "VKD3D_SHADER_CACHE_PATH is ~/.cache/bass/vkd3d/<appid> and the folder exists; not set for app id 0" {
  SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  grep -qx 'VKD3D_SHADER_CACHE_PATH=/home/tester/.cache/bass/vkd3d/570' "$BASS_ROOT/game-env"
  [ -d "$BASS_ROOT/home/tester/.cache/bass/vkd3d/570" ]
  SteamAppId=0 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  ! grep -q '^VKD3D_' "$BASS_ROOT/game-env" || false
  # a launch-option value is kept
  SteamAppId=570 run "$GAME" VKD3D_SHADER_CACHE_PATH=/mine fakegame
  [ "$status" -eq 0 ]
  grep -qx 'VKD3D_SHADER_CACHE_PATH=/mine' "$BASS_ROOT/game-env"
  run "$GAME" fakegame
  [ "$status" -eq 0 ]
  ! grep -q '^VKD3D_' "$BASS_ROOT/game-env" || false
  # a folder that cannot be made: the game starts without it
  rm -rf "$BASS_ROOT/home/tester/.cache/bass/vkd3d"
  : >"$BASS_ROOT/home/tester/.cache/bass/vkd3d"
  SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  [[ "$output" == *"bass-game: could not make the DX12 shader cache folder; starting without it"* ]]
  ! grep -q '^VKD3D_' "$BASS_ROOT/game-env" || false
}

@test "NTSYNC=0 exports PROTON_NO_NTSYNC=1; default exports nothing" {
  SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  ! grep -q '^PROTON_NO_NTSYNC' "$BASS_ROOT/game-env" || false
  "$BASS" game set 570 ntsync=0
  SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  grep -qx 'PROTON_NO_NTSYNC=1' "$BASS_ROOT/game-env"
}

@test "show lists proton_run and winclass in plain text" {
  run "$BASS" game show 730
  [[ "$output" =~ proton_run\ +\(none\) ]] && [[ "$output" =~ winclass\ +\(none\) ]]
  "$BASS" game set 730 proton_run=GE-Proton11-18 winclass=cs2
  run "$BASS" game show 730
  [ "$status" -eq 0 ]
  [[ "$output" =~ proton_run\ +GE-Proton11-18 ]] && [[ "$output" =~ winclass\ +cs2 ]]
}

@test "show --json names the Proton that Bass chose" {
  run "$BASS" game show 730 --json
  echo "$output" | jq -e '.proton_run_label == ""'
  # not installed: the folder name, " - " as one space
  "$BASS" game set 730 proton_run="Proton - Experimental"
  run "$BASS" game show 730 --json
  echo "$output" | jq -e '.proton_run_label == "Proton Experimental"'
  # installed GE: the same label the crash notification uses
  local d="$BASS_ROOT/usr/share/steam/compatibilitytools.d/proton-ge-custom"
  mkdir -p "$d"
  printf '1766000000 GE-Proton10-26\n' >"$d/version"
  printf '"manifest"\n{\n}\n' >"$d/toolmanifest.vdf"
  printf '#!/bin/sh\n' >"$d/proton"
  chmod +x "$d/proton"
  "$BASS" game set 730 proton_run=proton-ge-custom
  run "$BASS" game show 730 --json
  echo "$output" | jq -e '.proton_run_label == "Proton-GE"'
}

@test "a surround game starts the stereo helper; comp and stereo games do not" {
  hear_on
  SteamAppId=730 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  ! grep -q -- '--helper stereo' "$BASS_TEST_LOG" || false
  "$BASS" game set 292030 surround=0
  SteamAppId=292030 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  ! grep -q -- '--helper stereo' "$BASS_TEST_LOG" || false
  "$BASS" game set 292030 surround=1
  SteamAppId=292030 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  grep -q -- '^systemd-run .*-stereo -- .* --helper stereo [0-9]* 3$' "$BASS_TEST_LOG"
  # it cannot start: a note, and the game starts anyway
  echo '1 *--helper stereo*' >"$FX/systemd-run.rc"
  : >"$BASS_TEST_LOG"
  SteamAppId=292030 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not start the stereo sound helper; starting without it"* ]]
  grep -q '^fakegame' "$BASS_TEST_LOG"
}
