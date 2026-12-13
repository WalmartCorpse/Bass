load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  SETTINGS="$BASS_REPO_DIR/packages/bass-settings"
  OBS="$SETTINGS/obs"
  export HOME=/home/tester
  unset XDG_CONFIG_HOME
  CONF="$BASS_ROOT/home/tester/.config/obs-studio"
  local s d m
  while read -r s d m; do
    case "$d" in /usr/share/bass/obs/*) install -Dm644 "$SETTINGS/$s" "$BASS_ROOT$d" ;; esac
  done <"$SETTINGS/files.manifest"
}
teardown() { teardown_bass_env; }

ini() { awk -F= -v g="[$2]" -v k="$3" '/^\[/ {s=($0==g)} s && $1==k {print substr($0, length(k)+2)}' "$1"; }

@test "OBS profile records and streams with NVENC texture encoders" {
  [ "$(ini "$OBS/basic.ini" Output Mode)" = Advanced ]
  [ "$(ini "$OBS/basic.ini" AdvOut RecEncoder)" = obs_nvenc_hevc_tex ]
  [ "$(ini "$OBS/basic.ini" AdvOut Encoder)" = obs_nvenc_h264_tex ]
  jq -e '.rate_control == "CQP" and .cqp == 20' "$OBS/recordEncoder.json"
  jq -e '.rate_control == "CBR" and .bitrate == 8000' "$OBS/streamEncoder.json"
  ! grep -rqi 'x264\|obs_x264' "$OBS"
}

@test "OBS canvas matches the 21:9 monitor and audio is 48 kHz" {
  for k in BaseCX OutputCX; do [ "$(ini "$OBS/basic.ini" Video $k)" = 2560 ]; done
  for k in BaseCY OutputCY; do [ "$(ini "$OBS/basic.ini" Video $k)" = 1080 ]; done
  [ "$(ini "$OBS/basic.ini" Audio SampleRate)" = 48000 ]
}

@test "OBS records six tracks, one GoXLR channel each, by exact node name" {
  [ "$(ini "$OBS/basic.ini" AdvOut RecTracks)" = 63 ]
  [ "$(ini "$OBS/basic.ini" AdvOut TrackIndex)" = 1 ]
  local O=alsa_output.usb-TC-Helicon_GoXLRMini-00.HiFi I=alsa_input.usb-TC-Helicon_GoXLRMini-00.HiFi
  local pair dev mix
  for pair in "${I}__Line4__source 1" "${O}__Line1__sink.monitor 2" "${O}__Headphones__sink.monitor 4" \
    "${O}__Line2__sink.monitor 8" "${O}__Speaker__sink.monitor 16" "${I}__Headset__source 32"; do
    read -r dev mix <<<"$pair"
    jq -e --arg d "$dev" --argjson m "$mix" '[.sources[] | select(.settings.device_id == $d and .mixers == $m)] | length == 1' "$OBS/Bass.json"
    grep -qF "${dev%.monitor}" "$BASS_REPO_DIR/tests/stubs/fixtures/goxlr-mapping.txt"
  done
  # every source is placed in the Bass scene
  jq -e '([.sources[] | select(.id != "scene") | .name] | sort) == ([.sources[] | select(.id == "scene") | .settings.items[].name] | sort)' "$OBS/Bass.json"
}

@test "OBS user.ini selects the Bass profile and skips the first-run wizard" {
  [ "$(ini "$OBS/user.ini" Basic Profile)" = Bass ]
  [ "$(ini "$OBS/user.ini" Basic SceneCollectionFile)" = Bass ]
  [ "$(ini "$OBS/user.ini" General FirstRun)" = true ]
}

@test "new users get the preset from /etc/skel" {
  grep -qE '^obs/basic.ini /etc/skel/.config/obs-studio/basic/profiles/Bass/basic.ini 644$' "$SETTINGS/files.manifest"
  grep -qE '^obs/Bass.json /etc/skel/.config/obs-studio/basic/scenes/Bass.json 644$' "$SETTINGS/files.manifest"
  grep -qE '^obs/user.ini /etc/skel/.config/obs-studio/user.ini 644$' "$SETTINGS/files.manifest"
}

@test "obs setup installs the preset for an existing user" {
  run "$BASS" obs setup
  [ "$status" -eq 0 ]
  cmp "$OBS/basic.ini" "$CONF/basic/profiles/Bass/basic.ini"
  cmp "$OBS/Bass.json" "$CONF/basic/scenes/Bass.json"
  cmp "$OBS/user.ini" "$CONF/user.ini"
}

@test "obs setup keeps an existing Bass profile and user.ini unless --force" {
  mkdir -p "$CONF/basic/profiles/Bass" "$CONF/basic/scenes"
  echo mine >"$CONF/basic/profiles/Bass/basic.ini"
  echo '{"mine":1}' >"$CONF/basic/scenes/Bass.json"
  printf '[Basic]\nProfile=Mine\n' >"$CONF/user.ini"
  run "$BASS" obs setup
  [ "$status" -eq 0 ]
  [[ "$output" == *kept* ]]
  [ "$(cat "$CONF/basic/profiles/Bass/basic.ini")" = mine ]
  grep -q mine "$CONF/basic/scenes/Bass.json"
  run "$BASS" obs setup --force
  [ "$status" -eq 0 ]
  cmp "$OBS/basic.ini" "$CONF/basic/profiles/Bass/basic.ini"
  grep -qx 'Profile=Mine' "$CONF/user.ini"
}

@test "obs setup without the preset installed exits 3; status reports JSON" {
  rm -rf "$BASS_ROOT/usr/share/bass/obs"
  run "$BASS" obs setup
  [ "$status" -eq 3 ]
  run "$BASS" obs status --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.profile == false'
}

@test "obs.sh passes shellcheck" {
  command -v shellcheck >/dev/null || skip "shellcheck not installed"
  shellcheck -x "$BASS_REPO_DIR/packages/bass-cli/lib/obs.sh"
}

@test "obs setup refuses while OBS runs (it would write its own copy back)" {
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  echo obs >"$FX/pgrep.running"
  run "$BASS" obs setup
  [ "$status" -eq 1 ]
  [ ! -e "$CONF/basic/profiles/Bass" ]
  rm -rf "$FX"
}

@test "OBS profile keeps a 60 s replay buffer" {
  [ "$(ini "$OBS/basic.ini" AdvOut RecRB)" = true ]
  [ "$(ini "$OBS/basic.ini" AdvOut RecRBTime)" = 60 ]
}

@test "obs setup turns on OBS's local websocket with a random password, once" {
  run "$BASS" obs setup
  local w="$CONF/plugin_config/obs-websocket/config.json"
  jq -e '.server_enabled and .auth_required and (.server_password | length) >= 16 and .server_port == 4455' "$w"
  [ "$(stat -c %a "$w")" = 600 ]
  cp "$w" "$BASS_ROOT/before"
  run "$BASS" obs setup --force
  cmp "$BASS_ROOT/before" "$w"
}

ws_mock() { # ws_mock <port> [fail]
  local log="$BASS_ROOT/ws.log"
  python3 "$BASS_REPO_DIR/tests/bats/obsws_mock.py" "$1" "$(jq -r .server_password "$CONF/plugin_config/obs-websocket/config.json")" "$log" ${2:+fail} &
  MOCK=$!
  for _ in $(seq 50); do [ -e "$log.ready" ] && break; sleep 0.1; done
}

@test "obs replay save asks OBS over the websocket with the right password" {
  run "$BASS" obs setup
  local port=$((20000 + RANDOM % 20000))
  jq --argjson p "$port" '.server_port = $p' "$CONF/plugin_config/obs-websocket/config.json" >"$BASS_ROOT/c" &&
    cat "$BASS_ROOT/c" >"$CONF/plugin_config/obs-websocket/config.json"
  ws_mock "$port"
  BASS_OBS_WS="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-obs-ws" run "$BASS" obs replay save
  wait "$MOCK" || true
  [ "$status" -eq 0 ]
  [ "$(cat "$BASS_ROOT/ws.log")" = SaveReplayBuffer ]
}

@test "obs replay save when the buffer is not running says how to start it (exit 1)" {
  run "$BASS" obs setup
  local port=$((20000 + RANDOM % 20000))
  jq --argjson p "$port" '.server_port = $p' "$CONF/plugin_config/obs-websocket/config.json" >"$BASS_ROOT/c" &&
    cat "$BASS_ROOT/c" >"$CONF/plugin_config/obs-websocket/config.json"
  ws_mock "$port" fail
  BASS_OBS_WS="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-obs-ws" run "$BASS" obs replay save
  wait "$MOCK" || true
  [ "$status" -eq 1 ]
  [[ "$output" == *"bass obs replay start"* ]]
}

@test "obs replay with OBS closed exits 3" {
  run "$BASS" obs setup
  jq '.server_port = 1' "$CONF/plugin_config/obs-websocket/config.json" >"$BASS_ROOT/c" &&
    cat "$BASS_ROOT/c" >"$CONF/plugin_config/obs-websocket/config.json"
  BASS_OBS_WS="$BASS_REPO_DIR/packages/bass-cli/libexec/bass-obs-ws" run "$BASS" obs replay save
  [ "$status" -eq 3 ]
  run "$BASS" obs replay rewind
  [ "$status" -eq 2 ]
}
