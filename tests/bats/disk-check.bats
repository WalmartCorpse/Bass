load helpers
bats_require_minimum_version 1.5.0

# bass-disk-check with a pretend btrfs: a scrub "runs" until $FX/done exists
# or it is cancelled.
setup() {
  setup_bass_env
  FX="$BASS_ROOT/fx"
  mkdir -p "$FX/bin" "$BASS_ROOT/var/lib/bass" "$BASS_ROOT/run/bass" "$BASS_ROOT/run/user/1000/bass/game-run"
  export FX PATH="$FX/bin:$PATH" BASS_DISK_CHECK_FORCE=1 BASS_DISK_CHECK_WAIT=0.1 BASS_DISK_CHECK_POLL=0.1
  echo "no errors found" >"$FX/summary"
  echo 0 >"$FX/rc"
  cat >"$FX/bin/btrfs" <<'SH'
#!/bin/bash
echo "btrfs $*" >>"$BASS_TEST_LOG"
case "$2" in
  start | resume)
    [ "$2" = start ] && : >"$FX/started"
    : >"$FX/running"
    while [ ! -e "$FX/done" ]; do
      [ -e "$FX/running" ] || exit 1
      sleep 0.05
    done
    exit "$(cat "$FX/rc")" ;;
  cancel) mv "$FX/running" "$FX/cancelled" ;;
  status) printf 'UUID: x\nError summary:    %s\n' "$(cat "$FX/summary")" ;;
esac
SH
  printf '#!/bin/sh\necho "1000 noah no active"\necho "960 sddm no active"\n' >"$FX/bin/loginctl"
  chmod +x "$FX/bin/"*
  CHECK="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-disk-check"
  R="$BASS_ROOT/var/lib/bass/disk-check"
}
teardown() { teardown_bass_env; }

until_ok() { local i; for i in {1..100}; do "$@" && return 0; sleep 0.05; done; return 1; }
called() { grep -qxF -- "$1" "$BASS_TEST_LOG"; }

@test "a clean drive: ok is recorded, nobody is told" {
  : >"$FX/done"
  run timeout 20 "$CHECK"
  [ "$status" -eq 0 ]
  grep -qE '^ok [0-9]+$' "$R"
  assert_called "btrfs scrub start -B -c 3 /"
  ! grep -q notify-send "$BASS_TEST_LOG" || false
}

@test "damage: recorded as bad, and the person at the PC is told, system users are not" {
  : >"$FX/done"; echo 3 >"$FX/rc"; echo "csum=2" >"$FX/summary"
  run timeout 20 "$CHECK"
  [ "$status" -eq 0 ]
  grep -qE '^bad [0-9]+$' "$R"
  [ "$(grep -c 'notify-send' "$BASS_TEST_LOG")" -eq 1 ]
  grep -q -- '--machine=noah@' "$BASS_TEST_LOG"
}

@test "errors that a second copy repaired still count" {
  : >"$FX/done"; echo "csum=1" >"$FX/summary"
  run timeout 20 "$CHECK"
  grep -q '^bad ' "$R"
}

@test "a check that did not finish says nothing about the drive" {
  : >"$FX/done"; echo 1 >"$FX/rc"
  run timeout 20 "$CHECK"
  [ "$status" -eq 1 ]
  [ ! -e "$R" ]
}

@test "a clean check is not repeated within 25 days; an old, future or bad one is" {
  : >"$FX/done"
  echo "ok $(($(date +%s) - 86400))" >"$R"
  run timeout 20 "$CHECK"
  [ "$status" -eq 0 ]
  ! grep -q 'scrub start' "$BASS_TEST_LOG" || false
  local r
  for r in "ok $(($(date +%s) - 26 * 86400))" "ok $(($(date +%s) + 86400))" "bad $(($(date +%s) - 60))" "junk"; do
    echo "$r" >"$R"; : >"$BASS_TEST_LOG"
    run timeout 20 "$CHECK"
    grep -q 'scrub start' "$BASS_TEST_LOG" || { echo "not repeated: $r"; return 1; }
    grep -q '^ok ' "$R"
  done
}

@test "waits for Boost, pauses for a game, goes on where it was" {
  echo on >"$BASS_ROOT/run/bass/boost"
  timeout 30 "$CHECK" 3>&- &
  local check=$! game
  sleep 0.5
  ! called "btrfs scrub start -B -c 3 /" || false
  echo off >"$BASS_ROOT/run/bass/boost"
  until_ok called "btrfs scrub start -B -c 3 /"
  until_ok test -e "$FX/running"
  sleep 30 3>&- & game=$!
  : >"$BASS_ROOT/run/user/1000/bass/game-run/$game"
  until_ok called "btrfs scrub cancel /"
  sleep 0.4
  ! called "btrfs scrub resume -B -c 3 /" || false
  kill "$game"; wait "$game" || true
  until_ok called "btrfs scrub resume -B -c 3 /"
  : >"$FX/done"
  wait "$check"
  grep -q '^ok ' "$R"
  [ "$(grep -c 'scrub start' "$BASS_TEST_LOG")" -eq 1 ]
}

@test "never beside the overclocking search" {
  mkdir -p "$BASS_ROOT/var/lib/bass/oc"; : >"$BASS_ROOT/var/lib/bass/oc/active"; : >"$FX/done"
  timeout 30 "$CHECK" 3>&- &
  local check=$!
  sleep 0.5
  ! called "btrfs scrub start -B -c 3 /" || false
  mv "$BASS_ROOT/var/lib/bass/oc/active" "$FX/gone"
  wait "$check"
  grep -q '^ok ' "$R"
}

@test "shutdown: the check is cancelled at once and nothing is recorded" {
  timeout 30 "$CHECK" 3>&- &
  local t=$!
  until_ok test -e "$FX/running"
  kill -TERM "$t"
  wait "$t" || true
  called "btrfs scrub cancel /"
  [ ! -e "$R" ]
}

@test "a drive that is not Btrfs is left alone" {
  unset BASS_DISK_CHECK_FORCE
  printf '#!/bin/sh\necho ext2/ext3\n' >"$FX/bin/stat"; chmod +x "$FX/bin/stat"
  run timeout 20 "$CHECK"
  [ "$status" -eq 0 ]
  ! grep -q btrfs "$BASS_TEST_LOG" || false
}

@test "packaged, and switched on once: an upgrade keeps the owner's choice" {
  local d="$BASS_REPO_DIR/packages/bass-cli"
  grep -q 'usr/lib/bass/bass-disk-check' "$d/PKGBUILD"
  grep -qx 'ExecStart=/usr/lib/bass/bass-disk-check' "$d/systemd/bass-disk-check.service"
  # vercmp: 1 if the old version is this one or newer
  printf '#!/bin/sh\n[ "$1" = 1.6-2 ] && echo -1 || echo 0\n' >"$FX/bin/vercmp"; chmod +x "$FX/bin/vercmp"
  bash -c '. "$1"; post_upgrade 1.6-4 1.6-3' _ "$d/bass-cli.install"
  ! grep -q disk-check "$BASS_TEST_LOG" || false
  bash -c '. "$1"; post_upgrade 1.6-3 1.6-2' _ "$d/bass-cli.install"
  grep -q 'preset bass-disk-check.timer' "$BASS_TEST_LOG"
}
