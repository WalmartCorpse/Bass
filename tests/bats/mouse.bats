# shellcheck disable=SC2030,SC2031 # each @test runs in its own subshell; its exports are meant to be local
load helpers

# 1.4 Task 13: bass mouse (fixed rotation through a libinput quirk,
# acceleration presets, Piper on demand) and its bass-root half.
# The owner's mouse is a Logitech G703 LIGHTSPEED (receiver or cable); it is
# found by what KWin reports, never by a hardcoded model.

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  ROOT="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root"
  export HOME=/home/tester
  export XDG_SESSION_ID=3
  unset XDG_STATE_HOME XDG_CONFIG_HOME
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct"
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  QUIRKS="$BASS_ROOT/etc/libinput/local-overrides.quirks"
  KCM="$BASS_ROOT/home/tester/.config/kcminputrc"
  STATE="$BASS_ROOT/home/tester/.local/state/bass"
  RATBAG="$BASS_ROOT/usr/share/libratbag"
  G703="Logitech G703 LIGHTSPEED Wireless Gaming Mouse w/ HERO"
}
teardown() {
  rm -rf "$FX"
  teardown_bass_env
}

# prop <sysname|InputDevice> <prop> <busctl value>: what KWin answers
prop() { printf '%s\n' "$3" >"$FX/busctl.$1.$2"; }
# kwin_devices <sysname>...: the devices KWin lists
kwin_devices() {
  local s out="as $#"
  for s in "$@"; do out+=" \"$s\""; done
  prop InputDevice devicesSysNames "$out"
}
# mouse <sysname> <name> <vendor dec> <product dec> [rotation supported true|false]
mouse() {
  prop "$1" name "s \"$2\""
  prop "$1" vendor "u $3"
  prop "$1" product "u $4"
  prop "$1" pointer "b true"
  prop "$1" touchpad "b false"
  prop "$1" alphaNumericKeyboard "b false"
  prop "$1" isVirtual "b false"
  prop "$1" supportsRotation "b ${5:-false}"
  prop "$1" rotation "u 0"
  prop "$1" pointerAccelerationProfileFlat "b false"
  prop "$1" pointerAcceleration "d 0"
}
# g703: the owner's G703 over its Lightspeed receiver (046d:4086)
g703() { kwin_devices event9; mouse event9 "$G703" 1133 16518 "${1:-false}"; }
# ratbag_g703: libratbag's data file for the G703 HERO (verbatim upstream)
ratbag_g703() {
  mkdir -p "$RATBAG"
  printf '[Device]\nName=Logitech G703 Hero\nDeviceMatch=usb:046d:4086;usb:046d:c090\nDriver=hidpp20\nDeviceType=mouse\n' \
    >"$RATBAG/logitech-g703-hero.device"
}
# kcm <key=value>...: the G703's kcminputrc group
kcm() {
  mkdir -p "${KCM%/*}"
  printf '[Libinput][1133][16518][%s]\n' "$G703" >>"$KCM"
  printf '%s\n' "$@" >>"$KCM"
}
status_json() {
  run "$BASS" mouse status --json "$@"
  [ "$status" -eq 0 ] || { echo "$output" >&2; return 1; }
  out="$output"
}
field() { echo "$out" | jq -c ".$1"; }
KW="kwriteconfig6 --file kcminputrc --group Libinput --group 1133 --group 16518 --group"
SETP="busctl --user -- set-property org.kde.KWin /org/kde/KWin/InputDevice/event9 org.kde.KWin.InputDevice"

@test "one external mouse is picked; two → choose:true" {
  kwin_devices event3 event9 event12 event14
  mouse event9 "$G703" 1133 16518
  # a touchpad, a keyboard with a pointing stick, a virtual pointer: not mice
  mouse event3 "ELAN Touchpad" 1267 12345
  prop event3 touchpad "b true"
  mouse event12 "Lenovo Keyboard" 6127 24647
  prop event12 alphaNumericKeyboard "b true"
  mouse event14 "ydotoold virtual device" 0 0
  prop event14 isVirtual "b true"
  run "$BASS" mouse list --json
  [ "$status" -eq 0 ]
  [ "$(echo "$output" | jq -c '.mice')" = "[{\"sysname\":\"event9\",\"name\":\"$G703\",\"vid\":\"046d\",\"pid\":\"4086\",\"rotation_supported\":false}]" ]
  status_json
  [ "$(field device)" = '"event9"' ]
  [ "$(field choose)" = false ]

  # a second, unrelated mouse: the owner has to pick
  kwin_devices event9 event15
  mouse event15 "Razer DeathAdder" 5426 132
  status_json
  [ "$(field device)" = null ]
  [ "$(field choose)" = true ]
  status_json --device event15
  [ "$(field device)" = '"event15"' ]
  [ "$(field choose)" = false ]
  run "$BASS" mouse status --json --device event99
  [ "$status" -eq 3 ]
  run "$BASS" mouse status --json --device '../x'
  [ "$status" -eq 2 ]
}

@test "the G703 on cable and receiver at once is one mouse (libratbag lists both ids)" {
  ratbag_g703
  kwin_devices event9 event11
  mouse event9 "$G703" 1133 16518
  mouse event11 "Logitech G703 LIGHTSPEED Wireless Gaming Mouse w/ HERO" 1133 49296
  status_json
  [ "$(field choose)" = false ]
  [ "$(field device)" = '"event9"' ]
  [ "$(field piper)" = true ]
}

@test "no KWin (busctl failing): no mice, status still answers" {
  echo "1 *" >"$FX/busctl.rc"
  run "$BASS" mouse list --json
  [ "$status" -eq 0 ]
  [ "$output" = '{"mice":[]}' ]
  status_json
  [ "$(field device)" = null ]
  [ "$(field choose)" = false ]
  [ "$(field quirk)" = false ]
}

@test "prepare writes only the Bass section and keeps other quirks; mouse-quirk refuses bad ids (exit 2)" {
  g703
  ratbag_g703
  mkdir -p "${QUIRKS%/*}"
  printf '[Owner tablet]\nMatchName=*Wacom*\nAttrPalmSizeThreshold=5\n' >"$QUIRKS"
  run "$BASS" mouse prepare
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  [[ "$output" == *"log out"* ]]
  # the receiver's id and libratbag's cable id for the same mouse
  assert_called "pkexec-direct /usr/lib/bass/bass-root mouse-quirk 046d 4086 046d c090"
  expected="[Owner tablet]
MatchName=*Wacom*
AttrPalmSizeThreshold=5

# BEGIN bass-mouse
[Bass mouse rotation]
MatchBus=usb
MatchVendor=0x046D
MatchProduct=0x4086
ModelTrackball=1

[Bass mouse rotation 2]
MatchBus=usb
MatchVendor=0x046D
MatchProduct=0xC090
ModelTrackball=1
# END bass-mouse"
  [ "$(cat "$QUIRKS")" = "$expected" ] || { cat "$QUIRKS"; return 1; }
  # again: replaced, not added twice
  run "$ROOT" mouse-quirk 046d 4086 046d c090
  [ "$status" -eq 0 ]
  [ "$(cat "$QUIRKS")" = "$expected" ]
  # status: quirk written, not active until the owner logs out
  status_json
  [ "$(field quirk)" = true ]
  [ "$(field relogin_needed)" = true ]
  # remove: the owner's quirk stays, Bass's goes
  run "$ROOT" mouse-quirk-remove
  [ "$status" -eq 0 ]
  [ "$(cat "$QUIRKS")" = "$(printf '[Owner tablet]\nMatchName=*Wacom*\nAttrPalmSizeThreshold=5')" ]
  # bad ids, missing or extra arguments, injection: exit 2, file untouched
  before="$(cat "$QUIRKS")"
  for args in "046d" "046d 4086 046d" "46d 4086" "046d 40866" "046d 4086x" "zz6d 4086" \
    "046d 4086 0001 0002 0003 0004 0005 0006 0007 0008"; do
    # shellcheck disable=SC2086
    run "$ROOT" mouse-quirk $args
    [ "$status" -eq 2 ] || { echo "mouse-quirk $args: $status"; return 1; }
  done
  run "$ROOT" mouse-quirk 046d $'4086\nModelTouchpad=1'
  [ "$status" -eq 2 ]
  run "$ROOT" mouse-quirk-remove extra
  [ "$status" -eq 2 ]
  [ "$(cat "$QUIRKS")" = "$before" ]
}

@test "mouse-quirk leaves a file with a broken Bass section alone; remove deletes a file that was only Bass's" {
  mkdir -p "${QUIRKS%/*}"
  printf '# BEGIN bass-mouse\n[Owner]\nMatchName=x\n' >"$QUIRKS"
  run "$ROOT" mouse-quirk 046d 4086
  [ "$status" -eq 1 ]
  [ "$(cat "$QUIRKS")" = "$(printf '# BEGIN bass-mouse\n[Owner]\nMatchName=x')" ]
  rm "$QUIRKS"
  run "$ROOT" mouse-quirk 046d c087
  [ "$status" -eq 0 ]
  grep -qx 'MatchProduct=0xC087' "$QUIRKS"
  run "$ROOT" mouse-quirk-remove
  [ "$status" -eq 0 ]
  [ ! -e "$QUIRKS" ]
}

@test "test-apply writes kcminputrc and the live property" {
  g703 true
  kcm "Rotation=0"
  # KWin's answer when asked afterwards
  prop event9 rotation "u 7"
  run "$BASS" mouse test-apply 7
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  assert_called "$KW $G703 --key Rotation -- 7"
  assert_called "$SETP rotation u 7"
  assert_called "busctl --user -- get-property org.kde.KWin /org/kde/KWin/InputDevice/event9 org.kde.KWin.InputDevice rotation"
  # the value before is kept for undo
  grep -qx '046d:4086 0' "$STATE/mouse-prev"
  status_json
  [ "$(field rotation)" = 7 ]
  [ "$(field rotation_works)" = true ]
  # undo puts the previous angle back
  rm "$KCM"
  kcm "Rotation=7"
  prop event9 rotation "u 0"
  : >"$BASS_TEST_LOG"
  run "$BASS" mouse undo
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  assert_called "$KW $G703 --key Rotation -- 0"
  assert_called "$SETP rotation u 0"
  # bounded angle, no extra arguments
  for a in 360 -1 1e2 07 abc ""; do
    run "$BASS" mouse test-apply "$a"
    [ "$status" -eq 2 ] || { echo "test-apply '$a': $status"; return 1; }
  done
  run "$BASS" mouse test-apply 5 6
  [ "$status" -eq 2 ]
}

@test "rotation not read back → rotation_works false, exit 3" {
  g703 true
  prop event9 rotation "u 0"
  run "$BASS" mouse test-apply 10
  [ "$status" -eq 3 ]
  [[ "$output" == *"ignored"* ]]
  grep -q '^046d:4086 ' "$STATE/mouse-rotation-ignored"
  status_json
  [ "$(field rotation_works)" = false ]
  # a new login session may behave: not tried yet there, the slider comes back
  export XDG_SESSION_ID=4
  status_json
  [ "$(field rotation_works)" = null ]
  export XDG_SESSION_ID=3
  status_json
  [ "$(field rotation_works)" = false ]
  # it works again later (a fix in libinput or KWin): the mark goes
  prop event9 rotation "u 10"
  run "$BASS" mouse test-apply 10
  [ "$status" -eq 0 ]
  ! grep -q '046d:4086' "$STATE/mouse-rotation-ignored" || false
}

@test "rotation_supported false after prepare → status says so (no failure)" {
  g703 false
  ratbag_g703
  run "$BASS" mouse prepare
  [ "$status" -eq 0 ]
  # same session: the owner only has to log out
  status_json
  [ "$(field quirk)" = true ]
  [ "$(field rotation_supported)" = false ]
  [ "$(field relogin_needed)" = true ]
  [ "$(field rotation_works)" = null ]
  # a new session, and libinput still does not offer rotation: it broke
  export XDG_SESSION_ID=4
  status_json
  [ "$(field quirk)" = true ]
  [ "$(field rotation_supported)" = false ]
  [ "$(field relogin_needed)" = false ]
  run "$BASS" mouse status
  [ "$status" -eq 0 ]
  [[ "$output" == *"Rotation stopped working after an update"* ]]
  # test-apply refuses plainly
  run "$BASS" mouse test-apply 5
  [ "$status" -eq 3 ]
  # a session that works: no relogin, rotation available
  prop event9 supportsRotation "b true"
  status_json
  [ "$(field rotation_supported)" = true ]
  [ "$(field relogin_needed)" = false ]
}

@test "accel presets write the table values" {
  g703
  run "$BASS" mouse accel gentle
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  assert_called "$KW $G703 --key PointerAccelerationProfile -- 2"
  assert_called "$KW $G703 --key PointerAcceleration -- -0.5"
  assert_called "$SETP pointerAccelerationProfileAdaptive b true"
  assert_called "$SETP pointerAcceleration d -0.5"
  : >"$BASS_TEST_LOG"
  run "$BASS" mouse accel flat
  assert_called "$KW $G703 --key PointerAccelerationProfile -- 1"
  assert_called "$KW $G703 --key PointerAcceleration -- 0"
  assert_called "$SETP pointerAccelerationProfileFlat b true"
  assert_called "$SETP pointerAcceleration d 0"
  : >"$BASS_TEST_LOG"
  run "$BASS" mouse accel classic
  assert_called "$KW $G703 --key PointerAccelerationProfile -- 2"
  assert_called "$KW $G703 --key PointerAcceleration -- 0"
  run "$BASS" mouse accel turbo
  [ "$status" -eq 2 ]
  run "$BASS" mouse accel flat extra
  [ "$status" -eq 2 ]
  # status reads kcminputrc (KWin writes 3 decimals)
  kcm "PointerAcceleration=-0.500" "PointerAccelerationProfile=2"
  status_json
  [ "$(field accel)" = '"gentle"' ]
  rm "$KCM"
  kcm "PointerAcceleration=0.300" "PointerAccelerationProfile=2"
  status_json
  [ "$(field accel)" = '"custom"' ]
  # nothing in kcminputrc: the live values
  rm "$KCM"
  prop event9 pointerAccelerationProfileFlat "b true"
  status_json
  [ "$(field accel)" = '"flat"' ]
}

@test "test-begin makes the mouse flat live; test-end puts the owner's values back" {
  g703
  kcm "PointerAcceleration=-0.500" "PointerAccelerationProfile=2"
  run "$BASS" mouse test-begin
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  assert_called "$SETP pointerAccelerationProfileFlat b true"
  assert_called "$SETP pointerAcceleration d 0"
  # KWin writes kcminputrc itself when a live value changes
  rm "$KCM"
  kcm "PointerAcceleration=0.000" "PointerAccelerationProfile=1"
  status_json
  [ "$(field accel)" = '"gentle"' ]
  : >"$BASS_TEST_LOG"
  run "$BASS" mouse test-end
  [ "$status" -eq 0 ]
  assert_called "$SETP pointerAccelerationProfileAdaptive b true"
  assert_called "$SETP pointerAcceleration d -0.500"
  assert_called "$KW $G703 --key PointerAccelerationProfile -- 2"
  assert_called "$KW $G703 --key PointerAcceleration -- -0.500"
  [ ! -e "$STATE/mouse-test" ]
}

@test "piper button only for a mouse in libratbag's data" {
  g703
  status_json
  [ "$(field piper)" = false ]
  ratbag_g703
  status_json
  [ "$(field piper)" = true ]
  run "$BASS" mouse list --json
  [ "$status" -eq 0 ]
  # no daemon was asked
  ! grep -q 'ratbag' "$BASS_TEST_LOG" || false
}

@test "piper always stops ratbagd afterwards, even when piper fails" {
  run "$BASS" mouse piper
  [ "$status" -eq 0 ]
  assert_called "systemctl start ratbagd.service"
  assert_called "piper"
  assert_called "systemctl stop ratbagd.service"
  [ "$(grep -n . "$BASS_TEST_LOG" | grep -E 'systemctl stop|^[0-9]+:piper$' | cut -d: -f2- | tr '\n' '|')" = "piper|systemctl stop ratbagd.service|" ]
  : >"$BASS_TEST_LOG"
  echo "1" >"$FX/piper.rc"
  run "$BASS" mouse piper
  [ "$status" -eq 1 ]
  assert_called "systemctl stop ratbagd.service"
  # ratbagd could not be started: Piper still opens, the stop still runs
  : >"$BASS_TEST_LOG"
  rm "$FX/piper.rc"
  echo "1 start*" >"$FX/systemctl.rc"
  run "$BASS" mouse piper
  [ "$status" -eq 0 ]
  assert_called "piper"
  assert_called "systemctl stop ratbagd.service"
  # root half: no arguments, never enable
  run "$ROOT" ratbag-start now
  [ "$status" -eq 2 ]
  run "$ROOT" ratbag-stop now
  [ "$status" -eq 2 ]
  ! grep -q 'enable' "$BASS_TEST_LOG" || false
}

@test "bass-meta depends on piper and libratbag (ratbagd, maccel: units.bats NEVER_SHIPPED)" {
  deps=$(sed 's/#.*$//' "$BASS_REPO_DIR/packages/bass-meta/PKGBUILD" | awk '/^depends=\(/{b=1} b{print} b&&/\)/{exit}')
  [[ "$deps" == *"'piper'"* ]]
  [[ "$deps" == *"'libratbag'"* ]]
}

@test "test-end finds the mouse by its id after a reconnect (new eventN)" {
  g703
  kcm "PointerAcceleration=-0.500" "PointerAccelerationProfile=2"
  run "$BASS" mouse test-begin
  [ "$status" -eq 0 ]
  # reconnected: KWin now calls it event20
  rm "$FX"/busctl.event9.*
  kwin_devices event20
  mouse event20 "$G703" 1133 16518
  : >"$BASS_TEST_LOG"
  run "$BASS" mouse test-end
  [ "$status" -eq 0 ] || { echo "$output"; return 1; }
  assert_called "busctl --user -- set-property org.kde.KWin /org/kde/KWin/InputDevice/event20 org.kde.KWin.InputDevice pointerAccelerationProfileAdaptive b true"
  assert_called "$KW $G703 --key PointerAcceleration -- -0.500"
  [ ! -e "$STATE/mouse-test" ]
}

@test "test-end with KWin unreachable: kcminputrc restored, the saved values kept" {
  g703
  kcm "PointerAcceleration=-0.500" "PointerAccelerationProfile=2"
  run "$BASS" mouse test-begin
  [ "$status" -eq 0 ]
  echo "1 *" >"$FX/busctl.rc"
  : >"$BASS_TEST_LOG"
  run "$BASS" mouse test-end
  [ "$status" -eq 1 ]
  [[ "$output" == *"KWin could not be reached"* ]]
  assert_called "$KW $G703 --key PointerAccelerationProfile -- 2"
  assert_called "$KW $G703 --key PointerAcceleration -- -0.500"
  [ -f "$STATE/mouse-test" ]
  # KWin back: the next test-end finishes and removes the file
  rm "$FX/busctl.rc"
  run "$BASS" mouse test-end
  [ "$status" -eq 0 ]
  [ ! -e "$STATE/mouse-test" ]
}

@test "test-begin refuses a second mouse while a test is open" {
  kwin_devices event9 event15
  mouse event9 "$G703" 1133 16518
  mouse event15 "Razer DeathAdder" 5426 132
  run "$BASS" mouse test-begin --device event9
  [ "$status" -eq 0 ]
  run "$BASS" mouse test-begin --device event15
  [ "$status" -eq 1 ]
  [[ "$output" == *"test-end first"* ]]
  grep -qx 'ID=046d:4086' "$STATE/mouse-test"
  # the same mouse again keeps the first saved values
  run "$BASS" mouse test-begin --device event9
  [ "$status" -eq 0 ]
}

@test "relogin_needed without XDG_SESSION_ID uses the kernel session id" {
  g703
  unset XDG_SESSION_ID
  mkdir -p "$BASS_ROOT/proc/self"
  echo 7 >"$BASS_ROOT/proc/self/sessionid"
  run "$BASS" mouse prepare
  [ "$status" -eq 0 ]
  status_json
  [ "$(field relogin_needed)" = true ]
  echo 8 >"$BASS_ROOT/proc/self/sessionid"
  status_json
  [ "$(field relogin_needed)" = false ]
}

@test "a device name with a backslash is read from kcminputrc as it is" {
  kwin_devices event9
  mouse event9 'Odd\tMouse' 1133 16518
  mkdir -p "${KCM%/*}"
  printf '[Libinput][1133][16518][Odd\\tMouse]\nPointerAccelerationProfile=2\nPointerAcceleration=-0.5\n' >"$KCM"
  status_json
  [ "$(field accel)" = '"gentle"' ]
}

@test "mouse-quirk-remove does not rewrite a quirks file without a Bass section" {
  mkdir -p "${QUIRKS%/*}"
  printf '[Owner tablet]\nMatchName=*Wacom*' >"$QUIRKS"
  touch -d '2020-01-01' "$QUIRKS"
  before="$(stat -c '%i %Y' "$QUIRKS")"
  run "$ROOT" mouse-quirk-remove
  [ "$status" -eq 0 ]
  [ "$(stat -c '%i %Y' "$QUIRKS")" = "$before" ]
}

@test "bad usage exits 2" {
  run "$BASS" mouse
  [ "$status" -eq 2 ]
  run "$BASS" mouse bogus
  [ "$status" -eq 2 ]
  run "$BASS" mouse list extra
  [ "$status" -eq 2 ]
  run "$BASS" mouse piper --json extra
  [ "$status" -eq 2 ]
}
