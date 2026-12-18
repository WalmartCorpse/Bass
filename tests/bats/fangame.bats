load helpers

# 1.4 Task 6: game fan profile. While a game runs, a transient root unit
# (bass-fan-game) drives the case fan headers of the IT8688E with a gaming
# curve; on any stop its ExecStopPost hands them back to the BIOS curve.

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  ROOT="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root"
  FG="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-fan-game"
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct"
  export XDG_RUNTIME_DIR=/run/user/1000
  export HOME=/home/tester
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  unset BASS_BOOST_PAUSE
  # coolercontrold (and every other unit) inactive unless a test says so
  echo "3 is-active*" >"$FX/systemctl.rc"
  K="$BASS_ROOT/sys/class/hwmon/hwmon0"
  IT="$BASS_ROOT/sys/class/hwmon/hwmon3"
  REC="$BASS_ROOT/run/bass/fan-game"
  FAILED="$BASS_ROOT/run/bass/fan-game-failed"
  UNIT="systemd-run --unit=bass-fan-game --collect -p ExecStopPost=/usr/lib/bass/bass-fan-game restore /usr/lib/bass/bass-fan-game run"
}
teardown() {
  local pf="$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid"
  [ -f "$pf" ] && kill "$(cat "$pf")" 2>/dev/null
  rm -rf "$FX"
  teardown_bass_env
}

# k10temp at hwmon0 (Tctl 50 °C)
fake_k10temp() {
  mkdir -p "$K"
  echo k10temp >"$K/name"
  echo "${1:-50000}" >"$K/temp1_input"
}

# it8688 at hwmon3: fan1 (CPU_FAN) 1200 rpm, fan2 900, fan3 0 (nothing
# connected), fan4 700, fan5 650 but already in manual mode (someone else's);
# all others on the BIOS curve (pwm_enable 2). Sensors 40 °C, 45 °C and an
# unconnected -128 °C.
fake_it8688() {
  local n
  mkdir -p "$IT"
  echo it8688 >"$IT/name"
  echo 1200 >"$IT/fan1_input"
  echo 900 >"$IT/fan2_input"
  echo 0 >"$IT/fan3_input"
  echo 700 >"$IT/fan4_input"
  echo 650 >"$IT/fan5_input"
  for n in 1 2 3 4 5; do
    echo 2 >"$IT/pwm${n}_enable"
    echo 77 >"$IT/pwm$n"
  done
  echo 1 >"$IT/pwm5_enable"
  echo 120 >"$IT/pwm4"
  echo 40000 >"$IT/temp1_input"
  echo 45000 >"$IT/temp2_input"
  echo -128000 >"$IT/temp3_input"
}

fan_lib() {
  # shellcheck disable=SC1091
  . "$BASS_LIB/common.sh"
  # shellcheck disable=SC1091
  . "$BASS_LIB/fan.sh"
}

@test "curve: 40% to 45 °C, linear to 100% at 75 °C, never drops more than 10 points per step, never below the start duty" {
  fan_lib
  # temp prev floor -> pct
  while read -r t p f want; do
    got="$(_fan_duty "$t" "$p" "$f")"
    [ "$got" = "$want" ] || { echo "_fan_duty $t $p $f = $got, want $want" >&2; return 1; }
  done <<'EOF'
30 40 0 40
45 40 0 40
46 40 0 42
60 40 0 70
74 40 0 98
75 40 0 100
90 40 0 100
60 100 0 90
45 100 0 90
45 55 0 45
45 48 0 40
30 40 60 60
75 100 60 100
50 40 90 90
-5 40 0 40
EOF
}

@test "the CPU_FAN header constant is fan1, marked as not yet confirmed (D14), and FAN_GAME's default is one line" {
  local f="$BASS_LIB/fan.sh"
  grep -q '^BASS_FAN_CPU_HEADER=1 .*expected fan1; confirm with D14' "$f"
  ! grep -qi 'confirmed on the PC' "$f" || false
  [ "$(grep -c '^BASS_FAN_GAME_DEFAULT=auto' "$f")" -eq 1 ]
}

@test "_fan_it8688 finds the it8688 hwmon by name" {
  fake_k10temp
  fan_lib
  run _fan_it8688
  [ "$status" -ne 0 ]
  fake_it8688
  run _fan_it8688
  [ "$status" -eq 0 ]
  [ "$output" = "$IT" ]
}

@test "fan-game-on picks every spinning header except fan1, saves pwmN_enable, starts the transient unit" {
  fake_k10temp
  fake_it8688
  echo 3 >"$IT/pwm4_enable"
  run "$ROOT" fan-game-on
  [ "$status" -eq 0 ]
  # fan1 = CPU_FAN, fan3 not spinning, fan5 already in manual mode (not ours)
  [ "$(cat "$REC/headers")" = "2 4" ]
  [ "$(cat "$REC/enable.2")" = 2 ]
  [ "$(cat "$REC/enable.4")" = 3 ]
  [ ! -e "$REC/enable.1" ] && [ ! -e "$REC/enable.3" ] && [ ! -e "$REC/enable.5" ]
  # start duty as a percentage, rounded up (77/255 -> 31, 120/255 -> 48)
  [ "$(cat "$REC/floor.2")" = 31 ]
  [ "$(cat "$REC/floor.4")" = 48 ]
  # /sys/module/it87 absent: Bass loads it and records that
  assert_called "modprobe it87"
  [ -e "$REC/it87-loaded" ]
  assert_called "$UNIT"
  [ ! -e "$FAILED" ]
  # nothing was written to the chip yet: the loop does that
  [ "$(cat "$IT/pwm2_enable")" = 2 ]
  # a second call while on changes nothing
  : >"$BASS_TEST_LOG"
  run "$ROOT" fan-game-on
  [ "$status" -eq 0 ]
  ! grep -q '^systemd-run\|^modprobe' "$BASS_TEST_LOG" || false
}

@test "fan-game-on with it87 already loaded does not record it87-loaded" {
  fake_k10temp
  fake_it8688
  mkdir -p "$BASS_ROOT/sys/module/it87"
  run "$ROOT" fan-game-on
  [ "$status" -eq 0 ]
  ! grep -q '^modprobe' "$BASS_TEST_LOG" || false
  [ ! -e "$REC/it87-loaded" ]
  assert_called "$UNIT"
}

@test "run writes pwmN_enable=1 and the duty as 0–255" {
  fake_k10temp 60000
  fake_it8688
  "$ROOT" fan-game-on
  BASS_FAN_GAME_ONCE=1 run "$FG" run
  [ "$status" -eq 0 ]
  # 60 °C (Tctl, the hottest sane sensor) -> 70% -> ceil(70*255/100) = 179
  [ "$(cat "$IT/pwm2_enable")" = 1 ] && [ "$(cat "$IT/pwm4_enable")" = 1 ]
  [ "$(cat "$IT/pwm2")" = 179 ] && [ "$(cat "$IT/pwm4")" = 179 ]
  # CPU_FAN and the others are never touched
  [ "$(cat "$IT/pwm1_enable")" = 2 ] && [ "$(cat "$IT/pwm1")" = 77 ]
  [ "$(cat "$IT/pwm5_enable")" = 1 ] && [ "$(cat "$IT/pwm5")" = 77 ]
}

@test "run takes the hottest sane board sensor and never goes below the start duty" {
  fake_k10temp 40000
  fake_it8688
  echo 65000 >"$IT/temp2_input"
  echo 127000 >"$IT/temp1_input" # out of range: ignored
  "$ROOT" fan-game-on
  BASS_FAN_GAME_ONCE=1 run "$FG" run
  [ "$status" -eq 0 ]
  # 65 °C -> 80% -> 204
  [ "$(cat "$IT/pwm2")" = 204 ]
  fake_k10temp 30000
  echo 30000 >"$IT/temp2_input"
  echo 30000 >"$IT/temp1_input"
  "$ROOT" fan-game-off
  echo 200 >"$IT/pwm4"
  "$ROOT" fan-game-on
  BASS_FAN_GAME_ONCE=1 run "$FG" run
  # floor.4 = ceil(200/255*100) = 79 -> ceil(79*2.55) = 202, never below the 200 it had
  [ "$(cat "$REC/floor.4")" = 79 ]
  [ "$(cat "$IT/pwm4")" = 202 ]
}

@test "run fails safe to full duty when no temperature can be read" {
  fake_k10temp
  fake_it8688
  "$ROOT" fan-game-on
  echo garbage >"$K/temp1_input"
  rm -f "$IT"/temp*_input
  BASS_FAN_GAME_ONCE=1 run "$FG" run
  [ "$(cat "$IT/pwm2_enable")" = 1 ]
  [ "$(cat "$IT/pwm2")" = 255 ] && [ "$(cat "$IT/pwm4")" = 255 ]
}

@test "the loop gives up after 5 unreadable temperatures in a row and exits non-zero (ExecStopPost hands back)" {
  fake_k10temp
  fake_it8688
  "$ROOT" fan-game-on
  rm -f "$K/temp1_input" "$IT"/temp*_input
  BASS_FAN_GAME_SLEEP=0 run timeout 10 "$FG" run
  [ "$status" -eq 1 ]
  [ "$(cat "$IT/pwm2")" = 255 ]
}

@test "run without a record or without the chip exits non-zero and writes nothing" {
  fake_k10temp
  fake_it8688
  BASS_FAN_GAME_ONCE=1 run "$FG" run
  [ "$status" -ne 0 ]
  [ "$(cat "$IT/pwm2_enable")" = 2 ]
}

@test "restore writes back the saved enable values" {
  fake_k10temp 60000
  fake_it8688
  echo 3 >"$IT/pwm4_enable"
  "$ROOT" fan-game-on
  BASS_FAN_GAME_ONCE=1 "$FG" run
  [ "$(cat "$IT/pwm2_enable")" = 1 ]
  run "$FG" restore
  [ "$status" -eq 0 ]
  [ "$(cat "$IT/pwm2_enable")" = 2 ]
  [ "$(cat "$IT/pwm4_enable")" = 3 ]
  # handed back once: a later restore does not touch the chip again
  echo 1 >"$IT/pwm2_enable"
  run "$FG" restore
  [ "$status" -eq 0 ]
  [ "$(cat "$IT/pwm2_enable")" = 1 ]
}

@test "restore never writes a saved value that is not a BIOS mode" {
  fake_k10temp
  fake_it8688
  "$ROOT" fan-game-on
  echo 'x; rm -rf /' >"$REC/enable.2"
  echo 1 >"$IT/pwm2_enable"
  run "$FG" restore
  [ "$status" -ne 0 ]
  [ "$(cat "$IT/pwm2_enable")" = 1 ]
}

@test "bass-fan-game accepts only run or restore, with no extra arguments" {
  run "$FG"
  [ "$status" -eq 2 ]
  run "$FG" bogus
  [ "$status" -eq 2 ]
  run "$FG" restore extra
  [ "$status" -eq 2 ]
  run "$FG" run extra
  [ "$status" -eq 2 ]
}

@test "fan-game-off stops the unit and unloads it87 only if Bass loaded it" {
  fake_k10temp 60000
  fake_it8688
  "$ROOT" fan-game-on
  BASS_FAN_GAME_ONCE=1 "$FG" run
  : >"$BASS_TEST_LOG"
  run "$ROOT" fan-game-off
  [ "$status" -eq 0 ]
  assert_called "systemctl stop bass-fan-game"
  assert_called "modprobe -r it87"
  # handed back even if ExecStopPost did not run
  [ "$(cat "$IT/pwm2_enable")" = 2 ]
  [ ! -e "$REC" ]
  # it87 was already loaded: left loaded
  mkdir -p "$BASS_ROOT/sys/module/it87"
  "$ROOT" fan-game-on
  : >"$BASS_TEST_LOG"
  run "$ROOT" fan-game-off
  assert_called "systemctl stop bass-fan-game"
  ! grep -q '^modprobe' "$BASS_TEST_LOG" || false
  # no record: nothing at all
  : >"$BASS_TEST_LOG"
  run "$ROOT" fan-game-off
  [ "$status" -eq 0 ]
  [ ! -s "$BASS_TEST_LOG" ]
}

@test "skipped entirely while coolercontrold is active" {
  fake_k10temp
  fake_it8688
  echo "0 is-active --quiet coolercontrold.service" >"$FX/systemctl.rc"
  echo "3 is-active*" >>"$FX/systemctl.rc"
  run "$ROOT" fan-game-on
  [ "$status" -eq 0 ]
  [[ "$output" == *CoolerControl* ]]
  ! grep -q '^systemd-run\|^modprobe' "$BASS_TEST_LOG" || false
  [ ! -e "$REC" ] && [ ! -e "$FAILED" ]
  [ "$(cat "$IT/pwm2_enable")" = 2 ]
  # fan-game-off without a record leaves CoolerControl's fans alone
  run "$ROOT" fan-game-off
  ! grep -q 'stop bass-fan-game\|^modprobe' "$BASS_TEST_LOG" || false
}

@test "no case header on the BIOS curve (all manual or stopped): nothing driven, nothing recorded" {
  fake_k10temp
  fake_it8688
  echo 1 >"$IT/pwm2_enable"
  echo 1 >"$IT/pwm4_enable"
  run "$ROOT" fan-game-on
  [ "$status" -eq 0 ]
  ! grep -q '^systemd-run' "$BASS_TEST_LOG" || false
  [ ! -e "$REC" ]
  assert_called "modprobe -r it87"
  [ -n "$(cat "$FAILED")" ]
}

@test "no it8688 after modprobe -> failed reason, no unit, exit 0" {
  fake_k10temp
  run "$ROOT" fan-game-on
  [ "$status" -eq 0 ]
  assert_called "modprobe it87"
  assert_called "modprobe -r it87"
  ! grep -q '^systemd-run' "$BASS_TEST_LOG" || false
  [ ! -e "$REC" ]
  [ "$(wc -l <"$FAILED")" -eq 1 ]
  grep -qi 'it8688' "$FAILED"
  # it87 that will not load: also a reason
  echo "1 it87" >"$FX/modprobe.rc"
  run "$ROOT" fan-game-on
  [ "$status" -eq 0 ]
  grep -qi 'it87' "$FAILED"
  # a later success clears it
  rm "$FX/modprobe.rc"
  fake_it8688
  run "$ROOT" fan-game-on
  [ ! -e "$FAILED" ]
}

@test "a unit that will not start: record removed, it87 unloaded, failed reason, exit 0" {
  fake_k10temp
  fake_it8688
  echo "1 --unit=bass-fan-game*" >"$FX/systemd-run.rc"
  run "$ROOT" fan-game-on
  [ "$status" -eq 0 ]
  [ ! -e "$REC" ]
  assert_called "modprobe -r it87"
  [ -s "$FAILED" ]
}

@test "a record that cannot be written: nothing started, it87 unloaded, exit non-zero" {
  fake_k10temp
  fake_it8688
  mkdir -p "$BASS_ROOT/run"
  : >"$BASS_ROOT/run/bass" # /run/bass is a file: no record can be made
  run "$ROOT" fan-game-on
  [ "$status" -ne 0 ]
  ! grep -q '^systemd-run' "$BASS_TEST_LOG" || false
  assert_called "modprobe -r it87"
  [ "$(cat "$IT/pwm2_enable")" = 2 ]
}

@test "fan-game-on and fan-game-off take no arguments" {
  run "$ROOT" fan-game-on --now
  [ "$status" -eq 2 ]
  run "$ROOT" fan-game-off x
  [ "$status" -eq 2 ]
  [ ! -s "$BASS_TEST_LOG" ]
}

@test "boost-on --fans drives the fans after shaping; boost-off hands them back first" {
  fake_k10temp
  fake_it8688
  run "$ROOT" boost-on --fans
  [ "$status" -eq 0 ]
  assert_called "$UNIT"
  [ -f "$REC/headers" ]
  : >"$BASS_TEST_LOG"
  run "$ROOT" boost-off
  [ "$status" -eq 0 ]
  local f p
  f="$(grep -n -m1 'stop bass-fan-game' "$BASS_TEST_LOG" | cut -d: -f1)"
  p="$(grep -n -m1 'powerprofilesctl' "$BASS_TEST_LOG" | cut -d: -f1)"
  [ -n "$f" ] && [ -n "$p" ] && [ "$f" -lt "$p" ]
  [ ! -e "$REC" ]
  # without --fans nothing is driven
  : >"$BASS_TEST_LOG"
  "$ROOT" boost-on
  ! grep -q 'bass-fan-game' "$BASS_TEST_LOG" || false
}

@test "bass boost on adds --fans; FAN_GAME=off -> no --fans" {
  run "$BASS" boost on
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root boost-on --sched --gpu-lock --fans"
  "$BASS" boost off
  mkdir -p "$BASS_ROOT$HOME/.config/bass"
  echo "FAN_GAME=off" >"$BASS_ROOT$HOME/.config/bass/bass.conf"
  : >"$BASS_TEST_LOG"
  run "$BASS" boost on --game
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root boost-on"
  ! grep -q -- '--fans' "$BASS_TEST_LOG" || false
}

@test "status reports game state" {
  fake_k10temp
  fake_it8688
  run "$BASS" fan status --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.game == "ready" and .game_reason == ""'
  mkdir -p "$BASS_ROOT/run/bass"
  echo "no it8688 fan chip found" >"$FAILED"
  run "$BASS" fan status --json
  echo "$output" | jq -e '.game == "failed" and .game_reason == "no it8688 fan chip found"'
  run "$BASS" fan status
  [[ "$output" == *"Fans: BIOS curve (fan check failed)"* ]]
  echo "0 is-active --quiet coolercontrold.service" >"$FX/systemctl.rc"
  echo "3 is-active*" >>"$FX/systemctl.rc"
  run "$BASS" fan status --json
  echo "$output" | jq -e '.game == "coolercontrol"'
  run "$BASS" fan status
  [[ "$output" == *"Fans: CoolerControl decides (bass fan link)"* ]]
  mkdir -p "$BASS_ROOT$HOME/.config/bass"
  echo "FAN_GAME=off" >"$BASS_ROOT$HOME/.config/bass/bass.conf"
  run "$BASS" fan status --json
  echo "$output" | jq -e '.game == "off" and .game_reason == ""'
  run "$BASS" fan status
  [[ "$output" == *"Fans: BIOS curve (Bass fan profile switched off)"* ]]
  rm "$BASS_ROOT$HOME/.config/bass/bass.conf" "$FAILED"
  echo "3 is-active*" >"$FX/systemctl.rc"
  run "$BASS" fan status
  [[ "$output" == *"Fans: case fans ramp earlier while you play"* ]]
}

@test "bass-fan-game is installed by the PKGBUILD" {
  grep -qF 'install -Dm755 "$src/libexec/bass-fan-game" "$pkgdir/usr/lib/bass/bass-fan-game"' \
    "$BASS_REPO_DIR/packages/bass-cli/PKGBUILD"
}

@test "bass-fan-game, fan.sh, bass-root and boost.sh pass shellcheck" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$FG" "$BASS_LIB/fan.sh" "$ROOT" "$BASS_LIB/boost.sh"
}
