load helpers

setup() {
  setup_bass_env
  BASS="$BASS_REPO_DIR/packages/bass-cli/bin/bass"
  SETTINGS="$BASS_REPO_DIR/packages/bass-settings"
  PW="$SETTINGS/pipewire/pipewire.conf.d/10-bass.conf"
  RT="$SETTINGS/pipewire/pipewire-pulse.conf.d/50-bass-goxlr-routing.conf"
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
  ' "${2:-$RT}"
}

# block_matches <target-node-regex> <property> <string>: succeed if <string>
# matches one of the values of <property> inside the rule whose target.object
# matches. "~" values are POSIX extended regexes (tested unanchored, like
# regexec), other values must be equal.
block_matches() {
  local blk v
  blk="$(rule_block "target.object = \"[^\"]*$1")"
  [ -n "$blk" ]
  while IFS= read -r v; do
    if [[ "$v" == "~"* ]]; then
      printf '%s\n' "$3" | grep -Eq -- "${v#\~}" && return 0
    else
      [ "$v" = "$3" ] && return 0
    fi
  done < <(sed -n "s/.*[{ ,]$2 = \"\([^\"]*\)\".*/\1/p" <<<"$blk")
  return 1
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

@test "routing file installs via the manifest into pipewire-pulse.conf.d" {
  [ "$(manifest_dest pipewire/pipewire-pulse.conf.d/50-bass-goxlr-routing.conf)" = /usr/share/pipewire/pipewire-pulse.conf.d/50-bass-goxlr-routing.conf ]
  grep -q '^stream.rules = \[' "$RT"
  not_grep -q '^pulse.rules' "$RT"
}

@test "routing regexes: games go to Line1 (Game)" {
  for n in steam steamwebhelper gamescope wine64-preloader wine-preloader; do
    block_matches Line1__sink application.process.binary "$n"
  done
  block_matches Line1__sink application.name Game.exe
  block_matches Line1__sink application.name DEADLOCK.EXE
}

@test "routing regexes: games rule does not catch decoys" {
  for n in steamtinkerlaunch frozen wineserver winetricks xsteam obs; do
    run block_matches Line1__sink application.process.binary "$n"
    [ "$status" -ne 0 ]
  done
  for n in Zen exe Firefox "exe helper"; do
    run block_matches Line1__sink application.name "$n"
    [ "$status" -ne 0 ]
  done
}

@test "routing regexes: vesktop to Headphones (Chat), zen to Speaker (System), spotify to Line2 (Music)" {
  block_matches Headphones__sink application.process.binary vesktop
  block_matches Headphones__sink application.name Vesktop
  block_matches Speaker__sink application.process.binary zen
  block_matches Speaker__sink application.process.binary zen-bin
  block_matches Speaker__sink application.name "Zen Browser"
  block_matches Line2__sink application.process.binary spotify
}

@test "routing regexes: zen and vesktop rules do not catch decoys" {
  for n in frozen ozone zenity vesktop-helper electron; do
    run block_matches Speaker__sink application.process.binary "$n"
    [ "$status" -ne 0 ]
  done
  for n in electron "Not Vesktop" Vesktops chromium; do
    run block_matches Headphones__sink application.name "$n"
    [ "$status" -ne 0 ]
  done
  run block_matches Headphones__sink application.process.binary electron
  [ "$status" -ne 0 ]
}

@test "every regex in the routing file is anchored" {
  while IFS= read -r p; do
    [[ "$p" == '~^'* || "$p" == '~[.]'* ]] || { echo "unanchored start: $p" >&2; return 1; }
  done < <(grep -v '^ *#' "$RT" | grep -oE '"~[^"]*"' | tr -d '"')
  # patterns that must end anchored (all except the deliberate prefix match)
  while IFS= read -r p; do
    [[ "$p" == *'$' || "$p" == '~^gamescope' ]] || { echo "unanchored end: $p" >&2; return 1; }
  done < <(grep -v '^ *#' "$RT" | grep -oE '"~[^"]*"' | tr -d '"')
}

@test "routing: every output rule is limited to playback streams" {
  n_target="$(grep -c 'target.object = "alsa_output' "$RT")"
  [ "$n_target" -ge 4 ]
  n_cls="$(grep -c 'media.class = "Stream/Output/Audio"' "$RT")"
  [ "$n_cls" -ge 4 ]
}

@test "default mic for Discord (vesktop capture) is Headset (Chat Mic)" {
  b="$(rule_block 'Stream/Input/Audio')"
  [[ "$b" == *'application.process.binary = "vesktop"'* ]]
  [[ "$b" == *"target.object = \"${IN}__Headset__source\""* ]]
}

@test "GoXLR System sink and Chat Mic get default priority over other devices" {
  b="$(rule_block "node.name = \"${OUT}__Speaker__sink\"" "$WP")"
  [[ "$b" == *"priority.session"* ]]
  b="$(rule_block "node.name = \"${IN}__Headset__source\"" "$WP")"
  [[ "$b" == *"priority.session"* ]]
  not_grep -q '^stream.rules' "$WP"
}

@test "routing rules use a soft target so audio falls back when GoXLR is absent" {
  not_grep -q 'node.dont-fallback *= *true' "$RT"
  not_grep -qE 'node\.linger *= *true' "$RT"
  grep -q 'target.object' "$RT"
  grep -v '^ *#' "$RT" | not_grep -qE 'pw-link|node\.target'
}

@test "routing only names GoXLR nodes from the confirmed mapping" {
  grep -ohE "(alsa_output|alsa_input)\.usb-TC-Helicon_GoXLRMini-00\.HiFi__[A-Za-z0-9]+__(sink|source)" "$WP" "$RT" | sort -u |
    while read -r n; do
      grep -qF "$n" "$BASS_REPO_DIR/tests/stubs/fixtures/goxlr-mapping.txt" || { echo "unknown node $n" >&2; exit 1; }
    done
}

@test "OBS Line4 capture is deferred to 1.1 and documented" {
  grep -qi 'OBS' "$RT"
  grep -q 'Line4' "$RT"
  not_grep -q 'target.object = "alsa_input[^"]*Line4' "$RT"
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
  not_grep -qi 'easyeffects' "$RT"
  not_grep -qi 'easyeffects' "$PW"
  not_grep -rqi 'autoload' "$SETTINGS/easyeffects"
}
