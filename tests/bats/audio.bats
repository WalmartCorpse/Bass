load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  SETTINGS="$BASS_REPO_DIR/packages/bass-settings"
  PW="$SETTINGS/pipewire/pipewire.conf.d/10-bass.conf"
  WP="$SETTINGS/wireplumber/wireplumber.conf.d/50-bass-goxlr-routing.conf"
  export HOME=/home/tester
  FX="$(mktemp -d)"
  export BASS_STUB_FIXTURES="$FX"
  OUT=alsa_output.usb-TC-Helicon_GoXLRMini-00.HiFi
  IN=alsa_input.usb-TC-Helicon_GoXLRMini-00.HiFi
}
teardown() {
  rm -rf "$FX"
  teardown_bass_env
}

manifest_dest() { awk -v s="$1" '$1==s {print $2}' "$SETTINGS/files.manifest"; }

# rule_block <regex>: print the rule block(s) containing a line matching
# <regex>. Rules in the conf are formatted as "    {" ... "    }," at 2 spaces.
rule_block() {
  awk -v re="$1" '
    /^  \{[[:space:]]*$/ { buf=""; inblk=1 }
    inblk { buf = buf $0 "\n" }
    /^  \},?[[:space:]]*$/ { if (inblk && buf ~ re) printf "%s", buf; inblk=0 }
  ' "$WP"
}

not_grep() { ! grep "$@"; }

@test "pipewire default rate is 48000" {
  grep -qE '^[[:space:]]*default\.clock\.rate[[:space:]]*=[[:space:]]*48000[[:space:]]*$' "$PW"
}

@test "pipewire default quantum is 1024 and rate is locked to 48000" {
  grep -qE '^[[:space:]]*default\.clock\.quantum[[:space:]]*=[[:space:]]*1024[[:space:]]*$' "$PW"
  grep -qE '^[[:space:]]*default\.clock\.allowed-rates[[:space:]]*=[[:space:]]*\[[[:space:]]*48000[[:space:]]*\][[:space:]]*$' "$PW"
}

@test "pipewire drop-in installs where pipewire reads vendor drop-ins" {
  [ "$(manifest_dest pipewire/pipewire.conf.d/10-bass.conf)" = /usr/share/pipewire/pipewire.conf.d/10-bass.conf ]
  [ "$(manifest_dest wireplumber/wireplumber.conf.d/50-bass-goxlr-routing.conf)" = /usr/share/wireplumber/wireplumber.conf.d/50-bass-goxlr-routing.conf ]
}

@test "buffers low sets force-quantum 128" {
  run "$BASS" audio buffers low
  [ "$status" -eq 0 ]
  assert_called "pw-metadata -n settings 0 clock.force-quantum 128"
}

@test "buffers safe clears the forced quantum (back to the 1024 default)" {
  run "$BASS" audio buffers safe
  [ "$status" -eq 0 ]
  assert_called "pw-metadata -n settings 0 clock.force-quantum 0"
}

@test "buffers with a bad preset is a usage error" {
  run "$BASS" audio buffers medium
  [ "$status" -eq 2 ]
  run "$BASS" audio buffers
  [ "$status" -eq 2 ]
}

@test "status with GoXLR plugged in says connected" {
  cp "$BASS_REPO_DIR/tests/stubs/fixtures/pactl-short-goxlr.txt" "$FX/pactl"
  run "$BASS" audio status --json
  [ "$status" -eq 0 ]
  assert_called "pactl list short sinks"
  [ "$(jq -r .goxlr <<<"$output")" = connected ]
}

@test "status with no GoXLR says not connected and exits 0" {
  printf '60\talsa_output.pci-0000_0a_00.4.analog-stereo\tPipeWire\ts32le 2ch 48000Hz\tRUNNING\n' >"$FX/pactl"
  run "$BASS" audio status --json
  [ "$status" -eq 0 ]
  [ "$(jq -r .goxlr <<<"$output")" = "not connected" ]
  run "$BASS" audio status
  [ "$status" -eq 0 ]
  [[ "$output" == *"not connected"* ]]
}

@test "status still exits 0 when pactl or pipewire are unavailable" {
  echo 1 >"$FX/pactl.rc"
  echo 1 >"$FX/pw-metadata.rc"
  run "$BASS" audio status --json
  [ "$status" -eq 0 ]
  [ "$(jq -r .goxlr <<<"$output")" = "not connected" ]
  [ "$(jq -r .rate <<<"$output")" = 48000 ]
  [ "$(jq -r .buffers <<<"$output")" = safe ]
}

@test "status reports buffers low when force-quantum is 128, safe otherwise" {
  cat >"$FX/pw-metadata" <<'M'
Found "settings" metadata 32
update: id:0 key:'clock.rate' value:'48000' type:''
update: id:0 key:'clock.force-quantum' value:'128' type:''
M
  run "$BASS" audio status --json
  [ "$(jq -r .buffers <<<"$output")" = low ]
  [ "$(jq -r .rate <<<"$output")" = 48000 ]
  sed -i "s/value:'128'/value:'0'/" "$FX/pw-metadata"
  run "$BASS" audio status --json
  [ "$(jq -r .buffers <<<"$output")" = safe ]
}

@test "status json is exactly goxlr, rate, buffers" {
  run "$BASS" audio status --json
  [ "$(jq -c 'keys' <<<"$output")" = '["buffers","goxlr","rate"]' ]
  [ "$(jq -r '.rate|type' <<<"$output")" = number ]
}

@test "unknown audio action is a usage error" {
  run "$BASS" audio frobnicate
  [ "$status" -eq 2 ]
}

@test "routing: steam, gamescope and wine/proton go to Line1 (Game)" {
  for m in 'application.process.binary = "~steam*"' 'application.process.binary = "gamescope"' 'application.name = "~*.exe"' 'application.process.binary = "~wine*-preloader"'; do
    b="$(rule_block "$(printf '%s' "$m" | sed 's/[][\.*~]/\\&/g')")"
    [ -n "$b" ]
    [[ "$b" == *"target.object = \"${OUT}__Line1__sink\""* ]]
  done
}

@test "routing: vesktop goes to Headphones (Chat), zen to Speaker (System), spotify to Line2 (Music)" {
  b="$(rule_block 'application.process.binary = "vesktop"')"
  [[ "$b" == *"target.object = \"${OUT}__Headphones__sink\""* ]]
  b="$(rule_block 'application.process.binary = "~zen\*"')"
  [[ "$b" == *"target.object = \"${OUT}__Speaker__sink\""* ]]
  b="$(rule_block 'application.process.binary = "spotify"')"
  [[ "$b" == *"target.object = \"${OUT}__Line2__sink\""* ]]
}

@test "routing: every output rule is limited to playback streams" {
  n_target="$(grep -c 'target.object = "alsa_output' "$WP")"
  [ "$n_target" -ge 4 ]
  n_cls="$(grep -c 'media.class = "Stream/Output/Audio"' "$WP")"
  [ "$n_cls" -ge 4 ]
}

@test "default mic for Discord (vesktop capture) is Headset (Chat Mic)" {
  b="$(rule_block 'Stream/Input/Audio')"
  [[ "$b" == *'application.process.binary = "vesktop"'* ]]
  [[ "$b" == *"target.object = \"${IN}__Headset__source\""* ]]
}

@test "GoXLR System sink and Chat Mic get default priority over other devices" {
  b="$(rule_block "node.name = \"${OUT}__Speaker__sink\"")"
  [[ "$b" == *"priority.session"* ]]
  b="$(rule_block "node.name = \"${IN}__Headset__source\"")"
  [[ "$b" == *"priority.session"* ]]
}

@test "routing rules use a soft target so audio falls back when GoXLR is absent" {
  not_grep -q 'node.dont-fallback *= *true' "$WP"
  not_grep -qE 'node\.linger *= *true' "$WP"
  grep -q 'target.object' "$WP"
  not_grep -qE 'pw-link|node\.target' "$WP"
}

@test "routing only names GoXLR nodes from the confirmed mapping" {
  grep -oE "(alsa_output|alsa_input)\.usb-TC-Helicon_GoXLRMini-00\.HiFi__[A-Za-z0-9]+__(sink|source)" "$WP" | sort -u |
    while read -r n; do
      grep -qF "$n" "$BASS_REPO_DIR/tests/stubs/fixtures/goxlr-mapping.txt" || { echo "unknown node $n" >&2; exit 1; }
    done
}

@test "OBS Line4 capture is deferred to 1.1 and documented" {
  grep -qi 'OBS' "$WP"
  grep -q 'Line4' "$WP"
  not_grep -q 'target.object = "alsa_input[^"]*Line4' "$WP"
}

@test "goxlr daemon autostarts at login, once" {
  f="$SETTINGS/autostart/goxlr-utility.desktop"
  [ "$(manifest_dest autostart/goxlr-utility.desktop)" = /etc/xdg/autostart/goxlr-utility.desktop ]
  grep -qx 'Exec=goxlr-daemon' "$f"
  grep -qx 'Type=Application' "$f"
  # the mirrored package ships no autostart or unit of its own
  not_grep -rqE 'autostart|\.service' "$BASS_REPO_DIR/packages/aur/goxlr-utility/PKGBUILD"
}

@test "easyeffects neutral preset exists for input and output and is empty" {
  for d in input output; do
    [ "$(manifest_dest easyeffects/$d/Bass-Neutral.json)" = "/etc/skel/.local/share/easyeffects/$d/Bass-Neutral.json" ]
    run jq -e --arg d "$d" '.[$d].plugins_order == []' "$SETTINGS/easyeffects/$d/Bass-Neutral.json"
    [ "$status" -eq 0 ]
  done
}

@test "easyeffects is not in the default mic path (no autoload, no source rule)" {
  not_grep -qi 'easyeffects' "$WP"
  not_grep -qi 'easyeffects' "$PW"
  not_grep -rqi 'autoload' "$SETTINGS/easyeffects"
}
