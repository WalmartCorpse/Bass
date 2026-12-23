load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct"
  export XDG_RUNTIME_DIR=/run/user/1000
  export HOME=/home/tester
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  unset BASS_BOOST_PAUSE
}
teardown() {
  # kill any holder a test left behind
  local pf="$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid"
  [ -f "$pf" ] && kill "$(cat "$pf")" 2>/dev/null
  rm -rf "$FX"
  teardown_bass_env
}

kde_prev() { echo "$BASS_ROOT$HOME/.local/state/bass/boost-kde-prev"; }
state_file() { echo "$BASS_ROOT/run/bass/boost"; }
paused_file() { echo "$BASS_ROOT/run/user/1000/bass/boost-paused"; }

# hold_boost_lock <seconds>: another Boost change that has not finished
hold_boost_lock() {
  local rt="$BASS_ROOT/run/user/1000/bass"
  mkdir -p "$rt"
  bash -c 'exec 9>"$1"; flock 9; exec sleep "$2"' _ "$rt/boost.lock" "$1" 3>&- &
  HOLDER=$!
  for _ in $(seq 40); do flock -n "$rt/boost.lock" true || break; sleep 0.05; done
}

@test "boost on gives up on a lock held too long and changes nothing (a game must still start)" {
  command -v flock >/dev/null || skip "flock not installed"
  hold_boost_lock 20
  local start=$SECONDS
  BASS_BOOST_LOCK_WAIT=1 run "$BASS" boost on
  kill "$HOLDER" 2>/dev/null
  [ "$status" -ne 0 ]
  [ "$((SECONDS - start))" -lt 10 ]
  [[ "$output" == *"another Boost change is still running; Boost was not turned on"* ]]
  ! grep -q '^pkexec' "$BASS_TEST_LOG" || false
  ! grep -q '^powerprofilesctl set' "$BASS_TEST_LOG" || false
}

@test "boost off waits for the lock however long, so an undo is never lost" {
  command -v flock >/dev/null || skip "flock not installed"
  "$BASS" boost on
  : >"$BASS_TEST_LOG"
  hold_boost_lock 3
  BASS_BOOST_LOCK_WAIT=1 run "$BASS" boost off
  [ "$status" -eq 0 ]
  [ ! -e "$(state_file)" ] || [ "$(cat "$(state_file)")" != on ]
  grep -q '^pkexec-direct /usr/lib/bass/bass-root boost-off' "$BASS_TEST_LOG"
}

@test "boost on sets state and calls powerprofilesctl set performance" {
  run "$BASS" boost on
  [ "$status" -eq 0 ]
  [ "$(cat "$(state_file)")" = "on" ]
  assert_called "powerprofilesctl set performance"
  assert_called "pkexec-direct /usr/lib/bass/bass-root boost-on --sched --gpu-lock --fans"
}

@test "boost on starts gamemode system hold" {
  run "$BASS" boost on
  [ "$status" -eq 0 ]
  assert_called "gamemoderun sleep infinity"
  [ -f "$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid" ]
}

@test "boost on stops user units listed in BASS_BOOST_PAUSE (default bass-backup.timer)" {
  run "$BASS" boost on
  [ "$status" -eq 0 ]
  assert_called "systemctl --user stop bass-backup.timer"
  grep -qxF bass-backup.timer "$(paused_file)"
  : > "$BASS_TEST_LOG"
  BASS_BOOST_PAUSE="a.timer b.service" run "$BASS" boost on
  assert_called "systemctl --user stop a.timer"
  assert_called "systemctl --user stop b.service"
}

@test "BOOST_PAUSE in bass.conf overrides the default list" {
  mkdir -p "$BASS_ROOT$HOME/.config/bass"
  echo "BOOST_PAUSE=x.timer" >"$BASS_ROOT$HOME/.config/bass/bass.conf"
  run "$BASS" boost on
  assert_called "systemctl --user stop x.timer"
  ! grep -qF "stop bass-backup.timer" "$BASS_TEST_LOG" || false
}

@test "boost on skips units that are not active and does not record them" {
  echo "3 *is-active*" >"$FX/systemctl.rc"
  run "$BASS" boost on
  [ "$status" -eq 0 ]
  ! grep -qF "stop bass-backup.timer" "$BASS_TEST_LOG" || false
  [ ! -s "$(paused_file)" ]
}

@test "boost on twice keeps paused record and does not start a second holder" {
  # a live `sleep` stands in for the holder the first run started
  mkdir -p "$BASS_ROOT/run/user/1000/bass"
  sleep 300 3>&- &
  local hpid=$!
  echo "$hpid" >"$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid"
  run "$BASS" boost on
  echo "3 *is-active*" >"$FX/systemctl.rc"
  run "$BASS" boost on
  [ "$status" -eq 0 ]
  grep -qxF bass-backup.timer "$(paused_file)"
  [ "$(grep -cxF 'gamemoderun sleep infinity' "$BASS_TEST_LOG")" -eq 0 ]
  kill "$hpid"
  # and without a live holder the first run starts exactly one
  rm -f "$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid"
  : > "$BASS_TEST_LOG"
  run "$BASS" boost on
  [ "$(grep -cxF 'gamemoderun sleep infinity' "$BASS_TEST_LOG")" -eq 1 ]
}

@test "boost on applies KDE effect reduction and remembers previous value" {
  echo "0.5" >"$FX/kreadconfig6"
  run "$BASS" boost on
  assert_called "kwriteconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor 0"
  assert_called "qdbus6 org.kde.KWin /KWin reconfigure"
}

@test "boost on by hand locks NVIDIA graphics clocks to the maximum" {
  printf '210\n2520\n1500\n' >"$FX/nvidia-smi"
  run "$BASS" boost on
  assert_called "nvidia-smi -lgc 2520,2520"
  # a game's Boost locks only when the game asks for it (1.4)
  "$BASS" boost off
  : >"$BASS_TEST_LOG"
  run "$BASS" boost on --game
  ! grep -q -- '-lgc' "$BASS_TEST_LOG" || false
}

@test "boost off restores balanced, restarts paused units, unlocks clocks" {
  printf '210\n2520\n' >"$FX/nvidia-smi"
  "$BASS" boost on
  : > "$BASS_TEST_LOG"
  run "$BASS" boost off
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root boost-off"
  assert_called "powerprofilesctl set balanced"
  assert_called "nvidia-smi -rgc"
  assert_called "systemctl --user start bass-backup.timer"
  assert_called "kwriteconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor --delete"
  [ ! -e "$(state_file)" ]
  [ ! -e "$(paused_file)" ]
  [ ! -e "$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid" ]
}

@test "boost off restores the previous KDE animation factor" {
  echo "0.5" >"$FX/kreadconfig6"
  "$BASS" boost on
  : > "$BASS_TEST_LOG"
  run "$BASS" boost off
  assert_called "kwriteconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor 0.5"
}

@test "boost off only restarts units that boost on stopped" {
  echo "3 *is-active*" >"$FX/systemctl.rc"
  "$BASS" boost on
  : > "$BASS_TEST_LOG"
  run "$BASS" boost off
  [ "$status" -eq 0 ]
  ! grep -qF "systemctl --user start" "$BASS_TEST_LOG" || false
}

@test "boost off with no state exits 0 and restores defaults" {
  run "$BASS" boost off
  [ "$status" -eq 0 ]
  assert_called "powerprofilesctl set balanced"
  ! grep -qF "systemctl --user start" "$BASS_TEST_LOG" || false
  run "$BASS" boost off
  [ "$status" -eq 0 ]
}

@test "boost off kills the gamemode holder it recorded" {
  mkdir -p "$BASS_ROOT/run/user/1000/bass"
  sleep 300 3>&- &
  local pid=$!
  echo "$pid" >"$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid"
  run "$BASS" boost off
  [ "$status" -eq 0 ]
  sleep 0.2
  ! kill -0 "$pid" 2>/dev/null || false
}

@test "boost off does not kill a recycled pid that is not a sleep holder" {
  mkdir -p "$BASS_ROOT/run/user/1000/bass"
  tail -f /dev/null & # a live process that is not a sleep holder
  local pid=$!
  echo "$pid" >"$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid"
  run "$BASS" boost off
  [ "$status" -eq 0 ]
  kill -0 "$pid" 2>/dev/null
  kill "$pid" 2>/dev/null || true
}

@test "status --json reports true when on and false after state dir wiped" {
  "$BASS" boost on
  run "$BASS" boost status --json
  echo "$output" | jq -e '.boost == true'
  rm -rf "$BASS_ROOT/run/bass"
  run "$BASS" boost status --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.boost == false'
  [ "$(echo "$output" | jq -c 'keys')" = '["boost","key"]' ]
}

@test "status human output" {
  run "$BASS" boost status
  [ "$status" -eq 0 ]
  [[ "$output" == *off* ]]
  "$BASS" boost on
  run "$BASS" boost status
  [[ "$output" == *on* ]]
}

@test "bass_boost_is_on is usable when boost.sh is sourced" {
  run bash -c '. "$BASS_LIB/common.sh"; . "$BASS_LIB/boost.sh"; bass_boost_is_on'
  [ "$status" -eq 1 ]
  "$BASS" boost on
  run bash -c '. "$BASS_LIB/common.sh"; . "$BASS_LIB/boost.sh"; bass_boost_is_on'
  [ "$status" -eq 0 ]
}

@test "bad action exits 2" {
  run "$BASS" boost sideways
  [ "$status" -eq 2 ]
  run "$BASS" boost
  [ "$status" -eq 2 ]
}

@test "missing tools are skipped with a note and exit 0" {
  local bin; bin="$(mktemp -d)"
  local t
  for t in "$BASS_REPO_DIR"/tests/stubs/*; do
    case "$(basename "$t")" in gamemoderun|nvidia-smi|kwriteconfig6|kreadconfig6|qdbus6|README.md|fixtures) ;; *) ln -s "$t" "$bin/" ;; esac
  done
  for t in basename bash env cat mkdir rm printf grep kill sleep dirname readlink id sort tail head setsid nohup mktemp sed; do
    ln -s "$(command -v "$t")" "$bin/" 2>/dev/null || true
  done
  PATH="$bin" run "$BASS" boost on
  [ "$status" -eq 0 ]
  [[ "$output" == *skipping* ]]
  assert_called "powerprofilesctl set performance"
  PATH="$bin" run "$BASS" boost off
  [ "$status" -eq 0 ]
  rm -rf "$bin"
}

@test "boost on fails with exit 1 and pauses nothing when the privileged step fails" {
  export BASS_PKEXEC=false
  run "$BASS" boost on
  [ "$status" -eq 1 ]
  ! grep -qF "systemctl --user stop" "$BASS_TEST_LOG" || false
}

@test "bass-root keeps the stub PATH when BASS_ROOT is set" {
  run "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root" boost-off
  [ "$status" -eq 0 ]
  assert_called "powerprofilesctl set balanced"
}

@test "KDE previous value is stored persistently, not in the runtime dir" {
  echo "0.5" >"$FX/kreadconfig6"
  "$BASS" boost on
  [ "$(cat "$(kde_prev)")" = "0.5" ]
  [ ! -e "$BASS_ROOT/run/user/1000/bass/boost-kde-prev" ]
}

@test "XDG_STATE_HOME is respected for the KDE previous value" {
  export XDG_STATE_HOME=/custom/state
  echo "0.5" >"$FX/kreadconfig6"
  "$BASS" boost on
  [ -f "$BASS_ROOT/custom/state/bass/boost-kde-prev" ]
}

@test "reboot simulation: restore-session restores the KDE value" {
  echo "0.5" >"$FX/kreadconfig6"
  "$BASS" boost on
  rm -rf "$BASS_ROOT/run"   # /run and XDG_RUNTIME_DIR are tmpfs
  : > "$BASS_TEST_LOG"
  run "$BASS" boost restore-session
  [ "$status" -eq 0 ]
  assert_called "kwriteconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor 0.5"
  [ ! -e "$(kde_prev)" ]
}

@test "restore-session deletes the key when it was unset before boost" {
  "$BASS" boost on
  rm -rf "$BASS_ROOT/run"
  run "$BASS" boost restore-session
  assert_called "kwriteconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor --delete"
}

@test "restore-session does nothing while boost is on or with no prev file" {
  run "$BASS" boost restore-session
  [ "$status" -eq 0 ]
  ! grep -q kwriteconfig6 "$BASS_TEST_LOG" || false
  echo "0.5" >"$FX/kreadconfig6"
  "$BASS" boost on
  : > "$BASS_TEST_LOG"
  run "$BASS" boost restore-session
  ! grep -q kwriteconfig6 "$BASS_TEST_LOG" || false
  [ -f "$(kde_prev)" ]
}

@test "boost on never records 0 as previous when a prev file exists" {
  mkdir -p "${BASS_ROOT}$HOME/.local/state/bass"
  echo "0.5" >"$(kde_prev)"
  echo "0" >"$FX/kreadconfig6"
  "$BASS" boost on
  [ "$(cat "$(kde_prev)")" = "0.5" ]
}

@test "boost-reset sets balanced only when marker exists and boost is off" {
  "$BASS" boost on
  [ -f "$BASS_ROOT/var/lib/bass/boost-profile-set" ]
  rm -rf "$BASS_ROOT/run"   # reboot: state gone, /var persists
  : > "$BASS_TEST_LOG"
  run "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root" boost-reset
  [ "$status" -eq 0 ]
  assert_called "powerprofilesctl set balanced"
  [ ! -e "$BASS_ROOT/var/lib/bass/boost-profile-set" ]
}

@test "boost-reset with no marker makes no powerprofilesctl call" {
  run "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root" boost-reset
  [ "$status" -eq 0 ]
  ! grep -q powerprofilesctl "$BASS_TEST_LOG" || false
}

@test "boost-reset leaves the profile alone while boost is on" {
  "$BASS" boost on
  : > "$BASS_TEST_LOG"
  run "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root" boost-reset
  ! grep -q powerprofilesctl "$BASS_TEST_LOG" || false
  [ -f "$BASS_ROOT/var/lib/bass/boost-profile-set" ]
}

@test "boost off removes the profile marker" {
  "$BASS" boost on
  "$BASS" boost off
  [ ! -e "$BASS_ROOT/var/lib/bass/boost-profile-set" ]
}

@test "systemd units are shipped and installed by the PKGBUILD" {
  local d="$BASS_REPO_DIR/packages/bass-cli"
  grep -q 'boost-reset' "$d/systemd/bass-boost-reset.service"
  grep -q 'After=power-profiles-daemon.service' "$d/systemd/bass-boost-reset.service"
  grep -q 'WantedBy=multi-user.target' "$d/systemd/bass-boost-reset.service"
  grep -q 'restore-session' "$d/systemd/bass-boost-restore.service"
  grep -q 'bass-boost-reset.service' "$d/PKGBUILD"
  grep -q 'bass-boost-restore.service' "$d/PKGBUILD"
}

@test "boost-reset keeps the marker when setting balanced fails" {
  "$BASS" boost on
  rm -rf "$BASS_ROOT/run"
  echo "1 set balanced" >"$FX/powerprofilesctl.rc"
  run "$BASS_REPO_DIR/packages/bass-cli/libexec/bass-root" boost-reset
  [ "$status" -eq 0 ]
  [ -f "$BASS_ROOT/var/lib/bass/boost-profile-set" ]
}

@test "preset files enable the units and PKGBUILD installs them plus the .install" {
  local d="$BASS_REPO_DIR/packages/bass-cli"
  grep -qxF 'enable bass-boost-reset.service' "$d/systemd/80-bass.preset"
  grep -qxF 'enable bass-boost-restore.service' "$d/systemd/80-bass-user.preset"
  grep -q 'system-preset/80-bass.preset' "$d/PKGBUILD"
  grep -q 'user-preset/80-bass.preset' "$d/PKGBUILD"
  grep -q "^install=bass-cli.install" "$d/PKGBUILD"
  grep -q 'systemctl preset bass-boost-reset.service' "$d/bass-cli.install"
  grep -q 'systemctl --global preset bass-boost-restore.service' "$d/bass-cli.install"
  grep -q 'post_upgrade' "$d/bass-cli.install"
}

# ---- boost toggle (Meta+Shift+B, panel button) ---------------------------------

OSD="qdbus6 org.kde.plasmashell /org/kde/osdService org.kde.osdService.showText"
install_boost_sounds() {
  local br="$BASS_REPO_DIR/packages/bass-branding" s d m
  while read -r s d m; do
    case "$d" in */bass-boost-*.oga) install -Dm644 "$br/$s" "$BASS_ROOT$d" ;; esac
  done <"$br/files.manifest"
}
wait_called() {
  local i
  for i in $(seq 1 40); do
    grep -qxF -- "$1" "$BASS_TEST_LOG" && return 0
    sleep 0.05
  done
  assert_called "$1"
}

@test "boost toggle turns Boost on, shows the OSD and plays the sound" {
  install_boost_sounds
  run "$BASS" boost toggle
  [ "$status" -eq 0 ]
  [ "$(cat "$(state_file)")" = "on" ]
  assert_called "$OSD bass-boost-on Bass Boost on"
  wait_called "pw-play $BASS_ROOT/usr/share/sounds/Bass/stereo/bass-boost-on.oga"
}

@test "boost toggle turns Boost off again, with its OSD and sound" {
  install_boost_sounds
  "$BASS" boost on
  : >"$BASS_TEST_LOG"
  run "$BASS" boost toggle
  [ "$status" -eq 0 ]
  [ ! -f "$(state_file)" ] || [ "$(cat "$(state_file)")" != "on" ]
  assert_called "$OSD bass-boost-off Bass Boost off"
  wait_called "pw-play $BASS_ROOT/usr/share/sounds/Bass/stereo/bass-boost-off.oga"
}

@test "boost toggle by hand takes Boost over from a game" {
  mkdir -p "$BASS_ROOT/run/user/1000/bass/game-boost"
  : >"$BASS_ROOT/run/user/1000/bass/game-boost.owned"
  run "$BASS" boost toggle
  [ "$status" -eq 0 ]
  # the game that turned Boost on no longer turns it off when it exits
  [ ! -e "$BASS_ROOT/run/user/1000/bass/game-boost.owned" ]
}

@test "boost toggle that fails says so on screen and exits 1" {
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec"
  echo "126 *" >"$FX/pkexec.rc"
  run "$BASS" boost toggle
  [ "$status" -eq 1 ]
  assert_called "$OSD bass-boost-off Bass Boost couldn't turn on"
  if grep -qF "$OSD bass-boost-on" "$BASS_TEST_LOG"; then return 1; fi
}

@test "bass_osd is a silent no-op without qdbus6 or without plasmashell" {
  run env -i HOME=/tmp PATH=/nonexistent /bin/bash -c 'source "$1/packages/bass-cli/lib/common.sh"; bass_osd bass-boost-on "Bass Boost on"' _ "$BASS_REPO_DIR"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
  echo "1 *" >"$FX/qdbus6.rc"
  run bash -c 'source "$1/packages/bass-cli/lib/common.sh"; bass_osd bass-boost-on "Bass Boost on"' _ "$BASS_REPO_DIR"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
  assert_called "$OSD bass-boost-on Bass Boost on"
}

@test "bass_osd falls back to qdbus (Qt 5) when qdbus6 is missing" {
  local bin
  bin="$(mktemp -d)"
  ln -s "$BASS_REPO_DIR/tests/stubs/qdbus6" "$bin/qdbus"
  local t
  for t in env timeout bash basename dirname readlink cat; do ln -s "$(command -v "$t")" "$bin/$t"; done
  run env PATH="$bin" /bin/bash -c 'source "$1/packages/bass-cli/lib/common.sh"; bass_osd bass-boost-off "Bass Boost off"' _ "$BASS_REPO_DIR"
  rm -rf "$bin"
  [ "$status" -eq 0 ]
  assert_called "qdbus org.kde.plasmashell /org/kde/osdService org.kde.osdService.showText bass-boost-off Bass Boost off"
}

@test "the Boost shortcut: one desktop file for kglobalaccel and the panel" {
  local f="$BASS_REPO_DIR/packages/bass-cli/kglobalaccel/org.bass.boost-toggle.desktop"
  [ -f "$f" ]
  grep -qx 'Type=Application' "$f"
  grep -qx 'Exec=bass boost toggle' "$f"
  grep -qx 'X-KDE-Shortcuts=Meta+Shift+B' "$f"
  grep -qx 'Icon=bass-boost-on' "$f"
  grep -qx 'StartupNotify=false' "$f"
  # kglobalacceld skips NoDisplay files in kglobalaccel/
  if grep -qi '^NoDisplay=true' "$f"; then return 1; fi
  if command -v desktop-file-validate >/dev/null; then desktop-file-validate "$f"; fi
  local pb="$BASS_REPO_DIR/packages/bass-cli/PKGBUILD"
  grep -qF '"$src/kglobalaccel/org.bass.boost-toggle.desktop" "$pkgdir/usr/share/kglobalaccel/org.bass.boost-toggle.desktop"' "$pb"
  grep -qF '"$src/kglobalaccel/org.bass.boost-toggle.desktop" "$pkgdir/usr/share/applications/org.bass.boost-toggle.desktop"' "$pb"
}

@test "boost usage lists toggle" {
  run "$BASS" boost
  [ "$status" -eq 2 ]
  [[ "$output" == *toggle* ]]
}

@test "a failed boost toggle keeps a game's Boost marker" {
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec"
  echo "126 *" >"$FX/pkexec.rc"
  mkdir -p "$BASS_ROOT/run/user/1000/bass/game-boost"
  : >"$BASS_ROOT/run/user/1000/bass/game-boost.owned"
  run "$BASS" boost toggle
  [ "$status" -eq 1 ]
  [ -e "$BASS_ROOT/run/user/1000/bass/game-boost.owned" ]
}

@test "a second boost toggle while one is in progress does nothing (exit 0)" {
  command -v flock >/dev/null || skip "flock not installed"
  local rt="$BASS_ROOT/run/user/1000/bass"
  mkdir -p "$rt"
  bash -c 'exec 9>"$1"; flock 9; exec sleep 3' _ "$rt/toggle.lock" 3>&- &
  local holder=$!
  for _ in $(seq 40); do flock -n "$rt/toggle.lock" true || break; sleep 0.05; done
  run "$BASS" boost toggle
  kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null || true
  [ "$status" -eq 0 ]
  [ ! -s "$BASS_TEST_LOG" ] || { cat "$BASS_TEST_LOG" >&2; return 1; }
  [ ! -f "$(state_file)" ]
  # free again: the next press works
  run "$BASS" boost toggle
  [ "$status" -eq 0 ]
  [ "$(cat "$(state_file)")" = "on" ]
}

@test "the Boost GameMode holder does not keep the toggle lock" {
  command -v flock >/dev/null || skip "flock not installed"
  mkdir -p "$BASS_ROOT/bin"
  printf '#!/usr/bin/env bash\nexec "$@"\n' >"$BASS_ROOT/bin/gamemoderun"
  chmod +x "$BASS_ROOT/bin/gamemoderun"
  PATH="$BASS_ROOT/bin:$PATH" run "$BASS" boost toggle 3>&-
  [ "$status" -eq 0 ]
  local pf="$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid"
  for _ in $(seq 20); do [ "$(cat "/proc/$(cat "$pf")/comm" 2>/dev/null)" = sleep ] && break; sleep 0.05; done
  [ "$(cat "/proc/$(cat "$pf")/comm")" = sleep ]
  flock -n "$BASS_ROOT/run/user/1000/bass/toggle.lock" true
}


@test "status --json reports the Boost key: the one the owner set, else the shipped default" {
  install -Dm644 "$BASS_REPO_DIR/packages/bass-cli/kglobalaccel/org.bass.boost-toggle.desktop" \
    "$BASS_ROOT/usr/share/kglobalaccel/org.bass.boost-toggle.desktop"
  run "$BASS" boost status --json
  echo "$output" | jq -e '.key == "Meta+Shift+B"'
  assert_called "kreadconfig6 --file kglobalshortcutsrc --group services --group org.bass.boost-toggle.desktop --key _launch"
  echo "Meta+Ctrl+B" >"$FX/kreadconfig6"
  run "$BASS" boost status --json
  echo "$output" | jq -e '.key == "Meta+Ctrl+B"'
  rm "$FX/kreadconfig6" "$BASS_ROOT/usr/share/kglobalaccel/org.bass.boost-toggle.desktop"
  run "$BASS" boost status --json
  echo "$output" | jq -e '.key == "none"'
}

# --- 1.5: the login-time sound update ------------------------------------------

# hear-better on as it was without bass-hrtf, then the log emptied
hear_kemar() {
  install -Dm644 /dev/null "$BASS_ROOT/usr/share/libmysofa/MIT_KEMAR_normal_pinna.sofa"
  "$BASS" audio hear on >/dev/null
  PWF="$BASS_ROOT$HOME/.config/pipewire/pipewire.conf.d/60-bass-hear.conf"
  : >"$BASS_TEST_LOG"
}
ku100_install() { install -Dm644 /dev/null "$BASS_ROOT/usr/share/bass/hrtf/sadie-ii-ku100-48k.sofa"; }
restarts() { grep -c '^systemctl --user restart pipewire' "$BASS_TEST_LOG" || true; }

@test "1.5: restore-session rewrites a stale 7.1 drop-in and restarts sound once" {
  hear_kemar
  ku100_install
  run "$BASS" boost restore-session
  [ "$status" -eq 0 ]
  grep -q 'sadie-ii-ku100-48k.sofa' "$PWF"
  ! grep -q MIT_KEMAR "$PWF" || false
  [ "$(restarts)" -eq 1 ]
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.head == "ku100" and .head_pending == false'
  run "$BASS" boost restore-session
  [ "$(restarts)" -eq 1 ]
}

@test "1.5: restore-session does not restart sound when nothing is stale, or hear-better is off" {
  run "$BASS" boost restore-session
  [ "$status" -eq 0 ]
  [ "$(restarts)" -eq 0 ]
  hear_kemar
  run "$BASS" boost restore-session
  [ "$status" -eq 0 ]
  [ "$(restarts)" -eq 0 ]
}

@test "1.5: restore-session records the head PipeWire loaded at login" {
  hear_kemar
  ku100_install
  "$BASS" audio hear migrate >/dev/null
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.head_pending == true'
  # logged in again: PipeWire started with the rewritten drop-in
  : >"$BASS_TEST_LOG"
  "$BASS" boost restore-session
  [ "$(restarts)" -eq 0 ]
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.head_pending == false'
}

@test "1.5: a failed sound update does not stop the rest of restore-session" {
  hear_kemar
  ku100_install
  echo "0.5" >"$FX/kreadconfig6"
  "$BASS" boost on
  rm -rf "$BASS_ROOT/run"
  : >"$BASS_TEST_LOG"
  mkdir "$FX/bin"
  printf '#!/bin/sh\nexit 1\n' >"$FX/bin/mktemp"
  chmod +x "$FX/bin/mktemp"
  PATH="$FX/bin:$PATH" run "$BASS" boost restore-session
  [ "$status" -eq 0 ]
  [[ "$output" == *"could not write"* ]]
  grep -q MIT_KEMAR "$PWF"
  [ "$(restarts)" -eq 0 ]
  assert_called "kwriteconfig6 --file kdeglobals --group KDE --key AnimationDurationFactor 0.5"
}
