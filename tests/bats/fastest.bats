load helpers

# Fastest mode: lib/fastest.sh, bass-display fastest/hz, bin/bass-game's part.

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  GAME="$BASS_REPO_DIR/packages/bass-cli/bin/bass-game"
  HELPER="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-display"
  KS="$BASS_REPO_DIR/tests/stubs/fixtures"
  export BASS_DISPLAY_HELPER="$HELPER" HOME=/home/tester XDG_RUNTIME_DIR=/run/user/1000
  unset XDG_CONFIG_HOME XDG_STATE_HOME XDG_DATA_HOME SteamAppId SteamGameId DXVK_CONFIG VKD3D_SWAPCHAIN_PRESENT_MODE
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  PREV="$BASS_ROOT/home/tester/.local/state/bass/fastest-tearing-prev"
  MARK="$BASS_ROOT/run/user/1000/bass/game-fastest"
  mkdir -p "$BASS_ROOT/usr/share/bass/games" "$BASS_ROOT/bin" "$BASS_ROOT/home/tester/.local/share/Steam/steamapps"
  cp "$BASS_REPO_DIR"/packages/bass-settings/games/* "$BASS_ROOT/usr/share/bass/games/"
  cat >"$BASS_ROOT/bin/fakegame" <<SH
#!/usr/bin/env bash
printf 'fakegame %s\n' "\$*" >>"$BASS_TEST_LOG"
env | grep -E '^(DXVK_CONFIG|VKD3D_SWAP|DISABLE_LSFGVK|LSFGVK_|MANGOHUD_CONFIG)' | sort >"$BASS_ROOT/game-env"
[ -z "\${FAKEGAME_WAIT:-}" ] || while [ ! -e "\$FAKEGAME_WAIT" ]; do sleep 0.1; done
exit \${FAKEGAME_RC:-0}
SH
  chmod +x "$BASS_ROOT/bin/fakegame"
  export PATH="$BASS_ROOT/bin:$PATH"
}
teardown() { rm -rf "$FX"; teardown_bass_env; }

# real_fastest: `bass fastest` is the real one, every other `bass` call a logged stub
real_fastest() {
  printf '#!/usr/bin/env bash\nprintf "bass %%s preload=%%s\\n" "$*" "${LD_PRELOAD-unset}" >>"%s"\n[ "$1" = fastest ] && exec "%s" "$@"\nexit 0\n' \
    "$BASS_TEST_LOG" "$BASS" >"$BASS_ROOT/bin/bass"
  chmod +x "$BASS_ROOT/bin/bass"
}
tearing_off() { echo false >"$FX/kreadconfig6"; }

# ---- screen ----------------------------------------------------------------------------

@test "helper: game screen only, highest refresh at the current resolution" {
  run "$HELPER" fastest <"$KS/kscreen-start60.json"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == output.DP-1.mode.* ]]
  run "$HELPER" hz <"$KS/kscreen-start60.json"
  [ "$output" = "60 200" ]
  run "$HELPER" fastest <"$KS/kscreen-good.json"
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "helper: never changes the resolution the owner picked" {
  j='{"outputs":[{"name":"DP-1","enabled":true,"priority":1,"currentModeId":"a","modes":[
    {"id":"a","refreshRate":60,"size":{"width":1920,"height":1080}},
    {"id":"b","refreshRate":144,"size":{"width":1920,"height":1080}},
    {"id":"c","refreshRate":200,"size":{"width":2560,"height":1080}}]}]}'
  run "$HELPER" fastest <<<"$j"
  [ "$output" = "output.DP-1.mode.b" ]
}

@test "on raises a 60 Hz screen and leaves a right one alone" {
  KSCREEN_JSON="$KS/kscreen-start60.json" run "$BASS" fastest on
  [ "$status" -eq 0 ]
  grep -q '^kscreen-doctor output.DP-1.mode' "$BASS_TEST_LOG"
  : >"$BASS_TEST_LOG"
  run "$BASS" fastest on
  [ "$status" -eq 0 ]
  ! grep -q '^kscreen-doctor output' "$BASS_TEST_LOG" || false
}

@test "on never fails because of the screens" {
  echo '1 *' >"$FX/kscreen-doctor.rc"
  run "$BASS" fastest on
  [ "$status" -eq 0 ]
  [[ "$output" == *"cannot read the screens"* ]]
}

# ---- tearing switch ----------------------------------------------------------------------

@test "tearing already allowed (KWin's default): nothing written, nothing to put back" {
  "$BASS" fastest on
  "$BASS" fastest off
  ! grep -q '^kwriteconfig6\|^qdbus6' "$BASS_TEST_LOG" || false
  [ ! -e "$PREV" ]
}

@test "tearing switched off by the owner: allowed while on, back off afterwards" {
  tearing_off
  "$BASS" fastest on
  assert_called "kwriteconfig6 --file kwinrc --group Compositing --key AllowTearing true"
  assert_called "qdbus6 org.kde.KWin /KWin reconfigure"
  [ "$(cat "$PREV")" = false ]
  : >"$FX/kreadconfig6"
  "$BASS" fastest on # a second game: the remembered value stays
  [ "$(cat "$PREV")" = false ]
  : >"$BASS_TEST_LOG"
  "$BASS" fastest off
  assert_called "kwriteconfig6 --file kwinrc --group Compositing --key AllowTearing false"
  [ ! -e "$PREV" ]
}

@test "after a crash the login restore puts the switch back" {
  tearing_off
  "$BASS" fastest on
  run "$BASS" fastest restore-session
  [ "$status" -eq 0 ]
  [ ! -e "$PREV" ]
  grep -qx 'ExecStart=/usr/bin/bass fastest restore-session' "$BASS_REPO_DIR/packages/bass-cli/systemd/bass-boost-restore.service"
}

@test "status, plain and --json; bad usage is 2" {
  KSCREEN_JSON="$KS/kscreen-start60.json" run "$BASS" fastest status --json
  echo "$output" | jq -e '.hz == 60 and .best_hz == 200 and .tearing == true'
  tearing_off
  run "$BASS" fastest status
  [[ "$output" == *"200 Hz (highest: 200 Hz)"* && "$output" == *"Tearing for fullscreen games: off"* ]]
  run "$BASS" fastest
  [ "$status" -eq 2 ]
}

# ---- profile -------------------------------------------------------------------------------

@test "auto: on for shooters, off for other games; 0 and 1 decide" {
  run "$BASS" game show 730 --json
  echo "$output" | jq -e '.fastest == "auto" and .shooter == true'
  run "$BASS" game show 570 --json
  echo "$output" | jq -e '.fastest == "auto" and .shooter == false'
  run bash -c '. "$1/common.sh"; . "$1/game.sh"
    bass_game_load 730; bass_game_fastest 730 || exit 1
    G_FRAMEGEN=1; bass_game_fastest 730 && exit 2
    G_FASTEST=1; bass_game_fastest 730 || exit 3
    G_FRAMEGEN=0 G_FASTEST=0; bass_game_fastest 730 && exit 4
    bass_game_load 570; bass_game_fastest 570 && exit 5
    G_FASTEST=1; bass_game_fastest 570 || exit 6' _ "$BASS_LIB"
  [ "$status" -eq 0 ]
  run "$BASS" game set 570 fastest=2
  [ "$status" -ne 0 ]
}

@test "shooters list: well formed, installed, and part of the competitive list" {
  d="$BASS_REPO_DIR/packages/bass-settings"
  grep -qx 'games/shooters.list /usr/share/bass/games/shooters.list 644' "$d/files.manifest"
  n=0
  while IFS= read -r l; do
    [[ "$l" == \#* ]] && continue
    [[ "$l" =~ ^[0-9]+\ \#\ .+ ]]
    grep -qxF -- "$l" "$d/games/competitive.list"
    n=$((n + 1))
  done <"$d/games/shooters.list"
  [ "$n" -ge 10 ]
  ! grep -q '^570 ' "$d/games/shooters.list" || false
}

# ---- bass-game -------------------------------------------------------------------------------

@test "a shooter starts without V-Sync, one queued frame, screen set first" {
  real_fastest
  SteamAppId=730 LD_PRELOAD= run "$GAME" fakegame -x
  [ "$status" -eq 0 ]
  grep -qx 'DXVK_CONFIG=dxgi.syncInterval = 0; d3d9.presentInterval = 0; dxgi.maxFrameLatency = 1; d3d9.maxFrameLatency = 1' "$BASS_ROOT/game-env"
  grep -qx 'VKD3D_SWAPCHAIN_PRESENT_MODE=IMMEDIATE' "$BASS_ROOT/game-env"
  grep -qx 'DISABLE_LSFGVK=1' "$BASS_ROOT/game-env"
  [ "$(grep -E '^(bass fastest|fakegame)' "$BASS_TEST_LOG" | tr '\n' '|')" = "bass fastest on preload=unset|fakegame -x|" ]
  [ -z "$(ls -A "$MARK")" ]
}

@test "other games, and fastest=0, start as before" {
  SteamAppId=570 run "$GAME" fakegame
  ! grep -q 'DXVK_CONFIG\|VKD3D' "$BASS_ROOT/game-env" || false
  "$BASS" game set 730 fastest=0
  SteamAppId=730 run "$GAME" fakegame
  ! grep -q 'DXVK_CONFIG\|VKD3D' "$BASS_ROOT/game-env" || false
  ! grep -q '^bass fastest' "$BASS_TEST_LOG" || false
}

@test "settings from the launch option win" {
  DXVK_CONFIG="dxgi.maxFrameLatency = 2" VKD3D_SWAPCHAIN_PRESENT_MODE=MAILBOX SteamAppId=730 run "$GAME" fakegame
  grep -q '^DXVK_CONFIG=.*maxFrameLatency = 1; dxgi.maxFrameLatency = 2$' "$BASS_ROOT/game-env"
  grep -qx 'VKD3D_SWAPCHAIN_PRESENT_MODE=MAILBOX' "$BASS_ROOT/game-env"
}

@test "fastest=1 keeps frame generation off and says so" {
  "$BASS" game set 570 fastest=1 framegen=1
  SteamAppId=570 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  [[ "$output" == *"frame generation stays off"* ]]
  grep -qx 'DISABLE_LSFGVK=1' "$BASS_ROOT/game-env"
  ! grep -q '^LSFGVK_' "$BASS_ROOT/game-env" || false
}

@test "tearing goes back off when the game ends, also with Boost off, and the exit code survives" {
  real_fastest
  tearing_off
  "$BASS" game set 730 boost=0
  SteamAppId=730 FAKEGAME_RC=7 run "$GAME" fakegame
  [ "$status" -eq 7 ]
  [ ! -e "$PREV" ]
  ! grep -q '^bass boost' "$BASS_TEST_LOG" || false
  [ "$(grep -oE '^(fakegame|kwriteconfig6.*AllowTearing (true|false))' "$BASS_TEST_LOG" | sed 's/.* //' | tr '\n' ' ')" = "true fakegame false " ]
}

@test "two shooters: the first to end leaves tearing allowed for the other" {
  real_fastest
  tearing_off
  SteamAppId=730 FAKEGAME_WAIT="$BASS_ROOT/stop" "$GAME" fakegame 3>&- &
  for _ in $(seq 50); do [ -e "$BASS_ROOT/game-env" ] && break; sleep 0.1; done
  SteamAppId=440 "$GAME" fakegame
  [ -e "$PREV" ]
  : >"$BASS_ROOT/stop"
  wait
  [ ! -e "$PREV" ]
}

@test "a game killed with its wrapper: the watcher puts tearing back" {
  real_fastest
  mkdir -p "$MARK" "${PREV%/*}"
  echo false >"$PREV"
  sleep 0 & dead=$!
  wait "$dead"
  : >"$MARK/$dead"
  run "$GAME" --watch "$dead"
  [ "$status" -eq 0 ]
  [ ! -e "$PREV" ]
}

@test "the screen step failing never stops the game" {
  printf '#!/usr/bin/env bash\nexit 1\n' >"$BASS_ROOT/bin/bass"
  chmod +x "$BASS_ROOT/bin/bass"
  SteamAppId=730 run "$GAME" fakegame
  [ "$status" -eq 0 ]
  assert_called "fakegame "
}

@test "auto FPS cap reads the refresh rate after Fastest mode raised it" {
  real_fastest
  SteamAppId=1422450 run "$GAME" fakegame
  [ "$(grep -nE '^bass fastest on' "$BASS_TEST_LOG" | cut -d: -f1)" -lt "$(grep -n '^kscreen-doctor -j' "$BASS_TEST_LOG" | tail -n1 | cut -d: -f1)" ]
  grep -qx 'MANGOHUD_CONFIG=no_display,fps_limit=197' "$BASS_ROOT/game-env"
}

@test "fastest.sh, game.sh and bass-game pass shellcheck" {
  command -v shellcheck >/dev/null || skip "no shellcheck"
  cd "$BASS_REPO_DIR"
  shellcheck packages/bass-cli/lib/fastest.sh packages/bass-cli/lib/game.sh packages/bass-cli/bin/bass-game
}
