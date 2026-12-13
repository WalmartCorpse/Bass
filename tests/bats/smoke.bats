load helpers

@test "harness works" {
  setup_bass_env
  [ -d "$BASS_ROOT" ]
  [ -z "$(ls -A "$BASS_ROOT")" ]
  [[ "$PATH" == "$(cd "$BATS_TEST_DIRNAME/../stubs" && pwd)":* ]]
}

teardown() { teardown_bass_env; }
