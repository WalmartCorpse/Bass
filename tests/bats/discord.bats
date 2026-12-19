load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  export HOME=/home/tester
  unset XDG_CONFIG_HOME
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  S="$BASS_ROOT/home/tester/.config/vesktop/settings.json"
}
teardown() {
  rm -rf "$FX"
  teardown_bass_env
}

@test "discord status is off when Vesktop has no settings yet" {
  run "$BASS" discord status --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.rpc == false'
}

@test "discord on creates the settings file with arRPC on" {
  run "$BASS" discord on
  [ "$status" -eq 0 ]
  jq -e '.arRPC == true' "$S"
  run "$BASS" discord status --json
  echo "$output" | jq -e '.rpc == true'
}

@test "discord on/off keep every other Vesktop setting" {
  mkdir -p "${S%/*}"
  echo '{"discordBranch":"stable","minimizeToTray":true,"arRPC":false}' >"$S"
  run "$BASS" discord on
  [ "$status" -eq 0 ]
  jq -e '.arRPC == true and .discordBranch == "stable" and .minimizeToTray == true' "$S"
  run "$BASS" discord off
  jq -e '.arRPC == false and .minimizeToTray == true' "$S"
}

@test "discord refuses while Vesktop runs and leaves the file alone" {
  mkdir -p "${S%/*}"
  echo '{"arRPC":false}' >"$S"
  echo vesktop >"$FX/pgrep.running"
  run "$BASS" discord on
  [ "$status" -eq 1 ]
  [[ "$output" == *"Vesktop is running"* ]]
  jq -e '.arRPC == false' "$S"
}

@test "discord never touches a settings file that is not valid JSON" {
  mkdir -p "${S%/*}"
  echo '{"arRPC": tru' >"$S"
  cp "$S" "$BASS_ROOT/before"
  run "$BASS" discord on
  [ "$status" -eq 1 ]
  cmp "$BASS_ROOT/before" "$S"
  [ "$(ls "${S%/*}")" = settings.json ]
}

@test "discord status carries the NVENC answer" {
  run "$BASS" discord status --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.nvenc == false'
  echo "$output" | jq -e '.nvenc_text == "Discord screen share can'"'"'t use the graphics card on Linux yet. Bass lets the stream drop frames before your game does. Tip: 720p 30 fps (1080p 30 fps with Nitro). For real streaming use OBS (Extras)."'
  # Vesktop's stored screen-share quality could not be confirmed: no command, no field.
  echo "$output" | jq -e 'has("stream_defaults") | not'
  run "$BASS" discord stream-defaults
  [ "$status" -eq 2 ]
}

@test "discord.sh passes shellcheck" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/discord.sh"
}
