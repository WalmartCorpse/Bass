load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  export HOME=/home/tester
  unset XDG_CONFIG_HOME
  D="$BASS_ROOT/home/tester/.config/autostart"
}
teardown() { teardown_bass_env; }

@test "by default only GoXLR Utility starts at login" {
  run "$BASS" startup list --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '[.apps[] | select(.on) | .name] == ["goxlr"]'
  echo "$output" | jq -e '[.apps[].name] == ["steam","vesktop","easyeffects","goxlr"]'
}

@test "startup on writes a minimized autostart entry, off removes it" {
  run "$BASS" startup on steam
  [ "$status" -eq 0 ]
  grep -qx 'Exec=steam -silent' "$D/bass-steam.desktop"
  "$BASS" startup on vesktop
  grep -qx 'Exec=vesktop --start-minimized' "$D/bass-vesktop.desktop"
  "$BASS" startup on easyeffects
  grep -qx 'Exec=easyeffects --service-mode --hide-window' "$D/bass-easyeffects.desktop"
  run "$BASS" startup list --json
  echo "$output" | jq -e '[.apps[] | select(.on) | .name] == ["steam","vesktop","easyeffects","goxlr"]'
  run "$BASS" startup off steam
  [ "$status" -eq 0 ]
  [ ! -e "$D/bass-steam.desktop" ]
  run "$BASS" startup off steam
  [ "$status" -eq 0 ]
}

@test "GoXLR off hides the system entry with a user copy; on removes the copy" {
  run "$BASS" startup off goxlr
  [ "$status" -eq 0 ]
  grep -qx 'Hidden=true' "$D/goxlr-utility.desktop"
  run "$BASS" startup list --json
  echo "$output" | jq -e '[.apps[] | select(.name == "goxlr")][0].on == false'
  run "$BASS" startup on goxlr
  [ ! -e "$D/goxlr-utility.desktop" ]
  # the user copy has the same name as the system entry, so it overrides it
  [ -f "$BASS_REPO_DIR/packages/bass-settings/autostart/goxlr-utility.desktop" ]
  grep -qE '^autostart/goxlr-utility.desktop /etc/xdg/autostart/goxlr-utility.desktop ' \
    "$BASS_REPO_DIR/packages/bass-settings/files.manifest"
}

@test "unknown apps are a usage error" {
  run "$BASS" startup on '../../evil'
  [ "$status" -eq 2 ]
  run "$BASS" startup on discord
  [ "$status" -eq 2 ]
  [ ! -d "$D" ] || [ -z "$(ls "$D")" ]
}

@test "startup.sh passes shellcheck" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/startup.sh"
}
