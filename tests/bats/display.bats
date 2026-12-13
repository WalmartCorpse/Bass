load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  HELPER="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-display"
  FX="$BASS_REPO_DIR/tests/stubs/fixtures"
  export BASS_DISPLAY_HELPER="$HELPER" WAYLAND_DISPLAY=wayland-0
}
teardown() { teardown_bass_env; }

# ---- helper: status ----------------------------------------------------------------------

@test "status: a screen started at 60 Hz, off-primary, VRR off, is called out in plain words" {
  run "$HELPER" status <"$FX/kscreen-start60.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"DP-1 (game screen): 2560x1080 @ 60 Hz"* ]]
  [[ "$output" == *"runs at 60 Hz but can do 200 Hz"* ]]
  [[ "$output" == *"adaptive sync (VRR) is off"* ]]
  [[ "$output" == *"not the primary screen"* ]]
  [[ "$output" == *"HDMI-A-1: 1920x1080 @ 60 Hz"* ]]
  [[ "$output" == *"runs at 60 Hz but can do 75 Hz"* ]]
  [[ "$output" == *"limited colour range"* ]]
  [[ "$output" == *"bass display best"* ]]
  [[ "$output" != *"DP-2"* ]]
}

@test "status: all good says so, and gives the FPS cap" {
  run "$HELPER" status <"$FX/kscreen-good.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"DP-1 (game screen): 2560x1080 @ 200 Hz, adaptive sync automatic, primary"* ]]
  [[ "$output" == *"All screens are at their best settings."* ]]
  [[ "$output" == *"FPS cap for games: 197"* ]]
  [[ "$output" != *"bass display best"* ]]
}

@test "status: ultrawide on HDMI without VRR: points at DisplayPort and the monitor's FreeSync switch" {
  run "$HELPER" status <"$FX/kscreen-hdmi-novrr.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"HDMI-A-1 (game screen): 2560x1080 @ 180 Hz"* ]]
  [[ "$output" == *"connected over HDMI"*"DisplayPort"* ]]
  [[ "$output" == *"no adaptive sync"*"FreeSync"* ]]
  [[ "$output" == *"scale 125%"* ]]
}

@test "status --json: machine-readable per screen, issues and fps cap" {
  run "$HELPER" status --json <"$FX/kscreen-start60.json"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.fps_cap == 57'
  echo "$output" | jq -e '.outputs | length == 2'
  echo "$output" | jq -e '.outputs[0] | .name == "DP-1" and .game == true and .mode == "2560x1080@60" and .best == "2560x1080@200" and .vrr == "never" and .primary == false'
  echo "$output" | jq -e '.outputs[1] | .vrr == "unsupported" and .rgb_range == "limited" and (.issues | length) >= 2'
  echo "$output" | jq -e '.ok == false'
  run "$HELPER" status --json <"$FX/kscreen-good.json"
  echo "$output" | jq -e '.ok == true and .fps_cap == 197'
}

@test "status: bad or empty input fails cleanly (exit 3)" {
  run "$HELPER" status <<<"not json"
  [ "$status" -eq 3 ]
  run "$HELPER" status <<<'{"outputs":[]}'
  [ "$status" -eq 3 ]
}

# ---- helper: plan and cap ----------------------------------------------------------------

@test "plan: best mode (native size, highest refresh), VRR automatic, ultrawide primary" {
  run "$HELPER" plan <"$FX/kscreen-start60.json"
  [ "$status" -eq 0 ]
  [ "$output" = "output.DP-1.mode.3
output.DP-1.vrrpolicy.automatic
output.DP-1.priority.1
output.HDMI-A-1.mode.11" ]
}

@test "plan: nothing to do when all is best; RGB range and scale are never changed" {
  run "$HELPER" plan <"$FX/kscreen-good.json"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run "$HELPER" plan <"$FX/kscreen-hdmi-novrr.json"
  [ -z "$output" ]
  run "$HELPER" plan <"$FX/kscreen-start60.json"
  [[ "$output" != *rgbrange* && "$output" != *scale* ]]
}

@test "cap: game screen's current refresh minus 3, never under 30" {
  run "$HELPER" cap <"$FX/kscreen-good.json"
  [ "$output" = 197 ]
  run "$HELPER" cap <"$FX/kscreen-hdmi-novrr.json"
  [ "$output" = 177 ]
  printf '{"outputs":[{"name":"DP-1","enabled":true,"priority":1,"currentModeId":"1","modes":[{"id":"1","refreshRate":30,"size":{"width":1920,"height":1080}}]}]}' >"$BASS_ROOT/slow.json"
  run "$HELPER" cap <"$BASS_ROOT/slow.json"
  [ "$output" = 30 ]
}

@test "game screen: no ultrawide means the primary screen" {
  printf '%s' '{"outputs":[
   {"name":"DP-1","enabled":true,"priority":2,"currentModeId":"1","modes":[{"id":"1","refreshRate":144,"size":{"width":2560,"height":1440}}],"vrrPolicy":2},
   {"name":"DP-2","enabled":true,"priority":1,"currentModeId":"1","modes":[{"id":"1","refreshRate":60,"size":{"width":1920,"height":1080}}],"vrrPolicy":2}]}' >"$BASS_ROOT/two.json"
  run "$HELPER" cap <"$BASS_ROOT/two.json"
  [ "$output" = 57 ]
}

# ---- bass display ------------------------------------------------------------------------

@test "bass display status reads kscreen-doctor -j" {
  KSCREEN_JSON="$FX/kscreen-good.json" run "$BASS" display status
  [ "$status" -eq 0 ]
  assert_called "kscreen-doctor -j"
  [[ "$output" == *"All screens are at their best settings."* ]]
  KSCREEN_JSON="$FX/kscreen-good.json" run "$BASS" display status --json
  echo "$output" | jq -e '.ok == true'
}

@test "bass display best applies the whole plan in one kscreen-doctor call" {
  KSCREEN_JSON="$FX/kscreen-start60.json" run "$BASS" display best
  [ "$status" -eq 0 ]
  assert_called "kscreen-doctor output.DP-1.mode.3 output.DP-1.vrrpolicy.automatic output.DP-1.priority.1 output.HDMI-A-1.mode.11"
}

@test "bass display best with nothing to change makes no change" {
  KSCREEN_JSON="$FX/kscreen-good.json" run "$BASS" display best
  [ "$status" -eq 0 ]
  [[ "$output" == *"already at their best"* ]]
  [ "$(grep -c '^kscreen-doctor output' "$BASS_TEST_LOG")" -eq 0 ]
}

@test "bass display best reports a failed change (exit 1)" {
  mkdir -p "$BASS_ROOT/fx"
  echo "1 output.*" >"$BASS_ROOT/fx/kscreen-doctor.rc"
  KSCREEN_JSON="$FX/kscreen-start60.json" BASS_STUB_FIXTURES="$BASS_ROOT/fx" run "$BASS" display best
  [ "$status" -eq 1 ]
}

@test "bass display cap prints the number; without a desktop: exit 3" {
  KSCREEN_JSON="$FX/kscreen-good.json" run "$BASS" display cap
  [ "$status" -eq 0 ]
  [ "$output" = 197 ]
  mkdir -p "$BASS_ROOT/fx"
  echo "1 -j" >"$BASS_ROOT/fx/kscreen-doctor.rc"
  BASS_STUB_FIXTURES="$BASS_ROOT/fx" run "$BASS" display status
  [ "$status" -eq 3 ]
  [[ "$output" == *"desktop"* ]]
}

@test "bass display: bad action is usage (exit 2)" {
  run "$BASS" display frobnicate
  [ "$status" -eq 2 ]
}

@test "packaging: helper installed, module in completion; scripts pass lint" {
  grep -q 'libexec/bass-display" "$pkgdir/usr/lib/bass/bass-display"' "$BASS_REPO_DIR/packages/bass-cli/PKGBUILD"
  grep -q ' display ' <(sed -n 's/^modules=(\(.*\))/ \1 /p' "$BASS_REPO_DIR/packages/bass-cli/completion/_bass")
  grep -q 'display "status best cap"' "$BASS_REPO_DIR/packages/bass-cli/completion/_bass"
  [ -x "$HELPER" ]
  python3 -m py_compile "$HELPER"
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/display.sh"
}
