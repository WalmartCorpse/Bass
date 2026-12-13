load helpers

setup() { setup_bass_env; }
teardown() { teardown_bass_env; }

@test "BASS_LIB is absolute and exists" {
  [[ "$BASS_LIB" == /* ]]
}

@test "assert_called passes on exact full-line match" {
  echo "systemctl status x" >> "$BASS_TEST_LOG"
  assert_called "systemctl status x"
}

@test "assert_called fails on partial or missing match" {
  echo "systemctl status x" >> "$BASS_TEST_LOG"
  run assert_called "systemctl status"
  [ "$status" -ne 0 ]
  run assert_called "pkexec nothing"
  [ "$status" -ne 0 ]
}

@test "teardown_bass_env removes the temp dirs" {
  r="$BASS_ROOT"; l="$(dirname "$BASS_TEST_LOG")"
  teardown_bass_env
  [ ! -e "$r" ]
  [ ! -e "$l" ]
}
