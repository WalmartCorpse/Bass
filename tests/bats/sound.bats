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

EVENTS="desktop-login desktop-logout dialog-information dialog-warning dialog-error message-new-instant message-attention device-added device-removed audio-volume-change camera-shutter completion-success bell theme-demo bass-boost-on bass-boost-off bass-show-mode bass-game-start bass-replay-saved bass-voice-ok"
NEW_EVENTS="bass-boost-on bass-boost-off bass-show-mode bass-game-start bass-replay-saved bass-voice-ok"
SYS="/usr/share/sounds/Bass/stereo"

# sndinfo <file>: JSON facts about a sound (tests/bats/sndinfo.py); skips the
# test when ffmpeg or numpy is missing.
sndinfo() {
  local rc=0
  SNDINFO="$(python3 "$BASS_REPO_DIR/tests/bats/sndinfo.py" "$1")" || rc=$?
  ((rc != 3)) || skip "sndinfo needs ffmpeg and numpy"
  ((rc == 0))
}

# wait_called "<line>": bass_sound_play plays in the background; poll briefly.
wait_called() {
  local i
  for i in $(seq 1 40); do
    grep -qxF -- "$1" "$BASS_TEST_LOG" && return 0
    sleep 0.05
  done
  assert_called "$1"
}

# played <event>: pw-play was started for the Bass theme file of <event>.
played() { wait_called "pw-play $BASS_ROOT$SYS/$1.oga"; }

@test "Bass sound theme has every event as a small Ogg file" {
  local e f
  for e in $EVENTS; do
    f="$BR/sounds/Bass/stereo/$e.oga"
    [ -f "$f" ] || { echo "missing $e" >&2; return 1; }
    [ "$(head -c 4 "$f")" = OggS ]
    [ "$(stat -c %s "$f")" -lt 204800 ]
  done
  [ "$(ls "$BR/sounds/Bass/stereo" | wc -l)" -eq 20 ]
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
  ! grep -q pw-play "$BASS_TEST_LOG" || false
  echo 22222222-bbbb >"$BASS_ROOT/proc/sys/kernel/random/boot_id"
  run "$BASS" sound play-boot
  grep -q pw-play "$BASS_TEST_LOG"
}

@test "boot sound off stays silent; on plays again" {
  run "$BASS" sound boot off
  [ "$status" -eq 0 ]
  run "$BASS" sound play-boot
  [ "$status" -eq 0 ]
  ! grep -q pw-play "$BASS_TEST_LOG" || false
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

# ---- 1.3: Bass event sounds ------------------------------------------------

@test "every new Bass event is Ogg Vorbis, at most 2 s, peak at most -1 dBFS, and shipped" {
  local e f
  for e in $NEW_EVENTS; do
    f="$BR/sounds/Bass/stereo/$e.oga"
    [ -f "$f" ] || { echo "missing $e" >&2; return 1; }
    head -c 64 "$f" | LC_ALL=C grep -qa vorbis
    sndinfo "$f"
    echo "$e: $SNDINFO"
    echo "$SNDINFO" | jq -e '.codec == "vorbis" and .rate == 48000 and .duration <= 2 and .peak_dbfs <= -1'
    grep -qx "sounds/Bass/stereo/$e.oga $SYS/$e.oga 644" "$BR/files.manifest"
  done
}

@test "bass-voice-ok is the low bass ding: peak 40-80 Hz, -6 dBFS, short, still there on small speakers" {
  sndinfo "$BR/sounds/Bass/stereo/bass-voice-ok.oga"
  echo "$SNDINFO"
  echo "$SNDINFO" | jq -e '.spectral_peak_hz >= 40 and .spectral_peak_hz <= 80'
  echo "$SNDINFO" | jq -e '.peak_dbfs >= -7 and .peak_dbfs <= -5'
  echo "$SNDINFO" | jq -e '.duration >= 0.5 and .duration <= 1'
  # a quiet overtone/attack above 150 Hz for speakers that cannot play 55 Hz,
  # well below the fundamental
  echo "$SNDINFO" | jq -e '.band_db["20-150"] > -1 and .band_db["150-1000"] < -12 and .band_db["150-1000"] > -40'
}

@test "bass_sound_play plays the Bass file in the background and returns at once" {
  export XDG_RUNTIME_DIR=/run/user/1000
  mkdir -p "$BASS_ROOT/bin"
  printf '#!/usr/bin/env bash\nsleep 5\nprintf "pw-play %%s\\n" "$*" >>"%s"\n' "$BASS_TEST_LOG" >"$BASS_ROOT/bin/pw-play"
  chmod +x "$BASS_ROOT/bin/pw-play"
  local t0=$SECONDS
  run env PATH="$BASS_ROOT/bin:$PATH" bash -c 'source "$1/common.sh"; source "$1/sound.sh"; bass_sound_play bass-voice-ok; echo rc=$?' _ "$BASS_LIB"
  [ "$status" -eq 0 ]
  [ "$output" = rc=0 ]
  [ $((SECONDS - t0)) -lt 3 ]
  pkill -f "$BASS_ROOT/bin/pw-play" || true
}

@test "bass_sound_play keeps Steam's preload and game routing away from the player" {
  export XDG_RUNTIME_DIR=/run/user/1000
  mkdir -p "$BASS_ROOT/bin"
  printf '#!/usr/bin/env bash\nprintf "pw-play env:%%s|%%s|%%s|%%s\\n" "${LD_PRELOAD-}" "${LD_LIBRARY_PATH-}" "${PULSE_SINK-}" "${PULSE_PROP-}" >>"%s"\n' "$BASS_TEST_LOG" >"$BASS_ROOT/bin/pw-play"
  chmod +x "$BASS_ROOT/bin/pw-play"
  LD_PRELOAD=/x/gameoverlayrenderer.so LD_LIBRARY_PATH=/x PULSE_SINK=bass_hear_game PULSE_PROP=bass.game.sound=comp \
    PATH="$BASS_ROOT/bin:$PATH" bash -c 'source "$1/common.sh"; source "$1/sound.sh"; bass_sound_play bass-game-start' _ "$BASS_LIB"
  wait_called "pw-play env:|||"
}

@test "bass_sound_play never fails: unknown event, missing file, no session, no player" {
  export XDG_RUNTIME_DIR=/run/user/1000
  play() { bash -c 'source "$1/common.sh"; source "$1/sound.sh"; bass_sound_play "${@:2}"; echo rc=$?' _ "$BASS_LIB" "$@"; }
  run play not-an-event
  [ "$output" = rc=0 ]
  run play
  [ "$output" = rc=0 ]
  rm -f "$BASS_ROOT$SYS/bass-boost-on.oga"
  run play bass-boost-on
  [ "$output" = rc=0 ]
  unset XDG_RUNTIME_DIR
  run play bass-boost-off
  [ "$output" = rc=0 ]
  sleep 0.3
  if grep -q '^pw-play\|^canberra' "$BASS_TEST_LOG"; then echo "played something" >&2; return 1; fi
  # no player at all
  export XDG_RUNTIME_DIR=/run/user/1000
  run env PATH=/usr/bin:/bin bash -c 'command -v pw-play >/dev/null && exit 9; source "$1/common.sh"; source "$1/sound.sh"; bass_sound_play bass-voice-ok; echo rc=$?' _ "$BASS_LIB"
  [ "$status" -eq 9 ] || [ "$output" = rc=0 ]
}

@test "bass_sound_play gives the player at most 10 s (a stalled PipeWire cannot leave it behind)" {
  export XDG_RUNTIME_DIR=/run/user/1000
  mkdir -p "$BASS_ROOT/bin"
  # timeout stand-in: logs how it was asked to run the player
  printf '#!/usr/bin/env bash\nprintf "timeout %%s\\n" "$*" >>"%s"\n' "$BASS_TEST_LOG" >"$BASS_ROOT/bin/timeout"
  chmod +x "$BASS_ROOT/bin/timeout"
  ln -s "$BASS_REPO_DIR/tests/stubs/pw-play" "$BASS_ROOT/bin/canberra-gtk-play"
  PATH="$BASS_ROOT/bin:$PATH" bash -c 'source "$1/common.sh"; source "$1/sound.sh"; bass_sound_play bass-voice-ok' _ "$BASS_LIB"
  wait_called "timeout 10 pw-play $BASS_ROOT$SYS/bass-voice-ok.oga"
  rm -f "$BASS_ROOT$SYS/bass-voice-ok.oga"
  PATH="$BASS_ROOT/bin:$PATH" bash -c 'source "$1/common.sh"; source "$1/sound.sh"; bass_sound_play bass-voice-ok' _ "$BASS_LIB"
  wait_called "timeout 10 canberra-gtk-play -i bass-voice-ok"
}

@test "bass_sound_play falls back to canberra-gtk-play when the Bass file is gone" {
  export XDG_RUNTIME_DIR=/run/user/1000
  mkdir -p "$BASS_ROOT/bin"
  ln -s "$BASS_REPO_DIR/tests/stubs/pw-play" "$BASS_ROOT/bin/canberra-gtk-play"
  rm -f "$BASS_ROOT$SYS/bass-replay-saved.oga"
  PATH="$BASS_ROOT/bin:$PATH" bash -c 'source "$1/common.sh"; source "$1/sound.sh"; bass_sound_play bass-replay-saved' _ "$BASS_LIB"
  wait_called "canberra-gtk-play -i bass-replay-saved"
}

@test "bass_sound_play plays your own sound when you swapped it" {
  export XDG_RUNTIME_DIR=/run/user/1000
  cp "$BR/sounds/Bass/stereo/bell.oga" "$BASS_ROOT/ding.oga"
  "$BASS" sound set bass-voice-ok "$BASS_ROOT/ding.oga"
  bash -c 'source "$1/common.sh"; source "$1/sound.sh"; bass_sound_play bass-voice-ok' _ "$BASS_LIB"
  wait_called "pw-play $CUSTOM/stereo/bass-voice-ok.oga"
}

@test "sound check plays every event once and lists the file each resolved to" {
  cp "$BR/sounds/Bass/stereo/bell.oga" "$BASS_ROOT/mine.oga"
  "$BASS" sound set bass-boost-on "$BASS_ROOT/mine.oga"
  : >"$BASS_TEST_LOG"
  run "$BASS" sound check
  [ "$status" -eq 0 ]
  local e
  for e in $EVENTS; do
    if [ "$e" = bass-boost-on ]; then
      [[ "$output" == *"$e: $CUSTOM/stereo/$e.oga"* ]]
      assert_called "pw-play $CUSTOM/stereo/$e.oga"
    else
      [[ "$output" == *"$e: $BASS_ROOT$SYS/$e.oga"* ]]
      assert_called "pw-play $BASS_ROOT$SYS/$e.oga"
    fi
  done
  [ "$(grep -c '^pw-play' "$BASS_TEST_LOG")" -eq 20 ]
  run "$BASS" sound check --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.player == "pw-play" and (.events | length) == 20 and all(.events[]; .played == true and (.file | type) == "string")'
  echo "$output" | jq -e --arg f "$CUSTOM/stereo/bass-boost-on.oga" '.events[] | select(.event == "bass-boost-on") | .file == $f and .custom == true'
  echo "$output" | jq -e --arg f "$BASS_ROOT$SYS/bass-voice-ok.oga" '.events[] | select(.event == "bass-voice-ok") | .file == $f and .custom == false'
}

@test "sound check reports a missing sound (exit 1) and a missing player" {
  rm -f "$BASS_ROOT$SYS/bass-show-mode.oga"
  run "$BASS" sound check --json
  [ "$status" -eq 1 ]
  echo "$output" | jq -e '.events[] | select(.event == "bass-show-mode") | .file == null and .played == false'
  echo "1 *" >"$FX/pw-play.rc"
  run "$BASS" sound check --json
  echo "$output" | jq -e '.events[] | select(.event == "bass-voice-ok") | .played == false'
  [ "$status" -eq 1 ]
}

@test "boost on and off play their sounds" {
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct" XDG_RUNTIME_DIR=/run/user/1000
  run "$BASS" boost on
  [ "$status" -eq 0 ]
  played bass-boost-on
  run "$BASS" boost off
  [ "$status" -eq 0 ]
  played bass-boost-off
  local pf="$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid"
  [ -f "$pf" ] && kill "$(cat "$pf")" 2>/dev/null
  true
}

@test "boost on while already on does nothing: no pkexec, no sound" {
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct" XDG_RUNTIME_DIR=/run/user/1000
  run "$BASS" boost on
  [ "$status" -eq 0 ]
  played bass-boost-on
  # the gamemoderun stub exits at once: a live `sleep` stands in for the holder
  local pf="$BASS_ROOT/run/user/1000/bass/boost-gamemode.pid"
  sleep 300 3>&- &
  echo $! >"$pf"
  sleep 0.2
  : >"$BASS_TEST_LOG"
  run "$BASS" boost on
  kill "$(cat "$pf")" 2>/dev/null
  [ "$status" -eq 0 ]
  [ "$output" = "Bass Boost: on" ]
  sleep 0.3
  if [ -s "$BASS_TEST_LOG" ]; then echo "second boost on did something:" >&2; cat "$BASS_TEST_LOG" >&2; return 1; fi
}

@test "a failed boost on plays nothing" {
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec" XDG_RUNTIME_DIR=/run/user/1000
  echo "126 *" >"$FX/pkexec.rc"
  run "$BASS" boost on
  [ "$status" -ne 0 ]
  sleep 0.3
  ! grep -q '^pw-play' "$BASS_TEST_LOG"
}

@test "show mode on plays the show sound" {
  export BASS_PKEXEC="$BASS_REPO_DIR/tests/stubs/pkexec-direct" XDG_RUNTIME_DIR=/run/user/1000
  export BASS_LIBEXEC="$BASS_REPO_DIR/packages/bass-cli/libexec"
  run "$BASS" show on
  local holder="$BASS_ROOT/run/user/1000/bass/show-holder"
  [ -f "$holder" ] && kill -TERM -- "-$(cat "$holder")" 2>/dev/null
  [ "$status" -eq 0 ]
  played bass-show-mode
}

@test "a saved replay plays the replay sound; a failed save does not" {
  export XDG_RUNTIME_DIR=/run/user/1000
  mkdir -p "$BASS_ROOT/bin"
  printf '#!/bin/sh\nexit ${WS_RC:-0}\n' >"$BASS_ROOT/bin/ws"
  chmod +x "$BASS_ROOT/bin/ws"
  WS_RC=1 BASS_OBS_WS="$BASS_ROOT/bin/ws" run "$BASS" obs replay save
  [ "$status" -eq 1 ]
  sleep 0.3
  if grep -q '^pw-play' "$BASS_TEST_LOG"; then echo "played after a failed save" >&2; return 1; fi
  BASS_OBS_WS="$BASS_ROOT/bin/ws" run "$BASS" obs replay save
  [ "$status" -eq 0 ]
  played bass-replay-saved
}

@test "bass-game plays the game-start sound and starts the game; auto Boost stays quiet" {
  export XDG_RUNTIME_DIR=/run/user/1000
  mkdir -p "$BASS_ROOT/bin"
  printf '#!/usr/bin/env bash\nprintf "fakegame %%s\\n" "$*" >>"%s"\n' "$BASS_TEST_LOG" >"$BASS_ROOT/bin/fakegame"
  # bass stub that records whether Boost was asked to stay quiet
  printf '#!/usr/bin/env bash\nprintf "bass %%s quiet=%%s\\n" "$*" "${BASS_SOUND_QUIET-}" >>"%s"\n' "$BASS_TEST_LOG" >"$BASS_ROOT/bin/bass"
  chmod +x "$BASS_ROOT/bin/fakegame" "$BASS_ROOT/bin/bass"
  SteamAppId=570 PATH="$BASS_ROOT/bin:$PATH" run "$BASS_REPO_DIR/packages/bass-cli/bin/bass-game" fakegame -x
  [ "$status" -eq 0 ]
  assert_called "fakegame -x"
  played bass-game-start
  # a game with Boost on in its profile: the game-start sound, not a boost sound too
  : >"$BASS_TEST_LOG"
  mkdir -p "$BASS_ROOT/usr/share/bass/games"
  printf 'BOOST=1\n' >"$BASS_ROOT/usr/share/bass/games/1422450.conf"
  SteamAppId=1422450 PATH="$BASS_ROOT/bin:$PATH" run "$BASS_REPO_DIR/packages/bass-cli/bin/bass-game" fakegame
  [ "$status" -eq 0 ]
  assert_called "bass boost on --game --sched quiet=1"
  assert_called "bass boost off quiet=1"
  played bass-game-start
}

@test "BOOT_SOUND=off silences the boot sound only, not Bass event sounds" {
  export XDG_RUNTIME_DIR=/run/user/1000
  "$BASS" sound boot off
  run "$BASS" sound play-boot
  [ "$status" -eq 0 ]
  bash -c 'source "$1/common.sh"; source "$1/sound.sh"; bass_sound_play bass-voice-ok' _ "$BASS_LIB"
  played bass-voice-ok
  ! grep -q "desktop-login" "$BASS_TEST_LOG"
}
