# Shared bats helpers. Use from a .bats file in tests/bats with: load helpers

BASS_REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

# setup_bass_env: isolated environment for one test.
#   BASS_ROOT      fresh empty temp dir (stands in for /)
#   BASS_TEST_LOG  empty file in its own temp dir; stubs append one line per call
#   BASS_LIB       absolute path to packages/bass-cli/lib
#   PATH           tests/stubs (absolute) is placed first
#   BASS_GAME_START  a path under BASS_ROOT (no game-start window unless faked)
setup_bass_env() {
  BASS_ROOT="$(mktemp -d)"
  BASS_TEST_LOG="$(mktemp -d)/calls.log"
  : > "$BASS_TEST_LOG"
  BASS_LIB="$BASS_REPO_DIR/packages/bass-cli/lib"
  export BASS_ROOT BASS_TEST_LOG BASS_LIB
  # bass-game's game-start window: never the installed one in a test; absent
  # unless the test puts a fake there (game.bats fake_window)
  export BASS_GAME_START="$BASS_ROOT/bin/bass-game-start"
  export PATH="$BASS_REPO_DIR/tests/stubs:$PATH"
}

# assert_called "<cmd> <args>": passes if some whole line of $BASS_TEST_LOG
# equals the argument exactly (fixed-string, full-line match).
assert_called() {
  if ! grep -qxF -- "$1" "$BASS_TEST_LOG"; then
    echo "expected call not found: $1" >&2
    echo "calls logged in $BASS_TEST_LOG:" >&2
    sed 's/^/  /' "$BASS_TEST_LOG" >&2
    return 1
  fi
}

# teardown_bass_env: remove the temp dirs made by setup_bass_env.
teardown_bass_env() {
  [ -n "${BASS_ROOT:-}" ] && rm -rf "$BASS_ROOT"
  [ -n "${BASS_TEST_LOG:-}" ] && rm -rf "$(dirname "$BASS_TEST_LOG")"
  return 0
}
