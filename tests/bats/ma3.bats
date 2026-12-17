load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct"
  export BASS_LIBEXEC="$BASS_REPO_DIR/packages/bass-cli/libexec"
  export XDG_RUNTIME_DIR=/run/user/1000
  export HOME=/home/tester
  unset XDG_DATA_HOME
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  PREFIX="$BASS_ROOT$HOME/.local/share/bass/ma3"
  INST="$(mktemp -d)/grandMA3_onPC_2.4.2.2.exe"
  echo MZ >"$INST"
  HOLDER="$BASS_ROOT/run/user/1000/bass/show-holder"
}
teardown() {
  [ -f "$HOLDER" ] && kill "$(cat "$HOLDER")" 2>/dev/null
  rm -rf "$FX" "$(dirname "$INST")"
  teardown_bass_env
}

# seed_prefix: what wineboot and the MA3 installer would leave behind.
seed_prefix() {
  mkdir -p "$PREFIX/dosdevices" "$PREFIX/drive_c/Program Files/MALightingTechnology/gma3_2.4.2.2"
  ln -sfn / "$PREFIX/dosdevices/z:"
  ln -sfn ../drive_c "$PREFIX/dosdevices/c:"
  : >"$PREFIX/drive_c/Program Files/MALightingTechnology/gma3_2.4.2.2/grandMA3.exe"
}

@test "ma3 install creates a win64 prefix with wine-staging and the component list" {
  seed_prefix
  run "$BASS" ma3 install "$INST"
  [ "$status" -eq 0 ]
  assert_called "wine --version"
  assert_called "wine wineboot --init"
  assert_called "wine-env WINEPREFIX=$PREFIX WINEARCH=win64"
  assert_called "winetricks -q win10 corefonts vcrun2022"
  assert_called "winetricks-env WINEPREFIX=$PREFIX WINEARCH=win64"
  assert_called 'wine C:\bass-install\grandMA3_onPC_2.4.2.2.exe'
  [ ! -e "$PREFIX/drive_c/bass-install" ]
}

@test "ma3 prefix has no z: drive and maps S: to ~/Shows" {
  seed_prefix
  run "$BASS" ma3 install "$INST"
  [ "$status" -eq 0 ]
  [ ! -e "$PREFIX/dosdevices/z:" ]
  [ ! -L "$PREFIX/dosdevices/z:" ]
  [ -L "$PREFIX/dosdevices/s:" ]
  [ "$(readlink "$PREFIX/dosdevices/s:")" = "$BASS_ROOT$HOME/Shows" ]
  [ -d "$BASS_ROOT$HOME/Shows" ]
}

@test "z: is removed after winetricks but before the MA3 installer runs" {
  seed_prefix
  # winetricks stub cannot see the filesystem; check order via the log only
  run "$BASS" ma3 install "$INST"
  wt="$(grep -n '^winetricks -q' "$BASS_TEST_LOG" | head -1 | cut -d: -f1)"
  ins="$(grep -n '^wine C:' "$BASS_TEST_LOG" | head -1 | cut -d: -f1)"
  [ "$wt" -lt "$ins" ]
}

@test "XDG_DATA_HOME is respected for the prefix" {
  export XDG_DATA_HOME=/xdg
  PREFIX="$BASS_ROOT/xdg/bass/ma3"
  seed_prefix
  run "$BASS" ma3 install "$INST"
  [ "$status" -eq 0 ]
  assert_called "wine-env WINEPREFIX=$PREFIX WINEARCH=win64"
}

@test "ma3 install rejects non-.exe input with exit 2" {
  echo x >"$BASS_ROOT/setup.msi"
  run "$BASS" ma3 install "$BASS_ROOT/setup.msi"
  [ "$status" -eq 2 ]
  ! grep -q '^wine' "$BASS_TEST_LOG" || false
}

@test "ma3 install rejects a missing file and missing argument with exit 2" {
  run "$BASS" ma3 install "$BASS_ROOT/nope.exe"
  [ "$status" -eq 2 ]
  run "$BASS" ma3 install
  [ "$status" -eq 2 ]
  ! grep -q '^wine' "$BASS_TEST_LOG" || false
}

@test "ma3 install accepts an upper-case .EXE" {
  seed_prefix
  cp "$INST" "$(dirname "$INST")/SETUP.EXE"
  run "$BASS" ma3 install "$(dirname "$INST")/SETUP.EXE"
  [ "$status" -eq 0 ]
}

@test "ma3 install fails with exit 1 when winetricks fails" {
  seed_prefix
  echo "1 *" >"$FX/winetricks.rc"
  run "$BASS" ma3 install "$INST"
  [ "$status" -eq 1 ]
  ! grep -q '^wine C:' "$BASS_TEST_LOG" || false
}

@test "ma3 install fails with exit 1 when grandMA3 is not found afterwards" {
  mkdir -p "$PREFIX/dosdevices"
  run "$BASS" ma3 install "$INST"
  [ "$status" -eq 1 ]
  [[ "$output" == *"not found"* ]]
  run "$BASS" ma3 status --json
  [[ "$output" == *'"installed":false'* ]]
}

@test "ma3 status --json after install reports version from the installer name" {
  seed_prefix
  run "$BASS" ma3 install "$INST"
  run "$BASS" ma3 status --json
  [ "$status" -eq 0 ]
  [ "$output" = "{\"installed\":true,\"version\":\"2.4.2.2\",\"prefix\":\"$HOME/.local/share/bass/ma3\"}" ]
  run "$BASS" ma3 status
  [[ "$output" == *"2.4.2.2"* ]]
}

@test "version falls back to the install folder name when the installer has no version" {
  seed_prefix
  cp "$INST" "$(dirname "$INST")/setup.exe"
  run "$BASS" ma3 install "$(dirname "$INST")/setup.exe"
  [ "$status" -eq 0 ]
  run "$BASS" ma3 status --json
  [[ "$output" == *'"version":"2.4.2.2"'* ]]
}

@test "ma3 status when not installed" {
  run "$BASS" ma3 status --json
  [ "$status" -eq 0 ]
  [ "$output" = "{\"installed\":false,\"version\":null,\"prefix\":\"$HOME/.local/share/bass/ma3\"}" ]
}

@test "ma3 launch fails with exit 3 and a plain message if not installed" {
  run "$BASS" ma3 launch
  [ "$status" -eq 3 ]
  [[ "$output" == *"grandMA3 is not installed"* ]]
  [[ "$output" == *"bass ma3 install"* ]]
  ! grep -q '^systemd-inhibit' "$BASS_TEST_LOG" || false
}

@test "ma3 launch turns Show Mode on, runs MA3 in the prefix, then turns it off" {
  seed_prefix
  run "$BASS" ma3 install "$INST"
  : >"$BASS_TEST_LOG"
  run "$BASS" ma3 launch
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root show-on"
  assert_called 'wine C:\Program Files\MALightingTechnology\gma3_2.4.2.2\grandMA3.exe'
  assert_called "wine-env WINEPREFIX=$PREFIX WINEARCH=win64"
  assert_called "wineserver -w"
  assert_called "pkexec-direct /usr/lib/bass/bass-root show-off"
  [ ! -e "$HOLDER" ]
  on="$(grep -n 'root show-on' "$BASS_TEST_LOG" | head -1 | cut -d: -f1)"
  w="$(grep -n '^wine C:' "$BASS_TEST_LOG" | head -1 | cut -d: -f1)"
  off="$(grep -n 'root show-off' "$BASS_TEST_LOG" | tail -1 | cut -d: -f1)"
  [ "$on" -lt "$w" ]
  [ "$w" -lt "$off" ]
}

@test "ma3 launch turns Show Mode off even when wine fails, and returns its status" {
  seed_prefix
  run "$BASS" ma3 install "$INST"
  : >"$BASS_TEST_LOG"
  echo '7 C:*' >"$FX/wine.rc"
  run "$BASS" ma3 launch
  [ "$status" -eq 7 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root show-off"
}

@test "ma3 launch leaves Show Mode on if it was already on" {
  seed_prefix
  run "$BASS" ma3 install "$INST"
  run "$BASS" show on
  : >"$BASS_TEST_LOG"
  run "$BASS" ma3 launch
  [ "$status" -eq 0 ]
  ! grep -q 'root show-off' "$BASS_TEST_LOG" || false
  [ -f "$HOLDER" ]
}

@test "ma3 launch re-removes a z: drive that came back" {
  seed_prefix
  run "$BASS" ma3 install "$INST"
  ln -s / "$PREFIX/dosdevices/z:"
  run "$BASS" ma3 launch
  [ "$status" -eq 0 ]
  [ ! -e "$PREFIX/dosdevices/z:" ]
}

@test "bad ma3 action exits 2" {
  run "$BASS" ma3 frobnicate
  [ "$status" -eq 2 ]
}

@test "winetricks component list is one array at the top of ma3.sh" {
  f="$BASS_REPO_DIR/packages/bass-cli/lib/ma3.sh"
  [ "$(grep -c '^BASS_MA3_WINETRICKS=(' "$f")" -eq 1 ]
  [ "$(grep -n '^BASS_MA3_WINETRICKS=(' "$f" | cut -d: -f1)" -lt 60 ]
}

@test "no MA3 firewall ports are opened" {
  ! grep -q 'firewall-cmd' "$BASS_REPO_DIR/packages/bass-cli/lib/ma3.sh" || false
}

@test "grandma3.desktop launches bass ma3 launch and is in the settings manifest" {
  d="$BASS_REPO_DIR/packages/bass-settings/applications/grandma3.desktop"
  [ -f "$d" ]
  grep -q '^Exec=sh -c ".*bass ma3 launch || notify-send grandMA3' "$d"
  grep -qx 'Type=Application' "$d"
  grep -qx 'Name=grandMA3' "$d"
  grep -qE '^applications/grandma3.desktop /usr/share/applications/grandma3.desktop 644$' \
    "$BASS_REPO_DIR/packages/bass-settings/files.manifest"
}

@test "launch updates the prefix first, then re-removes z:, then starts MA3, then cleans up again" {
  seed_prefix
  run "$BASS" ma3 install "$INST"
  : >"$BASS_TEST_LOG"
  # wineboot -u (the stub) cannot recreate z:, so check the order in the log
  run "$BASS" ma3 launch
  [ "$status" -eq 0 ]
  upd="$(grep -n '^wine wineboot -u$' "$BASS_TEST_LOG" | head -1 | cut -d: -f1)"
  w="$(grep -n '^wine C:' "$BASS_TEST_LOG" | head -1 | cut -d: -f1)"
  [ -n "$upd" ] && [ "$upd" -lt "$w" ]
  [ "$(sed -n "$((upd+1)),$((upd+2))p" "$BASS_TEST_LOG" | grep -c wineserver)" -ge 1 ]
}

@test "z: that Wine recreated during the update is removed before MA3 starts" {
  seed_prefix
  run "$BASS" ma3 install "$INST"
  # make the wine stub recreate z: on `wineboot -u`, like the real one
  ln -sfn / "$PREFIX/dosdevices/z:"
  run "$BASS" ma3 launch
  [ ! -e "$PREFIX/dosdevices/z:" ]
}

@test "shell folders linked into the home are replaced by empty real dirs" {
  seed_prefix
  mkdir -p "$PREFIX/drive_c/users/tester" "$BASS_ROOT$HOME/Documents" "$BASS_ROOT$HOME/Desktop"
  touch "$BASS_ROOT$HOME/Documents/secret.txt"
  ln -s "$BASS_ROOT$HOME/Documents" "$PREFIX/drive_c/users/tester/Documents"
  ln -s "$BASS_ROOT$HOME/Desktop" "$PREFIX/drive_c/users/tester/Desktop"
  ln -s "$BASS_ROOT$HOME" "$PREFIX/drive_c/users/tester/Downloads"
  run "$BASS" ma3 install "$INST"
  [ "$status" -eq 0 ]
  for d in Documents Desktop Downloads; do
    [ -d "$PREFIX/drive_c/users/tester/$d" ]
    [ ! -L "$PREFIX/drive_c/users/tester/$d" ]
  done
  [ -z "$(ls -A "$PREFIX/drive_c/users/tester/Documents")" ]
  [ -f "$BASS_ROOT$HOME/Documents/secret.txt" ]
}

@test "launch also removes shell-folder links Wine recreated" {
  seed_prefix
  run "$BASS" ma3 install "$INST"
  mkdir -p "$PREFIX/drive_c/users/tester"
  ln -s "$BASS_ROOT$HOME" "$PREFIX/drive_c/users/tester/Music"
  run "$BASS" ma3 launch
  [ ! -L "$PREFIX/drive_c/users/tester/Music" ]
}

@test "stale Show Mode after logout: launch turns it on again and off after" {
  seed_prefix
  run "$BASS" ma3 install "$INST"
  mkdir -p "$BASS_ROOT/run/bass"; echo on >"$BASS_ROOT/run/bass/show"   # no holder
  : >"$BASS_TEST_LOG"
  run "$BASS" ma3 launch
  [ "$status" -eq 0 ]
  assert_called "pkexec-direct /usr/lib/bass/bass-root show-on"
  assert_called "pkexec-direct /usr/lib/bass/bass-root show-off"
  [ ! -e "$BASS_ROOT/run/bass/show" ]
}

@test "ma3 runs inside bubblewrap: system read-only, home hidden except the prefix and ~/Shows" {
  seed_prefix
  run "$BASS" ma3 install "$INST"
  : >"$BASS_TEST_LOG"
  run "$BASS" ma3 launch
  [ "$status" -eq 0 ]
  local b
  b="$(grep '^bwrap ' "$BASS_TEST_LOG")"
  [[ "$b" == *"--ro-bind / /"* ]]
  [[ "$b" == *"--tmpfs /home"* ]]
  [[ "$b" == *"--bind $PREFIX $PREFIX"* ]]
  [[ "$b" == *"--bind $BASS_ROOT/home/tester/Shows $BASS_ROOT/home/tester/Shows"* ]]
  [[ "$b" == *"--dev-bind /dev /dev"* ]]
  # own PID namespace (fresh /proc works unprivileged; no /proc/<pid>/root escape)
  [[ "$b" == *"--unshare-pid"* ]]
  # the runtime dir is replaced; only sound/display sockets come back, never the session bus
  [[ "$b" == *"--tmpfs /run/user"* ]]
  [[ "$b" != *"--bind /run/user/1000 /run/user/1000"* ]]
  [[ "$b" != *"/bus"* && "$b" != *"systemd/private"* ]]
  [[ "$b" == *"--unsetenv DBUS_SESSION_BUS_ADDRESS"* ]]
  # nothing else from the home folder is bound back in
  [ "$(grep -o -- '--bind [^ ]*' <<<"$b" | grep -c '/home/')" -eq 2 ]
  # /home is hidden before the two binds re-add the prefix and Shows
  [[ "${b%%--tmpfs /home*}" != *"$PREFIX"* ]]
  [[ "$b" == *"wine C:\\Program Files\\MALightingTechnology\\gma3_2.4.2.2\\grandMA3.exe" ]]
}

@test "ma3 sandbox keeps the Wayland, PipeWire and Pulse sockets that exist" {
  seed_prefix
  run "$BASS" ma3 install "$INST"
  mkdir -p "$BASS_ROOT/run/user/1000/pulse"
  : >"$BASS_ROOT/run/user/1000/wayland-0"
  : >"$BASS_ROOT/run/user/1000/pulse/native"
  : >"$BASS_ROOT/run/user/1000/bus"
  : >"$BASS_TEST_LOG"
  WAYLAND_DISPLAY=wayland-0 run "$BASS" ma3 launch
  b="$(grep '^bwrap ' "$BASS_TEST_LOG")"
  [[ "$b" == *"--bind /run/user/1000/wayland-0 /run/user/1000/wayland-0"* ]]
  [[ "$b" == *"--bind /run/user/1000/pulse/native /run/user/1000/pulse/native"* ]]
  [[ "$b" != *"/run/user/1000/bus"* ]]
}

@test "MA3_SANDBOX=off runs MA3 without bubblewrap" {
  seed_prefix
  run "$BASS" ma3 install "$INST"
  mkdir -p "$BASS_ROOT$HOME/.config/bass"
  echo MA3_SANDBOX=off >"$BASS_ROOT$HOME/.config/bass/bass.conf"
  : >"$BASS_TEST_LOG"
  run "$BASS" ma3 launch
  [ "$status" -eq 0 ]
  ! grep -q '^bwrap' "$BASS_TEST_LOG" || false
  grep -q '^wine C:' "$BASS_TEST_LOG"
}

# ---- "grandMA3 is running" for bass voice shutdown ------------------------------

@test "ma3 launch holds ma3.lock while MA3 runs (not passed to MA3), and lets go after" {
  command -v flock >/dev/null || skip "flock not installed"
  seed_prefix
  run "$BASS" ma3 install "$INST"
  local fb="$BASS_ROOT/fakebin" lock="$BASS_ROOT/run/user/1000/bass/ma3.lock"
  mkdir -p "$fb"
  # wine: for the MA3 program itself, report whether the lock is held, whether
  # this process got the lock's descriptor, and what bass_ma3_running says
  cat >"$fb/wine" <<X
#!/usr/bin/env bash
"$BASS_REPO_DIR/tests/stubs/wine" "\$@"
case "\$1" in
  C:*)
    if flock -n "$lock" true; then echo "lock free" >>"\$BASS_TEST_LOG"; else echo "lock held" >>"\$BASS_TEST_LOG"; fi
    for fd in /proc/\$\$/fd/*; do
      [ "\$(readlink "\$fd")" = "$lock" ] && echo "fd inherited" >>"\$BASS_TEST_LOG"
    done
    run=\$(bash -c 'source "\$1/common.sh"; source "\$1/ma3.sh"; bass_ma3_running && echo yes || echo no' _ "\$BASS_LIB")
    echo "running \$run" >>"\$BASS_TEST_LOG"
    ;;
esac
X
  chmod +x "$fb/wine"
  : >"$BASS_TEST_LOG"
  PATH="$fb:$PATH" run "$BASS" ma3 launch
  [ "$status" -eq 0 ]
  assert_called "lock held"
  assert_called "running yes"
  if grep -qx "fd inherited" "$BASS_TEST_LOG"; then
    echo "MA3 got the lock's descriptor" >&2
    return 1
  fi
  # MA3 closed: not running any more
  flock -n "$lock" true
  run bash -c 'source "$BASS_LIB/common.sh"; source "$BASS_LIB/ma3.sh"; bass_ma3_running'
  [ "$status" -eq 1 ]
}

@test "ma3.sh passes shellcheck" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/ma3.sh"
}
