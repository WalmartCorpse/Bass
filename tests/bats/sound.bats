load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  BR="$BASS_REPO_DIR/packages/bass-branding"
  export HOME=/home/tester
  unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  local s d m
  while read -r s d m; do
    case "$d" in /usr/share/sounds/*) install -Dm644 "$BR/$s" "$BASS_ROOT$d" ;; esac
  done <"$BR/files.manifest"
  mkdir -p "$BASS_ROOT/proc/sys/kernel/random"
  echo 11111111-aaaa >"$BASS_ROOT/proc/sys/kernel/random/boot_id"
  CUSTOM="$BASS_ROOT/home/tester/.local/share/sounds/Bass-custom"
}
teardown() {
  rm -rf "$FX"
  teardown_bass_env
}

EVENTS="desktop-login desktop-logout dialog-information dialog-warning dialog-error message-new-instant message-attention device-added device-removed audio-volume-change camera-shutter completion-success bell theme-demo"

@test "Bass sound theme has every event as a small Ogg file" {
  local e f
  for e in $EVENTS; do
    f="$BR/sounds/Bass/stereo/$e.oga"
    [ -f "$f" ] || { echo "missing $e" >&2; return 1; }
    [ "$(head -c 4 "$f")" = OggS ]
    [ "$(stat -c %s "$f")" -lt 204800 ]
  done
  [ "$(ls "$BR/sounds/Bass/stereo" | wc -l)" -eq 14 ]
  grep -qx 'Inherits=ocean,freedesktop' "$BR/sounds/Bass/index.theme"
  grep -qx 'Directories=stereo' "$BR/sounds/Bass/index.theme"
}

@test "the sound list in bass sound and make-sounds.py match the theme" {
  for e in $EVENTS; do
    grep -q "\"$e\"" "$BASS_REPO_DIR/scripts/make-sounds.py"
    grep -qw -- "$e" "$BASS_REPO_DIR/packages/bass-cli/lib/sound.sh"
  done
  # original sounds only: the generator never reads an input audio file
  ! grep -qE 'wave\.open\([^)]*"rb"|soundfile|librosa|\.read\(\)' "$BASS_REPO_DIR/scripts/make-sounds.py"
}

@test "Bass is the KDE sound theme for everyone" {
  awk '/^\[Sounds\]/ {s=1; next} /^\[/ {s=0} s' "$BR/xdg/kdeglobals" | grep -qx 'Theme=Bass'
}

@test "boot sound autostart runs bass sound play-boot, and nothing stays running" {
  f="$BR/autostart/bass-boot-sound.desktop"
  grep -qx 'Exec=bass sound play-boot' "$f"
  grep -qE '^autostart/bass-boot-sound.desktop /etc/xdg/autostart/bass-boot-sound.desktop 644$' "$BR/files.manifest"
  ! grep -rq 'boot-sound' "$BASS_REPO_DIR"/packages/*/systemd* 2>/dev/null
}

@test "boot sound plays once per boot, not again on the next login" {
  run "$BASS" sound play-boot
  [ "$status" -eq 0 ]
  assert_called "pw-play $BASS_ROOT/usr/share/sounds/Bass/stereo/desktop-login.oga"
  : >"$BASS_TEST_LOG"
  run "$BASS" sound play-boot
  [ "$status" -eq 0 ]
  ! grep -q pw-play "$BASS_TEST_LOG"
  echo 22222222-bbbb >"$BASS_ROOT/proc/sys/kernel/random/boot_id"
  run "$BASS" sound play-boot
  grep -q pw-play "$BASS_TEST_LOG"
}

@test "boot sound off stays silent; on plays again" {
  run "$BASS" sound boot off
  [ "$status" -eq 0 ]
  run "$BASS" sound play-boot
  [ "$status" -eq 0 ]
  ! grep -q pw-play "$BASS_TEST_LOG"
  run "$BASS" sound status --json
  echo "$output" | jq -e '.boot_sound == false and .theme == "Bass"'
  run "$BASS" sound boot on
  run "$BASS" sound play-boot
  grep -q pw-play "$BASS_TEST_LOG"
}

@test "sound set swaps one event into Bass-custom and makes it the theme" {
  cp "$BR/sounds/Bass/stereo/bell.oga" "$BASS_ROOT/mine.ogg"
  run "$BASS" sound set dialog-error "$BASS_ROOT/mine.ogg"
  [ "$status" -eq 0 ]
  cmp "$BASS_ROOT/mine.ogg" "$CUSTOM/stereo/dialog-error.oga"
  grep -qx 'Inherits=Bass,ocean,freedesktop' "$CUSTOM/index.theme"
  assert_called "kwriteconfig6 --file kdeglobals --group Sounds --key Theme Bass-custom"
  run "$BASS" sound status --json
  echo "$output" | jq -e '.custom == ["dialog-error"]'
}

@test "a swapped desktop-login becomes the boot sound" {
  cp "$BR/sounds/Bass/stereo/bell.oga" "$BASS_ROOT/boot.oga"
  "$BASS" sound set desktop-login "$BASS_ROOT/boot.oga"
  run "$BASS" sound play-boot
  assert_called "pw-play $CUSTOM/stereo/desktop-login.oga"
}

@test "sound set rejects unknown events and non-audio files" {
  echo "not audio" >"$BASS_ROOT/x.ogg"
  run "$BASS" sound set dialog-error "$BASS_ROOT/x.ogg"
  [ "$status" -eq 2 ]
  cp "$BR/sounds/Bass/stereo/bell.oga" "$BASS_ROOT/ok.oga"
  run "$BASS" sound set not-an-event "$BASS_ROOT/ok.oga"
  [ "$status" -eq 2 ]
  run "$BASS" sound set dialog-error "$BASS_ROOT/missing.oga"
  [ "$status" -eq 2 ]
  [ ! -d "$CUSTOM" ]
}

@test "sound set accepts WAV" {
  printf 'RIFF\x24\x00\x00\x00WAVEfmt ' >"$BASS_ROOT/a.wav"
  run "$BASS" sound set bell "$BASS_ROOT/a.wav"
  [ "$status" -eq 0 ]
  [ -f "$CUSTOM/stereo/bell.wav" ]
}

@test "sound reset removes one event, and the custom theme when none are left" {
  cp "$BR/sounds/Bass/stereo/bell.oga" "$BASS_ROOT/s.oga"
  "$BASS" sound set bell "$BASS_ROOT/s.oga"
  "$BASS" sound set dialog-error "$BASS_ROOT/s.oga"
  run "$BASS" sound reset bell
  [ "$status" -eq 0 ]
  [ ! -e "$CUSTOM/stereo/bell.oga" ] && [ -f "$CUSTOM/stereo/dialog-error.oga" ]
  echo Bass-custom >"$FX/kreadconfig6"
  run "$BASS" sound reset
  [ "$status" -eq 0 ]
  [ ! -e "$CUSTOM" ]
  assert_called "kwriteconfig6 --file kdeglobals --group Sounds --key Theme --delete"
}

@test "sound.sh passes shellcheck" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/sound.sh"
}

@test "sound set refuses Opus and FLAC (KDE would play nothing)" {
  printf 'OggS\x00\x02\x00\x00\x00\x00\x00\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01\x13OpusHead' >"$BASS_ROOT/a.opus"
  run "$BASS" sound set bell "$BASS_ROOT/a.opus"
  [ "$status" -eq 2 ]
  printf 'fLaC\x00\x00\x00\x22' >"$BASS_ROOT/a.flac"
  run "$BASS" sound set bell "$BASS_ROOT/a.flac"
  [ "$status" -eq 2 ]
  [ ! -d "$CUSTOM" ]
}
