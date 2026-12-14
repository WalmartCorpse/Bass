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

@test "OBS captures Line4 from its own preset, not via a routing rule" {
  grep -qi 'OBS' "$RT"
  grep -q 'Line4' "$SETTINGS/obs/Bass.json"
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

# --- 1.1: extra mic options --------------------------------------------------

# _mic_root: install the manifest's mic files under $BASS_ROOT.
_mic_root() {
  local s d m
  while read -r s d m; do
    case "$s" in easyeffects/input/Bass-Mic-*|goxlr/mic-profiles/*) ;; *) continue ;; esac
    install -Dm644 "$SETTINGS/$s" "$BASS_ROOT$d"
  done <"$SETTINGS/files.manifest"
}

@test "Bass mic presets are valid EasyEffects input presets ending in a limiter" {
  local f
  for f in "$SETTINGS"/easyeffects/input/Bass-Mic-{Clean,Voice,Broadcast}.json; do
    python3 - "$f" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))["input"]
order = d["plugins_order"]
assert order and order[-1] == "limiter#0", order
for p in order:
    assert p in d and d[p]["bypass"] is False, p
assert d["limiter#0"]["threshold"] <= -0.5
PY
  done
  python3 -c 'import json,sys; assert "rnnoise#0" in json.load(open(sys.argv[1]))["input"]["plugins_order"]' \
    "$SETTINGS/easyeffects/input/Bass-Mic-Clean.json"
  [ "$(ls "$SETTINGS"/easyeffects/input/Bass-Mic-*.json | wc -l)" -eq 4 ]
  # "off" is an empty input chain under an input-only name (no output preset
  # of the same name, so loading it never touches the output effects)
  jq -e '.input.plugins_order == [] and (has("output") | not)' "$SETTINGS/easyeffects/input/Bass-Mic-Off.json"
  [ ! -e "$SETTINGS/easyeffects/output/Bass-Mic-Off.json" ]
}

@test "Bass GoXLR mic profiles are in range for GoXLR Utility" {
  local f
  for f in "$SETTINGS"/goxlr/mic-profiles/*.goxlrMicProfile; do
    python3 - "$f" <<'PY'
import sys, xml.etree.ElementTree as ET
dsp = ET.parse(sys.argv[1]).getroot().find("dspTreeMicProfile").attrib
r = lambda k: float(dsp[k])
assert dsp["MIC_GATE_ENABLE"] == "1"
assert -59 <= r("MIC_GATE_THRESOLD") <= 0
assert 0 <= r("MIC_GATE_ATTEN") <= 100 and 0 <= r("MIC_GATE_RELEASE") <= 45
assert -40 <= r("MIC_COMP_THRESHOLD") <= 0 and -6 <= r("MIC_COMP_MAKEUPGAIN") <= 24
assert 0 <= r("MIC_COMP_RATIO") <= 14 and 0 <= r("MIC_COMP_ATTACK") <= 19 and 0 <= r("MIC_COMP_RELEASE") <= 19
assert 0 <= r("MIC_DEESS_AMOUNT") <= 100
for k, v in dsp.items():
    if k.endswith("_GAIN") and k.startswith("MIC_"):
        if "EQ" in k:
            assert -9 <= float(v) <= 9, k
PY
  done
  [ "$(ls "$SETTINGS"/goxlr/mic-profiles/*.goxlrMicProfile | wc -l)" -eq 3 ]
}

@test "mic list shows Bass presets and GoXLR profiles as JSON" {
  _mic_root
  run "$BASS" audio mic list --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.easyeffects == ["Bass-Mic-Broadcast","Bass-Mic-Clean","Bass-Mic-Off","Bass-Mic-Voice"]'
  echo "$output" | jq -e '.goxlr == ["Bass-Broadcast","Bass-Natural","Bass-Voice"]'
}

@test "mic apply starts EasyEffects in service mode only when not running, then loads" {
  _mic_root
  BASS_EE_START_WAIT=0 run "$BASS" audio mic apply Bass-Mic-Voice
  [ "$status" -eq 0 ]
  assert_called "easyeffects --service-mode --hide-window"
  assert_called "easyeffects -l Bass-Mic-Voice"
  : >"$BASS_TEST_LOG"
  echo easyeffects >"$FX/pgrep.running"
  BASS_EE_START_WAIT=0 run "$BASS" audio mic apply Bass-Mic-Clean
  [ "$status" -eq 0 ]
  ! grep -q -- '--service-mode' "$BASS_TEST_LOG"
  assert_called "easyeffects -l Bass-Mic-Clean"
}

@test "mic apply rejects other names; off loads the input-only Bass-Mic-Off" {
  _mic_root
  run "$BASS" audio mic apply Bass-Neutral
  [ "$status" -eq 2 ]
  run "$BASS" audio mic apply 'Bass-Mic-../x'
  [ "$status" -eq 2 ]
  run "$BASS" audio mic apply Bass-Mic-Nope
  [ "$status" -eq 2 ]
  echo easyeffects >"$FX/pgrep.running"
  run "$BASS" audio mic off
  [ "$status" -eq 0 ]
  assert_called "easyeffects -l Bass-Mic-Off"
  ! grep -q 'Bass-Neutral' "$BASS_TEST_LOG"
}

@test "mic goxlr copies profiles without overwriting and loads on the device" {
  _mic_root
  local dst="$BASS_ROOT/home/tester/.local/share/goxlr-utility/mic-profiles"
  mkdir -p "$dst"
  echo mine >"$dst/Bass-Voice.goxlrMicProfile"
  run "$BASS" audio mic goxlr Bass-Broadcast
  [ "$status" -eq 0 ]
  [ "$(cat "$dst/Bass-Voice.goxlrMicProfile")" = mine ]
  [ -f "$dst/Bass-Natural.goxlrMicProfile" ] && [ -f "$dst/Bass-Broadcast.goxlrMicProfile" ]
  assert_called "goxlr-client profiles microphone load Bass-Broadcast"
}

@test "mic goxlr without a reachable GoXLR exits 3; bad name exits 2" {
  _mic_root
  echo "1 *" >"$FX/goxlr-client.rc"
  run "$BASS" audio mic goxlr Bass-Voice
  [ "$status" -eq 3 ]
  run "$BASS" audio mic goxlr '../etc'
  [ "$status" -eq 2 ]
}

# --- 1.2: hear-better audio ----------------------------------------------------

hear_env() {
  install -Dm644 /dev/null "$BASS_ROOT/usr/share/libmysofa/MIT_KEMAR_normal_pinna.sofa"
  PWF="$BASS_ROOT/home/tester/.config/pipewire/pipewire.conf.d/60-bass-hear.conf"
  PUF="$BASS_ROOT/home/tester/.config/pipewire/pipewire-pulse.conf.d/60-bass-hear.conf"
  unset XDG_CONFIG_HOME
}

spa() { python3 "$BASS_REPO_DIR/tests/bats/spajson.py" "$1"; }

@test "hear on writes valid filter chains: surround game sink, voice chat, corrected music/system" {
  hear_env
  run "$BASS" audio hear on
  [ "$status" -eq 0 ]
  spa "$PWF" >"$BASS_ROOT/pw.json"
  python3 - "$BASS_ROOT/pw.json" <<'PY'
import json, sys
mods = json.load(open(sys.argv[1]))["context.modules"]
by = {m["args"]["capture.props"]["node.name"]: m["args"] for m in mods}
assert set(by) == {"bass_hear_game", "bass_hear_chat", "bass_hear_music", "bass_hear_system"}, by.keys()
G = "alsa_output.usb-TC-Helicon_GoXLRMini-00.HiFi__"
want = {"bass_hear_game": "Line1", "bass_hear_chat": "Headphones", "bass_hear_music": "Line2", "bass_hear_system": "Speaker"}
for n, a in by.items():
    assert a["playback.props"]["target.object"] == G + want[n] + "__sink", n
    g = a["filter.graph"]
    names = {x["name"] for x in g["nodes"]}
    for l in g.get("links", []):
        assert l["output"].split(":")[0] in names and l["input"].split(":")[0] in names, l
    for io in g.get("inputs", []) + g.get("outputs", []):
        assert io.split(":")[0] in names, io
game = by["bass_hear_game"]
assert game["capture.props"]["audio.channels"] == 8
assert len(game["filter.graph"]["inputs"]) == 8 and len(game["filter.graph"]["outputs"]) == 2
sofa = [x for x in game["filter.graph"]["nodes"] if x["type"] == "sofa"]
assert len(sofa) == 8 and all(x["config"]["filename"] == "/usr/share/libmysofa/MIT_KEMAR_normal_pinna.sofa" for x in sofa)
assert {x["name"]: x["control"]["Azimuth"] for x in sofa}["spSL"] == 90.0
# HD 280 PRO correction: preamp + 10 filters per side, oratory1990 values
eq = [x for x in game["filter.graph"]["nodes"] if x["name"].startswith("eL_")]
assert len(eq) == 11
assert any(x["label"] == "bq_peaking" and x["control"]["Freq"] == 3946 and x["control"]["Gain"] == 5.9 for x in eq)
assert by["bass_hear_system"]["capture.props"]["priority.session"] == 2600
chat = [x["name"] for x in by["bass_hear_chat"]["filter.graph"]["nodes"]]
assert chat[:2] == ["v_hp", "v_pres"]
PY
}

@test "hear on routes games, Vesktop, Zen and music through the Bass sinks" {
  hear_env
  "$BASS" audio hear on
  spa "$PUF" >"$BASS_ROOT/pu.json"
  python3 - "$BASS_ROOT/pu.json" <<'PY'
import json, sys
rules = json.load(open(sys.argv[1]))["stream.rules"]
tgt = [r["actions"]["update-props"]["target.object"] for r in rules]
assert tgt == ["bass_hear_game", "bass_hear_chat", "bass_hear_system", "bass_hear_music"], tgt
assert any('wine(64)?-preloader' in str(m) for m in rules[0]["matches"])
PY
  # same matches as the 1.0 routing file (later file wins)
  for m in 'steam|steamwebhelper' 'wine(64)?-preloader' 'vesktop' 'zen(-bin)?' 'spotify'; do
    grep -qF "$m" "$RT" && grep -qF "$m" "$PUF"
  done
  assert_called "systemctl --user restart pipewire.service pipewire-pulse.service wireplumber.service"
}

@test "hear off removes the drop-ins: routing is the 1.0 routing again" {
  hear_env
  "$BASS" audio hear on
  run "$BASS" audio hear off
  [ "$status" -eq 0 ]
  [ ! -e "$PWF" ] && [ ! -e "$PUF" ]
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.hear == false'
}

@test "hear on surround / on eq pick one part" {
  hear_env
  "$BASS" audio hear on eq
  ! grep -q 'type = sofa' "$PWF"
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.hear and (.surround | not) and .eq'
  "$BASS" audio hear on surround
  spa "$PWF" >/dev/null
  ! grep -q 'name = e_pre\|name = eL_pre' "$PWF"
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.surround and (.eq | not)'
  run "$BASS" audio hear on louder
  [ "$status" -eq 2 ]
}

@test "hear on without the head model refuses surround (exit 3)" {
  hear_env
  rm "$BASS_ROOT/usr/share/libmysofa/MIT_KEMAR_normal_pinna.sofa"
  run "$BASS" audio hear on
  [ "$status" -eq 3 ]
  [ ! -e "$PWF" ]
  run "$BASS" audio hear on eq
  [ "$status" -eq 0 ]
}

@test "the Bass game focus preset is a valid EasyEffects output preset" {
  f="$SETTINGS/easyeffects/output/Bass-Game-Focus.json"
  jq -e '.output.plugins_order == ["compressor#0","limiter#0"] and .output["compressor#0"].ratio >= 2' "$f"
  grep -qE '^easyeffects/output/Bass-Game-Focus.json /usr/share/easyeffects/output/Bass-Game-Focus.json 644$' "$SETTINGS/files.manifest"
}

@test "virtual surround mixes 8 channels at 0.35 each so loud scenes do not clip" {
  hear_env
  "$BASS" audio hear on surround
  spa "$PWF" >"$BASS_ROOT/pw.json"
  python3 - "$BASS_ROOT/pw.json" <<'PY'
import json, sys
g = [m for m in json.load(open(sys.argv[1]))["context.modules"] if m["args"]["capture.props"]["node.name"] == "bass_hear_game"][0]
mix = {n["name"]: n for n in g["args"]["filter.graph"]["nodes"] if n.get("label") == "mixer"}
for m in mix.values():
    assert [m["control"]["Gain %d" % i] for i in range(1, 9)] == [0.35] * 8
assert all("gain" not in n.get("config", {}) for n in g["args"]["filter.graph"]["nodes"])
PY
}

@test "hear on/off tells you to restart Vesktop when it is open (it loses its devices)" {
  hear_env
  mkdir -p "$BASS_ROOT/fx"
  echo vesktop >"$BASS_ROOT/fx/pgrep.running"
  BASS_STUB_FIXTURES="$BASS_ROOT/fx" run "$BASS" audio hear on
  [ "$status" -eq 0 ]
  [[ "$output" == *"Vesktop"*"tray icon > Quit"* ]]
  grep -q '^notify-send .*Vesktop' "$BASS_TEST_LOG"
  : >"$BASS_TEST_LOG"
  BASS_STUB_FIXTURES="$BASS_ROOT/fx" run "$BASS" audio hear off
  [[ "$output" == *"Vesktop"* ]]
  grep -q '^notify-send .*Vesktop' "$BASS_TEST_LOG"
}

@test "hear on says nothing about Vesktop when it is not running" {
  hear_env
  run "$BASS" audio hear on
  [ "$status" -eq 0 ]
  [[ "$output" != *"Vesktop"* ]]
  ! grep -q '^notify-send' "$BASS_TEST_LOG" || false
}
