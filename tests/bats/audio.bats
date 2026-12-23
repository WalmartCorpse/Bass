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
  [ "$(find "$SETTINGS/easyeffects/input" -maxdepth 1 -name 'Bass-Mic-*.json' | wc -l)" -eq 4 ]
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
  [ "$(find "$SETTINGS/goxlr/mic-profiles" -maxdepth 1 -name '*.goxlrMicProfile' | wc -l)" -eq 3 ]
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
  ! grep -q -- '--service-mode' "$BASS_TEST_LOG" || false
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
  ! grep -q 'Bass-Neutral' "$BASS_TEST_LOG" || false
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

@test "hear on writes each drop-in through its own mktemp file: no fixed .tmp name, nothing left behind" {
  hear_env
  # a stale fixed-name leftover (or another run's) in the way must not matter
  mkdir -p "${PWF%/*}"
  mkdir "$PWF.tmp"
  run "$BASS" audio hear on
  [ "$status" -eq 0 ]
  [ -s "$PWF" ]
  [ "$(stat -c %a "$PWF")" = 644 ]
  [ "$(find "${PWF%/*}" -maxdepth 1 -name '60-bass-hear.conf.*' ! -name '*.tmp' | wc -l)" -eq 0 ]
  grep -q "mktemp \"\$dest.XXXXXX\"" "$BASS_REPO_DIR/packages/bass-cli/lib/audio-hear.sh"
  ! grep -q '\.tmp"' "$BASS_REPO_DIR/packages/bass-cli/lib/audio-hear.sh" || false
}

@test "hear on writes valid filter chains: surround game sink, voice chat, corrected music/system" {
  hear_env
  run "$BASS" audio hear on
  [ "$status" -eq 0 ]
  spa "$PWF" >"$BASS_ROOT/pw.json"
  python3 - "$BASS_ROOT/pw.json" <<'PY'
import json, sys
mods = json.load(open(sys.argv[1]))["context.modules"]
by = {m["args"]["capture.props"]["node.name"]: m["args"] for m in mods}
assert set(by) == {"bass_hear_game", "bass_hear_game_comp", "bass_hear_game_stereo", "bass_hear_chat", "bass_hear_music", "bass_hear_system"}, by.keys()
assert len(mods) == 6
G = "alsa_output.usb-TC-Helicon_GoXLRMini-00.HiFi__"
want = {"bass_hear_game": "Line1", "bass_hear_game_comp": "Line1", "bass_hear_game_stereo": "Line1",
        "bass_hear_chat": "Headphones", "bass_hear_music": "Line2", "bass_hear_system": "Speaker"}
for n, a in by.items():
    assert a["playback.props"]["target.object"] == G + want[n] + "__sink", n
    g = a["filter.graph"]
    names = {x["name"] for x in g["nodes"]}
    # every port that is named exists on that kind of node
    kind = {x["name"]: x for x in g["nodes"]}
    def ports(node):
        x = kind[node]
        if x["type"] == "sofa":
            return ["In"], ["Out L", "Out R"]
        if x["type"] == "lv2":
            return ["in_l", "in_r"], ["out_l", "out_r"]
        if x["label"] == "mixer":
            return ["In %d" % i for i in range(1, 9)], ["Out"]
        return ["In"], ["Out"]
    def has(end, side):
        node, port = end.split(":", 1)
        assert node in names and port in ports(node)[side], (n, end)
    for l in g.get("links", []):
        has(l["output"], 1)
        has(l["input"], 0)
    for io in g.get("inputs", []):
        has(io, 0)
    for io in g.get("outputs", []):
        has(io, 1)
game = by["bass_hear_game"]
assert game["capture.props"]["audio.channels"] == 8
assert len(game["filter.graph"]["inputs"]) == 8 and len(game["filter.graph"]["outputs"]) == 2
sofa = [x for x in game["filter.graph"]["nodes"] if x["type"] == "sofa"]
# 7 HRTF positions: LFE has no direction and bypasses the head model (1.4)
assert len(sofa) == 7 and all(x["config"]["filename"] == "/usr/share/libmysofa/MIT_KEMAR_normal_pinna.sofa" for x in sofa)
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
assert tgt == ["bass_hear_game", "bass_hear_game_comp", "bass_hear_game_stereo",
               "bass_hear_game", "bass_hear_chat", "bass_hear_system", "bass_hear_music"], tgt
assert any('wine(64)?-preloader' in str(m) for m in rules[3]["matches"])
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
  ! grep -q 'type = sofa' "$PWF" || false
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.hear and (.surround | not) and .eq'
  "$BASS" audio hear on surround
  spa "$PWF" >/dev/null
  ! grep -q 'name = e_pre\|name = eL_pre' "$PWF" || false
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.surround and (.eq | not)'
  run "$BASS" audio hear on louder
  [ "$status" -eq 2 ]
}

@test "hear on refuses surround only when neither head model exists" {
  hear_env
  rm "$BASS_ROOT/usr/share/libmysofa/MIT_KEMAR_normal_pinna.sofa"
  run "$BASS" audio hear on
  [ "$status" -eq 3 ]
  [ ! -e "$PWF" ]
  run "$BASS" audio hear on eq
  [ "$status" -eq 0 ]
  # KU100 alone is enough
  install -Dm644 /dev/null "$BASS_ROOT/usr/share/bass/hrtf/sadie-ii-ku100-48k.sofa"
  run "$BASS" audio hear on
  [ "$status" -eq 0 ]
  grep -q 'type = sofa' "$PWF"
}

@test "the Bass game focus preset is a valid EasyEffects output preset" {
  f="$SETTINGS/easyeffects/output/Bass-Game-Focus.json"
  jq -e '.output.plugins_order == ["compressor#0","limiter#0"] and .output["compressor#0"].ratio >= 2' "$f"
  grep -qE '^easyeffects/output/Bass-Game-Focus.json /usr/share/easyeffects/output/Bass-Game-Focus.json 644$' "$SETTINGS/files.manifest"
}

# Python helpers for the generated hear-better graph (read by hear_py).
HEAR_PY='
import json, math, re, sys
LIM = "http://lsp-plug.in/plugins/lv2/limiter_stereo"
COMP = "http://lsp-plug.in/plugins/lv2/compressor_stereo"
def db(x): return 20 * math.log10(x)
def sinks(p):
    return {m["args"]["capture.props"]["node.name"]: m["args"] for m in json.load(open(p))["context.modules"]}
def nodes(a): return {n["name"]: n for n in a["filter.graph"]["nodes"]}
def path(a, side=0):
    """[(node, in port, out port)] from the first input (FL or L) to output <side>."""
    g = a["filter.graph"]; N = nodes(a)
    links = {l["output"]: l["input"] for l in g.get("links", [])}
    port, out, hops = g["inputs"][0], g["outputs"][side], []
    if side and N[port.split(":")[0]]["type"] != "sofa":
        port = g["inputs"][1]
    for _ in range(200):
        n, p = port.split(":", 1); t = N[n]["type"]
        op = ("Out L", "Out R")[side] if t == "sofa" else p.replace("in_", "out_") if t == "lv2" else "Out"
        hops.append((n, p, op))
        if n + ":" + op == out: return hops
        port = links[n + ":" + op]
    raise AssertionError("no path to " + out)
def gain(a, side=0):
    """Linear gain along the path; HRTF (sofa) and biquads count as unity."""
    N = nodes(a); g = 1.0
    for n, p, op in path(a, side):
        x = N[n]; c = x.get("control", {})
        if x["type"] == "builtin" and x["label"] == "mixer": g *= c.get("Gain " + p.split()[-1], 1.0)
        elif x["type"] == "builtin" and x["label"] == "linear": g *= c.get("Mult", 1.0)
        elif x["type"] == "lv2": g *= c.get("g_in", 1.0) * c.get("g_out", 1.0) * c.get("mk", 1.0)
    return g
def ends_in_limiter(a):
    g = a["filter.graph"]; lim = nodes(a)["lim"]
    assert g["outputs"] == ["lim:out_l", "lim:out_r"], g["outputs"]
    assert lim["type"] == "lv2" and lim["plugin"] == LIM, lim
    assert abs(db(lim["control"]["th"]) + 1.0) < 0.01 and lim["control"]["boost"] == 0, lim
    # short lookahead (latency), release longer than a 60 Hz cycle; both inside
    # the LSP port ranges (lk 0.1-20 ms, rt 0.25-20 ms) or PipeWire clamps them
    assert lim["control"]["lk"] == 1.5, lim
    # attack within the port range (0.25-20 ms) and covered by the lookahead
    assert lim["control"]["at"] == 1.0 and 0.25 <= lim["control"]["at"] <= lim["control"]["lk"], lim
    assert 1000 / 60 < lim["control"]["rt"] <= 20, lim
    assert [h[0] for h in path(a, 0)][-1] == "lim" and [h[0] for h in path(a, 1)][-1] == "lim"
'
hear_py() { python3 - "$@" < <(printf '%s\n' "$HEAR_PY"; cat); }

GAME_SINKS='["bass_hear_game","bass_hear_game_comp","bass_hear_game_stereo"]'

@test "every game sink ends in the LSP stereo limiter at -1 dBFS (on, on eq, on surround)" {
  hear_env
  for mode in "" eq surround; do
    # shellcheck disable=SC2086
    "$BASS" audio hear on $mode
    spa "$PWF" >"$BASS_ROOT/pw.json"
    hear_py "$BASS_ROOT/pw.json" "$mode" <<'PY'
by = sinks(sys.argv[1])
for n in ("bass_hear_game", "bass_hear_game_comp", "bass_hear_game_stereo"):
    ends_in_limiter(by[n])
    assert by[n]["playback.props"]["node.passive"] is True, n
for n in ("bass_hear_chat", "bass_hear_music", "bass_hear_system"):
    assert "lim" not in nodes(by[n]), n
sofa = lambda n: any(x["type"] == "sofa" for x in by[n]["filter.graph"]["nodes"])
sur = sys.argv[2] != "eq"
assert sofa("bass_hear_game") == sur, sys.argv[2]
# competitive games do their own 3D sound: never a second HRTF on top
assert not sofa("bass_hear_game_comp"), sys.argv[2]
assert not sofa("bass_hear_game_stereo")
assert by["bass_hear_game_stereo"]["capture.props"]["audio.channels"] == 2
assert by["bass_hear_game_comp"]["capture.props"]["audio.channels"] == 2
PY
  done
}

@test "competitive sink: correction, then the competitive EQ and compressor, then the limiter" {
  hear_env
  "$BASS" audio hear on
  spa "$PWF" >"$BASS_ROOT/pw.json"
  hear_py "$BASS_ROOT/pw.json" <<'PY'
a = sinks(sys.argv[1])["bass_hear_game_comp"]; N = nodes(a)
for side, s in ((0, "L"), (1, "R")):
    hops = [h[0] for h in path(a, side)]
    assert not any(h.startswith(("sp", "mix")) for h in hops), hops
    assert hops == ["e%s_pre" % s] + ["e%s_%d" % (s, i) for i in range(1, 11)] + \
        ["c%s_%d" % (s, i) for i in (1, 2, 3)] + ["comp", "lim"], hops
    want = [("bq_lowshelf", 120, -4, 0.7), ("bq_peaking", 2500, 4, 0.9), ("bq_peaking", 5000, 2, 1.5)]
    got = [(N["c%s_%d" % (s, i)]["label"], N["c%s_%d" % (s, i)]["control"]["Freq"],
            N["c%s_%d" % (s, i)]["control"]["Gain"], N["c%s_%d" % (s, i)]["control"]["Q"]) for i in (1, 2, 3)]
    assert got == want, got
c = N["comp"]
assert c["type"] == "lv2" and c["plugin"] == COMP, c
k = c["control"]
assert abs(db(k["al"]) + 30) < 0.01 and k["cr"] == 3 and k["at"] == 5 and k["rt"] == 80, k
assert abs(db(k["mk"]) - 6) < 0.01 and k["cm"] == 0, k
# the full-sound and stereo sinks have no competitive tuning
for n in ("bass_hear_game", "bass_hear_game_stereo"):
    assert not any(x["name"].startswith(("cL_", "cR_", "comp")) for x in sinks(sys.argv[1])[n]["filter.graph"]["nodes"]), n
PY
}

@test "1.2.1: the 7.1 sink is as loud as the stereo sink (summed gains within 1 dB)" {
  hear_env
  for mode in "" surround; do
    # shellcheck disable=SC2086
    "$BASS" audio hear on $mode
    spa "$PWF" >"$BASS_ROOT/pw.json"
    hear_py "$BASS_ROOT/pw.json" <<'PY'
by = sinks(sys.argv[1])
sur, st = by["bass_hear_game"], by["bass_hear_game_stereo"]
assert any(x["type"] == "sofa" for x in sur["filter.graph"]["nodes"])
for side in (0, 1):
    d = db(gain(sur, side)) - db(gain(st, side))
    assert abs(d) <= 1.0, "surround is %.1f dB from stereo" % d
PY
  done
}

@test "1.4: the 7.1 downmix uses ITU-R BS.775 gains (fronts 1.0, centre/sides/rears 0.707, LFE 0.5)" {
  hear_env
  "$BASS" audio hear on
  spa "$PWF" >"$BASS_ROOT/pw.json"
  hear_py "$BASS_ROOT/pw.json" <<'PY'
a = sinks(sys.argv[1])["bass_hear_game"]; N = nodes(a)
assert a["capture.props"]["audio.position"] == ["FL", "FR", "FC", "LFE", "RL", "RR", "SL", "SR"]
want = {"FL": 1.0, "FR": 1.0, "FC": 0.707, "LFE": 0.5, "RL": 0.707, "RR": 0.707, "SL": 0.707, "SR": 0.707}
links = a["filter.graph"]["links"]
for s in ("L", "R"):
    m = N["mix" + s]
    assert m["type"] == "builtin" and m["label"] == "mixer", m
    feeds = {l["input"].split()[-1]: l["output"] for l in links if l["input"].startswith("mix%s:In " % s)}
    assert len(feeds) == 8, feeds
    for i, ch in enumerate(a["capture.props"]["audio.position"], 1):
        # the input wired to "In i" comes from that channel's node
        src = feeds[str(i)].split(":")[0]
        assert src == ("lfe" if ch == "LFE" else "sp" + ch), (s, i, ch, src)
        assert m["control"]["Gain %d" % i] == want[ch], (s, ch, m["control"])
PY
  # the numbers are explained where they are set
  grep -q 'BS.775' "$BASS_REPO_DIR/packages/bass-cli/lib/audio-hear.sh"
}

@test "1.5: the LFE copy goes through a 120 Hz low-pass before both ears" {
  hear_env
  "$BASS" audio hear on
  spa "$PWF" >"$BASS_ROOT/pw.json"
  hear_py "$BASS_ROOT/pw.json" <<'PY'
a = sinks(sys.argv[1])["bass_hear_game"]; N = nodes(a); g = a["filter.graph"]
assert "spLFE" not in N and not any(x["type"] == "sofa" and x["name"].endswith("LFE") for x in g["nodes"])
assert not any(x.get("control", {}).get("Elevation", 0) < -40 for x in g["nodes"]), "outside the KEMAR set"
lfe = N["lfe"]
assert lfe["type"] == "builtin" and lfe["label"] == "bq_lowpass", lfe
assert lfe["control"] == {"Freq": 120.0, "Q": 0.707}, lfe
# the 4th input (LFE in FL FR FC LFE RL RR SL SR) is the low-pass node
assert g["inputs"][3] == "lfe:In", g["inputs"]
dests = sorted(l["input"] for l in g["links"] if l["output"] == "lfe:Out")
assert dests == ["mixL:In 4", "mixR:In 4"], dests
PY
}

@test "1.4: a stereo game is never upmixed into the 7.1 sink (channelmix.upmix = false)" {
  hear_env
  for mode in "" surround eq; do
    # shellcheck disable=SC2086
    "$BASS" audio hear on $mode
    spa "$PUF" >"$BASS_ROOT/pu.json"
    spa "$PWF" >"$BASS_ROOT/pw.json"
    python3 - "$BASS_ROOT/pu.json" "$BASS_ROOT/pw.json" <<'PY'
import json, sys
rules = json.load(open(sys.argv[1]))["stream.rules"]
game = [r for r in rules if r["actions"]["update-props"]["target.object"].startswith("bass_hear_game")]
assert len(game) == 4, game
for r in game:
    assert r["actions"]["update-props"]["channelmix.upmix"] is False, r
# other apps are left as they are
for r in rules:
    if r not in game:
        assert "channelmix.upmix" not in r["actions"]["update-props"], r
mods = json.load(open(sys.argv[2]))["context.modules"]
by = {m["args"]["capture.props"]["node.name"]: m["args"] for m in mods}
for n in ("bass_hear_game", "bass_hear_game_comp", "bass_hear_game_stereo"):
    assert by[n]["capture.props"]["channelmix.upmix"] is False, n
PY
  done
}

@test "1.4: hear migrate rewrites 1.3 drop-ins (no upmix pin) so the cleaner 7.1 arrives, without restarting sound" {
  hear_env
  "$BASS" audio hear on
  # as Bass 1.3 left them: no channelmix pin, LFE through the head model
  sed -i '/channelmix.upmix/d' "$PUF" "$PWF"
  sed -i -e 's/{ type = builtin label = bq_lowpass name = lfe .*/{ type = sofa label = spatializer name = spLFE config = { filename = "\/usr\/share\/libmysofa\/MIT_KEMAR_normal_pinna.sofa" } control = { "Azimuth" = 0.0 "Elevation" = -60.0 "Radius" = 3.0 } }/' \
    -e 's/"lfe:In"/"spLFE:In"/' -e 's/"lfe:Out"/"spLFE:Out L"/' -e 's/"Gain 3" = 0.707/"Gain 3" = 1.0/g' "$PWF"
  grep -q 'type = sofa label = spatializer name = spLFE' "$PWF"
  ! grep -q '"Gain 3" = 0.707' "$PWF" || false
  : >"$BASS_TEST_LOG"
  run "$BASS" audio hear migrate
  [ "$status" -eq 0 ]
  [[ "$output" == *"next time you log in"* ]]
  grep -q 'channelmix.upmix = false' "$PUF"
  grep -q 'channelmix.upmix = false' "$PWF"
  ! grep -q spLFE "$PWF" || false
  grep -q 'label = bq_lowpass name = lfe' "$PWF"
  [ "$(grep -c '"Gain 3" = 0.707' "$PWF")" -eq 2 ]
  ! grep -q '^systemctl' "$BASS_TEST_LOG" || false
  # up to date now: a second run says nothing
  run "$BASS" audio hear migrate
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

KU100=/usr/share/bass/hrtf/sadie-ii-ku100-48k.sofa
KEMAR=/usr/share/libmysofa/MIT_KEMAR_normal_pinna.sofa

ku100_install() { install -Dm644 /dev/null "$BASS_ROOT$KU100"; }
head_line() { grep '^Head model:' <<<"$1"; }
# every head-model node in the drop-in names <file>
assert_head() {
  [ "$(grep -c 'filename =' "$PWF")" -eq 7 ]
  [ "$(grep -cF "filename = \"$1\"" "$PWF")" -eq 7 ]
}

@test "1.5: the 7.1 uses the KU100 head when bass-hrtf is installed" {
  hear_env
  ku100_install
  "$BASS" audio hear on
  assert_head "$KU100"
  run "$BASS" audio hear status
  [[ "$output" == *$'\nHead model: Neumann KU100 (SADIE II)'* ]]
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.head == "ku100"'
}

@test "1.5: without the KU100 file it falls back to MIT KEMAR, and status says so" {
  hear_env
  "$BASS" audio hear on
  assert_head "$KEMAR"
  run "$BASS" audio hear status
  [[ "$output" == *"Head model: MIT KEMAR (the KU100 head model is missing: install bass-hrtf)"* ]]
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.head == "kemar"'
  # no head model in play: nothing to name
  "$BASS" audio hear on eq
  run "$BASS" audio hear status
  [[ "$output" != *"Head model"* ]]
  run "$BASS" audio hear status --json
  echo "$output" | jq -e 'has("head") and .head == null'
  "$BASS" audio hear off
  run "$BASS" audio hear status --json
  echo "$output" | jq -e 'has("head") and .head == null'
}

@test "1.5: status does not name a head model whose file is gone, or call KU100 missing when it is there" {
  hear_env
  ku100_install
  "$BASS" audio hear on
  rm "$BASS_ROOT$KU100"
  run "$BASS" audio hear status
  [ "$status" -eq 0 ]
  [[ "$output" == *"Head model: missing"*"switches to MIT KEMAR next time you log in"* ]]
  [[ "$(head_line "$output")" != *"migrate"* && "$output" != *"Head model: Neumann"* ]]
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.head == null'
  # both gone: nothing to switch to
  rm "$BASS_ROOT$KEMAR"
  run "$BASS" audio hear status
  [[ "$output" == *"Head model: missing (install bass-hrtf or libmysofa)"* ]]
  # still on KEMAR after bass-hrtf arrived
  hear_env
  "$BASS" audio hear on
  ku100_install
  run "$BASS" audio hear status
  [[ "$output" == *"Head model: MIT KEMAR (switches to the Neumann KU100 next time you log in)"* ]]
  [[ "$(head_line "$output")" != *"is missing"* && "$(head_line "$output")" != *"migrate"* ]]
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.head == "kemar"'
}

@test "1.5: hear migrate rewrites 1.4 drop-ins (no LFE low-pass, or another head) without restarting sound" {
  hear_env
  "$BASS" audio hear on
  # as Bass 1.4 left it: the LFE is a plain copy
  sed -i 's/{ type = builtin label = bq_lowpass name = lfe .*/{ type = builtin label = copy name = lfe }/' "$PWF"
  grep -q 'label = copy name = lfe' "$PWF"
  : >"$BASS_TEST_LOG"
  run "$BASS" audio hear migrate
  [ "$status" -eq 0 ]
  [[ "$output" == *"next time you log in"* ]]
  grep -q 'label = bq_lowpass name = lfe' "$PWF"
  run "$BASS" audio hear migrate
  [ "$status" -eq 0 ] && [ -z "$output" ]
  # bass-hrtf arrives, then goes again
  ku100_install
  run "$BASS" audio hear migrate
  [[ "$output" == *"next time you log in"* ]]
  assert_head "$KU100"
  run "$BASS" audio hear migrate
  [ "$status" -eq 0 ] && [ -z "$output" ]
  rm "$BASS_ROOT$KU100"
  run "$BASS" audio hear migrate
  [[ "$output" == *"next time you log in"* ]]
  assert_head "$KEMAR"
  ! grep -q '^systemctl' "$BASS_TEST_LOG" || false
  # no 7.1, so no low-pass and no head to look for
  "$BASS" audio hear on eq
  ku100_install
  run "$BASS" audio hear migrate
  [ "$status" -eq 0 ] && [ -z "$output" ]
}

@test "1.5: status says when a rewritten head model is not the one running yet" {
  hear_env
  "$BASS" audio hear on
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.head == "kemar" and .head_pending == false'
  # a game start rewrites the drop-in; sound is not restarted
  ku100_install
  "$BASS" audio hear migrate
  run "$BASS" audio hear status
  [[ "$output" == *"Head model: Neumann KU100 (SADIE II) (switches over next time you log in)"* ]]
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.head == "ku100" and .head_pending == true'
  "$BASS" audio hear migrate now
  run "$BASS" audio hear status
  [ "$(head_line "$output")" = "Head model: Neumann KU100 (SADIE II)" ]
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.head_pending == false'
  "$BASS" audio hear off
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.head_pending == false'
}

@test "1.5: a first rewrite after upgrading (nothing recorded yet) is reported as not running yet" {
  hear_env
  "$BASS" audio hear on
  # a 1.4 install has no record of the running head
  rm "$BASS_ROOT/home/tester/.local/state/bass/hear-head"
  ku100_install
  "$BASS" audio hear migrate
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.head_pending == true'
}

@test "per-game sound rules come before the generic game rule, and a game's own setting wins" {
  hear_env
  "$BASS" audio hear on
  spa "$PUF" >"$BASS_ROOT/pu.json"
  python3 - "$BASS_ROOT/pu.json" <<'PY'
import json, re, sys
rules = json.load(open(sys.argv[1]))["stream.rules"]
tgt = lambda r: r["actions"]["update-props"]["target.object"]
prop = {m.get("bass.game.sound"): tgt(r) for r in rules for m in r["matches"] if m.get("bass.game.sound")}
assert prop == {"surround": "bass_hear_game", "comp": "bass_hear_game_comp", "stereo": "bass_hear_game_stereo"}, prop
first_generic = min(i for i, r in enumerate(rules) if "wine(64)?-preloader" in json.dumps(r))
last_prop = max(i for i, r in enumerate(rules) if any(isinstance(m.get("bass.game.sound"), str) for m in r["matches"]))
assert last_prop < first_generic, (last_prop, first_generic)

# PipeWire (pw_conf_match_rules) applies EVERY matching rule in order, so a
# later rule overrides an earlier one: emulate it (pw_conf_find_match).
def ok(want, props, key):
    neg = isinstance(want, str) and want.startswith("!")
    if neg: want = want[1:]
    have = props.get(key)
    # only an unquoted null (None) means "unset"; a quoted "null" is the
    # literal string "null" (pw_conf_find_match), so it must not pass here
    if want is None: r = have is None
    elif have is None: r = False
    elif want.startswith("~"): r = re.search(want[1:], have) is not None
    else: r = have == want
    return r != neg
def route(props):
    t = None
    for r in rules:
        if any(all(ok(v, props, k) for k, v in m.items()) for m in r["matches"]):
            t = tgt(r)
    return t
S = {"media.class": "Stream/Output/Audio"}
wine = dict(S, **{"application.process.binary": "wine64-preloader", "application.name": "cs2.exe"})
assert route(dict(wine, **{"bass.game.sound": "comp"})) == "bass_hear_game_comp"
assert route(dict(wine, **{"bass.game.sound": "stereo"})) == "bass_hear_game_stereo"
assert route(dict(wine, **{"bass.game.sound": "surround"})) == "bass_hear_game"
assert route(wine) == "bass_hear_game"
assert route(dict(S, **{"application.process.binary": "steam"})) == "bass_hear_game"
assert route(dict(S, **{"application.process.binary": "gamescope-wl", "bass.game.sound": "stereo"})) == "bass_hear_game_stereo"
assert route(dict(S, **{"application.process.binary": "vesktop"})) == "bass_hear_chat"
PY
}

@test "hear status --json lists the game sinks while on, none while off" {
  hear_env
  "$BASS" audio hear on eq
  run "$BASS" audio hear status --json
  [ "$status" -eq 0 ]
  echo "$output" | jq -e --argjson s "$GAME_SINKS" '.hear and .eq and .game_sinks == $s'
  "$BASS" audio hear off
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '(.hear | not) and .game_sinks == []'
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

# --- 1.3 upgrade: 1.2 drop-ins --------------------------------------------------

# old_hear <surround> <eq>: drop-ins as Bass 1.2 left them (no competitive or
# stereo game sink, no per-game rules) and 1.2's HEAR line in bass.conf.
old_hear() {
  mkdir -p "${PWF%/*}" "${PUF%/*}" "$BASS_ROOT/home/tester/.config/bass"
  { echo "# 1.2"; echo 'node.name = "bass_hear_game"'
    [ "$1" = 1 ] && echo '{ type = sofa label = spatializer name = spFL }'
    [ "$2" = 1 ] && echo '{ type = builtin label = linear name = eL_pre }'
    true; } >"$PWF"
  printf '# 1.2\nstream.rules = [ ]\n' >"$PUF"
  echo "HEAR=surround=$1 eq=$2" >"$BASS_ROOT/home/tester/.config/bass/bass.conf"
}
sinks_live() { # the sinks pactl lists (real format: id, name, driver, spec, state)
  local n i=50
  : >"$FX/pactl"
  for n in "$@"; do printf '%s\t%s\tPipeWire\tfloat32le 2ch 48000Hz\tSUSPENDED\n' $((i++)) "$n" >>"$FX/pactl"; done
}

@test "hear migrate rewrites 1.2 drop-ins with the same parts, without restarting sound" {
  hear_env
  old_hear 1 0
  run "$BASS" audio hear migrate
  [ "$status" -eq 0 ]
  [[ "$output" == *"next time you log in"* ]]
  grep -q 'bass_hear_game_comp' "$PWF"
  grep -q 'bass_hear_game_stereo' "$PWF"
  grep -q 'bass.game.sound = "comp"' "$PUF"
  grep -q 'type = sofa' "$PWF"
  ! grep -q 'name = eL_pre\|name = e_pre' "$PWF" || false
  ! grep -q '^systemctl' "$BASS_TEST_LOG" || false
  # idempotent: a second run changes nothing and says nothing
  cp "$PWF" "$BASS_ROOT/pw1"; cp "$PUF" "$BASS_ROOT/pu1"
  run "$BASS" audio hear migrate
  [ "$status" -eq 0 ] && [ -z "$output" ]
  cmp "$PWF" "$BASS_ROOT/pw1" && cmp "$PUF" "$BASS_ROOT/pu1"
}

@test "hear migrate keeps the HD 280 PRO correction when 1.2 had it, and reads the parts from the file without bass.conf" {
  hear_env
  old_hear 1 1
  rm "$BASS_ROOT/home/tester/.config/bass/bass.conf"
  run "$BASS" audio hear migrate
  [ "$status" -eq 0 ]
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.hear and .surround and .eq'
}

@test "hear migrate does nothing while hear-better is off, or when the head model is gone" {
  hear_env
  run "$BASS" audio hear migrate
  [ "$status" -eq 0 ] && [ -z "$output" ]
  [ ! -e "$PWF" ] && [ ! -e "$PUF" ]
  old_hear 1 1
  rm "$BASS_ROOT/usr/share/libmysofa/MIT_KEMAR_normal_pinna.sofa"
  run "$BASS" audio hear migrate
  [ "$status" -eq 0 ]
  ! grep -q bass_hear_game_comp "$PWF" || false
}

@test "hear migrate now rewrites with the same parts and restarts sound" {
  hear_env
  "$BASS" audio hear on eq
  : >"$BASS_TEST_LOG"
  run "$BASS" audio hear migrate now
  [ "$status" -eq 0 ]
  assert_called "systemctl --user restart pipewire.service pipewire-pulse.service wireplumber.service"
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.hear and (.surround | not) and .eq'
  # hear-better off: nothing to update, nothing restarted
  "$BASS" audio hear off
  : >"$BASS_TEST_LOG"
  run "$BASS" audio hear migrate now
  [ "$status" -eq 0 ]
  ! grep -q '^systemctl' "$BASS_TEST_LOG" || false
}

@test "hear status says whether the 1.3 game sinks are live" {
  hear_env
  "$BASS" audio hear on
  sinks_live bass_hear_game bass_hear_chat
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.hear and .live == false'
  sinks_live bass_hear_game bass_hear_game_comp bass_hear_game_stereo bass_hear_chat
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.live == true'
  echo '1 *' >"$FX/pactl.rc"   # no sound server answering: unknown
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.live == null'
  rm "$FX/pactl.rc"
  "$BASS" audio hear off
  run "$BASS" audio hear status --json
  echo "$output" | jq -e '.hear == false and .live == false'
}

# --- stereo-only games (1.5) ------------------------------------------------
# A game-scoped helper moves 2-channel streams of a 7.1 game off the 7.1 sink.

# stereo_fx <surround id> <stereo id> <input json>...: what pactl lists.
stereo_fx() {
  printf '%s\tbass_hear_game\tPipeWire\tfloat32le 8ch 48000Hz\tRUNNING\n%s\tbass_hear_game_stereo\tPipeWire\tfloat32le 2ch 48000Hz\tIDLE\n61\tbass_hear_game_comp\tPipeWire\tfloat32le 2ch 48000Hz\tIDLE\n' \
    "$1" "$2" >"$FX/pactl.list.short"
  cp "$FX/pactl.list.short" "$FX/pactl"
  shift 2
  local IFS=,
  printf '[%s]\n' "$*" >"$FX/pactl.list.sink-inputs"
}
# input <index> <sink> <channels> [<bass.game.sound>]
input() {
  printf '{"index":%s,"sink":%s,"sample_specification":"float32le %sch 48000Hz","properties":{%s}}' \
    "$1" "$2" "$3" "${4:+\"bass.game.sound\":\"$4\"}"
}
scans() { grep -c '^pactl -f json list sink-inputs' "$BASS_TEST_LOG" || true; }
moves() { grep '^pactl move-sink-input' "$BASS_TEST_LOG" || true; }
# stereo_scan: one pass of the helper, as bass-game has it
stereo_scan() {
  bash -c 'source "$BASS_LIB/common.sh"; source "$BASS_LIB/audio-hear.sh"; bass_hear_stereo_scan'
}
# hear_launch <hear-on parts...>: a game started through bass-game
hear_launch() {
  install -Dm644 /dev/null "$BASS_ROOT/usr/share/libmysofa/MIT_KEMAR_normal_pinna.sofa"
  "$BASS" audio hear on "$@" >/dev/null
}
play() {
  SteamAppId=292030 XDG_RUNTIME_DIR=/run/user/1000 run "$BASS_REPO_DIR/packages/bass-cli/bin/bass-game" true
}
helper_started() { grep -q '^systemd-run .*--helper stereo' "$BASS_TEST_LOG"; }

@test "a stereo stream of a 7.1 game moves to the stereo sink" {
  stereo_fx 50 52 "$(input 7 50 2 surround)" "$(input 9 50 2 surround)"
  run stereo_scan
  [ "$status" -eq 0 ]
  [ "$output" = 2 ]
  assert_called "pactl list short sinks"
  assert_called "pactl -f json list sink-inputs"
  assert_called "pactl move-sink-input 7 bass_hear_game_stereo"
  assert_called "pactl move-sink-input 9 bass_hear_game_stereo"
}

@test "the stereo helper never moves 7.1 streams, streams on another sink, or anything with hear-better off or 7.1 off" {
  stereo_fx 50 52 "$(input 1 50 8 surround)" "$(input 2 50 6 surround)" "$(input 3 52 2 surround)" \
    "$(input 4 61 2 surround)" "$(input 5 50 2)" "$(input 6 50 2 comp)" "$(input 8 50 12 surround)"
  run stereo_scan
  [ "$status" -eq 0 ]
  [ "$output" = 0 ]
  [ -z "$(moves)" ]
  # hear-better off: no helper
  play
  [ "$status" -eq 0 ]
  ! helper_started || false
  # "on eq": the game sink is stereo already, no helper
  hear_launch eq
  play
  [ "$status" -eq 0 ]
  ! helper_started || false
  # and with 7.1 on it is started
  hear_launch surround
  play
  [ "$status" -eq 0 ]
  helper_started
}

@test "the stereo helper ends when the game ends" {
  stereo_fx 50 52 "$(input 7 50 2 surround)"
  local rec="$BASS_ROOT/run/user/1000/bass/game-run" game helper how
  mkdir -p "$rec"
  # the game's bass-game dies, or the teardown removes the record
  for how in dies record; do
    sleep 30 3>&- & game=$!
    echo APPID=292030 >"$rec/$game"
    : >"$BASS_TEST_LOG"
    XDG_RUNTIME_DIR=/run/user/1000 BASS_HEAR_STEREO_POLL=0.05 timeout 20 \
      "$BASS_REPO_DIR/packages/bass-cli/bin/bass-game" --helper stereo "$game" 0 >/dev/null 2>&1 3>&- &
    helper=$!
    # it keeps scanning while the game runs
    for _ in $(seq 100); do
      (($(scans) >= 2)) && break
      sleep 0.05
    done
    (($(scans) >= 2))
    [ "$(moves | wc -l)" -eq 1 ]
    if [[ "$how" == dies ]]; then
      kill "$game"
      wait "$game" || true
    else
      rm "$rec/$game"
    fi
    wait "$helper" # 124 = still running when timeout ended it
    kill "$game" 2>/dev/null || true
  done
}

@test "a pactl that fails or hangs never stops the game" {
  hear_launch
  echo '1 *' >"$FX/pactl.rc"
  run stereo_scan
  [ "$status" -eq 0 ]
  [ "$output" = 0 ]
  play
  [ "$status" -eq 0 ]
  # hangs: every call is cut off after 2 s
  mkdir -p "$FX/bin"
  printf '#!/bin/sh\nexec sleep 30\n' >"$FX/bin/pactl"
  chmod +x "$FX/bin/pactl"
  PATH="$FX/bin:$PATH"
  local t=$SECONDS
  run stereo_scan
  [ "$status" -eq 0 ]
  [ "$output" = 0 ]
  play
  [ "$status" -eq 0 ]
  ((SECONDS - t < 15))
}

@test "the stereo helper moves each stream only once, so the owner can move it back" {
  # the stream stays listed on the 7.1 sink: the owner put it back there
  stereo_fx 50 52 "$(input 7 50 2 surround)"
  run bash -c 'source "$BASS_LIB/common.sh"; source "$BASS_LIB/audio-hear.sh"
    bass_hear_stereo_scan; bass_hear_stereo_scan'
  [ "$status" -eq 0 ]
  [ "$output" = $'1\n0' ]
  [ "$(moves)" = "pactl move-sink-input 7 bass_hear_game_stereo" ]
  # a move that failed is tried again
  : >"$BASS_TEST_LOG"
  echo '1 move-sink-input*' >"$FX/pactl.rc"
  run bash -c 'source "$BASS_LIB/common.sh"; source "$BASS_LIB/audio-hear.sh"
    bass_hear_stereo_scan; bass_hear_stereo_scan'
  [ "$output" = $'0\n0' ]
  [ "$(moves | wc -l)" -eq 2 ]
}

@test "pactl failing or hanging after the sink list: the game starts and the scan ends" {
  stereo_fx 50 52 "$(input 7 50 2 surround)"
  hear_launch surround
  mkdir -p "$FX/bin"
  # BROKEN names the call that goes wrong, HOW is "exit 1" or "exec sleep 30"
  cat >"$FX/bin/pactl" <<'X'
#!/bin/sh
printf 'pactl %s\n' "$*" >>"$BASS_TEST_LOG"
case "$*" in
  *"$BROKEN"*) eval "$HOW" ;;
  "list short sinks") cat "$BASS_STUB_FIXTURES/pactl.list.short" ;;
  *"list sink-inputs") cat "$BASS_STUB_FIXTURES/pactl.list.sink-inputs" ;;
esac
X
  chmod +x "$FX/bin/pactl"
  PATH="$FX/bin:$PATH"
  local call how t
  for call in "list sink-inputs" move-sink-input; do
    for how in "exit 1" "exec sleep 30"; do
      export BROKEN="$call" HOW="$how"
      : >"$BASS_TEST_LOG"
      t=$SECONDS
      run stereo_scan
      [ "$status" -eq 0 ]
      [ "$output" = 0 ]
      grep -q -- "$call" "$BASS_TEST_LOG" # the broken call was reached
      ((SECONDS - t < 10))
      play
      [ "$status" -eq 0 ]
      helper_started
    done
  done
}
